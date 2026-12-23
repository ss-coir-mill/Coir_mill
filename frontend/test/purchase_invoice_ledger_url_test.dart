import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_source_registry.dart';

class _Mock404PurchaseApi extends ApiService {
  int createAttemptCount = 0;
  final List<String> seenIdemKeys = [];

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {'state': 'Tamil Nadu', 'company_name': 'SS Coir Mill'};

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Petty Cash'},
        {'id': 2, 'name': 'HDFC Bank'},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 10, 'name': 'Cash'},
        {'id': 11, 'name': 'Bank Transfer'},
      ];
    }
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async => [];

  @override
  Future<Map<String, dynamic>> createPurchaseInvoice(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    createAttemptCount++;
    if (idempotencyKey != null) seenIdemKeys.add(idempotencyKey);
    throw Exception(
      'Endpoint Not Found (HTTP 404 at /inventory/purchase-invoices on https://api.am.veininfotech.com) — update/deploy the backend server with Purchase Invoice routes.',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ApiService.initBaseUrl preserves explicit localhost and 127.0.0.1 backend URLs', () async {
    SharedPreferences.setMockInitialValues({'custom_base_url': 'http://127.0.0.1:8000'});
    final api = ApiService();
    await api.initBaseUrl();
    expect(api.baseUrl, 'http://127.0.0.1:8000');

    await api.setBaseUrl('http://localhost:8080/');
    await api.initBaseUrl();
    expect(api.baseUrl, 'http://localhost:8080');
  });

  test('TransactionSourceRegistry resolves PURCHASE_INVOICE transactions cleanly into Purchase module', () {
    final resolved = TransactionSourceRegistry.resolveFromTransaction({
      'source_module': 'PURCHASE_INVOICE',
      'module': 'Purchase',
      'category': 'Raw Material',
      'txn_type': 'Debit',
      'amount': 5000.0,
    });
    expect(resolved.moduleKey, 'PURCHASE');
    expect(resolved.displayName, 'Purchase');
  });

  testWidgets('PurchaseInvoiceFormDialog displays backend 404 endpoint diagnostic cleanly and allows retry after error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Mock404PurchaseApi();
    final cp = CompanyProvider()..isGlobalAdmin = true;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PurchaseInvoiceFormDialog(
              purchases: const [
                {
                  'id': 1,
                  'product_id': 10,
                  'quantity_primary': 1000.0,
                  'quantity_secondary': 1.0,
                  'unit_type': 'KG',
                  'price_per_unit': 6.0,
                  'cost': 6000.0,
                  'vendor_id': 5,
                  'date': '2026-12-03T10:00:00',
                },
              ],
              products: const [
                {
                  'id': 10,
                  'name': 'Raw Husk',
                  'primary_unit': 'KG',
                  'secondary_unit': 'Load',
                  'conversion_factor': 1000.0,
                  'gst_rate': 5.0,
                },
              ],
              vendors: const [
                {
                  'id': 5,
                  'name': 'Green Husk Suppliers',
                  'state': 'Tamil Nadu',
                },
              ],
              initialPurchase: const {
                'id': 1,
                'product_id': 10,
                'quantity_primary': 1000.0,
                'quantity_secondary': 1.0,
                'unit_type': 'KG',
                'price_per_unit': 6.0,
                'cost': 6000.0,
                'vendor_id': 5,
                'date': '2026-12-03T10:00:00',
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final saveBtn = find.byKey(const Key('pinv_save_btn'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(api.createAttemptCount, 1);
    expect(find.textContaining('Endpoint Not Found (HTTP 404 at /inventory/purchase-invoices'), findsWidgets);

    // Dismiss SnackBar covering bottom save button, then retry cleanly with a fresh idempotency key
    ScaffoldMessenger.of(tester.element(saveBtn)).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();
    expect(api.createAttemptCount, 2);
    expect(api.seenIdemKeys.toSet().length, 2);
  });
}
