import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/invoice_service.dart';
import '../services/api_service.dart';
import '../templates/gst_invoice_template.dart';
import '../services/pdf_invoice_service.dart';
import 'package:path/path.dart' as p;

class InvoicesTab extends StatelessWidget {
  const InvoicesTab({super.key});

  static void switchToNewInvoice() {}

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: const GstInvoiceListTab(),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// LIST TAB
// ─────────────────────────────────────────────────────────────────────────────
class GstInvoiceListTab extends StatefulWidget {
  const GstInvoiceListTab({super.key});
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
  }

  @override
  void dispose() {
    InvoiceService.gstInvoiceUpdateNotifier.removeListener(_load);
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
    final inv = await _svc.getGstInvoiceById(id);
    if (inv == null || !mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final company = await api.getCompanyProfile() ?? {};
    await _openInBrowser(inv, company);
  }

  Future<void> _delete(int id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Invoice?'),
        content: const Text('This cannot be undone.'),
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

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_invoices.isEmpty)
      return const Center(
        child: Text(
          'No GST invoices yet.\nCreate one from the Sales tab.',
          textAlign: TextAlign.center,
        ),
      );
    return ListView.builder(
      itemCount: _invoices.length,
      padding: const EdgeInsets.all(8),
      itemBuilder: (_, i) {
        final inv = _invoices[i];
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
            subtitle: Text(
              '${inv['customer_name'] ?? 'Unknown'}\n${inv['date'] ?? ''}',
            ),
            isThreeLine: true,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '₹${(inv['grand_total'] ?? 0).toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                    fontSize: 15,
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'print') _open(inv['id']);
                    if (v == 'delete') _delete(inv['id']);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'print',
                      child: ListTile(
                        leading: Icon(Icons.print),
                        title: Text('View / Print'),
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
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FORM TAB
// ─────────────────────────────────────────────────────────────────────────────
class GstInvoiceFormTab extends StatefulWidget {
  static Map<String, dynamic>? pendingSaleData;
  final int? editInvoiceId;
  final VoidCallback? onSaved;
  final VoidCallback? onCancel;

  const GstInvoiceFormTab({
    super.key,
    this.editInvoiceId,
    this.onSaved,
    this.onCancel,
  });

  @override
  State<GstInvoiceFormTab> createState() => _GstInvoiceFormTabState();
}

class _GstInvoiceFormTabState extends State<GstInvoiceFormTab> {
  final _svc = InvoiceService();
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  bool _isPrintingPdf = false;
  bool _isSavingPdf = false;
  String? _pdfStatusMessage;
  String? _savedGstPdfPath;
  Map<String, dynamic>? _generatedInvoice;
  String? _errorMessage;

  // Invoice meta
  String _invoiceNo = '';
  DateTime _date = DateTime.now();
  int? _saleId;

  // Customer
  List<Map<String, dynamic>> _customers = [];
  int? _selectedCustomerId;
  final _nameCtrl = TextEditingController();
  final _gstinCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();

  // Items
  final List<Map<String, TextEditingController>> _items = [];

  // Transport
  final _weightCtrl = TextEditingController(text: '0');
  final _weightAdjCtrl = TextEditingController(text: '0');
  final _loadingCtrl = TextEditingController(text: '0');
  final _freightCtrl = TextEditingController(text: '0');
  String _freightPaidBy = 'Buyer';
  final _vehicleCtrl = TextEditingController();
  final _lrCtrl = TextEditingController();
  final _transporterCtrl = TextEditingController();

  // GST
  double _gstRate = 18.0;
  String _companyState = '';

  // Remarks / Bank
  final _remarksCtrl = TextEditingController();
  final _bankCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _init();
    _addItem();
  }

  Future<void> _init() async {
    _customers = await _svc.getGstCustomers();
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final company = await api.getCompanyProfile();
    _companyState = company?['state'] ?? company?['address'] ?? '';
    final bankInfo =
        '${company?['company_name'] ?? ''}\n${company?['bank_details'] ?? ''}';
    _bankCtrl.text = bankInfo;

    if (widget.editInvoiceId != null) {
      final inv = await _svc.getGstInvoiceById(widget.editInvoiceId!);
      if (inv != null) {
        _invoiceNo = inv['invoice_no'] ?? '';
        _saleId = inv['sale_id'] as int?;
        if (inv['date'] != null) {
          try {
            final parts = (inv['date'] as String).split('/');
            if (parts.length == 3) {
              _date = DateTime(
                int.parse(parts[2]),
                int.parse(parts[1]),
                int.parse(parts[0]),
              );
            }
          } catch (_) {}
        }
        _selectedCustomerId = inv['customer_id'] as int?;

        final cust = inv['customer'] ?? {};
        _nameCtrl.text =
            cust['name_board'] ??
            cust['company_name'] ??
            inv['customer_name'] ??
            '';
        _gstinCtrl.text = cust['gstin'] ?? '';
        _stateCtrl.text = cust['state'] ?? '';
        _addrCtrl.text = cust['address'] ?? '';
        _contactCtrl.text = cust['contact_person'] ?? '';
        _phoneCtrl.text = cust['phone'] ?? '';

        final itemList = inv['items'] as List? ?? [];
        _items.clear();
        if (itemList.isNotEmpty) {
          for (var it in itemList) {
            _items.add({
              'desc': TextEditingController(text: it['description'] ?? ''),
              'hsn': TextEditingController(text: it['hsn'] ?? ''),
              'qty': TextEditingController(text: (it['qty'] ?? 1).toString()),
              'rate': TextEditingController(text: (it['rate'] ?? 0).toString()),
            });
          }
        } else {
          _addItem();
        }

        _weightCtrl.text = (inv['weight'] ?? 0).toString();
        _weightAdjCtrl.text = (inv['weight_adj'] ?? 0).toString();
        _loadingCtrl.text = (inv['loading_charges'] ?? 0).toString();
        _freightCtrl.text = (inv['freight_charges'] ?? 0).toString();
        _freightPaidBy = inv['freight_paid_by'] ?? 'Buyer';
        _vehicleCtrl.text = inv['vehicle_no'] ?? '';
        _lrCtrl.text = inv['lr_no'] ?? '';
        _transporterCtrl.text = inv['transporter'] ?? '';
        _gstRate = (inv['gst_rate'] as num?)?.toDouble() ?? 18.0;
        _remarksCtrl.text = inv['remarks'] ?? '';
        if (inv['bank_details'] != null &&
            inv['bank_details'].toString().isNotEmpty) {
          _bankCtrl.text = inv['bank_details'];
        }
      }
    } else {
      _invoiceNo = await _svc.generateInvoiceNo();
      if (GstInvoiceFormTab.pendingSaleData != null) {
        final data = GstInvoiceFormTab.pendingSaleData!;
        GstInvoiceFormTab.pendingSaleData = null;
        await _applyPendingSaleData(data);
      }
    }

    if (mounted) setState(() {});
  }

  Future<void> _applyPendingSaleData(Map<String, dynamic> data) async {
    _saleId = data['saleId'] as int?;
    if (_customers.isEmpty) {
      _customers = await _svc.getGstCustomers();
    }

    // Try finding customer in _customers: by clientId, then by name, then by gstin
    int? matchedId = data['clientId'] as int?;
    if (matchedId != null && !_customers.any((c) => c['id'] == matchedId)) {
      matchedId = null;
    }
    if (matchedId == null && data['clientName'] != null) {
      final searchName = data['clientName'].toString().trim().toLowerCase();
      final match = _customers.firstWhere(
        (c) =>
            ((c['name_board'] ?? c['company_name'] ?? '')
                .toString()
                .trim()
                .toLowerCase()) ==
            searchName,
        orElse: () => {},
      );
      if (match.isNotEmpty) {
        matchedId = match['id'] as int?;
      }
    }
    if (matchedId == null &&
        data['clientGstin'] != null &&
        data['clientGstin'].toString().trim().isNotEmpty) {
      final searchGstin = data['clientGstin'].toString().trim().toLowerCase();
      final match = _customers.firstWhere(
        (c) =>
            (c['gstin'] ?? '').toString().trim().toLowerCase() == searchGstin,
        orElse: () => {},
      );
      if (match.isNotEmpty) {
        matchedId = match['id'] as int?;
      }
    }

    if (matchedId == null &&
        data['clientName'] != null &&
        data['clientName'].toString().trim().isNotEmpty) {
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
      _gstinCtrl.text = data['clientGstin'] ?? '';
      _stateCtrl.text =
          (data['clientState'] != null &&
              data['clientState'].toString().trim().isNotEmpty)
          ? data['clientState'].toString().trim()
          : (_companyState.isNotEmpty ? _companyState : 'Tamil Nadu');
      _addrCtrl.text = data['clientAddress'] ?? '';
      _phoneCtrl.text = data['clientPhone'] ?? '';
      _contactCtrl.text = data['clientContact'] ?? '';
    }

    if (data['items'] != null &&
        data['items'] is List &&
        (data['items'] as List).isNotEmpty) {
      _items.clear();
      for (var item in data['items']) {
        _items.add({
          'desc': TextEditingController(text: item['name'] ?? ''),
          'hsn': TextEditingController(text: item['hsn'] ?? ''),
          'qty': TextEditingController(
            text: (item['quantity'] ?? '1').toString(),
          ),
          'rate': TextEditingController(
            text: (item['price_per_unit'] ?? '0').toString(),
          ),
        });
      }
    }
    if (mounted) setState(() {});
  }

  void _addItem() {
    setState(() {
      _items.add({
        'desc': TextEditingController(),
        'hsn': TextEditingController(),
        'qty': TextEditingController(text: '1'),
        'rate': TextEditingController(text: '0'),
      });
    });
  }

  double get _subtotal => _items.fold(0.0, (s, it) {
    final q = double.tryParse(it['qty']!.text) ?? 0;
    final r = double.tryParse(it['rate']!.text) ?? 0;
    return s + q * r;
  });

  Map<String, double> get _gst {
    final loading = double.tryParse(_loadingCtrl.text) ?? 0;
    final freight = double.tryParse(_freightCtrl.text) ?? 0;
    final customerState = _stateCtrl.text.trim().toLowerCase();
    final companyState = _companyState.toLowerCase();
    final isInter =
        customerState.isNotEmpty &&
        companyState.isNotEmpty &&
        customerState != companyState;
    return _svc.calculateGst(
      subtotal: _subtotal,
      loadingCharges: loading,
      freightCharges: freight,
      freightPaidBy: _freightPaidBy,
      gstRate: _gstRate,
      isInterState: isInter,
    );
  }

  void _fillCustomer(int id) {
    final c = _customers.firstWhere((c) => c['id'] == id, orElse: () => {});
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
    setState(() {});
  }

  Future<void> _generate() async {
    setState(() => _errorMessage = null);
    if (!_form.currentState!.validate()) return;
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
      if (custId == 0) custId = await _svc.saveGstCustomer(custData);

      if (_invoiceNo.trim().isEmpty) {
        _invoiceNo = await _svc.generateInvoiceNo();
      }

      final loading = double.tryParse(_loadingCtrl.text) ?? 0;
      final freight = double.tryParse(_freightCtrl.text) ?? 0;
      final weight = double.tryParse(_weightCtrl.text) ?? 0;
      final weightAdj = double.tryParse(_weightAdjCtrl.text) ?? 0;
      final gstResult = _gst;
      final isInter = gstResult['igst']! > 0 ? 1 : 0;

      final invData = {
        'invoice_no': _invoiceNo,
        'date': '${_date.day}/${_date.month}/${_date.year}',
        'sale_id': _saleId,
        'customer_id': custId,
        'customer_snapshot': jsonEncode(custData),
        'weight': weight,
        'weight_adj': weightAdj,
        'total_weight': weight + weightAdj,
        'loading_charges': loading,
        'freight_charges': freight,
        'freight_paid_by': _freightPaidBy,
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
        'created_at': DateTime.now().toIso8601String(),
      };

      final itemList = _items
          .map(
            (it) => {
              'description': it['desc']!.text.trim().isNotEmpty
                  ? it['desc']!.text.trim()
                  : 'Item',
              'hsn': it['hsn']!.text.trim(),
              'qty': double.tryParse(it['qty']!.text) ?? 0,
              'rate': double.tryParse(it['rate']!.text) ?? 0,
              'amount':
                  (double.tryParse(it['qty']!.text) ?? 0) *
                  (double.tryParse(it['rate']!.text) ?? 0),
            },
          )
          .toList();

      final id = await _svc.saveGstInvoice(
        invoiceData: invData,
        items: itemList,
      );

      final fullInv = await _svc.getGstInvoiceById(id);
      if (!mounted) return;
      final api = Provider.of<ApiService>(context, listen: false);
      final company = await api.getCompanyProfile() ?? {};

      if (fullInv != null) {
        _openInBrowser(fullInv, company);
      }

      if (mounted) {
        setState(() {
          _saving = false;
          _generatedInvoice = fullInv ?? invData;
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
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: ctrl,
        readOnly: readOnly,
        keyboardType: keyboard,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
        ),
        validator: required
            ? (v) => v == null || v.isEmpty ? 'Required' : null
            : null,
        onChanged: (_) => setState(() {}),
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
    if (_generatedInvoice != null) {
      return _buildInvoiceSuccessView(_generatedInvoice!);
    }

    if (GstInvoiceFormTab.pendingSaleData != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final data = GstInvoiceFormTab.pendingSaleData;
        if (data == null) return;
        GstInvoiceFormTab.pendingSaleData = null;
        await _applyPendingSaleData(data);
      });
    }

    final gstResult = _gst;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                      const Text(
                        'Create GST Invoice',
                        style: TextStyle(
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
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Invoice No',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.all(10),
                    ),
                    child: Text(
                      _invoiceNo,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Invoice Date',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.all(10),
                      suffixIcon: Icon(Icons.calendar_today, size: 16),
                    ),
                    child: Text('${_date.day}/${_date.month}/${_date.year}'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Customer
            _sectionTitle('Customer Details'),

            _field(
              _nameCtrl,
              'Name Board / Customer Name',
              required: true,
              readOnly: true,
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
            _sectionTitle('Item Details'),
            ..._items.asMap().entries.map((e) {
              final i = e.key;
              final it = e.value;
              final qty = double.tryParse(it['qty']!.text) ?? 0;
              final rate = double.tryParse(it['rate']!.text) ?? 0;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Item ${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      TextFormField(
                        controller: it['desc'],
                        readOnly: true,
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder(),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: it['hsn'],
                              readOnly: true,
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
                              controller: it['qty'],
                              readOnly: true,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Qty',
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
                              controller: it['rate'],
                              readOnly: true,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Rate ₹',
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
                          SizedBox(
                            width: 90,
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Amount',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.all(10),
                              ),
                              child: Text(
                                '₹${(qty * rate).toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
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
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Sub Total: ₹${_subtotal.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),

            // Transport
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
            Row(
              children: [
                Expanded(
                  child: _field(
                    _loadingCtrl,
                    'Loading Charges ₹',
                    keyboard: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _field(
                    _freightCtrl,
                    'Freight Charges ₹',
                    keyboard: TextInputType.number,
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
                    title: const Text('Buyer'),
                    value: 'Buyer',
                    groupValue: _freightPaidBy,
                    onChanged: (v) => setState(() => _freightPaidBy = v!),
                  ),
                ),
                Expanded(
                  child: RadioListTile<String>(
                    title: const Text('Company'),
                    value: 'Company',
                    groupValue: _freightPaidBy,
                    onChanged: (v) => setState(() => _freightPaidBy = v!),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(child: _field(_vehicleCtrl, 'Vehicle No')),
                const SizedBox(width: 10),
                Expanded(child: _field(_lrCtrl, 'LR / RR No')),
                const SizedBox(width: 10),
                Expanded(child: _field(_transporterCtrl, 'Transporter')),
              ],
            ),

            // GST
            _sectionTitle('GST Details'),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<double>(
                    value: _gstRate,
                    decoration: const InputDecoration(
                      labelText: 'GST Rate %',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                    items: [0.0, 5.0, 12.0, 18.0, 28.0]
                        .map(
                          (r) => DropdownMenuItem(value: r, child: Text('$r%')),
                        )
                        .toList(),
                    onChanged: null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'GST Type',
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.all(10),
                    ),
                    child: Text(
                      gstResult['igst']! > 0
                          ? 'Inter-State (IGST)'
                          : 'Intra-State (CGST+SGST)',
                      style: TextStyle(
                        color: gstResult['igst']! > 0
                            ? Colors.orange
                            : Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Summary Card
            Card(
              color: Colors.green.shade50,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    _sumRow('Sub Total', _subtotal),
                    if (_freightPaidBy == 'Buyer') ...[
                      _sumRow(
                        'Loading Charges',
                        double.tryParse(_loadingCtrl.text) ?? 0,
                      ),
                      _sumRow(
                        'Freight Charges',
                        double.tryParse(_freightCtrl.text) ?? 0,
                      ),
                    ] else ...[
                      _sumRow(
                        'Loading (Company Expense)',
                        double.tryParse(_loadingCtrl.text) ?? 0,
                        grey: true,
                      ),
                      _sumRow(
                        'Freight (Company Expense)',
                        double.tryParse(_freightCtrl.text) ?? 0,
                        grey: true,
                      ),
                    ],
                    _sumRow('Taxable Amount', gstResult['taxable_amount']!),
                    if (gstResult['igst']! > 0)
                      _sumRow('IGST @ $_gstRate%', gstResult['igst']!)
                    else ...[
                      _sumRow('CGST @ ${_gstRate / 2}%', gstResult['cgst']!),
                      _sumRow('SGST @ ${_gstRate / 2}%', gstResult['sgst']!),
                    ],
                    if ((gstResult['round_off'] ?? 0).abs() > 0.001)
                      _sumRow('Round Off', gstResult['round_off']!),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'GRAND TOTAL',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '₹${gstResult['grand_total']!.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                            color: Colors.green.shade800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Remarks & Bank
            _sectionTitle('Remarks & Bank Details'),
            _field(
              _remarksCtrl,
              'Remarks / Terms & Conditions',
              hint: 'E.g. Subject to local jurisdiction...',
            ),
            _field(
              _bankCtrl,
              'Bank Details for Payment',
              hint: 'Bank name, A/C No, IFSC...',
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
                          : const Icon(Icons.picture_as_pdf),
                      label: Text(
                        _saving ? 'Generating...' : 'Generate Invoice',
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
          '₹${value.toStringAsFixed(2)}',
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
              Row(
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
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Invoice Generated',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Invoice has been generated successfully.',
                        style: TextStyle(
                          color: Color(0xFF616161),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  widget.onSaved?.call();
                },
              ),
            ],
          ),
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
                      Text(
                        'Date: ${inv['date'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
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
                                it['description'] ?? 'Item',
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            Text(
                              '${it['qty'] ?? 1} x ₹${_fmtNumber(it['rate'])} = ',
                              style: TextStyle(
                                color: Colors.grey.shade700,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              '₹${_fmtNumber(it['amount'])}',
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
                        '₹${_fmtNumber(inv['taxable_amount'])}',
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
                        '₹${_fmtNumber((double.tryParse(inv['cgst_amount']?.toString() ?? '') ?? 0) + (double.tryParse(inv['sgst_amount']?.toString() ?? '') ?? 0) + (double.tryParse(inv['igst_amount']?.toString() ?? '') ?? 0))}',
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
                        '₹${_fmtNumber(inv['grand_total'])}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.green.shade800,
                        ),
                      ),
                    ],
                  ),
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
              OutlinedButton.icon(
                onPressed: (_isPrintingPdf || _isSavingPdf)
                    ? null
                    : () {
                        widget.onSaved?.call();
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
    final html = generateInvoiceHtml(inv, company);
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/invoice_${inv['invoice_no']?.replaceAll('/', '_') ?? 'temp'}.html',
    );
    await file.writeAsString(html);
    final uri = Uri.file(file.path);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  } catch (e, stack) {
    debugPrint('Could not open invoice in browser: $e\n$stack');
  }
}
