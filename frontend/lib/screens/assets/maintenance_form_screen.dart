import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../widgets/document_capture_helper.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/format_service.dart';
import '../../services/transaction_service.dart';
import '../../services/api_service.dart';
import '../../services/sync_service.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/form_validation_helper.dart';
import '../../widgets/maintenance_payment_dialog.dart';

class MaintenanceFormScreen extends StatefulWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? existingRecord;
  final VoidCallback? onSaved;
  final AssetService? assetService;
  final AssetConfigService? configService;
  final TransactionService? txnService;

  const MaintenanceFormScreen({
    super.key,
    this.preselectedAssetId,
    this.existingRecord,
    this.onSaved,
    this.assetService,
    this.configService,
    this.txnService,
  });

  @override
  State<MaintenanceFormScreen> createState() => _MaintenanceFormScreenState();
}

class _MaintenanceFormScreenState extends State<MaintenanceFormScreen> {
  final _coordinator = FormValidationCoordinator();
  late final AssetService _assetService = widget.assetService ?? AssetService();
  late final AssetConfigService _configService = widget.configService ?? AssetConfigService();
  late final TransactionService _txnService = widget.txnService ?? TransactionService();
  final _apiService = ApiService();
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool get _isEdit => widget.existingRecord != null;

  bool _isLoadingAssets = true;
  bool _isLoadingConfig = false;
  bool _isSaving = false;

  List<Map<String, dynamic>> _assets = [];
  int? _selectedAssetId;
  Map<String, dynamic>? _selectedAsset;
  Map<String, dynamic>? _selectedAssetDetail;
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

  // Dynamic fields persistent controllers & focus nodes
  final Map<String, dynamic> _dynamicFieldValues = {};
  final Map<String, TextEditingController> _dynamicControllers = {};
  final Map<String, FocusNode> _dynamicFocusNodes = {};

  TextEditingController _getDynamicController(String fCode, dynamic initialVal) {
    if (!_dynamicControllers.containsKey(fCode)) {
      _dynamicControllers[fCode] = TextEditingController(text: initialVal != null ? initialVal.toString() : '');
    }
    return _dynamicControllers[fCode]!;
  }

  FocusNode _getDynamicFocusNode(String fCode) {
    if (!_dynamicFocusNodes.containsKey(fCode)) {
      _dynamicFocusNodes[fCode] = FocusNode();
    }
    return _dynamicFocusNodes[fCode]!;
  }

  // key: requirementId or docCode, value: list of staged documents
  final Map<String, List<Map<String, dynamic>>> _stagedDocs = {};

  // Sub-section 1: Service Items (Spare Part, Labour, Lubricant/Oil, Machining/Lathe)
  final List<Map<String, dynamic>> _serviceItems = [];

  // Sub-section 2: Particulars & Incidental Expenses (Transport, Consumables, Additional Repair, Taxes/Fees, Other)
  final List<Map<String, dynamic>> _particulars = [];

  // Payment voucher & Settlement
  List<Map<String, dynamic>> _existingPayments = [];
  double _existingTotalPaid = 0.0;
  final _payAmountController = TextEditingController();
  final _payRefController = TextEditingController();
  final _payNotesController = TextEditingController();
  DateTime _payDate = DateTime.now();
  String _payType = 'Part Payment';
  String _payMode = 'Bank Transfer';
  List<Map<String, dynamic>> _accountsList = [];
  String? _selectedPaymentAccount;

  double get _enteredPaymentAmount => double.tryParse(_payAmountController.text.trim()) ?? 0.0;
  double get _totalPaidAmount => _isEdit ? (_existingTotalPaid + _enteredPaymentAmount) : _enteredPaymentAmount;
  double get _paidAmount => _totalPaidAmount;
  double get _outstandingAmount => math.max(0.0, _totalMaintenanceExpense - _totalPaidAmount);
  double get _overpaidAmount => math.max(0.0, _totalPaidAmount - _totalMaintenanceExpense);

  String get _paymentStatus {
    final paid = _totalPaidAmount;
    final cost = _totalMaintenanceExpense;
    if (paid <= 0.0) return 'UNPAID';
    if (cost > 0.0 && (paid - cost).abs() < 0.005) return 'FULLY PAID';
    if (cost > 0.0 && paid < cost) return 'PARTIALLY PAID';
    if (paid > cost) return cost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
    return 'UNPAID';
  }

  void _autoSelectPaymentType() {
    final entered = _enteredPaymentAmount;
    if (entered <= 0) {
      _payType = 'Part Payment';
      return;
    }
    final effectiveTotal = _totalPaidAmount;
    if (_totalMaintenanceExpense > 0 && effectiveTotal >= _totalMaintenanceExpense) {
      _payType = 'Final Settlement';
    } else if (effectiveTotal > 0 && effectiveTotal < _totalMaintenanceExpense) {
      _payType = 'Part Payment';
    } else if (_totalMaintenanceExpense == 0 && effectiveTotal > 0) {
      _payType = 'Advance';
    }
  }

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

  final List<String> _serviceItemTypes = [
    'Spare Part',
    'Labour',
    'Lubricant/Oil',
    'Machining/Lathe',
  ];

  final List<String> _particularTypes = [
    'Transport',
    'Consumables',
    'Additional Repair',
    'Taxes/Fees',
    'Other',
  ];

  List<String> _paymentModes = [
    'Bank Transfer',
    'Cash',
    'UPI',
    'Cheque',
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
    _coordinator.dispose();
    _codeController.dispose();
    _technicianController.dispose();
    _serviceCenterController.dispose();
    _workOrderController.dispose();
    _invoiceNumController.dispose();
    _notesController.dispose();
    _payAmountController.dispose();
    _payRefController.dispose();
    _payNotesController.dispose();

    for (final s in _serviceItems) {
      (s['descCtrl'] as TextEditingController).dispose();
      (s['qtyCtrl'] as TextEditingController).dispose();
      (s['unitCtrl'] as TextEditingController).dispose();
      (s['priceCtrl'] as TextEditingController).dispose();
    }
    for (final p in _particulars) {
      (p['descCtrl'] as TextEditingController).dispose();
      (p['amountCtrl'] as TextEditingController).dispose();
      (p['notesCtrl'] as TextEditingController).dispose();
    }
    for (final c in _dynamicControllers.values) {
      c.dispose();
    }
    for (final f in _dynamicFocusNodes.values) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoadingAssets = true);

    // 1. Load accounts for payment
    try {
      final accs = await _txnService.getAccountsWithBalances();
      if (accs.isNotEmpty) {
        _accountsList = accs;
        final defaultAcc = TransactionService.pickDefaultAccount(_accountsList) ?? _accountsList.first;
        _selectedPaymentAccount = defaultAcc['name']?.toString();
      } else {
        _accountsList = [
          {'name': 'Petty Cash', 'current_balance': 0.0},
          {'name': 'Cash', 'current_balance': 0.0},
          {'name': 'Bank Account', 'current_balance': 0.0},
        ];
        _selectedPaymentAccount = 'Cash';
      }
    } catch (e) {
      debugPrint('[MaintenanceFormDialog] Error loading accounts: $e');
      _accountsList = [
        {'name': 'Petty Cash', 'current_balance': 0.0},
        {'name': 'Cash', 'current_balance': 0.0},
        {'name': 'Bank Account', 'current_balance': 0.0},
      ];
      _selectedPaymentAccount = 'Cash';
    }

    // 1.1 Load payment modes from central Payment Mode lookup
    try {
      final activeModes = await _apiService.getActivePaymentModes();
      if (activeModes.isNotEmpty) {
        _paymentModes = List<String>.from(activeModes);
      }
    } catch (e) {
      debugPrint('[MaintenanceFormDialog] Error loading payment modes: $e');
    }
    // Ensure current _payMode is preserved in the list for editing historical records
    if (_payMode.isNotEmpty && !_paymentModes.contains(_payMode)) {
      _paymentModes.add(_payMode);
    }

    final assets = await _assetService.getAssets();
    if (!mounted) return;

    int? targetId = _selectedAssetId;
    if (targetId == null && assets.isNotEmpty) {
      final rawFirstId = assets.first['id'];
      targetId = rawFirstId is int ? rawFirstId : int.tryParse(rawFirstId?.toString() ?? '');
    }

    Map<String, dynamic>? assetObj;
    if (targetId != null) {
      assetObj = assets.firstWhere(
        (a) {
          final id = a['id'] is int ? a['id'] : int.tryParse(a['id']?.toString() ?? '');
          return id == targetId;
        },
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

          if (full['payments'] is List) {
            _existingPayments = List<Map<String, dynamic>>.from(full['payments']);
          }
          _existingTotalPaid = (full['total_paid'] as num?)?.toDouble() ?? 0.0;

          if (full['particulars'] is List) {
            _serviceItems.clear();
            _particulars.clear();
            for (final p in full['particulars']) {
              final pType = p['particular_type']?.toString() ?? 'Spare Part';
              if (_particularTypes.contains(pType)) {
                _particulars.add({
                  'type': pType,
                  'descCtrl': TextEditingController(text: p['item_description'] ?? ''),
                  'amountCtrl': TextEditingController(text: (p['amount'] ?? p['unit_price'] ?? 0.0).toString()),
                  'notesCtrl': TextEditingController(text: p['notes'] ?? ''),
                });
              } else {
                _serviceItems.add({
                  'type': pType,
                  'descCtrl': TextEditingController(text: p['item_description'] ?? ''),
                  'qtyCtrl': TextEditingController(text: (p['quantity'] ?? 1.0).toString()),
                  'unitCtrl': TextEditingController(text: p['unit'] ?? 'Nos'),
                  'priceCtrl': TextEditingController(text: (p['unit_price'] ?? 0.0).toString()),
                });
              }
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
    if (!_isEdit) {
      for (final c in _dynamicControllers.values) {
        c.dispose();
      }
      _dynamicControllers.clear();
      for (final f in _dynamicFocusNodes.values) {
        f.dispose();
      }
      _dynamicFocusNodes.clear();
      _dynamicFieldValues.clear();
      _stagedDocs.clear();
    }
    try {
      final results = await Future.wait([
        _assetService.getAssetMaintenanceConfig(assetId),
        _assetService.getAssetDetail(assetId),
      ]);
      final cfg = results[0];
      final detail = results[1];

      // Always prefer live category maintenance-config so edits made in
      // Setting & Config -> Asset Configuration -> Asset Category Configuration
      // reflect immediately for existing assets as well.
      Map<String, dynamic>? effectiveCfg = cfg;
      final dynamic rawTypeId = _selectedAsset?['asset_type_id'] ?? detail?['asset_type_id'] ?? cfg?['category_id'];
      final int? typeId = rawTypeId is int ? rawTypeId : int.tryParse(rawTypeId?.toString() ?? '');
      if (typeId != null) {
        final liveCfg = await _configService.getCategoryMaintenanceConfig(typeId);
        if (liveCfg != null) {
          effectiveCfg = {
            ...?cfg,
            ...liveCfg,
            if (cfg?['asset_code'] != null) 'asset_code': cfg!['asset_code'],
            if (cfg?['asset_name'] != null) 'asset_name': cfg!['asset_name'],
          };
        }
      }

      final fieldsList = (effectiveCfg?['fields'] as List? ?? []);
      for (final rawF in fieldsList) {
        if (rawF is! Map) continue;
        final fCode = (rawF['field_code'] ?? '').toString();
        if (fCode.isEmpty || (_dynamicFieldValues[fCode] != null && _dynamicFieldValues[fCode].toString().isNotEmpty)) {
          continue;
        }
        if (_isEdit) {
          switch (fCode) {
            case 'maintenance_type':
              _dynamicFieldValues[fCode] = _maintType;
              break;
            case 'maintenance_date':
              _dynamicFieldValues[fCode] = _dateFormat.format(_maintDate);
              break;
            case 'service_center':
              if (_serviceCenterController.text.trim().isNotEmpty) {
                _dynamicFieldValues[fCode] = _serviceCenterController.text.trim();
              }
              break;
            case 'technician_name':
              if (_technicianController.text.trim().isNotEmpty) {
                _dynamicFieldValues[fCode] = _technicianController.text.trim();
              }
              break;
            case 'work_order_number':
              if (_workOrderController.text.trim().isNotEmpty) {
                _dynamicFieldValues[fCode] = _workOrderController.text.trim();
              }
              break;
            case 'next_service_date':
              if (_nextServiceDate != null) {
                _dynamicFieldValues[fCode] = _dateFormat.format(_nextServiceDate!);
              }
              break;
            case 'maintenance_remarks':
            case 'notes':
              if (_notesController.text.trim().isNotEmpty) {
                _dynamicFieldValues[fCode] = _notesController.text.trim();
              }
              break;
          }
        } else if (rawF['default_value'] != null && rawF['default_value'].toString().isNotEmpty) {
          _dynamicFieldValues[fCode] = rawF['default_value'];
        } else if (fCode == 'maintenance_date') {
          _dynamicFieldValues[fCode] = _dateFormat.format(_maintDate);
        }
      }

      if (!mounted) return;
      setState(() {
        _maintConfig = effectiveCfg;
        _selectedAssetDetail = detail;
        _isLoadingConfig = false;
      });
    } catch (e) {
      debugPrint('[MaintenanceFormDialog] Error loading asset config or detail: $e');
      if (mounted) {
        setState(() => _isLoadingConfig = false);
      }
    }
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

    PickedDocumentAttachment? pickedDoc;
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

                  // File / Camera Picker Box
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: pickedDoc != null ? Colors.teal.shade50 : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: pickedDoc != null ? Colors.teal.shade300 : Colors.grey.shade300,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              pickedDoc != null
                                  ? (pickedDoc!.isImage ? Icons.image : Icons.check_circle)
                                  : Icons.upload_file,
                              color: pickedDoc != null ? Colors.teal.shade700 : Colors.grey.shade700,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                pickedDoc != null
                                    ? pickedDoc!.fileName
                                    : 'No file selected (PDF, JPG, PNG)',
                                style: TextStyle(
                                  fontWeight: pickedDoc != null ? FontWeight.bold : FontWeight.normal,
                                  fontSize: 12,
                                  color: pickedDoc != null ? Colors.teal.shade900 : Colors.black54,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (pickedDoc != null)
                              Text(
                                DocumentCaptureHelper.formatFileSize(pickedDoc!.sizeBytes),
                                style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
                              ),
                          ],
                        ),
                        if (pickedDoc != null && pickedDoc!.isImage) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.memory(
                              pickedDoc!.bytes,
                              height: 110,
                              width: double.infinity,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                setModalState(() => fileError = null);
                                final picked = await DocumentCaptureHelper.pickFile(ctx);
                                if (picked != null && ctx.mounted) {
                                  setModalState(() => pickedDoc = picked);
                                }
                              },
                              icon: const Icon(Icons.file_open, size: 16),
                              label: Text(
                                pickedDoc != null ? 'Change File' : 'Choose File',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                setModalState(() => fileError = null);
                                final captured = await DocumentCaptureHelper.takePhotoWithPreview(ctx);
                                if (captured != null && ctx.mounted) {
                                  setModalState(() => pickedDoc = captured);
                                }
                              },
                              icon: const Icon(Icons.camera_alt_outlined, size: 16),
                              label: const Text('Take Photo', style: TextStyle(fontSize: 12)),
                            ),
                            if (pickedDoc != null)
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.red, size: 18),
                                tooltip: 'Remove file',
                                onPressed: () => setModalState(() => pickedDoc = null),
                              ),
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
                                lastDate: DateTime(2040),
                              );
                              if (p != null) setModalState(() => expDate = p);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(labelText: 'Expiry Date', isDense: true, border: OutlineInputBorder()),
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
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                onPressed: () {
                  if (titleCtrl.text.trim().isEmpty) return;
                  if (pickedDoc == null) {
                    setModalState(() => fileError = 'Please select or capture a document before attaching.');
                    return;
                  }
                  Navigator.pop(ctx, {
                    'requirement_id': reqId,
                    'document_category': reqCode,
                    'title': titleCtrl.text.trim(),
                    'document_number': docNumCtrl.text.trim().isNotEmpty ? docNumCtrl.text.trim() : null,
                    'effective_date': effDate,
                    'expiry_date': expDate,
                    'file_name': pickedDoc!.fileName,
                    'file_size': pickedDoc!.sizeBytes,
                    'file_bytes': pickedDoc!.bytes,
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

  // ── Service Items & Particulars Handlers ─────────────────────────────────
  void _addServiceItem() {
    setState(() {
      _serviceItems.add({
        'type': 'Spare Part',
        'descCtrl': TextEditingController(),
        'qtyCtrl': TextEditingController(text: '1'),
        'unitCtrl': TextEditingController(text: 'Nos'),
        'priceCtrl': TextEditingController(),
      });
    });
  }

  void _removeServiceItem(int index) {
    setState(() {
      final s = _serviceItems.removeAt(index);
      (s['descCtrl'] as TextEditingController).dispose();
      (s['qtyCtrl'] as TextEditingController).dispose();
      (s['unitCtrl'] as TextEditingController).dispose();
      (s['priceCtrl'] as TextEditingController).dispose();
    });
  }

  void _addParticular() {
    setState(() {
      _particulars.add({
        'type': 'Transport',
        'descCtrl': TextEditingController(),
        'amountCtrl': TextEditingController(),
        'notesCtrl': TextEditingController(),
      });
    });
  }

  void _removeParticular(int index) {
    setState(() {
      final p = _particulars.removeAt(index);
      (p['descCtrl'] as TextEditingController).dispose();
      (p['amountCtrl'] as TextEditingController).dispose();
      (p['notesCtrl'] as TextEditingController).dispose();
    });
  }

  double get _totalServiceItemsCost {
    double sum = 0.0;
    for (final s in _serviceItems) {
      final qty = double.tryParse((s['qtyCtrl'] as TextEditingController).text.trim()) ?? 0.0;
      final price = double.tryParse((s['priceCtrl'] as TextEditingController).text.trim()) ?? 0.0;
      sum += (qty * price);
    }
    return sum;
  }

  double get _totalParticularsCost {
    double sum = 0.0;
    for (final p in _particulars) {
      final amt = double.tryParse((p['amountCtrl'] as TextEditingController).text.trim()) ?? 0.0;
      sum += amt;
    }
    return sum;
  }

  double get _totalMaintenanceExpense => _totalServiceItemsCost + _totalParticularsCost;

  // ── Submit Maintenance Record ─────────────────────────────────────────────
  Future<void> _handleSave() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (_selectedAssetId == null) return;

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
      final partsPayload = [
        ..._serviceItems.map((s) {
          final qty = double.tryParse((s['qtyCtrl'] as TextEditingController).text.trim()) ?? 0.0;
          final price = double.tryParse((s['priceCtrl'] as TextEditingController).text.trim()) ?? 0.0;
          return {
            'particular_type': s['type'] ?? 'Spare Part',
            'item_description': (s['descCtrl'] as TextEditingController).text.trim().isNotEmpty
                ? (s['descCtrl'] as TextEditingController).text.trim()
                : 'Service Item',
            'quantity': qty,
            'unit': (s['unitCtrl'] as TextEditingController).text.trim(),
            'unit_price': price,
            'amount': (qty * price),
          };
        }),
        ..._particulars.map((p) {
          final amt = double.tryParse((p['amountCtrl'] as TextEditingController).text.trim()) ?? 0.0;
          return {
            'particular_type': p['type'] ?? 'Transport',
            'item_description': (p['descCtrl'] as TextEditingController).text.trim().isNotEmpty
                ? (p['descCtrl'] as TextEditingController).text.trim()
                : 'Maintenance Particular',
            'quantity': 1.0,
            'unit': 'Job',
            'unit_price': amt,
            'amount': amt,
            'notes': (p['notesCtrl'] as TextEditingController).text.trim().isNotEmpty
                ? (p['notesCtrl'] as TextEditingController).text.trim()
                : null,
          };
        }),
      ];

      final double enteredAmount = _enteredPaymentAmount;
      if (enteredAmount < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Paid Amount cannot be negative.'), backgroundColor: Colors.red),
        );
        return;
      }

      if (enteredAmount > 0 && (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select a Paid From Account for the payment settlement.'), backgroundColor: Colors.orange),
        );
        return;
      }

      String? resolvedDyn(String code) {
        final v = _dynamicFieldValues[code]?.toString().trim();
        return (v != null && v.isNotEmpty) ? v : null;
      }

      final resolvedMaintDate = DateTime.tryParse(resolvedDyn('maintenance_date') ?? '') ?? _maintDate;
      final resolvedNextDate = DateTime.tryParse(resolvedDyn('next_service_date') ?? '') ?? _nextServiceDate;
      final resolvedWorkOrder = resolvedDyn('work_order_number') ?? (_workOrderController.text.trim().isNotEmpty ? _workOrderController.text.trim() : null);
      final resolvedNotes = resolvedDyn('maintenance_remarks') ?? resolvedDyn('notes') ?? (_notesController.text.trim().isNotEmpty ? _notesController.text.trim() : null);

      final payload = {
        'asset_id': _selectedAssetId,
        'maintenance_code': _codeController.text.trim(),
        'maintenance_type': resolvedDyn('maintenance_type') ?? _maintType,
        'maintenance_date': resolvedMaintDate.toIso8601String(),
        'status': _status,
        'priority': _priority,
        'service_center': resolvedDyn('service_center') ?? (_serviceCenterController.text.trim().isNotEmpty ? _serviceCenterController.text.trim() : null),
        'technician_name': resolvedDyn('technician_name') ?? (_technicianController.text.trim().isNotEmpty ? _technicianController.text.trim() : null),
        'work_order_number': resolvedWorkOrder,
        'invoice_number': _invoiceNumController.text.trim().isNotEmpty ? _invoiceNumController.text.trim() : null,
        'next_service_date': resolvedNextDate?.toIso8601String(),
        'notes': resolvedNotes,
        'custom_fields': _dynamicFieldValues,
        'particulars': partsPayload,
        if (!_isEdit && enteredAmount > 0)
          'initial_payment': {
            'amount': enteredAmount,
            'payment_date': _payDate.toIso8601String(),
            'payment_type': _payType,
            'payment_mode': _payMode,
            'payment_account': _selectedPaymentAccount ?? 'Cash',
            'reference_number': _payRefController.text.trim().isNotEmpty ? _payRefController.text.trim() : null,
            'notes': _payNotesController.text.trim().isNotEmpty ? _payNotesController.text.trim() : 'Recorded during maintenance creation',
          },
        if (_isEdit && enteredAmount > 0)
          'additional_payment': {
            'amount': enteredAmount,
            'payment_date': _payDate.toIso8601String(),
            'payment_type': _payType,
            'payment_mode': _payMode,
            'payment_account': _selectedPaymentAccount ?? 'Cash',
            'reference_number': _payRefController.text.trim().isNotEmpty ? _payRefController.text.trim() : null,
            'notes': _payNotesController.text.trim().isNotEmpty ? _payNotesController.text.trim() : 'Additional payment recorded during maintenance update',
          },
      };

      final Map<String, dynamic>? savedResult;
      if (_isEdit) {
        savedResult = await _assetService.updateMaintenanceRecord(widget.existingRecord!['id'], payload);
      } else {
        savedResult = await _assetService.createMaintenanceRecord(payload);
      }

      if (savedResult != null && savedResult['id'] != null) {
        final int maintId = savedResult['id'] is int
            ? savedResult['id'] as int
            : int.parse(savedResult['id'].toString());

        String? ledgerSyncError;
        // Post payment vouchers to Central Daily Ledger if present
        if (savedResult['payments'] is List && (savedResult['payments'] as List).isNotEmpty) {
          for (final pv in savedResult['payments']) {
            final amt = (pv['amount'] as num?)?.toDouble() ?? 0.0;
            if (amt > 0) {
              try {
                final pvId = pv['id'] is int
                    ? pv['id'] as int
                    : int.tryParse(pv['id']?.toString() ?? '');
                await _txnService.saveTransaction(
                  txnDate: pv['payment_date'] != null
                      ? pv['payment_date'].toString().split('T')[0]
                      : _maintDate.toIso8601String().split('T')[0],
                  txnType: (pv['payment_type'] == 'Refund') ? 'Credit' : 'Debit',
                  module: 'Asset',
                  category: 'Asset Maintenance',
                  subcategory: _maintType,
                  detail: 'Voucher: ${pv['voucher_number'] ?? 'V-$maintId'} | Asset: ${_selectedAsset?['asset_code'] ?? _selectedAssetId}',
                  amount: amt,
                  paymentAccount: pv['payment_account']?.toString() ?? _selectedPaymentAccount ?? 'Cash',
                  relatedRecordId: maintId,
                  sourceModule: 'ASSET_MAINTENANCE',
                  sourceSection: 'MAINTENANCE_VOUCHER',
                  sourceRecordId: pvId,
                  sourceTransactionType: pv['payment_type']?.toString() ?? 'Advance',
                  reference: pv['reference_number']?.toString() ?? _payRefController.text.trim(),
                  description: 'Asset Maintenance Payment - ${_codeController.text.trim()} - ${pv['payment_type'] ?? 'Payment'}',
                );
              } catch (ledgerErr) {
                debugPrint('[MaintenanceFormDialog] Local ledger sync error: $ledgerErr');
                ledgerSyncError = ledgerErr.toString().replaceAll('Exception:', '').trim();
              }
            }
          }
        }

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
        SyncService.notifyDataChanged();
        widget.onSaved?.call();
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              ledgerSyncError != null
                  ? 'Maintenance saved, but Daily Ledger sync failed: $ledgerSyncError'
                  : (_isEdit ? 'Maintenance record "${_codeController.text.trim()}" updated successfully!' : 'Maintenance record "${_codeController.text.trim()}" logged successfully!'),
            ),
            backgroundColor: ledgerSyncError != null ? Colors.orange.shade800 : Colors.green,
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

  Widget _buildAssetAttributeChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.black87),
            ),
          ],
        ),
        softWrap: true,
      ),
    );
  }

  List<String> _parseDropdownOptions(dynamic raw) {
    if (raw == null) return [];
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return [];
    if (text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is List) {
          return decoded.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
        }
      } catch (_) {}
    }
    return text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  }

  Widget _buildDynamicMaintField(Map<String, dynamic> f) {
    final String fName = (f['field_name'] ?? '').toString();
    final String fCode = (f['field_code'] ?? '').toString();
    final String fType = (f['field_type'] ?? 'text').toString().toLowerCase().trim();
    final bool isReq = f['is_required'] == true;
    final String unit = (f['unit'] != null && f['unit'].toString().trim().isNotEmpty) ? ' (${f['unit']})' : '';
    final String label = '$fName$unit${isReq ? " *" : ""}';

    if (fType == 'dropdown') {
      final opts = _parseDropdownOptions(f['options_json']);
      final curStr = _dynamicFieldValues[fCode]?.toString();
      if (curStr != null && curStr.isNotEmpty && !opts.contains(curStr)) {
        opts.add(curStr);
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AppStandardDropdown<String>(
          key: ValueKey('maint_dd_${_selectedAssetId}_$fCode'),
          value: (curStr != null && opts.contains(curStr)) ? curStr : null,
          items: opts,
          labelText: fName + unit,
          isRequired: isReq,
          isDense: true,
          validator: isReq ? (v) => v == null || v.isEmpty ? '$fName is required' : null : null,
          onChanged: (val) {
            setState(() {
              _dynamicFieldValues[fCode] = val;
              if (fCode == 'maintenance_type' && val != null) {
                _maintType = val;
              }
            });
          },
        ),
      );
    }

    if (fType == 'date') {
      final curStr = _dynamicFieldValues[fCode]?.toString();
      final DateTime? parsed = (curStr != null && curStr.isNotEmpty) ? DateTime.tryParse(curStr) : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: FormField<String>(
          key: ValueKey('maint_date_${_selectedAssetId}_$fCode'),
          initialValue: curStr,
          validator: isReq ? (v) => (v == null || v.trim().isEmpty) ? '$fName is required' : null : null,
          builder: (state) {
            return InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: parsed ?? DateTime.now(),
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2040),
                );
                if (picked != null) {
                  final formatted = _dateFormat.format(picked);
                  setState(() {
                    _dynamicFieldValues[fCode] = formatted;
                    if (fCode == 'maintenance_date') _maintDate = picked;
                    if (fCode == 'next_service_date') _nextServiceDate = picked;
                  });
                  state.didChange(formatted);
                }
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: label,
                  errorText: state.errorText,
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: (!isReq && parsed != null)
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            setState(() {
                              _dynamicFieldValues.remove(fCode);
                              if (fCode == 'next_service_date') _nextServiceDate = null;
                            });
                            state.didChange(null);
                          },
                        )
                      : const Icon(Icons.calendar_today, size: 16),
                ),
                child: Text(
                  parsed != null ? FormatService.formatDate(parsed) : 'Select $fName',
                  style: TextStyle(fontSize: 12, color: parsed != null ? Colors.black87 : Colors.grey.shade600),
                ),
              ),
            );
          },
        ),
      );
    }

    if (fType == 'boolean' || fType == 'checkbox' || fType == 'switch') {
      final rawVal = _dynamicFieldValues[fCode];
      final bool isChecked = rawVal == true || rawVal?.toString().toLowerCase() == 'true' || rawVal == 1;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade400),
          borderRadius: BorderRadius.circular(4),
          color: Colors.white,
        ),
        child: SwitchListTile(
          key: ValueKey('maint_bool_${_selectedAssetId}_$fCode'),
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          title: Text(label, style: const TextStyle(fontSize: 12)),
          value: isChecked,
          onChanged: (v) => setState(() => _dynamicFieldValues[fCode] = v),
        ),
      );
    }

    final isNumeric = fType == 'number' || fType == 'decimal' || fType == 'currency';
    final isTextarea = fType == 'textarea';
    final hint = (f['placeholder'] != null && f['placeholder'].toString().trim().isNotEmpty)
        ? f['placeholder'].toString()
        : 'Enter $fName';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextFormField(
        key: ValueKey('maint_field_${_selectedAssetId}_$fCode'),
        controller: _getDynamicController(fCode, _dynamicFieldValues[fCode]),
        focusNode: _getDynamicFocusNode(fCode),
        minLines: isTextarea ? 2 : 1,
        maxLines: isTextarea ? 4 : 1,
        keyboardType: isNumeric
            ? const TextInputType.numberWithOptions(decimal: true)
            : (isTextarea ? TextInputType.multiline : TextInputType.text),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
        validator: isReq ? (v) => v == null || v.trim().isEmpty ? '$fName is required' : null : null,
        onChanged: (val) => _dynamicFieldValues[fCode] = val.trim(),
      ),
    );
  }

  Widget _buildRegisteredAssetFields() {
    final a = _selectedAssetDetail ?? _selectedAsset;
    if (a == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Text('No asset selected', style: TextStyle(fontSize: 12, color: Colors.grey)),
      );
    }

    final rawCustomFields = _selectedAssetDetail?['field_values'];
    final customFields = (rawCustomFields is List)
        ? rawCustomFields.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
        : <Map<String, dynamic>>[];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _buildAssetAttributeChip('Category', (a['asset_type_name'] ?? 'Asset').toString()),
              _buildAssetAttributeChip('Asset Code', (a['asset_code'] ?? '—').toString()),
              _buildAssetAttributeChip('Asset Name', (a['name'] ?? '—').toString()),
              if (a['model'] != null && a['model'].toString().isNotEmpty)
                _buildAssetAttributeChip('Model', a['model'].toString()),
              if (a['serial_number'] != null && a['serial_number'].toString().isNotEmpty)
                _buildAssetAttributeChip('Serial / Reg #', a['serial_number'].toString()),
              if (a['location'] != null && a['location'].toString().isNotEmpty)
                _buildAssetAttributeChip('Location', a['location'].toString()),
              if (a['assigned_to_name'] != null && a['assigned_to_name'].toString().isNotEmpty)
                _buildAssetAttributeChip('Custodian', a['assigned_to_name'].toString()),
              _buildAssetAttributeChip('Status', (a['status'] ?? 'Active').toString()),
            ],
          ),
          if (customFields.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Divider(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: customFields.map((f) {
                final String label = (f['field_name'] ?? f['field_code'] ?? 'Attribute').toString();
                final String val = (f['display_value'] ?? f['value_text'] ?? f['value_number']?.toString() ?? '—').toString();
                return _buildAssetAttributeChip(label, val);
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  static const Set<String> _redundantExpenseFieldCodes = {
    'labour_cost',
    'parts_cost',
    'total_amount_paid',
  };

  List<Map<String, dynamic>> get _visibleMaintCategoryFields {
    final raw = (_maintConfig?['fields'] as List? ?? []);
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).where((f) {
      final code = (f['field_code'] ?? '').toString().trim().toLowerCase();
      if (_redundantExpenseFieldCodes.contains(code)) {
        // Only retain legacy saved values on historical edits; new expenses use Service Items & Particulars.
        final val = _dynamicFieldValues[code]?.toString().trim() ?? '';
        return _isEdit && val.isNotEmpty;
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final maintEnabled = _maintConfig == null || _maintConfig!['is_maintenance_enabled'] != false;
    final visibleMaintFields = _visibleMaintCategoryFields;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _isEdit ? 'Edit Asset Maintenance' : 'Log Asset Maintenance',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            if (_selectedAsset != null)
              Text(
                '${_selectedAsset!['name']} • ${_selectedAsset!['asset_type_name'] ?? 'Asset'}',
                style: const TextStyle(fontSize: 11, color: Colors.white70),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).maybePop(false),
            child: const Text('CANCEL', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          ),
          if (maintEnabled)
            TextButton.icon(
              onPressed: (_isSaving || _isLoadingAssets || _isLoadingConfig) ? null : _handleSave,
              icon: const Icon(Icons.check, color: Colors.white),
              label: const Text('SAVE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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
                onPressed: _isSaving ? null : () => Navigator.of(context).maybePop(false),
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
              final saveBtn = maintEnabled
                  ? FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: (_isSaving || _isLoadingAssets || _isLoadingConfig) ? null : _handleSave,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.check, size: 18),
                      label: Text(
                        _isSaving ? 'Saving...' : (_isEdit ? 'UPDATE MAINTENANCE' : 'LOG MAINTENANCE'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  : const SizedBox.shrink();
              if (isNarrow && maintEnabled) {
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
                  if (maintEnabled) ...[
                    const SizedBox(width: 12),
                    saveBtn,
                  ],
                ],
              );
            },
          ),
        ),
      ),
      body: _isLoadingAssets
          ? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          : _assets.isEmpty
              ? const Center(child: Text('No registered assets found in this company.'))
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1080),
                    child: Form(
                      key: _coordinator.formKey,
                      autovalidateMode: _coordinator.autovalidateMode,
                      onChanged: _coordinator.onFormChanged,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.symmetric(
                          horizontal: screenWidth < 600 ? 12 : 20,
                          vertical: 16,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(bottom: 8),
                              child: AppRequiredLegend(),
                            ),
                            ValidationSummaryBanner(coordinator: _coordinator),
                            // 1. Asset Selection Dropdown
                            Builder(
                              builder: (context) {
                                final seenIds = <int>{};
                                final uniqueAssetItems = <DropdownMenuItem<int>>[];
                                for (final a in _assets) {
                                  final rawId = a['id'];
                                  final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
                                  if (id != null && seenIds.add(id)) {
                                    final name = a['name']?.toString() ?? 'Unnamed Asset';
                                    final code = a['asset_code']?.toString() ?? 'No Code';
                                    uniqueAssetItems.add(DropdownMenuItem<int>(
                                      value: id,
                                      child: Text('$name ($code)', overflow: TextOverflow.ellipsis),
                                    ));
                                  }
                                }
                                final effectiveAssetValue = seenIds.contains(_selectedAssetId) ? _selectedAssetId : null;

                                return AppStandardDropdown<int>(
                                  value: effectiveAssetValue,
                                  items: seenIds.toList(),
                                  labelText: 'Select Registered Asset',
                                  hintText: 'Choose Asset',
                                  isRequired: true,
                                  enabled: widget.preselectedAssetId == null,
                                  itemLabel: (id) {
                                    final a = _assets.firstWhere(
                                      (e) => (e['id'] is int ? e['id'] : int.tryParse(e['id']?.toString() ?? '')) == id,
                                      orElse: () => <String, dynamic>{},
                                    );
                                    final name = a['name']?.toString() ?? 'Unnamed Asset';
                                    final code = a['asset_code']?.toString() ?? 'No Code';
                                    return '$name ($code)';
                                  },
                                  onChanged: widget.preselectedAssetId != null ? null : _onAssetChanged,
                                  validator: (v) => AppValidators.requiredDropdown(v, 'Asset'),
                                );
                              },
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
                          // 1. Maintenance Details & Fields (Unified Section)
                          Container(
                            key: const ValueKey('section_1_maintenance_details_and_fields'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.teal.shade200),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withOpacity(0.02), blurRadius: 4, offset: const Offset(0, 2)),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.inventory_2_outlined, size: 18, color: Colors.teal.shade800),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Maintenance Details & Fields',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal.shade900),
                                      ),
                                    ),
                                  ],
                                ),
                                const Divider(height: 16),

                                // Subtle subgroup 1: Registered Asset Fields
                                Row(
                                  children: [
                                    Icon(Icons.badge_outlined, size: 14, color: Colors.grey.shade700),
                                    const SizedBox(width: 6),
                                    const Expanded(
                                      child: Text(
                                        'Registered Asset Information',
                                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11, color: Colors.black87),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                _buildRegisteredAssetFields(),
                                const SizedBox(height: 12),

                                // Subtle subgroup 2: Ticket Header & Legacy Fallback Fields
                                Row(
                                  children: [
                                    Icon(Icons.assignment_outlined, size: 14, color: Colors.grey.shade700),
                                    const SizedBox(width: 6),
                                    const Expanded(
                                      child: Text(
                                        'Maintenance Information',
                                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11, color: Colors.black87),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                LayoutBuilder(builder: (context, constraints) {
                                  final hasCatFields = (_maintConfig?['fields'] as List? ?? []).isNotEmpty;
                                  final isNarrow = constraints.maxWidth < 450;
                                  final codeField = TextFormField(
                                    controller: _codeController,
                                    decoration: appInputDecoration(
                                      label: 'Maintenance Code',
                                      required: true,
                                      hintText: 'e.g. MNT-20261227-1030',
                                    ),
                                    validator: (v) => AppValidators.requiredText(v, 'Maintenance Code'),
                                  );
                                  final statusField = AppStandardDropdown<String>(
                                    value: _statuses.contains(_status) ? _status : _statuses.first,
                                    items: _statuses,
                                    labelText: 'Status',
                                    hintText: 'Select Status',
                                    onChanged: (v) => setState(() => _status = v ?? 'Scheduled'),
                                  );
                                  final priorityField = AppStandardDropdown<String>(
                                    value: _priorities.contains(_priority) ? _priority : _priorities.first,
                                    items: _priorities,
                                    labelText: 'Priority',
                                    hintText: 'Select Priority',
                                    enableSearch: false,
                                    onChanged: (v) => setState(() => _priority = v ?? 'Medium'),
                                  );
                                  if (hasCatFields) {
                                    if (isNarrow) {
                                      return Column(
                                        children: [
                                          codeField,
                                          const SizedBox(height: 8),
                                          Row(children: [
                                            Expanded(child: statusField),
                                            const SizedBox(width: 8),
                                            Expanded(child: priorityField),
                                          ]),
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: [
                                        Expanded(flex: 4, child: codeField),
                                        const SizedBox(width: 8),
                                        Expanded(flex: 3, child: statusField),
                                        const SizedBox(width: 8),
                                        Expanded(flex: 3, child: priorityField),
                                      ],
                                    );
                                  }
                                  if (isNarrow) {
                                    return Column(
                                      children: [
                                        codeField,
                                        const SizedBox(height: 8),
                                        AppStandardDropdown<String>(
                                          value: _maintTypes.contains(_maintType) ? _maintType : _maintTypes.first,
                                          items: _maintTypes,
                                          labelText: 'Type',
                                          hintText: 'Select Type',
                                          onChanged: (v) => setState(() => _maintType = v ?? 'Periodic Service'),
                                        ),
                                        const SizedBox(height: 8),
                                        statusField,
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(flex: 4, child: codeField),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: AppStandardDropdown<String>(
                                          value: _maintTypes.contains(_maintType) ? _maintType : _maintTypes.first,
                                          items: _maintTypes,
                                          labelText: 'Type',
                                          hintText: 'Select Type',
                                          onChanged: (v) => setState(() => _maintType = v ?? 'Periodic Service'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(flex: 3, child: statusField),
                                    ],
                                  );
                                }),
                                if ((_maintConfig?['fields'] as List? ?? []).isEmpty) ...[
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
                                            child: Text(FormatService.formatDate(_maintDate), style: const TextStyle(fontSize: 12)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: AppStandardDropdown<String>(
                                          value: _priorities.contains(_priority) ? _priority : _priorities.first,
                                          items: _priorities,
                                          labelText: 'Priority',
                                          hintText: 'Select Priority',
                                          enableSearch: false,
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
                                ],

                                // Subtle subgroup 3: Category-configured Maintenance Fields
                                if (visibleMaintFields.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  const Divider(height: 16),
                                  Row(
                                    children: [
                                      Icon(Icons.tune, size: 14, color: Colors.orange.shade800),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Category Maintenance Fields (${visibleMaintFields.length})',
                                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11, color: Colors.orange.shade900),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ...visibleMaintFields.map(_buildDynamicMaintField),
                                ],

                                // Category Document Requirements (if any)
                                if ((_maintConfig?['document_requirements'] as List? ?? []).isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  const Divider(height: 16),
                                  Row(
                                    children: [
                                      Icon(Icons.description_outlined, size: 14, color: Colors.blue.shade800),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Maintenance Document Requirements (${(_maintConfig!['document_requirements'] as List).length})',
                                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11, color: Colors.blue.shade900),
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
                                                        '${d["file_name"]} (${((d["file_size"] ?? 0) / 1024).toStringAsFixed(1)} KB)',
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
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 2. Service Items (Independent Section)
                          Card(
                            key: const ValueKey('section_2_service_items'),
                            elevation: 0,
                            color: Colors.blueGrey.shade50.withOpacity(0.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: Colors.blueGrey.shade200),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            Icon(Icons.handyman, size: 16, color: Colors.blueGrey.shade800),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                'Service Items (${_serviceItems.length})',
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      TextButton.icon(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 6),
                                        ),
                                        icon: const Icon(Icons.add, size: 14),
                                        label: const Text('Add Item', style: TextStyle(fontSize: 11)),
                                        onPressed: _addServiceItem,
                                      ),
                                    ],
                                  ),
                                  if (_serviceItems.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Text(
                                        'No service items added yet (Spare parts, Labour, Lubricant, Machining).',
                                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                                      ),
                                    )
                                  else ...[
                                    const SizedBox(height: 8),
                                    ..._serviceItems.asMap().entries.map((entry) {
                                      final idx = entry.key;
                                      final s = entry.value;
                                      final qty = double.tryParse((s['qtyCtrl'] as TextEditingController).text.trim()) ?? 0.0;
                                      final price = double.tryParse((s['priceCtrl'] as TextEditingController).text.trim()) ?? 0.0;
                                      final lineTotal = qty * price;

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
                                                  child: AppStandardDropdown<String>(
                                                    value: _serviceItemTypes.contains(s['type']?.toString())
                                                        ? s['type']?.toString()
                                                        : _serviceItemTypes.first,
                                                    items: _serviceItemTypes,
                                                    labelText: 'Type',
                                                    hintText: 'Select Type',
                                                    onChanged: (v) => setState(() => s['type'] = v ?? 'Spare Part'),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                IconButton(
                                                  icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                                                  padding: EdgeInsets.zero,
                                                  constraints: const BoxConstraints(),
                                                  onPressed: () => _removeServiceItem(idx),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            TextFormField(
                                              controller: s['descCtrl'],
                                              decoration: appInputDecoration(
                                                label: 'Item Description',
                                                required: true,
                                                hintText: 'e.g. Rotor bearing replacement or labour',
                                              ),
                                              validator: (v) => AppValidators.requiredText(v, 'Service Item Description'),
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                Expanded(
                                                  flex: 2,
                                                  child: TextFormField(
                                                    controller: s['qtyCtrl'],
                                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                    decoration: appInputDecoration(
                                                      label: 'Qty',
                                                      required: true,
                                                      hintText: 'Enter qty',
                                                    ),
                                                    validator: (v) => AppValidators.numberField(v, 'Qty', required: true, allowZero: false),
                                                    onChanged: (_) => setState(() {}),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 2,
                                                  child: TextFormField(
                                                    controller: s['unitCtrl'],
                                                    decoration: const InputDecoration(labelText: 'Unit', isDense: true, border: OutlineInputBorder()),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 3,
                                                  child: TextFormField(
                                                    controller: s['priceCtrl'],
                                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                    decoration: appInputDecoration(
                                                      label: 'Rate (${FormatService.currencySymbol})',
                                                      required: true,
                                                      hintText: 'Unit rate',
                                                    ),
                                                    validator: (v) => AppValidators.numberField(v, 'Rate', required: true, allowZero: true),
                                                    onChanged: (_) => setState(() {}),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.end,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    'Item Total: ${FormatService.currencySymbol}${lineTotal.toStringAsFixed(2)}',
                                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 11, color: Colors.blueGrey),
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
                                        Flexible(
                                          child: Text(
                                            'Subtotal Service Items: ${FormatService.currencySymbol}${_totalServiceItemsCost.toStringAsFixed(2)}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blueGrey),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 3. Particulars & Incidentals (Independent Section)
                          Card(
                            key: const ValueKey('section_3_particulars'),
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
                                    children: [
                                      Expanded(
                                        child: Row(
                                          children: [
                                            Icon(Icons.receipt_long, size: 16, color: Colors.teal.shade800),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                'Particulars & Incidentals (${_particulars.length})',
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      TextButton.icon(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 6),
                                        ),
                                        icon: const Icon(Icons.add, size: 14),
                                        label: const Text('Add Particular', style: TextStyle(fontSize: 11)),
                                        onPressed: _addParticular,
                                      ),
                                    ],
                                  ),
                                  if (_particulars.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Text(
                                        'No particulars added yet (Transport, Consumables, Additional Repairs).',
                                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                                      ),
                                    )
                                  else ...[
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
                                                  child: AppStandardDropdown<String>(
                                                    value: _particularTypes.contains(p['type']?.toString())
                                                        ? p['type']?.toString()
                                                        : _particularTypes.first,
                                                    items: _particularTypes,
                                                    labelText: 'Type',
                                                    hintText: 'Select Type',
                                                    onChanged: (v) => setState(() => p['type'] = v ?? 'Transport'),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                IconButton(
                                                  icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                                                  padding: EdgeInsets.zero,
                                                  constraints: const BoxConstraints(),
                                                  onPressed: () => _removeParticular(idx),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            TextFormField(
                                              controller: p['descCtrl'],
                                              decoration: appInputDecoration(
                                                label: 'Particular Description',
                                                required: true,
                                                hintText: 'e.g. Freight, lathe charges, consumable',
                                              ),
                                              validator: (v) => AppValidators.requiredText(v, 'Particular Description'),
                                            ),
                                            const SizedBox(height: 6),
                                            Row(
                                              children: [
                                                Expanded(
                                                  flex: 4,
                                                  child: TextFormField(
                                                    controller: p['amountCtrl'],
                                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                    decoration: appInputDecoration(
                                                      label: 'Amount (${FormatService.currencySymbol})',
                                                      required: true,
                                                      hintText: 'Enter amount',
                                                    ),
                                                    validator: (v) => AppValidators.numberField(v, 'Amount', required: true, allowZero: true),
                                                    onChanged: (_) => setState(() {}),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  flex: 6,
                                                  child: TextFormField(
                                                    controller: p['notesCtrl'],
                                                    decoration: const InputDecoration(labelText: 'Notes / Remarks', isDense: true, border: OutlineInputBorder()),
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
                                        Flexible(
                                          child: Text(
                                            'Subtotal Particulars: ${FormatService.currencySymbol}${_totalParticularsCost.toStringAsFixed(2)}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 4. Expense, Calculation & Payment (Unified Section)
                          Container(
                            key: const ValueKey('section_4_expense_calculation_and_payment'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Colors.teal.shade50, Colors.teal.shade100.withValues(alpha: 0.5)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.teal.shade300),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(Icons.account_balance_wallet, size: 18, color: Colors.teal),
                                    const SizedBox(width: 6),
                                    const Expanded(
                                      child: Text(
                                        'Expense, Calculation & Payment',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.teal),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    // 6. Payment Status Badge in Header
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: _overpaidAmount > 0
                                            ? Colors.purple.shade600
                                            : (_outstandingAmount == 0.0 && _totalMaintenanceExpense > 0
                                                ? Colors.green.shade600
                                                : (_paidAmount > 0 ? Colors.orange.shade700 : Colors.blueGrey.shade700)),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        _overpaidAmount > 0
                                            ? 'OVERPAID'
                                            : (_outstandingAmount == 0.0 && _totalMaintenanceExpense > 0
                                                ? 'FULLY PAID'
                                                : (_paidAmount > 0 ? 'PARTIALLY PAID' : 'UNPAID')),
                                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ],
                                ),
                                const Divider(height: 16),

                                // 1, 2, 3: Service Items Total, Particulars Total, Total Maintenance Expense
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    final svcTile = Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.85),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.teal.shade200),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Service Items Subtotal', style: TextStyle(fontSize: 10, color: Colors.black54)),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${FormatService.currencySymbol}${_totalServiceItemsCost.toStringAsFixed(2)}',
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black87),
                                          ),
                                        ],
                                      ),
                                    );
                                    final partTile = Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.85),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.teal.shade200),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Particulars Subtotal', style: TextStyle(fontSize: 10, color: Colors.black54)),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${FormatService.currencySymbol}${_totalParticularsCost.toStringAsFixed(2)}',
                                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black87),
                                          ),
                                        ],
                                      ),
                                    );
                                    final totalTile = Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.teal.shade700,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Total Maintenance Expense', style: TextStyle(fontSize: 10, color: Colors.white70, fontWeight: FontWeight.w600)),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${FormatService.currencySymbol}${_totalMaintenanceExpense.toStringAsFixed(2)}',
                                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (constraints.maxWidth < 540) {
                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(child: svcTile),
                                              const SizedBox(width: 8),
                                              Expanded(child: partTile),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          totalTile,
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: [
                                        Expanded(child: svcTile),
                                        const SizedBox(width: 8),
                                        Expanded(child: partTile),
                                        const SizedBox(width: 8),
                                        Expanded(child: totalTile),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 12),

                                // 4, 5, 6: Paid Amount Input & Outstanding Amount Output
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 5,
                                      child: TextFormField(
                                        controller: _payAmountController,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                          labelText: _isEdit && _existingTotalPaid > 0 ? 'New / Add Paid Amount (${FormatService.currencySymbol})' : 'Paid Amount (${FormatService.currencySymbol}) *',
                                          prefixText: '${FormatService.currencySymbol} ',
                                          isDense: true,
                                          filled: true,
                                          fillColor: Colors.white,
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(6),
                                            borderSide: BorderSide(color: Colors.teal.shade500, width: 1.5),
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(6),
                                            borderSide: BorderSide(color: Colors.teal.shade800, width: 2.0),
                                          ),
                                          helperText: _isEdit && _existingTotalPaid > 0
                                              ? 'Prev Recorded: ${FormatService.currencySymbol}${_existingTotalPaid.toStringAsFixed(2)}'
                                              : 'Enter ${FormatService.currencySymbol}0 for unpaid record',
                                          helperStyle: const TextStyle(fontSize: 10),
                                        ),
                                        onChanged: (_) {
                                          setState(() {
                                            _autoSelectPaymentType();
                                          });
                                        },
                                        validator: (v) {
                                          if (v == null || v.trim().isEmpty) return 'Payment Amount is required (enter 0 if unpaid)';
                                          final val = double.tryParse(v.trim());
                                          if (val == null) return 'Invalid number';
                                          if (val < 0) return 'Cannot be negative';
                                          return null;
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: _outstandingAmount > 0 ? Colors.red.shade300 : Colors.teal.shade300,
                                            width: 1.2,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            const Text('Outstanding Amount', style: TextStyle(fontSize: 10, color: Colors.black54)),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Outstanding Amount: ${FormatService.currencySymbol}${_outstandingAmount.toStringAsFixed(2)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: _outstandingAmount > 0 ? Colors.red.shade700 : Colors.teal.shade700,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _overpaidAmount > 0
                                                  ? 'Overpaid: ${FormatService.currencySymbol}${_overpaidAmount.toStringAsFixed(2)} • Status: $_paymentStatus'
                                                  : (_totalPaidAmount > 0
                                                      ? 'Total Paid: ${FormatService.currencySymbol}${_totalPaidAmount.toStringAsFixed(2)} • Status: $_paymentStatus'
                                                      : 'Total Paid: ${FormatService.currencySymbol}0.00 • Status: UNPAID'),
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: _paymentStatus == 'FULLY PAID'
                                                    ? Colors.green.shade800
                                                    : (_paymentStatus == 'PARTIALLY PAID'
                                                        ? Colors.orange.shade800
                                                        : (_paymentStatus == 'OVERPAID'
                                                            ? Colors.purple.shade800
                                                            : Colors.red.shade700)),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),

                                // 7. Payment Entry Details - Quick Settlement Action Chips
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      avatar: const Icon(Icons.check_circle_outline, size: 13, color: Colors.teal),
                                      label: Text(
                                        _isEdit
                                            ? 'Pay Remaining (${FormatService.currencySymbol}${math.max(0.0, _totalMaintenanceExpense - _existingTotalPaid).toStringAsFixed(2)})'
                                            : 'Full Payment (${FormatService.currencySymbol}${_totalMaintenanceExpense.toStringAsFixed(2)})',
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          final amt = _isEdit
                                              ? math.max(0.0, _totalMaintenanceExpense - _existingTotalPaid)
                                              : _totalMaintenanceExpense;
                                          _payAmountController.text = amt.toStringAsFixed(2);
                                          _autoSelectPaymentType();
                                        });
                                      },
                                    ),
                                    ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      avatar: const Icon(Icons.clear, size: 13, color: Colors.blueGrey),
                                      label: Text('Unpaid (${FormatService.currencySymbol}0)', style: const TextStyle(fontSize: 10)),
                                      onPressed: () {
                                        setState(() {
                                          _payAmountController.text = '0.00';
                                          _payType = 'Part Payment';
                                        });
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),

                                // 8. Payment Account Dropdown
                                Builder(
                                  builder: (context) {
                                    final seenAccNames = <String>{};
                                    final uniqueAccounts = <Map<String, dynamic>>[];
                                    for (final acc in _accountsList) {
                                      final name = acc['name']?.toString() ?? '';
                                      if (name.isNotEmpty && seenAccNames.add(name)) {
                                        uniqueAccounts.add(acc);
                                      }
                                    }
                                    final selectedAccValue = seenAccNames.contains(_selectedPaymentAccount)
                                        ? _selectedPaymentAccount
                                        : (uniqueAccounts.isNotEmpty ? uniqueAccounts.first['name']?.toString() : null);

                                    return AppStandardDropdown<String>(
                                      value: selectedAccValue,
                                      items: uniqueAccounts
                                          .map((acc) => acc['name']?.toString() ?? '')
                                          .where((n) => n.isNotEmpty)
                                          .toList(),
                                      labelText: 'Paid From Account',
                                      hintText: 'Select Account',
                                      isRequired: _enteredPaymentAmount > 0,
                                      prefixIcon: Icons.account_balance,
                                      itemLabel: (name) {
                                        final acc = uniqueAccounts.firstWhere(
                                          (a) => (a['name']?.toString() ?? '') == name,
                                          orElse: () => <String, dynamic>{},
                                        );
                                        return acc.isNotEmpty ? TransactionService.formatAccountLabel(acc) : name;
                                      },
                                      onChanged: (v) => setState(() => _selectedPaymentAccount = v),
                                      validator: (v) => _enteredPaymentAmount > 0 && (v == null || v.isEmpty) ? 'Required when amount is paid' : null,
                                    );
                                  },
                                ),
                                const SizedBox(height: 8),

                                // 9. Payment Mode & Payment Type
                                Builder(
                                  builder: (context) {
                                    final uniqueModes = _paymentModes.map((m) => m.toString()).toSet().toList();
                                    if (_payMode.isNotEmpty && !uniqueModes.contains(_payMode)) {
                                      uniqueModes.add(_payMode);
                                    }
                                    final effectivePayMode = uniqueModes.contains(_payMode)
                                        ? _payMode
                                        : (uniqueModes.isNotEmpty ? uniqueModes.first : 'Bank Transfer');

                                    final payTypeOptions = const ['Advance', 'Part Payment', 'Final Settlement'];
                                    final effectivePayType = payTypeOptions.contains(_payType) ? _payType : 'Part Payment';

                                    return Row(
                                      children: [
                                        Expanded(
                                          child: AppStandardDropdown<String>(
                                            value: effectivePayMode,
                                            items: uniqueModes,
                                            labelText: 'Payment Mode',
                                            hintText: 'Select Mode',
                                            onChanged: (v) => setState(() => _payMode = v ?? 'Bank Transfer'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: AppStandardDropdown<String>(
                                            value: effectivePayType,
                                            items: payTypeOptions,
                                            labelText: 'Payment Type',
                                            hintText: 'Select Payment Type',
                                            enableSearch: false,
                                            onChanged: (v) => setState(() => _payType = v ?? 'Part Payment'),
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 8),

                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        controller: _payRefController,
                                        decoration: const InputDecoration(
                                          labelText: 'Txn Ref / Cheque No / UPI Ref',
                                          isDense: true,
                                          border: OutlineInputBorder(),
                                          prefixIcon: Icon(Icons.tag, size: 18),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final picked = await showDatePicker(
                                            context: context,
                                            initialDate: _payDate,
                                            firstDate: DateTime(2000),
                                            lastDate: DateTime(2100),
                                          );
                                          if (picked != null) {
                                            setState(() => _payDate = picked);
                                          }
                                        },
                                        child: InputDecorator(
                                          decoration: const InputDecoration(
                                            labelText: 'Payment Date',
                                            isDense: true,
                                            border: OutlineInputBorder(),
                                            prefixIcon: Icon(Icons.calendar_today, size: 18),
                                          ),
                                          child: Text(
                                            FormatService.formatDate(_payDate),
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),

                                TextFormField(
                                  controller: _payNotesController,
                                  decoration: const InputDecoration(
                                    labelText: 'Payment Notes / Remarks',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.notes, size: 18),
                                  ),
                                ),
                                const SizedBox(height: 8),

                                // Settlement Summary Banner
                                if (_enteredPaymentAmount > 0)
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: Colors.teal.shade100.withOpacity(0.5),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: Colors.teal.shade300),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(Icons.check_circle_outline, size: 16, color: Colors.teal.shade800),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _totalPaidAmount >= _totalMaintenanceExpense && _totalMaintenanceExpense > 0
                                                ? 'Payment of ${FormatService.currencySymbol}${_enteredPaymentAmount.toStringAsFixed(2)} settles the expense. Ledger voucher will be recorded under $_selectedPaymentAccount.'
                                                : 'Payment of ${FormatService.currencySymbol}${_enteredPaymentAmount.toStringAsFixed(2)} will be debited from $_selectedPaymentAccount. Remaining balance: ${FormatService.currencySymbol}${_outstandingAmount.toStringAsFixed(2)}.',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.teal.shade900,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else if (!_isEdit)
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: Colors.grey.shade300),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(Icons.info_outline, size: 16, color: Colors.blueGrey.shade700),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Expense of ${FormatService.currencySymbol}${_totalMaintenanceExpense.toStringAsFixed(2)} will be recorded as Unpaid liability (${FormatService.currencySymbol}0 cash deduction). You can record payments later.',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade800,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                // 10. Payment History (Vouchers list in Edit Mode)
                                if (_isEdit) ...[
                                  const SizedBox(height: 12),
                                  const Divider(height: 16),
                                  Row(
                                    children: [
                                      Icon(Icons.history, size: 16, color: Colors.teal.shade800),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Maintenance Payment Vouchers (${_existingPayments.length})',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade900),
                                        ),
                                      ),
                                      FilledButton.tonalIcon(
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        icon: const Icon(Icons.add_card, size: 14),
                                        label: const Text('Add Payment', style: TextStyle(fontSize: 11)),
                                        onPressed: () {
                                          showDialog(
                                            context: context,
                                            barrierDismissible: false,
                                            builder: (_) => MaintenancePaymentDialog(
                                              maintenanceId: widget.existingRecord!['id'],
                                              maintenanceCode: _codeController.text.trim(),
                                              totalCost: _totalMaintenanceExpense,
                                              totalPaid: _existingTotalPaid,
                                              totalOutstanding: _outstandingAmount,
                                              onPaymentRecorded: () {
                                                _loadInitialData();
                                              },
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  if (_existingPayments.isEmpty)
                                    const Padding(
                                      padding: EdgeInsets.symmetric(vertical: 4),
                                      child: Text(
                                        'No payment vouchers recorded for this maintenance event yet. Status: Unpaid.',
                                        style: TextStyle(color: Colors.black54, fontSize: 11),
                                      ),
                                    )
                                  else
                                    ..._existingPayments.map((pv) {
                                      final isRefund = pv['payment_type'] == 'Refund';
                                      final amt = (pv['amount'] as num?)?.toDouble() ?? 0.0;
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 6),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: isRefund ? Colors.orange.shade50 : Colors.white,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: isRefund ? Colors.orange.shade200 : Colors.grey.shade300),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(isRefund ? Icons.undo : Icons.receipt, size: 16, color: isRefund ? Colors.orange : Colors.teal),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                '${pv["voucher_number"] ?? "Voucher"} • ${pv["payment_type"]} • ${pv["payment_account"]}',
                                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                                              ),
                                            ),
                                            Text(
                                              '${isRefund ? "-" : "+"}${FormatService.currencySymbol}${amt.toStringAsFixed(2)}',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: isRefund ? Colors.orange.shade800 : Colors.green.shade700),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                ],
                              ],
                            ),
                          ),
                          if (!((_maintConfig?['fields'] as List? ?? []).any(
                            (f) => ['maintenance_remarks', 'notes'].contains((f['field_code'] ?? '').toString()),
                          ))) ...[
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _notesController,
                              maxLines: 2,
                              decoration: const InputDecoration(labelText: 'Notes / Remarks (Optional)', isDense: true, border: OutlineInputBorder()),
                            ),
                          ],
                            const SizedBox(height: 20),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
    );
  }
}
