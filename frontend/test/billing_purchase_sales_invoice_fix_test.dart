import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/purchase_invoice_service.dart';

class _FakeBillingApiService extends ApiService {
  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Petty Cash', 'status': 'Active'},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 2, 'name': 'Cash', 'status': 'Active'},
      ];
    }
    return [];
  }

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'SSMS Coir Mill',
        'state': 'Tamil Nadu',
        'address': 'Pollachi',
      };

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async => [
        {
          'id': 1,
          'invoice_no': 'PINV/2612/0003',
          'purchase_id': 99,
          'grand_total': 1000.0,
          'paid_amount': 0.0,
          'discount': 0.0,
          'status': 'Unpaid',
        }
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Purchase amount fallback and defaults', () {
    test('resolveEffectivePurchaseCost recovers cost from qty * price_per_unit when cost is 0', () {
      expect(
        PurchaseInvoiceService.resolveEffectivePurchaseCost({
          'id': 1,
          'cost': 4500.0,
          'quantity_primary': 100.0,
          'price_per_unit': 40.0,
        }),
        4500.0,
      );

      expect(
        PurchaseInvoiceService.resolveEffectivePurchaseCost({
          'id': 2,
          'cost': 0.0,
          'quantity_primary': 25.0,
          'price_per_unit': 60.0,
          'unit_type': 'KG',
          'product': {'primary_unit': 'KG', 'secondary_unit': 'Bag'},
        }),
        1500.0,
      );

      expect(
        PurchaseInvoiceService.resolveEffectivePurchaseCost({
          'id': 3,
          'cost': 0.0,
          'quantity_primary': 500.0,
          'quantity_secondary': 5.0,
          'price_per_unit': 800.0,
          'unit_type': 'Bag',
          'product': {'primary_unit': 'KG', 'secondary_unit': 'Bag'},
        }),
        4000.0,
      );
    });

    testWidgets('PurchaseAddEditDialog pre-fills default_purchase_price and computes live Amount', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseAddEditDialog(
              products: const [
                {
                  'id': 10,
                  'name': 'Raw Coconut Husk',
                  'type_name': 'Raw Material',
                  'primary_unit': 'KG',
                  'secondary_unit': '',
                  'conversion_factor': 1.0,
                  'default_purchase_price': 12.5,
                },
              ],
              vendors: const [
                {'id': 5, 'name': 'Kaveri Farms'},
              ],
              employees: const [
                {'id': 3, 'name': 'Ramesh'},
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '100');
      await tester.pumpAndSettle();

      // Default price 12.5 * 100 = 1250.00 (no longer stuck at 0!)
      expect(find.text('₹1250.00'), findsWidgets);
    });
  });

  group('Purchase Invoice & Sales GST Invoice auto+editable invoice no & created details', () {
    testWidgets('PurchaseInvoiceFormDialog auto-generates editable PINV number and recovers purchase details', (tester) async {
      final api = _FakeBillingApiService();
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
                    'id': 77,
                    'vendor_id': 8,
                    'product_id': 11,
                    'quantity_primary': 50.0,
                    'unit_type': 'KG',
                    'price_per_unit': 20.0,
                    'cost': 0.0,
                    'date': '2026-12-08T10:00:00',
                    'product': {
                      'id': 11,
                      'name': 'Coir Fibre Grade A',
                      'primary_unit': 'KG',
                      'hsn_code': '5305',
                      'gst_rate': 5.0,
                    },
                  },
                ],
                products: const [
                  {
                    'id': 11,
                    'name': 'Coir Fibre Grade A',
                    'primary_unit': 'KG',
                    'hsn_code': '5305',
                    'gst_rate': 5.0,
                  },
                ],
                vendors: const [
                  {
                    'id': 8,
                    'name': 'Green Husk Suppliers',
                    'state': 'Tamil Nadu',
                    'gstin': '33AAAAA1111A1Z5',
                    'address': 'Udumalpet',
                  },
                ],
                initialPurchase: const {
                  'id': 77,
                  'vendor_id': 8,
                  'product_id': 11,
                  'quantity_primary': 50.0,
                  'unit_type': 'KG',
                  'price_per_unit': 20.0,
                  'cost': 0.0,
                  'date': '2026-12-08T10:00:00',
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Auto-generated invoice number ends with 0004 (after existing 0003) and is editable
      final noField = tester.widget<TextFormField>(find.byKey(const Key('pinv_no_field')));
      expect(noField.controller!.text, endsWith('0004'));
      expect(noField.enabled, isTrue);

      await tester.enterText(find.byKey(const Key('pinv_no_field')), 'PINV-CUSTOM-99');
      await tester.pumpAndSettle();
      expect(noField.controller!.text, 'PINV-CUSTOM-99');

      // Populated exact vendor & item amount (50 * 20 = 1000.00)
      expect(find.text('Green Husk Suppliers'), findsWidgets);
      expect(find.text('₹1000.00'), findsWidgets);
    });

    testWidgets('GstInvoiceFormTab shows auto+editable INV no and preserves created sale details', (tester) async {
      final api = _FakeBillingApiService();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: GstInvoiceFormTab(
                initialSaleData: {
                  'saleId': 201,
                  'clientId': 5,
                  'clientName': 'Lakshmi Coir Exports',
                  'clientGstin': '33LAKSH1234F1Z2',
                  'clientState': 'Tamil Nadu',
                  'clientAddress': 'Pollachi Main Rd',
                  'clientPhone': '9876543210',
                  'clientContact': 'Karthik',
                  'items': [
                    {
                      'name': 'Coir Pith Block 5KG',
                      'hsn': '53050040',
                      'quantity': 10,
                      'price_per_unit': 250,
                      'gst_rate': 5,
                      'unit': 'Blocks',
                    },
                  ],
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final invNoField = tester.widget<TextFormField>(find.byKey(const Key('gst_inv_no_field')));
      expect(invNoField.controller!.text, startsWith('INV/'));
      expect(invNoField.enabled, isTrue);

      await tester.enterText(find.byKey(const Key('gst_inv_no_field')), 'INV-CUSTOM-501');
      await tester.pumpAndSettle();
      expect(invNoField.controller!.text, 'INV-CUSTOM-501');

      expect(find.text('Lakshmi Coir Exports'), findsOneWidget);
      expect(find.text('33LAKSH1234F1Z2'), findsOneWidget);
      expect(find.text('Coir Pith Block 5KG'), findsOneWidget);
      expect(find.text('53050040'), findsOneWidget);
    });
  });
}
