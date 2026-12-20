import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/widgets/appearance_format_settings_sections.dart';

class _FakeRoundConfigApi extends ApiService {
  Map<String, dynamic>? lastSavedGlobal;

  @override
  Future<List<Map<String, dynamic>>> fetchOrganisations() async => [
        {'id': 1, 'org_name': 'SS Org'},
      ];

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => {
        'global_enforced': true,
        'date_format': 'dd/MM/yyyy',
        'currency_symbol': '₹',
        'currency_code': 'INR',
        'preferences': FormatService.defaultPreferencesMap(),
      };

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
  });
}
