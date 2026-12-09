import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/pdf_invoice_service.dart';
import '../services/purchase_invoice_service.dart';
import '../services/transaction_service.dart';
import '../widgets/contextual_lookup_dropdown.dart';

class _PurchaseInvoiceItemDraft {
  int? productId;
  String primaryUnit;
  String secondaryUnit;
  double conversionFactor;
  String qtySource = 'primary';
  String priceSource = 'primary';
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
    String description = '',
    String hsn = '',
    this.primaryUnit = 'KG',
    this.secondaryUnit = '',
    this.conversionFactor = 1.0,
    String initialPriQty = '1',
    String initialSecQty = '',
    String initialPriPrice = '0',
    String initialSecPrice = '',
    String initialGstRate = '0',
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
  final _formKey = GlobalKey<FormState>();
  late final PurchaseInvoiceService _svc;
  String? _idempotencyKey;

  int? _linkedPurchaseId;
  int? _selectedVendorId;
  DateTime _invoiceDate = DateTime.now();
  DateTime _purchaseDate = DateTime.now();
  String _companyState = '';
  String _companyName = '';
  bool _loading = true;
  bool _saving = false;
  bool _isPrintingPdf = false;
  bool _isSavingPdf = false;
  String? _errorMessage;
  String? _pdfStatusMessage;
  Map<String, dynamic>? _generatedInvoice;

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

  // D. Delivery Details
  bool _sameAsVendor = true;
  final _deliveryNameCtrl = TextEditingController();
  final _deliveryAddrCtrl = TextEditingController();
  final _deliveryStateCtrl = TextEditingController();
  final _deliveryContactCtrl = TextEditingController();
  final _deliveryPhoneCtrl = TextEditingController();

  // E. Transport & Charges
  final _weightCtrl = TextEditingController(text: '0');
  final _weightAdjCtrl = TextEditingController(text: '0');
  final _loadingCtrl = TextEditingController(text: '0');
  final _freightCtrl = TextEditingController(text: '0');
  String _freightPaidBy = 'Buyer';
  final _vehicleCtrl = TextEditingController();
  final _lrCtrl = TextEditingController();
  final _transporterCtrl = TextEditingController();

  // G. Payment Details
  double _previousPaid = 0.0;
  double _previousDiscount = 0.0;
  double _originalLinkedGrandTotal = 0.0;
  final _paidAmountCtrl = TextEditingController(text: '0');
  final _discountCtrl = TextEditingController(text: '0');
  final _balanceAmountCtrl = TextEditingController(text: '0');
  DateTime _paymentDate = DateTime.now();
  List<dynamic> _paymentAccounts = [];
  List<dynamic> _paymentModes = [];
  String? _selectedPaymentAccount;
  String? _selectedPaymentMode;

  // H. Remarks & Vendor Bank Details
  final _remarksCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcNoCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  String _bankAcType = 'Savings';
  final _bankAddrCtrl = TextEditingController();
  List<Map<String, String>> _vendorSavedBanks = [];

  @override
  void initState() {
    super.initState();
    _svc = PurchaseInvoiceService(api: Provider.of<ApiService>(context, listen: false));
    _initData();
  }

  int? _toInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  @override
  void dispose() {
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
    _remarksCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAcNoCtrl.dispose();
    _bankIfscCtrl.dispose();
    _bankAddrCtrl.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  Future<void> _initData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final comp = await api.getCompanyProfile() ?? {};
      _companyState = (comp['state'] ?? '').toString().trim();
      _companyName = (comp['company_name'] ?? '').toString().trim();
      _paymentAccounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      try {
        final ledgerAccs = await TransactionService().getAccountsWithBalances();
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
      } catch (_) {}
      _paymentModes = await api.getAppConfigurations(category: 'Payment Mode', status: 'Active');
    } catch (_) {}

    if (widget.editInvoiceId != null) {
      final existing = await _svc.getPurchaseInvoiceById(widget.editInvoiceId!);
      if (existing != null) {
        _loadExistingInvoice(existing);
      }
    } else {
      _invNoCtrl.text = await _svc.generatePurchaseInvoiceNo();
      _selectedPaymentAccount = _defaultPaymentAccount();
      _selectedPaymentMode = _defaultPaymentMode();
      if (widget.initialPurchase != null) {
        await _applyLinkedPurchase(widget.initialPurchase!);
      } else {
        _items.clear();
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
    for (final v in widget.vendors) {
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
    _bankNameCtrl.clear();
    _bankAcNoCtrl.clear();
    _bankIfscCtrl.clear();
    _bankAcType = 'Savings';
    _bankAddrCtrl.clear();
    if (_sameAsVendor) {
      _copyVendorToDelivery();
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
      if (_sameAsVendor) {
        _copyVendorToDelivery();
      }
    }

    _vendorSavedBanks = [];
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

    if (overwriteFields && _vendorSavedBanks.isNotEmpty) {
      _applyBankEntry(_vendorSavedBanks.first);
    } else if (overwriteFields) {
      _bankNameCtrl.clear();
      _bankAcNoCtrl.clear();
      _bankIfscCtrl.clear();
      _bankAcType = 'Savings';
      _bankAddrCtrl.clear();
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

  void _copyVendorToDelivery() {
    _deliveryNameCtrl.text = _vendorNameCtrl.text;
    _deliveryAddrCtrl.text = _vendorAddrCtrl.text;
    _deliveryStateCtrl.text = _vendorStateCtrl.text;
    _deliveryContactCtrl.text = _vendorContactCtrl.text;
    _deliveryPhoneCtrl.text = _vendorPhoneCtrl.text;
  }

  Future<void> _applyLinkedPurchase(
    Map<String, dynamic> pur, {
    bool overwriteBankFields = true,
    bool loadPayments = true,
  }) async {
    _linkedPurchaseId = _toInt(pur['id']);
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
    final double? rawSq = (pur['quantity_secondary'] as num?)?.toDouble();
    final double? sq = sUnit.isNotEmpty
        ? (rawSq ?? CalculationService.convertPrimaryToSecondary(pq, conv))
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
      priPrice = CalculationService.convertSecondaryPriceToPrimary(secPrice, conv);
    } else {
      priPrice = rawPpu > 0 ? rawPpu : (pq > 0 ? totalCost / pq : 0.0);
      if (sUnit.isNotEmpty) {
        secPrice = CalculationService.convertPrimaryPriceToSecondary(priPrice, conv);
      }
    }

    final draft = _PurchaseInvoiceItemDraft(
      productId: prodId,
      description: (prod?['name'] ?? 'Raw Material').toString(),
      hsn: (prod?['hsn_code'] ?? prod?['hsn'] ?? '').toString(),
      primaryUnit: pUnit,
      secondaryUnit: sUnit,
      conversionFactor: conv,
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
      _loadingCtrl.text = ((lastPrev['loading_charges'] as num?)?.toDouble() ?? 0.0).toString();
      _freightCtrl.text = ((lastPrev['freight_charges'] as num?)?.toDouble() ?? 0.0).toString();
      _freightPaidBy = (lastPrev['freight_paid_by'] ?? 'Buyer').toString();
      if (_previousDiscount > 0) {
        _discountCtrl.text = _previousDiscount.toStringAsFixed(2);
      }
    }
  }

  Future<void> _loadExistingInvoice(Map<String, dynamic> inv) async {
    _invNoCtrl.text = (inv['invoice_no'] ?? '').toString();
    _linkedPurchaseId = _toInt(inv['purchase_id']);
    _invoiceDate = _parseDisplayDate(inv['invoice_date']?.toString()) ?? DateTime.now();
    _purchaseDate = _parseDisplayDate(inv['purchase_date']?.toString()) ?? DateTime.now();
    _paymentDate = DateTime.tryParse(inv['payment_date']?.toString() ?? '') ?? DateTime.now();

    _sameAsVendor = (inv['same_as_vendor'] ?? 1) == 1 || inv['same_as_vendor'] == true;
    _deliveryNameCtrl.text = (inv['delivery_name'] ?? '').toString();
    _deliveryAddrCtrl.text = (inv['delivery_address'] ?? '').toString();
    _deliveryStateCtrl.text = (inv['delivery_state'] ?? '').toString();
    _deliveryContactCtrl.text = (inv['delivery_contact'] ?? '').toString();
    _deliveryPhoneCtrl.text = (inv['delivery_phone'] ?? '').toString();

    _weightCtrl.text = (inv['weight'] ?? 0).toString();
    _weightAdjCtrl.text = (inv['weight_adj'] ?? 0).toString();
    _loadingCtrl.text = (inv['loading_charges'] ?? 0).toString();
    _freightCtrl.text = (inv['freight_charges'] ?? 0).toString();
    _freightPaidBy = (inv['freight_paid_by'] ?? 'Buyer').toString();
    _vehicleCtrl.text = (inv['vehicle_no'] ?? '').toString();
    _lrCtrl.text = (inv['lr_no'] ?? '').toString();
    _transporterCtrl.text = (inv['transporter'] ?? '').toString();

    _paidAmountCtrl.text = (inv['paid_amount'] ?? 0).toString();
    _discountCtrl.text = (inv['discount'] ?? 0).toString();
    _selectedPaymentAccount = inv['payment_account']?.toString() ?? _defaultPaymentAccount();
    _selectedPaymentMode = inv['payment_account_type']?.toString() ?? inv['payment_method']?.toString() ?? _defaultPaymentMode();

    _remarksCtrl.text = (inv['remarks'] ?? '').toString();
    _bankNameCtrl.text = (inv['vendor_bank_name'] ?? '').toString();
    _bankAcNoCtrl.text = (inv['vendor_account_no'] ?? '').toString();
    _bankIfscCtrl.text = (inv['vendor_ifsc'] ?? '').toString();
    _bankAcType = ['Savings', 'Current'].contains(inv['vendor_account_type'])
        ? inv['vendor_account_type'].toString()
        : 'Savings';
    _bankAddrCtrl.text = (inv['vendor_bank_address'] ?? '').toString();

    final savedDeliverySnapshot = {
      'name': _deliveryNameCtrl.text,
      'addr': _deliveryAddrCtrl.text,
      'state': _deliveryStateCtrl.text,
      'contact': _deliveryContactCtrl.text,
      'phone': _deliveryPhoneCtrl.text,
    };
    final savedBankSnapshot = {
      'name': _bankNameCtrl.text,
      'ac_no': _bankAcNoCtrl.text,
      'ifsc': _bankIfscCtrl.text,
      'ac_type': _bankAcType,
      'addr': _bankAddrCtrl.text,
    };

    // Always synchronize from latest valid saved source purchase if available
    Map<String, dynamic>? latestSourcePurchase;
    if (_linkedPurchaseId != null) {
      for (final p in widget.purchases) {
        if (p != null && _toInt(p['id']) == _linkedPurchaseId) {
          latestSourcePurchase = Map<String, dynamic>.from(p as Map);
          break;
        }
      }
    }

    if (latestSourcePurchase != null) {
      final rawSavedItems = (inv['items'] as List?) ?? [];
      await _applyLinkedPurchase(
        latestSourcePurchase,
        overwriteBankFields: false,
        loadPayments: false,
      );
      if (rawSavedItems.isNotEmpty && _items.isNotEmpty) {
        final firstSaved = Map<String, dynamic>.from(rawSavedItems.first as Map);
        if (_items.first.hsnCtrl.text.trim().isEmpty && (firstSaved['hsn'] ?? '').toString().isNotEmpty) {
          _items.first.hsnCtrl.text = firstSaved['hsn'].toString();
        }
        final savedGst = (firstSaved['gst_rate'] as num?)?.toDouble() ?? 0.0;
        if ((double.tryParse(_items.first.gstRateCtrl.text) ?? 0.0) <= 0 && savedGst > 0) {
          _items.first.gstRateCtrl.text = CalculationService.formatStockQuantity(savedGst);
        }
      }
      if (!_sameAsVendor) {
        _deliveryNameCtrl.text = savedDeliverySnapshot['name'] ?? '';
        _deliveryAddrCtrl.text = savedDeliverySnapshot['addr'] ?? '';
        _deliveryStateCtrl.text = savedDeliverySnapshot['state'] ?? '';
        _deliveryContactCtrl.text = savedDeliverySnapshot['contact'] ?? '';
        _deliveryPhoneCtrl.text = savedDeliverySnapshot['phone'] ?? '';
      }
      if ((savedBankSnapshot['name'] ?? '').isNotEmpty || (savedBankSnapshot['ac_no'] ?? '').isNotEmpty) {
        _bankNameCtrl.text = savedBankSnapshot['name'] ?? '';
        _bankAcNoCtrl.text = savedBankSnapshot['ac_no'] ?? '';
        _bankIfscCtrl.text = savedBankSnapshot['ifsc'] ?? '';
        _bankAcType = savedBankSnapshot['ac_type'] ?? 'Savings';
        _bankAddrCtrl.text = savedBankSnapshot['addr'] ?? '';
      }
    } else {
      final fallbackVendor = inv['vendor'] is Map ? Map<String, dynamic>.from(inv['vendor']) : null;
      _applyVendor(_toInt(inv['vendor_id']), overwriteFields: true, fallbackVendor: fallbackVendor);

      for (final it in _items) {
        it.dispose();
      }
      _items.clear();
      final rawItems = (inv['items'] as List?) ?? [];
      for (final raw in rawItems) {
        final it = Map<String, dynamic>.from(raw as Map);
        final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
        _items.add(
          _PurchaseInvoiceItemDraft(
            productId: _toInt(it['product_id']),
            description: (it['description'] ?? '').toString(),
            hsn: (it['hsn'] ?? '').toString(),
            primaryUnit: (it['primary_unit'] ?? 'KG').toString(),
            secondaryUnit: (it['secondary_unit'] ?? '').toString(),
            conversionFactor: conv > 0 ? conv : 1.0,
            initialPriQty: CalculationService.formatStockQuantity((it['primary_qty'] as num?)?.toDouble() ?? 0.0),
            initialSecQty: it['secondary_qty'] != null
                ? CalculationService.formatStockQuantity((it['secondary_qty'] as num).toDouble())
                : '',
            initialPriPrice: CalculationService.formatStockQuantity((it['price_per_primary'] as num?)?.toDouble() ?? 0.0),
            initialSecPrice: it['price_per_secondary'] != null
                ? CalculationService.formatStockQuantity((it['price_per_secondary'] as num).toDouble())
                : '',
            initialGstRate: CalculationService.formatStockQuantity((it['gst_rate'] as num?)?.toDouble() ?? 0.0),
          ),
        );
      }
    }

    if (_linkedPurchaseId != null) {
      await _loadPreviousPayments(_linkedPurchaseId!, excludeInvoiceId: widget.editInvoiceId);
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
    final loading = double.tryParse(_loadingCtrl.text.trim()) ?? 0.0;
    final freight = double.tryParse(_freightCtrl.text.trim()) ?? 0.0;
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
    );
  }

  void _recalculateBalanceFromInputs({double fallbackGrandTotal = 0.0}) {
    final summaryGrand = _summary['grand_total'] ?? 0.0;
    final origGrand = fallbackGrandTotal > 0 ? fallbackGrandTotal : summaryGrand;
    final curPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final curDisc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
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
    final origGrand = _originalLinkedGrandTotal > 0 ? _originalLinkedGrandTotal : summaryGrand;
    final bal = double.tryParse(_balanceAmountCtrl.text.trim()) ?? 0.0;
    final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    final paid = (origGrand - _previousPaid - bal - disc).clamp(0.0, double.infinity);
    _paidAmountCtrl.text = paid.toStringAsFixed(2);
  }

  Future<void> _handleSave() async {
    if (_saving) return;
    if (widget.editInvoiceId == null && _linkedPurchaseId == null) {
      setState(() => _errorMessage = 'Please select a Linked Purchase Entry to populate Vendor and Item Details.');
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      setState(() => _errorMessage = 'Please complete all required invoice fields.');
      return;
    }
    if (_vendorNameCtrl.text.trim().isEmpty) {
      setState(() => _errorMessage = 'Linked purchase has no vendor assigned. Edit the purchase to assign a vendor first.');
      return;
    }
    if (_items.isEmpty) {
      setState(() => _errorMessage = 'Linked purchase has no item details. Edit the source purchase first.');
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
      final weight = double.tryParse(_weightCtrl.text.trim()) ?? 0.0;
      final weightAdj = double.tryParse(_weightAdjCtrl.text.trim()) ?? 0.0;
      final loading = double.tryParse(_loadingCtrl.text.trim()) ?? 0.0;
      final freight = double.tryParse(_freightCtrl.text.trim()) ?? 0.0;
      final paidAmt = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
      final discAmt = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
      if (paidAmt < 0 || discAmt < 0) {
        setState(() {
          _saving = false;
          _errorMessage = 'Paid amount and discount cannot be negative.';
        });
        return;
      }
      if (paidAmt > 0 && (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty)) {
        setState(() {
          _saving = false;
          _errorMessage = 'Please select a Payment Account when Paid Amount is greater than 0.';
        });
        return;
      }
      final grandTotal = _originalLinkedGrandTotal > 0
          ? _originalLinkedGrandTotal
          : (summary['grand_total'] ?? 0.0);
      final cumulativePaid = _previousPaid + paidAmt;
      final balAmt = CalculationService.calculatePurchaseInvoiceBalance(
        grandTotal: grandTotal,
        previousPaid: _previousPaid,
        currentPaid: paidAmt,
        discount: discAmt,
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

      final formattedBankSummary =
          'Bank: ${_bankNameCtrl.text.trim()} ($_bankAcType) | A/C: ${_bankAcNoCtrl.text.trim()} | IFSC: ${_bankIfscCtrl.text.trim()}';

      final invData = <String, dynamic>{
        'purchase_id': _linkedPurchaseId,
        'invoice_no': invNo,
        'invoice_date': _fmtDate(_invoiceDate),
        'purchase_date': _fmtDate(_purchaseDate),
        'vendor_id': _selectedVendorId,
        'vendor_snapshot': jsonEncode(vendorSnapshot),
        'same_as_vendor': _sameAsVendor ? 1 : 0,
        'delivery_name': _sameAsVendor ? _vendorNameCtrl.text.trim() : _deliveryNameCtrl.text.trim(),
        'delivery_address': _sameAsVendor ? _vendorAddrCtrl.text.trim() : _deliveryAddrCtrl.text.trim(),
        'delivery_state': _sameAsVendor ? _vendorStateCtrl.text.trim() : _deliveryStateCtrl.text.trim(),
        'delivery_contact': _sameAsVendor ? _vendorContactCtrl.text.trim() : _deliveryContactCtrl.text.trim(),
        'delivery_phone': _sameAsVendor ? _vendorPhoneCtrl.text.trim() : _deliveryPhoneCtrl.text.trim(),
        'weight': weight,
        'weight_adj': weightAdj,
        'total_weight': weight + weightAdj,
        'loading_charges': loading,
        'freight_charges': freight,
        'freight_paid_by': _freightPaidBy,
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
        'paid_amount': paidAmt,
        'discount': discAmt,
        'balance_amount': balAmt,
        'status': computedStatus,
        'payment_account': _selectedPaymentAccount,
        'payment_account_type': _selectedPaymentMode,
        'payment_account_id': accId,
        'payment_method': _selectedPaymentMode,
        'payment_date': _paymentDate.toIso8601String(),
        'remarks': _remarksCtrl.text.trim(),
        'bank_details': _bankNameCtrl.text.trim().isNotEmpty ? formattedBankSummary : '',
        'vendor_bank_name': _bankNameCtrl.text.trim(),
        'vendor_account_no': _bankAcNoCtrl.text.trim(),
        'vendor_ifsc': _bankIfscCtrl.text.trim(),
        'vendor_account_type': _bankAcType,
        'vendor_bank_address': _bankAddrCtrl.text.trim(),
        'created_at': DateTime.now().toIso8601String(),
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
      }

      _idempotencyKey = null;
      widget.onSaved?.call();
      final fullInv = await _svc.getPurchaseInvoiceById(savedId);
      if (mounted) {
        setState(() {
          _saving = false;
          _generatedInvoice = fullInv ?? {...invData, 'id': savedId, 'items': itemList};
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
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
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
              '₹${val.toStringAsFixed(2)}',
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
    if (_generatedInvoice != null) {
      return _buildSuccessView(_generatedInvoice!);
    }

    final summary = _summary;
    final origGrand = _originalLinkedGrandTotal > 0 ? _originalLinkedGrandTotal : (summary['grand_total'] ?? 0.0);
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
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                          validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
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
                            if (picked != null && mounted) setState(() => _invoiceDate = picked);
                          },
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Invoice Date',
                              border: OutlineInputBorder(),
                              isDense: true,
                              suffixIcon: Icon(Icons.calendar_today, size: 16),
                            ),
                            child: Text(_fmtDate(_invoiceDate)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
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
                            child: Text(_fmtDate(_purchaseDate)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int?>(
                          key: const Key('pinv_linked_purchase_dropdown'),
                          value: widget.purchases.any((p) => _toInt(p['id']) == _linkedPurchaseId)
                              ? _linkedPurchaseId
                              : null,
                          isExpanded: true,
                          hint: const Text('Select Purchase Entry *'),
                          decoration: InputDecoration(
                            labelText: 'Linked Purchase Entry *',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: widget.editInvoiceId != null,
                            fillColor: widget.editInvoiceId != null ? Colors.grey.shade100 : null,
                          ),
                          items: [
                            if (widget.editInvoiceId != null && _linkedPurchaseId == null)
                              const DropdownMenuItem<int?>(value: null, child: Text('Standalone / Legacy Invoice')),
                            ...widget.purchases.map((p) {
                              final pName = p['product']?['name'] ?? 'Material';
                              final effCost = PurchaseInvoiceService.resolveEffectivePurchaseCost(p);
                              final vName = (p['vendor']?['name'] ?? '').toString().trim();
                              final vSuffix = vName.isNotEmpty ? ' • $vName' : '';
                              return DropdownMenuItem<int?>(
                                value: _toInt(p['id']),
                                child: Text(
                                  'PUR-${p['id']} • $pName$vSuffix (₹${effCost.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }),
                          ],
                          validator: (v) =>
                              (widget.editInvoiceId == null && v == null) ? 'Required' : null,
                          onChanged: (_saving || widget.editInvoiceId != null)
                              ? null
                              : (val) async {
                                  if (val == null) return;
                                  final match = widget.purchases.cast<Map<String, dynamic>?>().firstWhere(
                                    (p) => _toInt(p?['id']) == val,
                                    orElse: () => null,
                                  );
                                  if (match != null) {
                                    _idempotencyKey = null;
                                    await _applyLinkedPurchase(match);
                                    if (mounted) {
                                      _errorMessage = null;
                                      _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                                      setState(() {});
                                    }
                                  }
                                },
                        ),
                      ),
                    ],
                  ),

                  // B. Vendor Details (Read-Only from Linked Purchase/Vendor)
                  _sectionTitle('B. Vendor Details (Read-Only)'),
                  Text(
                    'Populated automatically from the linked Purchase / Vendor. Edit the source Purchase or Vendor master to change.',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<int?>(
                    key: const Key('pinv_vendor_dropdown'),
                    value: widget.vendors.any((v) => _toInt(v['id']) == _selectedVendorId)
                        ? _selectedVendorId
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Linked Vendor (Read-Only)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.grey.shade100,
                    ),
                    items: widget.vendors
                        .map(
                          (v) => DropdownMenuItem<int?>(
                            value: _toInt(v['id']),
                            child: Text(v['name']?.toString() ?? 'Vendor #${v['id']}'),
                          ),
                        )
                        .toList(),
                    onChanged: null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_name_field'),
                          controller: _vendorNameCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'Vendor Name *',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.grey.shade100,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_gstin_field'),
                          controller: _vendorGstinCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'GSTIN',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.grey.shade100,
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
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'State',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.grey.shade100,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_contact_field'),
                          controller: _vendorContactCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'Contact Person',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.grey.shade100,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_vendor_phone_field'),
                          controller: _vendorPhoneCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'Phone',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.grey.shade100,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('pinv_vendor_addr_field'),
                    controller: _vendorAddrCtrl,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'Address',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.grey.shade100,
                    ),
                  ),

                  // C. Item Details (Read-Only from Linked Purchase)
                  _sectionTitle('C. Item Details (Read-Only)'),
                  Text(
                    'Populated automatically from the linked Purchase record. Edit the source Purchase to modify item details.',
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
                        'Select a Linked Purchase Entry above to populate Vendor and Item Details.',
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
                            child: Text((p['name'] ?? '').toString(), overflow: TextOverflow.ellipsis),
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
                            Text('Item ${i + 1} (Read-Only)', style: const TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: DropdownButtonFormField<int?>(
                                    key: Key('pinv_item_${i}_product'),
                                    value: productItems.any((d) => d.value == it.productId) ? it.productId : null,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      labelText: 'Material / Product',
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                    ),
                                    items: productItems,
                                    onChanged: null,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: it.hsnCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: 'HSN/SAC',
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (hasSec) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Conversion: 1 ${it.secondaryUnit} = ${CalculationService.formatStockQuantity(it.conversionFactor)} ${it.primaryUnit}',
                                style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_pri_qty'),
                                    controller: it.priQtyCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: 'Primary Qty (${it.primaryUnit})',
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_sec_qty'),
                                    controller: it.secQtyCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: hasSec ? 'Secondary Qty (${it.secondaryUnit})' : 'Secondary Qty',
                                      hintText: hasSec ? '0' : 'N/A',
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                      border: const OutlineInputBorder(),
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
                                    key: Key('pinv_item_${i}_pri_price'),
                                    controller: it.priPriceCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: 'Price / ${it.primaryUnit} (₹)',
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_sec_price'),
                                    controller: it.secPriceCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: hasSec ? 'Price / ${it.secondaryUnit} (₹)' : 'Price / Sec',
                                      hintText: hasSec ? '0' : 'N/A',
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 75,
                                  child: TextFormField(
                                    key: Key('pinv_item_${i}_gst'),
                                    controller: it.gstRateCtrl,
                                    readOnly: true,
                                    decoration: InputDecoration(
                                      labelText: 'GST %',
                                      border: const OutlineInputBorder(),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.grey.shade100,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.teal.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Item Amount', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  Text('₹${amt.toStringAsFixed(2)}', key: Key('pinv_item_${i}_amount'), style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),

                  // D. Delivery Details
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _sectionTitle('D. Delivery Details'),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(
                            value: _sameAsVendor,
                            onChanged: (v) => setState(() {
                              _sameAsVendor = v ?? true;
                              if (_sameAsVendor) {
                                _copyVendorToDelivery();
                              } else if (_companyName.isNotEmpty && _deliveryNameCtrl.text == _vendorNameCtrl.text) {
                                _deliveryNameCtrl.text = _companyName;
                              }
                            }),
                          ),
                          const Text('Same as Vendor Address', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                  if (!_sameAsVendor) ...[
                    TextFormField(
                      controller: _deliveryAddrCtrl,
                      decoration: const InputDecoration(labelText: 'Delivery Address', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _deliveryStateCtrl,
                            decoration: const InputDecoration(labelText: 'Delivery State', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _deliveryContactCtrl,
                            decoration: const InputDecoration(labelText: 'Delivery Contact Person', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: _deliveryPhoneCtrl,
                            decoration: const InputDecoration(labelText: 'Delivery Phone', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                  ],

                  // E. Transport & Additional Charges
                  _sectionTitle('E. Transport & Additional Charges'),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _weightCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Weight (kg)', border: OutlineInputBorder(), isDense: true),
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
                          key: const Key('pinv_loading_field'),
                          controller: _loadingCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Loading Charges (₹)', border: OutlineInputBorder(), isDense: true),
                          onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_freight_field'),
                          controller: _freightCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Freight Charges (₹)', border: OutlineInputBorder(), isDense: true),
                          onChanged: (_) => setState(() => _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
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
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                          }),
                        ),
                      ),
                      Expanded(
                        child: RadioListTile<String>(
                          key: const Key('pinv_freight_company'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          title: const Text('Company', style: TextStyle(fontSize: 12)),
                          value: 'Company',
                          groupValue: _freightPaidBy,
                          onChanged: (v) => setState(() {
                            _freightPaidBy = v!;
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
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
                            _recalculateBalanceFromInputs(fallbackGrandTotal: _originalLinkedGrandTotal);
                          }),
                        ),
                      ),
                    ],
                  ),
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
                          _sumRow('Item Subtotal', _subtotal),
                          _sumRow(
                            _freightPaidBy == 'Buyer'
                                ? 'Loading Charges'
                                : (_freightPaidBy == 'Company' ? 'Less: Loading (Company)' : 'Loading (None / Excluded)'),
                            _freightPaidBy == 'Company'
                                ? -(double.tryParse(_loadingCtrl.text) ?? 0)
                                : (double.tryParse(_loadingCtrl.text) ?? 0),
                            grey: _freightPaidBy == 'None',
                          ),
                          _sumRow(
                            _freightPaidBy == 'Buyer'
                                ? 'Freight Charges'
                                : (_freightPaidBy == 'Company' ? 'Less: Freight (Company)' : 'Freight (None / Excluded)'),
                            _freightPaidBy == 'Company'
                                ? -(double.tryParse(_freightCtrl.text) ?? 0)
                                : (double.tryParse(_freightCtrl.text) ?? 0),
                            grey: _freightPaidBy == 'None',
                          ),
                          _sumRow('Taxable Amount', summary['taxable_amount'] ?? 0, bold: true),
                          if ((summary['igst'] ?? 0) > 0)
                            _sumRow('IGST', summary['igst'] ?? 0)
                          else ...[
                            _sumRow('CGST', summary['cgst'] ?? 0),
                            _sumRow('SGST', summary['sgst'] ?? 0),
                          ],
                          if ((summary['round_off'] ?? 0).abs() > 0.001)
                            _sumRow('Round-Off', summary['round_off'] ?? 0),
                          const Divider(),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Grand Total', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              Text(
                                '₹${(summary['grand_total'] ?? 0).toStringAsFixed(2)}',
                                key: const Key('pinv_grand_total_text'),
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // G. Payment Details
                  _sectionTitle('G. Payment Details'),
                  if (_previousPaid > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Previous Paid Amount (All prior payments): ₹${_previousPaid.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey.shade700)),
                          if (_originalLinkedGrandTotal > 0)
                            Text('Orig. Total: ₹${_originalLinkedGrandTotal.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.w600, color: Colors.teal.shade800)),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('pinv_paid_field'),
                          controller: _paidAmountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Current Paid Amount (₹)', border: OutlineInputBorder(), isDense: true),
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
                          decoration: const InputDecoration(labelText: 'Discount (₹)', border: OutlineInputBorder(), isDense: true),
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
                          decoration: const InputDecoration(labelText: 'Balance Amount (₹)', border: OutlineInputBorder(), isDense: true),
                          onChanged: (_) {
                            _recalculatePaidFromBalance();
                            setState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Cumulative Paid: ₹${cumulativePaid.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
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
                  Row(
                    children: [
                      Expanded(
                        child: ContextualLookupDropdown(
                          value: paymentAccountNames.contains(_selectedPaymentAccount) ? _selectedPaymentAccount : null,
                          items: paymentAccountNames,
                          lookupCategory: 'Payment Account',
                          labelText: 'Payment Account',
                          isDense: true,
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
                            child: Text(_fmtDate(_paymentDate)),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // H. Remarks & Bank Details
                  _sectionTitle('H. Remarks & Vendor Bank Details'),
                  TextFormField(
                    controller: _remarksCtrl,
                    decoration: const InputDecoration(labelText: 'Remarks / Terms and Conditions', border: OutlineInputBorder(), isDense: true),
                  ),
                  const SizedBox(height: 8),
                  if (_vendorSavedBanks.isNotEmpty) ...[
                    DropdownButtonFormField<int>(
                      decoration: const InputDecoration(labelText: 'Select Vendor Bank Account', border: OutlineInputBorder(), isDense: true),
                      items: _vendorSavedBanks.asMap().entries.map((e) {
                        final b = e.value;
                        return DropdownMenuItem<int>(
                          value: e.key,
                          child: Text('${b['bank_name'] ?? ''} • ${b['ac_no'] ?? ''}'),
                        );
                      }).toList(),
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
                          controller: _bankNameCtrl,
                          decoration: const InputDecoration(labelText: 'Bank Name', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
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
                          controller: _bankIfscCtrl,
                          decoration: const InputDecoration(labelText: 'IFSC', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _bankAcType,
                          decoration: const InputDecoration(labelText: 'Account Type', border: OutlineInputBorder(), isDense: true),
                          items: const [
                            DropdownMenuItem(value: 'Savings', child: Text('Savings')),
                            DropdownMenuItem(value: 'Current', child: Text('Current')),
                          ],
                          onChanged: (v) => setState(() => _bankAcType = v ?? 'Savings'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: _bankAddrCtrl,
                          decoration: const InputDecoration(labelText: 'Bank Address', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                    ],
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
