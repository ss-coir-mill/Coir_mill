import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../providers/company_provider.dart';
import '../../widgets/custom_scaffold.dart';

class RolePermissionScreen extends StatefulWidget {
  final int? initialRoleId;

  const RolePermissionScreen({Key? key, this.initialRoleId}) : super(key: key);

  @override
  State<RolePermissionScreen> createState() => _RolePermissionScreenState();
}

class _RolePermissionScreenState extends State<RolePermissionScreen>
    with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();
  late TabController _tabController;

  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  // Metadata & Tenant Hierarchy
  List<Map<String, dynamic>> _companies = [];
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _allPermissions = [];
  List<dynamic> _users = [];

  // Role Catalog Filters
  int? _selectedOrgFilter; // null means All
  String _roleSearchQuery = '';

  // Selected Role & Permissions State
  int? _selectedRoleId;
  Map<String, dynamic>? _selectedRole;
  final Set<int> _selectedPermissionIds = {};
  final Set<int> _initialPermissionIds = {};
  String _permissionSearchQuery = '';

  // Tab 2: User Effective Permissions State
  int? _effUserId;
  int? _effCompanyId;
  Map<String, dynamic>? _userEffectiveData;
  bool _loadingEffective = false;
  String? _effError;
  String _effSearchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final futures = await Future.wait([
        _api.fetchRoles(),
        _api.fetchSystemPermissions(),
        _api.fetchOrganisations().catchError((e) {
          debugPrint('[RolePermission] fetchOrganisations error: $e');
          return <Map<String, dynamic>>[];
        }),
        _api.fetchCompanies().catchError((e) {
          debugPrint('[RolePermission] fetchCompanies error: $e');
          return <Map<String, dynamic>>[];
        }),
        _api.getUsers().catchError((e) {
          debugPrint('[RolePermission] getUsers error: $e');
          return <dynamic>[];
        }),
      ]);

      final roles = futures[0] as List<Map<String, dynamic>>;
      final permissions = futures[1] as List<Map<String, dynamic>>;
      final comps = futures[3] as List<Map<String, dynamic>>;
      final users = futures[4];

      int? initialRoleId = widget.initialRoleId;
      if (initialRoleId == null && roles.isNotEmpty) {
        final nonSuper = roles.firstWhere(
          (r) => r['name'] != 'SuperAdmin',
          orElse: () => roles.first,
        );
        initialRoleId = nonSuper['id'] is int
            ? nonSuper['id'] as int
            : int.tryParse(nonSuper['id']?.toString() ?? '');
      }

      int? defaultEffUser;
      if (users.isNotEmpty) {
        final u0 = users.first;
        defaultEffUser = u0['id'] is int ? u0['id'] as int : int.tryParse(u0['id']?.toString() ?? '');
      }

      int? defaultEffComp;
      if (mounted) {
        try {
          final cp = Provider.of<CompanyProvider>(context, listen: false);
          defaultEffComp = cp.currentCompanyId;
        } catch (_) {}
      }
      if (defaultEffComp == null && comps.isNotEmpty) {
        final c0 = comps.first;
        defaultEffComp = c0['id'] is int ? c0['id'] as int : int.tryParse(c0['id']?.toString() ?? '');
      }

      setState(() {
        _roles = roles;
        _allPermissions = permissions;
        _companies = comps;
        _users = users;
        _selectedRoleId = initialRoleId;
        _selectedRole = roles.firstWhere(
          (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id']?.toString() ?? '')) == initialRoleId,
          orElse: () => roles.isNotEmpty ? roles.first : <String, dynamic>{},
        );
        _effUserId = defaultEffUser;
        _effCompanyId = defaultEffComp;
      });

      if (initialRoleId != null) {
        await _loadPermissionsForRole(initialRoleId);
      } else {
        setState(() => _isLoading = false);
      }

      if (_effUserId != null) {
        _loadUserEffectivePermissions(_effUserId!, companyId: _effCompanyId);
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load roles and permissions: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadPermissionsForRole(int roleId) async {
    setState(() => _isLoading = true);
    try {
      final role = _roles.firstWhere(
        (r) => (r['id'] is int ? r['id'] : int.tryParse(r['id']?.toString() ?? '')) == roleId,
        orElse: () => _selectedRole ?? <String, dynamic>{},
      );
      final isSuper = role['name'] == 'SuperAdmin';
      final grantedIds = await _api.fetchRolePermissions(roleId);
      setState(() {
        _selectedPermissionIds.clear();
        if (isSuper) {
          // SuperAdmin automatically has all system permissions
          for (final p in _allPermissions) {
            final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
            _selectedPermissionIds.add(pid);
          }
        } else {
          _selectedPermissionIds.addAll(grantedIds);
        }
        _initialPermissionIds.clear();
        _initialPermissionIds.addAll(_selectedPermissionIds);
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load role permissions: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadUserEffectivePermissions(int userId, {int? companyId}) async {
    setState(() {
      _loadingEffective = true;
      _effError = null;
    });
    try {
      final data = await _api.fetchUserEffectivePermissionsReport(userId, companyId: companyId);
      setState(() {
        _userEffectiveData = data;
        _loadingEffective = false;
      });
    } catch (e) {
      setState(() {
        _effError = 'Failed to load effective permissions: $e';
        _loadingEffective = false;
      });
    }
  }

  static String _formatModuleName(String module) {
    switch (module.toLowerCase().trim()) {
      case 'sales':
        return 'Sales & Invoicing';
      case 'purchases':
        return 'Purchases & Vendors';
      case 'inventory':
        return 'Inventory & Stock';
      case 'production':
        return 'Factory & Production';
      case 'hr':
        return 'HR & Staff';
      case 'payroll':
        return 'Payroll & Wages';
      case 'accounts':
      case 'finance':
      case 'ledger':
        return 'Finance & Accounts';
      case 'assets':
        return 'Machinery & Maintenance';
      case 'vehicles':
      case 'transport':
        return 'Vehicles & Transport';
      case 'users':
        return 'User Accounts & Access';
      case 'roles':
        return 'Role Permissions';
      case 'company':
        return 'Companies & Branches';
      case 'organisation':
      case 'organization':
        return 'Organizations';
      case 'audit':
        return 'Audit & Activity Logs';
      case 'documents':
        return 'Documents & Attachments';
      case 'database':
        return 'Cloud Database';
      case 'config':
      case 'system':
      case 'admin':
        return 'Settings & System';
      case 'reports':
        return 'Reports & Analytics';
      default:
        final clean = module.replaceAll('_', ' ').trim();
        if (clean.isEmpty) return 'General Features';
        return clean.split(' ').map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '').join(' ');
    }
  }

  static IconData _getModuleIcon(String module) {
    switch (module.toLowerCase().trim()) {
      case 'sales':
        return Icons.shopping_cart_outlined;
      case 'purchases':
        return Icons.shopping_bag_outlined;
      case 'inventory':
        return Icons.inventory_2_outlined;
      case 'production':
        return Icons.factory_outlined;
      case 'hr':
        return Icons.people_alt_outlined;
      case 'payroll':
        return Icons.payments_outlined;
      case 'accounts':
      case 'finance':
      case 'ledger':
        return Icons.account_balance_wallet_outlined;
      case 'assets':
        return Icons.precision_manufacturing_outlined;
      case 'vehicles':
      case 'transport':
        return Icons.local_shipping_outlined;
      case 'users':
        return Icons.manage_accounts_outlined;
      case 'roles':
        return Icons.admin_panel_settings_outlined;
      case 'company':
        return Icons.business_outlined;
      case 'organisation':
      case 'organization':
        return Icons.corporate_fare_outlined;
      case 'audit':
        return Icons.history_edu_outlined;
      case 'documents':
        return Icons.attach_file_outlined;
      case 'database':
        return Icons.cloud_done_outlined;
      case 'config':
      case 'system':
      case 'admin':
        return Icons.settings_outlined;
      case 'reports':
        return Icons.assessment_outlined;
      default:
        return Icons.folder_outlined;
    }
  }

  static String _formatProcessName(String proc) {
    final lower = proc.toLowerCase().trim();
    if (lower.isEmpty || lower == 'general operations') {
      return 'Core Operations';
    }
    switch (lower) {
      case 'raw_material_purchases':
      case 'raw materials':
        return 'Raw Material Purchases';
      case 'gst_invoices':
      case 'gst_invoice_items':
      case 'invoices':
        return 'GST Invoices & Items';
      case 'attendances':
      case 'attendance':
        return 'Employee Attendance';
      case 'wage_records':
      case 'wages':
        return 'Wages & Salary Processing';
      case 'payrolls':
      case 'payroll calculation':
        return 'Payroll Disbursements';
      case 'job_work_entries':
      case 'production entries':
        return 'Job Work & Production';
      case 'factory_maintenance_records':
      case 'maintenance':
        return 'Machine Maintenance';
      case 'vehicle_maintenance_records':
      case 'vehicles & assets':
        return 'Vehicles & Transport';
      case 'spare_parts':
        return 'Spare Parts';
      case 'clients':
        return 'Customer Accounts';
      case 'vendors':
        return 'Vendor Accounts';
      case 'products':
        return 'Products & Items';
      case 'expenses':
        return 'Expense Records';
      case 'accounts':
        return 'General Ledger Accounts';
      case 'transactions':
        return 'Journal Transactions';
      case 'master lookups':
        return 'Conversion Units & Ratios';
      case 'attachments':
        return 'File Attachments';
      case 'cloud database':
        return 'Cloud Database Management';
      case 'audit trail':
        return 'System Audit Trail';
      default:
        final clean = proc.replaceAll('_', ' ').trim();
        return clean.split(' ').map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '').join(' ');
    }
  }

  static String _formatActionName(String action) {
    switch (action.toLowerCase().trim()) {
      case 'read':
      case 'view':
        return 'View';
      case 'create':
      case 'add':
        return 'Add / Create';
      case 'update':
      case 'edit':
        return 'Edit';
      case 'delete':
        return 'Delete';
      case 'export':
      case 'download':
        return 'Export';
      case 'approve':
        return 'Approve';
      case 'post':
        return 'Post to Ledger';
      case 'cancel':
        return 'Cancel';
      case 'details_view':
        return 'View Details';
      case 'change_status':
        return 'Activate / Deactivate';
      case 'password_reset':
        return 'Reset Password';
      case 'assign_users':
      case 'company_assign':
        return 'Assign Company';
      case 'company_revoke':
        return 'Remove Company';
      case 'roles_assign':
        return 'Assign Role';
      case 'roles_change':
        return 'Change Role';
      case 'roles_revoke':
        return 'Revoke Role';
      case 'permissions_view':
        return 'View Permissions';
      case 'permissions_grant':
        return 'Grant Permissions';
      case 'permissions_revoke':
        return 'Revoke Permissions';
      case 'effective_permissions_view':
        return 'Check Access';
      case 'database_status_view':
        return 'View DB Status';
      case 'database_provision':
        return 'Setup Cloud DB';
      case 'database_retry':
        return 'Retry DB Setup';
      case 'migration_status_view':
        return 'View Migration';
      case 'view_sensitive':
        return 'View Salaries / PAN';
      case 'spare_parts_manage':
        return 'Manage Spare Parts';
      case 'categories_manage':
        return 'Manage Categories';
      case 'units_configure':
        return 'Configure Units';
      case 'ratios_configure':
        return 'Configure Ratios';
      case 'ratios_view':
        return 'View Ratios';
      case 'calculate':
        return 'Calculate Payroll';
      case 'process':
        return 'Process Payroll';
      case 'pay':
        return 'Disburse Wages';
      case 'record':
        return 'Record Attendance';
      case 'submit':
        return 'Submit';
      case 'print':
        return 'Print Invoices';
      case 'upload':
        return 'Upload Files';
      case 'manage':
        return 'Full Access';
      case 'sync':
        return 'Sync Data';
      default:
        final clean = action.replaceAll('_', ' ').trim();
        if (clean.isEmpty) return 'Access';
        return clean.split(' ').map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '').join(' ');
    }
  }

  static IconData _getActionIcon(String action) {
    switch (action.toLowerCase().trim()) {
      case 'read':
      case 'view':
      case 'details_view':
        return Icons.visibility_outlined;
      case 'create':
      case 'add':
        return Icons.add_circle_outline;
      case 'update':
      case 'edit':
        return Icons.edit_outlined;
      case 'delete':
        return Icons.delete_outline;
      case 'export':
      case 'download':
        return Icons.download_outlined;
      case 'print':
        return Icons.print_outlined;
      case 'upload':
        return Icons.upload_file_outlined;
      case 'approve':
        return Icons.check_circle_outline;
      case 'post':
        return Icons.send_outlined;
      case 'cancel':
        return Icons.cancel_outlined;
      case 'calculate':
      case 'process':
        return Icons.calculate_outlined;
      case 'pay':
        return Icons.payments_outlined;
      case 'record':
        return Icons.how_to_reg_outlined;
      case 'password_reset':
        return Icons.lock_reset;
      case 'assign_users':
      case 'company_assign':
      case 'roles_assign':
        return Icons.person_add_outlined;
      case 'change_status':
        return Icons.toggle_on_outlined;
      case 'view_sensitive':
        return Icons.shield_outlined;
      case 'database_provision':
      case 'database_status_view':
        return Icons.cloud_done_outlined;
      case 'manage':
        return Icons.tune_outlined;
      default:
        return Icons.check_box_outlined;
    }
  }

  static String _getFriendlyScopeName(String scope) {
    switch (scope.toLowerCase().trim()) {
      case 'system':
        return 'Platform-Wide';
      case 'organisation':
      case 'organization':
        return 'Organization-Wide';
      case 'company':
        return 'Company-Specific';
      default:
        return 'Standard';
    }
  }

  List<Map<String, dynamic>> get _filteredRoles {
    if (_roles.isEmpty) return [];

    final list = _roles.where((r) {
      final name = (r['name'] ?? '').toString();
      final code = (r['code'] ?? '').toString();
      final scope = (r['scope'] ?? 'company').toString().toLowerCase();

      // Filter out test artifacts if any
      if (name.toLowerCase().contains('mod_admin')) return false;

      // Search query filter
      if (_roleSearchQuery.trim().isNotEmpty) {
        final q = _roleSearchQuery.trim().toLowerCase();
        final nameLower = name.toLowerCase();
        final codeLower = code.toLowerCase();
        final org = (r['organisation_name'] ?? '').toString().toLowerCase();
        final comp = (r['company_name'] ?? '').toString().toLowerCase();
        final desc = (r['description'] ?? '').toString().toLowerCase();
        if (!nameLower.contains(q) &&
            !codeLower.contains(q) &&
            !org.contains(q) &&
            !comp.contains(q) &&
            !desc.contains(q)) {
          return false;
        }
      }

      // Organization filter if explicitly selected
      if (_selectedOrgFilter != null) {
        if (scope != 'system') {
          final rOrgId = r['organisation_id'] is int
              ? r['organisation_id'] as int
              : int.tryParse((r['organisation_id'] ?? r['organization_id'])?.toString() ?? '');
          if (rOrgId != null && rOrgId != _selectedOrgFilter) return false;
        }
      }

      return true;
    }).toList();

    // Never return an empty list if roles exist in the system
    return list.isNotEmpty ? list : _roles;
  }

  Future<void> _savePermissions() async {
    if (_selectedRoleId == null) return;

    final grantedIds = _selectedPermissionIds.difference(_initialPermissionIds);
    final revokedIds = _initialPermissionIds.difference(_selectedPermissionIds);

    if (grantedIds.isEmpty && revokedIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No permission changes detected.'),
          backgroundColor: Colors.blueGrey,
        ),
      );
      return;
    }

    Map<String, dynamic> findPerm(int id) {
      return _allPermissions.firstWhere(
        (p) => (p['id'] is int ? p['id'] : int.tryParse(p['id'].toString())) == id,
        orElse: () => <String, dynamic>{'id': id, 'permission_code': 'id_$id'},
      );
    }

    bool isSensitive(Map<String, dynamic> p) {
      final code = (p['permission_code'] ?? p['code'] ?? '').toString().toLowerCase();
      final act = (p['action'] ?? '').toString().toLowerCase();
      return code.contains('database') ||
          code.contains('sync') ||
          code.contains('organisation') ||
          code.contains('company.edit') ||
          code.contains('company.change_status') ||
          code.contains('users.change_status') ||
          code.contains('users.roles') ||
          code.contains('roles.') ||
          code.contains('permissions.manage') ||
          code.contains('delete') ||
          code.contains('approve') ||
          code.contains('post') ||
          code.contains('view_sensitive') ||
          act == 'delete' ||
          act == 'manage' ||
          act == 'approve' ||
          act == 'post';
    }

    final grantedPerms = grantedIds.map(findPerm).toList();
    final revokedPerms = revokedIds.map(findPerm).toList();

    final sensitiveGranted = grantedPerms.where(isSensitive).toList();
    final sensitiveRevoked = revokedPerms.where(isSensitive).toList();
    final hasSensitive = sensitiveGranted.isNotEmpty || sensitiveRevoked.isNotEmpty;

    final roleName = _selectedRole?['name']?.toString() ?? 'Role';
    final roleScope = (_selectedRole?['scope'] ?? 'company').toString().toUpperCase();
    final assignedCount = _selectedRole?['assigned_users_count'] ?? 0;

    // Group changes by friendly category
    Map<String, List<String>> groupChanges(List<Map<String, dynamic>> perms) {
      final map = <String, List<String>>{};
      for (final p in perms) {
        final mod = _formatModuleName((p['module'] ?? 'General').toString());
        final proc = _formatProcessName((p['page_name'] ?? '').toString());
        final action = _formatActionName((p['action'] ?? p['permission_code'] ?? 'Action').toString());
        final key = proc.isNotEmpty && proc != 'General Features' ? '$mod • $proc' : mod;
        map.putIfAbsent(key, () => []).add(action);
      }
      return map;
    }

    final grantedGrouped = groupChanges(grantedPerms);
    final revokedGrouped = groupChanges(revokedPerms);

    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = math.min(560.0, math.max(280.0, screenWidth - 48.0));

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: hasSensitive ? Colors.amber.shade100 : Colors.teal.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                hasSensitive ? Icons.warning_amber_rounded : Icons.shield_outlined,
                color: hasSensitive ? Colors.amber.shade900 : Colors.teal,
                size: 24,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Save Changes to "$roleName"?',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const Text(
                    'Review the permissions you updated:',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: dialogWidth,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Role Summary
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.badge_outlined, color: Colors.teal, size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              roleName,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Scope: ${_getFriendlyScopeName(roleScope)} • $assignedCount user(s) currently assigned',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Sensitive Changes Alert in Friendly Terms
                if (hasSensitive) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: Colors.amber.shade900, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Important Permissions Included',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.amber.shade900,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'These changes include Delete, Approval, or Financial posting actions. Please verify before saving.',
                                style: TextStyle(color: Colors.brown.shade900, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // Permissions Being Added
                if (grantedPerms.isNotEmpty) ...[
                  Row(
                    children: [
                      const Icon(Icons.check_circle_outline, color: Colors.teal, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        'Permissions Added (+${grantedPerms.length}):',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.teal.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: grantedGrouped.entries.map((e) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: RichText(
                            text: TextSpan(
                              style: const TextStyle(fontSize: 12, color: Colors.black87),
                              children: [
                                TextSpan(
                                  text: '${e.key}: ',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                TextSpan(text: e.value.join(', ')),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // Permissions Being Removed
                if (revokedPerms.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.remove_circle_outline, color: Colors.red.shade700, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        'Permissions Removed (-${revokedPerms.length}):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.red.shade700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.red.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: revokedGrouped.entries.map((e) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: RichText(
                            text: TextSpan(
                              style: const TextStyle(fontSize: 12, color: Colors.black87),
                              children: [
                                TextSpan(
                                  text: '${e.key}: ',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                TextSpan(text: e.value.join(', ')),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Editing'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Save Changes'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isSaving = true);
    try {
      final success = await _api.updateRolePermissions(_selectedRoleId!, _selectedPermissionIds.toList());
      if (success) {
        setState(() {
          _initialPermissionIds.clear();
          _initialPermissionIds.addAll(_selectedPermissionIds);
          // Update permissions count on role
          if (_selectedRole != null) {
            _selectedRole!['permissions_count'] = _selectedPermissionIds.length;
          }
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permissions updated successfully for role "$roleName".'),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to save permissions. Please check connection and authorization.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error saving permissions: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Role Permissions',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _loadInitialData,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // Navigation Tabs with Clear Human Labels
                    Container(
                      color: Colors.white,
                      child: TabBar(
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: Colors.teal.shade800,
                        unselectedLabelColor: Colors.grey.shade600,
                        indicatorColor: Colors.teal,
                        indicatorWeight: 3,
                        tabs: const [
                          Tab(
                            icon: Icon(Icons.shield_outlined),
                            text: 'Role Permissions',
                          ),
                          Tab(
                            icon: Icon(Icons.badge_outlined),
                            text: 'Check User Access',
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _buildRoleCatalogAndPermissionsTab(),
                          _buildUserEffectivePermissionsTab(),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  // =========================================================================
  // TAB 1: Role Permissions Configuration Matrix
  // =========================================================================

  Widget _buildRoleCatalogAndPermissionsTab() {
    final filteredRoles = _filteredRoles;

    // Ensure a role is selected so permissions are NEVER hidden
    if (_selectedRoleId == null && filteredRoles.isNotEmpty) {
      final firstRole = filteredRoles.first;
      final fid = firstRole['id'] is int ? firstRole['id'] as int : int.parse(firstRole['id'].toString());
      _selectedRoleId = fid;
      _selectedRole = firstRole;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadPermissionsForRole(fid);
      });
    }

    final isSuperAdmin = _selectedRole?['name'] == 'SuperAdmin';

    // Group permissions by Module -> Sub-Feature
    final hierarchicalMap = <String, Map<String, List<Map<String, dynamic>>>>{};
    for (final p in _allPermissions) {
      final mod = (p['module'] ?? 'general').toString().toLowerCase();
      // Filter out test artifacts
      if (mod.contains('mod_admin')) continue;

      final proc = (p['page_name'] ?? 'General Operations').toString();

      if (_permissionSearchQuery.trim().isNotEmpty) {
        final q = _permissionSearchQuery.trim().toLowerCase();
        final code = (p['permission_code'] ?? p['code'] ?? '').toString().toLowerCase();
        final desc = (p['description'] ?? '').toString().toLowerCase();
        final action = (p['action'] ?? '').toString().toLowerCase();
        final friendlyMod = _formatModuleName(mod).toLowerCase();
        final friendlyProc = _formatProcessName(proc).toLowerCase();
        final friendlyAct = _formatActionName(action).toLowerCase();
        if (!mod.contains(q) &&
            !proc.toLowerCase().contains(q) &&
            !code.contains(q) &&
            !desc.contains(q) &&
            !action.contains(q) &&
            !friendlyMod.contains(q) &&
            !friendlyProc.contains(q) &&
            !friendlyAct.contains(q)) {
          continue;
        }
      }

      hierarchicalMap.putIfAbsent(mod, () => {});
      hierarchicalMap[mod]!.putIfAbsent(proc, () => []);
      hierarchicalMap[mod]![proc]!.add(p);
    }

    // Sort modules into natural business order
    final moduleOrder = [
      'sales',
      'purchases',
      'inventory',
      'production',
      'hr',
      'payroll',
      'ledger',
      'audit',
      'assets',
      'vehicles',
      'users',
      'roles',
      'company',
      'organisation',
      'config',
      'documents',
      'database',
      'permissions',
    ];

    final sortedEntries = hierarchicalMap.entries.toList()
      ..sort((a, b) {
        final idxA = moduleOrder.indexOf(a.key.toLowerCase());
        final idxB = moduleOrder.indexOf(b.key.toLowerCase());
        final orderA = idxA == -1 ? 99 : idxA;
        final orderB = idxB == -1 ? 99 : idxB;
        return orderA.compareTo(orderB);
      });

    return Column(
      children: [
        // Role Selector Card
        _buildRoleCatalogHeader(filteredRoles),

        // Selected Role Summary & Permissions
        Expanded(
          child: _selectedRole == null && filteredRoles.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.shield_outlined, size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 12),
                      Text(
                        'No roles found. Please go to Setting & Config -> System -> Roles to create a role first.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // SuperAdmin Universal Privileges Banner
                    if (isSuperAdmin)
                      Container(
                        margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.indigo.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.indigo.shade200),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.verified_user, color: Colors.indigo, size: 22),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'SuperAdmin Universal Access: This role automatically has unrestricted access to all features, settings, and workflows across the entire platform.',
                                style: TextStyle(color: Colors.indigo, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Search & Select All / Clear All Toolbar
                    _buildPermissionToolbar(),

                    // Feature Permission Categories
                    Expanded(
                      child: sortedEntries.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.search_off, size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 8),
                                  const Text('No permissions match your search query.', style: TextStyle(color: Colors.grey)),
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: () => setState(() => _permissionSearchQuery = ''),
                                    child: const Text('Clear Search Filter'),
                                  ),
                                ],
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                              children: sortedEntries.map((modEntry) {
                                final modName = modEntry.key;
                                final processMap = modEntry.value;
                                return _buildModuleCard(modName, processMap, isReadOnly: isSuperAdmin);
                              }).toList(),
                            ),
                    ),

                    // Sticky Save Bar
                    if (!isSuperAdmin) _buildStickySaveBar(),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildRoleCatalogHeader(List<Map<String, dynamic>> filteredRoles) {
    final roleName = _selectedRole?['name']?.toString() ?? 'Select Role';
    final roleScope = _getFriendlyScopeName((_selectedRole?['scope'] ?? '').toString());

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Title
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.manage_accounts, color: Colors.teal, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Select Role to Configure',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    Text(
                      'Tap any role below to view and customize its permissions (Currently viewing: $roleName - $roleScope)',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Horizontal Role Cards Row (Quick 1-Click Selection)
          if (filteredRoles.isNotEmpty)
            SizedBox(
              height: 56,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: filteredRoles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final r = filteredRoles[i];
                  final rid = r['id'] is int ? r['id'] as int : int.parse(r['id'].toString());
                  final rname = r['name']?.toString() ?? 'Role #$rid';
                  final rscope = (r['scope'] ?? 'company').toString().toLowerCase();
                  final isSelected = rid == _selectedRoleId;

                  IconData roleIcon = Icons.shield_outlined;
                  if (rname == 'SuperAdmin') {
                    roleIcon = Icons.verified_user;
                  } else if (rname.contains('Admin')) {
                    roleIcon = Icons.admin_panel_settings;
                  } else if (rname.contains('Owner')) {
                    roleIcon = Icons.corporate_fare;
                  } else if (rname.contains('Manager')) {
                    roleIcon = Icons.badge_outlined;
                  } else if (rname.contains('Read')) {
                    roleIcon = Icons.visibility_outlined;
                  }

                  return InkWell(
                    onTap: () {
                      if (rid != _selectedRoleId) {
                        setState(() {
                          _selectedRoleId = rid;
                          _selectedRole = r;
                        });
                        _loadPermissionsForRole(rid);
                      }
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.teal.shade700 : Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected ? Colors.teal.shade800 : Colors.grey.shade300,
                          width: isSelected ? 1.5 : 1,
                        ),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: Colors.teal.withOpacity(0.2),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(roleIcon, size: 20, color: isSelected ? Colors.white : Colors.teal.shade700),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                rname,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: isSelected ? Colors.white : Colors.black87,
                                ),
                              ),
                              Text(
                                _getFriendlyScopeName(rscope),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: isSelected ? Colors.teal.shade100 : _getScopeColor(rscope),
                                ),
                              ),
                            ],
                          ),
                          if (isSelected) ...[
                            const SizedBox(width: 8),
                            const Icon(Icons.check_circle, size: 16, color: Colors.white),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Color _getScopeColor(String scope) {
    switch (scope.toLowerCase()) {
      case 'system':
        return Colors.purple.shade700;
      case 'organisation':
      case 'organization':
        return Colors.indigo.shade700;
      case 'company':
      default:
        return Colors.teal.shade700;
    }
  }

  bool get _hasUnsavedChanges {
    if (_selectedPermissionIds.length != _initialPermissionIds.length) return true;
    return !_selectedPermissionIds.containsAll(_initialPermissionIds);
  }

  Widget _buildPermissionToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.grey.shade100,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 620;
          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 38,
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search permissions (e.g. sales, invoices, reports, delete)...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.grey.shade300),
                      ),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) => setState(() => _permissionSearchQuery = val),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          backgroundColor: Colors.white,
                        ),
                        onPressed: () {
                          setState(() {
                            for (final p in _allPermissions) {
                              final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                              _selectedPermissionIds.add(pid);
                            }
                          });
                        },
                        icon: const Icon(Icons.check_box_outlined, size: 16, color: Colors.teal),
                        label: const Text('Select All', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          foregroundColor: Colors.red.shade700,
                          backgroundColor: Colors.white,
                        ),
                        onPressed: () {
                          setState(() => _selectedPermissionIds.clear());
                        },
                        icon: const Icon(Icons.clear_all, size: 16),
                        label: const Text('Clear All', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search permissions (e.g. sales, invoices, reports, delete)...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: Colors.grey.shade300),
                      ),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                    style: const TextStyle(fontSize: 12),
                    onChanged: (val) => setState(() => _permissionSearchQuery = val),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  backgroundColor: Colors.white,
                ),
                onPressed: () {
                  setState(() {
                    for (final p in _allPermissions) {
                      final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                      _selectedPermissionIds.add(pid);
                    }
                  });
                },
                icon: const Icon(Icons.check_box_outlined, size: 16, color: Colors.teal),
                label: const Text('Select All', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  foregroundColor: Colors.red.shade700,
                  backgroundColor: Colors.white,
                ),
                onPressed: () {
                  setState(() => _selectedPermissionIds.clear());
                },
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Clear All', style: TextStyle(fontSize: 12)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildModuleCard(
    String moduleName,
    Map<String, List<Map<String, dynamic>>> processMap, {
    bool isReadOnly = false,
  }) {
    int modTotal = 0;
    int modGranted = 0;
    for (final perms in processMap.values) {
      modTotal += perms.length;
      for (final p in perms) {
        final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
        if (_selectedPermissionIds.contains(pid)) modGranted++;
      }
    }

    final friendlyModuleName = _formatModuleName(moduleName);
    final moduleIcon = _getModuleIcon(moduleName);

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Module Header
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(moduleIcon, size: 22, color: Colors.teal.shade800),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        friendlyModuleName,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: modGranted == modTotal
                            ? Colors.teal.shade50
                            : Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: modGranted == modTotal ? Colors.teal.shade300 : Colors.grey.shade300,
                        ),
                      ),
                      child: Text(
                        '$modGranted of $modTotal allowed',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: modGranted == modTotal ? Colors.teal.shade900 : Colors.grey.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!isReadOnly)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () {
                          setState(() {
                            for (final perms in processMap.values) {
                              for (final p in perms) {
                                final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                _selectedPermissionIds.add(pid);
                              }
                            }
                          });
                        },
                        icon: const Icon(Icons.check, size: 14),
                        label: const Text('Allow All', style: TextStyle(fontSize: 12)),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Colors.grey.shade600,
                        ),
                        onPressed: () {
                          setState(() {
                            for (final perms in processMap.values) {
                              for (final p in perms) {
                                final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                _selectedPermissionIds.remove(pid);
                              }
                            }
                          });
                        },
                        icon: const Icon(Icons.close, size: 14),
                        label: const Text('Disable All', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
              ],
            ),
            const Divider(height: 16),

            // Processes in this module
            ...processMap.entries.map((procEntry) {
              final rawProc = procEntry.key;
              final friendlyProc = _formatProcessName(rawProc);
              final perms = procEntry.value;
              final procGranted = perms.where((p) {
                final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                return _selectedPermissionIds.contains(pid);
              }).length;

              // Hide redundant sub-header if identical to module or Core Operations
              final showSubHeader = friendlyProc.toLowerCase() != friendlyModuleName.toLowerCase() &&
                  friendlyProc != 'Core Operations';

              return Padding(
                padding: const EdgeInsets.only(bottom: 12.0),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showSubHeader) ...[
                        Row(
                          children: [
                            const Icon(Icons.arrow_right, size: 18, color: Colors.teal),
                            Flexible(
                              child: Text(
                                friendlyProc,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '($procGranted of ${perms.length} allowed)',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],

                      // High-Contrast Interactive Action Toggles
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: perms.map((p) {
                          final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                          final action = (p['action'] ?? 'action').toString();
                          final friendlyAction = _formatActionName(action);
                          final actionIcon = _getActionIcon(action);
                          final isChecked = _selectedPermissionIds.contains(pid);

                          return InkWell(
                            onTap: isReadOnly
                                ? null
                                : () {
                                    setState(() {
                                      if (isChecked) {
                                        _selectedPermissionIds.remove(pid);
                                      } else {
                                        _selectedPermissionIds.add(pid);
                                      }
                                    });
                                  },
                            borderRadius: BorderRadius.circular(8),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: isChecked ? Colors.teal.shade50 : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isChecked ? Colors.teal.shade600 : Colors.grey.shade300,
                                  width: isChecked ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    isChecked ? Icons.check_box : Icons.check_box_outline_blank,
                                    size: 18,
                                    color: isChecked ? Colors.teal.shade700 : Colors.grey.shade500,
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    actionIcon,
                                    size: 15,
                                    color: isChecked ? Colors.teal.shade800 : Colors.grey.shade600,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    friendlyAction,
                                    style: TextStyle(
                                      fontWeight: isChecked ? FontWeight.bold : FontWeight.w500,
                                      fontSize: 12,
                                      color: isChecked ? Colors.teal.shade900 : Colors.grey.shade800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildStickySaveBar() {
    final hasChanges = _hasUnsavedChanges;
    final roleName = _selectedRole?['name']?.toString() ?? 'Role';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: hasChanges ? Colors.teal.shade300 : Colors.grey.shade200)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 520;
          final statusWidget = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasChanges) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.orange,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  hasChanges
                      ? 'Unsaved Changes • ${_selectedPermissionIds.length} permissions selected'
                      : '${_selectedPermissionIds.length} permissions active for "$roleName"',
                  style: TextStyle(
                    fontSize: 13,
                    color: hasChanges ? Colors.orange.shade900 : Colors.grey.shade800,
                    fontWeight: hasChanges ? FontWeight.bold : FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );

          final saveButton = ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: hasChanges ? Colors.teal : Colors.teal.shade600,
              foregroundColor: Colors.white,
              elevation: hasChanges ? 2 : 0,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: _isSaving ? null : _savePermissions,
            icon: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.check, size: 18),
            label: Text(
              _isSaving ? 'Saving...' : 'Save Changes',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          );

          if (isNarrow) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                statusWidget,
                const SizedBox(height: 8),
                saveButton,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: statusWidget),
              const SizedBox(width: 12),
              saveButton,
            ],
          );
        },
      ),
    );
  }

  // =========================================================================
  // TAB 2: Check User Access (User Effective Permissions Inspector)
  // =========================================================================

  Widget _buildUserEffectivePermissionsTab() {
    if (_effUserId == null && _users.isNotEmpty) {
      final u0 = _users.first;
      final uid = u0['id'] is int ? u0['id'] as int : int.parse(u0['id'].toString());
      _effUserId = uid;
      if (_effCompanyId == null && _companies.isNotEmpty) {
        final c0 = _companies.first;
        _effCompanyId = c0['id'] is int ? c0['id'] as int : int.parse(c0['id'].toString());
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadUserEffectivePermissions(uid, companyId: _effCompanyId);
      });
    }

    return Column(
      children: [
        // User & Company Context Selector
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 16,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Select User Dropdown
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person, color: Colors.indigo, size: 20),
                      const SizedBox(width: 6),
                      const Text('User:', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: Colors.indigo.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.indigo.shade200),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            value: _effUserId,
                            hint: const Text('Select User'),
                            items: _users.map((u) {
                              final uid = u['id'] is int ? u['id'] as int : int.parse(u['id'].toString());
                              final uname = u['name'] ?? u['username'] ?? 'User #$uid';
                              final role = u['role'] ?? '';
                              return DropdownMenuItem<int>(
                                value: uid,
                                child: Text('$uname ($role)'),
                              );
                            }).toList(),
                            onChanged: (newUid) {
                              if (newUid != null) {
                                setState(() => _effUserId = newUid);
                                _loadUserEffectivePermissions(newUid, companyId: _effCompanyId);
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Select Company Context Dropdown
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.business, color: Colors.teal, size: 20),
                      const SizedBox(width: 6),
                      const Text('Company:', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Container(
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            value: _effCompanyId,
                            hint: const Text('Select Company'),
                            items: _companies.map((c) {
                              final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                              final cname = c['name'] ?? 'Company #$cid';
                              return DropdownMenuItem<int>(
                                value: cid,
                                child: Text(cname),
                              );
                            }).toList(),
                            onChanged: (newCid) {
                              if (newCid != null) {
                                setState(() => _effCompanyId = newCid);
                                if (_effUserId != null) {
                                  _loadUserEffectivePermissions(_effUserId!, companyId: newCid);
                                }
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Search Filter
                  SizedBox(
                    width: 220,
                    height: 38,
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Search permissions...',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: Colors.grey.shade300),
                        ),
                        filled: true,
                        fillColor: Colors.grey.shade50,
                      ),
                      style: const TextStyle(fontSize: 12),
                      onChanged: (val) => setState(() => _effSearchQuery = val),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Friendly Informational Banner
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 18, color: Colors.blue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Select a user and company above to check which permissions and actions this user currently has through their assigned role.',
                        style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Effective Permissions Content
        Expanded(
          child: _loadingEffective
              ? const Center(child: CircularProgressIndicator())
              : _effError != null
                  ? Center(child: Text(_effError!, style: const TextStyle(color: Colors.red)))
                  : _userEffectiveData == null
                      ? const Center(child: Text('Select a user and company to inspect effective permissions.'))
                      : _buildEffectivePermissionsList(),
        ),
      ],
    );
  }

  Widget _buildEffectivePermissionsList() {
    final data = _userEffectiveData!;
    final effPermsRaw = (data['effective_permissions'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final roleName = data['role_name']?.toString() ?? 'No Role Assigned';
    final roleScope = (_getFriendlyScopeName((data['role_scope'] ?? 'company').toString()));
    final companyName = data['company_name']?.toString() ?? 'Company #${data['company_id']}';

    final isSuperAdmin = effPermsRaw.contains('*:*') || effPermsRaw.contains('*') || roleName == 'SuperAdmin';

    // Map permissions into friendly groups
    final permLookup = <String, Map<String, dynamic>>{};
    for (final p in _allPermissions) {
      final code = (p['permission_code'] ?? p['code'] ?? '').toString().toLowerCase();
      if (code.isNotEmpty) {
        permLookup[code] = p;
        permLookup[code.replaceAll('.', ':')] = p;
      }
      final mod = (p['module'] ?? '').toString().toLowerCase();
      final act = (p['action'] ?? '').toString().toLowerCase();
      if (mod.isNotEmpty && act.isNotEmpty) {
        permLookup['$mod:$act'] = p;
        permLookup['$mod.$act'] = p;
      }
    }

    // Source list: if SuperAdmin, fall back to all permissions so full details are visible
    final effectiveSourceList = (isSuperAdmin && (effPermsRaw.isEmpty || effPermsRaw.contains('*:*') || effPermsRaw.contains('*')))
        ? _allPermissions.map((p) => (p['permission_code'] ?? '${p['module']}:${p['action']}').toString()).toList()
        : effPermsRaw;

    final filteredPerms = effectiveSourceList.where((p) {
      if (_effSearchQuery.trim().isEmpty) return true;
      final q = _effSearchQuery.trim().toLowerCase();
      return p.toLowerCase().contains(q) ||
          _formatModuleName(p).toLowerCase().contains(q) ||
          _formatProcessName(p).toLowerCase().contains(q) ||
          _formatActionName(p).toLowerCase().contains(q);
    }).toList();

    final groupedEffective = <String, Map<String, List<String>>>{};
    for (final raw in filteredPerms) {
      final lower = raw.toLowerCase().trim();
      if (lower.contains('mod_admin')) continue;
      final matched = permLookup[lower];
      String mod;
      String proc;
      String action;

      if (matched != null) {
        mod = _formatModuleName((matched['module'] ?? 'general').toString());
        proc = _formatProcessName((matched['page_name'] ?? 'General Operations').toString());
        action = _formatActionName((matched['action'] ?? lower).toString());
      } else {
        String modRaw = 'General';
        String procRaw = 'General Operations';
        String actRaw = lower;
        if (lower.contains(':')) {
          final parts = lower.split(':');
          modRaw = parts[0];
          actRaw = parts.sublist(1).join(':');
        } else if (lower.contains('.')) {
          final parts = lower.split('.');
          modRaw = parts[0];
          if (parts.length > 2) {
            procRaw = parts.sublist(1, parts.length - 1).join(' ');
            actRaw = parts.last;
          } else {
            actRaw = parts.last;
          }
        }
        mod = _formatModuleName(modRaw);
        proc = _formatProcessName(procRaw);
        action = _formatActionName(actRaw);
      }

      groupedEffective.putIfAbsent(mod, () => {});
      groupedEffective[mod]!.putIfAbsent(proc, () => []);
      if (!groupedEffective[mod]![proc]!.contains(action)) {
        groupedEffective[mod]![proc]!.add(action);
      }
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Role & User Context Card
        Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 540;
                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.teal.shade50,
                            child: Icon(Icons.person, color: Colors.teal.shade800),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'User: ${data['username']}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Assigned Role: $roleName ($roleScope) in $companyName',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                      ),
                      const SizedBox(height: 8),
                      Chip(
                        avatar: Icon(
                          isSuperAdmin ? Icons.verified_user : Icons.check_circle,
                          size: 16,
                          color: isSuperAdmin ? Colors.indigo : Colors.teal,
                        ),
                        label: Text(
                          isSuperAdmin ? 'Full Universal Access' : '${effPermsRaw.length} Actions Granted',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        backgroundColor: isSuperAdmin ? Colors.indigo.shade50 : Colors.teal.shade50,
                        side: BorderSide(color: isSuperAdmin ? Colors.indigo.shade200 : Colors.teal.shade200),
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: Colors.teal.shade50,
                      child: Icon(Icons.person, color: Colors.teal.shade800),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'User: ${data['username']}',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Assigned Role: $roleName ($roleScope) in $companyName',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                          ),
                        ],
                      ),
                    ),
                    Chip(
                      avatar: Icon(
                        isSuperAdmin ? Icons.verified_user : Icons.check_circle,
                        size: 16,
                        color: isSuperAdmin ? Colors.indigo : Colors.teal,
                      ),
                      label: Text(
                        isSuperAdmin ? 'Full Universal Access' : '${effPermsRaw.length} Actions Granted',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      backgroundColor: isSuperAdmin ? Colors.indigo.shade50 : Colors.teal.shade50,
                      side: BorderSide(color: isSuperAdmin ? Colors.indigo.shade200 : Colors.teal.shade200),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (isSuperAdmin) ...[
          Card(
            color: Colors.indigo.shade50,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: const Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(Icons.verified, color: Colors.indigo, size: 28),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Universal Access: This user has SuperAdmin privileges and has unrestricted access to all features, settings, and data across all companies.',
                      style: TextStyle(color: Colors.indigo, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (groupedEffective.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                effPermsRaw.isEmpty && !isSuperAdmin
                    ? 'This user does not have any active permissions assigned in this company.'
                    : 'No permissions match your search query.',
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          )
        else
          // Grouped Permissions by Business Category
          ...groupedEffective.entries.map((modEntry) {
            final modName = modEntry.key;
            final procMap = modEntry.value;

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(_getModuleIcon(modName), size: 20, color: Colors.teal.shade700),
                        const SizedBox(width: 8),
                        Text(
                          modName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ],
                    ),
                    const Divider(height: 16),
                    ...procMap.entries.map((procEntry) {
                      final procName = procEntry.key;
                      final actions = procEntry.value;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(width: 4),
                            const Icon(Icons.arrow_right, size: 18, color: Colors.teal),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    procName,
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: actions.map((act) {
                                      return Chip(
                                        visualDensity: VisualDensity.compact,
                                        avatar: Icon(_getActionIcon(act), size: 14, color: Colors.teal.shade800),
                                        label: Text(act, style: const TextStyle(fontSize: 11)),
                                        backgroundColor: Colors.teal.shade50,
                                        side: BorderSide(color: Colors.teal.shade200),
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}
