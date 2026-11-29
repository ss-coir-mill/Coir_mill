import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/contextual_lookup_dropdown.dart';

import 'dart:convert';
import 'gst_invoice_screen.dart';
import '../services/invoice_service.dart';
import '../widgets/invoice_success_dialog.dart';
import '../services/pdf_invoice_service.dart';
import '../services/calculation_service.dart';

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
                Tab(text: 'Sales Order', icon: Icon(Icons.point_of_sale)),
                Tab(text: 'Sales Invoices', icon: Icon(Icons.receipt)),
                Tab(text: 'Clients', icon: Icon(Icons.people)),
              ],
            ),
          ),
          const Expanded(
            child: TabBarView(
              children: [SalesListTab(), InvoicesTab(), ClientsTab()],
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
  List<dynamic> _paymentAccounts = [];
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
                    "Filter Sales Orders",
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
      final matches = _gstInvoices.where((gi) => gi['sale_id'] == saleId);
      if (matches.isNotEmpty) return matches.first;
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

    final linkedGst = _getLinkedGst(invoice);
    double detTotal = (invoice['total_amount'] ?? 0).toDouble();
    double detPaid = (invoice['paid_amount'] ?? 0).toDouble();
    double detDisc = (invoice['discount'] ?? 0).toDouble();
    double detBal = CalculationService.calculatePendingBalance(
      totalAmount: detTotal,
      paidAmount: detPaid,
      discount: detDisc,
    );
    String detStatus = invoice['payment_status'] ?? 'Unpaid';

    if (linkedGst != null) {
      final gstGrand = (linkedGst['grand_total'] as num?)?.toDouble() ?? 0.0;
      final gstPaid = (linkedGst['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final gstBal = (linkedGst['balance_amount'] as num?)?.toDouble() ??
          (gstGrand - gstPaid).clamp(0.0, double.infinity);
      detBal = gstBal;
      detPaid = gstPaid;
      if (gstGrand > 0) detTotal = gstGrand;
      detStatus = linkedGst['status']?.toString() ?? 'Unpaid';
      if (detBal <= 0.01 && gstGrand > 0) {
        detStatus = 'Paid';
      } else if (detPaid > 0.01) {
        detStatus = 'Partial';
      } else {
        detStatus = 'Unpaid';
      }
    } else {
      if (detBal <= 0.01 && detTotal > 0) {
        detStatus = 'Paid';
      } else if (detPaid > 0.01 && (detStatus == 'Unpaid' || detStatus.isEmpty)) {
        detStatus = 'Partial';
      }
    }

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
                _infoRow("Total Amount", "₹$detTotal"),
                _infoRow("Paid Amount", "₹$detPaid"),
                _infoRow("Discount", "₹$detDisc"),
                _infoRow("Balance", "₹${detBal.toStringAsFixed(2)}"),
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
                    final p = item['product'] ?? {'name': 'Unknown'};
                    final secQty = item['secondary_quantity'];
                    final secUnit = (item['secondary_unit'] ?? '').toString().trim();
                    final secStr = (secQty != null && secQty.toString().trim().isNotEmpty)
                        ? ' ($secQty ${secUnit.isNotEmpty ? secUnit : ''})'.trim()
                        : '';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Row(
                        children: [
                          Expanded(child: Text(p['name'])),
                          Text(
                            "${item['quantity']} ${item['unit_type'] ?? ''}${secStr.isNotEmpty ? ' $secStr' : ''} x ₹${item['price_per_unit']} = ",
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
    final remarksCtrl = TextEditingController(text: isEdit ? invoice['remarks'] : '');
    final vehicleNoCtrl = TextEditingController(text: isEdit ? invoice['vehicle_no'] : '');
    final lrNoCtrl = TextEditingController(text: isEdit ? invoice['lr_no'] : '');
    final transporterCtrl = TextEditingController(text: isEdit ? invoice['transporter'] : '');
    final freightChargesCtrl = TextEditingController(text: isEdit ? (invoice['freight_charges']?.toString() ?? '') : '');
    final freightGstCtrl = TextEditingController(text: isEdit ? (invoice['freight_gst']?.toString() ?? '') : '');
    final bankDetailsCtrl = TextEditingController(text: isEdit ? invoice['bank_details'] : '');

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
            'primary_unit': (it['primary_unit'] ?? it['unit_type'] ?? 'KG').toString(),
            'unit_type': (it['unit_type'] ?? 'KG').toString(),
            'secondary_unit': it['secondary_unit']?.toString() ?? '',
            'secondary_quantity': it['secondary_quantity'] != null ? it['secondary_quantity'].toString() : '',
            'secondary_price_per_unit': it['secondary_price_per_unit'] != null ? it['secondary_price_per_unit'].toString() : '',
            'gst_rate': it['gst_rate'] != null ? it['gst_rate'].toString() : '0',
          },
        ),
      );
    } else {
      items.add({
        'product_id': null,
        'quantity': '1',
        'price_per_unit': '0',
        'primary_unit': 'KG',
        'unit_type': 'KG',
        'secondary_unit': '',
        'secondary_quantity': '',
        'secondary_price_per_unit': '',
        'gst_rate': '0',
      });
    }

    DateTime selectedDate = isEdit
        ? DateTime.parse(invoice['date'])
        : DateTime.now();

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (innerCtx, setDialogState) {
          double total = 0;
          for (var it in items) {
            double q = double.tryParse(it['quantity'] ?? '0') ?? 0;
            double p = double.tryParse(it['price_per_unit'] ?? '0') ?? 0;
            total += q * p;
          }

          return AlertDialog(
            title: Text(isEdit ? "Edit Sales Order" : "New Sales Order"),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedClientId,
                      decoration: const InputDecoration(labelText: "Client"),
                      items: () {
                        final list = List<dynamic>.from(_clients);
                        if (selectedClientId != null && !list.any((c) => c['id'] == selectedClientId)) {
                          selectedClientId = list.isNotEmpty ? list.first['id'] as int? : null;
                        }
                        return list.map(
                          (c) => DropdownMenuItem<int>(
                            value: c['id'] as int,
                            child: Text(c['company_name']?.toString() ?? 'Client #${c['id']}'),
                          ),
                        ).toList();
                      }(),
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
                                'primary_unit': 'KG',
                                'unit_type': 'KG',
                                'secondary_unit': '',
                                'secondary_quantity': '',
                                'secondary_price_per_unit': '',
                              }),
                            );
                          },
                        ),
                      ],
                    ),
                    ...items.asMap().entries.map((entry) {
                      int i = entry.key;
                      var it = entry.value;
                      Map<String, dynamic>? selectedProd;
                      if (it['product_id'] != null) {
                        for (final p in _products) {
                          if (p != null && (p['id'] == it['product_id'] || p['id'].toString() == it['product_id'].toString())) {
                            selectedProd = Map<String, dynamic>.from(p as Map);
                            break;
                          }
                        }
                      }

                      // Primary unit from selected product lookup, then item, then 'KG'
                      final String prodPUnit = selectedProd?['primary_unit']?.toString().trim() ?? '';
                      final String pUnit = prodPUnit.isNotEmpty
                          ? prodPUnit
                          : ((it['primary_unit'] != null && it['primary_unit'].toString().trim().isNotEmpty)
                              ? it['primary_unit'].toString().trim()
                              : 'KG');

                      // Secondary unit strictly from selected product lookup, then item
                      final String prodSUnit = selectedProd?['secondary_unit']?.toString().trim() ?? '';
                      final String sUnit = (prodSUnit.isNotEmpty && prodSUnit.toLowerCase() != 'none')
                          ? prodSUnit
                          : ((it['secondary_unit'] != null && it['secondary_unit'].toString().trim().isNotEmpty && it['secondary_unit'].toString().trim().toLowerCase() != 'none')
                              ? it['secondary_unit'].toString().trim()
                              : '');

                      final bool isSameUnit = sUnit.isEmpty ||
                          sUnit.toLowerCase() == 'none' ||
                          pUnit.trim().toLowerCase() == sUnit.trim().toLowerCase();

                      final String sUnitDisplay = isSameUnit
                          ? (sUnit.isNotEmpty ? sUnit : pUnit)
                          : sUnit;

                      final double conv = selectedProd?['conversion_factor'] != null
                          ? (double.tryParse(selectedProd!['conversion_factor'].toString()) ?? 1.0)
                          : 1.0;
                      final bool autoConvert = selectedProd != null &&
                          (selectedProd['auto_convert'] == 1 || selectedProd['auto_convert'] == true || selectedProd['auto_convert'] == '1');

                      final double q = double.tryParse(it['quantity'] ?? '0') ?? 0;
                      final double p = double.tryParse(it['price_per_unit'] ?? '0') ?? 0;
                      final double itemAmount = q * p;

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
                              // 1. S.No & Delete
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
                                  if (items.length > 1)
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: Colors.red,
                                        size: 20,
                                      ),
                                      tooltip: "Remove Item",
                                      constraints: const BoxConstraints(),
                                      padding: EdgeInsets.zero,
                                      onPressed: () => setDialogState(() => items.removeAt(i)),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // 2. Product
                              DropdownButtonFormField<int>(
                                value: it['product_id'],
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: "Product",
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                ),
                                hint: const Text("Select Product"),
                                items: () {
                                  final list = _products
                                      .where((prod) => !_isRawMaterial(prod) || prod['id'] == it['product_id'])
                                      .toList();
                                  if (it['product_id'] != null && !list.any((p) => p['id'] == it['product_id'])) {
                                    final found = _products.cast<Map<String, dynamic>?>().firstWhere(
                                      (p) => p?['id'] == it['product_id'],
                                      orElse: () => null,
                                    );
                                    if (found != null) {
                                      list.add(found);
                                    } else {
                                      it['product_id'] = list.isNotEmpty ? list.first['id'] as int? : null;
                                    }
                                  }
                                  return list.map(
                                    (prod) => DropdownMenuItem<int>(
                                      value: prod['id'] as int,
                                      child: Text(prod['name']?.toString() ?? 'Product #${prod['id']}', overflow: TextOverflow.ellipsis),
                                    ),
                                  ).toList();
                                }(),
                                onChanged: (v) => setDialogState(() {
                                  it['product_id'] = v;
                                  Map<String, dynamic>? prod;
                                  for (final p in _products) {
                                    if (p != null && (p['id'] == v || p['id'].toString() == v.toString())) {
                                      prod = Map<String, dynamic>.from(p as Map);
                                      break;
                                    }
                                  }
                                  if (prod != null) {
                                    final pUnitVal = (prod['primary_unit'] ?? 'KG').toString().trim();
                                    it['primary_unit'] = pUnitVal.isNotEmpty ? pUnitVal : 'KG';
                                    it['unit_type'] = it['primary_unit'];
                                    final sUnitVal = prod['secondary_unit']?.toString().trim();
                                    it['secondary_unit'] = (sUnitVal != null && sUnitVal.isNotEmpty && sUnitVal.toLowerCase() != 'none')
                                        ? sUnitVal
                                        : '';
                                    if (prod['default_selling_price'] != null &&
                                        (double.tryParse(prod['default_selling_price'].toString()) ?? 0) > 0) {
                                      it['price_per_unit'] = prod['default_selling_price'].toString();
                                    }
                                    final bool prodAutoConvert = prod['auto_convert'] == 1 || prod['auto_convert'] == true || prod['auto_convert'] == '1';
                                    final convVal = double.tryParse(prod['conversion_factor']?.toString() ?? '') ?? 1.0;
                                    final curQ = double.tryParse(it['quantity']?.toString() ?? '') ?? 0;
                                    final curP = double.tryParse(it['price_per_unit']?.toString() ?? '') ?? 0;
                                    final bool isSame = it['secondary_unit'] == '' ||
                                        (it['primary_unit'].toString().trim().toLowerCase() == it['secondary_unit'].toString().trim().toLowerCase());

                                    if (isSame) {
                                      it['secondary_quantity'] = '';
                                      it['secondary_price_per_unit'] = '';
                                    } else if (prodAutoConvert && convVal > 0) {
                                      if (curQ > 0) {
                                        it['secondary_quantity'] = (curQ / convVal).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                      }
                                      if (curP > 0) {
                                        it['secondary_price_per_unit'] = (curP * convVal).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                      }
                                    }
                                  }
                                }),
                              ),
                              const SizedBox(height: 10),

                              // 3. Always 2 Quantity inputs: Primary Unit & Secondary Unit
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      decoration: InputDecoration(
                                        labelText: "Quantity ($pUnit)",
                                        hintText: "0",
                                        isDense: true,
                                        border: const OutlineInputBorder(),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      ),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      controller: TextEditingController(text: it['quantity'] ?? '')
                                        ..selection = TextSelection.collapsed(offset: (it['quantity'] ?? '').length),
                                      onChanged: (v) => setDialogState(() {
                                        it['quantity'] = v;
                                        if (autoConvert && conv > 0 && !isSameUnit) {
                                          if (v.trim().isEmpty) {
                                            it['secondary_quantity'] = '';
                                          } else {
                                            final curQ = double.tryParse(v) ?? 0;
                                            it['secondary_quantity'] = (curQ / conv).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                          }
                                        }
                                      }),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      enabled: !isSameUnit,
                                      decoration: InputDecoration(
                                        labelText: isSameUnit ? "Quantity ($pUnit)" : "Quantity ($sUnitDisplay)",
                                        hintText: isSameUnit ? "N/A" : "0",
                                        filled: isSameUnit,
                                        fillColor: isSameUnit ? Colors.grey.shade100 : null,
                                        isDense: true,
                                        border: const OutlineInputBorder(),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      ),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      controller: TextEditingController(text: isSameUnit ? '' : (it['secondary_quantity'] ?? ''))
                                        ..selection = TextSelection.collapsed(offset: (isSameUnit ? '' : (it['secondary_quantity'] ?? '')).length),
                                      onChanged: isSameUnit ? null : (v) => setDialogState(() {
                                        it['secondary_quantity'] = v;
                                        if (autoConvert && conv > 0 && !isSameUnit) {
                                          if (v.trim().isEmpty) {
                                            it['quantity'] = '';
                                          } else {
                                            final sq = double.tryParse(v) ?? 0;
                                            it['quantity'] = (sq * conv).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                          }
                                        }
                                      }),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // 4. Price inputs: Primary Unit & Secondary Unit
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      decoration: InputDecoration(
                                        labelText: "Price / $pUnit",
                                        prefixText: "₹ ",
                                        hintText: "0.00",
                                        isDense: true,
                                        border: const OutlineInputBorder(),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      ),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      controller: TextEditingController(text: it['price_per_unit'] ?? '')
                                        ..selection = TextSelection.collapsed(offset: (it['price_per_unit'] ?? '').length),
                                      onChanged: (v) => setDialogState(() {
                                        it['price_per_unit'] = v;
                                        if (autoConvert && conv > 0 && !isSameUnit) {
                                          if (v.trim().isEmpty) {
                                            it['secondary_price_per_unit'] = '';
                                          } else {
                                            final curP = double.tryParse(v) ?? 0;
                                            it['secondary_price_per_unit'] = (curP * conv).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                          }
                                        }
                                      }),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      enabled: !isSameUnit,
                                      decoration: InputDecoration(
                                        labelText: isSameUnit ? "Price / $pUnit" : "Price / $sUnitDisplay",
                                        prefixText: isSameUnit ? "" : "₹ ",
                                        hintText: isSameUnit ? "N/A" : "0.00",
                                        filled: isSameUnit,
                                        fillColor: isSameUnit ? Colors.grey.shade100 : null,
                                        isDense: true,
                                        border: const OutlineInputBorder(),
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      ),
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      controller: TextEditingController(text: isSameUnit ? '' : (it['secondary_price_per_unit'] ?? ''))
                                        ..selection = TextSelection.collapsed(offset: (isSameUnit ? '' : (it['secondary_price_per_unit'] ?? '')).length),
                                      onChanged: isSameUnit ? null : (v) => setDialogState(() {
                                        it['secondary_price_per_unit'] = v;
                                        if (autoConvert && conv > 0 && !isSameUnit) {
                                          if (v.trim().isEmpty) {
                                            it['price_per_unit'] = '';
                                          } else {
                                            final curSP = double.tryParse(v) ?? 0;
                                            it['price_per_unit'] = (curSP / conv).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '');
                                          }
                                        }
                                      }),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),

                              // 4. Amount (Qty × Price per Primary Unit)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.green.withOpacity(0.06),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.green.withOpacity(0.25)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      "Amount (Qty × Price / $pUnit)",
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.green.shade800,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      "₹${itemAmount.toStringAsFixed(2)}",
                                      style: TextStyle(
                                        fontSize: 15,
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
                onPressed: () => Navigator.pop(innerCtx),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (selectedClientId == null) return;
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
                          final pu = (it['primary_unit'] ?? it['unit_type'] ?? 'Primary').toString().trim();
                          final su = (it['secondary_unit'] ?? '').toString().trim();
                          final sq = double.tryParse(it['secondary_quantity']?.toString() ?? '');
                          final sp = double.tryParse(it['secondary_price_per_unit']?.toString() ?? '');
                          return {
                            'product_id': it['product_id'],
                            'quantity': q,
                            'unit_type': pu.isNotEmpty ? pu : 'Primary',
                            'price_per_unit': p,
                            'amount': q * p,
                            'secondary_unit': su.isNotEmpty ? su : null,
                            'secondary_quantity': sq,
                            'secondary_price_per_unit': sp,
                          };
                        })
                        .toList();

                    final data = {
                      'client_id': selectedClientId,
                      'total_amount': total,
                      'additional_notes': notesCtrl.text,
                            'remarks': remarksCtrl.text,
                            'vehicle_no': vehicleNoCtrl.text,
                            'lr_no': lrNoCtrl.text,
                            'transporter': transporterCtrl.text,
                            'freight_charges': double.tryParse(freightChargesCtrl.text) ?? 0.0,
                            'freight_gst': double.tryParse(freightGstCtrl.text) ?? 0.0,
                            'bank_details': bankDetailsCtrl.text,
                      'items': itemData,
                      'date': selectedDate.toIso8601String(),
                    };

                    if (isEdit) {
                      if (invoice['paid_amount'] != null) data['paid_amount'] = invoice['paid_amount'];
                      if (invoice['discount'] != null) data['discount'] = invoice['discount'];
                      if (invoice['payment_status'] != null) data['payment_status'] = invoice['payment_status'];
                      if (invoice['payment_date'] != null) data['payment_date'] = invoice['payment_date'];
                      if (invoice['payment_account'] != null) data['payment_account'] = invoice['payment_account'];
                    }

                    int? savedInvId;
                    if (isEdit) {
                      final ok = await api.updateInvoice(invoice['id'], data);
                      if (ok) savedInvId = invoice['id'];
                    } else {
                      savedInvId = await api.addInvoiceReturnId(data);
                    }

                    if (savedInvId != null) {
                      if (context.mounted) Navigator.pop(innerCtx);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isEdit ? "Sales Order updated successfully!" : "Sales Order created successfully!"),
                            backgroundColor: Colors.green,
                          ),
                        );
                      }
                      _loadData();
                    } else if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Error saving sales order. Check quantities."),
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
                child: Text(isEdit ? "Update" : "Create Sales Order"),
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
    final double initialBal = CalculationService.calculatePendingBalance(
      totalAmount: total,
      paidAmount: initialPaid,
      discount: initialDiscount,
    );

    final paidCtrl = TextEditingController(text: initialPaid > 0 ? initialPaid.toString() : '0');
    final discCtrl = TextEditingController(text: initialDiscount > 0 ? initialDiscount.toString() : '0');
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
      selectedPaymentAccount = pAccountNames.contains('Petty Cash') ? 'Petty Cash' : pAccountNames.first;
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
                  "Total Invoice: ₹$total",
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

                  final api = Provider.of<ApiService>(context, listen: false);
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

  Future<void> _deleteInvoice(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Sales Order"),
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
                                orElse: () => <String, dynamic>{'company_name': 'Unknown'},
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
                                      orElse: () => <String, dynamic>{},
                                    );
                                    prodName = found['name'] ?? '';
                                  }
                                  if (prodName.isEmpty) prodName = 'Item';
                                  final hsnVal =
                                      i['product']?['hsn'] ?? i['hsn'] ?? '';
                                  double gstRate = 0.0;
                                  if (i['product'] != null && i['product']['gst_rate'] != null) {
                                    gstRate = double.tryParse(i['product']['gst_rate'].toString()) ?? 0.0;
                                  } else if (i['product_id'] != null) {
                                    final found = _products.firstWhere(
                                      (p) => p != null && p['id'] == i['product_id'],
                                      orElse: () => <String, dynamic>{},
                                    );
                                    if (found.isNotEmpty && found['gst_rate'] != null) {
                                      gstRate = double.tryParse(found['gst_rate'].toString()) ?? 0.0;
                                    }
                                  }

                                  return {
                                    'name': prodName,
                                    'hsn': hsnVal,
                                    'quantity': i['quantity'] ?? 1,
                                    'price_per_unit': i['price_per_unit'] ?? 0,
                                    'gst_rate': gstRate,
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
                                'paid_amount': inv['paid_amount'],
                                'payment_account': inv['payment_account'],
                                'remarks': inv['remarks'],
                              };
                              int? existingGstId;
                              final saleId = inv['id'];
                              if (saleId != null) {
                                final match = _gstInvoices.firstWhere(
                                  (gi) => gi['sale_id'] == saleId,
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
                            if (company.isSuperAdmin || company.hasPermission('sales', 'update'))
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit),
                                  title: Text("Edit"),
                                ),
                              ),
                            if (company.isSuperAdmin || company.hasPermission('sales', 'update'))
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
                            if (company.isSuperAdmin || company.hasPermission('sales', 'create') || company.hasPermission('sales', 'update'))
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
                        child: Builder(
                          builder: (context) {
                            final linkedGst = _getLinkedGst(inv);
                            final invPaid = (inv['paid_amount'] ?? 0).toDouble();
                            final gstPaid = (linkedGst?['paid_amount'] as num?)?.toDouble() ?? 0.0;
                            final displayPaid = gstPaid > 0 ? gstPaid : invPaid;
                            return Column(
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
                                if (displayPaid > 0)
                                  Text(
                                    "Paid: ₹${displayPaid.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}",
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
                            final linkedGst = _getLinkedGst(inv);
                            double balAmt;
                            double paidAmt;
                            String displayStatus;

                            if (linkedGst != null) {
                              final gstGrand = (linkedGst['grand_total'] as num?)?.toDouble() ?? 0.0;
                              final gstPaid = (linkedGst['paid_amount'] as num?)?.toDouble() ?? 0.0;
                              final gstBal = (linkedGst['balance_amount'] as num?)?.toDouble() ??
                                  (gstGrand - gstPaid).clamp(0.0, double.infinity);
                              balAmt = gstBal;
                              paidAmt = gstPaid;
                              displayStatus = linkedGst['status']?.toString() ?? 'Unpaid';
                              if (balAmt <= 0.01 && gstGrand > 0) {
                                displayStatus = 'Paid';
                              } else if (paidAmt > 0.01) {
                                displayStatus = 'Partial';
                              } else {
                                displayStatus = 'Unpaid';
                              }
                            } else {
                              final totalAmt = (inv['total_amount'] ?? 0).toDouble();
                              final invPaid = (inv['paid_amount'] ?? 0).toDouble();
                              final discAmt = (inv['discount'] ?? 0).toDouble();
                              balAmt = CalculationService.calculatePendingBalance(
                                totalAmount: totalAmt,
                                paidAmount: invPaid,
                                discount: discAmt,
                              );
                              paidAmt = invPaid;
                              displayStatus = inv['payment_status'] ?? 'Unpaid';
                              if (balAmt <= 0.01 && totalAmt > 0) {
                                displayStatus = 'Paid';
                              } else if (paidAmt > 0.01 && (displayStatus == 'Unpaid' || displayStatus.isEmpty)) {
                                displayStatus = 'Partial';
                              }
                            }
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
                                    "Bal: ₹${balAmt.toStringAsFixed(2)}",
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
          padding: const EdgeInsets.all(12),
          color: Colors.blueGrey[50],
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Sales Orders: ${filtered.length}",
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

  Map<String, dynamic>? _linkedGst(dynamic inv) {
    final saleId = inv['id'];
    if (saleId == null) return null;
    final matches = _gstInvoices.where((gi) => gi['sale_id'] == saleId);
    return matches.isNotEmpty ? matches.first : null;
  }

  /// Per-item GST -> subtotal -> freight (if buyer) -> CGST/SGST/IGST -> round-off.
  /// Matches exactly the same logic used in Create GST Invoice form.
  Map<String, double> _computeTotals(dynamic inv, {bool isInter = false}) {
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
    final freightPaidBy = inv['freight_paid_by']?.toString() ?? 'Buyer';
    double taxableAmount = subtotal;
    if (freightPaidBy == 'Buyer') taxableAmount += loading + freight;

    final rawTotal = taxableAmount + gstAmount;
    final rounded = rawTotal.roundToDouble();
    final roundOff = rounded - rawTotal;

    return {
      'subtotal': subtotal,
      'taxable_amount': taxableAmount,
      'cgst': cgst,
      'sgst': sgst,
      'igst': igst,
      'gst_amount': gstAmount,
      'loading': loading,
      'freight': freight,
      'round_off': roundOff,
      'grand_total': rounded,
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
        final gstInv = _linkedGst(inv);
        final bool isInter =
            gstInv != null ? ((gstInv['is_inter_state'] ?? 0) == 1) : false;
        final totals = _computeTotals(inv, isInter: isInter);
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
                  builder: (context) {
                    final tabPaid = gstInv != null && gstInv['paid_amount'] != null
                        ? ((gstInv['paid_amount'] as num).toDouble())
                        : ((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
                    final tabDisc = ((inv['discount'] as num?)?.toDouble() ?? 0.0);
                    final gstBal = gstInv != null && gstInv['balance_amount'] != null
                        ? ((gstInv['balance_amount'] as num).toDouble())
                        : null;
                    final tabBal = gstBal ?? CalculationService.calculatePendingBalance(
                      totalAmount: totals['grand_total']!,
                      paidAmount: tabPaid,
                      discount: tabDisc,
                    );
                    String tabStatus = gstInv?['status']?.toString() ?? inv['payment_status']?.toString() ?? 'Unpaid';
                    if (tabBal <= 0.01 && totals['grand_total']! > 0) {
                      tabStatus = 'Paid';
                    } else if (tabPaid > 0.01) {
                      tabStatus = 'Partial';
                    }
                    return _detailRow('Payment Status', tabStatus);
                  },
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
                _detailRow('Name', custName),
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
                  final prodName =
                      it['product']?['name']?.toString() ??
                      it['description']?.toString() ??
                      it['name']?.toString() ??
                      'Item ${idx + 1}';
                  final hsn = it['product']?['hsn']?.toString() ??
                      it['hsn']?.toString() ??
                      '';
                  final qty = (it['quantity'] as num?)?.toDouble() ?? 0.0;
                  final rate =
                      (it['price_per_unit'] as num?)?.toDouble() ?? 0.0;
                  final discount =
                      (it['discount'] as num?)?.toDouble() ?? 0.0;
                  final gstRate =
                      (it['gst_rate'] as num?)?.toDouble() ?? 0.0;
                  final amount = (qty * rate) - discount;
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
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade200),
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
                                'Rate: â‚¹$rate',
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
                            'Discount: â‚¹${discount.toStringAsFixed(2)}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey),
                          ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            'Amount: â‚¹${amount.toStringAsFixed(2)}',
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
                      if ((totals['loading'] ?? 0) > 0 ||
                          (totals['freight'] ?? 0) > 0) ...[
                        if ((totals['loading'] ?? 0) > 0)
                          _summaryRow(
                              'Loading Charges', totals['loading']!),
                        if ((totals['freight'] ?? 0) > 0)
                          _summaryRow(
                              'Freight Charges', totals['freight']!),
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
                            'â‚¹${totals['grand_total']!.toStringAsFixed(0)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 17,
                              color: Colors.teal.shade800,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Builder(
                        builder: (context) {
                          final tabPaid = ((inv['paid_amount'] as num?)?.toDouble() ?? 0.0);
                          final tabDisc = ((inv['discount'] as num?)?.toDouble() ?? 0.0);
                          final tabBal = CalculationService.calculatePendingBalance(
                            totalAmount: totals['grand_total']!,
                            paidAmount: tabPaid,
                            discount: tabDisc,
                          );
                          return Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Paid: ₹${tabPaid.toStringAsFixed(2)}',
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.blueGrey),
                              ),
                              Text(
                                'Balance: ₹${tabBal.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: tabBal <= 0.01 ? Colors.green.shade700 : Colors.red.shade700,
                                ),
                              ),
                            ],
                          );
                        },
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
            Text('â‚¹${value.toStringAsFixed(2)}',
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
                  ContextualLookupDropdown(
                    value: selectedGroup,
                    labelText: "Customer Group",
                    items: _customerGroups,
                    lookupCategory: "Customer Group",
                    onRefreshRequested: () async {
                      final groupConfigs = await Provider.of<ApiService>(context, listen: false)
                          .getAppConfigurations(category: 'Customer Group', status: 'Active');
                      final fresh = groupConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                      if (fresh.isNotEmpty) {
                        setDialogState(() {
                          _customerGroups = fresh;
                        });
                      }
                    },
                    onChanged: (v) {
                      if (v != null) {
                        setDialogState(() {
                          if (!_customerGroups.contains(v)) _customerGroups.add(v);
                          selectedGroup = v;
                        });
                      }
                    },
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
                            DropdownButtonFormField<String>(
                              value: ['Savings', 'Current'].contains(b['ac_type']) ? b['ac_type'] : 'Savings',
                              decoration: const InputDecoration(
                                labelText: "A/C Type",
                              ),
                              items: const [
                                DropdownMenuItem(value: 'Savings', child: Text('Savings')),
                                DropdownMenuItem(value: 'Current', child: Text('Current')),
                              ],
                              onChanged: (v) {
                                setDialogState(() {
                                  b['ac_type'] = v ?? 'Savings';
                                });
                              },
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
