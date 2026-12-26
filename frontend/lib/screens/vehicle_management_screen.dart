import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:open_file/open_file.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../services/pdf_invoice_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/asset_dialogs.dart';
import '../widgets/vehicle_maintenance_dialog.dart';
import '../widgets/vehicle_document_dialog.dart';
import '../services/spare_parts_catalog.dart';
import 'asset_vehicle_detail_screen.dart';

@Deprecated('Use UniversalAssetHomeScreen instead as part of Universal Asset Management architecture')
class VehicleManagementScreen extends StatefulWidget {
  final int initialTabIndex;
  final bool embedded;
  const VehicleManagementScreen({
    super.key,
    this.initialTabIndex = 0,
    this.embedded = false,
  });

  @override
  State<VehicleManagementScreen> createState() =>
      _VehicleManagementScreenState();
}

class _VehicleManagementScreenState extends State<VehicleManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String _userRole = 'User';

  List<Map<String, dynamic>> _vehicles = [];
  List<Map<String, dynamic>> _vehicleExpenses = [];
  List<Map<String, dynamic>> _vehicleMaintenance = [];
  List<Map<String, dynamic>> _vehicleDocuments = [];

  // Filter states for Vehicles List tab
  String _vehicleSearch = '';
  String _vehicleTypeFilter = 'All';
  String _vehicleStatusFilter = 'All';

  // Filter states for Expenses tab
  String _expenseSearch = '';
  String _expenseVehicleFilter = 'All';
  String _expenseTypeFilter = 'All';

  // Filter states for Maintenance tab
  String _maintenanceVehicleFilter = 'All';
  String _maintenanceStatusFilter = 'All';

  // Filter states for Documents tab
  String _documentVehicleFilter = 'All';
  String _documentTypeFilter = 'All';

  // Filter states for Reports tab
  DateTime? _reportStartDate;
  DateTime? _reportEndDate;
  String _reportVehicleFilter = 'All';
  String _reportVehicleTypeFilter = 'All';
  String _reportExpenseTypeFilter = 'All';
  String _reportSparePartCategory = 'All';
  String _reportSparePart = 'All';
  String _reportVendor = 'All';
  String _reportMaintenanceType = 'All';
  Map<String, dynamic> _reportData = {};
  bool _isReportLoading = false;

  List<String> get _reportCategories {
    final api = Provider.of<ApiService>(context, listen: false);
    final cats = api.getConfigList('Vehicle Spare Part Category', []);
    if (cats.isNotEmpty) return ['All', ...cats];
    if (_reportVehicleTypeFilter != 'All') {
      return [
        'All',
        ...SparePartsCatalog.getVehicleSparePartCategories(
          _reportVehicleTypeFilter,
        ),
      ];
    }
    return [
      'All',
      'Engine & Mechanical',
      'Clutch & Gearbox',
      'Brake System',
      'Suspension & Steering',
      'Electrical',
      'Tyres & Wheels',
      'Cooling & AC',
      'Body',
      'Others',
    ];
  }

  List<String> get _reportSparePartsList {
    final api = Provider.of<ApiService>(context, listen: false);
    final parts = api.getConfigList('Vehicle Spare Part Name', []);
    if (parts.isNotEmpty) return ['All', ...parts];
    if (_reportVehicleTypeFilter != 'All' &&
        _reportSparePartCategory != 'All') {
      return [
        'All',
        ...SparePartsCatalog.getVehicleSpareParts(
          _reportVehicleTypeFilter,
          _reportSparePartCategory,
        ),
      ];
    }
    return [
      'All',
      'Engine Oil Filter',
      'Air Filter',
      'Fuel Filter',
      'Brake Pad',
      'Brake Shoe',
      'Tyres',
      'Battery',
      'Alternator',
      'Starter Motor',
      'Others',
    ];
  }

  List<String> get _reportVendorsList {
    final s = <String>{};
    for (var e in _vehicleExpenses) {
      final v = (e['vendor'] ?? '').toString().trim();
      if (v.isNotEmpty) s.add(v);
    }
    for (var m in _vehicleMaintenance) {
      final v = (m['vendor'] ?? '').toString().trim();
      if (v.isNotEmpty) s.add(v);
    }
    final l = s.toList()..sort();
    return ['All', ...l];
  }

  List<String> _reportMaintenanceTypes = ['All'];
  List<String> _vehicleTypes = ['All'];
  List<String> _vehicleExpenseTypes = ['All'];

  Map<String, String> get _vehicleOptionsMap {
    final map = <String, String>{'All': 'All Vehicles'};
    for (var v in _vehicles) {
      final idStr =
          (v['asset_id'] ?? v['asset_id_alias'] ?? v['id'] ?? v['vehicle_id'])
              ?.toString();
      if (idStr != null && idStr.isNotEmpty) {
        final name = v['vehicle_name']?.toString().trim() ?? '';
        final number = (v['vehicle_number']?.toString() ?? '').toUpperCase();
        map[idStr] = name.isNotEmpty ? "$number ($name)" : number;
      }
    }
    return map;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
    final now = DateTime.now();
    _reportStartDate = DateTime(now.year, now.month, 1);
    _reportEndDate = DateTime(now.year, now.month + 1, 0);
    SyncService.dataChangeNotifier.addListener(_onDataChanged);
    _loadAllData();
  }

  void _onDataChanged() {
    if (mounted) {
      _loadAllData();
    }
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onDataChanged);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);

    await api.loadAppConfigurationsCache();

    _vehicleTypes = [
      'All',
      ...api.getConfigList('Vehicle Type', [
        'Lorry',
        'Tractor',
        'Van',
        'Auto',
        'Pickup',
        'Mini Truck',
        'Other',
      ]),
    ];
    _vehicleExpenseTypes = [
      'All',
      ...api.getConfigList('Vehicle Expense Type', [
        'Fuel',
        'Service',
        'Repair',
        'Spare Parts',
        'Other Expense',
      ]),
    ];
    _reportMaintenanceTypes = [
      'All',
      ...api.getConfigList('Vehicle Maintenance Type', [
        'Preventive Maintenance',
        'Breakdown Repair',
        'Scheduled Service',
      ]),
    ];

    try {
      final role = await api.getCurrentUserRole();
      List<Map<String, dynamic>> vehicles = [];
      try {
        vehicles = await api.getVehicles();
      } catch (e) {
        debugPrint('Error getting vehicles: $e');
      }

      List<Map<String, dynamic>> maintenance = [];
      try {
        maintenance = await api.getVehicleMaintenances();
      } catch (e) {
        debugPrint('Error getting vehicle maintenance: $e');
      }

      if (mounted) {
        setState(() {
          _userRole = role;
          _vehicles = vehicles;

          _vehicleMaintenance = maintenance;

          _isLoading = false;
        });
        _loadReportData();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading vehicle data: $e')),
        );
      }
    }
  }

  Future<void> _loadReportData() async {
    setState(() => _isReportLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);

    final startStr = _reportStartDate != null
        ? "${_reportStartDate!.year}-${_reportStartDate!.month.toString().padLeft(2, '0')}-${_reportStartDate!.day.toString().padLeft(2, '0')}"
        : null;
    final endStr = _reportEndDate != null
        ? "${_reportEndDate!.year}-${_reportEndDate!.month.toString().padLeft(2, '0')}-${_reportEndDate!.day.toString().padLeft(2, '0')}"
        : null;

    int? vAssetId;
    if (_reportVehicleFilter != 'All') {
      vAssetId = int.tryParse(_reportVehicleFilter);
    }

    try {
      final rep = await api.getVehicleReportData(
        fromDate: startStr,
        toDate: endStr,
        vehicleAssetId: vAssetId,
        vehicleType: _reportVehicleTypeFilter != 'All'
            ? _reportVehicleTypeFilter
            : null,
        expenseType: _reportExpenseTypeFilter != 'All'
            ? _reportExpenseTypeFilter
            : null,
        vendor: _reportVendor != 'All' ? _reportVendor : null,
        sparePartCategory: _reportSparePartCategory != 'All'
            ? _reportSparePartCategory
            : null,
        sparePart: _reportSparePart != 'All' ? _reportSparePart : null,
        maintenanceType: _reportMaintenanceType != 'All'
            ? _reportMaintenanceType
            : null,
      );
      if (mounted) {
        setState(() {
          _reportData = rep;
          _isReportLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isReportLoading = false);
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
      case 'completed':
        return Colors.green;
      case 'in maintenance':
      case 'due soon':
        return Colors.orange;
      case 'overdue':
      case 'inactive':
        return Colors.red;
      case 'scheduled':
        return Colors.blue;
      default:
        return Colors.teal;
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Material(
                color: Theme.of(context).cardColor,
                elevation: 2,
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: Theme.of(context).colorScheme.primary,
                  unselectedLabelColor: Colors.grey,
                  indicatorColor: Theme.of(context).colorScheme.primary,
                  indicatorWeight: 3,
                  tabs: const [
                    Tab(
                      icon: Icon(Icons.directions_car),
                      text: "Vehicle List",
                    ),
                    Tab(icon: Icon(Icons.build), text: "Vehicle Maintenance"),
                    Tab(icon: Icon(Icons.analytics), text: "Vehicle Reports"),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildVehicleListTab(),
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
      title: "Vehicle Management",
      body: content,
    );
  }

  // ===========================================================================
  // TAB 1: VEHICLE LIST
  // ===========================================================================
  Widget _buildVehicleListTab() {
    final filtered = _vehicles.where((v) {
      final matchesSearch =
          _vehicleSearch.isEmpty ||
          (v['vehicle_number']?.toString().toLowerCase().contains(
                _vehicleSearch.toLowerCase(),
              ) ??
              false) ||
          (v['vehicle_name']?.toString().toLowerCase().contains(
                _vehicleSearch.toLowerCase(),
              ) ??
              false) ||
          (v['company']?.toString().toLowerCase().contains(
                _vehicleSearch.toLowerCase(),
              ) ??
              false) ||
          (v['model']?.toString().toLowerCase().contains(
                _vehicleSearch.toLowerCase(),
              ) ??
              false);
      final matchesType =
          _vehicleTypeFilter == 'All' ||
          (v['vehicle_type']?.toString().toLowerCase() ==
              _vehicleTypeFilter.toLowerCase());
      final matchesStatus =
          _vehicleStatusFilter == 'All' ||
          (v['status']?.toString().toLowerCase() ==
              _vehicleStatusFilter.toLowerCase());
      return matchesSearch && matchesType && matchesStatus;
    }).toList();

    return Column(
      children: [
        // Controls Header
        Padding(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 700;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: isNarrow ? constraints.maxWidth : 300,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText:
                            "Search by Vehicle Number, Name, Make, Model...",
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (val) => setState(() => _vehicleSearch = val),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _vehicleTypes.contains(_vehicleTypeFilter)
                        ? _vehicleTypeFilter
                        : 'All',
                    items: _vehicleTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (val) =>
                        setState(() => _vehicleTypeFilter = val ?? 'All'),
                  ),
                  DropdownButton<String>(
                    value:
                        const [
                          'All',
                          'Active',
                          'In Maintenance',
                          'Inactive',
                        ].contains(_vehicleStatusFilter)
                        ? _vehicleStatusFilter
                        : 'All',
                    items: const [
                      DropdownMenuItem(value: 'All', child: Text("All Status")),
                      DropdownMenuItem(value: 'Active', child: Text("Active")),
                      DropdownMenuItem(
                        value: 'In Maintenance',
                        child: Text("In Maintenance"),
                      ),
                      DropdownMenuItem(
                        value: 'Inactive',
                        child: Text("Inactive"),
                      ),
                    ],
                    onChanged: (val) =>
                        setState(() => _vehicleStatusFilter = val ?? 'All'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final res = await showDialog(
                        context: context,
                        builder: (_) => const AddEditVehicleDialog(),
                      );
                      if (res == true) _loadAllData();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text("Add Vehicle"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),

        // Vehicles List
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text("No vehicles found matching filters."))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final v = filtered[index];
                    final status = v['status'] ?? 'Active';
                    final color = _getStatusColor(status);

                    final now = DateTime.now();

                    return Card(
                      elevation: 2,
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 24,
                                  backgroundColor: Colors.teal.shade50,
                                  child: const Icon(
                                    Icons.directions_car,
                                    color: Colors.teal,
                                    size: 28,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              "${(v['vehicle_number'] ?? '').toString().toUpperCase()}",
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 16,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: color.withOpacity(0.15),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              status,
                                              style: TextStyle(
                                                color: color,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (v['vehicle_name'] != null &&
                                          v['vehicle_name']
                                              .toString()
                                              .isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          "${v['vehicle_name']}",
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                            color: Colors.teal,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                      const SizedBox(height: 4),
                                      Text(
                                        "${v['company'] ?? ''} ${v['model'] ?? ''} • Type: ${v['vehicle_type'] ?? 'Lorry'} • Current KM: ${v['current_km'] ?? '0'}",
                                        style: TextStyle(
                                          color: Colors.grey.shade700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Wrap(
                                  children: [
                                    IconButton(
                                      icon: const Icon(
                                        Icons.visibility,
                                        color: Colors.teal,
                                      ),
                                      tooltip: "View Vehicle Details",
                                      onPressed: () async {
                                        final vId =
                                            (v['id'] ?? v['vehicle_id'])
                                                as int?;
                                        if (vId == null) return;
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                AssetVehicleDetailScreen(
                                                  vehicleId: vId,
                                                ),
                                          ),
                                        );
                                        _loadAllData();
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.edit,
                                        color: Colors.blue,
                                      ),
                                      tooltip: "Edit Vehicle",
                                      onPressed: () async {
                                        final res = await showDialog(
                                          context: context,
                                          builder: (_) => AddEditVehicleDialog(
                                            initialData: v,
                                          ),
                                        );
                                        if (res == true) _loadAllData();
                                      },
                                    ),
                                    if (_userRole == 'Admin')
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete,
                                          color: Colors.red,
                                        ),
                                        tooltip: "Delete Vehicle",
                                        onPressed: () =>
                                            _confirmDeleteVehicle(v),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            const Divider(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Documents & Expiries',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Colors.teal,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () async {
                                    final vId =
                                        (v['id'] ?? v['vehicle_id']) as int?;
                                    if (vId == null) return;
                                    final res = await showDialog(
                                      context: context,
                                      builder: (_) =>
                                          VehicleDocumentDialog(vehicleId: vId),
                                    );
                                    _loadAllData();
                                  },
                                  icon: const Icon(Icons.add, size: 16),
                                  label: const Text(
                                    'Add Document',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 0),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if ((v['documents'] as List?)?.isEmpty ?? true)
                              const Text(
                                'No documents added.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            if ((v['documents'] as List?)?.isNotEmpty ?? false)
                              ...((v['documents'] as List).map((doc) {
                                final expiryStr =
                                    doc['expiry_date']?.toString() ?? '';
                                final isExpiring =
                                    expiryStr.isNotEmpty &&
                                    DateTime.tryParse(expiryStr) != null &&
                                    DateTime.tryParse(
                                          expiryStr,
                                        )!.difference(now).inDays <=
                                        30;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    children: [
                                      Icon(
                                        isExpiring
                                            ? Icons.warning
                                            : Icons.file_present,
                                        size: 14,
                                        color: isExpiring
                                            ? Colors.red
                                            : Colors.grey,
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          "${doc['document_type']} - ${doc['provider'] ?? 'N/A'}",
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: isExpiring
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (expiryStr.isNotEmpty)
                                        Text(
                                          "Exp: $expiryStr",
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: isExpiring
                                                ? Colors.red
                                                : Colors.grey.shade700,
                                          ),
                                        ),
                                      const SizedBox(width: 8),
                                      if (doc['file_path'] != null) ...[
                                        InkWell(
                                          onTap: () async {
                                            final rawPath = doc['file_path']?.toString();
                                            if (rawPath != null && rawPath.isNotEmpty) {
                                              final api = Provider.of<ApiService>(context, listen: false);
                                              final resolved = await api.resolveOrDownloadDocument(rawPath);
                                              if (resolved != null && resolved.isNotEmpty) {
                                                OpenFile.open(resolved);
                                              }
                                            }
                                          },
                                          child: const Icon(
                                            Icons.visibility,
                                            size: 14,
                                            color: Colors.green,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      InkWell(
                                        onTap: () async {
                                          final vId =
                                              (v['id'] ?? v['vehicle_id'])
                                                  as int?;
                                          await showDialog(
                                            context: context,
                                            builder: (_) =>
                                                VehicleDocumentDialog(
                                                  vehicleId: vId,
                                                  initialData:
                                                      Map<String, dynamic>.from(
                                                        doc,
                                                      ),
                                                ),
                                          );
                                          _loadAllData();
                                        },
                                        child: const Icon(
                                          Icons.edit,
                                          size: 14,
                                          color: Colors.blue,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      InkWell(
                                        onTap: () async {
                                          final confirm = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: const Text(
                                                'Delete Document',
                                              ),
                                              content: const SingleChildScrollView(
                                                child: Text(
                                                  'Are you sure you want to delete this document?',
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
                                                  child: const Text(
                                                    'Delete',
                                                    style: TextStyle(
                                                      color: Colors.red,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (confirm == true &&
                                              doc['id'] != null) {
                                            final api = Provider.of<ApiService>(
                                              context,
                                              listen: false,
                                            );
                                            await api.deleteVehicleDocument(
                                              doc['id'],
                                            );
                                            _loadAllData();
                                          }
                                        },
                                        child: const Icon(
                                          Icons.delete,
                                          size: 14,
                                          color: Colors.red,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              })).toList(),

                            if (v['purchase_cost'] != null &&
                                (v['purchase_cost'] as num) > 0) ...[
                              const SizedBox(height: 8),
                              Chip(
                                avatar: Icon(
                                  FormatService.currencyIcon,
                                  size: 14,
                                ),
                                label: Text(
                                  "Purchase Price: ${FormatService.currencySymbol}${((v['purchase_cost'] as num)).toStringAsFixed(0)}",
                                ),
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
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

  Future<void> _confirmDeleteVehicle(Map<String, dynamic> v) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Vehicle"),
        content: SingleChildScrollView(
          child: Text(
            "Are you sure you want to delete vehicle ${(v['vehicle_number'] ?? '').toString().toUpperCase()}?\nAll associated expenses, maintenance, and documents will be deleted.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final api = Provider.of<ApiService>(context, listen: false);
      final vId = (v['id'] ?? v['vehicle_id']) as int?;
      if (vId != null) {
        await api.deleteVehicle(vId);
      }
      _loadAllData();
    }
  }

  // ===========================================================================
  // ===========================================================================
  // TAB 2: VEHICLE MAINTENANCE
  // ===========================================================================
  Widget _buildMaintenanceTab() {
    final filtered = _vehicleMaintenance.where((m) {
      final matchesSearch =
          _expenseSearch.isEmpty ||
          (m['vehicle_number']?.toString().toLowerCase().contains(
                _expenseSearch.toLowerCase(),
              ) ??
              false) ||
          (m['vehicle_name']?.toString().toLowerCase().contains(
                _expenseSearch.toLowerCase(),
              ) ??
              false);
      final matchesVehicle =
          _expenseVehicleFilter == 'All' ||
          (m['vehicle_id']?.toString() == _expenseVehicleFilter);
      return matchesSearch && matchesVehicle;
    }).toList();

    double totalAmt = 0.0;
    for (final m in filtered) {
      totalAmt += ((m['total_amount'] ?? 0.0) as num).toDouble();
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: "Search vehicle...",
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (val) => setState(() => _expenseSearch = val),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _vehicleOptionsMap.containsKey(_expenseVehicleFilter)
                        ? _expenseVehicleFilter
                        : 'All',
                    items: _vehicleOptionsMap.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ),
                        )
                        .toList(),
                    onChanged: (val) =>
                        setState(() => _expenseVehicleFilter = val ?? 'All'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final res = await showDialog(
                        context: context,
                        builder: (_) => const VehicleMaintenanceDialog(),
                      );
                      if (res == true) _loadAllData();
                    },
                    icon: const Icon(Icons.add),
                    label: const Text("Add Maintenance"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Column(
                      children: [
                        const Text(
                          "Total Maintenance",
                          style: TextStyle(
                            color: Colors.grey,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          "${FormatService.currencySymbol}${totalAmt.toStringAsFixed(2)}",
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text("No maintenance records found."))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final m = filtered[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: Colors.teal,
                          child: Icon(Icons.build, color: Colors.white),
                        ),
                        title: Text(
                          "${(m['vehicle_number'] ?? '').toString().toUpperCase()} - ${m['maintenance_date']}",
                        ),
                        subtitle: Text(
                          "Total: ${FormatService.currencySymbol}${m['total_amount']} | Paid: ${FormatService.currencySymbol}${m['paid_amount']} | Unpaid: ${FormatService.currencySymbol}${m['unpaid_amount']}\nAccount: ${m['payment_account'] ?? '-'} (${m['payment_account_type'] ?? '-'})",
                        ),
                        isThreeLine: true,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () async {
                                final res = await showDialog(
                                  context: context,
                                  builder: (_) =>
                                      VehicleMaintenanceDialog(initialData: m),
                                );
                                if (res == true) _loadAllData();
                              },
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
                                      title: const Text("Delete"),
                                      content: const SingleChildScrollView(
                                        child: Text("Are you sure?"),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text("Cancel"),
                                        ),
                                        ElevatedButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text("Delete"),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true) {
                                    final api = Provider.of<ApiService>(
                                      context,
                                      listen: false,
                                    );
                                    await api.deleteVehicleMaintenance(m['id']);
                                    _loadAllData();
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

  Widget _buildReportsTab() {
    final totalSpent = (_reportData['total_amount'] ?? 0.0) as num;
    final maintSpent = (_reportData['maintenance_total'] ?? 0.0) as num;
    final fuelSpent = (_reportData['fuel_total'] ?? 0.0) as num;
    final sparePartsCost = ((_reportData['spare_parts_cost'] ?? 0.0) as num)
        .toDouble();
    final labourCost = ((_reportData['labour_cost'] ?? 0.0) as num).toDouble();
    final totalMaintCost =
        ((_reportData['total_maintenance_cost'] ??
                    (maintSpent + sparePartsCost))
                as num)
            .toDouble();
    final quantityUsed = ((_reportData['quantity_used'] ?? 0.0) as num)
        .toDouble();
    final repairsCount = (_reportData['repairs_count'] ?? 0) as int;
    final replacementsCount = (_reportData['replacements_count'] ?? 0) as int;
    final byType = (_reportData['by_type'] as Map<String, dynamic>?) ?? {};
    final byVehicle =
        (_reportData['by_vehicle'] as Map<String, dynamic>?) ?? {};
    final expenses = (_reportData['expenses'] as List<dynamic>?) ?? [];
    final partsHistory = (_reportData['parts_history'] as List<dynamic>?) ?? [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Filter Card
          Card(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _reportStartDate ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _reportStartDate = picked);
                        _loadReportData();
                      }
                    },
                    icon: const Icon(Icons.date_range, size: 18),
                    label: Text(
                      "From: ${_reportStartDate != null ? FormatService.formatDate(_reportStartDate) : 'Start'}",
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _reportEndDate ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _reportEndDate = picked);
                        _loadReportData();
                      }
                    },
                    icon: const Icon(Icons.date_range, size: 18),
                    label: Text(
                      "To: ${_reportEndDate != null ? FormatService.formatDate(_reportEndDate) : 'End'}",
                    ),
                  ),
                  DropdownButton<String>(
                    value: _vehicleOptionsMap.containsKey(_reportVehicleFilter)
                        ? _reportVehicleFilter
                        : 'All',
                    items: _vehicleOptionsMap.entries
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() => _reportVehicleFilter = val ?? 'All');
                      _loadReportData();
                    },
                  ),
                  DropdownButton<String>(
                    value: _reportVehicleTypeFilter,
                    items: [
                      const DropdownMenuItem(
                        value: 'All',
                        child: Text("All Vehicle Types"),
                      ),
                      ...SparePartsCatalog.vehicleTypes.map(
                        (t) => DropdownMenuItem(value: t, child: Text(t)),
                      ),
                    ],
                    onChanged: (val) {
                      setState(() {
                        _reportVehicleTypeFilter = val ?? 'All';
                        _reportSparePartCategory = 'All';
                        _reportSparePart = 'All';
                      });
                      _loadReportData();
                    },
                  ),
                  DropdownButton<String>(
                    value: _reportCategories.contains(_reportSparePartCategory)
                        ? _reportSparePartCategory
                        : 'All',
                    items: _reportCategories
                        .map(
                          (c) => DropdownMenuItem(
                            value: c,
                            child: Text(c == 'All' ? 'All Part Categories' : c),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() {
                        _reportSparePartCategory = val ?? 'All';
                        _reportSparePart = 'All';
                      });
                      _loadReportData();
                    },
                  ),
                  DropdownButton<String>(
                    value: _reportSparePartsList.contains(_reportSparePart)
                        ? _reportSparePart
                        : 'All',
                    items: _reportSparePartsList
                        .map(
                          (p) => DropdownMenuItem(
                            value: p,
                            child: Text(p == 'All' ? 'All Spare Parts' : p),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() => _reportSparePart = val ?? 'All');
                      _loadReportData();
                    },
                  ),
                  DropdownButton<String>(
                    value: _reportExpenseTypeFilter,
                    items: _vehicleExpenseTypes
                        .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                        .toList(),
                    onChanged: (val) {
                      setState(() => _reportExpenseTypeFilter = val ?? 'All');
                      _loadReportData();
                    },
                  ),
                  DropdownButton<String>(
                    value:
                        _reportMaintenanceTypes.contains(_reportMaintenanceType)
                        ? _reportMaintenanceType
                        : 'All',
                    items: _reportMaintenanceTypes
                        .map(
                          (m) => DropdownMenuItem(
                            value: m,
                            child: Text(
                              m == 'All' ? 'All Maintenance Types' : m,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      setState(() => _reportMaintenanceType = val ?? 'All');
                      _loadReportData();
                    },
                  ),
                  if (_reportVendorsList.length > 1)
                    DropdownButton<String>(
                      value: _reportVendorsList.contains(_reportVendor)
                          ? _reportVendor
                          : 'All',
                      items: _reportVendorsList
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(v == 'All' ? 'All Vendors' : v),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        setState(() => _reportVendor = val ?? 'All');
                        _loadReportData();
                      },
                    ),
                  ElevatedButton.icon(
                    onPressed: _loadReportData,
                    icon: const Icon(Icons.refresh),
                    label: const Text("Generate"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (_isReportLoading)
            const Center(child: CircularProgressIndicator())
          else ...[
            // KPI Summary Row
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 700;
                return GridView.count(
                  crossAxisCount: isNarrow ? 2 : 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  childAspectRatio: 2.1,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  children: [
                    _buildReportKpiCard(
                      "Total Expenditure",
                      "${FormatService.currencySymbol}${totalSpent.toStringAsFixed(2)}",
                      Colors.teal,
                    ),
                    _buildReportKpiCard(
                      "Maintenance Cost",
                      "${FormatService.currencySymbol}${totalMaintCost.toStringAsFixed(2)}",
                      Colors.orange.shade800,
                    ),
                    _buildReportKpiCard(
                      "Spare Parts Cost",
                      "${FormatService.currencySymbol}${sparePartsCost.toStringAsFixed(2)}",
                      Colors.purple.shade700,
                    ),
                    _buildReportKpiCard(
                      "Labour Cost",
                      "${FormatService.currencySymbol}${labourCost.toStringAsFixed(2)}",
                      Colors.blueGrey.shade800,
                    ),
                    _buildReportKpiCard(
                      "Quantity Used",
                      quantityUsed.toStringAsFixed(
                        quantityUsed.truncateToDouble() == quantityUsed ? 0 : 1,
                      ),
                      Colors.blue.shade700,
                    ),
                    _buildReportKpiCard(
                      "Number of Repairs",
                      "$repairsCount",
                      Colors.red.shade700,
                    ),
                    _buildReportKpiCard(
                      "Part Replacements",
                      "$replacementsCount",
                      Colors.teal.shade800,
                    ),
                    _buildReportKpiCard(
                      "Fuel Expenses",
                      "${FormatService.currencySymbol}${fuelSpent.toStringAsFixed(2)}",
                      Colors.indigo,
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),

            // Breakdowns Row
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Card(
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Expense by Category",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (byType.isEmpty)
                            const Text("No expenses recorded in this period.")
                          else
                            ...byType.entries.map((entry) {
                              final amount = (entry.value as num).toDouble();
                              final pct = totalSpent > 0
                                  ? (amount / totalSpent)
                                  : 0.0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          entry.key,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          "${FormatService.currencySymbol}${amount.toStringAsFixed(2)} (${(pct * 100).toStringAsFixed(1)}%)",
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    LinearProgressIndicator(
                                      value: pct,
                                      backgroundColor: Colors.grey.shade200,
                                      color: Colors.teal,
                                      minHeight: 6,
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Card(
                    elevation: 2,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "Expenditure by Vehicle",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (byVehicle.isEmpty)
                            const Text("No vehicle expense records.")
                          else
                            ...byVehicle.entries.map((entry) {
                              final amount = (entry.value as num).toDouble();
                              final pct = totalSpent > 0
                                  ? (amount / totalSpent)
                                  : 0.0;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          entry.key,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          "${FormatService.currencySymbol}${amount.toStringAsFixed(2)} (${(pct * 100).toStringAsFixed(1)}%)",
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    LinearProgressIndicator(
                                      value: pct,
                                      backgroundColor: Colors.grey.shade200,
                                      color: Colors.indigo,
                                      minHeight: 6,
                                    ),
                                  ],
                                ),
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Spare Parts Replacements Table
            if (partsHistory.isNotEmpty) ...[
              Card(
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Spare Part Replacements (${partsHistory.length})",
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Colors.teal,
                            ),
                          ),
                          Text(
                            "Total Parts Cost: ${FormatService.currencySymbol}${sparePartsCost.toStringAsFixed(2)}",
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: Colors.purple,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text("Date")),
                            DataColumn(label: Text("Vehicle")),
                            DataColumn(label: Text("Category")),
                            DataColumn(label: Text("Spare Part")),
                            DataColumn(label: Text("Qty")),
                            DataColumn(label: Text("Unit Price")),
                            DataColumn(label: Text("Parts Cost")),
                            DataColumn(label: Text("Total Cost")),
                            DataColumn(label: Text("Vendor")),
                            DataColumn(label: Text("Ref")),
                          ],
                          rows: partsHistory.map((p) {
                            final pName =
                                (p['spare_part'] == 'Others' &&
                                    (p['custom_part_name'] ?? '')
                                        .toString()
                                        .isNotEmpty)
                                ? '${p['custom_part_name']} (Others)'
                                : (p['spare_part'] ??
                                      p['custom_part_name'] ??
                                      '-');
                            final qty =
                                (p['quantity'] as num?)?.toDouble() ?? 1.0;
                            final uPrice =
                                (p['unit_price'] as num?)?.toDouble() ?? 0.0;
                            final pCost =
                                (p['parts_cost'] as num?)?.toDouble() ?? 0.0;
                            final tCost =
                                (p['total_cost'] as num?)?.toDouble() ?? pCost;
                            return DataRow(
                              cells: [
                                DataCell(Text((p['date'] ?? '').toString())),
                                DataCell(
                                  Text(
                                    (p['asset_identifier'] ??
                                            p['asset_name'] ??
                                            'Vehicle')
                                        .toString(),
                                  ),
                                ),
                                DataCell(
                                  Text((p['category'] ?? '-').toString()),
                                ),
                                DataCell(
                                  Text(
                                    pName.toString(),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    qty.toStringAsFixed(
                                      qty.truncateToDouble() == qty ? 0 : 2,
                                    ),
                                  ),
                                ),
                                DataCell(Text("${FormatService.currencySymbol}${uPrice.toStringAsFixed(2)}")),
                                DataCell(
                                  Text(
                                    "${FormatService.currencySymbol}${pCost.toStringAsFixed(2)}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    "${FormatService.currencySymbol}${tCost.toStringAsFixed(2)}",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.teal.shade900,
                                    ),
                                  ),
                                ),
                                DataCell(Text((p['vendor'] ?? '-').toString())),
                                DataCell(
                                  Text(
                                    "${p['source_type'] ?? 'Maint'} #${p['reference_id'] ?? ''}",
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
              ),
              const SizedBox(height: 20),
            ],

            // Expense Records Table
            Card(
              elevation: 2,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Expense Records (${expenses.length})",
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (expenses.isEmpty)
                      const Text("No records for selected period.")
                    else
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text("Date")),
                            DataColumn(label: Text("Vehicle")),
                            DataColumn(label: Text("Type")),
                            DataColumn(label: Text("Description")),
                            DataColumn(label: Text("Vendor")),
                            DataColumn(label: Text("Amount")),
                          ],
                          rows: expenses.map((e) {
                            return DataRow(
                              cells: [
                                DataCell(Text(e['expense_date'] ?? '')),
                                DataCell(
                                  Text(e['asset_identifier'] ?? 'Vehicle'),
                                ),
                                DataCell(Text(e['expense_type'] ?? '')),
                                DataCell(Text(e['description'] ?? '')),
                                DataCell(Text(e['vendor'] ?? '-')),
                                DataCell(
                                  Text(
                                    "${FormatService.currencySymbol}${((e['amount'] ?? 0.0) as num).toStringAsFixed(2)}",
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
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
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportKpiCard(String label, String value, Color color) {
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey.shade700,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
