import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/styled_tab_bar.dart';
import '../widgets/asset_dialogs.dart';
import '../widgets/factory_asset_maintenance_dialog.dart';
import '../widgets/form_validation_helper.dart';
import 'asset_machine_detail_screen.dart';

class FactoryManagementScreen extends StatefulWidget {
  final int initialTabIndex;
  final bool embedded;
  const FactoryManagementScreen({
    super.key,
    this.initialTabIndex = 0,
    this.embedded = false,
  });

  @override
  State<FactoryManagementScreen> createState() =>
      _FactoryManagementScreenState();
}

class _FactoryManagementScreenState extends State<FactoryManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _userRole = 'User';

  List<Map<String, dynamic>> _factoryAssets = [];
  List<Map<String, dynamic>> _factoryAssetMaintenance = [];

  // Filter states for FactoryAssets
  String _factoryAssetSearch = '';
  String _factoryAssetTypeFilter = 'All';
  String _factoryAssetStatusFilter = 'All';

  // Filter states for Asset Maintenance
  String _maintenanceFactoryAssetFilter = 'All';

  // Report states
  bool _isReportLoading = false;
  Map<String, dynamic> _reportData = {};

  Future<void> _loadReportData() async {
    setState(() => _isReportLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final data = await api.getMachineReportData();
      setState(() {
        _reportData = data;
      });
    } catch (e) {
      debugPrint("Error loading report: $e");
    } finally {
      if (mounted) setState(() => _isReportLoading = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        _loadData();
      }
    });
    SyncService.dataChangeNotifier.addListener(_onDataChanged);
    _loadData();
  }

  void _onDataChanged() {
    if (mounted) {
      _loadData();
    }
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onDataChanged);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final user = await api.getCurrentUserRole();
      _userRole = user;

      _factoryAssets = await api.getFactoryAssets();

      if (_tabController.index == 1) {
        // Load all maintenances for all factoryAssets
        List<Map<String, dynamic>> allMaintenance = [];
        for (var m in _factoryAssets) {
          final mRecords = await api.getFactoryAssetMaintenances(m['id']);
          allMaintenance.addAll(mRecords);
        }
        allMaintenance.sort(
          (a, b) => (b['maintenance_date'] ?? '').compareTo(
            a['maintenance_date'] ?? '',
          ),
        );
        _factoryAssetMaintenance = allMaintenance;
      } else if (_tabController.index == 2) {
        await _loadReportData();
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error loading data: $e')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredFactoryAssets {
    return _factoryAssets.where((m) {
      final name = (m['factory_asset_name'] ?? '').toLowerCase();
      final part = (m['particulars'] ?? '').toLowerCase();
      final mNum = (m['factoryAsset_number'] ?? '').toLowerCase();
      final type = m['factoryAsset_type'] ?? '';
      final status = m['status'] ?? '';

      final searchTxt = _factoryAssetSearch.toLowerCase();
      final matchesSearch =
          searchTxt.isEmpty ||
          name.contains(searchTxt) ||
          part.contains(searchTxt) ||
          mNum.contains(searchTxt);
      final matchesType =
          _factoryAssetTypeFilter == 'All' || type == _factoryAssetTypeFilter;
      final matchesStatus =
          _factoryAssetStatusFilter == 'All' || status == _factoryAssetStatusFilter;

      return matchesSearch && matchesType && matchesStatus;
    }).toList();
  }

  List<Map<String, dynamic>> get _filteredMaintenance {
    return _factoryAssetMaintenance.where((r) {
      final mId = r['factory_asset_id'].toString();
      final matchesFactoryAsset =
          _maintenanceFactoryAssetFilter == 'All' ||
          mId == _maintenanceFactoryAssetFilter;
      return matchesFactoryAsset;
    }).toList();
  }

  void _showFactoryAssetDialog([Map<String, dynamic>? data]) {
    showDialog(
      context: context,
      builder: (ctx) => AddEditFactoryAssetDialog(initialData: data),
    ).then((_) => _loadData());
  }

  void _showMaintenanceDialog([Map<String, dynamic>? data, int? factoryAssetId]) {
    showDialog(
      context: context,
      builder: (ctx) => FactoryAssetMaintenanceDialog(
        initialData: data,
        preselectedFactoryAssetId: factoryAssetId,
      ),
    ).then((_) => _loadData());
  }

  Widget _buildFactoryAssetListTab() {
    final api = Provider.of<ApiService>(context, listen: false);
    final types = [
      'All',
      ...api.getConfigList('FactoryAsset Type', [
        'FactoryAssetry',
        'Electronics',
        'Others',
      ]),
    ];
    final statuses = [
      'All',
      ...api.getConfigList('Status Option', [
        'Active',
        'In Maintenance',
        'Inactive',
      ]),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 16,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 250,
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search Asset',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (val) => setState(() => _factoryAssetSearch = val),
                ),
              ),
              SizedBox(
                width: 160,
                child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Asset Type'),
                  value: _factoryAssetTypeFilter,
                  isExpanded: true,
                  items: types
                      .map((t) => DropdownMenuItem(value: t, child: Text(
                        t, 
                        overflow: TextOverflow.ellipsis,
                      )))
                      .toList(),
                  onChanged: (val) => setState(() => _factoryAssetTypeFilter = val!),
                ),
              ),
              SizedBox(
                width: 160,
                child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Status'),
                  value: _factoryAssetStatusFilter,
                  isExpanded: true,
                  items: statuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(
                        s,
                        overflow: TextOverflow.ellipsis,
                      )))
                      .toList(),
                  onChanged: (val) =>
                      setState(() => _factoryAssetStatusFilter = val!),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => _showFactoryAssetDialog(),
                icon: const Icon(Icons.add),
                label: const Text('Add Asset'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _filteredFactoryAssets.isEmpty
              ? const Center(child: Text('No factory assets found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _filteredFactoryAssets.length,
                  itemBuilder: (ctx, idx) {
                    final m = _filteredFactoryAssets[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(16),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AssetMachineDetailScreen(
                                machineId: m['id'],
                              ),
                            ),
                          );
                          _loadData();
                        },
                        title: Text(
                          '${m['factory_asset_name']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              'Type: ${m['factoryAsset_type'] ?? "N/A"} | No: ${m['factoryAsset_number'] ?? "N/A"}',
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Text('Status: ${m['status']}'),
                                const Text(' • '),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.teal.shade50,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: Colors.teal.shade200,
                                    ),
                                  ),
                                  child: Text(
                                    'Hours: ${(m['current_hours'] as num?)?.toStringAsFixed(1) ?? "0.0"} hrs',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.teal.shade800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.speed,
                                color: Colors.teal,
                              ),
                              tooltip: 'Log Running Hours',
                              onPressed: () => _showLogHoursDialog(m),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.build,
                                color: Colors.orange,
                              ),
                              tooltip: 'Add Maintenance',
                              onPressed: () =>
                                  _showMaintenanceDialog(null, m['id']),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              tooltip: 'Edit Asset',
                              onPressed: () => _showFactoryAssetDialog(m),
                            ),
                            if (_userRole == 'Admin')
                              IconButton(
                                icon: const Icon(
                                  Icons.delete,
                                  color: Colors.red,
                                ),
                                tooltip: 'Delete Asset',
                                onPressed: () async {
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: const Text('Confirm Delete'),
                                      content: const SingleChildScrollView(
                                        child: Text(
                                          'Are you sure you want to delete this asset?',
                                        ),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text('Delete'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    await Provider.of<ApiService>(
                                      context,
                                      listen: false,
                                    ).deleteFactoryAsset(m['id']);
                                    _loadData();
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showLogHoursDialog(Map<String, dynamic> m) {
    final current = (m['current_hours'] as num?)?.toDouble() ?? 0.0;
    final coordinator = FormValidationCoordinator();
    final ctrl = TextEditingController(text: current > 0 ? current.toStringAsFixed(1) : '');
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Log Running Hours - ${m['factory_asset_name']}'),
          content: SingleChildScrollView(
            child: Form(
              key: coordinator.formKey,
              autovalidateMode: coordinator.autovalidateMode,
              onChanged: coordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Current Meter Reading: ${current.toStringAsFixed(1)} hrs',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  const AppRequiredLegend(),
                  const SizedBox(height: 8),
                  ValidationSummaryBanner(coordinator: coordinator),
                  TextFormField(
                    controller: ctrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: appInputDecoration(
                      label: 'New Running Hours',
                      required: true,
                      hintText: 'Enter running hours',
                      suffixText: 'hrs',
                    ),
                    validator: (v) {
                      final numErr = AppValidators.numberField(
                        v,
                        'New Running Hours',
                        allowZero: true,
                      );
                      if (numErr != null) return numErr;
                      final newHours = double.parse(v!.trim());
                      if (newHours < current) {
                        return 'Cannot be less than ${current.toStringAsFixed(1)} hrs';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDlg(() {});
                  return;
                }
                final newHours = double.parse(ctrl.text.trim());
                if (ctx.mounted) Navigator.pop(ctx);
                final api = Provider.of<ApiService>(context, listen: false);
                await api.updateFactoryAsset(
                  m['id'],
                  {'current_hours': newHours},
                );
                _loadData();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Running hours updated to ${newHours.toStringAsFixed(1)} hrs successfully!',
                      ),
                      backgroundColor: Colors.green,
                    ),
                  );
                }
              },
              child: const Text('Save Hours'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      coordinator.dispose();
      ctrl.dispose();
    });
  }

  Widget _buildMaintenanceTab() {
    final factoryAssetOptions = [
      {'id': 'All', 'name': 'All Assets'},
      ..._factoryAssets.map(
        (m) => {
          'id': m['id'].toString(),
          'name': '${m['factory_asset_name']}',
        },
      ),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (ctx, box) {
              final dd = DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Filter by Asset',
                ),
                value: _maintenanceFactoryAssetFilter,
                items: factoryAssetOptions
                    .map(
                      (o) => DropdownMenuItem(
                        value: o['id'].toString(),
                        child: Text(o['name'].toString(), overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (val) =>
                    setState(() => _maintenanceFactoryAssetFilter = val!),
              );
              final btn = ElevatedButton.icon(
                onPressed: () => _showMaintenanceDialog(),
                icon: const Icon(Icons.add),
                label: const Text('Add Maintenance'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                ),
              );
              if (box.maxWidth < 430) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [dd, const SizedBox(height: 10), btn],
                );
              }
              return Row(
                children: [
                  Expanded(child: dd),
                  const SizedBox(width: 16),
                  btn,
                ],
              );
            },
          ),
        ),
        Expanded(
          child: _filteredMaintenance.isEmpty
              ? const Center(child: Text('No maintenance records found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _filteredMaintenance.length,
                  itemBuilder: (ctx, idx) {
                    final r = _filteredMaintenance[idx];
                    final factoryAsset = _factoryAssets.firstWhere(
                      (m) => m['id'] == r['factory_asset_id'],
                      orElse: () => <String, dynamic>{
                        'factory_asset_name': 'Unknown',
                        'particulars': '',
                      },
                    );
                    final dateStr = r['maintenance_date'] != null
                        ? r['maintenance_date'].toString().split('T')[0]
                        : '';

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      elevation: 2,
                      child: ExpansionTile(
                        title: Text(
                          '${factoryAsset['factory_asset_name']}',
                        ),
                        subtitle: Text(
                          'Date: ${FormatService.formatDate(dateStr)} | Total: ${FormatService.currencySymbol}${r['total_amount']} | Account: ${r['payment_account']}',
                        ),
                        children: [
                          if (r['particulars'] != null &&
                              (r['particulars'] as List).isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Particulars:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  ...(r['particulars'] as List)
                                      .map(
                                        (p) => Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4.0,
                                          ),
                                          child: Text(
                                            '- ${p['type']}: ${p['particular']} (${p['count']} ${p['unit']}) : ${FormatService.currencySymbol}${p['amount']}',
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  if (r['other_amount'] != null &&
                                      r['other_amount'] > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4.0),
                                      child: Text(
                                        '- Other: ${r['other_description']} : ${FormatService.currencySymbol}${r['other_amount']}',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ButtonBar(
                            children: [
                              IconButton(
                                icon: const Icon(
                                  Icons.edit,
                                  color: Colors.blue,
                                ),
                                onPressed: () => _showMaintenanceDialog(r),
                              ),
                              if (_userRole == 'Admin')
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete,
                                    color: Colors.red,
                                  ),
                                  onPressed: () async {
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text('Confirm Delete'),
                                        content: const SingleChildScrollView(
                                          child: Text(
                                            'Are you sure you want to delete this record?',
                                          ),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text('Cancel'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text('Delete'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm == true) {
                                      await Provider.of<ApiService>(
                                        context,
                                        listen: false,
                                      ).deleteFactoryAssetMaintenance(r['id']);
                                      _loadData();
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildReportKpiCard(String label, String value, Color color) {
    return Card(
      elevation: 2,
      child: Container(
        width: 150,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReportsTab() {
    if (_isReportLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final totalSpent = (_reportData['total_amount'] ?? 0.0) as num;
    final maintSpent = (_reportData['maintenance_total'] ?? 0.0) as num;
    final machineryCost = ((_reportData['machinery_cost'] ?? 0.0) as num).toDouble();
    final electronicsCost = ((_reportData['electronics_cost'] ?? 0.0) as num).toDouble();
    final othersCost = ((_reportData['others_cost'] ?? 0.0) as num).toDouble();
    final recordsCount = (_reportData['records_count'] ?? 0) as int;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Factory Asset Reports', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              ElevatedButton.icon(
                onPressed: _loadReportData,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh Report'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              _buildReportKpiCard("Total Expenditure", "${FormatService.currencySymbol}${totalSpent.toStringAsFixed(2)}", Colors.teal),
              _buildReportKpiCard("Maintenance Total", "${FormatService.currencySymbol}${maintSpent.toStringAsFixed(2)}", Colors.orange),
              _buildReportKpiCard("Machinery Parts", "${FormatService.currencySymbol}${machineryCost.toStringAsFixed(2)}", Colors.blue),
              _buildReportKpiCard("Electronics Parts", "${FormatService.currencySymbol}${electronicsCost.toStringAsFixed(2)}", Colors.red),
              _buildReportKpiCard("Other Parts", "${FormatService.currencySymbol}${othersCost.toStringAsFixed(2)}", Colors.purple),
              _buildReportKpiCard("Maintenance Records", "$recordsCount", Colors.cyan),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              AppStyledTabBar(
                controller: _tabController,
                isSecondary: true,
                accentColor: Colors.teal,
                tabs: const [
                  Tab(
                    text: 'Machines',
                    icon: Icon(Icons.precision_manufacturing),
                  ),
                  Tab(text: 'Maintenance', icon: Icon(Icons.build)),
                  Tab(text: 'Reports', icon: Icon(Icons.pie_chart)),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildFactoryAssetListTab(),
                    _buildMaintenanceTab(),
                    _buildReportsTab(),
                  ],
                ),
              ),
            ],
          );

    if (widget.embedded) {
      return content;
    }

    return CustomScaffold(
      title: 'Factory Machine Management',
      body: content,
    );
  }
}
