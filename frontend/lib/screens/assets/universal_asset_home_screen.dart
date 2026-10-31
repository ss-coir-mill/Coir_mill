import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/asset_maintenance_service.dart';
import '../../services/asset_report_service.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../widgets/maintenance_form_dialog.dart';
import '../../widgets/maintenance_payment_dialog.dart';
import '../../widgets/maintenance_document_dialog.dart';
import '../config/asset_configuration_screen.dart';
import 'asset_form_screen.dart';
import 'asset_detail_screen.dart';
// Legacy screens — preserved for read-only access during Phase 12 cutover
import '../vehicle_management_screen.dart';
import '../factory_management_screen.dart';

class UniversalAssetHomeScreen extends StatefulWidget {
  const UniversalAssetHomeScreen({super.key});

  @override
  State<UniversalAssetHomeScreen> createState() => _UniversalAssetHomeScreenState();
}

class _UniversalAssetHomeScreenState extends State<UniversalAssetHomeScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AssetService _assetService = AssetService();
  final AssetConfigService _configService = AssetConfigService();
  final AssetMaintenanceService _maintenanceService = AssetMaintenanceService();
  final AssetReportService _reportService = AssetReportService();
  final NumberFormat _currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  bool _isLoading = true;
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _assetTypes = [];

  // Filter States - Assets Tab
  int? _selectedTypeId;
  String _selectedStatus = 'All';
  final TextEditingController _searchCtrl = TextEditingController();

  // Filter States - Maintenance Tab (Phase 6)
  bool _isMaintenanceLoading = false;
  List<Map<String, dynamic>> _maintenanceRecords = [];
  String _maintFilterStatus = 'All';
  String _maintFilterPayment = 'All';
  final TextEditingController _maintSearchCtrl = TextEditingController();

  // Filter States - Reports Tab (Phase 8)
  bool _isReportLoading = false;
  Map<String, dynamic>? _registerReport;
  List<Map<String, dynamic>> _tcoItems = [];
  List<Map<String, dynamic>> _reminders = [];
  int _reportSubTab = 0; // 0: Register Summary, 1: TCO Analysis, 2: Service Reminders

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        setState(() {});
        if (_tabController.index == 1) {
          _loadMaintenanceData();
        } else if (_tabController.index == 2) {
          _loadReportData();
        }
      }
    });
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    _maintSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReportData() async {
    setState(() => _isReportLoading = true);
    final reg = await _reportService.getAssetRegisterReport();
    final tco = await _reportService.getTCOReport();
    final rem = await _reportService.getReminders();

    if (!mounted) return;
    setState(() {
      _registerReport = reg;
      _tcoItems = tco;
      _reminders = rem;
      _isReportLoading = false;
    });
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes();
    final assets = await _assetService.getAssets(
      assetTypeId: _selectedTypeId,
      statusFilter: _selectedStatus == 'All' ? null : _selectedStatus,
      search: _searchCtrl.text.trim().isNotEmpty ? _searchCtrl.text.trim() : null,
    );

    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _assets = assets;
      _isLoading = false;
    });
  }

  Future<void> _loadMaintenanceData() async {
    setState(() => _isMaintenanceLoading = true);
    final records = await _maintenanceService.getMaintenanceRecords(
      statusFilter: _maintFilterStatus == 'All' ? null : _maintFilterStatus,
      paymentStatus: _maintFilterPayment == 'All' ? null : _maintFilterPayment,
      search: _maintSearchCtrl.text.trim().isNotEmpty ? _maintSearchCtrl.text.trim() : null,
    );

    if (!mounted) return;
    setState(() {
      _maintenanceRecords = records;
      _isMaintenanceLoading = false;
    });
  }

  Color _getStatusColor(String? status) {
    switch (status) {
      case 'Active':
        return Colors.green;
      case 'Under Maintenance':
        return Colors.orange;
      case 'Breakdown':
        return Colors.red;
      case 'Decommissioned':
      case 'Disposed':
        return Colors.grey;
      default:
        return Colors.blue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Asset Management'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Asset Configuration',
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AssetConfigurationScreen()),
              );
              _loadData();
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadData,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.inventory_2_outlined), text: 'Assets'),
            Tab(icon: Icon(Icons.build_circle_outlined), text: 'Assets Maintenance'),
            Tab(icon: Icon(Icons.assessment_outlined), text: 'Asset Reports'),
            Tab(icon: Icon(Icons.history_edu_outlined), text: 'Legacy (Archived)'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildAssetListTab(),
          _buildMaintenanceTab(),
          _buildReportsTab(),
          _buildLegacyTab(),
        ],
      ),
      floatingActionButton: _tabController.index == 0
          ? FloatingActionButton.extended(
              onPressed: () async {
                final created = await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AssetFormScreen()),
                );
                if (created == true) _loadData();
              },
              icon: const Icon(Icons.add),
              label: const Text('Register Asset'),
            )
          : _tabController.index == 1
              ? FloatingActionButton.extended(
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (_) => MaintenanceFormDialog(
                        onSaved: _loadMaintenanceData,
                      ),
                    );
                  },
                  icon: const Icon(Icons.add_task),
                  label: const Text('Log Maintenance'),
                )
              : null,
    );
  }

  // ── TAB 1: Add Assets List ─────────────────────────────────────────────────
  Widget _buildAssetListTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: Column(
        children: [
          // ── Search & Filter Controls ──────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Search by asset name, code, serial or model...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          _loadData();
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onSubmitted: (_) => _loadData(),
            ),
          ),

          // ── Category Filter Chips ─────────────────────────────────────────
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All Categories'),
                  selected: _selectedTypeId == null,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() => _selectedTypeId = null);
                      _loadData();
                    }
                  },
                ),
                ..._assetTypes.map((t) {
                  final isSelected = _selectedTypeId == t['id'];
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: ChoiceChip(
                      label: Text(t['name']),
                      selected: isSelected,
                      onSelected: (selected) {
                        setState(() => _selectedTypeId = selected ? t['id'] : null);
                        _loadData();
                      },
                    ),
                  );
                }),
              ],
            ),
          ),

          // ── Asset Cards List ──────────────────────────────────────────────
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _assets.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.inventory_2_outlined, size: 64, color: Colors.grey),
                            const SizedBox(height: 16),
                            const Text('No assets found matching filters.', style: TextStyle(fontSize: 16)),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () async {
                                final created = await Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => const AssetFormScreen()),
                                );
                                if (created == true) _loadData();
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('Register New Asset'),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
                        itemCount: _assets.length,
                        itemBuilder: (context, index) {
                          final a = _assets[index];
                          final String status = a['status'] ?? 'Active';
                          final double cost = (a['purchase_cost'] as num?)?.toDouble() ?? 0.0;

                          return Card(
                            elevation: 1.5,
                            margin: const EdgeInsets.only(bottom: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () async {
                                final result = await Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => AssetDetailScreen(assetId: a['id'])),
                                );
                                if (result == true) _loadData();
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            a['name'] ?? '',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: _getStatusColor(status).withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            status,
                                            style: TextStyle(
                                              color: _getStatusColor(status),
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Code: ${a['asset_code']} • ${a['asset_type_name'] ?? ""}',
                                      style: TextStyle(color: Colors.grey.shade700, fontSize: 13, fontWeight: FontWeight.w500),
                                    ),
                                    const Divider(height: 16),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          a['location'] != null && a['location'].toString().isNotEmpty
                                              ? '📍 ${a['location']}'
                                              : '📍 Main Facility',
                                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                        ),
                                        Text(
                                          cost > 0 ? _currencyFormat.format(cost) : '—',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.indigo),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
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

  // ── TAB 2: Assets Maintenance Hub (Phase 6) ──────────────────────────────
  Widget _buildMaintenanceTab() {
    final statusList = ['All', 'Scheduled', 'In Progress', 'Completed', 'Cancelled'];
    final paymentFilterList = ['All', 'Unpaid', 'Partially Paid', 'Fully Paid', 'Advance Paid'];

    return RefreshIndicator(
      onRefresh: _loadMaintenanceData,
      child: Column(
        children: [
          // Search & Filter Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _maintSearchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search maintenance code, workshop, work order...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _maintSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _maintSearchCtrl.clear();
                                _loadMaintenanceData();
                              },
                            )
                          : null,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onSubmitted: (_) => _loadMaintenanceData(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: _loadMaintenanceData,
                  icon: const Icon(Icons.filter_list, size: 20),
                  tooltip: 'Apply Filters',
                ),
              ],
            ),
          ),

          // Horizontal Status Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                const Text('Status: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                ...statusList.map((st) {
                  final isSelected = _maintFilterStatus == st;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(st, style: const TextStyle(fontSize: 12)),
                      selected: isSelected,
                      onSelected: (selected) {
                        setState(() => _maintFilterStatus = selected ? st : 'All');
                        _loadMaintenanceData();
                      },
                    ),
                  );
                }),
                const SizedBox(width: 12),
                const Text('Payment: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                ...paymentFilterList.map((pf) {
                  final isSelected = _maintFilterPayment == pf;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(pf, style: const TextStyle(fontSize: 12)),
                      selected: isSelected,
                      onSelected: (selected) {
                        setState(() => _maintFilterPayment = selected ? pf : 'All');
                        _loadMaintenanceData();
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 4),

          // Maintenance Records List
          Expanded(
            child: _isMaintenanceLoading
                ? const Center(child: CircularProgressIndicator())
                : _maintenanceRecords.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.build_circle_outlined, size: 64, color: Colors.grey.shade400),
                            const SizedBox(height: 16),
                            const Text('No maintenance records found.', style: TextStyle(fontSize: 16)),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () {
                                showDialog(
                                  context: context,
                                  builder: (_) => MaintenanceFormDialog(onSaved: _loadMaintenanceData),
                                );
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('Log Maintenance Event'),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 80),
                        itemCount: _maintenanceRecords.length,
                        itemBuilder: (context, index) {
                          final m = _maintenanceRecords[index];
                          final double cost = (m['total_cost'] as num?)?.toDouble() ?? 0.0;
                          final double paid = (m['total_paid'] as num?)?.toDouble() ?? 0.0;
                          final double outstanding = (m['total_outstanding'] as num?)?.toDouble() ?? 0.0;
                          final String pStatus = m['payment_status'] ?? 'Unpaid';
                          final String status = m['status'] ?? 'Scheduled';
                          final dateStr = m['maintenance_date'] != null
                              ? DateFormat('dd MMM yyyy').format(DateTime.parse(m['maintenance_date']))
                              : '';

                          return Card(
                            elevation: 1.5,
                            margin: const EdgeInsets.only(bottom: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Top row: Code + Status Badge + Priority
                                  Row(
                                    children: [
                                      Text(
                                        m['maintenance_code'] ?? 'MNT',
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.blue.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          m['maintenance_type'] ?? 'Service',
                                          style: TextStyle(fontSize: 11, color: Colors.blue.shade800, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                      const Spacer(),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: status == 'Completed' ? Colors.green.shade50 : Colors.orange.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          status,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: status == 'Completed' ? Colors.green.shade800 : Colors.orange.shade800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),

                                  // Asset Name & Workshop
                                  Text(
                                    '${m['asset_code']} - ${m['asset_name']}',
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                  ),
                                  if (m['service_center'] != null && m['service_center'].toString().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Row(
                                        children: [
                                          Icon(Icons.store_outlined, size: 14, color: Colors.grey.shade600),
                                          const SizedBox(width: 4),
                                          Text(
                                            m['service_center'],
                                            style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                          ),
                                          if (dateStr.isNotEmpty) ...[
                                            const SizedBox(width: 12),
                                            Icon(Icons.calendar_today_outlined, size: 14, color: Colors.grey.shade600),
                                            const SizedBox(width: 4),
                                            Text(dateStr, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                          ],
                                        ],
                                      ),
                                    ),
                                  const Divider(height: 20),

                                  // Financial Breakdown Row (Decision 20)
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Total Cost', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                          Text('₹${cost.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                        ],
                                      ),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Paid', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                          Text('₹${paid.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.green)),
                                        ],
                                      ),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Outstanding', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                          Text(
                                            '₹${outstanding.toStringAsFixed(0)}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: outstanding > 0 ? Colors.red : Colors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: pStatus == 'Fully Paid'
                                              ? Colors.green.shade50
                                              : pStatus == 'Unpaid'
                                                  ? Colors.red.shade50
                                                  : Colors.blue.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          pStatus,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: pStatus == 'Fully Paid'
                                                ? Colors.green.shade800
                                                : pStatus == 'Unpaid'
                                                    ? Colors.red.shade800
                                                    : Colors.blue.shade800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),

                                  // Actions: Vouchers Dialog & Documents Dialog
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          showDialog(
                                            context: context,
                                            builder: (_) => MaintenanceDocumentDialog(
                                              maintenanceId: m['id'],
                                              maintenanceCode: m['maintenance_code'],
                                              onDocumentUploaded: _loadMaintenanceData,
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.attach_file, size: 16),
                                        label: Text('Docs (${m['documents_count'] ?? 0})'),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          textStyle: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      FilledButton.tonalIcon(
                                        onPressed: () {
                                          showDialog(
                                            context: context,
                                            builder: (_) => MaintenancePaymentDialog(
                                              maintenanceId: m['id'],
                                              maintenanceCode: m['maintenance_code'],
                                              totalCost: cost,
                                              totalPaid: paid,
                                              totalOutstanding: outstanding,
                                              onPaymentRecorded: _loadMaintenanceData,
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.payments_outlined, size: 16),
                                        label: Text('Vouchers (${m['payments_count'] ?? 0})'),
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          textStyle: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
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

  // ── TAB 3: Universal Asset Reports (Phase 8) ──────────────────────────────
  Widget _buildReportsTab() {
    final totalAssets = _registerReport?['total_assets'] ?? 0;
    final totalValuation = (_registerReport?['total_valuation'] as num?)?.toDouble() ?? 0.0;
    final totalLifetimeMaint = (_registerReport?['total_lifetime_maintenance'] as num?)?.toDouble() ?? 0.0;
    final overdueCount = _reminders.where((r) => (r['days_remaining'] as num? ?? 0) < 0).length;

    return RefreshIndicator(
      onRefresh: _loadReportData,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 4 KPI Summary Cards
            Row(
              children: [
                Expanded(
                  child: _buildReportKPICard(
                    label: 'Total Assets',
                    value: '$totalAssets',
                    subtext: '${_registerReport?['active_assets'] ?? 0} Active',
                    icon: Icons.inventory_2,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildReportKPICard(
                    label: 'Asset Valuation',
                    value: '₹${(totalValuation / 100000).toStringAsFixed(1)}L',
                    subtext: '₹${totalValuation.toStringAsFixed(0)}',
                    icon: Icons.account_balance_wallet,
                    color: Colors.teal,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildReportKPICard(
                    label: 'Lifetime Maint',
                    value: '₹${(totalLifetimeMaint / 100000).toStringAsFixed(1)}L',
                    subtext: '₹${totalLifetimeMaint.toStringAsFixed(0)}',
                    icon: Icons.build,
                    color: Colors.orange,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildReportKPICard(
                    label: 'Reminders',
                    value: '${_reminders.length}',
                    subtext: '$overdueCount Overdue',
                    icon: Icons.notification_important,
                    color: overdueCount > 0 ? Colors.red : Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Segmented Navigation & CSV Export
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    segments: [
                      const ButtonSegment(value: 0, label: Text('Register')),
                      const ButtonSegment(value: 1, label: Text('TCO')),
                      ButtonSegment(value: 2, label: Text('Reminders (${_reminders.length})')),
                    ],
                    selected: {_reportSubTab},
                    onSelectionChanged: (val) => setState(() => _reportSubTab = val.first),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Export Register to CSV',
                  icon: const Icon(Icons.download, size: 20),
                  onPressed: () async {
                    final url = await _reportService.getCsvExportUrl();
                    final uri = Uri.parse(url);
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    } else if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not launch CSV URL: $url')),
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Dynamic Sub-View Content
            if (_isReportLoading)
              const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            else if (_reportSubTab == 0)
              _buildRegisterSummaryView()
            else if (_reportSubTab == 1)
              _buildTCOLeaderboardView()
            else
              _buildRemindersView(),
          ],
        ),
      ),
    );
  }

  Widget _buildReportKPICard({
    required String label,
    required String value,
    required String subtext,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500)),
              Icon(icon, size: 20, color: color),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 2),
          Text(subtext, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
        ],
      ),
    );
  }

  // Sub-View 0: Register Summary
  Widget _buildRegisterSummaryView() {
    final items = (_registerReport?['items'] as List<dynamic>?) ?? [];
    if (items.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No assets in register.')));
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = items[idx] as Map<String, dynamic>;
        final cost = (item['purchase_cost'] as num?)?.toDouble() ?? 0.0;
        final maint = (item['total_maintenance_cost'] as num?)?.toDouble() ?? 0.0;
        final tco = (item['tco'] as num?)?.toDouble() ?? 0.0;

        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(item['asset_code'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(4)),
                      child: Text(item['category'] ?? 'General', style: TextStyle(fontSize: 10, color: Colors.blue.shade900)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(item['name'] ?? '', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                const Divider(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Cost: ₹${cost.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    Text('Maint: ₹${maint.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: Colors.orange)),
                    Text('TCO: ₹${tco.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // Sub-View 1: TCO Analysis
  Widget _buildTCOLeaderboardView() {
    if (_tcoItems.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No TCO data available.')));
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _tcoItems.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = _tcoItems[idx];
        final pc = (item['purchase_cost'] as num?)?.toDouble() ?? 0.0;
        final parts = (item['parts_cost'] as num?)?.toDouble() ?? 0.0;
        final labour = (item['labour_cost'] as num?)?.toDouble() ?? 0.0;
        final other = (item['other_cost'] as num?)?.toDouble() ?? 0.0;
        final totalMaint = (item['total_maintenance_cost'] as num?)?.toDouble() ?? 0.0;
        final tco = (item['tco'] as num?)?.toDouble() ?? 0.0;

        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: idx == 0 ? Colors.amber : Colors.blueGrey.shade100,
                      child: Text('${idx + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: idx == 0 ? Colors.black : Colors.blueGrey)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${item['asset_code']} - ${item['name']}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text('TCO: ₹${tco.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blue)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Initial Cost: ₹${pc.toStringAsFixed(0)}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                    Text('Maint Events: ${item['maintenance_records_count']}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _costChip('Parts', parts, Colors.blue),
                    _costChip('Labour', labour, Colors.purple),
                    _costChip('Other', other, Colors.teal),
                    _costChip('Total Maint', totalMaint, Colors.orange),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _costChip(String label, double amount, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '$label: ₹${amount.toStringAsFixed(0)}',
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }

  // Sub-View 2: Reminders View
  Widget _buildRemindersView() {
    if (_reminders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(Icons.check_circle_outline, size: 48, color: Colors.green.shade400),
              const SizedBox(height: 8),
              const Text('All maintenance & compliance up to date!'),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _reminders.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final rem = _reminders[idx];
        final days = (rem['days_remaining'] as num?)?.toInt() ?? 0;
        final isOverdue = days < 0;
        final dateStr = rem['due_date'] != null
            ? DateFormat('dd MMM yyyy').format(DateTime.parse(rem['due_date']))
            : '';

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isOverdue ? Colors.red.shade50 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isOverdue ? Colors.red.shade200 : Colors.grey.shade300),
          ),
          child: Row(
            children: [
              Icon(
                isOverdue ? Icons.warning_amber_rounded : Icons.alarm,
                color: isOverdue ? Colors.red : Colors.green,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${rem['asset_code']} - ${rem['asset_name']}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Due Date: $dateStr • ${rem['service_center'] ?? "In-house"}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isOverdue ? Colors.red : Colors.green,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isOverdue ? '${-days}d Overdue' : 'in ${days}d',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── TAB 4: Legacy Asset Modules (Phase 12 Deprecation & Cutover) ───────────
  Widget _buildLegacyTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Deprecation Notice Banner
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade300, width: 1.5),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: Colors.amber.shade900, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Legacy Modules - Phase 12 Transition Notice',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Colors.amber.shade900,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'The previous Vehicle and Factory Machine modules are preserved in read-only and backward-compatible mode (Decision 01). All new physical assets, custom dynamic fields, periodic maintenance, payment vouchers (Decision 20), LONGBLOB documents (Decision 34), and TCO reports are now actively managed in the Universal Asset tabs above.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.amber.shade900,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(
            'Archived Module Access',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Colors.grey.shade800,
            ),
          ),
          const SizedBox(height: 12),

          // Legacy Vehicle Card
          Card(
            elevation: 1,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.directions_car, color: Colors.blue.shade700, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Vehicle Management',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'Legacy',
                                style: TextStyle(fontSize: 10, color: Colors.grey.shade700, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Original vehicle records, odometer logs, and historical documents.',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const VehicleManagementScreen()),
                      );
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Legacy Factory Machine Card
          Card(
            elevation: 1,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.precision_manufacturing_outlined, color: Colors.orange.shade700, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Factory Machinery',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'Legacy',
                                style: TextStyle(fontSize: 10, color: Colors.grey.shade700, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Original factory machinery records, running hours, and repair particulars.',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const FactoryManagementScreen()),
                      );
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Data Migration Status Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.teal.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.sync_alt, color: Colors.teal.shade800, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Migration Reconciliation Ready (Phase 10)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: Colors.teal.shade900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Automated, idempotent migration script (migrate_to_universal_assets.py) is available with dry-run verification to safely map historical records into Universal Assets with 100% integrity.',
                        style: TextStyle(fontSize: 11, color: Colors.teal.shade900),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

