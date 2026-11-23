import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/governance_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/governance_badge.dart';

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

  // Verification Overview Data
  Map<String, dynamic> _overview = {
    'total_rules': 0,
    'global_rules': 0,
    'section_rules': 0,
    'process_rules': 0,
    'active_rules': 0,
    'inactive_rules': 0,
    'unassigned_rules_count': 0,
  };

  // Rule Inventory & Metadata
  List<Map<String, dynamic>> _policies = [];
  List<Map<String, dynamic>> _filteredPolicies = [];
  List<Map<String, dynamic>> _eligibleVerifiers = [];
  Map<String, dynamic> _sectionsAndProcesses = {};

  // Table Filters
  String _selectedScopeFilter = 'all';
  String _selectedStatusFilter = 'all';
  final TextEditingController _searchController = TextEditingController();

  // Supplementary Form Controllers (Record Sealing & Unlock)
  final _entityTypeController = TextEditingController(text: 'transaction');
  final _entityIdController = TextEditingController();
  Map<String, dynamic>? _searchedStatus;

  final _unlockEntityTypeController = TextEditingController(text: 'transaction');
  final _unlockEntityIdController = TextEditingController();
  final _unlockReasonController = TextEditingController();
  int _unlockDuration = 30;

  final _amendmentIdController = TextEditingController();
  final _mfaTokenController = TextEditingController();
  final _reviewCommentsController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _governanceService = GovernanceService(_apiService);
    _loadAllPolicyData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    _entityTypeController.dispose();
    _entityIdController.dispose();
    _unlockEntityTypeController.dispose();
    _unlockEntityIdController.dispose();
    _unlockReasonController.dispose();
    _amendmentIdController.dispose();
    _mfaTokenController.dispose();
    _reviewCommentsController.dispose();
    super.dispose();
  }

  Future<void> _loadAllPolicyData() async {
    setState(() => _isLoading = true);
    try {
      final overviewFuture = _governanceService.getPoliciesOverview();
      final policiesFuture = _governanceService.getPolicies();
      final verifiersFuture = _governanceService.getEligibleVerifiers();
      final hierarchyFuture = _governanceService.getSectionsAndProcesses();

      final results = await Future.wait([
        overviewFuture,
        policiesFuture,
        verifiersFuture,
        hierarchyFuture,
      ]);

      setState(() {
        _overview = results[0] as Map<String, dynamic>;
        _policies = results[1] as List<Map<String, dynamic>>;
        _eligibleVerifiers = results[2] as List<Map<String, dynamic>>;
        _sectionsAndProcesses = results[3] as Map<String, dynamic>;
        _applyFilters();
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to load verification policies: $e', isError: true);
    }
  }

  void _applyFilters() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      _filteredPolicies = _policies.where((p) {
        final matchesScope = _selectedScopeFilter == 'all' ||
            (p['scope_level']?.toString().toLowerCase() == _selectedScopeFilter);
        final matchesStatus = _selectedStatusFilter == 'all' ||
            (p['status']?.toString().toLowerCase() == _selectedStatusFilter);
        final ruleName = (p['rule_name'] ?? '').toString().toLowerCase();
        final matchesSearch = query.isEmpty || ruleName.contains(query);
        return matchesScope && matchesStatus && matchesSearch;
      }).toList();
    });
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
  // AREA A: OVERVIEW KPI CARDS
  // ===========================================================================
  Widget _buildOverviewSection() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.dashboard_customize, color: Theme.of(context).primaryColor),
                const SizedBox(width: 8),
                const Text(
                  'Verification Overview',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Reload Overview & Policies',
                  onPressed: _loadAllPolicyData,
                ),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final crossAxisCount = constraints.maxWidth > 900
                    ? 6
                    : (constraints.maxWidth > 600 ? 3 : 2);
                return GridView.count(
                  crossAxisCount: crossAxisCount,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 2.2,
                  children: [
                    _buildKpiCard('Total Rules', '${_overview['total_rules'] ?? 0}', Icons.list_alt, Colors.blue),
                    _buildKpiCard('Global Rules', '${_overview['global_rules'] ?? 0}', Icons.public, Colors.indigo),
                    _buildKpiCard('Section Rules', '${_overview['section_rules'] ?? 0}', Icons.folder_special, Colors.teal),
                    _buildKpiCard('Process Rules', '${_overview['process_rules'] ?? 0}', Icons.precision_manufacturing, Colors.deepPurple),
                    _buildKpiCard('Active Rules', '${_overview['active_rules'] ?? 0}', Icons.check_circle, Colors.green),
                    _buildKpiCard('Unassigned Verifiers', '${_overview['unassigned_rules_count'] ?? 0}', Icons.warning_amber_rounded, Colors.orange),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(String title, String value, IconData icon, MaterialColor color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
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
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: color.shade800,
                  ),
                ),
                Text(
                  title,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // AREA B: CREATE / EDIT VERIFICATION RULE DIALOG
  // ===========================================================================
  void _openRuleFormDialog({Map<String, dynamic>? existingRule}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _VerificationRuleFormDialog(
        existingRule: existingRule,
        eligibleVerifiers: _eligibleVerifiers,
        sectionsAndProcesses: _sectionsAndProcesses,
        governanceService: _governanceService,
        onSaved: () {
          _loadAllPolicyData();
          _showMessage(
            existingRule == null
                ? 'Verification rule created successfully!'
                : 'Verification rule updated successfully!',
          );
        },
      ),
    );
  }

  // ===========================================================================
  // AREA C: MANAGE VERIFICATION RULES TABLE
  // ===========================================================================
  Widget _buildManageRulesSection() {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Configured Verification Rules',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: () => _openRuleFormDialog(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Create Rule'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).primaryColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Filter controls row
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 250,
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search by rule name...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                _applyFilters();
                              },
                            )
                          : null,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (_) => _applyFilters(),
                  ),
                ),
                DropdownButton<String>(
                  value: _selectedScopeFilter,
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All Scopes')),
                    DropdownMenuItem(value: 'global', child: Text('Global Only')),
                    DropdownMenuItem(value: 'section', child: Text('Section Only')),
                    DropdownMenuItem(value: 'process', child: Text('Process Only')),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedScopeFilter = val);
                      _applyFilters();
                    }
                  },
                ),
                DropdownButton<String>(
                  value: _selectedStatusFilter,
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'active', child: Text('Active')),
                    DropdownMenuItem(value: 'inactive', child: Text('Inactive')),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedStatusFilter = val);
                      _applyFilters();
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Table
            if (_filteredPolicies.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36.0),
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.rule_folder_outlined, size: 48, color: Colors.grey.shade400),
                      const SizedBox(height: 8),
                      Text(
                        'No verification rules configured matching the selected criteria.',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columnSpacing: 18,
                  headingRowColor: WidgetStateProperty.all(Colors.grey.shade100),
                  columns: const [
                    DataColumn(label: Text('Rule Name', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Scope', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Target Sections / Processes', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Requirement', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Verifiers', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Approval Condition', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Version', style: TextStyle(fontWeight: FontWeight.bold))),
                    DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                  ],
                  rows: _filteredPolicies.map((policy) {
                    final scope = (policy['scope_level'] ?? 'global').toString().toUpperCase();
                    final req = policy['verification_required'] == true;
                    final isActive = policy['status'] == 'active';
                    final verifiers = (policy['verifiers'] as List<dynamic>? ?? []);
                    final cond = policy['approval_condition'] ?? 'any_one';
                    final minApp = policy['min_approvals'] ?? 1;

                    String targetDesc = 'All Sections & Processes';
                    if (scope == 'SECTION') {
                      final secs = (policy['target_sections'] as List<dynamic>? ?? []);
                      targetDesc = secs.isEmpty ? 'None' : secs.join(', ');
                    } else if (scope == 'PROCESS') {
                      final procs = (policy['target_processes'] as List<dynamic>? ?? []);
                      targetDesc = procs.isEmpty ? 'None' : '${procs.length} process(es)';
                    }

                    String condDesc = 'Any One';
                    if (cond == 'all_assigned') {
                      condDesc = 'All Assigned (${verifiers.length})';
                    } else if (cond == 'minimum_approvals') {
                      condDesc = 'Min $minApp of ${verifiers.length}';
                    }

                    return DataRow(
                      cells: [
                        DataCell(
                          Text(
                            policy['rule_name'] ?? 'Unnamed',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        DataCell(
                          Chip(
                            label: Text(scope, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            backgroundColor: scope == 'GLOBAL'
                                ? Colors.indigo.shade50
                                : (scope == 'SECTION' ? Colors.teal.shade50 : Colors.purple.shade50),
                          ),
                        ),
                        DataCell(
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 180),
                            child: Text(
                              targetDesc,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: req ? Colors.green.shade50 : Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: req ? Colors.green.shade300 : Colors.amber.shade300),
                            ),
                            child: Text(
                              req ? 'Required' : 'Exempt',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: req ? Colors.green.shade800 : Colors.amber.shade900,
                              ),
                            ),
                          ),
                        ),
                        DataCell(
                          Text(
                            verifiers.isEmpty
                                ? 'None Assigned'
                                : '${verifiers.length} User(s)',
                            style: TextStyle(
                              fontSize: 12,
                              color: verifiers.isEmpty && req ? Colors.red : Colors.black87,
                              fontWeight: verifiers.isEmpty && req ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                        ),
                        DataCell(Text(condDesc, style: const TextStyle(fontSize: 12))),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isActive ? Icons.check_circle : Icons.cancel,
                                size: 16,
                                color: isActive ? Colors.green : Colors.grey,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isActive ? 'Active' : 'Inactive',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isActive ? Colors.green.shade800 : Colors.grey.shade700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        DataCell(Text('v${policy['policy_version'] ?? 1}')),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.info_outline, size: 18, color: Colors.blue),
                                tooltip: 'View Detail & History',
                                onPressed: () => _viewRuleDetailDialog(policy['id']),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit, size: 18, color: Colors.teal),
                                tooltip: 'Edit Rule',
                                onPressed: () => _openRuleFormDialog(existingRule: policy),
                              ),
                              IconButton(
                                icon: Icon(
                                  isActive ? Icons.toggle_on : Icons.toggle_off,
                                  size: 24,
                                  color: isActive ? Colors.green : Colors.grey,
                                ),
                                tooltip: isActive ? 'Deactivate Rule' : 'Activate Rule',
                                onPressed: () => _togglePolicyStatus(policy['id']),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _togglePolicyStatus(int policyId) async {
    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.togglePolicyStatus(policyId);
      final newStatus = res['new_status'] ?? 'updated';
      _showMessage('Rule status updated to $newStatus.');
      await _loadAllPolicyData();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to change rule status: $e', isError: true);
    }
  }

  // ===========================================================================
  // AREA D: RULE DETAIL & VERSION AUDIT HISTORY DIALOG
  // ===========================================================================
  Future<void> _viewRuleDetailDialog(int policyId) async {
    setState(() => _isLoading = true);
    try {
      final detail = await _governanceService.getPolicyDetail(policyId);
      setState(() => _isLoading = false);

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.verified, color: Colors.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${detail['rule_name']} (v${detail['policy_version']})',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 650,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDetailRow('Scope Level', (detail['scope_level'] ?? '').toUpperCase()),
                  _buildDetailRow('Verification Requirement', detail['verification_required'] == true ? 'Required' : 'Exempt (Not Required)'),
                  _buildDetailRow('Approval Condition', detail['approval_condition'] ?? 'any_one'),
                  _buildDetailRow('Minimum Approvals', '${detail['min_approvals'] ?? 1}'),
                  _buildDetailRow('Status', (detail['status'] ?? '').toUpperCase()),
                  _buildDetailRow('Created By', detail['creator_name'] ?? 'Admin'),
                  _buildDetailRow('Created At', detail['created_at'] ?? 'N/A'),
                  _buildDetailRow('Last Updated', detail['updated_at'] ?? 'N/A'),
                  const Divider(height: 24),
                  const Text(
                    'Assigned Verifiers',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  Builder(
                    builder: (context) {
                      final verifiers = (detail['verifiers'] as List<dynamic>? ?? []);
                      if (verifiers.isEmpty) {
                        return const Text('None assigned (fallback to default permissions)', style: TextStyle(color: Colors.grey));
                      }
                      return Wrap(
                        spacing: 8,
                        children: verifiers.map<Widget>((v) {
                          return Chip(
                            avatar: const Icon(Icons.person, size: 16),
                            label: Text('${v['username']} (${v['role']})'),
                          );
                        }).toList(),
                      );
                    },
                  ),
                  const Divider(height: 24),
                  const Text(
                    'Version Audit Trail',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  Builder(
                    builder: (context) {
                      final history = (detail['history'] as List<dynamic>? ?? []);
                      if (history.isEmpty) {
                        return const Text('No historical revisions recorded.', style: TextStyle(color: Colors.grey));
                      }
                      return ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: history.length,
                        separatorBuilder: (context, index) => const Divider(height: 8),
                        itemBuilder: (ctx, idx) {
                          final h = history[idx];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor: Colors.blue.shade50,
                              child: Text(
                                'v${h['policy_version']}',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                              ),
                            ),
                            title: Text(
                              '${h['change_type']} by ${h['changer_name']}',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            subtitle: Text(
                              'Timestamp: ${h['changed_at']}',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Failed to load policy detail: $e', isError: true);
    }
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 170,
            child: Text(
              '$label:',
              style: TextStyle(fontWeight: FontWeight.w600, color: Colors.grey.shade800, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // MAIN BUILD & SUPPLEMENTARY TABS (Record Sealing, Unlock, Amendments)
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
            unselectedLabelColor: Colors.grey,
            tabs: const [
              Tab(icon: Icon(Icons.rule), text: 'Verification Rules'),
              Tab(icon: Icon(Icons.verified_user), text: 'Record Sealing'),
              Tab(icon: Icon(Icons.lock_open), text: 'Unlock Requests'),
              Tab(icon: Icon(Icons.rate_review), text: 'Amendments'),
            ],
          ),
          if (_isLoading) const LinearProgressIndicator(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // Tab 1: Centralized Verification Management
                RefreshIndicator(
                  onRefresh: _loadAllPolicyData,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildOverviewSection(),
                        _buildManageRulesSection(),
                      ],
                    ),
                  ),
                ),
                // Tab 2: Record Sealing
                _buildVerificationTab(),
                // Tab 3: Unlock Requests
                _buildUnlockTab(),
                // Tab 4: Financial Amendments
                _buildAmendmentTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Inspect & Verify Record', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _entityTypeController.text,
                          decoration: const InputDecoration(labelText: 'Entity Type', border: OutlineInputBorder()),
                          items: const [
                            DropdownMenuItem(value: 'transaction', child: Text('Transaction / Ledger')),
                            DropdownMenuItem(value: 'voucher', child: Text('Financial Voucher')),
                            DropdownMenuItem(value: 'wage_record', child: Text('Wage / Job Work Record')),
                            DropdownMenuItem(value: 'payroll', child: Text('Payroll Record')),
                            DropdownMenuItem(value: 'raw_material_purchase', child: Text('Material Purchase')),
                            DropdownMenuItem(value: 'invoice', child: Text('Sales Invoice')),
                            DropdownMenuItem(value: 'attendance', child: Text('Attendance')),
                            DropdownMenuItem(value: 'employee', child: Text('Employee')),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _entityTypeController.text = val);
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _entityIdController,
                          decoration: const InputDecoration(labelText: 'Record ID', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        onPressed: _fetchRecordStatus,
                        icon: const Icon(Icons.search),
                        label: const Text('Inspect'),
                        style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_searchedStatus != null)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text('Record Governance State', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        GovernanceStatusBadge(state: _resolveRecordState(_searchedStatus!)),
                      ],
                    ),
                    const Divider(height: 24),
                    Text('Verification Status: ${_searchedStatus!['verification_status']}'),
                    Text('Lock Status: ${_searchedStatus!['lock_status']}'),
                    Text('Reconciliation Status: ${_searchedStatus!['reconciliation_status']}'),
                    Text('Lifecycle Status: ${_searchedStatus!['lifecycle_status']}'),
                    const SizedBox(height: 16),
                    if (_searchedStatus!['is_verified'] != true)
                      ElevatedButton.icon(
                        onPressed: _verifyCurrentRecord,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Verify and Seal Record'),
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  RecordLockState _resolveRecordState(Map<String, dynamic> status) {
    if (status['is_unlocked'] == true) return RecordLockState.unlocked;
    if (status['is_verified'] == true || status['is_locked'] == true) return RecordLockState.verified;
    return RecordLockState.unverified;
  }

  Future<void> _fetchRecordStatus() async {
    final entityType = _entityTypeController.text.trim();
    final entityId = int.tryParse(_entityIdController.text.trim());
    if (entityId == null) {
      _showMessage('Please enter a valid numeric Entity ID', isError: true);
      return;
    }
    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.getGovernanceStatus(entityType, entityId);
      setState(() {
        _searchedStatus = res;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Error fetching record status: $e', isError: true);
    }
  }

  Future<void> _verifyCurrentRecord() async {
    final entityType = _entityTypeController.text.trim();
    final entityId = int.tryParse(_entityIdController.text.trim());
    if (entityId == null) return;
    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.submitVerificationApproval(
        entityType: entityType,
        entityId: entityId,
      );
      _showMessage(res['message'] ?? 'Record verified successfully!');
      await _fetchRecordStatus();
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Verification failed: $e', isError: true);
    }
  }

  Widget _buildUnlockTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Request Temporary Record Unlock', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _unlockEntityTypeController.text,
                decoration: const InputDecoration(labelText: 'Entity Type', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'transaction', child: Text('Transaction / Ledger')),
                  DropdownMenuItem(value: 'wage_record', child: Text('Wage / Job Work Record')),
                  DropdownMenuItem(value: 'payroll', child: Text('Payroll Record')),
                  DropdownMenuItem(value: 'raw_material_purchase', child: Text('Material Purchase')),
                  DropdownMenuItem(value: 'invoice', child: Text('Sales Invoice')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _unlockEntityTypeController.text = val);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _unlockEntityIdController,
                decoration: const InputDecoration(labelText: 'Record ID', border: OutlineInputBorder()),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _unlockReasonController,
                decoration: const InputDecoration(labelText: 'Reason for Unlock (Mandatory)', border: OutlineInputBorder()),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: _unlockDuration,
                decoration: const InputDecoration(labelText: 'Unlock Duration', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 15, child: Text('15 Minutes')),
                  DropdownMenuItem(value: 30, child: Text('30 Minutes (Standard)')),
                  DropdownMenuItem(value: 60, child: Text('1 Hour')),
                  DropdownMenuItem(value: 120, child: Text('2 Hours')),
                ],
                onChanged: (val) {
                  if (val != null) setState(() => _unlockDuration = val);
                },
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _requestUnlock,
                icon: const Icon(Icons.lock_open),
                label: const Text('Submit Unlock Request'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade800, foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _requestUnlock() async {
    final entityType = _unlockEntityTypeController.text.trim();
    final entityId = int.tryParse(_unlockEntityIdController.text.trim());
    final reason = _unlockReasonController.text.trim();
    if (entityId == null || reason.isEmpty) {
      _showMessage('Please fill all required fields', isError: true);
      return;
    }
    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.requestUnlock(
        entityType: entityType,
        entityId: entityId,
        reason: reason,
        durationMinutes: _unlockDuration,
      );
      _showMessage('Unlock requested successfully! Grant ID: ${res['grant_id'] ?? res['id']}');
      _unlockReasonController.clear();
      setState(() => _isLoading = false);
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Unlock request failed: $e', isError: true);
    }
  }

  Widget _buildAmendmentTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Review & Approve Financial Amendment', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(
                controller: _amendmentIdController,
                decoration: const InputDecoration(labelText: 'Amendment ID', border: OutlineInputBorder()),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _mfaTokenController,
                decoration: const InputDecoration(labelText: 'MFA TOTP Token (For Tier 3 > ₹50,000)', border: OutlineInputBorder()),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: _approveAmendment,
                    icon: const Icon(Icons.check),
                    label: const Text('Approve Amendment'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _approveAmendment() async {
    final amendmentId = int.tryParse(_amendmentIdController.text.trim());
    if (amendmentId == null) {
      _showMessage('Please enter a valid Amendment ID', isError: true);
      return;
    }
    setState(() => _isLoading = true);
    try {
      final mfa = _mfaTokenController.text.trim();
      await _governanceService.approveAmendment(
        amendmentId: amendmentId,
        mfaToken: mfa.isNotEmpty ? mfa : null,
      );
      _showMessage('Amendment #$amendmentId approved successfully!');
      _amendmentIdController.clear();
      _mfaTokenController.clear();
      setState(() => _isLoading = false);
    } catch (e) {
      setState(() => _isLoading = false);
      _showMessage('Amendment approval failed: $e', isError: true);
    }
  }
}


// =============================================================================
// VERIFICATION RULE CREATE / EDIT FORM MODAL
// =============================================================================
class _VerificationRuleFormDialog extends StatefulWidget {
  final Map<String, dynamic>? existingRule;
  final List<Map<String, dynamic>> eligibleVerifiers;
  final Map<String, dynamic> sectionsAndProcesses;
  final GovernanceService governanceService;
  final VoidCallback onSaved;

  const _VerificationRuleFormDialog({
    this.existingRule,
    required this.eligibleVerifiers,
    required this.sectionsAndProcesses,
    required this.governanceService,
    required this.onSaved,
  });

  @override
  State<_VerificationRuleFormDialog> createState() =>
      _VerificationRuleFormDialogState();
}

class _VerificationRuleFormDialogState
    extends State<_VerificationRuleFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _ruleNameController;
  late String _scopeLevel; // 'global', 'section', 'process'
  late bool _verificationRequired;
  late String _approvalCondition; // 'any_one', 'all_assigned', 'minimum_approvals'
  late int _minApprovals;
  late String _status; // 'active', 'inactive'

  List<String> _selectedSections = [];
  List<String> _selectedProcesses = [];
  List<int> _selectedVerifierIds = [];

  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final rule = widget.existingRule;
    _ruleNameController = TextEditingController(text: rule?['rule_name'] ?? '');
    _scopeLevel = (rule?['scope_level'] ?? 'global').toString().toLowerCase();
    _verificationRequired = rule?['verification_required'] ?? true;
    _approvalCondition = rule?['approval_condition'] ?? 'any_one';
    _minApprovals = rule?['min_approvals'] ?? 1;
    _status = rule?['status'] ?? 'active';

    if (rule != null) {
      _selectedSections = List<String>.from(rule['target_sections'] ?? []);
      _selectedProcesses = List<String>.from(rule['target_processes'] ?? []);
      final vers = rule['verifiers'] as List<dynamic>? ?? [];
      _selectedVerifierIds = vers.map((v) => (v['user_id'] as num).toInt()).toList();
    }
  }

  @override
  void dispose() {
    _ruleNameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_scopeLevel == 'section' && _selectedSections.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least one Section.'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_scopeLevel == 'process' && _selectedProcesses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least one Process.'), backgroundColor: Colors.red),
      );
      return;
    }

    if (_verificationRequired) {
      if (_approvalCondition == 'all_assigned' && _selectedVerifierIds.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Assigned verifiers required when condition is "All Assigned".'), backgroundColor: Colors.red),
        );
        return;
      }
      if (_approvalCondition == 'minimum_approvals' && _minApprovals > _selectedVerifierIds.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Minimum approvals ($_minApprovals) cannot exceed assigned verifiers (${_selectedVerifierIds.length}).'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
    }

    setState(() => _isSaving = true);
    final payload = {
      'rule_name': _ruleNameController.text.trim(),
      'scope_level': _scopeLevel,
      'target_sections': _selectedSections,
      'target_processes': _selectedProcesses,
      'verification_required': _verificationRequired,
      'assigned_verifier_ids': _selectedVerifierIds,
      'approval_condition': _approvalCondition,
      'min_approvals': _minApprovals,
      'status': _status,
    };

    try {
      if (widget.existingRule == null) {
        final res = await widget.governanceService.createPolicy(payload);
        final conflicts = (res['conflicts'] as List<dynamic>? ?? []);
        if (conflicts.isNotEmpty && mounted) {
          await showDialog(
            context: context,
            builder: (c) => AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.warning, color: Colors.orange),
                  SizedBox(width: 8),
                  Text('Precedence & Overlap Notice'),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('The new rule was saved, but please note these potential overlaps:'),
                  const SizedBox(height: 8),
                  ...conflicts.map((conf) => Text('• $conf', style: const TextStyle(fontSize: 12))),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('Understood')),
              ],
            ),
          );
        }
      } else {
        final policyId = widget.existingRule!['id'] as int;
        await widget.governanceService.updatePolicy(policyId, payload);
      }

      if (mounted) {
        Navigator.pop(context);
        widget.onSaved();
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving rule: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final modules = (widget.sectionsAndProcesses['modules'] as List<dynamic>? ?? []);

    return AlertDialog(
      title: Text(
        widget.existingRule == null ? 'Create Verification Rule' : 'Edit Verification Rule',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      content: SizedBox(
        width: 650,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Rule Name
                TextFormField(
                  controller: _ruleNameController,
                  decoration: const InputDecoration(
                    labelText: 'Rule Name *',
                    hintText: 'e.g., Mandatory Payroll & Advance Verification',
                    border: OutlineInputBorder(),
                  ),
                  validator: (val) =>
                      val == null || val.trim().isEmpty ? 'Please enter a rule name' : null,
                ),
                const SizedBox(height: 16),

                // 2. Apply To (Scope Level)
                const Text('Apply To *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: RadioListTile<String>(
                        title: const Text('Global', style: TextStyle(fontSize: 12)),
                        subtitle: const Text('All sections & processes', style: TextStyle(fontSize: 10)),
                        value: 'global',
                        groupValue: _scopeLevel,
                        dense: true,
                        onChanged: (val) => setState(() => _scopeLevel = val!),
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<String>(
                        title: const Text('Section(s)', style: TextStyle(fontSize: 12)),
                        subtitle: const Text('Specific section(s)', style: TextStyle(fontSize: 10)),
                        value: 'section',
                        groupValue: _scopeLevel,
                        dense: true,
                        onChanged: (val) => setState(() => _scopeLevel = val!),
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<String>(
                        title: const Text('Process(es)', style: TextStyle(fontSize: 12)),
                        subtitle: const Text('Individual processes', style: TextStyle(fontSize: 10)),
                        value: 'process',
                        groupValue: _scopeLevel,
                        dense: true,
                        onChanged: (val) => setState(() => _scopeLevel = val!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // 3. Hierarchy Target Selectors
                if (_scopeLevel == 'section') ...[
                  const Text('Select Particular Section(s) *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Container(
                    height: 160,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView(
                      children: modules.expand<Widget>((m) {
                        final modName = (m['module_name'] ?? '').toString().toUpperCase();
                        final secs = (m['sections'] as List<dynamic>? ?? []);
                        return [
                          Container(
                            color: Colors.grey.shade100,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Text(modName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                          ),
                          ...secs.map((s) {
                            final secName = s['section_name'] as String;
                            final isChecked = _selectedSections.contains(secName);
                            return CheckboxListTile(
                              title: Text(secName, style: const TextStyle(fontSize: 12)),
                              value: isChecked,
                              dense: true,
                              onChanged: (bool? val) {
                                setState(() {
                                  if (val == true) {
                                    _selectedSections.add(secName);
                                  } else {
                                    _selectedSections.remove(secName);
                                  }
                                });
                              },
                            );
                          }),
                        ];
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                if (_scopeLevel == 'process') ...[
                  const Text('Select Particular Process(es) *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  Container(
                    height: 180,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView(
                      children: modules.expand<Widget>((m) {
                        final modName = (m['module_name'] ?? '').toString().toUpperCase();
                        final secs = (m['sections'] as List<dynamic>? ?? []);
                        return [
                          Container(
                            color: Colors.grey.shade100,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Text(modName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                          ),
                          ...secs.expand<Widget>((s) {
                            final procs = (s['processes'] as List<dynamic>? ?? []);
                            return procs.map((p) {
                              final code = p['code'] as String;
                              final name = p['name'] as String;
                              final isChecked = _selectedProcesses.contains(code);
                              return CheckboxListTile(
                                title: Text(name, style: const TextStyle(fontSize: 12)),
                                subtitle: Text(code, style: TextStyle(fontSize: 10, color: Colors.grey.shade600)),
                                value: isChecked,
                                dense: true,
                                onChanged: (bool? val) {
                                  setState(() {
                                    if (val == true) {
                                      _selectedProcesses.add(code);
                                    } else {
                                      _selectedProcesses.remove(code);
                                    }
                                  });
                                },
                              );
                            });
                          }),
                        ];
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // 4. Verification Requirement (Required vs Not Required / Exemption)
                const Text('Verification Requirement *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                Row(
                  children: [
                    Expanded(
                      child: RadioListTile<bool>(
                        title: const Text('Required', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        subtitle: const Text('Records require verification', style: TextStyle(fontSize: 10)),
                        value: true,
                        groupValue: _verificationRequired,
                        dense: true,
                        onChanged: (val) => setState(() => _verificationRequired = val!),
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<bool>(
                        title: const Text('Not Required (Exempt)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        subtitle: const Text('Exempt from verification', style: TextStyle(fontSize: 10)),
                        value: false,
                        groupValue: _verificationRequired,
                        dense: true,
                        onChanged: (val) => setState(() => _verificationRequired = val!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 5. Assigned Verifiers (Search & Multi-select)
                if (_verificationRequired) ...[
                  const Text('Assigned Verifiers', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  const Text('Select authorized users who can verify records governed by this rule.', style: TextStyle(fontSize: 11, color: Colors.grey)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: widget.eligibleVerifiers.map((u) {
                      final uid = (u['id'] as num).toInt();
                      final isSelected = _selectedVerifierIds.contains(uid);
                      return FilterChip(
                        selected: isSelected,
                        avatar: CircleAvatar(
                          radius: 10,
                          backgroundColor: isSelected ? Colors.white : Colors.grey.shade300,
                          child: Icon(Icons.person, size: 12, color: isSelected ? Theme.of(context).primaryColor : Colors.black54),
                        ),
                        label: Text('${u['username']} (${u['role']})', style: const TextStyle(fontSize: 12)),
                        onSelected: (bool selected) {
                          setState(() {
                            if (selected) {
                              _selectedVerifierIds.add(uid);
                            } else {
                              _selectedVerifierIds.remove(uid);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),

                  // 6. Approval Condition
                  const Text('Approval Condition *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  DropdownButtonFormField<String>(
                    value: _approvalCondition,
                    decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'any_one', child: Text('Any One Assigned Verifier')),
                      DropdownMenuItem(value: 'all_assigned', child: Text('All Assigned Verifiers')),
                      DropdownMenuItem(value: 'minimum_approvals', child: Text('Minimum Number of Approvals')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _approvalCondition = val);
                    },
                  ),
                  if (_approvalCondition == 'minimum_approvals') ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      initialValue: _minApprovals.toString(),
                      decoration: const InputDecoration(
                        labelText: 'Minimum Required Approvals *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (val) {
                        final n = int.tryParse(val.trim());
                        if (n != null) _minApprovals = n;
                      },
                    ),
                  ],
                  const SizedBox(height: 16),
                ],

                // 7. Rule Status
                const Text('Rule Status *', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                DropdownButtonFormField<String>(
                  value: _status,
                  decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'active', child: Text('Active')),
                    DropdownMenuItem(value: 'inactive', child: Text('Inactive')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _status = val);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).primaryColor,
            foregroundColor: Colors.white,
          ),
          child: _isSaving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Save Rule'),
        ),
      ],
    );
  }
}
