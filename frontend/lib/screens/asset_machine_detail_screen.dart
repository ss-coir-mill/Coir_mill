import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:path/path.dart' as p;
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/pdf_invoice_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/asset_dialogs.dart';

@Deprecated('Use AssetDetailScreen instead as part of Universal Asset Management architecture')
class AssetMachineDetailScreen extends StatefulWidget {
  final int machineId;

  const AssetMachineDetailScreen({super.key, required this.machineId});

  @override
  State<AssetMachineDetailScreen> createState() =>
      _AssetMachineDetailScreenState();
}

class _AssetMachineDetailScreenState extends State<AssetMachineDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  Map<String, dynamic>? _machine;
  bool _isLoading = true;
  String _userRole = 'Admin';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 6, vsync: this);
    _loadMachine();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadMachine() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final role = await api.getCurrentUserRole();
    final data = await api.getMachineById(widget.machineId);
    if (mounted) {
      setState(() {
        _userRole = role;
        _machine = data;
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
        title: 'Machine Details',
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_machine == null) {
      return CustomScaffold(
        title: 'Machine Details',
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 12),
              const Text('Machine not found or has been deleted.'),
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

    final mName = _machine!['name'] ?? _machine!['machine_name'] ?? 'Machine';
    final mNum = _machine!['machine_number'] ?? '-';
    final mType = _machine!['machine_type'] ?? 'Machine';
    final company = _machine!['company'] ?? '';
    final model = _machine!['model'] ?? '';
    final status = _machine!['status'] ?? 'Active';
    final totalExpenses =
        (_machine!['total_expenses'] as num?)?.toDouble() ?? 0.0;
    final int assetId = _machine!['asset_id'];

    final expenses = (_machine!['expenses'] as List?) ?? [];
    final maintenance = (_machine!['maintenance'] as List?) ?? [];
    final documents = (_machine!['documents'] as List?) ?? [];

    return CustomScaffold(
      title: 'Machine: $mName',
      actions: [
        if (_userRole == 'Admin') ...[
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Edit Machine',
            onPressed: () {
              showDialog(
                context: context,
                builder: (ctx) => AddEditMachineDialog(
                  initialData: _machine,
                  onSaved: _loadMachine,
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            tooltip: 'Delete Machine',
            onPressed: () => _confirmDeleteMachine(),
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
                    Icons.precision_manufacturing_rounded,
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
                              mName,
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
                        'No: $mNum • $mType • $company $model',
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
                Tab(icon: Icon(Icons.attach_money, size: 18), text: 'Expenses'),
                Tab(
                  icon: Icon(Icons.build_rounded, size: 18),
                  text: 'Maintenance',
                ),
                Tab(
                  icon: Icon(Icons.handyman_rounded, size: 18),
                  text: 'Spare Parts',
                ),
                Tab(
                  icon: Icon(Icons.folder_shared, size: 18),
                  text: 'Documents',
                ),
                Tab(icon: Icon(Icons.history, size: 18), text: 'History'),
              ],
            ),
          ),

          // Tab Bar View
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildOverviewTab(),
                _buildExpensesTab(assetId, expenses),
                _buildMaintenanceTab(assetId, maintenance),
                _buildSparePartsTab(assetId),
                _buildDocumentsTab(assetId, mName, documents),
                _buildHistoryTab(expenses, maintenance),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Overview Tab ───────────────────────────────────────────────────────────
  Widget _buildOverviewTab() {
    final m = _machine!;
    final notes = (m['notes'] ?? m['machine_notes'] ?? '').toString();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                    'Machine Specifications',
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
                        'Machine Name',
                        m['name'] ?? m['machine_name'] ?? '-',
                      ),
                      _infoItem('Machine Number', m['machine_number'] ?? '-'),
                      _infoItem('Machine Type', m['machine_type'] ?? '-'),
                      _infoItem('Company / Maker', m['company'] ?? '-'),
                      _infoItem('Model', m['model'] ?? '-'),
                      _infoItem('Serial Number', m['serial_number'] ?? '-'),
                      _infoItem(
                        'Operating Hours',
                        '${m['current_hours'] ?? 0} hrs',
                      ),
                      _infoItem(
                        'Installation Date',
                        _formatDate(m['installation_date']),
                      ),
                      _infoItem(
                        'Purchase Date',
                        _formatDate(m['purchase_date']),
                      ),
                      _infoItem(
                        'Purchase Cost',
                        '${FormatService.currencySymbol}${_fmt(m['purchase_cost'])}',
                      ),
                      _infoItem(
                        'Location / Area',
                        m['location'] ?? 'Main Facility',
                      ),
                      _infoItem('Asset Code', m['asset_code'] ?? '-'),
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
                      'Technical Notes & Remarks',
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

  // ── Expenses Tab ───────────────────────────────────────────────────────────
  Widget _buildExpensesTab(int assetId, List expenses) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Expenses (${expenses.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => AddEditAssetExpenseDialog(
                      preselectedAssetId: assetId,
                      preselectedAssetType: 'MACHINE',
                      onSaved: _loadMachine,
                    ),
                  );
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Expense'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: expenses.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 48,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 8),
                      const Text('No expenses recorded for this machine.'),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('Add First Expense'),
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => AddEditAssetExpenseDialog(
                              preselectedAssetId: assetId,
                              preselectedAssetType: 'MACHINE',
                              onSaved: _loadMachine,
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: expenses.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final exp = expenses[index];
                    return _buildExpenseCard(exp);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildExpenseCard(Map<String, dynamic> exp) {
    final type = exp['expense_type'] ?? 'Expense';
    final desc = exp['description'] ?? '';
    final date = _formatDate(exp['expense_date']);
    final partsCost = (exp['parts_cost'] as num?)?.toDouble() ?? 0.0;
    final labourCost = (exp['labour_cost'] as num?)?.toDouble() ?? 0.0;
    final amount = (exp['amount'] as num?)?.toDouble() ?? 0.0;
    final vendor = exp['vendor'] ?? '';
    final billNo = exp['bill_number'] ?? '';
    final hasPhoto =
        exp['bill_photo_path'] != null &&
        exp['bill_photo_path'].toString().isNotEmpty;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Colors.teal.shade50,
          child: Icon(
            _getMachineExpenseIcon(type),
            color: Colors.teal.shade800,
            size: 20,
          ),
        ),
        title: Row(
          children: [
            Text(
              type,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(width: 8),
            Text(
              date,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
            if (hasPhoto) ...[
              const SizedBox(width: 6),
              const Icon(Icons.attach_file, size: 14, color: Colors.teal),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (desc.isNotEmpty)
              Text(desc, style: const TextStyle(fontSize: 12)),
            if (partsCost > 0 || labourCost > 0)
              Text(
                'Parts: ${FormatService.currencySymbol}${_fmt(partsCost)} + Labour: ${FormatService.currencySymbol}${_fmt(labourCost)}',
                style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
              ),
            Row(
              children: [
                if (vendor.isNotEmpty)
                  Text(
                    'Vendor: $vendor • ',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                if (billNo.isNotEmpty)
                  Text(
                    'Bill: $billNo',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
              ],
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${FormatService.currencySymbol}${_fmt(amount)}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: Colors.teal,
              ),
            ),
            if (_userRole == 'Admin') ...[
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (val) async {
                  if (val == 'edit') {
                    showDialog(
                      context: context,
                      builder: (ctx) => AddEditAssetExpenseDialog(
                        initialData: exp,
                        onSaved: _loadMachine,
                      ),
                    );
                  } else if (val == 'delete') {
                    _confirmDeleteExpense(exp['id']);
                  } else if (val == 'view_photo' && hasPhoto) {
                    PdfInvoiceService.openFile(exp['bill_photo_path']);
                  }
                },
                itemBuilder: (ctx) => [
                  if (hasPhoto)
                    const PopupMenuItem(
                      value: 'view_photo',
                      child: ListTile(
                        leading: Icon(Icons.image),
                        title: Text('View Bill'),
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit),
                      title: Text('Edit'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete, color: Colors.red),
                      title: Text(
                        'Delete',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Maintenance Tab ────────────────────────────────────────────────────────
  Widget _buildMaintenanceTab(int assetId, List maintenance) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Maintenance Logs (${maintenance.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => AddEditAssetMaintenanceDialog(
                      preselectedAssetId: assetId,
                      preselectedAssetType: 'MACHINE',
                      onSaved: _loadMachine,
                    ),
                  );
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Record Maintenance'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: maintenance.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.build_circle_outlined,
                        size: 48,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 8),
                      const Text('No maintenance records for this machine.'),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: maintenance.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final m = maintenance[index];
                    return _buildMaintenanceCard(m);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMaintenanceCard(Map<String, dynamic> m) {
    final type = m['maintenance_type'] ?? 'Service';
    final desc = m['description'] ?? '';
    final date = _formatDate(m['maintenance_date']);
    final cost = (m['cost'] as num?)?.toDouble() ?? 0.0;
    final nextDate =
        m['next_due_date'] != null && m['next_due_date'].toString().isNotEmpty
        ? _formatDate(m['next_due_date'])
        : null;
    final nextHours = m['next_due_hours'] != null && m['next_due_hours'] > 0
        ? '${m['next_due_hours']} hrs'
        : null;
    final status = m['status'] ?? 'Scheduled';

    Color statusColor = Colors.blue;
    if (status == 'Completed') statusColor = Colors.green;
    if (status == 'Due Soon') statusColor = Colors.orange;
    if (status == 'Overdue') statusColor = Colors.red;

    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: statusColor.withOpacity(0.1),
          child: Icon(Icons.build_rounded, color: statusColor, size: 20),
        ),
        title: Row(
          children: [
            Text(
              type,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: statusColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                status,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: statusColor,
                ),
              ),
            ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Serviced: $date • Cost: ${FormatService.currencySymbol}${_fmt(cost)}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                ),
                if (m['unpaid_amount'] != null && (m['unpaid_amount'] as num) > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade100,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      'Unpaid: ${FormatService.currencySymbol}${_fmt(m['unpaid_amount'])}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (m['particulars'] is List && (m['particulars'] as List).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  'Parts: ${(m['particulars'] as List).map((p) => p['particular'] ?? p['spare_part_name'] ?? p['part_name']).where((n) => n != null && n.toString().isNotEmpty).join(', ')}',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (desc.isNotEmpty)
              Text(desc, style: const TextStyle(fontSize: 12)),
            if (nextDate != null || nextHours != null)
              Text(
                'Next Due: ${nextDate ?? ''} ${nextHours != null ? '($nextHours)' : ''}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.teal.shade800,
                ),
              ),
          ],
        ),
        trailing: _userRole == 'Admin'
            ? PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (val) {
                  if (val == 'edit') {
                    showDialog(
                      context: context,
                      builder: (ctx) => AddEditAssetMaintenanceDialog(
                        initialData: m,
                        onSaved: _loadMachine,
                      ),
                    );
                  } else if (val == 'delete') {
                    _confirmDeleteMaintenance(m['id']);
                  } else if (val == 'print_pdf') {
                    _printWorkOrder(m);
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem(
                    value: 'print_pdf',
                    child: ListTile(
                      leading: Icon(Icons.print, color: Colors.teal),
                      title: Text('Print Work Order'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      leading: Icon(Icons.edit),
                      title: Text('Edit'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete, color: Colors.red),
                      title: Text(
                        'Delete',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  ),
                ],
              )
            : IconButton(
                icon: const Icon(Icons.print, size: 20, color: Colors.teal),
                tooltip: 'Print Work Order',
                onPressed: () => _printWorkOrder(m),
              ),
      ),
    );
  }

  // ── Spare Parts Tab ────────────────────────────────────────────────────────
  Widget _buildSparePartsTab(int assetId) {
    final api = Provider.of<ApiService>(context, listen: false);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: api.getAssetSparePartsHistory(
        assetId: assetId,
        assetType: 'MACHINE',
      ),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final parts = snapshot.data ?? [];
        if (parts.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.handyman_outlined,
                  size: 48,
                  color: Colors.grey.shade400,
                ),
                const SizedBox(height: 8),
                const Text(
                  'No spare parts replacements recorded for this machine.',
                ),
                const SizedBox(height: 4),
                Text(
                  'Spare parts added via Maintenance or Expenses will appear here.',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ],
            ),
          );
        }

        double totalPartsCost = 0;
        double totalQuantity = 0;
        for (final p in parts) {
          totalPartsCost += (p['parts_cost'] as num?)?.toDouble() ?? 0.0;
          totalQuantity += (p['quantity'] as num?)?.toDouble() ?? 0.0;
        }

        return Column(
          children: [
            // KPI Summary banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Colors.grey.shade50,
              child: Row(
                children: [
                  Expanded(
                    child: _buildSparePartKpiCard(
                      'Replaced Parts',
                      '${parts.length}',
                      Icons.handyman_rounded,
                      Colors.teal,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildSparePartKpiCard(
                      'Total Qty',
                      totalQuantity.toStringAsFixed(
                        totalQuantity.truncateToDouble() == totalQuantity
                            ? 0
                            : 2,
                      ),
                      Icons.inventory_2_outlined,
                      Colors.blue.shade700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildSparePartKpiCard(
                      'Parts Cost',
                      '${FormatService.currencySymbol}${_fmt(totalPartsCost)}',
                      Icons.payments_outlined,
                      Colors.purple.shade700,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            // List of spare parts
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: parts.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = parts[index];
                  return _buildSparePartHistoryCard(item);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSparePartHistoryCard(Map<String, dynamic> item) {
    final date = _formatDate(item['date']);
    final category = item['category'] ?? 'General';
    final partName =
        (item['spare_part'] == 'Others' &&
            (item['custom_part_name'] ?? '').toString().isNotEmpty)
        ? '${item['custom_part_name']} (Others)'
        : (item['spare_part'] ?? item['custom_part_name'] ?? '-');
    final qty = (item['quantity'] as num?)?.toDouble() ?? 1.0;
    final unitPrice = (item['unit_price'] as num?)?.toDouble() ?? 0.0;
    final partsCost = (item['parts_cost'] as num?)?.toDouble() ?? 0.0;
    final labourCost = (item['labour_cost'] as num?)?.toDouble() ?? 0.0;
    final totalCost = (item['total_cost'] as num?)?.toDouble() ?? partsCost;
    final vendor = (item['vendor'] ?? '').toString();
    final billNo = (item['bill_number'] ?? '').toString();
    final refType = item['source_type'] ?? 'Maintenance';
    final refId = item['reference_id'] ?? item['id'] ?? '-';
    final maintType = (item['maintenance_type'] ?? '').toString();

    return Card(
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Icon(
                    Icons.handyman,
                    size: 20,
                    color: Colors.teal.shade800,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              partName,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            date,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade100.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          category,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.teal.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _miniInfo(
                  'Quantity',
                  qty.toStringAsFixed(qty.truncateToDouble() == qty ? 0 : 2),
                ),
                _miniInfo('Unit Price', '${FormatService.currencySymbol}${_fmt(unitPrice)}'),
                _miniInfo(
                  'Parts Cost',
                  '${FormatService.currencySymbol}${_fmt(partsCost)}',
                  bold: true,
                  color: Colors.teal.shade900,
                ),
                if (labourCost > 0)
                  _miniInfo('Labour Cost', '${FormatService.currencySymbol}${_fmt(labourCost)}'),
                _miniInfo(
                  'Total Cost',
                  '${FormatService.currencySymbol}${_fmt(totalCost)}',
                  bold: true,
                  color: Colors.teal.shade900,
                ),
              ],
            ),
            if (vendor.isNotEmpty ||
                billNo.isNotEmpty ||
                maintType.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (vendor.isNotEmpty)
                    Text(
                      'Vendor: $vendor',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade800,
                      ),
                    ),
                  if (billNo.isNotEmpty)
                    Text(
                      'Bill #: $billNo',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey.shade800,
                      ),
                    ),
                  Text(
                    'Ref: $refType #$refId ${maintType.isNotEmpty ? '($maintType)' : ''}',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.teal.shade700,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSparePartKpiCard(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: color.withOpacity(0.1),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  value,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: color,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniInfo(
    String label,
    String value, {
    bool bold = false,
    Color? color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: bold ? FontWeight.bold : FontWeight.w500,
            color: color ?? Colors.black87,
          ),
        ),
      ],
    );
  }

  // ── Documents Tab ──────────────────────────────────────────────────────────
  Widget _buildDocumentsTab(int assetId, String mName, List documents) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Uploaded Documents (${documents.length})',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => UploadAssetDocumentDialog(
                      assetId: assetId,
                      assetName: mName,
                      assetType: 'MACHINE',
                      onSaved: _loadMachine,
                    ),
                  );
                },
                icon: const Icon(Icons.cloud_upload, size: 16),
                label: const Text('Upload Document'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: documents.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.folder_open_rounded,
                        size: 48,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 8),
                      const Text('No documents uploaded for this machine.'),
                      const SizedBox(height: 4),
                      Text(
                        'Upload purchase bills, manuals, or warranty receipts.',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: documents.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final doc = documents[index];
                    final docType = doc['document_type'] ?? 'Document';
                    final fileName = doc['file_name'] ?? 'File';
                    final uploadDate = _formatDate(doc['upload_date']);
                    final filePath = doc['file_path'] ?? '';

                    return Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.teal.shade50,
                          child: Icon(
                            Icons.description,
                            color: Colors.teal.shade800,
                          ),
                        ),
                        title: Text(
                          docType,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          '$fileName • Uploaded: $uploadDate',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.grey.shade700,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.open_in_new,
                                color: Colors.teal,
                              ),
                              tooltip: 'Open / View File',
                              onPressed: () =>
                                  PdfInvoiceService.openFile(filePath),
                            ),
                            if (_userRole == 'Admin')
                              IconButton(
                                icon: const Icon(
                                  Icons.delete,
                                  color: Colors.red,
                                  size: 20,
                                ),
                                tooltip: 'Delete Document',
                                onPressed: () =>
                                    _confirmDeleteDocument(doc['id']),
                              ),
                          ],
                        ),
                        onTap: () => PdfInvoiceService.openFile(filePath),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ── History Tab (Combined chronological timeline) ──────────────────────────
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

  IconData _getMachineExpenseIcon(String type) {
    final t = type.toLowerCase();
    if (t.contains('motor')) return Icons.bolt;
    if (t.contains('bearing')) return Icons.settings;
    if (t.contains('electrical')) return Icons.electrical_services;
    if (t.contains('oil') || t.contains('grease')) return Icons.water_drop;
    if (t.contains('belt')) return Icons.linear_scale;
    if (t.contains('labour')) return Icons.people;
    return Icons.build;
  }

  void _confirmDeleteMachine() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Machine?'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete ${_machine!['name']}?\nAll associated expenses, maintenance logs, and documents will also be permanently deleted.',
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
              await api.deleteMachine(widget.machineId);
              if (mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Machine deleted.')),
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
              _loadMachine();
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
              _loadMachine();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _printWorkOrder(Map<String, dynamic> m) async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final company = await api.getCompanyProfile() ?? {};
      await PdfInvoiceService().printOrShareMaintenanceWorkOrder(
        maintenance: m,
        asset: _machine ?? {},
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
              _loadMachine();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
