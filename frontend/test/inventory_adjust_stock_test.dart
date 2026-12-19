import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/inventory_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';

class _FakeInventoryApiService extends ApiService {
  final List<Map<String, dynamic>> adjustCalls = [];
  List<Map<String, dynamic>> productsData;

  _FakeInventoryApiService({required this.productsData});

  @override
  Future<bool> reconcileStock({bool forceFromBills = false, bool notify = true}) async => true;

  @override
  Future<List<dynamic>> getProducts() async => List<Map<String, dynamic>>.from(productsData);

  @override
  Future<bool> adjustStock(
    int productId,
    double newStockPrimary,
    String reason, {
    double? newStockSecondary,
    double? openingStockPrimary,
    double? openingStockSecondary,
    bool openingOnlyUpdate = false,
    bool allowIndependentSecondary = false,
    String? lastEditedUnit,
    String? idempotencyKey,
  }) async {
    adjustCalls.add({
      'product_id': productId,
      'primary': newStockPrimary,
      'secondary': newStockSecondary,
      'opening_primary': openingStockPrimary,
      'opening_secondary': openingStockSecondary,
      'opening_only_update': openingOnlyUpdate,
      'allow_independent_secondary': allowIndependentSecondary,
      'reason': reason,
      'last_edited_unit': lastEditedUnit,
      'idempotency_key': idempotencyKey,
    });
    for (var i = 0; i < productsData.length; i++) {
      if (productsData[i]['id'] == productId) {
        productsData[i] = {
          ...productsData[i],
          'stock_primary': newStockPrimary,
          if (newStockSecondary != null) 'stock_secondary': newStockSecondary,
          if (openingStockPrimary != null) 'opening_stock_primary': openingStockPrimary,
          if (openingStockSecondary != null) 'opening_stock_secondary': openingStockSecondary,
        };
      }
    }
    return true;
  }
}

Widget _wrapWithDialog({
  Key? dialogKey,
  required Map<String, dynamic> product,
  required AdjustStockSaveCallback onSave,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: AdjustStockDialog(key: dialogKey, product: product, onSave: onSave),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CalculationService inventory conversions', () {
    test('converts Primary <-> Secondary accurately in both directions', () {
      // 1 Primary = 10 Secondary => 1 Secondary = 0.1 Primary
      expect(CalculationService.convertPrimaryToSecondary(5, 0.1), 50.0);
      expect(CalculationService.convertSecondaryToPrimary(30, 0.1), 3.0);
      expect(CalculationService.convertPrimaryToSecondary(8, 0.1), 80.0);
      expect(CalculationService.convertSecondaryToPrimary(75, 0.1), 7.5);

      // 1 Bag = 50 KG => conversion_factor = 50.0
      expect(CalculationService.convertSecondaryToPrimary(3.5, 50.0), 175.0);
      expect(CalculationService.convertPrimaryToSecondary(175.0, 50.0), 3.5);
      expect(CalculationService.convertPrimaryToSecondary(0.0, 50.0), 0.0);
      expect(CalculationService.convertSecondaryToPrimary(0.0, 50.0), 0.0);
    });

    test('validates conversion factor and consistency tolerance', () {
      expect(() => CalculationService.convertPrimaryToSecondary(5, 0), throwsArgumentError);
      expect(() => CalculationService.convertSecondaryToPrimary(5, -2), throwsArgumentError);
      expect(
        CalculationService.areStockQuantitiesConsistent(
          primaryQty: 7.5,
          secondaryQty: 75,
          conversionFactor: 0.1,
        ),
        isTrue,
      );
      expect(
        CalculationService.areStockQuantitiesConsistent(
          primaryQty: 5,
          secondaryQty: 30,
          conversionFactor: 0.1,
        ),
        isFalse,
      );
      expect(CalculationService.formatStockQuantity(50.0000), '50');
      expect(CalculationService.formatStockQuantity(7.5000), '7.5');
      expect(CalculationService.formatStockQuantity(0.1250), '0.125');
      expect(CalculationService.formatStockQuantity(0.0), '0');
    });
  });

  group('AdjustStockDialog bidirectional UI & validation tests', () {
    final tenXProduct = {
      'id': 11,
      'name': 'Coir Bundle',
      'primary_unit': 'Crate',
      'secondary_unit': 'Pack',
      'conversion_factor': 0.1, // 1 Crate = 10 Packs (1 Pack = 0.1 Crate)
      'stock_primary': 2.0,
    };

    testWidgets(
      'supports Primary->Secondary, Secondary->Primary, repeated switching, decimals, and zero without loops',
      (tester) async {
        Map<String, dynamic>? saved;

        await tester.pumpWidget(
          _wrapWithDialog(
            product: tenXProduct,
            onSave: ({
              required double primaryQty,
              double? secondaryQty,
              double? openingPrimaryQty,
              double? openingSecondaryQty,
              required String reason,
              required String lastEditedUnit,
              required String idempotencyKey,
            }) async {
              saved = {
                'primary': primaryQty,
                'secondary': secondaryQty,
                'reason': reason,
                'last_edited_unit': lastEditedUnit,
                'idempotency_key': idempotencyKey,
              };
            },
          ),
        );

        final primaryField = find.byKey(const Key('adjust_primary_field'));
        final secondaryField = find.byKey(const Key('adjust_secondary_field'));
        expect(primaryField, findsOneWidget);
        expect(secondaryField, findsOneWidget);

        // Initial values populated from stock_primary=2.0 -> secondary=20
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '2');
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '20');

        // Scenario 1: Primary = 5 -> Secondary = 50
        await tester.enterText(primaryField, '5');
        await tester.pump();
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '5');
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '50');

        // Scenario 2: Secondary = 30 -> Primary = 3
        await tester.enterText(secondaryField, '30');
        await tester.pump();
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '30');
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '3');

        // Scenario 3: Switch back to Primary = 8 -> Secondary = 80
        await tester.enterText(primaryField, '8');
        await tester.pump();
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '8');
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '80');

        // Scenario 4: Decimal values Secondary = 75 -> Primary = 7.5
        await tester.enterText(secondaryField, '75');
        await tester.pump();
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '75');
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '7.5');

        // Scenario 4b: Fractional Primary = 0.125 -> Secondary = 1.25
        await tester.enterText(primaryField, '0.125');
        await tester.pump();
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '0.125');
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '1.25');

        // Scenario 5: Zero in Primary -> Secondary = 0, and Zero in Secondary -> Primary = 0
        await tester.enterText(primaryField, '0');
        await tester.pump();
        expect(tester.widget<TextFormField>(secondaryField).controller!.text, '0');

        await tester.enterText(secondaryField, '75');
        await tester.pump();
        expect(tester.widget<TextFormField>(primaryField).controller!.text, '7.5');

        // Save final decimal entry and verify payload
        await tester.tap(find.byKey(const Key('adjust_save_button')));
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!['primary'], 7.5);
        expect(saved!['secondary'], 75.0);
        expect(saved!['last_edited_unit'], 'secondary');
      },
    );

    testWidgets('blocks negative quantities and invalid conversion ratio cleanly', (tester) async {
      int saveCount = 0;

      // Negative input validation
      await tester.pumpWidget(
        _wrapWithDialog(
          product: tenXProduct,
          onSave: ({
            required double primaryQty,
            double? secondaryQty,
            double? openingPrimaryQty,
            double? openingSecondaryQty,
            required String reason,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            saveCount++;
          },
        ),
      );

      await tester.enterText(find.byKey(const Key('adjust_primary_field')), '-4');
      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pump();

      expect(find.text('Quantity cannot be negative'), findsOneWidget);
      expect(saveCount, 0);

      // Invalid conversion factor (0.0) with secondary unit configured
      await tester.pumpWidget(
        _wrapWithDialog(
          dialogKey: const ValueKey('invalid_conv_dialog'),
          product: {
            ...tenXProduct,
            'conversion_factor': 0.0,
          },
          onSave: ({
            required double primaryQty,
            double? secondaryQty,
            double? openingPrimaryQty,
            double? openingSecondaryQty,
            required String reason,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            saveCount++;
          },
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pump();

      expect(find.textContaining('Invalid conversion ratio'), findsOneWidget);
      expect(find.textContaining('Invalid product conversion ratio'), findsOneWidget);
      expect(saveCount, 0);
    });

    testWidgets('prevents duplicate Save submissions while request is in progress', (tester) async {
      int callCount = 0;
      await tester.pumpWidget(
        _wrapWithDialog(
          product: tenXProduct,
          onSave: ({
            required double primaryQty,
            double? secondaryQty,
            double? openingPrimaryQty,
            double? openingSecondaryQty,
            required String reason,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            callCount++;
            await Future<void>.delayed(const Duration(milliseconds: 250));
          },
        ),
      );

      await tester.enterText(find.byKey(const Key('adjust_secondary_field')), '75');
      await tester.pump();

      final saveBtn = find.byKey(const Key('adjust_save_button'));
      await tester.tap(saveBtn);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(callCount, 1);
    });

    testWidgets('StockTab lists updated balances in both Primary & Secondary after Adjust Stock save', (tester) async {
      SharedPreferences.setMockInitialValues({'default_inventory_unit': 'Primary'});
      final fakeApi = _FakeInventoryApiService(
        productsData: [
          {
            'id': 21,
            'name': 'Coir Yarn Spool',
            'primary_unit': 'KG',
            'secondary_unit': 'Bag',
            'conversion_factor': 50.0,
            'stock_primary': 100.0,
            'product_type': {'id': 1, 'name': 'Finished Goods'},
          },
        ],
      );
      final cp = CompanyProvider();
      cp.isGlobalAdmin = false;
      await cp.setActiveCompany(fakeApi, {
        'id': 1,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'Manager',
        'permissions': ['inventory.stock.view', 'inventory.adjustments.create'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: fakeApi),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: StockTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('100 KG'), findsOneWidget);
      expect(find.text('2 Bag'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.tune));
      await tester.pumpAndSettle();

      // Enter Secondary = 3.5 Bags -> Primary auto-calculates to 175 KG
      await tester.enterText(find.byKey(const Key('adjust_secondary_field')), '3.5');
      await tester.pump();
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_primary_field'))).controller!.text,
        '175',
      );

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pumpAndSettle();

      expect(fakeApi.adjustCalls.length, 1);
      expect(fakeApi.adjustCalls.first['primary'], 175.0);
      expect(fakeApi.adjustCalls.first['secondary'], 3.5);
      expect(find.text('175 KG'), findsOneWidget);
      expect(find.text('3.5 Bag'), findsOneWidget);
    });

    testWidgets('Opening Stock (Primary & Secondary) updates Current Stock and both remain editable', (tester) async {
      Map<String, dynamic>? saved;
      final manualProduct = {
        'id': 31,
        'name': 'Manual Fibre',
        'primary_unit': 'KG',
        'secondary_unit': 'Bundles',
        'conversion_factor': 30.0,
        'auto_convert': false,
        'opening_stock_primary': 0.0,
        'opening_stock_secondary': 0.0,
        'stock_primary': 10.0,
        'stock_secondary': 1.0,
      };

      await tester.pumpWidget(
        _wrapWithDialog(
          product: manualProduct,
          onSave: ({
            required double primaryQty,
            double? secondaryQty,
            double? openingPrimaryQty,
            double? openingSecondaryQty,
            required String reason,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            saved = {
              'primary': primaryQty,
              'secondary': secondaryQty,
              'opening_primary': openingPrimaryQty,
              'opening_secondary': openingSecondaryQty,
            };
          },
        ),
      );

      final openPri = find.byKey(const Key('adjust_opening_primary_field'));
      final openSec = find.byKey(const Key('adjust_opening_secondary_field'));
      final curPri = find.byKey(const Key('adjust_primary_field'));
      final curSec = find.byKey(const Key('adjust_secondary_field'));

      // Enter Opening Primary = 100 -> Current Primary updates from 10 to 110 cleanly, Opening Secondary stays 0
      await tester.enterText(openPri, '100');
      await tester.pump();
      expect(tester.widget<TextFormField>(curPri).controller!.text, '110');
      expect(tester.widget<TextFormField>(openSec).controller!.text, '0');

      // Enter Opening Secondary = 4 -> Current Secondary updates from 1 to 5, Current Primary stays 110
      await tester.enterText(openSec, '4');
      await tester.pump();
      expect(tester.widget<TextFormField>(curSec).controller!.text, '5');
      expect(tester.widget<TextFormField>(curPri).controller!.text, '110');

      // User can still directly edit Current Stock Secondary independently
      await tester.enterText(curSec, '6');
      await tester.pump();

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!['opening_primary'], 100.0);
      expect(saved!['opening_secondary'], 4.0);
      expect(saved!['primary'], 110.0);
      expect(saved!['secondary'], 6.0);
    });

    testWidgets('uses conversion ratio and stockBreakdown for Current & Opening Secondary when stale', (tester) async {
      final staleAutoProduct = {
        'id': 41,
        'name': 'Coir Bales Auto',
        'primary_unit': 'KG',
        'secondary_unit': 'Bundles',
        'conversion_factor': 25.0,
        'auto_convert': true,
        'opening_stock_primary': 100.0,
        'opening_stock_secondary': 0.0, // stale DB value
        'stock_primary': 500.0,
        'stock_secondary': 0.0, // stale DB value
      };

      await tester.pumpWidget(
        _wrapWithDialog(
          product: staleAutoProduct,
          onSave: ({
            required double primaryQty,
            double? secondaryQty,
            double? openingPrimaryQty,
            double? openingSecondaryQty,
            required String reason,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {},
        ),
      );

      // Opening Secondary = 100 / 25 = 4; Current Secondary = 500 / 25 = 20 (never stale 0!)
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_secondary_field'))).controller!.text,
        '4',
      );
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text,
        '20',
      );
      expect(find.textContaining('20 Bundles'), findsOneWidget);

      // When stockBreakdown provides live Opening + Purchases + Production - Sales (450 KG / 18 Bundles)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdjustStockDialog(
              key: const ValueKey('breakdown_dialog'),
              product: staleAutoProduct,
              stockBreakdown: const {
                'opening_stock_primary': 100.0,
                'opening_stock_secondary': 4.0,
                'purchases_primary': 400.0,
                'production_primary': 50.0,
                'rm_consumption_primary': 25.0,
                'sales_primary': 75.0,
                'computed_stock_primary': 450.0,
                'computed_stock_secondary': 18.0,
                'has_manual_adjustment': false,
              },
              onSave: ({
                required double primaryQty,
                double? secondaryQty,
                double? openingPrimaryQty,
                double? openingSecondaryQty,
                required String reason,
                required String lastEditedUnit,
                required String idempotencyKey,
              }) async {},
            ),
          ),
        ),
      );

      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_primary_field'))).controller!.text,
        '450',
      );
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text,
        '18',
      );
      expect(find.textContaining('18 Bundles'), findsOneWidget);
    });
  });
}
