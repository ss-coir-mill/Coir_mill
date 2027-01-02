import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';

String _makeJwt(Map<String, dynamic> payload) {
  final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'}))).replaceAll('=', '');
  final body = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
  return '$header.$body.signature';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Exact Independent Dual-Unit Triad Math (Purchases & Sales)', () {
    const tableCases = [
      {'total': 200.0, 'pq': 20.0, 'pp': 10.0, 'sq': 2.0, 'sp': 100.0},
      {'total': 850.0, 'pq': 5.0, 'pp': 170.0, 'sq': 3.0, 'sp': 283.3333},
      {'total': 550.0, 'pq': 10.0, 'pp': 55.0, 'sq': 4.0, 'sp': 137.5},
      {'total': 360.0, 'pq': 2.0, 'pp': 180.0, 'sq': 8.0, 'sp': 45.0},
    ];

    test('Total Price from Primary pair or Secondary pair matches exactly (never summed or cross-multiplied)', () {
      for (final c in tableCases) {
        final totalFromPri = CalculationService.calculateSalesLineAmount(
          primaryQty: c['pq'],
          secondaryQty: c['sq'],
          primaryPrice: c['pp'],
          secondaryPrice: c['sp'],
          conversionFactor: 10,
          hasSecondaryUnit: true,
          autoConvert: false,
          qtySource: 'primary',
          priceSource: 'primary',
        );
        expect(totalFromPri, c['total'], reason: 'Primary pair failed for $c');

        final totalFromSec = CalculationService.calculateSalesLineAmount(
          primaryQty: c['pq'],
          secondaryQty: c['sq'],
          primaryPrice: c['pp'],
          secondaryPrice: c['sp'],
          conversionFactor: 10,
          hasSecondaryUnit: true,
          autoConvert: false,
          qtySource: 'secondary',
          priceSource: 'secondary',
        );
        expect(totalFromSec, closeTo(c['total']!, 0.01), reason: 'Secondary pair failed for $c');
      }
    });

    test('Secondary unit=1, price=10 gives Total=10 even when primary has no complete pair', () {
      final total = CalculationService.calculateSalesLineAmount(
        primaryQty: null,
        secondaryQty: 1,
        primaryPrice: null,
        secondaryPrice: 10,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: false,
        qtySource: 'secondary',
        priceSource: 'secondary',
      );
      expect(total, 10.0);
    });

    test('Unit Prices from Total & Quantities match all 4 mandatory rows when autoConvert is true', () {
      for (final c in tableCases) {
        final res = CalculationService.solveUnitPricesFromTotal(
          totalAmount: c['total']!,
          primaryQty: c['pq'],
          secondaryQty: c['sq'],
          conversionFactor: 10,
          hasSecondaryUnit: true,
          autoConvert: true,
        );
        expect(res.hint, isNull);
        expect(res.primaryPrice, closeTo(c['pp']!, 0.0001), reason: 'pp failed for $c');
        expect(res.secondaryPrice, closeTo(c['sp']!, 0.0001), reason: 'sp failed for $c');
      }
    });

    test('Unit Quantities from Total & Prices match all 4 mandatory rows when autoConvert is true', () {
      for (final c in tableCases) {
        final res = CalculationService.solveQuantitiesFromTotal(
          totalAmount: c['total']!,
          primaryPrice: c['pp'],
          secondaryPrice: c['sp'],
          conversionFactor: 10,
          hasSecondaryUnit: true,
          autoConvert: true,
        );
        expect(res.hint, isNull);
        expect(res.primaryQty, closeTo(c['pq']!, 0.001), reason: 'pq failed for $c');
        expect(res.secondaryQty, closeTo(c['sq']!, 0.001), reason: 'sq failed for $c');
      }
    });

    test('Missing quantity keeps corresponding price blank; missing price keeps corresponding qty blank (autoConvert ON)', () {
      final noPriQty = CalculationService.solveUnitPricesFromTotal(
        totalAmount: 200,
        primaryQty: null,
        secondaryQty: 2,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: true,
      );
      expect(noPriQty.primaryPrice, isNull);
      expect(noPriQty.secondaryPrice, 100.0);

      final noSecQty = CalculationService.solveUnitPricesFromTotal(
        totalAmount: 200,
        primaryQty: 20,
        secondaryQty: null,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: true,
      );
      expect(noSecQty.primaryPrice, 10.0);
      expect(noSecQty.secondaryPrice, isNull);

      final noPriPrice = CalculationService.solveQuantitiesFromTotal(
        totalAmount: 200,
        primaryPrice: null,
        secondaryPrice: 100,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: true,
      );
      expect(noPriPrice.primaryQty, isNull);
      expect(noPriPrice.secondaryQty, 2.0);

      final noSecPrice = CalculationService.solveQuantitiesFromTotal(
        totalAmount: 200,
        primaryPrice: 10,
        secondaryPrice: null,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: true,
      );
      expect(noSecPrice.primaryQty, 20.0);
      expect(noSecPrice.secondaryQty, isNull);
    });

    test('Requirement F: Auto Convert OFF disables all reverse calculations (manual qty/price only)', () {
      final priceRes = CalculationService.solveUnitPricesFromTotal(
        totalAmount: 200,
        primaryQty: 20,
        secondaryQty: 2,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: false,
      );
      expect(priceRes.primaryPrice, isNull);
      expect(priceRes.secondaryPrice, isNull);
      expect(priceRes.hint, isNull);

      final qtyRes = CalculationService.solveQuantitiesFromTotal(
        totalAmount: 200,
        primaryPrice: 10,
        secondaryPrice: 100,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: false,
      );
      expect(qtyRes.primaryQty, isNull);
      expect(qtyRes.secondaryQty, isNull);
      expect(qtyRes.hint, isNull);
    });
  });

  group('JWT validation & fresh install session safety', () {
    test('rejects expired or malformed JWT tokens', () {
      expect(ApiService.isJwtValidAndUnexpired(null), isFalse);
      expect(ApiService.isJwtValidAndUnexpired(''), isFalse);
      expect(ApiService.isJwtValidAndUnexpired('not-a-jwt'), isFalse);

      final expired = _makeJwt({
        'sub': 'admin',
        'exp': DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000,
      });
      expect(ApiService.isJwtValidAndUnexpired(expired), isFalse);

      final valid = _makeJwt({
        'sub': 'operator1',
        'exp': DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      });
      expect(ApiService.isJwtValidAndUnexpired(valid), isTrue);
    });

    test('loadToken clears expired JWT and stale admin/company prefs', () async {
      final expired = _makeJwt({
        'sub': 'admin',
        'exp': DateTime.now().subtract(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000,
      });
      SharedPreferences.setMockInitialValues({
        'jwt_token': expired,
        'is_global_admin': true,
        'user_global_role': 'SUPER_ADMIN',
        'company_id': 1,
      });

      final api = ApiService();
      await api.loadToken();

      expect(api.token, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('jwt_token'), isNull);
      expect(prefs.getBool('is_global_admin'), isNull);
      expect(prefs.getString('user_global_role'), isNull);
      expect(prefs.getInt('company_id'), isNull);
    });

    test('loadToken keeps valid non-expired JWT', () async {
      final valid = _makeJwt({
        'sub': 'cashier',
        'exp': DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      });
      SharedPreferences.setMockInitialValues({'jwt_token': valid});

      final api = ApiService();
      await api.loadToken();

      expect(api.token, equals(valid));
    });
  });

  group('Monthly Employee Conversion Rate & Days Basis', () {
    test('M.C.Muthu (16500, 8.5 hrs) calculates ₹65/hr under default 30_days', () {
      final jan2027 = DateTime(2027, 1, 1);
      final rate30 = CalculationService.computeAutoConversionRate(
        wageType: 'Monthly',
        wageRate: 16500,
        dailyWorkingHours: 8.5,
        referenceDate: jan2027,
        monthlyDaysBasis: '30_days',
        roundOffMode: 'normal',
      );
      expect(rate30, 65.0);

      final rate30Raw = CalculationService.computeAutoConversionRate(
        wageType: 'Monthly',
        wageRate: 16500,
        dailyWorkingHours: 8.5,
        referenceDate: jan2027,
        monthlyDaysBasis: '30_days',
        roundOffMode: 'none',
      );
      expect(rate30Raw, 64.71);
    });

    test('getMonthlySalaryDivisorDays handles all 6 options and falls back to 30_31_days (Feb=30)', () {
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: '30_days'), 30);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 2, basis: '30_days'), 30);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: '31_days'), 31);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: '29_days'), 29);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: '28_days'), 28);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: '30_31_days'), 31);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 2, basis: '30_31_days'), 30);
      expect(CalculationService.getMonthlySalaryDivisorDays(2028, 2, basis: '30_31_days'), 30);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 4, basis: '30_31_days'), 30);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 2, basis: 'calendar_days'), 28);
      expect(CalculationService.getMonthlySalaryDivisorDays(2028, 2, basis: 'calendar_days'), 29);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 1, basis: 'attendance_based'), 31);
      expect(CalculationService.getMonthlySalaryDivisorDays(2027, 2, basis: 'attendance_based'), 30);
    });
  });
}
