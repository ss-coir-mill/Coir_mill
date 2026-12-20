import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/config_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget createTestWidget(Widget child, {CompanyProvider? provider}) {
    final compProvider = provider ?? CompanyProvider();
    if (provider == null) {
      compProvider.isGlobalAdmin = true;
      compProvider.currentRole = 'SuperAdmin';
    }
    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: child,
      ),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'is_global_admin': true,
      'company_id': 1,
      'company_name': 'SS Coir Mill',
      'company_role': 'SuperAdmin',
      'company_permissions': ['*'],
    });
  });

  group('Wage-Based Pay Lookup Migration Tests', () {
    testWidgets('1. HrEmployeesScreen does not contain standalone Wage-Based Pay tab', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const HrEmployeesScreen()));
      await tester.pump();

      // Verify the 4 remaining tabs exist
      expect(find.text('Employees'), findsOneWidget);
      expect(find.text('Attendance'), findsOneWidget);
      expect(find.text('Job Work'), findsOneWidget);
      expect(find.text('Payroll'), findsOneWidget);

      // Verify Wage-Based Pay tab is removed
      expect(find.text('Wage-Based Pay'), findsNothing);
    });

    testWidgets('2. ConfigScreen contains HR & Payroll card with Wage-Based Pay entry', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pumpAndSettle();

      final hrCardFinder = find.text('HR & Payroll');
      await tester.ensureVisible(hrCardFinder);
      await tester.pumpAndSettle();

      // Find the HR & Payroll ExpansionTile
      expect(hrCardFinder, findsOneWidget);
      expect(find.text('Wage types, job work types, base rates, and payroll master data'), findsOneWidget);

      // Tap on HR & Payroll to expand it
      await tester.tap(hrCardFinder);
      await tester.pumpAndSettle();

      // Verify Wage-Based Pay & Job Work Types entries are present under HR & Payroll
      expect(find.text('Wage-Based Pay'), findsOneWidget);
      expect(find.text('Job Work Types'), findsOneWidget);
    });

    testWidgets('3. Tapping Wage-Based Pay opens WageBasedPayTab with lookup master configuration', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pumpAndSettle();

      final hrCardFinder = find.text('HR & Payroll');
      await tester.ensureVisible(hrCardFinder);
      await tester.pumpAndSettle();

      // Expand HR & Payroll
      await tester.tap(hrCardFinder);
      await tester.pumpAndSettle();

      final wageEntryFinder = find.text('Wage-Based Pay');
      await tester.ensureVisible(wageEntryFinder);
      await tester.pumpAndSettle();

      // Tap Wage-Based Pay item
      await tester.tap(wageEntryFinder);
      await tester.pumpAndSettle();

      // Verify screen title and description
      expect(find.text('Wage Types / Wage-Based Pay'), findsOneWidget);
      expect(find.byType(WageBasedPayTab), findsOneWidget);
      expect(find.byType(AppConfigList), findsOneWidget);
    });

    testWidgets('4. Non-authorized user without HR or Config permissions cannot see HR & Payroll card in ConfigScreen', (WidgetTester tester) async {
      final restrictedProvider = CompanyProvider();
      restrictedProvider.isGlobalAdmin = false;
      restrictedProvider.currentRole = 'Operator';
      restrictedProvider.availableCompanies = [
        {'id': 1, 'name': 'SS Coir Mill', 'role': 'Operator', 'permissions': ['sales.read']}
      ];

      await tester.pumpWidget(createTestWidget(const ConfigScreen(), provider: restrictedProvider));
      await tester.pump();

      // HR & Payroll card should NOT be visible to unauthorized user
      expect(find.text('HR & Payroll'), findsNothing);
      expect(find.text('Wage-Based Pay'), findsNothing);
    });
  });
}
