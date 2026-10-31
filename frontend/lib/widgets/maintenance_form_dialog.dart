import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/asset_service.dart';
import '../services/asset_maintenance_service.dart';

class MaintenanceFormDialog extends StatefulWidget {
  final int? preselectedAssetId;
  final VoidCallback onSaved;

  const MaintenanceFormDialog({
    super.key,
    this.preselectedAssetId,
    required this.onSaved,
  });

  @override
  State<MaintenanceFormDialog> createState() => _MaintenanceFormDialogState();
}

class _MaintenanceFormDialogState extends State<MaintenanceFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _assetService = AssetService();
  final _maintService = AssetMaintenanceService();

  bool _isLoading = true;
  bool _isSaving = false;
  List<Map<String, dynamic>> _assets = [];
  int? _selectedAssetId;

  late TextEditingController _codeController;
  final _serviceCenterController = TextEditingController();
  final _technicianController = TextEditingController();
  final _workOrderController = TextEditingController();
  final _invoiceNumController = TextEditingController();
  final _notesController = TextEditingController();

  String _maintType = 'Periodic Service';
  String _status = 'Scheduled';
  String _priority = 'Medium';
  DateTime _maintDate = DateTime.now();
  DateTime? _completionDate;

  // Decision 20: Particulars & Initial Payment
  final List<Map<String, dynamic>> _particulars = [];
  bool _includeInitialPayment = false;
  String _initialPayType = 'Advance';
  String _initialPayMode = 'Bank Transfer';
  final _initialAccountController = TextEditingController(text: 'Current Bank Account');
  final _initialAmountController = TextEditingController();
  final _initialRefController = TextEditingController();

  final List<String> _maintTypes = [
    'Periodic Service',
    'Preventive',
    'Breakdown',
    'Inspection',
    'Overhaul',
  ];

  final List<String> _statuses = [
    'Scheduled',
    'In Progress',
    'Completed',
    'Cancelled',
  ];

  final List<String> _priorities = [
    'Low',
    'Medium',
    'High',
    'Critical',
  ];

  final List<String> _particularTypes = [
    'Spare Part',
    'Labour',
    'Lubricant/Oil',
    'Machining/Lathe',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _codeController = TextEditingController(
      text: 'MNT-${DateFormat('yyyyMMdd-HHmm').format(now)}',
    );
    _selectedAssetId = widget.preselectedAssetId;
    _loadAssets();
  }

  @override
  void dispose() {
    _codeController.dispose();
    _serviceCenterController.dispose();
    _technicianController.dispose();
    _workOrderController.dispose();
    _invoiceNumController.dispose();
    _notesController.dispose();
    _initialAccountController.dispose();
    _initialAmountController.dispose();
    _initialRefController.dispose();
    super.dispose();
  }

  Future<void> _loadAssets() async {
    setState(() => _isLoading = true);
    final assets = await _assetService.getAssets();
    setState(() {
      _assets = assets;
      if (_selectedAssetId == null && _assets.isNotEmpty) {
        _selectedAssetId = _assets.first['id'] as int?;
      }
      _isLoading = false;
    });
  }

  void _addParticularRow() {
    setState(() {
      _particulars.add({
        'type': 'Spare Part',
        'descController': TextEditingController(),
        'qtyController': TextEditingController(text: '1'),
        'unitController': TextEditingController(text: 'Nos'),
        'rateController': TextEditingController(text: '0'),
        'amount': 0.0,
      });
    });
  }

  void _removeParticularRow(int index) {
    setState(() {
      final item = _particulars.removeAt(index);
      (item['descController'] as TextEditingController).dispose();
      (item['qtyController'] as TextEditingController).dispose();
      (item['unitController'] as TextEditingController).dispose();
      (item['rateController'] as TextEditingController).dispose();
    });
  }

  double _calculateTotalCost() {
    double total = 0.0;
    for (var p in _particulars) {
      final qty = double.tryParse((p['qtyController'] as TextEditingController).text) ?? 0.0;
      final rate = double.tryParse((p['rateController'] as TextEditingController).text) ?? 0.0;
      total += qty * rate;
    }
    return total;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssetId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an asset.')),
      );
      return;
    }

    setState(() => _isSaving = true);

    // Build particulars payload
    final particularsPayload = <Map<String, dynamic>>[];
    for (var p in _particulars) {
      final desc = (p['descController'] as TextEditingController).text.trim();
      if (desc.isEmpty) continue;
      final qty = double.tryParse((p['qtyController'] as TextEditingController).text) ?? 1.0;
      final rate = double.tryParse((p['rateController'] as TextEditingController).text) ?? 0.0;
      particularsPayload.add({
        'particular_type': p['type'],
        'item_description': desc,
        'quantity': qty,
        'unit': (p['unitController'] as TextEditingController).text.trim(),
        'unit_price': rate,
        'amount': qty * rate,
      });
    }

    // Build initial payment payload if checked
    Map<String, dynamic>? initialPaymentPayload;
    if (_includeInitialPayment) {
      final amt = double.tryParse(_initialAmountController.text) ?? 0.0;
      if (amt > 0) {
        initialPaymentPayload = {
          'payment_type': _initialPayType,
          'payment_mode': _initialPayMode,
          'payment_account': _initialAccountController.text.trim(),
          'amount': amt,
          'reference_number': _initialRefController.text.trim().isEmpty ? null : _initialRefController.text.trim(),
          'notes': 'Initial $_initialPayType voucher logged at creation',
        };
      }
    }

    final payload = {
      'asset_id': _selectedAssetId,
      'maintenance_code': _codeController.text.trim(),
      'maintenance_type': _maintType,
      'maintenance_date': _maintDate.toIso8601String(),
      'completion_date': _completionDate?.toIso8601String(),
      'status': _status,
      'priority': _priority,
      'service_center': _serviceCenterController.text.trim().isEmpty ? null : _serviceCenterController.text.trim(),
      'technician_name': _technicianController.text.trim().isEmpty ? null : _technicianController.text.trim(),
      'work_order_number': _workOrderController.text.trim().isEmpty ? null : _workOrderController.text.trim(),
      'invoice_number': _invoiceNumController.text.trim().isEmpty ? null : _invoiceNumController.text.trim(),
      'notes': _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
      'particulars': particularsPayload,
      'initial_payment': initialPaymentPayload,
    };

    final result = await _maintService.createMaintenanceRecord(payload);
    setState(() => _isSaving = false);

    if (result['success'] == true) {
      if (mounted) {
        Navigator.of(context).pop();
        widget.onSaved();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Maintenance record created successfully.')),
        );
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${result['error']}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalCost = _calculateTotalCost();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 720),
        child: _isLoading
            ? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            : Form(
                key: _formKey,
                child: Column(
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.build_circle, color: theme.colorScheme.onPrimaryContainer),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Log Asset Maintenance Event',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),

                    // Body
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Row 1: Asset Selector & Maintenance Code
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: DropdownButtonFormField<int>(
                                    value: _selectedAssetId,
                                    decoration: const InputDecoration(
                                      labelText: 'Asset *',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.precision_manufacturing),
                                    ),
                                    items: _assets.map((a) {
                                      return DropdownMenuItem<int>(
                                        value: a['id'] as int,
                                        child: Text(
                                          '${a['asset_code']} - ${a['name']}',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: (val) => setState(() => _selectedAssetId = val),
                                    validator: (val) => val == null ? 'Required' : null,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _codeController,
                                    decoration: const InputDecoration(
                                      labelText: 'Maintenance Code *',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.tag),
                                    ),
                                    validator: (val) => val == null || val.trim().isEmpty ? 'Required' : null,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Row 2: Type, Priority, Status
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: _maintType,
                                    decoration: const InputDecoration(labelText: 'Type', border: OutlineInputBorder()),
                                    items: _maintTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                    onChanged: (val) => setState(() => _maintType = val ?? _maintType),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: _priority,
                                    decoration: const InputDecoration(labelText: 'Priority', border: OutlineInputBorder()),
                                    items: _priorities.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                                    onChanged: (val) => setState(() => _priority = val ?? _priority),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: _status,
                                    decoration: const InputDecoration(labelText: 'Status', border: OutlineInputBorder()),
                                    items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                                    onChanged: (val) => setState(() => _status = val ?? _status),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Row 3: Workshop & Technician
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    controller: _serviceCenterController,
                                    decoration: const InputDecoration(
                                      labelText: 'Workshop / Service Center',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.store),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    controller: _technicianController,
                                    decoration: const InputDecoration(
                                      labelText: 'Technician Name',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.person),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Row 4: Work Order & Invoice #
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    controller: _workOrderController,
                                    decoration: const InputDecoration(
                                      labelText: 'Work Order #',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.receipt_long),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    controller: _invoiceNumController,
                                    decoration: const InputDecoration(
                                      labelText: 'Workshop Bill / Invoice #',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.description),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),

                            // ── Particulars Section (Decision 20 Breakdown) ──
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Cost Breakdown & Particulars (${_particulars.length})',
                                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                ),
                                TextButton.icon(
                                  onPressed: _addParticularRow,
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Add Particular'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),

                            if (_particulars.isEmpty)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade50,
                                  border: Border.all(color: Colors.grey.shade300),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'No particulars added. Click "+ Add Particular" to detail spare parts, labour, grease, etc.',
                                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            else
                              ListView.separated(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _particulars.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 8),
                                itemBuilder: (ctx, idx) {
                                  final p = _particulars[idx];
                                  return Row(
                                    children: [
                                      SizedBox(
                                        width: 130,
                                        child: DropdownButtonFormField<String>(
                                          value: p['type'] as String,
                                          isDense: true,
                                          decoration: const InputDecoration(
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                            border: OutlineInputBorder(),
                                          ),
                                          items: _particularTypes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 12)))).toList(),
                                          onChanged: (val) => setState(() => p['type'] = val ?? p['type']),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: TextFormField(
                                          controller: p['descController'] as TextEditingController,
                                          decoration: const InputDecoration(
                                            hintText: 'Item / labour description',
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                            border: OutlineInputBorder(),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 55,
                                        child: TextFormField(
                                          controller: p['qtyController'] as TextEditingController,
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            hintText: 'Qty',
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                                            border: OutlineInputBorder(),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 80,
                                        child: TextFormField(
                                          controller: p['rateController'] as TextEditingController,
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            hintText: 'Rate',
                                            isDense: true,
                                            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                            border: OutlineInputBorder(),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.remove_circle, color: Colors.red, size: 20),
                                        onPressed: () => _removeParticularRow(idx),
                                      ),
                                    ],
                                  );
                                },
                              ),

                            if (_particulars.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  'Estimated Total: ₹${totalCost.toStringAsFixed(2)}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                              ),
                            ],

                            const SizedBox(height: 20),
                            const Divider(),

                            // ── Decision 20: Initial Advance Payment Checkbox ──
                            CheckboxListTile(
                              value: _includeInitialPayment,
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Record Initial Advance / Payment Voucher Now'),
                              subtitle: const Text('Generate an immutable payment voucher (Decision 20)'),
                              onChanged: (val) => setState(() => _includeInitialPayment = val ?? false),
                            ),

                            if (_includeInitialPayment) ...[
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  border: Border.all(color: Colors.blue.shade200),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: DropdownButtonFormField<String>(
                                            value: _initialPayType,
                                            decoration: const InputDecoration(labelText: 'Voucher Type', border: OutlineInputBorder()),
                                            items: const [
                                              DropdownMenuItem(value: 'Advance', child: Text('Advance Payment')),
                                              DropdownMenuItem(value: 'Part Payment', child: Text('Part Payment')),
                                              DropdownMenuItem(value: 'Final Settlement', child: Text('Final Settlement')),
                                            ],
                                            onChanged: (val) => setState(() => _initialPayType = val ?? _initialPayType),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: DropdownButtonFormField<String>(
                                            value: _initialPayMode,
                                            decoration: const InputDecoration(labelText: 'Mode', border: OutlineInputBorder()),
                                            items: const [
                                              DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer')),
                                              DropdownMenuItem(value: 'UPI', child: Text('UPI')),
                                              DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                                              DropdownMenuItem(value: 'Cheque', child: Text('Cheque')),
                                            ],
                                            onChanged: (val) => setState(() => _initialPayMode = val ?? _initialPayMode),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextFormField(
                                            controller: _initialAccountController,
                                            decoration: const InputDecoration(labelText: 'Paid From Account', border: OutlineInputBorder()),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: TextFormField(
                                            controller: _initialAmountController,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              labelText: 'Amount (₹) *',
                                              border: OutlineInputBorder(),
                                              prefixText: '₹ ',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    TextFormField(
                                      controller: _initialRefController,
                                      decoration: const InputDecoration(
                                        labelText: 'Reference # / Transaction ID',
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],

                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _notesController,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'General Notes / Observations',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Footer Buttons
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            onPressed: _isSaving ? null : _submit,
                            icon: _isSaving
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.check),
                            label: const Text('Save Record'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

