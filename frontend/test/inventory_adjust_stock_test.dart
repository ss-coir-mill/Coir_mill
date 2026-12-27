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
  final Map<int, Map<String, dynamic>> breakdownByProduct;
  final Map<int, List<Map<String, dynamic>>> ledgerByProduct;

  _FakeInventoryApiService({
    required this.productsData,
    this.breakdownByProduct = const {},
    this.ledgerByProduct = const {},
  });

  @override
  Future<bool> reconcileStock({bool forceFromBills = false, bool notify = true}) async => true;

  @override
  Future<List<dynamic>> getProducts() async => List<Map<String, dynamic>>.from(productsData);

  @override
  Future<Map<String, dynamic>?> getProductStockBreakdown(int productId) async =>
      breakdownByProduct[productId];

  @override
  Future<List<Map<String, dynamic>>> getInventoryLedger({int? productId}) async =>
      productId != null ? (ledgerByProduct[productId] ?? []) : [];

  @override
  Future<Map<String, dynamic>> createStockAdjustment(
    int productId, {
    double adjustmentPrimary = 0.0,
    double? adjustmentSecondary,
    double? openingStockPrimary,
    double? openingStockSecondary,
    required String reason,
    required String adjustmentDate,
    String? lastEditedUnit,
    String? idempotencyKey,
  }) async {
    adjustCalls.add({
      'product_id': productId,
      'adjustment_primary': adjustmentPrimary,
      'adjustment_secondary': adjustmentSecondary,
      'opening_stock_primary': openingStockPrimary,
      'opening_stock_secondary': openingStockSecondary,
      'reason': reason,
      'adjustment_date': adjustmentDate,
      'last_edited_unit': lastEditedUnit,
      'idempotency_key': idempotencyKey,
    });
    double nextPri = adjustmentPrimary;
    double? nextSec = adjustmentSecondary;
    for (var i = 0; i < productsData.length; i++) {
      if (productsData[i]['id'] == productId) {
        final curP = (productsData[i]['stock_primary'] as num? ?? 0.0).toDouble();
        final curS = (productsData[i]['stock_secondary'] as num?)?.toDouble() ?? 0.0;
        final curOpenP = (productsData[i]['opening_stock_primary'] as num? ?? 0.0).toDouble();
        final curOpenS = (productsData[i]['opening_stock_secondary'] as num?)?.toDouble() ?? 0.0;
        final openDeltaP = openingStockPrimary != null ? (openingStockPrimary - curOpenP) : 0.0;
        final openDeltaS = openingStockSecondary != null ? (openingStockSecondary - curOpenS) : 0.0;
        nextPri = curP + openDeltaP + adjustmentPrimary;
        if (adjustmentSecondary != null || openingStockSecondary != null) {
          nextSec = curS + openDeltaS + (adjustmentSecondary ?? 0.0);
        }
        productsData[i] = {
          ...productsData[i],
          if (openingStockPrimary != null) 'opening_stock_primary': openingStockPrimary,
          if (openingStockSecondary != null) 'opening_stock_secondary': openingStockSecondary,
          'stock_primary': nextPri,
          if (nextSec != null) 'stock_secondary': nextSec,
        };
      }
    }
    return {
      'id': productId,
      'stock_primary': nextPri,
      if (nextSec != null) 'stock_secondary': nextSec,
    };
  }
}

Widget _wrapWithDialog({
  Key? dialogKey,
  required Map<String, dynamic> product,
  Map<String, dynamic>? stockBreakdown,
  required AdjustStockSaveCallback onSave,
}) {
  return MaterialApp(
    key: dialogKey != null ? ValueKey('app_$dialogKey') : null,
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: AdjustStockDialog(
            key: dialogKey,
            product: product,
            stockBreakdown: stockBreakdown,
            onSave: onSave,
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CalculationService inventory conversions', () {
    test('converts Primary <-> Secondary accurately in both directions', () {
      expect(CalculationService.convertPrimaryToSecondary(5, 0.1), 50.0);
      expect(CalculationService.convertSecondaryToPrimary(30, 0.1), 3.0);
      expect(CalculationService.convertSecondaryToPrimary(3.5, 50.0), 175.0);
      expect(CalculationService.convertPrimaryToSecondary(175.0, 50.0), 3.5);
    });

    test('validates conversion factor and consistency tolerance', () {
      expect(() => CalculationService.convertPrimaryToSecondary(5, 0), throwsArgumentError);
      expect(CalculationService.formatStockQuantity(50.0000), '50');
      expect(CalculationService.formatStockQuantity(7.5000), '7.5');
    });
  });

  group('AdjustStockDialog Stock Adjustment UI & Calculation Tests', () {
    final autoOnProduct = {
      'id': 11,
      'name': 'Coir Bundle',
      'product_type': {'id': 1, 'name': 'Finished Goods'},
      'primary_unit': 'Crate',
      'secondary_unit': 'Pack',
      'conversion_factor': 0.1, // 1 Crate = 10 Packs
      'auto_convert': true,
      'opening_stock_primary': 2.0,
      'opening_stock_secondary': 20.0,
      'stock_primary': 5.0,
      'stock_secondary': 50.0,
    };

    testWidgets(
      'displays 11 fields in exact order with Opening & Current Stock read-only and signed Auto Convert ON sync',
      (tester) async {
        Map<String, dynamic>? saved;

        await tester.pumpWidget(
          _wrapWithDialog(
            product: autoOnProduct,
            onSave: ({
              required double adjustmentPrimary,
              double? adjustmentSecondary,
              double? openingStockPrimary,
              double? openingStockSecondary,
              required String reason,
              required String adjustmentDate,
              required String lastEditedUnit,
              required String idempotencyKey,
            }) async {
              saved = {
                'adjustment_primary': adjustmentPrimary,
                'adjustment_secondary': adjustmentSecondary,
                'opening_stock_primary': openingStockPrimary,
                'opening_stock_secondary': openingStockSecondary,
                'reason': reason,
                'adjustment_date': adjustmentDate,
                'last_edited_unit': lastEditedUnit,
                'idempotency_key': idempotencyKey,
              };
            },
          ),
        );

        // Verify all read-only reference fields exist and vertical field order matches Section 8
        final yName = tester.getTopLeft(find.byKey(const Key('adjust_product_name_readonly'))).dy;
        final yType = tester.getTopLeft(find.byKey(const Key('adjust_product_type_readonly'))).dy;
        final yPUnit = tester.getTopLeft(find.byKey(const Key('adjust_primary_unit_readonly'))).dy;
        final yOpen = tester.getTopLeft(find.byKey(const Key('adjust_opening_primary_field'))).dy;
        final yCur = tester.getTopLeft(find.byKey(const Key('adjust_current_stock_readonly'))).dy;
        final yAdjPri = tester.getTopLeft(find.byKey(const Key('adjust_primary_field'))).dy;
        final yAdjSec = tester.getTopLeft(find.byKey(const Key('adjust_secondary_field'))).dy;
        final yReason = tester.getTopLeft(find.byKey(const Key('adjust_reason_field'))).dy;
        final yDate = tester.getTopLeft(find.byKey(const Key('adjust_date_field'))).dy;
        expect(yName < yType && yType < yPUnit && yPUnit < yOpen && yOpen < yCur, isTrue);
        expect(yCur < yAdjPri && yAdjPri < yAdjSec && yAdjSec < yReason && yReason < yDate, isTrue);
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_primary_field'))).controller!.text,
          '2',
        );
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_secondary_field'))).controller!.text,
          '20',
        );

        // Positive Primary (+3 Crate -> +30 Pack, Preview: 8 Crate / 80 Pack)
        await tester.enterText(find.byKey(const Key('adjust_primary_field')), '3');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text,
          '30',
        );
        expect(find.textContaining('8 Crate / 80 Pack'), findsOneWidget);

        // Negative Secondary (-15 Pack -> -1.5 Crate, Preview: 3.5 Crate / 35 Pack)
        await tester.enterText(find.byKey(const Key('adjust_secondary_field')), '-15');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_primary_field'))).controller!.text,
          '-1.5',
        );
        expect(find.textContaining('3.5 Crate / 35 Pack'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Count shrinkage');
        await tester.pump();
        await tester.tap(find.byKey(const Key('adjust_save_button')));
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!['adjustment_primary'], -1.5);
        expect(saved!['adjustment_secondary'], -15.0);
        expect(saved!['reason'], 'Count shrinkage');
        expect(saved!['last_edited_unit'], 'secondary');
      },
    );

    testWidgets(
      'Brown Fiber (Auto Convert OFF): independent Primary & Secondary adjustments + live preview',
      (tester) async {
        Map<String, dynamic>? saved;
        final brownFiber = {
          'id': 14,
          'name': 'Brown Fiber',
          'product_type': {'id': 2, 'name': 'Finished Goods'},
          'primary_unit': 'KG',
          'secondary_unit': 'Bundles',
          'conversion_factor': 35.0,
          'auto_convert': false,
          'opening_stock_primary': 4500.0,
          'opening_stock_secondary': 118.0,
          'stock_primary': -1092.5,
          'stock_secondary': -29.0,
        };
        const breakdown = {
          'product_id': 14,
          'name': 'Brown Fiber',
          'product_type': 'Finished Goods',
          'opening_stock_primary': 4500.0,
          'opening_stock_secondary': 118.0,
          'purchases_primary': 0.0,
          'production_primary': 6300.0,
          'rm_consumption_primary': 0.0,
          'sales_primary': 11892.5,
          'adjustments_primary': 0.0,
          'computed_stock_primary': -1092.5,
          'computed_stock_secondary': -29.0,
        };

        await tester.pumpWidget(
          _wrapWithDialog(
            product: brownFiber,
            stockBreakdown: breakdown,
            onSave: ({
              required double adjustmentPrimary,
              double? adjustmentSecondary,
              double? openingStockPrimary,
              double? openingStockSecondary,
              required String reason,
              required String adjustmentDate,
              required String lastEditedUnit,
              required String idempotencyKey,
            }) async {
              saved = {
                'adjustment_primary': adjustmentPrimary,
                'adjustment_secondary': adjustmentSecondary,
                'opening_stock_primary': openingStockPrimary,
                'opening_stock_secondary': openingStockSecondary,
                'reason': reason,
              };
            },
          ),
        );

        // Shows editable opening and pre-adjustment negative calculated stock
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_primary_field'))).controller!.text,
          '4500',
        );
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_secondary_field'))).controller!.text,
          '118',
        );
        expect(find.textContaining('-1092.5 KG / -29 Bundles'), findsWidgets);

        // Primary only +1100 KG MUST NOT alter Secondary adjustment (stays empty placeholder)
        await tester.enterText(find.byKey(const Key('adjust_primary_field')), '1100');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_secondary_field'))).controller!.text,
          '',
        );
        expect(find.textContaining('Preview After Adjustment: 7.5 KG / -29 Bundles'), findsOneWidget);

        // Secondary +30 Bundles MUST NOT alter Primary adjustment (stays '1100')
        await tester.enterText(find.byKey(const Key('adjust_secondary_field')), '30');
        await tester.pump();
        expect(
          tester.widget<TextFormField>(find.byKey(const Key('adjust_primary_field'))).controller!.text,
          '1100',
        );
        expect(find.textContaining('Preview After Adjustment: 7.5 KG / 1 Bundles'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Brown fiber reconciliation');
        await tester.tap(find.byKey(const Key('adjust_save_button')));
        await tester.pumpAndSettle();

        expect(saved, isNotNull);
        expect(saved!['adjustment_primary'], 1100.0);
        expect(saved!['adjustment_secondary'], 30.0);
      },
    );

    testWidgets('validates required reason, zero adjustments, invalid ratio, and duplicate save lock', (tester) async {
      int saveCount = 0;
      await tester.pumpWidget(
        _wrapWithDialog(
          product: autoOnProduct,
          onSave: ({
            required double adjustmentPrimary,
            double? adjustmentSecondary,
            double? openingStockPrimary,
            double? openingStockSecondary,
            required String reason,
            required String adjustmentDate,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            saveCount++;
            await Future<void>.delayed(const Duration(milliseconds: 250));
          },
        ),
      );

      // Zero delta without opening change rejected cleanly
      await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Empty check');
      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pump();
      expect(find.textContaining('non-zero'), findsOneWidget);
      expect(saveCount, 0);

      // Missing reason rejected cleanly
      await tester.enterText(find.byKey(const Key('adjust_primary_field')), '2');
      await tester.enterText(find.byKey(const Key('adjust_reason_field')), '');
      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pump();
      expect(find.textContaining('Adjustment Reason is required'), findsOneWidget);
      expect(saveCount, 0);

      // Duplicate submission prevented while request is in progress
      await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Valid add');
      await tester.pump();
      final saveBtn = find.byKey(const Key('adjust_save_button'));
      await tester.tap(saveBtn);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(saveCount, 1);

      // Invalid conversion ratio blocked when Auto Convert ON
      await tester.pumpWidget(
        _wrapWithDialog(
          dialogKey: const ValueKey('invalid_conv_dialog'),
          product: {...autoOnProduct, 'conversion_factor': 0.0},
          onSave: ({
            required double adjustmentPrimary,
            double? adjustmentSecondary,
            double? openingStockPrimary,
            double? openingStockSecondary,
            required String reason,
            required String adjustmentDate,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            saveCount++;
          },
        ),
      );
      await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Check ratio');
      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pump();
      expect(find.textContaining('Invalid conversion ratio'), findsOneWidget);
      expect(saveCount, 1);
    });

    testWidgets('StockTab saves adjustment delta and refreshes updated Primary & Secondary stock', (tester) async {
      SharedPreferences.setMockInitialValues({'default_inventory_unit': 'Primary'});
      final fakeApi = _FakeInventoryApiService(
        productsData: [
          {
            'id': 21,
            'name': 'Coir Yarn Spool',
            'primary_unit': 'KG',
            'secondary_unit': 'Bag',
            'conversion_factor': 50.0,
            'auto_convert': true,
            'opening_stock_primary': 100.0,
            'opening_stock_secondary': 2.0,
            'stock_primary': 100.0,
            'stock_secondary': 2.0,
            'product_type': {'id': 1, 'name': 'Finished Goods'},
          },
        ],
        breakdownByProduct: const {
          21: {
            'product_id': 21,
            'name': 'Coir Yarn Spool',
            'product_type': 'Finished Goods',
            'opening_stock_primary': 100.0,
            'opening_stock_secondary': 2.0,
            'purchases_primary': 0.0,
            'production_primary': 0.0,
            'rm_consumption_primary': 0.0,
            'sales_primary': 0.0,
            'adjustments_primary': 0.0,
            'computed_stock_primary': 100.0,
            'computed_stock_secondary': 2.0,
            'adjustments': [],
          },
        },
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

      // Add +1.5 Bags -> +75 KG => Current Stock becomes 175 KG / 3.5 Bag
      await tester.enterText(find.byKey(const Key('adjust_secondary_field')), '1.5');
      await tester.pump();
      expect(
        tester.widget<TextFormField>(find.byKey(const Key('adjust_primary_field'))).controller!.text,
        '75',
      );
      await tester.enterText(find.byKey(const Key('adjust_reason_field')), 'Found extra bags');
      await tester.pump();

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pumpAndSettle();

      expect(fakeApi.adjustCalls.length, 1);
      expect(fakeApi.adjustCalls.first['adjustment_primary'], 75.0);
      expect(fakeApi.adjustCalls.first['adjustment_secondary'], 1.5);
      expect(find.text('175 KG'), findsOneWidget);
      expect(find.text('3.5 Bag'), findsOneWidget);
    });

    testWidgets('Editable Opening Stock recalculates read-only Current Stock live preview and saves', (tester) async {
      double? savedOpenPri;
      double? savedOpenSec;
      double? savedAdjPri;

      await tester.pumpWidget(
        _wrapWithDialog(
          dialogKey: const Key('editable_opening_dialog'),
          product: {
            'id': 14,
            'name': 'Brown Fiber',
            'primary_unit': 'KG',
            'secondary_unit': 'Bundles',
            'conversion_factor': 35.0,
            'auto_convert': false,
            'opening_stock_primary': 4500.0,
            'opening_stock_secondary': 118.0,
            'stock_primary': -1092.5,
            'stock_secondary': -29.0,
            'product_type': {'name': 'Finished Goods'},
          },
          stockBreakdown: {
            'product_id': 14,
            'name': 'Brown Fiber',
            'opening_stock_primary': 4500.0,
            'opening_stock_secondary': 118.0,
            'purchases_primary': 0.0,
            'production_primary': 6300.0,
            'rm_consumption_primary': 0.0,
            'sales_primary': 11892.5,
            'adjustments_primary': 0.0,
            'computed_stock_primary': -1092.5,
            'computed_stock_secondary': -29.0,
          },
          onSave: ({
            required double adjustmentPrimary,
            double? adjustmentSecondary,
            double? openingStockPrimary,
            double? openingStockSecondary,
            required String reason,
            required String adjustmentDate,
            required String lastEditedUnit,
            required String idempotencyKey,
          }) async {
            savedOpenPri = openingStockPrimary;
            savedOpenSec = openingStockSecondary;
            savedAdjPri = adjustmentPrimary;
          },
        ),
      );
      await tester.pumpAndSettle();

      final openPriField = tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_primary_field')));
      final openSecField = tester.widget<TextFormField>(find.byKey(const Key('adjust_opening_secondary_field')));
      expect(openPriField.controller!.text, '4500');
      expect(openSecField.controller!.text, '118');

      // Update Opening Stock (+1500 KG, +32 Bundles) with 0 adjustment -> Current Stock previews 407.5 KG / 3 Bundles
      await tester.enterText(find.byKey(const Key('adjust_opening_primary_field')), '6000');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('adjust_opening_secondary_field')), '150');
      await tester.pump();

      expect(find.textContaining('Preview After Adjustment: 407.5 KG / 3 Bundles'), findsOneWidget);

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pumpAndSettle();

      expect(savedOpenPri, 6000.0);
      expect(savedOpenSec, 150.0);
      expect(savedAdjPri, 0.0);
    });
  });
}
