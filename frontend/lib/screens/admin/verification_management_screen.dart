import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/request_edit_delete_dialog.dart';

class VerificationManagementScreen extends StatefulWidget {
  const VerificationManagementScreen({super.key});

  @override
  State<VerificationManagementScreen> createState() =>
      _VerificationManagementScreenState();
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

  // Global Config Working State
  bool _globalEnabled = false;
  List<int> _globalVerifierIds = [];
  DateTime? _globalStartDateTime;
  DateTime? _globalEndDateTime;
  bool _globalIsInfinite = true;

  // Activity Ledger Working State
  List<Map<String, dynamic>> _activityRecords = [];
  String _selectedSectionFilter = 'all';
  String _selectedStatusFilter = 'all';
  final TextEditingController _searchController = TextEditingController();

  // Edit & Delete Requests State
  List<Map<String, dynamic>> _editDeleteRequests = [];
  String _requestStatusFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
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
    try {
      final hierarchyFuture = _governanceService.getHierarchyConfig();
      final statsFuture = _governanceService.getDashboardStats();
      final verifiersFuture = _governanceService.getEligibleVerifiers();
      final activityFuture = _governanceService.getActivityLedger(
        section: _selectedSectionFilter == 'all' ? null : _selectedSectionFilter,
        statusFilter: _selectedStatusFilter == 'all' ? null : _selectedStatusFilter,
        search: _searchController.text.trim().isEmpty ? null : _searchController.text.trim(),
      );
      final requestsFuture = _governanceService.getEditDeleteRequests(
        status: _requestStatusFilter == 'all' ? null : _requestStatusFilter,
      );

      final results = await Future.wait([
        hierarchyFuture,
        statsFuture,
        verifiersFuture,
        activityFuture,
        requestsFuture,
      ]);

      final hierData = results[0] as Map<String, dynamic>;
      final statsData = results[1] as Map<String, dynamic>;
      final verifiersData = results[2] as List<Map<String, dynamic>>;
      final activityData = results[3] as Map<String, dynamic>;
      final requestsData = results[4] as List<Map<String, dynamic>>;

      final gp = hierData['global_policy'] as Map<String, dynamic>?;

      setState(() {
        if (gp != null) {
          _globalEnabled = gp['verification_required'] == true && gp['status'] == 'active';
          _globalVerifierIds = List<int>.from(gp['assigned_verifier_ids'] ?? []);
          _globalStartDateTime = gp['start_date_time'] != null ? DateTime.tryParse(gp['start_date_time']) : null;
          _globalEndDateTime = gp['end_date_time'] != null ? DateTime.tryParse(gp['end_date_time']) : null;
          _globalIsInfinite = gp['is_infinite'] ?? true;
        }

        _sectionPolicies = Map<String, dynamic>.from(hierData['section_policies'] ?? {});
        _processPolicies = Map<String, dynamic>.from(hierData['process_policies'] ?? {});
        final hierObj = hierData['hierarchy'] as Map<String, dynamic>? ?? {};
        _modules = hierObj['modules'] as List<dynamic>? ?? [];

        _dashboardStats = statsData;
        _eligibleVerifiers = verifiersData;
        _activityRecords = (activityData['records'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _editDeleteRequests = requestsData;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to load data: $e', isError: true);
    }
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
    return CustomScaffold(
      title: 'Verification Management',
      body: Column(
        children: [
          TabBar(
            controller: _tabController,
            isScrollable: true,
            labelColor: Theme.of(context).primaryColor,
            unselectedLabelColor: Colors.grey.shade700,
            indicatorColor: Theme.of(context).primaryColor,
            indicatorWeight: 3,
            tabs: const [
              Tab(icon: Icon(Icons.tune), text: 'Verification Configuration'),
              Tab(icon: Icon(Icons.shield_outlined), text: 'Governance & Activity'),
              Tab(icon: Icon(Icons.rule_folder_outlined), text: 'Edit / Delete Requests'),
              Tab(icon: Icon(Icons.history), text: 'Grants & History'),
            ],
          ),
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildVerificationConfigurationTab(),
                _buildGovernanceActivityTab(),
                _buildEditDeleteRequestsTab(),
                _buildGrantsAndHistoryTab(),
              ],
            ),
          ),
        ],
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

          // 1. GLOBAL VERIFICATION CARD
          _buildGlobalVerificationCard(),
          const SizedBox(height: 24),

          // 2. BUSINESS SECTIONS & PROCESSES LIST
          const Text(
            'Business Sections & Operations',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            'Configure verification per business section or drill down into individual processes.',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 12),

          ..._modules.map((m) => _buildModuleSectionCard(m)),
        ],
      ),
    );
  }

  // GLOBAL CARD
  Widget _buildGlobalVerificationCard() {
    final assignedUsers = _eligibleVerifiers
        .where((u) => _globalVerifierIds.contains((u['id'] as num).toInt()))
        .toList();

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
              // Assigned Verifiers
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('User to Handle & Verify:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  TextButton.icon(
                    onPressed: () => _openVerifierSelectorDialog(
                      selectedIds: _globalVerifierIds,
                      onSelectionChanged: (newIds) {
                        setState(() => _globalVerifierIds = newIds);
                      },
                    ),
                    icon: const Icon(Icons.person_add_alt_1, size: 16),
                    label: const Text('Select Users (by Role)'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (assignedUsers.isEmpty)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: Colors.amber.shade800, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'No verifiers assigned. Records will enter "Awaiting Assignment" status.',
                          style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: assignedUsers.map((u) {
                    final uid = (u['id'] as num).toInt();
                    return Chip(
                      avatar: CircleAvatar(
                        backgroundColor: Colors.indigo.shade800,
                        child: Text(
                          (u['username'] ?? 'U')[0].toUpperCase(),
                          style: const TextStyle(fontSize: 11, color: Colors.white),
                        ),
                      ),
                      label: Text('${u['username']} (${u['role']})', style: const TextStyle(fontSize: 12)),
                      deleteIcon: const Icon(Icons.close, size: 14),
                      onDeleted: () {
                        setState(() => _globalVerifierIds.remove(uid));
                      },
                    );
                  }).toList(),
                ),

              const SizedBox(height: 16),
              // Validity Period
              const Text('Assignment Validity Period:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Checkbox(
                    value: _globalIsInfinite,
                    onChanged: (val) {
                      setState(() => _globalIsInfinite = val ?? true);
                    },
                  ),
                  const Text('No Expiry (Always Active)', style: TextStyle(fontSize: 13)),
                ],
              ),
              if (!_globalIsInfinite) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.calendar_today, size: 16),
                        label: Text(
                          _globalStartDateTime == null
                              ? 'Set Start Date'
                              : 'From: ${_globalStartDateTime!.toLocal().toString().split('.').first}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () async {
                          final d = await showDatePicker(
                            context: context,
                            initialDate: _globalStartDateTime ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (d != null) {
                            setState(() => _globalStartDateTime = d);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event_busy, size: 16),
                        label: Text(
                          _globalEndDateTime == null
                              ? 'Set End Date'
                              : 'To: ${_globalEndDateTime!.toLocal().toString().split('.').first}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () async {
                          final d = await showDatePicker(
                            context: context,
                            initialDate: _globalEndDateTime ?? DateTime.now().add(const Duration(days: 30)),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2035),
                          );
                          if (d != null) {
                            setState(() => _globalEndDateTime = d);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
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
        isInfinite: _globalIsInfinite,
      );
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
    final secPolicy = _sectionPolicies[secName];
    final isEnabled = secPolicy != null && secPolicy['verification_required'] == true && secPolicy['status'] == 'active';
    final assignedVids = secPolicy != null ? List<int>.from(secPolicy['assigned_verifier_ids'] ?? []) : <int>[];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: isEnabled ? Colors.indigo.shade200 : Colors.grey.shade300),
      ),
      child: ExpansionTile(
        initiallyExpanded: isEnabled,
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        title: Row(
          children: [
            Icon(
              isEnabled ? Icons.verified : Icons.tune,
              color: isEnabled ? Colors.indigo : Colors.grey.shade700,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    secName,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  Text(
                    isEnabled
                        ? 'Verification ON for Entire Section (${assignedVids.length} verifier${assignedVids.length == 1 ? '' : 's'})'
                        : (secPolicy != null ? 'Section Verification OFF • Only Selected Processes' : 'Inherits Global Policy'),
                    style: TextStyle(
                      fontSize: 12,
                      color: isEnabled ? Colors.indigo.shade800 : Colors.grey.shade600,
                      fontWeight: isEnabled ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: isEnabled,
              activeColor: Colors.indigo,
              onChanged: (val) {
                _openSectionConfigDialog(secName, moduleName, secPolicy);
              },
            ),
          ],
        ),
        children: [
          // Section Quick Config Bar
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: isEnabled ? Colors.indigo.shade50 : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: isEnabled ? Colors.indigo.shade100 : Colors.grey.shade300),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isEnabled
                            ? 'Toggle ON: Verification applies to all processes in $secName'
                            : 'Toggle OFF: Only selected processes require verification below',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isEnabled ? Colors.indigo.shade900 : Colors.grey.shade800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'User to Handle & Verify: ${assignedVids.isEmpty ? 'None (Awaiting Assignment)' : '${assignedVids.length} users assigned'}',
                        style: TextStyle(fontSize: 11, color: isEnabled ? Colors.indigo.shade700 : Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _openSectionConfigDialog(secName, moduleName, secPolicy),
                  icon: const Icon(Icons.edit, size: 16),
                  label: Text(isEnabled ? 'Edit Verifiers / Period' : 'Configure Section'),
                  style: TextButton.styleFrom(foregroundColor: isEnabled ? Colors.indigo.shade900 : Colors.blueGrey),
                ),
              ],
            ),
          ),
          const Divider(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                Icon(Icons.subdirectory_arrow_right, size: 16, color: Colors.grey.shade600),
                const SizedBox(width: 6),
                Text(
                  'Processes in $secName (${processes.length}):',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          ...processes.map((p) => _buildProcessRow(p, secName, moduleName, secPolicy)),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  // PROCESS ROW (INHERITED / CUSTOM ON / CUSTOM OFF)
  Widget _buildProcessRow(dynamic proc, String secName, String moduleName, Map<String, dynamic>? secPolicy) {
    final procCode = proc['code'] as String;
    final procName = proc['name'] as String;
    final pol = _processPolicies[procCode];
    final configMode = pol != null ? pol['config_mode'] ?? 'custom_on' : 'inherited';
    final assignedVids = pol != null ? List<int>.from(pol['assigned_verifier_ids'] ?? []) : <int>[];

    Color badgeColor = Colors.grey;
    String badgeText = 'Inherited';
    if (configMode == 'custom_on') {
      badgeColor = Colors.green;
      badgeText = 'Custom ON (${assignedVids.length} users)';
    } else if (configMode == 'custom_off') {
      badgeColor = Colors.orange;
      badgeText = 'Exempt (Custom OFF)';
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: configMode == 'custom_on' ? Colors.green.shade200 : Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(procName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 2),
                Text(
                  configMode == 'inherited'
                      ? '$procCode • Inherits from Section/Global'
                      : (configMode == 'custom_on'
                          ? '$procCode • User to Handle & Verify assigned (${assignedVids.length})'
                          : '$procCode • Explicitly Exempt from verification'),
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: () => _openProcessConfigDialog(procCode, secName, moduleName, pol),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    badgeText,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.arrow_drop_down, size: 16, color: badgeColor),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // SECTION CONFIG MODAL
  void _openSectionConfigDialog(String sectionName, String moduleName, Map<String, dynamic>? existingPol) {
    bool isEnabled = existingPol != null ? existingPol['verification_required'] == true : true;
    List<int> verifierIds = existingPol != null ? List<int>.from(existingPol['assigned_verifier_ids'] ?? []) : [];
    bool isInfinite = existingPol != null ? (existingPol['is_infinite'] ?? true) : true;
    DateTime? startDt = existingPol != null && existingPol['start_date_time'] != null
        ? DateTime.tryParse(existingPol['start_date_time'])
        : null;
    DateTime? endDt = existingPol != null && existingPol['end_date_time'] != null
        ? DateTime.tryParse(existingPol['end_date_time'])
        : null;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final assignedUsers = _eligibleVerifiers.where((u) => verifierIds.contains((u['id'] as num).toInt())).toList();

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text('Configure Section: $sectionName', style: const TextStyle(fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    title: const Text('Require Verification for Section'),
                    subtitle: const Text('Fixed Rule: ANY ONE ASSIGNED USER CAN APPROVE'),
                    value: isEnabled,
                    activeColor: Colors.indigo,
                    onChanged: (val) => setDialogState(() => isEnabled = val),
                  ),
                  const Divider(),
                  if (isEnabled) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('User to Handle & Verify:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        TextButton.icon(
                          onPressed: () => _openVerifierSelectorDialog(
                            selectedIds: verifierIds,
                            onSelectionChanged: (newIds) {
                              setDialogState(() => verifierIds = newIds);
                            },
                          ),
                          icon: const Icon(Icons.person_add, size: 16),
                          label: const Text('Select Users (by Role)'),
                        ),
                      ],
                    ),
                    if (assignedUsers.isEmpty)
                      Text('No verifiers assigned. (Awaiting assignment on entry)', style: TextStyle(fontSize: 12, color: Colors.amber.shade900))
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: assignedUsers.map((u) {
                          final uid = (u['id'] as num).toInt();
                          return Chip(
                            label: Text(u['username'], style: const TextStyle(fontSize: 11)),
                            deleteIcon: const Icon(Icons.close, size: 14),
                            onDeleted: () => setDialogState(() => verifierIds.remove(uid)),
                          );
                        }).toList(),
                      ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Checkbox(
                          value: isInfinite,
                          onChanged: (val) => setDialogState(() => isInfinite = val ?? true),
                        ),
                        const Text('Continuous Validity (Always Active)', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ],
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
                    await _governanceService.saveSectionPolicy(
                      sectionName: sectionName,
                      moduleName: moduleName,
                      isEnabled: isEnabled,
                      assignedVerifierIds: verifierIds,
                      startDateTime: startDt,
                      endDateTime: endDt,
                      isInfinite: isInfinite,
                    );
                    _showMessage('Section policy for "$sectionName" saved successfully!');
                    _loadAllData();
                  } catch (e) {
                    setState(() => _isLoading = false);
                    _showMessage('Failed to save section policy: $e', isError: true);
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                child: const Text('Save Section Policy'),
              ),
            ],
          );
        },
      ),
    );
  }

  // PROCESS CONFIG MODAL (INHERITED / CUSTOM ON / CUSTOM OFF)
  void _openProcessConfigDialog(String processCode, String sectionName, String moduleName, Map<String, dynamic>? existingPol) {
    String configMode = existingPol != null ? (existingPol['config_mode'] ?? 'custom_on') : 'inherited';
    List<int> verifierIds = existingPol != null ? List<int>.from(existingPol['assigned_verifier_ids'] ?? []) : [];
    bool isInfinite = existingPol != null ? (existingPol['is_infinite'] ?? true) : true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final assignedUsers = _eligibleVerifiers.where((u) => verifierIds.contains((u['id'] as num).toInt())).toList();

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text('Process: $processCode', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Configuration Mode:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  RadioListTile<String>(
                    title: const Text('Use Inherited Configuration'),
                    subtitle: const Text('Inherits verification and verifiers from Section or Global'),
                    value: 'inherited',
                    groupValue: configMode,
                    onChanged: (val) => setDialogState(() => configMode = val!),
                  ),
                  RadioListTile<String>(
                    title: const Text('Custom Verification ON'),
                    subtitle: const Text('Process requires verification with dedicated verifiers'),
                    value: 'custom_on',
                    groupValue: configMode,
                    onChanged: (val) => setDialogState(() => configMode = val!),
                  ),
                  RadioListTile<String>(
                    title: const Text('Explicit Exemption (Custom OFF)'),
                    subtitle: const Text('Record bypasses verification immediately'),
                    value: 'custom_off',
                    groupValue: configMode,
                    onChanged: (val) => setDialogState(() => configMode = val!),
                  ),
                  if (configMode == 'custom_on') ...[
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('User to Handle & Verify:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        TextButton.icon(
                          onPressed: () => _openVerifierSelectorDialog(
                            selectedIds: verifierIds,
                            onSelectionChanged: (newIds) {
                              setDialogState(() => verifierIds = newIds);
                            },
                          ),
                          icon: const Icon(Icons.person_add, size: 16),
                          label: const Text('Select Users (by Role)'),
                        ),
                      ],
                    ),
                    if (assignedUsers.isEmpty)
                      Text('No verifiers assigned. (Awaiting assignment on entry)', style: TextStyle(fontSize: 12, color: Colors.amber.shade900))
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: assignedUsers.map((u) {
                          final uid = (u['id'] as num).toInt();
                          return Chip(
                            label: Text(u['username'], style: const TextStyle(fontSize: 11)),
                            deleteIcon: const Icon(Icons.close, size: 14),
                            onDeleted: () => setDialogState(() => verifierIds.remove(uid)),
                          );
                        }).toList(),
                      ),
                  ],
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
                    await _governanceService.saveProcessPolicy(
                      processCode: processCode,
                      sectionName: sectionName,
                      moduleName: moduleName,
                      configMode: configMode,
                      assignedVerifierIds: verifierIds,
                      isInfinite: isInfinite,
                    );
                    _showMessage('Process policy for "$processCode" updated successfully!');
                    _loadAllData();
                  } catch (e) {
                    setState(() => _isLoading = false);
                    _showMessage('Failed to save process policy: $e', isError: true);
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
                child: const Text('Save Process Policy'),
              ),
            ],
          );
        },
      ),
    );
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
            title: Row(
              children: [
                const Icon(Icons.people_alt, color: Colors.indigo),
                const SizedBox(width: 8),
                const Text('Assign Users to Handle & Verify', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
              ],
            ),
            content: SizedBox(
              width: 440,
              height: 480,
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
                  DropdownButton<String>(
                    value: _selectedStatusFilter,
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                      DropdownMenuItem(value: 'PENDING_VERIFICATION', child: Text('Pending Verification')),
                      DropdownMenuItem(value: 'AWAITING_ASSIGNMENT', child: Text('Awaiting Assignment')),
                      DropdownMenuItem(value: 'VERIFIED', child: Text('Verified & Sealed')),
                      DropdownMenuItem(value: 'REJECTED', child: Text('Rejected')),
                      DropdownMenuItem(value: 'EXEMPT', child: Text('Exempt')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedStatusFilter = val);
                        _loadAllData();
                      }
                    },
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 900 ? 4 : (constraints.maxWidth > 600 ? 3 : 2);
        return GridView.count(
          crossAxisCount: crossAxisCount,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 2.3,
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
                IconButton(
                  icon: const Icon(Icons.lock_open, color: Colors.blueGrey, size: 20),
                  tooltip: 'Rollback Verified (Unlock for correction)',
                  onPressed: () => _openRollbackUnlockDialog(r['target_table'], (r['id'] as num).toInt()),
                ),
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('This unlocks the record temporarily for correction by factory staff:'),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: durationMinutes,
                decoration: const InputDecoration(labelText: 'Unlock Duration', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 15, child: Text('15 Minutes')),
                  DropdownMenuItem(value: 30, child: Text('30 Minutes (Recommended)')),
                  DropdownMenuItem(value: 60, child: Text('1 Hour')),
                  DropdownMenuItem(value: 120, child: Text('2 Hours')),
                ],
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
    final reasonCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject Record $table#$id'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('A mandatory rejection reason is required:'),
            const SizedBox(height: 8),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'State reason for rejection...'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (reasonCtrl.text.trim().isEmpty) {
                _showMessage('Rejection reason cannot be blank', isError: true);
                return;
              }
              Navigator.pop(context);
              setState(() => _isLoading = true);
              try {
                await _governanceService.rejectSingleRecord(
                  targetTable: table,
                  targetRecordId: id,
                  rejectionReason: reasonCtrl.text.trim(),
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
    );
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Pending Edit & Deletion Approvals', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              DropdownButton<String>(
                value: _requestStatusFilter,
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All Requests')),
                  DropdownMenuItem(value: 'PENDING', child: Text('Pending Only')),
                  DropdownMenuItem(value: 'APPROVED', child: Text('Approved / Unlocked')),
                  DropdownMenuItem(value: 'REJECTED', child: Text('Rejected')),
                  DropdownMenuItem(value: 'COMPLETED', child: Text('Completed')),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _requestStatusFilter = val);
                    _loadAllData();
                  }
                },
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
                Text(
                  '${r['request_type']} Request: ${r['target_table'].toString().toUpperCase()} #${r['target_record_id']}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const Spacer(),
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
                child: Text('Reason: ${r['reason']}', style: TextStyle(fontStyle: FontStyle.italic, color: Colors.grey.shade800)),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.close, size: 16, color: Colors.red),
                    label: const Text('Reject Request', style: TextStyle(color: Colors.red)),
                    onPressed: () => _openRequestDecisionDialog(r['id'], 'REJECT'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.lock_open, size: 16),
                    label: const Text('Allow by (Rollback Verified / Unlock)'),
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
    final reasonCtrl = TextEditingController();
    int durationMinutes = 30;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isAllow = decision == 'ALLOW';

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text(isAllow ? 'Allow Unlock for Correction' : 'Reject Request'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isAllow) ...[
                  const Text('Record will be unlocked temporarily for correction:'),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    value: durationMinutes,
                    decoration: const InputDecoration(labelText: 'Unlock Duration', border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 15, child: Text('15 Minutes')),
                      DropdownMenuItem(value: 30, child: Text('30 Minutes (Standard)')),
                      DropdownMenuItem(value: 60, child: Text('1 Hour')),
                      DropdownMenuItem(value: 120, child: Text('2 Hours')),
                    ],
                    onChanged: (val) => setModalState(() => durationMinutes = val ?? 30),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: reasonCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: isAllow ? 'Approval Note (Optional)' : 'Rejection Reason (Required)',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  if (!isAllow && reasonCtrl.text.trim().isEmpty) {
                    _showMessage('Please provide a reason for rejection', isError: true);
                    return;
                  }
                  Navigator.pop(context);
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

  // ===========================================================================
  // TAB 4: ACTIVE GRANTS & POLICY AUDIT HISTORY
  // ===========================================================================
  Widget _buildGrantsAndHistoryTab() {
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: const Padding(
            padding: EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Active Unlock Grants', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                SizedBox(height: 12),
                Text('Real-time temporary unlock grants permitting record edits prior to re-sealing.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: const Padding(
            padding: EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Verification Policy Version History', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                SizedBox(height: 12),
                Text('Complete immutable audit log of administrative configuration updates and policy versions.'),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
