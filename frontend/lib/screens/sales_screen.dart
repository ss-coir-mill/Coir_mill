import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';

import 'dart:convert';
import 'gst_invoice_screen.dart';
import '../services/invoice_service.dart';
import '../widgets/invoice_success_dialog.dart';
import '../services/pdf_invoice_service.dart';

class SalesTab extends StatelessWidget {
  const SalesTab({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Column(
        children: [
          Container(
            color: Theme.of(context).primaryColor,
            child: const TabBar(
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              tabs: [
                Tab(text: 'Sales', icon: Icon(Icons.point_of_sale)),
                Tab(text: 'Invoices', icon: Icon(Icons.receipt_long)),
                Tab(text: 'Clients', icon: Icon(Icons.people)),
              ],
            ),
          ),
          const Expanded(
            child: TabBarView(
              children: [SalesListTab(), SalesInvoicesTab(), ClientsTab()],
            ),
          ),
        ],
      ),
    );
  }
}

// --- TAB 1: SALES (ENTRY & LIST) ---
class SalesListTab extends StatefulWidget {
  const SalesListTab({super.key});
  @override
  State<SalesListTab> createState() => _SalesListTabState();
}

class _SalesListTabState extends State<SalesListTab> {
  List<dynamic> _invoices = [];
  List<dynamic> _clients = [];
  List<dynamic> _products = [];
  List<Map<String, dynamic>> _gstInvoices = [];
  bool _isLoading = true;

  DateTime? _startDate;
  DateTime? _endDate;
  int? _selectedClientId;

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    "Filter Sales",
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<int?>(
                value: _selectedClientId,
                decoration: const InputDecoration(
                  labelText: "Client",
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text("All Clients"),
                  ),
                  ..._clients.map(
                    (c) => DropdownMenuItem(
                      value: c['id'] as int?,
                      child: Text(c['company_name']),
                    ),
                  ),
                ],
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
                      : "${_startDate!.day}/${_startDate!.month}/${_startDate!.year} - ${_endDate!.day}/${_endDate!.month}/${_endDate!.year}",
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
    );
  }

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
      final cls = await api.getClients();
      final prods = await api.getProducts();
      final gstSvc = InvoiceService();
      final gstInvs = await gstSvc.getGstInvoices();
      if (mounted) {
        setState(() {
          _invoices = invs;
          _clients = cls;
          _products = prods;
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
    if (saleId != null) {
      if (_gstInvoices.any((gi) => gi['sale_id'] == saleId)) {
        return true;
      }
    }
    // Fallback for legacy GST invoices created before sale_id was stored:
    final clientId = inv['client_id'];
    final invTotal = (inv['total_amount'] as num?)?.toDouble() ?? 0.0;
    for (var gi in _gstInvoices) {
      if (gi['sale_id'] != null) continue;
      final custId = gi['customer_id'];
      bool custMatches =
          (custId != null && clientId != null && custId == clientId);
      if (!custMatches && gi['customer_snapshot'] != null) {
        try {
          final snap = jsonDecode(gi['customer_snapshot'] as String);
          final client = _clients.firstWhere(
            (c) => c['id'] == clientId,
            orElse: () => {},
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
          return true;
        }
      }
    }
    return false;
  }

  void _showDetails(dynamic invoice) {
    final client = _clients.firstWhere(
      (c) => c['id'] == invoice['client_id'],
      orElse: () => {'company_name': 'Unknown'},
    );
    final dtStr = invoice['date'] ?? '';
    final dt = dtStr.isNotEmpty
        ? DateTime.parse(dtStr).toLocal()
        : DateTime.now();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text("Invoice Details #${invoice['id']}"),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _infoRow("Client", client['company_name']),
                _infoRow("Date", "${dt.day}/${dt.month}/${dt.year}"),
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
                _infoRow("Total Amount", "₹${invoice['total_amount']}"),
                _infoRow("Paid Amount", "₹${invoice['paid_amount'] ?? 0.0}"),
                _infoRow("Discount", "₹${invoice['discount'] ?? 0.0}"),
                _infoRow(
                  "Balance",
                  "₹${(invoice['total_amount'] ?? 0) - (invoice['paid_amount'] ?? 0) - (invoice['discount'] ?? 0)}",
                ),
                _infoRow("Status", invoice['payment_status'] ?? 'Unpaid'),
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
                    final p = item['product'] ?? {'name': 'Unknown'};
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Row(
                        children: [
                          Expanded(child: Text(p['name'])),
                          Text(
                            "${item['quantity']} ${item['unit_type'] ?? ''} x ₹${item['price_per_unit']} = ",
                          ),
                          Text(
                            "₹${item['amount']}",
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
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
    int? selectedClientId = isEdit
        ? invoice['client_id']
        : (_clients.isNotEmpty ? _clients.first['id'] : null);
    final notesCtrl = TextEditingController(
      text: isEdit ? invoice['additional_notes'] : '',
    );

    List<Map<String, dynamic>> items = [];
    if (isEdit && invoice['items'] != null) {
      items = List<Map<String, dynamic>>.from(
        invoice['items'].map(
          (it) => {
            'product_id':
                it['product_id'] ??
                (it['product'] != null ? it['product']['id'] : null),
            'quantity': it['quantity'].toString(),
            'price_per_unit': it['price_per_unit'].toString(),
            'unit_type': it['unit_type'] ?? 'Primary',
          },
        ),
      );
    } else {
      items.add({
        'product_id': null,
        'quantity': '1',
        'price_per_unit': '0',
        'unit_type': 'Primary',
      });
    }

    DateTime selectedDate = isEdit
        ? DateTime.parse(invoice['date'])
        : DateTime.now();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          double total = 0;
          for (var it in items) {
            double q = double.tryParse(it['quantity'] ?? '0') ?? 0;
            double p = double.tryParse(it['price_per_unit'] ?? '0') ?? 0;
            total += q * p;
          }

          return AlertDialog(
            title: Text(isEdit ? "Edit Sale" : "New Sale"),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedClientId,
                      decoration: const InputDecoration(labelText: "Client"),
                      items: _clients
                          .map(
                            (c) => DropdownMenuItem<int>(
                              value: c['id'],
                              child: Text(c['company_name']),
                            ),
                          )
                          .toList(),
                      onChanged: (v) =>
                          setDialogState(() => selectedClientId = v),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text("Date"),
                      subtitle: Text(
                        "${selectedDate.day}/${selectedDate.month}/${selectedDate.year}",
                      ),
                      trailing: const Icon(Icons.calendar_today),
                      onTap: () async {
                        final d = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (d != null) setDialogState(() => selectedDate = d);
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
                          icon: const Icon(
                            Icons.add_circle,
                            color: Colors.green,
                          ),
                          onPressed: () {
                            setDialogState(
                              () => items.add({
                                'product_id': null,
                                'quantity': '1',
                                'price_per_unit': '0',
                                'unit_type': 'Primary',
                              }),
                            );
                          },
                        ),
                      ],
                    ),
                    ...items.asMap().entries.map((entry) {
                      int i = entry.key;
                      var it = entry.value;
                      dynamic selectedProd = it['product_id'] != null
                          ? _products.cast<Map<String, dynamic>?>().firstWhere(
                              (p) => p?['id'] == it['product_id'],
                              orElse: () => null,
                            )
                          : null;

                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: DropdownButtonFormField<int>(
                                      value: it['product_id'],
                                      hint: const Text("Select Product"),
                                      items: _products
                                          .map(
                                            (p) => DropdownMenuItem<int>(
                                              value: p['id'],
                                              child: Text(p['name']),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (v) => setDialogState(() {
                                        it['product_id'] = v;
                                        final p = _products.firstWhere(
                                          (p) => p['id'] == v,
                                        );
                                        it['unit_type'] =
                                            p['primary_unit'] ?? 'Primary';
                                      }),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.remove_circle,
                                      color: Colors.red,
                                    ),
                                    onPressed: () =>
                                        setDialogState(() => items.removeAt(i)),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      decoration: const InputDecoration(
                                        labelText: "Qty",
                                      ),
                                      keyboardType: TextInputType.number,
                                      controller:
                                          TextEditingController(
                                              text: it['quantity'],
                                            )
                                            ..selection =
                                                TextSelection.collapsed(
                                                  offset: it['quantity'].length,
                                                ),
                                      onChanged: (v) => setDialogState(
                                        () => it['quantity'] = v,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: () {
                                      final List<String> unitOptions = [];
                                      if (selectedProd == null) {
                                        unitOptions.add(
                                          it['unit_type'] ?? 'Primary',
                                        );
                                      } else {
                                        unitOptions.add(
                                          selectedProd['primary_unit'] ??
                                              'Primary',
                                        );
                                        if (selectedProd['secondary_unit'] !=
                                            null) {
                                          unitOptions.add(
                                            selectedProd['secondary_unit'],
                                          );
                                        }
                                      }

                                      // Ensure currentValue is in the options
                                      String? currentValue = it['unit_type'];
                                      if (!unitOptions.contains(currentValue)) {
                                        currentValue = unitOptions.isNotEmpty
                                            ? unitOptions.first
                                            : null;
                                      }

                                      return DropdownButtonFormField<String>(
                                        value: currentValue,
                                        decoration: const InputDecoration(
                                          labelText: "Unit",
                                        ),
                                        items: unitOptions
                                            .toSet()
                                            .map(
                                              (u) => DropdownMenuItem(
                                                value: u,
                                                child: Text(
                                                  u,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (v) => setDialogState(
                                          () => it['unit_type'] = v!,
                                        ),
                                      );
                                    }(),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      decoration: const InputDecoration(
                                        labelText: "Price",
                                      ),
                                      keyboardType: TextInputType.number,
                                      controller:
                                          TextEditingController(
                                              text: it['price_per_unit'],
                                            )
                                            ..selection =
                                                TextSelection.collapsed(
                                                  offset: it['price_per_unit']
                                                      .length,
                                                ),
                                      onChanged: (v) => setDialogState(
                                        () => it['price_per_unit'] = v,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const Divider(),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: "Additional Notes",
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      "Total: ₹${total.toStringAsFixed(2)}",
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.green,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (selectedClientId == null) return;
                  Navigator.pop(context);
                  setState(() => _isLoading = true);

                  try {
                    final api = Provider.of<ApiService>(context, listen: false);

                    final itemData = items
                        .where((it) => it['product_id'] != null)
                        .map((it) {
                          double q =
                              double.tryParse(it['quantity'].toString()) ?? 0;
                          double p =
                              double.tryParse(
                                it['price_per_unit'].toString(),
                              ) ??
                              0;
                          return {
                            'product_id': it['product_id'],
                            'quantity': q,
                            'unit_type': it['unit_type'],
                            'price_per_unit': p,
                            'amount': q * p,
                          };
                        })
                        .toList();

                    final data = {
                      'client_id': selectedClientId,
                      'total_amount': total,
                      'additional_notes': notesCtrl.text,
                      'items': itemData,
                      'date': selectedDate.toIso8601String(),
                    };

                    int? savedInvId;
                    if (isEdit) {
                      final ok = await api.updateInvoice(invoice['id'], data);
                      if (ok) savedInvId = invoice['id'];
                    } else {
                      savedInvId = await api.addInvoiceReturnId(data);
                    }

                    if (savedInvId != null) {
                      final fullInvoice = await api.getInvoiceById(savedInvId);
                      final company = await api.getCompanyProfile() ?? {};
                      final client = _clients.firstWhere(
                        (c) => c['id'] == selectedClientId,
                        orElse: () => {'company_name': 'Unknown'},
                      );

                      if (mounted && fullInvoice != null) {
                        await showDialog(
                          context: context,
                          barrierDismissible: false,
                          builder: (ctx) => InvoiceSuccessDialog(
                            invoice: fullInvoice,
                            client: client,
                            company: company,
                            onClose: () => _loadData(),
                          ),
                        );
                      }
                    } else if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Error saving sale. Check quantities."),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text("Error: ${e.toString()}"),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  } finally {
                    _loadData();
                  }
                },
                child: Text(isEdit ? "Update" : "Create Sale"),
              ),
            ],
          );
        },
      ),
    );
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'Paid':
        return Colors.green;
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

    final paidCtrl = TextEditingController(text: initialPaid.toString());
    final discCtrl = TextEditingController(text: initialDiscount.toString());
    DateTime selectedPayDate = inv['payment_date'] != null
        ? DateTime.parse(inv['payment_date'])
        : DateTime.now();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          double p = double.tryParse(paidCtrl.text) ?? 0;
          double d = double.tryParse(discCtrl.text) ?? 0;
          double bal = total - p - d;

          return AlertDialog(
            title: const Text("Manage Payment"),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Total Invoice: ₹$total",
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const Divider(),
                TextField(
                  controller: paidCtrl,
                  decoration: const InputDecoration(labelText: "Paid Amount"),
                  keyboardType: TextInputType.number,
                  onChanged: (v) => setDialogState(() {}),
                ),
                TextField(
                  controller: discCtrl,
                  decoration: const InputDecoration(labelText: "Discount"),
                  keyboardType: TextInputType.number,
                  onChanged: (v) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text("Payment Date"),
                  subtitle: Text(
                    "${selectedPayDate.day}/${selectedPayDate.month}/${selectedPayDate.year}",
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
                      "₹${bal.toStringAsFixed(2)}",
                      style: TextStyle(
                        color: bal <= 0 ? Colors.green : Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(context);
                  setState(() => _isLoading = true);

                  double finalPaid = double.tryParse(paidCtrl.text) ?? 0;
                  double finalDisc = double.tryParse(discCtrl.text) ?? 0;
                  String status = "Unpaid";
                  if (finalPaid + finalDisc >= total) {
                    status = "Paid";
                  } else if (finalPaid > 0) {
                    status = "Partial";
                  }

                  final api = Provider.of<ApiService>(context, listen: false);
                  await api.recordPayment('sale', inv['id'], {
                    'paid_amount': finalPaid,
                    'discount': finalDisc,
                    'payment_status': status,
                    'payment_date': selectedPayDate.toIso8601String(),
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

  Future<void> _deleteInvoice(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Sale"),
        content: const Text(
          "Are you sure? This will reverse the stock deduction.",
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
              ElevatedButton.icon(
                onPressed: () => _showAddEditDialog(),
                icon: const Icon(Icons.add),
                label: const Text("New Sale"),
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
                orElse: () => {'company_name': 'Unknown'},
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
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (val) {
                            if (val == 'details') _showDetails(inv);
                            if (val == 'edit') _showAddEditDialog(inv);
                            if (val == 'payment') _showPaymentDialog(inv);
                            if (val == 'delete') _deleteInvoice(inv['id']);
                            if (val == 'create_gst') {
                              final client = _clients.firstWhere(
                                (c) => c['id'] == inv['client_id'],
                                orElse: () => {'company_name': 'Unknown'},
                              );
                              final rawItems = (inv['items'] as List?) ?? [];
                              List<Map<String, dynamic>> itemsList = [];
                              if (rawItems.isNotEmpty) {
                                itemsList = rawItems.map((i) {
                                  String prodName = i['product']?['name'] ?? '';
                                  if (prodName.isEmpty &&
                                      i['product_id'] != null) {
                                    final found = _products.firstWhere(
                                      (p) => p['id'] == i['product_id'],
                                      orElse: () => {},
                                    );
                                    prodName = found['name'] ?? '';
                                  }
                                  if (prodName.isEmpty) prodName = 'Item';
                                  final hsnVal =
                                      i['product']?['hsn'] ?? i['hsn'] ?? '';
                                  return {
                                    'name': prodName,
                                    'hsn': hsnVal,
                                    'quantity': i['quantity'] ?? 1,
                                    'price_per_unit': i['price_per_unit'] ?? 0,
                                  };
                                }).toList();
                              } else {
                                final total =
                                    (inv['total_amount'] as num?)?.toDouble() ??
                                    0.0;
                                itemsList = [
                                  {
                                    'name': 'Sale Goods / Services',
                                    'hsn': '',
                                    'quantity': 1,
                                    'price_per_unit': total,
                                  },
                                ];
                              }

                              GstInvoiceFormTab.pendingSaleData = {
                                'saleId': inv['id'],
                                'clientId': client['id'] ?? inv['client_id'],
                                'clientName': client['company_name'],
                                'clientGstin': client['gstin'],
                                'clientState': client['state'],
                                'clientAddress': client['address'],
                                'clientPhone': client['phone'],
                                'clientContact': client['contact_person'],
                                'items': itemsList,
                              };
                              int? existingGstId;
                              final saleId = inv['id'];
                              if (saleId != null) {
                                final match = _gstInvoices.firstWhere(
                                  (gi) => gi['sale_id'] == saleId,
                                  orElse: () => {},
                                );
                                if (match.isNotEmpty) {
                                  existingGstId = match['id'] as int?;
                                }
                              }

                              showDialog(
                                context: context,
                                barrierDismissible: false,
                                builder: (ctx) => Dialog(
                                  insetPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 20,
                                  ),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 950,
                                      maxHeight: 750,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: GstInvoiceFormTab(
                                        editInvoiceId: existingGstId,
                                        onSaved: () {
                                          Navigator.pop(ctx);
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
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: ListTile(
                                leading: Icon(Icons.edit),
                                title: Text("Edit"),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'payment',
                              child: ListTile(
                                leading: Icon(
                                  Icons.payments,
                                  color: Colors.green,
                                ),
                                title: Text("Manage Payment"),
                              ),
                            ),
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
                        width: 75,
                        child: Text(
                          "${dt.day}/${dt.month}/${dt.year}",
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(
                          client['company_name'] ?? 'Unknown',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "₹${inv['total_amount']}",
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.green,
                                fontSize: 11,
                              ),
                            ),
                            if ((inv['paid_amount'] ?? 0) > 0)
                              Text(
                                "Paid: ₹${inv['paid_amount']}",
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Colors.blueGrey,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              inv['payment_status'] ?? 'Unpaid',
                              style: TextStyle(
                                fontSize: 10,
                                color: _getStatusColor(
                                  inv['payment_status'] ?? 'Unpaid',
                                ),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if ((inv['payment_status'] ?? 'Unpaid') != 'Paid')
                              Text(
                                "Bal: ₹${(inv['total_amount'] ?? 0) - (inv['paid_amount'] ?? 0) - (inv['discount'] ?? 0)}",
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Colors.red,
                                ),
                              ),
                          ],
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
          padding: const EdgeInsets.all(12),
          color: Colors.blueGrey[50],
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Sales: ${filtered.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                "Total Revenue: ₹${filtered.fold<double>(0, (sum, item) => sum + (item['total_amount'] ?? 0)).toStringAsFixed(2)}",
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

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return ListView.builder(
      itemCount: _invoices.length,
      itemBuilder: (context, i) {
        final inv = _invoices[i];
        final dtStr = inv['date'] ?? '';
        final datePart = dtStr.isNotEmpty ? dtStr.split('T')[0] : 'Unknown';
        final bool hasInvoice = _hasGstInvoice(inv);
        return Card(
          margin: const EdgeInsets.all(8),
          child: ListTile(
            leading: const Icon(Icons.receipt, color: Colors.teal),
            title: Text("Sales Invoice #${inv['id']}"),
            subtitle: Text(datePart),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: hasInvoice
                        ? Colors.green.shade50
                        : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: hasInvoice
                          ? Colors.green.shade300
                          : Colors.red.shade200,
                    ),
                  ),
                  child: Text(
                    hasInvoice ? "Invoice: Yes" : "Invoice: No",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: hasInvoice
                          ? Colors.green.shade700
                          : Colors.red.shade700,
                    ),
                  ),
                ),
                Text(
                  "₹${inv['total_amount']}",
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(
                    Icons.print,
                    size: 20,
                    color: Colors.blueGrey,
                  ),
                  tooltip: 'Print / Save PDF',
                  onPressed: () async {
                    final api = Provider.of<ApiService>(context, listen: false);
                    final fullInv = await api.getInvoiceById(inv['id']);
                    final clients = await api.getClients();
                    final client = clients.firstWhere(
                      (c) => c['id'] == inv['client_id'],
                      orElse: () => {'company_name': 'Unknown'},
                    );
                    final comp = await api.getCompanyProfile() ?? {};
                    if (context.mounted && fullInv != null) {
                      showDialog(
                        context: context,
                        builder: (ctx) => InvoiceSuccessDialog(
                          invoice: fullInv,
                          client: client,
                          company: comp,
                          onClose: () => _loadData(),
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
            onTap: () async {
              final api = Provider.of<ApiService>(context, listen: false);
              final fullInv = await api.getInvoiceById(inv['id']);
              final clients = await api.getClients();
              final client = clients.firstWhere(
                (c) => c['id'] == inv['client_id'],
                orElse: () => {'company_name': 'Unknown'},
              );
              final comp = await api.getCompanyProfile() ?? {};
              if (context.mounted && fullInv != null) {
                showDialog(
                  context: context,
                  builder: (ctx) => InvoiceSuccessDialog(
                    invoice: fullInv,
                    client: client,
                    company: comp,
                    onClose: () => _loadData(),
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }
}

// --- TAB 3: CLIENTS ---
class ClientsTab extends StatefulWidget {
  const ClientsTab({super.key});
  @override
  State<ClientsTab> createState() => _ClientsTabState();
}

class _ClientsTabState extends State<ClientsTab> {
  List<dynamic> _clients = [];
  List<String> _customerGroups = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadClients();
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

      if (mounted) {
        setState(() {
          _clients = clients;
          _customerGroups = groups;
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

  void _showAddEditDialog([dynamic client]) {
    final isEdit = client != null;
    final nameCtrl = TextEditingController(
      text: isEdit ? client['company_name'] : '',
    );
    final contactCtrl = TextEditingController(
      text: isEdit ? client['contact_person'] : '',
    );
    final phoneCtrl = TextEditingController(
      text: isEdit ? client['phone'] : '',
    );
    final addressCtrl = TextEditingController(
      text: isEdit ? client['address'] : '',
    );
    final gstinCtrl = TextEditingController(
      text: isEdit ? client['gstin'] : '',
    );
    final stateCtrl = TextEditingController(
      text: isEdit ? client['state'] : '',
    );
    String selectedGroup = (isEdit && client['customer_group'] != null && _customerGroups.contains(client['customer_group']))
        ? client['customer_group']
        : 'None';

    List<Map<String, String>> banks = [];
    List<Map<String, String>> upis = [];

    if (isEdit) {
      try {
        if (client['bank_accounts'] != null) {
          banks = List<Map<String, String>>.from(
            jsonDecode(
              client['bank_accounts'],
            ).map((x) => Map<String, String>.from(x)),
          );
        }
        if (client['upi_ids'] != null) {
          upis = List<Map<String, String>>.from(
            jsonDecode(
              client['upi_ids'],
            ).map((x) => Map<String, String>.from(x)),
          );
        }
      } catch (_) {}
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isEdit ? "Edit Client" : "Add Client"),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: "Company Name",
                    ),
                  ),
                  TextField(
                    controller: contactCtrl,
                    decoration: const InputDecoration(
                      labelText: "Contact Person",
                    ),
                  ),
                  TextField(
                    controller: phoneCtrl,
                    decoration: const InputDecoration(labelText: "Phone"),
                  ),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: "Address"),
                  ),
                  TextField(
                    controller: gstinCtrl,
                    decoration: const InputDecoration(labelText: "GSTIN"),
                  ),
                  TextField(
                    controller: stateCtrl,
                    decoration: const InputDecoration(labelText: "State"),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedGroup,
                    decoration: const InputDecoration(labelText: "Customer Group"),
                    items: _customerGroups.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                    onChanged: (v) => setDialogState(() => selectedGroup = v!),
                  ),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        "Bank Details",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_circle, color: Colors.blue),
                        onPressed: () {
                          setDialogState(() {
                            banks.add({
                              "ac_no": "",
                              "ifsc": "",
                              "bank_name": "",
                              "ac_type": "Savings",
                              "bank_address": "",
                            });
                          });
                        },
                      ),
                    ],
                  ),
                  ...banks.asMap().entries.map((entry) {
                    int i = entry.key;
                    var b = entry.value;
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text("Account #${i + 1}")),
                                IconButton(
                                  icon: const Icon(
                                    Icons.remove_circle,
                                    color: Colors.red,
                                  ),
                                  onPressed: () =>
                                      setDialogState(() => banks.removeAt(i)),
                                ),
                              ],
                            ),
                            TextField(
                              onChanged: (v) => b['bank_name'] = v,
                              decoration: const InputDecoration(
                                labelText: "Bank Name",
                              ),
                              controller: TextEditingController(
                                text: b['bank_name'],
                              ),
                            ),
                            TextField(
                              onChanged: (v) => b['ac_no'] = v,
                              decoration: const InputDecoration(
                                labelText: "A/C Number",
                              ),
                              controller: TextEditingController(
                                text: b['ac_no'],
                              ),
                            ),
                            TextField(
                              onChanged: (v) => b['ifsc'] = v,
                              decoration: const InputDecoration(
                                labelText: "IFSC",
                              ),
                              controller: TextEditingController(
                                text: b['ifsc'],
                              ),
                            ),
                            TextField(
                              onChanged: (v) => b['ac_type'] = v,
                              decoration: const InputDecoration(
                                labelText: "A/C Type (Savings/Current)",
                              ),
                              controller: TextEditingController(
                                text: b['ac_type'],
                              ),
                            ),
                            TextField(
                              onChanged: (v) => b['bank_address'] = v,
                              decoration: const InputDecoration(
                                labelText: "Bank Address",
                              ),
                              controller: TextEditingController(
                                text: b['bank_address'],
                              ),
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
                      const Text(
                        "UPI Details",
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.add_circle,
                          color: Colors.deepPurple,
                        ),
                        onPressed: () {
                          setDialogState(() {
                            upis.add({"label": "Primary", "upi_id": ""});
                          });
                        },
                      ),
                    ],
                  ),
                  ...upis.asMap().entries.map((entry) {
                    int i = entry.key;
                    var u = entry.value;
                    return Row(
                      children: [
                        Expanded(
                          child: TextField(
                            onChanged: (v) => u['label'] = v,
                            decoration: const InputDecoration(
                              labelText: "Label",
                            ),
                            controller: TextEditingController(text: u['label']),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            onChanged: (v) => u['upi_id'] = v,
                            decoration: const InputDecoration(
                              labelText: "UPI ID",
                            ),
                            controller: TextEditingController(
                              text: u['upi_id'],
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.remove_circle,
                            color: Colors.red,
                          ),
                          onPressed: () =>
                              setDialogState(() => upis.removeAt(i)),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                setState(() => _isLoading = true);
                final api = Provider.of<ApiService>(context, listen: false);
                final data = {
                  'company_name': nameCtrl.text,
                  'contact_person': contactCtrl.text,
                  'phone': phoneCtrl.text,
                  'address': addressCtrl.text,
                  'gstin': gstinCtrl.text,
                  'state': stateCtrl.text,
                  'customer_group': selectedGroup == 'None' ? null : selectedGroup,
                  'bank_accounts': jsonEncode(banks),
                  'upi_ids': jsonEncode(upis),
                };
                try {
                  if (isEdit) {
                    await api.updateClient(client['id'], data);
                  } else {
                    await api.addClient(data);
                  }
                  await _loadClients();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Error saving client: Please restart app to apply database update',
                        ),
                      ),
                    );
                  }
                } finally {
                  if (mounted) setState(() => _isLoading = false);
                }
              },
              child: Text(isEdit ? "Update" : "Add"),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteClient(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Client"),
        content: const Text(
          "Are you sure? This will not remove their sales history.",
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
      await Provider.of<ApiService>(context, listen: false).deleteClient(id);
      _loadClients();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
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
              ElevatedButton.icon(
                onPressed: () => _showAddEditDialog(),
                icon: const Icon(Icons.add),
                label: const Text("Add Client"),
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
                            if (val == 'details') _showDetails(c);
                            if (val == 'edit') _showAddEditDialog(c);
                            if (val == 'delete') _deleteClient(c['id']);
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: ListTile(
                                leading: Icon(Icons.edit),
                                title: Text("Edit"),
                              ),
                            ),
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
                        child: Text(
                          c['company_name'] ?? 'Unknown',
                          style: const TextStyle(fontWeight: FontWeight.bold),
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
