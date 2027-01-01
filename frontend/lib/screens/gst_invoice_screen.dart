import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/form_validation_helper.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/invoice_service.dart';
import '../services/api_service.dart';
import '../templates/gst_invoice_template.dart';
import '../services/pdf_invoice_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import '../providers/company_provider.dart';
import '../widgets/bulk_payment_dialog.dart';
import '../widgets/invoice_payment_dialog.dart';
import '../widgets/party_balance_summary_card.dart';
import '../widgets/payment_splits_editor.dart';
import '../widgets/read_only_field_display.dart';
import '../widgets/remark_display.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart';
import 'party_management_screen.dart';

class InvoicesTab extends StatelessWidget {
  final ValueListenable<int>? refreshTrigger;
  const InvoicesTab({super.key, this.refreshTrigger});

  static void switchToNewInvoice() {}

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: GstInvoiceListTab(refreshTrigger: refreshTrigger),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LIST TAB
// ─────────────────────────────────────────────────────────────────────────────
class GstInvoiceListTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const GstInvoiceListTab({super.key, this.refreshTrigger});
  @override
  State<GstInvoiceListTab> createState() => _GstInvoiceListTabState();
}

class _GstInvoiceListTabState extends State<GstInvoiceListTab> {
  final _svc = InvoiceService();
  List<Map<String, dynamic>> _invoices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    InvoiceService.gstInvoiceUpdateNotifier.addListener(_load);
    widget.refreshTrigger?.addListener(_load);
  }

  @override
  void didUpdateWidget(covariant GstInvoiceListTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_load);
      widget.refreshTrigger?.addListener(_load);
    }
  }

  @override
  void dispose() {
    InvoiceService.gstInvoiceUpdateNotifier.removeListener(_load);
    widget.refreshTrigger?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final list = await _svc.getGstInvoices();
    if (mounted)
      setState(() {
        _invoices = list;
        _loading = false;
      });
  }

  Future<void> _open(int id) async {
    final api = Provider.of<ApiService>(context, listen: false);
    Map<String, dynamic>? inv;
    try {
      inv = await api.getGstInvoiceById(id);
    } catch (_) {}
    inv ??= await _svc.getGstInvoiceById(id);
    if (inv == null || !mounted) return;
    final company = await api.getCompanyProfile() ?? {};
    await _openInBrowser(inv, company);
  }

  Future<void> _delete(int id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Invoice?'),
        content: const SingleChildScrollView(
          child: Text('This cannot be undone.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _svc.deleteGstInvoice(id);
      _load();
    }
  }

  Future<void> _edit(int id) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 950, maxHeight: 750),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GstInvoiceFormTab(
              editInvoiceId: id,
              onSaved: () {
                _load();
              },
              onCancel: () {
                Navigator.pop(ctx);
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openAddPayment(Map<String, dynamic> inv) async {
    final fullInv = await _svc.getGstInvoiceById((inv['id'] as num).toInt());
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    Map<String, dynamic> companyProfile = {};
    try {
      companyProfile = await api.getCompanyProfile() ?? {};
    } catch (_) {}
    if (!mounted) return;
    final paidOk = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => InvoicePaymentDialog(
        isPurchase: false,
        invoice: fullInv ?? inv,
        vendorOrCompany: companyProfile,
      ),
    );
    if (paidOk == true && mounted) {
      _load();
    }
  }

  Future<void> _openBulkPayment() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BulkPaymentDialog(
        isPurchase: false,
        onCompleted: () {
          InvoiceService.gstInvoiceUpdateNotifier.value++;
        },
      ),
    );
    if (ok == true && mounted) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final canPay = company.isSuperAdmin ||
        company.hasPermission('sales.receipts', 'collect') ||
        company.hasPermission('sales.invoices', 'edit') ||
        company.hasPermission('sales', 'update');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Text(
                'Sales Invoices (${_invoices.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
              const Spacer(),
              if (canPay)
                ElevatedButton.icon(
                  key: const Key('sales_bulk_payment_top_btn'),
                  onPressed: _openBulkPayment,
                  icon: const Icon(Icons.account_balance_wallet_outlined, size: 18),
                  label: const Text('Bulk Payment'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _invoices.isEmpty
              ? const Center(
                  child: Text(
                    'No GST invoices yet.\nCreate one from the Sales tab.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  itemCount: _invoices.length,
                  padding: const EdgeInsets.all(8),
                  itemBuilder: (_, i) {
                    final inv = _invoices[i];
                    final grandTot = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
                    final pAmt = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
                    final dAmt = (inv['discount'] as num?)?.toDouble() ?? 0.0;
                    final bAmt = (inv['balance_amount'] as num?)?.toDouble() ??
                        (grandTot - pAmt - dAmt).clamp(0.0, double.infinity);
                    String invStatus = inv['status']?.toString() ?? 'Unpaid';
                    if (bAmt <= 0.01 && grandTot > 0) {
                      invStatus = 'Paid';
                    } else if (pAmt > 0.01 && (invStatus == 'Unpaid' || invStatus == 'Draft')) {
                      invStatus = 'Partial';
                    }
                    final bool isPaid = invStatus.trim().toLowerCase() == 'paid' || bAmt <= 0.01;
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Colors.green.shade700,
                          child: const Icon(Icons.receipt, color: Colors.white),
                        ),
                        title: Text(
                          inv['invoice_no'] ?? '',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${inv['customer_name'] ?? 'Unknown'} • ${FormatService.formatDate(inv['date'])}${inv['payment_account'] != null && inv['payment_account'].toString().isNotEmpty ? ' • A/C: ${inv['payment_account']}' : ''}\n'
                              '$invStatus • Paid: ${FormatService.currencySymbol}${pAmt.toStringAsFixed(2)}${dAmt > 0 ? ' • Disc: ${FormatService.currencySymbol}${dAmt.toStringAsFixed(2)}' : ''}${bAmt > 0.01 ? ' • Bal: ${FormatService.currencySymbol}${bAmt.toStringAsFixed(2)}' : ''}',
                            ),
                            RemarkDisplayWidget(remarks: inv['remarks'], dense: true),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${FormatService.currencySymbol}${grandTot.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green,
                                    fontSize: 14,
                                  ),
                                ),
                                if (pAmt > 0)
                                  Text(
                                    'Paid: ${FormatService.currencySymbol}${pAmt.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 10, color: Colors.blueGrey),
                                  ),
                                if (dAmt > 0)
                                  Text(
                                    'Disc: ${FormatService.currencySymbol}${dAmt.toStringAsFixed(0)}',
                                    style: const TextStyle(fontSize: 10, color: Colors.deepPurple),
                                  ),
                              ],
                            ),
                            PopupMenuButton<String>(
                              onSelected: (v) {
                                final int invId = (inv['id'] as num).toInt();
                                if (v == 'payment') _openAddPayment(inv);
                                if (v == 'print') _open(invId);
                                if (v == 'edit') _edit(invId);
                                if (v == 'delete') _delete(invId);
                              },
                              itemBuilder: (_) => [
                                if (!isPaid && canPay)
                                  const PopupMenuItem(
                                    value: 'payment',
                                    child: ListTile(
                                      leading: Icon(Icons.payments_outlined, color: Colors.orange),
                                      title: Text('Add Payment'),
                                    ),
                                  ),
                                const PopupMenuItem(
                                  value: 'print',
                                  child: ListTile(
                                    leading: Icon(Icons.print),
                                    title: Text('View / Print'),
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: ListTile(
                                    leading: Icon(Icons.edit, color: Colors.blue),
                                    title: Text('Edit'),
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: ListTile(
                                    leading: Icon(Icons.delete, color: Colors.red),
                                    title: Text(
                                      'Delete',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FORM TAB
// ─────────────────────────────────────────────────────────────────────────────
class GstInvoiceFormTab extends StatefulWidget {
  static Map<String, dynamic>? pendingSaleData;
  final int? editInvoiceId;
  final Map<String, dynamic>? initialSaleData;
  final VoidCallback? onSaved;
  final VoidCallback? onCancel;

  const GstInvoiceFormTab({
    super.key,
    this.editInvoiceId,
    this.initialSaleData,
    this.onSaved,
    this.onCancel,
  });

  @override
  State<GstInvoiceFormTab> createState() => _GstInvoiceFormTabState();
}

class _GstInvoiceFormTabState extends State<GstInvoiceFormTab> {
  final _svc = InvoiceService();
  final _coordinator = FormValidationCoordinator();
  bool _loading = false;
  String? _loadError;
  bool _saving = false;
  bool _isPrintingPdf = false;
  bool _isSavingPdf = false;
  String? _pdfStatusMessage;
  String? _savedGstPdfPath;
  Map<String, dynamic>? _generatedInvoice;
  String? _errorMessage;
  String? _originalCreatedAt;
  double _recordedPaymentTotal = 0.0;
  double _recordedDiscountTotal = 0.0;
  int _paymentHistoryCount = 0;

  // Invoice meta
  String _invoiceNo = '';
  final _invNoCtrl = TextEditingController();
  double _previousPaid = 0.0;
  double _previousDiscount = 0.0;
  DateTime _date = DateTime.now();
  String _saleOrderDateStr = '';
  final _saleOrderDateCtrl = TextEditingController();
  int? _saleId;

  // Customer
  List<Map<String, dynamic>> _customers = [];
  List<Map<String, dynamic>> _clientsList = [];
  List<Map<String, dynamic>> _clientPeriodItems = [];
  int? _selectedCustomerId;
  int? _saleOrderClientId;
  Map<String, dynamic>? _customerPeriodBalance;
  String? _customerPeriodName;
  bool _includeOpeningInPayment = false;
  double _originalSavedGrandTotal = 0.0;
  double _originalSavedPaid = 0.0;
  double _originalSavedDiscount = 0.0;
  double _linkedSaleOrigTotal = 0.0;
  double _linkedSaleOrigSettled = 0.0;
  final _nameCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
    final _phoneCtrl = TextEditingController();
  
  // New fields
  final _dueDateCtrl = TextEditingController();
  final _placeOfSupplyCtrl = TextEditingController();
  final _irnCtrl = TextEditingController();
  final _ackNoCtrl = TextEditingController();
  final _ackDateCtrl = TextEditingController();
  final _qrCodeCtrl = TextEditingController();
  final _eWayBillCtrl = TextEditingController();
  
  bool _reverseCharge = false;
  
  // Ship To
  bool _sameAsBilling = true;
  final _shipNameCtrl = TextEditingController();
  final _shipAddressCtrl = TextEditingController();
  final _shipGstinCtrl = TextEditingController();
  final _shipStateCtrl = TextEditingController();
  final _shipStateCodeCtrl = TextEditingController();
  final _shipContactCtrl = TextEditingController();
  final _shipPhoneCtrl = TextEditingController();

  // Transport
  final _transportModeCtrl = TextEditingController();
  final _deliveryDateCtrl = TextEditingController();

  // Payment
  final _paymentTermsCtrl = TextEditingController();
  final _paymentDueDateCtrl = TextEditingController();
  String _paymentMethod = 'Bank';
  int? _paymentAccountId;
  
  // Terms
  final _declarationCtrl = TextEditingController();
  String _status = 'Draft';


  // Items
  final List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _allSubTypes = [];

  int? _itemProductTypeId(Map<String, dynamic> it) {
    final pid = _toIntVal(it['product_id']);
    if (pid == null) return null;
    for (final p in _products) {
      if (_toIntVal(p['id']) == pid) {
        return _toIntVal(p['type_id'] ?? p['product_type']?['id']);
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _subTypesForGstItem(Map<String, dynamic> it) {
    final tid = _itemProductTypeId(it);
    if (tid == null) return [];
    return _allSubTypes.where((st) => _toIntVal(st['product_type_id']) == tid).toList();
  }

  Map<String, dynamic>? _findProductById(int? pid) {
    if (pid == null) return null;
    for (final p in _products) {
      if (_toIntVal(p['id']) == pid) return p;
    }
    return null;
  }

  bool _isProdAutoConvert(Map<String, dynamic>? p) =>
      CalculationService.isProductAutoConvert(p);

  // Transport
  final _weightCtrl = TextEditingController();
  final _weightAdjCtrl = TextEditingController();
  final _loadingCtrl = TextEditingController();
  final _freightCtrl = TextEditingController();
  String _freightPaidBy = 'Buyer';
  final _vehicleCtrl = TextEditingController();
  final _lrCtrl = TextEditingController();
  final _transporterCtrl = TextEditingController();

  // GST
  double _gstRate = 18.0;
  String _companyState = '';
  double? _manualGrandTotal;
  final _manualGrandTotalCtrl = TextEditingController();

  // Remarks / Bank & Mode-Specific Payment Details
  final _remarksCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();
  final _bankNameCtrl = TextEditingController();
  final _bankAcNoCtrl = TextEditingController();
  final _bankIfscCtrl = TextEditingController();
  final _upiIdCtrl = TextEditingController();
  final _chequeNoCtrl = TextEditingController();
  final _chequeDateCtrl = TextEditingController();
  final _refNoCtrl = TextEditingController();
  String _companyBankDetailsFallback = '';
  final _paidAmountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _balanceAmountCtrl = TextEditingController(text: '0');
  List<Map<String, dynamic>> _paymentAccounts = [];
  List<Map<String, dynamic>> _paymentAccountTypes = [];
  String? _selectedPaymentAccount;
  String? _selectedPaymentAccountType;
  bool _useMultiSplits = false;
  final List<PaymentSplitEntry> _paymentSplitEntries = [];

  List<String> _gstModeNamesForSplits() {
    final names = <String>[];
    for (final t in _paymentAccountTypes) {
      final n = t['name']?.toString().trim() ?? '';
      if (n.isNotEmpty && !names.contains(n)) names.add(n);
    }
    if (names.isEmpty) {
      names.addAll(['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'IMPS', 'Cheque', 'Other']);
    }
    return names;
  }

  void _toggleGstMultiSplits() {
    setState(() {
      if (_useMultiSplits) {
        _useMultiSplits = false;
        return;
      }
      _useMultiSplits = true;
      if (_paymentSplitEntries.isEmpty) {
        final existingAcc = _paymentAccounts.cast<Map<String, dynamic>?>().firstWhere(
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
            paymentMode: _selectedPaymentAccountType ?? _paymentMethod,
            initialReference: _refNoCtrl.text.trim(),
          ),
        );
      }
    });
  }

  Map<String, dynamic>? _capturedPendingSaleData;

  @override
  void initState() {
    super.initState();
    _loading = widget.editInvoiceId != null;
    if (widget.initialSaleData != null) {
      _capturedPendingSaleData = Map<String, dynamic>.from(widget.initialSaleData!);
      GstInvoiceFormTab.pendingSaleData = null;
    } else if (GstInvoiceFormTab.pendingSaleData != null) {
      _capturedPendingSaleData = Map<String, dynamic>.from(GstInvoiceFormTab.pendingSaleData!);
      GstInvoiceFormTab.pendingSaleData = null;
    }
    if (widget.editInvoiceId == null && _capturedPendingSaleData == null) {
      _addItem();
    }
    _init();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GstInvoiceFormTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.editInvoiceId != widget.editInvoiceId) {
      setState(() {
        _loading = widget.editInvoiceId != null;
        _loadError = null;
        _generatedInvoice = null;
        _errorMessage = null;
      });
      _init();
    }
  }

  int? _toIntVal(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  DateTime? _parseFlexDate(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return null;
    if (s.contains('/')) {
      final parts = s.split('/');
      if (parts.length == 3) {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (d != null && m != null && y != null) {
          return DateTime(y < 100 ? y + 2000 : y, m, d);
        }
      }
    }
    return DateTime.tryParse(s);
  }

  Future<void> _init() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final initResults = await Future.wait<dynamic>([
      _svc.getGstCustomers().catchError((_) => <dynamic>[]),
      api.getCompanyProfile().catchError((_) => null),
      api.getAppConfigurations(category: 'Payment Account', status: 'Active').catchError((_) => <Map<String, dynamic>>[]),
      api.getAppConfigurations(category: 'Payment Mode', status: 'Active').catchError((_) => <Map<String, dynamic>>[]),
      api.getProducts().catchError((_) => <dynamic>[]),
      api.getProductSubTypes().catchError((_) => <Map<String, dynamic>>[]),
      api.getClients().catchError((_) => <dynamic>[]),
    ]);
    if (!mounted) return;
    _customers = ((initResults[0] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    _clientsList = ((initResults[6] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    await _refreshCustomerPeriodBalances(forDate: _date);
    final Map<String, dynamic>? company = initResults[1] as Map<String, dynamic>?;
    final List<Map<String, dynamic>> pAccs = ((initResults[2] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final List<Map<String, dynamic>> pModes = ((initResults[3] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final rawProds = (initResults[4] as List?) ?? [];
    _products = rawProds.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    _allSubTypes = ((initResults[5] as List?) ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (mounted) {
      setState(() {
        _paymentAccounts = pAccs;
        _paymentAccountTypes = pModes;
      });
    }
    _companyState = company?['state'] ?? company?['address'] ?? '';
    _companyBankDetailsFallback =
        '${company?['company_name'] ?? ''}\n${company?['bank_details'] ?? ''}'.trim();
    _bankCtrl.text = _companyBankDetailsFallback;

    if (widget.editInvoiceId != null) {
      Map<String, dynamic>? inv;
      try {
        inv = await api.getGstInvoiceById(widget.editInvoiceId!);
        inv ??= await _svc.getGstInvoiceById(widget.editInvoiceId!);
      } catch (e) {
        inv = await _svc.getGstInvoiceById(widget.editInvoiceId!);
        if (inv == null) {
          if (mounted) {
            setState(() {
              _loading = false;
              _loadError = 'Failed to load Sales Invoice #${widget.editInvoiceId}: ${e.toString().replaceAll('Exception:', '').trim()}';
            });
          }
          return;
        }
      }
      if (inv == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _loadError = 'Sales Invoice #${widget.editInvoiceId} could not be loaded. It may have been deleted or belongs to another company.';
          });
        }
        return;
      }

      _invoiceNo = (inv['invoice_no'] ?? '').toString();
      _invNoCtrl.text = _invoiceNo;
      _saleId = _toIntVal(inv['sale_id']);
      _originalCreatedAt = inv['created_at']?.toString();
      _recordedPaymentTotal = (inv['recorded_payment_total'] as num?)?.toDouble() ?? 0.0;
      _recordedDiscountTotal = (inv['recorded_discount_total'] as num?)?.toDouble() ?? 0.0;
      _paymentHistoryCount = (inv['payment_history_count'] as num?)?.toInt() ?? 0;

      _saleOrderDateStr = _formatDisplayDate(inv['sale_order_date']?.toString());
      _saleOrderDateCtrl.text = _saleOrderDateStr;
      _date = _parseFlexDate(inv['date']?.toString()) ?? DateTime.now();
      _selectedCustomerId = _toIntVal(inv['customer_id']);

      Map<String, dynamic> cust = {};
      if (inv['customer'] is Map) {
        cust = Map<String, dynamic>.from(inv['customer'] as Map);
      }
      if (cust.isEmpty && _selectedCustomerId != null) {
        final match = _customers.firstWhere(
          (c) => _toIntVal(c['id']) == _selectedCustomerId,
          orElse: () => <String, dynamic>{},
        );
        if (match.isNotEmpty) cust = Map<String, dynamic>.from(match);
      }
      _nameCtrl.text =
          (cust['name_board'] ?? cust['company_name'] ?? inv['customer_name'] ?? '').toString();
      _gstinCtrl.text = (cust['gstin'] ?? '').toString();
      _stateCtrl.text = (cust['state'] ?? '').toString();
      _addrCtrl.text = (cust['address'] ?? '').toString();
      _contactCtrl.text = (cust['contact_person'] ?? '').toString();
      _phoneCtrl.text = (cust['phone'] ?? '').toString();

      _dueDateCtrl.text = (inv['due_date'] ?? '').toString();
      _placeOfSupplyCtrl.text = (inv['place_of_supply'] ?? '').toString();
      _reverseCharge = (inv['reverse_charge'] == 1 || inv['reverse_charge'] == true);
      _irnCtrl.text = (inv['irn'] ?? '').toString();
      _ackNoCtrl.text = (inv['ack_no'] ?? '').toString();
      _ackDateCtrl.text = (inv['ack_date'] ?? '').toString();
      _qrCodeCtrl.text = (inv['qr_code'] ?? '').toString();
      _eWayBillCtrl.text = (inv['e_way_bill_no'] ?? '').toString();

      _shipNameCtrl.text = (inv['ship_name'] ?? '').toString();
      _shipAddressCtrl.text = (inv['ship_address'] ?? '').toString();
      _shipGstinCtrl.text = (inv['ship_gstin'] ?? '').toString();
      _shipStateCtrl.text = (inv['ship_state'] ?? '').toString();
      _shipStateCodeCtrl.text = (inv['ship_state_code'] ?? '').toString();
      _shipContactCtrl.text = (inv['ship_contact'] ?? '').toString();
      _shipPhoneCtrl.text = (inv['ship_phone'] ?? '').toString();
      final bool shipMatchesBilling =
          _shipNameCtrl.text.trim().toLowerCase() == _nameCtrl.text.trim().toLowerCase() &&
          _shipAddressCtrl.text.trim().toLowerCase() == _addrCtrl.text.trim().toLowerCase() &&
          _shipGstinCtrl.text.trim().toLowerCase() == _gstinCtrl.text.trim().toLowerCase();
      _sameAsBilling = _shipNameCtrl.text.trim().isEmpty || shipMatchesBilling;

      _transportModeCtrl.text = (inv['transport_mode'] ?? '').toString();
      _deliveryDateCtrl.text = (inv['delivery_date'] ?? '').toString();

      _paymentTermsCtrl.text = (inv['payment_terms'] ?? '').toString();
      _paymentDueDateCtrl.text = (inv['payment_due_date'] ?? '').toString();
      _paymentMethod = (inv['payment_method'] ?? 'Bank').toString();
      _paymentAccountId = _toIntVal(inv['payment_account_id']);
      final rawAcc = inv['payment_account']?.toString().trim() ?? '';
      _selectedPaymentAccount = rawAcc.isNotEmpty ? rawAcc : null;
      final rawType = inv['payment_account_type']?.toString().trim() ?? '';
      _selectedPaymentAccountType = rawType.isNotEmpty ? rawType : (_paymentMethod.isNotEmpty ? _paymentMethod : null);
      if (_selectedPaymentAccount == null && _paymentAccountId != null) {
        final found = _paymentAccounts.firstWhere((a) => _toIntVal(a['id']) == _paymentAccountId, orElse: () => <String, dynamic>{});
        if (found.isNotEmpty) {
          _selectedPaymentAccount = found['name']?.toString();
        }
      }
      final pAmt = (inv['paid_amount'] as num?)?.toDouble() ?? 0.0;
      _paidAmountCtrl.text = pAmt > 0 ? pAmt.toString() : '';
      final dAmt = (inv['discount'] as num?)?.toDouble() ?? 0.0;
      _discountCtrl.text = dAmt > 0 ? dAmt.toStringAsFixed(2) : '';
      final grandTotVal = (inv['grand_total'] as num?)?.toDouble() ?? 0.0;
      _originalSavedGrandTotal = grandTotVal;
      _originalSavedPaid = pAmt;
      _originalSavedDiscount = dAmt;
      if (inv['period_balance'] is Map) {
        final pb = Map<String, dynamic>.from(inv['period_balance'] as Map);
        _customerPeriodBalance = pb;
        _customerPeriodName ??= pb['period_name']?.toString();
      }
      _resolveCustomerPeriodBalance();
      final bAmt = (inv['balance_amount'] as num?)?.toDouble() ?? (grandTotVal - pAmt - dAmt).clamp(0.0, double.infinity);
      _balanceAmountCtrl.text = bAmt > 0 ? bAmt.toStringAsFixed(2) : '0';
      _declarationCtrl.text = (inv['declaration'] ?? '').toString();
      _status = (inv['status'] ?? 'Unpaid').toString();

      _gstRate = (inv['gst_rate'] as num?)?.toDouble() ?? 18.0;
      final itemList = inv['items'] as List? ?? [];
      _items.clear();
      if (itemList.isNotEmpty) {
        for (var it in itemList) {
          double itemGst = (it['gst_rate'] as num?)?.toDouble() ?? 0.0;
          if (itemGst <= 0) {
            final cRate = (it['cgst_rate'] as num?)?.toDouble() ?? 0.0;
            final sRate = (it['sgst_rate'] as num?)?.toDouble() ?? 0.0;
            final iRate = (it['igst_rate'] as num?)?.toDouble() ?? 0.0;
            itemGst = cRate + sRate + iRate;
          }
          if (itemGst <= 0) {
            final taxAmt = ((it['cgst_amount'] as num?)?.toDouble() ?? 0.0) +
                ((it['sgst_amount'] as num?)?.toDouble() ?? 0.0) +
                ((it['igst_amount'] as num?)?.toDouble() ?? 0.0);
            if (taxAmt > 0 && _gstRate > 0) {
              itemGst = _gstRate;
            }
          }
          final matchedProd = _findProductById(_toIntVal(it['product_id'])) ??
              _products.cast<Map<String, dynamic>?>().firstWhere(
                (p) => (p?['name'] ?? '').toString().trim().toLowerCase() == (it['description'] ?? '').toString().trim().toLowerCase(),
                orElse: () => null,
              );
          final prodConv = double.tryParse(matchedProd?['conversion_factor']?.toString() ?? '') ?? 1.0;
          final bool isAuto = _isProdAutoConvert(matchedProd);
          final String secUnitStr = (it['secondary_unit'] ?? matchedProd?['secondary_unit'] ?? '').toString();
          final double priP = double.tryParse((it['rate'] ?? it['price_per_primary'] ?? 0).toString()) ?? 0.0;
          final dynamic rawSecP = it['sec_rate'] ?? it['price_per_secondary'];
          final double priQ = double.tryParse((it['qty'] ?? 0).toString()) ?? 0.0;
          final String rawSecQtyStr = (it['secondary_quantity'] ?? '').toString().trim();
          final double? parsedSecQ = double.tryParse(rawSecQtyStr);
          final double savedLineAmt = (it['amount'] as num?)?.toDouble() ?? 0.0;

          String secQtyText = rawSecQtyStr;
          if (secQtyText.isEmpty && isAuto && secUnitStr.trim().isNotEmpty && prodConv > 0 && priQ > 0) {
            secQtyText = CalculationService.formatStockQuantity(priQ / prodConv);
          }

          String secRateText = '';
          String inferredQtySource = (it['qty_source'] ?? '').toString().trim();
          String inferredPriceSource = (it['price_source'] ?? '').toString().trim();
          if (rawSecP != null && rawSecP.toString().trim().isNotEmpty) {
            secRateText = rawSecP.toString();
          } else if (isAuto && secUnitStr.trim().isNotEmpty && prodConv > 0 && priP > 0) {
            secRateText = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryPriceToSecondary(priP, prodConv),
            );
          } else if (!isAuto &&
              secUnitStr.trim().isNotEmpty &&
              parsedSecQ != null &&
              parsedSecQ > 0 &&
              savedLineAmt > 0 &&
              (priQ * priP - savedLineAmt).abs() > 0.05) {
            secRateText = CalculationService.formatStockQuantity(savedLineAmt / parsedSecQ);
            if (inferredQtySource.isEmpty) inferredQtySource = 'secondary';
            if (inferredPriceSource.isEmpty) inferredPriceSource = 'secondary';
          }
          final double? parsedSecP = double.tryParse(secRateText.trim());
          if (inferredQtySource.isEmpty) {
            inferredQtySource = (priQ <= 0 && parsedSecQ != null && parsedSecQ > 0) ? 'secondary' : 'primary';
          }
          if (inferredPriceSource.isEmpty) {
            inferredPriceSource = (priP <= 0 && parsedSecP != null && parsedSecP > 0) ? 'secondary' : 'primary';
          }
          _items.add({
            'product_id': _toIntVal(it['product_id']) ?? _toIntVal(matchedProd?['id']),
            'sub_type_id': _toIntVal(it['sub_type_id']) ?? _toIntVal(matchedProd?['sub_type_id']),
            'sub_type_name': it['sub_type_name']?.toString() ?? matchedProd?['sub_type']?['name']?.toString(),
            'desc': TextEditingController(text: (it['description'] ?? '').toString()),
            'hsn': TextEditingController(text: (it['hsn'] ?? '').toString()),
            'qty': TextEditingController(text: (it['qty'] ?? 1).toString()),
            'sec_qty': TextEditingController(text: secQtyText),
            'rate': TextEditingController(text: (it['rate'] ?? 0).toString()),
            'sec_rate': TextEditingController(text: secRateText),
            'gst_rate': TextEditingController(text: itemGst.toString()),
            'discount': TextEditingController(text: (it['discount'] ?? 0.0).toString()),
            'unit': TextEditingController(text: (it['unit'] ?? '').toString()),
            'unit_type': (it['unit_type'] ?? '').toString(),
            'secondary_quantity': secQtyText,
            'secondary_unit': secUnitStr,
            'conversion_factor': prodConv > 0 ? prodConv : 1.0,
            'auto_convert': isAuto,
            'qty_source': inferredQtySource,
            'price_source': inferredPriceSource,
          });
        }
      } else {
        _addItem();
      }

      final wVal = (inv['weight'] as num?)?.toDouble() ?? 0.0;
      final wAdjVal = (inv['weight_adj'] as num?)?.toDouble() ?? 0.0;
      _weightCtrl.text = wVal > 0 ? wVal.toString() : '';
      _weightAdjCtrl.text = wAdjVal != 0 ? wAdjVal.toString() : '';
      _freightPaidBy = CalculationService.normalizeFreightPaidBy(
        inv['freight_paid_by']?.toString(),
        isSales: true,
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
      _remarksCtrl.text = (inv['remarks'] ?? '').toString();
      _upiIdCtrl.text = (inv['upi_id'] ?? '').toString();
      _chequeNoCtrl.text = (inv['cheque_no'] ?? '').toString();
      _chequeDateCtrl.text = (inv['cheque_date'] ?? '').toString();
      _refNoCtrl.text = (inv['reference_no'] ?? '').toString();
      if (inv['bank_details'] != null && inv['bank_details'].toString().isNotEmpty) {
        _bankCtrl.text = inv['bank_details'].toString();
        _parseSavedBankFields(inv['bank_details'].toString());
      } else {
        _updateBankDetailsText();
      }
      _manualGrandTotal = null;
      _manualGrandTotalCtrl.clear();
      final double autoGrand = _gst['grand_total'] ?? 0.0;
      if (FormatService.isSalesTotalEditable &&
          grandTotVal > 0 &&
          (grandTotVal - autoGrand).abs() > 0.01) {
        _manualGrandTotal = grandTotVal;
        _manualGrandTotalCtrl.text = grandTotVal.toStringAsFixed(grandTotVal == grandTotVal.roundToDouble() ? 0 : 2);
      }
      if (_saleId != null) {
        await _loadPreviousPayments(
          excludeInvoiceId: widget.editInvoiceId,
          populateTransportAndDiscount: false,
        );
      } else {
        _recalculateBalanceFromInputs();
      }
      _loading = false;
    } else {
      _invoiceNo = await _svc.generateInvoiceNo();
      _invNoCtrl.text = _invoiceNo;
      if (_capturedPendingSaleData != null) {
        final data = _capturedPendingSaleData!;
        _capturedPendingSaleData = null;
        await _loadPendingSaleData(data);
      } else if (GstInvoiceFormTab.pendingSaleData != null) {
        final data = GstInvoiceFormTab.pendingSaleData!;
        GstInvoiceFormTab.pendingSaleData = null;
        await _loadPendingSaleData(data);
      }
      if (_selectedPaymentAccount == null || _selectedPaymentAccount!.trim().isEmpty) {
        final defaultAcc = TransactionService.pickDefaultAccount(_paymentAccounts);
        if (defaultAcc != null && (defaultAcc['name']?.toString().trim().isNotEmpty ?? false)) {
          _selectedPaymentAccount = defaultAcc['name'].toString().trim();
          _updateBankDetailsText();
        }
      }
      _loading = false;
    }

    if (mounted) setState(() {});
  }

  Future<void> _loadPendingSaleData(Map<String, dynamic> data) async {
    await _applyPendingSaleData(data);
    if (_saleId != null) {
      await _loadPreviousPayments(populateTransportAndDiscount: true);
    } else {
      _recalculateBalanceFromInputs();
    }
  }

  Future<void> _loadPreviousPayments({
    int? excludeInvoiceId,
    bool populateTransportAndDiscount = true,
  }) async {
    if (_saleId == null) {
      _previousPaid = 0.0;
      _previousDiscount = 0.0;
      _recalculateBalanceFromInputs();
      return;
    }

    final prev = await _svc.getCumulativePreviousPayments(
      _saleId!,
      excludeInvoiceId: excludeInvoiceId,
    );
    _previousPaid = (prev['previousPaid'] as num?)?.toDouble() ?? 0.0;
    _previousDiscount = (prev['discount'] as num?)?.toDouble() ?? 0.0;

    final lastPrev = prev['lastInvoice'] as Map<String, dynamic>?;
    if (populateTransportAndDiscount && lastPrev != null) {
      _vehicleCtrl.text = (lastPrev['vehicle_no'] ?? '').toString();
      _lrCtrl.text = (lastPrev['lr_no'] ?? '').toString();
      _transporterCtrl.text = (lastPrev['transporter'] ?? '').toString();
      _freightPaidBy = CalculationService.normalizeFreightPaidBy(
        (lastPrev['freight_paid_by'] ?? _freightPaidBy).toString(),
        isSales: true,
      );
      if (_freightPaidBy == 'None') {
        _loadingCtrl.text = '';
        _freightCtrl.text = '';
      } else {
        final fVal = (lastPrev['freight_charges'] as num?)?.toDouble() ?? 0.0;
        final lVal = (lastPrev['loading_charges'] as num?)?.toDouble() ?? 0.0;
        _freightCtrl.text = fVal > 0 ? fVal.toString() : '';
        _loadingCtrl.text = lVal > 0 ? lVal.toString() : '';
      }
      if (_previousDiscount > 0) {
        _discountCtrl.text = _previousDiscount.toStringAsFixed(2);
      }
    }
    _recalculateBalanceFromInputs(
      fallbackGrandTotal: (prev['originalGrandTotal'] as num?)?.toDouble() ?? 0.0,
    );
  }

  void _recalculateBalanceFromInputs({double fallbackGrandTotal = 0.0, bool clearManualTotal = false}) {
    if (clearManualTotal) {
      _manualGrandTotal = null;
      if (_manualGrandTotalCtrl.text.isNotEmpty) {
        _manualGrandTotalCtrl.clear();
      }
    }
    final gstGrand = _gst['grand_total'] ?? 0.0;
    final origGrand = gstGrand > 0 ? gstGrand : fallbackGrandTotal;
    final curPaid = double.tryParse(_paidAmountCtrl.text) ?? 0.0;
    final curDisc = double.tryParse(_discountCtrl.text) ?? 0.0;
    final openRem = _currentCustomerOpeningRemaining();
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
    final rem = (origGrand - _previousPaid - curPaid - curDisc)
        .clamp(0.0, double.infinity);
    _balanceAmountCtrl.text = rem.toStringAsFixed(2);
  }

  void _recalculatePaidFromBalance() {
    final origGrand = _gst['grand_total'] ?? 0.0;
    final b = double.tryParse(_balanceAmountCtrl.text) ?? 0.0;
    final curDisc = double.tryParse(_discountCtrl.text) ?? 0.0;
    final openRem = (widget.editInvoiceId == null && _includeOpeningInPayment)
        ? _currentCustomerOpeningRemaining()
        : 0.0;
    final p = (openRem + origGrand - _previousPaid - b - curDisc)
        .clamp(0.0, double.infinity);
    _paidAmountCtrl.text = p.toStringAsFixed(2);
  }

  Future<void> _refreshCustomerPeriodBalances({DateTime? forDate}) async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final targetDate = forDate ?? _date;
      final iso = '${targetDate.year.toString().padLeft(4, '0')}-${targetDate.month.toString().padLeft(2, '0')}-${targetDate.day.toString().padLeft(2, '0')}';
      final cpResp = await api.getEntityPeriodBalances('client', asOfDate: iso);
      if (cpResp != null) {
        final pName = (cpResp['period'] is Map) ? (cpResp['period'] as Map)['name']?.toString() : null;
        final items = ((cpResp['items'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _clientPeriodItems = items;
        if (pName != null && pName.isNotEmpty) {
          _customerPeriodName = pName;
        }
        _resolveCustomerPeriodBalance();
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  void _resolveCustomerPeriodBalance() {
    if (_clientPeriodItems.isEmpty) return;
    int? resolvedClientId = _saleOrderClientId;
    final gstinNorm = _gstinCtrl.text.trim().toLowerCase();
    final nameNorm = _nameCtrl.text.trim().toLowerCase();

    if (resolvedClientId == null && _clientsList.isNotEmpty) {
      if (gstinNorm.isNotEmpty) {
        final cMatch = _clientsList.firstWhere(
          (c) => (c['gstin'] ?? '').toString().trim().toLowerCase() == gstinNorm,
          orElse: () => <String, dynamic>{},
        );
        if (cMatch.isNotEmpty) resolvedClientId = _toIntVal(cMatch['id']);
      }
      if (resolvedClientId == null && nameNorm.isNotEmpty) {
        final cMatch = _clientsList.firstWhere(
          (c) => ((c['company_name'] ?? c['name'] ?? '').toString().trim().toLowerCase()) == nameNorm,
          orElse: () => <String, dynamic>{},
        );
        if (cMatch.isNotEmpty) resolvedClientId = _toIntVal(cMatch['id']);
      }
    }

    Map<String, dynamic>? matchedRow;
    if (resolvedClientId != null) {
      final hit = _clientPeriodItems.firstWhere(
        (r) => _toIntVal(r['entity_id']) == resolvedClientId,
        orElse: () => <String, dynamic>{},
      );
      if (hit.isNotEmpty) matchedRow = hit;
    }
    if (matchedRow == null && gstinNorm.isNotEmpty) {
      final hit = _clientPeriodItems.firstWhere(
        (r) => (r['entity_meta'] ?? '').toString().trim().toLowerCase() == gstinNorm,
        orElse: () => <String, dynamic>{},
      );
      if (hit.isNotEmpty) matchedRow = hit;
    }
    if (matchedRow == null && nameNorm.isNotEmpty) {
      final hit = _clientPeriodItems.firstWhere(
        (r) => (r['entity_name'] ?? '').toString().trim().toLowerCase() == nameNorm,
        orElse: () => <String, dynamic>{},
      );
      if (hit.isNotEmpty) matchedRow = hit;
    }
    if (matchedRow != null) {
      _customerPeriodBalance = Map<String, dynamic>.from(matchedRow);
    }
  }

  Map<String, dynamic>? _currentCustomerPeriodSummary() {
    if (_customerPeriodBalance == null) return null;
    final double liveGrandTotal = (_gst['grand_total'] ?? 0.0);
    final double paidNow = double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0;
    final double discNow = double.tryParse(_discountCtrl.text.trim()) ?? 0.0;
    return CalculationService.calculateInvoicePartyBalanceSummary(
      isPurchase: false,
      periodBalance: _customerPeriodBalance,
      currentInvoiceTotal: liveGrandTotal,
      currentInvoicePaid: paidNow,
      currentInvoiceDiscount: discNow,
      isEditMode: widget.editInvoiceId != null,
      savedInvoiceTotal: _originalSavedGrandTotal,
      savedInvoicePaid: _originalSavedPaid,
      savedInvoiceDiscount: _originalSavedDiscount,
      recordedPaymentTotal: _recordedPaymentTotal,
      recordedDiscountTotal: _recordedDiscountTotal,
      hasLinkedUninvoicedOrder: widget.editInvoiceId == null && _saleId != null && _previousPaid <= 0.005,
      linkedOrderTotal: _linkedSaleOrigTotal,
      linkedOrderSettled: _linkedSaleOrigSettled,
      periodName: _customerPeriodName ?? _customerPeriodBalance?['period_name']?.toString(),
    );
  }

  double _currentCustomerOpeningRemaining() {
    final pb = _customerPeriodBalance;
    if (pb == null) return 0.0;
    if (pb.containsKey('opening_remaining') && pb['opening_remaining'] != null) {
      return ((pb['opening_remaining'] as num?)?.toDouble() ?? 0.0).clamp(0.0, double.infinity);
    }
    final signed = (pb['opening_signed'] as num?)?.toDouble();
    if (signed != null) return signed > 0 ? signed : 0.0;
    return ((pb['opening_balance'] ?? pb['opening_amount']) as num? ?? 0).toDouble().clamp(0.0, double.infinity);
  }

  Future<void> _applyPendingSaleData(Map<String, dynamic> data) async {
    _saleId = data['saleId'] as int?;
    _saleOrderClientId = _toIntVal(data['clientId'] ?? data['client_id']);
    _linkedSaleOrigTotal = (data['total_amount'] as num?)?.toDouble() ??
        (data['totalAmount'] as num?)?.toDouble() ??
        0.0;
    _linkedSaleOrigSettled = ((data['paid_amount'] as num?)?.toDouble() ?? 0.0) +
        ((data['discount'] as num?)?.toDouble() ?? 0.0);
    final rawSoDate = (data['sale_order_date'] ?? data['order_date'] ?? data['date'] ?? '').toString().trim();
    if (rawSoDate.isNotEmpty) {
      _saleOrderDateStr = _formatDisplayDate(rawSoDate);
      _saleOrderDateCtrl.text = _saleOrderDateStr;
    }
    if (_customers.isEmpty) {
      _customers = await _svc.getGstCustomers();
    }

    // Match customer by exact company/board name or GSTIN (never assume clients.id == gst_customers.id)
    int? matchedId;
    final searchName = (data['clientName'] ?? '').toString().trim().toLowerCase();
    final searchGstin = (data['clientGstin'] ?? '').toString().trim().toLowerCase();

    if (searchName.isNotEmpty) {
      final match = _customers.firstWhere(
        (c) =>
            ((c['name_board'] ?? c['company_name'] ?? '')
                .toString()
                .trim()
                .toLowerCase()) ==
            searchName,
        orElse: () => <String, dynamic>{},
      );
      if (match.isNotEmpty) {
        matchedId = match['id'] as int?;
      }
    }
    if (matchedId == null && searchGstin.isNotEmpty) {
      final match = _customers.firstWhere(
        (c) => (c['gstin'] ?? '').toString().trim().toLowerCase() == searchGstin,
        orElse: () => <String, dynamic>{},
      );
      if (match.isNotEmpty) {
        matchedId = match['id'] as int?;
      }
    }

    if (matchedId == null && searchName.isNotEmpty) {
      final name = data['clientName'].toString().trim();
      final newEntry = {
        'id': -1,
        'name_board': name,
        'company_name': name,
        'gstin': data['clientGstin'] ?? '',
        'state': data['clientState'] ?? '',
        'address': data['clientAddress'] ?? '',
        'contact_person': data['clientContact'] ?? '',
        'phone': data['clientPhone'] ?? '',
      };
      if (!_customers.any((c) => c['id'] == -1)) {
        _customers.insert(0, newEntry);
      }
      matchedId = -1;
    }

    _selectedCustomerId = matchedId;
    if (_selectedCustomerId != null && _selectedCustomerId! > 0) {
      _fillCustomer(_selectedCustomerId!);
    } else {
      _nameCtrl.text =
          (data['clientName'] != null &&
              data['clientName'].toString().trim().isNotEmpty)
          ? data['clientName'].toString().trim()
          : 'Customer';
      _gstinCtrl.text = (data['clientGstin'] ?? '').toString();
      _stateCtrl.text =
          (data['clientState'] != null &&
              data['clientState'].toString().trim().isNotEmpty)
          ? data['clientState'].toString().trim()
          : (_companyState.isNotEmpty ? _companyState : 'Tamil Nadu');
      _addrCtrl.text = (data['clientAddress'] ?? '').toString();
      _phoneCtrl.text = (data['clientPhone'] ?? '').toString();
      _contactCtrl.text = (data['clientContact'] ?? '').toString();
    }
    _resolveCustomerPeriodBalance();

    _remarksCtrl.text = data['remarks'] ?? '';
    _vehicleCtrl.text = data['vehicle_no'] ?? '';
    _lrCtrl.text = data['lr_no'] ?? '';
    _transporterCtrl.text = data['transporter'] ?? '';
    final fAmt = double.tryParse('${data['freight_charges'] ?? ''}') ?? 0.0;
    _freightCtrl.text = fAmt > 0 ? fAmt.toString() : '';
    _previousPaid = 0.0;
    _previousDiscount = 0.0;
    _paidAmountCtrl.text = '';
    _discountCtrl.text = '';
    _balanceAmountCtrl.text = '0';
    if (data['payment_account'] != null && data['payment_account'].toString().isNotEmpty) {
      _selectedPaymentAccount = data['payment_account'].toString();
    }
    if (data['payment_account_type'] != null && data['payment_account_type'].toString().isNotEmpty) {
      _selectedPaymentAccountType = data['payment_account_type'].toString();
    }
    if (_selectedPaymentAccount != null) {
      _updateBankDetailsText();
    }

    if (data['items'] != null &&
        data['items'] is List &&
        (data['items'] as List).isNotEmpty) {
      _items.clear();
      double maxGstRate = 0.0;
      for (var item in data['items']) {
        final itemGst = double.tryParse(item['gst_rate']?.toString() ?? '0') ?? 0.0;
        if (itemGst > maxGstRate) maxGstRate = itemGst;
        final matchedProd = _findProductById(_toIntVal(item['product_id'])) ??
            _products.cast<Map<String, dynamic>?>().firstWhere(
              (p) => (p?['name'] ?? '').toString().trim().toLowerCase() == (item['name'] ?? '').toString().trim().toLowerCase(),
              orElse: () => null,
            );
        final prodConvRaw = double.tryParse(matchedProd?['conversion_factor']?.toString() ?? '') ?? 1.0;
        final double prodConv = prodConvRaw > 0 ? prodConvRaw : 1.0;
        final bool isAuto = _isProdAutoConvert(matchedProd);
        final String secU = (item['secondary_unit'] ?? matchedProd?['secondary_unit'] ?? '').toString();
        final String enteredUnit = (item['unit_type'] ?? item['unit'] ?? '').toString().trim();
        final bool enteredInSec = secU.trim().isNotEmpty && enteredUnit.toLowerCase() == secU.trim().toLowerCase();
        final double rawPpu = double.tryParse((item['price_per_unit'] ?? 0).toString()) ?? 0.0;

        String initPriRate = (item['price_per_primary'] ?? (enteredInSec ? '' : rawPpu)).toString();
        String initSecRate = (item['price_per_secondary'] ?? (enteredInSec ? rawPpu : '')).toString();
        if (enteredInSec) {
          final double? sp = double.tryParse(initSecRate);
          if ((initPriRate.trim().isEmpty || (double.tryParse(initPriRate) ?? 0) <= 0) && isAuto && sp != null && sp > 0) {
            initPriRate = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryPriceToPrimary(sp, prodConv),
            );
          }
        } else {
          final double? pp = double.tryParse(initPriRate);
          if (secU.trim().isNotEmpty && initSecRate.trim().isEmpty && isAuto && pp != null && pp > 0) {
            initSecRate = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryPriceToSecondary(pp, prodConv),
            );
          }
        }

        _items.add({
          'product_id': _toIntVal(item['product_id']) ?? _toIntVal(matchedProd?['id']),
          'sub_type_id': _toIntVal(item['sub_type_id']) ?? _toIntVal(matchedProd?['sub_type_id']),
          'sub_type_name': item['sub_type_name']?.toString() ?? matchedProd?['sub_type']?['name']?.toString(),
          'desc': TextEditingController(text: item['name'] ?? ''),
          'hsn': TextEditingController(text: item['hsn'] ?? ''),
          'qty': TextEditingController(
            text: (item['quantity'] ?? '1').toString(),
          ),
          'sec_qty': TextEditingController(
            text: (item['secondary_quantity'] ?? '').toString(),
          ),
          'rate': TextEditingController(
            text: initPriRate.trim().isEmpty ? '0' : initPriRate,
          ),
          'sec_rate': TextEditingController(text: initSecRate),
          'gst_rate': TextEditingController(
            text: (item['gst_rate'] ?? 0.0).toString(),
          ),
          'discount': TextEditingController(
            text: (item['discount'] ?? 0.0).toString(),
          ),
          'unit': TextEditingController(
            text: (item['unit'] ?? item['unit_type'] ?? '').toString(),
          ),
          'unit_type': item['unit_type']?.toString() ?? '',
          'secondary_quantity': item['secondary_quantity']?.toString() ?? '',
          'secondary_unit': secU,
          'conversion_factor': prodConv,
          'auto_convert': isAuto,
          'qty_source': enteredInSec ? 'secondary' : 'primary',
          'price_source': enteredInSec ? 'secondary' : 'primary',
        });
      }
      
      // Auto-set the GST Rate if items have GST
      if (maxGstRate > 0) {
        _gstRate = maxGstRate;
      } else {
        _gstRate = 0.0;
      }
    }
    if (mounted) setState(() {});
  }

  String _formatDisplayDate(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return '';
    return FormatService.formatDate(s);
  }

  void _parseSavedBankFields(String raw) {
    for (final line in raw.split(RegExp(r'[\n|]'))) {
      final clean = line.trim();
      final lower = clean.toLowerCase();
      if (lower.startsWith('bank name:') || lower.startsWith('bank:')) {
        _bankNameCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('a/c no:') || lower.startsWith('a/c:')) {
        _bankAcNoCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('ifsc:')) {
        _bankIfscCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('upi id:') && _upiIdCtrl.text.trim().isEmpty) {
        _upiIdCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('cheque no:') && _chequeNoCtrl.text.trim().isEmpty) {
        _chequeNoCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('cheque date:') && _chequeDateCtrl.text.trim().isEmpty) {
        _chequeDateCtrl.text = clean.split(':').sublist(1).join(':').trim();
      } else if (lower.startsWith('ref:') && _refNoCtrl.text.trim().isEmpty) {
        _refNoCtrl.text = clean.split(':').sublist(1).join(':').trim();
      }
    }
  }

  void _syncBankCtrlFromMode() {
    final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentAccountType ?? _paymentMethod);
    if (modeClass == 'cash') {
      _bankCtrl.text = '';
    } else if (modeClass == 'upi') {
      _bankCtrl.text = [
        if (_upiIdCtrl.text.trim().isNotEmpty) 'UPI ID: ${_upiIdCtrl.text.trim()}',
        if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
      ].join('\n');
    } else if (modeClass == 'cheque') {
      _bankCtrl.text = [
        if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank Name: ${_bankNameCtrl.text.trim()}',
        if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C No: ${_bankAcNoCtrl.text.trim()}',
        if (_bankIfscCtrl.text.trim().isNotEmpty) 'IFSC: ${_bankIfscCtrl.text.trim()}',
        if (_chequeNoCtrl.text.trim().isNotEmpty) 'Cheque No: ${_chequeNoCtrl.text.trim()}',
        if (_chequeDateCtrl.text.trim().isNotEmpty) 'Cheque Date: ${_chequeDateCtrl.text.trim()}',
      ].join('\n');
    } else {
      final typeStr = _selectedPaymentAccountType != null ? '\nAccount Type: $_selectedPaymentAccountType' : '';
      final built = [
        if (_bankNameCtrl.text.trim().isNotEmpty) 'Bank Name: ${_bankNameCtrl.text.trim()}',
        if (_bankAcNoCtrl.text.trim().isNotEmpty) 'A/C No: ${_bankAcNoCtrl.text.trim()}',
        if (_bankIfscCtrl.text.trim().isNotEmpty) 'IFSC: ${_bankIfscCtrl.text.trim()}',
        if (_refNoCtrl.text.trim().isNotEmpty) 'Ref: ${_refNoCtrl.text.trim()}',
      ].join('\n');
      if (built.isNotEmpty) {
        _bankCtrl.text = '$built$typeStr'.trim();
      }
    }
  }

  void _updateBankDetailsText() {
    final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentAccountType ?? _paymentMethod);
    if (_selectedPaymentAccount != null) {
      final acc = _paymentAccounts.firstWhere((a) => a['name'] == _selectedPaymentAccount, orElse: () => <String, dynamic>{});
      if (acc.isNotEmpty) {
        try {
          final d = acc['extra_data'] is Map
              ? Map<String, dynamic>.from(acc['extra_data'] as Map)
              : jsonDecode((acc['extra_data'] ?? '{}').toString());
          if ((d['bank_name'] ?? '').toString().trim().isNotEmpty) {
            _bankNameCtrl.text = d['bank_name'].toString().trim();
          }
          if ((d['account_number'] ?? '').toString().trim().isNotEmpty) {
            _bankAcNoCtrl.text = d['account_number'].toString().trim();
          }
          if ((d['ifsc'] ?? '').toString().trim().isNotEmpty) {
            _bankIfscCtrl.text = d['ifsc'].toString().trim();
          }
          if ((d['upi_id'] ?? '').toString().trim().isNotEmpty && _upiIdCtrl.text.trim().isEmpty) {
            _upiIdCtrl.text = d['upi_id'].toString().trim();
          }
        } catch (_) {}
      }
    }
    if (modeClass == 'bank_transfer' && _bankNameCtrl.text.trim().isEmpty && _companyBankDetailsFallback.isNotEmpty) {
      _bankCtrl.text = _companyBankDetailsFallback;
      return;
    }
    _syncBankCtrlFromMode();
  }

  void _addItem() {
    setState(() {
      _items.add({
        'product_id': null,
        'sub_type_id': null,
        'sub_type_name': null,
        'desc': TextEditingController(),
        'hsn': TextEditingController(),
        'qty': TextEditingController(text: '1'),
        'sec_qty': TextEditingController(),
        'rate': TextEditingController(),
        'sec_rate': TextEditingController(),
        'gst_rate': TextEditingController(),
        'discount': TextEditingController(),
        'unit': TextEditingController(text: ''),
        'unit_type': '',
        'secondary_quantity': '',
        'secondary_unit': '',
        'conversion_factor': 1.0,
        'auto_convert': false,
        'qty_source': 'primary',
        'price_source': 'primary',
      });
    });
  }

  bool _hasGstSecUnit(Map<String, dynamic> it) {
    final pu = ((it['unit'] as TextEditingController?)?.text ?? it['unit_type'] ?? '').toString().trim().toLowerCase();
    final su = (it['secondary_unit'] ?? '').toString().trim().toLowerCase();
    return su.isNotEmpty && pu != su;
  }

  double _computeGstItemAmount(Map<String, dynamic> it) {
    final pq = double.tryParse((it['qty'] as TextEditingController).text.trim());
    final sq = double.tryParse((it['sec_qty'] as TextEditingController?)?.text.trim() ?? '');
    final pp = double.tryParse((it['rate'] as TextEditingController).text.trim());
    final sp = double.tryParse((it['sec_rate'] as TextEditingController?)?.text.trim() ?? '');
    final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
    final isAuto = it['auto_convert'] == true || it['auto_convert'] == 1;
    return CalculationService.calculateSalesLineAmount(
      primaryQty: pq,
      secondaryQty: sq,
      primaryPrice: pp,
      secondaryPrice: sp,
      conversionFactor: conv > 0 ? conv : 1.0,
      hasSecondaryUnit: _hasGstSecUnit(it),
      autoConvert: isAuto,
      qtySource: (it['qty_source'] ?? 'primary').toString(),
      priceSource: (it['price_source'] ?? 'primary').toString(),
    );
  }

  double get _subtotal => _items.fold(0.0, (s, it) => s + _computeGstItemAmount(it));

  Map<String, double> get _gst {
    final bool chargesEnabled = CalculationService.isFreightChargesEnabled(_freightPaidBy);
    final loading = chargesEnabled ? (double.tryParse(_loadingCtrl.text) ?? 0) : 0.0;
    final freight = chargesEnabled ? (double.tryParse(_freightCtrl.text) ?? 0) : 0.0;
    final customerState = _stateCtrl.text.trim().toLowerCase();
    final companyState = _companyState.toLowerCase();
    final isInter =
        customerState.isNotEmpty &&
        companyState.isNotEmpty &&
        customerState != companyState;

    double itemSubtotal = 0.0;
    double cgst = 0.0;
    double sgst = 0.0;
    double igst = 0.0;

    for (var it in _items) {
      final discount = double.tryParse((it['discount'] as TextEditingController).text) ?? 0;
      final itemAmount = (_computeGstItemAmount(it) - discount).clamp(0.0, double.infinity);
      itemSubtotal += itemAmount;

      final itemGstRate = double.tryParse((it['gst_rate'] as TextEditingController).text) ?? 0;
      if (itemGstRate > 0) {
        final taxRes = CalculationService.calculateGST(
          taxableAmount: itemAmount,
          gstRatePercentage: itemGstRate,
          isInterState: isInter,
        );
        cgst += taxRes['cgst']!;
        sgst += taxRes['sgst']!;
        igst += taxRes['igst']!;
      }
    }

    return CalculationService.calculateSalesInvoiceSummary(
      subtotal: itemSubtotal,
      loadingCharges: loading,
      freightCharges: freight,
      freightPaidBy: _freightPaidBy,
      itemCgst: cgst,
      itemSgst: sgst,
      itemIgst: igst,
      freightGstRate: _gstRate,
      isInterState: isInter,
      manualGrandTotal: FormatService.isSalesTotalEditable ? _manualGrandTotal : null,
    );
  }

  void _applySelectedClientRecord(Map<String, dynamic> c) {
    final cid = _toIntVal(c['id']);
    _saleOrderClientId = cid;
    final cname = (c['company_name'] ?? c['name'] ?? '').toString().trim();
    final cgst = (c['gstin'] ?? '').toString().trim();
    final gstMatch = _customers.firstWhere(
      (gc) =>
          (cname.isNotEmpty &&
              ((gc['name_board'] ?? gc['company_name'] ?? '').toString().trim().toLowerCase() ==
                  cname.toLowerCase())) ||
          (cgst.isNotEmpty && (gc['gstin'] ?? '').toString().trim().toLowerCase() == cgst.toLowerCase()),
      orElse: () => <String, dynamic>{},
    );
    _selectedCustomerId = gstMatch.isNotEmpty ? _toIntVal(gstMatch['id']) : null;
    _nameCtrl.text = cname;
    _gstinCtrl.text = cgst;
    _stateCtrl.text = (c['state'] != null && c['state'].toString().trim().isNotEmpty)
        ? c['state'].toString().trim()
        : (_companyState.isNotEmpty ? _companyState : 'Tamil Nadu');
    _addrCtrl.text = (c['address'] ?? '').toString();
    _contactCtrl.text = (c['contact_person'] ?? '').toString();
    _phoneCtrl.text = (c['phone'] ?? '').toString();
    _resolveCustomerPeriodBalance();
    _recalculateBalanceFromInputs();
  }

  void _fillCustomer(int id) {
    final c = _customers.firstWhere((c) => c['id'] == id, orElse: () => <String, dynamic>{});
    if (c.isEmpty) return;
    _nameCtrl.text = c['name_board'] ?? c['company_name'] ?? '';
    _gstinCtrl.text = c['gstin'] ?? '';
    _stateCtrl.text =
        (c['state'] != null && c['state'].toString().trim().isNotEmpty)
        ? c['state'].toString().trim()
        : (_companyState.isNotEmpty ? _companyState : 'Tamil Nadu');
    _addrCtrl.text = c['address'] ?? '';
    _contactCtrl.text = c['contact_person'] ?? '';
    _phoneCtrl.text = c['phone'] ?? '';
    _resolveCustomerPeriodBalance();
    setState(() {});
  }

  Future<void> _generate() async {
    setState(() => _errorMessage = null);
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;
    if (_nameCtrl.text.trim().isEmpty) {
      setState(() => _errorMessage = 'Customer name is required.');
      return;
    }

    setState(() => _saving = true);
    try {
      // Save/update customer
      int custId = _selectedCustomerId ?? 0;
      final custData = {
        'name_board': _nameCtrl.text.trim(),
        'gstin': _gstinCtrl.text.trim(),
        'state': _stateCtrl.text.trim(),
        'address': _addrCtrl.text.trim(),
        'contact_person': _contactCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
      };
      if (custId <= 0) custId = await _svc.saveGstCustomer(custData);

      _invoiceNo = _invNoCtrl.text.trim();
      if (_invoiceNo.isEmpty) {
        _invoiceNo = await _svc.generateInvoiceNo();
        _invNoCtrl.text = _invoiceNo;
      }

      final bool chargesEnabled = CalculationService.isFreightChargesEnabled(_freightPaidBy);
      final normalizedFreightBy = CalculationService.normalizeFreightPaidBy(_freightPaidBy, isSales: true);
      final loading = chargesEnabled ? (double.tryParse(_loadingCtrl.text) ?? 0) : 0.0;
      final freight = chargesEnabled ? (double.tryParse(_freightCtrl.text) ?? 0) : 0.0;
      final weight = double.tryParse(_weightCtrl.text) ?? 0;
      final weightAdj = double.tryParse(_weightAdjCtrl.text) ?? 0;
      final gstResult = _gst;
      final isInter = gstResult['igst']! > 0 ? 1 : 0;

      int? matchedAccId = _paymentAccountId;
      if (_selectedPaymentAccount != null && _selectedPaymentAccount!.isNotEmpty) {
        final acc = _paymentAccounts.firstWhere(
          (a) => a['name']?.toString().toLowerCase().trim() == _selectedPaymentAccount!.toLowerCase().trim(),
          orElse: () => <String, dynamic>{},
        );
        if (acc.isNotEmpty && acc['id'] != null) {
          matchedAccId = int.tryParse(acc['id'].toString());
        }
      }

      final paidAmt = double.tryParse(_paidAmountCtrl.text) ?? 0.0;
      final discAmt = double.tryParse(_discountCtrl.text) ?? 0.0;
      final grandTot = gstResult['grand_total'] ?? 0.0;
      final double openingRem = _currentCustomerOpeningRemaining();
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
      final double invRemainingBefore = (grandTot - _previousPaid).clamp(0.0, double.infinity);
      if (splitOpeningPayment && (paidAmt + discAmt) > (invRemainingBefore + openingRem + 0.01)) {
        setState(() {
          _saving = false;
          _errorMessage =
              'Paid + Discount cannot exceed Combined Outstanding (Opening Due + Current Invoice Balance: ${FormatService.currencySymbol}${(invRemainingBefore + openingRem).toStringAsFixed(2)}).';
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
        if (grandTot + 0.01 < (_recordedPaymentTotal + _recordedDiscountTotal)) {
          setState(() {
            _saving = false;
            _errorMessage =
                'Grand Total (${FormatService.currencySymbol}${grandTot.toStringAsFixed(2)}) cannot be less than settled payments (${FormatService.currencySymbol}${(_recordedPaymentTotal + _recordedDiscountTotal).toStringAsFixed(2)}).';
          });
          return;
        }
      }
      final double persistedPaidAmt = recordPaymentViaApi ? 0.0 : paidAmt;
      final double persistedDiscAmt = recordPaymentViaApi ? 0.0 : discAmt;
      final cumulativePaid = _previousPaid + persistedPaidAmt;
      final balAmt = (grandTot - cumulativePaid - persistedDiscAmt).clamp(0.0, double.infinity);

      String computedStatus;
      if (balAmt <= 0.01 || (grandTot > 0 && cumulativePaid + persistedDiscAmt >= grandTot - 0.01)) {
        computedStatus = 'Paid';
      } else if (cumulativePaid > 0.01) {
        computedStatus = 'Partial';
      } else {
        computedStatus = 'Unpaid';
      }

      _syncBankCtrlFromMode();
      final modeClass = CalculationService.classifyPaymentMode(_selectedPaymentAccountType ?? _paymentMethod);
      final invData = {
        'invoice_no': _invoiceNo,
        'date': '${_date.day}/${_date.month}/${_date.year}',
        'sale_order_date': _saleOrderDateStr,
        'sale_id': _saleId,
        'upi_id': modeClass == 'upi' ? _upiIdCtrl.text.trim() : '',
        'cheque_no': modeClass == 'cheque' ? _chequeNoCtrl.text.trim() : '',
        'cheque_date': modeClass == 'cheque' ? _chequeDateCtrl.text.trim() : '',
        'reference_no': modeClass == 'cash' ? '' : _refNoCtrl.text.trim(),
        'customer_id': custId,
        'customer_snapshot': jsonEncode(custData),
        'weight': weight,
        'weight_adj': weightAdj,
        'total_weight': weight + weightAdj,
        'loading_charges': loading,
        'freight_charges': freight,
        'freight_paid_by': normalizedFreightBy,
        'due_date': _dueDateCtrl.text.trim(),
        'place_of_supply': _placeOfSupplyCtrl.text.trim(),
        'reverse_charge': _reverseCharge ? 1 : 0,
        'irn': _irnCtrl.text.trim(),
        'ack_no': _ackNoCtrl.text.trim(),
        'ack_date': _ackDateCtrl.text.trim(),
        'qr_code': _qrCodeCtrl.text.trim(),
        'e_way_bill_no': _eWayBillCtrl.text.trim(),
        'ship_name': _sameAsBilling ? _nameCtrl.text.trim() : _shipNameCtrl.text.trim(),
        'ship_address': _sameAsBilling ? _addrCtrl.text.trim() : _shipAddressCtrl.text.trim(),
        'ship_gstin': _sameAsBilling ? _gstinCtrl.text.trim() : _shipGstinCtrl.text.trim(),
        'ship_state': _sameAsBilling ? _stateCtrl.text.trim() : _shipStateCtrl.text.trim(),
        'ship_state_code': _sameAsBilling ? '' : _shipStateCodeCtrl.text.trim(),
        'ship_contact': _sameAsBilling ? _contactCtrl.text.trim() : _shipContactCtrl.text.trim(),
        'ship_phone': _sameAsBilling ? _phoneCtrl.text.trim() : _shipPhoneCtrl.text.trim(),
        'transport_mode': _transportModeCtrl.text.trim(),
        'delivery_date': _deliveryDateCtrl.text.trim(),
        'payment_terms': _paymentTermsCtrl.text.trim(),
        'payment_due_date': _paymentDueDateCtrl.text.trim(),
        'payment_method': _selectedPaymentAccountType ?? _paymentMethod,
        'payment_account': _selectedPaymentAccount,
        'payment_account_type': _selectedPaymentAccountType,
        'payment_account_id': matchedAccId,
        'declaration': _declarationCtrl.text.trim(),
        'status': computedStatus,

        'vehicle_no': _vehicleCtrl.text.trim(),
        'lr_no': _lrCtrl.text.trim(),
        'transporter': _transporterCtrl.text.trim(),
        'gst_rate': _gstRate,
        'is_inter_state': isInter,
        'subtotal': _subtotal,
        'taxable_amount': gstResult['taxable_amount'],
        'cgst_amount': gstResult['cgst'],
        'sgst_amount': gstResult['sgst'],
        'igst_amount': gstResult['igst'],
        'round_off': gstResult['round_off'],
        'grand_total': gstResult['grand_total'],
        'remarks': _remarksCtrl.text.trim(),
        'bank_details': _bankCtrl.text.trim(),
        'paid_amount': persistedPaidAmt,
        'discount': persistedDiscAmt,
        'balance_amount': balAmt,
        'payment_date': _date.toIso8601String(),
        'created_at': (widget.editInvoiceId != null && (_originalCreatedAt ?? '').isNotEmpty)
            ? _originalCreatedAt
            : DateTime.now().toIso8601String(),
      };

      final itemList = _items.map((it) {
        final q = double.tryParse((it['qty'] as TextEditingController).text) ?? 0;
        final r = double.tryParse((it['rate'] as TextEditingController).text) ?? 0;
        final sp = double.tryParse((it['sec_rate'] as TextEditingController?)?.text.trim() ?? '');
        final d = double.tryParse((it['discount'] as TextEditingController?)?.text ?? '0') ?? 0.0;
        final gRate = double.tryParse((it['gst_rate'] as TextEditingController).text) ?? 0.0;
        final lineAmt = _computeGstItemAmount(it);
        final taxable = (lineAmt - d).clamp(0.0, double.infinity);
        final taxRes = CalculationService.calculateGST(
          taxableAmount: taxable,
          gstRatePercentage: gRate,
          isInterState: isInter == 1,
        );
        final hasSec = _hasGstSecUnit(it);
        final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
        return {
          'product_id': it['product_id'],
          'description': (it['desc'] as TextEditingController).text.trim().isNotEmpty
              ? (it['desc'] as TextEditingController).text.trim()
              : 'Item',
          'sub_type_id': it['sub_type_id'],
          'sub_type_name': it['sub_type_name'],
          'hsn': (it['hsn'] as TextEditingController).text.trim(),
          'qty': q,
          'rate': r,
          'sec_rate': hasSec ? sp : null,
          'price_per_primary': r,
          'price_per_secondary': hasSec ? sp : null,
          'conversion_factor': conv > 0 ? conv : 1.0,
          'qty_source': it['qty_source'] ?? 'primary',
          'price_source': it['price_source'] ?? 'primary',
          'gst_rate': gRate,
          'discount': d,
          'taxable_amount': taxable,
          'cgst_rate': isInter == 1 ? 0.0 : gRate / 2.0,
          'cgst_amount': taxRes['cgst'],
          'sgst_rate': isInter == 1 ? 0.0 : gRate / 2.0,
          'sgst_amount': taxRes['sgst'],
          'igst_rate': isInter == 1 ? gRate : 0.0,
          'igst_amount': taxRes['igst'],
          'item_total': taxable + (taxRes['total_tax'] ?? 0.0),
          'unit': (it['unit'] as TextEditingController?)?.text.trim() ?? '',
          'amount': lineAmt,
          'unit_type': it['unit_type'] ?? '',
          'secondary_quantity': (it['sec_qty'] as TextEditingController?)?.text.trim() ?? (it['secondary_quantity'] ?? ''),
          'secondary_unit': it['secondary_unit'] ?? '',
        };
      }).toList();

      int id;
      Map<String, dynamic>? updatedFromApi;
      if (widget.editInvoiceId != null) {
        id = widget.editInvoiceId!;
        final apiSvc = Provider.of<ApiService>(context, listen: false);
        try {
          updatedFromApi = await apiSvc.updateGstInvoice(id, {
            ...invData,
            'items': itemList,
          });
          InvoiceService.gstInvoiceUpdateNotifier.value++;
        } catch (e) {
          final msg = e.toString().toLowerCase();
          if (msg.contains('404') || msg.contains('not found')) {
            await _svc.updateGstInvoice(
              id,
              invoiceData: invData,
              items: itemList,
            );
          } else {
            rethrow;
          }
        }
      } else {
        id = await _svc.saveGstInvoice(
          invoiceData: invData,
          items: itemList,
        );
        if (recordPaymentViaApi && id > 0) {
          final apiSvc = Provider.of<ApiService>(context, listen: false);
          final payPayload = <String, dynamic>{
            'amount': paidAmt,
            'discount_amount': discAmt,
            'payment_date': _date.toIso8601String().split('T')[0],
            'reference_no': modeClass == 'cash' ? '' : _refNoCtrl.text.trim(),
            'bank_details': _bankCtrl.text.trim(),
            'remarks': _remarksCtrl.text.trim(),
            'include_opening_balance': splitOpeningPayment,
            'allocation_order': 'opening_first',
          };
          if (useMultiSplitPay) {
            payPayload['payment_splits'] = PaymentSplitsHelper.toPayloadList(_paymentSplitEntries);
          } else {
            payPayload['payment_account_id'] = matchedAccId;
            payPayload['payment_account_name'] = _selectedPaymentAccount;
            payPayload['payment_mode'] = _selectedPaymentAccountType ?? _paymentMethod;
          }
          await apiSvc.recordGstInvoicePayment(id, payPayload);
        }
      }

      if (widget.onSaved != null) {
        widget.onSaved!();
      }

      final api = Provider.of<ApiService>(context, listen: false);
      Map<String, dynamic>? fetchedFromApi;
      try {
        fetchedFromApi = await api.getGstInvoiceById(id);
      } catch (_) {}
      final rawFullInv = updatedFromApi ?? fetchedFromApi ?? await _svc.getGstInvoiceById(id);
      await _refreshCustomerPeriodBalances(forDate: _date);
      final Map<String, dynamic> fullInv = Map<String, dynamic>.from(rawFullInv ?? invData);
      if (fullInv['period_balance'] == null) {
        final fallbackSummary = _currentCustomerPeriodSummary();
        if (fallbackSummary != null) fullInv['period_balance'] = fallbackSummary;
      }
      if (!mounted) return;
      final company = await api.getCompanyProfile() ?? {};

      if (widget.editInvoiceId == null) {
        _openInBrowser(fullInv, company);
      }

      if (mounted) {
        setState(() {
          _saving = false;
          _generatedInvoice = fullInv;
          _errorMessage = null;
        });
      }
    } catch (e, stack) {
      debugPrint('Error generating GST invoice: $e\n$stack');
      if (mounted) {
        setState(() {
          _saving = false;
          _errorMessage =
              'Could not generate invoice: ${e.toString().replaceAll('Exception: ', '')}';
        });
      }
    }
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    TextInputType? keyboard,
    String? hint,
    bool required = false,
    bool readOnly = false,
    ValueChanged<String>? onChanged,
  }) {
    if (readOnly) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FormField<String>(
          initialValue: ctrl.text,
          validator: required
              ? (_) => ctrl.text.trim().isEmpty ? '$label is required' : null
              : null,
          builder: (state) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ReadOnlyFieldDisplay(
                label: required ? '$label *' : label,
                value: ctrl.text,
              ),
              if (state.hasError)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 8),
                  child: Text(
                    state.errorText!,
                    style: const TextStyle(fontSize: 12, color: Color(0xFFC62828), fontWeight: FontWeight.w500),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: ctrl,
        keyboardType: keyboard,
        decoration: appInputDecoration(
          label: label,
          required: required,
          hintText: hint ?? (keyboard == TextInputType.number ? 'Enter value' : null),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
        ),
        validator: required
            ? (v) => AppValidators.requiredText(v, label)
            : null,
        onChanged: (v) {
          if (onChanged != null) onChanged(v);
          setState(() {});
        },
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Container(width: 4, height: 18, color: Colors.green.shade700),
        const SizedBox(width: 8),
        Text(
          t,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
      ],
    ),
  );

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
            const Text('Unable to Open Sales Invoice for Editing', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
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
                    _init();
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
      return _buildInvoiceSuccessView(_generatedInvoice!);
    }

    final gstResult = _gst;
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
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade300),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Colors.red,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(
                          color: Colors.red.shade900,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.red,
                      ),
                      onPressed: () => setState(() => _errorMessage = null),
                    ),
                  ],
                ),
              ),
            ],
            if (widget.editInvoiceId != null || widget.onCancel != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.receipt_long,
                        color: Colors.green.shade700,
                        size: 28,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        widget.editInvoiceId != null ? 'Edit GST Invoice' : 'Create GST Invoice',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: widget.onCancel,
                  ),
                ],
              ),
              const Divider(),
            ],
            // Invoice Meta
            _sectionTitle('Invoice Details'),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: const Key('gst_inv_no_field'),
                    controller: _invNoCtrl,
                    enabled: !_saving,
                    decoration: InputDecoration(
                      labelText: 'Invoice No *',
                      helperText: 'Auto-generated • Editable',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      contentPadding: const EdgeInsets.all(10),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.autorenew, size: 18),
                        tooltip: 'Generate Next Invoice No',
                        onPressed: _saving
                            ? null
                            : () async {
                                final nextNo = await _svc.generateInvoiceNo();
                                if (mounted) {
                                  setState(() {
                                    _invoiceNo = nextNo;
                                    _invNoCtrl.text = nextNo;
                                  });
                                }
                              },
                      ),
                    ),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                    validator: (v) => (v == null || v.trim().isEmpty) ? 'Invoice Number is required' : null,
                    onChanged: (v) => _invoiceNo = v.trim(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _date = picked);
                        _refreshCustomerPeriodBalances(forDate: picked);
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Invoice Date',
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding: EdgeInsets.all(10),
                        suffixIcon: Icon(Icons.calendar_today, size: 16),
                      ),
                      child: Text(FormatService.formatDate(_date)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_saleOrderDateStr.isNotEmpty || _saleId != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ReadOnlyFieldDisplay(
                  key: const Key('gst_sale_order_date_field'),
                  icon: Icons.event_note,
                  label: 'Sales Order Date (Original Order Date)',
                  value: _saleOrderDateCtrl.text.trim(),
                ),
              ),

            // Customer
            _sectionTitle('Customer Details'),
            if (_saleId == null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: AppStandardDropdown<int?>(
                        key: const Key('gst_client_lookup_dropdown'),
                        value: _clientsList.any((c) => _toIntVal(c['id']) == _saleOrderClientId)
                            ? _saleOrderClientId
                            : null,
                        items: _clientsList
                            .map((c) => _toIntVal(c['id']))
                            .whereType<int>()
                            .cast<int?>()
                            .toList(),
                        labelText: 'Select Client (Lookup)',
                        hintText: 'Select Client',
                        enabled: !_saving,
                        itemLabel: (cid) {
                          final match = _clientsList.firstWhere(
                            (c) => _toIntVal(c['id']) == cid,
                            orElse: () => <String, dynamic>{},
                          );
                          return (match['company_name'] ?? match['name'] ?? 'Client #$cid').toString();
                        },
                        onChanged: _saving
                            ? null
                            : (cid) {
                                final match = _clientsList.firstWhere(
                                  (c) => _toIntVal(c['id']) == cid,
                                  orElse: () => <String, dynamic>{},
                                );
                                if (match.isNotEmpty) {
                                  setState(() => _applySelectedClientRecord(match));
                                }
                              },
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                        Provider.of<CompanyProvider>(context, listen: false)
                            .hasPermission('sales.customers', 'view') ||
                        Provider.of<CompanyProvider>(context, listen: false)
                            .hasPermission('sales', 'read') ||
                        Provider.of<CompanyProvider>(context, listen: false)
                            .hasPermission('sales', 'manage'))
                      OutlinedButton.icon(
                        key: const Key('gst_add_client_shortcut'),
                        onPressed: _saving
                            ? null
                            : () async {
                                final prevIds = _clientsList
                                    .map((c) => _toIntVal(c['id']))
                                    .whereType<int>()
                                    .toSet();
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const PartyManagementScreen(
                                      initialTabKey: 'clients',
                                    ),
                                  ),
                                );
                                if (!mounted) return;
                                try {
                                  final api = Provider.of<ApiService>(context, listen: false);
                                  final refreshed = await api.getClients();
                                  if (!mounted) return;
                                  Map<String, dynamic>? newlyAdded;
                                  setState(() {
                                    _clientsList = refreshed
                                        .whereType<Map>()
                                        .map((e) => Map<String, dynamic>.from(e))
                                        .toList();
                                    for (final c in _clientsList) {
                                      final id = _toIntVal(c['id']);
                                      if (id != null && !prevIds.contains(id)) {
                                        newlyAdded = c;
                                        _applySelectedClientRecord(c);
                                        break;
                                      }
                                    }
                                  });
                                  if (newlyAdded != null) {
                                    await _refreshCustomerPeriodBalances();
                                  }
                                } catch (_) {}
                              },
                        icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                        label: const Text('Add Client'),
                      ),
                  ],
                ),
              ),

            _field(
              _nameCtrl,
              'Name Board / Customer Name',
              required: true,
              readOnly: true,
            ),
            Builder(
              builder: (_) {
                final summary = _currentCustomerPeriodSummary();
                if (summary == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PartyBalanceSummaryCard(
                    key: const Key('gst_client_period_balance_banner'),
                    isPurchase: false,
                    summary: summary,
                  ),
                );
              },
            ),
            Row(
              children: [
                Expanded(
                  child: _field(_gstinCtrl, 'GSTIN (15 chars)', readOnly: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _field(
                    _stateCtrl,
                    'State',
                    required: true,
                    readOnly: true,
                  ),
                ),
              ],
            ),
            _field(_addrCtrl, 'Address', readOnly: true),
            Row(
              children: [
                Expanded(
                  child: _field(_contactCtrl, 'Contact Person', readOnly: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _field(
                    _phoneCtrl,
                    'Phone (10 digits)',
                    keyboard: TextInputType.phone,
                    readOnly: true,
                  ),
                ),
              ],
            ),

            // Items
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: _sectionTitle('Item Details')),
                TextButton.icon(
                  key: const Key('gst_add_item_btn'),
                  onPressed: () {
                    _addItem();
                    _recalculateBalanceFromInputs(clearManualTotal: true);
                    setState(() {});
                  },
                  icon: const Icon(Icons.add_circle_outline, size: 18),
                  label: const Text('Add Item'),
                ),
              ],
            ),
            ..._items.asMap().entries.map((e) {
              final i = e.key;
              final it = e.value;
              final lineAmt = _computeGstItemAmount(it);
              final bool hasSec = _hasGstSecUnit(it);
              final bool isAutoItem = it['auto_convert'] == true;
              final double convVal = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
              final String priUnitLabel = (it['unit'] as TextEditingController).text.trim().isNotEmpty
                  ? (it['unit'] as TextEditingController).text.trim()
                  : 'Unit';
              final String secUnitLabel = (it['secondary_unit'] ?? '').toString().trim();
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Item ${i + 1}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (_items.length > 1)
                            IconButton(
                              key: Key('gst_item_${i}_remove_btn'),
                              icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                              onPressed: () => setState(() {
                                _items.removeAt(i);
                                _recalculateBalanceFromInputs(clearManualTotal: true);
                              }),
                            ),
                        ],
                      ),
                      if (_products.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        AppStandardDropdown<int?>(
                          key: Key('gst_item_${i}_product'),
                          value: _products.any((p) => _toIntVal(p['id']) == _toIntVal(it['product_id']))
                              ? _toIntVal(it['product_id'])
                              : null,
                          items: <int?>[
                            null,
                            ..._products.map((p) => _toIntVal(p['id'])),
                          ],
                          labelText: 'Product (Optional Lookup)',
                          hintText: 'Custom / Manual Item',
                          itemLabel: (pid) {
                            if (pid == null) return 'Custom / Manual Item';
                            final p = _findProductById(pid);
                            return p != null
                                ? CalculationService.formatProductDisplayName(p['name'] ?? '', product: p)
                                : 'Product #$pid';
                          },
                          onChanged: (pid) {
                            final p = _findProductById(pid);
                            setState(() {
                              it['product_id'] = pid;
                              if (p != null) {
                                (it['desc'] as TextEditingController).text = (p['name'] ?? '').toString();
                                (it['hsn'] as TextEditingController).text = (p['hsn_code'] ?? '').toString();
                                (it['unit'] as TextEditingController).text = (p['primary_unit'] ?? '').toString();
                                it['unit_type'] = (p['primary_unit'] ?? '').toString();
                                it['secondary_unit'] = (p['secondary_unit'] ?? '').toString();
                                final c = (p['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                it['conversion_factor'] = c > 0 ? c : 1.0;
                                final isAuto = _isProdAutoConvert(p);
                                it['auto_convert'] = isAuto;
                                it['sub_type_id'] = _toIntVal(p['sub_type_id']);
                                it['sub_type_name'] = p['sub_type']?['name']?.toString() ?? p['sub_type_name']?.toString();
                                final gRate = (p['gst_rate'] as num?)?.toDouble() ?? 0.0;
                                (it['gst_rate'] as TextEditingController).text = CalculationService.formatStockQuantity(gRate);
                                final secCtrl = it['sec_rate'] as TextEditingController?;
                                final secU = (it['secondary_unit'] ?? '').toString().trim();
                                final defPrice = (p['default_selling_price'] as num?)?.toDouble() ?? 0.0;
                                if (defPrice > 0) {
                                  (it['rate'] as TextEditingController).text = CalculationService.formatStockQuantity(defPrice);
                                  it['price_source'] = 'primary';
                                  if (isAuto && secU.isNotEmpty && c > 0) {
                                    secCtrl?.text = CalculationService.formatStockQuantity(
                                      CalculationService.convertPrimaryPriceToSecondary(defPrice, c),
                                    );
                                  } else if (!isAuto) {
                                    secCtrl?.clear();
                                  }
                                } else if (!isAuto) {
                                  secCtrl?.clear();
                                }
                                if (isAuto && secU.isNotEmpty && c > 0) {
                                  final rawQty = (it['qty'] as TextEditingController).text.trim();
                                  final pq = double.tryParse(rawQty);
                                  if (rawQty.isEmpty) {
                                    (it['sec_qty'] as TextEditingController).clear();
                                  } else if (pq != null && pq >= 0) {
                                    (it['sec_qty'] as TextEditingController).text =
                                        CalculationService.formatStockQuantity(pq / c);
                                  }
                                }
                              }
                              _recalculateBalanceFromInputs(clearManualTotal: true);
                            });
                          },
                        ),
                      ],
                      Builder(
                        builder: (_) {
                          final subs = _subTypesForGstItem(it);
                          if (subs.isEmpty) return const SizedBox.shrink();
                          final validSub = subs.any((s) => _toIntVal(s['id']) == _toIntVal(it['sub_type_id']))
                              ? _toIntVal(it['sub_type_id'])
                              : null;
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: AppStandardDropdown<int?>(
                              key: Key('gst_item_${i}_subtype'),
                              value: validSub,
                              items: <int?>[
                                null,
                                ...subs.map((st) => _toIntVal(st['id'])),
                              ],
                              labelText: 'Sub-Type',
                              hintText: 'None',
                              itemLabel: (sid) {
                                if (sid == null) return 'None';
                                final m = subs.firstWhere(
                                  (s) => _toIntVal(s['id']) == sid,
                                  orElse: () => <String, dynamic>{},
                                );
                                return (m['name'] ?? '').toString();
                              },
                              onChanged: (val) => setState(() {
                                it['sub_type_id'] = val;
                                final m = subs.firstWhere(
                                  (s) => _toIntVal(s['id']) == val,
                                  orElse: () => <String, dynamic>{},
                                );
                                it['sub_type_name'] = val != null ? m['name']?.toString() : null;
                              }),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        key: Key('gst_item_${i}_desc'),
                        controller: it['desc'],
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      if (hasSec) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Conversion: 1 $secUnitLabel = ${CalculationService.formatStockQuantity(convVal)} $priUnitLabel${isAutoItem ? ' • Auto Convert ON' : ' • Manual Qty & Price (Auto Convert OFF)'}',
                          style: TextStyle(
                            fontSize: 11,
                            color: isAutoItem ? Colors.teal.shade800 : Colors.deepOrange.shade700,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: Key('gst_item_${i}_hsn'),
                              controller: it['hsn'],
                              decoration: const InputDecoration(
                                labelText: 'HSN/SAC',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextFormField(
                              key: Key('gst_item_${i}_qty'),
                              controller: it['qty'],
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: appInputDecoration(
                                label: (it['unit'] as TextEditingController).text.trim().isNotEmpty
                                    ? 'Qty ($priUnitLabel)'
                                    : 'Qty',
                                required: true,
                                hintText: 'Enter qty',
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                              ),
                              validator: (v) {
                                final secTxt = (it['sec_qty'] as TextEditingController?)?.text.trim() ?? '';
                                if (!isAutoItem && hasSec && (v == null || v.trim().isEmpty) && (double.tryParse(secTxt) ?? 0.0) > 0) {
                                  return null;
                                }
                                return AppValidators.numberField(
                                  v,
                                  'Quantity',
                                  required: true,
                                  allowZero: false,
                                );
                              },
                              onChanged: (val) => setState(() {
                                it['qty_source'] = 'primary';
                                final isAuto = it['auto_convert'] == true;
                                final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                if (isAuto && hasSec && conv > 0) {
                                  final secCtrl = it['sec_qty'] as TextEditingController?;
                                  final trimmed = val.trim();
                                  if (trimmed.isEmpty) {
                                    secCtrl?.clear();
                                  } else {
                                    final pq = double.tryParse(trimmed);
                                    if (pq != null && pq >= 0) {
                                      secCtrl?.text = CalculationService.formatStockQuantity(pq / conv);
                                    }
                                  }
                                }
                                _recalculateBalanceFromInputs(clearManualTotal: true);
                              }),
                            ),
                          ),
                          if (hasSec) ...[
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextFormField(
                                key: Key('gst_item_${i}_sec_qty'),
                                controller: it['sec_qty'],
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Sec Qty ($secUnitLabel)',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                ),
                                onChanged: (val) => setState(() {
                                  it['qty_source'] = 'secondary';
                                  final isAuto = it['auto_convert'] == true;
                                  final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                  if (isAuto && conv > 0) {
                                    final priCtrl = it['qty'] as TextEditingController;
                                    final trimmed = val.trim();
                                    if (trimmed.isEmpty) {
                                      priCtrl.clear();
                                    } else {
                                      final sq = double.tryParse(trimmed);
                                      if (sq != null && sq >= 0) {
                                        priCtrl.text = CalculationService.formatStockQuantity(sq * conv);
                                      }
                                    }
                                  }
                                  _recalculateBalanceFromInputs(clearManualTotal: true);
                                }),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: Key('gst_item_${i}_rate'),
                              controller: it['rate'],
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: appInputDecoration(
                                label: hasSec
                                    ? 'Unit Price / $priUnitLabel (${FormatService.currencySymbol})'
                                    : 'Unit Price (${FormatService.currencySymbol})',
                                hintText: 'Enter unit price',
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                              ),
                              validator: (v) => AppValidators.numberField(
                                v,
                                'Unit Price',
                                required: false,
                                allowZero: true,
                              ),
                              onChanged: (val) => setState(() {
                                it['price_source'] = 'primary';
                                final isAuto = it['auto_convert'] == true;
                                final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                if (isAuto && hasSec && conv > 0) {
                                  final secRateCtrl = it['sec_rate'] as TextEditingController?;
                                  final trimmed = val.trim();
                                  if (trimmed.isEmpty) {
                                    secRateCtrl?.clear();
                                  } else {
                                    final pp = double.tryParse(trimmed);
                                    if (pp != null && pp >= 0) {
                                      secRateCtrl?.text = CalculationService.formatStockQuantity(
                                        CalculationService.convertPrimaryPriceToSecondary(pp, conv),
                                      );
                                    }
                                  }
                                }
                                _recalculateBalanceFromInputs(clearManualTotal: true);
                              }),
                            ),
                          ),
                          if (hasSec) ...[
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextFormField(
                                key: Key('gst_item_${i}_sec_rate'),
                                controller: it['sec_rate'],
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  labelText: 'Unit Price / $secUnitLabel (${FormatService.currencySymbol})',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                ),
                                onChanged: (val) => setState(() {
                                  it['price_source'] = 'secondary';
                                  final isAuto = it['auto_convert'] == true;
                                  final conv = (it['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                                  if (isAuto && conv > 0) {
                                    final rateCtrl = it['rate'] as TextEditingController;
                                    final trimmed = val.trim();
                                    if (trimmed.isEmpty) {
                                      rateCtrl.clear();
                                    } else {
                                      final sp = double.tryParse(trimmed);
                                      if (sp != null && sp >= 0) {
                                        rateCtrl.text = CalculationService.formatStockQuantity(
                                          CalculationService.convertSecondaryPriceToPrimary(sp, conv),
                                        );
                                      }
                                    }
                                  }
                                  _recalculateBalanceFromInputs(clearManualTotal: true);
                                }),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          SizedBox(
                            width: 68,
                            child: TextFormField(
                              key: Key('gst_item_${i}_gst_rate'),
                              controller: it['gst_rate'],
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'GST%',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.all(10),
                              ),
                              onChanged: (_) => setState(() => _recalculateBalanceFromInputs(clearManualTotal: true)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.lock_outline, size: 13, color: Colors.blueGrey),
                                SizedBox(width: 4),
                                Text(
                                  'Item Amount (Auto-Calculated)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.blueGrey,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${FormatService.currencySymbol}${lineAmt.toStringAsFixed(2)}',
                              key: Key('gst_item_${i}_amount'),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.green.shade900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Sub Total: ${FormatService.currencySymbol}${_subtotal.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),

            // Transport
                        // Ship To Details
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _sectionTitle('Ship To / Delivery Details'),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _sameAsBilling,
                      onChanged: (v) => setState(() => _sameAsBilling = v ?? true),
                    ),
                    const Text('Same as Billing Address'),
                  ],
                ),
              ],
            ),
            if (!_sameAsBilling) ...[
              _field(_shipNameCtrl, 'Delivery Name', required: true),
              Row(
                children: [
                  Expanded(child: _field(_shipGstinCtrl, 'GSTIN')),
                  const SizedBox(width: 10),
                  Expanded(child: _field(_shipStateCtrl, 'State', required: true)),
                ],
              ),
              _field(_shipAddressCtrl, 'Delivery Address'),
              Row(
                children: [
                  Expanded(child: _field(_shipContactCtrl, 'Contact Person')),
                  const SizedBox(width: 10),
                  Expanded(child: _field(_shipPhoneCtrl, 'Phone')),
                ],
              ),
            ],

            _sectionTitle('Transport & Weight Details'),

            Row(
              children: [
                Expanded(
                  child: _field(
                    _weightCtrl,
                    'Weight (kg)',
                    keyboard: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _field(
                    _weightAdjCtrl,
                    'Adjustment ±kg',
                    keyboard: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Total Weight',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.all(10),
                    ),
                    child: Text(
                      '${((double.tryParse(_weightCtrl.text) ?? 0) + (double.tryParse(_weightAdjCtrl.text) ?? 0)).toStringAsFixed(2)} kg',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
            const Text(
              'Freight Paid By:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            Row(
              children: [
                Expanded(
                  child: RadioListTile<String>(
                    key: const Key('gst_freight_buyer'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: const Text('Buyer', style: TextStyle(fontSize: 13)),
                    value: 'Buyer',
                    groupValue: _freightPaidBy,
                    onChanged: (v) => setState(() {
                      _freightPaidBy = v!;
                      _recalculateBalanceFromInputs(clearManualTotal: true);
                    }),
                  ),
                ),
                Expanded(
                  child: RadioListTile<String>(
                    key: const Key('gst_freight_seller'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: const Text('Seller', style: TextStyle(fontSize: 13)),
                    value: 'Seller',
                    groupValue: _freightPaidBy,
                    onChanged: (v) => setState(() {
                      _freightPaidBy = v!;
                      _recalculateBalanceFromInputs(clearManualTotal: true);
                    }),
                  ),
                ),
                Expanded(
                  child: RadioListTile<String>(
                    key: const Key('gst_freight_none'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    title: const Text('None', style: TextStyle(fontSize: 13)),
                    value: 'None',
                    groupValue: _freightPaidBy,
                    onChanged: (v) => setState(() {
                      _freightPaidBy = v!;
                      if (_freightPaidBy == 'None') {
                        _loadingCtrl.text = '';
                        _freightCtrl.text = '';
                      }
                      _recalculateBalanceFromInputs(clearManualTotal: true);
                    }),
                  ),
                ),
              ],
            ),
            if (_freightPaidBy != 'None') ...[
              const SizedBox(height: 6),
              const Text(
                'Transport & Additional Charges',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      _loadingCtrl,
                      'Loading Charges ${FormatService.currencySymbol}',
                      keyboard: TextInputType.number,
                      onChanged: (_) {
                        _recalculateBalanceFromInputs(clearManualTotal: true);
                        setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _field(
                      _freightCtrl,
                      'Freight Charges ${FormatService.currencySymbol}',
                      keyboard: TextInputType.number,
                      onChanged: (_) {
                        _recalculateBalanceFromInputs(clearManualTotal: true);
                        setState(() {});
                      },
                    ),
                  ),
                ],
              ),
            ],
            Row(
              children: [
                Expanded(child: _field(_vehicleCtrl, 'Vehicle No')),
                const SizedBox(width: 10),
                Expanded(child: _field(_lrCtrl, 'LR / RR No')),
                const SizedBox(width: 10),
                Expanded(child: _field(_transporterCtrl, 'Transporter')),
              ],
            ),

            // Summary Card
            Card(
              color: Colors.green.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    _sumRow('Subtotal (Auto)', _subtotal),
                    if (_freightPaidBy != 'None') ...[
                      _sumRow(
                        _freightPaidBy == 'Buyer' ? 'Less: Loading (Buyer)' : 'Loading Charges (Seller)',
                        _freightPaidBy == 'Buyer'
                            ? -(double.tryParse(_loadingCtrl.text) ?? 0)
                            : (double.tryParse(_loadingCtrl.text) ?? 0),
                      ),
                      _sumRow(
                        _freightPaidBy == 'Buyer' ? 'Less: Freight (Buyer)' : 'Freight Charges (Seller)',
                        _freightPaidBy == 'Buyer'
                            ? -(double.tryParse(_freightCtrl.text) ?? 0)
                            : (double.tryParse(_freightCtrl.text) ?? 0),
                      ),
                    ],
                    _sumRow('Taxable Amount (Auto)', gstResult['taxable_amount']!),
                    if (gstResult['igst']! > 0)
                      _sumRow('Tax / IGST (Auto)', gstResult['igst']!)
                    else ...[
                      _sumRow('Tax / CGST (Auto)', gstResult['cgst']!),
                      _sumRow('Tax / SGST (Auto)', gstResult['sgst']!),
                    ],
                    if ((gstResult['round_off'] ?? 0).abs() > 0.001)
                      _sumRow('Round Off', gstResult['round_off']!),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Grand Total (Auto)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '${FormatService.currencySymbol}${gstResult['grand_total']!.toStringAsFixed(gstResult['grand_total']! == gstResult['grand_total']!.roundToDouble() ? 0 : 2)}',
                          key: const Key('ginv_grand_total_text'),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                            color: Colors.green.shade800,
                          ),
                        ),
                      ],
                    ),
                    if (FormatService.isSalesTotalEditable) ...[
                      const SizedBox(height: 8),
                      TextFormField(
                        key: const Key('ginv_grand_total_editable'),
                        controller: _manualGrandTotalCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Override Grand Total (Editable)',
                          prefixText: '${FormatService.currencySymbol} ',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          helperText: 'Leave blank for auto (${FormatService.currencySymbol}${CalculationService.applyRoundOff((gstResult['raw_total'] ?? gstResult['grand_total']!).toDouble(), FormatService.salesTotalRoundOffRule).toStringAsFixed(2)} • raw: ${FormatService.currencySymbol}${(gstResult['raw_total'] ?? gstResult['grand_total']!).toStringAsFixed(2)})',
                        ),
                        onChanged: (v) {
                          setState(() {
                            final t = v.trim();
                            _manualGrandTotal = t.isEmpty ? null : double.tryParse(t);
                            _recalculateBalanceFromInputs();
                          });
                        },
                      ),
                    ],
                    if (_previousPaid > 0) ...[
                      const SizedBox(height: 6),
                      _sumRow('Previous Paid Amount', -_previousPaid),
                      _sumRow(
                        'Previous Balance',
                        (gstResult['grand_total']! -
                                _previousPaid -
                                (double.tryParse(_discountCtrl.text) ?? 0.0))
                            .clamp(0.0, double.infinity),
                      ),
                    ],
                    const SizedBox(height: 10),
                    if (_paymentHistoryCount > 0 || _recordedPaymentTotal > 0 || _recordedDiscountTotal > 0) ...[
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
                          key: const Key('gst_payment_history_lock_banner'),
                          style: TextStyle(fontSize: 11, color: Colors.amber.shade900, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: _field(
                            _paidAmountCtrl,
                            _recordedPaymentTotal > 0 ? 'Paid Amount ${FormatService.currencySymbol} (Locked by History)' : 'Paid Amount ${FormatService.currencySymbol}',
                            keyboard: TextInputType.number,
                            readOnly: _recordedPaymentTotal > 0,
                            onChanged: (_) {
                              _recalculateBalanceFromInputs();
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _field(
                            _discountCtrl,
                            'Discount ${FormatService.currencySymbol}',
                            keyboard: TextInputType.number,
                            onChanged: (_) {
                              _recalculateBalanceFromInputs();
                              setState(() {});
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _field(
                            _balanceAmountCtrl,
                            'Balance Amount ${FormatService.currencySymbol}',
                            keyboard: TextInputType.number,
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
                      final double openRem = _currentCustomerOpeningRemaining();
                      final double curGrand = gstResult['grand_total'] ?? 0.0;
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
                        key: const Key('gst_combined_opening_payment_box'),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.indigo.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.indigo.shade200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Combined Client Outstanding Summary', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                if (widget.editInvoiceId == null)
                                  TextButton(
                                    onPressed: () {
                                      setState(() {
                                        _includeOpeningInPayment = true;
                                        _paidAmountCtrl.text = (openRem + invRemBefore).toStringAsFixed(2);
                                        _discountCtrl.text = '0';
                                        _recalculateBalanceFromInputs();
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
                              'Opening Balance Due: ${FormatService.currencySymbol}${openRem.toStringAsFixed(2)}  •  Invoice Total: ${FormatService.currencySymbol}${curGrand.toStringAsFixed(2)}  •  Total Outstanding: ${FormatService.currencySymbol}${(openRem + invRemBefore).toStringAsFixed(2)}',
                              style: TextStyle(fontSize: 11.5, color: Colors.indigo.shade900, fontWeight: FontWeight.w600),
                            ),
                            if (widget.editInvoiceId == null)
                              Material(
                                type: MaterialType.transparency,
                                child: CheckboxListTile(
                                  key: const Key('gst_include_opening_chk'),
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity: ListTileControlAffinity.leading,
                                  value: _includeOpeningInPayment,
                                  onChanged: (v) {
                                    setState(() {
                                      _includeOpeningInPayment = v ?? false;
                                      _recalculateBalanceFromInputs();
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
                                'Allocation Preview → Opening: ${FormatService.currencySymbol}${((alloc['opening_paid'] ?? 0) + (alloc['opening_discount'] ?? 0)).toStringAsFixed(2)} | Invoice: ${FormatService.currencySymbol}${((alloc['invoice_paid'] ?? 0) + (alloc['invoice_discount'] ?? 0)).toStringAsFixed(2)} | Remaining Total Outstanding: ${FormatService.currencySymbol}${(alloc['remaining_total'] ?? 0).toStringAsFixed(2)}',
                                key: const Key('gst_opening_allocation_preview'),
                                style: TextStyle(fontSize: 11.5, color: Colors.teal.shade900, fontWeight: FontWeight.bold),
                              ),
                          ],
                        ),
                      );
                    }),
                    Builder(
                      builder: (_) {
                        final p = double.tryParse(_paidAmountCtrl.text) ?? 0.0;
                        final d = double.tryParse(_discountCtrl.text) ?? 0.0;
                        final origGrand = gstResult['grand_total'] ?? 0.0;
                        final cumulativePaid = _previousPaid + p;
                        final b = (origGrand - cumulativePaid - d).clamp(0.0, double.infinity);
                        final String st = (b <= 0.01 || (origGrand > 0 && cumulativePaid + d >= origGrand - 0.01))
                            ? 'Paid'
                            : (cumulativePaid > 0.01 ? 'Partially Paid' : 'Unpaid');
                        final Color stColor = st == 'Paid'
                            ? Colors.green
                            : (st == 'Partially Paid' ? Colors.orange : Colors.red);
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_previousPaid > 0) ...[
                                  Text(
                                    'Previous Paid: ${FormatService.currencySymbol}${_previousPaid.toStringAsFixed(2)}',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.blueGrey.shade700),
                                  ),
                                  Text(
                                    'Cumulative Paid: ${FormatService.currencySymbol}${cumulativePaid.toStringAsFixed(2)}',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.teal.shade800),
                                  ),
                                ],
                                Text(
                                  'Remaining Balance: ${FormatService.currencySymbol}${b.toStringAsFixed(2)}',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: stColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Status: $st',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: stColor),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Remarks & Bank
                        // Remarks & Bank Details
            _sectionTitle('Remarks'),
            _field(
              _remarksCtrl,
              'Remarks / Terms & Conditions',
              hint: 'E.g. Subject to local jurisdiction...',
            ),
            
            _sectionTitle('Bank Details'),
            Builder(
              builder: (ctx) {
                final accList = <String>[];
                for (final a in _paymentAccounts) {
                  final name = a['name']?.toString().trim();
                  if (name != null && name.isNotEmpty && !accList.contains(name)) {
                    accList.add(name);
                  }
                }
                if (_selectedPaymentAccount != null && _selectedPaymentAccount!.trim().isNotEmpty && !accList.contains(_selectedPaymentAccount!.trim())) {
                  accList.insert(0, _selectedPaymentAccount!.trim());
                }

                final typeList = <String>[];
                for (final t in _paymentAccountTypes) {
                  final name = t['name']?.toString().trim();
                  if (name != null && name.isNotEmpty && !typeList.contains(name)) {
                    typeList.add(name);
                  }
                }
                if (typeList.isEmpty) {
                  typeList.addAll(
                    Provider.of<ApiService>(context, listen: false).getConfigList('Payment Mode', [
                      'Cash',
                      'UPI',
                      'Bank Transfer',
                      'NEFT',
                      'RTGS',
                      'IMPS',
                      'Cheque',
                      'Debit Card',
                      'Credit Card',
                      'Other',
                    ]),
                  );
                }
                if (_selectedPaymentAccountType != null && _selectedPaymentAccountType!.trim().isNotEmpty && !typeList.contains(_selectedPaymentAccountType!.trim())) {
                  typeList.insert(0, _selectedPaymentAccountType!.trim());
                }

                final currentAccValue = (accList.contains(_selectedPaymentAccount)) ? _selectedPaymentAccount : null;
                final currentTypeValue = (typeList.contains(_selectedPaymentAccountType)) ? _selectedPaymentAccountType : null;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.editInvoiceId == null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton.icon(
                              key: const Key('gst_enable_splits_btn'),
                              onPressed: _toggleGstMultiSplits,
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
                    if (_useMultiSplits && widget.editInvoiceId == null)
                      PaymentSplitsEditor(
                        keyPrefix: 'gst_splits',
                        entries: _paymentSplitEntries,
                        accounts: _paymentAccounts,
                        paymentModes: _gstModeNamesForSplits(),
                        expectedTotal: double.tryParse(_paidAmountCtrl.text.trim()),
                        showPaymentMode: true,
                        showReference: true,
                        title: 'Split Payment Across Accounts',
                        onAddRow: () {
                          setState(() {
                            _paymentSplitEntries.add(
                              PaymentSplitEntry(paymentMode: _gstModeNamesForSplits().first),
                            );
                          });
                        },
                        onRemoveRow: (idx) {
                          if (_paymentSplitEntries.length <= 1) return;
                          _paymentSplitEntries.removeAt(idx).dispose();
                          final splitTotal = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                          _paidAmountCtrl.text = splitTotal > 0 ? splitTotal.toStringAsFixed(2) : '';
                          _recalculateBalanceFromInputs();
                          setState(() {});
                        },
                        onChanged: () {
                          final splitTotal = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                          _paidAmountCtrl.text = splitTotal > 0 ? splitTotal.toStringAsFixed(2) : '';
                          _recalculateBalanceFromInputs();
                          setState(() {});
                        },
                      )
                    else
                    Row(
                      children: [
                        Expanded(
                          child: ContextualLookupDropdown(
                            value: currentAccValue,
                            items: accList,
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
                            onChanged: (v) {
                              setState(() {
                                _selectedPaymentAccount = v;
                                _updateBankDetailsText();
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ContextualLookupDropdown(
                            key: const Key('gst_payment_mode_dropdown'),
                            value: currentTypeValue,
                            items: typeList,
                            lookupCategory: 'Payment Mode',
                            labelText: 'Payment Mode',
                            isDense: true,
                            onRefreshRequested: () async {
                              final refreshed = await Provider.of<ApiService>(context, listen: false)
                                  .getAppConfigurations(category: 'Payment Mode', status: 'Active');
                              if (mounted) setState(() => _paymentAccountTypes = refreshed);
                            },
                            onChanged: (v) {
                              setState(() {
                                _selectedPaymentAccountType = v;
                                _updateBankDetailsText();
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Builder(
                      builder: (_) {
                        final modeClass = CalculationService.classifyPaymentMode(
                          _selectedPaymentAccountType ?? _paymentMethod,
                        );
                        if (modeClass == 'cash') {
                          return Container(
                            key: const Key('gst_cash_bank_hidden_note'),
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: Theme.of(context).dividerColor),
                            ),
                            child: Text(
                              'Cash Payment Mode selected — seller bank/UPI/cheque details are hidden.',
                              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          );
                        }
                        if (modeClass == 'upi') {
                          return Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: const Key('gst_upi_id_field'),
                                  controller: _upiIdCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Company / Seller UPI ID',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (_) => _syncBankCtrlFromMode(),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  key: const Key('gst_ref_no_field'),
                                  controller: _refNoCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'UPI / Transaction Ref No',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (_) => _syncBankCtrlFromMode(),
                                ),
                              ),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('gst_bank_name_field'),
                                    controller: _bankNameCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Seller Bank Name',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (_) => _syncBankCtrlFromMode(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('gst_bank_ac_field'),
                                    controller: _bankAcNoCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Account Number',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (_) => _syncBankCtrlFromMode(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextFormField(
                                    key: const Key('gst_bank_ifsc_field'),
                                    controller: _bankIfscCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'IFSC Code',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (_) => _syncBankCtrlFromMode(),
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
                                      key: const Key('gst_cheque_no_field'),
                                      controller: _chequeNoCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Cheque Number',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (_) => _syncBankCtrlFromMode(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextFormField(
                                      key: const Key('gst_cheque_date_field'),
                                      controller: _chequeDateCtrl,
                                      decoration: InputDecoration(
                                        labelText: 'Cheque Date (${FormatService.datePlaceholder})',
                                        hintText: FormatService.datePlaceholder,
                                        border: const OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (_) => _syncBankCtrlFromMode(),
                                    ),
                                  ),
                                ],
                              )
                            else
                              TextFormField(
                                key: const Key('gst_ref_no_field'),
                                controller: _refNoCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'UTR / Transaction Reference',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                onChanged: (_) => _syncBankCtrlFromMode(),
                              ),
                            const SizedBox(height: 8),
                            _field(
                              _bankCtrl,
                              'Formatted Bank Details (Auto-populated & Editable)',
                              hint: 'Bank name, A/C No, IFSC...',
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : widget.onCancel,
                      icon: const Icon(Icons.close),
                      label: const Text('Cancel'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: _saving ? null : _generate,
                      icon: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(widget.editInvoiceId != null ? Icons.save : Icons.picture_as_pdf),
                      label: Text(
                        _saving
                            ? 'Saving...'
                            : (widget.editInvoiceId != null ? 'Update Invoice' : 'Generate Invoice'),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  Widget _sumRow(String label, double value, {bool grey = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: grey ? Colors.grey : null)),
        Text(
          '${FormatService.currencySymbol}${value.toStringAsFixed(2)}',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: grey ? Colors.grey : null,
          ),
        ),
      ],
    ),
  );

  Widget _buildInvoiceSuccessView(Map<String, dynamic> inv) {
    final items = (inv['items'] as List?) ?? [];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.green.shade100,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.check_circle,
                        color: Colors.green.shade700,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.editInvoiceId != null ? 'Invoice Updated' : 'Invoice Generated',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.editInvoiceId != null
                                ? 'Invoice has been updated successfully.'
                                : 'Invoice has been generated successfully.',
                            style: const TextStyle(
                              color: Color(0xFF616161),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  widget.onSaved?.call();
                  widget.onCancel?.call();
                },
              ),
            ],
          ),
          if ((double.tryParse(inv['paid_amount']?.toString() ?? '') ?? 0) > 0 ||
              (double.tryParse(inv['discount']?.toString() ?? '') ?? 0) > 0 ||
              (double.tryParse(inv['balance_amount']?.toString() ?? '') ?? 0) > 0) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Paid Amount', style: TextStyle(color: Colors.grey)),
                Text(
                  '${FormatService.currencySymbol}${_fmtNumber(inv['paid_amount'] ?? 0)}',
                  style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey),
                ),
              ],
            ),
            if ((double.tryParse(inv['discount']?.toString() ?? '') ?? 0) > 0) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Discount', style: TextStyle(color: Colors.grey)),
                  Text(
                    '${FormatService.currencySymbol}${_fmtNumber(inv['discount'] ?? 0)}',
                    style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Balance', style: TextStyle(fontWeight: FontWeight.w600)),
                Text(
                  '${FormatService.currencySymbol}${_fmtNumber(inv['balance_amount'] ?? 0)}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: (double.tryParse(inv['balance_amount']?.toString() ?? '') ?? 0) <= 0.01
                        ? Colors.green.shade700
                        : Colors.red.shade700,
                  ),
                ),
              ],
            ),
          ],
          const Divider(height: 24),
          Card(
            elevation: 1,
            color: Colors.green.shade50.withValues(alpha: 0.3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Date: ${inv['date'] ?? ''}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if ((inv['sale_order_date'] ?? '').toString().trim().isNotEmpty)
                            Text(
                              'Sales Order Date: ${inv['sale_order_date']}',
                              style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700),
                            ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.green.shade300),
                        ),
                        child: const Text(
                          'Saved & Linked',
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.green,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Customer: ${inv['customer_name'] ?? _nameCtrl.text}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  if (_gstinCtrl.text.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'GSTIN: ${_gstinCtrl.text}',
                        style: TextStyle(
                          color: Colors.grey.shade700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const Divider(height: 20),
                  const Text(
                    'Items Summary:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  if (items.isEmpty)
                    const Text(
                      'No items recorded.',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    )
                  else
                    ...items.map(
                      (it) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                CalculationService.formatProductDisplayName(
                                  it['description'] ?? 'Item',
                                  item: it,
                                ),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            Text(
                              '${it['qty'] ?? 1} x ${FormatService.currencySymbol}${_fmtNumber(it['rate'])} = ',
                              style: TextStyle(
                                color: Colors.grey.shade700,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              '${FormatService.currencySymbol}${_fmtNumber(it['amount'])}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Taxable Amount',
                        style: TextStyle(color: Colors.grey),
                      ),
                      Text(
                        '${FormatService.currencySymbol}${_fmtNumber(inv['taxable_amount'])}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        (inv['is_inter_state'] == 1) ? 'IGST' : 'CGST + SGST',
                        style: const TextStyle(color: Colors.grey),
                      ),
                      Text(
                        '${FormatService.currencySymbol}${_fmtNumber((double.tryParse(inv['cgst_amount']?.toString() ?? '') ?? 0) + (double.tryParse(inv['sgst_amount']?.toString() ?? '') ?? 0) + (double.tryParse(inv['igst_amount']?.toString() ?? '') ?? 0))}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Grand Total',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        '${FormatService.currencySymbol}${_fmtNumber(inv['grand_total'])}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.green.shade800,
                        ),
                      ),
                    ],
                  ),
                  if ((double.tryParse(inv['paid_amount']?.toString() ?? '') ?? 0) > 0 ||
                      (double.tryParse(inv['discount']?.toString() ?? '') ?? 0) > 0 ||
                      (double.tryParse(inv['balance_amount']?.toString() ?? '') ?? 0) > 0) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Paid Amount', style: TextStyle(color: Colors.grey)),
                        Text(
                          '${FormatService.currencySymbol}${_fmtNumber(inv['paid_amount'] ?? 0)}',
                          style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                    if ((double.tryParse(inv['discount']?.toString() ?? '') ?? 0) > 0) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Discount', style: TextStyle(color: Colors.grey)),
                          Text(
                            '${FormatService.currencySymbol}${_fmtNumber(inv['discount'] ?? 0)}',
                            style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.blueGrey),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Balance', style: TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                          '${FormatService.currencySymbol}${_fmtNumber(inv['balance_amount'] ?? 0)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: (double.tryParse(inv['balance_amount']?.toString() ?? '') ?? 0) <= 0.01
                                ? Colors.green.shade700
                                : Colors.red.shade700,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (inv['period_balance'] is Map) ...[
                    const SizedBox(height: 10),
                    PartyBalanceSummaryCard(
                      isPurchase: false,
                      summary: Map<String, dynamic>.from(inv['period_balance'] as Map),
                      dense: true,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_pdfStatusMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.green.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        color: Colors.green.shade700,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _pdfStatusMessage!,
                          style: TextStyle(
                            color: Colors.green.shade900,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_savedGstPdfPath != null && !kIsWeb) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: const Text(
                            'Open PDF',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onPressed: () =>
                              PdfInvoiceService.openFile(_savedGstPdfPath!),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.folder_open, size: 15),
                          label: const Text(
                            'Show in Folder',
                            style: TextStyle(fontSize: 12),
                          ),
                          onPressed: () =>
                              PdfInvoiceService.showInFolder(_savedGstPdfPath!),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_isPrintingPdf || _isSavingPdf) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () async {
                        setState(() {
                          _isPrintingPdf = true;
                          _pdfStatusMessage = null;
                        });
                        try {
                          final api = Provider.of<ApiService>(
                            context,
                            listen: false,
                          );
                          final comp = await api.getCompanyProfile() ?? {};
                          await PdfInvoiceService().printGstInvoice(
                            invoice: inv,
                            company: comp,
                          );
                        } catch (e) {
                          if (mounted)
                            setState(() => _errorMessage = 'Print error: $e');
                        } finally {
                          if (mounted) setState(() => _isPrintingPdf = false);
                        }
                      },
                icon: _isPrintingPdf
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.print_rounded, size: 18),
                label: Text(_isPrintingPdf ? 'Opening...' : 'Print Invoice'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
              ElevatedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () async {
                        setState(() {
                          _isSavingPdf = true;
                          _pdfStatusMessage = null;
                        });
                        try {
                          final api = Provider.of<ApiService>(
                            context,
                            listen: false,
                          );
                          final comp = await api.getCompanyProfile() ?? {};
                          final savedPath = await PdfInvoiceService()
                              .saveGstInvoicePdf(invoice: inv, company: comp);
                          if (mounted) {
                            setState(() {
                              _savedGstPdfPath = savedPath;
                              if (kIsWeb) {
                                _pdfStatusMessage =
                                    'PDF successfully downloaded:\n$savedPath';
                              } else {
                                _pdfStatusMessage =
                                    'PDF successfully saved to Downloads:\n${p.basename(savedPath)}';
                              }
                            });
                          }
                          if (!kIsWeb && savedPath.isNotEmpty) {
                            try {
                              await PdfInvoiceService.openFile(savedPath);
                            } catch (_) {}
                          }
                        } catch (e) {
                          if (mounted)
                            setState(() => _errorMessage = 'PDF error: $e');
                        } finally {
                          if (mounted) setState(() => _isSavingPdf = false);
                        }
                      },
                icon: _isSavingPdf
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: Text(_isSavingPdf ? 'Saving...' : 'Save as PDF'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
              if (((inv['balance_amount'] as num?)?.toDouble() ?? 0.0) > 0.01 &&
                  (inv['status'] ?? '').toString().toLowerCase() != 'paid')
                ElevatedButton.icon(
                  key: const Key('gst_success_add_payment_btn'),
                  onPressed: () async {
                    final api = Provider.of<ApiService>(context, listen: false);
                    Map<String, dynamic> comp = {};
                    try {
                      comp = await api.getCompanyProfile() ?? {};
                    } catch (_) {}
                    if (!mounted) return;
                    final paidOk = await showDialog<bool>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => InvoicePaymentDialog(
                        isPurchase: false,
                        invoice: inv,
                        vendorOrCompany: comp,
                      ),
                    );
                    if (paidOk == true && mounted) {
                      final invId = inv['id'];
                      if (invId is int) {
                        Map<String, dynamic>? refreshed;
                        try {
                          refreshed = await api.getGstInvoiceById(invId);
                        } catch (_) {}
                        refreshed ??= await _svc.getGstInvoiceById(invId);
                        await _refreshCustomerPeriodBalances(forDate: _date);
                        if (refreshed != null && mounted) {
                          setState(() => _generatedInvoice = refreshed);
                        }
                      }
                      widget.onSaved?.call();
                    }
                  },
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: const Text('Payment'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade700,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () {
                        widget.onSaved?.call();
                        widget.onCancel?.call();
                      },
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('Close'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _fmtNumber(dynamic v) {
    if (v == null) return '0.00';
    if (v is num) return v.toDouble().toStringAsFixed(2);
    final d = double.tryParse(v.toString()) ?? 0.0;
    return d.toStringAsFixed(2);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper: open HTML in browser
// ─────────────────────────────────────────────────────────────────────────────
Future<void> _openInBrowser(
  Map<String, dynamic> inv,
  Map<String, dynamic> company,
) async {
  try {
    await PdfInvoiceService().printGstInvoice(
      invoice: inv,
      company: company,
    );
  } catch (e, stack) {
    debugPrint('Could not open invoice in browser: $e\n$stack');
  }
}
