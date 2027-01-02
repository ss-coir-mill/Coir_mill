import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/form_validation_helper.dart';

import 'dart:convert';
import 'gst_invoice_screen.dart';
import 'financial_period_ledger_screen.dart';
import 'party_detail_screen.dart';
import 'party_management_screen.dart';
import '../services/invoice_service.dart';
import '../widgets/invoice_success_dialog.dart';
import '../services/pdf_invoice_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../services/transaction_service.dart';
import '../widgets/invoice_payment_dialog.dart';
import '../widgets/invoice_payment_history_card.dart';
import '../widgets/styled_tab_bar.dart';
import '../widgets/dual_unit_item_total_control.dart';

class SalesTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const SalesTab({super.key, this.refreshTrigger});

  @override
  State<SalesTab> createState() => _SalesTabState();
}

class _SalesTabState extends State<SalesTab> with SingleTickerProviderStateMixin {
  late final TabController _nestedController;
  final ValueNotifier<int> _ordersRefresh = ValueNotifier<int>(0);
  final ValueNotifier<int> _invoicesRefresh = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _nestedController = TabController(length: 3, vsync: this);
    widget.refreshTrigger?.addListener(_onParentRefresh);
  }

  @override
  void didUpdateWidget(covariant SalesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_onParentRefresh);
      widget.refreshTrigger?.addListener(_onParentRefresh);
    }
  }

  void _onParentRefresh() {
    if (_nestedController.index == 0) {
      _ordersRefresh.value++;
    } else if (_nestedController.index == 1) {
      _invoicesRefresh.value++;
    } else {
      InvoiceService.gstInvoiceUpdateNotifier.value++;
    }
  }

  @override
  void dispose() {
    widget.refreshTrigger?.removeListener(_onParentRefresh);
    _nestedController.dispose();
    _ordersRefresh.dispose();
    _invoicesRefresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AppStyledTabBar(
          isSecondary: true,
          controller: _nestedController,
          tabs: const [
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.point_of_sale, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Sales Order', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.receipt, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Sales Invoices', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            Tab(
              height: 40,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.people_alt_outlined, size: 17),
                  SizedBox(width: 6),
                  Flexible(child: Text('Clients', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _nestedController,
            children: [
              SalesListTab(refreshTrigger: _ordersRefresh),
              InvoicesTab(refreshTrigger: _invoicesRefresh),
              const ClientsTab(),
            ],
          ),
        ),
      ],
    );
  }
}

// --- TAB 1: SALES (ENTRY & LIST) ---
class SalesListTab extends StatefulWidget {
  final ValueListenable<int>? refreshTrigger;
  const SalesListTab({super.key, this.refreshTrigger});
  @override
  State<SalesListTab> createState() => _SalesListTabState();
}

class _SalesListTabState extends State<SalesListTab> {
  List<dynamic> _invoices = [];
  List<dynamic> _clients = [];
  List<dynamic> _products = [];
  List<Map<String, dynamic>> _gstInvoices = [];
  List<dynamic> _paymentAccounts = [];
  bool _isLoading = true;

  DateTime? _startDate;
  DateTime? _endDate;
  int? _selectedClientId;

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        "Filter Sales Orders",
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                AppStandardDropdown<int?>(
                  value: _selectedClientId,
                  items: <int?>[
                    null,
                    ..._clients.map((c) => c['id'] as int?),
                  ],
                  labelText: 'Client',
                  hintText: 'All Clients',
                  itemLabel: (cid) {
                    if (cid == null) return 'All Clients';
                    final c = _clients.firstWhere(
                      (item) => item['id'] == cid,
                      orElse: () => <String, dynamic>{},
                    );
                    return c['company_name']?.toString() ?? 'Client #$cid';
                  },
                  onChanged: (v) {
                    setSheetState(() => _selectedClientId = v);
                    setState(() => _selectedClientId = v);
                  },
                ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 50),
                ),
                onPressed: () async {
                  final d = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                  if (d != null) {
                    setSheetState(() {
                      _startDate = d.start;
                      _endDate = d.end;
                    });
                    setState(() {
                      _startDate = d.start;
                      _endDate = d.end;
                    });
                  }
                },
                icon: const Icon(Icons.date_range),
                label: Text(
                  _startDate == null
                      ? "Select Date Range"
                      : "${FormatService.formatDate(_startDate)} - ${FormatService.formatDate(_endDate)}",
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text("Apply Filters"),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _loadData();
    InvoiceService.gstInvoiceUpdateNotifier.addListener(_loadData);
    widget.refreshTrigger?.addListener(_loadData);
  }

  @override
  void didUpdateWidget(covariant SalesListTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTrigger != widget.refreshTrigger) {
      oldWidget.refreshTrigger?.removeListener(_loadData);
      widget.refreshTrigger?.addListener(_loadData);
    }
  }

  @override
  void dispose() {
    InvoiceService.gstInvoiceUpdateNotifier.removeListener(_loadData);
    widget.refreshTrigger?.removeListener(_loadData);
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final invs = await api.getInvoices();
      final cls = await api.getClients();
      final prods = await api.getProducts();
      final gstSvc = InvoiceService();
      final gstInvs = await gstSvc.getGstInvoices();
      final pAccounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      if (mounted) {
        setState(() {
          _invoices = invs;
          _clients = cls;
          _paymentAccounts = pAccounts;
          _products = prods;
          _gstInvoices = gstInvs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _isRawMaterial(dynamic prod) {
    if (prod == null) return false;
    final typeName = (prod['type_name'] ?? prod['product_type']?['name'] ?? '').toString().toLowerCase().trim();
    if (typeName.contains('finished') || typeName.contains('finish') || typeName.contains('by-product') || typeName.contains('byproduct') || typeName.contains('waste')) {
      return false;
    }
    if (typeName.contains('raw') || typeName.contains('material') || typeName == 'rm') return true;
    final typeId = prod['type_id'] ?? prod['product_type']?['id'];
    if (typeId == 2 || typeId == '2') return true;
    final name = (prod['name'] ?? '').toString().toLowerCase();
    if (name.contains('raw husk') || name.contains('raw coconut') || name.contains('coconut husk')) return true;
    return false;
  }

  Map<String, dynamic>? _getLinkedGst(dynamic inv) {
    if (inv == null) return null;
    final int? saleId = inv['id'];
    if (saleId != null) {
      final matches = _gstInvoices.where(
        (gi) => gi['sale_id'] == saleId && !InvoiceService.isExcludedGstInvoice(gi),
      );
      if (matches.isNotEmpty) return matches.first;
    }
    // Fallback for legacy GST invoices created before sale_id was stored:
    final clientId = inv['client_id'];
    final invTotal = (inv['total_amount'] as num?)?.toDouble() ?? 0.0;
    for (var gi in _gstInvoices) {
      if (InvoiceService.isExcludedGstInvoice(gi)) continue;
      if (gi['sale_id'] != null) continue;
      final custId = gi['customer_id'];
      bool custMatches =
          (custId != null && clientId != null && custId == clientId);
      if (!custMatches && gi['customer_snapshot'] != null) {
        try {
          final snap = jsonDecode(gi['customer_snapshot'] as String);
          final client = _clients.firstWhere(
            (c) => c['id'] == clientId,
            orElse: () => <String, dynamic>{},
          );
          if (client.isNotEmpty &&
              (snap['name_board'] ?? snap['company_name'] ?? '')
                      .toString()
                      .trim()
                      .toLowerCase() ==
                  (client['company_name'] ?? '')
                      .toString()
                      .trim()
                      .toLowerCase()) {
            custMatches = true;
          }
        } catch (_) {}
      }
      if (custMatches) {
        final subtotal = (gi['subtotal'] as num?)?.toDouble() ?? 0.0;
        final grandTotal = (gi['grand_total'] as num?)?.toDouble() ?? 0.0;
        if ((subtotal - invTotal).abs() < 1.0 ||
            (grandTotal - invTotal).abs() < 1.0) {
          return gi;
        }
      }
    }
    return null;
  }

  bool _hasGstInvoice(dynamic inv) => _getLinkedGst(inv) != null;

  void _showDetails(dynamic invoice) {
    final client = _clients.firstWhere(
      (c) => c['id'] == invoice['client_id'],
      orElse: () => <String, dynamic>{'company_name': 'Unknown'},
    );
    final dtStr = invoice['date'] ?? '';
    final dt = dtStr.isNotEmpty
        ? DateTime.parse(dtStr).toLocal()
        : DateTime.now();

    final summary = InvoiceService.summarizeSalesOrderPayments(
      saleOrder: invoice,
      gstInvoices: _gstInvoices,
    );
    final double detTotal = (summary['originalGrandTotal'] as num).toDouble();
    final double detPaid = (summary['cumulativePaid'] as num).toDouble();
    final double detDisc = (summary['discount'] as num).toDouble();
    final double detBal = (summary['remainingBalance'] as num).toDouble();
    final String detStatus = summary['status'] as String;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("Sales Order Details #${invoice['id']}"),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _infoRow("Client", client['company_name']),
                _infoRow("Date", FormatService.formatDate(dt)),
                if (invoice['additional_notes'] != null &&
                    invoice['additional_notes'].toString().isNotEmpty)
                  _infoRow("Notes", invoice['additional_notes']),
                const Divider(),
                const Text(
                  "Payment Summary",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                _infoRow("Total Amount", "${FormatService.currencySymbol}$detTotal"),
                _infoRow("Paid Amount", "${FormatService.currencySymbol}$detPaid"),
                _infoRow("Discount", "${FormatService.currencySymbol}$detDisc"),
                _infoRow("Balance", "${FormatService.currencySymbol}${detBal.toStringAsFixed(2)}"),
                _infoRow("Status", detStatus),
                if (invoice['payment_date'] != null)
                  _infoRow(
                    "Payment Date",
                    invoice['payment_date'].split('T')[0],
                  ),
                const Divider(),
                const Text(
                  "Items",
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                if (invoice['items'] != null)
                  ...List<dynamic>.from(invoice['items']).map((item) {
                    final rawProd = item['product'] is Map
                        ? Map<String, dynamic>.from(item['product'] as Map)
                        : <String, dynamic>{};
                    final prodId = item['product_id'] ?? rawProd['id'];
                    final matchedProd = _products.cast<Map<String, dynamic>?>().firstWhere(
                      (pr) => pr != null && pr['id']?.toString() == prodId?.toString(),
                      orElse: () => null,
                    );
                    final p = (rawProd['name'] != null && rawProd['name'].toString().trim().isNotEmpty)
                        ? rawProd
                        : (matchedProd ?? rawProd);
                    final itemName = (p['name'] ?? item['product_name'] ?? 'Item #$prodId').toString();
                    final secQty = item['secondary_quantity'];
                    final secUnit = (item['secondary_unit'] ?? '').toString().trim();
                    final secStr = (secQty != null && secQty.toString().trim().isNotEmpty && secQty.toString() != '0')
                        ? ' ($secQty${secUnit.isNotEmpty ? ' $secUnit' : ''})'
                        : '';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            CalculationService.formatProductDisplayName(
                              itemName,
                              product: p,
                              item: item,
                            ),
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  "${item['quantity'] ?? 0} ${item['unit_type'] ?? ''}$secStr × ${FormatService.currencySymbol}${item['price_per_unit'] ?? 0}",
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                ),
                              ),
                              Text(
                                "${FormatService.currencySymbol}${item['amount'] ?? 0}",
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ],
                          ),
                          const Divider(height: 10),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
        actions: [
          ElevatedButton.icon(
            onPressed: () async {
              final api = Provider.of<ApiService>(context, listen: false);
              final comp = await api.getCompanyProfile() ?? {};
              await PdfInvoiceService().printSalesInvoice(
                invoice: invoice,
                client: client,
                company: comp,
              );
            },
            icon: const Icon(Icons.print, size: 16),
            label: const Text("Print"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue.shade700,
              foregroundColor: Colors.white,
            ),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              final api = Provider.of<ApiService>(context, listen: false);
              final comp = await api.getCompanyProfile() ?? {};
              await PdfInvoiceService().saveSalesInvoicePdf(
                invoice: invoice,
                client: client,
                company: comp,
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text("PDF saved successfully"),
                    backgroundColor: Colors.teal,
                  ),
                );
              }
            },
            icon: const Icon(Icons.picture_as_pdf, size: 16),
            label: const Text("Save PDF"),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white,
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("$label: ", style: const TextStyle(fontWeight: FontWeight.bold)),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  void _showAddEditDialog([dynamic invoice]) {
    final isEdit = invoice != null;
    final api = Provider.of<ApiService>(context, listen: false);
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => SalesOrderDialog(
        clients: _clients,
        products: _products,
        invoice: invoice is Map ? Map<String, dynamic>.from(invoice) : null,
        isRawMaterial: _isRawMaterial,
        onSave: (Map<String, dynamic> payload) async {
          int? savedInvId;
          if (isEdit) {
            final ok = await api.updateInvoice(invoice['id'], payload);
            if (ok) savedInvId = invoice['id'];
          } else {
            savedInvId = await api.addInvoiceReturnId(payload);
          }
          if (savedInvId == null) {
            throw Exception("Error saving sales order. Check quantities.");
          }
        },
      ),
    ).then((saved) {
      if (saved == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEdit
                  ? "Sales Order updated successfully!"
                  : "Sales Order created successfully!",
            ),
            backgroundColor: Colors.green,
          ),
        );
        _loadData();
      }
    });
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Paid':
        return Colors.green;
      case 'Overpaid':
        return Colors.blue.shade700;
      case 'Partial':
        return Colors.orange;
      default:
        return Colors.red;
    }
  }

  void _showPaymentDialog(dynamic inv) {
    final double total = (inv['total_amount'] ?? 0).toDouble();
    final double initialPaid = (inv['paid_amount'] ?? 0).toDouble();
    final double initialDiscount = (inv['discount'] ?? 0).toDouble();
    final double initialBal = CalculationService.calculatePendingBalance(
      totalAmount: total,
      paidAmount: initialPaid,
      discount: initialDiscount,
    );

    final paidCtrl = TextEditingController(text: initialPaid > 0 ? initialPaid.toString() : '');
    final discCtrl = TextEditingController(text: initialDiscount > 0 ? initialDiscount.toString() : '');
    final balCtrl = TextEditingController(text: initialBal.toStringAsFixed(2));
    DateTime selectedPayDate = inv['payment_date'] != null
        ? (DateTime.tryParse(inv['payment_date']) ?? DateTime.now())
        : DateTime.now();

    List<String> pAccountNames = _paymentAccounts
        .map((a) => a['name']?.toString() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList();
    if (pAccountNames.isEmpty) {
      pAccountNames.add('Petty Cash');
    }
    String selectedPaymentAccount = inv['payment_account']?.toString() ?? '';
    if (selectedPaymentAccount.isEmpty || !pAccountNames.contains(selectedPaymentAccount)) {
      final defName = TransactionService.pickDefaultAccount(_paymentAccounts)?['name']?.toString().trim() ?? '';
      if (defName.isNotEmpty && pAccountNames.contains(defName)) {
        selectedPaymentAccount = defName;
      } else {
        selectedPaymentAccount = pAccountNames.contains('Petty Cash') ? 'Petty Cash' : pAccountNames.first;
      }
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          double p = double.tryParse(paidCtrl.text) ?? 0;
          double d = double.tryParse(discCtrl.text) ?? 0;
          double bal = double.tryParse(balCtrl.text) ??
              CalculationService.calculatePendingBalance(totalAmount: total, paidAmount: p, discount: d);

          return AlertDialog(
            title: const Text("Manage Payment"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Total Invoice: ${FormatService.currencySymbol}$total",
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const Divider(),
                TextField(
                  controller: paidCtrl,
                  decoration: const InputDecoration(labelText: "Paid Amount"),
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    double newP = double.tryParse(v) ?? 0;
                    double currentD = double.tryParse(discCtrl.text) ?? 0;
                    double newBal = CalculationService.calculatePendingBalance(totalAmount: total, paidAmount: newP, discount: currentD);
                    balCtrl.text = newBal.toStringAsFixed(2);
                    setDialogState(() {});
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: discCtrl,
                  decoration: const InputDecoration(labelText: "Discount"),
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    double currentP = double.tryParse(paidCtrl.text) ?? 0;
                    double newD = double.tryParse(v) ?? 0;
                    double newBal = CalculationService.calculatePendingBalance(totalAmount: total, paidAmount: currentP, discount: newD);
                    balCtrl.text = newBal.toStringAsFixed(2);
                    setDialogState(() {});
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: balCtrl,
                  decoration: const InputDecoration(labelText: "Balance Amount"),
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    double newB = double.tryParse(v) ?? 0;
                    double currentD = double.tryParse(discCtrl.text) ?? 0;
                    double newP = (total - currentD - newB).clamp(0.0, double.infinity);
                    paidCtrl.text = newP.toStringAsFixed(2);
                    setDialogState(() {});
                  },
                ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedPaymentAccount,
                  isExpanded: true,
                  labelText: "Payment Account",
                  decoration: const InputDecoration(
                    labelText: "Payment Account",
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  items: pAccountNames,
                  lookupCategory: "Payment Account",
                  onRefreshRequested: () async {
                    final pAccounts = await Provider.of<ApiService>(context, listen: false)
                        .getAppConfigurations(category: 'Payment Account', status: 'Active');
                    setDialogState(() {
                      _paymentAccounts = pAccounts;
                      pAccountNames = _paymentAccounts.map((a) => a['name']?.toString().trim() ?? '').where((n) => n.isNotEmpty).toList();
                    });
                  },
                  onChanged: (val) {
                    if (val != null) {
                      setDialogState(() {
                        if (!pAccountNames.contains(val)) pAccountNames.add(val);
                        selectedPaymentAccount = val;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text("Payment Date"),
                  subtitle: Text(
                    FormatService.formatDate(selectedPayDate),
                  ),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final dt = await showDatePicker(
                      context: context,
                      initialDate: selectedPayDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (dt != null) setDialogState(() => selectedPayDate = dt);
                  },
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      "Balance: ",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      "${FormatService.currencySymbol}${bal.toStringAsFixed(2)}",
                      style: TextStyle(
                        color: bal <= 0.01 ? Colors.green : Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      "Status: ",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      bal <= 0.01 ? "Paid" : (p > 0.01 ? "Partial" : "Unpaid"),
                      style: TextStyle(
                        color: bal <= 0.01 ? Colors.green : (p > 0.01 ? Colors.orange : Colors.red),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  final api = Provider.of<ApiService>(this.context, listen: false);
                  Navigator.pop(context);
                  setState(() => _isLoading = true);

                  double finalPaid = double.tryParse(paidCtrl.text) ?? 0;
                  double finalDisc = double.tryParse(discCtrl.text) ?? 0;
                  double finalBal = double.tryParse(balCtrl.text) ??
                      CalculationService.calculatePendingBalance(totalAmount: total, paidAmount: finalPaid, discount: finalDisc);
                  String status = "Unpaid";
                  if (finalBal <= 0.01 || (total > 0 && finalPaid + finalDisc >= total - 0.01)) {
                    status = "Paid";
                  } else if (finalPaid > 0.01) {
                    status = "Partial";
                  }

                  await api.recordPayment('sale', inv['id'], {
                    'paid_amount': finalPaid,
                    'discount': finalDisc,
                    'payment_status': status,
                    'payment_date': selectedPayDate.toIso8601String(),
                    'payment_account': selectedPaymentAccount,
                  });
                  _loadData();
                },
                child: const Text("Save Payment"),
              ),
            ],
          );
        },
      ),
    );
  }

  void _openCreateGstInvoiceFromSale(Map<String, dynamic> inv) {
    final fallbackClient = inv['client'] is Map
        ? Map<String, dynamic>.from(inv['client'])
        : <String, dynamic>{'company_name': 'Unknown'};
    final client = _clients.firstWhere(
      (c) => c['id'] == inv['client_id'],
      orElse: () => fallbackClient,
    );
    final rawItems = (inv['items'] as List?) ?? [];
    List<Map<String, dynamic>> itemsList = [];
    if (rawItems.isNotEmpty) {
      itemsList = rawItems.map((i) {
        final found = i['product_id'] != null
            ? _products.firstWhere(
                (p) => p != null && p['id'] == i['product_id'],
                orElse: () => <String, dynamic>{},
              )
            : <String, dynamic>{};
        String prodName = i['product']?['name']?.toString() ?? '';
        if (prodName.isEmpty) {
          prodName = found['name']?.toString() ?? '';
        }
        if (prodName.isEmpty) prodName = 'Item';
        final hsnVal = (i['product']?['hsn_code'] ??
                i['product']?['hsn'] ??
                found['hsn_code'] ??
                found['hsn'] ??
                i['hsn'] ??
                '')
            .toString();
        double gstRate = 0.0;
        if (i['product'] != null && i['product']['gst_rate'] != null) {
          gstRate = double.tryParse(i['product']['gst_rate'].toString()) ?? 0.0;
        } else if (found.isNotEmpty && found['gst_rate'] != null) {
          gstRate = double.tryParse(found['gst_rate'].toString()) ?? 0.0;
        } else if (i['gst_rate'] != null) {
          gstRate = double.tryParse(i['gst_rate'].toString()) ?? 0.0;
        }
        final double qty = (i['quantity'] as num?)?.toDouble() ??
            double.tryParse(i['quantity']?.toString() ?? '1') ??
            1.0;
        final double rawPpu = (i['price_per_unit'] as num?)?.toDouble() ??
            double.tryParse(i['price_per_unit']?.toString() ?? '0') ??
            0.0;
        final double storedAmt = (i['amount'] as num?)?.toDouble() ??
            double.tryParse(i['amount']?.toString() ?? '0') ??
            0.0;
        final double effectivePpu =
            (qty > 0 && storedAmt > 0 && ((qty * rawPpu - storedAmt).abs() > 0.5))
                ? (storedAmt / qty)
                : rawPpu;
        return {
          'name': prodName,
          'hsn': hsnVal,
          'quantity': qty,
          'price_per_unit': effectivePpu,
          'gst_rate': gstRate,
          'unit': (i['unit_type'] ?? found['primary_unit'] ?? '').toString(),
          'unit_type': (i['unit_type'] ?? found['primary_unit'] ?? '').toString(),
          'secondary_quantity': i['secondary_quantity']?.toString() ?? '',
          'secondary_unit': (i['secondary_unit'] ?? found['secondary_unit'] ?? '').toString(),
        };
      }).toList();
    } else {
      final total = (inv['total_amount'] as num?)?.toDouble() ?? 0.0;
      itemsList = [
        {
          'name': 'Sale Goods / Services',
          'hsn': '',
          'quantity': 1,
          'price_per_unit': total,
        },
      ];
    }

    final salePayload = <String, dynamic>{
      'saleId': inv['id'],
      'sale_order_date': inv['date'],
      'clientId': client['id'] ?? inv['client_id'],
      'clientName': client['company_name'],
      'clientGstin': client['gstin'],
      'clientState': client['state'],
      'clientAddress': client['address'],
      'clientPhone': client['phone'],
      'clientContact': client['contact_person'],
      'items': itemsList,
      'total_amount': inv['total_amount'],
      'paid_amount': inv['paid_amount'],
      'discount': inv['discount'],
      'payment_status': inv['payment_status'],
      'payment_account': inv['payment_account'],
      'remarks': inv['remarks'],
      'vehicle_no': inv['vehicle_no'],
      'lr_no': inv['lr_no'],
      'transporter': inv['transporter'],
      'freight_charges': inv['freight_charges'],
    };
    int? existingGstId;
    final saleId = inv['id'];
    if (saleId != null) {
      final match = _gstInvoices.firstWhere(
        (gi) => gi['sale_id'] == saleId && !InvoiceService.isExcludedGstInvoice(gi),
        orElse: () => <String, dynamic>{},
      );
      if (match.isNotEmpty) {
        existingGstId = match['id'] as int?;
      }
    }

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
              editInvoiceId: existingGstId,
              initialSaleData: existingGstId == null ? salePayload : null,
              onSaved: () {
                _loadData();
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

  Future<void> _openAddPaymentForSale(Map<String, dynamic> saleInv, Map<String, dynamic>? linkedGst) async {
    if (linkedGst != null && linkedGst['id'] != null) {
      final int gstId = (linkedGst['id'] as num).toInt();
      final fullGst = await InvoiceService().getGstInvoiceById(gstId) ?? linkedGst;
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
          invoice: fullGst,
          vendorOrCompany: comp,
        ),
      );
      if (paidOk == true && mounted) {
        _loadData();
      }
      return;
    }
    _showPaymentDialog(saleInv);
  }

  Future<void> _deleteInvoice(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Sales Order"),
        content: const SingleChildScrollView(
          child: Text(
            "Are you sure? This will reverse the stock deduction.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteInvoice(id);
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);

    final filtered = _invoices.where((inv) {
      if (_selectedClientId != null && inv['client_id'] != _selectedClientId)
        return false;
      if (_startDate != null && _endDate != null) {
        final d = DateTime.parse(inv['date']).toLocal();
        final dateOnly = DateTime(d.year, d.month, d.day);
        if (dateOnly.isBefore(_startDate!) || dateOnly.isAfter(_endDate!))
          return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // ... (Filters and list code follows)
        // Filter & Action Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          child: Row(
            children: [
              ActionChip(
                avatar: Icon(
                  Icons.filter_list,
                  size: 16,
                  color: (_startDate != null || _selectedClientId != null)
                      ? Colors.blue
                      : null,
                ),
                label: Text(
                  (_startDate != null || _selectedClientId != null)
                      ? "Filters Active"
                      : "Filters",
                ),
                onPressed: () => _showFilterSheet(),
              ),
              if (_startDate != null || _selectedClientId != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.red),
                    onPressed: () => setState(() {
                      _startDate = null;
                      _endDate = null;
                      _selectedClientId = null;
                    }),
                    tooltip: "Clear Filters",
                  ),
                ),
              const Spacer(),
              if (company.isSuperAdmin || company.hasPermission('sales', 'create'))
                ElevatedButton.icon(
                  onPressed: () => _showAddEditDialog(),
                  icon: const Icon(Icons.add),
                  label: const Text("New Sales Order"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Container(
          color: Colors.grey[200],
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
          child: Row(
            children: const [
              SizedBox(width: 40),
              SizedBox(
                width: 75,
                child: Text(
                  "Date",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Client",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Amount",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Status",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Invoice Status",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final inv = filtered[index];
              final client = _clients.firstWhere(
                (c) => c['id'] == inv['client_id'],
                orElse: () => <String, dynamic>{'company_name': 'Unknown'},
              );
              final dtStr = inv['date'] ?? '';
              final dt = dtStr.isNotEmpty
                  ? DateTime.parse(dtStr).toLocal()
                  : DateTime.now();

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: Builder(
                          builder: (context) {
                            final linkedGst = _getLinkedGst(inv);
                            final paySummary = InvoiceService.summarizeSalesOrderPayments(
                              saleOrder: inv,
                              gstInvoices: _gstInvoices,
                            );
                            final bool isPaid =
                                (paySummary['status'] ?? '').toString().trim().toLowerCase() == 'paid' ||
                                    ((paySummary['remainingBalance'] as num?)?.toDouble() ?? 0.0) <= 0.01;
                            final bool canPay = company.isSuperAdmin ||
                                company.hasPermission('sales.receipts', 'collect') ||
                                company.hasPermission('sales.invoices', 'edit') ||
                                company.hasPermission('sales', 'update');

                            return PopupMenuButton<String>(
                              icon: const Icon(Icons.more_vert, size: 20),
                              onSelected: (val) {
                                if (val == 'details') _showDetails(inv);
                                if (val == 'edit') _showAddEditDialog(inv);
                                if (val == 'payment') {
                                  _openAddPaymentForSale(
                                    Map<String, dynamic>.from(inv as Map),
                                    linkedGst,
                                  );
                                }
                                if (val == 'delete') _deleteInvoice(inv['id']);
                                if (val == 'create_gst') {
                                  _openCreateGstInvoiceFromSale(
                                    Map<String, dynamic>.from(inv as Map),
                                  );
                                }
                              },
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: 'details',
                                  child: ListTile(
                                    leading: Icon(Icons.info),
                                    title: Text("Details"),
                                  ),
                                ),
                                if (company.isSuperAdmin || company.hasPermission('sales', 'update'))
                                  const PopupMenuItem(
                                    value: 'edit',
                                    child: ListTile(
                                      leading: Icon(Icons.edit),
                                      title: Text("Edit"),
                                    ),
                                  ),
                                if (linkedGst == null &&
                                    (company.isSuperAdmin ||
                                        company.hasPermission('sales', 'create') ||
                                        company.hasPermission('sales', 'update')))
                                  const PopupMenuItem(
                                    value: 'create_gst',
                                    child: ListTile(
                                      leading: Icon(
                                        Icons.receipt,
                                        color: Colors.teal,
                                      ),
                                      title: Text("Create GST Invoice"),
                                    ),
                                  ),
                                if (linkedGst != null && !isPaid && canPay)
                                  const PopupMenuItem(
                                    value: 'payment',
                                    child: ListTile(
                                      leading: Icon(
                                        Icons.payments_outlined,
                                        color: Colors.orange,
                                      ),
                                      title: Text("Add Payment"),
                                    ),
                                  ),
                                if (company.isSuperAdmin || company.hasPermission('sales', 'delete'))
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: ListTile(
                                      leading: Icon(Icons.delete, color: Colors.red),
                                      title: Text(
                                        "Delete",
                                        style: TextStyle(color: Colors.red),
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: 75,
                        child: Text(
                          FormatService.formatDate(dt),
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: InkWell(
                          onTap: () {
                            final cId = inv['client_id'] ?? client['id'];
                            if (cId == null) return;
                            final cMap = client.isNotEmpty
                                ? Map<String, dynamic>.from(client)
                                : <String, dynamic>{'id': cId, 'company_name': client['company_name'] ?? 'Client'};
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PartyDetailScreen(
                                  partyType: 'client',
                                  party: cMap,
                                  onUpdated: _loadData,
                                ),
                              ),
                            );
                          },
                          child: Text(
                            client['company_name'] ?? 'Unknown',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: Colors.indigo.shade700,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Builder(
                          builder: (context) {
                            final summary = InvoiceService.summarizeSalesOrderPayments(
                              saleOrder: inv,
                              gstInvoices: _gstInvoices,
                            );
                            final double displayPaid = (summary['cumulativePaid'] as num).toDouble();
                            final double displayTotal = (summary['originalGrandTotal'] as num).toDouble();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "${FormatService.currencySymbol}${displayTotal.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green,
                                    fontSize: 11,
                                  ),
                                ),
                                if (displayPaid > 0)
                                  Text(
                                    "Paid: ${FormatService.currencySymbol}${displayPaid.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
                                    style: const TextStyle(
                                      fontSize: 9,
                                      color: Colors.blueGrey,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Builder(
                          builder: (context) {
                            final summary = InvoiceService.summarizeSalesOrderPayments(
                              saleOrder: inv,
                              gstInvoices: _gstInvoices,
                            );
                            final double balAmt = (summary['remainingBalance'] as num).toDouble();
                            final String displayStatus = summary['status'] as String;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayStatus,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: _getStatusColor(displayStatus),
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (displayStatus != 'Paid')
                                  Text(
                                    "Bal: ${FormatService.currencySymbol}${balAmt.toStringAsFixed(2)}",
                                    style: const TextStyle(
                                      fontSize: 9,
                                      color: Colors.red,
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: _hasGstInvoice(inv)
                                  ? Colors.green.shade50
                                  : Colors.red.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: _hasGstInvoice(inv)
                                    ? Colors.green.shade300
                                    : Colors.red.shade200,
                              ),
                            ),
                            child: Text(
                              _hasGstInvoice(inv) ? "Yes" : "No",
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: _hasGstInvoice(inv)
                                    ? Colors.green.shade700
                                    : Colors.red.shade700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          color: Colors.blueGrey[50],
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                "Sales Orders: ${filtered.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                "Total Revenue: ${FormatService.currencySymbol}${filtered.fold<double>(0, (sum, item) => sum + ((item['total_amount'] as num?)?.toDouble() ?? 0.0)).toStringAsFixed(2)}",
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.green,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- TAB 2: SALES INVOICES ---
class SalesInvoicesTab extends StatefulWidget {
  const SalesInvoicesTab({super.key});
  @override
  State<SalesInvoicesTab> createState() => _SalesInvoicesTabState();
}

class _SalesInvoicesTabState extends State<SalesInvoicesTab> {
  List<dynamic> _invoices = [];
  List<Map<String, dynamic>> _gstInvoices = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
    InvoiceService.gstInvoiceUpdateNotifier.addListener(_loadData);
  }

  @override
  void dispose() {
    InvoiceService.gstInvoiceUpdateNotifier.removeListener(_loadData);
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final invs = await api.getInvoices();
      final gstSvc = InvoiceService();
      final gstInvs = await gstSvc.getGstInvoices();
      if (mounted) {
        setState(() {
          _invoices = invs;
          _gstInvoices = gstInvs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  bool _hasGstInvoice(dynamic inv) {
    final int? saleId = inv['id'];
    if (saleId != null && _gstInvoices.any((gi) => gi['sale_id'] == saleId)) {
      return true;
    }
    return false;
  }

  Map<String, dynamic>? _linkedGst(dynamic inv) {
    final saleId = inv['id'];
    if (saleId == null) return null;
    final matches = _gstInvoices.where((gi) => gi['sale_id'] == saleId);
    return matches.isNotEmpty ? matches.first : null;
  }

  /// Per-item GST -> subtotal -> freight (if buyer) -> CGST/SGST/IGST -> round-off.
  /// Matches exactly the same logic used in Create GST Invoice form.
  Map<String, double> _computeTotals(dynamic inv, {bool isInter = false, Map<String, dynamic>? savedGst}) {
    if (savedGst != null && (savedGst['grand_total'] as num?) != null && (savedGst['grand_total'] as num).toDouble() > 0) {
      final sgSub = (savedGst['subtotal'] as num?)?.toDouble() ?? 0.0;
      final sgTaxable = (savedGst['taxable_amount'] as num?)?.toDouble() ?? sgSub;
      final sgCgst = (savedGst['cgst_amount'] as num?)?.toDouble() ?? 0.0;
      final sgSgst = (savedGst['sgst_amount'] as num?)?.toDouble() ?? 0.0;
      final sgIgst = (savedGst['igst_amount'] as num?)?.toDouble() ?? 0.0;
      return {
        'subtotal': sgSub,
        'taxable_amount': sgTaxable,
        'cgst': sgCgst,
        'sgst': sgSgst,
        'igst': sgIgst,
        'gst_amount': sgCgst + sgSgst + sgIgst,
        'loading': (savedGst['loading_charges'] as num?)?.toDouble() ?? 0.0,
        'freight': (savedGst['freight_charges'] as num?)?.toDouble() ?? 0.0,
        'round_off': (savedGst['round_off'] as num?)?.toDouble() ?? 0.0,
        'grand_total': (savedGst['grand_total'] as num).toDouble(),
      };
    }
    final items = (inv['items'] as List?) ?? [];
    double subtotal = 0.0;
    double cgst = 0.0;
    double sgst = 0.0;
    double igst = 0.0;
    double gstAmount = 0.0;

    for (final item in items) {
      final qty = (item['quantity'] as num?)?.toDouble() ?? 0.0;
      final rate = (item['price_per_unit'] as num?)?.toDouble() ?? 0.0;
      final discount = (item['discount'] as num?)?.toDouble() ?? 0.0;
      final itemAmount = (qty * rate) - discount;
      subtotal += itemAmount;
      final itemGstRate = (item['gst_rate'] as num?)?.toDouble() ?? 0.0;
      if (itemGstRate > 0) {
        final taxRes = CalculationService.calculateGST(
          taxableAmount: itemAmount,
          gstRatePercentage: itemGstRate,
          isInterState: isInter,
        );
        cgst += taxRes['cgst']!;
        sgst += taxRes['sgst']!;
        igst += taxRes['igst']!;
        gstAmount += taxRes['total_tax']!;
      }
    }

    final freight = (inv['freight_charges'] as num?)?.toDouble() ?? 0.0;
    final loading = (inv['loading_charges'] as num?)?.toDouble() ?? 0.0;
    final freightPaidBy = CalculationService.normalizeFreightPaidBy(
      inv['freight_paid_by']?.toString(),
      isSales: true,
    );
    final summary = CalculationService.calculateSalesInvoiceSummary(
      subtotal: subtotal,
      loadingCharges: loading,
      freightCharges: freight,
      freightPaidBy: freightPaidBy,
      itemCgst: cgst,
      itemSgst: sgst,
      itemIgst: igst,
      freightGstRate: (inv['gst_rate'] as num?)?.toDouble() ?? 0.0,
      isInterState: isInter,
    );

    return {
      'subtotal': subtotal,
      'taxable_amount': summary['taxable_amount']!,
      'cgst': summary['cgst']!,
      'sgst': summary['sgst']!,
      'igst': summary['igst']!,
      'gst_amount': summary['gst_amount']!,
      'loading': summary['loading_charges']!,
      'freight': summary['freight_charges']!,
      'round_off': summary['round_off']!,
      'grand_total': summary['grand_total']!,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    if (_invoices.isEmpty) {
      return const Center(
        child: Text(
          'No sales invoices yet.\nCreate one from the Sales Order tab.',
          textAlign: TextAlign.center,
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(8),
      itemCount: _invoices.length,
      itemBuilder: (context, i) {
        final inv = _invoices[i];
        final dtStr = inv['date'] ?? '';
        final datePart = dtStr.isNotEmpty ? dtStr.split('T')[0] : 'Unknown';
        final bool hasInvoice = _hasGstInvoice(inv);
        final tabSummary = InvoiceService.summarizeSalesOrderPayments(
          saleOrder: inv,
          gstInvoices: _gstInvoices,
        );
        final gstInv = tabSummary['latestGst'] as Map<String, dynamic>? ?? _linkedGst(inv);
        final bool isInter =
            gstInv != null ? ((gstInv['is_inter_state'] ?? 0) == 1) : false;
        final totals = _computeTotals(inv, isInter: isInter, savedGst: gstInv);
        final double origGrandTotal =
            (tabSummary['originalGrandTotal'] as num).toDouble() > 0 && hasInvoice
                ? (tabSummary['originalGrandTotal'] as num).toDouble()
                : totals['grand_total']!;
        final double tabPaid = (tabSummary['cumulativePaid'] as num).toDouble();
        final double tabDisc = (tabSummary['discount'] as num).toDouble();
        final double tabBal = (origGrandTotal - tabPaid - tabDisc)
            .clamp(0.0, double.infinity);
        final String tabStatus = (tabBal <= 0.01 && origGrandTotal > 0)
            ? 'Paid'
            : (tabPaid > 0.01 ? 'Partial' : 'Unpaid');
        final items = (inv['items'] as List?) ?? [];

        final custName = gstInv?['customer_name']?.toString() ??
            inv['client']?['company_name']?.toString() ??
            'Unknown';
        final custGstin = gstInv?['customer']?['gstin']?.toString() ??
            inv['client']?['gstin']?.toString() ??
            '';
        final custState = gstInv?['customer']?['state']?.toString() ??
            inv['client']?['state']?.toString() ??
            '';
        final custAddress = gstInv?['customer']?['address']?.toString() ??
            inv['client']?['address']?.toString() ??
            '';
        final custPhone = gstInv?['customer']?['phone']?.toString() ??
            inv['client']?['phone']?.toString() ??
            '';

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          elevation: 2,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // â”€â”€â”€ Invoice Header â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                Row(
                  children: [
                    Icon(Icons.receipt_long,
                        color: Colors.teal.shade700, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        gstInv?['invoice_no']?.toString() ??
                            'Sales Invoice #${inv['id']}',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: hasInvoice
                            ? Colors.green.shade50
                            : Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: hasInvoice
                              ? Colors.green.shade300
                              : Colors.orange.shade300,
                        ),
                      ),
                      child: Text(
                        hasInvoice ? 'GST Invoice: Yes' : 'GST Invoice: No',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: hasInvoice
                              ? Colors.green.shade700
                              : Colors.orange.shade700,
                        ),
                      ),
                    ),
                  ],
                ),

                // â”€â”€â”€ Invoice Details â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                const SizedBox(height: 6),
                _detailRow('Date', datePart),
                Builder(
                  builder: (context) => _detailRow('Payment Status', tabStatus),
                ),
                if (gstInv?['due_date'] != null &&
                    gstInv!['due_date'].toString().isNotEmpty)
                  _detailRow('Due Date', gstInv['due_date'].toString()),
                if (gstInv?['place_of_supply'] != null &&
                    gstInv!['place_of_supply'].toString().isNotEmpty)
                  _detailRow('Place of Supply',
                      gstInv['place_of_supply'].toString()),

                // â”€â”€â”€ Customer Details â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                const SizedBox(height: 8),
                _sectionLabel('Customer Details'),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(
                        width: 120,
                        child: Text('Name',
                            style: TextStyle(
                                fontWeight: FontWeight.w500, fontSize: 13)),
                      ),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            final cId = inv['client_id'] ?? gstInv?['client_id'] ?? gstInv?['customer_id'];
                            if (cId == null) return;
                            final cMap = inv['client'] is Map
                                ? Map<String, dynamic>.from(inv['client'] as Map)
                                : <String, dynamic>{'id': cId, 'company_name': custName};
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PartyDetailScreen(
                                  partyType: 'client',
                                  party: cMap,
                                  onUpdated: _loadData,
                                ),
                              ),
                            );
                          },
                          child: Text(
                            custName,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.indigo.shade700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (custGstin.isNotEmpty) _detailRow('GSTIN', custGstin),
                if (custState.isNotEmpty) _detailRow('State', custState),
                if (custAddress.isNotEmpty)
                  _detailRow('Address', custAddress),
                if (custPhone.isNotEmpty) _detailRow('Phone', custPhone),
                _detailRow('GST Type',
                    isInter ? 'Inter-State (IGST)' : 'Intra-State (CGST+SGST)'),

                // â”€â”€â”€ Item Details â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                const SizedBox(height: 8),
                _sectionLabel('Item Details'),
                ...items.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final it = entry.value;
                  final prodName = CalculationService.formatProductDisplayName(
                    it['product']?['name'] ??
                        it['description'] ??
                        it['name'] ??
                        'Item ${idx + 1}',
                    product: it['product'],
                    item: it,
                  );
                  final hsn = it['product']?['hsn_code']?.toString() ??
                      it['product']?['hsn']?.toString() ??
                      it['hsn']?.toString() ??
                      '';
                  final qty = (it['quantity'] as num?)?.toDouble() ?? 0.0;
                  final rate =
                      (it['price_per_unit'] as num?)?.toDouble() ?? 0.0;
                  final discount =
                      (it['discount'] as num?)?.toDouble() ?? 0.0;
                  final gstRate =
                      (it['gst_rate'] as num?)?.toDouble() ?? 0.0;
                  final storedAmt = (it['amount'] as num?)?.toDouble();
                  final amount = (storedAmt != null && storedAmt > 0)
                      ? (storedAmt - discount)
                      : ((qty * rate) - discount);
                  final unit = it['unit_type']?.toString() ??
                      it['unit']?.toString() ??
                      '';
                  final secQty = it['secondary_quantity'];
                  final secUnit =
                      it['secondary_unit']?.toString() ?? '';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${idx + 1}. $prodName'
                          '${hsn.isNotEmpty ? ' [HSN: $hsn]' : ''}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Qty: $qty'
                                '${unit.isNotEmpty ? ' $unit' : ''}'
                                '${secQty != null && secQty.toString().isNotEmpty ? ' ($secQty $secUnit)' : ''}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                'Rate: ${FormatService.currencySymbol}$rate',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            if (gstRate > 0)
                              Text(
                                'GST: $gstRate%',
                                style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.orange.shade800),
                              ),
                          ],
                        ),
                        if (discount > 0)
                          Text(
                            'Discount: ${FormatService.currencySymbol}${discount.toStringAsFixed(2)}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'Amount: ${FormatService.currencySymbol}${amount.toStringAsFixed(2)}',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  );
                }),

                // â”€â”€â”€ Grand Total Summary â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.teal.shade200),
                  ),
                  child: Column(
                    children: [
                      _summaryRow('Sub Total', totals['subtotal']!),
                      if (CalculationService.isFreightChargesEnabled(gstInv?['freight_paid_by']?.toString()) &&
                          ((totals['loading'] ?? 0) > 0 || (totals['freight'] ?? 0) > 0)) ...[
                        if ((totals['loading'] ?? 0) > 0)
                          _summaryRow(
                            CalculationService.shouldDeductFreightCharges(gstInv?['freight_paid_by']?.toString(), isSales: true)
                                ? 'Less: Loading (Buyer)'
                                : 'Loading Charges (Seller)',
                            CalculationService.shouldDeductFreightCharges(gstInv?['freight_paid_by']?.toString(), isSales: true)
                                ? -(totals['loading']!)
                                : totals['loading']!,
                          ),
                        if ((totals['freight'] ?? 0) > 0)
                          _summaryRow(
                            CalculationService.shouldDeductFreightCharges(gstInv?['freight_paid_by']?.toString(), isSales: true)
                                ? 'Less: Freight (Buyer)'
                                : 'Freight Charges (Seller)',
                            CalculationService.shouldDeductFreightCharges(gstInv?['freight_paid_by']?.toString(), isSales: true)
                                ? -(totals['freight']!)
                                : totals['freight']!,
                          ),
                        _summaryRow(
                            'Taxable Amount', totals['taxable_amount']!),
                      ],
                      if (isInter && totals['igst']! > 0)
                        _summaryRow('IGST', totals['igst']!)
                      else ...[
                        if (totals['cgst']! > 0)
                          _summaryRow('CGST', totals['cgst']!),
                        if (totals['sgst']! > 0)
                          _summaryRow('SGST', totals['sgst']!),
                      ],
                      if ((totals['round_off'] ?? 0).abs() > 0.001)
                        _summaryRow('Round Off', totals['round_off']!),
                      const Divider(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'GRAND TOTAL',
                            style: TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          Text(
                            '${FormatService.currencySymbol}${origGrandTotal.toStringAsFixed(origGrandTotal == origGrandTotal.roundToDouble() ? 0 : 2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 17,
                              color: Colors.teal.shade800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Paid: ${FormatService.currencySymbol}${tabPaid.toStringAsFixed(2)}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.blueGrey),
                          ),
                          Text(
                            'Balance: ${FormatService.currencySymbol}${tabBal.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: tabBal <= 0.01 ? Colors.green.shade700 : Colors.red.shade700,
                            ),
                          ),
                        ],
                      ),
                      if (gstInv != null && gstInv['id'] != null)
                        InvoicePaymentHistoryCard(
                          invoiceId: (gstInv['id'] is num) ? (gstInv['id'] as num).toInt() : int.tryParse(gstInv['id'].toString()) ?? 0,
                          isPurchase: false,
                          grandTotal: origGrandTotal,
                          dense: true,
                          knownTotalPaid: tabPaid,
                          fallbackDate: gstInv['date'] ?? inv['date'],
                          fallbackAccount: gstInv['payment_account']?.toString(),
                        ),
                    ],
                  ),
                ),

                // â”€â”€â”€ Print / PDF â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final api = Provider.of<ApiService>(context,
                            listen: false);
                        final fullInv =
                            await api.getInvoiceById(inv['id']);
                        final clients = await api.getClients();
                        final client = clients.firstWhere(
                          (c) => c['id'] == inv['client_id'],
                          orElse: () => <String, dynamic>{'company_name': custName},
                        );
                        final comp =
                            await api.getCompanyProfile() ?? {};
                        if (context.mounted && fullInv != null) {
                          await showDialog(
                            context: context,
                            builder: (ctx) => InvoiceSuccessDialog(
                              invoice: fullInv,
                              client: client,
                              company: comp,
                            ),
                          );
                        }
                        _loadData();
                      },
                      icon: const Icon(Icons.print, size: 16),
                      label: const Text('Print / PDF'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionLabel(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            Container(width: 4, height: 16, color: Colors.teal.shade700),
            const SizedBox(width: 6),
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
      );

  Widget _detailRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 120,
              child: Text('$label:',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 12)),
            ),
            Expanded(
                child:
                    Text(value, style: const TextStyle(fontSize: 12))),
          ],
        ),
      );

  Widget _summaryRow(String label, double value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12)),
            Text('${FormatService.currencySymbol}${value.toStringAsFixed(2)}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 12)),
          ],
        ),
      );
}
// --- TAB 3: CLIENTS ---
class ClientsTab extends StatefulWidget {
  const ClientsTab({super.key});
  @override
  State<ClientsTab> createState() => _ClientsTabState();
}

class _ClientsTabState extends State<ClientsTab> {
  List<dynamic> _clients = [];
  List<String> _customerGroups = ['None'];
  Map<int, Map<String, dynamic>> _clientPeriodBalances = {};
  String? _activePeriodName;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    InvoiceService.gstInvoiceUpdateNotifier.addListener(_onExternalClientUpdate);
    SyncService.dataChangeNotifier.addListener(_onExternalClientUpdate);
    _loadClients();
  }

  void _onExternalClientUpdate() {
    if (mounted) _loadClients();
  }

  @override
  void dispose() {
    InvoiceService.gstInvoiceUpdateNotifier.removeListener(_onExternalClientUpdate);
    SyncService.dataChangeNotifier.removeListener(_onExternalClientUpdate);
    super.dispose();
  }

  Future<void> _loadClients() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final clients = await api.getClients();
      final groupConfigs = await api.getAppConfigurations(category: 'Customer Group', status: 'Active');
      
      List<String> groups = ['None'];
      for (var g in groupConfigs) {
        if (g['name'] != null && g['name'].toString().isNotEmpty && g['name'] != 'None') {
          groups.add(g['name'].toString());
        }
      }

      Map<int, Map<String, dynamic>> pMap = {};
      String? pName;
      try {
        final pResp = await api.getEntityPeriodBalances('client');
        if (pResp != null) {
          if (pResp['period'] is Map) {
            pName = (pResp['period'] as Map)['name']?.toString();
          }
          for (final row in (pResp['items'] as List?) ?? []) {
            if (row is Map) {
              final cid = (row['entity_id'] is num)
                  ? (row['entity_id'] as num).toInt()
                  : int.tryParse(row['entity_id']?.toString() ?? '');
              if (cid != null) pMap[cid] = Map<String, dynamic>.from(row);
            }
          }
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _clients = clients;
          _customerGroups = groups;
          _clientPeriodBalances = pMap;
          _activePeriodName = pName;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showDetails(dynamic client) {
    List<dynamic> banks = [];
    List<dynamic> upis = [];
    try {
      if (client['bank_accounts'] != null)
        banks = jsonDecode(client['bank_accounts']);
      if (client['upi_ids'] != null) upis = jsonDecode(client['upi_ids']);
    } catch (_) {}
    final int? cid = (client['id'] is num)
        ? (client['id'] as num).toInt()
        : int.tryParse(client['id']?.toString() ?? '');
    final pBal = cid != null ? _clientPeriodBalances[cid] : null;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(client['company_name']),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _infoRow("Contact Person", client['contact_person'] ?? '-'),
                _infoRow("Phone", client['phone'] ?? '-'),
                _infoRow("Address", client['address'] ?? '-'),
                _infoRow("GSTIN", client['gstin'] ?? '-'),
                _infoRow("State", client['state'] ?? '-'),
                if (pBal != null) ...[
                  const Divider(),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.indigo.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.indigo.shade200),
                    ),
                    child: Builder(builder: (context) {
                      final double openAmt = ((pBal['opening_balance'] ?? pBal['opening_amount']) as num? ?? 0).toDouble();
                      final double openSettled = (pBal['opening_settled'] as num? ?? 0).toDouble();
                      final double openRem = (pBal['opening_remaining'] as num? ?? (openAmt - openSettled)).toDouble();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Account Balance${_activePeriodName != null ? ' ($_activePeriodName)' : ''}',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.indigo.shade900),
                          ),
                          const SizedBox(height: 4),
                          _infoRow("Opening Balance", "${FormatService.formatCurrency(openAmt)} (${pBal['opening_direction'] == 'credit' ? 'Cr' : 'Dr'})"),
                          if (openSettled > 0.005)
                            _infoRow("Opening Settled", FormatService.formatCurrency(openSettled)),
                          if (openSettled > 0.005 || openRem > 0.005)
                            _infoRow("Remaining Opening Due", FormatService.formatCurrency(openRem < 0 ? 0 : openRem)),
                          _infoRow("Sales / Debits", FormatService.formatCurrency((pBal['total_increases'] as num? ?? 0).toDouble())),
                          _infoRow("Receipts / Credits", FormatService.formatCurrency((pBal['total_decreases'] as num? ?? 0).toDouble())),
                          _infoRow("Total Outstanding (Closing)", "${FormatService.formatCurrency(((pBal['closing_balance'] ?? pBal['closing_amount']) as num? ?? 0).toDouble())} (${pBal['closing_direction'] == 'credit' ? 'Cr' : 'Dr'})"),
                        ],
                      );
                    }),
                  ),
                ],
                const Divider(),
                const Text(
                  "Bank Accounts",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                if (banks.isEmpty)
                  const Text(
                    "No bank accounts added",
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ...banks.map(
                  (b) => Card(
                    color: Colors.blue.withOpacity(0.05),
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "${b['bank_name']} (${b['ac_type']})",
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text("A/C: ${b['ac_no']}"),
                          Text("IFSC: ${b['ifsc']}"),
                          Text("Address: ${b['bank_address']}"),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  "UPI IDs",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.deepPurple,
                  ),
                ),
                if (upis.isEmpty)
                  const Text(
                    "No UPI IDs added",
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ...upis.map(
                  (u) => ListTile(
                    dense: true,
                    leading: const Icon(Icons.payment, size: 16),
                    title: Text(u['upi_id']),
                    subtitle: Text(u['label']),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (cid != null)
            TextButton.icon(
              icon: const Icon(Icons.receipt_long, size: 16),
              label: const Text('Transactions & Ledger'),
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  this.context,
                  MaterialPageRoute(
                    builder: (_) => FinancialPeriodLedgerScreen(
                      initialEntityType: 'client',
                      initialEntityId: cid,
                      screenTitle: 'Client Financial Period Ledger',
                    ),
                  ),
                ).then((_) => _loadClients());
              },
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Close"),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        children: [
          Text(
            "$label: ",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  Future<void> _showAddEditDialog([dynamic client]) async {
    final res = await showQuickClientFormDialog(
      context,
      client: client,
      initialCustomerGroups: _customerGroups,
    );
    if (res != null && mounted) {
      await _loadClients();
    }
  }

  Future<void> _deleteClient(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Client"),
        content: const SingleChildScrollView(
          child: Text(
            "Are you sure? This will not remove their sales history.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final api = Provider.of<ApiService>(this.context, listen: false);
      final messenger = ScaffoldMessenger.of(this.context);
      setState(() => _isLoading = true);
      try {
        await api.deleteClient(id);
        await _loadClients();
      } catch (e) {
        if (mounted) {
          setState(() => _isLoading = false);
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade700,
              content: Text('Error deleting client: ${e.toString().replaceAll('Exception:', '').trim()}'),
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final cp = Provider.of<CompanyProvider>(context);
    final canCreate = cp.isSuperAdmin ||
        cp.hasPermission('sales.customers', 'create') ||
        cp.hasPermission('sales.customers', 'manage') ||
        cp.hasPermission('sales', 'create') ||
        cp.hasPermission('sales', 'manage');
    final canEdit = cp.isSuperAdmin ||
        cp.hasPermission('sales.customers', 'edit') ||
        cp.hasPermission('sales.customers', 'manage') ||
        cp.hasPermission('sales', 'update') ||
        cp.hasPermission('sales', 'manage');
    final canDelete = cp.isSuperAdmin ||
        cp.hasPermission('sales.customers', 'delete') ||
        cp.hasPermission('sales.customers', 'manage') ||
        cp.hasPermission('sales', 'delete') ||
        cp.hasPermission('sales', 'manage');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Total Clients: ${_clients.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (cp.hasSuperAdminAuthority ||
                      cp.hasPermission('ledger.periods', 'view') ||
                      cp.hasPermission('ledger', 'read'))
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const FinancialPeriodLedgerScreen(
                              initialEntityType: 'client',
                              screenTitle: 'Client Period Balances & Ledgers',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.account_balance_outlined, size: 18),
                      label: const Text("Client Ledger"),
                    ),
                  if (canCreate)
                    ElevatedButton.icon(
                      onPressed: () => _showAddEditDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text("Add Client"),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Container(
          color: Colors.grey[200],
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
          child: Row(
            children: const [
              SizedBox(width: 40),
              SizedBox(
                width: 30,
                child: Text(
                  "S.No",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Company Name",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Contact Info",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Address",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _clients.length,
            itemBuilder: (context, index) {
              final c = _clients[index];
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (val) {
                            if (val == 'details') {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => PartyDetailScreen(
                                    partyType: 'client',
                                    party: Map<String, dynamic>.from(c as Map),
                                    onUpdated: _loadClients,
                                    onEdit: canEdit ? () => _showAddEditDialog(c) : null,
                                  ),
                                ),
                              );
                            }
                            if (val == 'edit') _showAddEditDialog(c);
                            if (val == 'delete') {
                              final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id'].toString());
                              if (cid != null) _deleteClient(cid);
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            if (canEdit)
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit),
                                  title: Text("Edit"),
                                ),
                              ),
                            if (canDelete)
                              const PopupMenuItem(
                                value: 'delete',
                                child: ListTile(
                                  leading: Icon(Icons.delete, color: Colors.red),
                                  title: Text(
                                    "Delete",
                                    style: TextStyle(color: Colors.red),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 30,
                        child: Text(
                          "${index + 1}",
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: InkWell(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PartyDetailScreen(
                                  partyType: 'client',
                                  party: Map<String, dynamic>.from(c as Map),
                                  onUpdated: _loadClients,
                                  onEdit: canEdit ? () => _showAddEditDialog(c) : null,
                                ),
                              ),
                            );
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c['company_name'] ?? 'Unknown',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.indigo.shade800,
                                ),
                              ),
                              if (_clientPeriodBalances[(c['id'] is num) ? (c['id'] as num).toInt() : int.tryParse(c['id']?.toString() ?? '')] case final pBal?)
                                Text(
                                  'Op: ${FormatService.formatCurrency(((pBal['opening_balance'] ?? pBal['opening_amount']) as num? ?? 0).toDouble())} ${pBal['opening_direction'] == 'credit' ? 'Cr' : 'Dr'} • Cl: ${FormatService.formatCurrency(((pBal['closing_balance'] ?? pBal['closing_amount']) as num? ?? 0).toDouble())} ${pBal['closing_direction'] == 'credit' ? 'Cr' : 'Dr'}',
                                  style: TextStyle(fontSize: 10.5, color: Colors.indigo.shade700, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c['contact_person'] ?? '-',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              c['phone'] ?? '-',
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.blue,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          c['address'] ?? '-',
                          style: const TextStyle(fontSize: 11),
                          overflow: TextOverflow.ellipsis,
                        ),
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

class _SalesOrderItemDraft {
  int? productId;
  int? subTypeId;
  String? subTypeName;
  String primaryUnit;
  String secondaryUnit;
  double conversionFactor;
  bool autoConvert;
  String qtySource;
  String priceSource;
  String reverseSolveMode = 'auto';
  String? reverseHint;
  bool isUpdating = false;

  final TextEditingController qtyCtrl;
  final TextEditingController secQtyCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController secPriceCtrl;
  final TextEditingController totalCtrl;

  _SalesOrderItemDraft({
    this.productId,
    this.subTypeId,
    this.subTypeName,
    this.primaryUnit = '',
    this.secondaryUnit = '',
    this.conversionFactor = 1.0,
    this.autoConvert = false,
    String initialQty = '',
    String initialSecQty = '',
    String initialPrice = '',
    String initialSecPrice = '',
    String initialTotal = '',
  }) : qtySource = 'primary',
       priceSource = 'primary',
       qtyCtrl = TextEditingController(text: initialQty),
       secQtyCtrl = TextEditingController(text: initialSecQty),
       priceCtrl = TextEditingController(text: initialPrice),
       secPriceCtrl = TextEditingController(text: initialSecPrice),
       totalCtrl = TextEditingController(text: initialTotal);

  bool get hasSecondaryUnit {
    final s = secondaryUnit.trim();
    if (!CalculationService.hasSecondaryUnit(s)) return false;
    return primaryUnit.trim().toLowerCase() != s.toLowerCase();
  }

  void dispose() {
    qtyCtrl.dispose();
    secQtyCtrl.dispose();
    priceCtrl.dispose();
    secPriceCtrl.dispose();
    totalCtrl.dispose();
  }
}

typedef SalesOrderSaveCallback = Future<void> Function(Map<String, dynamic> payload);

/// Dialog for creating/editing a Sales Order with bidirectional Primary & Secondary unit calculation.
class SalesOrderDialog extends StatefulWidget {
  final List<dynamic> clients;
  final List<dynamic> products;
  final Map<String, dynamic>? invoice;
  final bool Function(dynamic prod) isRawMaterial;
  final SalesOrderSaveCallback onSave;

  const SalesOrderDialog({
    super.key,
    required this.clients,
    required this.products,
    this.invoice,
    required this.isRawMaterial,
    required this.onSave,
  });

  @override
  State<SalesOrderDialog> createState() => _SalesOrderDialogState();
}

class _SalesOrderDialogState extends State<SalesOrderDialog> {
  final _coordinator = FormValidationCoordinator();
  int? _selectedClientId;
  late List<dynamic> _clientsList;
  late DateTime _selectedDate;
  late final TextEditingController _notesCtrl;
  late final TextEditingController _remarksCtrl;
  late final TextEditingController _vehicleNoCtrl;
  late final TextEditingController _lrNoCtrl;
  late final TextEditingController _transporterCtrl;
  late final TextEditingController _freightChargesCtrl;
  late final TextEditingController _freightGstCtrl;
  late final TextEditingController _bankDetailsCtrl;
  final List<_SalesOrderItemDraft> _items = [];
  List<Map<String, dynamic>> _allSubTypes = [];
  double? _manualGrandTotal;
  final _manualGrandTotalCtrl = TextEditingController();
  bool _isSaving = false;
  String? _errorMessage;

  void _resetManualGrandTotal() {
    _manualGrandTotal = null;
    if (_manualGrandTotalCtrl.text.isNotEmpty) {
      _manualGrandTotalCtrl.clear();
    }
  }

  bool get _isEdit => widget.invoice != null;

  int? _toIntVal(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString());
  }

  bool _isProductAutoConvert(Map<String, dynamic>? prod) =>
      CalculationService.isProductAutoConvert(prod);

  List<Map<String, dynamic>> _subTypesForProduct(int? productId) {
    final prod = _findProduct(productId);
    final typeId = _toIntVal(prod?['type_id'] ?? prod?['product_type']?['id']);
    if (typeId == null) return [];
    return _allSubTypes.where((st) => _toIntVal(st['product_type_id']) == typeId).toList();
  }

  @override
  void initState() {
    super.initState();
    final seenSubIds = <dynamic>{};
    for (final pr in widget.products) {
      final pt = pr['product_type'];
      if (pt is Map && pt['sub_types'] is List) {
        for (final st in (pt['sub_types'] as List)) {
          if (st is Map && seenSubIds.add(st['id'])) {
            _allSubTypes.add(Map<String, dynamic>.from(st));
          }
        }
      }
    }
    try {
      Provider.of<ApiService>(context, listen: false).getProductSubTypes().then((rows) {
        if (mounted && rows.isNotEmpty) {
          setState(() => _allSubTypes = rows);
        }
      }).catchError((_) {});
    } catch (_) {}
    final inv = widget.invoice;
    _clientsList = List<dynamic>.from(widget.clients);
    _selectedClientId = _isEdit
        ? inv!['client_id'] as int?
        : (_clientsList.isNotEmpty ? _clientsList.first['id'] as int? : null);
    _notesCtrl = TextEditingController(
      text: _isEdit ? (inv!['additional_notes']?.toString() ?? '') : '',
    );
    _remarksCtrl = TextEditingController(
      text: _isEdit ? (inv!['remarks']?.toString() ?? '') : '',
    );
    _vehicleNoCtrl = TextEditingController(
      text: _isEdit ? (inv!['vehicle_no']?.toString() ?? '') : '',
    );
    _lrNoCtrl = TextEditingController(
      text: _isEdit ? (inv!['lr_no']?.toString() ?? '') : '',
    );
    _transporterCtrl = TextEditingController(
      text: _isEdit ? (inv!['transporter']?.toString() ?? '') : '',
    );
    _freightChargesCtrl = TextEditingController(
      text: _isEdit ? (inv!['freight_charges']?.toString() ?? '') : '',
    );
    _freightGstCtrl = TextEditingController(
      text: _isEdit ? (inv!['freight_gst']?.toString() ?? '') : '',
    );
    _bankDetailsCtrl = TextEditingController(
      text: _isEdit ? (inv!['bank_details']?.toString() ?? '') : '',
    );
    _selectedDate = (_isEdit && inv!['date'] != null)
        ? (DateTime.tryParse(inv['date'].toString()) ?? DateTime.now())
        : DateTime.now();

    if (_isEdit && inv!['items'] is List && (inv['items'] as List).isNotEmpty) {
      for (final raw in (inv['items'] as List)) {
        final it = Map<String, dynamic>.from(raw as Map);
        final pid = (it['product_id'] ?? it['product']?['id']) as int?;
        final prod = _findProduct(pid);
        final pUnit = _resolvePrimaryUnit(prod, it['primary_unit'] ?? it['unit_type']);
        final sUnit = _resolveSecondaryUnit(prod, it['secondary_unit']);
        final conv = _resolveConversionFactor(prod);

        final rawQ = it['quantity']?.toString() ?? '0';
        final rawSQ = it['secondary_quantity']?.toString() ?? '';
        final rawP = it['price_per_unit']?.toString() ?? '0';
        final rawSP = it['secondary_price_per_unit']?.toString() ?? '';

        final draft = _SalesOrderItemDraft(
          productId: pid,
          subTypeId: _toIntVal(it['sub_type_id']) ?? _toIntVal(prod?['sub_type_id']),
          subTypeName: it['sub_type_name']?.toString() ?? prod?['sub_type']?['name']?.toString(),
          primaryUnit: pUnit,
          secondaryUnit: sUnit,
          conversionFactor: conv,
          autoConvert: _isProductAutoConvert(prod),
          initialQty: rawQ,
          initialSecQty: rawSQ,
          initialPrice: rawP,
          initialSecPrice: rawSP,
        );
        _populateMissingSecondaryValues(draft);
        _items.add(draft);
      }
      if (FormatService.isSalesTotalEditable) {
        double rawSum = 0.0;
        for (final it in _items) {
          rawSum += _computeItemAmount(it);
        }
        final savedTot = (inv['total_amount'] as num?)?.toDouble();
        if (savedTot != null && (savedTot - rawSum).abs() > 0.01) {
          _manualGrandTotal = savedTot;
          _manualGrandTotalCtrl.text = savedTot.toStringAsFixed(savedTot == savedTot.roundToDouble() ? 0 : 2);
        }
      }
    } else {
      _items.add(_SalesOrderItemDraft());
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _notesCtrl.dispose();
    _remarksCtrl.dispose();
    _vehicleNoCtrl.dispose();
    _lrNoCtrl.dispose();
    _transporterCtrl.dispose();
    _freightChargesCtrl.dispose();
    _freightGstCtrl.dispose();
    _bankDetailsCtrl.dispose();
    _manualGrandTotalCtrl.dispose();
    for (final it in _items) {
      it.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic>? _findProduct(int? productId) {
    if (productId == null) return null;
    for (final p in widget.products) {
      if (p != null &&
          (p['id'] == productId || p['id'].toString() == productId.toString())) {
        return Map<String, dynamic>.from(p as Map);
      }
    }
    return null;
  }

  String _resolvePrimaryUnit(Map<String, dynamic>? prod, dynamic fallback) {
    final pVal = prod?['primary_unit']?.toString().trim() ?? '';
    if (pVal.isNotEmpty) return pVal;
    final fVal = fallback?.toString().trim() ?? '';
    return fVal;
  }

  String _resolveSecondaryUnit(Map<String, dynamic>? prod, dynamic fallback) {
    final sVal = prod?['secondary_unit']?.toString().trim() ?? '';
    if (CalculationService.hasSecondaryUnit(sVal)) return sVal;
    final fVal = fallback?.toString().trim() ?? '';
    return CalculationService.hasSecondaryUnit(fVal) ? fVal : '';
  }

  double _resolveConversionFactor(Map<String, dynamic>? prod) {
    final parsed = double.tryParse(prod?['conversion_factor']?.toString() ?? '');
    return (parsed != null && CalculationService.isValidConversionFactor(parsed))
        ? parsed
        : 1.0;
  }

  void _populateMissingSecondaryValues(_SalesOrderItemDraft draft) {
    if (!draft.hasSecondaryUnit ||
        !CalculationService.isValidConversionFactor(draft.conversionFactor)) {
      return;
    }
    if (draft.autoConvert) {
      final priQ = double.tryParse(draft.qtyCtrl.text.trim());
      final secQ = double.tryParse(draft.secQtyCtrl.text.trim());
      if (priQ != null && priQ > 0 && draft.secQtyCtrl.text.trim().isEmpty) {
        draft.secQtyCtrl.text = CalculationService.formatStockQuantity(
          CalculationService.convertPrimaryToSecondary(priQ, draft.conversionFactor),
        );
      } else if (secQ != null && secQ > 0 && (priQ == null || priQ == 0)) {
        draft.qtySource = 'secondary';
        draft.qtyCtrl.text = CalculationService.formatStockQuantity(
          CalculationService.convertSecondaryToPrimary(secQ, draft.conversionFactor),
        );
      }
    }

    if (draft.autoConvert) {
      final priP = double.tryParse(draft.priceCtrl.text.trim());
      final secP = double.tryParse(draft.secPriceCtrl.text.trim());
      if (priP != null && priP > 0 && draft.secPriceCtrl.text.trim().isEmpty) {
        draft.secPriceCtrl.text = CalculationService.formatStockQuantity(
          CalculationService.convertPrimaryPriceToSecondary(priP, draft.conversionFactor),
        );
      } else if (secP != null && secP > 0 && (priP == null || priP == 0)) {
        draft.priceSource = 'secondary';
        draft.priceCtrl.text = CalculationService.formatStockQuantity(
          CalculationService.convertSecondaryPriceToPrimary(secP, draft.conversionFactor),
        );
      }
    }
  }

  void _onProductSelected(_SalesOrderItemDraft item, int? productId) {
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      item.productId = productId;
      final prod = _findProduct(productId);
      if (prod == null) return;

      item.primaryUnit = _resolvePrimaryUnit(prod, item.primaryUnit);
      item.secondaryUnit = _resolveSecondaryUnit(prod, null);
      item.conversionFactor = _resolveConversionFactor(prod);
      item.autoConvert = _isProductAutoConvert(prod);
      item.subTypeId = _toIntVal(prod['sub_type_id']);
      item.subTypeName = prod['sub_type']?['name']?.toString() ?? prod['sub_type_name']?.toString();

      final defPrice = double.tryParse(prod['default_selling_price']?.toString() ?? '');
      if (defPrice != null && defPrice > 0) {
        item.priceSource = 'primary';
        item.priceCtrl.text = CalculationService.formatStockQuantity(defPrice);
      }

      if (!item.hasSecondaryUnit) {
        item.qtySource = 'primary';
        item.priceSource = 'primary';
        item.secQtyCtrl.clear();
        item.secPriceCtrl.clear();
        return;
      }

      // Recalculate paired unit quantities ONLY when product auto_convert is ON
      item.isUpdating = true;
      try {
        if (item.autoConvert) {
          final q = double.tryParse(item.qtyCtrl.text.trim());
          final sq = double.tryParse(item.secQtyCtrl.text.trim());
          if (item.qtySource == 'secondary' && sq != null && sq >= 0) {
            item.qtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryToPrimary(sq, item.conversionFactor),
            );
          } else if (q != null && q >= 0) {
            item.secQtyCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryToSecondary(q, item.conversionFactor),
            );
          }
        }

        if (item.autoConvert) {
          final p = double.tryParse(item.priceCtrl.text.trim());
          final sp = double.tryParse(item.secPriceCtrl.text.trim());
          if (item.priceSource == 'secondary' && sp != null && sp >= 0) {
            item.priceCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertSecondaryPriceToPrimary(sp, item.conversionFactor),
            );
          } else if (p != null && p >= 0) {
            item.secPriceCtrl.text = CalculationService.formatStockQuantity(
              CalculationService.convertPrimaryPriceToSecondary(p, item.conversionFactor),
            );
          }
        } else if (defPrice != null && defPrice > 0) {
          item.secPriceCtrl.clear();
        }
      } finally {
        item.isUpdating = false;
      }
    });
  }

  void _syncPairedField(
    _SalesOrderItemDraft item,
    String rawValue, {
    required bool isQuantity,
    required bool fromPrimary,
  }) {
    if (item.isUpdating) return;
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      if (isQuantity) {
        item.qtySource = fromPrimary ? 'primary' : 'secondary';
      } else {
        item.priceSource = fromPrimary ? 'primary' : 'secondary';
      }
      if (!item.autoConvert ||
          !item.hasSecondaryUnit ||
          !CalculationService.isValidConversionFactor(item.conversionFactor)) {
        item.isUpdating = true;
        try {
          item.reverseHint = null;
          final amt = _computeItemAmount(item);
          final amtTxt = amt > 0 ? amt.toStringAsFixed(2) : '';
          item.totalCtrl.value = TextEditingValue(
            text: amtTxt,
            selection: TextSelection.collapsed(offset: amtTxt.length),
          );
        } finally {
          item.isUpdating = false;
        }
        return;
      }

      final targetCtrl = isQuantity
          ? (fromPrimary ? item.secQtyCtrl : item.qtyCtrl)
          : (fromPrimary ? item.secPriceCtrl : item.priceCtrl);

      item.isUpdating = true;
      try {
        final trimmed = rawValue.trim();
        if (trimmed.isEmpty) {
          targetCtrl.clear();
        } else {
          final parsed = double.tryParse(trimmed);
          if (parsed != null && parsed.isFinite && parsed >= 0) {
            final converted = isQuantity
                ? (fromPrimary
                    ? CalculationService.convertPrimaryToSecondary(parsed, item.conversionFactor)
                    : CalculationService.convertSecondaryToPrimary(parsed, item.conversionFactor))
                : (fromPrimary
                    ? CalculationService.convertPrimaryPriceToSecondary(parsed, item.conversionFactor)
                    : CalculationService.convertSecondaryPriceToPrimary(parsed, item.conversionFactor));

            final formatted = CalculationService.formatStockQuantity(converted);
            targetCtrl.value = TextEditingValue(
              text: formatted,
              selection: TextSelection.collapsed(offset: formatted.length),
            );
          }
        }
        item.reverseHint = null;
        final amt = _computeItemAmount(item);
        final amtTxt = amt > 0 ? amt.toStringAsFixed(2) : '';
        item.totalCtrl.value = TextEditingValue(
          text: amtTxt,
          selection: TextSelection.collapsed(offset: amtTxt.length),
        );
      } finally {
        item.isUpdating = false;
      }
    });
  }

  void _onItemTotalChanged(_SalesOrderItemDraft item, String rawTotal) {
    if (item.isUpdating) return;
    setState(() {
      _errorMessage = null;
      _resetManualGrandTotal();
      item.isUpdating = true;
      try {
        item.reverseHint = applyLineTotalReverseCalculation(
          rawTotalText: rawTotal,
          priQtyCtrl: item.qtyCtrl,
          secQtyCtrl: item.secQtyCtrl,
          priPriceCtrl: item.priceCtrl,
          secPriceCtrl: item.secPriceCtrl,
          conversionFactor: item.conversionFactor,
          hasSecondaryUnit: item.hasSecondaryUnit,
          autoConvert: item.autoConvert,
          reverseSolveMode: item.reverseSolveMode,
          anchorQtySide: item.qtySource,
          anchorPriceSide: item.priceSource,
          onSourcesUpdated: ({String? qtySource, String? priceSource}) {
            if (qtySource != null) item.qtySource = qtySource;
            if (priceSource != null) item.priceSource = priceSource;
          },
        );
      } finally {
        item.isUpdating = false;
      }
    });
  }

  double _computeItemAmount(_SalesOrderItemDraft item) {
    return CalculationService.calculateSalesLineAmount(
      primaryQty: double.tryParse(item.qtyCtrl.text.trim()),
      secondaryQty: double.tryParse(item.secQtyCtrl.text.trim()),
      primaryPrice: double.tryParse(item.priceCtrl.text.trim()),
      secondaryPrice: double.tryParse(item.secPriceCtrl.text.trim()),
      conversionFactor: item.conversionFactor,
      hasSecondaryUnit: item.hasSecondaryUnit,
      autoConvert: item.autoConvert,
      qtySource: item.qtySource,
      priceSource: item.priceSource,
    );
  }

  Future<void> _handleSubmit() async {
    if (_isSaving) return;
    if (!await _coordinator.validateAndFocus()) return;
    if (_selectedClientId == null) return;

    final selectedItems = _items.where((it) => it.productId != null).toList();
    if (selectedItems.isEmpty) {
      setState(() => _errorMessage = 'Please select at least one product.');
      return;
    }

    final List<Map<String, dynamic>> itemData = [];
    double grandTotal = 0.0;

    for (final it in selectedItems) {
      double? q = double.tryParse(it.qtyCtrl.text.trim());
      double? sq = double.tryParse(it.secQtyCtrl.text.trim());
      double? p = double.tryParse(it.priceCtrl.text.trim());
      double? sp = double.tryParse(it.secPriceCtrl.text.trim());

      if (it.hasSecondaryUnit &&
          CalculationService.isValidConversionFactor(it.conversionFactor) &&
          it.autoConvert) {
        if (it.qtySource == 'secondary' && sq != null && sq >= 0) {
          q = CalculationService.convertSecondaryToPrimary(sq, it.conversionFactor);
        } else if (q != null && q >= 0) {
          sq ??= CalculationService.convertPrimaryToSecondary(q, it.conversionFactor);
        }

        if (it.priceSource == 'secondary' && sp != null && sp >= 0) {
          p = CalculationService.convertSecondaryPriceToPrimary(sp, it.conversionFactor);
        } else if (p != null && p >= 0) {
          sp ??= CalculationService.convertPrimaryPriceToSecondary(p, it.conversionFactor);
        }
      }

      final double finalQty = q ?? 0.0;
      final double finalSecQty = sq ?? 0.0;
      final double finalPrice = p ?? 0.0;
      if (finalQty <= 0 && (it.autoConvert || !it.hasSecondaryUnit || finalSecQty <= 0)) {
        setState(() => _errorMessage = 'Quantity must be greater than 0 for all items.');
        return;
      }
      if (finalPrice < 0 || (sq != null && sq < 0) || (sp != null && sp < 0)) {
        setState(() => _errorMessage = 'Quantities and prices cannot be negative.');
        return;
      }

      final amount = _computeItemAmount(it);
      grandTotal += amount;

      itemData.add({
        'product_id': it.productId,
        'sub_type_id': it.subTypeId,
        'sub_type_name': it.subTypeName,
        'quantity': finalQty,
        'unit_type': it.primaryUnit.isNotEmpty ? it.primaryUnit : 'Primary',
        'price_per_unit': finalPrice,
        'amount': amount,
        'secondary_unit': it.hasSecondaryUnit ? it.secondaryUnit : null,
        'secondary_quantity': it.hasSecondaryUnit ? sq : null,
        'secondary_price_per_unit': it.hasSecondaryUnit ? sp : null,
      });
    }

    final double rawSubtotal = CalculationService.roundStockQuantity(grandTotal, decimals: 2);
    final double autoRoundedTotal = CalculationService.applyRoundOff(
      rawSubtotal,
      FormatService.salesTotalRoundOffRule,
    );
    grandTotal = (FormatService.isSalesTotalEditable && _manualGrandTotal != null)
        ? CalculationService.roundStockQuantity(_manualGrandTotal!, decimals: 2)
        : autoRoundedTotal;

    final payload = <String, dynamic>{
      'client_id': _selectedClientId,
      'total_amount': grandTotal,
      'additional_notes': _notesCtrl.text,
      'remarks': _remarksCtrl.text,
      'vehicle_no': _vehicleNoCtrl.text,
      'lr_no': _lrNoCtrl.text,
      'transporter': _transporterCtrl.text,
      'freight_charges': double.tryParse(_freightChargesCtrl.text) ?? 0.0,
      'freight_gst': double.tryParse(_freightGstCtrl.text) ?? 0.0,
      'bank_details': _bankDetailsCtrl.text,
      'items': itemData,
      'date': _selectedDate.toIso8601String(),
    };

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await widget.onSave(payload);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = e.toString().replaceAll('Exception:', '').trim();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    double rawSubtotal = 0.0;
    for (final it in _items) {
      rawSubtotal += _computeItemAmount(it);
    }
    rawSubtotal = CalculationService.roundStockQuantity(rawSubtotal, decimals: 2);
    final double autoRoundedTotal = CalculationService.applyRoundOff(
      rawSubtotal,
      FormatService.salesTotalRoundOffRule,
    );
    final double total = (FormatService.isSalesTotalEditable && _manualGrandTotal != null)
        ? CalculationService.roundStockQuantity(_manualGrandTotal!, decimals: 2)
        : autoRoundedTotal;
    final double roundOffDelta = CalculationService.roundStockQuantity(
      total - rawSubtotal,
      decimals: 2,
    );

    final clientItems = () {
      final list = List<dynamic>.from(_clientsList);
      if (_selectedClientId != null && !list.any((c) => _toIntVal(c['id']) == _selectedClientId)) {
        _selectedClientId = list.isNotEmpty ? _toIntVal(list.first['id']) : null;
      }
      return list
          .map(
            (c) => DropdownMenuItem<int>(
              value: _toIntVal(c['id']),
              child: Text(c['company_name']?.toString() ?? 'Client #${c['id']}'),
            ),
          )
          .toList();
    }();

    return AlertDialog(
      title: Text(_isEdit ? "Edit Sales Order" : "New Sales Order"),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Form(
            key: _coordinator.formKey,
            autovalidateMode: _coordinator.autovalidateMode,
            onChanged: _coordinator.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: AppRequiredLegend(),
                ),
                ValidationSummaryBanner(coordinator: _coordinator),
                Row(
                  children: [
                    Expanded(
                      child: AppStandardDropdown<int>(
                        value: _selectedClientId,
                        items: clientItems.map((d) => d.value).whereType<int>().toList(),
                        labelText: 'Client',
                        hintText: 'Select client',
                        isRequired: true,
                        enabled: !_isSaving,
                        validator: (v) => AppValidators.requiredDropdown(v, 'Client'),
                        itemLabel: (cid) {
                          for (final c in _clientsList) {
                            if (_toIntVal(c['id']) == cid) {
                              return c['company_name']?.toString() ?? 'Client #$cid';
                            }
                          }
                          return 'Client #$cid';
                        },
                        onChanged: _isSaving
                            ? null
                            : (v) => setState(() => _selectedClientId = v),
                      ),
                    ),
                  const SizedBox(width: 6),
                  if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('sales.customers', 'view') ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('sales', 'read') ||
                      Provider.of<CompanyProvider>(context, listen: false)
                          .hasPermission('sales', 'manage'))
                    OutlinedButton.icon(
                      key: const Key('sales_add_client_shortcut'),
                      onPressed: _isSaving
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
                                setState(() {
                                  _clientsList = refreshed
                                      .whereType<Map>()
                                      .map((e) => Map<String, dynamic>.from(e))
                                      .toList();
                                  for (final c in _clientsList) {
                                    final id = _toIntVal(c['id']);
                                    if (id != null && !prevIds.contains(id)) {
                                      _selectedClientId = id;
                                      break;
                                    }
                                  }
                                });
                              } catch (_) {}
                            },
                      icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                      label: const Text('Add Client'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      ),
                    ),
                ],
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text("Date"),
                subtitle: Text(
                  FormatService.formatDate(_selectedDate),
                ),
                trailing: const Icon(Icons.calendar_today),
                onTap: _isSaving
                    ? null
                    : () async {
                        final d = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (d != null && mounted) {
                          setState(() => _selectedDate = d);
                        }
                      },
              ),
              const Divider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    "Items",
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    key: const Key('so_add_item_btn'),
                    icon: const Icon(
                      Icons.add_circle,
                      color: Colors.green,
                    ),
                    onPressed: _isSaving
                        ? null
                        : () => setState(() {
                              _resetManualGrandTotal();
                              _items.add(_SalesOrderItemDraft());
                            }),
                  ),
                ],
              ),
              ..._items.asMap().entries.map((entry) {
                final i = entry.key;
                final it = entry.value;
                final pUnit = it.primaryUnit;
                final hasSec = it.hasSecondaryUnit;
                final sUnitDisplay = hasSec ? it.secondaryUnit : pUnit;
                final itemAmount = _computeItemAmount(it);

                final productDropdownItems = () {
                  final list = widget.products
                      .where((prod) => !widget.isRawMaterial(prod) || prod['id'] == it.productId)
                      .toList();
                  if (it.productId != null && !list.any((p) => p['id'] == it.productId)) {
                    final found = widget.products.cast<Map<String, dynamic>?>().firstWhere(
                      (p) => p?['id'] == it.productId,
                      orElse: () => null,
                    );
                    if (found != null) {
                      list.add(found);
                    } else {
                      it.productId = list.isNotEmpty ? list.first['id'] as int? : null;
                    }
                  }
                  return list
                      .map(
                        (prod) => DropdownMenuItem<int>(
                          value: prod['id'] as int,
                          child: Text(
                            CalculationService.formatProductDisplayName(
                              prod['name'] ?? 'Product #${prod['id']}',
                              product: prod,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList();
                }();

                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 6.0),
                  elevation: 1.5,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: Colors.grey.shade300),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade700,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                "S.No: ${i + 1}",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            if (_items.length > 1)
                              IconButton(
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.red,
                                  size: 20,
                                ),
                                tooltip: "Remove Item",
                                constraints: const BoxConstraints(),
                                padding: EdgeInsets.zero,
                                onPressed: _isSaving
                                    ? null
                                    : () {
                                        setState(() {
                                          _resetManualGrandTotal();
                                          final removed = _items.removeAt(i);
                                          removed.dispose();
                                        });
                                      },
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        AppStandardDropdown<int>(
                          key: Key('so_item_${i}_product'),
                          value: it.productId,
                          items: productDropdownItems.map((d) => d.value).whereType<int>().toList(),
                          labelText: 'Product',
                          hintText: 'Select Product',
                          isRequired: true,
                          enabled: !_isSaving,
                          validator: (v) => AppValidators.requiredDropdown(v, 'Product'),
                          itemLabel: (pid) {
                            final prod = widget.products.cast<Map<String, dynamic>?>().firstWhere(
                              (p) => _toIntVal(p?['id']) == pid,
                              orElse: () => null,
                            );
                            return prod != null
                                ? CalculationService.formatProductDisplayName(
                                    prod['name'] ?? 'Product #$pid',
                                    product: prod,
                                  )
                                : 'Product #$pid';
                          },
                          onChanged: _isSaving
                              ? null
                              : (v) => _onProductSelected(it, v),
                        ),
                        Builder(
                          builder: (_) {
                            final subTypes = _subTypesForProduct(it.productId);
                            if (subTypes.isEmpty) return const SizedBox.shrink();
                            final validSub = subTypes.any((s) => _toIntVal(s['id']) == it.subTypeId)
                                ? it.subTypeId
                                : null;
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: AppStandardDropdown<int?>(
                                key: Key('so_item_${i}_subtype'),
                                value: validSub,
                                items: <int?>[
                                  null,
                                  ...subTypes.map((st) => _toIntVal(st['id'])),
                                ],
                                labelText: 'Sub-Type',
                                hintText: 'None',
                                enabled: !_isSaving,
                                itemLabel: (sid) {
                                  if (sid == null) return 'None';
                                  for (final st in subTypes) {
                                    if (_toIntVal(st['id']) == sid) {
                                      return (st['name'] ?? '').toString();
                                    }
                                  }
                                  return '';
                                },
                                onChanged: _isSaving
                                    ? null
                                    : (val) => setState(() {
                                          it.subTypeId = val;
                                          final m = subTypes.firstWhere(
                                            (s) => _toIntVal(s['id']) == val,
                                            orElse: () => <String, dynamic>{},
                                          );
                                          it.subTypeName = val != null ? m['name']?.toString() : null;
                                        }),
                              ),
                            );
                          },
                        ),
                        if (hasSec) ...[
                          const SizedBox(height: 6),
                          Text(
                            "1 $sUnitDisplay = ${CalculationService.formatStockQuantity(it.conversionFactor)} $pUnit${it.autoConvert ? ' • Auto Convert ON' : ' • Manual Qty & Price (Auto Convert OFF)'}",
                            style: TextStyle(
                              fontSize: 11,
                              color: it.autoConvert ? Colors.blueGrey.shade700 : Colors.deepOrange.shade700,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: AppSyncedTextFormField(
                                fieldKey: Key('so_item_${i}_qty'),
                                enabled: !_isSaving,
                                controller: it.qtyCtrl,
                                decoration: appInputDecoration(
                                  label: "Quantity ($pUnit)",
                                  required: true,
                                  hintText: "Enter quantity",
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: (v) {
                                  if (!it.autoConvert && hasSec) {
                                    final sec = double.tryParse(it.secQtyCtrl.text.trim()) ?? 0.0;
                                    if ((v ?? it.qtyCtrl.text).trim().isEmpty && sec > 0) return null;
                                  }
                                  return AppValidators.numberField(
                                    v ?? it.qtyCtrl.text,
                                    'Quantity',
                                    required: true,
                                    allowZero: false,
                                  );
                                },
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (v) => _syncPairedField(
                                  it,
                                  v,
                                  isQuantity: true,
                                  fromPrimary: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: AppSyncedTextFormField(
                                fieldKey: Key('so_item_${i}_sec_qty'),
                                enabled: !_isSaving && hasSec,
                                controller: it.secQtyCtrl,
                                decoration: appInputDecoration(
                                  label: hasSec ? "Quantity ($sUnitDisplay)" : "Quantity ($pUnit)",
                                  hintText: hasSec ? "Enter qty" : "N/A",
                                  filled: !hasSec,
                                  fillColor: !hasSec ? Colors.grey.shade100 : null,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: hasSec
                                    ? (v) => AppValidators.numberField(
                                          v ?? it.secQtyCtrl.text,
                                          'Secondary Quantity',
                                          required: false,
                                          allowZero: true,
                                        )
                                    : null,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: !hasSec
                                    ? null
                                    : (v) => _syncPairedField(
                                          it,
                                          v,
                                          isQuantity: true,
                                          fromPrimary: false,
                                        ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: AppSyncedTextFormField(
                                fieldKey: Key('so_item_${i}_price'),
                                enabled: !_isSaving,
                                controller: it.priceCtrl,
                                decoration: appInputDecoration(
                                  label: "Price / $pUnit",
                                  prefixText: "${FormatService.currencySymbol} ",
                                  hintText: "Enter price",
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: (v) => AppValidators.numberField(
                                  v ?? it.priceCtrl.text,
                                  'Price',
                                  required: false,
                                  allowZero: true,
                                ),
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (v) => _syncPairedField(
                                  it,
                                  v,
                                  isQuantity: false,
                                  fromPrimary: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: AppSyncedTextFormField(
                                fieldKey: Key('so_item_${i}_sec_price'),
                                enabled: !_isSaving && hasSec,
                                controller: it.secPriceCtrl,
                                decoration: appInputDecoration(
                                  label: hasSec ? "Price / $sUnitDisplay" : "Price / $pUnit",
                                  prefixText: hasSec ? "${FormatService.currencySymbol} " : "",
                                  hintText: hasSec ? "Enter price" : "N/A",
                                  filled: !hasSec,
                                  fillColor: !hasSec ? Colors.grey.shade100 : null,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                validator: hasSec
                                    ? (v) => AppValidators.numberField(
                                          v ?? it.secPriceCtrl.text,
                                          'Secondary Price',
                                          required: false,
                                          allowZero: true,
                                        )
                                    : null,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: !hasSec
                                    ? null
                                    : (v) => _syncPairedField(
                                          it,
                                          v,
                                          isQuantity: false,
                                          fromPrimary: false,
                                        ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        DualUnitItemTotalControl(
                          amountTextKey: Key('so_item_${i}_amount'),
                          totalFieldKey: Key('so_item_${i}_total_field'),
                          totalCtrl: it.totalCtrl,
                          computedAmount: itemAmount,
                          formulaLabel: hasSec && it.qtySource == 'secondary'
                              ? "Amount ($sUnitDisplay × Price / $sUnitDisplay)"
                              : "Amount ($pUnit × Price / $pUnit)",
                          enabled: !_isSaving,
                          reverseSolveMode: it.reverseSolveMode,
                          hintText: it.reverseHint,
                          accentColor: Colors.green.shade800,
                          onTotalChanged: (v) => _onItemTotalChanged(it, v),
                          onModeChanged: (mode) {
                            setState(() {
                              it.reverseSolveMode = mode;
                              it.reverseHint = null;
                            });
                            if (it.totalCtrl.text.trim().isNotEmpty) {
                              _onItemTotalChanged(it, it.totalCtrl.text);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const Divider(),
              TextField(
                controller: _notesCtrl,
                enabled: !_isSaving,
                decoration: const InputDecoration(
                  labelText: "Additional Notes",
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: TextStyle(
                    color: Colors.red.shade700,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (roundOffDelta.abs() > 0.001) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("Subtotal", style: TextStyle(fontSize: 13)),
                    Text("${FormatService.currencySymbol}${rawSubtotal.toStringAsFixed(2)}", style: const TextStyle(fontSize: 13)),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text("Round-Off", style: TextStyle(fontSize: 13)),
                    Text(
                      "${roundOffDelta >= 0 ? '+' : ''}${FormatService.currencySymbol}${roundOffDelta.toStringAsFixed(2)}",
                      key: const Key('so_round_off_text'),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              Text(
                "Total: ${FormatService.currencySymbol}${total.toStringAsFixed(2)}",
                key: const Key('so_total_text'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.green,
                ),
              ),
              if (_isEdit) ...[
                Builder(
                  builder: (_) {
                    final double existingPaid =
                        (widget.invoice?['paid_amount'] as num?)?.toDouble() ?? 0.0;
                    final double existingDiscount =
                        (widget.invoice?['discount'] as num?)?.toDouble() ?? 0.0;
                    final double rawOutstanding =
                        total - existingPaid - existingDiscount;
                    final double outstanding =
                        rawOutstanding > 0.01 ? rawOutstanding : 0.0;
                    final double overpaid =
                        (total > 0 && existingPaid > total + 0.01)
                            ? (existingPaid - total)
                            : 0.0;
                    if (existingPaid <= 0.0 && existingDiscount <= 0.0) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Already Paid: ${FormatService.currencySymbol}${existingPaid.toStringAsFixed(2)}",
                            key: const Key('so_already_paid_text'),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.blueGrey.shade700,
                            ),
                          ),
                          if (existingDiscount > 0.01)
                            Text(
                              "Discount: ${FormatService.currencySymbol}${existingDiscount.toStringAsFixed(2)}",
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blueGrey.shade600,
                              ),
                            ),
                          Text(
                            overpaid > 0.01
                                ? "Overpaid by: ${FormatService.currencySymbol}${overpaid.toStringAsFixed(2)} (Payments preserved)"
                                : "Updated Outstanding: ${FormatService.currencySymbol}${outstanding.toStringAsFixed(2)}",
                            key: const Key('so_outstanding_text'),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: overpaid > 0.01
                                  ? Colors.blue.shade700
                                  : (outstanding <= 0.01
                                      ? Colors.green.shade700
                                      : Colors.deepOrange.shade700),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
              if (FormatService.isSalesTotalEditable) ...[
                const SizedBox(height: 8),
                TextFormField(
                  key: const Key('so_total_editable'),
                  enabled: !_isSaving,
                  controller: _manualGrandTotalCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Override Sales Total (Editable)',
                    prefixText: '${FormatService.currencySymbol} ',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    helperText: 'Leave blank for auto (${FormatService.currencySymbol}${autoRoundedTotal.toStringAsFixed(2)} • raw: ${FormatService.currencySymbol}${rawSubtotal.toStringAsFixed(2)})',
                  ),
                  onChanged: (v) {
                    setState(() {
                      final t = v.trim();
                      _manualGrandTotal = t.isEmpty ? null : double.tryParse(t);
                    });
                  },
                ),
              ],
            ],
          ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          key: const Key('so_save_btn'),
          onPressed: _isSaving ? null : _handleSubmit,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isEdit ? "Update" : "Create Sales Order"),
        ),
      ],
    );
  }
}

/// Shared Add/Edit Client dialog reused by Party Management (ClientsTab) and
/// quick "Add Client" shortcuts in Sales Orders & GST Invoices.
Future<Map<String, dynamic>?> showQuickClientFormDialog(
  BuildContext context, {
  dynamic client,
  List<String>? initialCustomerGroups,
}) async {
  final isEdit = client != null;
  final nameCtrl = TextEditingController(text: isEdit ? (client['company_name'] ?? '').toString() : '');
  final contactCtrl = TextEditingController(text: isEdit ? (client['contact_person'] ?? '').toString() : '');
  final phoneCtrl = TextEditingController(text: isEdit ? (client['phone'] ?? '').toString() : '');
  final addressCtrl = TextEditingController(text: isEdit ? (client['address'] ?? '').toString() : '');
  final gstinCtrl = TextEditingController(text: isEdit ? (client['gstin'] ?? '').toString() : '');
  final stateCtrl = TextEditingController(text: isEdit ? (client['state'] ?? '').toString() : '');

  final api = Provider.of<ApiService>(context, listen: false);
  List<String> customerGroups = List<String>.from(initialCustomerGroups ?? const ['None']);
  if (!customerGroups.contains('None')) customerGroups.insert(0, 'None');
  if (initialCustomerGroups == null || initialCustomerGroups.length <= 1) {
    try {
      final groupConfigs = await api.getAppConfigurations(category: 'Customer Group', status: 'Active');
      for (final c in groupConfigs) {
        final n = c['name']?.toString() ?? '';
        if (n.isNotEmpty && !customerGroups.contains(n)) customerGroups.add(n);
      }
    } catch (_) {}
  }

  String selectedGroup = (isEdit && client['customer_group'] != null && customerGroups.contains(client['customer_group']))
      ? client['customer_group'].toString()
      : 'None';

  List<Map<String, String>> banks = [];
  List<Map<String, String>> upis = [];
  if (isEdit) {
    try {
      if (client['bank_accounts'] != null) {
        banks = List<Map<String, String>>.from(
          jsonDecode(client['bank_accounts']).map((x) => Map<String, String>.from(x)),
        );
      }
      if (client['upi_ids'] != null) {
        upis = List<Map<String, String>>.from(
          jsonDecode(client['upi_ids']).map((x) => Map<String, String>.from(x)),
        );
      }
    } catch (_) {}
  }

  if (!context.mounted) {
    nameCtrl.dispose();
    contactCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
    gstinCtrl.dispose();
    stateCtrl.dispose();
    return null;
  }

  final clientCoordinator = FormValidationCoordinator();
  final result = await showDialog<Map<String, dynamic>?>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) => AlertDialog(
        title: Text(isEdit ? 'Edit Client' : 'Add Client'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Form(
              key: clientCoordinator.formKey,
              autovalidateMode: clientCoordinator.autovalidateMode,
              onChanged: clientCoordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: AppRequiredLegend(),
                  ),
                  ValidationSummaryBanner(coordinator: clientCoordinator),
                  TextFormField(
                    key: const Key('client_form_name_field'),
                    controller: nameCtrl,
                    decoration: appInputDecoration(
                      label: 'Company / Client Name',
                      required: true,
                      hintText: 'Enter company or client name',
                    ),
                    validator: (v) => AppValidators.requiredText(v, 'Company / Client Name'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: contactCtrl,
                    decoration: appInputDecoration(
                      label: 'Contact Person',
                      hintText: 'Enter contact person name',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: appInputDecoration(
                      label: 'Phone',
                      hintText: 'Enter phone number',
                    ),
                    validator: (v) => AppValidators.phone(v, required: false),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: addressCtrl,
                    decoration: appInputDecoration(
                      label: 'Address',
                      hintText: 'Enter address',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: gstinCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: appInputDecoration(
                      label: 'GSTIN',
                      hintText: 'e.g. 33AAAAA0000A1Z5',
                    ),
                    validator: (v) => AppValidators.gstin(v, required: false),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: stateCtrl,
                    decoration: appInputDecoration(
                      label: 'State',
                      hintText: 'Enter state',
                    ),
                  ),
                const SizedBox(height: 12),
                ContextualLookupDropdown(
                  value: selectedGroup,
                  labelText: 'Customer Group',
                  items: customerGroups,
                  lookupCategory: 'Customer Group',
                  onRefreshRequested: () async {
                    final groupConfigs = await api.getAppConfigurations(category: 'Customer Group', status: 'Active');
                    final fresh = groupConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        customerGroups = ['None', ...fresh.where((e) => e != 'None')];
                      });
                    }
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        if (!customerGroups.contains(v)) customerGroups.add(v);
                        selectedGroup = v;
                      });
                    }
                  },
                ),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Bank Details', style: TextStyle(fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add_circle, color: Colors.blue),
                      onPressed: () {
                        setDialogState(() {
                          banks.add({
                            'ac_no': '',
                            'ifsc': '',
                            'bank_name': '',
                            'ac_type': 'Savings',
                            'bank_address': '',
                          });
                        });
                      },
                    ),
                  ],
                ),
                ...banks.asMap().entries.map((entry) {
                  final i = entry.key;
                  final b = entry.value;
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text('Account #${i + 1}')),
                              IconButton(
                                icon: const Icon(Icons.remove_circle, color: Colors.red),
                                onPressed: () => setDialogState(() => banks.removeAt(i)),
                              ),
                            ],
                          ),
                          TextFormField(
                            initialValue: b['bank_name'] ?? '',
                            onChanged: (v) => b['bank_name'] = v,
                            decoration: const InputDecoration(labelText: 'Bank Name'),
                          ),
                          TextFormField(
                            initialValue: b['ac_no'] ?? '',
                            onChanged: (v) => b['ac_no'] = v,
                            decoration: const InputDecoration(labelText: 'A/C Number'),
                          ),
                          TextFormField(
                            initialValue: b['ifsc'] ?? '',
                            onChanged: (v) => b['ifsc'] = v,
                            decoration: const InputDecoration(labelText: 'IFSC'),
                          ),
                          AppStandardDropdown<String>(
                            value: ['Savings', 'Current'].contains(b['ac_type']) ? b['ac_type'] : 'Savings',
                            items: const ['Savings', 'Current'],
                            labelText: 'A/C Type',
                            hintText: 'Select A/C Type',
                            enableSearch: false,
                            onChanged: (v) => setDialogState(() => b['ac_type'] = v ?? 'Savings'),
                          ),
                          TextFormField(
                            initialValue: b['bank_address'] ?? '',
                            onChanged: (v) => b['bank_address'] = v,
                            decoration: const InputDecoration(labelText: 'Bank Address'),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const Divider(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('UPI Details', style: TextStyle(fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add_circle, color: Colors.deepPurple),
                      onPressed: () {
                        setDialogState(() => upis.add({'label': 'Primary', 'upi_id': ''}));
                      },
                    ),
                  ],
                ),
                ...upis.asMap().entries.map((entry) {
                  final i = entry.key;
                  final u = entry.value;
                  return Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: u['label'] ?? '',
                          onChanged: (v) => u['label'] = v,
                          decoration: const InputDecoration(labelText: 'Label'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          initialValue: u['upi_id'] ?? '',
                          onChanged: (v) => u['upi_id'] = v,
                          decoration: const InputDecoration(labelText: 'UPI ID'),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove_circle, color: Colors.red),
                        onPressed: () => setDialogState(() => upis.removeAt(i)),
                      ),
                    ],
                  );
                }),
              ],
            ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, null),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('client_form_save_btn'),
            onPressed: () async {
              if (!await clientCoordinator.validateAndFocus()) return;
              if (!dialogCtx.mounted) return;
              final trimmedName = nameCtrl.text.trim();
              final data = <String, dynamic>{
                'company_name': trimmedName,
                'contact_person': contactCtrl.text.trim(),
                'phone': phoneCtrl.text.trim(),
                'address': addressCtrl.text.trim(),
                'gstin': gstinCtrl.text.trim(),
                'state': stateCtrl.text.trim(),
                'customer_group': selectedGroup == 'None' ? null : selectedGroup,
                'bank_accounts': jsonEncode(banks),
                'upi_ids': jsonEncode(upis),
              };
              try {
                Map<String, dynamic>? saved;
                if (isEdit) {
                  final cid = client['id'] is int ? client['id'] as int : int.parse(client['id'].toString());
                  await api.updateClient(cid, data);
                  saved = {...Map<String, dynamic>.from(client as Map), ...data};
                } else {
                  saved = await api.addClientReturning(data);
                }
                if (dialogCtx.mounted) Navigator.pop(dialogCtx, saved ?? data);
              } catch (e) {
                if (dialogCtx.mounted) {
                  ScaffoldMessenger.of(dialogCtx).showSnackBar(
                    SnackBar(
                      backgroundColor: Colors.red.shade700,
                      content: Text('Error saving client: ${e.toString().replaceFirst('Exception: ', '')}'),
                    ),
                  );
                }
              }
            },
            child: Text(isEdit ? 'Update' : 'Add'),
          ),
        ],
      ),
    ),
  );
  nameCtrl.dispose();
  contactCtrl.dispose();
  phoneCtrl.dispose();
  addressCtrl.dispose();
  gstinCtrl.dispose();
  stateCtrl.dispose();
  return result;
}
