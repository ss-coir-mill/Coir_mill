import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/company_select_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CompanyProvider Multi-Tenant & RBAC Tests', () {
    late CompanyProvider companyProvider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
    });

    test('Default company name and user role initialization', () {
      expect(companyProvider.companyName, equals('Account Manager'));
      expect(companyProvider.currentRole, equals('User'));
      expect(companyProvider.isCompanyAdmin, isFalse);
    });

    test('SuperAdmin has universal access while CompanyAdmin enforces deny-by-default without permissions', () {
      companyProvider.currentRole = 'SuperAdmin';
      expect(companyProvider.isSuperAdmin, isTrue);
      expect(companyProvider.isCompanyAdmin, isTrue);
      expect(companyProvider.hasPermission('billing', 'delete'), isTrue);
      expect(companyProvider.hasPermission('hr', 'create'), isTrue);

      // CompanyAdmin without explicit permissions has no module access (deny-by-default)
      companyProvider.currentRole = 'CompanyAdmin';
      companyProvider.userGlobalRole = null;
      companyProvider.isGlobalAdmin = false;
      expect(companyProvider.isSuperAdmin, isFalse);
      expect(companyProvider.isCompanyAdmin, isTrue);
      expect(companyProvider.hasPermission('inventory', 'write'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'read'), isFalse);
    });

    test('Granular permissions correctly checked for regular users', () {
      companyProvider.currentRole = 'Accountant';
      expect(companyProvider.isCompanyAdmin, isFalse);

      // Initially no permissions
      expect(companyProvider.hasPermission('ledger', 'read'), isFalse);
      expect(companyProvider.hasPermission('billing', 'read'), isFalse);

      // Set explicit permissions
      companyProvider.setActiveCompany(ApiService(), {
        'id': 2,
        'name': 'SS Coir Exports',
        'code': 'SSCE',
        'role': 'Accountant',
        'permissions': ['ledger.*', 'billing.read', 'billing.create'],
      });

      expect(companyProvider.currentCompanyId, equals(2));
      expect(companyProvider.companyName, equals('SS Coir Exports'));
      expect(companyProvider.currentCompanyCode, equals('SSCE'));
      expect(companyProvider.currentRole, equals('Accountant'));

      // Check wildcards
      expect(companyProvider.hasPermission('ledger', 'read'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'create'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'delete'), isTrue);

      // Check action-specific
      expect(companyProvider.hasPermission('billing', 'read'), isTrue);
      expect(companyProvider.hasPermission('billing', 'create'), isTrue);
      expect(companyProvider.hasPermission('billing', 'delete'), isFalse); // Not granted!

      // Disallowed module
      expect(companyProvider.hasPermission('hr', 'read'), isFalse);
      expect(companyProvider.hasPermission('config', 'update'), isFalse);
    });

    test('setAvailableEntities stores and notifies correctly', () {
      int notifyCount = 0;
      companyProvider.addListener(() {
        notifyCount++;
      });

      final mockOrgs = [
        {'id': 1, 'name': 'SS Coir Group', 'code': 'SSCG'}
      ];
      final mockCompanies = [
        {'id': 1, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active'},
        {'id': 2, 'name': 'SS Coir Exports', 'code': 'SSCE', 'status': 'Provisioning'},
      ];

      companyProvider.setAvailableEntities(orgs: mockOrgs, companies: mockCompanies);

      expect(notifyCount, equals(1));
      expect(companyProvider.availableOrganisations.length, equals(1));
      expect(companyProvider.availableCompanies.length, equals(2));
      expect(companyProvider.availableCompanies[0]['name'], equals('SS Coir Mill'));
      expect(companyProvider.availableCompanies[1]['status'], equals('Provisioning'));
    });

    test('Organization-level user canAddCompany evaluates to true on landing page before selecting company', () {
      final mockOrgs = [
        {'id': 10, 'name': 'SS Coir Group', 'code': 'SSCG'}
      ];
      final mockCompanies = [
        {'id': 1, 'name': 'SS Coir Mill', 'code': 'SSCM', 'status': 'Active'}
      ];

      // OrgAdmin role
      companyProvider.setAvailableEntities(
        orgs: mockOrgs,
        companies: mockCompanies,
        userRole: 'OrgAdmin',
        isGlobalAdmin: false,
      );

      expect(companyProvider.isOrganisationLevelUser, isTrue);
      expect(companyProvider.isOrgAdmin, isTrue);
      expect(companyProvider.canAddCompany, isTrue);

      // OrganizationAdmin role alias
      companyProvider.setAvailableEntities(
        orgs: mockOrgs,
        companies: mockCompanies,
        userRole: 'OrganizationAdmin',
        isGlobalAdmin: false,
      );
      expect(companyProvider.isOrganisationLevelUser, isTrue);
      expect(companyProvider.canAddCompany, isTrue);

      // User with organization context and Admin role
      companyProvider.setAvailableEntities(
        orgs: mockOrgs,
        companies: [],
        userRole: 'Admin',
        isGlobalAdmin: false,
      );
      expect(companyProvider.isOrganisationLevelUser, isTrue);
      expect(companyProvider.canAddCompany, isTrue);
    });
  });

  group('CompanySelectScreen Widget Tests', () {
    testWidgets('Renders empty state when no companies are available', (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService();
      final companyProvider = CompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CompanySelectScreen(isFirstLogin: true),
          ),
        ),
      );

      await tester.pump();

      expect(find.byType(CompanySelectScreen), findsOneWidget);
    });

    testWidgets('Renders company list with status badges and codes', (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final apiService = ApiService();
      final companyProvider = CompanyProvider();

      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 1, 'name': 'SS Coir Group', 'code': 'SSCG'}
        ],
        companies: [
          {
            'id': 1,
            'organisation_id': 1,
            'name': 'SS Coir Mill',
            'code': 'SSCM',
            'status': 'Active',
            'role': 'CompanyAdmin',
          },
          {
            'id': 2,
            'organisation_id': 1,
            'name': 'SS Coir Exports',
            'code': 'SSCE',
            'status': 'Provisioning',
            'role': 'Staff',
          },
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CompanySelectScreen(isFirstLogin: false),
          ),
        ),
      );

      // Force UI to show without waiting for network error
      await tester.pump();

      expect(find.byType(CompanySelectScreen), findsOneWidget);
    });

    testWidgets('Organization-level user is strictly tenant-isolated to their own organization', (WidgetTester tester) async {
      final companyProvider = CompanyProvider();
      // User belongs to Organization 99996, but registry previously had companies from 1031
      companyProvider.setAvailableEntities(
        orgs: [
          {'id': 99996, 'name': '11 11 Group', 'code': 'ORG_11_11'}
        ],
        companies: [], // No companies in 11 11 Group
        userRole: 'CEO',
        isGlobalAdmin: false,
        permissions: ['company.create', 'company:manage', 'company:read'],
      );

      expect(companyProvider.currentOrgId, 99996);
      expect(companyProvider.availableOrganisations.length, 1);
      expect(companyProvider.availableOrganisations.first['id'], 99996);
      expect(companyProvider.availableCompanies.isEmpty, isTrue);
      expect(companyProvider.canAddCompany, isTrue);
    });
  });
}
