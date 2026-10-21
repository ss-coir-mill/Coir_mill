import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';

class FactoryAssetMaintenanceDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;
  final int? preselectedFactoryAssetId;

  const FactoryAssetMaintenanceDialog({
    super.key,
    this.initialData,
    this.onSaved,
    this.preselectedFactoryAssetId,
  });

  @override
  State<FactoryAssetMaintenanceDialog> createState() =>
      _FactoryAssetMaintenanceDialogState();
}

class _FactoryAssetMaintenanceDialogState
    extends State<FactoryAssetMaintenanceDialog> {
  final _formKey = GlobalKey<FormState>();

  int? _factoryAssetId;
  DateTime _date = DateTime.now();
  String _paymentAccount = '';
  String _paymentAccountType = 'Cash';
  String _status = 'Completed';

  List<Map<String, dynamic>> _assets = [];
  List<String> _paymentAccounts = [];
  List<String> _paymentAccountTypes = [
    'UPI',
    'Cash',
    'Bank Transfer',
    'Card',
    'Cheque',
    'Other',
  ];
  List<String> _statusOptions = [];

  List<Map<String, dynamic>> _particulars = [];
  double _paid = 0.0;

  bool _isLoading = true;
  bool _isSaving = false;

  final TextEditingController _otherDescCtrl = TextEditingController();
  final TextEditingController _otherAmountCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    _assets = await api.getFactoryAssets();
    final pAccounts = await api.getAppConfigurations(category: 'Payment Account');
    _paymentAccounts = pAccounts.map((e) => e['name'].toString()).toList();
    if (_paymentAccounts.isEmpty) _paymentAccounts = ['Default Bank', 'Cash Desk'];

    final pAccountTypes = await api.getAppConfigurations(category: 'Payment Account Type');
    _paymentAccountTypes = pAccountTypes.map((e) => e['name'].toString()).toList();
    if (_paymentAccountTypes.isEmpty) _paymentAccountTypes = ['UPI', 'Cash', 'Bank Transfer', 'Card', 'Cheque', 'Other'];

    if (_paymentAccounts.isNotEmpty) {
      _paymentAccount = _paymentAccounts.first;
    }

    _statusOptions = api.getConfigList('Maintenance Status', [
      'Scheduled',
      'Due Soon',
      'Overdue',
      'Completed',
      'Cancelled'
    ]);
    if (!_statusOptions.contains(_status)) {
      _status = _statusOptions.first;
    }

    if (widget.initialData != null) {
      _factoryAssetId = widget.initialData!['factory_asset_id'];
      _date =
          DateTime.tryParse(
            widget.initialData!['maintenance_date'].toString(),
          ) ??
          DateTime.now();
      _paid = (widget.initialData!['total_amount'] as num?)?.toDouble() ?? 0.0;
      if (_paymentAccounts.contains(widget.initialData!['payment_account'])) {
        _paymentAccount = widget.initialData!['payment_account'];
      }
      if (_paymentAccountTypes.contains(
        widget.initialData!['payment_account_type'],
      )) {
        _paymentAccountType = widget.initialData!['payment_account_type'];
      }
      if (widget.initialData!['status'] != null && _statusOptions.contains(widget.initialData!['status'])) {
        _status = widget.initialData!['status'];
      }
      _otherDescCtrl.text = widget.initialData!['other_description'] ?? '';
      _otherAmountCtrl.text = (widget.initialData!['other_amount'] ?? 0.0)
          .toString();

      if (widget.initialData!['particulars'] != null) {
        _particulars = List<Map<String, dynamic>>.from(
          widget.initialData!['particulars'],
        );
      }
    } else if (widget.preselectedFactoryAssetId != null) {
      _factoryAssetId = widget.preselectedFactoryAssetId;
    }

    setState(() => _isLoading = false);
  }

  double get _totalAmount {
    double total = 0.0;
    for (var p in _particulars) {
      total += (p['amount'] as num?)?.toDouble() ?? 0.0;
    }
    total += double.tryParse(_otherAmountCtrl.text) ?? 0.0;
    return total;
  }

  Future<void> _pickDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  Future<void> _addParticular() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => const FactoryParticularDialog(),
    );
    if (result != null) {
      setState(() {
        _particulars.add(result);
        _paid = _totalAmount;
      });
    }
  }

  void _editParticular(int index) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) =>
          FactoryParticularDialog(initialData: _particulars[index]),
    );
    if (result != null) {
      setState(() {
        _particulars[index] = result;
        _paid = _totalAmount;
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_factoryAssetId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a factory asset')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final payload = {
        'factory_asset_id': _factoryAssetId,
        'maintenance_date': _date.toIso8601String(),
        'payment_account': _paymentAccount,
        'payment_account_type': _paymentAccountType,
        'other_description': _otherDescCtrl.text.trim(),
        'other_amount': double.tryParse(_otherAmountCtrl.text) ?? 0.0,
        'total_amount': _totalAmount,
        'paid_amount': _paid,
        'unpaid_amount': (_totalAmount - _paid) > 0 ? (_totalAmount - _paid) : 0.0,
        'status': _status,
      };

      final int? editId = widget.initialData != null
          ? (widget.initialData!['id'] ?? widget.initialData!['maintenance_id'])
          : null;

      if (editId != null && editId > 0) {
        await api.updateFactoryAssetMaintenance(editId, payload, _particulars);
      } else {
        await api.addFactoryAssetMaintenance(payload, _particulars);
      }

      if (mounted) {
        Navigator.pop(context, true);
        if (widget.onSaved != null) widget.onSaved!();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.9,
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      widget.initialData != null
                          ? 'Edit Asset Maintenance'
                          : 'Add Asset Maintenance',
                      style: Theme.of(context).textTheme.headlineSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                                isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Factory Asset',
                              ),
                              value: _factoryAssetId,
                              items: _assets
                                  .map(
                                    (m) => DropdownMenuItem<int>(
                                      value: m['id'],
                                      child: Text(
                                        '${m['factory_asset_name']} - ${m['particulars'] ?? 'No Particular'}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: widget.initialData != null
                                  ? null
                                  : (val) {
                                      if (val != null)
                                        setState(() => _factoryAssetId = val);
                                    },
                              validator: (val) =>
                                  val == null ? 'Required' : null,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: InkWell(
                              onTap: () => _pickDate(context),
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'Date',
                                ),
                                child: Text(
                                  '${_date.day}/${_date.month}/${_date.year}',
                                ),
                              ),
                            ),
                          ),

                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                                isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Payment Account',
                              ),
                              value: _paymentAccount.isEmpty
                                  ? null
                                  : _paymentAccount,
                              items: _paymentAccounts
                                  .map(
                                    (a) => DropdownMenuItem(
                                      value: a,
                                      child: Text(a, overflow: TextOverflow.ellipsis),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null)
                                  setState(() => _paymentAccount = val);
                              },
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                                isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Payment Type',
                              ),
                              value: _paymentAccountType,
                              items: _paymentAccountTypes
                                  .map(
                                    (t) => DropdownMenuItem(
                                      value: t,
                                      child: Text(t, overflow: TextOverflow.ellipsis),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (val) {
                                if (val != null)
                                  setState(() => _paymentAccountType = val);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Particulars (Items)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ElevatedButton.icon(
                            onPressed: _addParticular,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Item'),
                            style: ElevatedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: _particulars.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(
                                  child: Text(
                                    'No particulars added',
                                    style: TextStyle(color: Colors.grey),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _particulars.length,
                                itemBuilder: (ctx, idx) {
                                  final p = _particulars[idx];
                                  return ListTile(
                                    title: Text(
                                      '${p['type']} - ${p['particular']}',
                                    ),
                                    subtitle: Text(
                                      '${p['count']} ${p['unit']} @ ₹${(p['amount'] / (p['count'] > 0 ? p['count'] : 1)).toStringAsFixed(2)}',
                                    ),
                                    trailing: Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '₹${p['amount']}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.edit,
                                            color: Colors.blue,
                                          ),
                                          onPressed: () => _editParticular(idx),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.delete,
                                            color: Colors.red,
                                          ),
                                          onPressed: () {
                                            setState(() {
                                              _particulars.removeAt(idx);
                                              _paid = _totalAmount;
                                            });
                                          },
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _otherDescCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Other Expenses Description',
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextFormField(
                              controller: _otherAmountCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Other Amount',
                              ),
                              keyboardType: TextInputType.number,
                              onChanged: (val) =>
                                  setState(() => _paid = _totalAmount),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                        decoration: BoxDecoration(
                          color: _totalAmount > 0 ? Colors.red.shade50 : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _totalAmount > 0 ? Colors.red.shade200 : Colors.grey.shade300,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Balance Due',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                '₹ ${_totalAmount.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: _totalAmount > 0 ? Colors.red.shade800 : Colors.grey.shade700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 12,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    onPressed: _isSaving ? null : _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                    ),
                    child: _isSaving
                        ? const CircularProgressIndicator(color: Colors.white)
                        : const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FactoryParticularDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  const FactoryParticularDialog({super.key, this.initialData});
  @override
  State<FactoryParticularDialog> createState() =>
      _FactoryParticularDialogState();
}

class _FactoryParticularDialogState extends State<FactoryParticularDialog> {
  final _formKey = GlobalKey<FormState>();
  String _type = 'Machinery';
  String? _particular;
  final _unitCtrl = TextEditingController(text: 'Nos');
  final _countCtrl = TextEditingController(text: '1.0');
  final _amountCtrl = TextEditingController();

  List<String> _types = [];
  Map<String, List<String>> _particularsMap = {};

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _types = api.getConfigList('Factory Asset Type', [
      'Machinery',
      'Electronics',
      'Others',
    ]);

    _particularsMap = {
      'Machinery': api.getConfigList('Factory Asset Particular Machinery', [
        'Beater Pins / Teeth',
        'Bearings & Pillow Blocks',
        'Drive Belts & Pulleys',
        'Conveyor Belt & Rollers',
        'Hydraulic Oil & Seals',
        'Shaft & Gears',
        'Other Machinery Spare',
      ]),
      'Electronics': api.getConfigList('Factory Asset Particular Electronics', [
        'Electric Motor',
        'Starter / Contactor',
        'Switch & Push Button',
        'Wiring & Cable',
        'Sensor & Limit Switch',
        'Other Electronics',
      ]),
      'Others': api.getConfigList('Factory Asset Particular Others', [
        'Grease & Lubrication',
        'Fasteners & Bolts',
        'Safety Guard / Sheet',
        'Other',
      ]),
    };

    if (widget.initialData != null) {
      _type = widget.initialData!['type'];
      _particular = widget.initialData!['particular'];
      _unitCtrl.text = widget.initialData!['unit'] ?? 'Nos';
      _countCtrl.text = (widget.initialData!['count'] ?? 1.0).toString();
      _amountCtrl.text = widget.initialData!['amount'].toString();
    }

    if (!_types.contains(_type)) {
      _type = _types.first;
    }
  }

  @override
  Widget build(BuildContext context) {
    final particularsForType = _particularsMap[_type] ?? [];

    return AlertDialog(
      title: Text(widget.initialData != null ? 'Edit Item' : 'Add Item'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Type'),
                value: _type,
                items: _types
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _type = val;
                      _particular = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 16),
              if (particularsForType.isNotEmpty)
                DropdownButtonFormField<String>(
                                isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Particular'),
                  value: _particular,
                  items: particularsForType
                      .map((p) => DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (val) => setState(() => _particular = val),
                  validator: (val) => val == null ? 'Required' : null,
                )
              else
                TextFormField(
                  decoration: const InputDecoration(labelText: 'Particular'),
                  initialValue: _particular,
                  onChanged: (val) => _particular = val,
                  validator: (val) =>
                      (val == null || val.isEmpty) ? 'Required' : null,
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _countCtrl,
                      decoration: const InputDecoration(labelText: 'Count'),
                      keyboardType: TextInputType.number,
                      validator: (val) =>
                          (val == null || val.isEmpty) ? 'Required' : null,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: TextFormField(
                      controller: _unitCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Unit (e.g. Nos, Kg)',
                      ),
                      validator: (val) =>
                          (val == null || val.isEmpty) ? 'Required' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountCtrl,
                decoration: const InputDecoration(
                  labelText: 'Balance Due (₹)',
                ),
                keyboardType: TextInputType.number,
                validator: (val) =>
                    (val == null || val.isEmpty) ? 'Required' : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.pop(context, {
                'type': _type,
                'particular': _particular,
                'unit': _unitCtrl.text.trim(),
                'count': double.tryParse(_countCtrl.text) ?? 1.0,
                'amount': double.tryParse(_amountCtrl.text) ?? 0.0,
              });
            }
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}
