import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';

class VehicleMaintenanceDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;
  final int? preselectedVehicleId;

  const VehicleMaintenanceDialog({
    super.key,
    this.initialData,
    this.onSaved,
    this.preselectedVehicleId,
  });

  @override
  State<VehicleMaintenanceDialog> createState() =>
      _VehicleMaintenanceDialogState();
}

class _VehicleMaintenanceDialogState extends State<VehicleMaintenanceDialog> {
  final _coordinator = FormValidationCoordinator();

  int? _vehicleId;
  DateTime _date = DateTime.now();
  String _paymentAccount = '';
  String _paymentAccountType = 'Cash';
  String _status = 'Completed';

  List<Map<String, dynamic>> _vehicles = [];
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
  List<Map<String, dynamic>> _documents = [];
  double _paid = 0.0;

  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    _vehicles = await api.getVehicles();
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
      _vehicleId = widget.initialData!['vehicle_id'];
      _date =
          DateTime.tryParse(
            widget.initialData!['maintenance_date'].toString(),
          ) ??
          DateTime.now();
      _paid = (widget.initialData!['paid_amount'] as num?)?.toDouble() ?? 0.0;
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

      final mId = widget.initialData!['id'];
      final fullData = await api.getVehicleMaintenanceById(mId);
      if (fullData != null && fullData['particulars'] != null) {
        for (var p in fullData['particulars']) {
          _particulars.add({
            'id': p['id'],
            'type': p['type'],
            'particular': p['particular'],
            'description': p['description'],
            'amount': (p['amount'] as num?)?.toDouble() ?? 0.0,
          });
        }
      }
      if (fullData != null && fullData['documents'] != null) {
        for (var d in fullData['documents']) {
          _documents.add({
            'id': d['id'],
            'file_name': d['file_name'],
            'file_path': d['file_path'],
          });
        }
      }
    } else {
      if (widget.preselectedVehicleId != null) {
        _vehicleId = widget.preselectedVehicleId;
      } else if (_vehicles.isNotEmpty) {
        _vehicleId = _vehicles.first['id'];
      }
    }

    setState(() {
      _isLoading = false;
    });
  }

  double get _totalAmount {
    double total = 0.0;
    for (var p in _particulars) {
      total += (p['amount'] as num?)?.toDouble() ?? 0.0;
    }
    return total;
  }

  double get _unpaidAmount {
    return _totalAmount - _paid;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2040),
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  void _addParticular() async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => const ParticularDialog(),
    );
    if (result != null) {
      setState(() {
        _particulars.add(result);
      });
    }
  }

  Future<void> _pickDocument() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null) {
      setState(() {
        _documents.add({
          'file_path': result.first.path!,
          'file_name': result.first.name,
        });
      });
    }
  }

  void _editParticular(int index) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => ParticularDialog(initialData: _particulars[index]),
    );
    if (result != null) {
      setState(() {
        _particulars[index] = result;
      });
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (_vehicleId == null) return;
    if (_paid > _totalAmount) return;

    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final data = {
        'vehicle_id': _vehicleId,
        'maintenance_date': _date.toIso8601String().split('T')[0],
        'total_amount': _totalAmount,
        'paid_amount': _paid,
        'unpaid_amount': _unpaidAmount,
        'payment_account': _paymentAccount,
        'payment_account_type': _paymentAccountType,
        'status': _status,
      };
      if (widget.initialData != null && widget.initialData!['id'] != null) {
        data['id'] = widget.initialData!['id'];
      }

      await api.saveVehicleMaintenance(data, _particulars, _documents);

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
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
    if (_isLoading)
      return const Dialog(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: CircularProgressIndicator(),
        ),
      );

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800, maxHeight: 850),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.build, color: Colors.teal),
                  const SizedBox(width: 12),
                  Text(
                    widget.initialData != null
                        ? 'Edit Vehicle Maintenance'
                        : 'New Vehicle Maintenance',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: Form(
                  key: _coordinator.formKey,
                  autovalidateMode: _coordinator.autovalidateMode,
                  onChanged: _coordinator.onFormChanged,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: AppRequiredLegend(),
                        ),
                        ValidationSummaryBanner(coordinator: _coordinator),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                isExpanded: true,
                                value: _vehicleId,
                                decoration: appInputDecoration(
                                  label: 'Select Vehicle',
                                  required: true,
                                  hintText: 'Choose vehicle',
                                ),
                                items: _vehicles
                                    .map(
                                      (v) => DropdownMenuItem<int>(
                                        value: v['id'],
                                        child: Text(
                                          "${v['vehicle_number']} ${v['vehicle_name'] ?? ''}",
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) =>
                                    setState(() => _vehicleId = val),
                                validator: (v) => AppValidators.requiredDropdown(v, 'Vehicle'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: _pickDate,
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
                        const SizedBox(height: 20),
                        const Text(
                          'Particulars',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const Divider(),
                        _particulars.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'No particulars added.',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _particulars.length,
                                itemBuilder: (ctx, idx) {
                                  final p = _particulars[idx];
                                  return Card(
                                    child: ListTile(
                                      title: Text(
                                        "${p['type']} - ${p['particular'] ?? p['description'] ?? 'Other'}",
                                      ),
                                      subtitle: p['particular'] != null
                                          ? Text(p['description'] ?? '')
                                          : null,
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '${FormatService.currencySymbol}${(p['amount'] as double).toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.edit,
                                              size: 18,
                                            ),
                                            onPressed: () =>
                                                _editParticular(idx),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.delete,
                                              size: 18,
                                              color: Colors.red,
                                            ),
                                            onPressed: () => setState(
                                              () => _particulars.removeAt(idx),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _addParticular,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Particular'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade50,
                          ),
                        ),

                        const SizedBox(height: 20),
                        const Text(
                          'Payment Details',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const Divider(),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Total: ${FormatService.currencySymbol}${_totalAmount.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Expanded(
                              child: TextFormField(
                                initialValue: _paid > 0 ? _paid.toString() : '',
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: appInputDecoration(
                                  label: 'Paid Amount',
                                  hintText: 'Enter paid amount',
                                  prefixText: '${FormatService.currencySymbol} ',
                                ),
                                validator: (v) => AppValidators.numberField(
                                  v,
                                  'Paid Amount',
                                  required: false,
                                  allowZero: true,
                                  max: _totalAmount,
                                ),
                                onChanged: (v) {
                                  setState(() {
                                    _paid = double.tryParse(v) ?? 0.0;
                                  });
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Unpaid: ${FormatService.currencySymbol}${_unpaidAmount.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: _unpaidAmount > 0
                                      ? Colors.red
                                      : Colors.green,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: ContextualLookupDropdown(
                                value: _paymentAccounts.contains(_paymentAccount)
                                    ? _paymentAccount
                                    : null,
                                items: _paymentAccounts,
                                lookupCategory: 'Payment Account',
                                labelText: 'Payment Account',
                                isDense: true,
                                onChanged: (val) =>
                                    setState(() => _paymentAccount = val ?? ''),
                                onRefreshRequested: _loadData,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ContextualLookupDropdown(
                                value: _paymentAccountTypes.contains(_paymentAccountType)
                                    ? _paymentAccountType
                                    : 'Cash',
                                items: _paymentAccountTypes,
                                lookupCategory: 'Payment Account Type',
                                labelText: 'Account Type',
                                isDense: true,
                                onChanged: (val) => setState(
                                  () => _paymentAccountType = val ?? 'Cash',
                                ),
                                onRefreshRequested: _loadData,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 20),
                        const Text(
                          'Documents',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const Divider(),
                        _documents.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'No documents attached.',
                                  style: TextStyle(color: Colors.grey),
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _documents.length,
                                itemBuilder: (ctx, idx) {
                                  final d = _documents[idx];
                                  return ListTile(
                                    leading: const Icon(Icons.attach_file),
                                    title: Text(d['file_name'] ?? 'Document'),
                                    trailing: IconButton(
                                      icon: const Icon(
                                        Icons.delete,
                                        color: Colors.red,
                                      ),
                                      onPressed: () => setState(
                                        () => _documents.removeAt(idx),
                                      ),
                                    ),
                                  );
                                },
                              ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _pickDocument,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('Upload Document'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade50,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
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

class ParticularDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  const ParticularDialog({super.key, this.initialData});
  @override
  State<ParticularDialog> createState() => _ParticularDialogState();
}

class _ParticularDialogState extends State<ParticularDialog> {
  final _coordinator = FormValidationCoordinator();
  String _type = 'Service';
  String? _particular;
  final _descCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();

  @override
  void dispose() {
    _coordinator.dispose();
    _descCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  List<String> _types = [];
  Map<String, List<String>> _particularsMap = {};

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _types = api.getConfigList('Maintenance Type', [
      'Service',
      'Repair',
      'Spare',
      'Tax',
      'Other',
    ]);

    _particularsMap = {
      'Spare': api.getConfigList('Maintenance Particular Spare', [
        'Tyre',
        'Air Filter',
        'Battery',
        'Engine Oil',
        'Brake Pad',
        'Other Spare',
      ]),
      'Service': api.getConfigList('Maintenance Particular Service', [
        'General Service',
        'Oil Service',
        'AC Service',
        'Brake Service',
        'Other Service',
      ]),
      'Repair': api.getConfigList('Maintenance Particular Repair', [
        'Engine Repair',
        'Brake Repair',
        'Electrical Repair',
        'Body Repair',
        'Other Repair',
      ]),
      'Tax': api.getConfigList('Maintenance Particular Tax', [
        'Road Tax',
        'Permit',
        'Registration Tax',
        'Other Tax',
      ]),
    };

    if (widget.initialData != null) {
      _type = widget.initialData!['type'];
      _particular = widget.initialData!['particular'];
      _descCtrl.text = widget.initialData!['description'] ?? '';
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
      title: Text(
        widget.initialData != null ? 'Edit Particular' : 'Add Particular',
      ),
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
                lookupCategory: 'Maintenance Type',
                labelText: 'Type',
                isRequired: true,
                isDense: true,
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _type = val;
                      _particular = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              if (_type != 'Other')
                ContextualLookupDropdown(
                  value: particularsForType.contains(_particular)
                      ? _particular
                      : null,
                  items: particularsForType,
                  lookupCategory: 'Maintenance Particular $_type',
                  labelText: 'Particular',
                  isRequired: true,
                  hintText: 'Select particular',
                  isDense: true,
                  onChanged: (val) => setState(() => _particular = val),
                  validator: (v) => AppValidators.requiredDropdown(v, 'Particular'),
                ),
              if (_type != 'Other') const SizedBox(height: 12),
              TextFormField(
                controller: _descCtrl,
                decoration: appInputDecoration(
                  label: _type == 'Other'
                      ? 'Description'
                      : 'Description (Optional)',
                  required: _type == 'Other',
                  hintText: _type == 'Other' ? 'Enter expense description' : 'Enter notes (optional)',
                ),
                validator: (v) => _type == 'Other'
                    ? AppValidators.requiredText(v, 'Description')
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: appInputDecoration(
                  label: 'Amount',
                  required: true,
                  hintText: 'Enter amount',
                  prefixText: '${FormatService.currencySymbol} ',
                ),
                validator: (v) => AppValidators.numberField(
                  v,
                  'Amount',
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
                'description': _descCtrl.text.trim(),
                'amount': double.tryParse(_amountCtrl.text.trim()) ?? 0.0,
              });
            }
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
