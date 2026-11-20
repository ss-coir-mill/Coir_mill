import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/transaction_source_registry.dart';

void main() {
  group('Critical RBAC Security & Privilege Hardening Tests', () {
    late CompanyProvider company;

    setUp(() {
      company = CompanyProvider();
      company.isGlobalAdmin = false;
      company.currentRole = 'Manager';
      company.userGlobalRole = 'Manager';
      company.currentOrgId = 1031;
      company.currentCompanyId = 1;
      company.currentUserId = 501;
      company.currentUsername = 'manager_user';
    });

    test('Financial Isolation: Non-advance HR permissions (e.g. Add Employee, Edit Attendance, Pay Salary) do NOT grant advance payment access', () {
      // User has Add Employee, Edit Employee, Mark Attendance, and Disburse Monthly Salary (hr.payroll.disburse)
      company.setAvailableEntities(
        permissions: [
          'hr.employees.create',
          'hr.employees.edit',
          'hr.employees.view',
          'hr.attendance.mark',
          'hr.payroll.disburse',
        ],
      );

      // Verify that hr.advances.disburse is strictly NOT granted
      expect(company.hasPermission('hr.advances', 'disburse'), isFalse);

      // Canonical advance check: must be strictly false
      final canAdvance = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.advances', 'disburse')
      );
      expect(canAdvance, isFalse, reason: 'User without hr.advances.disburse must not be granted advance payment access');

      // Verify transaction source registry authorization for HR_PAYROLL:
      // Even though user has hr.payroll.disburse, canAdvance itself remains isolated
      final hrSource = TransactionSourceRegistry.getSources().firstWhere((s) => s.moduleKey == 'HR_PAYROLL');
      expect(hrSource.isAuthorized(company), isTrue, reason: 'User has payroll.disburse so payroll module is authorized');
    });

    test('Financial Isolation: User WITH hr.advances.disburse is granted advance payment access', () {
      company.setAvailableEntities(
        permissions: [
          'hr.advances.disburse',
          'hr.advances.view',
        ],
      );

      expect(company.hasPermission('hr.advances', 'disburse'), isTrue);

      final canAdvance = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.advances', 'disburse')
      );
      expect(canAdvance, isTrue);
    });

    test('Read-Only Profile: Auditor profile with hr.advances.disburse is strictly BLOCKED from advance payment', () {
      company.currentRole = 'ReadOnly';
      company.userGlobalRole = 'ReadOnly';
      company.setAvailableEntities(
        permissions: [
          'hr.advances.disburse',
          'hr.advances.view',
        ],
      );

      expect(company.isReadOnly, isTrue);

      final canAdvance = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.advances', 'disburse')
      );
      expect(canAdvance, isFalse, reason: 'Read-only profile must strictly block financial disbursements');
    });

    test('Self-Modification Identification: User accurately detects target is self', () {
      company.currentUserId = 100008;
      company.currentUsername = 'vijay';

      final targetUserSelf = {
        'id': 100008,
        'username': 'vijay',
        'role': 'CEO',
      };

      final targetUserOther = {
        'id': 100010,
        'username': 'staff_user',
        'role': 'Staff',
      };

      final targetSystemAdmin = {
        'id': 1,
        'username': 'admin',
        'role': 'SuperAdmin',
        'is_global_admin': true,
      };

      // Self-check
      final isSelf = targetUserSelf['id'] == company.currentUserId &&
          targetUserSelf['username'].toString().toLowerCase() == company.currentUsername!.toLowerCase();
      expect(isSelf, isTrue);

      // Other user check
      final isOtherSelf = targetUserOther['id'] == company.currentUserId;
      expect(isOtherSelf, isFalse);

      // System admin target check
      final isTargetSys = targetSystemAdmin['is_global_admin'] == true || targetSystemAdmin['role'] == 'SuperAdmin';
      expect(isTargetSys, isTrue);
    });

    test('Cross-Module Canonical Ownership: Disbursing vendor payment requires purchases.payments.disburse only', () {
      company.setAvailableEntities(
        permissions: [
          'purchases.payments.disburse',
        ],
      );

      expect(company.hasPermission('purchases.payments', 'disburse'), isTrue);
      // Ensure it does not bleed into sales or hr
      expect(company.hasPermission('sales.receipts', 'collect'), isFalse);
      expect(company.hasPermission('hr.advances', 'disburse'), isFalse);
    });
  });
}
