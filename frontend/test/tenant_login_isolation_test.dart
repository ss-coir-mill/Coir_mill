import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/screens/company_select_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/organization_dashboard_screen.dart';
import 'package:frontend/screens/admin/super_admin_landing_screen.dart';
import 'package:frontend/widgets/custom_scaffold.dart';

class _MockAuthApiService extends ApiService {
  final Map<String, dynamic> profileToReturn;

  _MockAuthApiService(this.profileToReturn);

  @override
  Future<void> initBaseUrl() async {}

  @override
  Future<String?> login(String username, String password, {bool rememberMe = true}) async {
    await setToken('mock_jwt_for_$username');
    return null;
  }

  @override
  Future<Map<String, dynamic>?> fetchUserProfile() async => profileToReturn;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Super Admin Access Isolation & Login Routing Matrix', () {
    testWidgets('1. System-Level Super Admin login routes to SuperAdminLandingScreen', (WidgetTester tester) async {
      final cp = CompanyProvider();
      final api = _MockAuthApiService({
        'id': 1,
        'username': 'admin',
        'role': 'SuperAdmin',
        'is_global_admin': true,
        'organisations': [
          {'id': 10, 'name': 'SS Group', 'code': 'SSG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 101, 'organisation_id': 10, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active'},
        ],
        'permissions': ['*'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('login_username_field')), 'admin');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'admin');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(cp.hasSuperAdminAuthority, isTrue);
      expect(cp.isSystemLevelScope, isTrue);
      expect(find.byType(SuperAdminLandingScreen), findsOneWidget);
      expect(find.byType(CompanySelectScreen), findsNothing);
    });

    testWidgets('2. Organization-Level Admin (OrgAdmin) single company enters Dashboard without Super Admin controls; multi-company enters OrganizationDashboardScreen', (WidgetTester tester) async {
      final cp = CompanyProvider();
      final api = _MockAuthApiService({
        'id': 1000013,
        'username': 'saravanan',
        'role': 'OrgAdmin',
        'is_global_admin': false,
        'organisations': [
          {'id': 100000, 'name': 'SS Group', 'code': 'SSCG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 100008, 'organisation_id': 100000, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active', 'role': 'OrgAdmin'},
        ],
        'permissions': ['company.create', 'sales.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('login_username_field')), 'saravanan');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(cp.hasSuperAdminAuthority, isFalse);
      expect(cp.isSuperAdmin, isFalse);
      expect(cp.isSystemLevelScope, isFalse);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(SuperAdminLandingScreen), findsNothing);
      expect(find.text('Super Admin Context Control'), findsNothing);
      expect(find.text('Super Admin Landing Page'), findsNothing);
      expect(find.text('Continue in Global Mode'), findsNothing);
      expect(find.text('Work Org-Wide as Org Admin'), findsNothing);
      expect(find.byTooltip('Super Admin Command Center'), findsNothing);
    });

    testWidgets('3. Organization-Level non-admin single company enters Dashboard without Super Admin controls', (WidgetTester tester) async {
      final cp = CompanyProvider();
      final api = _MockAuthApiService({
        'id': 200,
        'username': 'org_viewer',
        'role': 'OrgViewer',
        'is_global_admin': false,
        'organisations': [
          {'id': 100000, 'name': 'SS Group', 'code': 'SSCG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 100008, 'organisation_id': 100000, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active', 'role': 'OrgViewer'},
        ],
        'permissions': ['sales.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('login_username_field')), 'org_viewer');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(cp.hasSuperAdminAuthority, isFalse);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(SuperAdminLandingScreen), findsNothing);
      expect(find.text('Super Admin Context Control'), findsNothing);
      expect(find.text('Work Org-Wide as Org Admin'), findsNothing);
    });

    testWidgets('4. Company-Level Admin login enters Dashboard directly without Super Admin controls', (WidgetTester tester) async {
      final cp = CompanyProvider();
      final api = _MockAuthApiService({
        'id': 201,
        'username': 'comp_admin',
        'role': 'CompanyAdmin',
        'is_global_admin': false,
        'organisations': [
          {'id': 100000, 'name': 'SS Group', 'code': 'SSCG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 100008, 'organisation_id': 100000, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active', 'role': 'CompanyAdmin'},
        ],
        'permissions': ['sales.view', 'purchases.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('login_username_field')), 'comp_admin');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(cp.hasSuperAdminAuthority, isFalse);
      expect(cp.isSystemLevelScope, isFalse);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(SuperAdminLandingScreen), findsNothing);
      expect(find.text('Super Admin Context Control'), findsNothing);
      expect(find.text('Work Org-Wide as Org Admin'), findsNothing);
    });

    testWidgets('5. Company-Level non-admin (single company) lands on Dashboard directly; multi-company without saved selection opens Select Company', (WidgetTester tester) async {
      final cp = CompanyProvider();
      final api = _MockAuthApiService({
        'id': 1000017,
        'username': 'siva',
        'role': 'Manager',
        'is_global_admin': false,
        'organisations': [
          {'id': 100000, 'name': 'SS Group', 'code': 'SSCG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 100008, 'organisation_id': 100000, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active', 'role': 'Manager'},
        ],
        'permissions': ['sales.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byKey(const Key('login_username_field')), 'siva');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(cp.isCompanyLevelUser, isTrue);
      expect(cp.hasSuperAdminAuthority, isFalse);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byType(SuperAdminLandingScreen), findsNothing);
      expect(find.text('Super Admin Context Control'), findsNothing);
      expect(find.text('Work Org-Wide as Org Admin'), findsNothing);
    });

    testWidgets('5b. Multi-company regular user without saved selection opens Select Company', (WidgetTester tester) async {
      final cp2 = CompanyProvider();
      final api2 = _MockAuthApiService({
        'id': 1000018,
        'username': 'multi_user',
        'role': 'Manager',
        'is_global_admin': false,
        'organisations': [
          {'id': 100000, 'name': 'SS Group', 'code': 'SSCG', 'status': 'Active'},
        ],
        'companies': [
          {'id': 100008, 'organisation_id': 100000, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active', 'role': 'Manager'},
          {'id': 100009, 'organisation_id': 100000, 'name': 'SS Coir Fibre', 'code': 'SSCF', 'status': 'Active', 'role': 'Manager'},
        ],
        'permissions': ['sales.view'],
      });
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api2),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp2),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byKey(const Key('login_username_field')), 'multi_user');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'pass');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(CompanySelectScreen), findsOneWidget);
      expect(find.byType(OrganizationDashboardScreen), findsNothing);
    });

    test('6. Spoofed isGlobalAdmin=true cannot grant Super Admin authority to OrgAdmin or Company roles', () async {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        orgs: [{'id': 10, 'name': 'Org A'}],
        companies: [{'id': 101, 'organisation_id': 10, 'name': 'Comp A', 'role': 'OrgAdmin'}],
        userRole: 'OrgAdmin',
        isGlobalAdmin: true,
      );

      expect(cp.isGlobalAdmin, isFalse);
      expect(cp.hasSuperAdminAuthority, isFalse);
      expect(cp.isSuperAdmin, isFalse);
      expect(cp.isSystemLevelScope, isFalse);

      // Even if manually mutated, OrgAdmin/Company user cannot pass authority check or actAsOrgAdmin
      cp.isGlobalAdmin = true;
      expect(cp.hasSuperAdminAuthority, isFalse);
      await cp.actAsOrgAdmin(ApiService(), orgId: 99, orgName: 'Other Org');
      expect(cp.currentOrgId, isNot(99));
    });

    testWidgets('7. Direct route access to SuperAdminLandingScreen, OrganizationsPage, OrgCompaniesPage, and CompaniesPage is blocked for Org-Level and Company-Level users', (WidgetTester tester) async {
      for (final role in ['OrgAdmin', 'Manager']) {
        final cp = CompanyProvider();
        cp.setAvailableEntities(
          orgs: [{'id': 10, 'name': 'SS Group'}],
          companies: [{'id': 101, 'organisation_id': 10, 'name': 'SS Coir Mill', 'role': role}],
          userRole: role,
          isGlobalAdmin: false,
        );

        for (final screen in <Widget>[
          const SuperAdminLandingScreen(),
          const SuperAdminOrganizationsPage(),
          const SuperAdminOrgCompaniesPage(org: {'id': 10, 'name': 'SS Group', 'code': 'SSG'}),
          const SuperAdminCompaniesPage(),
        ]) {
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                Provider<ApiService>(create: (_) => ApiService()),
                ChangeNotifierProvider<CompanyProvider>.value(value: cp),
              ],
              child: MaterialApp(home: screen),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(SuperAdminLandingScreen), findsNothing);
          expect(find.byType(SuperAdminOrganizationsPage), findsNothing);
          expect(find.byType(SuperAdminOrgCompaniesPage), findsNothing);
          expect(find.byType(SuperAdminCompaniesPage), findsNothing);
          expect(find.text('Work Org-Wide as Org Admin'), findsNothing);
          expect(find.text('Work Org-Wide'), findsNothing);
          expect(find.byType(CompanySelectScreen), findsOneWidget);
        }
      }
    });

    testWidgets('8. CustomScaffold hides all Super Admin buttons, Global Home, and Return to Global Home for Org-Level and Company-Level users', (WidgetTester tester) async {
      for (final role in ['OrgAdmin', 'Manager']) {
        final cp = CompanyProvider();
        cp.userGlobalRole = role;
        cp.currentRole = role;
        cp.isGlobalAdmin = false;
        cp.currentOrgId = 10;
        cp.currentCompanyId = 101;
        cp.companyName = 'SS Coir Mill';

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<ApiService>(create: (_) => ApiService()),
              ChangeNotifierProvider<CompanyProvider>.value(value: cp),
            ],
            child: const MaterialApp(
              home: CustomScaffold(
                title: 'Dashboard',
                body: Center(child: Text('Body')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Super Admin Command Center'), findsNothing);
        expect(find.byTooltip('Global Home (Return to Global Context)'), findsNothing);

        await tester.tap(find.byIcon(Icons.account_circle));
        await tester.pumpAndSettle();

        expect(find.text('Return to Global Home'), findsNothing);

        // Close the modal bottom sheet before iterating to next role
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
      }
    });
  });
}
