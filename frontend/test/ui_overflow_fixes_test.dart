import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/purchase_screen.dart';
import 'package:frontend/services/api_service.dart';

class _FakeUiApiService extends ApiService {
  @override
  Future<List<dynamic>> getRawMaterials() async => [
        {
          'id': 1,
          'product_id': 10,
          'product': {
            'id': 10,
            'name': 'Very Long Raw Coconut Husk Material Name',
            'primary_unit': 'KG',
            'secondary_unit': 'Bags',
            'conversion_factor': 50.0,
          },
          'sub_type_name': 'Grade-A Export Special Quality',
          'quantity_primary': 12500.0,
          'quantity_secondary': 250.0,
          'unit_type': 'KG',
          'price_per_unit': 18.5,
          'total_cost': 231250.0,
          'paid_amount': 125000.0,
          'discount': 1250.0,
          'payment_status': 'Partial',
          'payment_account': 'Canara Bank Current Account - SS Coir Mill',
          'payment_date': '2026-12-20T00:00:00',
          'date': '2026-12-20T00:00:00',
          'vendor_id': 1,
          'vendor': {
            'id': 1,
            'name': 'Sri Murugan Agro Coconut Suppliers Private Limited',
          },
          'handled_by_employee_id': 2,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getPurchaseInvoices() async => [];

  @override
  Future<List<dynamic>> getProducts() async => [
        {
          'id': 10,
          'name': 'Very Long Raw Coconut Husk Material Name',
          'primary_unit': 'KG',
          'secondary_unit': 'Bags',
          'conversion_factor': 50.0,
        },
      ];

  @override
  Future<List<dynamic>> getVendors() async => [
        {
          'id': 1,
          'name': 'Sri Murugan Agro Coconut Suppliers Private Limited',
        },
      ];

  @override
  Future<List<dynamic>> getEmployees() async => [
        {'id': 2, 'name': 'Karthikeyan Balasubramanian'},
      ];
}

void main() {
  setUp(() {});

  testWidgets(
    'JobWorkAddDialog displays >=5 employees clearly on narrow viewport without overflow and keeps aligned rows',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final jobTypes = [
        {'id': 1, 'name': 'Fiber Extraction & Baling Process Long Name'},
        {'id': 2, 'name': 'Pith Drying'},
      ];
      final employees = List.generate(
        10,
        (i) => {
          'id': i + 1,
          'name': 'Employee ${i + 1} Full Name Test Alignment',
          'designation': i.isEven ? 'Senior Machine Operator' : '',
          'is_active': true,
        },
      );

      Map<String, dynamic>? savedPayload;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => JobWorkAddDialog(
                jobTypes: jobTypes,
                employees: employees,
                onSave: (payload) async {
                  savedPayload = payload;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Confirm no layout overflow occurred during initial build
      expect(tester.takeException(), isNull);

      // Confirm at least 5 employees are simultaneously visible inside the Assign Employees list
      int visibleEmployees = 0;
      for (int i = 1; i <= 10; i++) {
        if (find.text('Employee $i Full Name Test Alignment').evaluate().isNotEmpty) {
          visibleEmployees++;
        }
      }
      expect(visibleEmployees, greaterThanOrEqualTo(5));

      // Verify left alignment across visible employee names (consistent x origin)
      final x1 = tester.getTopLeft(find.text('Employee 1 Full Name Test Alignment')).dx;
      final x2 = tester.getTopLeft(find.text('Employee 2 Full Name Test Alignment')).dx;
      final x3 = tester.getTopLeft(find.text('Employee 3 Full Name Test Alignment')).dx;
      expect((x1 - x2).abs(), lessThan(0.5));
      expect((x1 - x3).abs(), lessThan(0.5));

      // Enter price & qty, search, select employee, and save
      await tester.enterText(find.byKey(const Key('jw_price_field')), '100');
      await tester.enterText(find.byKey(const Key('jw_qty_field')), '2');
      await tester.enterText(find.byKey(const Key('jw_emp_search_field')), 'Employee 2');
      await tester.pumpAndSettle();

      final emp2Finder = find.text('Employee 2 Full Name Test Alignment');
      await tester.ensureVisible(emp2Finder);
      await tester.pumpAndSettle();
      await tester.tap(emp2Finder);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.byKey(const Key('jw_save_btn')));
      await tester.tap(find.byKey(const Key('jw_save_btn')));
      await tester.pumpAndSettle();
      expect(savedPayload, isNotNull);
      expect((savedPayload!['selectedEmployees'] as List).length, 1);
      expect(savedPayload!['pricePerUnit'], 100.0);
      expect(savedPayload!['quantity'], 2.0);
    },
  );

  testWidgets(
    'PurchaseListTab and Purchase Details dialog render without overflow on 360x740 viewport',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final api = _FakeUiApiService();
      final companyProvider = CompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PurchaseListTab(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Open the Details popup from the purchase row menu
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Details').last);
      await tester.pumpAndSettle();

      expect(find.text('Purchase Details'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
