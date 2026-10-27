import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Targeted Multi-Company & Permission Tests', () {
    late CompanyProvider companyProvider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
    });

    test('Non-superadmin with multiple assigned companies sees all companies and canSwitchCompany is true', () {
      companyProvider.setAvailableEntities(
        orgs: [{'id': 1031, 'name': 'SS GROUP'}],
        companies: [
          {
            'id': 1031,
            'name': 'SS COIR MILL',
            'role': 'Supervisor',
            'permissions': ['sales.read', 'sales.view', 'inventory.read'],
          },
          {
            'id': 1032,
            'name': 'SS COIR SUBSTRATES',
            'role': 'Manager',
            'permissions': ['sales.*', 'inventory.*'],
          },
        ],
        userRole: 'User',
        isGlobalAdmin: false,
      );

      expect(companyProvider.isSuperAdmin, isFalse);
      expect(companyProvider.canSwitchCompany, isTrue);
      expect(companyProvider.availableCompanies.length, equals(2));
    });

    test('Org-level role (Owner) across organization companies enables canSwitchCompany and identical permissions', () {
      companyProvider.setAvailableEntities(
        orgs: [{'id': 1031, 'name': 'SS GROUP'}],
        companies: [
          {
            'id': 1031,
            'name': 'SS COIR MILL',
            'role': 'Owner',
            'organisation_id': 1031,
            'permissions': ['sales.*', 'purchases.*', 'inventory.*', 'ledger.*', 'hr.*'],
          },
          {
            'id': 1032,
            'name': 'SS COIR SUBSTRATES',
            'role': 'Owner',
            'organisation_id': 1031,
            'permissions': ['sales.*', 'purchases.*', 'inventory.*', 'ledger.*', 'hr.*'],
          },
        ],
        userRole: 'Owner',
        isGlobalAdmin: false,
      );

      expect(companyProvider.canSwitchCompany, isTrue);
      expect(companyProvider.availableCompanies.length, equals(2));
      expect(companyProvider.availableCompanies[0]['name'], equals('SS COIR MILL'));
      expect(companyProvider.availableCompanies[1]['name'], equals('SS COIR SUBSTRATES'));
    });

    test('Read-only access grants read, view, list, and module access', () async {
      final api = ApiService();
      await companyProvider.setActiveCompany(api, {
        'id': 1031,
        'name': 'SS COIR MILL',
        'role': 'Supervisor',
        'permissions': [
          'sales.read',
          'purchases.details.view',
          'inventory.products.view',
          'hr.employees.view',
          'ledger.accounts.view',
          'assets.view',
        ],
      });

      expect(companyProvider.hasPermission('sales', 'read'), isTrue);
      expect(companyProvider.hasPermission('sales', 'view'), isTrue);
      expect(companyProvider.hasModuleAccess('sales'), isTrue);
      expect(companyProvider.hasPermission('sales', 'create'), isFalse);
      expect(companyProvider.hasPermission('sales', 'delete'), isFalse);

      expect(companyProvider.hasPermission('purchases', 'read'), isTrue);
      expect(companyProvider.hasPermission('purchases', 'view'), isTrue);
      expect(companyProvider.hasPermission('inventory', 'read'), isTrue);
      expect(companyProvider.hasPermission('hr', 'read'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'read'), isTrue);
      expect(companyProvider.hasPermission('assets', 'read'), isTrue);
    });

    test('Super Admin Context Control is not visible for ordinary users or Owners', () {
      companyProvider.setAvailableEntities(
        orgs: [{'id': 1031, 'name': 'SS GROUP'}],
        companies: [{'id': 1031, 'name': 'SS COIR MILL'}],
        userRole: 'Owner',
        isGlobalAdmin: false,
      );

      // Verify the condition from company_select_screen:
      // companyProvider.isGlobalAdmin && (userGlobalRole == 'SuperAdmin' || currentRole == 'SuperAdmin' || (userGlobalRole == 'Admin' && isGlobalAdmin))
      final showsContextControl = companyProvider.isGlobalAdmin &&
          (companyProvider.userGlobalRole == 'SuperAdmin' ||
           companyProvider.currentRole == 'SuperAdmin' ||
           (companyProvider.userGlobalRole == 'Admin' && companyProvider.isGlobalAdmin));

      expect(showsContextControl, isFalse);
    });

    test('User without Organization permission cannot access Organization and Owner does not bypass permissions', () async {
      final api = ApiService();
      companyProvider.setAvailableEntities(
        orgs: [{'id': 1031, 'name': 'SS GROUP'}],
        companies: [
          {
            'id': 1031,
            'name': 'SS COIR MILL',
            'role': 'Owner',
            'permissions': [
              'sales.invoice.edit',
              'sales.invoice.submit',
              'inventory.products.view',
              'hr.employees.view',
              'ledger.accounts.view',
              'config.items.view',
            ],
          },
        ],
        userRole: 'Owner',
        isGlobalAdmin: false,
      );

      await companyProvider.setActiveCompany(api, {
        'id': 1031,
        'name': 'SS COIR MILL',
        'role': 'Owner',
        'permissions': [
          'sales.invoice.edit',
          'sales.invoice.submit',
          'inventory.products.view',
          'hr.employees.view',
          'ledger.accounts.view',
          'config.items.view',
        ],
      });

      // Owner is NOT system super admin
      expect(companyProvider.isSuperAdmin, isFalse);
      expect(companyProvider.isSystemAdmin, isFalse);

      // Organization access is NOT granted
      expect(companyProvider.hasPermission('organisation', 'read'), isFalse);
      expect(companyProvider.hasPermission('organisation', 'view'), isFalse);
      expect(companyProvider.hasPermission('organisation', 'manage'), isFalse);
      expect(companyProvider.hasPermission('organization', 'read'), isFalse);
      expect(companyProvider.hasPermission('organization', 'manage'), isFalse);
      expect(companyProvider.hasModuleAccess('organisation'), isFalse);
      expect(companyProvider.hasModuleAccess('organization'), isFalse);

      // Display names never show 'Global' for non-system user
      expect(companyProvider.displayOrgName, isNot(equals('Global')));
      expect(companyProvider.displayCompanyName, isNot(equals('Global')));
      expect(companyProvider.displayCompanyName, equals('SS COIR MILL'));
    });

    test('Global option only shows for system-level user (SuperAdmin)', () {
      companyProvider.setAvailableEntities(
        orgs: [],
        companies: [],
        userRole: 'SuperAdmin',
        isGlobalAdmin: true,
      );

      expect(companyProvider.isSuperAdmin, isTrue);
      expect(companyProvider.isSystemAdmin, isTrue);
      expect(companyProvider.displayOrgName, equals('Global'));
      expect(companyProvider.displayCompanyName, equals('Global'));
      expect(companyProvider.hasPermission('organisation', 'manage'), isTrue);
    });

    test('Stale wildcard * in storage is stripped and does not grant organization access to Owner', () async {
      companyProvider.setAvailableEntities(
        orgs: [{'id': 1031, 'name': 'SS GROUP'}],
        companies: [{'id': 1031, 'name': 'SS COIR MILL'}],
        userRole: 'Owner',
        isGlobalAdmin: false,
      );

      final api = ApiService();
      // Simulate company with a stale wildcard in permissions list
      await companyProvider.setActiveCompany(api, {
        'id': 1031,
        'name': 'SS COIR MILL',
        'role': 'Owner',
        'organisation_id': 1031,
        'permissions': ['*', 'sales.invoice.submit', 'company.view'],
      });

      // Wildcard '*' MUST be stripped for non-superadmin Owner
      expect(companyProvider.permissions.contains('*'), isFalse);
      expect(companyProvider.isSuperAdmin, isFalse);

      // Organization access is completely denied
      expect(companyProvider.hasPermission('organisation', 'read'), isFalse);
      expect(companyProvider.hasPermission('organisation', 'manage'), isFalse);
      expect(companyProvider.hasPermission('organization', 'read'), isFalse);
      expect(companyProvider.hasPermission('organization', 'manage'), isFalse);
      expect(companyProvider.hasModuleAccess('organisation'), isFalse);
      expect(companyProvider.hasModuleAccess('organization'), isFalse);

      // Specific granted permission works
      expect(companyProvider.hasPermission('sales', 'invoice.submit'), isTrue);
    });

    test('Same role (Owner) across companies resolves identical permissions on both companies', () async {
      final companyProvider = CompanyProvider();
      final api = ApiService();

      final basePermissions = [
        'sales.invoice.submit',
        'sales.invoice.view',
        'inventory.stock.view',
        'purchase.order.read',
      ];

      // Company 1: SS COIR MILL
      await companyProvider.setActiveCompany(api, {
        'id': 1031,
        'name': 'SS COIR MILL',
        'role': 'Owner',
        'organisation_id': 1031,
        'permissions': List<String>.from(basePermissions),
      });

      final permsCompany1 = Set<String>.from(companyProvider.permissions);

      // Company 2: SS COIR SUBSTRATES
      await companyProvider.setActiveCompany(api, {
        'id': 1032,
        'name': 'SS COIR SUBSTRATES',
        'role': 'Owner',
        'organisation_id': 1032,
        'permissions': List<String>.from(basePermissions),
      });

      final permsCompany2 = Set<String>.from(companyProvider.permissions);

      // Both companies must have identical permissions with no difference
      expect(permsCompany1, isNotEmpty);
      expect(permsCompany2, isNotEmpty);
      expect(permsCompany1, equals(permsCompany2));
      expect(companyProvider.isSuperAdmin, isFalse);
      expect(companyProvider.currentRole, equals('Owner'));
    });
  });
}
