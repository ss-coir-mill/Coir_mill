import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/sales_screen.dart';
import 'package:frontend/services/calculation_service.dart';

Widget _wrapDialog({
  required List<dynamic> clients,
  required List<dynamic> products,
  Map<String, dynamic>? invoice,
  required SalesOrderSaveCallback onSave,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SalesOrderDialog(
        clients: clients,
        products: products,
        invoice: invoice,
        isRawMaterial: (_) => false,
        onSave: onSave,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CalculationService Sales Order unit & price conversions', () {
    test('converts primary & secondary prices and computes accurate amounts', () {
      // 1 Bag = 50 KG -> Primary Price ₹20/KG <=> Secondary Price ₹1000/Bag
      expect(CalculationService.convertPrimaryPriceToSecondary(20, 50), 1000.0);
      expect(CalculationService.convertSecondaryPriceToPrimary(1000, 50), 20.0);

      // Primary entered (100 KG @ ₹20)
      expect(
        CalculationService.calculateSalesLineAmount(
          primaryQty: 100,
          secondaryQty: 2,
          primaryPrice: 20,
          secondaryPrice: 1000,
          conversionFactor: 50,
          hasSecondaryUnit: true,
          qtySource: 'primary',
          priceSource: 'primary',
        ),
        2000.0,
      );

      // Secondary entered with non-terminating division: 1 Bag = 30 KG, ₹100/Bag
      expect(
        CalculationService.calculateSalesLineAmount(
          primaryQty: 30,
          secondaryQty: 1,
          primaryPrice: 3.3333,
          secondaryPrice: 100,
          conversionFactor: 30,
          hasSecondaryUnit: true,
          qtySource: 'secondary',
          priceSource: 'secondary',
        ),
        100.0,
      );

      // Mixed: Secondary Qty = 2.5 Bags, Primary Price = ₹24/KG => 125 * 24 = ₹3000
      expect(
        CalculationService.calculateSalesLineAmount(
          primaryQty: 125,
          secondaryQty: 2.5,
          primaryPrice: 24,
          secondaryPrice: 1200,
          conversionFactor: 50,
          hasSecondaryUnit: true,
          qtySource: 'secondary',
          priceSource: 'primary',
        ),
        3000.0,
      );
    });
  });

  group('SalesOrderDialog bidirectional unit calculation tests', () {
    final clients = [
      {'id': 1, 'company_name': 'Coastal Coir Buyers'},
    ];
    final products = [
      {
        'id': 10,
        'name': 'Coir Pith Block',
        'primary_unit': 'KG',
        'secondary_unit': 'Bag',
        'conversion_factor': 50.0,
        'auto_convert': false, // Explicitly false to confirm auto-calculation works regardless
        'default_selling_price': 0.0,
      },
      {
        'id': 11,
        'name': 'Compressed Bale 30KG',
        'primary_unit': 'KG',
        'secondary_unit': 'Bale',
        'conversion_factor': 30.0,
        'auto_convert': 0,
        'default_selling_price': 0.0,
      },
      {
        'id': 12,
        'name': 'Single Unit Fiber',
        'primary_unit': 'KG',
        'secondary_unit': null,
        'conversion_factor': 1.0,
        'default_selling_price': 40.0,
      },
    ];

    testWidgets(
      'auto-calculates both units and total whether user enters Primary or Secondary',
      (tester) async {
        Map<String, dynamic>? savedPayload;

        await tester.pumpWidget(
          _wrapDialog(
            clients: clients,
            products: products,
            onSave: (payload) async {
              savedPayload = payload;
            },
          ),
        );

        // Select product 10 (1 Bag = 50 KG, auto_convert: false)
        await tester.tap(find.byKey(const Key('so_item_0_product')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Coir Pith Block').last);
        await tester.pumpAndSettle();

        final qtyField = find.byKey(const Key('so_item_0_qty'));
        final secQtyField = find.byKey(const Key('so_item_0_sec_qty'));
        final priceField = find.byKey(const Key('so_item_0_price'));
        final secPriceField = find.byKey(const Key('so_item_0_sec_price'));

        // 1. Enter Primary Qty = 100 and Price/KG = 20 -> Secondary auto-calculates 2 & 1000
        await tester.enterText(qtyField, '100');
        await tester.pump();
        expect(tester.widget<TextField>(secQtyField).controller!.text, '2');

        await tester.enterText(priceField, '20');
        await tester.pump();
        expect(tester.widget<TextField>(secPriceField).controller!.text, '1000');
        expect(find.text('₹2000.00'), findsOneWidget);
        expect(find.text('Total: ₹2000.00'), findsOneWidget);

        // 2. Switch and enter Secondary Qty = 3 and Price/Bag = 1200 -> Primary auto-calculates 150 & 24
        await tester.enterText(secQtyField, '3');
        await tester.pump();
        expect(tester.widget<TextField>(qtyField).controller!.text, '150');

        await tester.enterText(secPriceField, '1200');
        await tester.pump();
        expect(tester.widget<TextField>(priceField).controller!.text, '24');
        expect(find.text('₹3600.00'), findsOneWidget);
        expect(find.text('Total: ₹3600.00'), findsOneWidget);

        // 3. Mixed: Change Primary Price to 30 -> Secondary Price updates to 1500, total = 4500.00
        await tester.enterText(priceField, '30');
        await tester.pump();
        expect(tester.widget<TextField>(secPriceField).controller!.text, '1500');
        expect(find.text('Total: ₹4500.00'), findsOneWidget);

        // 4. Add second item with fractional 1 Bale = 30 KG entered purely in Secondary (1 Bale @ ₹100)
        final addBtn = find.byKey(const Key('so_add_item_btn'));
        await tester.ensureVisible(addBtn);
        await tester.pumpAndSettle();
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        final item1Prod = find.byKey(const Key('so_item_1_product'));
        await tester.ensureVisible(item1Prod);
        await tester.pumpAndSettle();
        await tester.tap(item1Prod);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Compressed Bale 30KG').last);
        await tester.pumpAndSettle();

        final item1SecQty = find.byKey(const Key('so_item_1_sec_qty'));
        await tester.ensureVisible(item1SecQty);
        await tester.enterText(item1SecQty, '1');
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byKey(const Key('so_item_1_qty'))).controller!.text,
          '30',
        );

        final item1SecPrice = find.byKey(const Key('so_item_1_sec_price'));
        await tester.ensureVisible(item1SecPrice);
        await tester.enterText(item1SecPrice, '100');
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byKey(const Key('so_item_1_price'))).controller!.text,
          '3.3333',
        );

        // Item 0 = 4500.00, Item 1 = 100.00 exact => Total = 4600.00
        expect(find.text('₹100.00'), findsOneWidget);
        expect(find.text('Total: ₹4600.00'), findsOneWidget);

        // Save order and verify payload
        final saveBtn = find.byKey(const Key('so_save_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(savedPayload, isNotNull);
        expect(savedPayload!['total_amount'], 4600.0);
        final savedItems = savedPayload!['items'] as List;
        expect(savedItems.length, 2);
        expect(savedItems[0]['quantity'], 150.0);
        expect(savedItems[0]['secondary_quantity'], 3.0);
        expect(savedItems[0]['price_per_unit'], 30.0);
        expect(savedItems[0]['secondary_price_per_unit'], 1500.0);
        expect(savedItems[0]['amount'], 4500.0);

        expect(savedItems[1]['quantity'], 30.0);
        expect(savedItems[1]['secondary_quantity'], 1.0);
        expect(savedItems[1]['secondary_price_per_unit'], 100.0);
        expect(savedItems[1]['amount'], 100.0);
      },
    );

    testWidgets('single-unit product disables secondary fields cleanly and calculates primary total', (tester) async {
      await tester.pumpWidget(
        _wrapDialog(
          clients: clients,
          products: products,
          onSave: (_) async {},
        ),
      );

      await tester.tap(find.byKey(const Key('so_item_0_product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Single Unit Fiber').last);
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_qty'))).enabled, isFalse);
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_sec_price'))).enabled, isFalse);
      expect(tester.widget<TextField>(find.byKey(const Key('so_item_0_price'))).controller!.text, '40');

      await tester.enterText(find.byKey(const Key('so_item_0_qty')), '5.5');
      await tester.pump();

      expect(find.text('₹220.00'), findsOneWidget);
      expect(find.text('Total: ₹220.00'), findsOneWidget);
    });
  });
}
