import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/pdf_invoice_service.dart';
import '../services/purchase_invoice_service.dart';
import '../services/transaction_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/invoice_payment_dialog.dart';
import '../widgets/party_balance_summary_card.dart';
import '../widgets/payment_splits_editor.dart';
import '../widgets/read_only_field_display.dart';
import 'party_management_screen.dart';

class _PurchaseInvoiceItemDraft {
  int? productId;
  int? subTypeId;
  String? subTypeName;
  String primaryUnit;
  String secondaryUnit;
  double conversionFactor;
  bool autoConvert;
  String qtySource;
  String priceSource;
  bool isUpdating = false;

  final TextEditingController descCtrl;
  final TextEditingController hsnCtrl;
  final TextEditingController priQtyCtrl;
  final TextEditingController secQtyCtrl;
  final TextEditingController priPriceCtrl;
  final TextEditingController secPriceCtrl;
  final TextEditingController gstRateCtrl;

  _PurchaseInvoiceItemDraft({
    this.productId,
    this.subTypeId,
    this.subTypeName,
    String description = '',
    String hsn = '',
    this.primaryUnit = 'KG',
    this.secondaryUnit = '',
    this.conversionFactor = 1.0,
    this.autoConvert = false,
    this.qtySource = 'primary',
    this.priceSource = 'primary',
    String initialPriQty = '1',
    String initialSecQty = '',
    String initialPriPrice = '',
    String initialSecPrice = '',
    String initialGstRate = '',
  })  : descCtrl = TextEditingController(text: description),
        hsnCtrl = TextEditingController(text: hsn),
        priQtyCtrl = TextEditingController(text: initialPriQty),
        secQtyCtrl = TextEditingController(text: initialSecQty),
        priPriceCtrl = TextEditingController(text: initialPriPrice),
        secPriceCtrl = TextEditingController(text: initialSecPrice),
        gstRateCtrl = TextEditingController(text: initialGstRate);

  bool get hasSecondaryUnit {
    final s = secondaryUnit.trim();
    if (!CalculationService.hasSecondaryUnit(s)) return false;
    return primaryUnit.trim().toLowerCase() != s.toLowerCase();
  }

  void dispose() {
    descCtrl.dispose();
    hsnCtrl.dispose();
    priQtyCtrl.dispose();
    secQtyCtrl.dispose();
    priPriceCtrl.dispose();
    secPriceCtrl.dispose();
    gstRateCtrl.dispose();
  }
}

/// Complete Purchase Invoice creation / edit dialog modeled after Sales Invoice usability,
/// tailored strictly for Vendor Purchases, dual-unit Raw Material items, purchase GST,
/// cumulative split payments, and Vendor bank details.
class PurchaseInvoiceFormDialog extends StatefulWidget {
  final List<dynamic> purchases;
  final List<dynamic> products;
  final List<dynamic> vendors;
  final Map<String, dynamic>? initialPurchase;
  final int? editInvoiceId;
  final VoidCallback? onSaved;
  final VoidCallback? onCancel;

  const PurchaseInvoiceFormDialog({
    super.key,
    required this.purchases,
    required this.products,
    required this.vendors,
    this.initialPurchase,
    this.editInvoiceId,
    this.onSaved,
    this.onCancel,
  });

  @override
  State<PurchaseInvoiceFormDialog> createState() => _PurchaseInvoiceFormDialogState();
}

class _PurchaseInvoiceFormDialogState extends State<PurchaseInvoiceFormDialog> {
  final _coordinator = FormValidationCoordinator();
  late final PurchaseInvoiceService _svc;
  String? _idempotencyKey;

  int? _linkedPurchaseId;
  int? _selectedVendorId;
  Map<int, Map<String, dynamic>> _vendorPeriodBalances = {};
  String? _vendorPeriodName;
  bool _includeOpeningInPayment = false;
  DateTime _invoiceDate = DateTime.now();
  DateTime _purchaseDate = DateTime.now();
  int? _activeCompanyId;
  String _companyState = '';
  String _companyName = '';
  String _companyAddress = '';
  String _companyGstin = '';
  String _companyContact = '';
  String _companyPhone = '';
  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  bool _isPrintingPdf = false;
  bool _isSavingPdf = false;
  String? _errorMessage;
  String? _pdfStatusMessage;
  Map<String, dynamic>? _generatedInvoice;
  String? _originalCreatedAt;
  double _recordedPaymentTotal = 0.0;
  double _recordedDiscountTotal = 0.0;
  int _paymentHistoryCount = 0;
  double _originalSavedGrandTotal = 0.0;
  double _originalSavedPaid = 0.0;
  double _originalSavedDiscount = 0.0;
  double _linkedPurchaseOrigTotal = 0.0;
  double _linkedPurchaseOrigSettled = 0.0;
  Map<String, dynamic>? _loadedPeriodBalance;

  // A. Details
  final _invNoCtrl = TextEditingController();

  // B. Vendor Details
  final _vendorNameCtrl = TextEditingController();
  final _vendorGstinCtrl = TextEditingController();
  final _vendorStateCtrl = TextEditingController();
  final _vendorAddrCtrl = TextEditingController();
  final _vendorContactCtrl = TextEditingController();
  final _vendorPhoneCtrl = TextEditingController();

  // C. Items
  final List<_PurchaseInvoiceItemDraft> _items = [];
  List<Map<String, dynamic>> _allSubTypes = [];

  bool _isProductAutoConvert(Map<String, dynamic>? prod) =>
      CalculationService.isProductAutoConvert(prod);

  List<Map<String, dynamic>> _subTypesForProduct(int? productId) {
    final prod = _findProduct(productId);
    final typeId = _toInt(prod?['type_id'] ?? prod?['product_type']?['id']);
    if (typeId == null) return [];
    return _allSubTypes.where((st) => _toInt(st['product_type_id']) == typeId).toList();
  }

  // D. Delivery Details (Buyer Company)
  bool _sameAsBuyer = true;
  final _deliveryNameCtrl = TextEditingController();
  final _deliveryAddrCtrl = TextEditingController();
  final _deliveryStateCtrl = TextEditingController();
  final _deliveryGstinCtrl = TextEditingController();
  final _deliveryContactCtrl = TextEditingController();
  final _deliveryPhoneCtrl = TextEditingController();

  // E. Transport & Charges
  final _weightCtrl = TextEditingController();
  final _weightAdjCtrl = TextEditingController();
  final _loadingCtrl = TextEditingController();
  final _freightCtrl = TextEditingController();
  String _freightPaidBy = 'Buyer';
  final _vehicleCtrl = TextEditingController();
  final _lrCtrl = TextEditingController();
  final _transporterCtrl = TextEditingController();

  // G. Payment Details
  double? _manualGrandTotal;
  final _manualGrandTotalCtrl = TextEditingController();
  double _previousPaid = 0.0;
  double _previousDiscount = 0.0;
  double _originalLinkedGrandTotal = 0.0;
  final _paidAmountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _balanceAmountCtrl = TextEditingController(text: '0');
  DateTime _paymentDate = DateTime.now();
  List<dynamic> _paymentAccounts = [];
  List<dynamic> _paymentModes = [];
  String? _selectedPaymentAccount;
  String? _selectedPaymentMode;
  bool _useMultiSplits = false;
  final List<PaymentSplitEntry> _paymentSplitEntries = [];

  List<Map<String, dynamic>> _accountMapsForSplits() {
    return _paymentAccounts
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  List<String> _modeNamesForSplits() {
    final names = <String>[];
    for (final m in _paymentModes) {
      final n = m['name']?.toString().trim() ?? '';
      if (n.isNotEmpty && !names.contains(n)) names.add(n);
    }
    if (names.isEmpty) {
      names.addAll(['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'IMPS', 'Cheque', 'Other']);
    }
    return names;
  }

  void _togglePurchaseMultiSplits() {
    setState(() {
      if (_useMultiSplits) {
        _useMultiSplits = false;
        return;
      }
      _useMultiSplits = true;
      if (_paymentSplitEntries.isEmpty) {
        final existingAcc = _accountMapsForSplits().cast<Map<String, dynamic>?>().firstWhere(
              (a) => (a?['name'] ?? '').toString().trim().toLowerCase() ==
                  (_selectedPaymentAccount ?? '').trim().toLowerCase(),
              orElse: () => null,
            );
        final curPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
        _paymentSplitEntries.add(
          PaymentSplitEntry(
            paymentAccountId: existingAcc?['id'] is num
                ? (existingAcc!['id'] as num).toInt()
                : int.tryParse(existingAcc?['id']?.toString() ?? ''),
            paymentAccountName: existingAcc?['name']?.toString() ?? _selectedPaymentAccount,
            initialAmount: curPaid > 0 ? curPaid.toStringAsFixed(2) : '',
            paymentMode: _selectedPaymentMode ?? 'Cash',
            initialReference: _refNoCtrl.text.trim(),
          ),
        );
      }
    });
  }

  // H. Remarks & Vendor Bank Details
  final _remarksCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcNoCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  String _bankAcType = 'Savings';
  final _bankAddrCtrl = TextEditingController();
  final _upiIdCtrl = TextEditingController();
  final _chequeNoCtrl = TextEditingController();
  final _chequeDateCtrl = TextEditingController();
  final _refNoCtrl = TextEditingController();
  List<Map<String, String>> _vendorSavedBanks = [];
  List<Map<String, String>> _vendorSavedUpis = [];

  bool get _isPurchaseLinked => _linkedPurchaseId != null;
  late List<dynamic> _vendorsList;

  @override
  void initState() {
    super.initState();
    _vendorsList = List<dynamic>.from(widget.vendors);
    _svc = PurchaseInvoiceService(api: Provider.of<ApiService>(context, listen: false));
    _initData();
  }

  @override
  void didUpdateWidget(covariant PurchaseInvoiceFormDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editInvoiceId != widget.editInvoiceId) {
      setState(() {
        _loading = true;
        _loadError = null;
        _generatedInvoice = null;
        _errorMessage = null;
      });
      _initData();
    }
  }

  int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _invNoCtrl.dispose();
    _vendorNameCtrl.dispose();
    _vendorGstinCtrl.dispose();
    _vendorStateCtrl.dispose();
    _vendorAddrCtrl.dispose();
    _vendorContactCtrl.dispose();
    _vendorPhoneCtrl.dispose();
    _deliveryNameCtrl.dispose();
    _deliveryAddrCtrl.dispose();
    _deliveryStateCtrl.dispose();
    _deliveryGstinCtrl.dispose();
    _deliveryContactCtrl.dispose();
    _deliveryPhoneCtrl.dispose();
    _weightCtrl.dispose();
    _weightAdjCtrl.dispose();
    _loadingCtrl.dispose();
    _freightCtrl.dispose();
    _vehicleCtrl.dispose();
    _lrCtrl.dispose();
    _transporterCtrl.dispose();
    _paidAmountCtrl.dispose();
    _discountCtrl.dispose();
    _balanceAmountCtrl.dispose();
    _manualGrandTotalCtrl.dispose();
    _remarksCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAcNoCtrl.dispose();
    _bankIfscCtrl.dispose();
    _bankAddrCtrl.dispose();
    _upiIdCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeDateCtrl.dispose();
    _refNoCtrl.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  Future<Map<String, dynamic>> _loadActiveBuyerCompanyProfile() async {
    final api = Provider.of<ApiService>(context, listen: false);
    Map<String, dynamic> comp = {};
    try {
      comp = Map<String, dynamic>.from((await api.getCompanyProfile()) ?? {});
    } catch (_) {}
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      _activeCompanyId = cp.currentCompanyId;
      Map<String, dynamic>? matched;
      if (cp.currentCompanyId != null) {
        for (final c in cp.availableCompanies) {
          if (_toInt(c['id']) == cp.currentCompanyId) {
            matched = Map<String, dynamic>.from(c);
            break;
          }
        }
      }
      if (matched != null) {
        for (final entry in matched.entries) {
          if ((comp[entry.key] == null || comp[entry.key].toString().trim().isEmpty) &&
              entry.value != null &&
              entry.value.toString().trim().isNotEmpty) {
            comp[entry.key] = entry.value;
          }
        }
      }
      if ((comp['company_name'] ?? comp['name'] ?? '').toString().trim().isEmpty &&
          cp.companyName.trim().isNotEmpty &&
          cp.companyName != 'Account Manager') {
        comp['company_name'] = cp.companyName.trim();
      }
    } catch (_) {}

    _companyName = (comp['company_name'] ?? comp['name'] ?? '').toString().trim();
    _companyAddress = (comp['address'] ?? '').toString().trim();
    _companyState = (comp['state'] ?? '').toString().trim();
    _companyGstin = (comp['gstin'] ?? comp['gst'] ?? '').toString().trim();
    _companyContact = (comp['managing_director_name'] ?? comp['owner'] ?? '').toString().trim();
    _companyPhone = (comp['phone'] ?? '').toString().trim();
    if (_companyState.isEmpty && _companyAddress.isNotEmpty) {
      // Fallback: leave empty unless state is explicitly present
    }
    return comp;
  }

  void _applyCompanyToDelivery() {
    _deliveryNameCtrl.text = _companyName;
    _deliveryAddrCtrl.text = _companyAddress;
    _deliveryStateCtrl.text = _companyState;
    _deliveryGstinCtrl.text = _companyGstin;
    _deliveryContactCtrl.text = _companyContact;
    _deliveryPhoneCtrl.text = _companyPhone;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    try {
      final cp = Provider.of<CompanyProvider>(context);
      if (!_loading && cp.currentCompanyId != null && cp.currentCompanyId != _activeCompanyId) {
        _activeCompanyId = cp.currentCompanyId;
        _loadActiveBuyerCompanyProfile().then((_) {
          if (mounted && _sameAsBuyer) {
            setState(() => _applyCompanyToDelivery());
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _initData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final initResults = await Future.wait<dynamic>([
        _loadActiveBuyerCompanyProfile().catchError((_) {}),
        api.getAppConfigurations(category: 'Payment Account', status: 'Active').catchError((_) => <Map<String, dynamic>>[]),
        TransactionService().getAccountsWithBalances().catchError((_) => <Map<String, dynamic>>[]),
        api.getAppConfigurations(category: 'Payment Mode', status: 'Active').catchError((_) => <Map<String, dynamic>>[]),
        api.getProductSubTypes().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      _paymentAccounts = (initResults[1] as List<dynamic>?) ?? [];
      final ledgerAccs = (initResults[2] as List<dynamic>?) ?? [];
      final seen = _paymentAccounts
          .map((a) => (a['name'] ?? '').toString().trim().toLowerCase())
          .where((n) => n.isNotEmpty)
          .toSet();
      for (final acc in ledgerAccs) {
        final name = (acc['name'] ?? '').toString().trim();
        if (name.isNotEmpty && !seen.contains(name.toLowerCase())) {
          seen.add(name.toLowerCase());
          _paymentAccounts = [..._paymentAccounts, acc];
        }
      }
      _paymentModes = (initResults[3] as List<dynamic>?) ?? [];
      _allSubTypes = ((initResults[4] as List?) ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      await _refreshVendorPeriodBalances(forDate: _invoiceDate);
    } catch (_) {}

    if (widget.editInvoiceId != null) {
      try {
        final existing = await _svc.getPurchaseInvoiceById(widget.editInvoiceId!);
        if (existing == null) {
          _loadError =
              'Purchase Invoice #${widget.editInvoiceId} could not be loaded. It may have been deleted or belongs to another company.';
        } else {
          await _loadExistingInvoice(existing);
        }
      } catch (e) {
        _loadError =
            'Failed to load Purchase Invoice #${widget.editInvoiceId}: ${e.toString().replaceAll('Exception:', '').trim()}';
      }
    } else {
      _invNoCtrl.text = await _svc.generatePurchaseInvoiceNo();
      _selectedPaymentAccount = _defaultPaymentAccount();
      _selectedPaymentMode = _defaultPaymentMode();
      _sameAsBuyer = true;
      _applyCompanyToDelivery();
      if (widget.initialPurchase != null) {
        await _applyLinkedPurchase(widget.initialPurchase!);
      } else {
        _items.clear();
        _addStandaloneItem();
      }
    }

    if (mounted) {
      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
      setState(() => _loading = false);
    }
  }

  String _defaultPaymentAccount() {
    final defaultAcc = TransactionService.pickDefaultAccount(_paymentAccounts);
    final defName = defaultAcc?['name']?.toString().trim() ?? '';
    if (defName.isNotEmpty) return defName;
    final names = _paymentAccounts
        .map((a) => a['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
    return names.isNotEmpty ? names.first : 'Petty Cash';
  }

  String _defaultPaymentMode() {
    final modes = _paymentModes
        .map((m) => m['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
    if (modes.isNotEmpty) return modes.first;
    return 'Cash';
  }

  Map<String, dynamic>? _findProduct(int? id) {
    if (id == null) return null;
    for (final p in widget.products) {
      if (p != null && (p['id'] == id || p['id'].toString() == id.toString())) {
        return Map<String, dynamic>.from(p as Map);
      }
    }
    return null;
  }

  Map<String, dynamic>? _findVendor(int? id) {
    if (id == null) return null;
    for (final v in _vendorsList) {
      if (v != null && (v['id'] == id || v['id'].toString() == id.toString())) {
        return Map<String, dynamic>.from(v as Map);
      }
    }
    return null;
  }

  void _clearVendorFields() {
    _selectedVendorId = null;
    _vendorNameCtrl.clear();
    _vendorGstinCtrl.clear();
    _vendorStateCtrl.clear();
    _vendorAddrCtrl.clear();
    _vendorContactCtrl.clear();
    _vendorPhoneCtrl.clear();
    _vendorSavedBanks = [];
    _vendorSavedUpis = [];
    _bankNameCtrl.clear();
    _bankAcNoCtrl.clear();
    _bankIfscCtrl.clear();
    _bankAcType = 'Savings';
    _bankAddrCtrl.clear();
    _upiIdCtrl.clear();
  }

  void _addStandaloneItem() {
    setState(() {
      _items.add(_PurchaseInvoiceItemDraft());
    });
  }

  void _syncItemDualUnit(_PurchaseInvoiceItemDraft it, String changedField) {
    if (it.isUpdating) return;
    it.isUpdating = true;
    try {
      if (changedField == 'pri_qty') {
        it.qtySource = 'primary';
      } else if (changedField == 'sec_qty') {
        it.qtySource = 'secondary';
      } else if (changedField == 'pri_price') {
        it.priceSource = 'primary';
      } else if (changedField == 'sec_price') {
        it.priceSource = 'secondary';
      }
      if (it.hasSecondaryUnit && it.conversionFactor > 0) {
        if (changedField == 'pri_qty' && it.autoConvert) {
          final raw = it.priQtyCtrl.text.trim();
          if (raw.isEmpty) {
            it.secQtyCtrl.clear();
          } else {
            final pq = double.tryParse(raw);
            if (pq != null && pq >= 0) {
              it.secQtyCtrl.text = CalculationService.formatStockQuantity(pq / it.conversionFactor);
            }
          }
        } else if (changedField == 'sec_qty' && it.autoConvert) {
          final raw = it.secQtyCtrl.text.trim();
          if (raw.isEmpty) {
            it.priQtyCtrl.clear();
          } else {
            final sq = double.tryParse(raw);
            if (sq != null && sq >= 0) {
              it.priQtyCtrl.text = CalculationService.formatStockQuantity(sq * it.conversionFactor);
            }
          }
        } else if (changedField == 'pri_price' && it.autoConvert) {
          final raw = it.priPriceCtrl.text.trim();
          if (raw.isEmpty) {
            it.secPriceCtrl.clear();
          } else {
            final pp = double.tryParse(raw);
            if (pp != null && pp >= 0) {
              it.secPriceCtrl.text = CalculationService.formatStockQuantity(pp * it.conversionFactor);
            }
          }
        } else if (changedField == 'sec_price' && it.autoConvert) {
          final raw = it.secPriceCtrl.text.trim();
          if (raw.isEmpty) {
            it.priPriceCtrl.clear();
          } else {
            final sp = double.tryParse(raw);
            if (sp != null && sp >= 0) {
              it.priPriceCtrl.text = CalculationService.formatStockQuantity(sp / it.conversionFactor);
            }
          }
        }
      }
    } finally {
      it.isUpdating = false;
    }
  }

  void _applyVendorFromMap(Map<String, dynamic> v, {bool overwriteFields = true}) {
    if (overwriteFields) {
      _vendorNameCtrl.text = (v['name'] ?? '').toString();
      _vendorGstinCtrl.text = (v['gstin'] ?? '').toString();
      _vendorStateCtrl.text = (v['state'] ?? '').toString();
      _vendorAddrCtrl.text = (v['address'] ?? '').toString();
      _vendorContactCtrl.text = (v['contact_person'] ?? '').toString();
      _vendorPhoneCtrl.text = (v['phone'] ?? '').toString();
    }

    _vendorSavedBanks = [];
    _vendorSavedUpis = [];
    try {
      final rawBanks = v['bank_accounts'];
      if (rawBanks != null && rawBanks.toString().trim().isNotEmpty) {
        final decoded = rawBanks is String ? jsonDecode(rawBanks) : rawBanks;
        if (decoded is List) {
          _vendorSavedBanks = decoded
              .whereType<Map>()
              .map((b) => b.map((k, val) => MapEntry(k.toString(), (val ?? '').toString())))
              .toList();
        }
      }
    } catch (_) {}
    try {
      final rawUpis = v['upi_ids'];
      if (rawUpis != null && rawUpis.toString().trim().isNotEmpty) {
        final decoded = rawUpis is String ? jsonDecode(rawUpis) : rawUpis;
        if (decoded is List) {
          _vendorSavedUpis = decoded
              .whereType<Map>()
              .map((u) => u.map((k, val) => MapEntry(k.toString(), (val ?? '').toString())))
              .where((u) => (u['upi_id'] ?? '').trim().isNotEmpty)
              .toList();
        }
      }
    } catch (_) {}

    if (overwriteFields && _vendorSavedBanks.isNotEmpty) {
      _applyBankEntry(_vendorSavedBanks.first);
    } else if (overwriteFields) {
      _bankNameCtrl.clear();
      _bankAcNoCtrl.clear();
      _bankIfscCtrl.clear();
      _bankAcType = 'Savings';
      _bankAddrCtrl.clear();
    }
    if (overwriteFields && _vendorSavedUpis.isNotEmpty) {
      _upiIdCtrl.text = _vendorSavedUpis.first['upi_id'] ?? '';
    } else if (overwriteFields) {
      _upiIdCtrl.clear();
    }
  }

  void _applyVendor(int? vendorId, {bool overwriteFields = true, Map<String, dynamic>? fallbackVendor}) {
    _selectedVendorId = vendorId;
    final v = _findVendor(vendorId) ?? fallbackVendor;
    if (v == null) {
      if (overwriteFields) _clearVendorFields();
      return;
    }
    _applyVendorFromMap(v, overwriteFields: overwriteFields);
  }

  void _applyBankEntry(Map<String, String> bank) {
    _bankNameCtrl.text = bank['bank_name'] ?? '';
    _bankAcNoCtrl.text = bank['ac_no'] ?? '';
    _bankIfscCtrl.text = bank['ifsc'] ?? '';
    _bankAcType = ['Savings', 'Current'].contains(bank['ac_type']) ? bank['ac_type']! : 'Savings';
    _bankAddrCtrl.text = bank['bank_address'] ?? '';
  }

  Future<void> _refreshVendorPeriodBalances({DateTime? forDate}) async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final targetDate = forDate ?? _invoiceDate;
      final iso = '${targetDate.year.toString().padLeft(4, '0')}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
      final vpResp = await api.getEntityPeriodBalances('vendor', asOfDate: iso);
      if (vpResp != null) {
        final Map<int, Map<String, dynamic>> nextMap = {};
        String? nextPeriodName;
        if (vpResp['period'] is Map) {
          nextPeriodName = (vpResp['period'] as Map)['name']?.toString();
        }
        for (final row in (vpResp['items'] as List?) ?? []) {
          if (row is Map) {
            final vid = _toInt(row['entity_id']);
            if (vid != null) nextMap[vid] = Map<String, dynamic>.from(row);
          }
        }
        if (mounted) {
          setState(() {
            _vendorPeriodBalances = nextMap;
            _vendorPeriodName = nextPeriodName;
          });
        }
      }
    } catch (_) {}
  }

  Map<String, dynamic>? _currentVendorPeriodSummary() {
    final Map<String, dynamic>? base = (_selectedVendorId != null && _vendorPeriodBalances.containsKey(_selectedVendorId))
        ? _vendorPeriodBalances[_selectedVendorId]
        : _loadedPeriodBalance;
    if (base == null && _selectedVendorId == null) return null;
    if (base == null) return null;
    final double liveGrandTotal = (_summary['grand_total'] ?? 0.0) > 0
        ? (_summary['grand_total'] ?? 0.0)
        : _originalLinkedGrandTotal;
    final double paidNow = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final double discNow = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    return CalculationService.calculateInvoicePartyBalanceSummary(
      isPurchase: true,
      periodBalance: base,
      currentInvoiceTotal: liveGrandTotal,
      currentInvoicePaid: paidNow,
      currentInvoiceDiscount: discNow,
      isEditMode: widget.editInvoiceId != null,
      savedInvoiceTotal: _originalSavedGrandTotal,
      savedInvoicePaid: _originalSavedPaid,
      savedInvoiceDiscount: _originalSavedDiscount,
      recordedPaymentTotal: _recordedPaymentTotal,
      recordedDiscountTotal: _recordedDiscountTotal,
      hasLinkedUninvoicedOrder: widget.editInvoiceId == null && _linkedPurchaseId != null && _previousPaid <= 0.005,
      linkedOrderTotal: _linkedPurchaseOrigTotal,
      linkedOrderSettled: _linkedPurchaseOrigSettled,
      periodName: _vendorPeriodName ?? base['period_name']?.toString(),
    );
  }

  double _currentVendorOpeningRemaining() {
    final Map<String, dynamic>? pb = (_selectedVendorId != null && _vendorPeriodBalances.containsKey(_selectedVendorId))
        ? _vendorPeriodBalances[_selectedVendorId]
        : _loadedPeriodBalance;
    if (pb == null) return 0.0;
    if (pb.containsKey('opening_remaining') && pb['opening_remaining'] != null) {
      return ((pb['opening_remaining'] as num?)?.toDouble() ?? 0.0).clamp(0.0, double.infinity);
    }
    final signed = (pb['opening_signed'] as num?)?.toDouble();
    if (signed != null) return signed > 0 ? signed : 0.0;
    return ((pb['opening_balance'] ?? pb['opening_amount']) as num? ?? 0).toDouble().clamp(0.0, double.infinity);
  }

  Future<void> _applyLinkedPurchase(
    Map<String, dynamic> pur, {
    bool overwriteBankFields = true,
    bool loadPayments = true,
  }) async {
    _linkedPurchaseId = _toInt(pur['id']);
    _linkedPurchaseOrigTotal = PurchaseInvoiceService.resolveEffectivePurchaseCost(pur);
    _linkedPurchaseOrigSettled = ((pur['paid_amount'] as num?)?.toDouble() ?? 0.0) +
        ((pur['discount'] as num?)?.toDouble() ?? 0.0);
    if (pur['date'] != null) {
      _purchaseDate = DateTime.tryParse(pur['date'].toString()) ?? DateTime.now();
    }

    final int? vendorId = _toInt(pur['vendor_id']);
    Map<String, dynamic>? fallbackVendor =
        pur['vendor'] is Map ? Map<String, dynamic>.from(pur['vendor']) : null;
    if (fallbackVendor == null && (pur['supplier'] ?? '').toString().trim().isNotEmpty) {
      fallbackVendor = {'id': vendorId, 'name': pur['supplier'].toString().trim()};
    }
    _applyVendor(
      vendorId,
      overwriteFields: true,
      fallbackVendor: fallbackVendor,
    );
    if (!overwriteBankFields) {
      // Preserve loaded bank details on edit if already populated on invoice
    }

    for (final it in _items) {
      it.dispose();
    }
    _items.clear();

    final prodId = _toInt(pur['product_id']);
    final prod = _findProduct(prodId) ??
        (pur['product'] is Map ? Map<String, dynamic>.from(pur['product']) : null);
    final String pUnit = (prod?['primary_unit'] ?? 'KG').toString().trim();
    final String sUnitRaw = (prod?['secondary_unit'] ?? '').toString().trim();
    final String sUnit = (CalculationService.hasSecondaryUnit(sUnitRaw) &&
            pUnit.toLowerCase() != sUnitRaw.toLowerCase())
        ? sUnitRaw
        : '';
    final double conv = CalculationService.isValidConversionFactor((prod?['conversion_factor'] as num?)?.toDouble())
        ? (prod!['conversion_factor'] as num).toDouble()
        : 1.0;

    final double pq = (pur['quantity_primary'] as num?)?.toDouble() ?? 0.0;
    final bool isAutoConv = _isProductAutoConvert(prod);
    final double? rawSq = (pur['quantity_secondary'] as num?)?.toDouble();
    final double? sq = sUnit.isNotEmpty
        ? (rawSq ?? (isAutoConv ? CalculationService.convertPrimaryToSecondary(pq, conv) : null))
        : null;

    final String enteredUnit = (pur['unit_type'] ?? '').toString().trim();
    final double rawPpu = (pur['price_per_unit'] as num?)?.toDouble() ?? 0.0;
    final double totalCost = PurchaseInvoiceService.resolveEffectivePurchaseCost(pur);

    double priPrice = 0.0;
    double? secPrice;
    String qtySrc = 'primary';
    String priceSrc = 'primary';

    if (sUnit.isNotEmpty && enteredUnit.toLowerCase() == sUnit.toLowerCase()) {
      qtySrc = 'secondary';
      priceSrc = 'secondary';
      secPrice = rawPpu > 0 ? rawPpu : (sq != null && sq > 0 ? totalCost / sq : 0.0);
      if (isAutoConv) {
        priPrice = CalculationService.convertSecondaryPriceToPrimary(secPrice, conv);
      } else {
        priPrice = (pur['price_per_primary'] as num?)?.toDouble() ?? 0.0;
      }
    } else {
      priPrice = rawPpu > 0 ? rawPpu : (pq > 0 ? totalCost / pq : 0.0);
      if (sUnit.isNotEmpty) {
        final double? savedSecPrice = (pur['price_per_secondary'] as num?)?.toDouble();
        if (savedSecPrice != null && savedSecPrice > 0) {
          secPrice = savedSecPrice;
        } else if (isAutoConv) {
          secPrice = CalculationService.convertPrimaryPriceToSecondary(priPrice, conv);
        }
      }
    }

    final draft = _PurchaseInvoiceItemDraft(
      productId: prodId,
      subTypeId: _toInt(pur['sub_type_id']) ?? _toInt(prod?['sub_type_id']),
      subTypeName: pur['sub_type_name']?.toString() ?? prod?['sub_type']?['name']?.toString(),
      description: (prod?['name'] ?? 'Raw Material').toString(),
      hsn: (prod?['hsn_code'] ?? prod?['hsn'] ?? '').toString(),
      primaryUnit: pUnit,
      secondaryUnit: sUnit,
      conversionFactor: conv,
      autoConvert: _isProductAutoConvert(prod),
      initialPriQty: CalculationService.formatStockQuantity(pq),
      initialSecQty: sq != null ? CalculationService.formatStockQuantity(sq) : '',
      initialPriPrice: CalculationService.formatStockQuantity(priPrice),
      initialSecPrice: secPrice != null ? CalculationService.formatStockQuantity(secPrice) : '',
      initialGstRate: CalculationService.formatStockQuantity((prod?['gst_rate'] as num?)?.toDouble() ?? 0.0),
    );
    draft.qtySource = qtySrc;
    draft.priceSource = priceSrc;
    _items.add(draft);

    if (loadPayments && _linkedPurchaseId != null) {
      await _loadPreviousPayments(_linkedPurchaseId!);
    }
  }

  Future<void> _loadPreviousPayments(int purchaseId, {int? excludeInvoiceId}) async {
    final prev = await _svc.getCumulativePreviousPayments(purchaseId, excludeInvoiceId: excludeInvoiceId);
    _previousPaid = (prev['previousPaid'] as num?)?.toDouble() ?? 0.0;
    _previousDiscount = (prev['discount'] as num?)?.toDouble() ?? 0.0;
    _originalLinkedGrandTotal = (prev['originalGrandTotal'] as num?)?.toDouble() ?? 0.0;

    final lastPrev = prev['lastInvoice'] as Map<String, dynamic>?;
    if (lastPrev != null && widget.editInvoiceId == null) {
      _vehicleCtrl.text = (lastPrev['vehicle_no'] ?? '').toString();
      _lrCtrl.text = (lastPrev['lr_no'] ?? '').toString();
      _transporterCtrl.text = (lastPrev['transporter'] ?? '').toString();
      _freightPaidBy = CalculationService.normalizeFreightPaidBy(
        lastPrev['freight_paid_by']?.toString(),
        isSales: false,
      );
      if (_freightPaidBy == 'None') {
        _loadingCtrl.text = '';
        _freightCtrl.text = '';
      } else {
        final lVal = (lastPrev['loading_charges'] as num?)?.toDouble() ?? 0.0;
        final fVal = (lastPrev['freight_charges'] as num?)?.toDouble() ?? 0.0;
        _loadingCtrl.text = lVal > 0 ? lVal.toString() : '';
        _freightCtrl.text = fVal > 0 ? fVal.toString() : '';
      }
      if (_previousDiscount > 0) {
        _discountCtrl.text = _previousDiscount.toStringAsFixed(2);
      }
    }
  }

  Future<void> _loadExistingInvoice(Map<String, dynamic> inv) async {
    _invNoCtrl.text = (inv['invoice_no'] ?? '').toString();
    _linkedPurchaseId = _toInt(inv['purchase_id']);
    _originalCreatedAt = inv['created_at']?.toString();
    _recordedPaymentTotal = (inv['recorded_payment_total'] as num?)?.toDouble() ?? 0.0;
    _recordedDiscountTotal = (inv['recorded_discount_total'] as num?)?.toDouble() ?? 0.0;
    _paymentHistoryCount = (inv['payment_history_count'] as num?)?.toInt() ?? 0;

    _invoiceDate = _parseDisplayDate(inv['invoice_date']?.toString()) ?? DateTime.now();
    _purchaseDate = _parseDisplayDate(inv['purchase_date']?.toString()) ?? DateTime.now();
    _paymentDate = DateTime.tryParse(inv['payment_date']?.toString() ?? '') ?? DateTime.now();

    _weightCtrl.text = (inv['weight'] ?? 0).toString();
    _weightAdjCtrl.text = (inv['weight_adj'] ?? 0).toString();
    _freightPaidBy = CalculationService.normalizeFreightPaidBy(
      inv['freight_paid_by']?.toString(),
      isSales: false,
    );
    if (_freightPaidBy == 'None') {
      _loadingCtrl.text = '';
      _freightCtrl.text = '';
    } else {
      final lVal = (inv['loading_charges'] as num?)?.toDouble() ?? 0.0;
      final fVal = (inv['freight_charges'] as num?)?.toDouble() ?? 0.0;
      _loadingCtrl.text = lVal > 0 ? lVal.toString() : '';
      _freightCtrl.text = fVal > 0 ? fVal.toString() : '';
    }
    _vehicleCtrl.text = (inv['vehicle_no'] ?? '').toString();
    _lrCtrl.text = (inv['lr_no'] ?? '').toString();
    _transporterCtrl.text = (inv['transporter'] ?? '').toString();

    final savedGrand = (inv['grand_total'] as num?)?.toDouble();
    _previousPaid = (inv['previous_paid'] as num?)?.toDouble() ?? 0.0;
    final pVal = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final dVal = (inv['discount'] as num?)?.toDouble() ?? 0.0;
    _originalSavedGrandTotal = savedGrand ?? 0.0;
    _originalSavedPaid = pVal;
    _originalSavedDiscount = dVal;
    if (inv['period_balance'] is Map) {
      _loadedPeriodBalance = Map<String, dynamic>.from(inv['period_balance'] as Map);
      _vendorPeriodName ??= _loadedPeriodBalance!['period_name']?.toString();
    }
    _paidAmountCtrl.text = pVal > 0 ? pVal.toString() : '';
    _discountCtrl.text = dVal > 0 ? dVal.toString() : '';
    final rawAcc = (inv['payment_account'] ?? '').toString().trim();
    _selectedPaymentAccount = rawAcc.isNotEmpty ? rawAcc : _defaultPaymentAccount();
    final rawMode = (inv['payment_account_type'] ?? inv['payment_method'] ?? '').toString().trim();
    _selectedPaymentMode = rawMode.isNotEmpty ? rawMode : _defaultPaymentMode();

    _remarksCtrl.text = (inv['remarks'] ?? '').toString();
    _bankNameCtrl.text = (inv['vendor_bank_name'] ?? '').toString();
    _bankAcNoCtrl.text = (inv['vendor_account_no'] ?? '').toString();
    _bankIfscCtrl.text = (inv['vendor_ifsc'] ?? '').toString();
    _bankAcType = ['Savings', 'Current'].contains(inv['vendor_account_type'])
        ? inv['vendor_account_type'].toString()
        : 'Savings';
    _bankAddrCtrl.text = (inv['vendor_bank_address'] ?? '').toString();
    _upiIdCtrl.text = (inv['vendor_upi_id'] ?? '').toString();
    _chequeNoCtrl.text = (inv['cheque_no'] ?? '').toString();
    _chequeDateCtrl.text = (inv['cheque_date'] ?? '').toString();
    _refNoCtrl.text = (inv['reference_no'] ?? '').toString();

    // Populate Vendor from saved snapshot first, falling back to master vendor without overwriting saved bank/UPI fields
    final savedVendor = inv['vendor'] is Map ? Map<String, dynamic>.from(inv['vendor'] as Map) : null;
    final masterVendor = _findVendor(_toInt(inv['vendor_id']));
    final mergedVendor = <String, dynamic>{
      if (masterVendor != null) ...masterVendor,
      if (savedVendor != null) ...savedVendor,
    };
    _selectedVendorId = _toInt(inv['vendor_id']) ?? _toInt(mergedVendor['id']);
    if (mergedVendor.isNotEmpty) {
      _vendorNameCtrl.text = (mergedVendor['name'] ?? inv['vendor_name'] ?? '').toString();
      _vendorGstinCtrl.text = (mergedVendor['gstin'] ?? '').toString();
      _vendorStateCtrl.text = (mergedVendor['state'] ?? '').toString();
      _vendorAddrCtrl.text = (mergedVendor['address'] ?? '').toString();
      _vendorContactCtrl.text = (mergedVendor['contact_person'] ?? '').toString();
      _vendorPhoneCtrl.text = (mergedVendor['phone'] ?? '').toString();
      _applyVendor(_selectedVendorId, overwriteFields: false, fallbackVendor: mergedVendor);
    } else if ((inv['vendor_name'] ?? '').toString().trim().isNotEmpty) {
      _vendorNameCtrl.text = inv['vendor_name'].toString().trim();
    }

    final bool wasLegacySameAsVendor = (inv['same_as_vendor'] ?? 0) == 1 || inv['same_as_vendor'] == true;
    final rawDelName = (inv['delivery_name'] ?? '').toString().trim();
    final rawDelAddr = (inv['delivery_address'] ?? '').toString().trim();
    final rawDelState = (inv['delivery_state'] ?? '').toString().trim();
    final rawDelContact = (inv['delivery_contact'] ?? '').toString().trim();
    final rawDelPhone = (inv['delivery_phone'] ?? '').toString().trim();
    final vendorAddrNorm = _vendorAddrCtrl.text.trim().toLowerCase();
    final vendorNameNorm = _vendorNameCtrl.text.trim().toLowerCase();
    final bool looksCopiedFromVendor = wasLegacySameAsVendor ||
        (rawDelAddr.isNotEmpty &&
            vendorAddrNorm.isNotEmpty &&
            rawDelAddr.toLowerCase() == vendorAddrNorm &&
            rawDelName.toLowerCase() == vendorNameNorm);

    if (looksCopiedFromVendor || (rawDelName.isEmpty && rawDelAddr.isEmpty)) {
      _sameAsBuyer = true;
      _applyCompanyToDelivery();
    } else {
      _sameAsBuyer = rawDelName.toLowerCase() == _companyName.toLowerCase() &&
          rawDelAddr.toLowerCase() == _companyAddress.toLowerCase();
      _deliveryNameCtrl.text = rawDelName.isNotEmpty ? rawDelName : _companyName;
      _deliveryAddrCtrl.text = rawDelAddr;
      _deliveryStateCtrl.text = rawDelState;
      _deliveryGstinCtrl.text = _companyGstin;
      _deliveryContactCtrl.text = rawDelContact;
      _deliveryPhoneCtrl.text = rawDelPhone;
    }

    // Preserve saved invoice items on edit; only rebuild from linked purchase if invoice has no items
    final rawItems = (inv['items'] as List?) ?? [];
    if (rawItems.isNotEmpty) {
      for (final it in _items) {
        it.dispose();
      }
      _items.clear();
      for (final raw in rawItems) {
        final it = Map<String, dynamic>.from(raw as Map);
        final pid = _toInt(it['product_id']);
        final prod = _findProduct(pid);
        final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
        final convFactor = conv > 0 ? conv : 1.0;
        final pUnit = (it['primary_unit'] ?? 'KG').toString();
        final sUnit = (it['secondary_unit'] ?? '').toString();
        final hasSec = CalculationService.hasSecondaryUnit(sUnit) &&
            pUnit.trim().toLowerCase() != sUnit.trim().toLowerCase();
        final isAuto = _isProductAutoConvert(prod);
        final pqVal = (it['primary_qty'] as num?)?.toDouble() ?? 0.0;
        final sqVal = (it['secondary_qty'] as num?)?.toDouble();
        final ppVal = (it['price_per_primary'] as num?)?.toDouble() ?? 0.0;
        final spVal = (it['price_per_secondary'] as num?)?.toDouble();
        final savedAmt = (it['amount'] as num?)?.toDouble();

        String secQtyText = sqVal != null ? CalculationService.formatStockQuantity(sqVal) : '';
        if (secQtyText.isEmpty && isAuto && hasSec && pqVal > 0) {
          secQtyText = CalculationService.formatStockQuantity(
            CalculationService.convertPrimaryToSecondary(pqVal, convFactor),
          );
        }
        String secPriceText = spVal != null ? CalculationService.formatStockQuantity(spVal) : '';
        if (secPriceText.isEmpty && isAuto && hasSec && ppVal > 0) {
          secPriceText = CalculationService.formatStockQuantity(
            CalculationService.convertPrimaryPriceToSecondary(ppVal, convFactor),
          );
        }

        String resolvedQtySource = (it['qty_source'] ?? '').toString().trim();
        if (resolvedQtySource.isEmpty) {
          resolvedQtySource = (pqVal <= 0 && sqVal != null && sqVal > 0) ? 'secondary' : 'primary';
        }
        String resolvedPriceSource = (it['price_source'] ?? '').toString().trim();
        if (resolvedPriceSource.isEmpty) {
          if (ppVal <= 0 && spVal != null && spVal > 0) {
            resolvedPriceSource = 'secondary';
          } else if (hasSec &&
              savedAmt != null &&
              savedAmt > 0 &&
              sqVal != null &&
              sqVal > 0 &&
              spVal != null &&
              spVal > 0 &&
              (sqVal * spVal - savedAmt).abs() <= 0.05 &&
              (pqVal * ppVal - savedAmt).abs() > 0.05) {
            resolvedQtySource = 'secondary';
            resolvedPriceSource = 'secondary';
          } else {
            resolvedPriceSource = 'primary';
          }
        }

        _items.add(
          _PurchaseInvoiceItemDraft(
            productId: pid,
            subTypeId: _toInt(it['sub_type_id']) ?? _toInt(prod?['sub_type_id']),
            subTypeName: it['sub_type_name']?.toString() ?? prod?['sub_type']?['name']?.toString(),
            description: (it['description'] ?? '').toString(),
            hsn: (it['hsn'] ?? '').toString(),
            primaryUnit: pUnit,
            secondaryUnit: sUnit,
            conversionFactor: convFactor,
            autoConvert: isAuto,
            qtySource: resolvedQtySource,
            priceSource: resolvedPriceSource,
            initialPriQty: CalculationService.formatStockQuantity(pqVal),
            initialSecQty: secQtyText,
            initialPriPrice: CalculationService.formatStockQuantity(ppVal),
            initialSecPrice: secPriceText,
            initialGstRate: CalculationService.formatStockQuantity((it['gst_rate'] as num?)?.toDouble() ?? 0.0),
          ),
        );
      }
    } else if (_linkedPurchaseId != null) {
      Map<String, dynamic>? latestSourcePurchase;
      for (final p in widget.purchases) {
        if (p != null && _toInt(p['id']) == _linkedPurchaseId) {
          latestSourcePurchase = Map<String, dynamic>.from(p as Map);
          break;
        }
      }
      if (latestSourcePurchase != null) {
        await _applyLinkedPurchase(
          latestSourcePurchase,
          overwriteBankFields: false,
          loadPayments: false,
        );
      }
    } else {
      _items.clear();
      _addStandaloneItem();
    }

    _manualGrandTotal = null;
    _manualGrandTotalCtrl.clear();
    final double autoGrand = _summary['grand_total'] ?? 0.0;
    if (FormatService.isPurchaseTotalEditable &&
        savedGrand != null &&
        (savedGrand - autoGrand).abs() > 0.01) {
      _manualGrandTotal = savedGrand;
      _manualGrandTotalCtrl.text = savedGrand.toStringAsFixed(savedGrand == savedGrand.roundToDouble() ? 0 : 2);
    }

    if (_linkedPurchaseId != null) {
      await _loadPreviousPayments(_linkedPurchaseId!, excludeInvoiceId: widget.editInvoiceId);
      if (_previousPaid <= 0) {
        _originalLinkedGrandTotal = 0.0;
      }
    } else {
      _originalLinkedGrandTotal = 0.0;
    }
  }

  DateTime? _parseDisplayDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    if (raw.contains('/')) {
      final parts = raw.split('/');
      if (parts.length == 3) {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (d != null && m != null && y != null) return DateTime(y, m, d);
      }
    }
    return DateTime.tryParse(raw);
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  double _computeItemAmount(_PurchaseInvoiceItemDraft item) {
    return CalculationService.calculateSalesLineAmount(
      primaryQty: double.tryParse(item.priQtyCtrl.text.trim()),
      secondaryQty: double.tryParse(item.secQtyCtrl.text.trim()),
      primaryPrice: double.tryParse(item.priPriceCtrl.text.trim()),
      secondaryPrice: double.tryParse(item.secPriceCtrl.text.trim()),
      conversionFactor: item.conversionFactor,
      hasSecondaryUnit: item.hasSecondaryUnit,
      autoConvert: item.autoConvert,
      qtySource: item.qtySource,
      priceSource: item.priceSource,
    );
  }

  bool get _isInterState {
    final vs = _vendorStateCtrl.text.trim().toLowerCase();
    final cs = _companyState.trim().toLowerCase();
    return vs.isNotEmpty && cs.isNotEmpty && vs != cs;
  }

  double get _subtotal {
    double sum = 0.0;
    for (final it in _items) {
      sum += _computeItemAmount(it);
    }
    return CalculationService.roundStockQuantity(sum, decimals: 2);
  }

  Map<String, double> get _summary {
    final bool chargesEnabled = CalculationService.isFreightChargesEnabled(_freightPaidBy);
    final loading = chargesEnabled ? (double.tryParse(_loadingCtrl.text.trim()) ?? 0.0) : 0.0;
    final freight = chargesEnabled ? (double.tryParse(_freightCtrl.text.trim()) ?? 0.0) : 0.0;
    double itemCgst = 0.0;
    double itemSgst = 0.0;
    double itemIgst = 0.0;
    double maxItemGstRate = 0.0;
    final isInter = _isInterState;

    for (final it in _items) {
      final amt = _computeItemAmount(it);
      final gRate = double.tryParse(it.gstRateCtrl.text.trim()) ?? 0.0;
      if (gRate > maxItemGstRate) maxItemGstRate = gRate;
      if (gRate > 0 && amt > 0) {
        final taxRes = CalculationService.calculateGST(
          taxableAmount: amt,
          gstRatePercentage: gRate,
          isInterState: isInter,
        );
        itemCgst += taxRes['cgst']!;
        itemSgst += taxRes['sgst']!;
        itemIgst += taxRes['igst']!;
      }
    }

    return CalculationService.calculatePurchaseInvoiceSummary(
      subtotal: _subtotal,
      loadingCharges: loading,
      freightCharges: freight,
      freightPaidBy: _freightPaidBy,
      itemCgst: itemCgst,
      itemSgst: itemSgst,
      itemIgst: itemIgst,
      freightGstRate: maxItemGstRate,
      isInterState: isInter,
      manualGrandTotal: FormatService.isPurchaseTotalEditable ? _manualGrandTotal : null,
    );
  }

  void _recalculateBalanceFromInputs({double fallbackGrandTotal = 0.0, bool clearManualTotal = false}) {
    if (clearManualTotal) {
      _manualGrandTotal = null;
      if (_manualGrandTotalCtrl.text.isNotEmpty) {
        _manualGrandTotalCtrl.clear();
      }
    }
    final summaryGrand = _summary['grand_total'] ?? 0.0;
    final origGrand = summaryGrand > 0 ? summaryGrand : fallbackGrandTotal;
    final curPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final curDisc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final openRem = _currentVendorOpeningRemaining();
    if (widget.editInvoiceId == null && _includeOpeningInPayment && openRem > 0.005) {
      final invRemBefore = (origGrand - _previousPaid).clamp(0.0, double.infinity);
      final alloc = CalculationService.allocatePaymentAcrossOpeningAndInvoice(
        openingRemaining: openRem,
        invoiceRemaining: invRemBefore,
        paymentAmount: curPaid,
        discountAmount: curDisc,
        includeOpeningBalance: true,
        allocationOrder: 'opening_first',
      );
      _balanceAmountCtrl.text = (alloc['remaining_invoice'] ?? 0.0).toStringAsFixed(2);
      return;
    }
    final rem = CalculationService.calculatePurchaseInvoiceBalance(
      grandTotal: origGrand,
      previousPaid: _previousPaid,
      currentPaid: curPaid,
      discount: curDisc,
    );
    _balanceAmountCtrl.text = rem.toStringAsFixed(2);
  }

  void _recalculatePaidFromBalance() {
    final summaryGrand = _summary['grand_total'] ?? 0.0;
    final origGrand = summaryGrand > 0 ? summaryGrand : _originalLinkedGrandTotal;
    final bal = double.tryParse(_balanceAmountCtrl.text.trim()) ?? 0.0;
    final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final openRem = (widget.editInvoiceId == null && _includeOpeningInPayment)
        ? _currentVendorOpeningRemaining()
        : 0.0;
    final paid = (openRem + origGrand - _previousPaid - bal - disc).clamp(0.0, double.infinity);
    _paidAmountCtrl.text = paid.toStringAsFixed(2);
  }

  Future<void> _handleSave() async {
    if (_saving) return;
    if (!await _coordinator.validateAndFocus()) {
      setState(() => _errorMessage = null);
      return;
    }
    if (!mounted) return;
    if (_vendorNameCtrl.text.trim().isEmpty) {
      setState(() => _errorMessage = 'Please select a Vendor or enter Vendor Name.');
      return;
    }
    if (_items.isEmpty) {
      setState(() => _errorMessage = 'Please add at least one item to the Purchase Invoice.');
      return;
    }

    _idempotencyKey ??= 'pinv_${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      String invNo = _invNoCtrl.text.trim();
      if (invNo.isEmpty) {
        invNo = await _svc.generatePurchaseInvoiceNo();
        _invNoCtrl.text = invNo;
      }

      final summary = _summary;
      final isInter = _isInterState;
      final bool chargesEnabled = CalculationService.isFreightChargesEnabled(_freightPaidBy);
      final normalizedFreightBy = CalculationService.normalizeFreightPaidBy(_freightPaidBy, isSales: false);
      final weight = double.tryParse(_weightCtrl.text.trim()) ?? 0.0;
      final weightAdj = double.tryParse(_weightAdjCtrl.text.trim()) ?? 0.0;
      final loading = chargesEnabled ? (double.tryParse(_loadingCtrl.text.trim()) ?? 0.0) : 0.0;
      final freight = chargesEnabled ? (double.tryParse(_freightCtrl.text.trim()) ?? 0.0) : 0.0;
      final paidAmt = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
      final discAmt = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
      if (paidAmt < 0 || discAmt < 0) {
        setState(() {
          _saving = false;
          _errorMessage = 'Paid amount and discount cannot be negative.';
        });
        return;
      }
      if (paidAmt > 0 && !_useMultiSplits && (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty)) {
        setState(() {
          _saving = false;
          _errorMessage = 'Please select a Payment Account when Paid Amount is greater than 0.';
        });
        return;
      }
      final grandTotal = (summary['grand_total'] ?? 0.0) > 0
          ? (summary['grand_total'] ?? 0.0)
          : _originalLinkedGrandTotal;
      final double openingRem = _currentVendorOpeningRemaining();
      final bool splitOpeningPayment =
          widget.editInvoiceId == null && _includeOpeningInPayment && openingRem > 0.005 && (paidAmt > 0 || discAmt > 0);
      final bool useMultiSplitPay =
          widget.editInvoiceId == null && _useMultiSplits && paidAmt > 0;
      if (useMultiSplitPay) {
        final splitErr = PaymentSplitsHelper.validate(
          _paymentSplitEntries,
          expectedTotal: paidAmt,
          requireAtLeastOnePositive: true,
        );
        if (splitErr != null) {
          setState(() {
            _saving = false;
            _errorMessage = splitErr;
          });
          return;
        }
      }
      final bool recordPaymentViaApi = splitOpeningPayment || useMultiSplitPay;
      final double invRemainingBefore = (grandTotal - _previousPaid).clamp(0.0, double.infinity);
      if (splitOpeningPayment && (paidAmt + discAmt) > (invRemainingBefore + openingRem + 0.01)) {
        setState(() {
          _saving = false;
          _errorMessage =
              'Paid + Discount cannot exceed Combined Payable (Opening Due + Current Invoice Balance: ${FormatService.currencySymbol}${(invRemainingBefore + openingRem).toStringAsFixed(2)}).';
        });
        return;
      }
      if (widget.editInvoiceId != null && _recordedPaymentTotal > 0) {
        if (paidAmt + 0.01 < _recordedPaymentTotal) {
          setState(() {
            _saving = false;
            _errorMessage =
                'Paid Amount (${FormatService.currencySymbol}${paidAmt.toStringAsFixed(2)}) cannot be less than recorded payment history (${FormatService.currencySymbol}${_recordedPaymentTotal.toStringAsFixed(2)}).';
          });
          return;
        }
        if (discAmt + 0.01 < _recordedDiscountTotal) {
          setState(() {
            _saving = false;
            _errorMessage =
                'Discount (${FormatService.currencySymbol}${discAmt.toStringAsFixed(2)}) cannot be less than recorded payment discount (${FormatService.currencySymbol}${_recordedDiscountTotal.toStringAsFixed(2)}).';
          });
          return;
        }
        final minSettled = _previousPaid + _recordedPaymentTotal + _recordedDiscountTotal;
        if (grandTotal + 0.01 < minSettled) {
          setState(() {
            _saving = false;
            _errorMessage =
                'Grand Total (${FormatService.currencySymbol}${grandTotal.toStringAsFixed(2)}) cannot be less than settled payments (${FormatService.currencySymbol}${minSettled.toStringAsFixed(2)}).';
          });
          return;
        }
      }
      final double persistedPaidAmt = recordPaymentViaApi ? 0.0 : paidAmt;
      final double persistedDiscAmt = recordPaymentViaApi ? 0.0 : discAmt;
      final cumulativePaid = _previousPaid + persistedPaidAmt;
      final balAmt = CalculationService.calculatePurchaseInvoiceBalance(
        grandTotal: grandTotal,
        previousPaid: _previousPaid,
        currentPaid: persistedPaidAmt,
        discount: persistedDiscAmt,
      );

      String computedStatus = 'Unpaid';
      if (balAmt <= 0.01 && grandTotal > 0) {
        computedStatus = 'Paid';
      } else if (cumulativePaid > 0.01) {
        computedStatus = 'Partial';
      }

      final vendorSnapshot = {
        'id': _selectedVendorId,
        'name': _vendorNameCtrl.text.trim(),
        'gstin': _vendorGstinCtrl.text.trim(),
        'state': _vendorStateCtrl.text.trim(),
        'address': _vendorAddrCtrl.text.trim(),
        'contact_person': _vendorContactCtrl.text.trim(),
        'phone': _vendorPhoneCtrl.text.trim(),
      };

      int? accId;
      for (final a in _paymentAccounts) {
        if ((a['name'] ?? '').toString().trim().toLowerCase() ==
            (_selectedPaymentAccount ?? '').trim().toLowerCase()) {
          accId = int.tryParse(a['id']?.toString() ?? '');
          break;
        }
      }

      final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentMode);
      String formattedBankSummary = '';
      if (modeClass == 'upi') {
        formattedBankSummary = [
          if (_upiIdCtrl.text.trim().isNotEmpty) 'UPI ID: ${_upiIdCtrl.text.trim()}',
          if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
        ].join(' | ');
      } else if (modeClass == 'cheque') {
        formattedBankSummary = [
          if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank: ${_bankNameCtrl.text.trim()}',
          if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C: ${_bankAcNoCtrl.text.trim()}',
          if (_chequeNoCtrl.text.trim().isNotEmpty) 'Cheque No: ${_chequeNoCtrl.text.trim()}',
          if (_chequeDateCtrl.text.trim().isNotEmpty) 'Date: ${_chequeDateCtrl.text.trim()}',
        ].join(' | ');
      } else if (modeClass != 'cash' && (_bankNameCtrl.text.trim().isNotEmpty || _bankAcNoCtrl.text.trim().isNotEmpty)) {
        formattedBankSummary =
            'Bank: ${_bankNameCtrl.text.trim()} ($_bankAcType) | A/C: ${_bankAcNoCtrl.text.trim()} | IFSC: ${_bankIfscCtrl.text.trim()}${_refNoCtrl.text.trim().isNotEmpty ? ' | Ref: ${_refNoCtrl.text.trim()}' : ''}';
      }

      final invData = <String, dynamic>{
        'purchase_id': _linkedPurchaseId,
        'invoice_no': invNo,
        'invoice_date': _fmtDate(_invoiceDate),
        'purchase_date': _fmtDate(_purchaseDate),
        'vendor_id': _selectedVendorId,
        'vendor_snapshot': jsonEncode(vendorSnapshot),
        'same_as_vendor': 0,
        'delivery_name': _sameAsBuyer ? _companyName : _deliveryNameCtrl.text.trim(),
        'delivery_address': _sameAsBuyer ? _companyAddress : _deliveryAddrCtrl.text.trim(),
        'delivery_state': _sameAsBuyer ? _companyState : _deliveryStateCtrl.text.trim(),
        'delivery_contact': _sameAsBuyer ? _companyContact : _deliveryContactCtrl.text.trim(),
        'delivery_phone': _sameAsBuyer ? _companyPhone : _deliveryPhoneCtrl.text.trim(),
        'weight': weight,
        'weight_adj': weightAdj,
        'total_weight': weight + weightAdj,
        'loading_charges': loading,
        'freight_charges': freight,
        'freight_paid_by': normalizedFreightBy,
        'vehicle_no': _vehicleCtrl.text.trim(),
        'lr_no': _lrCtrl.text.trim(),
        'transporter': _transporterCtrl.text.trim(),
        'gst_rate': _items.fold<double>(
          0.0,
          (m, it) {
            final g = double.tryParse(it.gstRateCtrl.text.trim()) ?? 0.0;
            return g > m ? g : m;
          },
        ),
        'is_inter_state': isInter ? 1 : 0,
        'subtotal': _subtotal,
        'taxable_amount': summary['taxable_amount'],
        'cgst_amount': summary['cgst'],
        'sgst_amount': summary['sgst'],
        'igst_amount': summary['igst'],
        'round_off': summary['round_off'],
        'grand_total': summary['grand_total'],
        'previous_paid': _previousPaid,
        'paid_amount': persistedPaidAmt,
        'discount': persistedDiscAmt,
        'balance_amount': balAmt,
        'status': computedStatus,
        'payment_account': _selectedPaymentAccount,
        'payment_account_type': _selectedPaymentMode,
        'payment_account_id': accId,
        'payment_method': _selectedPaymentMode,
        'payment_date': _paymentDate.toIso8601String(),
        'remarks': _remarksCtrl.text.trim(),
        'bank_details': formattedBankSummary,
        'vendor_bank_name': (modeClass == 'cash' || modeClass == 'upi') ? '' : _bankNameCtrl.text.trim(),
        'vendor_account_no': (modeClass == 'cash' || modeClass == 'upi') ? '' : _bankAcNoCtrl.text.trim(),
        'vendor_ifsc': (modeClass == 'cash' || modeClass == 'upi') ? '' : _bankIfscCtrl.text.trim(),
        'vendor_account_type': (modeClass == 'cash' || modeClass == 'upi') ? '' : _bankAcType,
        'vendor_bank_address': (modeClass == 'cash' || modeClass == 'upi') ? '' : _bankAddrCtrl.text.trim(),
        'vendor_upi_id': modeClass == 'upi' ? _upiIdCtrl.text.trim() : '',
        'cheque_no': modeClass == 'cheque' ? _chequeNoCtrl.text.trim() : '',
        'cheque_date': modeClass == 'cheque' ? _chequeDateCtrl.text.trim() : '',
        'reference_no': modeClass == 'cash' ? '' : _refNoCtrl.text.trim(),
        'created_at': (widget.editInvoiceId != null && (_originalCreatedAt ?? '').isNotEmpty)
            ? _originalCreatedAt
            : DateTime.now().toIso8601String(),
      };

      final itemList = _items.map((it) {
        final pq = double.tryParse(it.priQtyCtrl.text.trim()) ?? 0.0;
        final sq = double.tryParse(it.secQtyCtrl.text.trim());
        final pp = double.tryParse(it.priPriceCtrl.text.trim()) ?? 0.0;
        final sp = double.tryParse(it.secPriceCtrl.text.trim());
        final gRate = double.tryParse(it.gstRateCtrl.text.trim()) ?? 0.0;
        final amt = _computeItemAmount(it);
        final taxRes = CalculationService.calculateGST(
          taxableAmount: amt,
          gstRatePercentage: gRate,
          isInterState: isInter,
        );
        return {
          'product_id': it.productId,
          'sub_type_id': it.subTypeId,
          'sub_type_name': it.subTypeName,
          'description': it.descCtrl.text.trim().isEmpty ? 'Raw Material' : it.descCtrl.text.trim(),
          'hsn': it.hsnCtrl.text.trim(),
          'primary_qty': pq,
          'secondary_qty': it.hasSecondaryUnit ? sq : null,
          'primary_unit': it.primaryUnit,
          'secondary_unit': it.hasSecondaryUnit ? it.secondaryUnit : null,
          'conversion_factor': it.conversionFactor,
          'price_per_primary': pp,
          'price_per_secondary': it.hasSecondaryUnit ? sp : null,
          'gst_rate': gRate,
          'taxable_amount': amt,
          'cgst_amount': taxRes['cgst'],
          'sgst_amount': taxRes['sgst'],
          'igst_amount': taxRes['igst'],
          'amount': amt,
        };
      }).toList();

      int savedId;
      if (widget.editInvoiceId != null) {
        savedId = widget.editInvoiceId!;
        await _svc.updatePurchaseInvoice(savedId, invoiceData: invData, items: itemList);
      } else {
        savedId = await _svc.savePurchaseInvoice(
          invoiceData: invData,
          items: itemList,
          idempotencyKey: _idempotencyKey,
        );
        if (recordPaymentViaApi && savedId > 0) {
          final api = Provider.of<ApiService>(context, listen: false);
          final payPayload = <String, dynamic>{
            'amount': paidAmt,
            'discount_amount': discAmt,
            'payment_date': _paymentDate.toIso8601String().split('T')[0],
            'reference_no': modeClass == 'cash' ? '' : _refNoCtrl.text.trim(),
            'bank_details': formattedBankSummary,
            'remarks': _remarksCtrl.text.trim(),
            'include_opening_balance': splitOpeningPayment,
            'allocation_order': 'opening_first',
          };
          if (useMultiSplitPay) {
            payPayload['payment_splits'] = PaymentSplitsHelper.toPayloadList(_paymentSplitEntries);
          } else {
            payPayload['payment_account_id'] = accId;
            payPayload['payment_account_name'] = _selectedPaymentAccount;
            payPayload['payment_mode'] = _selectedPaymentMode;
          }
          await api.recordPurchaseInvoicePayment(
            savedId,
            payPayload,
            idempotencyKey: '${_idempotencyKey ?? savedId}_openpay',
          );
        }
      }

      _idempotencyKey = null;
      widget.onSaved?.call();
      final fullInv = await _svc.getPurchaseInvoiceById(savedId);
      await _refreshVendorPeriodBalances(forDate: _invoiceDate);
      final Map<String, dynamic> resolvedInv = Map<String, dynamic>.from(
        fullInv ?? {...invData, 'id': savedId, 'items': itemList},
      );
      if (resolvedInv['period_balance'] == null) {
        final fallbackSummary = _currentVendorPeriodSummary();
        if (fallbackSummary != null) resolvedInv['period_balance'] = fallbackSummary;
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _generatedInvoice = resolvedInv;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.editInvoiceId != null
                ? 'Purchase Invoice $invNo updated successfully.'
                : 'Purchase Invoice $invNo created successfully.'),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final cleanMsg = e.toString().replaceAll('Exception:', '').trim();
      final lower = cleanMsg.toLowerCase();
      // Reset idempotency key on deterministic 4xx rejections so the user can fix inputs & resubmit cleanly;
      // keep the key across transient timeouts/socket/5xx failures so retries do not create duplicates.
      if (!lower.contains('timeout') &&
          !lower.contains('socket') &&
          !lower.contains('connection') &&
          !lower.contains('500') &&
          !lower.contains('502') &&
          !lower.contains('503') &&
          !lower.contains('504')) {
        _idempotencyKey = null;
      }
      setState(() {
        _saving = false;
        _errorMessage = 'Failed to save purchase invoice: $cleanMsg';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to save purchase invoice: $cleanMsg'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Row(
          children: [
            Container(width: 4, height: 18, color: Colors.teal.shade700),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  Widget _sumRow(String label, double val, {bool grey = false, bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: grey ? Colors.grey.shade600 : null,
                fontWeight: bold ? FontWeight.bold : null,
              ),
            ),
            Text(
              '${FormatService.currencySymbol}${val.toStringAsFixed(2)}',
              style: TextStyle(
                fontSize: 12,
                color: grey ? Colors.grey.shade600 : null,
                fontWeight: bold ? FontWeight.bold : FontWeight.w600,
              ),
            ),
          ],
        ),
      );

  Widget _buildSuccessView(Map<String, dynamic> inv) {
    final bal = (inv['balance_amount'] as num?)?.toDouble() ?? 0.0;
    final grand = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
    final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: Colors.teal.shade100,
                child: Icon(Icons.check_circle, color: Colors.teal.shade800),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Purchase Invoice Saved', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    Text('Invoice No: ${inv['invoice_no'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
          const Divider(height: 20),
          _sumRow('Grand Total', grand, bold: true),
          _sumRow('Current Paid', paid),
          _sumRow('Balance Payable', bal, bold: true),
          if (inv['period_balance'] is Map) ...[
            const SizedBox(height: 10),
            PartyBalanceSummaryCard(
              isPurchase: true,
              summary: Map<String, dynamic>.from(inv['period_balance'] as Map),
              dense: true,
            ),
          ],
          if (_pdfStatusMessage != null) ...[
            const SizedBox(height: 8),
            Text(_pdfStatusMessage!, style: TextStyle(fontSize: 12, color: Colors.teal.shade800)),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () async {
                        setState(() => _isPrintingPdf = true);
                        try {
                          final api = Provider.of<ApiService>(context, listen: false);
                          final comp = await api.getCompanyProfile() ?? {};
                          await PdfInvoiceService().printPurchaseInvoice(invoice: inv, company: comp);
                        } finally {
                          if (mounted) setState(() => _isPrintingPdf = false);
                        }
                      },
                icon: const Icon(Icons.print),
                label: const Text('Print Purchase Invoice'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white),
              ),
              ElevatedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () async {
                        setState(() => _isSavingPdf = true);
                        try {
                          final api = Provider.of<ApiService>(context, listen: false);
                          final comp = await api.getCompanyProfile() ?? {};
                          final savedPath = await PdfInvoiceService().savePurchaseInvoicePdf(invoice: inv, company: comp);
                          if (mounted) {
                            setState(() {
                              _pdfStatusMessage = kIsWeb
                                  ? 'PDF downloaded: $savedPath'
                                  : 'PDF saved: ${p.basename(savedPath)}';
                            });
                          }
                        } finally {
                          if (mounted) setState(() => _isSavingPdf = false);
                        }
                      },
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('Save PDF'),
              ),
              if (bal > 0.01 && (inv['status'] ?? '').toString().toLowerCase() != 'paid')
                ElevatedButton.icon(
                  key: const Key('pinv_success_payment_btn'),
                  onPressed: () async {
                    final paidOk = await showDialog<bool>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => InvoicePaymentDialog(
                        isPurchase: true,
                        invoice: inv,
                      ),
                    );
                    if (paidOk == true && mounted) {
                      final updated = await _svc.getPurchaseInvoiceById((inv['id'] as num).toInt());
                      await _refreshVendorPeriodBalances(forDate: _invoiceDate);
                      if (updated != null && mounted) {
                        setState(() => _generatedInvoice = updated);
                      }
                      widget.onSaved?.call();
                    }
                  },
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Payment'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade700, foregroundColor: Colors.white),
                ),
              OutlinedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Done'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (_loadError != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: Colors.red.shade700, size: 48),
            const SizedBox(height: 12),
            const Text('Unable to Open Invoice for Editing', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(_loadError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black87)),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: widget.onCancel ?? () => Navigator.pop(context, false),
                  child: const Text('Close'),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _loadError = null;
                    });
                    _initData();
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ],
        ),
      );
    }
    if (_generatedInvoice != null) {
      return _buildSuccessView(_generatedInvoice!);
    }

    final summary = _summary;
    final origGrand = (summary['grand_total'] ?? 0.0) > 0
        ? (summary['grand_total'] ?? 0.0)
        : _originalLinkedGrandTotal;
    final curPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final curDisc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final cumulativePaid = _previousPaid + curPaid;
    final bal = CalculationService.calculatePurchaseInvoiceBalance(
      grandTotal: origGrand,
      previousPaid: _previousPaid,
      currentPaid: curPaid,
      discount: curDisc,
    );
    final statusLabel = (bal <= 0.01 && origGrand > 0)
        ? 'Paid'
        : (cumulativePaid > 0.01 ? 'Partial' : 'Unpaid');
    final statusColor = statusLabel == 'Paid'
        ? Colors.green
        : (statusLabel == 'Partial' ? Colors.orange : Colors.red);

    final paymentAccountNames = _paymentAccounts
        .map((a) => a['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    if (!paymentAccountNames.contains('Petty Cash')) paymentAccountNames.insert(0, 'Petty Cash');
    if (_selectedPaymentAccount != null &&
        _selectedPaymentAccount!.isNotEmpty &&
        !paymentAccountNames.contains(_selectedPaymentAccount)) {
      paymentAccountNames.insert(0, _selectedPaymentAccount!);
    }

    final paymentModeNames = _paymentModes
        .map((m) => m['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    if (paymentModeNames.isEmpty) {
      paymentModeNames.addAll(['Cash', 'Bank Transfer', 'UPI', 'Cheque', 'NEFT/RTGS']);
    }
    if (_selectedPaymentMode != null &&
        _selectedPaymentMode!.isNotEmpty &&
        !paymentModeNames.contains(_selectedPaymentMode)) {
      paymentModeNames.insert(0, _selectedPaymentMode!);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Icon(Icons.receipt_long, color: Colors.teal.shade700, size: 26),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.editInvoiceId != null ? 'Edit Purchase Invoice' : 'Create Purchase Invoice',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: _saving ? null : (widget.onCancel ?? () => Navigator.pop(context, false)),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Form(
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
                  if (_errorMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.red.shade300),
                      ),
                      child: Text(_errorMessage!, style: TextStyle(color: Colors.red.shade900, fontSize: 12)),
                    ),
                  ],

                  // A. Purchase Invoice Details
                  _sectionTitle('A. Purchase Invoice Details'),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_no_field'),
                          controller: _invNoCtrl,
                          enabled: !_saving,
                          decoration: InputDecoration(
                            labelText: 'Purchase Invoice Number *',
                            helperText: 'Auto-generated • Editable',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.autorenew, size: 18),
                              tooltip: 'Generate Next Invoice No',
                              onPressed: _saving
                                  ? null
                                  : () async {
                                      final nextNo = await _svc.generatePurchaseInvoiceNo();
                                      if (mounted) {
                                        setState(() => _invNoCtrl.text = nextNo);
                                      }
                                    },
                            ),
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty) ? 'Invoice Number is required' : null,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _invoiceDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null && mounted) {
                              setState(() => _invoiceDate = picked);
                              await _refreshVendorPeriodBalances(forDate: picked);
                            }
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Invoice Date',
                              border: OutlineInputBorder(),
                              isDense: true,
                              suffixIcon: Icon(Icons.calendar_today, size: 16),
                            ),
                            child: Text(FormatService.formatDate(_invoiceDate)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _purchaseDate,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null && mounted) setState(() => _purchaseDate = picked);
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Purchase Date',
                        border: OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: Icon(Icons.calendar_today, size: 16),
                      ),
                      child: Text(FormatService.formatDate(_purchaseDate)),
                    ),
                  ),

                  // B. Vendor Details
                  _sectionTitle(_isPurchaseLinked ? 'B. Vendor Details (Read-Only)' : 'B. Vendor Details'),
                  Text(
                    _isPurchaseLinked
                        ? 'Populated automatically from the linked Purchase / Vendor. Edit the source Purchase or Vendor master to change.'
                        : 'Select a Vendor from your Vendor records or enter vendor details.',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: AppStandardDropdown<int?>(
                          key: const Key('pinv_vendor_dropdown'),
                          value: _vendorsList.any((v) => _toInt(v['id']) == _selectedVendorId)
                              ? _selectedVendorId
                              : null,
                          items: _vendorsList
                              .map((v) => _toInt(v['id']))
                              .toList(),
                          labelText: _isPurchaseLinked ? 'Linked Vendor (Read-Only)' : 'Select Vendor',
                          hintText: 'Select Vendor',
                          isRequired: !_isPurchaseLinked,
                          enabled: !_isPurchaseLinked,
                          itemLabel: (id) {
                            final v = _vendorsList.firstWhere(
                              (e) => _toInt(e['id']) == id,
                              orElse: () => <String, dynamic>{},
                            );
                            return v['name']?.toString() ?? 'Vendor #$id';
                          },
                          onChanged: _isPurchaseLinked
                              ? null
                              : (val) => setState(() => _applyVendor(val)),
                        ),
                      ),
                      if (!_isPurchaseLinked &&
                          (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                              Provider.of<CompanyProvider>(context, listen: false)
                                  .hasPermission('purchases.vendors', 'view') ||
                              Provider.of<CompanyProvider>(context, listen: false)
                                  .hasPermission('purchases', 'read') ||
                              Provider.of<CompanyProvider>(context, listen: false)
                                  .hasPermission('purchases', 'manage'))) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          key: const Key('pinv_add_vendor_shortcut'),
                          onPressed: () async {
                            final prevIds = _vendorsList
                                .map((v) => _toInt(v['id']))
                                .whereType<int>()
                                .toSet();
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const PartyManagementScreen(
                                  initialTabKey: 'vendors',
                                ),
                              ),
                            );
                            if (!mounted) return;
                            try {
                              final api = Provider.of<ApiService>(context, listen: false);
                              final refreshed = await api.getVendors();
                              if (!mounted) return;
                              setState(() {
                                _vendorsList = refreshed
                                    .whereType<Map>()
                                    .map((e) => Map<String, dynamic>.from(e))
                                    .toList();
                                for (final v in _vendorsList) {
                                  final id = _toInt(v['id']);
                                  if (id != null && !prevIds.contains(id)) {
                                    _applyVendor(id);
                                    break;
                                  }
                                }
                              });
                            } catch (_) {}
                          },
                          icon: const Icon(Icons.add_business_outlined, size: 18),
                          label: const Text('Add Vendor'),
                        ),
                      ],
                    ],
                  ),
                  Builder(
                    builder: (_) {
                      final summary = _currentVendorPeriodSummary();
                      if (summary == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: PartyBalanceSummaryCard(
                          key: const Key('pinv_vendor_period_balance_banner'),
                          isPurchase: true,
                          summary: summary,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_name_field'),
                          controller: _vendorNameCtrl,
                          readOnly: _isPurchaseLinked,
                          decoration: appInputDecoration(
                            label: 'Vendor Name',
                            required: true,
                            hintText: 'Enter vendor name',
                            filled: _isPurchaseLinked,
                            fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
                          ),
                          validator: (v) => AppValidators.requiredText(v, 'Vendor Name'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_gstin_field'),
                          controller: _vendorGstinCtrl,
                          readOnly: _isPurchaseLinked,
                          decoration: InputDecoration(
                            labelText: 'GSTIN',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: _isPurchaseLinked,
                            fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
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
                          key: const Key('pinv_vendor_state_field'),
                          controller: _vendorStateCtrl,
                          readOnly: _isPurchaseLinked,
                          decoration: InputDecoration(
                            labelText: 'State',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: _isPurchaseLinked,
                            fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
                          ),
                          onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_contact_field'),
                          controller: _vendorContactCtrl,
                          readOnly: _isPurchaseLinked,
                          decoration: InputDecoration(
                            labelText: 'Contact Person',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: _isPurchaseLinked,
                            fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_phone_field'),
                          controller: _vendorPhoneCtrl,
                          readOnly: _isPurchaseLinked,
                          decoration: InputDecoration(
                            labelText: 'Phone',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: _isPurchaseLinked,
                            fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('pinv_vendor_addr_field'),
                    controller: _vendorAddrCtrl,
                    readOnly: _isPurchaseLinked,
                    decoration: InputDecoration(
                      labelText: 'Address',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      filled: _isPurchaseLinked,
                      fillColor: _isPurchaseLinked ? Colors.grey.shade100 : null,
                    ),
                  ),

                  // C. Item Details
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: _sectionTitle('C. Item Details'),
                      ),
                      TextButton.icon(
                        key: const Key('pinv_add_item_btn'),
                        onPressed: _addStandaloneItem,
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add Item'),
                      ),
                    ],
                  ),
                  Text(
                    'Select materials and enter quantities, prices, and GST rates.',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 6),
                  if (_items.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: const Text(
                        'Click "Add Item" above to add materials to this Purchase Invoice.',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ..._items.asMap().entries.map((entry) {
                    final i = entry.key;
                    final it = entry.value;
                    final hasSec = it.hasSecondaryUnit;
                    final amt = _computeItemAmount(it);
                    final productItems = widget.products
                        .map(
                          (p) => DropdownMenuItem<int?>(
                            value: _toInt(p['id']),
                            child: Text(
                              CalculationService.formatProductDisplayName(p['name'] ?? '', product: p),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList();
                    if (it.productId != null && !productItems.any((d) => d.value == it.productId)) {
                      productItems.add(
                        DropdownMenuItem<int?>(
                          value: it.productId,
                          child: Text(
                            it.descCtrl.text.isNotEmpty ? it.descCtrl.text : 'Material #${it.productId}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      );
                    }
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('Item ${i + 1}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                if (_items.length > 1)
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                    onPressed: () => setState(() {
                                      _items.removeAt(i).dispose();
                                      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                    }),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: AppStandardDropdown<int?>(
                                    key: Key('pinv_item_${i}_product'),
                                    value: productItems.any((d) => d.value == it.productId) ? it.productId : null,
                                    items: productItems.map((d) => d.value).toList(),
                                    labelText: 'Material / Product',
                                    hintText: 'Select Material / Product',
                                    itemLabel: (pid) {
                                      final p = _findProduct(pid);
                                      if (p != null) {
                                        return CalculationService.formatProductDisplayName(
                                          p['name'] ?? '',
                                          product: p,
                                        );
                                      }
                                      return it.descCtrl.text.isNotEmpty
                                          ? it.descCtrl.text
                                          : 'Material #$pid';
                                    },
                                    onChanged: (pid) {
                                      final p = _findProduct(pid);
                                      setState(() {
                                        it.productId = pid;
                                        if (p != null) {
                                          it.descCtrl.text = (p['name'] ?? '').toString();
                                          it.hsnCtrl.text = (p['hsn_code'] ?? p['hsn'] ?? '').toString();
                                          it.primaryUnit = (p['primary_unit'] ?? 'KG').toString();
                                          it.secondaryUnit = (p['secondary_unit'] ?? '').toString();
                                          final c = (p['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                          it.conversionFactor = c > 0 ? c : 1.0;
                                          it.autoConvert = _isProductAutoConvert(p);
                                          it.subTypeId = _toInt(p['sub_type_id']);
                                          it.subTypeName = p['sub_type']?['name']?.toString() ?? p['sub_type_name']?.toString();
                                          final defPrice = (p['default_purchase_price'] as num?)?.toDouble() ?? 0.0;
                                          if (defPrice > 0) {
                                            it.priPriceCtrl.text = CalculationService.formatStockQuantity(defPrice);
                                            it.priceSource = 'primary';
                                            if (it.autoConvert) {
                                              _syncItemDualUnit(it, 'pri_price');
                                            } else {
                                              it.secPriceCtrl.clear();
                                            }
                                          } else if (!it.autoConvert) {
                                            it.secPriceCtrl.clear();
                                          }
                                          final gRate = (p['gst_rate'] as num?)?.toDouble() ?? 0.0;
                                          it.gstRateCtrl.text = CalculationService.formatStockQuantity(gRate);
                                          if (it.autoConvert) {
                                            _syncItemDualUnit(it, 'pri_qty');
                                          }
                                        }
                                        _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: it.hsnCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'HSN/SAC',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Builder(
                              builder: (_) {
                                final subs = _subTypesForProduct(it.productId);
                                if (subs.isEmpty) return const SizedBox.shrink();
                                final validSub = subs.any((s) => _toInt(s['id']) == it.subTypeId) ? it.subTypeId : null;
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: AppStandardDropdown<int?>(
                                    key: Key('pinv_item_${i}_subtype'),
                                    value: validSub,
                                    items: <int?>[
                                      null,
                                      ...subs.map((st) => _toInt(st['id'])).whereType<int>(),
                                    ],
                                    labelText: 'Sub-Type',
                                    hintText: 'None',
                                    itemLabel: (val) {
                                      if (val == null) return 'None';
                                      final m = subs.firstWhere(
                                        (s) => _toInt(s['id']) == val,
                                        orElse: () => <String, dynamic>{},
                                      );
                                      return (m['name'] ?? '').toString();
                                    },
                                    onChanged: (val) => setState(() {
                                      it.subTypeId = val;
                                      final m = subs.firstWhere(
                                        (s) => _toInt(s['id']) == val,
                                        orElse: () => <String, dynamic>{},
                                      );
                                      it.subTypeName = val != null ? m['name']?.toString() : null;
                                    }),
                                  ),
                                );
                              },
                            ),
                            if (hasSec) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Conversion: 1 ${it.secondaryUnit} = ${CalculationService.formatStockQuantity(it.conversionFactor)} ${it.primaryUnit}${it.autoConvert ? ' • Auto Convert ON' : ' • Manual Qty & Price (Auto Convert OFF)'}',
                                style: TextStyle(fontSize: 11, color: it.autoConvert ? Colors.teal.shade800 : Colors.deepOrange.shade700),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_pri_qty'),
                                    controller: it.priQtyCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: 'Primary Qty (${it.primaryUnit})',
                                      required: !hasSec || it.autoConvert,
                                      hintText: 'Enter qty',
                                    ),
                                    validator: (v) {
                                      final secTxt = it.secQtyCtrl.text.trim();
                                      if (!it.autoConvert &&
                                          hasSec &&
                                          (double.tryParse(secTxt) ?? 0.0) > 0) {
                                        return AppValidators.numberField(
                                          v,
                                          'Primary Qty',
                                          required: false,
                                          allowZero: true,
                                        );
                                      }
                                      return AppValidators.numberField(
                                        v,
                                        'Primary Qty',
                                        required: true,
                                        allowZero: false,
                                      );
                                    },
                                    onChanged: (_) => setState(() {
                                      _syncItemDualUnit(it, 'pri_qty');
                                      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_sec_qty'),
                                    controller: it.secQtyCtrl,
                                    readOnly: !hasSec,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: hasSec ? 'Secondary Qty (${it.secondaryUnit})' : 'Secondary Qty',
                                      hintText: hasSec ? 'Enter qty' : 'N/A',
                                      filled: !hasSec,
                                      fillColor: !hasSec ? Colors.grey.shade100 : null,
                                    ),
                                    onChanged: !hasSec
                                        ? null
                                        : (_) => setState(() {
                                              _syncItemDualUnit(it, 'sec_qty');
                                              _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                            }),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_pri_price'),
                                    controller: it.priPriceCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: 'Unit Price / ${it.primaryUnit} (${FormatService.currencySymbol})',
                                      hintText: 'Enter unit price',
                                    ),
                                    validator: (v) => AppValidators.numberField(
                                      v,
                                      'Unit Price',
                                      required: false,
                                      allowZero: true,
                                    ),
                                    onChanged: (_) => setState(() {
                                      _syncItemDualUnit(it, 'pri_price');
                                      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_sec_price'),
                                    controller: it.secPriceCtrl,
                                    readOnly: !hasSec,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: hasSec ? 'Unit Price / ${it.secondaryUnit} (${FormatService.currencySymbol})' : 'Unit Price / Sec',
                                      hintText: hasSec ? 'Enter unit price' : 'N/A',
                                      filled: !hasSec,
                                      fillColor: !hasSec ? Colors.grey.shade100 : null,
                                    ),
                                    onChanged: !hasSec
                                        ? null
                                        : (_) => setState(() {
                                              _syncItemDualUnit(it, 'sec_price');
                                              _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                                            }),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 75,
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_gst'),
                                    controller: it.gstRateCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: 'GST %',
                                      hintText: 'e.g. 5',
                                    ),
                                    validator: (v) => AppValidators.numberField(
                                      v,
                                      'GST %',
                                      required: false,
                                      allowZero: true,
                                      max: 100,
                                    ),
                                    onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true)),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade100,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: Colors.grey.shade300),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_outline, size: 13, color: Colors.blueGrey),
                                      SizedBox(width: 4),
                                      Text('Item Amount (Auto-Calculated)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.blueGrey)),
                                    ],
                                  ),
                                  Text('${FormatService.currencySymbol}${amt.toStringAsFixed(2)}', key: Key('pinv_item_${i}_amount'), style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),

                  // D. Delivery Details (Buyer Company)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: _sectionTitle('D. Delivery Details (Buyer)')),
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              key: const Key('pinv_same_as_buyer_checkbox'),
                              value: _sameAsBuyer,
                              onChanged: (v) => setState(() {
                                _sameAsBuyer = v ?? true;
                                if (_sameAsBuyer) {
                                  _applyCompanyToDelivery();
                                }
                              }),
                            ),
                            const Flexible(
                              child: Text(
                                'Same as Buyer Profile',
                                style: TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  TextFormField(
                    key: const Key('pinv_delivery_name_field'),
                    controller: _deliveryNameCtrl,
                    readOnly: _sameAsBuyer,
                    decoration: const InputDecoration(labelText: 'Buyer / Delivery Name', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('pinv_delivery_addr_field'),
                    controller: _deliveryAddrCtrl,
                    readOnly: _sameAsBuyer,
                    decoration: const InputDecoration(labelText: 'Delivery Address (Buyer)', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_delivery_state_field'),
                          controller: _deliveryStateCtrl,
                          readOnly: _sameAsBuyer,
                          decoration: const InputDecoration(labelText: 'Buyer State', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ReadOnlyFieldDisplay(
                          key: const Key('pinv_delivery_gstin_field'),
                          label: 'Buyer GSTIN',
                          value: _deliveryGstinCtrl.text,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_delivery_contact_field'),
                          controller: _deliveryContactCtrl,
                          readOnly: _sameAsBuyer,
                          decoration: const InputDecoration(labelText: 'Delivery Contact Person', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_delivery_phone_field'),
                          controller: _deliveryPhoneCtrl,
                          readOnly: _sameAsBuyer,
                          decoration: const InputDecoration(labelText: 'Delivery Phone', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                    ],
                  ),

                  // E. Freight Paid By & Transport Details
                  _sectionTitle('E. Freight Paid By & Transport'),
                  const Text('Freight Paid By:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  Row(
                    children: [
                      Expanded(
                        child: RadioListTile<String>(
                          key: const Key('pinv_freight_buyer'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: const Text('Buyer', style: TextStyle(fontSize: 12)),
                          value: 'Buyer',
                          groupValue: _freightPaidBy,
                          onChanged: (v) => setState(() {
                            _freightPaidBy = v!;
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                          }),
                        ),
                      ),
                      Expanded(
                        child: RadioListTile<String>(
                          key: const Key('pinv_freight_seller'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: const Text('Seller', style: TextStyle(fontSize: 12)),
                          value: 'Seller',
                          groupValue: _freightPaidBy,
                          onChanged: (v) => setState(() {
                            _freightPaidBy = v!;
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                          }),
                        ),
                      ),
                      Expanded(
                        child: RadioListTile<String>(
                          key: const Key('pinv_freight_none'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: const Text('None', style: TextStyle(fontSize: 12)),
                          value: 'None',
                          groupValue: _freightPaidBy,
                          onChanged: (v) => setState(() {
                            _freightPaidBy = v!;
                            if (_freightPaidBy == 'None') {
                              _loadingCtrl.text = '';
                              _freightCtrl.text = '';
                            }
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true);
                          }),
                        ),
                      ),
                    ],
                  ),
                  if (_freightPaidBy != 'None') ...[
                    const SizedBox(height: 6),
                    const Text('Transport & Additional Charges', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            key: const Key('pinv_loading_field'),
                            controller: _loadingCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: 'Loading Charges (${FormatService.currencySymbol})', hintText: '0', border: const OutlineInputBorder(), isDense: true),
                            onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            key: const Key('pinv_freight_field'),
                            controller: _freightCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: 'Freight Charges (${FormatService.currencySymbol})', hintText: '0', border: const OutlineInputBorder(), isDense: true),
                            onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal, clearManualTotal: true)),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _weightCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Weight (kg)', hintText: '0', border: OutlineInputBorder(), isDense: true),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _weightAdjCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                          decoration: const InputDecoration(labelText: 'Adjustment (±kg)', border: OutlineInputBorder(), isDense: true),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InputDecorator(
                          decoration: const InputDecoration(labelText: 'Total Weight', border: OutlineInputBorder(), isDense: true),
                          child: Text(
                            '${((double.tryParse(_weightCtrl.text) ?? 0) + (double.tryParse(_weightAdjCtrl.text) ?? 0)).toStringAsFixed(2)} kg',
                            style: const TextStyle(fontWeight: FontWeight.bold),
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
                          controller: _vehicleCtrl,
                          decoration: const InputDecoration(labelText: 'Vehicle Number', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _lrCtrl,
                          decoration: const InputDecoration(labelText: 'LR / RR Number', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _transporterCtrl,
                          decoration: const InputDecoration(labelText: 'Transporter', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                    ],
                  ),

                  // F. Purchase Calculation & Summary
                  _sectionTitle('F. Purchase Calculation & Summary'),
                  Card(
                    color: Colors.teal.shade50,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          _sumRow('Subtotal (Auto)', _subtotal),
                          if (_freightPaidBy != 'None') ...[
                            _sumRow(
                              _freightPaidBy == 'Seller' ? 'Less: Loading (Seller)' : 'Loading Charges (Buyer)',
                              _freightPaidBy == 'Seller'
                                  ? -(double.tryParse(_loadingCtrl.text) ?? 0)
                                  : (double.tryParse(_loadingCtrl.text) ?? 0),
                            ),
                            _sumRow(
                              _freightPaidBy == 'Seller' ? 'Less: Freight (Seller)' : 'Freight Charges (Buyer)',
                              _freightPaidBy == 'Seller'
                                  ? -(double.tryParse(_freightCtrl.text) ?? 0)
                                  : (double.tryParse(_freightCtrl.text) ?? 0),
                            ),
                          ],
                          _sumRow('Taxable Amount (Auto)', summary['taxable_amount'] ?? 0, bold: true),
                          if ((summary['igst'] ?? 0) > 0)
                            _sumRow('Tax / IGST (Auto)', summary['igst'] ?? 0)
                          else ...[
                            _sumRow('Tax / CGST (Auto)', summary['cgst'] ?? 0),
                            _sumRow('Tax / SGST (Auto)', summary['sgst'] ?? 0),
                          ],
                          if ((summary['round_off'] ?? 0).abs() > 0.001)
                            _sumRow('Round-Off', summary['round_off'] ?? 0),
                          const Divider(),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Grand Total (Auto)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              Text(
                                '${FormatService.currencySymbol}${(summary['grand_total'] ?? 0).toStringAsFixed(2)}',
                                key: const Key('pinv_grand_total_text'),
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                              ),
                            ],
                          ),
                          if (FormatService.isPurchaseTotalEditable) ...[
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('pinv_grand_total_editable'),
                              controller: _manualGrandTotalCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'Override Grand Total (Editable)',
                                prefixText: '${FormatService.currencySymbol} ',
                                border: const OutlineInputBorder(),
                                isDense: true,
                                helperText: 'Leave blank for auto (${FormatService.currencySymbol}${CalculationService.applyRoundOff((summary['raw_total'] ?? summary['grand_total'] ?? 0).toDouble(), FormatService.purchaseTotalRoundOffRule).toStringAsFixed(2)} • raw: ${FormatService.currencySymbol}${(summary['raw_total'] ?? summary['grand_total'] ?? 0).toStringAsFixed(2)})',
                              ),
                              onChanged: (v) {
                                setState(() {
                                  final t = v.trim();
                                  _manualGrandTotal = t.isEmpty ? null : double.tryParse(t);
                                  _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                                });
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  // G. Payment Details
                  _sectionTitle('G. Payment Details'),
                  if (_paymentHistoryCount > 0 || _recordedPaymentTotal > 0 || _recordedDiscountTotal > 0)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Text(
                        'Recorded Payment History ($_paymentHistoryCount payment(s)): Paid ${FormatService.currencySymbol}${_recordedPaymentTotal.toStringAsFixed(2)}'
                        '${_recordedDiscountTotal > 0 ? ' • Discount ${FormatService.currencySymbol}${_recordedDiscountTotal.toStringAsFixed(2)}' : ''}. '
                        'Editing this invoice preserves recorded payments.',
                        key: const Key('pinv_payment_history_lock_banner'),
                        style: TextStyle(fontSize: 11, color: Colors.amber.shade900, fontWeight: FontWeight.w600),
                      ),
                    ),
                  if (_previousPaid > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Previous Paid Amount (All prior payments): ${FormatService.currencySymbol}${_previousPaid.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey.shade700)),
                          if (_originalLinkedGrandTotal > 0)
                            Text('Orig. Total: ${FormatService.currencySymbol}${_originalLinkedGrandTotal.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.teal.shade800)),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_paid_field'),
                          controller: _paidAmountCtrl,
                          readOnly: _recordedPaymentTotal > 0,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: _recordedPaymentTotal > 0 ? 'Current Paid Amount (Locked by History)' : 'Current Paid Amount (${FormatService.currencySymbol})',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: _recordedPaymentTotal > 0,
                            fillColor: _recordedPaymentTotal > 0 ? Colors.grey.shade100 : null,
                          ),
                          onChanged: (_) {
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                            setState(() {});
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_discount_field'),
                          controller: _discountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: 'Discount (${FormatService.currencySymbol})', hintText: '0', border: const OutlineInputBorder(), isDense: true),
                          onChanged: (_) {
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                            setState(() {});
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_balance_field'),
                          controller: _balanceAmountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: 'Balance Amount (${FormatService.currencySymbol})', border: const OutlineInputBorder(), isDense: true),
                          onChanged: (_) {
                            _recalculatePaidFromBalance();
                            setState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Builder(builder: (_) {
                    final double openRem = _currentVendorOpeningRemaining();
                    final double curGrand = (_summary['grand_total'] ?? 0.0) > 0
                        ? (_summary['grand_total'] ?? 0.0)
                        : _originalLinkedGrandTotal;
                    final double invRemBefore = (curGrand - _previousPaid).clamp(0.0, double.infinity);
                    final double payNow = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
                    final double discNow = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
                    final bool splitActive = widget.editInvoiceId == null && _includeOpeningInPayment && openRem > 0.005;
                    final alloc = CalculationService.allocatePaymentAcrossOpeningAndInvoice(
                      openingRemaining: openRem,
                      invoiceRemaining: invRemBefore,
                      paymentAmount: payNow,
                      discountAmount: discNow,
                      includeOpeningBalance: splitActive,
                      allocationOrder: 'opening_first',
                    );
                    if (openRem <= 0.005) return const SizedBox.shrink();
                    return Container(
                      key: const Key('pinv_combined_opening_payment_box'),
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Combined Vendor Payable Summary', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              if (widget.editInvoiceId == null)
                                TextButton(
                                  onPressed: () {
                                    setState(() {
                                      _includeOpeningInPayment = true;
                                      _paidAmountCtrl.text = (openRem + invRemBefore).toStringAsFixed(2);
                                      _discountCtrl.text = '0';
                                      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                                    });
                                  },
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text('Pay Combined (${FormatService.currencySymbol}${(openRem + invRemBefore).toStringAsFixed(2)})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Opening Balance Due: ${FormatService.currencySymbol}${openRem.toStringAsFixed(2)}  •  Invoice Total: ${FormatService.currencySymbol}${curGrand.toStringAsFixed(2)}  •  Total Payable: ${FormatService.currencySymbol}${(openRem + invRemBefore).toStringAsFixed(2)}',
                            style: TextStyle(fontSize: 11.5, color: Colors.teal.shade900, fontWeight: FontWeight.w600),
                          ),
                          if (widget.editInvoiceId == null)
                            Material(
                              type: MaterialType.transparency,
                              child: CheckboxListTile(
                                key: const Key('pinv_include_opening_chk'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity: ListTileControlAffinity.leading,
                                value: _includeOpeningInPayment,
                                onChanged: (v) {
                                  setState(() {
                                    _includeOpeningInPayment = v ?? false;
                                    _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                                  });
                                },
                                title: const Text(
                                  'Include Previous Opening Balance in Payment (Settle Opening First)',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          if (splitActive && (payNow > 0 || discNow > 0))
                            Text(
                              'Allocation Preview → Opening: ${FormatService.currencySymbol}${((alloc['opening_paid'] ?? 0) + (alloc['opening_discount'] ?? 0)).toStringAsFixed(2)} | Invoice: ${FormatService.currencySymbol}${((alloc['invoice_paid'] ?? 0) + (alloc['invoice_discount'] ?? 0)).toStringAsFixed(2)} | Remaining Total Payable: ${FormatService.currencySymbol}${(alloc['remaining_total'] ?? 0).toStringAsFixed(2)}',
                              key: const Key('pinv_opening_allocation_preview'),
                              style: TextStyle(fontSize: 11.5, color: Colors.indigo.shade900, fontWeight: FontWeight.bold),
                            ),
                        ],
                      ),
                    );
                  }),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Cumulative Paid: ${FormatService.currencySymbol}${cumulativePaid.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text('Status: $statusLabel', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: statusColor)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (widget.editInvoiceId == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('pinv_enable_splits_btn'),
                            onPressed: _togglePurchaseMultiSplits,
                            icon: Icon(
                              _useMultiSplits ? Icons.looks_one_outlined : Icons.call_split,
                              size: 16,
                            ),
                            label: Text(
                              _useMultiSplits ? 'Use Single Account' : 'Split Across Multiple Accounts',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_useMultiSplits && widget.editInvoiceId == null) ...[
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _paymentDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && mounted) setState(() => _paymentDate = picked);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Payment Date',
                          border: OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: Icon(Icons.calendar_today, size: 16),
                        ),
                        child: Text(FormatService.formatDate(_paymentDate)),
                      ),
                    ),
                    const SizedBox(height: 8),
                    PaymentSplitsEditor(
                      keyPrefix: 'pinv_splits',
                      entries: _paymentSplitEntries,
                      accounts: _accountMapsForSplits(),
                      paymentModes: _modeNamesForSplits(),
                      expectedTotal: double.tryParse(_paidAmountCtrl.text.trim()),
                      showPaymentMode: true,
                      showReference: true,
                      title: 'Split Payment Across Accounts',
                      onAddRow: () {
                        setState(() {
                          _paymentSplitEntries.add(
                            PaymentSplitEntry(paymentMode: _modeNamesForSplits().first),
                          );
                        });
                      },
                      onRemoveRow: (idx) {
                        if (_paymentSplitEntries.length <= 1) return;
                        _paymentSplitEntries.removeAt(idx).dispose();
                        final splitTotal = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                        _paidAmountCtrl.text = splitTotal > 0 ? splitTotal.toStringAsFixed(2) : '';
                        _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                        setState(() {});
                      },
                      onChanged: () {
                        final splitTotal = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                        _paidAmountCtrl.text = splitTotal > 0 ? splitTotal.toStringAsFixed(2) : '';
                        _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                        setState(() {});
                      },
                    ),
                  ] else
                    Row(
                    children: [
                      Expanded(
                        child: ContextualLookupDropdown(
                          value: paymentAccountNames.contains(_selectedPaymentAccount) ? _selectedPaymentAccount : null,
                          items: paymentAccountNames,
                          lookupCategory: 'Payment Account',
                          labelText: 'Payment Account',
                          isRequired: (double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0) > 0 && !_useMultiSplits,
                          isDense: true,
                          validator: (v) {
                            final paid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
                            if (paid > 0 && !_useMultiSplits && (v == null || v.trim().isEmpty)) {
                              return 'Select Payment Account';
                            }
                            return null;
                          },
                          onRefreshRequested: () async {
                            final refreshed = await Provider.of<ApiService>(context, listen: false)
                                .getAppConfigurations(category: 'Payment Account', status: 'Active');
                            if (mounted) setState(() => _paymentAccounts = refreshed);
                          },
                          onChanged: (v) => setState(() => _selectedPaymentAccount = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ContextualLookupDropdown(
                          value: paymentModeNames.contains(_selectedPaymentMode) ? _selectedPaymentMode : null,
                          items: paymentModeNames,
                          lookupCategory: 'Payment Mode',
                          labelText: 'Payment Mode',
                          isDense: true,
                          onRefreshRequested: () async {
                            final refreshed = await Provider.of<ApiService>(context, listen: false)
                                .getAppConfigurations(category: 'Payment Mode', status: 'Active');
                            if (mounted) setState(() => _paymentModes = refreshed);
                          },
                          onChanged: (v) => setState(() => _selectedPaymentMode = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _paymentDate,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null && mounted) setState(() => _paymentDate = picked);
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Payment Date',
                              border: OutlineInputBorder(),
                              isDense: true,
                              suffixIcon: Icon(Icons.calendar_today, size: 16),
                            ),
                            child: Text(FormatService.formatDate(_paymentDate)),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // H. Remarks & Payment Mode Bank / UPI / Cheque Details
                  _sectionTitle('H. Remarks & Vendor Payment Details'),
                  TextFormField(
                    key: const Key('pinv_remarks_field'),
                    controller: _remarksCtrl,
                    decoration: const InputDecoration(labelText: 'Remarks / Terms and Conditions', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentMode);
                      if (modeClass == 'cash') {
                        return Container(
                          key: const Key('pinv_cash_bank_hidden_note'),
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Theme.of(context).dividerColor),
                          ),
                          child: Text(
                            'Cash Payment Mode selected — vendor bank/UPI/cheque details are not required.',
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        );
                      }
                      if (modeClass == 'upi') {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_vendorSavedUpis.isNotEmpty) ...[
                              AppStandardDropdown<int>(
                                key: const Key('pinv_vendor_upi_select'),
                                value: null,
                                items: List.generate(_vendorSavedUpis.length, (idx) => idx),
                                labelText: 'Select Vendor UPI ID',
                                hintText: 'Choose Vendor UPI ID',
                                itemLabel: (idx) {
                                  final u = _vendorSavedUpis[idx];
                                  return '${u['label'] ?? 'UPI'} • ${u['upi_id'] ?? ''}';
                                },
                                onChanged: (idx) {
                                  if (idx != null) setState(() => _upiIdCtrl.text = _vendorSavedUpis[idx]['upi_id'] ?? '');
                                },
                              ),
                              const SizedBox(height: 8),
                            ],
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('pinv_upi_id_field'),
                                    controller: _upiIdCtrl,
                                    decoration: const InputDecoration(labelText: 'Vendor UPI ID', border: OutlineInputBorder(), isDense: true),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('pinv_ref_no_field'),
                                    controller: _refNoCtrl,
                                    decoration: const InputDecoration(labelText: 'UPI / Transaction Reference', border: OutlineInputBorder(), isDense: true),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_vendorSavedBanks.isNotEmpty) ...[
                            AppStandardDropdown<int>(
                              value: null,
                              items: List.generate(_vendorSavedBanks.length, (idx) => idx),
                              labelText: 'Select Vendor Bank Account',
                              hintText: 'Choose Vendor Bank Account',
                              itemLabel: (idx) {
                                final b = _vendorSavedBanks[idx];
                                return '${b['bank_name'] ?? ''} • ${b['ac_no'] ?? ''}';
                              },
                              onChanged: (idx) {
                                if (idx != null) setState(() => _applyBankEntry(_vendorSavedBanks[idx]));
                              },
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('pinv_bank_name_field'),
                                  controller: _bankNameCtrl,
                                  decoration: const InputDecoration(labelText: 'Bank Name', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('pinv_bank_ac_no_field'),
                                  controller: _bankAcNoCtrl,
                                  decoration: const InputDecoration(labelText: 'Account Number', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('pinv_bank_ifsc_field'),
                                  controller: _bankIfscCtrl,
                                  decoration: const InputDecoration(labelText: 'IFSC', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: AppStandardDropdown<String>(
                                  value: ['Savings', 'Current'].contains(_bankAcType) ? _bankAcType : 'Savings',
                                  items: const ['Savings', 'Current'],
                                  labelText: 'Account Type',
                                  hintText: 'Select Account Type',
                                  enableSearch: false,
                                  onChanged: (v) => setState(() => _bankAcType = v ?? 'Savings'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('pinv_bank_addr_field'),
                                  controller: _bankAddrCtrl,
                                  decoration: const InputDecoration(labelText: 'Bank Address', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                            ],
                          ),
                          if (modeClass == 'cheque') ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('pinv_cheque_no_field'),
                                    controller: _chequeNoCtrl,
                                    decoration: const InputDecoration(labelText: 'Cheque Number', border: OutlineInputBorder(), isDense: true),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('pinv_cheque_date_field'),
                                    controller: _chequeDateCtrl,
                                    decoration: InputDecoration(labelText: 'Cheque Date (${FormatService.datePlaceholder})', hintText: FormatService.datePlaceholder, border: const OutlineInputBorder(), isDense: true),
                                  ),
                                ),
                              ],
                            ),
                          ] else ...[
                            const SizedBox(height: 8),
                            TextFormField(
                              key: const Key('pinv_ref_no_field'),
                              controller: _refNoCtrl,
                              decoration: const InputDecoration(labelText: 'Transaction / UTR Reference No', border: OutlineInputBorder(), isDense: true),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        if (_errorMessage != null)
          Container(
            width: double.infinity,
            color: Colors.red.shade50,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Text(
              _errorMessage!,
              key: const Key('pinv_bottom_error_text'),
              style: TextStyle(color: Colors.red.shade900, fontSize: 12),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _saving ? null : (widget.onCancel ?? () => Navigator.pop(context, false)),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                key: const Key('pinv_save_btn'),
                onPressed: _saving ? null : _handleSave,
                icon: _saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save),
                label: Text(widget.editInvoiceId != null ? 'Update Purchase Invoice' : 'Create Purchase Invoice'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
