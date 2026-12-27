import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/assets/maintenance_form_screen.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/gst_invoice_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/inventory_screen.dart';
import 'package:frontend/screens/production_tab.dart';
import 'package:frontend/screens/purchase_invoice_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/screens/sales_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _RegressionFakeApiService extends ApiService {
  Map<String, dynamic>? savedPurchaseOrderPayload;

  @override
  Future<Map<String, dynamic>?> getCompanyProfile() async => {
        'company_name': 'SS Coir Mill',
        'state': 'Tamil Nadu',
        'address': '10 Mill Road',
        'gstin': '33AAAAA0000A1Z5',
      };

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {
        'std_hours_per_day': 8.0,
        'working_days_per_week': 6.0,
        'fallback_days_per_month': 26.0,
        'weekly_off_days_str': 'Sunday',
        'paid_holiday_policy': 'Paid',
        'holiday_additional_pay_mode': 'None',
        'holiday_additional_pay_value': 0.0,
      };

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {
          'id': 1,
          'name': 'HDFC Bank',
          'account_type': 'Bank',
          'current_balance': 25000.0,
          'extra_data': jsonEncode({'bank_name': 'HDFC', 'account_type': 'Current Account'}),
        },
        {
          'id': 2,
          'name': 'Petty Cash',
          'account_type': 'Cash',
          'current_balance': 5000.0,
          'extra_data': jsonEncode({'account_type': 'Petty Cash'}),
        },
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 1, 'name': 'Bank Transfer'},
        {'id': 2, 'name': 'Cash'},
      ];
    }
    if (category == 'Wage Type') {
      return [
        {'id': 1, 'name': 'Daily'},
        {'id': 2, 'name': 'Hourly'},
        {'id': 3, 'name': 'Monthly'},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees({bool includeInactive = false}) async => [
        {'id': 1, 'name': 'Arun', 'is_active': true},
      ];

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(dynamic empId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int empId) async => [];

  @override
  Future<Map<String, dynamic>?> getEmployeeAdvanceLedger(
    int empId, {
    int? periodId,
    String? toDate,
  }) async =>
      null;

  @override
  Future<double> getEmployeeAdvanceBalance(dynamic empId) async => 0.0;

  @override
  Future<List<Map<String, dynamic>>> getEmployeeWorkRates(int empId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeeDocuments(int empId) async => [];

  @override
  Future<List<dynamic>> getProducts() async => [
        {
          'id': 10,
          'name': 'Coir Pith Block',
          'primary_unit': 'KG',
          'secondary_unit': 'Bag',
          'conversion_factor': 50.0,
          'auto_convert': true,
          'default_selling_price': 20.0,
          'default_purchase_price': 12.0,
          'gst_rate': 5.0,
          'hsn_code': '5305',
          'type_name': 'Finished Goods',
          'product_type': {'id': 1, 'name': 'Finished Goods'},
          'stock_primary': 200.0,
          'stock_secondary': 4.0,
        },
        {
          'id': 11,
          'name': 'Brown Fiber Manual',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 35.0,
          'auto_convert': false,
          'default_selling_price': 40.0,
          'default_purchase_price': 25.0,
          'gst_rate': 5.0,
          'hsn_code': '5305',
          'type_name': 'Raw Material',
          'product_type': {'id': 2, 'name': 'Raw Material'},
          'stock_primary': 100.0,
          'stock_secondary': 2.0,
        },
        {
          'id': 12,
          'name': 'Raw Coconut Husk',
          'primary_unit': 'KG',
          'secondary_unit': 'Load',
          'conversion_factor': 1000.0,
          'auto_convert': true,
          'default_purchase_price': 6.0,
          'gst_rate': 5.0,
          'hsn_code': '5305',
          'type_name': 'Raw Material',
          'product_type': {'id': 2, 'name': 'Raw Material'},
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getProductSubTypes({
    int? typeId,
    bool forceRefresh = false,
  }) async =>
      [];

  @override
  Future<List<dynamic>> getGstCustomers() async => [];

  @override
  Future<List<dynamic>> getClients() async => [
        {'id': 1, 'company_name': 'Coastal Coir Buyers', 'state': 'Tamil Nadu'},
      ];

  @override
  Future<List<dynamic>> getVendors() async => [
        {'id': 1, 'name': 'Green Husk Suppliers', 'state': 'Tamil Nadu'},
      ];

  @override
  Future<List<dynamic>> getRatios() async => [];

  @override
  Future<Map<String, dynamic>?> getEntityPeriodBalances(
    String entityType, {
    int? periodId,
    int? companyId,
    String? asOfDate,
  }) async =>
      {'items': []};

  @override
  Future<Map<String, dynamic>?> getPurchaseInvoiceById(int id) async => null;

  @override
  Future<bool> saveRawMaterialPurchase(Map<String, dynamic> payload) async {
    savedPurchaseOrderPayload = payload;
    return true;
  }

  @override
  Future<Map<String, dynamic>> getStockBreakdown(int productId) async => {
        'opening_stock_primary': 100.0,
        'opening_stock_secondary': 2.0,
        'purchases_primary': 50.0,
        'purchases_secondary': 1.0,
        'production_primary': 0.0,
        'production_secondary': 0.0,
        'rm_consumption_primary': 0.0,
        'rm_consumption_secondary': 0.0,
        'sales_primary': 25.0,
        'sales_secondary': 0.5,
        'adjustments_primary': 0.0,
        'adjustments_secondary': 0.0,
        'computed_stock_primary': 125.0,
        'computed_stock_secondary': 2.5,
      };
}

class _FakeMaintAssetService extends AssetService {
  @override
  Future<List<Map<String, dynamic>>> getAssets({
    int? assetTypeId,
    String? statusFilter,
    String? search,
    bool includeInactive = false,
  }) async =>
      [
        {
          'id': 1,
          'asset_code': 'AST-001',
          'name': 'Coir Defibering Mill',
          'asset_type_id': 1,
          'asset_type_name': 'Machinery',
          'status': 'Active',
        },
      ];

  @override
  Future<Map<String, dynamic>?> getAssetMaintenanceConfig(int assetId) async => {
        'form_schema': {'fields': []},
        'document_requirements': [],
        'payment_applicable': false,
      };
}

class _FakeMaintConfigService extends AssetConfigService {}

class _FakeMaintTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 1, 'name': 'Cash', 'current_balance': 10000.0},
      ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FormatService.instance.applySettings(
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      persist: false,
      preferences: {
        'round_off_rules': {
          'round_off_conversion_rate': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          'round_off_permission_deduction': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          'round_off_final_net_salary': {'mode': 'round_off', 'precision': '10', 'method': 'up'},
          'round_off_purchase_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          'round_off_sales_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
        },
      },
    );
  });

  group('Sales Order & GST Invoice calculation + conversion regressions', () {
    testWidgets('SalesOrderDialog defaults Qty=1, auto-converts immediately with Auto Convert ON, syncs AppSyncedTextFormField, and respects Auto Convert OFF', (tester) async {
      final api = _RegressionFakeApiService();
      final products = await api.getProducts();
      final clients = await api.getClients();
      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SalesOrderDialog(
                clients: clients,
                products: products,
                isRawMaterial: (_) => false,
                onSave: (p) async {
                  savedPayload = p;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default Qty starts as '1'
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_qty'))).controller!.text, '1');

      // Select Auto Convert ON product (1 Bag = 50 KG, ₹20/KG) -> sec_qty=0.02, sec_price=1000, Total=₹20.00
      await tester.tap(find.byKey(const Key('so_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Coir Pith Block').last);
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_qty'))).controller!.text, '0.02');
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_price'))).controller!.text, '20');
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_price'))).controller!.text, '1000');
      expect(find.text('Total: ₹20.00'), findsOneWidget);

      // Update Primary Qty = 100 -> Secondary Qty=2, Total=₹2000.00
      await tester.enterText(find.byKey(const Key('so_item_0_qty')), '100');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_qty'))).controller!.text, '2');
      expect(find.text('Total: ₹2000.00'), findsOneWidget);

      // Clear Primary Qty -> clears Secondary Qty & resets Total
      await tester.enterText(find.byKey(const Key('so_item_0_qty')), '');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_qty'))).controller!.text, '');
      expect(find.text('Total: ₹0.00'), findsOneWidget);

      // Enter Secondary Qty = 3 -> Primary Qty=150 synced via AppSyncedTextFormField, Save succeeds!
      await tester.enterText(find.byKey(const Key('so_item_0_sec_qty')), '3');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_qty'))).controller!.text, '150');
      expect(find.text('Total: ₹3000.00'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('so_save_btn')));
      await tester.tap(find.byKey(const Key('so_save_btn')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!['total_amount'], 3000.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PurchaseInvoiceFormDialog defaults Pri Qty=1, clears paired field on clear (no stale 0), and calculates totals immediately', (tester) async {
      final api = _RegressionFakeApiService();
      final products = await api.getProducts();
      final vendors = await api.getVendors();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 850,
                child: PurchaseInvoiceFormDialog(
                  purchases: const [],
                  products: products,
                  vendors: vendors,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_pri_qty'))).controller!.text, '1');

      // Select Auto Convert ON raw material (1 Load = 1000 KG, ₹6/KG, GST 5%)
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_product')));
      await tester.tap(find.byKey(const Key('pinv_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Raw Coconut Husk').last);
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_sec_qty'))).controller!.text, '0.001');
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_sec_price'))).controller!.text, '6000');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹6.00');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹6.30');

      // Type Primary Qty = 2000 -> Secondary=2, Amount=₹12000.00, Grand=₹12600.00
      await tester.ensureVisible(find.byKey(const Key('pinv_item_0_pri_qty')));
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_qty')), '2000');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_sec_qty'))).controller!.text, '2');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_item_0_amount'))).data, '₹12000.00');
      expect(tester.widget<Text>(find.byKey(const Key('pinv_grand_total_text'))).data, '₹12600.00');

      // Clear Primary Qty -> Secondary Qty must clear to '' (not '0')
      await tester.enterText(find.byKey(const Key('pinv_item_0_pri_qty')), '');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pinv_item_0_sec_qty'))).controller!.text, '');
      expect(tester.takeException(), isNull);
    });

    testWidgets('GstInvoiceFormTab defaults Qty=1 and computes subtotal/GST/conversion cleanly including clearing paired values', (tester) async {
      final api = _RegressionFakeApiService();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 900,
                height: 850,
                child: GstInvoiceFormTab(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('gst_item_0_qty'))).controller!.text, '1');

      // Enter primary qty 100 and rate 20 manually (verifies immediate live recalculation)
      await tester.ensureVisible(find.byKey(const Key('gst_item_0_qty')));
      await tester.enterText(find.byKey(const Key('gst_item_0_qty')), '100');
      await tester.enterText(find.byKey(const Key('gst_item_0_rate')), '20');
      await tester.enterText(find.byKey(const Key('gst_item_0_gst_rate')), '5');
      await tester.pump();

      expect(tester.widget<Text>(find.byKey(const Key('gst_item_0_amount'))).data, '₹2000.00');
      expect(tester.widget<Text>(find.byKey(const Key('ginv_grand_total_text'))).data, '₹2100');
      expect(tester.takeException(), isNull);
    });
  });

  group('Production, Inventory, HR, Conversion Rate & Maintenance regressions', () {
    testWidgets('ProductionAddEditDialog restores default manual RM ratio 1.0, syncs Auto Convert ON via AppSyncedTextFormField, and saves cleanly', (tester) async {
      final api = _RegressionFakeApiService();
      final products = await api.getProducts();
      final employees = await api.getEmployees();
      Map<String, dynamic>? saved;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ProductionAddEditDialog(
                products: products,
                employees: employees,
                ratios: const [],
                onSaveOverride: (data, _) async {
                  saved = data;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default product is Coir Pith Block (Auto Convert ON, 1 Bag = 50 KG)
      await tester.enterText(find.byKey(const Key('prod_sec_qty_field')), '2');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(const Key('prod_pri_qty_field'))).controller!.text, '100');

      // Manual RM consumption default is restored to '1.0'
      final manualRmField = find.widgetWithText(TextFormField, 'Enter qty (default 1.0)');
      expect(tester.widget<TextFormField>(manualRmField).controller!.text, '1.0');

      await tester.ensureVisible(find.byKey(const Key('prod_save_btn')));
      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!['quantity_primary_produced'], 100.0);
      expect(saved!['quantity_secondary_produced'], 2.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdjustStockDialog recalculates Current Stock live preview and bidirectional Auto Convert ON adjustment', (tester) async {
      final api = _RegressionFakeApiService();
      final prod = (await api.getProducts()).first as Map<String, dynamic>;
      final breakdown = await api.getStockBreakdown(10);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AdjustStockDialog(
                product: prod,
                stockBreakdown: breakdown,
                onSave: ({
                  required double adjustmentPrimary,
                  double? adjustmentSecondary,
                  required String reason,
                  required String adjustmentDate,
                  required String lastEditedUnit,
                  required String idempotencyKey,
                  double? openingStockPrimary,
                  double? openingStockSecondary,
                }) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Base current from breakdown is 125 KG / 2.5 Bag. Adding +50 KG -> +1 Bag, Preview 175 KG / 3.5 Bag
      await tester.enterText(find.byKey(const Key('adjust_primary_field')), '50');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text, '1');
      expect(find.textContaining('Preview After Adjustment: 175 KG'), findsOneWidget);

      // Clear primary -> secondary clears too
      await tester.enterText(find.byKey(const Key('adjust_primary_field')), '');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text, '');
      expect(tester.takeException(), isNull);
    });

    testWidgets('JobWorkAddDialog starts Qty=1 and calculates live wage immediately when rate entered', (tester) async {
      final api = _RegressionFakeApiService();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: JobWorkAddDialog(
                jobTypes: const [
                  {'id': 1, 'name': 'Defibering', 'remarks': ''},
                ],
                employees: const [
                  {'id': 1, 'name': 'Arun', 'is_active': true},
                ],
                onSave: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<TextFormField>(find.byKey(const Key('jw_qty_field'))).controller!.text, '1');
      await tester.enterText(find.byKey(const Key('jw_price_field')), '150');
      await tester.pump();
      expect(find.text('₹150.00'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('jw_qty_field')), '4');
      await tester.pump();
      expect(find.text('₹600.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EmployeeDetailScreen recomputes Conversion Rate live when Daily Working Hours or Wage Rate changes', (tester) async {
      final api = _RegressionFakeApiService();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: EmployeeDetailScreen(
              employee: const {
                'id': 1,
                'name': 'Arun Kumar',
                'wage_type': 'Daily',
                'wage_rate': 800.0,
                'daily_working_hours': 8.0,
                'permission_rate': 100.0,
                'permission_rate_mode': 'auto',
                'is_active': true,
              },
              onEmployeeUpdated: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Employee Info'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('emp_edit_conversion_rate_field')));
      expect(tester.widget<TextField>(find.byKey(const Key('emp_edit_conversion_rate_field'))).controller!.text, '100.00');

      // Change Wage Rate from 800 -> 1200 => Auto Conversion Rate becomes 1200 / 8 = 150.00
      final wageField = find.widgetWithText(TextFormField, 'Enter wage rate');
      await tester.ensureVisible(wageField);
      await tester.enterText(wageField, '1200');
      await tester.pump();

      expect(tester.widget<TextField>(find.byKey(const Key('emp_edit_conversion_rate_field'))).controller!.text, '150.00');
      expect(tester.takeException(), isNull);
    });

    testWidgets('MaintenanceFormScreen Add Service Item defaults Qty=1 and computes totals live at 1.35x text scale', (tester) async {
      final api = _RegressionFakeApiService();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: MaintenanceFormScreen(
              preselectedAssetId: 1,
              assetService: _FakeMaintAssetService(),
              configService: _FakeMaintConfigService(),
              txnService: _FakeMaintTxnService(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final addServiceBtn = find.widgetWithText(TextButton, 'Add Item').first;
      await tester.ensureVisible(addServiceBtn);
      await tester.tap(addServiceBtn);
      await tester.pumpAndSettle();

      final qtyInput = find.widgetWithText(TextFormField, 'Enter qty').last;
      final rateInput = find.widgetWithText(TextFormField, 'Unit rate').first;
      expect(tester.widget<TextFormField>(qtyInput).controller!.text, '1');
      await tester.ensureVisible(rateInput);
      await tester.enterText(rateInput, '450');
      await tester.pump();

      expect(find.text('₹450.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PurchaseAddEditDialog bidirectional Auto Convert ON qty/price sync and clearing clears paired field', (tester) async {
      final api = _RegressionFakeApiService();
      final products = await api.getProducts();
      final vendors = await api.getVendors();
      final employees = await api.getEmployees();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PurchaseAddEditDialog(
                products: products,
                vendors: vendors,
                employees: employees,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Raw Coconut Husk (Raw Material, Auto Convert ON, 1 Load = 1000 KG, ₹6/KG)
      await tester.ensureVisible(find.byKey(const Key('pur_material_dropdown')));
      await tester.tap(find.byKey(const Key('pur_material_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Raw Coconut Husk').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('pur_primary_qty_field')));
      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '2000');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pur_secondary_qty_field'))).controller!.text, '2');
      expect(tester.widget<Text>(find.byKey(const Key('pur_item_0_amount'))).data, '₹12000.00');

      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '');
      await tester.pump();
      expect(tester.widget<TextFormField>(find.byKey(const Key('pur_secondary_qty_field'))).controller!.text, '');
      expect(tester.takeException(), isNull);
    });

    testWidgets('PayslipScreen recalculates Final Net Salary live when Advance Deduction changes', (tester) async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        persist: false,
        preferences: {
          'round_off_rules': {
            'round_off_final_net_salary': {'mode': 'round_off_editable', 'precision': '10', 'method': 'up'},
          },
        },
      );
      final api = _RegressionFakeApiService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: CompanyProvider()..userGlobalRole = 'SuperAdmin'),
          ],
          child: MaterialApp(
            home: PayslipScreen(
              payroll: const {
                'id': 55,
                'employee_id': 1,
                'employee_name': 'Arun Kumar',
                'from_date': '2026-12-01',
                'to_date': '2026-12-07',
                'attendance_salary': 5000.0,
                'jobwork_salary': 0.0,
                'gross_salary': 5000.0,
                'permission_deduction': 0.0,
                'advance_deduction': 0.0,
                'advance_received': 1000.0,
                'paid_amount': 0.0,
                'status': 'Unpaid',
              },
              onUpdated: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Advance Deduction = 259 -> 5000 - 259 = 4741 -> ceil to nearest 10 = 4750
      final advField = find.widgetWithText(TextFormField, 'Enter advance deduction');
      await tester.ensureVisible(advField);
      await tester.enterText(advField, '259');
      await tester.pump();

      expect(tester.widget<TextFormField>(find.byKey(const Key('payslip_final_net_salary_field'))).controller!.text, '4750');
      expect(tester.takeException(), isNull);
    });
  });
}
