import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/format_service.dart';
import '../../widgets/document_capture_helper.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/asset_picture_widget.dart';
import '../../widgets/dynamic_form_renderer.dart';
import '../../widgets/form_validation_helper.dart';

class AssetFormScreen extends StatefulWidget {
  final Map<String, dynamic>? asset; // If null, mode is Create; else Edit
  final AssetService? assetService;
  final AssetConfigService? configService;

  const AssetFormScreen({
    super.key,
    this.asset,
    this.assetService,
    this.configService,
  });

  @override
  State<AssetFormScreen> createState() => _AssetFormScreenState();
}

class _AssetFormScreenState extends State<AssetFormScreen> {
  final _coordinator = FormValidationCoordinator();
  final GlobalKey<DynamicFormRendererState> _dynamicFormKey = GlobalKey<DynamicFormRendererState>();

  late final AssetService _assetService = widget.assetService ?? AssetService();
  late final AssetConfigService _configService = widget.configService ?? AssetConfigService();
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool _isLoading = false;
  List<Map<String, dynamic>> _assetTypes = [];
  Map<String, dynamic>? _selectedType;
  Map<String, dynamic>? _formSchema;

  // Staged statutory documents: requirementId -> List of document metadata
  final Map<int, List<Map<String, dynamic>>> _stagedDocuments = {};
  Uint8List? _stagedPictureBytes;
  String? _stagedPictureFileName;
  bool _removeExistingPicture = false;
  int? _existingPictureId;

  // Core Controllers
  late TextEditingController _codeCtrl;
  late TextEditingController _nameCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _serialCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _costCtrl;
  late TextEditingController _salvageCtrl;
  late TextEditingController _notesCtrl;

  DateTime? _purchaseDate;
  String _status = 'Active';
  final Map<int, dynamic> _initialDynamicValues = {};

  bool get _isEdit => widget.asset != null;
  bool _isSystemAdmin = false;
  Set<String> _protectedFieldCodes = {'asset_code', 'name'};

  bool _isCoreFieldProtected(String fieldCode) {
    return _protectedFieldCodes.contains(fieldCode.toLowerCase());
  }

  bool _isCoreFieldExpiry(String fieldCode) {
    final dynamic coreFields = _formSchema?['asset_type']?['core_fields'] ?? _selectedType?['core_fields'];
    if (coreFields is! List) return false;
    final codeLower = fieldCode.toLowerCase();
    for (final f in coreFields) {
      if (f is Map && (f['field_code']?.toString().toLowerCase() ?? '') == codeLower) {
        if (f['is_expiry_date'] == true) return true;
        final raw = f['validation_rules'];
        if (raw is String && raw.isNotEmpty) {
          try {
            final parsed = jsonDecode(raw);
            if (parsed is Map && parsed['is_expiry_date'] == true) return true;
          } catch (_) {}
        }
      }
    }
    return false;
  }

  bool get _showCoreSpecs {
    final fromSchema = _formSchema?['asset_type']?['show_core_specifications'];
    if (fromSchema != null) return fromSchema != false;
    final fromType = _selectedType?['show_core_specifications'];
    if (fromType != null) return fromType != false;
    return true;
  }

  bool _isCoreFieldEnabled(String fieldCode) {
    if (!_showCoreSpecs) return false;
    final dynamic coreFields = _formSchema?['asset_type']?['core_fields'] ?? _selectedType?['core_fields'];
    if (coreFields == null) return true; // Legacy category: show all standard core fields
    if (coreFields is List) {
      if (coreFields.isEmpty) return false;
      return coreFields.any((f) {
        if (f is String) return f == fieldCode;
        if (f is Map) return f['field_code'] == fieldCode;
        return false;
      });
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _codeCtrl = TextEditingController(text: widget.asset?['asset_code'] ?? '');
    _nameCtrl = TextEditingController(text: widget.asset?['name'] ?? '');
    _modelCtrl = TextEditingController(text: widget.asset?['model'] ?? '');
    _serialCtrl = TextEditingController(text: widget.asset?['serial_number'] ?? '');
    _locationCtrl = TextEditingController(text: widget.asset?['location'] ?? '');
    _costCtrl = TextEditingController(
      text: widget.asset?['purchase_cost'] != null ? widget.asset!['purchase_cost'].toString() : '',
    );
    _salvageCtrl = TextEditingController(
      text: widget.asset?['salvage_value'] != null ? widget.asset!['salvage_value'].toString() : '',
    );
    _notesCtrl = TextEditingController(text: widget.asset?['notes'] ?? '');

    if (widget.asset?['purchase_date'] != null) {
      _purchaseDate = DateTime.tryParse(widget.asset!['purchase_date']);
    }
    if (widget.asset?['status'] != null) {
      _status = widget.asset!['status'];
    }

    // Populate initial dynamic values if in edit mode
    if (_isEdit && widget.asset?['field_values'] != null) {
      final List<dynamic> fvals = widget.asset!['field_values'];
      for (final f in fvals) {
        final int defId = f['field_def_id'];
        if (f['value_number'] != null) {
          _initialDynamicValues[defId] = f['value_number'];
        } else if (f['value_date'] != null) {
          _initialDynamicValues[defId] = f['value_date'];
        } else if (f['value_boolean'] != null) {
          _initialDynamicValues[defId] = f['value_boolean'];
        } else {
          _initialDynamicValues[defId] = f['value_text'];
        }
      }
    }

    _loadTypesAndSchema();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _modelCtrl.dispose();
    _serialCtrl.dispose();
    _locationCtrl.dispose();
    _costCtrl.dispose();
    _salvageCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _autoPopulateGeneralSpecsFromCategory(
    Map<String, dynamic>? typeObj,
    Map<String, dynamic>? schema,
  ) {
    if (_isEdit || schema == null || typeObj == null) return;
    _initialDynamicValues.clear();
    final sections = (schema['sections'] as List?) ?? [];
    final unsectioned = (schema['unsectioned_fields'] as List?) ?? [];
    final allFields = <dynamic>[
      ...sections.expand((s) => (s['fields'] as List?) ?? []),
      ...unsectioned,
    ];
    for (final rawF in allFields) {
      if (rawF is! Map) continue;
      final fid = rawF['id'] as int?;
      if (fid == null) continue;
      final rawDef = rawF['default_value'];
      if (rawDef != null && rawDef.toString().trim().isNotEmpty) {
        _initialDynamicValues[fid] = rawDef.toString().trim();
        continue;
      }
      final code = (rawF['field_code'] ?? '').toString().trim().toLowerCase();
      if (code == 'asset_category' || code == 'category') {
        final cat = (typeObj['category'] ?? '').toString().trim();
        if (cat.isNotEmpty) _initialDynamicValues[fid] = cat;
      } else if (code == 'asset_type' || code == 'type_name' || code == 'category_name') {
        final nm = (typeObj['name'] ?? '').toString().trim();
        if (nm.isNotEmpty) _initialDynamicValues[fid] = nm;
      }
    }
  }

  Future<void> _loadTypesAndSchema() async {
    setState(() => _isLoading = true);
    _isSystemAdmin = _configService.checkIsSystemAdminSync(context);
    final types = await _configService.getAssetTypes();
    if (!mounted) return;

    try {
      final isSys = await _configService.checkIsSystemAdmin(context);
      final defRes = await _configService.getDefaultCoreFields();
      if (mounted) {
        setState(() {
          _isSystemAdmin = isSys;
          if (defRes?['protected_field_codes'] is List) {
            _protectedFieldCodes = (defRes!['protected_field_codes'] as List)
                .map((c) => c.toString().trim().toLowerCase())
                .toSet();
          }
        });
      }
    } catch (e) {
      debugPrint('[AssetFormScreen] Error checking admin status or protected fields: $e');
    }

    Map<String, dynamic>? assetData = widget.asset;
    if (_isEdit && widget.asset?['id'] != null) {
      final full = await _assetService.getAssetDetail(widget.asset!['id']);
      if (full != null) {
        assetData = full;
      }
    }

    if (assetData != null) {
      _codeCtrl.text = assetData['asset_code'] ?? _codeCtrl.text;
      _nameCtrl.text = assetData['name'] ?? _nameCtrl.text;
      _modelCtrl.text = assetData['model'] ?? _modelCtrl.text;
      _serialCtrl.text = assetData['serial_number'] ?? _serialCtrl.text;
      _locationCtrl.text = assetData['location'] ?? _locationCtrl.text;
      if (assetData['purchase_cost'] != null) {
        _costCtrl.text = assetData['purchase_cost'].toString();
      }
      if (assetData['salvage_value'] != null) {
        _salvageCtrl.text = assetData['salvage_value'].toString();
      }
      _notesCtrl.text = assetData['notes'] ?? _notesCtrl.text;
      if (assetData['purchase_date'] != null) {
        _purchaseDate = DateTime.tryParse(assetData['purchase_date']);
      }
      if (assetData['status'] != null) {
        _status = assetData['status'];
      }
      final dynamic rawPic = assetData['primary_image_id'];
      _existingPictureId = rawPic is int ? rawPic : int.tryParse('${rawPic ?? ''}');

      // Populate initial dynamic values
      _initialDynamicValues.clear();
      final List<dynamic> fvals = assetData['field_values'] ?? [];
      for (final f in fvals) {
        final int defId = f['field_def_id'];
        if (f['value_number'] != null) {
          _initialDynamicValues[defId] = f['value_number'];
        } else if (f['value_date'] != null) {
          _initialDynamicValues[defId] = f['value_date'];
        } else if (f['value_boolean'] != null) {
          _initialDynamicValues[defId] = f['value_boolean'];
        } else {
          _initialDynamicValues[defId] = f['value_text'];
        }
      }
    }

    Map<String, dynamic>? selected;
    if (assetData?['asset_type_id'] != null) {
      selected = types.firstWhere(
        (t) => t['id'] == assetData!['asset_type_id'],
        orElse: () => types.isNotEmpty ? types.first : {},
      );
    } else if (types.isNotEmpty) {
      selected = types.first;
    }

    Map<String, dynamic>? schema;
    if (selected != null && selected.isNotEmpty) {
      final int? versionId = assetData?['category_version_id'] as int?;
      schema = await _configService.getFormSchema(selected['id'], versionId: versionId);
    }
    _autoPopulateGeneralSpecsFromCategory(selected, schema);

    // If edit mode, load existing asset documents
    if (_isEdit && widget.asset?['id'] != null) {
      try {
        final existingDocs = await _assetService.listAssetDocuments(widget.asset!['id']);
        _stagedDocuments.clear();
        for (final doc in existingDocs) {
          final reqId = doc['requirement_id'] as int? ?? 0;
          _stagedDocuments.putIfAbsent(reqId, () => []).add({
            'id': doc['id'],
            'title': doc['title'] ?? 'Document',
            'file_name': doc['file_name'] ?? 'document.pdf',
            'document_number': doc['document_number'] ?? '',
            'effective_date': doc['effective_date'] != null ? DateTime.tryParse(doc['effective_date']) : null,
            'expiry_date': doc['expiry_date'] != null ? DateTime.tryParse(doc['expiry_date']) : null,
            'is_existing': true,
          });
        }
      } catch (e) {
        debugPrint('[AssetFormScreen] Error loading existing documents: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _selectedType = selected;
      _formSchema = schema;
      _isLoading = false;
    });
  }

  Future<void> _onTypeChanged(Map<String, dynamic>? newType) async {
    if (newType == null || newType['id'] == _selectedType?['id']) return;
    setState(() {
      _selectedType = newType;
      _isLoading = true;
      _stagedDocuments.clear();
      _stagedPictureBytes = null;
      _stagedPictureFileName = null;
      _removeExistingPicture = false;
    });
    final schema = await _configService.getFormSchema(newType['id']);
    _autoPopulateGeneralSpecsFromCategory(newType, schema);
    if (!mounted) return;
    setState(() {
      _formSchema = schema;
      _isLoading = false;
    });
  }

  Future<void> _openAttachDocumentModal(Map<String, dynamic>? docReq) async {
    final int reqId = (docReq?['id'] as int?) ?? 0;
    final String reqName = (docReq?['document_name'] as String?) ?? 'General Document';
    final bool trackExpiry = docReq?['track_expiry'] == true;
    final bool allowMultiple = docReq == null ? true : (docReq['allow_multiple'] == true);

    final docNumCtrl = TextEditingController();
    final titleCtrl = TextEditingController(text: docReq != null ? reqName : '');
    DateTime? effDate = DateTime.now();
    DateTime? expDate = trackExpiry ? DateTime.now().add(const Duration(days: 365)) : null;

    final dlgCoordinator = FormValidationCoordinator();
    String? selectedFileName;
    Uint8List? fileBytes;
    int? fileSize;

    final attached = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.upload_file, color: Colors.teal.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Attach $reqName', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Form(
                key: dlgCoordinator.formKey,
                autovalidateMode: dlgCoordinator.autovalidateMode,
                onChanged: dlgCoordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: dlgCoordinator),
                    TextFormField(
                      controller: titleCtrl,
                      decoration: appInputDecoration(
                        label: 'Document Title',
                        required: true,
                        hintText: 'Enter document title',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Document Title'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: docNumCtrl,
                      decoration: appInputDecoration(
                        label: 'Document / Registration Number',
                        hintText: 'e.g. TN38-BZ-4500 or POL-1234',
                      ),
                    ),
                    const SizedBox(height: 12),

                    // File & Camera Attachment Box
                    FormField<Uint8List?>(
                      initialValue: fileBytes,
                      validator: (_) => (fileBytes == null || selectedFileName == null)
                          ? 'Please select a file or take a photo'
                          : null,
                      builder: (fileState) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: selectedFileName != null ? Colors.teal.shade50 : Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: fileState.hasError
                                    ? Theme.of(context).colorScheme.error
                                    : (selectedFileName != null ? Colors.teal.shade300 : Colors.grey.shade300),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (selectedFileName != null &&
                                    fileBytes != null &&
                                    DocumentCaptureHelper.isImageFile(selectedFileName!)) ...[
                                  Center(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: Image.memory(fileBytes!, height: 120, fit: BoxFit.contain),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                Row(
                                  children: [
                                    Icon(
                                      selectedFileName != null ? Icons.check_circle : Icons.attach_file,
                                      color: selectedFileName != null ? Colors.teal.shade700 : Colors.grey.shade700,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        selectedFileName ?? 'No file selected (PDF, JPG, PNG) *',
                                        style: TextStyle(
                                          fontWeight: selectedFileName != null ? FontWeight.bold : FontWeight.normal,
                                          fontSize: 12,
                                          color: selectedFileName != null ? Colors.teal.shade900 : Colors.black54,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (fileSize != null)
                                      Text(
                                        DocumentCaptureHelper.formatFileSize(fileSize!),
                                        style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    FilledButton.tonalIcon(
                                      onPressed: () async {
                                        final res = await DocumentCaptureHelper.pickFile(context);
                                        if (res != null) {
                                          setModalState(() {
                                            selectedFileName = res.fileName;
                                            fileBytes = res.bytes;
                                            fileSize = res.sizeBytes;
                                            if (titleCtrl.text.trim().isEmpty) {
                                              titleCtrl.text = res.fileName;
                                            }
                                          });
                                          fileState.didChange(fileBytes);
                                          dlgCoordinator.onFormChanged();
                                        }
                                      },
                                      icon: const Icon(Icons.file_open, size: 16),
                                      label: Text(selectedFileName != null ? 'Change File' : 'Choose File', style: const TextStyle(fontSize: 12)),
                                    ),
                                    FilledButton.tonalIcon(
                                      onPressed: () async {
                                        final res = await DocumentCaptureHelper.takePhotoWithPreview(context);
                                        if (res != null) {
                                          setModalState(() {
                                            selectedFileName = res.fileName;
                                            fileBytes = res.bytes;
                                            fileSize = res.sizeBytes;
                                            if (titleCtrl.text.trim().isEmpty) {
                                              titleCtrl.text = res.fileName;
                                            }
                                          });
                                          fileState.didChange(fileBytes);
                                          dlgCoordinator.onFormChanged();
                                        }
                                      },
                                      icon: const Icon(Icons.camera_alt_outlined, size: 16),
                                      label: const Text('Take Photo', style: TextStyle(fontSize: 12)),
                                    ),
                                    if (selectedFileName != null)
                                      IconButton(
                                        icon: const Icon(Icons.close, color: Colors.red, size: 18),
                                        onPressed: () {
                                          setModalState(() {
                                            selectedFileName = null;
                                            fileBytes = null;
                                            fileSize = null;
                                          });
                                          fileState.didChange(null);
                                          dlgCoordinator.onFormChanged();
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (fileState.hasError)
                            Padding(
                              padding: const EdgeInsets.only(top: 6, left: 4),
                              child: Text(
                                fileState.errorText!,
                                style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final p = await showDatePicker(
                                context: context,
                                initialDate: effDate ?? DateTime.now(),
                                firstDate: DateTime(1990),
                                lastDate: DateTime.now().add(const Duration(days: 365)),
                              );
                              if (p != null) setModalState(() => effDate = p);
                            },
                            child: InputDecorator(
                              decoration: appInputDecoration(label: 'Effective Date'),
                              child: Text(effDate != null ? FormatService.formatDate(effDate!) : 'Select Date', style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                        ),
                        if (trackExpiry) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final p = await showDatePicker(
                                  context: context,
                                  initialDate: expDate ?? DateTime.now().add(const Duration(days: 365)),
                                  firstDate: DateTime(2000),
                                  lastDate: DateTime.now().add(const Duration(days: 3650)),
                                );
                                if (p != null) setModalState(() => expDate = p);
                              },
                              child: InputDecorator(
                                decoration: appInputDecoration(label: 'Expiry Date'),
                                child: Text(expDate != null ? FormatService.formatDate(expDate!) : 'Select Date', style: const TextStyle(fontSize: 12)),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: const Text('Attach File'),
                onPressed: () async {
                  if (!await dlgCoordinator.validateAndFocus()) {
                    setModalState(() {});
                    return;
                  }
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx, {
                    'requirement_id': reqId > 0 ? reqId : null,
                    'document_category': docReq?['document_code'] ?? 'General',
                    'title': titleCtrl.text.trim(),
                    'file_name': selectedFileName!,
                    'file_size': fileSize ?? fileBytes?.length ?? 0,
                    'document_number': docNumCtrl.text.trim().isNotEmpty ? docNumCtrl.text.trim() : null,
                    'effective_date': effDate,
                    'expiry_date': expDate,
                    'file_bytes': fileBytes,
                    'is_new': true,
                  });
                },
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      dlgCoordinator.dispose();
      titleCtrl.dispose();
      docNumCtrl.dispose();
    });

    if (attached != null) {
      setState(() {
        if (!allowMultiple && reqId > 0) {
          _stagedDocuments[reqId] = [attached];
        } else {
          _stagedDocuments.putIfAbsent(reqId, () => []).add(attached);
        }
      });
    }
  }

  Future<void> _handleSave() async {
    if (!await _coordinator.validateAndFocus()) {
      setState(() {});
      return;
    }
    if (_selectedType == null) {
      return;
    }

    // Mandatory Document Validation (Phase 1 Requirement)
    final docReqs = (_formSchema?['document_requirements'] as List?) ?? [];
    for (final dr in docReqs) {
      final isRequired = dr['is_required'] == true;
      final reqId = dr['id'] as int;
      final reqName = dr['document_name'] ?? 'Document';
      if (isRequired) {
        final docs = _stagedDocuments[reqId];
        if (docs == null || docs.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Mandatory Document Required: Please attach "$reqName" before registering asset.'),
              backgroundColor: Colors.red.shade700,
              duration: const Duration(seconds: 4),
            ),
          );
          return;
        }
      }
    }

    setState(() => _isLoading = true);

    final dynamicValues = _dynamicFormKey.currentState?.getFormattedValues() ?? [];

    String code = _codeCtrl.text.trim();
    if (code.isEmpty) {
      code = '${_selectedType!['code'] ?? 'AST'}-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    }
    String name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      name = '${_selectedType!['name'] ?? 'Asset'}';
    }

    final payload = {
      'asset_type_id': _selectedType!['id'],
      'asset_code': code,
      'name': name,
      'model': _modelCtrl.text.trim().isNotEmpty ? _modelCtrl.text.trim() : null,
      'serial_number': _serialCtrl.text.trim().isNotEmpty ? _serialCtrl.text.trim() : null,
      'location': _locationCtrl.text.trim().isNotEmpty ? _locationCtrl.text.trim() : null,
      'purchase_cost': double.tryParse(_costCtrl.text.trim()) ?? 0.0,
      'salvage_value': double.tryParse(_salvageCtrl.text.trim()) ?? 0.0,
      'purchase_date': _purchaseDate?.toIso8601String(),
      'status': _status,
      'notes': _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
      'field_values': dynamicValues,
    };

    Map<String, dynamic>? result;
    try {
      if (_isEdit) {
        result = await _assetService.updateAsset(widget.asset!['id'], payload);
      } else {
        result = await _assetService.createAsset(payload);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      final errorMsg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $errorMsg'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    if (result != null && result['id'] != null) {
      final assetId = result['id'] as int;

      // Upload or remove Asset Picture if changed
      final List<String> uploadErrors = [];
      if (_stagedPictureBytes != null && _stagedPictureFileName != null) {
        try {
          await _assetService.uploadAssetPicture(
            assetId: assetId,
            fileName: _stagedPictureFileName!,
            fileBytes: _stagedPictureBytes!,
          );
        } catch (picErr) {
          uploadErrors.add('Asset Picture: ${picErr.toString().replaceFirst('Exception: ', '')}');
        }
      } else if (_isEdit && _removeExistingPicture) {
        final okDel = await _assetService.deleteAssetPicture(assetId);
        if (!okDel) {
          uploadErrors.add('Failed to remove previous Asset Picture');
        }
      }

      // Upload newly staged statutory & general documents
      for (final entry in _stagedDocuments.entries) {
        for (final doc in entry.value) {
          if (doc['is_new'] == true) {
            try {
              await _assetService.uploadAssetDocument(
                assetId: assetId,
                title: doc['title'] ?? 'Document',
                documentCategory: doc['document_category'] ?? 'General',
                fileName: doc['file_name'] ?? 'document.pdf',
                fileBytes: doc['file_bytes'] ?? utf8.encode('Sample document content'),
                requirementId: doc['requirement_id'] as int?,
                documentNumber: doc['document_number'],
                effectiveDate: doc['effective_date'] != null ? _dateFormat.format(doc['effective_date']) : null,
                expiryDate: doc['expiry_date'] != null ? _dateFormat.format(doc['expiry_date']) : null,
              );
            } catch (docErr) {
              debugPrint('[AssetFormScreen] Error uploading document: $docErr');
              uploadErrors.add('${doc['title'] ?? doc['file_name']}: ${docErr.toString().replaceFirst('Exception: ', '')}');
            }
          }
        }
      }

      if (!mounted) return;
      setState(() => _isLoading = false);

      if (uploadErrors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Asset saved, but document upload failed: ${uploadErrors.join('; ')}'),
            backgroundColor: Colors.orange.shade800,
            duration: const Duration(seconds: 5),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEdit ? 'Asset updated successfully!' : 'Asset registered successfully with statutory compliance!'),
            backgroundColor: Colors.green,
          ),
        );
      }
      Navigator.pop(context, true);
    } else {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to save asset. Check code uniqueness or required fields.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  bool get _hasDynamicPictureFieldInSchema {
    final sections = (_formSchema?['sections'] as List?) ?? [];
    final unsectioned = (_formSchema?['unsectioned_fields'] as List?) ?? [];
    for (final f in [...sections.expand((s) => (s['fields'] as List?) ?? []), ...unsectioned]) {
      if (f is Map) {
        final ft = (f['field_type'] ?? '').toString().toLowerCase();
        final fc = (f['field_code'] ?? '').toString().toLowerCase();
        if (ft == 'asset_picture' || fc == 'asset_picture') return true;
      }
    }
    return false;
  }

  Widget _buildAssetPictureStandaloneCard() {
    if (_formSchema?['has_asset_picture'] != true || _hasDynamicPictureFieldInSchema) {
      return const SizedBox.shrink();
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: _buildAssetPictureFormField({
          'id': -1,
          'field_name': 'Asset Picture',
          'is_required': false,
        }),
      ),
    );
  }

  Widget _buildAssetPictureFormField(Map<String, dynamic> field) {
    final int? fieldId = field['id'] as int?;
    final String label = (field['field_name'] ?? 'Asset Picture').toString();
    final bool isReq = field['is_required'] == true || field['is_admin_protected'] == true;
    final int? existingAssetId = _isEdit ? (widget.asset?['id'] as int?) : null;
    final int? existingPicId = _removeExistingPicture
        ? null
        : (_existingPictureId ?? (widget.asset?['primary_image_id'] as int?));
    final bool hasPicture =
        _stagedPictureBytes != null || (!_removeExistingPicture && existingPicId != null);

    return FormField<bool>(
      initialValue: hasPicture,
      validator: (_) {
        final present = _stagedPictureBytes != null ||
            (!_removeExistingPicture && existingPicId != null);
        if (isReq && !present) return '$label is required';
        return null;
      },
      builder: (state) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: state.hasError ? Colors.red.shade50 : Colors.grey.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: state.hasError ? Colors.red.shade400 : Colors.teal.shade200,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppRequiredLabel(
                label,
                isRequired: isReq,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AssetPictureThumbnail(
                    assetId: existingAssetId ?? 0,
                    primaryImageId: existingPicId,
                    categoryIcon: _selectedType?['icon']?.toString(),
                    previewBytes: _stagedPictureBytes,
                    size: 72,
                    borderRadius: 10,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.photo_library_outlined, size: 17),
                          label: Text(hasPicture ? 'Replace File' : 'Choose File'),
                          onPressed: () async {
                            final picked = await pickOrCaptureAssetPicture(
                              context,
                              fromCamera: false,
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _stagedPictureBytes = picked.bytes;
                                _stagedPictureFileName = picked.fileName;
                                _removeExistingPicture = false;
                              });
                              if (fieldId != null && fieldId > 0) {
                                _dynamicFormKey.currentState?.getFormattedValues();
                              }
                              state.didChange(true);
                            }
                          },
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.camera_alt_outlined, size: 17),
                          label: const Text('Take Photo'),
                          onPressed: () async {
                            final picked = await pickOrCaptureAssetPicture(
                              context,
                              fromCamera: true,
                            );
                            if (picked != null && mounted) {
                              setState(() {
                                _stagedPictureBytes = picked.bytes;
                                _stagedPictureFileName = picked.fileName;
                                _removeExistingPicture = false;
                              });
                              state.didChange(true);
                            }
                          },
                        ),
                        if (hasPicture)
                          TextButton.icon(
                            icon: const Icon(Icons.delete_outline, size: 17, color: Colors.red),
                            label: const Text('Remove', style: TextStyle(color: Colors.red)),
                            onPressed: () {
                              setState(() {
                                _stagedPictureBytes = null;
                                _stagedPictureFileName = null;
                                _removeExistingPicture = true;
                              });
                              state.didChange(false);
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (state.hasError) ...[
                const SizedBox(height: 6),
                Text(
                  state.errorText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildDocumentRequirementsSection() {
    final docReqs = ((_formSchema?['document_requirements'] as List?) ?? [])
        .where((dr) => ((dr['target'] ?? 'asset').toString().trim().toLowerCase() == 'asset'))
        .toList();
    final matchedReqIds = docReqs.map((dr) => dr['id'] as int).toSet();
    final generalDocs = <Map<String, dynamic>>[];
    for (final entry in _stagedDocuments.entries) {
      if (!matchedReqIds.contains(entry.key)) {
        generalDocs.addAll(entry.value);
      }
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.assignment_turned_in_outlined, color: Colors.indigo.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Documents & Attachments (${docReqs.length + generalDocs.length})',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const Text(
                        'Statutory requirements & general asset documents/photos',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_circle_outline, size: 16),
                  label: const Text('Add Document'),
                  onPressed: () => _openAttachDocumentModal(null),
                ),
              ],
            ),
            const Divider(height: 20),
            ...docReqs.map((dr) {
              final reqId = dr['id'] as int;
              final reqName = dr['document_name'] as String;
              final isReq = dr['is_required'] == true;
              final allowMultiple = dr['allow_multiple'] == true;
              final trackExpiry = dr['track_expiry'] == true;
              final attachedDocs = _stagedDocuments[reqId] ?? [];

              return FormField<int>(
                initialValue: attachedDocs.length,
                validator: (_) {
                  final count = (_stagedDocuments[reqId] ?? []).length;
                  if (isReq && count == 0) {
                    return 'Mandatory document "$reqName" must be attached';
                  }
                  return null;
                },
                builder: (docState) {
                  final isMissing = docState.hasError || (isReq && attachedDocs.isEmpty);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isMissing ? Colors.red.shade50.withValues(alpha: 0.5) : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: docState.hasError
                            ? Theme.of(context).colorScheme.error
                            : (isMissing ? Colors.red.shade300 : Colors.grey.shade300),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppRequiredLabel(
                                    reqName,
                                    isRequired: isReq,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                  if (dr['description'] != null && (dr['description'] as String).isNotEmpty)
                                    Text(dr['description'] as String, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isReq ? Colors.red.shade100 : Colors.grey.shade200,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    isReq ? 'MANDATORY' : 'OPTIONAL',
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isReq ? Colors.red.shade900 : Colors.grey.shade800),
                                  ),
                                ),
                                if (allowMultiple)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: Colors.blue.shade100, borderRadius: BorderRadius.circular(4)),
                                    child: Text('MULTIPLE', style: TextStyle(fontSize: 10, color: Colors.blue.shade900, fontWeight: FontWeight.bold)),
                                  ),
                                if (trackExpiry)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: Colors.amber.shade100, borderRadius: BorderRadius.circular(4)),
                                    child: Text('EXPIRY TRACKED', style: TextStyle(fontSize: 10, color: Colors.amber.shade900, fontWeight: FontWeight.bold)),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        // Attached documents list
                        if (attachedDocs.isNotEmpty) ...[
                          Column(
                            children: attachedDocs.map((doc) {
                              final docNum = doc['document_number'] != null ? ' • Ref: ${doc['document_number']}' : '';
                              final expStr = doc['expiry_date'] != null ? ' • Expires: ${FormatService.formatDate(doc['expiry_date'])}' : '';
                              return Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.teal.shade200)),
                                child: Row(
                                  children: [
                                    Icon(Icons.picture_as_pdf, color: Colors.teal.shade700, size: 18),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${doc['file_name']}$docNum$expStr',
                                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.close, size: 16, color: Colors.red),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () {
                                        setState(() {
                                          _stagedDocuments[reqId]?.remove(doc);
                                        });
                                        docState.didChange((_stagedDocuments[reqId] ?? []).length);
                                        _coordinator.onFormChanged();
                                      },
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 4),
                        ],

                        // Action button
                        if (attachedDocs.isEmpty || allowMultiple)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.teal.shade800,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.add_circle_outline, size: 16),
                              label: Text(attachedDocs.isEmpty ? 'Attach $reqName' : 'Attach Another Document'),
                              onPressed: () async {
                                await _openAttachDocumentModal(dr);
                                docState.didChange((_stagedDocuments[reqId] ?? []).length);
                                _coordinator.onFormChanged();
                              },
                            ),
                          ),
                        if (docState.hasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              docState.errorText!,
                              style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              );
            }),
            if (generalDocs.isNotEmpty) ...[
              const SizedBox(height: 4),
              const Text(
                'General & Additional Attached Documents',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              ...generalDocs.map((doc) {
                final docNum = doc['document_number'] != null ? ' • Ref: ${doc['document_number']}' : '';
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        DocumentCaptureHelper.isImageFile((doc['file_name'] ?? '').toString())
                            ? Icons.image_outlined
                            : Icons.picture_as_pdf,
                        color: Colors.teal.shade700,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${doc['title'] ?? 'Document'} (${doc['file_name']})$docNum',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (doc['is_new'] == true)
                        IconButton(
                          icon: const Icon(Icons.close, size: 16, color: Colors.red),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () {
                            setState(() {
                              for (final list in _stagedDocuments.values) {
                                list.remove(doc);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  bool get _hasBasicCoreFields =>
      _isCoreFieldEnabled('asset_code') ||
      _isCoreFieldEnabled('name') ||
      _isCoreFieldEnabled('model') ||
      _isCoreFieldEnabled('serial_number') ||
      _isCoreFieldEnabled('location') ||
      _isCoreFieldEnabled('status');

  bool get _hasValuationCoreFields =>
      _isCoreFieldEnabled('purchase_date') ||
      _isCoreFieldEnabled('purchase_cost') ||
      _isCoreFieldEnabled('salvage_value');

  bool get _hasDynamicSpecFields {
    if (_formSchema == null) return false;
    final sections = (_formSchema!['sections'] as List?) ?? [];
    final unsectioned = (_formSchema!['unsectioned_fields'] as List?) ?? [];
    final hasSecFields = sections.any((s) => ((s is Map ? s['fields'] : null) as List?)?.isNotEmpty == true);
    return hasSecFields || unsectioned.isNotEmpty;
  }

  Widget _buildResponsivePair(double maxWidth, Widget first, Widget? second) {
    if (second == null) return first;
    if (maxWidth >= 680) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        first,
        const SizedBox(height: 12),
        second,
      ],
    );
  }

  Widget _buildSectionTitleRow({
    required IconData icon,
    required Color color,
    required String title,
    String? subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: color, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Asset: ${widget.asset?['asset_code']}' : 'Add Physical Asset'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red.shade50,
                foregroundColor: Colors.red.shade800,
                side: BorderSide(color: Colors.red.shade200),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: _isLoading ? null : () => Navigator.of(context).maybePop(false),
              child: const Text('CANCEL', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.teal.shade600,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: _isLoading ? null : _handleSave,
              icon: const Icon(Icons.check, size: 17),
              label: const Text('SAVE', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 6,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final isNarrow = constraints.maxWidth < 460;
              final cancelBtn = FilledButton.tonalIcon(
                onPressed: _isLoading ? null : () => Navigator.of(context).maybePop(false),
                icon: const Icon(Icons.close, size: 18),
                label: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).brightness == Brightness.dark
                      ? Colors.red.shade900.withValues(alpha: 0.35)
                      : Colors.red.shade50,
                  foregroundColor: Theme.of(context).brightness == Brightness.dark
                      ? Colors.red.shade200
                      : Colors.red.shade700,
                  side: BorderSide(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.red.shade700
                        : Colors.red.shade200,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              );
              final saveBtn = FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _isLoading ? null : _handleSave,
                icon: _isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.save),
                label: Text(
                  _isEdit ? 'SAVE ASSET CHANGES' : 'REGISTER PHYSICAL ASSET',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              );
              if (isNarrow) {
                return Row(
                  children: [
                    cancelBtn,
                    const SizedBox(width: 10),
                    Expanded(child: saveBtn),
                  ],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  cancelBtn,
                  const SizedBox(width: 12),
                  saveBtn,
                ],
              );
            },
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1080),
                child: Form(
                  key: _coordinator.formKey,
                  autovalidateMode: _coordinator.autovalidateMode,
                  onChanged: _coordinator.onFormChanged,
                  child: ListView(
                    padding: EdgeInsets.symmetric(
                      horizontal: screenWidth < 600 ? 12 : 20,
                      vertical: 16,
                    ),
                    children: [
                      const AppRequiredLegend(),
                      const SizedBox(height: 8),
                      ValidationSummaryBanner(coordinator: _coordinator),

                      // ── Section 1: Category & Basic Details ──────────────────
                      Card(
                        margin: const EdgeInsets.only(bottom: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final maxW = constraints.maxWidth;
                              final basicFields = <Widget>[
                                if (_isCoreFieldEnabled('asset_code'))
                                  TextFormField(
                                    controller: _codeCtrl,
                                    enabled: !_isEdit,
                                    decoration: appInputDecoration(
                                      label: 'Asset Code / Registration No',
                                      required: true,
                                      hintText: 'e.g. TN-38-BZ-4500 or MC-001',
                                      suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('asset_code'))
                                          ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                          : null,
                                    ),
                                    validator: (v) => AppValidators.requiredText(v, 'Asset Code / Registration No'),
                                  ),
                                if (_isCoreFieldEnabled('name'))
                                  TextFormField(
                                    controller: _nameCtrl,
                                    decoration: appInputDecoration(
                                      label: 'Asset Name / Title',
                                      required: true,
                                      hintText: 'e.g. Tata 1618 Tipper, Fiber Decorticator',
                                      suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('name'))
                                          ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                          : null,
                                    ),
                                    validator: (v) => AppValidators.requiredText(v, 'Asset Name / Title'),
                                  ),
                                if (_isCoreFieldEnabled('model'))
                                  TextFormField(
                                    controller: _modelCtrl,
                                    decoration: appInputDecoration(
                                      label: 'Model / Make',
                                      hintText: 'Manufacturer or brand model',
                                      suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('model'))
                                          ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                          : null,
                                    ),
                                  ),
                                if (_isCoreFieldEnabled('serial_number'))
                                  TextFormField(
                                    controller: _serialCtrl,
                                    decoration: appInputDecoration(
                                      label: 'Serial / Engine No',
                                      hintText: 'Chassis, engine, or serial number',
                                      suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('serial_number'))
                                          ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                          : null,
                                    ),
                                  ),
                                if (_isCoreFieldEnabled('location'))
                                  TextFormField(
                                    controller: _locationCtrl,
                                    decoration: appInputDecoration(
                                      label: 'Physical Location / Shed',
                                      hintText: 'Plant, shed, or department location',
                                      suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('location'))
                                          ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                          : null,
                                    ),
                                  ),
                                if (_isCoreFieldEnabled('status'))
                                  AppStandardDropdown<String>(
                                    value: _status,
                                    items: const [
                                      'Active',
                                      'Under Maintenance',
                                      'Breakdown',
                                      'Decommissioned',
                                      'Disposed',
                                    ],
                                    labelText: 'Lifecycle Status',
                                    hintText: 'Select Lifecycle Status',
                                    enableSearch: false,
                                    onChanged: (val) => setState(() => _status = val ?? 'Active'),
                                  ),
                              ];

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildSectionTitleRow(
                                    icon: Icons.inventory_2_outlined,
                                    color: Colors.teal.shade700,
                                    title: 'Basic Details & Category',
                                    subtitle: 'Choose the asset category and core identification details',
                                  ),
                                  const Divider(height: 20),
                                  AppStandardDropdown<Map<String, dynamic>>(
                                    value: _selectedType,
                                    items: _assetTypes,
                                    labelText: 'Asset Category / Type',
                                    hintText: 'Select asset category / type',
                                    isRequired: true,
                                    enabled: !_isEdit,
                                    itemEquals: (a, b) => a['id'] == b['id'],
                                    itemLabel: (t) => '${t['name']} (${t['category']})',
                                    onChanged: _isEdit ? null : (val) {
                                      _onTypeChanged(val);
                                      _coordinator.onFormChanged();
                                    },
                                    validator: (v) => AppValidators.requiredDropdown(v, 'Asset Category / Type'),
                                  ),
                                  if (_hasBasicCoreFields) ...[
                                    const SizedBox(height: 14),
                                    for (int i = 0; i < basicFields.length; i += 2) ...[
                                      _buildResponsivePair(
                                        maxW,
                                        basicFields[i],
                                        (i + 1 < basicFields.length) ? basicFields[i + 1] : null,
                                      ),
                                      if (i + 2 < basicFields.length) const SizedBox(height: 12),
                                    ],
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      ),

                      // ── Section 2: Acquisition & Valuation ──────────────────
                      if (_hasValuationCoreFields)
                        Card(
                          margin: const EdgeInsets.only(bottom: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final maxW = constraints.maxWidth;
                                final valFields = <Widget>[
                                  if (_isCoreFieldEnabled('purchase_date'))
                                    Builder(
                                      builder: (context) {
                                        final isExpiry = _isCoreFieldExpiry('purchase_date');
                                        return InkWell(
                                          onTap: () async {
                                            final picked = await showDatePicker(
                                              context: context,
                                              initialDate: _purchaseDate ?? DateTime.now(),
                                              firstDate: DateTime(1990),
                                              lastDate: isExpiry ? DateTime(2045) : DateTime.now(),
                                            );
                                            if (picked != null) setState(() => _purchaseDate = picked);
                                          },
                                          child: InputDecorator(
                                            decoration: InputDecoration(
                                              labelText: 'Purchase / Acquisition Date',
                                              border: const OutlineInputBorder(),
                                              suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('purchase_date'))
                                                  ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                                  : Icon(
                                                      isExpiry ? Icons.event_available : Icons.calendar_today,
                                                      color: isExpiry ? Colors.deepOrange.shade700 : null,
                                                    ),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(_purchaseDate != null ? FormatService.formatDate(_purchaseDate!) : 'Select Date'),
                                                ),
                                                if (isExpiry)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.deepOrange.shade50,
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: Colors.deepOrange.shade300),
                                                    ),
                                                    child: Text(
                                                      'Expiry Date',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight: FontWeight.bold,
                                                        color: Colors.deepOrange.shade800,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  if (_isCoreFieldEnabled('purchase_cost'))
                                    TextFormField(
                                      controller: _costCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: appInputDecoration(
                                        label: 'Asset Purchase Cost (${FormatService.currencySymbol})',
                                        hintText: 'Original purchase value (for valuation & TCO)',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('purchase_cost'))
                                            ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                            : null,
                                      ),
                                      validator: (v) => AppValidators.numberField(v, 'Asset Purchase Cost', required: false, allowZero: true),
                                    ),
                                  if (_isCoreFieldEnabled('salvage_value'))
                                    TextFormField(
                                      controller: _salvageCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: appInputDecoration(
                                        label: 'Salvage / Residual Value (${FormatService.currencySymbol})',
                                        hintText: 'Estimated end-of-life scrap/resale value',
                                        prefixText: '${FormatService.currencySymbol} ',
                                        suffixIcon: (_isSystemAdmin && _isCoreFieldProtected('salvage_value'))
                                            ? const Tooltip(message: 'Mandatory Protected Field', child: Icon(Icons.lock, size: 16, color: Colors.amber))
                                            : null,
                                      ),
                                      validator: (v) => AppValidators.numberField(v, 'Salvage Value', required: false, allowZero: true),
                                    ),
                                ];

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _buildSectionTitleRow(
                                      icon: Icons.account_balance_wallet_outlined,
                                      color: Colors.indigo.shade700,
                                      title: 'Acquisition & Valuation',
                                      subtitle: 'Asset purchase value and residual value (used for Valuation & TCO — separate from maintenance expenses)',
                                    ),
                                    const Divider(height: 20),
                                    for (int i = 0; i < valFields.length; i += 2) ...[
                                      _buildResponsivePair(
                                        maxW,
                                        valFields[i],
                                        (i + 1 < valFields.length) ? valFields[i + 1] : null,
                                      ),
                                      if (i + 2 < valFields.length) const SizedBox(height: 12),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                        ),

                      // ── Section 3: Category Specifications ─────────────────
                      if (_hasDynamicSpecFields && _formSchema != null)
                        Card(
                          margin: const EdgeInsets.only(bottom: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildSectionTitleRow(
                                  icon: Icons.tune,
                                  color: Colors.teal.shade700,
                                  title: '${_selectedType?['name'] ?? 'Category'} Specifications',
                                  subtitle: 'Category-specific technical & operational details',
                                ),
                                const Divider(height: 20),
                                DynamicFormRenderer(
                                  key: _dynamicFormKey,
                                  schema: _formSchema!,
                                  initialValues: Map<int, dynamic>.from(_initialDynamicValues),
                                  embedInCard: false,
                                  unsectionedTitle: null,
                                  isSystemAdmin: _isSystemAdmin,
                                  customFieldBuilder: (field) => _buildAssetPictureFormField(field),
                                ),
                              ],
                            ),
                          ),
                        ),

                      // ── Section 4: Statutory & Compliance Documents ────────
                      _buildAssetPictureStandaloneCard(),
                      _buildDocumentRequirementsSection(),

                      // ── Section 5: Additional Notes & Remarks ──────────────
                      Card(
                        margin: const EdgeInsets.only(bottom: 24),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildSectionTitleRow(
                                icon: Icons.notes_outlined,
                                color: Colors.blueGrey.shade700,
                                title: 'Additional Notes & Remarks',
                                subtitle: 'Optional observations, warranty terms, or installation notes',
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _notesCtrl,
                                maxLines: 3,
                                decoration: const InputDecoration(
                                  hintText: 'Enter any special remarks or warranty conditions...',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
