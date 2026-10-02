import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:open_file/open_file.dart';
import '../services/api_service.dart';
import '../services/spare_parts_catalog.dart';
import 'vehicle_document_dialog.dart';

// ─────────────────────────────────────────────────────────────────────────────
// 1. ADD / EDIT VEHICLE DIALOG
// ─────────────────────────────────────────────────────────────────────────────
class AddEditVehicleDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditVehicleDialog({super.key, this.initialData, this.onSaved});

  @override
  State<AddEditVehicleDialog> createState() => _AddEditVehicleDialogState();
}

class _AddEditVehicleDialogState extends State<AddEditVehicleDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _vNumCtrl;
  late TextEditingController _vNameCtrl;
  late TextEditingController _companyCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _purchaseCostCtrl;
  late TextEditingController _currentKmCtrl;
  late TextEditingController _driverCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _notesCtrl;

  String _vehicleType = 'Lorry';
  String _status = 'Active';
  DateTime? _purchaseDate;
  bool _isSaving = false;
  List<Map<String, dynamic>> _pendingDocuments = [];

  List<String> _vehicleTypes = [];
  List<String> _statusOptions = [];

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _vehicleTypes = api.getConfigList('Vehicle Type', [
      'Lorry',
      'Tractor',
      'Van',
      'Auto',
      'Pickup',
      'Mini Truck',
      'Other',
    ]);
    _statusOptions = api.getConfigList('Status Option', [
      'Active',
      'In Maintenance',
      'Inactive',
    ]);
    if (!_vehicleTypes.contains(_vehicleType))
      _vehicleType = _vehicleTypes.first;
    if (!_statusOptions.contains(_status)) _status = _statusOptions.first;
    final d = widget.initialData ?? {};
    _vNumCtrl = TextEditingController(text: d['vehicle_number'] ?? '');
    _vNameCtrl = TextEditingController(text: d['vehicle_name'] ?? '');
    _companyCtrl = TextEditingController(text: d['company'] ?? '');
    _modelCtrl = TextEditingController(text: d['model'] ?? '');
    _purchaseCostCtrl = TextEditingController(
      text: d['purchase_cost'] != null ? d['purchase_cost'].toString() : '',
    );
    _currentKmCtrl = TextEditingController(
      text: d['current_km'] != null ? d['current_km'].toString() : '0',
    );
    _notesCtrl = TextEditingController(
      text: d['notes'] ?? d['vehicle_notes'] ?? '',
    );

    if (d['vehicle_type'] != null &&
        _vehicleTypes.contains(d['vehicle_type'])) {
      _vehicleType = d['vehicle_type'];
    }
    if (d['status'] != null && _statusOptions.contains(d['status'])) {
      _status = d['status'];
    }

    _purchaseDate = _parseDate(d['purchase_date']);
    if (d['documents'] != null) {
      _pendingDocuments = List<Map<String, dynamic>>.from(d['documents']);
    }
  }

  DateTime? _parseDate(dynamic val) {
    if (val == null || val.toString().trim().isEmpty) return null;
    try {
      return DateTime.parse(val.toString());
    } catch (_) {
      return null;
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  }

  Future<void> _pickDate(
    BuildContext context,
    DateTime? current,
    Function(DateTime) onPicked,
  ) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2040),
    );
    if (picked != null) {
      setState(() => onPicked(picked));
    }
  }

  @override
  void dispose() {
    _vNumCtrl.dispose();
    _vNameCtrl.dispose();
    _companyCtrl.dispose();
    _modelCtrl.dispose();
    _purchaseCostCtrl.dispose();
    _currentKmCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final payload = {
        'vehicle_number': _vNumCtrl.text.trim().toUpperCase(),
        'vehicle_name': _vNameCtrl.text.trim(),
        'vehicle_type': _vehicleType,
        'company': _companyCtrl.text.trim(),
        'model': _modelCtrl.text.trim(),
        'purchase_date': _purchaseDate != null
            ? _purchaseDate!.toIso8601String().split('T')[0]
            : '',
        'purchase_cost': double.tryParse(_purchaseCostCtrl.text.trim()) ?? 0.0,
        'current_km': double.tryParse(_currentKmCtrl.text.trim()) ?? 0.0,
        'status': _status,
        'notes': _notesCtrl.text.trim(),
        'driver': '',
        'location': '',
        'documents': _pendingDocuments,
      };

      if (widget.initialData != null &&
          widget.initialData!['vehicle_id'] != null) {
        await api.updateVehicle(widget.initialData!['vehicle_id'], payload);
      } else if (widget.initialData != null &&
          widget.initialData!['id'] != null) {
        await api.updateVehicle(widget.initialData!['id'], payload);
      } else {
        await api.addVehicle(payload);
      }

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null
                  ? 'Vehicle updated successfully!'
                  : 'Vehicle added successfully!',
            ),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 650, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(
                      Icons.local_shipping_rounded,
                      color: Colors.teal.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit Vehicle' : 'Add New Vehicle',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Basic Details Section
                        const Text(
                          'Basic Information',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.teal,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _vNumCtrl,
                                textCapitalization:
                                    TextCapitalization.characters,
                                decoration: const InputDecoration(
                                  labelText: 'Vehicle Number *',
                                  hintText: 'e.g. TN 30 AB 1234',
                                  prefixIcon: Icon(Icons.pin, size: 20),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _vehicleType,
                                decoration: const InputDecoration(
                                  labelText: 'Vehicle Type',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _vehicleTypes
                                    .map(
                                      (t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(t),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) => setState(
                                  () => _vehicleType = val ?? 'Lorry',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // Vehicle Name field
                        TextFormField(
                          controller: _vNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Vehicle Name',
                            hintText: 'e.g. Mill Lorry 1, Delivery Van',
                            prefixIcon: Icon(Icons.label_outline, size: 20),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _companyCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Make',
                                  hintText: 'e.g. Tata, Mahindra',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _modelCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Model',
                                  hintText: 'e.g. 407, Bolero',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _currentKmCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Current KM',
                                  prefixIcon: Icon(Icons.speed, size: 20),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) {
                                  if (v != null &&
                                      v.trim().isNotEmpty &&
                                      (double.tryParse(v.trim()) ?? -1) < 0) {
                                    return 'Cannot be negative';
                                  }
                                  return null;
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _purchaseCostCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Purchase Price (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) {
                                  if (v != null &&
                                      v.trim().isNotEmpty &&
                                      (double.tryParse(v.trim()) ?? -1) < 0) {
                                    return 'Cannot be negative';
                                  }
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: () => _pickDate(
                                  context,
                                  _purchaseDate,
                                  (dt) => _purchaseDate = dt,
                                ),
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Purchase Date',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    _purchaseDate != null
                                        ? _formatDate(_purchaseDate)
                                        : 'DD-MM-YYYY',
                                    style: TextStyle(
                                      color: _purchaseDate != null
                                          ? Colors.black87
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _status,
                                decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _statusOptions
                                    .map(
                                      (s) => DropdownMenuItem(
                                        value: s,
                                        child: Text(s),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) =>
                                    setState(() => _status = val ?? 'Active'),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 18),
                        ...[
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
                                      widget.initialData?['id'] ??
                                      widget.initialData?['vehicle_id'];
                                  final res = await showDialog(
                                    context: context,
                                    builder: (_) =>
                                        VehicleDocumentDialog(vehicleId: vId),
                                  );
                                  if (res is Map<String, dynamic>) {
                                    setState(() => _pendingDocuments.add(res));
                                  }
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
                          if (_pendingDocuments.isNotEmpty)
                            ...(_pendingDocuments.map((doc) {
                              final expiryStr =
                                  doc['expiry_date']?.toString() ?? '';
                              final now = DateTime.now();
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
                                        style: TextStyle(fontSize: 12),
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
                                        onTap: () =>
                                            OpenFile.open(doc['file_path']),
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
                                            widget.initialData?['id'] ??
                                            widget.initialData?['vehicle_id'];
                                        final res = await showDialog(
                                          context: context,
                                          builder: (_) => VehicleDocumentDialog(
                                            vehicleId: vId,
                                            initialData:
                                                Map<String, dynamic>.from(doc),
                                          ),
                                        );
                                        if (res is Map<String, dynamic>) {
                                          setState(() {
                                            final idx = _pendingDocuments
                                                .indexOf(doc);
                                            if (idx != -1) {
                                              _pendingDocuments[idx] = res;
                                            } else if (doc['id'] != null) {
                                              // Try to match by ID if object reference changed
                                              final i = _pendingDocuments
                                                  .indexWhere(
                                                    (d) => d['id'] == doc['id'],
                                                  );
                                              if (i != -1)
                                                _pendingDocuments[i] = res;
                                            }
                                          });
                                        }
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
                                            content: const Text(
                                              'Are you sure you want to delete this document?',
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
                                        if (confirm == true) {
                                          if (doc['id'] != null) {
                                            final api = Provider.of<ApiService>(
                                              context,
                                              listen: false,
                                            );
                                            await api.deleteVehicleDocument(
                                              doc['id'],
                                            );
                                          }
                                          setState(
                                            () => _pendingDocuments.remove(doc),
                                          );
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
                            }))
                          else
                            const Text(
                              'No documents added yet.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                        ],

                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Additional Notes',
                            hintText: 'Tyre changes, special remarks...',
                            border: OutlineInputBorder(),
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
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text(isEdit ? 'Update Vehicle' : 'Add Vehicle'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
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

// ─────────────────────────────────────────────────────────────────────────────
// 2. ADD / EDIT MACHINE DIALOG
// ─────────────────────────────────────────────────────────────────────────────
class AddEditMachineDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditMachineDialog({super.key, this.initialData, this.onSaved});

  @override
  State<AddEditMachineDialog> createState() => _AddEditMachineDialogState();
}

class _AddEditMachineDialogState extends State<AddEditMachineDialog> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameCtrl;
  late TextEditingController _mNumCtrl;
  late TextEditingController _companyCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _serialCtrl;
  late TextEditingController _purchaseCostCtrl;
  late TextEditingController _operatingHoursCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _notesCtrl;

  String _machineType = 'Defibering Machine';
  String _status = 'Active';
  DateTime? _purchaseDate;
  DateTime? _installationDate;
  bool _isSaving = false;

  List<String> _machineTypes = [];
  List<String> _statusOptions = [];

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _machineTypes = api.getConfigList('Factory Asset Type', [
      'Machinery',
      'Electronics',
      'Others',
    ]);
    _statusOptions = api.getConfigList('Status Option', [
      'Active',
      'In Maintenance',
      'Inactive',
    ]);
    if (!_machineTypes.contains(_machineType))
      _machineType = _machineTypes.first;

    _loadParticulars();
    if (!_statusOptions.contains(_status)) _status = _statusOptions.first;
    final d = widget.initialData ?? {};
    _nameCtrl = TextEditingController(
      text: d['name'] ?? d['machine_name'] ?? '',
    );
    _mNumCtrl = TextEditingController(text: d['machine_number'] ?? '');
    _companyCtrl = TextEditingController(text: d['company'] ?? '');
    _modelCtrl = TextEditingController(text: d['model'] ?? '');
    _serialCtrl = TextEditingController(text: d['serial_number'] ?? '');
    _purchaseCostCtrl = TextEditingController(
      text: d['purchase_cost'] != null ? d['purchase_cost'].toString() : '',
    );
    _operatingHoursCtrl = TextEditingController(
      text: d['current_hours'] != null ? d['current_hours'].toString() : '0',
    );
    _locationCtrl = TextEditingController(text: d['location'] ?? '');
    _notesCtrl = TextEditingController(
      text: d['notes'] ?? d['machine_notes'] ?? '',
    );
    _selectedParticular = d['particulars'];

    if (d['machine_type'] != null &&
        _machineTypes.contains(d['machine_type'])) {
      _machineType = d['machine_type'];
    }
    if (d['status'] != null && _statusOptions.contains(d['status'])) {
      _status = d['status'];
    }

    _purchaseDate = _parseDate(d['purchase_date']);
    _installationDate = _parseDate(d['installation_date']);
  }

  List<String> _particularsList = [];
  String? _selectedParticular;

  void _loadParticulars() {
    final api = Provider.of<ApiService>(context, listen: false);
    String lookupKey = 'Factory Asset Particular ${_machineType}';
    _particularsList = api.getConfigList(lookupKey, []);
    if (_particularsList.isEmpty) {
      if (_machineType == 'Machinery')
        _particularsList = [
          'Spinning Machine 1',
          'Spinning Machine 2',
          'Fiber Extractor',
          '16 ft Screener',
          'Pith Screener',
        ];
      if (_machineType == 'Electronics')
        _particularsList = ['TV', 'Internet', 'Camera'];
      if (_machineType == 'Others')
        _particularsList = ['Pipeline', 'wiring', 'construction', 'compound'];
    }
    if (_selectedParticular != null &&
        !_particularsList.contains(_selectedParticular)) {
      _selectedParticular = null;
    }
    if (_selectedParticular == null && _particularsList.isNotEmpty) {
      _selectedParticular = _particularsList.first;
    }
  }

  DateTime? _parseDate(dynamic val) {
    if (val == null || val.toString().trim().isEmpty) return null;
    try {
      return DateTime.parse(val.toString());
    } catch (_) {
      return null;
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  }

  Future<void> _pickDate(
    BuildContext context,
    DateTime? current,
    Function(DateTime) onPicked,
  ) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2040),
    );
    if (picked != null) {
      setState(() => onPicked(picked));
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _mNumCtrl.dispose();
    _companyCtrl.dispose();
    _modelCtrl.dispose();
    _serialCtrl.dispose();
    _purchaseCostCtrl.dispose();
    _operatingHoursCtrl.dispose();
    _locationCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final payload = {
        'machine_name': _nameCtrl.text.trim(),
        'machine_number': _mNumCtrl.text.trim(),
        'machine_type': _machineType,
        'particulars': _selectedParticular,
        'company': _companyCtrl.text.trim(),
        'model': _modelCtrl.text.trim(),
        'serial_number': _serialCtrl.text.trim(),
        'purchase_date': _purchaseDate != null
            ? _purchaseDate!.toIso8601String().split('T')[0]
            : '',
        'purchase_cost': double.tryParse(_purchaseCostCtrl.text.trim()) ?? 0.0,
        'installation_date': _installationDate != null
            ? _installationDate!.toIso8601String().split('T')[0]
            : '',
        'current_hours':
            double.tryParse(_operatingHoursCtrl.text.trim()) ?? 0.0,
        'status': _status,
        'location': _locationCtrl.text.trim(),
        'notes': _notesCtrl.text.trim(),
      };

      if (widget.initialData != null &&
          widget.initialData!['machine_id'] != null) {
        await api.updateMachine(widget.initialData!['machine_id'], payload);
      } else if (widget.initialData != null &&
          widget.initialData!['id'] != null) {
        await api.updateMachine(widget.initialData!['id'], payload);
      } else {
        await api.addMachine(payload);
      }

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null
                  ? 'Machine updated successfully!'
                  : 'Machine added successfully!',
            ),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 650, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(
                      Icons.precision_manufacturing_rounded,
                      color: Colors.teal.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit Factory Asset' : 'Add New Machine',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Machine Details',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.teal,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Machine Name *',
                                  hintText: 'e.g. Defibering Unit 1',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                controller: _mNumCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Machine Number *',
                                  hintText: 'e.g. MC-001',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _machineType,
                                decoration: const InputDecoration(
                                  labelText: 'Machine Type',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _machineTypes
                                    .map(
                                      (t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(t),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) => setState(
                                  () => _machineType =
                                      val ?? 'Defibering Machine',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _serialCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Serial Number',
                                  hintText: 'e.g. SN-84920',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _companyCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Manufacturer / Make',
                                  hintText: 'e.g. ABC Eng.',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _modelCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Model',
                                  hintText: 'e.g. DF-500',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _operatingHoursCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Operating Hours',
                                  prefixIcon: Icon(Icons.timer, size: 20),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _locationCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Location / Shed',
                                  hintText: 'e.g. Mill 1 - Shed A',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _purchaseCostCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Purchase Price (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                initialValue: _status,
                                decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _statusOptions
                                    .map(
                                      (s) => DropdownMenuItem(
                                        value: s,
                                        child: Text(s),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) =>
                                    setState(() => _status = val ?? 'Active'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => _pickDate(
                                  context,
                                  _purchaseDate,
                                  (dt) => _purchaseDate = dt,
                                ),
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Purchase Date',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    _purchaseDate != null
                                        ? _formatDate(_purchaseDate)
                                        : 'DD-MM-YYYY',
                                    style: TextStyle(
                                      color: _purchaseDate != null
                                          ? Colors.black87
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: () => _pickDate(
                                  context,
                                  _installationDate,
                                  (dt) => _installationDate = dt,
                                ),
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Installation Date',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    _installationDate != null
                                        ? _formatDate(_installationDate)
                                        : 'DD-MM-YYYY',
                                    style: TextStyle(
                                      color: _installationDate != null
                                          ? Colors.black87
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Specifications & Notes',
                            hintText:
                                'Motor HP, warranty details, bearing size...',
                            border: OutlineInputBorder(),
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
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text(
                      isEdit ? 'Update Machine' : 'Add Factory Asset',
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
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

// ─────────────────────────────────────────────────────────────────────────────
// 3. ADD / EDIT ASSET EXPENSE DIALOG (Auto: Parts + Labour = Total)
// ─────────────────────────────────────────────────────────────────────────────
class AddEditAssetExpenseDialog extends StatefulWidget {
  final int? preselectedAssetId;
  final String? preselectedAssetType;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditAssetExpenseDialog({
    super.key,
    this.preselectedAssetId,
    this.preselectedAssetType,
    this.initialData,
    this.onSaved,
  });

  @override
  State<AddEditAssetExpenseDialog> createState() =>
      _AddEditAssetExpenseDialogState();
}

class _AddEditAssetExpenseDialogState extends State<AddEditAssetExpenseDialog> {
  List<String> _sparePartUnits = [];
  final _formKey = GlobalKey<FormState>();

  int? _selectedAssetId;
  String? _selectedAssetType;
  String? _currentAssetTypeDetail;

  late TextEditingController _descCtrl;
  late TextEditingController _vendorCtrl;
  late TextEditingController _billNumCtrl;
  late TextEditingController _notesCtrl;

  late TextEditingController _baseCostCtrl;
  late TextEditingController _labourCostCtrl;
  late TextEditingController _serviceChargesCtrl;
  late TextEditingController _transportationCostCtrl;
  late TextEditingController _otherChargesCtrl;
  late TextEditingController _otherDetailsCtrl;
  late TextEditingController _discountCtrl;
  late TextEditingController _taxCtrl;
  late TextEditingController _totalCostCtrl;
  late TextEditingController _paidAmountCtrl;
  late TextEditingController _pendingAmountCtrl;
  late TextEditingController _customPartCtrl;

  String _unit = 'Piece';
  String _expenseType = 'Spare Parts';
  String _paymentMethod = 'Cash';
  DateTime _expenseDate = DateTime.now();
  String? _billPhotoPath;
  bool _isSaving = false;
  List<Map<String, dynamic>> _assets = [];

  final List<_MaintenanceSparePartRow> _partsRows = [];

  // DB-backed spare part master data (falls back to catalog if empty)
  List<String> _dbCategories = [];
  Map<String, List<String>> _dbPartsCache = {};
  bool _dbCategoriesLoaded = false;

  List<String> _vehicleExpenseTypes = [];

  List<String> _machineExpenseTypes = [];

  List<String> _paymentMethods = [];

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _sparePartUnits = api.getConfigList('Unit of Measurement', [
      'Piece',
      'Nos',
      'Set',
      'Pair',
      'Litre',
      'Kg',
      'Meter',
      'Box',
      'Pack',
      'Roll',
      'Other',
    ]);
    _vehicleExpenseTypes = api.getConfigList('Vehicle Expense Type', [
      'Fuel',
      'Service',
      'Repair',
      'Other',
    ]);
    _machineExpenseTypes = api.getConfigList('Machine Expense Type', [
      'Service',
      'Repair',
      'Other',
    ]);
    _paymentMethods = api.getConfigList('Payment Method', [
      'Cash',
      'Bank Transfer',
      'UPI',
      'Cheque',
      'Credit',
    ]);
    if (!_paymentMethods.contains(_paymentMethod))
      _paymentMethod = _paymentMethods.first;
    final d = widget.initialData ?? {};
    _selectedAssetId = widget.preselectedAssetId ?? d['asset_id'];
    _selectedAssetType = widget.preselectedAssetType ?? d['asset_type'];

    _descCtrl = TextEditingController(text: d['description'] ?? '');
    _baseCostCtrl = TextEditingController(
      text: (d['base_cost'] ?? 0.0) > 0 ? d['base_cost'].toString() : '',
    );
    _labourCostCtrl = TextEditingController(
      text: (d['labour_cost'] ?? 0.0) > 0 ? d['labour_cost'].toString() : '',
    );
    _serviceChargesCtrl = TextEditingController(
      text: (d['service_charges'] ?? 0.0) > 0
          ? d['service_charges'].toString()
          : '',
    );
    _transportationCostCtrl = TextEditingController(
      text: (d['transportation_cost'] ?? 0.0) > 0
          ? d['transportation_cost'].toString()
          : '',
    );
    _otherChargesCtrl = TextEditingController(
      text: (d['other_charges'] ?? 0.0) > 0
          ? d['other_charges'].toString()
          : '',
    );
    _otherDetailsCtrl = TextEditingController(text: d['other_details'] ?? '');
    _discountCtrl = TextEditingController(
      text: (d['discount'] ?? 0.0) > 0 ? d['discount'].toString() : '',
    );
    _taxCtrl = TextEditingController(
      text: (d['tax_amount'] ?? 0.0) > 0 ? d['tax_amount'].toString() : '',
    );
    _totalCostCtrl = TextEditingController(
      text: (d['total_amount'] ?? 0.0) > 0 ? d['total_amount'].toString() : '',
    );
    _paidAmountCtrl = TextEditingController(
      text: (d['paid_amount'] ?? 0.0) > 0 ? d['paid_amount'].toString() : '',
    );
    _pendingAmountCtrl = TextEditingController(
      text: (d['pending_amount'] ?? 0.0) > 0
          ? d['pending_amount'].toString()
          : '',
    );

    _vendorCtrl = TextEditingController(text: d['vendor'] ?? '');
    _billNumCtrl = TextEditingController(text: d['bill_number'] ?? '');
    _notesCtrl = TextEditingController(text: d['notes'] ?? '');
    _customPartCtrl = TextEditingController(
      text: d['custom_spare_part_name'] ?? '',
    );
    _billPhotoPath = d['bill_photo_path'];

    if (d['expense_type'] != null) {
      _expenseType = d['expense_type'];
    }
    if (d['payment_method'] != null &&
        _paymentMethods.contains(d['payment_method'])) {
      _paymentMethod = d['payment_method'];
    }
    if (d['expense_date'] != null) {
      try {
        _expenseDate = DateTime.parse(d['expense_date'].toString());
      } catch (_) {}
    }

    _baseCostCtrl.addListener(_updateTotalCost);
    _labourCostCtrl.addListener(_updateTotalCost);
    _serviceChargesCtrl.addListener(_updateTotalCost);
    _transportationCostCtrl.addListener(_updateTotalCost);
    _otherChargesCtrl.addListener(_updateTotalCost);
    _discountCtrl.addListener(_updateTotalCost);
    _taxCtrl.addListener(_updateTotalCost);
    _paidAmountCtrl.addListener(_updateTotalCost);

    _loadAssets();
    _loadDbCategories();
  }

  Future<void> _loadDbCategories() async {
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final cats = await api.getActiveCategoryNames(
        assetType:
            _selectedAssetType ?? widget.preselectedAssetType ?? 'VEHICLE',
      );
      if (mounted) {
        setState(() {
          _dbCategories = cats;
          _dbCategoriesLoaded = true;
        });
        // Pre-load parts for currently selected category
      }
    } catch (_) {
      if (mounted) setState(() => _dbCategoriesLoaded = true);
    }
  }

  Future<void> _loadDbPartsForCategory(String categoryName) async {
    if (_dbPartsCache.containsKey(categoryName)) return;
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final parts = await api.getActiveSparePartNames(
        assetType:
            _selectedAssetType ?? widget.preselectedAssetType ?? 'VEHICLE',
        categoryName: categoryName,
      );
      if (mounted) {
        setState(() {
          _dbPartsCache[categoryName] = [...parts, 'Others'];
        });
      }
    } catch (_) {}
  }

  List<String> _getEffectiveCategories() {
    final api = Provider.of<ApiService>(context, listen: false);
    final isVehicle = _selectedAssetType == 'VEHICLE';
    return isVehicle
        ? api.getConfigList(
            'Vehicle Spare Part Category',
            SparePartsCatalog.getVehicleCategories(_currentAssetTypeDetail),
          )
        : api.getConfigList(
            'Machine Spare Part Category',
            SparePartsCatalog.getMachineCategories(_currentAssetTypeDetail),
          );
  }

  List<String> _getEffectiveParts(String category) {
    final api = Provider.of<ApiService>(context, listen: false);
    final isVehicle = _selectedAssetType == 'VEHICLE';
    return isVehicle
        ? api.getConfigList(
            'Vehicle Spare Part Name',
            SparePartsCatalog.getVehicleParts(
              _currentAssetTypeDetail,
              category,
            ),
          )
        : api.getConfigList(
            'Machine Spare Part Name',
            SparePartsCatalog.getMachineParts(
              _currentAssetTypeDetail,
              category,
            ),
          );
  }

  void _updateTotalCost() {
    final baseCost = double.tryParse(_baseCostCtrl.text.trim()) ?? 0.0;
    final labour = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
    final service = double.tryParse(_serviceChargesCtrl.text.trim()) ?? 0.0;
    final transport =
        double.tryParse(_transportationCostCtrl.text.trim()) ?? 0.0;
    final other = double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0;
    final discount = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final tax = double.tryParse(_taxCtrl.text.trim()) ?? 0.0;

    final subtotal = baseCost + labour + service + transport + other;
    final total = (subtotal - discount) + tax;

    if (total > 0 || subtotal > 0) {
      _totalCostCtrl.text = total.toStringAsFixed(2);
    } else {
      _totalCostCtrl.text = '';
    }

    final paid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final pending = total - paid;

    if (total > 0 && paid >= 0) {
      _pendingAmountCtrl.text = pending > 0
          ? pending.toStringAsFixed(2)
          : '0.00';
    } else {
      _pendingAmountCtrl.text = '';
    }
  }

  void _onQtyOrPriceChanged() {
    // Stubbed out, replaced by dynamic structure
  }

  Future<void> _loadAssets() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final list = await api.getAllAssetsList();
    final units = api.getConfigList('Spare Part Unit', [
      'Piece',
      'Nos',
      'Set',
      'Pair',
      'Litre',
      'Kg',
      'Meter',
      'Box',
      'Pack',
      'Roll',
      'Other',
    ]);
    if (units.isNotEmpty) {
      if (mounted) setState(() => _sparePartUnits = units);
    }

    if (mounted) {
      setState(() {
        if (widget.preselectedAssetType != null) {
          _assets = list
              .where(
                (a) =>
                    a['asset_type']?.toString().toUpperCase() ==
                    widget.preselectedAssetType!.toUpperCase(),
              )
              .toList();
          _selectedAssetType = widget.preselectedAssetType;
        } else {
          _assets = list;
        }

        if (_selectedAssetId == null && _assets.isNotEmpty) {
          _selectedAssetId = _assets.first['id'] as int?;
          _selectedAssetType = _assets.first['asset_type'];
          _syncAssetDetailType(_assets.first);
        } else if (_selectedAssetId != null) {
          final found = _assets.firstWhere(
            (a) => a['id'] == _selectedAssetId,
            orElse: () => {},
          );
          if (found.isNotEmpty) {
            _selectedAssetType = found['asset_type'];
            _syncAssetDetailType(found);
          }
        }
      });
    }
  }

  void _syncAssetDetailType(Map<String, dynamic> asset) {
    final isVehicle = asset['asset_type'] == 'VEHICLE';
    final rawDetail =
        asset['detail_type'] ??
        (isVehicle ? asset['vehicle_type'] : asset['machine_type']);
    if (isVehicle) {
      _currentAssetTypeDetail = SparePartsCatalog.normalizeVehicleType(
        rawDetail,
      );
    } else {
      _currentAssetTypeDetail = SparePartsCatalog.normalizeMachineType(
        rawDetail,
      );
    }
    // Reset DB cache when asset type changes
    _dbCategories = [];
    _dbPartsCache = {};
    _dbCategoriesLoaded = false;
    _loadDbCategories();
    _ensureValidCategoryAndPart();
  }

  void _ensureValidCategoryAndPart() {
    // Legacy single-part code removed; replaced by _partsRows.
  }

  @override
  void dispose() {
    _baseCostCtrl.removeListener(_updateTotalCost);
    _labourCostCtrl.removeListener(_updateTotalCost);
    _serviceChargesCtrl.removeListener(_updateTotalCost);
    _transportationCostCtrl.removeListener(_updateTotalCost);
    _otherChargesCtrl.removeListener(_updateTotalCost);
    _discountCtrl.removeListener(_updateTotalCost);
    _taxCtrl.removeListener(_updateTotalCost);
    _paidAmountCtrl.removeListener(_updateTotalCost);

    _descCtrl.dispose();
    _baseCostCtrl.dispose();
    _labourCostCtrl.dispose();
    _serviceChargesCtrl.dispose();
    _transportationCostCtrl.dispose();
    _otherChargesCtrl.dispose();
    _otherDetailsCtrl.dispose();
    _discountCtrl.dispose();
    _taxCtrl.dispose();
    _totalCostCtrl.dispose();
    _paidAmountCtrl.dispose();
    _pendingAmountCtrl.dispose();
    _vendorCtrl.dispose();
    _billNumCtrl.dispose();
    _notesCtrl.dispose();
    _customPartCtrl.dispose();
    super.dispose();
  }

  void _addNewPartRow() {
    final categories = _getEffectiveCategories();
    final cat = categories.isNotEmpty ? categories.first : 'General';
    final parts = _getEffectiveParts(cat);
    final part = parts.isNotEmpty ? parts.first : 'Others';

    final row = _MaintenanceSparePartRow(
      category: cat,
      sparePart: part,
      qty: '1',
      unitPrice: '0',
    );
    row.qtyCtrl.addListener(_recalcPartsTotal);
    row.unitPriceCtrl.addListener(_recalcPartsTotal);

    setState(() {
      _partsRows.add(row);
    });
    // Pre-load parts for the new row's category
    _loadDbPartsForCategory(cat);
    _recalcPartsTotal();
  }

  void _removePartRow(int index) {
    setState(() {
      final r = _partsRows.removeAt(index);
      r.dispose();
    });
    _recalcPartsTotal();
  }

  void _recalcPartsTotal() {
    if (_partsRows.isNotEmpty) {
      double totalParts = 0.0;
      for (var r in _partsRows) {
        totalParts += r.total;
      }
      setState(() {
        _baseCostCtrl.text = totalParts.toStringAsFixed(2);
      });
      _updateTotalCost();
    }
  }

  Future<void> _pickReceiptPhoto() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );
    if (xfile != null) {
      setState(() => _billPhotoPath = xfile.path);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssetId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select an asset!')));
      return;
    }

    if (_expenseType == 'Spare Parts') {
      if (_partsRows.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please add at least one spare part!')),
        );
        return;
      }
      for (int i = 0; i < _partsRows.length; i++) {
        final r = _partsRows[i];
        if (r.category.isEmpty || r.sparePart.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Select Category and Part for Row #${i + 1}!'),
            ),
          );
          return;
        }
        if (r.sparePart == 'Others' && r.customNameCtrl.text.trim().isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Custom Name required for Row #${i + 1}!')),
          );
          return;
        }
        if (r.quantity <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Quantity must be > 0 for Row #${i + 1}!')),
          );
          return;
        }
        if (r.unitPrice < 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Unit Price cannot be negative for Row #${i + 1}!'),
            ),
          );
          return;
        }
      }
    }

    final double amount = double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Amount must be greater than 0!')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);

      String description = _descCtrl.text.trim();
      if (_expenseType == 'Spare Parts' &&
          description.isEmpty &&
          _partsRows.isNotEmpty) {
        final firstPart = _partsRows.first;
        final partName = firstPart.sparePart == 'Others'
            ? firstPart.customNameCtrl.text.trim()
            : firstPart.sparePart;
        description =
            'Spare Parts: $partName' +
            (_partsRows.length > 1 ? ' + ${_partsRows.length - 1} more' : '');
      }

      final partsPayload = _partsRows
          .map(
            (r) => {
              'category': r.category,
              'spare_part': r.sparePart,
              'custom_part_name': r.sparePart == 'Others'
                  ? r.customNameCtrl.text.trim()
                  : null,
              'unit': r.unit,
              'quantity': r.quantity,
              'unit_price': r.unitPrice,
              'total_cost': r.total,
            },
          )
          .toList();

      final payload = {
        'asset_id': _selectedAssetId,
        'parts': _expenseType == 'Spare Parts' ? partsPayload : [],
        'expense_date': _expenseDate.toIso8601String().split('T')[0],
        'expense_type': _expenseType,
        'description': description,
        'base_cost': double.tryParse(_baseCostCtrl.text.trim()) ?? 0.0,
        'labour_cost': double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0,
        'service_charges':
            double.tryParse(_serviceChargesCtrl.text.trim()) ?? 0.0,
        'transportation_cost':
            double.tryParse(_transportationCostCtrl.text.trim()) ?? 0.0,
        'other_charges': double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0,
        'other_details': _otherDetailsCtrl.text.trim(),
        'discount': double.tryParse(_discountCtrl.text.trim()) ?? 0.0,
        'tax_amount': double.tryParse(_taxCtrl.text.trim()) ?? 0.0,
        'total_amount': double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0,
        'paid_amount': double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0,
        'pending_amount':
            double.tryParse(_pendingAmountCtrl.text.trim()) ?? 0.0,
        'payment_status':
            (double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0) >=
                    (double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0) &&
                (double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0) > 0
            ? 'Paid'
            : ((double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0) > 0
                  ? 'Partially Paid'
                  : 'Unpaid'),
        'amount': amount,
        'vendor': _vendorCtrl.text.trim(),
        'bill_number': _billNumCtrl.text.trim(),
        'payment_method': _paymentMethod,
        'bill_photo_path': _billPhotoPath,
        'notes': _notesCtrl.text.trim(),
      };

      if (widget.initialData == null) {
        await api.addAssetExpense(payload);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense added successfully')),
        );
      } else {
        await api.updateAssetExpense(widget.initialData!['id'], payload);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense updated successfully')),
        );
      }
      Navigator.pop(context, true);
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    final isVehicle = _selectedAssetType == 'VEHICLE';
    final typeOptions = isVehicle ? _vehicleExpenseTypes : _machineExpenseTypes;
    if (!typeOptions.contains(_expenseType)) {
      _expenseType = typeOptions.first;
    }

    final categories = _getEffectiveCategories();

    final selectedAsset = _assets.firstWhere(
      (a) => a['id'] == _selectedAssetId,
      orElse: () => {},
    );

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 820),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(
                      _expenseType == 'Spare Parts'
                          ? Icons.settings_suggest_rounded
                          : Icons.attach_money_rounded,
                      color: Colors.teal.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEdit
                              ? (isVehicle
                                    ? 'Edit Vehicle Expense'
                                    : 'Edit Factory Asset Expense')
                              : (isVehicle
                                    ? 'Add Vehicle Expense'
                                    : 'Add Factory Asset Expense'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (_expenseType == 'Spare Parts')
                          Text(
                            'Flow: ${isVehicle ? "Vehicle" : "Machine"} → Type → Category → Spare Part',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.teal.shade700,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Asset Selector
                        if (widget.preselectedAssetId == null) ...[
                          DropdownButtonFormField<int>(
                            isExpanded: true,
                            value: _selectedAssetId,
                            decoration: const InputDecoration(
                              labelText: 'Select Asset *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: _assets.map((a) {
                              final typeIcon = a['asset_type'] == 'VEHICLE'
                                  ? '🚚 '
                                  : '⚙️ ';
                              final label =
                                  '$typeIcon${a['identifier'] ?? a['name']} (${a['company'] ?? ''})';
                              return DropdownMenuItem<int>(
                                value: a['id'] as int,
                                child: Text(label),
                              );
                            }).toList(),
                            onChanged: (val) {
                              setState(() {
                                _selectedAssetId = val;
                                final a = _assets.firstWhere(
                                  (x) => x['id'] == val,
                                  orElse: () => {},
                                );
                                if (a.isNotEmpty) {
                                  _selectedAssetType = a['asset_type'];
                                  _syncAssetDetailType(a);
                                }
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                        ] else if (selectedAsset.isNotEmpty) ...[
                          // Read-only Asset Summary Banner
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.teal.shade200),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isVehicle
                                      ? Icons.directions_car
                                      : Icons.precision_manufacturing,
                                  color: Colors.teal.shade800,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${selectedAsset['identifier'] ?? selectedAsset['name']} • Type: ${_currentAssetTypeDetail ?? 'Standard'}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Colors.teal.shade900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Date & Expense Type Row
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  final p = await showDatePicker(
                                    context: context,
                                    initialDate: _expenseDate,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2040),
                                  );
                                  if (p != null)
                                    setState(() => _expenseDate = p);
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Date *',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    '${_expenseDate.day.toString().padLeft(2, '0')}-${_expenseDate.month.toString().padLeft(2, '0')}-${_expenseDate.year}',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _expenseType,
                                decoration: const InputDecoration(
                                  labelText: 'Expense Type *',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: typeOptions
                                    .map(
                                      (t) => DropdownMenuItem(
                                        value: t,
                                        child: Text(t),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  setState(() {
                                    _expenseType = val ?? 'Spare Parts';
                                    if (_expenseType == 'Spare Parts') {
                                      _ensureValidCategoryAndPart();
                                      _onQtyOrPriceChanged();
                                    }
                                  });
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // ── SPARE PARTS SPECIFIC SECTION ──
                        if (_expenseType == 'Spare Parts') ...[
                          // ── SPARE PARTS USED SECTION (Multi-Spare-Parts Support) ──
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.teal.shade200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.inventory_2_outlined,
                                      size: 18,
                                      color: Colors.teal.shade800,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Spare Parts Used (${_partsRows.length})',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: Colors.teal.shade900,
                                        ),
                                      ),
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: _addNewPartRow,
                                      icon: const Icon(Icons.add, size: 16),
                                      label: const Text('Add Spare Part'),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.teal.shade600,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        textStyle: const TextStyle(
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                if (_partsRows.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      'No spare parts added. Click "+ Add Spare Part" if parts were replaced during this maintenance.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  )
                                else
                                  ListView.separated(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount: _partsRows.length,
                                    separatorBuilder: (_, idx) =>
                                        const Divider(height: 18),
                                    itemBuilder: (ctx, idx) {
                                      final row = _partsRows[idx];
                                      final curCategory =
                                          categories.contains(row.category)
                                          ? row.category
                                          : (categories.isNotEmpty
                                                ? categories.first
                                                : 'General');
                                      final availableParts = _getEffectiveParts(
                                        curCategory,
                                      );
                                      final curPart =
                                          availableParts.contains(row.sparePart)
                                          ? row.sparePart
                                          : (availableParts.isNotEmpty
                                                ? availableParts.first
                                                : 'Others');

                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Text(
                                                'Part #${idx + 1}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: Colors.teal.shade800,
                                                ),
                                              ),
                                              const Spacer(),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.delete_outline,
                                                  size: 18,
                                                  color: Colors.red,
                                                ),
                                                tooltip: 'Remove Part',
                                                onPressed: () =>
                                                    _removePartRow(idx),
                                              ),
                                            ],
                                          ),
                                          Row(
                                            children: [
                                              Expanded(
                                                flex: 2,
                                                child: DropdownButtonFormField<String>(
                                                  value: curCategory,
                                                  isExpanded: true,
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText: 'Category *',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                  items: categories
                                                      .map(
                                                        (c) => DropdownMenuItem(
                                                          value: c,
                                                          child: Text(
                                                            c,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                        ),
                                                      )
                                                      .toList(),
                                                  onChanged: (val) {
                                                    setState(() {
                                                      row.category =
                                                          val ?? curCategory;
                                                      final newP =
                                                          _getEffectiveParts(
                                                            row.category,
                                                          );
                                                      row.sparePart =
                                                          newP.isNotEmpty
                                                          ? newP.first
                                                          : 'Others';
                                                    });
                                                    if (val != null)
                                                      _loadDbPartsForCategory(
                                                        val,
                                                      );
                                                  },
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                flex: 3,
                                                child: DropdownButtonFormField<String>(
                                                  value: curPart,
                                                  isExpanded: true,
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText:
                                                            'Spare Part *',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                  items: availableParts
                                                      .map(
                                                        (p) => DropdownMenuItem(
                                                          value: p,
                                                          child: Text(
                                                            p,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                        ),
                                                      )
                                                      .toList(),
                                                  onChanged: (val) => setState(
                                                    () => row.sparePart =
                                                        val ?? curPart,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (row.sparePart == 'Others') ...[
                                            const SizedBox(height: 8),
                                            TextFormField(
                                              controller: row.customNameCtrl,
                                              decoration: const InputDecoration(
                                                labelText:
                                                    'Custom Spare Part Name *',
                                                hintText:
                                                    'Enter custom spare part name',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 8),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  value:
                                                      row.unit.isNotEmpty &&
                                                          _sparePartUnits
                                                              .contains(
                                                                row.unit,
                                                              )
                                                      ? row.unit
                                                      : (_sparePartUnits
                                                                .isNotEmpty
                                                            ? _sparePartUnits
                                                                  .first
                                                            : 'Piece'),
                                                  isExpanded: true,
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText: 'Unit *',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                  items: _sparePartUnits
                                                      .map(
                                                        (u) =>
                                                            DropdownMenuItem<
                                                              String
                                                            >(
                                                              value: u,
                                                              child: Text(
                                                                u,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                              ),
                                                            ),
                                                      )
                                                      .toList(),
                                                  onChanged: (val) => setState(
                                                    () => row.unit =
                                                        val ?? row.unit,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: TextFormField(
                                                  controller: row.qtyCtrl,
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText: 'Qty *',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: TextFormField(
                                                  controller: row.unitPriceCtrl,
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText:
                                                            'Unit Price (₹) *',
                                                        prefixText: '₹ ',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: InputDecorator(
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText: 'Total Cost',
                                                        prefixText: '₹ ',
                                                        border:
                                                            OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                  child: Text(
                                                    row.total.toStringAsFixed(
                                                      2,
                                                    ),
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color:
                                                          Colors.teal.shade800,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                        // Standard Non-Spare-Part Expense Breakdown
                        TextFormField(
                          controller: _descCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Description / Work Details *',
                            hintText:
                                'e.g. Engine Overhaul, Oil Filter replacement',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Required'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Cost Breakdown',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.teal,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _baseCostCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Base Cost / Material Cost (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _labourCostCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Labour Cost (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _serviceChargesCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Service Charges (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _transportationCostCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Transportation / Delivery (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _otherChargesCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Other Charges (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _otherDetailsCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Other Details',
                                  hintText: 'Additional cost information...',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _discountCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Discount (₹)',
                                        prefixText: '₹ ',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _taxCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Tax / GST (₹)',
                                        prefixText: '₹ ',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              const Divider(),
                              const SizedBox(height: 16),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Total Cost Display
                        TextFormField(
                          controller: _totalCostCtrl,
                          readOnly: true,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Total Cost (₹)',
                            prefixText: '₹ ',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            fillColor: Colors.grey.shade100,
                            filled: true,
                          ),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Colors.teal.shade900,
                          ),
                          validator: (v) =>
                              (v == null ||
                                  double.tryParse(v) == null ||
                                  double.parse(v) <= 0)
                              ? 'Enter valid positive amount'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _paidAmountCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Paid Amount (₹)',
                                  prefixText: '₹ ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _pendingAmountCtrl,
                                readOnly: true,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Pending Amount (₹)',
                                  prefixText: '₹ ',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  fillColor: Colors.red.shade50,
                                  filled: true,
                                ),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Vendor & Bill Number
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _vendorCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Vendor / Supplier',
                                  hintText: 'e.g. ABC Auto Spares',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _billNumCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Bill / Invoice Number',
                                  hintText: 'e.g. INV-2045',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Payment Method & Photo Upload
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _paymentMethod,
                                decoration: const InputDecoration(
                                  labelText: 'Payment Method',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _paymentMethods
                                    .map(
                                      (m) => DropdownMenuItem(
                                        value: m,
                                        child: Text(m),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) => setState(
                                  () => _paymentMethod = val ?? 'Cash',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _pickReceiptPhoto,
                                icon: Icon(
                                  _billPhotoPath != null
                                      ? Icons.check_circle
                                      : Icons.upload_file,
                                  color: _billPhotoPath != null
                                      ? Colors.green
                                      : Colors.teal,
                                ),
                                label: Text(
                                  _billPhotoPath != null
                                      ? p.basename(_billPhotoPath!)
                                      : 'Upload Bill Photo',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _billPhotoPath != null
                                        ? Colors.green.shade800
                                        : Colors.teal.shade800,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_billPhotoPath != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Attached: ${p.basename(_billPhotoPath!)}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.cancel,
                                  size: 16,
                                  color: Colors.red,
                                ),
                                onPressed: () =>
                                    setState(() => _billPhotoPath = null),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),

                        TextFormField(
                          controller: _notesCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Remarks / Notes',
                            border: OutlineInputBorder(),
                            isDense: true,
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
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text(isEdit ? 'Update Expense' : 'Save Expense'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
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

// ─────────────────────────────────────────────────────────────────────────────
// 4. ADD / EDIT ASSET MAINTENANCE DIALOG (Type-Based Spare Parts & Multi-Parts)
// ─────────────────────────────────────────────────────────────────────────────
class _MaintenanceSparePartRow {
  String category;
  String sparePart;
  String unit;
  TextEditingController customNameCtrl;
  TextEditingController qtyCtrl;
  TextEditingController unitPriceCtrl;

  _MaintenanceSparePartRow({
    required this.category,
    required this.sparePart,
    this.unit = 'Piece',
    String customName = '',
    String qty = '1',
    String unitPrice = '0',
  }) : customNameCtrl = TextEditingController(text: customName),
       qtyCtrl = TextEditingController(text: qty),
       unitPriceCtrl = TextEditingController(text: unitPrice);

  double get quantity => double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
  double get unitPrice => double.tryParse(unitPriceCtrl.text.trim()) ?? 0.0;
  double get total =>
      (quantity > 0 && unitPrice >= 0) ? (quantity * unitPrice) : 0.0;

  void dispose() {
    customNameCtrl.dispose();
    qtyCtrl.dispose();
    unitPriceCtrl.dispose();
  }
}

class AddEditAssetMaintenanceDialog extends StatefulWidget {
  final int? preselectedAssetId;
  final String? preselectedAssetType;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditAssetMaintenanceDialog({
    super.key,
    this.preselectedAssetId,
    this.preselectedAssetType,
    this.initialData,
    this.onSaved,
  });

  @override
  State<AddEditAssetMaintenanceDialog> createState() =>
      _AddEditAssetMaintenanceDialogState();
}

class _AddEditAssetMaintenanceDialogState
    extends State<AddEditAssetMaintenanceDialog> {
  List<String> _sparePartUnits = [];
  final _formKey = GlobalKey<FormState>();

  int? _selectedAssetId;
  String? _selectedAssetType;
  String? _currentAssetTypeDetail;

  late TextEditingController _typeCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _partsCostCtrl;
  late TextEditingController _labourCostCtrl;
  late TextEditingController _costCtrl;
  late TextEditingController _nextKmCtrl;
  late TextEditingController _nextHoursCtrl;
  late TextEditingController _notesCtrl;
  late TextEditingController _vendorCtrl;
  late TextEditingController _billNumCtrl;

  DateTime _maintDate = DateTime.now();
  DateTime? _nextDueDate;
  String _status = 'Scheduled';
  String? _invoicePhotoPath;
  bool _isSaving = false;
  List<Map<String, dynamic>> _assets = [];

  List<String> _maintenanceTypes = [];

  List<String> _statusOptions = [];

  final List<_MaintenanceSparePartRow> _partsRows = [];

  // DB-backed spare part master data (falls back to catalog if empty)
  List<String> _dbCategories = [];
  Map<String, List<String>> _dbPartsCache = {};
  bool _dbCategoriesLoaded = false;

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _sparePartUnits = api.getConfigList('Unit of Measurement', [
      'Piece',
      'Nos',
      'Set',
      'Pair',
      'Litre',
      'Kg',
      'Meter',
      'Box',
      'Pack',
      'Roll',
      'Other',
    ]);
    final initialAssetType = widget.preselectedAssetType ?? 'VEHICLE';
    _maintenanceTypes = api.getConfigList(
      initialAssetType == 'VEHICLE'
          ? 'Vehicle Maintenance Type'
          : 'Machine Maintenance Type',
      ['Preventive', 'Corrective', 'Breakdown', 'Inspection'],
    );
    _statusOptions = api.getConfigList('Maintenance Status', [
      'Scheduled',
      'Due Soon',
      'Overdue',
      'Completed',
    ]);

    final d = widget.initialData ?? {};
    _selectedAssetId = widget.preselectedAssetId ?? d['asset_id'];
    _selectedAssetType = widget.preselectedAssetType ?? d['asset_type'];

    final initialType = d['maintenance_type'] ?? 'Scheduled Service';
    _typeCtrl = TextEditingController(text: initialType);
    if (!_maintenanceTypes.contains(_typeCtrl.text))
      _typeCtrl.text = _maintenanceTypes.first;
    if (!_statusOptions.contains(_status)) _status = _statusOptions.first;
    _descCtrl = TextEditingController(text: d['description'] ?? '');
    _partsCostCtrl = TextEditingController(
      text: d['parts_cost'] != null && d['parts_cost'] > 0
          ? d['parts_cost'].toString()
          : '',
    );
    _labourCostCtrl = TextEditingController(
      text: d['labour_cost'] != null && d['labour_cost'] > 0
          ? d['labour_cost'].toString()
          : '',
    );
    _costCtrl = TextEditingController(
      text: d['cost'] != null ? d['cost'].toString() : '0',
    );
    _nextKmCtrl = TextEditingController(
      text: d['next_due_km'] != null && d['next_due_km'] > 0
          ? d['next_due_km'].toString()
          : '',
    );
    _nextHoursCtrl = TextEditingController(
      text: d['next_due_hours'] != null && d['next_due_hours'] > 0
          ? d['next_due_hours'].toString()
          : '',
    );
    _notesCtrl = TextEditingController(text: d['notes'] ?? '');
    _vendorCtrl = TextEditingController(text: d['vendor'] ?? '');
    _billNumCtrl = TextEditingController(text: d['bill_number'] ?? '');
    _invoicePhotoPath = d['invoice_photo_path'] ?? d['bill_photo_path'];

    if (d['status'] != null && _statusOptions.contains(d['status'])) {
      _status = d['status'];
    }

    if (d['maintenance_date'] != null) {
      try {
        _maintDate = DateTime.parse(d['maintenance_date'].toString());
      } catch (_) {}
    }
    if (d['next_due_date'] != null &&
        d['next_due_date'].toString().isNotEmpty) {
      try {
        _nextDueDate = DateTime.parse(d['next_due_date'].toString());
      } catch (_) {}
    }

    _partsCostCtrl.addListener(_updateTotalCost);
    _labourCostCtrl.addListener(_updateTotalCost);

    _loadAssetsAndParts();
    _loadDbCategoriesMaint();
  }

  Future<void> _loadDbCategoriesMaint() async {
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final cats = await api.getActiveCategoryNames(
        assetType:
            _selectedAssetType ?? widget.preselectedAssetType ?? 'VEHICLE',
      );
      if (mounted)
        setState(() {
          _dbCategories = cats;
          _dbCategoriesLoaded = true;
        });
    } catch (_) {
      if (mounted) setState(() => _dbCategoriesLoaded = true);
    }
  }

  Future<void> _loadDbPartsForCategoryMaint(String categoryName) async {
    if (_dbPartsCache.containsKey(categoryName)) return;
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final parts = await api.getActiveSparePartNames(
        assetType:
            _selectedAssetType ?? widget.preselectedAssetType ?? 'VEHICLE',
        categoryName: categoryName,
      );
      if (mounted)
        setState(() {
          _dbPartsCache[categoryName] = [...parts, 'Others'];
        });
    } catch (_) {}
  }

  List<String> _getEffectiveCategoriesMaint() {
    final api = Provider.of<ApiService>(context, listen: false);
    final isVehicle = _selectedAssetType == 'VEHICLE';
    return isVehicle
        ? api.getConfigList(
            'Vehicle Spare Part Category',
            SparePartsCatalog.getVehicleCategories(_currentAssetTypeDetail),
          )
        : api.getConfigList(
            'Machine Spare Part Category',
            SparePartsCatalog.getMachineCategories(_currentAssetTypeDetail),
          );
  }

  List<String> _getEffectivePartsMaint(String category) {
    final api = Provider.of<ApiService>(context, listen: false);
    final isVehicle = _selectedAssetType == 'VEHICLE';
    return isVehicle
        ? api.getConfigList(
            'Vehicle Spare Part Name',
            SparePartsCatalog.getVehicleParts(
              _currentAssetTypeDetail,
              category,
            ),
          )
        : api.getConfigList(
            'Machine Spare Part Name',
            SparePartsCatalog.getMachineParts(
              _currentAssetTypeDetail,
              category,
            ),
          );
  }

  void _recalcPartsTotal() {
    if (_partsRows.isNotEmpty) {
      double totalParts = 0.0;
      for (var r in _partsRows) {
        totalParts += r.total;
      }
      _partsCostCtrl.text = totalParts.toStringAsFixed(2);
      final labour = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
      _costCtrl.text = (totalParts + labour).toStringAsFixed(2);
    } else {
      _updateTotalCost();
    }
  }

  void _updateTotalCost() {
    if (_partsRows.isEmpty) {
      final parts = double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0;
      final labour = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
      if (parts > 0 || labour > 0) {
        _costCtrl.text = (parts + labour).toStringAsFixed(2);
      }
    }
  }

  Future<void> _loadAssetsAndParts() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final list = await api.getAllAssetsList();
    final units = api.getConfigList('Spare Part Unit', [
      'Piece',
      'Nos',
      'Set',
      'Pair',
      'Litre',
      'Kg',
      'Meter',
      'Box',
      'Pack',
      'Roll',
      'Other',
    ]);
    if (units.isNotEmpty) {
      if (mounted) setState(() => _sparePartUnits = units);
    }

    if (mounted) {
      setState(() {
        if (widget.preselectedAssetType != null) {
          _assets = list
              .where(
                (a) =>
                    a['asset_type']?.toString().toUpperCase() ==
                    widget.preselectedAssetType!.toUpperCase(),
              )
              .toList();
          _selectedAssetType = widget.preselectedAssetType;
        } else {
          _assets = list;
        }
        if (_selectedAssetId == null && _assets.isNotEmpty) {
          _selectedAssetId = _assets.first['id'] as int?;
          _selectedAssetType = _assets.first['asset_type'];
          _syncAssetDetailType(_assets.first);
        } else if (_selectedAssetId != null) {
          final found = _assets.firstWhere(
            (a) => a['id'] == _selectedAssetId,
            orElse: () => {},
          );
          if (found.isNotEmpty) {
            _selectedAssetType = found['asset_type'];
            _syncAssetDetailType(found);
          }
        }
      });
    }

    // If editing existing maintenance, load parts
    if (widget.initialData != null && widget.initialData!['id'] != null) {
      final mId = widget.initialData!['id'] as int;
      final savedParts = await api.getMaintenanceParts(mId);
      if (mounted) {
        setState(() {
          if (savedParts.isNotEmpty) {
            for (var p in savedParts) {
              final row = _MaintenanceSparePartRow(
                category: p['category'] ?? '',
                sparePart: p['spare_part'] ?? '',
                customName: p['custom_part_name'] ?? '',
                qty: (p['quantity'] ?? 1).toString(),
                unitPrice: (p['unit_price'] ?? 0).toString(),
              );
              row.qtyCtrl.addListener(_recalcPartsTotal);
              row.unitPriceCtrl.addListener(_recalcPartsTotal);
              _partsRows.add(row);
            }
          } else if (widget.initialData!['spare_part_name'] != null &&
              widget.initialData!['spare_part_name'].toString().isNotEmpty) {
            final row = _MaintenanceSparePartRow(
              category: widget.initialData!['spare_part_category'] ?? '',
              sparePart: widget.initialData!['spare_part_name'] ?? '',
              customName: widget.initialData!['custom_spare_part_name'] ?? '',
              qty: (widget.initialData!['quantity'] ?? 1).toString(),
              unitPrice: (widget.initialData!['unit_price'] ?? 0).toString(),
            );
            row.qtyCtrl.addListener(_recalcPartsTotal);
            row.unitPriceCtrl.addListener(_recalcPartsTotal);
            _partsRows.add(row);
          }
          if (_partsRows.isNotEmpty) {
            _recalcPartsTotal();
          }
        });
      }
    }
  }

  void _syncAssetDetailType(Map<String, dynamic> asset) {
    final isVehicle = asset['asset_type'] == 'VEHICLE';
    final rawDetail =
        asset['detail_type'] ??
        (isVehicle ? asset['vehicle_type'] : asset['machine_type']);
    if (isVehicle) {
      _currentAssetTypeDetail = SparePartsCatalog.normalizeVehicleType(
        rawDetail,
      );
    } else {
      _currentAssetTypeDetail = SparePartsCatalog.normalizeMachineType(
        rawDetail,
      );
    }
    // Reset DB cache when asset type changes
    _dbCategories = [];
    _dbPartsCache = {};
    _dbCategoriesLoaded = false;
    _loadDbCategoriesMaint();
  }

  void _addNewPartRow() {
    final categories = _getEffectiveCategoriesMaint();
    final cat = categories.isNotEmpty ? categories.first : 'General';
    final parts = _getEffectivePartsMaint(cat);
    final part = parts.isNotEmpty ? parts.first : 'Others';

    final row = _MaintenanceSparePartRow(
      category: cat,
      sparePart: part,
      qty: '1',
      unitPrice: '0',
    );
    row.qtyCtrl.addListener(_recalcPartsTotal);
    row.unitPriceCtrl.addListener(_recalcPartsTotal);

    setState(() {
      _partsRows.add(row);
    });
    // Pre-load parts for the new row's category
    _loadDbPartsForCategoryMaint(cat);
    _recalcPartsTotal();
  }

  void _removePartRow(int index) {
    setState(() {
      final r = _partsRows.removeAt(index);
      r.dispose();
    });
    _recalcPartsTotal();
  }

  @override
  void dispose() {
    _partsCostCtrl.removeListener(_updateTotalCost);
    _labourCostCtrl.removeListener(_updateTotalCost);
    for (var r in _partsRows) {
      r.dispose();
    }
    _typeCtrl.dispose();
    _descCtrl.dispose();
    _partsCostCtrl.dispose();
    _labourCostCtrl.dispose();
    _costCtrl.dispose();
    _nextKmCtrl.dispose();
    _nextHoursCtrl.dispose();
    _notesCtrl.dispose();
    _vendorCtrl.dispose();
    _billNumCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickReceiptPhoto() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
    );
    if (xfile != null) {
      setState(() => _invoicePhotoPath = xfile.path);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssetId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select an asset!')));
      return;
    }

    // Validate parts rows
    for (int i = 0; i < _partsRows.length; i++) {
      final r = _partsRows[i];
      if (r.category.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Select Category for Part #${i + 1}!')),
        );
        return;
      }
      if (r.sparePart.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Select Spare Part for Part #${i + 1}!')),
        );
        return;
      }
      if (r.sparePart == 'Others' && r.customNameCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Custom Spare Part Name required for Part #${i + 1}!',
            ),
          ),
        );
        return;
      }
      if (r.quantity <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Quantity for Part #${i + 1} must be > 0!')),
        );
        return;
      }
      if (r.unitPrice < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unit Price for Part #${i + 1} cannot be negative!'),
          ),
        );
        return;
      }
    }

    final double totalCost = double.tryParse(_costCtrl.text.trim()) ?? 0.0;
    if (totalCost < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Total Cost cannot be negative!')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);

      final partsPayload = _partsRows
          .map(
            (r) => {
              'category': r.category,
              'spare_part': r.sparePart,
              'custom_part_name': r.sparePart == 'Others'
                  ? r.customNameCtrl.text.trim()
                  : null,
              'unit': r.unit,
              'quantity': r.quantity,
              'unit_price': r.unitPrice,
              'total_cost': r.total,
            },
          )
          .toList();

      final payload = {
        'asset_id': _selectedAssetId,
        'parts': partsPayload,
        'maintenance_date': _maintDate.toIso8601String().split('T')[0],
        'maintenance_type': _typeCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'parts_cost': double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0,
        'labour_cost': double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0,
        'cost': totalCost,
        'vendor': _vendorCtrl.text.trim(),
        'bill_number': _billNumCtrl.text.trim(),
        'invoice_photo_path': _invoicePhotoPath,
        'next_due_date': _nextDueDate != null
            ? _nextDueDate!.toIso8601String().split('T')[0]
            : '',
        'next_due_km': double.tryParse(_nextKmCtrl.text.trim()) ?? 0.0,
        'next_due_hours': double.tryParse(_nextHoursCtrl.text.trim()) ?? 0.0,
        'status': _status,
        'notes': _notesCtrl.text.trim(),
        'parts': partsPayload,
      };

      if (widget.initialData != null && widget.initialData!['id'] != null) {
        await api.updateAssetMaintenance(widget.initialData!['id'], payload);
      } else {
        await api.addAssetMaintenance(payload);
      }

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null
                  ? 'Maintenance updated successfully!'
                  : 'Maintenance recorded successfully!',
            ),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    final isVehicle = _selectedAssetType == 'VEHICLE';
    final selectedAsset = _assets.firstWhere(
      (a) => a['id'] == _selectedAssetId,
      orElse: () => {},
    );

    final categories = _getEffectiveCategoriesMaint();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 850),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(
                      Icons.build_rounded,
                      color: Colors.teal.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEdit
                              ? (isVehicle
                                    ? 'Edit Vehicle Maintenance'
                                    : 'Edit Factory Asset Maintenance')
                              : (isVehicle
                                    ? 'Record Vehicle Maintenance'
                                    : 'Record Machine Maintenance'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Dependency: ${isVehicle ? "Vehicle" : "Machine"} → Type → Category → Spare Part',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.teal.shade700,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Asset Selector
                        if (widget.preselectedAssetId == null) ...[
                          DropdownButtonFormField<int>(
                            isExpanded: true,
                            value: _selectedAssetId,
                            decoration: const InputDecoration(
                              labelText: 'Select Asset *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: _assets.map((a) {
                              final typeIcon = a['asset_type'] == 'VEHICLE'
                                  ? '🚚 '
                                  : '⚙️ ';
                              final label =
                                  '$typeIcon${a['identifier'] ?? a['name']} (${a['company'] ?? ''})';
                              return DropdownMenuItem<int>(
                                value: a['id'] as int,
                                child: Text(label),
                              );
                            }).toList(),
                            onChanged: (val) {
                              final api = Provider.of<ApiService>(
                                context,
                                listen: false,
                              );
                              setState(() {
                                _selectedAssetId = val;
                                final a = _assets.firstWhere(
                                  (x) => x['id'] == val,
                                  orElse: () => {},
                                );
                                if (a.isNotEmpty) {
                                  _selectedAssetType = a['asset_type'];
                                  _maintenanceTypes = api.getConfigList(
                                    _selectedAssetType == 'VEHICLE'
                                        ? 'Vehicle Maintenance Type'
                                        : 'Machine Maintenance Type',
                                    [
                                      'Preventive',
                                      'Corrective',
                                      'Breakdown',
                                      'Inspection',
                                    ],
                                  );
                                  if (!_maintenanceTypes.contains(
                                    _typeCtrl.text,
                                  ))
                                    _typeCtrl.text = _maintenanceTypes.first;
                                  _syncAssetDetailType(a);
                                }
                              });
                            },
                          ),
                          const SizedBox(height: 12),
                        ] else if (selectedAsset.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.teal.shade200),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isVehicle
                                      ? Icons.directions_car
                                      : Icons.precision_manufacturing,
                                  color: Colors.teal.shade800,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${selectedAsset['identifier'] ?? selectedAsset['name']} • Type: ${_currentAssetTypeDetail ?? 'Standard'}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Colors.teal.shade900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Date & Status Row
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  final p = await showDatePicker(
                                    context: context,
                                    initialDate: _maintDate,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2040),
                                  );
                                  if (p != null) setState(() => _maintDate = p);
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Maintenance Date *',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    '${_maintDate.day.toString().padLeft(2, '0')}-${_maintDate.month.toString().padLeft(2, '0')}-${_maintDate.year}',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _status,
                                decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: _statusOptions
                                    .map(
                                      (s) => DropdownMenuItem(
                                        value: s,
                                        child: Text(s),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) => setState(
                                  () => _status = val ?? 'Scheduled',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Maintenance Type Selector
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          value: _maintenanceTypes.contains(_typeCtrl.text)
                              ? _typeCtrl.text
                              : _maintenanceTypes.first,
                          decoration: const InputDecoration(
                            labelText: 'Maintenance Type *',
                            border: OutlineInputBorder(),
                            isDense: true,
                            prefixIcon: Icon(Icons.handyman, size: 18),
                          ),
                          items: _maintenanceTypes
                              .map(
                                (t) =>
                                    DropdownMenuItem(value: t, child: Text(t)),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null)
                              setState(() => _typeCtrl.text = val);
                          },
                        ),
                        const SizedBox(height: 12),

                        TextFormField(
                          controller: _descCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Description / Task Details',
                            hintText:
                                'Work done, reason for repair, technician notes...',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // ── SPARE PARTS USED SECTION (Multi-Spare-Parts Support) ──
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.teal.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.inventory_2_outlined,
                                    size: 18,
                                    color: Colors.teal.shade800,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Spare Parts Used (${_partsRows.length})',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: Colors.teal.shade900,
                                      ),
                                    ),
                                  ),
                                  ElevatedButton.icon(
                                    onPressed: _addNewPartRow,
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Add Spare Part'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal.shade600,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      textStyle: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              if (_partsRows.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    'No spare parts added. Click "+ Add Spare Part" if parts were replaced during this maintenance.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                )
                              else
                                ListView.separated(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: _partsRows.length,
                                  separatorBuilder: (_, idx) =>
                                      const Divider(height: 18),
                                  itemBuilder: (ctx, idx) {
                                    final row = _partsRows[idx];
                                    final curCategory =
                                        categories.contains(row.category)
                                        ? row.category
                                        : (categories.isNotEmpty
                                              ? categories.first
                                              : 'General');
                                    final availableParts =
                                        _getEffectivePartsMaint(curCategory);
                                    final curPart =
                                        availableParts.contains(row.sparePart)
                                        ? row.sparePart
                                        : (availableParts.isNotEmpty
                                              ? availableParts.first
                                              : 'Others');

                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              'Part #${idx + 1}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: Colors.teal.shade800,
                                              ),
                                            ),
                                            const Spacer(),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: Colors.red,
                                              ),
                                              tooltip: 'Remove Part',
                                              onPressed: () =>
                                                  _removePartRow(idx),
                                            ),
                                          ],
                                        ),
                                        Row(
                                          children: [
                                            Expanded(
                                              flex: 2,
                                              child: DropdownButtonFormField<String>(
                                                value: curCategory,
                                                isExpanded: true,
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Category *',
                                                      border:
                                                          OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                                items: categories
                                                    .map(
                                                      (c) => DropdownMenuItem(
                                                        value: c,
                                                        child: Text(
                                                          c,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: (val) {
                                                  setState(() {
                                                    row.category =
                                                        val ?? curCategory;
                                                    final newP =
                                                        _getEffectivePartsMaint(
                                                          row.category,
                                                        );
                                                    row.sparePart =
                                                        newP.isNotEmpty
                                                        ? newP.first
                                                        : 'Others';
                                                  });
                                                  if (val != null)
                                                    _loadDbPartsForCategoryMaint(
                                                      val,
                                                    );
                                                },
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              flex: 3,
                                              child:
                                                  DropdownButtonFormField<
                                                    String
                                                  >(
                                                    value: curPart,
                                                    isExpanded: true,
                                                    decoration:
                                                        const InputDecoration(
                                                          labelText:
                                                              'Spare Part *',
                                                          border:
                                                              OutlineInputBorder(),
                                                          isDense: true,
                                                        ),
                                                    items: availableParts
                                                        .map(
                                                          (
                                                            p,
                                                          ) => DropdownMenuItem(
                                                            value: p,
                                                            child: Text(
                                                              p,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                        )
                                                        .toList(),
                                                    onChanged: (val) =>
                                                        setState(
                                                          () => row.sparePart =
                                                              val ?? curPart,
                                                        ),
                                                  ),
                                            ),
                                          ],
                                        ),
                                        if (row.sparePart == 'Others') ...[
                                          const SizedBox(height: 8),
                                          TextFormField(
                                            controller: row.customNameCtrl,
                                            decoration: const InputDecoration(
                                              labelText:
                                                  'Custom Spare Part Name *',
                                              hintText:
                                                  'Enter custom spare part name',
                                              border: OutlineInputBorder(),
                                              isDense: true,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: DropdownButtonFormField<String>(
                                                value:
                                                    row.unit.isNotEmpty &&
                                                        _sparePartUnits
                                                            .contains(row.unit)
                                                    ? row.unit
                                                    : (_sparePartUnits
                                                              .isNotEmpty
                                                          ? _sparePartUnits
                                                                .first
                                                          : 'Piece'),
                                                isExpanded: true,
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Unit *',
                                                      border:
                                                          OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                                items: _sparePartUnits
                                                    .map(
                                                      (u) =>
                                                          DropdownMenuItem<
                                                            String
                                                          >(
                                                            value: u,
                                                            child: Text(
                                                              u,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                    )
                                                    .toList(),
                                                onChanged: (val) => setState(
                                                  () => row.unit =
                                                      val ?? row.unit,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: TextFormField(
                                                controller: row.qtyCtrl,
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                      decimal: true,
                                                    ),
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Qty *',
                                                      border:
                                                          OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: TextFormField(
                                                controller: row.unitPriceCtrl,
                                                keyboardType:
                                                    const TextInputType.numberWithOptions(
                                                      decimal: true,
                                                    ),
                                                decoration:
                                                    const InputDecoration(
                                                      labelText:
                                                          'Unit Price (₹) *',
                                                      prefixText: '₹ ',
                                                      border:
                                                          OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: InputDecorator(
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Total Cost',
                                                      prefixText: '₹ ',
                                                      border:
                                                          OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                                child: Text(
                                                  row.total.toStringAsFixed(2),
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    color: Colors.teal.shade800,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    );
                                  },
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Cost Breakdown
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.teal.shade50.withOpacity(0.5),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.teal.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Cost Summary',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: Colors.teal,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _partsCostCtrl,
                                      readOnly: _partsRows.isNotEmpty,
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        labelText: _partsRows.isNotEmpty
                                            ? 'Parts Cost (Auto calculated)'
                                            : 'Parts Cost (₹)',
                                        prefixText: '₹ ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _labourCostCtrl,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Labour Cost (₹)',
                                        prefixText: '₹ ',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (_) => _recalcPartsTotal(),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _costCtrl,
                                      readOnly: _partsRows.isNotEmpty,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Total Cost (₹) *',
                                        prefixText: '₹ ',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.teal.shade900,
                                      ),
                                      validator: (v) =>
                                          (v != null &&
                                              (double.tryParse(v) ?? -1) < 0)
                                          ? 'Cannot be negative'
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Vendor & Bill Number
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _vendorCtrl,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Vendor / Workshop / Service Center',
                                  hintText: 'e.g. Speed Motors',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: _billNumCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Bill / Invoice Number',
                                  hintText: 'e.g. BILL-9821',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Invoice Document / Photo Upload
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _pickReceiptPhoto,
                                icon: Icon(
                                  _invoicePhotoPath != null
                                      ? Icons.check_circle
                                      : Icons.upload_file,
                                  color: _invoicePhotoPath != null
                                      ? Colors.green
                                      : Colors.teal,
                                ),
                                label: Text(
                                  _invoicePhotoPath != null
                                      ? p.basename(_invoicePhotoPath!)
                                      : 'Upload Bill / Invoice Document',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: _invoicePhotoPath != null
                                        ? Colors.green.shade800
                                        : Colors.teal.shade800,
                                  ),
                                ),
                              ),
                            ),
                            if (_invoicePhotoPath != null)
                              IconButton(
                                icon: const Icon(
                                  Icons.cancel,
                                  size: 18,
                                  color: Colors.red,
                                ),
                                onPressed: () =>
                                    setState(() => _invoicePhotoPath = null),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Next Maintenance Targets
                        const Text(
                          'Next Maintenance Targets',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.teal,
                          ),
                        ),
                        const SizedBox(height: 8),

                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  final p = await showDatePicker(
                                    context: context,
                                    initialDate:
                                        _nextDueDate ??
                                        DateTime.now().add(
                                          const Duration(days: 30),
                                        ),
                                    firstDate: DateTime.now(),
                                    lastDate: DateTime(2040),
                                  );
                                  if (p != null)
                                    setState(() => _nextDueDate = p);
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Next Due Date',
                                    suffixIcon: Icon(
                                      Icons.calendar_today,
                                      size: 18,
                                    ),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  child: Text(
                                    _nextDueDate != null
                                        ? '${_nextDueDate!.day.toString().padLeft(2, '0')}-${_nextDueDate!.month.toString().padLeft(2, '0')}-${_nextDueDate!.year}'
                                        : 'DD-MM-YYYY',
                                    style: TextStyle(
                                      color: _nextDueDate != null
                                          ? Colors.black87
                                          : Colors.grey,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (isVehicle)
                              Expanded(
                                child: TextFormField(
                                  controller: _nextKmCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Next Due KM',
                                    prefixIcon: Icon(Icons.speed, size: 18),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              )
                            else
                              Expanded(
                                child: TextFormField(
                                  controller: _nextHoursCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Next Due Hours',
                                    prefixIcon: Icon(Icons.timer, size: 18),
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        TextFormField(
                          controller: _notesCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Remarks / Notes',
                            hintText: 'Follow up notes...',
                            border: OutlineInputBorder(),
                            isDense: true,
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
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text(isEdit ? 'Update Task' : 'Record Task'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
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

// ─────────────────────────────────────────────────────────────────────────────
// 5. UPLOAD ASSET DOCUMENT DIALOG
// ─────────────────────────────────────────────────────────────────────────────
class UploadAssetDocumentDialog extends StatefulWidget {
  final int assetId;
  final String assetName;
  final String? assetType;
  final VoidCallback? onSaved;

  const UploadAssetDocumentDialog({
    super.key,
    required this.assetId,
    required this.assetName,
    this.assetType,
    this.onSaved,
  });

  @override
  State<UploadAssetDocumentDialog> createState() =>
      _UploadAssetDocumentDialogState();
}

class _UploadAssetDocumentDialogState extends State<UploadAssetDocumentDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _descCtrl;

  String _documentType = 'Repair Bill';
  String? _pickedFilePath;
  bool _isSaving = false;

  List<String> _documentTypes = [];

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    _documentTypes = api.getConfigList(
      widget.assetType == 'VEHICLE'
          ? 'Vehicle Document Type'
          : 'Machine Document Type',
      [
        'Insurance',
        'RC Book',
        'FC',
        'Pollution',
        'Permit',
        'Manual',
        'Warranty',
        'Other',
      ],
    );
    if (!_documentTypes.contains(_documentType))
      _documentType = _documentTypes.first;
    _descCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (xfile != null) {
      setState(() => _pickedFilePath = xfile.path);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_pickedFilePath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an image/document!')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final filename = p.basename(_pickedFilePath!);

      await api.addAssetDocument({
        'asset_id': widget.assetId,
        'document_type': _documentType,
        'file_path': _pickedFilePath,
        'file_name': filename,
        'description': _descCtrl.text.trim(),
        'upload_date': DateTime.now().toIso8601String().split('T')[0],
      });

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Document uploaded successfully!'),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${e.toString()}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(
                      Icons.file_present_rounded,
                      color: Colors.teal.shade700,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Upload Asset Document',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          widget.assetName,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),
              Form(
                key: _formKey,
                child: Column(
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: _documentType,
                      decoration: const InputDecoration(
                        labelText: 'Document Type *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _documentTypes
                          .map(
                            (t) => DropdownMenuItem(value: t, child: Text(t)),
                          )
                          .toList(),
                      onChanged: (val) =>
                          setState(() => _documentType = val ?? 'Repair Bill'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _descCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Description / Remarks',
                        hintText: 'e.g. 2026 Insurance Policy copy',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: _pickFile,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _pickedFilePath != null
                                ? Colors.teal
                                : Colors.grey.shade400,
                            style: BorderStyle.solid,
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              _pickedFilePath != null
                                  ? Icons.check_circle_rounded
                                  : Icons.cloud_upload_outlined,
                              size: 38,
                              color: _pickedFilePath != null
                                  ? Colors.teal
                                  : Colors.grey.shade600,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _pickedFilePath != null
                                  ? p.basename(_pickedFilePath!)
                                  : 'Click to select Bill / Document photo',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                color: _pickedFilePath != null
                                    ? Colors.teal.shade800
                                    : Colors.black87,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Supports JPG, PNG, receipts',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _isSaving ? null : _save,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.cloud_upload, size: 18),
                    label: const Text('Upload Document'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      foregroundColor: Colors.white,
                    ),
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

// ─────────────────────────────────────────────────────────────────────────────
// CONVENIENCE DEDICATED DIALOG WRAPPERS FOR VEHICLE & MACHINE MODULES
// ─────────────────────────────────────────────────────────────────────────────

class AddEditVehicleExpenseDialog extends StatelessWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditVehicleExpenseDialog({
    super.key,
    this.preselectedAssetId,
    this.initialData,
    this.onSaved,
  });

  @override
  Widget build(BuildContext context) {
    return AddEditAssetExpenseDialog(
      preselectedAssetType: 'VEHICLE',
      preselectedAssetId: preselectedAssetId,
      initialData: initialData,
      onSaved: onSaved,
    );
  }
}

class AddEditMachineExpenseDialog extends StatelessWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditMachineExpenseDialog({
    super.key,
    this.preselectedAssetId,
    this.initialData,
    this.onSaved,
  });

  @override
  Widget build(BuildContext context) {
    return AddEditAssetExpenseDialog(
      preselectedAssetType: 'MACHINE',
      preselectedAssetId: preselectedAssetId,
      initialData: initialData,
      onSaved: onSaved,
    );
  }
}

class AddEditVehicleMaintenanceDialog extends StatelessWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditVehicleMaintenanceDialog({
    super.key,
    this.preselectedAssetId,
    this.initialData,
    this.onSaved,
  });

  @override
  Widget build(BuildContext context) {
    return AddEditAssetMaintenanceDialog(
      preselectedAssetType: 'VEHICLE',
      preselectedAssetId: preselectedAssetId,
      initialData: initialData,
      onSaved: onSaved,
    );
  }
}

class AddEditMachineMaintenanceDialog extends StatelessWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditMachineMaintenanceDialog({
    super.key,
    this.preselectedAssetId,
    this.initialData,
    this.onSaved,
  });

  @override
  Widget build(BuildContext context) {
    return AddEditAssetMaintenanceDialog(
      preselectedAssetType: 'MACHINE',
      preselectedAssetId: preselectedAssetId,
      initialData: initialData,
      onSaved: onSaved,
    );
  }
}
