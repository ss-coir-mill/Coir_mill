import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/widgets/custom_scaffold.dart';
import 'package:frontend/widgets/styled_tab_bar.dart';

class _HrTestCompanyProvider extends CompanyProvider {
  _HrTestCompanyProvider() {
    isGlobalAdmin = true;
    userGlobalRole = 'SuperAdmin';
    currentRole = 'SuperAdmin';
    currentOrgId = 1;
    currentOrgName = 'SS Coir Org';
    currentCompanyId = 1;
    companyName = 'SS Coir Mill';
    setAvailableEntities(
      orgs: const [
        {'id': 1, 'organization_id': 1, 'org_name': 'SS Coir Org', 'name': 'SS Coir Org'},
      ],
      companies: const [
        {'id': 1, 'name': 'SS Coir Mill', 'organisation_id': 1, 'organization_id': 1},
      ],
      permissions: const ['*'],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'custom_base_url': 'https://api.am.veininfotech.com',
    });
  });

  for (final width in [600.0, 900.0, 1280.0]) {
    testWidgets('HrEmployeesScreen top AppStyledTabBar fills full width with zero right-side gap at ${width.toInt()}px', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final cp = _HrTestCompanyProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
            Provider<ApiService>.value(value: ApiService()),
          ],
          child: const MaterialApp(
            home: HrEmployeesScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final styledBarFinder = find.byType(AppStyledTabBar);
      expect(styledBarFinder, findsOneWidget);

      final tabBarFinder = find.byType(TabBar);
      expect(tabBarFinder, findsOneWidget);

      final tabBar = tester.widget<TabBar>(tabBarFinder);
      expect(tabBar.isScrollable, isFalse, reason: 'HR 4-tab bar must fill evenly without collapsing to left at ${width}px');
      expect(tabBar.tabAlignment, equals(TabAlignment.fill));

      final styledRect = tester.getRect(styledBarFinder);
      final tabBarRect = tester.getRect(tabBarFinder);
      expect(styledRect.left, equals(0.0));
      expect(styledRect.right, equals(width));
      expect(tabBarRect.left, equals(10.0));
      expect(tabBarRect.right, equals(width - 10.0));
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [360.0, 412.0]) {
    testWidgets('4-tab AppStyledTabBar fills 100% width on narrow ${width.toInt()}px mobile viewport when labels fit slot width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final cp = _HrTestCompanyProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
            Provider<ApiService>.value(value: ApiService()),
          ],
          child: MaterialApp(
            home: DefaultTabController(
              length: 4,
              child: CustomScaffold(
                title: 'HR & Payroll',
                bottom: const AppStyledTabBar(
                  tabs: [
                    Tab(text: 'Staff', icon: Icon(Icons.people)),
                    Tab(text: 'Logs', icon: Icon(Icons.calendar_month)),
                    Tab(text: 'Work', icon: Icon(Icons.work)),
                    Tab(text: 'Pay', icon: Icon(Icons.payments)),
                  ],
                ),
                body: const TabBarView(
                  children: [
                    Center(child: Text('1')),
                    Center(child: Text('2')),
                    Center(child: Text('3')),
                    Center(child: Text('4')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      expect(tabBar.isScrollable, isFalse);
      expect(tabBar.tabAlignment, equals(TabAlignment.fill));

      final styledRect = tester.getRect(find.byType(AppStyledTabBar));
      final tabBarRect = tester.getRect(find.byType(TabBar));
      expect(styledRect.right, equals(width));
      expect(tabBarRect.left, equals(10.0));
      expect(tabBarRect.right, equals(width - 10.0));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('CustomScaffold AppStyledTabBar handles high text scale and uneven labels without right-side dead gap or overflow', (tester) async {
    tester.view.physicalSize = const Size(412, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _HrTestCompanyProvider();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: ApiService()),
        ],
        child: MaterialApp(
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: DefaultTabController(
            length: 4,
            child: CustomScaffold(
              title: 'HR & Payroll',
              bottom: const AppStyledTabBar(
                tabs: [
                  Tab(text: 'Account Ledger'),
                  Tab(text: 'Payroll History'),
                  Tab(text: 'Employee Info'),
                  Tab(text: 'Report'),
                ],
              ),
              body: const TabBarView(
                children: [
                  Center(child: Text('1')),
                  Center(child: Text('2')),
                  Center(child: Text('3')),
                  Center(child: Text('4')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final styledRect = tester.getRect(find.byType(AppStyledTabBar));
    final tabBarRect = tester.getRect(find.byType(TabBar));
    expect(styledRect.width, equals(412.0));
    expect(tabBarRect.left, equals(10.0));
    expect(tabBarRect.right, greaterThanOrEqualTo(400.0));
    expect(tester.takeException(), isNull);
  });
}
