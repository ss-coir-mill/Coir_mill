import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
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
  final NumberFormat _currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  bool _isLoading = true;
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _assetTypes = [];

  // Filter States
  int? _selectedTypeId;
  String _selectedStatus = 'All';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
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
          _buildMaintenanceTabPlaceholder(),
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

  // ── TAB 2: Assets Maintenance Placeholder (Phase 6) ────────────────────────
  Widget _buildMaintenanceTabPlaceholder() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.build_circle_outlined, size: 72, color: Colors.orange.shade400),
            const SizedBox(height: 16),
            const Text(
              'Assets Maintenance Hub',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Scheduled servicing, breakdown logs, itemized particulars, and multi-payment voucher tracking (Decision 20) will be fully accessible here in Phase 6.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
            ),
          ],
        ),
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
