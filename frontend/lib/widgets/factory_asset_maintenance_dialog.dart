import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import 'app_standard_dropdown.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';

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
  final _coordinator = FormValidationCoordinator();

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

  @override
  void dispose() {
    _coordinator.dispose();
    _otherDescCtrl.dispose();
    _otherAmountCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    _assets = await api.getFactoryAssets();
    final pAccounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
    _paymentAccounts = pAccounts.map((e) => e['name'].toString()).toList();
    if (_paymentAccounts.isEmpty) _paymentAccounts = ['Default Bank', 'Cash Desk'];

    final pAccountTypes = await api.getAppConfigurations(category: 'Payment Account Type', status: 'Active');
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
      final initAcc = widget.initialData!['payment_account']?.toString().trim() ?? '';
      if (initAcc.isNotEmpty) {
        if (!_paymentAccounts.contains(initAcc)) _paymentAccounts.insert(0, initAcc);
        _paymentAccount = initAcc;
      }
      final initType = widget.initialData!['payment_account_type']?.toString().trim() ?? '';
      if (initType.isNotEmpty) {
        if (!_paymentAccountTypes.contains(initType)) _paymentAccountTypes.insert(0, initType);
        _paymentAccountType = initType;
      }
      if (widget.initialData!['status'] != null && _statusOptions.contains(widget.initialData!['status'])) {
        _status = widget.initialData!['status'];
      }
      _otherDescCtrl.text = widget.initialData!['other_description'] ?? '';
      final rawOtherAmt = (widget.initialData!['other_amount'] as num?)?.toDouble();
      _otherAmountCtrl.text = (rawOtherAmt != null && rawOtherAmt > 0) ? rawOtherAmt.toString() : '';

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
    if (!await _coordinator.validateAndFocus()) return;
    if (_factoryAssetId == null) return;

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
          key: _coordinator.formKey,
          autovalidateMode: _coordinator.autovalidateMode,
          onChanged: _coordinator.onFormChanged,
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
              const AppRequiredLegend(),
              const SizedBox(height: 8),
              ValidationSummaryBanner(coordinator: _coordinator),
              const Divider(),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: AppStandardDropdown<int>(
                              value: _assets.any((m) => m['id'] == _factoryAssetId)
                                  ? _factoryAssetId
                                  : null,
                              items: _assets.map((m) => m['id'] as int).toList(),
                              labelText: 'Factory Asset',
                              hintText: 'Select Factory Asset',
                              isRequired: true,
                              enabled: widget.initialData == null,
                              itemLabel: (id) {
                                final m = _assets.firstWhere(
                                  (a) => a['id'] == id,
                                  orElse: () => <String, dynamic>{},
                                );
                                return '${m['factory_asset_name'] ?? 'Asset'} - ${m['particulars'] ?? 'No Particular'}';
                              },
                              onChanged: widget.initialData != null
                                  ? null
                                  : (val) {
                                      if (val != null) {
                                        setState(() => _factoryAssetId = val);
                                      }
                                    },
                              validator: (val) => AppValidators.requiredDropdown(val, 'Factory Asset'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: InkWell(
                              onTap: () => _pickDate(context),
                              child: InputDecorator(
                                decoration: appInputDecoration(
                                  label: 'Date',
                                  required: true,
                                  suffixIcon: const Icon(Icons.calendar_today, size: 18),
                                ),
                                child: Text(
                                  FormatService.formatDate(_date),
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
                            child: ContextualLookupDropdown(
                              value: _paymentAccount.isEmpty
                                  ? null
                                  : _paymentAccount,
                              items: _paymentAccounts,
                              lookupCategory: 'Payment Account',
                              labelText: 'Payment Account',
                              onChanged: (val) {
                                if (val != null)
                                  setState(() => _paymentAccount = val);
                              },
                              onRefreshRequested: _loadData,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: ContextualLookupDropdown(
                              value: _paymentAccountType,
                              items: _paymentAccountTypes,
                              lookupCategory: 'Payment Account Type',
                              labelText: 'Payment Type',
                              onChanged: (val) {
                                if (val != null)
                                  setState(() => _paymentAccountType = val);
                              },
                              onRefreshRequested: _loadData,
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
                                      '${p['count']} ${p['unit']} @ ${FormatService.currencySymbol}${(p['amount'] / (p['count'] > 0 ? p['count'] : 1)).toStringAsFixed(2)}',
                                    ),
                                    trailing: Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '${FormatService.currencySymbol}${p['amount']}',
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
                      LayoutBuilder(
                        builder: (ctx, box) {
                          final descField = TextFormField(
                            controller: _otherDescCtrl,
                            decoration: appInputDecoration(
                              label: 'Other Expenses Description',
                              hintText: 'Enter description (optional)',
                            ),
                          );
                          final amtField = TextFormField(
                            controller: _otherAmountCtrl,
                            decoration: appInputDecoration(
                              label: 'Other Amount',
                              hintText: 'Enter amount',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            validator: (v) => AppValidators.numberField(
                              v,
                              'Other Amount',
                              required: false,
                              allowZero: true,
                            ),
                            onChanged: (val) =>
                                setState(() => _paid = _totalAmount),
                          );
                          if (box.maxWidth < 340) {
                            return Column(
                              children: [
                                descField,
                                const SizedBox(height: 12),
                                amtField,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(flex: 2, child: descField),
                              const SizedBox(width: 16),
                              Expanded(child: amtField),
                            ],
                          );
                        },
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
                                '${FormatService.currencySymbol} ${_totalAmount.toStringAsFixed(2)}',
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
  final _coordinator = FormValidationCoordinator();
  String _type = 'Machinery';
  String? _particular;
  final _unitCtrl = TextEditingController(text: 'Nos');
  final _countCtrl = TextEditingController(text: '1');
  final _amountCtrl = TextEditingController();

  @override
  void dispose() {
    _coordinator.dispose();
    _unitCtrl.dispose();
    _countCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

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
        key: _coordinator.formKey,
        autovalidateMode: _coordinator.autovalidateMode,
        onChanged: _coordinator.onFormChanged,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: AppRequiredLegend(),
              ),
              ValidationSummaryBanner(coordinator: _coordinator),
              ContextualLookupDropdown(
                value: _type,
                items: _types,
                lookupCategory: 'Factory Asset Type',
                labelText: 'Type',
                isRequired: true,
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
                ContextualLookupDropdown(
                  value: _particular,
                  items: particularsForType,
                  lookupCategory: 'Factory Asset Particular $_type',
                  labelText: 'Particular',
                  isRequired: true,
                  hintText: 'Select particular',
                  onChanged: (val) => setState(() => _particular = val),
                  validator: (val) => AppValidators.requiredDropdown(val, 'Particular'),
                )
              else
                TextFormField(
                  decoration: appInputDecoration(
                    label: 'Particular',
                    required: true,
                    hintText: 'Enter particular',
                  ),
                  initialValue: _particular,
                  onChanged: (val) => _particular = val,
                  validator: (val) => AppValidators.requiredText(val, 'Particular'),
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _countCtrl,
                      decoration: appInputDecoration(
                        label: 'Count',
                        required: true,
                        hintText: 'Enter count',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (val) => AppValidators.numberField(
                        val,
                        'Count',
                        required: true,
                        allowZero: false,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: TextFormField(
                      controller: _unitCtrl,
                      decoration: appInputDecoration(
                        label: 'Unit',
                        required: true,
                        hintText: 'e.g. Nos, Kg',
                      ),
                      validator: (val) => AppValidators.requiredText(val, 'Unit'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amountCtrl,
                decoration: appInputDecoration(
                  label: 'Balance Due (${FormatService.currencySymbol})',
                  required: true,
                  hintText: 'Enter amount',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (val) => AppValidators.numberField(
                  val,
                  'Balance Due',
                  required: true,
                  allowZero: false,
                ),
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
          onPressed: () async {
            if (await _coordinator.validateAndFocus()) {
              if (!context.mounted) return;
              Navigator.pop(context, {
                'type': _type,
                'particular': _particular,
                'unit': _unitCtrl.text.trim(),
                'count': double.tryParse(_countCtrl.text) ?? 1.0,
                'amount': double.tryParse(_amountCtrl.text) ?? 0.0,
              });
            }
          },
          child: Text(widget.initialData != null ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}
