import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/asset_dialogs.dart';
import '../widgets/factory_asset_maintenance_dialog.dart';

class MachineManagementScreen extends StatefulWidget {
  final int initialTabIndex;
  const MachineManagementScreen({super.key, this.initialTabIndex = 0});

  @override
  State<MachineManagementScreen> createState() =>
      _MachineManagementScreenState();
}

class _MachineManagementScreenState extends State<MachineManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _userRole = 'User';

  List<Map<String, dynamic>> _machines = [];
  List<Map<String, dynamic>> _machineMaintenance = [];

  // Filter states for Factory Assets
  String _machineSearch = '';
  String _machineTypeFilter = 'All';
  String _machineStatusFilter = 'All';

  // Filter states for Asset Maintenance
  String _maintenanceMachineFilter = 'All';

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
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final user = await api.getCurrentUserRole();
      _userRole = user;

      _machines = await api.getMachines();

      if (_tabController.index == 1) {
        // Load all maintenances for all machines
        List<Map<String, dynamic>> allMaintenance = [];
        for (var m in _machines) {
          final mRecords = await api.getMachineMaintenances(m['id']);
          allMaintenance.addAll(mRecords);
        }
        allMaintenance.sort(
          (a, b) => (b['maintenance_date'] ?? '').compareTo(
            a['maintenance_date'] ?? '',
          ),
        );
        _machineMaintenance = allMaintenance;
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

  List<Map<String, dynamic>> get _filteredMachines {
    return _machines.where((m) {
      final name = (m['machine_name'] ?? '').toLowerCase();
      final part = (m['particulars'] ?? '').toLowerCase();
      final mNum = (m['machine_number'] ?? '').toLowerCase();
      final type = m['machine_type'] ?? '';
      final status = m['status'] ?? '';

      final searchTxt = _machineSearch.toLowerCase();
      final matchesSearch =
          searchTxt.isEmpty ||
          name.contains(searchTxt) ||
          part.contains(searchTxt) ||
          mNum.contains(searchTxt);
      final matchesType =
          _machineTypeFilter == 'All' || type == _machineTypeFilter;
      final matchesStatus =
          _machineStatusFilter == 'All' || status == _machineStatusFilter;

      return matchesSearch && matchesType && matchesStatus;
    }).toList();
  }

  List<Map<String, dynamic>> get _filteredMaintenance {
    return _machineMaintenance.where((r) {
      final mId = r['machine_id'].toString();
      final matchesMachine =
          _maintenanceMachineFilter == 'All' ||
          mId == _maintenanceMachineFilter;
      return matchesMachine;
    }).toList();
  }

  void _showMachineDialog([Map<String, dynamic>? data]) {
    showDialog(
      context: context,
      builder: (ctx) => AddEditMachineDialog(initialData: data),
    ).then((_) => _loadData());
  }

  void _showMaintenanceDialog([Map<String, dynamic>? data, int? machineId]) {
    showDialog(
      context: context,
      builder: (ctx) => FactoryAssetMaintenanceDialog(
        initialData: data,
        preselectedMachineId: machineId,
      ),
    ).then((_) => _loadData());
  }

  Widget _buildMachineListTab() {
    final api = Provider.of<ApiService>(context, listen: false);
    final types = [
      'All',
      ...api.getConfigList('Factory Asset Type', [
        'Machinery',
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
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search Asset / Particulars',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (val) => setState(() => _machineSearch = val),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Asset Type'),
                  value: _machineTypeFilter,
                  items: types
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (val) => setState(() => _machineTypeFilter = val!),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Status'),
                  value: _machineStatusFilter,
                  items: statuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (val) =>
                      setState(() => _machineStatusFilter = val!),
                ),
              ),
              const SizedBox(width: 16),
              ElevatedButton.icon(
                onPressed: () => _showMachineDialog(),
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
          child: _filteredMachines.isEmpty
              ? const Center(child: Text('No factory assets found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _filteredMachines.length,
                  itemBuilder: (ctx, idx) {
                    final m = _filteredMachines[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(16),
                        title: Text(
                          '${m['machine_name']} - ${m['particulars'] ?? 'No Particulars'}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              'Type: ${m['machine_type']} | No: ${m['machine_number']}',
                            ),
                            Text('Status: ${m['status']}'),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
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
                              onPressed: () => _showMachineDialog(m),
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
                                      content: const Text(
                                        'Are you sure you want to delete this asset?',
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
                                    ).deleteMachine(m['id']);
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

  Widget _buildMaintenanceTab() {
    final machineOptions = [
      {'id': 'All', 'name': 'All Assets'},
      ..._machines.map(
        (m) => {
          'id': m['id'].toString(),
          'name': '${m['machine_name']} - ${m['particulars']}',
        },
      ),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  decoration: const InputDecoration(
                    labelText: 'Filter by Asset',
                  ),
                  value: _maintenanceMachineFilter,
                  items: machineOptions
                      .map(
                        (o) => DropdownMenuItem(
                          value: o['id'].toString(),
                          child: Text(o['name'].toString()),
                        ),
                      )
                      .toList(),
                  onChanged: (val) =>
                      setState(() => _maintenanceMachineFilter = val!),
                ),
              ),
              const SizedBox(width: 16),
              ElevatedButton.icon(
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
              ),
            ],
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
                    final machine = _machines.firstWhere(
                      (m) => m['id'] == r['machine_id'],
                      orElse: () => {
                        'machine_name': 'Unknown',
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
                          '${machine['machine_name']} - ${machine['particulars']}',
                        ),
                        subtitle: Text(
                          'Date: $dateStr | Total: ₹${r['total_amount']} | Account: ${r['payment_account']}',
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
                                            '- ${p['type']}: ${p['particular']} (${p['count']} ${p['unit']}) : ₹${p['amount']}',
                                          ),
                                        ),
                                      )
                                      .toList(),
                                  if (r['other_amount'] != null &&
                                      r['other_amount'] > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4.0),
                                      child: Text(
                                        '- Other: ${r['other_description']} : ₹${r['other_amount']}',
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
                                        content: const Text(
                                          'Are you sure you want to delete this record?',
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
                                      ).deleteMachineMaintenance(r['id']);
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

  Widget _buildReportsTab() {
    return const Center(child: Text('Reports under construction.'));
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Factory Assets',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  color: Colors.white,
                  child: TabBar(
                    controller: _tabController,
                    labelColor: Colors.teal,
                    unselectedLabelColor: Colors.grey,
                    indicatorColor: Colors.teal,
                    tabs: const [
                      Tab(
                        text: 'Factory Assets',
                        icon: Icon(Icons.precision_manufacturing),
                      ),
                      Tab(text: 'Asset Maintenance', icon: Icon(Icons.build)),
                      Tab(text: 'Reports', icon: Icon(Icons.pie_chart)),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildMachineListTab(),
                      _buildMaintenanceTab(),
                      _buildReportsTab(),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
