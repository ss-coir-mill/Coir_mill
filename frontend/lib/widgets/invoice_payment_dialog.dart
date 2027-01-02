import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import 'app_standard_dropdown.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';
import 'payment_splits_editor.dart';
import 'remark_display.dart';

/// Shared Individual Invoice Payment dialog for:
/// - Purchase Invoices (Purchases -> Add Payment, Purchase Invoice -> Payment)
/// - Sales / GST Invoices (Sales Order -> Add Payment, Sales Invoice -> Add Payment)
///
/// Always keeps invoice creation and payment settlement strictly separate, validates
/// amounts against remaining outstanding balance, supports partial/full/discount-only
/// settlement, and dynamically displays only the bank/UPI/cheque fields matching
/// the selected Payment Mode without mutating master Vendor/Company records.
class InvoicePaymentDialog extends StatefulWidget {
  final bool isPurchase;
  final Map<String, dynamic> invoice;
  final Map<String, dynamic>? vendorOrCompany;
  final VoidCallback? onSaved;

  const InvoicePaymentDialog({
    super.key,
    required this.isPurchase,
    required this.invoice,
    this.vendorOrCompany,
    this.onSaved,
  });

  @override
  State<InvoicePaymentDialog> createState() => _InvoicePaymentDialogState();
}

class _InvoicePaymentDialogState extends State<InvoicePaymentDialog> {
  final _coordinator = FormValidationCoordinator();
  final _amountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _refNoCtrl = TextEditingController();
  final _upiIdCtrl = TextEditingController();
  final _chequeNoCtrl = TextEditingController();
  final _chequeDateCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcNoCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  final _bankAddrCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();

  DateTime _paymentDate = DateTime.now();
  String? _selectedPaymentAccount;
  String? _selectedPaymentMode;
  String _bankAcType = 'Savings';

  List<dynamic> _paymentAccounts = [];
  List<dynamic> _paymentModes = [];
  List<Map<String, String>> _savedBanks = [];
  List<Map<String, String>> _savedUpis = [];
  List<Map<String, dynamic>> _paymentHistory = [];
  Map<String, dynamic>? _periodBalance;
  bool _includeOpeningBalance = false;
  final String _allocationOrder = 'opening_first';
  bool _useMultiSplits = false;
  final List<PaymentSplitEntry> _splitEntries = [];

  bool _loading = true;
  bool _saving = false;
  String? _errorMessage;
  String? _idempotencyKey;

  double get _grandTotal => (widget.invoice['grand_total'] as num?)?.toDouble() ?? 0.0;
  double get _prevPaid {
    final p1 = (widget.invoice['previous_paid'] as num?)?.toDouble() ?? 0.0;
    final p2 = (widget.invoice['paid_amount'] as num?)?.toDouble() ?? 0.0;
    return CalculationService.roundStockQuantity(widget.isPurchase ? (p1 + p2) : p2, decimals: 2);
  }

  double get _prevDiscount => (widget.invoice['discount'] as num?)?.toDouble() ?? 0.0;
  double get _outstanding {
    final calc = CalculationService.calculatePurchaseInvoiceBalance(
      grandTotal: _grandTotal,
      previousPaid: 0.0,
      currentPaid: _prevPaid,
      discount: _prevDiscount,
    );
    final rawBal = (widget.invoice['balance_amount'] as num?)?.toDouble();
    if (rawBal != null && rawBal >= 0 && rawBal <= calc + 0.05) {
      return CalculationService.roundStockQuantity(rawBal, decimals: 2);
    }
    return calc;
  }

  double get _openingRemaining {
    final pb = _periodBalance ?? (widget.invoice['period_balance'] is Map ? Map<String, dynamic>.from(widget.invoice['period_balance'] as Map) : null);
    if (pb == null) return 0.0;
    return ((pb['opening_remaining'] ?? pb['opening_balance']) as num?)?.toDouble().clamp(0.0, double.infinity) ?? 0.0;
  }

  double get _maxPayable => _outstanding;

  @override
  void initState() {
    super.initState();
    if (widget.invoice['period_balance'] is Map) {
      _periodBalance = Map<String, dynamic>.from(widget.invoice['period_balance'] as Map);
    }
    _amountCtrl.text = _maxPayable.toStringAsFixed(2);
    // Keep payment remark field clean so new remarks append without duplicating old lines
    _initData();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    for (final s in _splitEntries) {
      s.dispose();
    }
    _amountCtrl.dispose();
    _discountCtrl.dispose();
    _refNoCtrl.dispose();
    _upiIdCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeDateCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAcNoCtrl.dispose();
    _bankIfscCtrl.dispose();
    _bankAddrCtrl.dispose();
    _remarksCtrl.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime d) => FormatService.formatDate(d);

  String _isoDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _initData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final pAccs = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      List<dynamic> combinedAccs = [...pAccs];
      try {
        final ledgerAccs = await TransactionService().getAccountsWithBalances();
        final seen = combinedAccs
            .map((a) => (a['name'] ?? '').toString().trim().toLowerCase())
            .where((n) => n.isNotEmpty)
            .toSet();
        for (final acc in ledgerAccs) {
          final nm = (acc['name'] ?? '').toString().trim();
          if (nm.isNotEmpty && !seen.contains(nm.toLowerCase())) {
            seen.add(nm.toLowerCase());
            combinedAccs.add(acc);
          }
        }
      } catch (_) {}
      final pModes = await api.getAppConfigurations(category: 'Payment Mode', status: 'Active');

      List<Map<String, dynamic>> history = [];
      Map<String, dynamic>? fetchedPeriodBal = _periodBalance;
      final invId = widget.invoice['id'];
      final int? idInt = invId is int ? invId : int.tryParse(invId?.toString() ?? '');
      if (idInt != null && idInt > 0) {
        try {
          history = widget.isPurchase
              ? await api.getPurchaseInvoicePayments(idInt)
              : await api.getGstInvoicePayments(idInt);
        } catch (_) {}
        if (fetchedPeriodBal == null) {
          try {
            final full = widget.isPurchase
                ? await api.getPurchaseInvoiceById(idInt)
                : await api.getGstInvoiceById(idInt);
            if (full != null && full['period_balance'] is Map) {
              fetchedPeriodBal = Map<String, dynamic>.from(full['period_balance'] as Map);
            }
          } catch (_) {}
        }
      }

      if (mounted) {
        final double oldDefault = _outstanding;
        setState(() {
          _paymentAccounts = combinedAccs;
          _paymentModes = pModes;
          _paymentHistory = history;
          _periodBalance = fetchedPeriodBal;
          final curTxtAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
          if (_openingRemaining > 0.005 && (curTxtAmt - oldDefault).abs() < 0.02) {
            _amountCtrl.text = _maxPayable.toStringAsFixed(2);
          }
          _selectedPaymentAccount = _resolveInitialAccount();
          _selectedPaymentMode = _resolveInitialMode();
          _loadBankAndUpiDefaults();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _selectedPaymentAccount = _resolveInitialAccount();
          _selectedPaymentMode = _resolveInitialMode();
          _loadBankAndUpiDefaults();
          _loading = false;
        });
      }
    }
  }

  String _resolveInitialAccount() {
    final existing = (widget.invoice['payment_account'] ?? '').toString().trim();
    if (existing.isNotEmpty) return existing;
    final defAcc = TransactionService.pickDefaultAccount(_paymentAccounts);
    final defName = defAcc?['name']?.toString().trim() ?? '';
    if (defName.isNotEmpty) return defName;
    for (final a in _paymentAccounts) {
      final nm = (a['name'] ?? '').toString().trim();
      if (nm.isNotEmpty) return nm;
    }
    return 'Petty Cash';
  }

  String _resolveInitialMode() {
    final existing = (widget.invoice['payment_account_type'] ?? widget.invoice['payment_method'] ?? '')
        .toString()
        .trim();
    if (existing.isNotEmpty) return existing;
    for (final m in _paymentModes) {
      final nm = (m['name'] ?? '').toString().trim();
      if (nm.isNotEmpty) return nm;
    }
    return 'Cash';
  }

  void _loadBankAndUpiDefaults() {
    _savedBanks = [];
    _savedUpis = [];
    if (widget.isPurchase) {
      final vendor = widget.invoice['vendor'] is Map
          ? Map<String, dynamic>.from(widget.invoice['vendor'] as Map)
          : (widget.vendorOrCompany ?? {});
      _extractBanksAndUpisFromParty(vendor);
      _bankNameCtrl.text = (widget.invoice['vendor_bank_name'] ?? _savedBanks.firstOrNull?['bank_name'] ?? '').toString();
      _bankAcNoCtrl.text = (widget.invoice['vendor_account_no'] ?? _savedBanks.firstOrNull?['ac_no'] ?? '').toString();
      _bankIfscCtrl.text = (widget.invoice['vendor_ifsc'] ?? _savedBanks.firstOrNull?['ifsc'] ?? '').toString();
      _bankAddrCtrl.text = (widget.invoice['vendor_bank_address'] ?? _savedBanks.firstOrNull?['bank_address'] ?? '').toString();
      _upiIdCtrl.text = (widget.invoice['vendor_upi_id'] ?? _savedUpis.firstOrNull?['upi_id'] ?? '').toString();
      final acType = (widget.invoice['vendor_account_type'] ?? _savedBanks.firstOrNull?['ac_type'] ?? 'Savings').toString();
      _bankAcType = ['Savings', 'Current'].contains(acType) ? acType : 'Savings';
    } else {
      // Sales: populate Seller/Company or selected Payment Account bank/UPI details
      _applySelectedCompanyAccountBankFields();
      if ((widget.invoice['upi_id'] ?? '').toString().trim().isNotEmpty) {
        _upiIdCtrl.text = widget.invoice['upi_id'].toString().trim();
      }
    }
    if ((widget.invoice['cheque_no'] ?? '').toString().trim().isNotEmpty) {
      _chequeNoCtrl.text = widget.invoice['cheque_no'].toString().trim();
    }
    if ((widget.invoice['cheque_date'] ?? '').toString().trim().isNotEmpty) {
      _chequeDateCtrl.text = widget.invoice['cheque_date'].toString().trim();
    }
    if ((widget.invoice['reference_no'] ?? '').toString().trim().isNotEmpty) {
      _refNoCtrl.text = widget.invoice['reference_no'].toString().trim();
    }
  }

  void _extractBanksAndUpisFromParty(Map<String, dynamic> party) {
    try {
      final rawBanks = party['bank_accounts'];
      if (rawBanks != null && rawBanks.toString().trim().isNotEmpty) {
        final decoded = rawBanks is String ? jsonDecode(rawBanks) : rawBanks;
        if (decoded is List) {
          _savedBanks = decoded
              .whereType<Map>()
              .map((b) => b.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())))
              .toList();
        }
      }
    } catch (_) {}
    try {
      final rawUpis = party['upi_ids'];
      if (rawUpis != null && rawUpis.toString().trim().isNotEmpty) {
        final decoded = rawUpis is String ? jsonDecode(rawUpis) : rawUpis;
        if (decoded is List) {
          _savedUpis = decoded
              .whereType<Map>()
              .map((u) => u.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())))
              .where((u) => (u['upi_id'] ?? '').trim().isNotEmpty)
              .toList();
        }
      }
    } catch (_) {}
  }

  void _applySelectedCompanyAccountBankFields() {
    if (widget.isPurchase) return;
    _savedBanks = [];
    _savedUpis = [];
    for (final a in _paymentAccounts) {
      try {
        final extraRaw = a['extra_data'];
        final d = extraRaw is Map
            ? Map<String, dynamic>.from(extraRaw)
            : (extraRaw != null && extraRaw.toString().trim().isNotEmpty
                ? Map<String, dynamic>.from(jsonDecode(extraRaw.toString()) as Map)
                : <String, dynamic>{});
        final bName = (d['bank_name'] ?? '').toString().trim();
        final acNo = (d['account_number'] ?? '').toString().trim();
        final ifsc = (d['ifsc'] ?? '').toString().trim();
        final branch = (d['branch_name'] ?? '').toString().trim();
        final upi = (d['upi_id'] ?? '').toString().trim();
        if (bName.isNotEmpty || acNo.isNotEmpty) {
          _savedBanks.add({
            'account_label': (a['name'] ?? '').toString(),
            'bank_name': bName,
            'ac_no': acNo,
            'ifsc': ifsc,
            'bank_address': branch,
            'ac_type': (d['account_type'] ?? 'Current').toString(),
          });
        }
        if (upi.isNotEmpty) {
          _savedUpis.add({
            'label': (a['name'] ?? 'UPI').toString(),
            'upi_id': upi,
          });
        }
        if ((a['name'] ?? '').toString().trim().toLowerCase() ==
            (_selectedPaymentAccount ?? '').trim().toLowerCase()) {
          if (bName.isNotEmpty) _bankNameCtrl.text = bName;
          if (acNo.isNotEmpty) _bankAcNoCtrl.text = acNo;
          if (ifsc.isNotEmpty) _bankIfscCtrl.text = ifsc;
          if (branch.isNotEmpty) _bankAddrCtrl.text = branch;
          if (upi.isNotEmpty && _upiIdCtrl.text.trim().isEmpty) _upiIdCtrl.text = upi;
        }
      } catch (_) {}
    }
    final compBank = (widget.vendorOrCompany?['bank_details'] ?? '').toString().trim();
    if (_bankNameCtrl.text.trim().isEmpty && compBank.isNotEmpty && _bankAcNoCtrl.text.trim().isEmpty) {
      _bankNameCtrl.text = compBank;
    }
  }

  String _composeModeBankSummary(String modeClass) {
    switch (modeClass) {
      case 'cash':
        return '';
      case 'upi':
        final upi = _upiIdCtrl.text.trim();
        final ref = _refNoCtrl.text.trim();
        if (upi.isEmpty && ref.isEmpty) return '';
        return [
          if (upi.isNotEmpty) 'UPI ID: $upi',
          if (ref.isNotEmpty) 'Ref: $ref',
        ].join(' | ');
      case 'cheque':
        return [
          if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank: ${_bankNameCtrl.text.trim()}',
          if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C: ${_bankAcNoCtrl.text.trim()}',
          if (_chequeNoCtrl.text.trim().isNotEmpty) 'Cheque No: ${_chequeNoCtrl.text.trim()}',
          if (_chequeDateCtrl.text.trim().isNotEmpty) 'Cheque Date: ${_chequeDateCtrl.text.trim()}',
        ].join(' | ');
      case 'bank_transfer':
      default:
        return [
          if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank: ${_bankNameCtrl.text.trim()} ($_bankAcType)',
          if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C: ${_bankAcNoCtrl.text.trim()}',
          if (_bankIfscCtrl.text.trim().isNotEmpty) 'IFSC: ${_bankIfscCtrl.text.trim()}',
          if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
        ].join(' | ');
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _errorMessage = null);
    if (!await _coordinator.validateAndFocus()) return;

    final double amt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final double disc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    if (amt < 0 || disc < 0) {
      setState(() => _errorMessage = 'Payment and discount cannot be negative.');
      return;
    }
    if (amt == 0 && disc == 0) {
      setState(() => _errorMessage = 'Enter a payment amount or discount greater than 0.');
      return;
    }
    if (amt + disc > _maxPayable + 0.01) {
      setState(() => _errorMessage =
          'Payment + Discount (${FormatService.currencySymbol}${(amt + disc).toStringAsFixed(2)}) cannot exceed the current invoice balance (${FormatService.currencySymbol}${_maxPayable.toStringAsFixed(2)}). To pay previous invoice balances, use Bulk Payment.');
      return;
    }
    if (amt > 0 && !_useMultiSplits && (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty)) {
      setState(() => _errorMessage = 'Please select a Payment Account.');
      return;
    }

    List<Map<String, dynamic>>? splitsPayload;
    if (amt > 0 && _useMultiSplits) {
      final splitErr = PaymentSplitsHelper.validate(_splitEntries, expectedTotal: amt);
      if (splitErr != null) {
        setState(() => _errorMessage = splitErr);
        return;
      }
      splitsPayload = PaymentSplitsHelper.toPayloadList(_splitEntries);
    }

    int? accId;
    final String? effAccName = (splitsPayload != null && splitsPayload.isNotEmpty)
        ? splitsPayload.first['payment_account']?.toString()
        : _selectedPaymentAccount;
    accId = (splitsPayload != null && splitsPayload.isNotEmpty)
        ? (splitsPayload.first['payment_account_id'] as int?)
        : null;
    if (accId == null) {
      for (final a in _paymentAccounts) {
        if ((a['name'] ?? '').toString().trim().toLowerCase() ==
            (effAccName ?? '').trim().toLowerCase()) {
          accId = int.tryParse(a['id']?.toString() ?? '');
          break;
        }
      }
    }

    final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentMode);
    _idempotencyKey ??= 'invpay_${widget.isPurchase ? 'p' : 's'}_${widget.invoice['id']}_${DateTime.now().microsecondsSinceEpoch}';

    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final int invId = (widget.invoice['id'] as num).toInt();
      final payload = <String, dynamic>{
        'amount': CalculationService.roundStockQuantity(amt, decimals: 2),
        'discount_amount': CalculationService.roundStockQuantity(disc, decimals: 2),
        'payment_date': _isoDate(_paymentDate),
        'payment_account_id': accId,
        'payment_account': effAccName,
        'payment_mode': (splitsPayload != null && splitsPayload.isNotEmpty)
            ? (splitsPayload.first['payment_mode'] ?? _selectedPaymentMode)
            : _selectedPaymentMode,
        if (splitsPayload != null && splitsPayload.isNotEmpty) 'payment_splits': splitsPayload,
        'reference_no': modeClass == 'cash' ? null : _refNoCtrl.text.trim(),
        'upi_id': modeClass == 'upi' ? _upiIdCtrl.text.trim() : null,
        'cheque_no': modeClass == 'cheque' ? _chequeNoCtrl.text.trim() : null,
        'cheque_date': modeClass == 'cheque' ? _chequeDateCtrl.text.trim() : null,
        'bank_details': _composeModeBankSummary(modeClass),
        'remarks': _remarksCtrl.text.trim(),
        'include_opening_balance': false,
        'allocation_order': _allocationOrder,
        'idempotency_key': _idempotencyKey,
      };

      if (widget.isPurchase) {
        await api.recordPurchaseInvoicePayment(invId, payload, idempotencyKey: _idempotencyKey);
      } else {
        await api.recordGstInvoicePayment(invId, payload, idempotencyKey: _idempotencyKey);
      }

      widget.onSaved?.call();
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      final msg = e.toString().replaceAll('Exception:', '').trim();
      final lower = msg.toLowerCase();
      if (!lower.contains('timeout') && !lower.contains('socket') && !lower.contains('500')) {
        _idempotencyKey = null;
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _errorMessage = msg;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final invNo = (widget.invoice['invoice_no'] ?? '#${widget.invoice['id']}').toString();
    final partyName = (widget.invoice['vendor_name'] ??
            widget.invoice['vendor']?['name'] ??
            widget.invoice['customer_name'] ??
            widget.invoice['customer']?['name_board'] ??
            '')
        .toString();

    final accNames = _paymentAccounts
        .map((a) => a['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    if (_selectedPaymentAccount != null &&
        _selectedPaymentAccount!.isNotEmpty &&
        !accNames.contains(_selectedPaymentAccount)) {
      accNames.insert(0, _selectedPaymentAccount!);
    }

    final modeNames = _paymentModes
        .map((m) => m['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    if (modeNames.isEmpty) {
      modeNames.addAll(['Cash', 'UPI', 'Bank Transfer', 'Cheque', 'Other']);
    }
    if (_selectedPaymentMode != null &&
        _selectedPaymentMode!.isNotEmpty &&
        !modeNames.contains(_selectedPaymentMode)) {
      modeNames.insert(0, _selectedPaymentMode!);
    }

    final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentMode);
    final double curAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final double curDisc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    const bool openingActive = false;
    final allocPreview = CalculationService.allocatePaymentAcrossOpeningAndInvoice(
      paymentAmount: curAmt,
      discountAmount: curDisc,
      openingRemaining: _openingRemaining,
      invoiceRemaining: _outstanding,
      includeOpeningBalance: _includeOpeningBalance && openingActive,
      allocationOrder: _allocationOrder,
    );
    final double afterBal = allocPreview['remaining_total'] ?? (_maxPayable - curAmt - curDisc).clamp(0.0, double.infinity);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 740),
        child: _loading
            ? const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.payments_outlined,
                          color: widget.isPurchase ? Colors.teal.shade700 : Colors.green.shade700,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.isPurchase ? 'Purchase Invoice Payment' : 'Sales Invoice Payment',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                '$invNo${partyName.isNotEmpty ? ' • $partyName' : ''}',
                                style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: _saving ? null : () => Navigator.pop(context, false),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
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
                            // Balance Summary Card
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: widget.isPurchase ? Colors.teal.shade50 : Colors.green.shade50,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: widget.isPurchase ? Colors.teal.shade200 : Colors.green.shade200,
                                ),
                              ),
                              child: Column(
                                children: [
                                  if (openingActive)
                                    _kvRow(
                                      'Previous Opening Due${(_periodBalance?['period_name'] ?? '').toString().isNotEmpty ? ' (${_periodBalance!['period_name']})' : ''}',
                                      '${FormatService.currencySymbol}${_openingRemaining.toStringAsFixed(2)}',
                                      color: Colors.indigo.shade800,
                                    ),
                                  _kvRow('Grand Total (Current Invoice)', '${FormatService.currencySymbol}${_grandTotal.toStringAsFixed(2)}'),
                                  _kvRow('Previously Paid on Invoice', '${FormatService.currencySymbol}${_prevPaid.toStringAsFixed(2)}'),
                                  if (_prevDiscount > 0)
                                    _kvRow('Invoice Discount Applied', '${FormatService.currencySymbol}${_prevDiscount.toStringAsFixed(2)}'),
                                  _kvRow(
                                    'Current Invoice Balance',
                                    '${FormatService.currencySymbol}${_outstanding.toStringAsFixed(2)}',
                                    bold: true,
                                    color: Colors.red.shade800,
                                  ),
                                  const SizedBox(height: 4),
                                  if (_openingRemaining > 0.005)
                                    Container(
                                      margin: const EdgeInsets.only(top: 4),
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.indigo.shade50,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.indigo.shade200),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(Icons.info_outline, size: 16, color: Colors.indigo.shade800),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Previous balance due: ${FormatService.currencySymbol}${_openingRemaining.toStringAsFixed(2)}. '
                                              'Overpayment is disabled here — use Bulk Payment to pay previous invoice balances.',
                                              style: TextStyle(fontSize: 11, color: Colors.indigo.shade900, fontWeight: FontWeight.w500),
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else
                                    Text(
                                      'Overpayment is disabled here. To pay previous invoice balances, use Bulk Payment.',
                                      style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                                    ),
                                  if (openingActive) ...[
                                    const Divider(height: 12),
                                    _kvRow(
                                      widget.isPurchase
                                          ? 'Total Combined Payable (Opening + Invoice)'
                                          : 'Total Combined Outstanding (Opening + Invoice)',
                                      '${FormatService.currencySymbol}${(_outstanding + _openingRemaining).toStringAsFixed(2)}',
                                      bold: true,
                                      color: Colors.red.shade800,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (openingActive) ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.indigo.shade50,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.indigo.shade200),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Material(
                                      type: MaterialType.transparency,
                                      child: CheckboxListTile(
                                        key: const Key('inv_pay_include_opening_chk'),
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        controlAffinity: ListTileControlAffinity.leading,
                                        value: _includeOpeningBalance,
                                        title: const Text(
                                          'Include Previous Opening Balance in this payment',
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                        ),
                                        onChanged: (val) {
                                          setState(() {
                                            _includeOpeningBalance = val == true;
                                            _amountCtrl.text = _maxPayable.toStringAsFixed(2);
                                          });
                                        },
                                      ),
                                    ),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text('Invoice Only (${FormatService.currencySymbol}${_outstanding.toStringAsFixed(2)})', style: const TextStyle(fontSize: 11)),
                                          onPressed: () {
                                            setState(() {
                                              _includeOpeningBalance = false;
                                              _amountCtrl.text = _outstanding.toStringAsFixed(2);
                                            });
                                          },
                                        ),
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          label: Text('Combined Total (${FormatService.currencySymbol}${(_outstanding + _openingRemaining).toStringAsFixed(2)})', style: const TextStyle(fontSize: 11)),
                                          onPressed: () {
                                            setState(() {
                                              _includeOpeningBalance = true;
                                              _amountCtrl.text = (_outstanding + _openingRemaining).toStringAsFixed(2);
                                            });
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),

                            if (_errorMessage != null) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                margin: const EdgeInsets.only(bottom: 12),
                                decoration: BoxDecoration(
                                  color: Colors.red.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.red.shade300),
                                ),
                                child: Text(_errorMessage!, style: TextStyle(color: Colors.red.shade900, fontSize: 12)),
                              ),
                            ],

                            // Date & Payment Account & Mode
                            Row(
                              children: [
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
                                      decoration: appInputDecoration(
                                        label: 'Payment Date',
                                        required: true,
                                        suffixIcon: const Icon(Icons.calendar_today, size: 16),
                                      ),
                                      child: Text(_fmtDate(_paymentDate)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ContextualLookupDropdown(
                                    key: const Key('inv_pay_account_dropdown'),
                                    value: accNames.contains(_selectedPaymentAccount) ? _selectedPaymentAccount : null,
                                    items: accNames,
                                    lookupCategory: 'Payment Account',
                                    labelText: 'Payment Account',
                                    isRequired: true,
                                    hintText: 'Select account',
                                    isDense: true,
                                    validator: (v) {
                                      final amt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
                                      if (amt > 0 && !_useMultiSplits && (v == null || v.trim().isEmpty)) {
                                        return 'Please select Payment Account';
                                      }
                                      return null;
                                    },
                                    onChanged: (v) => setState(() {
                                      _errorMessage = null;
                                      _selectedPaymentAccount = v;
                                      if (!widget.isPurchase) _applySelectedCompanyAccountBankFields();
                                    }),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            Row(
                              children: [
                                Expanded(
                                  child: ContextualLookupDropdown(
                                    key: const Key('inv_pay_mode_dropdown'),
                                    value: modeNames.contains(_selectedPaymentMode) ? _selectedPaymentMode : null,
                                    items: modeNames,
                                    lookupCategory: 'Payment Mode',
                                    labelText: 'Payment Mode',
                                    isRequired: true,
                                    hintText: 'Select mode',
                                    isDense: true,
                                    validator: (v) {
                                      final amt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
                                      if (amt > 0 && !_useMultiSplits && (v == null || v.trim().isEmpty)) {
                                        return 'Please select Payment Mode';
                                      }
                                      return null;
                                    },
                                    onChanged: (v) => setState(() {
                                      _errorMessage = null;
                                      _selectedPaymentMode = v;
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('inv_pay_amount_field'),
                                    controller: _amountCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: 'Payment Amount (${FormatService.currencySymbol})',
                                      required: true,
                                      hintText: 'Enter payment amount',
                                    ),
                                    validator: (v) {
                                      final trimmed = (v ?? '').trim();
                                      if (trimmed.isNotEmpty && double.tryParse(trimmed) == null) {
                                        return 'Enter a valid amount';
                                      }
                                      final amt = double.tryParse(trimmed) ?? 0.0;
                                      final disc = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
                                      if (amt < 0) return 'Amount cannot be negative';
                                      if (amt == 0 && disc <= 0) {
                                        return 'Payment Amount is required';
                                      }
                                      if (amt + disc > _maxPayable + 0.01) {
                                        return 'Total (Paid + Discount) cannot exceed Outstanding Balance (${FormatService.currencySymbol}${_maxPayable.toStringAsFixed(2)})';
                                      }
                                      return null;
                                    },
                                    onChanged: (_) => setState(() => _errorMessage = null),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('inv_pay_discount_field'),
                                    controller: _discountCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: appInputDecoration(
                                      label: 'Discount (${FormatService.currencySymbol})',
                                      required: false,
                                      hintText: 'Enter discount',
                                    ),
                                    validator: (v) => AppValidators.numberField(
                                      v,
                                      'Discount',
                                      required: false,
                                      allowZero: true,
                                    ),
                                    onChanged: (_) => setState(() => _errorMessage = null),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                key: const Key('inv_pay_enable_splits_btn'),
                                icon: Icon(_useMultiSplits ? Icons.remove_circle_outline : Icons.call_split, size: 16),
                                label: Text(
                                  _useMultiSplits ? 'Use Single Payment Account' : 'Split Across Multiple Accounts',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _useMultiSplits = !_useMultiSplits;
                                    if (_useMultiSplits && _splitEntries.isEmpty) {
                                      final cleanAccMaps = _paymentAccounts
                                          .whereType<Map>()
                                          .map((e) => Map<String, dynamic>.from(e))
                                          .toList();
                                      int? defId;
                                      for (final a in cleanAccMaps) {
                                        if ((a['name'] ?? '').toString().trim().toLowerCase() ==
                                            (_selectedPaymentAccount ?? '').trim().toLowerCase()) {
                                          defId = (a['id'] as num?)?.toInt();
                                          break;
                                        }
                                      }
                                      final curAmtVal = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
                                      _splitEntries.add(
                                        PaymentSplitEntry(
                                          paymentAccountId: defId,
                                          paymentAccountName: _selectedPaymentAccount,
                                          paymentMode: _selectedPaymentMode,
                                          initialAmount: curAmtVal > 0 ? curAmtVal.toStringAsFixed(2) : '',
                                        ),
                                      );
                                      if (cleanAccMaps.length > 1) {
                                        final second = cleanAccMaps.firstWhere(
                                          (a) => (a['id'] as num?)?.toInt() != defId,
                                          orElse: () => cleanAccMaps.first,
                                        );
                                        _splitEntries.add(
                                          PaymentSplitEntry(
                                            paymentAccountId: (second['id'] as num?)?.toInt(),
                                            paymentAccountName: second['name']?.toString(),
                                            paymentMode: _selectedPaymentMode,
                                          ),
                                        );
                                      }
                                    }
                                  });
                                },
                              ),
                            ),
                            if (_useMultiSplits) ...[
                              const SizedBox(height: 6),
                              PaymentSplitsEditor(
                                keyPrefix: 'inv_pay_splits',
                                entries: _splitEntries,
                                accounts: _paymentAccounts
                                    .whereType<Map>()
                                    .map((e) => Map<String, dynamic>.from(e))
                                    .toList(),
                                paymentModes: modeNames,
                                expectedTotal: (double.tryParse(_amountCtrl.text.trim()) ?? 0.0) > 0
                                    ? double.tryParse(_amountCtrl.text.trim())
                                    : null,
                                showReference: true,
                                title: 'Split Payment Accounts & Amounts',
                                onChanged: () {
                                  final tot = PaymentSplitsHelper.totalAmount(_splitEntries);
                                  if (tot > 0) {
                                    _amountCtrl.text = tot.toStringAsFixed(2);
                                  }
                                  setState(() {});
                                },
                                onAddRow: () {
                                  setState(() {
                                    final accMaps = _paymentAccounts
                                        .whereType<Map>()
                                        .map((e) => Map<String, dynamic>.from(e))
                                        .toList();
                                    final first = accMaps.isNotEmpty ? accMaps.first : <String, dynamic>{};
                                    _splitEntries.add(
                                      PaymentSplitEntry(
                                        paymentAccountId: (first['id'] as num?)?.toInt(),
                                        paymentAccountName: first['name']?.toString(),
                                        paymentMode: _selectedPaymentMode,
                                      ),
                                    );
                                  });
                                },
                                onRemoveRow: (idx) {
                                  setState(() {
                                    _splitEntries.removeAt(idx).dispose();
                                    final tot = PaymentSplitsHelper.totalAmount(_splitEntries);
                                    if (tot > 0) {
                                      _amountCtrl.text = tot.toStringAsFixed(2);
                                    }
                                  });
                                },
                              ),
                            ],
                            const SizedBox(height: 8),
                            if (openingActive && _includeOpeningBalance && (curAmt > 0 || curDisc > 0))
                              Container(
                                key: const Key('inv_pay_allocation_preview'),
                                width: double.infinity,
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Colors.amber.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.amber.shade300),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Payment Allocation (${_allocationOrder == 'opening_first' ? 'Opening Balance First' : 'Invoice First'}):',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                    ),
                                    Text(
                                      '• Opening Balance: ${FormatService.currencySymbol}${((allocPreview['opening_paid'] ?? 0) + (allocPreview['opening_discount'] ?? 0)).toStringAsFixed(2)} (Remaining: ${FormatService.currencySymbol}${(allocPreview['remaining_opening'] ?? 0).toStringAsFixed(2)})',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    Text(
                                      '• Current Invoice: ${FormatService.currencySymbol}${((allocPreview['invoice_paid'] ?? 0) + (allocPreview['invoice_discount'] ?? 0)).toStringAsFixed(2)} (Remaining: ${FormatService.currencySymbol}${(allocPreview['remaining_invoice'] ?? 0).toStringAsFixed(2)})',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Text(
                                '${openingActive && _includeOpeningBalance ? 'Remaining Combined Balance' : 'Remaining After This Payment'}: ${FormatService.currencySymbol}${afterBal.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: afterBal <= 0.01 ? Colors.green.shade800 : Colors.orange.shade900,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Mode-specific Bank / UPI / Cheque fields
                            if (modeClass == 'cash')
                              Container(
                                key: const Key('inv_pay_cash_note'),
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade100,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.grey.shade300),
                                ),
                                child: const Text(
                                  'Cash mode selected — no bank, UPI, or cheque details required.',
                                  style: TextStyle(fontSize: 12, color: Colors.black54),
                                ),
                              )
                            else if (modeClass == 'upi') ...[
                              if (_savedUpis.isNotEmpty) ...[
                                AppStandardDropdown<int>(
                                  value: null,
                                  items: List.generate(_savedUpis.length, (i) => i),
                                  labelText: widget.isPurchase ? 'Select Vendor UPI ID' : 'Select Company UPI ID',
                                  hintText: widget.isPurchase ? 'Choose Vendor UPI ID' : 'Choose Company UPI ID',
                                  itemLabel: (idx) => '${_savedUpis[idx]['label'] ?? 'UPI'} • ${_savedUpis[idx]['upi_id']}',
                                  onChanged: (idx) {
                                    if (idx != null) setState(() => _upiIdCtrl.text = _savedUpis[idx]['upi_id'] ?? '');
                                  },
                                ),
                                const SizedBox(height: 8),
                              ],
                              Row(
                                children: [
                                  Expanded(
                                    child: TextFormField(
                                      key: const Key('inv_pay_upi_field'),
                                      controller: _upiIdCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'UPI ID',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextFormField(
                                      key: const Key('inv_pay_ref_field'),
                                      controller: _refNoCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'UPI / Transaction Ref No',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ] else ...[
                              if (_savedBanks.isNotEmpty) ...[
                                AppStandardDropdown<int>(
                                  value: null,
                                  items: List.generate(_savedBanks.length, (i) => i),
                                  labelText: widget.isPurchase
                                      ? 'Select Vendor Bank Account'
                                      : 'Select Company / Seller Bank Account',
                                  hintText: 'Choose Bank Account',
                                  itemLabel: (idx) {
                                    final b = _savedBanks[idx];
                                    return '${b['bank_name'] ?? ''} • ${b['ac_no'] ?? ''}';
                                  },
                                  onChanged: (idx) {
                                    if (idx != null) {
                                      final b = _savedBanks[idx];
                                      setState(() {
                                        _bankNameCtrl.text = b['bank_name'] ?? '';
                                        _bankAcNoCtrl.text = b['ac_no'] ?? '';
                                        _bankIfscCtrl.text = b['ifsc'] ?? '';
                                        _bankAddrCtrl.text = b['bank_address'] ?? '';
                                        if (['Savings', 'Current'].contains(b['ac_type'])) {
                                          _bankAcType = b['ac_type']!;
                                        }
                                      });
                                    }
                                  },
                                ),
                                const SizedBox(height: 8),
                              ],
                              LayoutBuilder(
                                builder: (ctx, box) {
                                  final bankField = TextFormField(
                                    key: const Key('inv_pay_bank_name_field'),
                                    controller: _bankNameCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Bank Name',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  );
                                  final acField = TextFormField(
                                    key: const Key('inv_pay_ac_no_field'),
                                    controller: _bankAcNoCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Account Number',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  );
                                  if (box.maxWidth < 310) {
                                    return Column(
                                      children: [
                                        bankField,
                                        const SizedBox(height: 8),
                                        acField,
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(child: bankField),
                                      const SizedBox(width: 8),
                                      Expanded(child: acField),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 8),
                              LayoutBuilder(
                                builder: (ctx, box) {
                                  final ifscField = TextFormField(
                                    key: const Key('inv_pay_ifsc_field'),
                                    controller: _bankIfscCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'IFSC Code',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  );
                                  if (modeClass == 'cheque') {
                                    final chequeNoField = TextFormField(
                                      key: const Key('inv_pay_cheque_no_field'),
                                      controller: _chequeNoCtrl,
                                      decoration: appInputDecoration(
                                        label: 'Cheque Number',
                                        required: true,
                                        hintText: 'Enter cheque number',
                                      ),
                                      validator: (v) => (modeClass == 'cheque' && (v == null || v.trim().isEmpty))
                                          ? 'Cheque Number is required'
                                          : null,
                                    );
                                    final chequeDateField = TextFormField(
                                      key: const Key('inv_pay_cheque_date_field'),
                                      controller: _chequeDateCtrl,
                                      decoration: InputDecoration(
                                        labelText: 'Cheque Date (${FormatService.datePlaceholder})',
                                        hintText: FormatService.datePlaceholder,
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    );
                                    if (box.maxWidth < 360) {
                                      return Column(
                                        children: [
                                          ifscField,
                                          const SizedBox(height: 8),
                                          chequeNoField,
                                          const SizedBox(height: 8),
                                          chequeDateField,
                                        ],
                                      );
                                    }
                                    return Row(
                                      children: [
                                        Expanded(child: ifscField),
                                        const SizedBox(width: 8),
                                        Expanded(child: chequeNoField),
                                        const SizedBox(width: 8),
                                        Expanded(child: chequeDateField),
                                      ],
                                    );
                                  }
                                  final refField = Expanded(
                                    child: TextFormField(
                                      key: const Key('inv_pay_ref_field'),
                                      controller: _refNoCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Reference / UTR Number',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  );
                                  if (box.maxWidth < 310) {
                                    return Column(
                                      children: [
                                        ifscField,
                                        const SizedBox(height: 8),
                                        TextFormField(
                                          key: const Key('inv_pay_ref_field'),
                                          controller: _refNoCtrl,
                                          decoration: const InputDecoration(
                                            labelText: 'Reference / UTR Number',
                                            border: OutlineInputBorder(),
                                            isDense: true,
                                          ),
                                        ),
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(child: ifscField),
                                      const SizedBox(width: 8),
                                      refField,
                                    ],
                                  );
                                },
                              ),
                            ],
                            const SizedBox(height: 10),
                            if ((widget.invoice['remarks'] ?? '').toString().trim().isNotEmpty) ...[
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Theme.of(context).dividerColor),
                                ),
                                child: RemarkDisplayWidget(
                                  remarks: widget.invoice['remarks'],
                                  label: 'Existing Invoice Remark',
                                  dense: true,
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                            TextFormField(
                              key: const Key('inv_pay_remarks_field'),
                              controller: _remarksCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'New Payment Remark (Optional)',
                                hintText: 'Add remark for this payment (appended point-wise)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),

                            if (_paymentHistory.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              const Text(
                                'Recorded Payments History',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const SizedBox(height: 6),
                              ..._paymentHistory.map((p) {
                                final pAmt = (p['amount'] as num?)?.toDouble() ?? 0.0;
                                final pDisc = (p['discount_amount'] as num?)?.toDouble() ?? 0.0;
                                final bulk = (p['bulk_payment_ref'] ?? '').toString();
                                final isOpenAlloc = (p['target'] == 'opening_balance') || (p['invoice_type'] == 'opening_balance');
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 4),
                                  child: ListTile(
                                    dense: true,
                                    title: Text(
                                      '${isOpenAlloc ? '[Opening Balance] ' : ''}${FormatService.currencySymbol}${pAmt.toStringAsFixed(2)}${pDisc > 0 ? ' + Disc ${FormatService.currencySymbol}${pDisc.toStringAsFixed(2)}' : ''} • ${p['payment_mode'] ?? ''} (${p['payment_account'] ?? 'N/A'})',
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Date: ${p['payment_date'] ?? ''}${bulk.isNotEmpty ? ' • Bulk Ref: $bulk' : ''}',
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        RemarkDisplayWidget(remarks: p['remarks'], dense: true),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: _saving ? null : () => Navigator.pop(context, false),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          key: const Key('inv_pay_submit_btn'),
                          onPressed: _saving ? null : _submit,
                          icon: _saving
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.check_circle_outline),
                          label: const Text('Save Payment'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: widget.isPurchase ? Colors.teal.shade700 : Colors.green.shade700,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _kvRow(String label, String val, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              val,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                fontWeight: bold ? FontWeight.bold : FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      );
}
