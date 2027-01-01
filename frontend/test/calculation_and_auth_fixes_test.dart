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

  group('Issue 1: Primary/Secondary Quantity & Price Calculation', () {
    test('does not cross-multiply when autoConvert is false', () {
      // Primary qty=20 @ ₹10 (=200) + Secondary qty=2 @ ₹100 (=200) => ₹400
      final total = CalculationService.calculateSalesLineAmount(
        primaryQty: 20,
        secondaryQty: 2,
        primaryPrice: 10,
        secondaryPrice: 100,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: false,
      );
      expect(total, 400.0);
    });

    test('preserves equivalent unit calculation when autoConvert is true', () {
      final total = CalculationService.calculateSalesLineAmount(
        primaryQty: 20,
        secondaryQty: 2,
        primaryPrice: 10,
        secondaryPrice: 100,
        conversionFactor: 10,
        hasSecondaryUnit: true,
        autoConvert: true,
      );
      expect(total, 200.0);
    });

    test('Direction A: solves prices from primary qty, secondary qty, and total', () {
      final prices = CalculationService.solveDualUnitPricesFromTotal(
        total: 400,
        primaryQty: 20,
        secondaryQty: 2,
        conversionFactor: 10,
        autoConvert: false,
      );
      expect(prices, isNotNull);
      expect(prices!['primary_price'], closeTo(10.0, 0.001));
      expect(prices['secondary_price'], closeTo(100.0, 0.001));
    });

    test('Direction B: solves quantities from primary price, secondary price, and total', () {
      final qtys = CalculationService.solveDualUnitQuantitiesFromTotal(
        total: 250,
        primaryPrice: 10,
        secondaryPrice: 100,
        conversionFactor: 10,
        autoConvert: false,
      );
      expect(qtys, isNotNull);
      expect(qtys!['secondary_qty'], 2.0);
      expect(qtys['primary_qty'], 5.0);
    });

    test('returns null when inputs are insufficient', () {
      expect(
        CalculationService.solveDualUnitPricesFromTotal(
          total: 100,
          primaryQty: 0,
          secondaryQty: 0,
        ),
        isNull,
      );
      expect(
        CalculationService.solveDualUnitQuantitiesFromTotal(
          total: 100,
          primaryPrice: 0,
          secondaryPrice: 0,
        ),
        isNull,
      );
    });
  });

  group('Issue 4: JWT validation & fresh install session safety', () {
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
}
