import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/screens/sales_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/widgets/appearance_format_settings_sections.dart';

class _FakeRoundConfigApi extends ApiService {
  Map<String, dynamic>? lastSavedGlobal;
  Map<String, dynamic> globalConfigResponse = {
    'global_enforced': true,
    'date_format': 'dd/MM/yyyy',
    'currency_symbol': '₹',
    'currency_code': 'INR',
    'preferences': FormatService.defaultPreferencesMap(),
  };
  Map<String, dynamic> orgConfigResponse = {
    'global_enforced': false,
    'date_format': 'dd/MM/yyyy',
    'currency_symbol': '₹',
    'currency_code': 'INR',
    'preferences': FormatService.defaultPreferencesMap(),
  };
  bool mockHasToken = true;
  Map<String, dynamic>? lastPayrollPaymentCall;

  @override
  Future<bool> hasToken() async => mockHasToken;

  @override
  Future<List<Map<String, dynamic>>> fetchOrganisations() async => [
        {'id': 1, 'org_name': 'SS Org'},
      ];

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => globalConfigResponse;

  @override
  Future<Map<String, dynamic>> getOrganizationFormatSettings(int orgId) async => orgConfigResponse;

  @override
  Future<List<Map<String, dynamic>>> getProductSubTypes({int? typeId, bool forceRefresh = false}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getPayrollDetail(int payrollId) async => [];

  @override
  Future<Map<String, dynamic>> getPayrollDeductionBreakdown(int payrollId) async => {};

  @override
  Future<double> getEmployeeAdvanceBalanceTillDate(int employeeId, String toDate) async => 0.0;

  @override
  Future<Map<String, dynamic>> getHrScheduleSettings() async => {
        'std_hours_per_day': 8.0,
        'working_days_per_week': 6.0,
        'weekly_off_days_str': 'Sunday',
      };

  @override
  Future<List<Map<String, dynamic>>> getEmployeeAccountHistory(int employeeId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getEmployeePayrolls(int employeeId) async => [];

  @override
  Future<double> getEmployeeAdvanceBalance(int employeeId) async => 0.0;

  @override
  Future<Map<String, dynamic>?> getEmployeeAdvanceLedger(int employeeId, {int? periodId, String? toDate}) async => {
        'current_advance_balance': 0.0,
      };

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async => [
        {'id': 10, 'name': 'Cash Drawer', 'status': 'Active'},
      ];

  @override
  Future<bool> updatePayrollPayment(
    int payrollId,
    double newAdvanceDeduction,
    double newPaidAmount,
    String date, {
    String? paymentAccount,
    String? paymentMode,
    List<Map<String, dynamic>>? paymentSplits,
    int? accountId,
    bool forcePaidWhenZeroBalance = false,
    String? remarks,
    double? netSalary,
    double? permissionDeduction,
  }) async {
    lastPayrollPaymentCall = {
      'payrollId': payrollId,
      'advanceDeduction': newAdvanceDeduction,
      'paidAmount': newPaidAmount,
      'netSalary': netSalary,
      'permissionDeduction': permissionDeduction,
    };
    return true;
  }

  @override
  Future<Map<String, dynamic>> updateGlobalFormatSettings({
    String? dateFormat,
    String? currencySymbol,
    String? currencyCode,
    Map<String, dynamic>? preferences,
    bool resetToDefault = false,
  }) async {
    lastSavedGlobal = {
      'date_format': dateFormat ?? 'dd/MM/yyyy',
      'currency_symbol': currencySymbol ?? '₹',
      'currency_code': currencyCode ?? 'INR',
      'preferences': preferences ?? FormatService.defaultPreferencesMap(),
    };
    return {
      'global_enforced': true,
      ...lastSavedGlobal!,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FormatService.instance.applySettings(
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      preferences: FormatService.defaultPreferencesMap(),
      globalEnforced: false,
      persist: false,
    );
  });

  group('CalculationService Global Round-Off modes', () {
    test('applyRoundOff handles all 8 modes deterministically', () {
      expect(CalculationService.applyRoundOff(123.74, 'none'), 123.74);
      expect(CalculationService.applyRoundOff(123.74, 'editable'), 123.74);
      expect(CalculationService.applyRoundOff(12.49, 'normal'), 12.0);
      expect(CalculationService.applyRoundOff(12.50, 'normal'), 13.0);
      expect(CalculationService.applyRoundOff(12.01, 'ceiling'), 13.0);
      expect(CalculationService.applyRoundOff(12.99, 'floor'), 12.0);
      expect(CalculationService.applyRoundOff(-12.01, 'floor'), -13.0);
      expect(CalculationService.applyRoundOff(12.49, 'nearest_5'), 10.0);
      expect(CalculationService.applyRoundOff(12.50, 'nearest_5'), 15.0);
      expect(CalculationService.applyRoundOff(14.99, 'nearest_10'), 10.0);
      expect(CalculationService.applyRoundOff(15.00, 'nearest_10'), 20.0);
      // Both 5s & 10s uses single-pass combined grid without sequential double rounding
      expect(
        CalculationService.applyRoundOff(12.49, {'mode': 'round_off', 'precision': '5_10', 'method': 'normal'}),
        10.0,
      );
      expect(
        CalculationService.applyRoundOff(12.50, {'mode': 'round_off', 'precision': '5_10', 'method': 'normal'}),
        15.0,
      );
      expect(
        CalculationService.applyRoundOff(12.01, {'mode': 'round_off_editable', 'precision': '5_10', 'method': 'up'}),
        15.0,
      );
      expect(
        CalculationService.applyRoundOff(14.99, {'mode': 'round_off', 'precision': '5_10', 'method': 'down'}),
        10.0,
      );
      expect(
        CalculationService.applyRoundOff(12341.0, {'mode': 'round_off_editable', 'precision': '10', 'method': 'up'}),
        12350.0,
      );
    });

    test('Purchase & Sales invoice totals follow configured round-off modes including Editable', () {
      // Subtotal 1247.50, Buyer Freight 0, GST 0 -> raw_total = 1247.50
      final purNone = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 1247.50,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: 'none',
      );
      expect(purNone['grand_total'], 1247.50);
      expect(purNone['round_off'], 0.0);

      final pur510 = CalculationService.calculatePurchaseInvoiceSummary(
        subtotal: 1247.50,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: {'mode': 'round_off', 'precision': '5_10', 'method': 'normal'},
      );
      expect(pur510['grand_total'], 1250.0);
      expect(pur510['round_off'], 2.50);

      final salesRoundEditableDefault = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 1241.10,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: {'mode': 'round_off_editable', 'precision': '10', 'method': 'up'},
      );
      expect(salesRoundEditableDefault['grand_total'], 1250.0);
      expect(salesRoundEditableDefault['round_off'], 8.90);

      final salesRoundEditableManual = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 1241.10,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: {'mode': 'round_off_editable', 'precision': '10', 'method': 'up'},
        manualGrandTotal: 1255.0,
      );
      expect(salesRoundEditableManual['grand_total'], 1255.0);
      expect(salesRoundEditableManual['round_off'], 13.90);

      final salesCeil = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 1241.10,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: 'ceiling',
      );
      expect(salesCeil['grand_total'], 1242.0);
      expect(salesCeil['round_off'], 0.90);

      final salesEditable = CalculationService.calculateSalesInvoiceSummary(
        subtotal: 1241.10,
        loadingCharges: 0,
        freightCharges: 0,
        freightPaidBy: 'None',
        itemCgst: 0,
        itemSgst: 0,
        itemIgst: 0,
        roundOffMode: 'editable',
        manualGrandTotal: 1255.0,
      );
      expect(salesEditable['grand_total'], 1255.0);
      expect(salesEditable['round_off'], 13.90);
    });

    test('Conversion rate uses FormatService conversionRateRoundOff dynamically', () async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          ...FormatService.defaultPreferencesMap(),
          'round_off_conversion_rate': 'nearest_5',
        },
        persist: false,
      );
      // 995 / 8 = 124.375 -> nearest_5 = 125.0
      final rate5 = CalculationService.computeAutoConversionRate(
        wageType: 'Daily',
        wageRate: 995.0,
        dailyWorkingHours: 8.0,
      );
      expect(rate5, 125.0);

      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          ...FormatService.defaultPreferencesMap(),
          'round_off_conversion_rate': 'none',
        },
        persist: false,
      );
      // 995 / 8 = 124.375 -> 2 decimals = 124.38
      final rateExact = CalculationService.computeAutoConversionRate(
        wageType: 'Daily',
        wageRate: 995.0,
        dailyWorkingHours: 8.0,
      );
      expect(rateExact, 124.38);
    });
  });

  group('FormatSettingsPanel & Config Screen UI Tests', () {
    testWidgets('Settings & Config displays Job Work Types under HR & Payroll (not Product)', (tester) async {
      final api = _FakeRoundConfigApi();
      final cp = CompanyProvider()..isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: ConfigScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Job Types'), findsNothing);
      await tester.scrollUntilVisible(find.text('HR & Payroll'), 300);
      await tester.pumpAndSettle();
      expect(find.text('HR & Payroll'), findsOneWidget);
      await tester.tap(find.text('HR & Payroll'));
      await tester.pumpAndSettle();
      expect(find.text('Job Work Types'), findsOneWidget);
    });

    testWidgets('FormatSettingsPanel exposes Round-Off Settings section and saves all 5 rules', (tester) async {
      final api = _FakeRoundConfigApi();
      final cp = CompanyProvider()
        ..isGlobalAdmin = true
        ..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: FormatSettingsPanel()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Round-Off Settings'), findsOneWidget);
      await tester.ensureVisible(find.text('Round-Off Settings'));
      await tester.tap(find.text('Round-Off Settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('round_off_mode_round_off_conversion_rate')));
      expect(find.byKey(const ValueKey('round_off_mode_round_off_conversion_rate')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_mode_round_off_permission_deduction')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_mode_round_off_final_net_salary')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_mode_round_off_purchase_total')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_mode_round_off_sales_total')), findsOneWidget);

      // Precision & Method appear when rounding enabled (`conversion_rate` = round_off)
      // and stay hidden when mode is `none` (`permission_deduction`) or `editable` (`final_net_salary`)
      expect(find.byKey(const ValueKey('round_off_precision_round_off_conversion_rate')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_method_round_off_conversion_rate')), findsOneWidget);
      expect(find.byKey(const ValueKey('round_off_precision_round_off_permission_deduction')), findsNothing);
      expect(find.byKey(const ValueKey('round_off_precision_round_off_final_net_salary')), findsNothing);
      expect(find.byKey(const ValueKey('round_off_preview_round_off_conversion_rate')), findsOneWidget);

      // Save Format Settings
      await tester.ensureVisible(find.text('Save Format Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Format Settings'));
      await tester.pumpAndSettle();
      expect(api.lastSavedGlobal, isNotNull);
      expect(api.lastSavedGlobal!['preferences']['round_off_conversion_rate'], 'normal');
      expect(api.lastSavedGlobal!['preferences']['round_off_final_net_salary'], 'editable');
      expect(
        api.lastSavedGlobal!['preferences']['round_off_rules']['round_off_conversion_rate'],
        {'mode': 'round_off', 'precision': '1', 'method': 'normal'},
      );
    });

    test('CompanyProvider syncActiveFormatSettings refreshes round-off rules when api.token is null and org cache is stale', () async {
      final api = _FakeRoundConfigApi();
      // api.token is intentionally null (simulating cold startup / login before token field set)
      expect(api.token, isNull);
      api.globalConfigResponse = {
        'global_enforced': false,
        'date_format': 'dd/MM/yyyy',
        'currency_symbol': '₹',
        'currency_code': 'INR',
        'preferences': FormatService.defaultPreferencesMap(),
      };
      api.orgConfigResponse = {
        'global_enforced': false,
        'date_format': 'dd/MM/yyyy',
        'currency_symbol': '₹',
        'currency_code': 'INR',
        'preferences': {
          'round_off_rules': {
            'round_off_purchase_total': {'mode': 'round_off', 'precision': '10', 'method': 'up'},
            'round_off_sales_total': {'mode': 'round_off', 'precision': '5', 'method': 'down'},
          },
        },
      };

      final cp = CompanyProvider()
        ..currentOrgId = 1
        ..availableOrganisations = [
          {
            'id': 1,
            'org_name': 'SS Org',
            'date_format': 'dd/MM/yyyy',
            'currency_symbol': '₹',
            'currency_code': 'INR',
            'format_preferences': {
              'round_off_rules': {
                'round_off_purchase_total': {'mode': 'none', 'precision': '1', 'method': 'normal'},
              },
            },
          }
        ];

      await cp.syncActiveFormatSettings(api);
      expect(FormatService.purchaseTotalRoundOffRule['precision'], '10');
      expect(FormatService.purchaseTotalRoundOffRule['method'], 'up');
      expect(FormatService.salesTotalRoundOffRule['precision'], '5');
      expect(FormatService.salesTotalRoundOffRule['method'], 'down');
    });

    test('resolvePayrollDisplayTotals avoids double rounding on Unpaid and preserves Paid/manual records', () async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'round_off_rules': {
            'round_off_permission_deduction': {'mode': 'round_off', 'precision': '5', 'method': 'down'},
            'round_off_final_net_salary': {'mode': 'round_off', 'precision': '10', 'method': 'up'},
          },
        },
      );

      final unpaid = {
        'status': 'Unpaid',
        'gross_salary': 960.0, // Already had old perm 40 deducted
        'attendance_salary': 960.0,
        'jobwork_salary': 0.0,
        'permission_deduction': 40.0,
        'advance_deduction': 0.0,
        'net_salary': 960.0,
        'calculation_breakdown': {
          'attendance_salary_is_final_payable': true,
          'base_wage': 1000.0,
          'raw_permission_deduction': 33.0,
          'auto_permission_deduction': 40.0,
          'auto_net_salary': 960.0,
          'manual_permission_deduction_override': false,
          'manual_net_salary_override': false,
        },
      };
      final resUnpaid = CalculationService.resolvePayrollDisplayTotals(unpaid);
      expect(resUnpaid['pre_deduction_gross'], 1000.0);
      expect(resUnpaid['permission_deduction'], 30.0); // 33 floor 5 = 30
      expect(resUnpaid['final_net_salary'], 970.0); // 1000 - 30 = 970

      final paid = {
        ...unpaid,
        'status': 'Paid',
      };
      final resPaid = CalculationService.resolvePayrollDisplayTotals(paid);
      expect(resPaid['permission_deduction'], 40.0);
      expect(resPaid['final_net_salary'], 960.0);
    });

    testWidgets('PurchaseAddEditDialog applies purchase round-off rule and Editable override cleanly', (tester) async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'round_off_rules': {
            'round_off_purchase_total': {'mode': 'round_off_editable', 'precision': '10', 'method': 'up'},
          },
        },
      );

      final api = _FakeRoundConfigApi();
      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(
        Provider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: Scaffold(
              body: PurchaseAddEditDialog(
                products: const [
                  {
                    'id': 1,
                    'name': 'Raw Husk',
                    'type_name': 'Raw Material',
                    'product_type': {'id': 2, 'name': 'Raw Material'},
                    'primary_unit': 'KG',
                    'default_purchase_price': 101.0,
                  }
                ],
                vendors: const [
                  {'id': 1, 'name': 'Vendor A'}
                ],
                employees: const [
                  {'id': 1, 'name': 'Emp A'}
                ],
                onSaveOverride: (data, _) async {
                  savedPayload = data;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '10.02');
      await tester.pumpAndSettle();
      // 10.02 * 101 = 1012.02 -> ceil 10 = 1020.00
      expect(find.byKey(const Key('pur_total_text')), findsOneWidget);
      final Text totText = tester.widget(find.byKey(const Key('pur_total_text')));
      expect(totText.data, '₹1020.00');

      // Override in Editable field
      await tester.enterText(find.byKey(const Key('pur_total_editable')), '1015');
      await tester.pumpAndSettle();
      final Text overriddenText = tester.widget(find.byKey(const Key('pur_total_text')));
      expect(overriddenText.data, '₹1015.00');

      // Changing quantity clears manual override and recalculates auto total
      await tester.enterText(find.byKey(const Key('pur_primary_qty_field')), '10.01');
      await tester.pumpAndSettle();
      final Text recalcText = tester.widget(find.byKey(const Key('pur_total_text')));
      expect(recalcText.data, '₹1020.00');

      await tester.tap(find.byKey(const Key('pur_save_btn')));
      await tester.pumpAndSettle();
      expect(savedPayload?['cost'], 1020.0);
    });

    testWidgets('SalesOrderDialog applies sales round-off rule and Editable override cleanly', (tester) async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'round_off_rules': {
            'round_off_sales_total': {'mode': 'round_off_editable', 'precision': '5', 'method': 'normal'},
          },
        },
      );

      final api = _FakeRoundConfigApi();
      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(
        Provider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: Scaffold(
              body: SalesOrderDialog(
                clients: const [
                  {'id': 1, 'company_name': 'Client A'}
                ],
                products: const [
                  {
                    'id': 2,
                    'name': 'Brown Fiber',
                    'product_type': {'is_raw_material': false},
                    'primary_unit': 'KG',
                    'default_selling_price': 102.3,
                  }
                ],
                isRawMaterial: (_) => false,
                onSave: (data) async {
                  savedPayload = data;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('so_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Brown Fiber').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('so_item_0_qty')), '10');
      await tester.pumpAndSettle();
      // 10 * 102.3 = 1023.0 -> nearest 5 normal = 1025.00
      final Text soTot = tester.widget(find.byKey(const Key('so_total_text')));
      expect(soTot.data, 'Total: ₹1025.00');

      await tester.tap(find.byKey(const Key('so_save_btn')));
      await tester.pumpAndSettle();
      expect(savedPayload?['total_amount'], 1025.0);
    });

    testWidgets('PayslipScreen helper text reflects None mode and uses raw_permission_deduction', (tester) async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'round_off_rules': {
            'round_off_permission_deduction': {'mode': 'none', 'precision': '1', 'method': 'normal'},
            'round_off_final_net_salary': {'mode': 'none', 'precision': '1', 'method': 'normal'},
          },
        },
      );

      final api = _FakeRoundConfigApi();
      await tester.pumpWidget(
        Provider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: PayslipScreen(
              payroll: const {
                'id': 501,
                'employee_id': 1,
                'employee_name': 'Worker A',
                'from_date': '2026-08-01',
                'to_date': '2026-08-01',
                'wage_type': 'Daily',
                'gross_salary': 960.0,
                'attendance_salary': 960.0,
                'jobwork_salary': 0.0,
                'permission_deduction': 40.0,
                'advance_deduction': 0.0,
                'paid_amount': 0.0,
                'net_salary': 960.0,
                'status': 'Unpaid',
                'calculation_breakdown': {
                  'attendance_salary_is_final_payable': true,
                  'base_wage': 1000.0,
                  'raw_permission_deduction': 33.0,
                  'manual_permission_deduction_override': false,
                  'manual_net_salary_override': false,
                },
              },
              onUpdated: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mode=none must show "Round-Off: None", NOT "Auto-rounded"
      expect(find.textContaining('Round-Off: None'), findsOneWidget);
      expect(find.textContaining('Auto-rounded'), findsNothing);
      final TextFormField netField = tester.widget(find.byKey(const Key('payslip_final_net_salary_field')));
      // Raw perm 33 with mode=none -> 1000 - 33 = 967!
      expect(netField.controller?.text, '967');
    });

    testWidgets('EmployeeDetailScreen enforces 5s Up auto rounding and locks Conversion Rate when mode is round_off', (tester) async {
      await FormatService.instance.applySettings(
        dateFormat: 'dd/MM/yyyy',
        currencySymbol: '₹',
        currencyCode: 'INR',
        preferences: {
          'round_off_rules': {
            'round_off_conversion_rate': {'mode': 'round_off', 'precision': '5', 'method': 'up'},
          },
        },
      );

      final api = _FakeRoundConfigApi();
      final cp = CompanyProvider()
        ..isGlobalAdmin = true
        ..userGlobalRole = 'SuperAdmin';

      // 400 / 8.5 = 47.0588 -> Always Round Up to 5s = 50.00 (never down to 45)
      // 16500 / 27 / 8.5 = 71.895 -> Always Round Up to 5s = 75.00 (never down to 70)
      expect(
        CalculationService.computeAutoConversionRate(
          wageType: 'Daily',
          wageRate: 400.0,
          dailyWorkingHours: 8.5,
        ),
        50.0,
      );
      expect(
        CalculationService.computeAutoConversionRate(
          wageType: 'Monthly',
          wageRate: 16500.0,
          dailyWorkingHours: 8.5,
          workingDaysPerWeek: 6.0,
          referenceDate: DateTime(2026, 12, 21),
          weeklyOffDaysStr: 'Sunday',
        ),
        75.0,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: EmployeeDetailScreen(
              employee: const {
                'id': 88929,
                'name': 'M.C.Muthu',
                'wage_type': 'Monthly',
                'wage_rate': 16500.0,
                'daily_working_hours': 8.5,
                'permission_rate_mode': 'auto',
                'permission_rate': 72.0,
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

      final TextField convField = tester.widget(find.byKey(const Key('emp_edit_conversion_rate_field')));
      expect(convField.readOnly, isTrue);
      expect(convField.controller?.text, '75.00');
      expect(find.text('Set ₹0'), findsNothing);
    });
  });
}
