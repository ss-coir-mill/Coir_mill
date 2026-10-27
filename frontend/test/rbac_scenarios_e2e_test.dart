import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RBAC Matrix Scenarios A through E (Frontend Provider & UI Rules)', () {
    late CompanyProvider companyProvider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
    });

    test('Scenario A: Super Admin has universal access across all modules and actions', () {
      companyProvider.isGlobalAdmin = true;
      companyProvider.currentRole = 'SuperAdmin';

      expect(companyProvider.isSuperAdmin, isTrue);
      expect(companyProvider.hasModuleAccess('sales'), isTrue);
      expect(companyProvider.hasModuleAccess('hr'), isTrue);
      expect(companyProvider.hasModuleAccess('ledger'), isTrue);
      expect(companyProvider.hasModuleAccess('inventory'), isTrue);

      expect(companyProvider.hasPermission('sales', 'create'), isTrue);
      expect(companyProvider.hasPermission('sales', 'delete'), isTrue);
      expect(companyProvider.hasPermission('hr', 'approve'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'update'), isTrue);
    });

    test('Scenario B: Sales View Only User can access sales view but mutations are denied', () {
      companyProvider.isGlobalAdmin = false;
      companyProvider.userGlobalRole = null;
      companyProvider.currentRole = 'SalesViewer';

      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'SalesViewer',
        'permissions': ['sales.read'],
      });

      // Permitted
      expect(companyProvider.hasModuleAccess('sales'), isTrue);
      expect(companyProvider.hasPermission('sales', 'read'), isTrue);

      // Denied
      expect(companyProvider.hasPermission('sales', 'create'), isFalse);
      expect(companyProvider.hasPermission('sales', 'update'), isFalse);
      expect(companyProvider.hasPermission('sales', 'delete'), isFalse);
      expect(companyProvider.hasModuleAccess('hr'), isFalse);
      expect(companyProvider.hasModuleAccess('ledger'), isFalse);
      expect(companyProvider.hasModuleAccess('inventory'), isFalse);
    });

    test('Scenario C: Read-Only User has view access across modules but all mutations fail closed', () {
      companyProvider.isGlobalAdmin = false;
      companyProvider.userGlobalRole = null;
      companyProvider.currentRole = 'Auditor';

      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'Auditor',
        'permissions': ['sales.read', 'inventory.read', 'ledger.read'],
      });

      // View operations allowed
      expect(companyProvider.hasModuleAccess('sales'), isTrue);
      expect(companyProvider.hasPermission('sales', 'read'), isTrue);
      expect(companyProvider.hasModuleAccess('inventory'), isTrue);
      expect(companyProvider.hasPermission('inventory', 'read'), isTrue);
      expect(companyProvider.hasModuleAccess('ledger'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'read'), isTrue);

      // Mutations denied
      expect(companyProvider.hasPermission('sales', 'create'), isFalse);
      expect(companyProvider.hasPermission('sales', 'update'), isFalse);
      expect(companyProvider.hasPermission('inventory', 'update'), isFalse);
      expect(companyProvider.hasPermission('inventory', 'delete'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'create'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'update'), isFalse);
    });

    test('Scenario D: No Permissions User enforces deny-by-default even if role name is CompanyAdmin', () {
      companyProvider.isGlobalAdmin = false;
      companyProvider.userGlobalRole = null;
      companyProvider.currentRole = 'CompanyAdmin';

      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'CompanyAdmin',
        'permissions': <String>[], // Explicitly empty
      });

      // Deny by default: no module access, no permissions
      expect(companyProvider.hasModuleAccess('sales'), isFalse);
      expect(companyProvider.hasModuleAccess('purchases'), isFalse);
      expect(companyProvider.hasModuleAccess('inventory'), isFalse);
      expect(companyProvider.hasModuleAccess('hr'), isFalse);
      expect(companyProvider.hasModuleAccess('ledger'), isFalse);

      expect(companyProvider.hasPermission('sales', 'read'), isFalse);
      expect(companyProvider.hasPermission('purchases', 'create'), isFalse);
      expect(companyProvider.hasPermission('hr', 'create'), isFalse);
    });

    test('Scenario E: Multi-Company User isolates permissions per company and clears on logout', () {
      companyProvider.isGlobalAdmin = false;
      companyProvider.userGlobalRole = null;

      // 1. In Company A: Sales operations
      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'Company A',
        'code': 'COA',
        'role': 'SalesManager',
        'permissions': ['sales.read', 'sales.create'],
      });

      expect(companyProvider.currentCompanyId, equals(101));
      expect(companyProvider.hasPermission('sales', 'create'), isTrue);
      expect(companyProvider.hasPermission('inventory', 'read'), isFalse);

      // 2. Switch to Company B: Inventory operations only
      companyProvider.setActiveCompany(ApiService(), {
        'id': 102,
        'name': 'Company B',
        'code': 'COB',
        'role': 'WarehouseSupervisor',
        'permissions': ['inventory.read', 'inventory.update'],
      });

      expect(companyProvider.currentCompanyId, equals(102));
      expect(companyProvider.hasPermission('sales', 'create'), isFalse);
      expect(companyProvider.hasPermission('inventory', 'read'), isTrue);
      expect(companyProvider.hasPermission('inventory', 'update'), isTrue);

      // 3. Logout / Session clearing
      companyProvider.clear();
      expect(companyProvider.currentCompanyId, isNull);
      expect(companyProvider.permissions.isEmpty, isTrue);
      expect(companyProvider.hasPermission('inventory', 'read'), isFalse);
    });

    test('Scenario 8: Switch Company appears only when user has multiple authorized companies', () {
      // Single company: canSwitchCompany is false
      companyProvider.setAvailableEntities(companies: [
        {'id': 101, 'name': 'Solo Company', 'role': 'Staff'}
      ]);
      expect(companyProvider.canSwitchCompany, isFalse);

      // Multiple companies: canSwitchCompany is true
      companyProvider.setAvailableEntities(companies: [
        {'id': 101, 'name': 'Solo Company', 'role': 'Staff'},
        {'id': 102, 'name': 'Second Company', 'role': 'Staff'},
      ]);
      expect(companyProvider.canSwitchCompany, isTrue);
    });

    test('Scenario 2: Company-level user cannot access Settings & Configuration by default', () {
      companyProvider.isGlobalAdmin = false;
      companyProvider.currentRole = 'Staff';
      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'Staff',
        'permissions': ['sales.read'],
      });

      expect(companyProvider.hasPermission('config', 'read'), isFalse);
      expect(companyProvider.hasModuleAccess('config'), isFalse);
      expect(companyProvider.isSuperAdmin, isFalse);
    });
  });
}
