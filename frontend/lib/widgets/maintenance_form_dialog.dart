import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import '../services/asset_service.dart';

class MaintenanceFormDialog extends StatefulWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? existingRecord;
  final VoidCallback onSaved;

  const MaintenanceFormDialog({
    super.key,
    this.preselectedAssetId,
    this.existingRecord,
    required this.onSaved,
  });

  @override
  State<MaintenanceFormDialog> createState() => _MaintenanceFormDialogState();
}

class _MaintenanceFormDialogState extends State<MaintenanceFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _assetService = AssetService();
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool get _isEdit => widget.existingRecord != null;

  bool _isLoadingAssets = true;
  bool _isLoadingConfig = false;
  bool _isSaving = false;

  List<Map<String, dynamic>> _assets = [];
  int? _selectedAssetId;
  Map<String, dynamic>? _selectedAsset;
  Map<String, dynamic>? _maintConfig;

  // Form Controllers
  late TextEditingController _codeController;
  final _technicianController = TextEditingController();
  final _serviceCenterController = TextEditingController();
  final _workOrderController = TextEditingController();
  final _invoiceNumController = TextEditingController();
  final _notesController = TextEditingController();

  DateTime _maintDate = DateTime.now();
  DateTime? _nextServiceDate;
  String _status = 'Scheduled';
  String _priority = 'Medium';
  String _maintType = 'Periodic Service';

  // Dynamic fields & staged documents
  final Map<String, dynamic> _dynamicFieldValues = {};
  // key: requirementId or docCode, value: list of staged documents
  final Map<String, List<Map<String, dynamic>>> _stagedDocs = {};

  // Line particulars
  final List<Map<String, dynamic>> _particulars = [];

  // Payment voucher
  bool _includePayment = false;
  final _payAmountController = TextEditingController();
  final _payAccountController = TextEditingController(text: 'Current Bank Account');
  final _payRefController = TextEditingController();
  String _payType = 'Advance';
  String _payMode = 'Bank Transfer';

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
    final rec = widget.existingRecord;
    if (rec != null) {
      _codeController = TextEditingController(text: rec['maintenance_code'] ?? '');
      _technicianController.text = rec['technician_name'] ?? '';
      _serviceCenterController.text = rec['service_center'] ?? '';
      _workOrderController.text = rec['work_order_number'] ?? '';
      _invoiceNumController.text = rec['invoice_number'] ?? '';
      _notesController.text = rec['notes'] ?? '';
      if (rec['maintenance_date'] != null) {
        _maintDate = DateTime.tryParse(rec['maintenance_date']) ?? now;
      }
      if (rec['next_service_date'] != null) {
        _nextServiceDate = DateTime.tryParse(rec['next_service_date']);
      }
      _status = rec['status'] ?? 'Scheduled';
      _priority = rec['priority'] ?? 'Medium';
      _maintType = rec['maintenance_type'] ?? 'Periodic Service';
      _selectedAssetId = rec['asset_id'] ?? widget.preselectedAssetId;
    } else {
      _codeController = TextEditingController(
        text: 'MNT-${DateFormat('yyyyMMdd-HHmm').format(now)}',
      );
      _selectedAssetId = widget.preselectedAssetId;
    }
    _loadInitialData();
  }

  @override
  void dispose() {
    _codeController.dispose();
    _technicianController.dispose();
    _serviceCenterController.dispose();
    _workOrderController.dispose();
    _invoiceNumController.dispose();
    _notesController.dispose();
    _payAmountController.dispose();
    _payAccountController.dispose();
    _payRefController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoadingAssets = true);
    final assets = await _assetService.getAssets();
    if (!mounted) return;

    int? targetId = _selectedAssetId;
    if (targetId == null && assets.isNotEmpty) {
      targetId = assets.first['id'] as int?;
    }

    Map<String, dynamic>? assetObj;
    if (targetId != null) {
      assetObj = assets.firstWhere(
        (a) => a['id'] == targetId,
        orElse: () => assets.isNotEmpty ? assets.first : {},
      );
    }

    // If edit mode, load complete detail
    if (_isEdit && widget.existingRecord?['id'] != null) {
      try {
        final full = await _assetService.getMaintenanceDetail(widget.existingRecord!['id']);
        if (full != null) {
          _codeController.text = full['maintenance_code'] ?? _codeController.text;
          _technicianController.text = full['technician_name'] ?? _technicianController.text;
          _serviceCenterController.text = full['service_center'] ?? _serviceCenterController.text;
          _workOrderController.text = full['work_order_number'] ?? _workOrderController.text;
          _invoiceNumController.text = full['invoice_number'] ?? _invoiceNumController.text;
          _notesController.text = full['notes'] ?? _notesController.text;
          if (full['maintenance_date'] != null) {
            _maintDate = DateTime.tryParse(full['maintenance_date']) ?? _maintDate;
          }
          if (full['next_service_date'] != null) {
            _nextServiceDate = DateTime.tryParse(full['next_service_date']);
          }
          if (full['status'] != null) _status = full['status'];
          if (full['priority'] != null) _priority = full['priority'];
          if (full['maintenance_type'] != null) _maintType = full['maintenance_type'];

          if (full['custom_fields'] is Map) {
            _dynamicFieldValues.clear();
            _dynamicFieldValues.addAll(Map<String, dynamic>.from(full['custom_fields']));
          }

          if (full['particulars'] is List) {
            _particulars.clear();
            for (final p in full['particulars']) {
              _particulars.add({
                'type': p['particular_type'] ?? 'Spare Part',
                'descCtrl': TextEditingController(text: p['item_description'] ?? ''),
                'qtyCtrl': TextEditingController(text: (p['quantity'] ?? 1.0).toString()),
                'unitCtrl': TextEditingController(text: p['unit'] ?? 'Nos'),
                'priceCtrl': TextEditingController(text: (p['unit_price'] ?? 0.0).toString()),
                'amount': (p['amount'] as num?)?.toDouble() ?? 0.0,
              });
            }
          }
        }
      } catch (e) {
        debugPrint('[MaintenanceFormDialog] Error loading detail: $e');
      }
    }

    setState(() {
      _assets = assets;
      _selectedAssetId = targetId;
      _selectedAsset = assetObj;
      _isLoadingAssets = false;
    });

    if (targetId != null) {
      _loadConfigForAsset(targetId);
    }
  }

  Future<void> _loadConfigForAsset(int assetId) async {
    setState(() => _isLoadingConfig = true);
    final cfg = await _assetService.getAssetMaintenanceConfig(assetId);
    if (!mounted) return;
    setState(() {
      _maintConfig = cfg;
      _isLoadingConfig = false;
      if (!_isEdit) {
        _dynamicFieldValues.clear();
        _stagedDocs.clear();
      }
    });
  }

  void _onAssetChanged(int? newId) {
    if (newId == null || newId == _selectedAssetId) return;
    final assetObj = _assets.firstWhere((a) => a['id'] == newId, orElse: () => {});
    setState(() {
      _selectedAssetId = newId;
      _selectedAsset = assetObj;
    });
    _loadConfigForAsset(newId);
  }

  // ── Document Upload Modal with Real File Picker ─────────────────────────────
  Future<void> _openAttachDocModal(Map<String, dynamic> req) async {
    final String reqName = req['document_name'] ?? req['document_type'] ?? 'Maintenance Document';
    final String reqCode = req['document_code'] ?? req['document_category'] ?? 'maintenance';
    final int? reqId = req['id'] as int?;
    final bool trackExpiry = req['track_expiry'] == true;

    final titleCtrl = TextEditingController(text: reqName);
    final docNumCtrl = TextEditingController();
    DateTime? effDate = DateTime.now();
    DateTime? expDate = trackExpiry ? DateTime.now().add(const Duration(days: 365)) : null;

    PlatformFile? pickedFile;
    Uint8List? fileBytes;
    int? fileSize;
    String? fileError;

    final attached = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          return AlertDialog(
            title: Row(
              children: [
                Icon(Icons.attachment_rounded, color: Colors.teal.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Attach $reqName', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(labelText: 'Document Title *', isDense: true, border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: docNumCtrl,
                    decoration: const InputDecoration(labelText: 'Invoice / Ref / Bill Number', hintText: 'e.g. INV-2026-908', isDense: true, border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),

                  // Real File Picker Box
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: pickedFile != null ? Colors.teal.shade50 : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: pickedFile != null ? Colors.teal.shade300 : Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              pickedFile != null ? Icons.check_circle : Icons.upload_file,
                              color: pickedFile != null ? Colors.teal.shade700 : Colors.grey.shade700,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                pickedFile != null ? pickedFile!.name : 'No file selected (PDF, JPG, PNG)',
                                style: TextStyle(
                                  fontWeight: pickedFile != null ? FontWeight.bold : FontWeight.normal,
                                  fontSize: 12,
                                  color: pickedFile != null ? Colors.teal.shade900 : Colors.black54,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (fileSize != null)
                              Text(
                                '${(fileSize! / 1024).toStringAsFixed(1)} KB',
                                style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                setModalState(() => fileError = null);
                                try {
                                  final files = await FilePicker.pickFiles();
                                  if (files.isNotEmpty) {
                                    final f = files.first;
                                    Uint8List? bytes;
                                    try {
                                      bytes = await f.readAsBytes();
                                    } catch (_) {
                                      if (f.path != null) {
                                        final localFile = File(f.path!);
                                        if (localFile.existsSync()) {
                                          bytes = await localFile.readAsBytes();
                                        }
                                      }
                                    }
                                    if (bytes != null) {
                                      setModalState(() {
                                        pickedFile = f;
                                        fileBytes = bytes;
                                        fileSize = bytes!.length;
                                      });
                                    } else {
                                      setModalState(() => fileError = 'Could not read file data. Try another file.');
                                    }
                                  }
                                } catch (e) {
                                  setModalState(() => fileError = 'Picker error: $e');
                                }
                              },
                              icon: const Icon(Icons.file_open, size: 16),
                              label: Text(pickedFile != null ? 'Change File' : 'Choose File', style: const TextStyle(fontSize: 12)),
                            ),
                            if (pickedFile != null) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.red, size: 18),
                                onPressed: () {
                                  setModalState(() {
                                    pickedFile = null;
                                    fileBytes = null;
                                    fileSize = null;
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                        if (fileError != null) ...[
                          const SizedBox(height: 4),
                          Text(fileError!, style: const TextStyle(color: Colors.red, fontSize: 11)),
                        ],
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
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2040),
                            );
                            if (p != null) setModalState(() => effDate = p);
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(labelText: 'Effective Date', isDense: true, border: OutlineInputBorder()),
                            child: Text(effDate != null ? _dateFormat.format(effDate!) : 'Select Date', style: const TextStyle(fontSize: 12)),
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
                                lastDate: DateTime(2040),
                              );
                              if (p != null) setModalState(() => expDate = p);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(labelText: 'Expiry Date', isDense: true, border: OutlineInputBorder()),
                              child: Text(expDate != null ? _dateFormat.format(expDate!) : 'Select Date', style: const TextStyle(fontSize: 12)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty) return;
                  if (fileBytes == null || pickedFile == null) {
                    setModalState(() => fileError = 'Please select a document file before attaching.');
                    return;
                  }
                  Navigator.pop(ctx, {
                    'requirement_id': reqId,
                    'document_category': reqCode,
                    'title': titleCtrl.text.trim(),
                    'document_number': docNumCtrl.text.trim().isNotEmpty ? docNumCtrl.text.trim() : null,
                    'effective_date': effDate,
                    'expiry_date': expDate,
                    'file_name': pickedFile!.name,
                    'file_size': fileSize ?? fileBytes?.length ?? 0,
                    'file_bytes': fileBytes,
                  });
                },
                child: const Text('Attach File'),
              ),
            ],
          );
        },
      ),
    );

    if (attached != null) {
      final key = reqId != null ? reqId.toString() : reqCode;
      final bool allowMultiple = req['allow_multiple'] == true;
      setState(() {
        if (!allowMultiple) {
          _stagedDocs[key] = [attached];
        } else {
          _stagedDocs.putIfAbsent(key, () => []).add(attached);
        }
      });
    }
  }

  // ── Particulars Handlers ──────────────────────────────────────────────────
  void _addParticular() {
    setState(() {
      _particulars.add({
        'type': 'Spare Part',
        'descCtrl': TextEditingController(),
        'qtyCtrl': TextEditingController(text: '1'),
        'unitCtrl': TextEditingController(text: 'Nos'),
        'priceCtrl': TextEditingController(text: '0'),
      });
    });
  }

  void _removeParticular(int index) {
    setState(() {
      final p = _particulars.removeAt(index);
      (p['descCtrl'] as TextEditingController).dispose();
      (p['qtyCtrl'] as TextEditingController).dispose();
      (p['unitCtrl'] as TextEditingController).dispose();
      (p['priceCtrl'] as TextEditingController).dispose();
    });
  }

  double get _totalParticularsCost {
    double sum = 0.0;
    for (final p in _particulars) {
      final qty = double.tryParse((p['qtyCtrl'] as TextEditingController).text.trim()) ?? 0.0;
      final price = double.tryParse((p['priceCtrl'] as TextEditingController).text.trim()) ?? 0.0;
      sum += (qty * price);
    }
    return sum;
  }

  // ── Submit Maintenance Record ─────────────────────────────────────────────
  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssetId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an asset to service.'), backgroundColor: Colors.orange),
      );
      return;
    }

    // Validate mandatory documents
    final maintDocs = (_maintConfig?['document_requirements'] as List?) ?? [];
    for (final req in maintDocs) {
      final bool isReq = (req['is_required'] ?? req['is_mandatory']) == true;
      if (isReq) {
        final key = (req['id'] != null) ? req['id'].toString() : (req['document_code'] ?? req['document_type'] ?? 'doc');
        final attached = _stagedDocs[key];
        if (attached == null || attached.isEmpty) {
          final docName = req['document_name'] ?? req['document_type'] ?? 'Required Document';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Mandatory Document Missing: Please attach "$docName" before saving.'),
              backgroundColor: Colors.red.shade700,
            ),
          );
          return;
        }
      }
    }

    setState(() => _isSaving = true);

    try {
      final partsPayload = _particulars.map((p) {
        final qty = double.tryParse((p['qtyCtrl'] as TextEditingController).text.trim()) ?? 1.0;
        final price = double.tryParse((p['priceCtrl'] as TextEditingController).text.trim()) ?? 0.0;
        return {
          'particular_type': p['type'] ?? 'Spare Part',
          'item_description': (p['descCtrl'] as TextEditingController).text.trim().isNotEmpty
              ? (p['descCtrl'] as TextEditingController).text.trim()
              : 'Maintenance Line Item',
          'quantity': qty,
          'unit': (p['unitCtrl'] as TextEditingController).text.trim(),
          'unit_price': price,
        };
      }).toList();

      final payload = {
        'asset_id': _selectedAssetId,
        'maintenance_code': _codeController.text.trim(),
        'maintenance_type': _maintType,
        'maintenance_date': _maintDate.toIso8601String(),
        'status': _status,
        'priority': _priority,
        'service_center': _serviceCenterController.text.trim().isNotEmpty ? _serviceCenterController.text.trim() : null,
        'technician_name': _technicianController.text.trim().isNotEmpty ? _technicianController.text.trim() : null,
        'work_order_number': _workOrderController.text.trim().isNotEmpty ? _workOrderController.text.trim() : null,
        'invoice_number': _invoiceNumController.text.trim().isNotEmpty ? _invoiceNumController.text.trim() : null,
        'next_service_date': _nextServiceDate?.toIso8601String(),
        'notes': _notesController.text.trim().isNotEmpty ? _notesController.text.trim() : null,
        'custom_fields': _dynamicFieldValues,
        'particulars': partsPayload,
        if (_includePayment && (double.tryParse(_payAmountController.text.trim()) ?? 0.0) > 0)
          'initial_payment': {
            'amount': double.tryParse(_payAmountController.text.trim()) ?? 0.0,
            'payment_type': _payType,
            'payment_mode': _payMode,
            'payment_account': _payAccountController.text.trim(),
            'reference_number': _payRefController.text.trim().isNotEmpty ? _payRefController.text.trim() : null,
            'notes': 'Recorded during maintenance creation',
          },
      };

      final Map<String, dynamic>? savedResult;
      if (_isEdit) {
        savedResult = await _assetService.updateMaintenanceRecord(widget.existingRecord!['id'], payload);
      } else {
        savedResult = await _assetService.createMaintenanceRecord(payload);
      }

      if (savedResult != null && savedResult['id'] != null) {
        final int maintId = savedResult['id'] as int;

        // Upload attached maintenance documents with real binary bytes
        for (final entry in _stagedDocs.entries) {
          for (final doc in entry.value) {
            if (doc['file_bytes'] != null) {
              try {
                await _assetService.uploadMaintenanceDocument(
                  maintenanceId: maintId,
                  title: doc['title'] ?? 'Maintenance Document',
                  documentCategory: doc['document_category'] ?? 'maintenance',
                  fileName: doc['file_name'] ?? 'document.pdf',
                  fileBytes: doc['file_bytes'] as Uint8List,
                  requirementId: doc['requirement_id'] as int?,
                  documentNumber: doc['document_number'] as String?,
                  effectiveDate: doc['effective_date'] != null ? doc['effective_date'] as DateTime : null,
                  expiryDate: doc['expiry_date'] != null ? doc['expiry_date'] as DateTime : null,
                );
              } catch (docErr) {
                debugPrint('[MaintenanceFormDialog] Upload doc error: $docErr');
              }
            }
          }
        }

        if (!mounted) return;
        Navigator.pop(context);
        widget.onSaved();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_isEdit ? 'Maintenance record "${_codeController.text.trim()}" updated successfully!' : 'Maintenance record "${_codeController.text.trim()}" logged successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        if (!mounted) return;
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to save maintenance record. Please check inputs.'), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error saving maintenance: $e'), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: SizedBox(
        width: double.maxFinite,
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: Colors.teal.shade50,
              child: Icon(Icons.build_circle, color: Colors.teal.shade700),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_isEdit ? 'Edit Asset Maintenance' : 'Log Asset Maintenance', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(
                    _selectedAsset != null
                        ? '${_selectedAsset!['name']} • ${_selectedAsset!['asset_type_name'] ?? 'Asset'}'
                        : 'Create servicing & inspection log',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: _isLoadingAssets
            ? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            : _assets.isEmpty
                ? const Center(child: Text('No registered assets found in this company.'))
                : Form(
                    key: _formKey,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Asset Selection Dropdown
                          DropdownButtonFormField<int>(
                            value: _assets.any((a) => a['id'] == _selectedAssetId) ? _selectedAssetId : null,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'Select Registered Asset *', isDense: true, border: OutlineInputBorder()),
                            items: _assets.map((a) {
                              return DropdownMenuItem<int>(
                                value: a['id'] as int,
                                child: Text('${a['name']} (${a['asset_code']})', overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: widget.preselectedAssetId != null ? null : _onAssetChanged,
                            validator: (v) => v == null ? 'Asset selection is required' : null,
                          ),
                        const SizedBox(height: 12),

                        // Check maintenance disabled condition
                        if (_isLoadingConfig)
                          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                        else if (_maintConfig != null && _maintConfig!['is_maintenance_enabled'] == false) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.orange.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.orange.shade300),
                            ),
                            child: Column(
                              children: [
                                Icon(Icons.info_outline, size: 36, color: Colors.orange.shade800),
                                const SizedBox(height: 8),
                                Text(
                                  'Maintenance is disabled for ${_maintConfig!['category_name'] ?? 'this category'}.',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.orange.shade900),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'You can enable maintenance tracking for this category in Dashboard → Settings & Config → Asset Configuration.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 11, color: Colors.black54),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ] else ...[
                          // 2. Standard Work Order Information
                          LayoutBuilder(builder: (context, constraints) {
                            final isNarrow = constraints.maxWidth < 450;
                            if (isNarrow) {
                              return Column(
                                children: [
                                  TextFormField(
                                    controller: _codeController,
                                    decoration: const InputDecoration(labelText: 'Maintenance Code *', isDense: true, border: OutlineInputBorder()),
                                    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<String>(
                                    value: _maintType,
                                    decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                    items: _maintTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                    onChanged: (v) => setState(() => _maintType = v ?? 'Periodic Service'),
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<String>(
                                    value: _status,
                                    decoration: const InputDecoration(labelText: 'Status', isDense: true, border: OutlineInputBorder()),
                                    items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                                    onChanged: (v) => setState(() => _status = v ?? 'Scheduled'),
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: TextFormField(
                                    controller: _codeController,
                                    decoration: const InputDecoration(labelText: 'Maintenance Code *', isDense: true, border: OutlineInputBorder()),
                                    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 3,
                                  child: DropdownButtonFormField<String>(
                                    value: _maintType,
                                    decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                    items: _maintTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
                                    onChanged: (v) => setState(() => _maintType = v ?? 'Periodic Service'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 3,
                                  child: DropdownButtonFormField<String>(
                                    value: _status,
                                    decoration: const InputDecoration(labelText: 'Status', isDense: true, border: OutlineInputBorder()),
                                    items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                                    onChanged: (v) => setState(() => _status = v ?? 'Scheduled'),
                                  ),
                                ),
                              ],
                            );
                          }),
                          const SizedBox(height: 10),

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
                                    decoration: const InputDecoration(labelText: 'Maintenance Date *', isDense: true, border: OutlineInputBorder()),
                                    child: Text(_dateFormat.format(_maintDate), style: const TextStyle(fontSize: 12)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: _priority,
                                  decoration: const InputDecoration(labelText: 'Priority', isDense: true, border: OutlineInputBorder()),
                                  items: _priorities.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                                  onChanged: (v) => setState(() => _priority = v ?? 'Medium'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _serviceCenterController,
                                  decoration: const InputDecoration(labelText: 'Service Center / Workshop', isDense: true, border: OutlineInputBorder()),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  controller: _technicianController,
                                  decoration: const InputDecoration(labelText: 'Technician Name', isDense: true, border: OutlineInputBorder()),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // 3. Dynamic Category Maintenance Fields
                          if ((_maintConfig?['fields'] as List? ?? []).isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.orange.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.orange.shade200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.tune, size: 16, color: Colors.orange.shade800),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Category Dynamic Maintenance Fields (${(_maintConfig!['fields'] as List).length}):',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.orange.shade900),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ...(_maintConfig!['fields'] as List).map((f) {
                                    final fName = f['field_name'] ?? '';
                                    final fCode = f['field_code'] ?? '';
                                    final fType = f['field_type'] ?? 'text';
                                    final isReq = f['is_required'] == true;
                                    final unit = f['unit'] != null ? ' (${f['unit']})' : '';

                                    if (fType == 'dropdown' && f['options_json'] != null) {
                                      List<dynamic> opts = [];
                                      try {
                                        opts = jsonDecode(f['options_json']);
                                      } catch (_) {}
                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 8),
                                        child: DropdownButtonFormField<String>(
                                          decoration: InputDecoration(
                                            labelText: '$fName$unit${isReq ? " *" : ""}',
                                            isDense: true,
                                            border: const OutlineInputBorder(),
                                          ),
                                          items: opts.map((o) => DropdownMenuItem(value: o.toString(), child: Text(o.toString()))).toList(),
                                          validator: isReq ? (v) => v == null || v.isEmpty ? 'Required' : null : null,
                                          onChanged: (val) => _dynamicFieldValues[fCode] = val,
                                        ),
                                      );
                                    }

                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: TextFormField(
                                        keyboardType: (fType == 'number' || fType == 'decimal' || fType == 'currency')
                                            ? TextInputType.number
                                            : TextInputType.text,
                                        decoration: InputDecoration(
                                          labelText: '$fName$unit${isReq ? " *" : ""}',
                                          hintText: 'Enter $fName',
                                          isDense: true,
                                          border: const OutlineInputBorder(),
                                        ),
                                        validator: isReq ? (v) => v == null || v.trim().isEmpty ? 'Required' : null : null,
                                        onChanged: (val) => _dynamicFieldValues[fCode] = val.trim(),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          // 4. Category Maintenance Document Requirements with Real File Picker
                          if ((_maintConfig?['document_requirements'] as List? ?? []).isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.blue.shade200),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(Icons.description, size: 16, color: Colors.blue.shade800),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Maintenance Document Requirements (${(_maintConfig!['document_requirements'] as List).length}):',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blue.shade900),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ...(_maintConfig!['document_requirements'] as List).map((req) {
                                    final bool isMandatory = (req['is_required'] ?? req['is_mandatory']) == true;
                                    final String docName = req['document_name'] ?? req['document_type'] ?? 'Document';
                                    final String reqKey = (req['id'] != null)
                                        ? req['id'].toString()
                                        : (req['document_code'] ?? req['document_type'] ?? 'doc');
                                    final attached = _stagedDocs[reqKey] ?? [];

                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: (isMandatory && attached.isEmpty) ? Colors.red.shade300 : Colors.grey.shade300,
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(docName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                              ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: isMandatory ? Colors.red.shade100 : Colors.grey.shade100,
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  isMandatory ? 'MANDATORY' : 'OPTIONAL',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.bold,
                                                    color: isMandatory ? Colors.red.shade900 : Colors.grey.shade800,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              FilledButton.tonalIcon(
                                                style: FilledButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                  visualDensity: VisualDensity.compact,
                                                ),
                                                icon: const Icon(Icons.file_upload_outlined, size: 14),
                                                label: const Text('Attach File', style: TextStyle(fontSize: 11)),
                                                onPressed: () => _openAttachDocModal(req),
                                              ),
                                            ],
                                          ),
                                          if (attached.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            ...attached.asMap().entries.map((entry) {
                                              final d = entry.value;
                                              return Container(
                                                margin: const EdgeInsets.only(bottom: 4),
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: Colors.teal.shade50,
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Row(
                                                  children: [
                                                    const Icon(Icons.check_circle, size: 14, color: Colors.teal),
                                                    const SizedBox(width: 6),
                                                    Expanded(
                                                      child: Text(
                                                        '${d['file_name']} (${((d['file_size'] ?? 0) / 1024).toStringAsFixed(1)} KB)',
                                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ),
                                                    IconButton(
                                                      icon: const Icon(Icons.close, size: 14, color: Colors.red),
                                                      padding: EdgeInsets.zero,
                                                      constraints: const BoxConstraints(),
                                                      onPressed: () {
                                                        setState(() => attached.removeAt(entry.key));
                                                      },
                                                    ),
                                                  ],
                                                ),
                                              );
                                            }),
                                          ],
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          // 5. Itemized Particulars / Service Items
                          Card(
                            elevation: 0,
                            color: Colors.grey.shade50,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: Colors.grey.shade300),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Service Items / Particulars (${_particulars.length})',
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                      ),
                                      TextButton.icon(
                                        icon: const Icon(Icons.add, size: 14),
                                        label: const Text('Add Item', style: TextStyle(fontSize: 11)),
                                        onPressed: _addParticular,
                                      ),
                                    ],
                                  ),
                                  if (_particulars.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    ..._particulars.asMap().entries.map((entry) {
                                      final idx = entry.key;
                                      final p = entry.value;
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: Colors.grey.shade200),
                                        ),
                                        child: Column(
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  flex: 3,
                                                  child: DropdownButtonFormField<String>(
                                                    value: p['type'],
                                                    decoration: const InputDecoration(labelText: 'Type', isDense: true, border: OutlineInputBorder()),
                                                    items: _particularTypes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 11)))).toList(),
                                                    onChanged: (v) => setState(() => p['type'] = v ?? 'Spare Part'),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  flex: 5,
                                                  child: TextFormField(
                                                    controller: p['descCtrl'],
                                                    decoration: const InputDecoration(labelText: 'Item Description', isDense: true, border: OutlineInputBorder()),
                                                  ),
                                                ),
                                                IconButton(
                                                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                                  onPressed: () => _removeParticular(idx),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: TextFormField(
                                                    controller: p['qtyCtrl'],
                                                    keyboardType: TextInputType.number,
                                                    decoration: const InputDecoration(labelText: 'Qty', isDense: true, border: OutlineInputBorder()),
                                                    onChanged: (_) => setState(() {}),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: TextFormField(
                                                    controller: p['unitCtrl'],
                                                    decoration: const InputDecoration(labelText: 'Unit', isDense: true, border: OutlineInputBorder()),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: TextFormField(
                                                    controller: p['priceCtrl'],
                                                    keyboardType: TextInputType.number,
                                                    decoration: const InputDecoration(labelText: 'Rate (₹)', isDense: true, border: OutlineInputBorder()),
                                                    onChanged: (_) => setState(() {}),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Text(
                                          'Total Particulars Cost: ₹${_totalParticularsCost.toStringAsFixed(2)}',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 6. Payment Voucher Option (Decision 20)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: _includePayment ? Colors.teal.shade50 : Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _includePayment ? Colors.teal.shade300 : Colors.grey.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SwitchListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('Record Initial Payment Voucher', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                  subtitle: const Text('Links maintenance directly with Central Transaction Engine', style: TextStyle(fontSize: 11)),
                                  value: _includePayment,
                                  activeColor: Colors.teal.shade700,
                                  onChanged: (v) => setState(() => _includePayment = v),
                                ),
                                if (_includePayment) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextFormField(
                                          controller: _payAmountController,
                                          keyboardType: TextInputType.number,
                                          decoration: const InputDecoration(labelText: 'Paid Amount (₹) *', isDense: true, border: OutlineInputBorder()),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          value: _payType,
                                          decoration: const InputDecoration(labelText: 'Payment Type', isDense: true, border: OutlineInputBorder()),
                                          items: ['Advance', 'Part Payment', 'Final Settlement'].map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 11)))).toList(),
                                          onChanged: (v) => setState(() => _payType = v ?? 'Advance'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          value: _payMode,
                                          decoration: const InputDecoration(labelText: 'Mode', isDense: true, border: OutlineInputBorder()),
                                          items: ['Cash', 'Bank Transfer', 'Cheque', 'UPI'].map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 11)))).toList(),
                                          onChanged: (v) => setState(() => _payMode = v ?? 'Bank Transfer'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextFormField(
                                          controller: _payRefController,
                                          decoration: const InputDecoration(labelText: 'Txn Ref / Cheque No', isDense: true, border: OutlineInputBorder()),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          TextFormField(
                            controller: _notesController,
                            maxLines: 2,
                            decoration: const InputDecoration(labelText: 'Notes / Remarks (Optional)', isDense: true, border: OutlineInputBorder()),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (_maintConfig == null || _maintConfig!['is_maintenance_enabled'] != false)
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
            onPressed: (_isSaving || _isLoadingAssets || _isLoadingConfig) ? null : _handleSave,
            icon: _isSaving
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.check, size: 16),
            label: Text(_isSaving ? 'Saving...' : (_isEdit ? 'UPDATE MAINTENANCE' : 'LOG MAINTENANCE')),
          ),
      ],
    );
  }
}
