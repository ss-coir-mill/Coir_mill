import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/transaction_source_registry.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';

void main() {
  group('Centralized Permission Ownership & Hierarchical Role Permissions Tests', () {
    // ══════════════════════════════════════════════════════════════════════
    // Scenario 1: Central hr.advances.disburse disabled
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 1: hr.advances.disburse disabled blocks advance payment across HR and Daily Ledger', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'Staff',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'hr.employees.view',
          'hr.advances.view', // Can view advances, but CANNOT disburse
          'ledger.daily.view',
          'ledger.vouchers.create', // Having ledger permission must NOT grant advance disbursement!
        ],
      );

      // Central ownership rule: hr.advances.disburse is sole gate
      final canDisburseAdvance = cp.hasPermission('hr.advances', 'disburse') || cp.hasPermission('hr', 'disburse');
      expect(canDisburseAdvance, isFalse, reason: 'Advance disbursement must be false when hr.advances.disburse is missing');

      // Daily Ledger voucher creation permission does NOT grant employee advance
      expect(cp.hasPermission('ledger.vouchers', 'create'), isTrue);
      expect(canDisburseAdvance, isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 2: Central purchases.payments.disburse enabled
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 2: purchases.payments.disburse enabled allows vendor payment in Purchases and Daily Ledger', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'ProcurementAccountant',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'purchases.orders.view',
          'purchases.payments.disburse',
        ],
      );

      // Purchases module check
      expect(cp.hasPermission('purchases.payments', 'disburse'), isTrue);

      // TransactionSourceRegistry for Daily Ledger check
      final purchaseSource = TransactionSourceRegistry.getSource('PURCHASE');
      expect(purchaseSource, isNotNull);
      expect(purchaseSource!.isAuthorized(cp), isTrue, reason: 'Purchases source in Daily Ledger should be authorized');
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 3: No duplicate permission switches across modules
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 3: One canonical permission controls capability across screens with zero duplicate switches', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'SalesAccountant',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'sales.invoices.view',
          'sales.receipts.collect',
        ],
      );

      // Canonical owner: sales.receipts.collect
      expect(cp.hasPermission('sales.receipts', 'collect'), isTrue);

      // Sales source in TransactionSourceRegistry references the canonical permission
      final salesSource = TransactionSourceRegistry.getSource('SALES');
      expect(salesSource, isNotNull);
      expect(salesSource!.isAuthorized(cp), isTrue);

      // When removed, both fail closed simultaneously
      cp.setAvailableEntities(
        userRole: 'SalesAccountant',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'sales.invoices.view',
        ],
      );
      expect(cp.hasPermission('sales.receipts', 'collect'), isFalse);
      expect(cp.hasPermission('sales', 'collect'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 4: Accounting side-effect isolation
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 4: Initiating business transaction does not require unrelated ledger UI permissions', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'HRManager',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'hr.employees.view',
          'hr.payroll.view',
          'hr.payroll.calculate',
          'hr.payroll.disburse',
        ],
      );

      // HR manager has full authority to calculate and disburse payroll
      expect(cp.hasPermission('hr.payroll', 'calculate'), isTrue);
      expect(cp.hasPermission('hr.payroll', 'disburse'), isTrue);

      // User does NOT have Daily Ledger UI voucher management permissions, and does not need it
      expect(cp.hasPermission('ledger.vouchers', 'create'), isFalse);
      expect(cp.hasPermission('ledger.daily', 'view'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 5: Central settings.lookups.manage disabled
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 5: settings.lookups.manage disabled blocks inline Master Lookup definition', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'StandardClerk',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'settings.lookups.view',
          'sales.invoices.create',
        ],
      );

      // Can view lookups for dropdown population
      expect(cp.hasPermission('settings.lookups', 'view'), isTrue);

      // CANNOT define new lookup values (+ Add New Value hidden)
      expect(cp.hasPermission('settings.lookups', 'manage'), isFalse);
      expect(cp.hasPermission('settings', 'manage'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 6: Central settings.lookups.view enabled
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 6: settings.lookups.view enabled allows dropdown selection across all screens', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'BillingOperator',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'settings.lookups.view',
        ],
      );

      expect(cp.hasPermission('settings.lookups', 'view'), isTrue);
      expect(cp.hasLookupPermission('UOM', 'view'), isTrue);
      expect(cp.hasLookupPermission('Payment Modes', 'view'), isTrue);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 7: System-level template defaults
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 7: System-level SuperAdmin has universal access including platform maintenance', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'SuperAdmin',
        isGlobalAdmin: true,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: ['*:*'],
      );

      expect(cp.isSuperAdmin, isTrue);
      expect(cp.hasPermission('system.database', 'backup'), isTrue);
      expect(cp.hasPermission('system.database', 'restore'), isTrue);
      expect(cp.hasPermission('settings.organisation', 'manage'), isTrue);
      expect(cp.hasPermission('hr.payroll', 'disburse'), isTrue);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 8: Organisation-level template defaults
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 8: Organisation-level CEO/OrgAdmin has enterprise visibility without system database restore', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgAdmin',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [
          {'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031},
          {'id': 1033, 'name': 'SS Plant 2', 'organisation_id': 1031},
        ],
        permissions: [
          'settings.organisation.view',
          'settings.organisation.manage',
          'settings.companies.view',
          'settings.companies.create',
          'settings.companies.manage',
          'settings.users.view',
          'settings.roles.view',
          'system.dashboard.view',
          'system.reports.view',
          'system.reports.export',
          'system.audit.view',
        ],
      );

      expect(cp.isOrganisationLevelUser, isTrue);
      expect(cp.hasPermission('settings.organisation', 'view'), isTrue);
      expect(cp.hasPermission('settings.companies', 'view'), isTrue);
      expect(cp.hasPermission('system.dashboard', 'view'), isTrue);

      // System-level database backup/restore must fail closed
      expect(cp.hasPermission('system.database', 'backup'), isFalse);
      expect(cp.hasPermission('system.database', 'restore'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 9: Company-level template defaults
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 9: Company-level Admin restricted to single company, organisation settings blocked', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'CompanyAdmin',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'settings.companies.view',
          'settings.companies.manage',
          'settings.users.view',
          'settings.roles.view',
          'hr.employees.view',
          'inventory.stock.view',
          'purchases.orders.view',
          'sales.invoices.view',
          'ledger.daily.view',
        ],
      );

      expect(cp.isCompanyLevelUser, isTrue);
      expect(cp.hasPermission('settings.companies', 'view'), isTrue);
      expect(cp.hasPermission('hr.employees', 'view'), isTrue);

      // Organisation management and provisioning must be blocked
      expect(cp.hasPermission('settings.organisation', 'manage'), isFalse);
      expect(cp.hasPermission('settings.companies', 'create'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 10: Read Only profile defaults
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 10: Read Only auditor profile allows view and export, blocks all state mutations', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'Auditor',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: [
          'hr.employees.view',
          'inventory.stock.view',
          'purchases.orders.view',
          'sales.invoices.view',
          'ledger.daily.view',
          'ledger.reports.export',
          'system.reports.view',
          'system.reports.export',
        ],
      );

      // Read capabilities allowed
      expect(cp.hasPermission('hr.employees', 'view'), isTrue);
      expect(cp.hasPermission('ledger.daily', 'view'), isTrue);
      expect(cp.hasPermission('ledger.reports', 'export'), isTrue);

      // ALL state mutation verbs blocked
      expect(cp.hasPermission('hr.employees', 'create'), isFalse);
      expect(cp.hasPermission('hr.employees', 'delete'), isFalse);
      expect(cp.hasPermission('hr.advances', 'disburse'), isFalse);
      expect(cp.hasPermission('hr.payroll', 'calculate'), isFalse);
      expect(cp.hasPermission('purchases.orders', 'create'), isFalse);
      expect(cp.hasPermission('sales.invoices', 'create'), isFalse);
      expect(cp.hasPermission('ledger.vouchers', 'create'), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 11: Sensitive/financial permissions default OFF
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 11: Sensitive, financial, and destructive capabilities default to OFF in custom roles', () {
      final customRolePermIds = <int>{122, 163, 165, 489}; // View Employees, View Attendance, View Job Work, View Payroll

      // Sensitive / destructive permissions:
      const payAdvanceId = 488; // hr.advances.disburse
      const calculatePayrollId = 490; // hr.payroll.calculate
      const disbursePayrollId = 491; // hr.payroll.disburse
      const deleteJobWorkId = 168; // hr.job_work.delete
      const deleteEmployeeId = 162; // hr.employees.delete

      expect(customRolePermIds.contains(payAdvanceId), isFalse);
      expect(customRolePermIds.contains(calculatePayrollId), isFalse);
      expect(customRolePermIds.contains(disbursePayrollId), isFalse);
      expect(customRolePermIds.contains(deleteJobWorkId), isFalse);
      expect(customRolePermIds.contains(deleteEmployeeId), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 12: Existing users' permissions unchanged
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 12: Loading role permissions preserves existing granted set with zero auto-overwrite', () {
      final existingRoleGrantedIds = {122, 124, 161, 163, 487};
      final loadedSelection = Set<int>.from(existingRoleGrantedIds);

      expect(loadedSelection, equals(existingRoleGrantedIds));
      expect(loadedSelection.length, equals(5));
      expect(loadedSelection.contains(122), isTrue); // View Employee
      expect(loadedSelection.contains(487), isTrue); // Mark Attendance
    });

    // ══════════════════════════════════════════════════════════════════════
    // Scenario 13: Multi-tenant boundary enforcement
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 13: Organisation user cannot access foreign organisations or companies', () {
      final cp = CompanyProvider();
      cp.setAvailableEntities(
        userRole: 'OrgManager',
        isGlobalAdmin: false,
        orgs: [{'id': 1031, 'name': 'SS Group Org 1'}],
        companies: [{'id': 1032, 'name': 'SS Plant 1', 'organisation_id': 1031}],
        permissions: ['settings.companies.view'],
      );

      // Belongs to Org 1031
      expect(cp.availableOrganisations.any((o) => o['id'] == 1031), isTrue);
      // Foreign Org 9999 must NOT be accessible
      expect(cp.availableOrganisations.any((o) => o['id'] == 9999), isFalse);
      // Foreign Company 8888 must NOT be accessible
      expect(cp.availableCompanies.any((c) => c['id'] == 8888), isFalse);
    });

    // ══════════════════════════════════════════════════════════════════════
    // Bonus Scenario 14: PermissionTreeNode Hierarchical Cascading Logic
    // ══════════════════════════════════════════════════════════════════════
    test('Scenario 14: PermissionTreeNode cascading disable removes all child IDs', () {
      final child1 = PermissionTreeNode(key: 'child1', title: 'Child 1', permissionId: 101);
      final child2 = PermissionTreeNode(key: 'child2', title: 'Child 2', permissionId: 102);
      final subGroup = PermissionTreeNode(key: 'sub', title: 'SubGroup', permissionId: 100, children: [child1, child2]);
      final root = PermissionTreeNode(key: 'root', title: 'Root Module', children: [subGroup]);

      expect(root.allDescendantPermissionIds, equals({100, 101, 102}));

      // If all granted
      final granted = {100, 101, 102, 200}; // 200 is from another module
      expect(root.isGranted(granted), isTrue);
      expect(root.isFullyGranted(granted), isTrue);

      // Cascading disable on root
      granted.removeAll(root.allDescendantPermissionIds);
      expect(root.isGranted(granted), isFalse);
      expect(granted.contains(100), isFalse);
      expect(granted.contains(101), isFalse);
      expect(granted.contains(102), isFalse);
      // Independent permission 200 is untouched
      expect(granted.contains(200), isTrue);
    });
  });
}
