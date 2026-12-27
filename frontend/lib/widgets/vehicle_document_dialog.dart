import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';

class VehicleDocumentDialog extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final int? vehicleId;
  final VoidCallback? onSaved;

  const VehicleDocumentDialog({
    super.key,
    this.initialData,
    this.vehicleId,
    this.onSaved,
  });

  @override
  State<VehicleDocumentDialog> createState() => _VehicleDocumentDialogState();
}

class _VehicleDocumentDialogState extends State<VehicleDocumentDialog> {
  final _coordinator = FormValidationCoordinator();

  String _docType = '';
  final _providerCtrl = TextEditingController();
  final _numberCtrl = TextEditingController();
  DateTime? _effectiveDate;
  DateTime? _expiryDate;
  String _status = 'Active';
  final _commentsCtrl = TextEditingController();
  String? _filePath;
  String? _fileName;

  List<String> _docTypes = [];
  List<String> _statusOptions = ['Active', 'Expired', 'Revoked'];
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final api = Provider.of<ApiService>(context, listen: false);
    _docTypes = api.getConfigList('Vehicle Document Type', [
      'RC',
      'Insurance',
      'Pollution Certificate',
      'Battery Document',
    ]);

    if (widget.initialData != null) {
      final d = widget.initialData!;
      _docType = d['document_type'];
      _providerCtrl.text = d['provider'] ?? '';
      _numberCtrl.text = d['document_number'] ?? '';
      _status = d['status'] ?? 'Active';
      _commentsCtrl.text = d['comments'] ?? '';
      _filePath = d['file_path'];
      _fileName = d['file_name'];

      if (d['effective_date'] != null)
        _effectiveDate = DateTime.tryParse(d['effective_date'].toString());
      if (d['expiry_date'] != null)
        _expiryDate = DateTime.tryParse(d['expiry_date'].toString());
    }

    if (!_docTypes.contains(_docType) && _docTypes.isNotEmpty) {
      _docType = _docTypes.first;
    }

    setState(() => _isLoading = false);
  }

  Future<void> _pickDate(bool isEffective) async {
    final dt = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2050),
    );
    if (dt != null) {
      setState(() {
        if (isEffective)
          _effectiveDate = dt;
        else
          _expiryDate = dt;
      });
    }
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty && result.first.path != null) {
      setState(() {
        _filePath = result.first.path!;
        _fileName = result.first.name;
      });
    }
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (_effectiveDate != null &&
        _expiryDate != null &&
        _expiryDate!.isBefore(_effectiveDate!)) {
      return;
    }

    setState(() => _isSaving = true);

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final payload = {
        if (widget.vehicleId != null) 'vehicle_id': widget.vehicleId,
        'document_type': _docType,
        'provider': _providerCtrl.text.trim(),
        'document_number': _numberCtrl.text.trim(),
        'effective_date': _effectiveDate?.toIso8601String().split('T')[0],
        'expiry_date': _expiryDate?.toIso8601String().split('T')[0],
        'status': _status,
        'comments': _commentsCtrl.text.trim(),
        'file_path': _filePath,
        'file_name': _fileName,
      };

      if (widget.vehicleId == null) {
        if (mounted) Navigator.pop(context, payload);
        return;
      }

      if (widget.initialData != null) {
        await api.updateVehicleDocument(widget.initialData!['id'], payload);
      } else {
        await api.addVehicleDocument(payload);
      }

      if (mounted) {
        Navigator.pop(context, payload);
        widget.onSaved?.call();
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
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

    return AlertDialog(
      title: Text(
        widget.initialData != null ? 'Edit Document' : 'Add Document',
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
                value: _docTypes.contains(_docType) ? _docType : null,
                items: _docTypes,
                lookupCategory: 'Vehicle Document Type',
                labelText: 'Document Type',
                isRequired: true,
                hintText: 'Select document type',
                isDense: true,
                onChanged: (val) {
                  if (val != null) setState(() => _docType = val);
                },
                onRefreshRequested: _loadConfig,
                validator: (v) => AppValidators.requiredDropdown(v, 'Document Type'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _providerCtrl,
                decoration: appInputDecoration(
                  label: 'Provider',
                  hintText: 'Enter insurance / issuing authority',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _numberCtrl,
                decoration: appInputDecoration(
                  label: 'Document Number',
                  hintText: 'Enter policy or certificate number',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _pickDate(true),
                      child: InputDecorator(
                        decoration: appInputDecoration(
                          label: 'Effective Date',
                          hintText: 'Select date',
                        ),
                        child: Text(
                          _effectiveDate != null
                              ? FormatService.formatDate(_effectiveDate)
                              : 'Select date',
                          style: _effectiveDate == null
                              ? TextStyle(color: Theme.of(context).hintColor, fontSize: 13)
                              : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FormField<DateTime?>(
                      key: ValueKey('veh_exp_${_expiryDate?.millisecondsSinceEpoch}'),
                      initialValue: _expiryDate,
                      validator: (_) {
                        if (_effectiveDate != null &&
                            _expiryDate != null &&
                            _expiryDate!.isBefore(_effectiveDate!)) {
                          return 'Cannot be before Effective Date';
                        }
                        return null;
                      },
                      builder: (state) => InkWell(
                        onTap: () => _pickDate(false),
                        child: InputDecorator(
                          decoration: appInputDecoration(
                            label: 'Expiry Date',
                            hintText: 'Select date',
                            errorText: state.errorText,
                          ),
                          child: Text(
                            _expiryDate != null
                                ? FormatService.formatDate(_expiryDate)
                                : 'Select date',
                            style: _expiryDate == null
                                ? TextStyle(color: Theme.of(context).hintColor, fontSize: 13)
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _status,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Status',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: _statusOptions
                    .map((t) => DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: (val) => setState(() => _status = val!),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _commentsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Comments',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                title: Text(
                  _fileName ?? 'No file selected',
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.attach_file),
                  onPressed: _pickFile,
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
          onPressed: _isSaving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
