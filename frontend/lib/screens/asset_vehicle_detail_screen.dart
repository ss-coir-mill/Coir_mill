import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:path/path.dart' as p;
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/pdf_invoice_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/asset_dialogs.dart';
import '../widgets/vehicle_maintenance_dialog.dart';
import '../widgets/vehicle_document_dialog.dart';

@Deprecated('Use AssetDetailScreen instead as part of Universal Asset Management architecture')
class AssetVehicleDetailScreen extends StatefulWidget {
  final int vehicleId;

  const AssetVehicleDetailScreen({super.key, required this.vehicleId});

  @override
  State<AssetVehicleDetailScreen> createState() =>
      _AssetVehicleDetailScreenState();
}

class _AssetVehicleDetailScreenState extends State<AssetVehicleDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  Map<String, dynamic>? _vehicle;
  bool _isLoading = true;
  String _userRole = 'Admin';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadVehicle();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadVehicle() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final role = await api.getCurrentUserRole();
    final data = await api.getVehicleById(widget.vehicleId);
    if (mounted) {
      setState(() {
        _userRole = role;
        _vehicle = data;
        _isLoading = false;
      });
    }
  }

  String _formatDate(dynamic dStr) {
    if (dStr == null || dStr.toString().trim().isEmpty) return '-';
    try {
      final dt = DateTime.parse(dStr.toString());
      return FormatService.formatDate(dt);
    } catch (_) {
      return dStr.toString();
    }
  }

  String _fmt(dynamic v) {
    if (v == null) return '0';
    if (v is num) return v.toStringAsFixed(2);
    final d = double.tryParse(v.toString()) ?? 0.0;
    return d.toStringAsFixed(2);
  }

  Widget _buildExpiryBadge(String title, dynamic dateStr) {
    if (dateStr == null || dateStr.toString().trim().isEmpty) {
      return _infoItem(title, 'Not Set', color: Colors.grey);
    }
    DateTime? dt;
    try {
      dt = DateTime.parse(dateStr.toString());
    } catch (_) {}

    Color color = Colors.green.shade700;
    String status = '';
    if (dt != null) {
      final days = dt.difference(DateTime.now()).inDays;
      if (days < 0) {
        color = Colors.red.shade700;
        status = ' (Expired)';
      } else if (days <= 30) {
        color = Colors.orange.shade800;
        status = ' ($days days left)';
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 3),
        Text(
          '${_formatDate(dateStr)}$status',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _infoItem(String label, String value, {Color? color}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: color ?? Colors.black87,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return CustomScaffold(
        title: 'Vehicle Details',
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_vehicle == null) {
      return CustomScaffold(
        title: 'Vehicle Details',
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 12),
              const Text('Vehicle not found or has been deleted.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Back'),
              ),
            ],
          ),
        ),
      );
    }

    final vNum = (_vehicle!['vehicle_number'] ?? 'Vehicle').toString().toUpperCase();
    final vName = _vehicle!['vehicle_name']?.toString().trim() ?? '';
    final displayName = vName.isNotEmpty ? '$vNum ($vName)' : vNum;
    final model = '${_vehicle!['company'] ?? ''} ${_vehicle!['model'] ?? ''}'
        .trim();
    final vType = _vehicle!['vehicle_type'] ?? 'Vehicle';
    final status = _vehicle!['status'] ?? 'Active';
    final currentKm = _vehicle!['current_km'] ?? 0;
    final driver = _vehicle!['driver'] ?? '-';
    final totalExpenses =
        (_vehicle!['total_expenses'] as num?)?.toDouble() ?? 0.0;
    final int assetId = _vehicle!['asset_id'];

    final expenses = (_vehicle!['expenses'] as List?) ?? [];
    final maintenance = (_vehicle!['maintenance'] as List?) ?? [];
    final documents = (_vehicle!['documents'] as List?) ?? [];

    return CustomScaffold(
      title: 'Vehicle: $displayName',
      actions: [
        if (_userRole == 'Admin') ...[
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Edit Vehicle',
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => AddEditVehicleDialog(
                  initialData: _vehicle,
                  onSaved: _loadVehicle,
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            tooltip: 'Delete Vehicle',
            onPressed: () => _confirmDeleteVehicle(),
          ),
        ],
      ],
      body: Column(
        children: [
          // Header Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Icon(
                    Icons.local_shipping_rounded,
                    size: 36,
                    color: Colors.teal.shade800,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              displayName,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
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
                              color: status == 'Active'
                                  ? Colors.green.shade50
                                  : Colors.red.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: status == 'Active'
                                    ? Colors.green.shade300
                                    : Colors.red.shade200,
                              ),
                            ),
                            child: Text(
                              status,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: status == 'Active'
                                    ? Colors.green.shade800
                                    : Colors.red.shade800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$model • $vType',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Total Expense',
                      style: TextStyle(fontSize: 10, color: Colors.grey),
                    ),
                    Text(
                      '${FormatService.currencySymbol}${_fmt(totalExpenses)}',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.teal.shade900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Tab Bar
          Container(
            color: Colors.teal.shade700,
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.teal.shade200,
              tabs: const [
                Tab(icon: Icon(Icons.info_outline, size: 18), text: 'Overview'),
                Tab(
                  icon: Icon(Icons.build_rounded, size: 18),
                  text: 'Maintenance',
                ),
                Tab(
                  icon: Icon(Icons.folder_shared, size: 18),
                  text: 'Documents',
                ),
              ],
            ),
          ),

          // Tab Bar View
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(),
                _buildMaintenanceTab(assetId, maintenance),
                _buildDocumentsTab(assetId, displayName, documents),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Overview Tab ───────────────────────────────────────────────────────────
  Widget _buildOverviewTab() {
    final v = _vehicle!;
    final notes = (v['notes'] ?? v['vehicle_notes'] ?? '').toString();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Quick Stats Grid
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Vehicle Specifications',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Colors.teal,
                    ),
                  ),
                  const Divider(height: 18),
                  Wrap(
                    spacing: 24,
                    runSpacing: 16,
                    children: [
                      _infoItem(
                        'Vehicle Name',
                        v['vehicle_name']?.toString().isNotEmpty == true
                            ? v['vehicle_name']
                            : '-',
                      ),
                      _infoItem('Vehicle Number', (v['vehicle_number'] ?? '-').toString().toUpperCase()),
                      _infoItem('Vehicle Type', v['vehicle_type'] ?? '-'),
                      _infoItem('Make', v['company'] ?? '-'),
                      _infoItem('Model', v['model'] ?? '-'),
                      _infoItem(
                        'Current Odometer',
                        '${v['current_km'] ?? 0} KM',
                      ),
                      _infoItem(
                        'Purchase Date',
                        _formatDate(v['purchase_date']),
                      ),
                      _infoItem(
                        'Purchase Price',
                        '${FormatService.currencySymbol}${_fmt(v['purchase_cost'])}',
                      ),
                      _infoItem('Asset Code', v['asset_code'] ?? '-'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Regulatory Expiry Card
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.verified_user_rounded,
                        color: Colors.teal.shade700,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Certificates & Compliance Expiry',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Colors.teal,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 18),
                  Wrap(
                    spacing: 32,
                    runSpacing: 16,
                    children: [
                      if (v['documents'] != null &&
                          (v['documents'] as List).isNotEmpty)
                        ...((v['documents'] as List).map((doc) {
                          return _buildExpiryBadge(
                            doc['document_type'] ?? 'Unknown Document',
                            doc['expiry_date'],
                          );
                        })).toList()
                      else
                        const Text(
                          'No documents added.',
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          if (notes.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Notes & Remarks',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Colors.teal,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      notes,
                      style: const TextStyle(fontSize: 13, height: 1.4),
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

  // ── Maintenance Tab ───────────────────────────────────────────────────────────
  Widget _buildMaintenanceTab(int assetId, List maintenance) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Maintenance Records (${maintenance.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => VehicleMaintenanceDialog(
                      preselectedVehicleId: _vehicle!['id'],
                      onSaved: _loadVehicle,
                    ),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Maintenance'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade50,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: maintenance.length,
            itemBuilder: (ctx, idx) {
              final m = maintenance[idx];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: ListTile(
                  title: Text(m['maintenance_date'] ?? ''),
                  subtitle: Text(
                    "Total: ${FormatService.currencySymbol}${m['total_amount']} | Paid: ${FormatService.currencySymbol}${m['paid_amount']} | Unpaid: ${FormatService.currencySymbol}${m['unpaid_amount']}\nAccount: ${m['payment_account']} (${m['payment_account_type']})",
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.print, color: Colors.teal),
                        tooltip: 'Print Work Order',
                        onPressed: () => _printVehicleWorkOrder(m),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit, color: Colors.blue),
                        tooltip: 'Edit Maintenance',
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (_) => VehicleMaintenanceDialog(
                              initialData: m,
                              onSaved: _loadVehicle,
                            ),
                          );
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

  Future<void> _printVehicleWorkOrder(Map<String, dynamic> m) async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final company = await api.getCompanyProfile() ?? {};
      await PdfInvoiceService().printOrShareMaintenanceWorkOrder(
        maintenance: m,
        asset: _vehicle ?? {},
        company: company,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error generating work order PDF: $e')),
        );
      }
    }
  }

  // ── Documents Tab ───────────────────────────────────────────────────────────
  Widget _buildDocumentsTab(int assetId, String displayName, List documents) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Documents (${documents.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => VehicleDocumentDialog(
                      vehicleId: _vehicle!['id'],
                      onSaved: _loadVehicle,
                    ),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('Add Document'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade50,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: documents.length,
            itemBuilder: (ctx, idx) {
              final d = documents[idx];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: ListTile(
                  title: Text(
                    "${d['document_type']} - ${d['document_number'] ?? ''}",
                  ),
                  subtitle: Text(
                    "Provider: ${d['provider'] ?? ''}\nValid: ${d['effective_date'] ?? '-'} to ${d['expiry_date'] ?? '-'}\nStatus: ${d['status']}",
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit, color: Colors.blue),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (_) => VehicleDocumentDialog(
                          vehicleId: _vehicle!['id'],
                          initialData: d,
                          onSaved: _loadVehicle,
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab(List expenses, List maintenance) {
    final List<Map<String, dynamic>> combined = [];

    for (var e in expenses) {
      combined.add({
        'kind': 'EXPENSE',
        'date': e['expense_date'] ?? '',
        'title': e['expense_type'] ?? 'Expense',
        'desc': e['description'] ?? '',
        'amount': (e['amount'] as num?)?.toDouble() ?? 0.0,
        'vendor': e['vendor'] ?? '',
        'data': e,
      });
    }

    for (var m in maintenance) {
      combined.add({
        'kind': 'MAINTENANCE',
        'date': m['maintenance_date'] ?? '',
        'title': m['maintenance_type'] ?? 'Maintenance',
        'desc': m['description'] ?? '',
        'amount': (m['cost'] as num?)?.toDouble() ?? 0.0,
        'vendor': m['status'] ?? '',
        'data': m,
      });
    }

    combined.sort(
      (a, b) => b['date'].toString().compareTo(a['date'].toString()),
    );

    if (combined.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history_toggle_off,
              size: 48,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 8),
            const Text('No history entries recorded yet.'),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: combined.length,
      itemBuilder: (context, index) {
        final item = combined[index];
        final isMaint = item['kind'] == 'MAINTENANCE';
        final date = _formatDate(item['date']);
        final title = item['title'];
        final desc = item['desc'];
        final amount = item['amount'];
        
        final String purpose = '$title${desc.isNotEmpty ? ' - $desc' : ''}';
        final String fromDetails = 'Company / Cash';
        final String toDetails = isMaint && item['vendor'].toString().isNotEmpty ? item['vendor'] : 'Vendor / Maintenance';
        
        final String debitText = amount.toStringAsFixed(2);
        final String creditText = '-'; // Expenses are outward flow

        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Date: $date', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(4)
                      ),
                      child: const Text('EXPENSE', 
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.red)
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Purpose: $purpose', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const Divider(height: 20),
                Row(
                  children: [
                    const Icon(Icons.arrow_circle_right_outlined, color: Colors.orange, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text('from --- $fromDetails', style: const TextStyle(fontSize: 14, color: Colors.black87))),
                    Text('${FormatService.currencySymbol} $debitText', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.red)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.arrow_circle_down, color: Colors.blue, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text('to --- $toDetails', style: const TextStyle(fontSize: 14, color: Colors.black87))),
                    Text('${FormatService.currencySymbol} $creditText', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.green)),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  IconData _getExpenseIcon(String type) {
    final t = type.toLowerCase();
    if (t.contains('fuel')) return Icons.local_gas_station;
    if (t.contains('oil')) return Icons.water_drop;
    if (t.contains('service')) return Icons.build;
    if (t.contains('tyre')) return Icons.radio_button_checked;
    if (t.contains('battery')) return Icons.battery_charging_full;
    if (t.contains('insurance')) return Icons.security;
    if (t.contains('tax') || t.contains('permit')) return Icons.verified;
    return Icons.handyman;
  }

  void _confirmDeleteVehicle() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Vehicle?'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete ${_vehicle!['vehicle_number']}?\nAll associated expenses, maintenance logs, and documents will also be permanently deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final api = Provider.of<ApiService>(context, listen: false);
              await api.deleteVehicle(widget.vehicleId);
              if (mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Vehicle deleted.')),
                );
              }
            },
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteExpense(int id) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense?'),
        content: const SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete this expense record?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final api = Provider.of<ApiService>(context, listen: false);
              await api.deleteAssetExpense(id);
              _loadVehicle();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteMaintenance(int id) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Maintenance Task?'),
        content: const SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete this maintenance record?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final api = Provider.of<ApiService>(context, listen: false);
              await api.deleteAssetMaintenance(id);
              _loadVehicle();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteDocument(int id) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: const SingleChildScrollView(
          child: Text('Are you sure you want to delete this document?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final api = Provider.of<ApiService>(context, listen: false);
              await api.deleteAssetDocument(id);
              _loadVehicle();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
