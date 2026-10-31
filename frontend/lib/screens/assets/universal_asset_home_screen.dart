import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/asset_maintenance_service.dart';
import '../../widgets/maintenance_form_dialog.dart';
import '../../widgets/maintenance_payment_dialog.dart';
import '../../widgets/maintenance_document_dialog.dart';
import '../config/asset_configuration_screen.dart';
import 'asset_form_screen.dart';
import 'asset_detail_screen.dart';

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

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        setState(() {});
        if (_tabController.index == 1) {
          _loadMaintenanceData();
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
            Tab(icon: Icon(Icons.list_alt), text: 'Add Assets List'),
            Tab(icon: Icon(Icons.build_circle_outlined), text: 'Assets Maintenance'),
            Tab(icon: Icon(Icons.assessment_outlined), text: 'Asset Reports'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildAssetListTab(),
          _buildMaintenanceTab(),
          _buildReportsTabPlaceholder(),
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

  // ── TAB 3: Asset Reports Placeholder (Phase 8) ─────────────────────────────
  Widget _buildReportsTabPlaceholder() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.assessment_outlined, size: 72, color: Colors.blue.shade400),
            const SizedBox(height: 16),
            const Text(
              'Universal Asset Reports',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Asset register, statutory compliance reminders (FC/Insurance), and Total Cost of Ownership (TCO) reports will be accessible here in Phase 8.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

