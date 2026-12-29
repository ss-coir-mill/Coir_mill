import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/request_edit_delete_dialog.dart';
import '../../widgets/styled_tab_bar.dart';
import '../../widgets/form_validation_helper.dart';

enum VerificationScreenMode {
  adminConfig,       // Verification Management (Configuration + Grants History)
  dailyGovernance,   // Governance & Verification (Activity Ledger + Edit/Delete Requests)
  full,              // All 4 tabs
}

class VerificationManagementScreen extends StatefulWidget {
  final VerificationScreenMode mode;
  const VerificationManagementScreen({
    super.key,
    this.mode = VerificationScreenMode.adminConfig,
  });

  @override
  State<VerificationManagementScreen> createState() =>
      _VerificationManagementScreenState();
}

class GovernanceVerificationScreen extends StatelessWidget {
  const GovernanceVerificationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const VerificationManagementScreen(mode: VerificationScreenMode.dailyGovernance);
  }
}

class _VerificationManagementScreenState
    extends State<VerificationManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final ApiService _apiService = ApiService();
  late GovernanceService _governanceService;

  bool _isLoading = false;

  // Overview KPI Data
  Map<String, dynamic> _dashboardStats = {
    'pending_verification': 0,
    'awaiting_assignment': 0,
    'verified': 0,
    'rejected': 0,
    'edit_requests': 0,
    'delete_requests': 0,
    'unlock_approved': 0,
    'correction_pending_reverification': 0,
    'completed': 0,
  };

  // Hierarchy & Policies Data
  Map<String, dynamic> _sectionPolicies = {};
  Map<String, dynamic> _processPolicies = {};
  List<dynamic> _modules = [];
  List<Map<String, dynamic>> _eligibleVerifiers = [];

  // Verification Scope: 'global' or 'section_action'
  String _configScope = 'global';

  // Global Config Working State
  bool _globalEnabled = false;
  List<int> _globalVerifierIds = [];
  DateTime? _globalStartDateTime;
  DateTime? _globalEndDateTime;

  // Section Inline Working State
  final Map<String, bool> _sectionEnabledState = {};
  final Map<String, List<int>> _sectionVerifierState = {};
  final Map<String, DateTime?> _sectionStartState = {};
  final Map<String, DateTime?> _sectionEndState = {};

  // Process / Action Inline Working State
  final Map<String, bool> _processEnabledState = {};
  final Map<String, List<int>> _processVerifierState = {};
  final Map<String, DateTime?> _processStartState = {};
  final Map<String, DateTime?> _processEndState = {};

  // Activity Ledger Working State
  List<Map<String, dynamic>> _activityRecords = [];
  String _selectedSectionFilter = 'all';
  String _selectedStatusFilter = 'all';
  final TextEditingController _searchController = TextEditingController();

  // Edit & Delete Requests State
  List<Map<String, dynamic>> _editDeleteRequests = [];
  String _requestStatusFilter = 'all';

  // Grants & Policy History State
  List<Map<String, dynamic>> _grants = [];
  List<Map<String, dynamic>> _policyHistory = [];
  String _grantsFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    final tabCount = widget.mode == VerificationScreenMode.full ? 4 : 2;
    _tabController = TabController(length: tabCount, vsync: this);
    _governanceService = GovernanceService(_apiService);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    await _apiService.initBaseUrl();

    Map<String, dynamic> hierData = {};
    Map<String, dynamic> statsData = {};
    List<Map<String, dynamic>> verifiersData = [];
    Map<String, dynamic> activityData = {};
    List<Map<String, dynamic>> requestsData = [];

    // 1. Fetch Hierarchy Config (Only for policy admin modes)
    if (widget.mode != VerificationScreenMode.dailyGovernance) {
      try {
        hierData = await _governanceService.getHierarchyConfig();
      } catch (e) {
        debugPrint('[VerificationScreen] getHierarchyConfig error: $e');
      }

      // 2. Fetch Eligible Verifiers
      try {
        verifiersData = await _governanceService.getEligibleVerifiers();
      } catch (e) {
        debugPrint('[VerificationScreen] getEligibleVerifiers error: $e');
      }
    }

    if (verifiersData.isEmpty) {
      try {
        final usersList = await _apiService.getUsers();
        verifiersData = usersList.map((u) {
          final m = Map<String, dynamic>.from(u as Map);
          return {
            'id': m['id'] is int ? m['id'] : int.tryParse(m['id']?.toString() ?? '0') ?? 0,
            'username': m['username'] ?? m['name'] ?? 'User #${m['id']}',
            'role': m['role_name'] ?? m['role'] ?? 'Staff',
            'designation': m['designation'],
          };
        }).toList();
      } catch (e) {
        debugPrint('[VerificationScreen] fallback getUsers error: $e');
      }
    }

    // 3. Fetch Dashboard Stats
    try {
      statsData = await _governanceService.getDashboardStats();
    } catch (e) {
      debugPrint('[VerificationScreen] getDashboardStats error: $e');
    }

    // 4. Fetch Activity Ledger
    try {
      activityData = await _governanceService.getActivityLedger(
        section: _selectedSectionFilter == 'all' ? null : _selectedSectionFilter,
        statusFilter: _selectedStatusFilter == 'all' ? null : _selectedStatusFilter,
        search: _searchController.text.trim().isEmpty ? null : _searchController.text.trim(),
      );
    } catch (e) {
      debugPrint('[VerificationScreen] getActivityLedger error: $e');
    }

    // 5. Fetch Edit/Delete Requests
    try {
      requestsData = await _governanceService.getEditDeleteRequests(
        status: _requestStatusFilter == 'all' ? null : _requestStatusFilter,
      );
    } catch (e) {
      debugPrint('[VerificationScreen] getEditDeleteRequests error: $e');
    }

    // 6. Fetch Unlock Grants
    List<Map<String, dynamic>> grantsData = [];
    try {
      grantsData = await _governanceService.getGrants(
        status: _grantsFilter == 'ALL' ? null : _grantsFilter,
      );
    } catch (e) {
      debugPrint('[VerificationScreen] getGrants error: $e');
    }

    // 7. Fetch Policy Version History
    List<Map<String, dynamic>> historyData = [];
    try {
      historyData = await _governanceService.getPolicyHistory(limit: 50);
    } catch (e) {
      debugPrint('[VerificationScreen] getPolicyHistory error: $e');
    }

    final gp = hierData['global_policy'] as Map<String, dynamic>?;

    setState(() {
      if (gp != null) {
        _globalEnabled = gp['verification_required'] == true && gp['status'] == 'active';
        _globalVerifierIds = List<int>.from(gp['assigned_verifier_ids'] ?? []);
        _globalStartDateTime = gp['start_date_time'] != null ? DateTime.tryParse(gp['start_date_time']) : null;
        final isInf = gp['is_infinite'] ?? true;
        _globalEndDateTime = isInf ? null : (gp['end_date_time'] != null ? DateTime.tryParse(gp['end_date_time']) : null);
      }

      _sectionPolicies = Map<String, dynamic>.from(hierData['section_policies'] ?? {});
      _processPolicies = Map<String, dynamic>.from(hierData['process_policies'] ?? {});
      final hierObj = hierData['hierarchy'] as Map<String, dynamic>? ?? {};
      final fetchedModules = hierObj['modules'] as List<dynamic>? ?? [];

      _modules = fetchedModules.isNotEmpty ? fetchedModules : _getDefaultTaxonomy();

      // Initialize Section and Action working state
      for (var m in _modules) {
        final sections = m['sections'] as List<dynamic>? ?? [];
        for (var s in sections) {
          final sName = s['section_name'] as String;
          final pol = _sectionPolicies[sName];
          final active = pol != null && pol['verification_required'] == true && pol['status'] == 'active';
          _sectionEnabledState[sName] = active;
          _sectionVerifierState[sName] = List<int>.from(pol?['assigned_verifier_ids'] ?? []);
          _sectionStartState[sName] = pol?['start_date_time'] != null ? DateTime.tryParse(pol!['start_date_time']) : null;
          final isInf = pol?['is_infinite'] ?? true;
          _sectionEndState[sName] = isInf ? null : (pol?['end_date_time'] != null ? DateTime.tryParse(pol!['end_date_time']) : null);

          final procs = s['processes'] as List<dynamic>? ?? [];
          for (var p in procs) {
            final pCode = p['code'] as String;
            final pPol = _processPolicies[pCode];
            final pActive = pPol != null && pPol['config_mode'] == 'custom_on' && pPol['verification_required'] == true && pPol['status'] == 'active';
            _processEnabledState[pCode] = pActive;
            _processVerifierState[pCode] = List<int>.from(pPol?['assigned_verifier_ids'] ?? []);
            _processStartState[pCode] = pPol?['start_date_time'] != null ? DateTime.tryParse(pPol!['start_date_time']) : null;
            final pInf = pPol?['is_infinite'] ?? true;
            _processEndState[pCode] = pInf ? null : (pPol?['end_date_time'] != null ? DateTime.tryParse(pPol!['end_date_time']) : null);
          }
        }
      }

      if (statsData.isNotEmpty) _dashboardStats = statsData;
      _eligibleVerifiers = verifiersData;
      _activityRecords = (activityData['records'] as List<dynamic>? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _editDeleteRequests = requestsData;
      _grants = grantsData;
      _policyHistory = historyData;
      _isLoading = false;
    });
  }

  List<dynamic> _getDefaultTaxonomy() {
    return [
      {
        'module_name': 'hr',
        'sections': [
          {
            'section_name': 'Employees',
            'processes': [
              {'code': 'hr.employees.create', 'name': 'Add Employee'},
              {'code': 'hr.employees.view', 'name': 'View Employee Directory'},
              {'code': 'hr.employees.edit', 'name': 'Edit Employee Details'},
              {'code': 'hr.employees.delete', 'name': 'Delete / Deactivate Employee'},
              {'code': 'hr.employees.verify', 'name': 'Verify and Seal Employee Records'},
            ]
          },
          {
            'section_name': 'Payroll',
            'processes': [
              {'code': 'hr.payroll.calculate', 'name': 'Calculate Monthly Payroll'},
              {'code': 'hr.payroll.view', 'name': 'View Payroll Runs & Slips'},
              {'code': 'hr.payroll.disburse', 'name': 'Disburse Salary Payments'},
            ]
          },
          {
            'section_name': 'Attendance',
            'processes': [
              {'code': 'hr.attendance.mark', 'name': 'Mark Daily Attendance'},
              {'code': 'hr.attendance.view', 'name': 'View Attendance Calendar'},
            ]
          },
          {
            'section_name': 'Advances',
            'processes': [
              {'code': 'hr.advances.create', 'name': 'Record Advance Request'},
              {'code': 'hr.advances.view', 'name': 'View Salary Advances'},
              {'code': 'hr.advances.disburse', 'name': 'Disburse Salary Advance Funds'},
            ]
          },
          {
            'section_name': 'Job Work',
            'processes': [
              {'code': 'hr.job_work.create', 'name': 'Record Job Work Entry'},
              {'code': 'hr.job_work.view', 'name': 'View Job Work Logs'},
              {'code': 'hr.job_work.edit', 'name': 'Edit Job Work Entry'},
              {'code': 'hr.job_work.delete', 'name': 'Delete Job Work Entry'},
            ]
          },
        ]
      },
      {
        'module_name': 'inventory',
        'sections': [
          {
            'section_name': 'Adjustments',
            'processes': [
              {'code': 'inventory.adjustments.create', 'name': 'Record Stock Adjustment'},
              {'code': 'inventory.adjustments.view', 'name': 'View Stock Adjustment History'},
            ]
          },
          {
            'section_name': 'Items Catalog',
            'processes': [
              {'code': 'inventory.items.manage', 'name': 'Manage Inventory Item Master'},
            ]
          },
          {
            'section_name': 'Movements',
            'processes': [
              {'code': 'inventory.movements.view', 'name': 'View Stock Movement Ledger'},
            ]
          },
          {
            'section_name': 'Stock Summary',
            'processes': [
              {'code': 'inventory.stock.view', 'name': 'View Real-Time Stock Balances'},
            ]
          },
          {
            'section_name': 'Transfers',
            'processes': [
              {'code': 'inventory.transfers.manage', 'name': 'Manage Inter-Branch Transfers'},
            ]
          },
          {
            'section_name': 'Valuation',
            'processes': [
              {'code': 'inventory.valuation.view', 'name': 'View Financial Stock Valuation'},
            ]
          },
        ]
      },
      {
        'module_name': 'purchases',
        'sections': [
          {
            'section_name': 'Purchases',
            'processes': [
              {'code': 'purchases.orders.create', 'name': 'Record Raw Material Purchase'},
              {'code': 'purchases.orders.view', 'name': 'View Purchase Inward Orders'},
              {'code': 'purchases.orders.edit', 'name': 'Edit Purchase Order'},
              {'code': 'purchases.orders.cancel', 'name': 'Cancel / Reverse Purchase Order'},
              {'code': 'purchases.payments.disburse', 'name': 'Disburse Vendor Payment'},
            ]
          },
          {
            'section_name': 'Vendors',
            'processes': [
              {'code': 'purchases.vendors.create', 'name': 'Add Supplier'},
              {'code': 'purchases.vendors.view', 'name': 'View Vendor Directory'},
              {'code': 'purchases.vendors.edit', 'name': 'Edit Supplier Details & Terms'},
            ]
          },
        ]
      },
      {
        'module_name': 'sales',
        'sections': [
          {
            'section_name': 'Invoicing',
            'processes': [
              {'code': 'sales.invoices.create', 'name': 'Create Sales Invoice & Dispatch'},
              {'code': 'sales.invoices.view', 'name': 'View Sales Invoices & Orders'},
              {'code': 'sales.invoices.edit', 'name': 'Edit Sales Invoice'},
              {'code': 'sales.invoices.cancel', 'name': 'Cancel Sales Invoice / Issue Credit Note'},
              {'code': 'sales.receipts.collect', 'name': 'Collect Customer Payment Receipt'},
            ]
          },
          {
            'section_name': 'Customers',
            'processes': [
              {'code': 'sales.customers.create', 'name': 'Add Customer'},
              {'code': 'sales.customers.view', 'name': 'View Customer Directory'},
              {'code': 'sales.customers.edit', 'name': 'Edit Customer Details & Credit Limits'},
            ]
          },
        ]
      },
      {
        'module_name': 'production',
        'sections': [
          {
            'section_name': 'Daily Processing',
            'processes': [
              {'code': 'production.logs.create', 'name': 'Record Daily Processing Batch'},
              {'code': 'production.logs.view', 'name': 'View Daily Production Yield Logs'},
              {'code': 'production.logs.edit', 'name': 'Edit Production Batch Entry'},
              {'code': 'production.logs.delete', 'name': 'Delete Production Batch Entry'},
            ]
          },
          {
            'section_name': 'Production Reports',
            'processes': [
              {'code': 'production.reports.view', 'name': 'View Yield & Wastage Analytics'},
            ]
          },
        ]
      },
      {
        'module_name': 'ledger',
        'sections': [
          {
            'section_name': 'Daily Ledger',
            'processes': [
              {'code': 'ledger.vouchers.create', 'name': 'Post Financial Voucher'},
              {'code': 'ledger.daily.view', 'name': 'View Daily Ledger & Cash Book'},
              {'code': 'ledger.vouchers.edit', 'name': 'Edit Financial Voucher'},
              {'code': 'ledger.vouchers.reverse', 'name': 'Reverse Financial Voucher'},
              {'code': 'ledger.transfers.create', 'name': 'Transfer Liquidity Between Accounts'},
              {'code': 'ledger.balance.recalculate', 'name': 'Force Balance Synchronization'},
            ]
          },
          {
            'section_name': 'Payment Accounts',
            'processes': [
              {'code': 'ledger.accounts.manage', 'name': 'Manage Bank Accounts & Opening Balances'},
              {'code': 'ledger.accounts.view', 'name': 'View Payment Accounts & Balances'},
            ]
          },
          {
            'section_name': 'Reconciliation',
            'processes': [
              {'code': 'ledger.reconciliation.perform', 'name': 'Reconcile Daily Cash & Bank Books'},
            ]
          },
          {
            'section_name': 'Reports',
            'processes': [
              {'code': 'ledger.reports.export', 'name': 'Export Ledger & Cash Books'},
            ]
          },
        ]
      },
      {
        'module_name': 'assets',
        'sections': [
          {
            'section_name': 'Asset Register',
            'processes': [
              {'code': 'assets.registry.create', 'name': 'Register New Asset'},
              {'code': 'assets.registry.view', 'name': 'View Plant Asset Register'},
              {'code': 'assets.registry.edit', 'name': 'Edit Asset Details'},
              {'code': 'assets.registry.delete', 'name': 'Decommission / Retire Asset'},
            ]
          },
          {
            'section_name': 'Maintenance',
            'processes': [
              {'code': 'assets.maintenance.create', 'name': 'Log Maintenance Ticket & Services'},
              {'code': 'assets.maintenance.view', 'name': 'View Maintenance Records & History'},
              {'code': 'assets.maintenance.edit', 'name': 'Edit Maintenance Ticket'},
              {'code': 'assets.maintenance.pay', 'name': 'Pay Maintenance Bills'},
            ]
          },
        ]
      },
      {
        'module_name': 'settings',
        'sections': [
          {
            'section_name': 'Users',
            'processes': [
              {'code': 'settings.users.create', 'name': 'Add New System User'},
              {'code': 'settings.users.view', 'name': 'View User Accounts Directory'},
              {'code': 'settings.users.edit', 'name': 'Edit User Credentials & Reset Password'},
              {'code': 'settings.users.assign_role', 'name': 'Assign or Change User Roles'},
              {'code': 'settings.users.delete', 'name': 'Deactivate / Delete User'},
            ]
          },
          {
            'section_name': 'Companies',
            'processes': [
              {'code': 'settings.companies.create', 'name': 'Provision New Operating Company'},
              {'code': 'settings.companies.view', 'name': 'View Operating Companies & Branches'},
              {'code': 'settings.companies.manage', 'name': 'Manage Company Profile'},
            ]
          },
          {
            'section_name': 'Roles',
            'processes': [
              {'code': 'settings.roles.manage', 'name': 'Manage Roles & Permission Toggles'},
              {'code': 'settings.roles.view', 'name': 'View Roles & Permission Matrix'},
            ]
          },
        ]
      },
    ];
  }

  void _showMessage(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ===========================================================================
  // BUILD SCREEN
  // ===========================================================================
  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final isAdminConfig = widget.mode == VerificationScreenMode.adminConfig;
    final isDailyGov = widget.mode == VerificationScreenMode.dailyGovernance;

    // Authoritative Access Guards
    if (isAdminConfig && !company.canAccessVerificationManagement) {
      return CustomScaffold(
        title: 'Verification Management',
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.gpp_bad_outlined, size: 64, color: Colors.redAccent),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'You do not have authorization to access Verification Management.\nContact a System-level administrator.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (isDailyGov && !company.canAccessGovernanceVerification) {
      return CustomScaffold(
        title: 'Governance & Verification',
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.shield_outlined, size: 64, color: Colors.orangeAccent),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  'You do not have an active verification assignment or role permission\nto access Governance & Verification.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final String screenTitle = isDailyGov
        ? 'Governance & Verification'
        : 'Verification Management';

    final List<Widget> tabs = [];
    final List<Widget> views = [];

    if (isAdminConfig) {
      tabs.addAll(const [
        Tab(icon: Icon(Icons.tune), text: 'Verification Configuration'),
        Tab(icon: Icon(Icons.history), text: 'Grants & Policy History'),
      ]);
      views.addAll([
        _buildVerificationConfigurationTab(),
        _buildGrantsAndHistoryTab(),
      ]);
    } else if (isDailyGov) {
      tabs.addAll(const [
        Tab(icon: Icon(Icons.shield_outlined), text: 'Record Verification Ledger'),
        Tab(icon: Icon(Icons.rule_folder_outlined), text: 'Edit / Delete Requests'),
      ]);
      views.addAll([
        _buildGovernanceActivityTab(),
        _buildEditDeleteRequestsTab(),
      ]);
    } else {
      tabs.addAll(const [
        Tab(icon: Icon(Icons.tune), text: 'Verification Configuration'),
        Tab(icon: Icon(Icons.shield_outlined), text: 'Record Verification Ledger'),
        Tab(icon: Icon(Icons.rule_folder_outlined), text: 'Edit / Delete Requests'),
        Tab(icon: Icon(Icons.history), text: 'Grants & Policy History'),
      ]);
      views.addAll([
        _buildVerificationConfigurationTab(),
        _buildGovernanceActivityTab(),
        _buildEditDeleteRequestsTab(),
        _buildGrantsAndHistoryTab(),
      ]);
    }

    return CustomScaffold(
      title: screenTitle,
      body: Column(
        children: [
          AppStyledTabBar(
            controller: _tabController,
            isSecondary: true,
            tabs: tabs,
          ),
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: views,
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // DATE TIME HELPERS & FORMATTING
  // ===========================================================================
  Future<DateTime?> _pickDateTime(BuildContext context, DateTime? initial) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (d == null) return null;
    if (!context.mounted) return null;
    final t = await showTimePicker(
      context: context,
      initialTime: initial != null
          ? TimeOfDay.fromDateTime(initial)
          : const TimeOfDay(hour: 9, minute: 0),
    );
    if (t == null) return DateTime(d.year, d.month, d.day, 0, 0);
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return '';
    final d = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    return '$d $h:$m $period';
  }

  // ===========================================================================
  // REUSABLE USER & DATE SELECTION CONTROLS
  // ===========================================================================
  Widget _buildUserSelectorField({
    required List<int> selectedUserIds,
    required ValueChanged<List<int>> onSelectionChanged,
  }) {
    final assignedUsers = _eligibleVerifiers
        .where((u) => selectedUserIds.contains((u['id'] as num).toInt()))
        .toList();

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(Icons.person_outline, size: 18, color: Colors.indigo.shade400),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'User to Handle & Verify (by User Role):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.arrow_drop_down, size: 18),
                label: Text(
                  assignedUsers.isEmpty ? 'Select Users' : 'Edit (${assignedUsers.length})',
                  style: const TextStyle(fontSize: 12),
                ),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                onPressed: () => _openVerifierSelectorDialog(
                  selectedIds: selectedUserIds,
                  onSelectionChanged: onSelectionChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (assignedUsers.isEmpty)
            Text(
              '⚠️ No user assigned (Will enter "Awaiting Assignment" on entry)',
              style: TextStyle(fontSize: 12, color: Colors.amber.shade900, fontStyle: FontStyle.italic),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: assignedUsers.map((u) {
                final uid = (u['id'] as num).toInt();
                return Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: Colors.indigo.shade50,
                  avatar: CircleAvatar(
                    radius: 10,
                    backgroundColor: Colors.indigo.shade800,
                    child: Text(
                      (u['username'] ?? 'U')[0].toUpperCase(),
                      style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                  label: Text(
                    '${u['username']} (${u['role'] ?? 'Staff'})',
                    style: TextStyle(fontSize: 11, color: Colors.indigo.shade900, fontWeight: FontWeight.w600),
                  ),
                  deleteIcon: const Icon(Icons.close, size: 14),
                  onDeleted: () {
                    final newIds = List<int>.from(selectedUserIds)..remove(uid);
                    onSelectionChanged(newIds);
                  },
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildAccessDateRow({
    required DateTime? startDateTime,
    required DateTime? endDateTime,
    required ValueChanged<DateTime?> onStartChanged,
    required ValueChanged<DateTime?> onEndChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.date_range, size: 18, color: Colors.indigo.shade800),
              const SizedBox(width: 6),
              const Text(
                'Access Date & Time (Start / End / Infinity):',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              // Start Date & Time
              InkWell(
                onTap: () async {
                  final picked = await _pickDateTime(context, startDateTime);
                  if (picked != null) onStartChanged(picked);
                },
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.calendar_today, size: 14, color: Colors.blueGrey),
                      const SizedBox(width: 6),
                      Text(
                        startDateTime == null ? 'Start: Immediate' : 'Start: ${_formatDateTime(startDateTime)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                      if (startDateTime != null) ...[
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () => onStartChanged(null),
                          child: const Icon(Icons.clear, size: 14, color: Colors.grey),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // End Date & Time / Infinity
              InkWell(
                onTap: () async {
                  final picked = await _pickDateTime(context, endDateTime);
                  if (picked != null) onEndChanged(picked);
                },
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: endDateTime == null ? Colors.teal.shade50 : Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: endDateTime == null ? Colors.teal.shade300 : Colors.grey.shade300),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        endDateTime == null ? Icons.all_inclusive : Icons.event_busy,
                        size: 16,
                        color: endDateTime == null ? Colors.teal.shade800 : Colors.deepOrange,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        endDateTime == null
                            ? 'End: ♾️ Infinity Access (Default)'
                            : 'End: ${_formatDateTime(endDateTime)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: endDateTime == null ? Colors.teal.shade900 : Colors.grey.shade900,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (endDateTime != null)
                        GestureDetector(
                          onTap: () => onEndChanged(null),
                          child: const Tooltip(
                            message: 'Reset to Infinity Access',
                            child: Icon(Icons.clear, size: 14, color: Colors.red),
                          ),
                        )
                      else
                        const Icon(Icons.edit, size: 13, color: Colors.teal),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildScopeSegment({
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? Colors.indigo.shade800 : Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          boxShadow: isSelected
              ? [BoxShadow(color: Colors.indigo.withValues(alpha: 0.3), blurRadius: 4, offset: const Offset(0, 2))]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: isSelected ? Colors.white : Colors.grey.shade700),
            const SizedBox(width: 8),
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: isSelected ? Colors.white : Colors.grey.shade800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 1: VERIFICATION CONFIGURATION (FEATURE A)
  // ===========================================================================
  Widget _buildVerificationConfigurationTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // Header Description Card
          Card(
            color: Colors.blue.shade50,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.blue.shade800, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Configure verification requirements across your mill operations. '
                      'Rules evaluate by hierarchy: Process > Section > Global. '
                      'Fixed Rule: ANY ONE ASSIGNED USER CAN APPROVE.',
                      style: TextStyle(fontSize: 13, color: Colors.blue.shade900, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Scope Switcher: Global | Section/Action
          Center(
            child: Container(
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.grey.shade200,
                borderRadius: BorderRadius.circular(25),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildScopeSegment(
                    title: 'Global',
                    icon: Icons.public,
                    isSelected: _configScope == 'global',
                    onTap: () => setState(() => _configScope = 'global'),
                  ),
                  _buildScopeSegment(
                    title: 'Section / Action',
                    icon: Icons.account_tree_outlined,
                    isSelected: _configScope == 'section_action',
                    onTap: () => setState(() => _configScope = 'section_action'),
                  ),
                ],
              ),
            ),
          ),

          // Scope Body
          if (_configScope == 'global') ...[
            _buildGlobalVerificationCard(),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Business Sections & Actions',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Toggle ON for entire section, or toggle OFF to configure individual actions below.',
                        style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _loadAllData,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Refresh'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isLoading && _modules.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40.0),
                child: Center(
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('Loading sections and actions from server...', style: TextStyle(fontSize: 13, color: Colors.blueGrey)),
                    ],
                  ),
                ),
              )
            else if (_modules.isEmpty)
              Card(
                color: Colors.amber.shade50,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: 40, color: Colors.amber.shade800),
                      const SizedBox(height: 8),
                      const Text(
                        'No sections or actions loaded.',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Check backend connection or click below to reload data.',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: _loadAllData,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Retry Loading Data'),
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                ),
              )
            else
              ..._modules.map((m) => _buildModuleSectionCard(m)),
          ],
        ],
      ),
    );
  }

  // GLOBAL CARD (Global | User | Start / End Date Time / Infinity)
  Widget _buildGlobalVerificationCard() {
    return Card(
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(18.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: _globalEnabled ? Colors.indigo.shade100 : Colors.grey.shade200,
                  child: Icon(Icons.public, color: _globalEnabled ? Colors.indigo.shade800 : Colors.grey),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Global Verification',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'Applies to all mill operations unless overridden by a Section or Process rule',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _globalEnabled,
                  activeColor: Colors.indigo,
                  onChanged: (val) {
                    setState(() => _globalEnabled = val);
                  },
                ),
              ],
            ),
            const Divider(height: 24),

            if (_globalEnabled) ...[
              // User Selector (by Role)
              _buildUserSelectorField(
                selectedUserIds: _globalVerifierIds,
                onSelectionChanged: (newIds) {
                  setState(() => _globalVerifierIds = newIds);
                },
              ),
              const SizedBox(height: 12),

              // Access Date (Start / End / Infinity)
              _buildAccessDateRow(
                startDateTime: _globalStartDateTime,
                endDateTime: _globalEndDateTime,
                onStartChanged: (dt) => setState(() => _globalStartDateTime = dt),
                onEndChanged: (dt) => setState(() => _globalEndDateTime = dt),
              ),
              const SizedBox(height: 16),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 18, color: Colors.grey.shade700),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Global verification is OFF. Mill operations bypass verification unless configured under Section / Action.',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade800),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: _saveGlobalPolicy,
                icon: const Icon(Icons.save, size: 18),
                label: const Text('Save Global Policy'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveGlobalPolicy() async {
    setState(() => _isLoading = true);
    try {
      await _governanceService.saveGlobalPolicy(
        isEnabled: _globalEnabled,
        assignedVerifierIds: _globalVerifierIds,
        startDateTime: _globalStartDateTime,
        endDateTime: _globalEndDateTime,
        isInfinite: _globalEndDateTime == null,
      );
      _governanceService.invalidatePolicyCache();
      _showMessage('Global verification policy saved successfully!');
      _loadAllData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to save global policy: $e', isError: true);
    }
  }

  // MODULE & SECTION CARD
  Widget _buildModuleSectionCard(dynamic mod) {
    final modName = (mod['module_name'] ?? 'Module').toString().toUpperCase();
    final sections = mod['sections'] as List<dynamic>? ?? [];

    return Card(
      elevation: 2,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.blueGrey.shade800,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    modName,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${sections.length} Business Sections',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ],
            ),
            const Divider(height: 20),
            ...sections.map((s) => _buildSectionTile(s, mod['module_name'])),
          ],
        ),
      ),
    );
  }

  // SECTION TILE WITH INLINE CONFIGURATION AND PROCESSES
  Widget _buildSectionTile(dynamic sec, String moduleName) {
    final secName = sec['section_name'] as String;
    final processes = sec['processes'] as List<dynamic>? ?? [];
    final isEnabled = _sectionEnabledState[secName] ?? false;
    final vids = _sectionVerifierState[secName] ?? [];
    final startDt = _sectionStartState[secName];
    final endDt = _sectionEndState[secName];

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isEnabled ? Colors.indigo.shade400 : Colors.grey.shade300,
          width: isEnabled ? 1.5 : 1.0,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Section Header Row
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: isEnabled ? Colors.indigo.shade100 : Colors.grey.shade200,
                  child: Icon(
                    isEnabled ? Icons.verified : Icons.account_tree_outlined,
                    color: isEnabled ? Colors.indigo.shade800 : Colors.grey.shade700,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        secName,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isEnabled
                            ? '(Toggle ON for entire action in this section)'
                            : '(else only selected Action Below)',
                        style: TextStyle(
                          fontSize: 12,
                          color: isEnabled ? Colors.indigo.shade800 : Colors.grey.shade700,
                          fontWeight: isEnabled ? FontWeight.bold : FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: isEnabled,
                  activeColor: Colors.indigo,
                  onChanged: (val) {
                    setState(() => _sectionEnabledState[secName] = val);
                  },
                ),
              ],
            ),
            const Divider(height: 20),

            if (isEnabled) ...[
              // Entire Section Inline Configuration
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade50.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.indigo.shade100),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.shield, size: 16, color: Colors.indigo.shade400),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Section Verification Active: $secName (${processes.length} actions covered)',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.indigo.shade600),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _buildUserSelectorField(
                      selectedUserIds: vids,
                      onSelectionChanged: (newIds) {
                        setState(() => _sectionVerifierState[secName] = newIds);
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildAccessDateRow(
                      startDateTime: startDt,
                      endDateTime: endDt,
                      onStartChanged: (dt) => setState(() => _sectionStartState[secName] = dt),
                      onEndChanged: (dt) => setState(() => _sectionEndState[secName] = dt),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: ElevatedButton.icon(
                        onPressed: () => _saveSectionPolicyInline(secName, moduleName),
                        icon: const Icon(Icons.save, size: 16),
                        label: const Text('Save Section Policy'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              // Section Toggle is OFF -> List Child Actions Below
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: Colors.amber.shade900),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Section toggle is OFF — Only selected actions below require verification (${processes.length} actions):',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                      ),
                    ),
                  ],
                ),
              ),
              ...processes.map((p) => _buildProcessRow(p, secName, moduleName)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _saveSectionPolicyInline(String secName, String moduleName) async {
    setState(() => _isLoading = true);
    final isEnabled = _sectionEnabledState[secName] ?? false;
    final vids = _sectionVerifierState[secName] ?? [];
    final startDt = _sectionStartState[secName];
    final endDt = _sectionEndState[secName];
    final isInf = endDt == null;

    try {
      await _governanceService.saveSectionPolicy(
        sectionName: secName,
        moduleName: moduleName,
        isEnabled: isEnabled,
        assignedVerifierIds: vids,
        startDateTime: startDt,
        endDateTime: endDt,
        isInfinite: isInf,
      );
      _governanceService.invalidatePolicyCache();
      _showMessage('Section policy for "$secName" saved successfully!');
      _loadAllData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to save section policy: $e', isError: true);
    }
  }

  // PROCESS ROW (INLINE ACTION CONFIGURATION)
  Widget _buildProcessRow(dynamic proc, String secName, String moduleName) {
    final procCode = proc['code'] as String;
    final procName = proc['name'] as String;
    final isProcEnabled = _processEnabledState[procCode] ?? false;
    final vids = _processVerifierState[procCode] ?? [];
    final startDt = _processStartState[procCode];
    final endDt = _processEndState[procCode];

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isProcEnabled ? Colors.indigo.shade50.withValues(alpha: 0.3) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isProcEnabled ? Colors.indigo.shade200 : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isProcEnabled ? Icons.check_circle : Icons.circle_outlined,
                size: 18,
                color: isProcEnabled ? Colors.indigo : Colors.grey,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$procName ->',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    Text(
                      isProcEnabled
                          ? '$procCode • Verification Required'
                          : '$procCode • Bypass (Direct Entry / Exempt)',
                      style: TextStyle(
                        fontSize: 11,
                        color: isProcEnabled ? Colors.indigo.shade800 : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: isProcEnabled,
                activeColor: Colors.indigo,
                onChanged: (val) {
                  setState(() => _processEnabledState[procCode] = val);
                },
              ),
            ],
          ),
          if (isProcEnabled) ...[
            const Divider(height: 16),
            _buildUserSelectorField(
              selectedUserIds: vids,
              onSelectionChanged: (newIds) {
                setState(() => _processVerifierState[procCode] = newIds);
              },
            ),
            const SizedBox(height: 8),
            _buildAccessDateRow(
              startDateTime: startDt,
              endDateTime: endDt,
              onStartChanged: (dt) => setState(() => _processStartState[procCode] = dt),
              onEndChanged: (dt) => setState(() => _processEndState[procCode] = dt),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton.icon(
                onPressed: () => _saveProcessPolicyInline(procCode, secName, moduleName),
                icon: const Icon(Icons.save, size: 15),
                label: Text('Save Policy for $procName'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.indigo,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  textStyle: const TextStyle(fontSize: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                    child: const Text(
                      'Bypass Verification (Direct Entry)',
                      style: TextStyle(fontSize: 11, color: Colors.blueGrey, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () => _saveProcessPolicyInline(procCode, secName, moduleName),
                  icon: const Icon(Icons.save, size: 14),
                  label: const Text('Save Exemption', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _saveProcessPolicyInline(String procCode, String secName, String moduleName) async {
    setState(() => _isLoading = true);
    final isEnabled = _processEnabledState[procCode] ?? false;
    final vids = _processVerifierState[procCode] ?? [];
    final startDt = _processStartState[procCode];
    final endDt = _processEndState[procCode];
    final isInf = endDt == null;

    try {
      await _governanceService.saveProcessPolicy(
        processCode: procCode,
        sectionName: secName,
        moduleName: moduleName,
        configMode: isEnabled ? 'custom_on' : 'custom_off',
        assignedVerifierIds: vids,
        startDateTime: startDt,
        endDateTime: endDt,
        isInfinite: isInf,
      );
      _governanceService.invalidatePolicyCache();
      _showMessage('Action policy for "$procCode" saved successfully!');
      _loadAllData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to save action policy: $e', isError: true);
    }
  }

  // ROLE-GROUPED MULTI-USER VERIFIER SELECTOR DIALOG
  void _openVerifierSelectorDialog({
    required List<int> selectedIds,
    required ValueChanged<List<int>> onSelectionChanged,
  }) {
    final tempSelected = List<int>.from(selectedIds);
    String searchQuery = '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final query = searchQuery.trim().toLowerCase();
          final filteredUsers = _eligibleVerifiers.where((u) {
            final name = (u['username'] ?? '').toString().toLowerCase();
            final role = (u['role'] ?? '').toString().toLowerCase();
            return query.isEmpty || name.contains(query) || role.contains(query);
          }).toList();

          // Group users by role
          final Map<String, List<Map<String, dynamic>>> groupedByRole = {};
          for (var u in filteredUsers) {
            final roleName = (u['role'] ?? 'Staff').toString().toUpperCase();
            groupedByRole.putIfAbsent(roleName, () => []).add(u);
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.people_alt, color: Colors.indigo),
                SizedBox(width: 8),
                Expanded(
                  child: Text('Assign Users to Handle & Verify', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 440,
                maxHeight: MediaQuery.sizeOf(context).height * 0.72,
              ),
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Search staff by name or role...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      isDense: true,
                    ),
                    onChanged: (val) => setModalState(() => searchQuery = val),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('${tempSelected.length} user(s) selected', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.indigo.shade800)),
                      if (tempSelected.isNotEmpty)
                        TextButton(
                          onPressed: () => setModalState(() => tempSelected.clear()),
                          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                          child: const Text('Clear All', style: TextStyle(fontSize: 11, color: Colors.red)),
                        ),
                    ],
                  ),
                  const Divider(height: 12),
                  Expanded(
                    child: groupedByRole.isEmpty
                        ? const Center(child: Text('No users match your search.'))
                        : ListView(
                            children: groupedByRole.entries.map((entry) {
                              final roleTitle = entry.key;
                              final roleUsers = entry.value;
                              final roleUserIds = roleUsers.map((u) => (u['id'] as num).toInt()).toList();
                              final isAllRoleSelected = roleUserIds.isNotEmpty && roleUserIds.every((id) => tempSelected.contains(id));

                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade50,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.grey.shade200),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Role Header with Select All in Role
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.indigo.shade50,
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            roleTitle,
                                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.indigo.shade900),
                                          ),
                                          InkWell(
                                            onTap: () {
                                              setModalState(() {
                                                if (isAllRoleSelected) {
                                                  tempSelected.removeWhere((id) => roleUserIds.contains(id));
                                                } else {
                                                  for (var id in roleUserIds) {
                                                    if (!tempSelected.contains(id)) tempSelected.add(id);
                                                  }
                                                }
                                              });
                                            },
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Checkbox(
                                                  value: isAllRoleSelected,
                                                  visualDensity: VisualDensity.compact,
                                                  onChanged: (_) {
                                                    setModalState(() {
                                                      if (isAllRoleSelected) {
                                                        tempSelected.removeWhere((id) => roleUserIds.contains(id));
                                                      } else {
                                                        for (var id in roleUserIds) {
                                                          if (!tempSelected.contains(id)) tempSelected.add(id);
                                                        }
                                                      }
                                                    });
                                                  },
                                                ),
                                                Text(
                                                  isAllRoleSelected ? 'Deselect Role' : 'Select All in Role',
                                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // Individual User Checkboxes
                                    ...roleUsers.map((u) {
                                      final uid = (u['id'] as num).toInt();
                                      final isChecked = tempSelected.contains(uid);

                                      return CheckboxListTile(
                                        dense: true,
                                        value: isChecked,
                                        title: Text(u['username'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                        subtitle: Text(
                                          'ID: #$uid${u['designation'] != null ? ' • ${u['designation']}' : ''}',
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                        ),
                                        onChanged: (val) {
                                          setModalState(() {
                                            if (val == true) {
                                              tempSelected.add(uid);
                                            } else {
                                              tempSelected.remove(uid);
                                            }
                                          });
                                        },
                                      );
                                    }),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () {
                  onSelectionChanged(tempSelected);
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                child: Text('Done (${tempSelected.length} Selected)'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ===========================================================================
  // TAB 2: GOVERNANCE & ACTIVITY LEDGER (FEATURE B)
  // ===========================================================================
  Widget _buildGovernanceActivityTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // KPI Metric Dashboard Cards
          _buildKpiMetricsGrid(),
          const SizedBox(height: 16),

          // Filters & Search Bar
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 280,
                    child: TextField(
                      controller: _searchController,
                      decoration: const InputDecoration(
                        hintText: 'Search Section, Process, or Global...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      onChanged: (_) => _loadAllData(),
                    ),
                  ),
                  Builder(
                    builder: (ctx) {
                      final comp = Provider.of<CompanyProvider>(ctx, listen: false);
                      final List<String> availableSections = ['all'];
                      if (comp.verificationAccessTier == 'assignment_derived' &&
                          comp.verificationAssignedSections.isNotEmpty) {
                        availableSections.addAll(comp.verificationAssignedSections);
                      } else {
                        availableSections.addAll([
                          'Employees',
                          'Payroll',
                          'Attendance',
                          'Advances',
                          'Job Work',
                          'Adjustments',
                          'Items Catalog',
                          'Stock Transfers',
                          'Production Entries',
                          'Fibre Processing',
                          'Curled Rope',
                          'Sales Orders',
                          'Invoices',
                          'Dispatches',
                          'Purchase Orders',
                          'Inward Goods',
                          'Bills',
                          'Payments & Receipts',
                          'Bank Reconciliation',
                          'Ledgers',
                          'Vehicles',
                          'Fuel Logs',
                          'Maintenance Records',
                        ]);
                      }
                      if (!availableSections.contains(_selectedSectionFilter)) {
                        _selectedSectionFilter = 'all';
                      }
                      return SizedBox(
                        width: 210,
                        child: AppStandardDropdown<String>(
                          value: availableSections.contains(_selectedSectionFilter)
                              ? _selectedSectionFilter
                              : 'all',
                          items: availableSections,
                          labelText: 'Section',
                          hintText: 'All Sections',
                          itemLabel: (sec) => sec == 'all' ? 'All Sections' : sec,
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _selectedSectionFilter = val);
                              _loadAllData();
                            }
                          },
                        ),
                      );
                    },
                  ),
                  SizedBox(
                    width: 210,
                    child: AppStandardDropdown<String>(
                      value: const [
                        'all',
                        'PENDING_VERIFICATION',
                        'AWAITING_ASSIGNMENT',
                        'VERIFIED',
                        'REJECTED',
                        'EXEMPT',
                      ].contains(_selectedStatusFilter)
                          ? _selectedStatusFilter
                          : 'all',
                      items: const [
                        'all',
                        'PENDING_VERIFICATION',
                        'AWAITING_ASSIGNMENT',
                        'VERIFIED',
                        'REJECTED',
                        'EXEMPT',
                      ],
                      labelText: 'Status',
                      hintText: 'All Statuses',
                      enableSearch: false,
                      itemLabel: (s) {
                        switch (s) {
                          case 'PENDING_VERIFICATION':
                            return 'Pending Verification';
                          case 'AWAITING_ASSIGNMENT':
                            return 'Awaiting Assignment';
                          case 'VERIFIED':
                            return 'Verified & Sealed';
                          case 'REJECTED':
                            return 'Rejected';
                          case 'EXEMPT':
                            return 'Exempt';
                          default:
                            return 'All Statuses';
                        }
                      },
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedStatusFilter = val);
                          _loadAllData();
                        }
                      },
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _loadAllData,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Activity Ledger Table
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Record Verification Activity', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  if (_activityRecords.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: Text('No activity records matching filters.')),
                    )
                  else
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(Colors.grey.shade100),
                        columns: const [
                          DataColumn(label: Text('Process / Section', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Record', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Done By Whom', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Date & Time', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('User to Handle & Verify', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Verified By', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                          DataColumn(label: Text('Actions (Verify / Reject / Rollback)', style: TextStyle(fontWeight: FontWeight.bold))),
                        ],
                        rows: _activityRecords.map((r) => _buildActivityDataRow(r)).toList(),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKpiMetricsGrid() {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.45);
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 900 ? 4 : (constraints.maxWidth > 600 ? 3 : 2);
        return GridView.count(
          crossAxisCount: crossAxisCount,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: (2.3 / textScale).clamp(1.4, 2.3),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          children: [
            _buildMetricCard('Pending Verification', _dashboardStats['pending_verification'].toString(), Icons.pending_actions, Colors.amber),
            _buildMetricCard('Awaiting Assignment', _dashboardStats['awaiting_assignment'].toString(), Icons.person_search, Colors.red),
            _buildMetricCard('Verified & Sealed', _dashboardStats['verified'].toString(), Icons.check_circle, Colors.green),
            _buildMetricCard('Rejected Records', _dashboardStats['rejected'].toString(), Icons.cancel, Colors.deepOrange),
            _buildMetricCard('Pending Edit Requests', _dashboardStats['edit_requests'].toString(), Icons.edit_note, Colors.orange),
            _buildMetricCard('Pending Delete Requests', _dashboardStats['delete_requests'].toString(), Icons.delete_outline, Colors.red),
            _buildMetricCard('Active Unlocks', _dashboardStats['unlock_approved'].toString(), Icons.lock_open, Colors.teal),
            _buildMetricCard('Completed Requests', _dashboardStats['completed'].toString(), Icons.done_all, Colors.blueGrey),
          ],
        );
      },
    );
  }

  Widget _buildMetricCard(String title, String val, IconData icon, Color color) {
    final textColor = color is MaterialColor ? color.shade800 : color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: color.withOpacity(0.2),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(val, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: textColor)),
                Text(title, style: TextStyle(fontSize: 11, color: Colors.grey.shade700), maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  DataRow _buildActivityDataRow(Map<String, dynamic> r) {
    final status = r['status'] ?? 'PENDING';
    final canVerify = r['can_current_user_verify'] == true;
    final assigned = (r['assigned_verifiers'] as List<dynamic>? ?? []).join(', ');

    Color statusColor = Colors.grey;
    if (status == 'VERIFIED') statusColor = Colors.green;
    if (status == 'REJECTED') statusColor = Colors.red;
    if (status == 'PENDING_VERIFICATION') statusColor = Colors.amber.shade800;
    if (status == 'AWAITING_ASSIGNMENT') statusColor = Colors.deepOrange;
    if (status == 'EXEMPT') statusColor = Colors.blueGrey;

    return DataRow(
      cells: [
        DataCell(Text(r['section'] ?? '')),
        DataCell(Text(r['record_identifier'] ?? '')),
        DataCell(Text(r['handled_by'] ?? '')),
        DataCell(Text(r['created_at'] != null ? r['created_at'].toString().split('T').first : '')),
        DataCell(Text(assigned.isEmpty ? 'None' : assigned)),
        DataCell(Text(r['verified_by'] ?? '—')),
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: statusColor.withOpacity(0.3)),
            ),
            child: Text(
              status.replaceAll('_', ' '),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: statusColor),
            ),
          ),
        ),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canVerify) ...[
                IconButton(
                  icon: const Icon(Icons.check_circle_outline, color: Colors.green, size: 20),
                  tooltip: 'Verify & Seal',
                  onPressed: () => _verifyRecordDirect(r['target_table'], (r['id'] as num).toInt()),
                ),
                IconButton(
                  icon: const Icon(Icons.highlight_off, color: Colors.red, size: 20),
                  tooltip: 'Reject Record',
                  onPressed: () => _openRejectRecordDialog(r['target_table'], (r['id'] as num).toInt()),
                ),
              ],
              if (status == 'VERIFIED') ...[
                if (r['can_request_edit'] == true)
                  IconButton(
                    icon: const Icon(Icons.edit_note, color: Colors.orange, size: 20),
                    tooltip: 'Request Edit',
                    onPressed: () => showRequestEditDeleteDialog(
                      context: context,
                      targetTable: r['target_table'],
                      targetRecordId: (r['id'] as num).toInt(),
                      requestType: 'EDIT',
                      onSubmitted: _loadAllData,
                    ),
                  ),
                if (r['can_request_delete'] == true)
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                    tooltip: 'Request Deletion',
                    onPressed: () => showRequestEditDeleteDialog(
                      context: context,
                      targetTable: r['target_table'],
                      targetRecordId: (r['id'] as num).toInt(),
                      requestType: 'DELETE',
                      onSubmitted: _loadAllData,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _verifyRecordDirect(String table, int id) async {
    setState(() => _isLoading = true);
    try {
      await _governanceService.verifySingleRecord(targetTable: table, targetRecordId: id);
      _showMessage('Record $table#$id verified and sealed successfully!');
      _loadAllData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Verification failed: $e', isError: true);
    }
  }

  void _openRollbackUnlockDialog(String table, int id) {
    final reasonCtrl = TextEditingController();
    int durationMinutes = 30;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Row(
            children: [
              const Icon(Icons.lock_open, color: Colors.indigo),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Rollback Verification & Unlock ($table #$id)', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('This unlocks the record temporarily for correction by factory staff:'),
                const SizedBox(height: 12),
                AppStandardDropdown<int>(
                  value: const [15, 30, 60, 120].contains(durationMinutes) ? durationMinutes : 30,
                  items: const [15, 30, 60, 120],
                  labelText: 'Unlock Duration',
                  hintText: 'Select Duration',
                  enableSearch: false,
                  itemLabel: (m) {
                    if (m == 30) return '30 Minutes (Recommended)';
                    if (m == 60) return '1 Hour';
                    if (m == 120) return '2 Hours';
                    return '$m Minutes';
                  },
                  onChanged: (val) => setDialogState(() => durationMinutes = val ?? 30),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Reason for Rollback / Unlock (Optional)',
                    border: OutlineInputBorder(),
                    hintText: 'e.g. Price typo correction, wage rate mismatch...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                setState(() => _isLoading = true);
                try {
                  await _governanceService.requestUnlock(
                    entityType: table,
                    entityId: id,
                    reason: reasonCtrl.text.trim().isEmpty ? 'Rollback verification by manager' : reasonCtrl.text.trim(),
                    durationMinutes: durationMinutes,
                  );
                  _showMessage('Record $table#$id unlocked for correction ($durationMinutes mins).');
                  _loadAllData();
                } catch (e) {
                  setState(() => _isLoading = false);
                  _showMessage('Unlock failed: $e', isError: true);
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
              child: const Text('Confirm Unlock'),
            ),
          ],
        ),
      ),
    );
  }

  void _openRejectRecordDialog(String table, int id) {
    final coordinator = FormValidationCoordinator();
    final reasonCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Reject Record $table#$id'),
          content: SingleChildScrollView(
            child: Form(
              key: coordinator.formKey,
              autovalidateMode: coordinator.autovalidateMode,
              onChanged: coordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('A mandatory rejection reason is required:'),
                  const SizedBox(height: 8),
                  const AppRequiredLegend(),
                  const SizedBox(height: 8),
                  ValidationSummaryBanner(coordinator: coordinator),
                  TextFormField(
                    controller: reasonCtrl,
                    maxLines: 3,
                    decoration: appInputDecoration(
                      label: 'Rejection Reason',
                      required: true,
                      hintText: 'State reason for rejection...',
                    ),
                    validator: (v) => AppValidators.requiredText(v, 'Rejection Reason'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDlg(() {});
                  return;
                }
                final reason = reasonCtrl.text.trim();
                if (ctx.mounted) Navigator.pop(ctx);
                setState(() => _isLoading = true);
                try {
                  await _governanceService.rejectSingleRecord(
                    targetTable: table,
                    targetRecordId: id,
                    rejectionReason: reason,
                  );
                  _showMessage('Record rejected.');
                  _loadAllData();
                } catch (e) {
                  setState(() => _isLoading = false);
                  _showMessage('Rejection failed: $e', isError: true);
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              child: const Text('Confirm Rejection'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      coordinator.dispose();
      reasonCtrl.dispose();
    });
  }

  // ===========================================================================
  // TAB 3: EDIT & DELETE REQUESTS QUEUE (FEATURES D & E)
  // ===========================================================================
  Widget _buildEditDeleteRequestsTab() {
    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              const Text('Pending Edit & Deletion Approvals', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              SizedBox(
                width: 210,
                child: AppStandardDropdown<String>(
                  value: const ['all', 'PENDING', 'APPROVED', 'REJECTED', 'COMPLETED'].contains(_requestStatusFilter)
                      ? _requestStatusFilter
                      : 'all',
                  items: const ['all', 'PENDING', 'APPROVED', 'REJECTED', 'COMPLETED'],
                  labelText: 'Request Status',
                  hintText: 'All Requests',
                  enableSearch: false,
                  itemLabel: (s) {
                    switch (s) {
                      case 'PENDING':
                        return 'Pending Only';
                      case 'APPROVED':
                        return 'Approved / Unlocked';
                      case 'REJECTED':
                        return 'Rejected';
                      case 'COMPLETED':
                        return 'Completed';
                      default:
                        return 'All Requests';
                    }
                  },
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _requestStatusFilter = val);
                      _loadAllData();
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_editDeleteRequests.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(32.0),
                child: Center(child: Text('No edit or delete requests found.')),
              ),
            )
          else
            ..._editDeleteRequests.map((r) => _buildEditDeleteRequestCard(r)),
        ],
      ),
    );
  }

  Widget _buildEditDeleteRequestCard(Map<String, dynamic> r) {
    final isEdit = r['request_type'] == 'EDIT';
    final status = r['status'] ?? 'PENDING';
    final canDecide = r['can_current_user_decide'] == true;

    Color badgeColor = Colors.orange;
    if (status == 'APPROVED') badgeColor = Colors.green;
    if (status == 'REJECTED') badgeColor = Colors.red;
    if (status == 'COMPLETED') badgeColor = Colors.blueGrey;

    return Card(
      elevation: 2,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isEdit ? Icons.edit_note : Icons.delete_outline,
                  color: isEdit ? Colors.orange.shade800 : Colors.red.shade800,
                  size: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${r['request_type']} Request: ${r['target_table'].toString().toUpperCase()} #${r['target_record_id']}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: badgeColor.withOpacity(0.3)),
                  ),
                  child: Text(
                    status,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor),
                  ),
                ),
              ],
            ),
            const Divider(height: 20),
            Text('Requester: ${r['requester_name'] ?? "Unknown"} • ${r['requested_at']}'),
            if (r['reason'] != null && r['reason'].toString().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Reason: ${r['reason']}',
                  style: TextStyle(fontStyle: FontStyle.italic, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            if (r['reviewer_name'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Reviewed By: ${r['reviewer_name']} at ${r['reviewed_at']}'),
              ),
            if (r['rejection_reason'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Rejection Reason: ${r['rejection_reason']}', style: const TextStyle(color: Colors.red)),
              ),
            const SizedBox(height: 12),

            // Decision Buttons
            if (canDecide)
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.close, size: 16, color: Colors.red),
                    label: const Text('Reject Request', style: TextStyle(color: Colors.red)),
                    onPressed: () => _openRequestDecisionDialog(r['id'], 'REJECT'),
                  ),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.lock_open, size: 16),
                    label: const Text('Allow (Rollback / Unlock)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _openRequestDecisionDialog(r['id'], 'ALLOW'),
                  ),
                ],
              ),
            if (status == 'APPROVED')
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.done_all, size: 16),
                  label: const Text('Mark Completed'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.blueGrey, foregroundColor: Colors.white),
                  onPressed: () async {
                    setState(() => _isLoading = true);
                    try {
                      await _governanceService.completeEditDeleteRequest((r['id'] as num).toInt());
                      _showMessage('Request marked as completed.');
                      _loadAllData();
                    } catch (e) {
                      setState(() => _isLoading = false);
                      _showMessage('Failed to complete request: $e', isError: true);
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openRequestDecisionDialog(int requestId, String decision) {
    final coordinator = FormValidationCoordinator();
    final reasonCtrl = TextEditingController();
    int durationMinutes = 30;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isAllow = decision == 'ALLOW';

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text(isAllow ? 'Allow Unlock for Correction' : 'Reject Request'),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!isAllow) ...[
                      const AppRequiredLegend(),
                      const SizedBox(height: 8),
                    ],
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (isAllow) ...[
                      const Text('Record will be unlocked temporarily for correction:'),
                      const SizedBox(height: 10),
                      AppStandardDropdown<int>(
                        value: const [15, 30, 60, 120].contains(durationMinutes) ? durationMinutes : 30,
                        items: const [15, 30, 60, 120],
                        labelText: 'Unlock Duration',
                        hintText: 'Select Duration',
                        isRequired: true,
                        enableSearch: false,
                        itemLabel: (m) {
                          if (m == 30) return '30 Minutes (Standard)';
                          if (m == 60) return '1 Hour';
                          if (m == 120) return '2 Hours';
                          return '$m Minutes';
                        },
                        onChanged: (val) => setModalState(() => durationMinutes = val ?? 30),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: reasonCtrl,
                      maxLines: 3,
                      decoration: appInputDecoration(
                        label: isAllow ? 'Approval Note (Optional)' : 'Rejection Reason',
                        required: !isAllow,
                        hintText: isAllow ? 'Optional note for audit trail' : 'Enter reason for rejecting request',
                      ),
                      validator: !isAllow ? (v) => AppValidators.requiredText(v, 'Rejection Reason') : null,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setModalState(() {});
                    return;
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() => _isLoading = true);
                  try {
                    await _governanceService.decideEditDeleteRequest(
                      requestId: requestId,
                      decision: decision,
                      reason: reasonCtrl.text.trim().isEmpty ? null : reasonCtrl.text.trim(),
                      durationMinutes: durationMinutes,
                    );
                    _showMessage('Decision recorded successfully!');
                    _loadAllData();
                  } catch (e) {
                    setState(() => _isLoading = false);
                    _showMessage('Failed to record decision: $e', isError: true);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: isAllow ? Colors.green.shade700 : Colors.red.shade700,
                  foregroundColor: Colors.white,
                ),
                child: Text(isAllow ? 'Confirm Unlock' : 'Confirm Rejection'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _revokeGrant(int grantId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke Unlock Grant'),
        content: const Text(
          'Are you sure you want to revoke this unlock grant immediately? The target record will be locked again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
            child: const Text('Revoke', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _governanceService.revokeGrant(grantId);
      _showMessage('Unlock grant #$grantId revoked successfully.');
      _loadAllData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to revoke grant: $e', isError: true);
    }
  }

  // ===========================================================================
  // TAB 4: ACTIVE GRANTS & POLICY AUDIT HISTORY
  // ===========================================================================
  Widget _buildGrantsAndHistoryTab() {
    final filteredGrants = _grants.where((g) {
      if (_grantsFilter == 'ALL') return true;
      final status = (g['status'] ?? 'ACTIVE').toString().toUpperCase();
      return status == _grantsFilter;
    }).toList();

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          // Section 1: Temporary Unlock Grants Header & Filter
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.lock_open, color: Colors.amber.shade900, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Temporary Unlock Grants (${_grants.length})',
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Authorized temporary unlock windows for corrections before re-sealing.',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // Filter Chips
                  Wrap(
                    spacing: 8,
                    children: ['ALL', 'ACTIVE', 'EXPIRED', 'REVOKED'].map((filter) {
                      final isSelected = _grantsFilter == filter;
                      return ChoiceChip(
                        label: Text(filter, style: TextStyle(fontSize: 12, fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
                        selected: isSelected,
                        selectedColor: Theme.of(context).primaryColor.withOpacity(0.2),
                        onSelected: (val) {
                          if (val) {
                            setState(() => _grantsFilter = filter);
                          }
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Grants list items
          if (filteredGrants.isEmpty)
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.lock_clock, size: 40, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      Text(
                        'No unlock grants found for status "$_grantsFilter"',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            ...filteredGrants.map((grant) {
              final status = (grant['status'] ?? 'ACTIVE').toString().toUpperCase();
              final isGrantActive = status == 'ACTIVE';
              Color statusColor = Colors.green;
              if (status == 'EXPIRED') statusColor = Colors.grey;
              if (status == 'REVOKED') statusColor = Colors.red;

              final expiresAtStr = grant['expires_at']?.toString();
              DateTime? expiresAt = expiresAtStr != null ? DateTime.tryParse(expiresAtStr) : null;
              final isPast = expiresAt != null && expiresAt.isBefore(DateTime.now());

              return Card(
                elevation: 1.5,
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: isGrantActive && !isPast ? Colors.green.shade300 : Colors.grey.shade300,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: statusColor.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          isGrantActive && !isPast ? Icons.lock_open : Icons.lock,
                          color: statusColor,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${grant['target_table']} #${grant['target_record_id']}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (isPast ? Colors.grey : statusColor).withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: isPast ? Colors.grey : statusColor, width: 0.8),
                                  ),
                                  child: Text(
                                    isPast && isGrantActive ? 'EXPIRED' : status,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isPast ? Colors.grey.shade700 : statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Reason: ${grant['reason'] ?? 'Not specified'}',
                              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurface),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Granted to: ${grant['user_name'] ?? 'User #${grant['user_id']}'}  •  By: ${grant['granted_by_name'] ?? 'Admin'}',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                            if (expiresAt != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                'Expires: ${_formatDateTime(expiresAt)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isPast ? Colors.red.shade400 : Colors.indigo.shade600,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (isGrantActive && !isPast && grant['id'] != null)
                        IconButton(
                          icon: const Icon(Icons.block, color: Colors.red, size: 20),
                          tooltip: 'Revoke Unlock Grant',
                          onPressed: () => _revokeGrant(grant['id']),
                        ),
                    ],
                  ),
                ),
              );
            }),

          const SizedBox(height: 20),

          // Section 2: Policy Version History Header
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.history, color: Colors.blue.shade900, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Verification Policy Version History (${_policyHistory.length})',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Immutable audit log of administrative configuration updates and policy versions.',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Policy History Items
          if (_policyHistory.isEmpty)
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.rule_folder_outlined, size: 40, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      Text(
                        'No policy changes recorded yet.',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            ..._policyHistory.map((item) {
              final changeType = (item['change_type'] ?? 'UPDATED').toString().toUpperCase();
              final vNum = item['version_number'] ?? 1;
              final changedAtStr = item['changed_at']?.toString();
              DateTime? changedAt = changedAtStr != null ? DateTime.tryParse(changedAtStr) : null;
              final changedBy = item['changed_by_name'] ?? 'Admin';
              final scope = item['scope'] ?? 'POLICY';
              final target = item['target'] ?? item['policy_name'] ?? '';

              return Card(
                elevation: 1.5,
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).primaryColor.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'v$vNum',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).primaryColor,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '$scope: $target',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.blueGrey.shade100,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    changeType,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blueGrey.shade800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (item['reason'] != null && item['reason'].toString().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Note: ${item['reason']}',
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                              ),
                            ],
                            const SizedBox(height: 4),
                            Text(
                              'By: $changedBy  •  ${changedAt != null ? _formatDateTime(changedAt) : (changedAtStr ?? '')}',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          const SizedBox(height: 30),
        ],
      ),
    );
  }
}
