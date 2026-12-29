import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../screens/gst_invoice_screen.dart';
import '../screens/purchase_invoice_screen.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import 'app_standard_dropdown.dart';
import 'contextual_lookup_dropdown.dart';
import 'form_validation_helper.dart';
import 'payment_splits_editor.dart';
import 'remark_display.dart';

/// Dedicated Bulk Payment dialog for:
/// - Billing & Operations -> Purchases -> Purchase Invoices -> Bulk Payment (by Vendor)
/// - Billing & Operations -> Sales -> Sales Invoices -> Bulk Payment (by Client)
///
/// Features:
/// - Vendor / Client selector scoped to active company
/// - Displays ONLY Unpaid and Partially Paid invoices sorted oldest-first
/// - Auto-allocates Total Payment & Total Discount oldest-first (Scenarios A, B, C)
/// - Supports manual per-invoice payment overrides with clamping & total sync (Scenario D)
/// - Submits atomically with idempotency key to create separate per-invoice payment + Daily Ledger records
/// - Displays & prints a Bulk Payment Allocation Receipt and refreshes eligible invoices on completion
class BulkPaymentDialog extends StatefulWidget {
  final bool isPurchase;
  final int? initialPartyId;
  final VoidCallback? onCompleted;

  const BulkPaymentDialog({
    super.key,
    required this.isPurchase,
    this.initialPartyId,
    this.onCompleted,
  });

  @override
  State<BulkPaymentDialog> createState() => _BulkPaymentDialogState();
}

class _BulkPaymentDialogState extends State<BulkPaymentDialog> {
  final _coordinator = FormValidationCoordinator();
  final _totalPayCtrl = TextEditingController();
  final _totalDiscCtrl = TextEditingController();
  final _refNoCtrl = TextEditingController();
  final _upiIdCtrl = TextEditingController();
  final _chequeNoCtrl = TextEditingController();
  final _chequeDateCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcNoCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();

  DateTime _paymentDate = DateTime.now();
  String? _selectedPaymentAccount;
  String? _selectedPaymentMode;

  List<dynamic> _parties = [];
  int? _selectedPartyId;
  String _selectedPartyName = '';
  Map<String, dynamic> _selectedPartyObj = {};
  Map<String, dynamic>? _partyPeriodBalance;

  List<Map<String, dynamic>> _eligibleInvoices = [];
  Set<int> _selectedInvoiceIds = {};
  final Map<int, double> _invAllocatedPay = {};
  final Map<int, double> _invAllocatedDisc = {};

  List<dynamic> _paymentAccounts = [];
  List<dynamic> _paymentModes = [];
  List<Map<String, String>> _savedBanks = [];
  List<Map<String, String>> _savedUpis = [];

  bool _loadingParties = true;
  bool _loadingInvoices = false;
  bool _showHistory = false;
  bool _loadingHistory = false;
  List<Map<String, dynamic>> _bulkHistory = [];
  bool _saving = false;
  bool _isInternalSync = false;
  bool _useMultiSplits = false;
  final List<PaymentSplitEntry> _splitEntries = [];
  double _globalTargetPay = 0.0;
  String? _errorMessage;
  String? _idempotencyKey;
  Map<String, dynamic>? _receiptResult;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    for (final s in _splitEntries) {
      s.dispose();
    }
    _totalPayCtrl.dispose();
    _totalDiscCtrl.dispose();
    _refNoCtrl.dispose();
    _upiIdCtrl.dispose();
    _chequeNoCtrl.dispose();
    _chequeDateCtrl.dispose();
    _bankNameCtrl.dispose();
    _bankAcNoCtrl.dispose();
    _bankIfscCtrl.dispose();
    _remarksCtrl.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime d) => FormatService.formatDate(d);

  String _isoDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _init() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final parties = widget.isPurchase ? await api.getVendors() : await api.getClients();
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

      if (!mounted) return;
      setState(() {
        _parties = parties;
        _paymentAccounts = combinedAccs;
        _paymentModes = pModes;
        final defAcc = TransactionService.pickDefaultAccount(_paymentAccounts);
        _selectedPaymentAccount = defAcc?['name']?.toString().trim().isNotEmpty == true
            ? defAcc!['name'].toString().trim()
            : (_paymentAccounts.isNotEmpty ? _paymentAccounts.first['name']?.toString() : 'Petty Cash');
        _selectedPaymentMode = _paymentModes.isNotEmpty
            ? _paymentModes.first['name']?.toString()
            : 'Cash';
        _loadingParties = false;
      });
      _syncCompanyAccountFields();

      if (widget.initialPartyId != null) {
        await _selectParty(widget.initialPartyId);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingParties = false;
          _errorMessage = 'Failed to load data: ${e.toString().replaceAll('Exception:', '').trim()}';
        });
      }
    }
  }

  void _extractPartyBankAndUpi(Map<String, dynamic> party) {
    _savedBanks = [];
    _savedUpis = [];
    if (widget.isPurchase) {
      try {
        final rb = party['bank_accounts'];
        if (rb != null && rb.toString().trim().isNotEmpty) {
          final dec = rb is String ? jsonDecode(rb) : rb;
          if (dec is List) {
            _savedBanks = dec
                .whereType<Map>()
                .map((b) => b.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())))
                .toList();
          }
        }
      } catch (_) {}
      try {
        final ru = party['upi_ids'];
        if (ru != null && ru.toString().trim().isNotEmpty) {
          final dec = ru is String ? jsonDecode(ru) : ru;
          if (dec is List) {
            _savedUpis = dec
                .whereType<Map>()
                .map((u) => u.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())))
                .where((u) => (u['upi_id'] ?? '').trim().isNotEmpty)
                .toList();
          }
        }
      } catch (_) {}
      _bankNameCtrl.text = _savedBanks.firstOrNull?['bank_name'] ?? '';
      _bankAcNoCtrl.text = _savedBanks.firstOrNull?['ac_no'] ?? '';
      _bankIfscCtrl.text = _savedBanks.firstOrNull?['ifsc'] ?? '';
      _upiIdCtrl.text = _savedUpis.firstOrNull?['upi_id'] ?? '';
    } else {
      _syncCompanyAccountFields();
    }
  }

  void _syncCompanyAccountFields() {
    if (widget.isPurchase) return;
    for (final a in _paymentAccounts) {
      if ((a['name'] ?? '').toString().trim().toLowerCase() ==
          (_selectedPaymentAccount ?? '').trim().toLowerCase()) {
        try {
          final extraRaw = a['extra_data'];
          final d = extraRaw is Map
              ? Map<String, dynamic>.from(extraRaw)
              : (extraRaw != null && extraRaw.toString().trim().isNotEmpty
                  ? Map<String, dynamic>.from(jsonDecode(extraRaw.toString()) as Map)
                  : <String, dynamic>{});
          _bankNameCtrl.text = (d['bank_name'] ?? '').toString();
          _bankAcNoCtrl.text = (d['account_number'] ?? '').toString();
          _bankIfscCtrl.text = (d['ifsc'] ?? '').toString();
          final u = (d['upi_id'] ?? '').toString().trim();
          if (u.isNotEmpty) _upiIdCtrl.text = u;
        } catch (_) {}
        break;
      }
    }
  }

  void _clearPaymentEntryInputs() {
    _totalPayCtrl.clear();
    _totalDiscCtrl.clear();
    _remarksCtrl.clear();
    _refNoCtrl.clear();
    _chequeNoCtrl.clear();
    _chequeDateCtrl.clear();
    _globalTargetPay = 0.0;
    _idempotencyKey = null;
    _errorMessage = null;
  }

  Future<void> _selectParty(int? partyId) async {
    if (partyId == null) {
      setState(() {
        _selectedPartyId = null;
        _selectedPartyName = '';
        _partyPeriodBalance = null;
        _eligibleInvoices = [];
        _invAllocatedPay.clear();
        _invAllocatedDisc.clear();
        _clearPaymentEntryInputs();
      });
      return;
    }

    setState(() {
      _selectedPartyId = partyId;
      _partyPeriodBalance = null;
      _loadingInvoices = true;
      _errorMessage = null;
      _globalTargetPay = 0.0;
      _idempotencyKey = null;
    });

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final res = widget.isPurchase
          ? await api.getVendorEligiblePurchaseInvoices(partyId)
          : await api.getClientEligibleGstInvoices(partyId);

      const blockedStatuses = {
        'paid',
        'cancelled',
        'void',
        'reversed',
        'deleted',
        'draft',
        'failed',
        'failed-save',
        'error',
        'invalid',
        'rejected',
        'pending',
      };
      final List<Map<String, dynamic>> rawInvs = ((res['invoices'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((inv) {
            final invNo = (inv['invoice_no'] ?? '').toString().trim();
            final st = (inv['status'] ?? '').toString().trim().toLowerCase();
            final bal = (inv['outstanding_balance'] as num?)?.toDouble() ?? 0.0;
            return invNo.isNotEmpty && !blockedStatuses.contains(st) && bal > 0.01;
          })
          .toList();

      rawInvs.sort((a, b) {
        final da = CalculationService.parseInvoiceDateForSort(a['invoice_date']?.toString());
        final db = CalculationService.parseInvoiceDateForSort(b['invoice_date']?.toString());
        final cmp = da.compareTo(db);
        if (cmp != 0) return cmp;
        return ((a['id'] as num?)?.toInt() ?? 0).compareTo((b['id'] as num?)?.toInt() ?? 0);
      });

      _invAllocatedPay.clear();
      _invAllocatedDisc.clear();
      _selectedInvoiceIds.clear();

      for (final inv in rawInvs) {
        final id = (inv['id'] as num).toInt();
        _selectedInvoiceIds.add(id); // Select all eligible invoices by default
        _invAllocatedPay[id] = 0.0;
        _invAllocatedDisc[id] = 0.0;
      }

      final partyObj = widget.isPurchase
          ? Map<String, dynamic>.from((res['vendor'] as Map?) ?? {})
          : Map<String, dynamic>.from((res['client'] as Map?) ?? {});
      final periodBal = (res['period_balance'] is Map)
          ? Map<String, dynamic>.from(res['period_balance'] as Map)
          : null;

      if (!mounted) return;
      setState(() {
        _eligibleInvoices = rawInvs;
        _selectedPartyName = (res['party_name'] ?? '').toString();
        _selectedPartyObj = partyObj;
        _partyPeriodBalance = periodBal;
        _totalPayCtrl.text = '';
        _totalDiscCtrl.text = '';
        _loadingInvoices = false;
      });
      _extractPartyBankAndUpi(_selectedPartyObj);
      if (_showHistory) {
        await _loadBulkHistory();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingInvoices = false;
          _errorMessage = e.toString().replaceAll('Exception:', '').trim();
        });
      }
    }
  }

  void _reallocateOldestFirst() {
    if (_isInternalSync) return;
    _isInternalSync = true;
    try {
      final totalPay = (double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0).clamp(0.0, double.infinity);
      final totalDisc = (double.tryParse(_totalDiscCtrl.text.trim()) ?? 0.0).clamp(0.0, double.infinity);
      _globalTargetPay = totalPay;

      final selectedInvoices = <Map<String, dynamic>>[];
      for (final inv in _eligibleInvoices) {
        final id = (inv['id'] as num).toInt();
        if (_selectedInvoiceIds.contains(id)) {
          selectedInvoices.add(inv);
        } else {
          // Deselected invoices must never receive payment or discount allocation
          _invAllocatedPay[id] = 0.0;
          _invAllocatedDisc[id] = 0.0;
        }
      }

      final balances = selectedInvoices
          .map((inv) => (inv['outstanding_balance'] as num?)?.toDouble() ?? 0.0)
          .toList();
      final allocs = CalculationService.allocateOldestFirst(
        outstandingBalances: balances,
        totalPayment: _globalTargetPay,
        totalDiscount: totalDisc,
      );
      int allocPayPaise = 0;
      int outPaise = 0;
      for (int i = 0; i < selectedInvoices.length; i++) {
        final id = (selectedInvoices[i]['id'] as num).toInt();
        final p = allocs[i]['payment'] ?? 0.0;
        final d = allocs[i]['discount'] ?? 0.0;
        _invAllocatedPay[id] = p;
        _invAllocatedDisc[id] = d;
        allocPayPaise += CalculationService.toPaise(p);
        outPaise += CalculationService.toPaise(balances[i] < 0 ? 0.0 : balances[i]);
      }
      final payPaise = CalculationService.toPaise(totalPay);
      final discPaise = CalculationService.toPaise(totalDisc);
      final remAfterPayPaise = (outPaise - allocPayPaise).clamp(0, outPaise);
      if (selectedInvoices.isNotEmpty && payPaise > outPaise) {
        _errorMessage =
            'Overall Payment Amount (${FormatService.currencySymbol}${totalPay.toStringAsFixed(2)}) exceeds Total Balance (${FormatService.currencySymbol}${CalculationService.fromPaise(outPaise).toStringAsFixed(2)}).';
      } else if (selectedInvoices.isNotEmpty && discPaise > 0 && remAfterPayPaise <= 0) {
        _errorMessage =
            'All selected invoices are already fully paid after payment allocation. Discount cannot be applied.';
      } else if (selectedInvoices.isNotEmpty && discPaise > remAfterPayPaise) {
        _errorMessage =
            'Total Discount (${FormatService.currencySymbol}${totalDisc.toStringAsFixed(2)}) exceeds remaining balance after payment (${FormatService.currencySymbol}${CalculationService.fromPaise(remAfterPayPaise).toStringAsFixed(2)}).';
      } else {
        _errorMessage = null;
      }
    } finally {
      _isInternalSync = false;
    }
  }

  void _toggleInvoiceSelection(int invId, bool selected) {
    setState(() {
      if (selected) {
        _selectedInvoiceIds.add(invId);
      } else {
        _selectedInvoiceIds.remove(invId);
        _invAllocatedPay[invId] = 0.0;
        _invAllocatedDisc[invId] = 0.0;
      }
      _reallocateOldestFirst();
    });
  }

  void _selectAllInvoices(bool selectAll) {
    setState(() {
      _selectedInvoiceIds.clear();
      for (final inv in _eligibleInvoices) {
        final id = (inv['id'] as num).toInt();
        if (selectAll) {
          _selectedInvoiceIds.add(id);
        } else {
          _invAllocatedPay[id] = 0.0;
          _invAllocatedDisc[id] = 0.0;
        }
      }
      _reallocateOldestFirst();
    });
  }

  Future<void> _loadBulkHistory() async {
    if (!mounted) return;
    setState(() => _loadingHistory = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final rows = widget.isPurchase
          ? await api.getPurchaseBulkPayments(vendorId: _selectedPartyId)
          : await api.getGstBulkPayments(clientId: _selectedPartyId);
      if (mounted) {
        setState(() {
          _bulkHistory = rows;
          _loadingHistory = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _onDiscountChanged() {
    _reallocateOldestFirst();
    setState(() {});
  }

  Iterable<Map<String, dynamic>> get _selectedInvoices =>
      _eligibleInvoices.where((inv) => _selectedInvoiceIds.contains((inv['id'] as num).toInt()));

  double get _sumGrandTotal => CalculationService.roundStockQuantity(
      _selectedInvoices.fold(
          0.0, (s, inv) => s + ((inv['grand_total'] as num?)?.toDouble() ?? 0.0)),
      decimals: 2);

  double get _sumPrevPaid => CalculationService.roundStockQuantity(
      _selectedInvoices.fold(
          0.0, (s, inv) => s + ((inv['previous_paid'] as num?)?.toDouble() ?? 0.0)),
      decimals: 2);

  double get _sumExistingDisc => CalculationService.roundStockQuantity(
      _selectedInvoices.fold(
          0.0,
          (s, inv) =>
              s +
              (((inv['existing_discount'] ?? inv['discount']) as num?)?.toDouble() ?? 0.0)),
      decimals: 2);

  double get _sumOutstanding => CalculationService.roundStockQuantity(
      _selectedInvoices.fold(
          0.0, (s, inv) => s + ((inv['outstanding_balance'] as num?)?.toDouble() ?? 0.0)),
      decimals: 2);

  double get _sumAllocatedDiscounts {
    double sum = 0.0;
    for (final inv in _selectedInvoices) {
      final id = (inv['id'] as num).toInt();
      sum += _invAllocatedDisc[id] ?? 0.0;
    }
    return CalculationService.roundStockQuantity(sum, decimals: 2);
  }

  double get _sumAllocatedPayments {
    double sum = 0.0;
    for (final inv in _selectedInvoices) {
      final id = (inv['id'] as num).toInt();
      sum += _invAllocatedPay[id] ?? 0.0;
    }
    return CalculationService.roundStockQuantity(sum, decimals: 2);
  }

  String _composeModeBankSummary(String modeClass) {
    switch (modeClass) {
      case 'cash':
        return '';
      case 'upi':
        return [
          if (_upiIdCtrl.text.trim().isNotEmpty) 'UPI ID: ${_upiIdCtrl.text.trim()}',
          if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
        ].join(' | ');
      case 'cheque':
        return [
          if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank: ${_bankNameCtrl.text.trim()}',
          if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C: ${_bankAcNoCtrl.text.trim()}',
          if (_chequeNoCtrl.text.trim().isNotEmpty) 'Cheque No: ${_chequeNoCtrl.text.trim()}',
          if (_chequeDateCtrl.text.trim().isNotEmpty) 'Cheque Date: ${_chequeDateCtrl.text.trim()}',
        ].join(' | ');
      default:
        return [
          if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank: ${_bankNameCtrl.text.trim()}',
          if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C: ${_bankAcNoCtrl.text.trim()}',
          if (_bankIfscCtrl.text.trim().isNotEmpty) 'IFSC: ${_bankIfscCtrl.text.trim()}',
          if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
        ].join(' | ');
    }
  }

  Future<void> _editInvoice(int invoiceId) async {
    if (_saving) return;
    final api = Provider.of<ApiService>(context, listen: false);
    if (widget.isPurchase) {
      List<dynamic> purchases = [];
      List<dynamic> products = [];
      List<dynamic> vendors = [];
      try {
        purchases = await api.getRawMaterials();
      } catch (_) {}
      try {
        products = await api.getProducts();
      } catch (_) {}
      try {
        vendors = await api.getVendors();
      } catch (_) {}
      if (!mounted) return;
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 950, maxHeight: 780),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: PurchaseInvoiceFormDialog(
                purchases: purchases,
                products: products,
                vendors: vendors,
                editInvoiceId: invoiceId,
                onSaved: () {
                  widget.onCompleted?.call();
                },
                onCancel: () => Navigator.pop(ctx, false),
              ),
            ),
          ),
        ),
      );
    } else {
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 950, maxHeight: 750),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: GstInvoiceFormTab(
                editInvoiceId: invoiceId,
                onSaved: () {
                  widget.onCompleted?.call();
                },
                onCancel: () => Navigator.pop(ctx, false),
              ),
            ),
          ),
        ),
      );
    }
    if (mounted && _selectedPartyId != null) {
      await _selectParty(_selectedPartyId);
    }
  }

  Future<void> _submitBulkPayment() async {
    if (_saving) return;
    if (!await _coordinator.validateAndFocus()) return;
    if (_selectedPartyId == null || _eligibleInvoices.isEmpty) return;
    if (_selectedInvoiceIds.isEmpty) {
      setState(() => _errorMessage = 'Please select at least one invoice to include in this Bulk Payment.');
      return;
    }

    final allocations = <Map<String, dynamic>>[];
    double allocatedCashSum = 0.0;
    double allocatedDiscSum = 0.0;
    for (final inv in _selectedInvoices) {
      final id = (inv['id'] as num).toInt();
      final outBal = (inv['outstanding_balance'] as num?)?.toDouble() ?? 0.0;
      final p = _invAllocatedPay[id] ?? 0.0;
      final d = _invAllocatedDisc[id] ?? 0.0;
      if (p < 0 || d < 0) {
        setState(() => _errorMessage = 'Payment and discount cannot be negative.');
        return;
      }
      if (d > outBal + 0.01) {
        setState(() => _errorMessage =
            'Discount (${FormatService.currencySymbol}${d.toStringAsFixed(2)}) exceeds outstanding balance on ${inv['invoice_no']} (${FormatService.currencySymbol}${outBal.toStringAsFixed(2)}).');
        return;
      }
      final afterDisc = (outBal - d).clamp(0.0, double.infinity);
      if (p > afterDisc + 0.01) {
        setState(() => _errorMessage =
            'Payment (${FormatService.currencySymbol}${p.toStringAsFixed(2)}) exceeds post-discount balance on ${inv['invoice_no']} (${FormatService.currencySymbol}${afterDisc.toStringAsFixed(2)}).');
        return;
      }
      if (p > 0 || d > 0) {
        allocations.add({
          'invoice_id': id,
          'amount': CalculationService.roundStockQuantity(p, decimals: 2),
          'discount_amount': CalculationService.roundStockQuantity(d, decimals: 2),
        });
        allocatedCashSum += p;
        allocatedDiscSum += d;
      }
    }

    final totalEnteredPay = double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0;
    final totalEnteredDisc = double.tryParse(_totalDiscCtrl.text.trim()) ?? 0.0;
    final enteredPayP = CalculationService.toPaise(totalEnteredPay);
    final enteredDiscP = CalculationService.toPaise(totalEnteredDisc);
    final outTotalP = CalculationService.toPaise(_sumOutstanding);
    final remAfterEnteredPayP =
        (outTotalP - (enteredPayP < outTotalP ? enteredPayP : outTotalP)).clamp(0, outTotalP);
    if (enteredPayP > outTotalP) {
      setState(() => _errorMessage =
          'Overall Payment Amount (${FormatService.currencySymbol}${totalEnteredPay.toStringAsFixed(2)}) exceeds Total Balance (${FormatService.currencySymbol}${_sumOutstanding.toStringAsFixed(2)}).');
      return;
    }
    if (enteredDiscP > 0 && remAfterEnteredPayP <= 0) {
      setState(() => _errorMessage =
          'All selected invoices are already fully paid after payment allocation. Discount cannot be applied.');
      return;
    }
    if (enteredDiscP > remAfterEnteredPayP) {
      setState(() => _errorMessage =
          'Total Discount (${FormatService.currencySymbol}${totalEnteredDisc.toStringAsFixed(2)}) exceeds remaining balance after payment (${FormatService.currencySymbol}${CalculationService.fromPaise(remAfterEnteredPayP).toStringAsFixed(2)}).');
      return;
    }

    if (allocatedDiscSum > _sumOutstanding + 0.01) {
      setState(() => _errorMessage =
          'Total New Discount (${FormatService.currencySymbol}${allocatedDiscSum.toStringAsFixed(2)}) exceeds Total Balance (${FormatService.currencySymbol}${_sumOutstanding.toStringAsFixed(2)}).');
      return;
    }
    final maxAfterDisc = (_sumOutstanding - allocatedDiscSum).clamp(0.0, double.infinity);
    if (allocatedCashSum > maxAfterDisc + 0.01) {
      setState(() => _errorMessage =
          'Total New Payment (${FormatService.currencySymbol}${allocatedCashSum.toStringAsFixed(2)}) exceeds remaining payable balance after discount (${FormatService.currencySymbol}${maxAfterDisc.toStringAsFixed(2)}).');
      return;
    }

    if (allocations.isEmpty || (allocatedCashSum <= 0 && allocatedDiscSum <= 0)) {
      setState(() => _errorMessage = 'Please allocate a payment or discount amount to at least one invoice.');
      return;
    }
    if (allocatedCashSum > 0 && !_useMultiSplits && (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty)) {
      setState(() => _errorMessage = 'Please select a Payment Account.');
      return;
    }

    List<Map<String, dynamic>>? splitsPayload;
    if (allocatedCashSum > 0 && _useMultiSplits) {
      final splitErr = PaymentSplitsHelper.validate(_splitEntries, expectedTotal: allocatedCashSum);
      if (splitErr != null) {
        setState(() => _errorMessage = splitErr);
        return;
      }
      splitsPayload = PaymentSplitsHelper.toPayloadList(_splitEntries);
    }

    int? accId = (splitsPayload != null && splitsPayload.isNotEmpty)
        ? (splitsPayload.first['payment_account_id'] as int?)
        : null;
    final String? effAccName = (splitsPayload != null && splitsPayload.isNotEmpty)
        ? splitsPayload.first['payment_account']?.toString()
        : _selectedPaymentAccount;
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
    _idempotencyKey ??=
        'blk_${widget.isPurchase ? 'p' : 's'}_${_selectedPartyId}_${DateTime.now().microsecondsSinceEpoch}';

    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final payload = <String, dynamic>{
        if (widget.isPurchase) 'vendor_id': _selectedPartyId else 'client_id': _selectedPartyId,
        'total_payment_amount': CalculationService.roundStockQuantity(allocatedCashSum, decimals: 2),
        'total_discount': CalculationService.roundStockQuantity(allocatedDiscSum, decimals: 2),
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
        'allocations': allocations,
        'idempotency_key': _idempotencyKey,
      };

      final res = widget.isPurchase
          ? await api.bulkPayPurchaseInvoices(payload, idempotencyKey: _idempotencyKey)
          : await api.bulkPayGstInvoices(payload, idempotencyKey: _idempotencyKey);

      widget.onCompleted?.call();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _receiptResult = res;
        _idempotencyKey = null;
      });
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

  Future<void> _printBulkReceipt(Map<String, dynamic> receipt) async {
    final doc = pw.Document();
    final payments = ((receipt['payments'] as List?) ?? []).cast<Map>();
    final invoices = ((receipt['invoices'] as List?) ?? []).cast<Map>();
    final invStatusById = {
      for (final i in invoices) i['id']: i['status'] ?? 'Partial',
    };

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              widget.isPurchase ? 'VENDOR BULK PAYMENT RECEIPT' : 'CLIENT BULK RECEIPT SUMMARY',
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900),
            ),
            pw.SizedBox(height: 6),
            pw.Text('Bulk Ref: ${receipt['bulk_payment_ref'] ?? ''}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text('${widget.isPurchase ? 'Vendor' : 'Client'}: ${receipt['party_name'] ?? ''}'),
            pw.Text('Date: ${receipt['payment_date'] ?? ''} | Account: ${receipt['payment_account'] ?? '-'} (${receipt['payment_mode'] ?? '-'})'),
            pw.SizedBox(height: 12),
            pw.Table.fromTextArray(
              headers: [
                'Invoice No',
                'Inv Date',
                'Orig Amt',
                'Prev Paid',
                'Paid Now',
                'Discount',
                'Rem Bal',
                'Remark',
              ],
              data: payments.map((p) {
                final invId = p['invoice_id'];
                final invObj = invoices.firstWhere(
                  (i) => i['id'] == invId,
                  orElse: () => <dynamic, dynamic>{},
                );
                return [
                  (p['invoice_no'] ?? '#$invId').toString(),
                  (invObj['invoice_date'] ?? '-').toString(),
                  ((invObj['grand_total'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                  ((invObj['previous_payment'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                  ((p['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                  ((p['discount_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                  ((invObj['balance_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
                  (invObj['invoice_remark'] ?? p['remarks'] ?? '').toString(),
                ];
              }).toList(),
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              'Total Allocated Payment: ${FormatService.pdfCurrencySymbol} ${((receipt['total_allocated_payment'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'Total Allocated Discount: ${FormatService.pdfCurrencySymbol} ${((receipt['total_allocated_discount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}',
            ),
          ],
        ),
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => doc.save(), name: 'BulkPayment_${receipt['bulk_payment_ref'] ?? 'Receipt'}');
  }

  Widget _buildReceiptView(Map<String, dynamic> receipt) {
    final payments = ((receipt['payments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final invoices = ((receipt['invoices'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final invMap = {for (final i in invoices) i['id']: i};

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: Colors.green.shade100,
                child: Icon(Icons.check_circle, color: Colors.green.shade800),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Bulk Payment Recorded', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    Text(
                      'Ref: ${receipt['bulk_payment_ref'] ?? ''} • ${receipt['party_name'] ?? ''}',
                      style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                    ),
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
          Expanded(
            child: ListView.builder(
              itemCount: payments.length,
              itemBuilder: (_, idx) {
                final p = payments[idx];
                final inv = invMap[p['invoice_id']] ?? <String, dynamic>{};
                final amt = (p['amount'] as num?)?.toDouble() ?? 0.0;
                final disc = (p['discount_amount'] as num?)?.toDouble() ?? 0.0;
                final origAmt = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
                final prevPay = (inv['previous_payment'] as num?)?.toDouble() ?? 0.0;
                final remBal = (inv['balance_amount'] as num?)?.toDouble() ?? 0.0;
                final invDate = (inv['invoice_date'] ?? '-').toString();
                final remark = (inv['invoice_remark'] ?? p['remarks'] ?? '').toString().trim();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '${p['invoice_no'] ?? ''}  |  $invDate',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Chip(
                              label: Text('${inv['status'] ?? ''}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 14,
                          runSpacing: 4,
                          children: [
                            Text('Original: ${FormatService.currencySymbol}${origAmt.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                            Text('Previous Paid: ${FormatService.currencySymbol}${prevPay.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                            Text('Current Paid: ${FormatService.currencySymbol}${amt.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade800)),
                            Text('Discount Applied: ${FormatService.currencySymbol}${disc.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, color: Colors.deepPurple)),
                            Text('Remaining Balance: ${FormatService.currencySymbol}${remBal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                        if (remark.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          RemarkDisplayWidget(remarks: remark, dense: true),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _printBulkReceipt(receipt),
                  icon: const Icon(Icons.print),
                  label: const Text('Print Summary'),
                ),
                OutlinedButton.icon(
                  key: const Key('bulk_next_payment_btn'),
                  onPressed: () async {
                    final pid = _selectedPartyId;
                    setState(() {
                      _receiptResult = null;
                      _clearPaymentEntryInputs();
                    });
                    await _selectParty(pid);
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Next Payment'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700, foregroundColor: Colors.white),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920, maxHeight: 800),
        child: _receiptResult != null
            ? _buildReceiptView(_receiptResult!)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.account_balance_wallet_outlined,
                          color: widget.isPurchase ? Colors.teal.shade700 : Colors.green.shade700,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.isPurchase
                                ? 'Purchase Bulk Payment (Vendor)'
                                : 'Sales Bulk Payment (Client)',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                        ),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment<bool>(
                              value: false,
                              icon: Icon(Icons.payments_outlined, size: 16),
                              label: Text('Pay', style: TextStyle(fontSize: 12)),
                            ),
                            ButtonSegment<bool>(
                              value: true,
                              icon: Icon(Icons.history, size: 16),
                              label: Text('History', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                          selected: {_showHistory},
                          onSelectionChanged: (sel) {
                            final next = sel.first;
                            setState(() => _showHistory = next);
                            if (next) _loadBulkHistory();
                          },
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: _saving ? null : () => Navigator.pop(context, false),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: _showHistory
                        ? _buildBulkHistoryTab()
                        : _buildPayTabBody(),
                  ),
                  if (!_showHistory) ...[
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
                          key: const Key('bulk_submit_btn'),
                          onPressed: _saving ? null : _submitBulkPayment,
                          icon: _saving
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.check_circle_outline),
                          label: const Text('Submit Bulk Payment'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: widget.isPurchase ? Colors.teal.shade700 : Colors.green.shade700,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildPayTabBody() {
    if (_loadingParties) {
      return const Center(child: CircularProgressIndicator());
    }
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
    final company = Provider.of<CompanyProvider>(context);
    final canEditInvoice = widget.isPurchase
        ? (company.isSuperAdmin ||
            company.hasPermission('purchases.orders', 'edit') ||
            company.hasPermission('purchases.invoices', 'edit') ||
            company.hasPermission('purchases', 'update'))
        : (company.isSuperAdmin ||
            company.hasPermission('sales.invoices', 'edit') ||
            company.hasPermission('sales', 'update'));
    final totalEnteredPay = double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0;
    final allocatedDiscSum = _sumAllocatedDiscounts;
    final allocatedSum = _sumAllocatedPayments;
    final remainingAfterAll =
        CalculationService.roundStockQuantity((_sumOutstanding - allocatedDiscSum - allocatedSum).clamp(0.0, double.infinity), decimals: 2);
    final unallocated = CalculationService.roundStockQuantity(
        ((_globalTargetPay > totalEnteredPay ? _globalTargetPay : totalEnteredPay) - allocatedSum)
            .clamp(0.0, double.infinity),
        decimals: 2);

    return SingleChildScrollView(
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
                                      width: double.infinity,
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
                                  AppStandardDropdown<int?>(
                                    key: const Key('bulk_party_dropdown'),
                                    value: _parties.any((p) => (p['id'] as num?)?.toInt() == _selectedPartyId)
                                        ? _selectedPartyId
                                        : null,
                                    items: _parties
                                        .map((p) => (p['id'] as num?)?.toInt())
                                        .toList(),
                                    labelText: widget.isPurchase ? 'Select Vendor' : 'Select Client',
                                    hintText: widget.isPurchase ? 'Choose vendor' : 'Choose client',
                                    isRequired: true,
                                    enabled: !_saving,
                                    itemLabel: (id) {
                                      final p = _parties.firstWhere(
                                        (e) => (e['id'] as num?)?.toInt() == id,
                                        orElse: () => <String, dynamic>{},
                                      );
                                      return widget.isPurchase
                                          ? (p['name'] ?? 'Vendor #$id').toString()
                                          : (p['company_name'] ?? p['name_board'] ?? 'Client #$id').toString();
                                    },
                                    validator: (val) => val == null
                                        ? (widget.isPurchase ? 'Please select a vendor' : 'Please select a client')
                                        : null,
                                    onChanged: _saving ? null : (val) => _selectParty(val),
                                  ),
                                  const SizedBox(height: 12),

                                  if (!_loadingInvoices && _selectedPartyId != null && _partyPeriodBalance != null) ...[
                                    Builder(builder: (context) {
                                      final pb = _partyPeriodBalance!;
                                      final double openAmt = ((pb['opening_balance'] ?? pb['opening_amount']) as num? ?? 0).toDouble();
                                      final double openRem = (pb['opening_remaining'] as num? ?? openAmt).toDouble().clamp(0.0, double.infinity);
                                      final double closingBal = ((pb['closing_balance'] ?? pb['closing_amount']) as num? ?? 0).toDouble();
                                      final String periodName = (pb['period_name'] ?? '').toString().trim();
                                      final double invOutstandingSum = _eligibleInvoices.fold<double>(
                                        0.0,
                                        (s, i) => s + ((i['outstanding_balance'] as num?)?.toDouble() ?? 0.0),
                                      );
                                      return Container(
                                        key: const Key('bulk_party_period_balance_card'),
                                        width: double.infinity,
                                        margin: const EdgeInsets.only(bottom: 10),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: Colors.blueGrey.shade50,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: Colors.blueGrey.shade200),
                                        ),
                                        child: Wrap(
                                          spacing: 14,
                                          runSpacing: 4,
                                          children: [
                                            Text(
                                              'Account${periodName.isNotEmpty ? ' ($periodName)' : ''}:',
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                            ),
                                            Text(
                                              'Opening Due: ${FormatService.currencySymbol}${openRem.toStringAsFixed(2)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: openRem > 0.01 ? Colors.deepOrange.shade800 : Colors.grey.shade700,
                                              ),
                                            ),
                                            Text(
                                              'Unpaid Invoices: ${FormatService.currencySymbol}${invOutstandingSum.toStringAsFixed(2)}',
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                            ),
                                            Text(
                                              'Total Account ${widget.isPurchase ? 'Payable' : 'Outstanding'}: ${FormatService.currencySymbol}${closingBal.toStringAsFixed(2)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: widget.isPurchase ? Colors.teal.shade900 : Colors.indigo.shade900,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],

                                  if (_loadingInvoices)
                                    const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
                                  else if (_selectedPartyId != null && _eligibleInvoices.isEmpty)
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: Colors.teal.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: Colors.teal.shade200),
                                      ),
                                      child: Text(
                                        () {
                                          final openRem = ((_partyPeriodBalance?['opening_remaining'] ?? _partyPeriodBalance?['opening_balance']) as num? ?? 0).toDouble();
                                          if (openRem > 0.01) {
                                            return 'No unpaid or partially paid invoices found for $_selectedPartyName. Remaining Opening Balance of ${FormatService.currencySymbol}${openRem.toStringAsFixed(2)} can be settled from Account Ledger or upon creating an invoice.';
                                          }
                                          return 'No unpaid or partially paid invoices found for $_selectedPartyName.';
                                        }(),
                                        style: const TextStyle(fontWeight: FontWeight.w600),
                                      ),
                                    )
                                  else if (_eligibleInvoices.isNotEmpty) ...[
                                    // 1. Overall Payment Amount, Total Discount & Related Payment Fields
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextFormField(
                                            key: const Key('bulk_total_payment_field'),
                                            controller: _totalPayCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                            decoration: appInputDecoration(
                                              label: 'Overall Payment Amount (${FormatService.currencySymbol})',
                                              required: true,
                                              hintText: 'Enter total payment',
                                            ),
                                            validator: (v) {
                                              final pay = double.tryParse((v ?? '').trim()) ?? 0.0;
                                              final disc = double.tryParse(_totalDiscCtrl.text.trim()) ?? 0.0;
                                              if ((v ?? '').trim().isNotEmpty && double.tryParse(v!.trim()) == null) {
                                                return 'Enter a valid amount';
                                              }
                                              if (pay < 0) return 'Payment cannot be negative';
                                              if (pay == 0 && disc <= 0) {
                                                return 'Enter payment amount or discount';
                                              }
                                              return null;
                                            },
                                            onChanged: (_) {
                                              _errorMessage = null;
                                              _reallocateOldestFirst();
                                              setState(() {});
                                            },
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: TextFormField(
                                            key: const Key('bulk_total_discount_field'),
                                            controller: _totalDiscCtrl,
                                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                            decoration: appInputDecoration(
                                              label: 'Total Discount (${FormatService.currencySymbol})',
                                              required: false,
                                              hintText: 'Enter discount',
                                            ),
                                            validator: (v) => AppValidators.numberField(
                                              v,
                                              'Total Discount',
                                              required: false,
                                              allowZero: true,
                                            ),
                                            onChanged: (_) {
                                              _errorMessage = null;
                                              _onDiscountChanged();
                                            },
                                          ),
                                        ),
                                        const SizedBox(width: 10),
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
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: ContextualLookupDropdown(
                                            key: const Key('bulk_pay_account_dropdown'),
                                            value: accNames.contains(_selectedPaymentAccount) ? _selectedPaymentAccount : null,
                                            items: accNames,
                                            lookupCategory: 'Payment Account',
                                            labelText: 'Payment Account',
                                            isRequired: true,
                                            hintText: 'Select account',
                                            isDense: true,
                                            validator: (v) {
                                              final cashPay = _sumAllocatedPayments > 0
                                                  ? _sumAllocatedPayments
                                                  : (double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0);
                                              if (cashPay > 0 && !_useMultiSplits && (v == null || v.trim().isEmpty)) {
                                                return 'Please select Payment Account';
                                              }
                                              return null;
                                            },
                                            onChanged: (v) => setState(() {
                                              _errorMessage = null;
                                              _selectedPaymentAccount = v;
                                              _syncCompanyAccountFields();
                                            }),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: ContextualLookupDropdown(
                                            key: const Key('bulk_pay_mode_dropdown'),
                                            value: modeNames.contains(_selectedPaymentMode) ? _selectedPaymentMode : null,
                                            items: modeNames,
                                            lookupCategory: 'Payment Mode',
                                            labelText: 'Payment Mode',
                                            isRequired: true,
                                            hintText: 'Select mode',
                                            isDense: true,
                                            validator: (v) {
                                              final cashPay = _sumAllocatedPayments > 0
                                                  ? _sumAllocatedPayments
                                                  : (double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0);
                                              if (cashPay > 0 && !_useMultiSplits && (v == null || v.trim().isEmpty)) {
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
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: TextButton.icon(
                                        key: const Key('bulk_enable_splits_btn'),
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
                                              final accMaps = _paymentAccounts
                                                  .whereType<Map>()
                                                  .map((e) => Map<String, dynamic>.from(e))
                                                  .toList();
                                              int? defId;
                                              for (final a in accMaps) {
                                                if ((a['name'] ?? '').toString().trim().toLowerCase() ==
                                                    (_selectedPaymentAccount ?? '').trim().toLowerCase()) {
                                                  defId = (a['id'] as num?)?.toInt();
                                                  break;
                                                }
                                              }
                                              final double curAmt = _sumAllocatedPayments > 0
                                                  ? _sumAllocatedPayments
                                                  : (double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0);
                                              _splitEntries.add(
                                                PaymentSplitEntry(
                                                  paymentAccountId: defId,
                                                  paymentAccountName: _selectedPaymentAccount,
                                                  paymentMode: _selectedPaymentMode,
                                                  initialAmount: curAmt > 0 ? curAmt.toStringAsFixed(2) : '',
                                                ),
                                              );
                                              if (accMaps.length > 1) {
                                                final second = accMaps.firstWhere(
                                                  (a) => (a['id'] as num?)?.toInt() != defId,
                                                  orElse: () => accMaps.first,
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
                                        keyPrefix: 'bulk_pay_splits',
                                        entries: _splitEntries,
                                        accounts: _paymentAccounts
                                            .whereType<Map>()
                                            .map((e) => Map<String, dynamic>.from(e))
                                            .toList(),
                                        paymentModes: modeNames,
                                        expectedTotal: _sumAllocatedPayments > 0
                                            ? _sumAllocatedPayments
                                            : ((double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0) > 0
                                                ? double.tryParse(_totalPayCtrl.text.trim())
                                                : null),
                                        showReference: true,
                                        title: 'Split Payment Accounts & Amounts',
                                        onChanged: () {
                                          final tot = PaymentSplitsHelper.totalAmount(_splitEntries);
                                          if (tot > 0 && (double.tryParse(_totalPayCtrl.text.trim()) ?? 0.0) <= 0) {
                                            _totalPayCtrl.text = tot.toStringAsFixed(2);
                                            _reallocateOldestFirst();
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
                                          setState(() => _splitEntries.removeAt(idx).dispose());
                                        },
                                      ),
                                    ],
                                    const SizedBox(height: 10),
                                    if (modeClass == 'cash')
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: Colors.grey.shade100,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: Colors.grey.shade300),
                                        ),
                                        child: const Text(
                                          'Cash Payment Mode — no bank/UPI/cheque fields needed.',
                                          style: TextStyle(fontSize: 12, color: Colors.black54),
                                        ),
                                      )
                                    else if (modeClass == 'upi')
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextFormField(
                                              key: const Key('bulk_upi_id_field'),
                                              controller: _upiIdCtrl,
                                              decoration: const InputDecoration(labelText: 'UPI ID', border: OutlineInputBorder(), isDense: true),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextFormField(
                                              key: const Key('bulk_ref_no_field'),
                                              controller: _refNoCtrl,
                                              decoration: const InputDecoration(labelText: 'UPI / Transaction Ref', border: OutlineInputBorder(), isDense: true),
                                            ),
                                          ),
                                        ],
                                      )
                                    else
                                      Column(
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: TextFormField(
                                                  key: const Key('bulk_bank_name_field'),
                                                  controller: _bankNameCtrl,
                                                  decoration: const InputDecoration(labelText: 'Bank Name', border: OutlineInputBorder(), isDense: true),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: TextFormField(
                                                  key: const Key('bulk_bank_ac_field'),
                                                  controller: _bankAcNoCtrl,
                                                  decoration: const InputDecoration(labelText: 'Account Number', border: OutlineInputBorder(), isDense: true),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: TextFormField(
                                                  key: const Key('bulk_bank_ifsc_field'),
                                                  controller: _bankIfscCtrl,
                                                  decoration: const InputDecoration(labelText: 'IFSC Code', border: OutlineInputBorder(), isDense: true),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          if (modeClass == 'cheque')
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: TextFormField(
                                                    key: const Key('bulk_cheque_no_field'),
                                                    controller: _chequeNoCtrl,
                                                    decoration: appInputDecoration(
                                                      label: 'Cheque Number',
                                                      required: true,
                                                      hintText: 'Enter cheque number',
                                                    ),
                                                    validator: (v) => (modeClass == 'cheque' && (v == null || v.trim().isEmpty)) ? 'Cheque Number is required' : null,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: TextFormField(
                                                    key: const Key('bulk_cheque_date_field'),
                                                    controller: _chequeDateCtrl,
                                                    decoration: InputDecoration(labelText: 'Cheque Date (${FormatService.datePlaceholder})', hintText: FormatService.datePlaceholder, border: const OutlineInputBorder(), isDense: true),
                                                  ),
                                                ),
                                              ],
                                            )
                                          else
                                            TextFormField(
                                              key: const Key('bulk_ref_no_field'),
                                              controller: _refNoCtrl,
                                              decoration: const InputDecoration(labelText: 'Reference / UTR Number', border: OutlineInputBorder(), isDense: true),
                                            ),
                                        ],
                                      ),
                                    const SizedBox(height: 8),
                                    TextFormField(
                                      key: const Key('bulk_remarks_field'),
                                      controller: _remarksCtrl,
                                      decoration: const InputDecoration(labelText: 'Remarks', border: OutlineInputBorder(), isDense: true),
                                    ),
                                    const SizedBox(height: 10),

                                    // 2. Overall Summary
                                    Card(
                                      key: const Key('bulk_summary_card'),
                                      color: widget.isPurchase ? Colors.teal.shade50 : Colors.green.shade50,
                                      child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                const Expanded(
                                                  child: Text('Overall Summary', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                                ),
                                                TextButton(
                                                  key: const Key('bulk_fill_full_btn'),
                                                  onPressed: () {
                                                    final remAfterDisc = (_sumOutstanding - allocatedDiscSum).clamp(0.0, double.infinity);
                                                    _totalPayCtrl.text = remAfterDisc.toStringAsFixed(2);
                                                    _reallocateOldestFirst();
                                                    setState(() {});
                                                  },
                                                  child: const Text('Pay Full Balance'),
                                                ),
                                              ],
                                            ),
                                            _sumRow('Total Invoice Amount', _sumGrandTotal),
                                            _sumRow('Total Previously Paid Amount', _sumPrevPaid),
                                            _sumRow('Total Existing Discounts', _sumExistingDisc),
                                            _sumRow('Total New Discounts', allocatedDiscSum),
                                            _sumRow('Total Outstanding Before Current Allocation', _sumOutstanding, bold: true),
                                            _sumRow('Total New Payment Amount', allocatedSum, bold: true),
                                            _sumRow('Total Remaining Balance', remainingAfterAll, bold: true),
                                            if (unallocated > 0.01)
                                              _sumRow('Unallocated Payment Amount', unallocated),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 12),

                                    // 3. Party Heading, Select All / Deselect All & List of Invoices
                                    Wrap(
                                      key: const Key('bulk_invoice_list_header'),
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        Text(
                                          '$_selectedPartyName (${_selectedInvoiceIds.length}/${_eligibleInvoices.length} Selected)',
                                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                        ),
                                        Wrap(
                                          spacing: 6,
                                          children: [
                                            OutlinedButton.icon(
                                              key: const Key('bulk_select_all_btn'),
                                              onPressed: _saving ? null : () => _selectAllInvoices(true),
                                              icon: const Icon(Icons.select_all, size: 16),
                                              label: const Text('Select All', style: TextStyle(fontSize: 12)),
                                            ),
                                            OutlinedButton.icon(
                                              key: const Key('bulk_deselect_all_btn'),
                                              onPressed: _saving ? null : () => _selectAllInvoices(false),
                                              icon: const Icon(Icons.deselect, size: 16),
                                              label: const Text('Deselect All', style: TextStyle(fontSize: 12)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),

                                    // Invoice Cards
                                    ..._eligibleInvoices.asMap().entries.map((entry) {
                                      final idx = entry.key;
                                      final inv = entry.value;
                                      final int id = (inv['id'] as num).toInt();
                                      final bool isSelected = _selectedInvoiceIds.contains(id);
                                      final double total = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
                                      final double prevPaid = (inv['previous_paid'] as num?)?.toDouble() ?? 0.0;
                                      final double existingDisc =
                                          ((inv['existing_discount'] ?? inv['discount']) as num?)?.toDouble() ?? 0.0;
                                      final double outBal = (inv['outstanding_balance'] as num?)?.toDouble() ?? 0.0;
                                      final double newDisc = isSelected ? (_invAllocatedDisc[id] ?? 0.0) : 0.0;
                                      final double newPay = isSelected ? (_invAllocatedPay[id] ?? 0.0) : 0.0;
                                      final double afterDiscBal = CalculationService.roundStockQuantity(
                                        (outBal - newDisc).clamp(0.0, double.infinity),
                                        decimals: 2,
                                      );
                                      final double finalBal = CalculationService.roundStockQuantity(
                                        (outBal - newDisc - newPay).clamp(0.0, double.infinity),
                                        decimals: 2,
                                      );
                                      final items = (inv['items'] as List?) ?? [];

                                      return Card(
                                        key: Key('bulk_inv_card_$idx'),
                                        margin: const EdgeInsets.only(bottom: 10),
                                        color: isSelected ? null : Colors.grey.shade100,
                                        child: Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Checkbox(
                                                    key: Key('bulk_inv_${idx}_checkbox'),
                                                    value: isSelected,
                                                    onChanged: _saving
                                                        ? null
                                                        : (v) => _toggleInvoiceSelection(id, v ?? false),
                                                  ),
                                                  Expanded(
                                                    child: Text(
                                                      '${inv['invoice_no'] ?? ''}  |  ${inv['invoice_date'] ?? ''}',
                                                      style: TextStyle(
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 13,
                                                        color: isSelected ? Colors.black : Colors.grey.shade600,
                                                      ),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  if (!isSelected)
                                                    const Padding(
                                                      padding: EdgeInsets.only(right: 6),
                                                      child: Chip(
                                                        label: Text('Excluded', style: TextStyle(fontSize: 10)),
                                                        visualDensity: VisualDensity.compact,
                                                      ),
                                                    ),
                                                  if (canEditInvoice)
                                                    TextButton.icon(
                                                      key: Key('bulk_inv_${idx}_edit_btn'),
                                                      onPressed: _saving ? null : () => _editInvoice(id),
                                                      icon: const Icon(Icons.edit_outlined, size: 16),
                                                      label: const Text('Edit', style: TextStyle(fontSize: 12)),
                                                      style: TextButton.styleFrom(
                                                        visualDensity: VisualDensity.compact,
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                                      ),
                                                    ),
                                                  Chip(
                                                    label: Text(
                                                      (inv['status'] ?? 'Unpaid').toString(),
                                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                                                    ),
                                                    visualDensity: VisualDensity.compact,
                                                    backgroundColor: (inv['status'] ?? '') == 'Partial'
                                                        ? Colors.orange.shade100
                                                        : Colors.red.shade100,
                                                  ),
                                                ],
                                              ),
                                              if (items.isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                ...items.map((it) => Row(
                                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            '• ${CalculationService.formatProductDisplayName(it['description'] ?? 'Item', item: it)}',
                                                            style: const TextStyle(fontSize: 12, color: Colors.black87),
                                                            overflow: TextOverflow.ellipsis,
                                                          ),
                                                        ),
                                                        Text(
                                                          '${FormatService.currencySymbol}${((it['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}',
                                                          style: const TextStyle(fontSize: 12),
                                                        ),
                                                      ],
                                                    )),
                                              ],
                                              const Divider(height: 12),
                                              Wrap(
                                                spacing: 16,
                                                runSpacing: 4,
                                                children: [
                                                  Text('Total Amount: ${FormatService.currencySymbol}${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                                                  Text('Previously Paid: ${FormatService.currencySymbol}${prevPaid.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                                                  Text(
                                                    'Existing Discount: ${FormatService.currencySymbol}${existingDisc.toStringAsFixed(2)}',
                                                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                                                  ),
                                                  Text(
                                                    'Outstanding Balance: ${FormatService.currencySymbol}${outBal.toStringAsFixed(2)}',
                                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.red.shade800),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 6),
                                              Wrap(
                                                spacing: 16,
                                                runSpacing: 4,
                                                children: [
                                                  Text(
                                                    'Discount: ${FormatService.currencySymbol}${newDisc.toStringAsFixed(2)}',
                                                    key: Key('bulk_inv_${idx}_disc_text'),
                                                    style: const TextStyle(fontSize: 12),
                                                  ),
                                                  Text(
                                                    'Payment Amount: ${FormatService.currencySymbol}${newPay.toStringAsFixed(2)}',
                                                    key: Key('bulk_inv_${idx}_pay_text'),
                                                    style: const TextStyle(fontSize: 12),
                                                  ),
                                                  Text(
                                                    'After Discount: ${FormatService.currencySymbol}${afterDiscBal.toStringAsFixed(2)}',
                                                    style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                                                  ),
                                                  Text(
                                                    'Final Balance: ${FormatService.currencySymbol}${finalBal.toStringAsFixed(2)}',
                                                    key: Key('bulk_inv_${idx}_final_bal_text'),
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.bold,
                                                      color: finalBal <= 0.01 ? Colors.green.shade800 : Colors.deepOrange.shade800,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              RemarkDisplayWidget(remarks: inv['remarks'], dense: true),
                                            ],
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ],
                              ),
                            ),
                          );
  }

  Widget _buildBulkHistoryTab() {
    if (_loadingHistory) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_bulkHistory.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history, size: 48, color: Colors.grey.shade400),
              const SizedBox(height: 10),
              Text(
                _selectedPartyName.isNotEmpty
                    ? 'No bulk payment history found for $_selectedPartyName.'
                    : 'No bulk payment history recorded yet.',
                style: TextStyle(color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _loadBulkHistory,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh'),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _bulkHistory.length,
      itemBuilder: (_, idx) {
        final batch = _bulkHistory[idx];
        final entries = ((batch['entries'] as List?) ?? []).cast<Map>();
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ExpansionTile(
            initiallyExpanded: idx == 0,
            leading: CircleAvatar(
              backgroundColor: Colors.teal.shade50,
              child: Icon(Icons.receipt_long, color: Colors.teal.shade700, size: 20),
            ),
            title: Text(
              '${batch['bulk_payment_ref'] ?? ''} • ${batch['party_name'] ?? ''}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              'Date: ${FormatService.formatDate(batch['payment_date'])} | Paid: ${FormatService.currencySymbol}${((batch['total_paid'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)} | Disc: ${FormatService.currencySymbol}${((batch['total_discount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)} | ${entries.length} Invoice(s)',
              style: const TextStyle(fontSize: 12),
            ),
            children: entries.map((e) {
              final remark = (e['invoice_remark'] ?? '').toString().trim();
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '${e['invoice_number'] ?? ''}  |  ${e['invoice_date'] ?? ''}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          (e['status'] ?? '').toString(),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey.shade700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text('Orig Amt: ${FormatService.currencySymbol}${((e['original_invoice_amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11)),
                        Text('Prev Paid: ${FormatService.currencySymbol}${((e['previous_payment'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11)),
                        Text('Deducted: ${FormatService.currencySymbol}${((e['current_payment_deducted'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.teal.shade800)),
                        Text('Discount: ${FormatService.currencySymbol}${((e['discount_applied'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, color: Colors.deepPurple)),
                        Text('Rem Bal: ${FormatService.currencySymbol}${((e['remaining_balance'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    if (remark.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      RemarkDisplayWidget(remarks: remark, dense: true),
                    ],
                  ],
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _sumRow(String label, double val, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.w500)),
            ),
            const SizedBox(width: 8),
            Text('${FormatService.currencySymbol}${val.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
          ],
        ),
      );
}
