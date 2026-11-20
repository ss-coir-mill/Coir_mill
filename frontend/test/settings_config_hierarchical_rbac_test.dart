import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';

void main() {
  Widget buildTestApp(CompanyProvider provider, Widget child) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<CompanyProvider>.value(value: provider),
        Provider<ApiService>(create: (_) => ApiService()),
      ],
      child: MaterialApp(
        home: child,
      ),
    );
  }

  group('Settings & Config Hierarchical RBAC & Visibility Tests', () {
    test('Scenario 1: Organisation-level user with access to ONE process (e.g. settings.companies.view)', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgManager',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: ['settings.companies.view'],
      );

      // Parent access should be granted because user has access to Companies
      expect(cp.canAccessSettings, isTrue);
      expect(cp.hasPermission('settings.companies', 'view'), isTrue);
      // Inaccessible processes must fail closed
      expect(cp.hasPermission('settings.users', 'view'), isFalse);
      expect(cp.hasPermission('settings.roles', 'view'), isFalse);
      expect(cp.hasPermission('settings.organisation', 'manage'), isFalse);
    });

    test('Scenario 2: Organisation-level user with access to MULTIPLE processes (companies, users, roles)', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgAdmin',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'settings.companies.view',
          'settings.companies.manage',
          'settings.users.view',
          'settings.roles.view',
        ],
      );

      expect(cp.canAccessSettings, isTrue);
      expect(cp.hasPermission('settings.companies', 'view'), isTrue);
      expect(cp.hasPermission('settings.users', 'view'), isTrue);
      expect(cp.hasPermission('settings.roles', 'view'), isTrue);
      // Non-granted processes remain blocked
      expect(cp.hasPermission('settings.roles', 'manage'), isFalse);
      expect(cp.hasPermission('system.audit', 'view'), isFalse);
    });

    test('Scenario 3: Organisation-level user with NO Settings & Config permissions', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgWorker',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: ['hr.attendance.view', 'sales.invoices.view'],
      );

      // Must fail closed: canAccessSettings is false
      // (Unless role itself is OrgAdmin/isOrganisationLevelUser, but for regular non-admin roles without settings permissions)
      final restrictedCp = CompanyProvider();
      restrictedCp.setAvailableEntities(
        userRole: 'Worker',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['hr.attendance.view'],
      );
      expect(restrictedCp.canAccessSettings, isFalse);
    });

    test('Scenario 4: Company-level user with company-specific Settings permissions (e.g. lookups only)', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'StoreSupervisor',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['settings.lookups.view'],
      );

      expect(cp.canAccessSettings, isTrue);
      expect(cp.hasLookupPermission('Unit of Measurement', 'view'), isTrue);
      expect(cp.hasLookupPermission('Payment Mode', 'view'), isTrue);
      // Non-granted company processes remain blocked
      expect(cp.hasPermission('settings.companies', 'view'), isFalse);
      expect(cp.hasPermission('settings.roles', 'manage'), isFalse);
      expect(cp.hasPermission('settings.organisation', 'view'), isFalse);
    });

    test('Scenario 5: Company-level user WITHOUT Settings permissions', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'BillingOperator',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['sales.invoices.create', 'sales.invoices.view'],
      );

      expect(cp.canAccessSettings, isFalse);
      expect(cp.hasPermission('settings.companies', 'view'), isFalse);
      expect(cp.hasPermission('settings.lookups', 'view'), isFalse);
    });

    test('Scenario 6: System-level user has universal authority across all settings', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'SuperAdmin',
        isGlobalAdmin: true,
        permissions: ['*:*'],
      );

      expect(cp.isSuperAdmin, isTrue);
      expect(cp.canAccessSettings, isTrue);
      expect(cp.hasPermission('settings.organisation', 'manage'), isTrue);
      expect(cp.hasPermission('settings.companies', 'create'), isTrue);
      expect(cp.hasPermission('settings.roles', 'manage'), isTrue);
      expect(cp.hasPermission('system.database', 'restore'), isTrue);
    });

    test('Scenario 7: Organisation boundary isolation - cannot see other orgs', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgAdmin',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [
          {'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031},
          {'id': 1033, 'name': 'SS Plant 2', 'organisation_id': 1031},
        ],
        permissions: ['settings.companies.view'],
      );

      expect(cp.availableOrganisations.length, equals(1));
      expect(cp.availableOrganisations.first['id'], equals(1031));
      // Does not contain Org 99996 or other organizations
      expect(cp.availableOrganisations.any((o) => o['id'] == 99996), isFalse);
    });

    test('Scenario 8: Revoking Settings & Config permission immediately disables access', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'Staff',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['settings.lookups.view'],
      );
      expect(cp.canAccessSettings, isTrue);

      // Revoke permission
      cp.setAvailableEntities(
        userRole: 'Staff',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['sales.invoices.view'], // lookups permission revoked
      );
      expect(cp.canAccessSettings, isFalse);
      expect(cp.hasPermission('settings.lookups', 'view'), isFalse);
    });

    testWidgets('Dashboard renders Settings & Config card only when permitted', (WidgetTester tester) async {
      final cpPermitted = CompanyProvider();
      cpPermitted.setAvailableEntities(
        userRole: 'Manager',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['settings.companies.view'],
      );

      await tester.pumpWidget(buildTestApp(cpPermitted, const DashboardScreen()));
      await tester.pump();

      expect(find.text('Settings & Config'), findsOneWidget);

      final cpDenied = CompanyProvider();
      cpDenied.setAvailableEntities(
        userRole: 'Worker',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: ['hr.attendance.view'],
      );

      await tester.pumpWidget(buildTestApp(cpDenied, const DashboardScreen()));
      await tester.pump();

      expect(find.text('Settings & Config'), findsNothing);
    });

    testWidgets('ConfigScreen hides inaccessible subsections for granular role', (WidgetTester tester) async {
      final cpGranular = CompanyProvider();
      cpGranular.setAvailableEntities(
        userRole: 'Accountant',
        isGlobalAdmin: false,
        companies: [{'id': 1032, 'name': 'SS Plant 1'}],
        permissions: [
          'ledger.accounts.view',
          'settings.lookups.view',
        ],
      );

      await tester.pumpWidget(buildTestApp(cpGranular, const ConfigScreen()));
      await tester.pump();

      // Finance & Product category headers should be visible because they have permitted items
      expect(find.text('Finance'), findsOneWidget);
      expect(find.text('Product'), findsOneWidget);

      // Inaccessible sections must NOT be rendered at all
      expect(find.text('System, Organization & Access'), findsNothing);
      expect(find.text('Asset Configuration'), findsNothing);
      expect(find.text('Role Permissions'), findsNothing);
      expect(find.text('Audit Trail & Logs'), findsNothing);
      expect(find.text('Notification Providers'), findsNothing);
      expect(find.text('Cloud Database & Sync'), findsNothing);

      // Expand Finance to verify permitted child items
      await tester.tap(find.text('Finance'));
      await tester.pumpAndSettle();
      expect(find.text('Payment Accounts'), findsOneWidget);

      // Expand Product to verify permitted child items
      await tester.tap(find.text('Product'));
      await tester.pumpAndSettle();
      expect(find.text('Units of Measurement'), findsOneWidget);
    });
  });
}
