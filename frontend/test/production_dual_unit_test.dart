import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/production_tab.dart';
import 'package:frontend/services/api_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeProductionApi extends ApiService {
  final List<Map<String, dynamic>> mockProducts;
  final List<Map<String, dynamic>> mockEmployees;
  final List<Map<String, dynamic>> mockEntries;

  _FakeProductionApi({
    required this.mockProducts,
    required this.mockEmployees,
    required this.mockEntries,
  });

  @override
  Future<List<dynamic>> getProducts() async => mockProducts;

  @override
  Future<List<dynamic>> getEmployees() async => mockEmployees;

  @override
  Future<List<dynamic>> getProductionEntries({int? productId}) async => mockEntries;

  @override
  Future<List<dynamic>> getRatios() async => [];
}

void main() {
  final employees = <Map<String, dynamic>>[
    {'id': 1, 'name': 'Operator 1'},
  ];

  final products = <Map<String, dynamic>>[
    {
      'id': 10,
      'name': 'Brown Fiber Manual',
      'primary_unit': 'KG',
      'secondary_unit': 'Bundles',
      'conversion_factor': 35.0,
      'auto_convert': false,
      'product_type': {'id': 1, 'name': 'Finished Goods'},
      'stock_primary': 100.0,
      'stock_secondary': 2.0,
    },
    {
      'id': 11,
      'name': 'Yarn Auto',
      'primary_unit': 'KG',
      'secondary_unit': 'Bundles',
      'conversion_factor': 35.0,
      'auto_convert': true,
      'product_type': {'id': 1, 'name': 'Finished Goods'},
      'stock_primary': 70.0,
      'stock_secondary': 2.0,
    },
    {
      'id': 20,
      'name': 'Raw Husk',
      'primary_unit': 'KG',
      'product_type': {'id': 2, 'name': 'Raw Material'},
      'stock_primary': 500.0,
    },
  ];

  group('ProductionAddEditDialog Primary / Secondary Auto Convert ON & OFF', () {
    testWidgets('Auto Convert OFF lets user enter Primary and Secondary independently without overwriting each other', (tester) async {
      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductionAddEditDialog(
              products: products,
              employees: employees,
              ratios: const [],
              onSaveOverride: (data, _) async {
                savedPayload = data;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Manual Primary & Secondary (Auto Convert OFF)'), findsOneWidget);

      final priFinder = find.byKey(const Key('prod_pri_qty_field'));
      final secFinder = find.byKey(const Key('prod_sec_qty_field'));

      // Enter Primary=120 -> Secondary must stay empty
      await tester.enterText(priFinder, '120');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(secFinder).controller?.text ?? '', '');

      // Enter Secondary=4 -> Primary must remain 120 (not overwritten to 4*35=140)
      await tester.enterText(secFinder, '4');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(priFinder).controller?.text, '120');
      expect(find.textContaining('120 KG / 4 Bundles'), findsOneWidget);

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();

      expect(savedPayload?['quantity_primary_produced'], 120.0);
      expect(savedPayload?['quantity_secondary_produced'], 4.0);
    });

    testWidgets('Edit Production preserves saved independent Primary & Secondary and edits independently when Auto Convert OFF', (tester) async {
      Map<String, dynamic>? updatedPayload;
      int? updatedId;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductionAddEditDialog(
              products: products,
              employees: employees,
              ratios: const [],
              entry: const {
                'id': 55,
                'product_id': 10,
                'handled_by_employee_id': 1,
                'quantity_entered': 120.0,
                'unit_type': 'Primary',
                'quantity_primary_produced': 120.0,
                'quantity_secondary_produced': 4.0,
                'date': '2026-12-20T10:00:00',
              },
              onSaveOverride: (data, entryId) async {
                updatedPayload = data;
                updatedId = entryId;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final priFinder = find.byKey(const Key('prod_pri_qty_field'));
      final secFinder = find.byKey(const Key('prod_sec_qty_field'));

      expect(tester.widget<TextField>(priFinder).controller?.text, '120');
      expect(tester.widget<TextField>(secFinder).controller?.text, '4');

      // Change Secondary 4 -> 5; Primary must remain 120
      await tester.enterText(secFinder, '5');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(priFinder).controller?.text, '120');

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();

      expect(updatedId, 55);
      expect(updatedPayload?['quantity_primary_produced'], 120.0);
      expect(updatedPayload?['quantity_secondary_produced'], 5.0);
    });

    testWidgets('Auto Convert ON keeps automatic bidirectional conversion between Primary and Secondary', (tester) async {
      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductionAddEditDialog(
              products: products,
              employees: employees,
              ratios: const [],
              onSaveOverride: (data, _) async {
                savedPayload = data;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Yarn Auto (id=11, auto_convert=true, conv=35)
      await tester.tap(find.byKey(const Key('prod_product_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yarn Auto').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Auto Convert ON'), findsOneWidget);

      final priFinder = find.byKey(const Key('prod_pri_qty_field'));
      final secFinder = find.byKey(const Key('prod_sec_qty_field'));

      await tester.enterText(priFinder, '70');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(secFinder).controller?.text, '2');

      await tester.enterText(secFinder, '3');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(priFinder).controller?.text, '105');

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();

      expect(savedPayload?['quantity_primary_produced'], 105.0);
      expect(savedPayload?['quantity_secondary_produced'], 3.0);
    });

    testWidgets('Add and Edit Production save, prefill, and update Remark field', (tester) async {
      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductionAddEditDialog(
              products: products,
              employees: employees,
              ratios: const [],
              onSaveOverride: (data, _) async {
                savedPayload = data;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('prod_pri_qty_field')), '50');
      await tester.enterText(find.byKey(const Key('prod_remarks_field')), 'Morning Batch A');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();
      expect(savedPayload?['remarks'], 'Morning Batch A');
    });

    testWidgets('Edit Production prefills and updates Remark field cleanly', (tester) async {
      // Edit dialog prefills remark and updates cleanly
      Map<String, dynamic>? updatedPayload;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductionAddEditDialog(
              products: products,
              employees: employees,
              ratios: const [],
              entry: const {
                'id': 88,
                'product_id': 10,
                'handled_by_employee_id': 1,
                'quantity_entered': 50.0,
                'unit_type': 'Primary',
                'quantity_primary_produced': 50.0,
                'quantity_secondary_produced': 2.0,
                'date': '2026-12-20T10:00:00',
                'remarks': 'Morning Batch A',
              },
              onSaveOverride: (data, _) async {
                updatedPayload = data;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final remarkFinder = find.byKey(const Key('prod_remarks_field'));
      expect(tester.widget<TextField>(remarkFinder).controller?.text, 'Morning Batch A');
      await tester.enterText(remarkFinder, 'Updated Quality Note');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();
      expect(updatedPayload?['remarks'], 'Updated Quality Note');
    });
  });

  testWidgets('ProductionTab displays saved remarks and renders legacy null remarks blank', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeApi = _FakeProductionApi(
      mockProducts: products,
      mockEmployees: employees,
      mockEntries: [
        {
          'id': 1,
          'product_id': 10,
          'handled_by_employee_id': 1,
          'quantity_entered': 35.0,
          'unit_type': 'Primary',
          'quantity_primary_produced': 35.0,
          'quantity_secondary_produced': 1.0,
          'date': '2026-12-24T09:00:00',
          'remarks': 'Shift 1 Dry Lot',
        },
        {
          'id': 2,
          'product_id': 11,
          'handled_by_employee_id': 1,
          'quantity_entered': 70.0,
          'unit_type': 'Primary',
          'quantity_primary_produced': 70.0,
          'quantity_secondary_produced': 2.0,
          'date': '2026-12-23T09:00:00',
          'remarks': null,
        },
      ],
    );

    await tester.pumpWidget(
      Provider<ApiService>.value(
        value: fakeApi,
        child: const MaterialApp(home: Scaffold(body: ProductionTab())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Remark: Shift 1 Dry Lot'), findsOneWidget);
  });
}
