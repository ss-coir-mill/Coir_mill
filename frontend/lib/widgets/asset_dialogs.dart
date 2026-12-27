import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:open_file/open_file.dart';
import '../services/api_service.dart';
import '../services/spare_parts_catalog.dart';
import 'vehicle_document_dialog.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';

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
  final _coordinator = FormValidationCoordinator();

  late TextEditingController _vNameCtrl;
  late TextEditingController _vNumCtrl;
  late TextEditingController _driverCtrl;
  late TextEditingController _notesCtrl;

  String _vehicleType = 'Lorry';
  String? _fuelType;
  String? _selectedDriver;
  String _status = 'Active';
  DateTime? _insuranceExpiry;
  DateTime? _fcExpiry;
  DateTime? _pucExpiry;

  bool _isSaving = false;
  List<Map<String, dynamic>> _pendingDocuments = [];
  List<Map<String, dynamic>> _employeeList = [];

  List<String> _vehicleTypes = [];
  List<String> _fuelTypes = [];
  final List<String> _statusOptions = ['Active', 'In Maintenance', 'Inactive'];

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
    _fuelTypes = api.getConfigList('Fuel Type', [
      'Diesel',
      'Petrol',
      'Electric',
      'CNG',
      'Other',
    ]);

    if (!_vehicleTypes.contains(_vehicleType)) {
      _vehicleType = _vehicleTypes.first;
    }

    final d = widget.initialData ?? {};
    _vNumCtrl = TextEditingController(
      text: (d['vehicle_number'] ?? d['reg_no'] ?? '').toString().toUpperCase(),
    );
    _vNameCtrl = TextEditingController(
      text: d['vehicle_name'] ?? d['name'] ?? '',
    );
    final initialDriver = d['driver']?.toString().trim() ?? '';
    _driverCtrl = TextEditingController(text: initialDriver);
    if (initialDriver.isNotEmpty) {
      _selectedDriver = initialDriver;
    }

    _notesCtrl = TextEditingController(
      text: d['notes'] ?? d['vehicle_notes'] ?? '',
    );

    final rawStatus = (d['status'] ?? 'Active').toString().trim();
    if (rawStatus.toLowerCase() == 'in maintenance') {
      _status = 'In Maintenance';
    } else if (rawStatus.toLowerCase() == 'inactive') {
      _status = 'Inactive';
    } else {
      _status = 'Active';
    }

    if (d['vehicle_type'] != null && _vehicleTypes.contains(d['vehicle_type'])) {
      _vehicleType = d['vehicle_type'];
    }

    if (d['fuel_type'] != null && d['fuel_type'].toString().trim().isNotEmpty) {
      _fuelType = d['fuel_type'].toString().trim();
      if (!_fuelTypes.contains(_fuelType)) {
        _fuelTypes.add(_fuelType!);
      }
    }

    _insuranceExpiry = _parseDate(d['insurance_expiry']);
    _fcExpiry = _parseDate(d['fc_expiry']);
    _pucExpiry = _parseDate(d['pollution_expiry'] ?? d['puc_expiry']);

    if (d['documents'] != null) {
      _pendingDocuments = List<Map<String, dynamic>>.from(d['documents']);
    }

    _loadEmployees();
  }

  Future<void> _loadEmployees() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final emps = await api.getEmployees();
      if (mounted) {
        setState(() {
          _employeeList = emps.map((e) => Map<String, dynamic>.from(e)).toList();
        });
      }
    } catch (_) {}
  }

  DateTime? _parseDate(dynamic val) {
    if (val == null || val.toString().trim().isEmpty) return null;
    try {
      return DateTime.parse(val.toString());
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _vNumCtrl.dispose();
    _vNameCtrl.dispose();
    _driverCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) return;
    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final driverValue = (_selectedDriver != null && _selectedDriver!.isNotEmpty)
          ? _selectedDriver!
          : _driverCtrl.text.trim();

      final payload = {
        'vehicle_number': _vNumCtrl.text.trim().toUpperCase(),
        'vehicle_name': _vNameCtrl.text.trim(),
        'vehicle_type': _vehicleType,
        'driver': driverValue,
        'fuel_type': _fuelType ?? '',
        'insurance_expiry': _insuranceExpiry != null
            ? _insuranceExpiry!.toIso8601String().split('T')[0]
            : (widget.initialData?['insurance_expiry'] ?? ''),
        'fc_expiry': _fcExpiry != null
            ? _fcExpiry!.toIso8601String().split('T')[0]
            : (widget.initialData?['fc_expiry'] ?? ''),
        'pollution_expiry': _pucExpiry != null
            ? _pucExpiry!.toIso8601String().split('T')[0]
            : (widget.initialData?['pollution_expiry'] ?? widget.initialData?['puc_expiry'] ?? ''),
        'status': _status,
        'notes': _notesCtrl.text.trim(),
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
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 600),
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
                        const Text(
                          'Vehicle Details',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.teal,
                          ),
                        ),
                        const SizedBox(height: 12),
                        // 1. Vehicle Name & 2. Registration Number
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _vNameCtrl,
                                decoration: appInputDecoration(
                                  label: 'Vehicle Name',
                                  required: true,
                                  hintText: 'e.g. Company Lorry 1, Delivery Van',
                                  prefixIcon: const Icon(Icons.label_outline, size: 20),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Vehicle Name'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _vNumCtrl,
                                textCapitalization: TextCapitalization.characters,
                                inputFormatters: [
                                  TextInputFormatter.withFunction(
                                    (oldValue, newValue) => newValue.copyWith(
                                      text: newValue.text.toUpperCase(),
                                    ),
                                  ),
                                ],
                                decoration: appInputDecoration(
                                  label: 'Registration Number',
                                  required: true,
                                  hintText: 'e.g. TN 30 AB 1234',
                                  prefixIcon: const Icon(Icons.pin, size: 20),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Registration Number'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 3. Vehicle Type & 4. Driver
                        Row(
                          children: [
                            Expanded(
                              child: ContextualLookupDropdown(
                                isExpanded: true,
                                value: _vehicleType,
                                labelText: 'Vehicle Type',
                                isRequired: true,
                                decoration: appInputDecoration(
                                  label: 'Vehicle Type',
                                  required: true,
                                  prefixIcon: const Icon(Icons.category_outlined, size: 20),
                                ),
                                items: _vehicleTypes,
                                lookupCategory: 'Vehicle Type',
                                onRefreshRequested: () async {
                                  final api = Provider.of<ApiService>(context, listen: false);
                                  setState(() {
                                    _vehicleTypes = api.getConfigList('Vehicle Type', _vehicleTypes);
                                  });
                                },
                                onChanged: (val) {
                                  if (val != null) {
                                    setState(() => _vehicleType = val);
                                  }
                                },
                                validator: (v) => (v == null || v.isEmpty)
                                    ? 'Vehicle Type is required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: (_selectedDriver != null &&
                                        _employeeList.any((e) =>
                                            (e['name'] ?? '').toString() == _selectedDriver))
                                    ? _selectedDriver
                                    : null,
                                decoration: const InputDecoration(
                                  labelText: 'Driver',
                                  hintText: 'Select assigned driver/employee',
                                  prefixIcon: Icon(Icons.person_outline, size: 20),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem<String>(
                                    value: '',
                                    child: Text('None / Unassigned', style: TextStyle(color: Colors.grey)),
                                  ),
                                  ..._employeeList.map((e) {
                                    final empName = (e['name'] ?? '').toString();
                                    final role = (e['designation'] ?? e['role'] ?? '').toString();
                                    final label = role.isNotEmpty ? '$empName ($role)' : empName;
                                    return DropdownMenuItem<String>(
                                      value: empName,
                                      child: Text(label),
                                    );
                                  }),
                                ],
                                onChanged: (val) {
                                  setState(() {
                                    _selectedDriver = (val == null || val.isEmpty) ? null : val;
                                    if (_selectedDriver != null) {
                                      _driverCtrl.text = _selectedDriver!;
                                    }
                                  });
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 5. Fuel Type & 6. Status
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _fuelType,
                                decoration: const InputDecoration(
                                  labelText: 'Fuel Type',
                                  hintText: 'e.g. Diesel, Petrol, Electric',
                                  prefixIcon: Icon(Icons.local_gas_station_outlined, size: 20),
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  const DropdownMenuItem<String>(
                                    value: null,
                                    child: Text('Not Specified', style: TextStyle(color: Colors.grey)),
                                  ),
                                  ..._fuelTypes.map(
                                    (f) => DropdownMenuItem(
                                      value: f,
                                      child: Text(f),
                                    ),
                                  ),
                                ],
                                onChanged: (val) => setState(() => _fuelType = val),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _status,
                                decoration: const InputDecoration(
                                  labelText: 'Status *',
                                  prefixIcon: Icon(Icons.info_outline, size: 20),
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
                                onChanged: (val) {
                                  if (val != null) setState(() => _status = val);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // 7. Additional Notes
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Additional Notes',
                            hintText: 'Enter any additional details or remarks...',
                            prefixIcon: Icon(Icons.note_alt_outlined, size: 20),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Document Attachments Section
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Vehicle Documents',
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
                                DateTime.tryParse(expiryStr)!
                                        .difference(now)
                                        .inDays <=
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
                                      style: const TextStyle(fontSize: 12),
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
                                          final idx = _pendingDocuments.indexOf(doc);
                                          if (idx != -1) {
                                            _pendingDocuments[idx] = res;
                                          } else if (doc['id'] != null) {
                                            final i = _pendingDocuments.indexWhere(
                                              (d) => d['id'] == doc['id'],
                                            );
                                            if (i != -1) _pendingDocuments[i] = res;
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
                                          title: const Text('Delete Document'),
                                          content: const Text(
                                            'Are you sure you want to delete this document?',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, false),
                                              child: const Text('Cancel'),
                                            ),
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, true),
                                              child: const Text(
                                                'Delete',
                                                style: TextStyle(color: Colors.red),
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
                                          await api.deleteVehicleDocument(doc['id']);
                                        }
                                        setState(() => _pendingDocuments.remove(doc));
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
class AddEditFactoryAssetDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const AddEditFactoryAssetDialog({super.key, this.initialData, this.onSaved});

  @override
  State<AddEditFactoryAssetDialog> createState() => _AddEditFactoryAssetDialogState();
}

class _AddEditFactoryAssetDialogState extends State<AddEditFactoryAssetDialog> {
  final _coordinator = FormValidationCoordinator();

  late TextEditingController _nameCtrl;
  late TextEditingController _notesCtrl;
  String _assetCategory = 'Machinery';
  String _assetType = 'General Asset';
  String _status = 'Active';
  bool _isSaving = false;

  List<String> _categoryOptions = [];
  List<String> _typeOptions = [];
  final List<String> _statusOptions = ['Active', 'In Maintenance', 'Inactive'];

  @override
  void initState() {
    super.initState();
    final api = Provider.of<ApiService>(context, listen: false);
    final d = widget.initialData ?? {};

    _nameCtrl = TextEditingController(
      text: d['name'] ?? d['factory_asset_name'] ?? '',
    );
    _notesCtrl = TextEditingController(
      text: d['notes'] ?? d['machine_notes'] ?? '',
    );

    final rawStatus = (d['status'] ?? 'Active').toString().trim();
    if (rawStatus.toLowerCase() == 'in maintenance') {
      _status = 'In Maintenance';
    } else if (rawStatus.toLowerCase() == 'inactive') {
      _status = 'Inactive';
    } else {
      _status = 'Active';
    }

    final rawCats = api.getConfigList('Asset Category', [
      'Machinery',
      'Electrical Equipment',
      'Tools',
      'Pipes & Fittings',
      'Lighting',
      'Factory Equipment',
      'Others',
    ]);
    
    // Also include categories from Factory Asset Type if not already present
    final legacyTypes = api.getConfigList('Factory Asset Type', ['Machinery', 'Electronics', 'Others']);
    
    // Unify "Other" and "Others" into a single "Others"
    final Set<String> uniqueCats = {};
    for (final cat in [...rawCats, ...legacyTypes]) {
      final trimmed = cat.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase() == 'other' || trimmed.toLowerCase() == 'others') {
        uniqueCats.add('Others');
      } else {
        uniqueCats.add(trimmed);
      }
    }
    _categoryOptions = uniqueCats.toList();

    var initialCat = d['asset_type']?.toString().trim();
    if (initialCat != null && initialCat.isNotEmpty) {
      if (initialCat.toLowerCase() == 'other' || initialCat.toLowerCase() == 'others') {
        initialCat = 'Others';
      }
      if (!_categoryOptions.contains(initialCat)) {
        _categoryOptions.add(initialCat);
      }
      _assetCategory = initialCat;
    } else if (_categoryOptions.isNotEmpty) {
      _assetCategory = _categoryOptions.first;
    }

    _loadTypeOptions();

    var initialType = d['particulars']?.toString().trim();
    if (initialType != null && initialType.isNotEmpty) {
      if (initialType.toLowerCase() == 'other' || initialType.toLowerCase() == 'others') {
        initialType = 'Others';
      }
      if (!_typeOptions.contains(initialType)) {
        _typeOptions.add(initialType);
      }
      _assetType = initialType;
    } else if (_typeOptions.isNotEmpty) {
      _assetType = _typeOptions.first;
    }
  }

  void _loadTypeOptions() {
    final api = Provider.of<ApiService>(context, listen: false);
    _typeOptions = api.getConfigList('Factory Asset Particular $_assetCategory', []);
    if (_typeOptions.isEmpty) {
      if (_assetCategory == 'Machinery') {
        _typeOptions = ['Spinning Machine 1', 'Spinning Machine 2', 'Fiber Extractor', '16 ft Screener', 'Pith Screener', 'Conveyor', 'Baler', 'General Machinery'];
      } else if (_assetCategory == 'Electrical Equipment' || _assetCategory == 'Electronics') {
        _typeOptions = ['Motor', 'Starter Panel', 'Main Switchboard', 'Capacitor Bank', 'Lighting System', 'Camera', 'General Electrical'];
      } else if (_assetCategory == 'Pipes & Fittings') {
        _typeOptions = ['Water Pipeline', 'Air Pressure Pipeline', 'Submersible Pump', 'Control Valves', 'General Piping'];
      } else if (_assetCategory == 'Tools') {
        _typeOptions = ['Welding Set', 'Drill Press', 'Angle Grinder', 'Hand Tools', 'General Tools'];
      } else {
        _typeOptions = api.getConfigList('Factory Asset Type', ['Processing Machine', 'Conveyor', 'Baler', 'Motor', 'Pump', 'General Asset', 'Others']);
      }
    }
    
    // Unify any Other/Others in type options as well
    final Set<String> uniqueTypes = {};
    for (final t in _typeOptions) {
      final trimmed = t.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase() == 'other' || trimmed.toLowerCase() == 'others') {
        uniqueTypes.add('Others');
      } else {
        uniqueTypes.add(trimmed);
      }
    }
    _typeOptions = uniqueTypes.toList();

    if (!_typeOptions.contains(_assetType)) {
      _assetType = _typeOptions.isNotEmpty ? _typeOptions.first : 'General Asset';
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) return;
    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final d = widget.initialData ?? {};
      final payload = {
        'factory_asset_name': _nameCtrl.text.trim(),
        'asset_number': d['asset_number'] ?? 'AST-${DateTime.now().millisecondsSinceEpoch % 100000}',
        'asset_type': _assetCategory,
        'particulars': _assetType,
        'company': d['company'] ?? '',
        'model': d['model'] ?? '',
        'serial_number': d['serial_number'] ?? '',
        'purchase_date': d['purchase_date'] ?? '',
        'purchase_cost': d['purchase_cost'] ?? 0.0,
        'installation_date': d['installation_date'] ?? '',
        'current_hours': d['current_hours'] ?? 0.0,
        'status': _status,
        'location': d['location'] ?? '',
        'notes': _notesCtrl.text.trim(),
      };

      if (d['factory_asset_id'] != null) {
        await api.updateFactoryAsset(d['factory_asset_id'] as int, payload);
      } else if (d['id'] != null) {
        await api.updateFactoryAsset(d['id'] as int, payload);
      } else {
        await api.addFactoryAsset(payload);
      }

      if (mounted) {
        Navigator.pop(context, true);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null
                  ? 'Factory Asset updated successfully!'
                  : 'Factory Asset added successfully!',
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
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 580),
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
                      isEdit ? 'Edit Factory Asset' : 'Add Factory Asset',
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
                  key: _coordinator.formKey,
                  autovalidateMode: _coordinator.autovalidateMode,
                  onChanged: _coordinator.onFormChanged,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppRequiredLegend(),
                        const SizedBox(height: 8),
                        ValidationSummaryBanner(coordinator: _coordinator),
                        // 1. Asset Category (Required)
                        DropdownButtonFormField<String>(
                          value: _categoryOptions.contains(_assetCategory)
                              ? _assetCategory
                              : (_categoryOptions.isNotEmpty
                                    ? _categoryOptions.first
                                    : null),
                          isExpanded: true,
                          decoration: appInputDecoration(
                            label: 'Asset Category',
                            required: true,
                            prefixIcon: const Icon(Icons.category_outlined, size: 20),
                          ),
                          items: _categoryOptions
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(c),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _assetCategory = val;
                                _loadTypeOptions();
                              });
                            }
                          },
                          validator: (v) =>
                              v == null || v.isEmpty ? 'Asset Category is required' : null,
                        ),
                        const SizedBox(height: 14),

                        // 2. Asset Type (Required)
                        ContextualLookupDropdown(
                          value: _typeOptions.contains(_assetType)
                              ? _assetType
                              : (_typeOptions.isNotEmpty ? _typeOptions.first : null),
                          isExpanded: true,
                          labelText: 'Asset Type *',
                          decoration: const InputDecoration(
                            labelText: 'Asset Type *',
                            border: OutlineInputBorder(),
                            isDense: true,
                            prefixIcon: Icon(Icons.construction_outlined, size: 20),
                          ),
                          items: _typeOptions,
                          lookupCategory: 'Factory Asset Type',
                          onRefreshRequested: () async {
                            _loadTypeOptions();
                          },
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _assetType = val);
                            }
                          },
                          validator: (v) =>
                              v == null || v.isEmpty ? 'Asset Type is required' : null,
                        ),
                        const SizedBox(height: 14),

                        // 3. Asset Name (Required)
                        TextFormField(
                          controller: _nameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Asset Name *',
                            hintText:
                                'e.g. Defibering Machine 1, High-Pressure Pump',
                            border: OutlineInputBorder(),
                            isDense: true,
                            prefixIcon: Icon(Icons.label_outline, size: 20),
                          ),
                          validator: (v) =>
                              v == null || v.trim().isEmpty ? 'Asset Name is required' : null,
                        ),
                        const SizedBox(height: 14),

                        // 4. Status (Required)
                        DropdownButtonFormField<String>(
                          value: _status,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Status *',
                            border: OutlineInputBorder(),
                            isDense: true,
                            prefixIcon: Icon(Icons.info_outline, size: 20),
                          ),
                          items: _statusOptions
                              .map(
                                (s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(s),
                                ),
                              )
                              .toList(),
                          onChanged: (val) {
                            if (val != null) setState(() => _status = val);
                          },
                        ),
                        const SizedBox(height: 14),

                        // 5. Additional Notes
                        TextFormField(
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Additional Notes',
                            hintText:
                                'Enter any additional details, remarks or specifications...',
                            border: OutlineInputBorder(),
                            isDense: true,
                            prefixIcon: Icon(Icons.note_alt_outlined, size: 20),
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
                      isEdit ? 'Update Factory Asset' : 'Add Factory Asset',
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
  final _coordinator = FormValidationCoordinator();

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
  late TextEditingController _headcountCtrl;
  late TextEditingController _rateCtrl;

  final TransactionService _txnService = TransactionService();
  List<Map<String, dynamic>> _accountsList = [];
  String? _selectedPaymentAccount;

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

  bool get _isWorkerFood {
    final lower = _expenseType.toLowerCase();
    return lower.contains('food') || lower.contains('tea') || lower.contains('snack');
  }

  void _updateWorkerFoodTotal() {
    if (_isWorkerFood) {
      final qty = int.tryParse(_headcountCtrl.text.trim()) ?? 0;
      final rate = double.tryParse(_rateCtrl.text.trim()) ?? 0.0;
      final total = qty > 0 && rate >= 0 ? (qty * rate) : 0.0;
      if (total > 0 || qty > 0) {
        _totalCostCtrl.text = total.toStringAsFixed(2);
      }
      final paid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
      final pending = total - paid;
      _pendingAmountCtrl.text = pending > 0 ? pending.toStringAsFixed(2) : '0.00';
    }
  }

  Future<void> _loadPaymentAccounts() async {
    try {
      final list = await _txnService.getAccountsWithBalances();
      if (mounted) {
        setState(() {
          _accountsList = list;
          if (_selectedPaymentAccount == null && list.isNotEmpty) {
            final defAcc = TransactionService.pickDefaultAccount(list) ?? list.first;
            _selectedPaymentAccount = defAcc['name']?.toString();
          }
        });
      }
    } catch (_) {}
  }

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
    _machineExpenseTypes = api.getConfigList('Factory Asset Expense Type', [
      'Service',
      'Repair',
      'Worker Food / Tea / Snacks',
      'Electricity',
      'Consumables',
      'Other',
    ]);
    if (!_machineExpenseTypes.contains('Worker Food / Tea / Snacks')) {
      _machineExpenseTypes.insert(2, 'Worker Food / Tea / Snacks');
    }
    _paymentMethods = api.getConfigList('Payment Account Type', [
      'Cash',
      'Bank Transfer',
      'UPI',
      'Cheque',
      'Other',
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
      text: (d['total_amount'] ?? d['amount'] ?? 0.0) > 0 ? (d['total_amount'] ?? d['amount']).toString() : '',
    );
    _paidAmountCtrl = TextEditingController(
      text: (d['paid_amount'] ?? 0.0) > 0 ? d['paid_amount'].toString() : '',
    );
    _pendingAmountCtrl = TextEditingController(
      text: (d['pending_amount'] ?? 0.0) > 0
          ? d['pending_amount'].toString()
          : '',
    );

    _headcountCtrl = TextEditingController(
      text: d['quantity'] != null && (d['quantity'] as num) > 0
          ? (d['quantity'] as num).toInt().toString()
          : '1',
    );
    _rateCtrl = TextEditingController(
      text: d['unit_price'] != null && (d['unit_price'] as num) > 0
          ? d['unit_price'].toString()
          : '',
    );

    _selectedPaymentAccount = d['payment_account']?.toString() ?? d['payment_method']?.toString();

    _vendorCtrl = TextEditingController(text: d['vendor'] ?? '');
    _billNumCtrl = TextEditingController(text: d['bill_number'] ?? '');
    _notesCtrl = TextEditingController(text: d['notes'] ?? '');
    _customPartCtrl = TextEditingController(
      text: d['custom_spare_part_name'] ?? '',
    );
    _billPhotoPath = d['bill_photo_path'];

    if (d['expense_type'] != null) {
      _expenseType = d['expense_type'];
      if (!_machineExpenseTypes.contains(_expenseType)) {
        _machineExpenseTypes.add(_expenseType);
      }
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
    _headcountCtrl.addListener(_updateWorkerFoodTotal);
    _rateCtrl.addListener(_updateWorkerFoodTotal);

    _loadAssets();
    _loadDbCategories();
    _loadPaymentAccounts();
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
            'Factory Spare Part Category',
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
            'Factory Spare Part Name',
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

    final subtotal = CalculationService.calculateMaintenanceSubtotal(
      baseCost: baseCost,
      labourCost: labour,
      serviceCharges: service,
      transportCharges: transport,
      otherCharges: other,
    );
    final total = CalculationService.calculateMaintenanceTotal(
      subtotal: subtotal,
      discount: discount,
      tax: tax,
    );

    if (total > 0 || subtotal > 0) {
      _totalCostCtrl.text = total.toStringAsFixed(2);
    } else {
      _totalCostCtrl.text = '';
    }

    final paid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final pending = CalculationService.calculatePendingBalance(
      totalAmount: total, 
      paidAmount: paid,
    );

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
            orElse: () => <String, dynamic>{},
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
        (isVehicle ? asset['vehicle_type'] : asset['asset_type']);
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
    _coordinator.dispose();
    _baseCostCtrl.removeListener(_updateTotalCost);
    _labourCostCtrl.removeListener(_updateTotalCost);
    _serviceChargesCtrl.removeListener(_updateTotalCost);
    _transportationCostCtrl.removeListener(_updateTotalCost);
    _otherChargesCtrl.removeListener(_updateTotalCost);
    _discountCtrl.removeListener(_updateTotalCost);
    _taxCtrl.removeListener(_updateTotalCost);
    _paidAmountCtrl.removeListener(_updateTotalCost);
    _headcountCtrl.removeListener(_updateWorkerFoodTotal);
    _rateCtrl.removeListener(_updateWorkerFoodTotal);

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
    _headcountCtrl.dispose();
    _rateCtrl.dispose();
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
    if (!await _coordinator.validateAndFocus()) return;
    final isVehicle = _selectedAssetType == 'VEHICLE';
    if (isVehicle && _selectedAssetId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please select a vehicle!')));
      return;
    }

    if (_isWorkerFood) {
      final headcount = int.tryParse(_headcountCtrl.text.trim()) ?? 0;
      final rate = double.tryParse(_rateCtrl.text.trim()) ?? -1.0;
      if (headcount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Headcount must be a positive whole number (> 0)!')),
        );
        return;
      }
      if (rate < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Rate per person cannot be negative!')),
        );
        return;
      }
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
    if (amount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Total Amount cannot be negative!')),
      );
      return;
    }

    final double paidAmount = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    if (paidAmount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paid Amount cannot be negative!')),
      );
      return;
    }
    if (paidAmount > amount) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paid Amount cannot exceed Total Amount!')),
      );
      return;
    }
    final double pendingAmount = (amount - paidAmount) > 0 ? (amount - paidAmount) : 0.0;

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
        'description': description.isNotEmpty
            ? description
            : (_isWorkerFood
                ? 'Worker Food / Refreshments (${_headcountCtrl.text.trim()} persons @ ${FormatService.currencySymbol}${_rateCtrl.text.trim()})'
                : 'Factory Expense - $_expenseType'),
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
        'total_amount': amount,
        'paid_amount': paidAmount,
        'pending_amount': pendingAmount,
        'payment_status': paidAmount >= amount && amount > 0
            ? 'Paid'
            : (paidAmount > 0 ? 'Partially Paid' : 'Unpaid'),
        'amount': amount,
        'vendor': _vendorCtrl.text.trim(),
        'bill_number': _billNumCtrl.text.trim(),
        'payment_account': _selectedPaymentAccount ?? _paymentMethod,
        'payment_method': _paymentMethod,
        'bill_photo_path': _billPhotoPath,
        'notes': _notesCtrl.text.trim(),
        'quantity': _isWorkerFood ? (int.tryParse(_headcountCtrl.text.trim()) ?? 1) : null,
        'unit_price': _isWorkerFood ? (double.tryParse(_rateCtrl.text.trim()) ?? 0.0) : null,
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
      orElse: () => <String, dynamic>{},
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
                        // Asset Selector
                        if (widget.preselectedAssetId == null) ...[
                          DropdownButtonFormField<int?>(
                            isExpanded: true,
                            value: _selectedAssetId,
                            decoration: appInputDecoration(
                              label: isVehicle ? 'Select Vehicle' : 'Related Asset (Optional)',
                              required: isVehicle,
                              hintText: isVehicle ? 'Choose vehicle' : 'None / General Factory Expense',
                            ),
                            validator: isVehicle ? (v) => AppValidators.requiredDropdown(v, 'Vehicle') : null,
                            items: [
                              if (!isVehicle)
                                const DropdownMenuItem<int?>(
                                  value: null,
                                  child: Text('None / General Factory Expense (No Asset)'),
                                ),
                              ..._assets.map((a) {
                                final typeIcon = a['asset_type'] == 'VEHICLE'
                                    ? '🚚 '
                                    : '⚙️ ';
                                final label =
                                    '$typeIcon${a['identifier'] ?? a['name']} (${a['company'] ?? ''})';
                                return DropdownMenuItem<int?>(
                                  value: a['id'] as int,
                                  child: Text(label),
                                );
                              }),
                            ],
                            onChanged: (val) {
                              setState(() {
                                _selectedAssetId = val;
                                if (val != null) {
                                  final a = _assets.firstWhere(
                                    (x) => x['id'] == val,
                                    orElse: () => <String, dynamic>{},
                                  );
                                  if (a.isNotEmpty) {
                                    _selectedAssetType = a['asset_type'];
                                    _syncAssetDetailType(a);
                                  }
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
                                    FormatService.formatDate(_expenseDate),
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
                                                      InputDecoration(
                                                        labelText:
                                                            'Unit Price (${FormatService.currencySymbol}) *',
                                                        prefixText: '${FormatService.currencySymbol} ',
                                                        border:
                                                            const OutlineInputBorder(),
                                                        isDense: true,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: InputDecorator(
                                                  decoration:
                                                      InputDecoration(
                                                        labelText: 'Total Cost',
                                                        prefixText: '${FormatService.currencySymbol} ',
                                                        border:
                                                            const OutlineInputBorder(),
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
                        // Worker Food Calculation Card
                        if (_isWorkerFood) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.restaurant_menu,
                                      size: 18,
                                      color: Colors.amber.shade900,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Worker Food / Refreshment Details',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: Colors.amber.shade900,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: _headcountCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Quantity (Headcount) *',
                                          hintText: 'e.g. 15',
                                          border: OutlineInputBorder(),
                                          isDense: true,
                                          prefixIcon: Icon(Icons.people, size: 18),
                                        ),
                                        validator: (v) {
                                          if (!_isWorkerFood) return null;
                                          final n = int.tryParse(v?.trim() ?? '');
                                          if (n == null || n <= 0) {
                                            return 'Must be positive integer';
                                          }
                                          return null;
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _rateCtrl,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                          labelText: 'Rate per Person (${FormatService.currencySymbol}) *',
                                          hintText: 'e.g. 40',
                                          prefixText: '${FormatService.currencySymbol} ',
                                          border: const OutlineInputBorder(),
                                          isDense: true,
                                        ),
                                        validator: (v) {
                                          if (!_isWorkerFood) return null;
                                          final n = double.tryParse(v?.trim() ?? '');
                                          if (n == null || n < 0) {
                                            return 'Cannot be negative';
                                          }
                                          return null;
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Formula: Total (${FormatService.currencySymbol}) = Headcount × Rate per Person',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.amber.shade900,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // Description (Optional)
                        TextFormField(
                          controller: _descCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Description (Optional)',
                            hintText:
                                'e.g. Morning tea & snacks, routine upkeep, service notes',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Standard Non-Spare-Part Cost Breakdown (Hidden for Worker Food)
                        if (!_isWorkerFood && _expenseType != 'Spare Parts') ...[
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
                                  'Cost Breakdown (Optional)',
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
                                  decoration: InputDecoration(
                                    labelText: 'Base Cost / Material Cost (${FormatService.currencySymbol})',
                                    prefixText: '${FormatService.currencySymbol} ',
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _labourCostCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Labour Cost (${FormatService.currencySymbol})',
                                    prefixText: '${FormatService.currencySymbol} ',
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _serviceChargesCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Service Charges (${FormatService.currencySymbol})',
                                    prefixText: '${FormatService.currencySymbol} ',
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _transportationCostCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Transportation / Delivery (${FormatService.currencySymbol})',
                                    prefixText: '${FormatService.currencySymbol} ',
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextFormField(
                                  controller: _otherChargesCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    labelText: 'Other Charges (${FormatService.currencySymbol})',
                                    prefixText: '${FormatService.currencySymbol} ',
                                    border: const OutlineInputBorder(),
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
                                        decoration: InputDecoration(
                                          labelText: 'Discount (${FormatService.currencySymbol})',
                                          prefixText: '${FormatService.currencySymbol} ',
                                          border: const OutlineInputBorder(),
                                          isDense: true,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextFormField(
                                        controller: _taxCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: InputDecoration(
                                          labelText: 'Tax / GST (${FormatService.currencySymbol})',
                                          prefixText: '${FormatService.currencySymbol} ',
                                          border: const OutlineInputBorder(),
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
                        ],

                        // Total Cost Display
                        TextFormField(
                          controller: _totalCostCtrl,
                          readOnly: _expenseType == 'Spare Parts' || _isWorkerFood,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'Total Cost (${FormatService.currencySymbol}) *',
                            prefixText: '${FormatService.currencySymbol} ',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            fillColor: (_expenseType == 'Spare Parts' || _isWorkerFood)
                                ? Colors.grey.shade100
                                : null,
                            filled: (_expenseType == 'Spare Parts' || _isWorkerFood),
                          ),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Colors.teal.shade900,
                          ),
                          validator: (v) {
                            final val = double.tryParse(v ?? '');
                            if (val == null || val < 0) {
                              return 'Enter valid amount (>= 0)';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _paidAmountCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Paid Amount (${FormatService.currencySymbol}) *',
                                  prefixText: '${FormatService.currencySymbol} ',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                                validator: (v) {
                                  final p = double.tryParse(v ?? '');
                                  if (p == null || p < 0) return 'Must be >= 0';
                                  final total = double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0;
                                  if (p > total) return 'Cannot exceed Total';
                                  return null;
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: _pendingAmountCtrl,
                                readOnly: true,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: 'Pending / Outstanding (${FormatService.currencySymbol})',
                                  prefixText: '${FormatService.currencySymbol} ',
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
                                  hintText: 'e.g. ABC Auto Spares / General Store',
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

                        // Payment Account & Payment Type
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _accountsList.any((a) => a['name']?.toString() == _selectedPaymentAccount)
                                    ? _selectedPaymentAccount
                                    : (_accountsList.isNotEmpty ? _accountsList.first['name']?.toString() : null),
                                decoration: const InputDecoration(
                                  labelText: 'Payment Account *',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  prefixIcon: Icon(Icons.account_balance_wallet_outlined, size: 18),
                                ),
                                items: _accountsList.map((acc) {
                                  final name = acc['name']?.toString() ?? 'Cash';
                                  final type = acc['type']?.toString() ?? 'Cash';
                                  final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
                                  return DropdownMenuItem<String>(
                                    value: name,
                                    child: Text(
                                      '$name ($type) - ${FormatService.currencySymbol}${bal.toStringAsFixed(2)}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) => setState(() => _selectedPaymentAccount = val),
                                validator: (v) => v == null ? 'Select account' : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _paymentMethod,
                                decoration: const InputDecoration(
                                  labelText: 'Payment Type *',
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
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Upload Bill / Receipt Button
                        Row(
                          children: [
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
                                      : 'Upload Bill / Receipt Photo',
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
  final _coordinator = FormValidationCoordinator();

  int? _selectedAssetId;
  String? _selectedAssetType;
  String? _currentAssetTypeDetail;

  late TextEditingController _typeCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _partsCostCtrl;
  late TextEditingController _labourCostCtrl;
  late TextEditingController _otherChargesCtrl;
  late TextEditingController _discountCtrl;
  late TextEditingController _costCtrl;
  late TextEditingController _paidAmountCtrl;
  late TextEditingController _pendingAmountCtrl;
  late TextEditingController _nextKmCtrl;
  late TextEditingController _nextHoursCtrl;
  late TextEditingController _notesCtrl;
  late TextEditingController _vendorCtrl;
  late TextEditingController _billNumCtrl;

  String _paymentType = 'Cash';
  String? _selectedPaymentAccount;
  List<Map<String, dynamic>> _accountsList = [];
  List<String> _paymentMethods = [];
  final TransactionService _txnService = TransactionService();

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
    _paymentMethods = api.getConfigList('Payment Account Type', [
      'Cash',
      'Bank Transfer',
      'UPI',
      'Cheque',
      'Other',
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
    _otherChargesCtrl = TextEditingController(
      text: d['other_charges'] != null && (d['other_charges'] as num) > 0
          ? d['other_charges'].toString()
          : '',
    );
    _discountCtrl = TextEditingController(
      text: d['discount'] != null && (d['discount'] as num) > 0
          ? d['discount'].toString()
          : '',
    );
    _costCtrl = TextEditingController(
      text: d['cost'] != null ? d['cost'].toString() : '0',
    );
    _paidAmountCtrl = TextEditingController(
      text: (d['paid_amount'] != null && (d['paid_amount'] as num) > 0)
          ? d['paid_amount'].toString()
          : (d['cost'] != null ? d['cost'].toString() : ''),
    );
    _pendingAmountCtrl = TextEditingController(
      text: (d['unpaid_amount'] ?? d['pending_amount'] != null && ((d['unpaid_amount'] ?? d['pending_amount']) as num) > 0)
          ? (d['unpaid_amount'] ?? d['pending_amount']).toString()
          : '',
    );
    _paymentType = d['payment_account_type'] ?? 'Cash';
    if (!_paymentMethods.contains(_paymentType)) _paymentType = _paymentMethods.first;
    _selectedPaymentAccount = d['payment_account']?.toString();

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
    _otherChargesCtrl.addListener(_updateTotalCost);
    _discountCtrl.addListener(_updateTotalCost);
    _costCtrl.addListener(_onCostOrPaidChanged);
    _paidAmountCtrl.addListener(_onCostOrPaidChanged);

    _loadAssetsAndParts();
    _loadDbCategoriesMaint();
    _loadPaymentAccounts();
  }

  Future<void> _loadPaymentAccounts() async {
    try {
      final list = await _txnService.getAccountsWithBalances();
      if (mounted) {
        setState(() {
          _accountsList = list;
          if (_selectedPaymentAccount == null && list.isNotEmpty) {
            final defAcc = TransactionService.pickDefaultAccount(list) ?? list.first;
            _selectedPaymentAccount = defAcc['name']?.toString();
          }
        });
      }
    } catch (_) {}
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
            'Factory Spare Part Category',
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
            'Factory Spare Part Name',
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
    }
    _updateTotalCost();
  }

  void _updateTotalCost() {
    final parts = double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0;
    final labour = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
    final other = double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0;
    final discount = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;

    final preDiscountTotal = parts + labour + other;
    final netTotal = (preDiscountTotal - discount) > 0 ? (preDiscountTotal - discount) : 0.0;

    if (parts > 0 || labour > 0 || other > 0 || discount > 0) {
      _costCtrl.text = netTotal.toStringAsFixed(2);
    }
    _onCostOrPaidChanged();
  }

  void _onCostOrPaidChanged() {
    final total = double.tryParse(_costCtrl.text.trim()) ?? 0.0;
    final paid = double.tryParse(_paidAmountCtrl.text.trim()) ?? total;
    final pending = (total - paid) > 0 ? (total - paid) : 0.0;
    _pendingAmountCtrl.text = pending.toStringAsFixed(2);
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
            orElse: () => <String, dynamic>{},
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
        (isVehicle ? asset['vehicle_type'] : asset['asset_type']);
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
    _coordinator.dispose();
    _partsCostCtrl.removeListener(_updateTotalCost);
    _labourCostCtrl.removeListener(_updateTotalCost);
    _otherChargesCtrl.removeListener(_updateTotalCost);
    _discountCtrl.removeListener(_updateTotalCost);
    _costCtrl.removeListener(_onCostOrPaidChanged);
    _paidAmountCtrl.removeListener(_onCostOrPaidChanged);
    for (var r in _partsRows) {
      r.dispose();
    }
    _typeCtrl.dispose();
    _descCtrl.dispose();
    _partsCostCtrl.dispose();
    _labourCostCtrl.dispose();
    _otherChargesCtrl.dispose();
    _discountCtrl.dispose();
    _costCtrl.dispose();
    _paidAmountCtrl.dispose();
    _pendingAmountCtrl.dispose();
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
    if (!await _coordinator.validateAndFocus()) return;
    if (_selectedAssetId == null) return;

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

    final parts = double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0;
    final labour = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
    final other = double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0;
    final discount = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final preDiscountTotal = parts + labour + other;

    if (preDiscountTotal > 0 && discount > preDiscountTotal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Discount cannot exceed pre-discount total (Parts + Labour + Other)!')),
      );
      return;
    }

    final double totalCost = double.tryParse(_costCtrl.text.trim()) ?? 0.0;
    if (totalCost < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Total Cost cannot be negative!')),
      );
      return;
    }

    final double paidAmount = double.tryParse(_paidAmountCtrl.text.trim()) ?? totalCost;
    if (paidAmount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paid Amount cannot be negative!')),
      );
      return;
    }
    if (paidAmount > totalCost) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paid Amount cannot exceed Total Cost!')),
      );
      return;
    }
    final double outstanding = (totalCost - paidAmount) > 0 ? (totalCost - paidAmount) : 0.0;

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
        'parts_cost': parts,
        'labour_cost': labour,
        'other_charges': other,
        'discount': discount,
        'cost': totalCost,
        'total_amount': totalCost,
        'paid_amount': paidAmount,
        'unpaid_amount': outstanding,
        'pending_amount': outstanding,
        'payment_account': _selectedPaymentAccount ?? 'Cash',
        'payment_account_type': _paymentType,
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
      orElse: () => <String, dynamic>{},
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
                        // Asset Selector
                        if (widget.preselectedAssetId == null) ...[
                          DropdownButtonFormField<int>(
                            isExpanded: true,
                            value: _selectedAssetId,
                            decoration: appInputDecoration(
                              label: 'Select Asset',
                              required: true,
                              hintText: 'Choose asset',
                            ),
                            validator: (v) => AppValidators.requiredDropdown(v, 'Asset'),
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
                                  orElse: () => <String, dynamic>{},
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
                                    FormatService.formatDate(_maintDate),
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
                                                    InputDecoration(
                                                      labelText:
                                                          'Unit Price (${FormatService.currencySymbol}) *',
                                                      prefixText: '${FormatService.currencySymbol} ',
                                                      border:
                                                          const OutlineInputBorder(),
                                                      isDense: true,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: InputDecorator(
                                                decoration:
                                                    InputDecoration(
                                                      labelText: 'Total Cost',
                                                      prefixText: '${FormatService.currencySymbol} ',
                                                      border:
                                                          const OutlineInputBorder(),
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

                        // Cost Breakdown (10-Field Spec)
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
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Cost Summary & Calculations',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Colors.teal,
                                    ),
                                  ),
                                  Text(
                                    'Pre-discount: ${FormatService.currencySymbol}${((double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0) + (double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0) + (double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0)).toStringAsFixed(2)}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.teal.shade800,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _partsCostCtrl,
                                      readOnly: _partsRows.isNotEmpty,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: _partsRows.isNotEmpty
                                            ? 'Parts Cost (Auto calculated)'
                                            : 'Parts Cost (${FormatService.currencySymbol})',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _labourCostCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: 'Labour Cost (${FormatService.currencySymbol})',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _otherChargesCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: 'Other Charges (${FormatService.currencySymbol})',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _discountCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: 'Discount (${FormatService.currencySymbol})',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      controller: _costCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: 'Total Amount (${FormatService.currencySymbol}) *',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                        fillColor: Colors.grey.shade100,
                                        filled: true,
                                      ),
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.teal.shade900,
                                      ),
                                      validator: (v) {
                                        final val = double.tryParse(v ?? '');
                                        if (val == null || val < 0) return 'Cannot be negative';
                                        return null;
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _paidAmountCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: InputDecoration(
                                        labelText: 'Paid / Cash (${FormatService.currencySymbol}) *',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      validator: (v) {
                                        final p = double.tryParse(v ?? '');
                                        if (p == null || p < 0) return 'Must be >= 0';
                                        final total = double.tryParse(_costCtrl.text.trim()) ?? 0.0;
                                        if (p > total) return 'Cannot exceed Total';
                                        return null;
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextFormField(
                                      controller: _pendingAmountCtrl,
                                      readOnly: true,
                                      keyboardType: TextInputType.number,
                                      decoration: InputDecoration(
                                        labelText: 'Outstanding (${FormatService.currencySymbol})',
                                        prefixText: '${FormatService.currencySymbol} ',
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
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Payment Account & Payment Type
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _accountsList.any((a) => a['name']?.toString() == _selectedPaymentAccount)
                                    ? _selectedPaymentAccount
                                    : (_accountsList.isNotEmpty ? _accountsList.first['name']?.toString() : null),
                                decoration: const InputDecoration(
                                  labelText: 'Payment Account *',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  prefixIcon: Icon(Icons.account_balance_wallet_outlined, size: 18),
                                ),
                                items: _accountsList.map((acc) {
                                  final name = acc['name']?.toString() ?? 'Cash';
                                  final type = acc['type']?.toString() ?? 'Cash';
                                  final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
                                  return DropdownMenuItem<String>(
                                    value: name,
                                    child: Text(
                                      '$name ($type) - ${FormatService.currencySymbol}${bal.toStringAsFixed(2)}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) => setState(() => _selectedPaymentAccount = val),
                                validator: (v) => v == null ? 'Select account' : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                isExpanded: true,
                                value: _paymentType,
                                decoration: const InputDecoration(
                                  labelText: 'Payment Type *',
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
                                  () => _paymentType = val ?? 'Cash',
                                ),
                              ),
                            ),
                          ],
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
                                        ? FormatService.formatDate(_nextDueDate!)
                                        : FormatService.dateFormat.toUpperCase(),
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
  final _coordinator = FormValidationCoordinator();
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
    _coordinator.dispose();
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
    if (!await _coordinator.validateAndFocus()) return;
    if (_pickedFilePath == null) return;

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
        constraints: BoxConstraints(
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: SingleChildScrollView(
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
                key: _coordinator.formKey,
                autovalidateMode: _coordinator.autovalidateMode,
                onChanged: _coordinator.onFormChanged,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: AppRequiredLegend(),
                    ),
                    ValidationSummaryBanner(coordinator: _coordinator),
                    ContextualLookupDropdown(
                      value: _documentType,
                      items: _documentTypes,
                      lookupCategory: widget.assetType == 'VEHICLE'
                          ? 'Vehicle Document Type'
                          : 'Machine Document Type',
                      labelText: 'Document Type',
                      isRequired: true,
                      isDense: true,
                      validator: (v) => AppValidators.requiredDropdown(v, 'Document Type'),
                      onChanged: (val) =>
                          setState(() => _documentType = val ?? 'Repair Bill'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _descCtrl,
                      decoration: appInputDecoration(
                        label: 'Description / Remarks',
                        hintText: 'e.g. 2026 Insurance Policy copy',
                      ),
                    ),
                    const SizedBox(height: 16),
                    FormField<String?>(
                      key: ValueKey('upload_doc_${_pickedFilePath ?? ''}'),
                      initialValue: _pickedFilePath,
                      validator: (_) => (_pickedFilePath == null || _pickedFilePath!.trim().isEmpty)
                          ? 'Please select an image or document'
                          : null,
                      builder: (fileState) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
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
                                  color: fileState.hasError
                                      ? const Color(0xFFC62828)
                                      : (_pickedFilePath != null
                                          ? Colors.teal
                                          : Colors.grey.shade400),
                                  width: fileState.hasError ? 1.5 : 1,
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
                                    color: fileState.hasError
                                        ? const Color(0xFFC62828)
                                        : (_pickedFilePath != null
                                            ? Colors.teal
                                            : Colors.grey.shade600),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _pickedFilePath != null
                                        ? p.basename(_pickedFilePath!)
                                        : 'Click to select Bill / Document photo *',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                      color: fileState.hasError
                                          ? const Color(0xFFC62828)
                                          : (_pickedFilePath != null
                                              ? Colors.teal.shade800
                                              : Theme.of(context).colorScheme.onSurface),
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Supports JPG, PNG, receipts',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (fileState.hasError)
                            Padding(
                              padding: const EdgeInsets.only(left: 12, top: 6),
                              child: Text(
                                fileState.errorText!,
                                style: const TextStyle(color: Color(0xFFC62828), fontSize: 12, fontWeight: FontWeight.w500),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _isSaving ? null : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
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

typedef AddEditMachineDialog = AddEditFactoryAssetDialog;
