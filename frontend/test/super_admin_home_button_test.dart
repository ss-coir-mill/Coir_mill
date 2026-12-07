import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/widgets/custom_scaffold.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Super Admin-Only Home Button Tests', () {
    late CompanyProvider companyProvider;
    late ApiService apiService;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
      apiService = ApiService();
    });

    testWidgets('1. Only system-level Super Admin sees the Home button in the app bar', (WidgetTester tester) async {
      // First test ordinary user
      companyProvider.currentRole = 'User';
      companyProvider.userGlobalRole = 'User';
      companyProvider.isGlobalAdmin = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'Dashboard',
              body: Center(child: Text('Dashboard Content')),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(find.byTooltip('Global Home (Return to Global Context)'), findsNothing);

      // Now test SuperAdmin
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'Dashboard',
              body: Center(child: Text('Dashboard Content')),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(find.byTooltip('Global Home (Return to Global Context)'), findsOneWidget);
    });

    testWidgets('2. OrgAdmin does not see the Home button', (WidgetTester tester) async {
      companyProvider.currentRole = 'OrgAdmin';
      companyProvider.userGlobalRole = 'OrgAdmin';
      companyProvider.isGlobalAdmin = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'Dashboard',
              body: Center(child: Text('Dashboard Content')),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(find.byTooltip('Global Home (Return to Global Context)'), findsNothing);
    });

    testWidgets('3. Clicking Home clears active company and organization context, displaying Global / Global', (WidgetTester tester) async {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      // Set active scoped context
      companyProvider.currentOrgId = 10;
      companyProvider.currentOrgName = 'SS Group of Companies';
      companyProvider.currentCompanyId = 101;
      companyProvider.companyName = 'SS Coir Mills';

      expect(companyProvider.displayOrgName, equals('SS Group of Companies'));
      expect(companyProvider.displayCompanyName, equals('SS Coir Mills'));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'Company Management',
              body: Center(child: Text('Manage Companies')),
            ),
          ),
        ),
      );

      await tester.pump();

      // Find and tap the Home button
      final homeBtn = find.byTooltip('Global Home (Return to Global Context)');
      expect(homeBtn, findsOneWidget);
      await tester.tap(homeBtn);
      await tester.pumpAndSettle();

      // Context must now be completely unselected Global / Global
      expect(companyProvider.currentCompanyId, isNull);
      expect(companyProvider.currentOrgId, isNull);
      expect(companyProvider.displayOrgName, equals('Global'));
      expect(companyProvider.displayCompanyName, equals('Global'));
    });

    testWidgets('4. Global Home and Switch Company icons have visible non-white colors and bordered Material', (WidgetTester tester) async {
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'Dashboard',
              body: Center(child: Text('Dashboard Content')),
            ),
          ),
        ),
      );
      await tester.pump();

      final homeBtn = find.byTooltip('Global Home (Return to Global Context)');
      final switchBtn = find.byTooltip('Switch Company');
      final homeIcon = tester.widget<Icon>(
        find.descendant(of: homeBtn, matching: find.byType(Icon)),
      );
      final switchIcon = tester.widget<Icon>(
        find.descendant(of: switchBtn, matching: find.byType(Icon)),
      );
      expect(homeIcon.color, isNot(Colors.white));
      expect(switchIcon.color, isNot(Colors.white));

      final homeMat = tester.widget<Material>(
        find.descendant(of: homeBtn, matching: find.byType(Material)).first,
      );
      final switchMat = tester.widget<Material>(
        find.descendant(of: switchBtn, matching: find.byType(Material)).first,
      );
      expect(homeMat.shape, isA<RoundedRectangleBorder>());
      expect(switchMat.shape, isA<RoundedRectangleBorder>());
    });
  });
}
