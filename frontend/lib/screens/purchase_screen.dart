import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import '../widgets/contextual_lookup_dropdown.dart';

import 'dart:convert';
import '../services/calculation_service.dart';

class PurchaseTab extends StatelessWidget {
  const PurchaseTab({super.key});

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
                Tab(text: 'Purchases', icon: Icon(Icons.shopping_cart)),
                Tab(text: 'Purchases Invoices', icon: Icon(Icons.receipt)),
                Tab(text: 'Vendors', icon: Icon(Icons.business)),
              ],
            ),
          ),
          const Expanded(
            child: TabBarView(
              children: [
                PurchaseListTab(),
                PurchaseInvoicesTab(),
                VendorsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- TAB 1: PURCHASES (ENTRY & LIST) ---
class PurchaseListTab extends StatefulWidget {
  const PurchaseListTab({super.key});
  @override
  State<PurchaseListTab> createState() => _PurchaseListTabState();
}

class _PurchaseListTabState extends State<PurchaseListTab> {
  List<dynamic> _items = [];
  List<dynamic> _products = [];
  List<dynamic> _employees = [];
  List<dynamic> _vendors = [];
  List<dynamic> _paymentAccounts = [];
  bool _isLoading = true;

  DateTime? _startDate;
  DateTime? _endDate;
  int? _selectedVendorId;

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
                    "Filter Purchases",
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
                value: _selectedVendorId,
                decoration: const InputDecoration(
                  labelText: "Vendor",
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text("All Vendors"),
                  ),
                  ..._vendors.map(
                    (v) => DropdownMenuItem(
                      value: v['id'] as int?,
                      child: Text(v['name']),
                    ),
                  ),
                ],
                onChanged: (v) {
                  setSheetState(() => _selectedVendorId = v);
                  setState(() => _selectedVendorId = v);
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
  }

  Future<void> _loadData() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final items = await api.getRawMaterials();
      final prods = await api.getProducts();
      final emps = await api.getEmployees();
      final vends = await api.getVendors();
      final pAccounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');

      if (mounted) {
        setState(() {
          _items = items;
          _products = prods;
          _employees = emps;
          _vendors = vends;
          _paymentAccounts = pAccounts;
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

  Future<void> _showPaymentDialog(dynamic item) async {
    try {
      final double total = double.tryParse(item['cost']?.toString() ?? '0') ?? 0.0;
      final double initialPaid = double.tryParse(item['paid_amount']?.toString() ?? '0') ?? 0.0;
      final double initialDiscount = double.tryParse(item['discount']?.toString() ?? '0') ?? 0.0;

      final paidCtrl = TextEditingController(text: initialPaid > 0 ? initialPaid.toString() : '');
      final discCtrl = TextEditingController(text: initialDiscount > 0 ? initialDiscount.toString() : '');
      
      DateTime selectedPayDate = DateTime.now();
      if (item['payment_date'] != null && item['payment_date'].toString().trim().isNotEmpty) {
        try {
          selectedPayDate = DateTime.parse(item['payment_date'].toString().trim());
        } catch (_) {
          selectedPayDate = DateTime.now();
        }
      }

      if (_paymentAccounts.isEmpty) {
        try {
          final api = Provider.of<ApiService>(context, listen: false);
          _paymentAccounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
        } catch (_) {}
      }

      List<String> pAccountNames = _paymentAccounts
          .map((a) => a['name']?.toString().trim() ?? '')
          .where((n) => n.isNotEmpty)
          .toSet()
          .toList();
      if (!pAccountNames.contains('Petty Cash')) {
        pAccountNames.insert(0, 'Petty Cash');
      }

      String selectedPaymentAccount = item['payment_account']?.toString().trim() ?? '';
      if (selectedPaymentAccount.isEmpty || !pAccountNames.contains(selectedPaymentAccount)) {
        selectedPaymentAccount = pAccountNames.contains('Petty Cash') ? 'Petty Cash' : pAccountNames.first;
      }

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) {
            double p = double.tryParse(paidCtrl.text) ?? 0;
            double d = double.tryParse(discCtrl.text) ?? 0;
            double bal = CalculationService.calculatePendingBalance(totalAmount: total, paidAmount: p, discount: d);

            return AlertDialog(
              title: const Text("Manage Payment"),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "Total Cost: ₹${total.toStringAsFixed(2)}",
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
                          color: bal <= 0 ? Colors.green : Colors.red,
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
                  String status = "Unpaid";
                  if (finalPaid + finalDisc >= total) {
                    status = "Paid";
                  } else if (finalPaid > 0) {
                    status = "Partial";
                  }

                  final api = Provider.of<ApiService>(context, listen: false);
                  await api.recordPayment('purchase', item['id'], {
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
    } catch (e, stack) {
      debugPrint('Error showing payment dialog: $e\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error opening payment dialog: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showDetails(dynamic item) {
    final dt = DateTime.parse(item['date']).toLocal();
    final emp = _employees.firstWhere(
      (e) => e['id'] == item['handled_by_employee_id'],
      orElse: () => <String, dynamic>{'name': 'Unknown'},
    );
    final vendor = _vendors.firstWhere(
      (v) => v['id'] == item['vendor_id'],
      orElse: () => <String, dynamic>{'name': 'None'},
    );
    final p = item['product'] ?? {};

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Purchase Details"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow("Material", p['name'] ?? 'Unknown'),
              _detailRow(
                "Quantity",
                "${item['unit_type'] == p['secondary_unit'] ? (item['quantity_secondary'] ?? 0) : item['quantity_primary']} ${item['unit_type'] ?? ''}",
              ),
              if (p['secondary_unit'] != null)
                _detailRow(
                  "Equivalent",
                  "${item['unit_type'] == p['secondary_unit'] ? item['quantity_primary'] : (item['quantity_secondary'] ?? 0)} ${item['unit_type'] == p['secondary_unit'] ? p['primary_unit'] : p['secondary_unit']}",
                ),
              _detailRow("Price per Unit", "₹${item['price_per_unit'] ?? 0}"),
              _detailRow("Date", "${dt.day}/${dt.month}/${dt.year}"),
              _detailRow("Vendor", vendor['name']),
              _detailRow("Handled By", emp['name']),
              const Divider(),
              const Text(
                "Payment Summary",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
              _detailRow("Total Cost", "₹${item['cost']}"),
              _detailRow("Paid Amount", "₹${item['paid_amount'] ?? 0.0}"),
              _detailRow("Discount", "₹${item['discount'] ?? 0.0}"),
              _detailRow(
                "Balance",
                "₹${CalculationService.calculatePendingBalance(totalAmount: (item['cost'] ?? 0).toDouble(), paidAmount: (item['paid_amount'] ?? 0).toDouble(), discount: (item['discount'] ?? 0).toDouble())}",
              ),
              _detailRow("Status", item['payment_status'] ?? 'Unpaid'),
              if (item['payment_account'] != null && item['payment_account'].toString().isNotEmpty)
                _detailRow("Payment Account", item['payment_account'].toString()),
              if (item['payment_date'] != null)
                _detailRow("Payment Date", item['payment_date'].split('T')[0]),
            ],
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

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("$label: ", style: const TextStyle(fontWeight: FontWeight.bold)),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  Future<void> _deleteItem(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Confirm Delete"),
        content: const Text(
          "Are you sure? This will reverse the stock addition.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text("Delete"),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      await Provider.of<ApiService>(
        context,
        listen: false,
      ).deleteRawMaterial(id);
      _loadData();
    }
  }

  Future<void> _showAddEditDialog([dynamic item]) async {
    final isEdit = item != null;
    int? selectedProductId = isEdit ? item['product_id'] : null;
    String? initialQty;
    if (isEdit) {
      final p = item['product'];
      if (p != null && item['unit_type'] == p['secondary_unit']) {
        initialQty =
            (item['quantity_secondary'] ??
                    (item['quantity_primary'] /
                        (p['conversion_factor'] ?? 1.0)))
                .toString();
      } else {
        initialQty = item['quantity_primary']?.toString();
      }
    }
    final qtyCtrl = TextEditingController(text: initialQty ?? '');
    final ppuCtrl = TextEditingController(
      text: isEdit ? (item['price_per_unit']?.toString() ?? '') : '',
    );
    final costCtrl = TextEditingController(
      text: isEdit ? (item['cost']?.toString() ?? '') : '',
    );
    String selectedUnit = (isEdit && item['unit_type'] != null)
        ? item['unit_type'].toString()
        : 'Primary';
    int? selectedEmpId = isEdit
        ? item['handled_by_employee_id']
        : (_employees.isNotEmpty ? _employees.first['id'] : null);
    int? selectedVendorId = isEdit
        ? item['vendor_id']
        : (_vendors.isNotEmpty ? _vendors.first['id'] : null);
    DateTime selectedDateTime = isEdit
        ? (DateTime.tryParse(item['date']?.toString() ?? '') ?? DateTime.now())
        : DateTime.now();

    // Raw material candidates ONLY
    final candidateMaterials = _products.where((p) => _isRawMaterial(p)).toList();
    if (isEdit && selectedProductId != null) {
      final editProd = _products.cast<Map<String, dynamic>?>().firstWhere(
        (p) => p?['id'] == selectedProductId,
        orElse: () => null,
      );
      if (editProd != null && !candidateMaterials.any((p) => p['id'] == editProd['id'])) {
        candidateMaterials.insert(0, editProd);
      }
    }

    if (selectedProductId == null && candidateMaterials.isNotEmpty) {
      selectedProductId = candidateMaterials.first['id'] as int?;
    }

    // Determine initial selected unit
    final initProd = _products.cast<Map<String, dynamic>?>().firstWhere(
      (p) => p?['id'] == selectedProductId,
      orElse: () => null,
    );
    if (!isEdit || selectedUnit == 'Primary') {
      final pu = initProd?['primary_unit']?.toString().trim();
      selectedUnit = (pu != null && pu.isNotEmpty) ? pu : 'Primary';
    }

    void calculateTotal() {
      final double qty = double.tryParse(qtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
      final double ppu = double.tryParse(ppuCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
      if (qty > 0 && ppu > 0) {
        costCtrl.text = (qty * ppu).toStringAsFixed(2);
      }
    }

    void calculatePricePerUnit() {
      final double qty = double.tryParse(qtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
      final double cost = double.tryParse(costCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
      if (qty > 0 && cost > 0) {
        ppuCtrl.text = (cost / qty).toStringAsFixed(2);
      }
    }

    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (innerCtx, setDialogState) {
          // Guard selectedProductId
          if (selectedProductId != null && !candidateMaterials.any((p) => p['id'] == selectedProductId)) {
            selectedProductId = candidateMaterials.isNotEmpty ? candidateMaterials.first['id'] as int? : null;
          }

          // Compute available units for selected product
          final currentProduct = _products.cast<Map<String, dynamic>?>().firstWhere(
            (p) => p?['id'] == selectedProductId,
            orElse: () => null,
          );
          final List<String> availableUnits = [];
          if (currentProduct != null) {
            final pu = currentProduct['primary_unit']?.toString().trim();
            if (pu != null && pu.isNotEmpty) availableUnits.add(pu);
            final su = currentProduct['secondary_unit']?.toString().trim();
            if (su != null && su.isNotEmpty && su.toLowerCase() != 'none' && !availableUnits.contains(su)) {
              availableUnits.add(su);
            }
          }
          if (availableUnits.isEmpty) {
            availableUnits.add('Primary');
          }

          if (!availableUnits.contains(selectedUnit)) {
            selectedUnit = availableUnits.first;
          }

          // Guard selectedVendorId
          if (selectedVendorId != null && !_vendors.any((v) => v['id'] == selectedVendorId)) {
            selectedVendorId = _vendors.isNotEmpty ? _vendors.first['id'] as int? : null;
          }

          // Guard selectedEmpId
          if (selectedEmpId != null && !_employees.any((e) => e['id'] == selectedEmpId)) {
            selectedEmpId = _employees.isNotEmpty ? _employees.first['id'] as int? : null;
          }

          return AlertDialog(
            title: Text(isEdit ? 'Edit Purchase' : 'New Purchase'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedProductId,
                      decoration: const InputDecoration(labelText: 'Material *'),
                      items: candidateMaterials.map(
                        (p) => DropdownMenuItem<int>(
                          value: p['id'] as int,
                          child: Text(p['name']?.toString() ?? 'Product #${p['id']}'),
                        ),
                      ).toList(),
                      onChanged: (v) => setDialogState(() {
                        selectedProductId = v;
                        if (v != null) {
                          final chosen = _products.cast<Map<String, dynamic>?>().firstWhere(
                            (p) => p?['id'] == v,
                            orElse: () => null,
                          );
                          final pu = chosen?['primary_unit']?.toString().trim();
                          selectedUnit = (pu != null && pu.isNotEmpty) ? pu : 'Primary';
                        }
                      }),
                      validator: (v) => v == null ? 'Please select a material' : null,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: qtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Quantity *',
                            ),
                            onChanged: (_) => calculateTotal(),
                            validator: (v) {
                              final val = double.tryParse((v ?? '').replaceAll(',', '').trim()) ?? 0;
                              return val <= 0 ? 'Enter quantity' : null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ContextualLookupDropdown(
                            value: selectedUnit,
                            items: availableUnits,
                            lookupCategory: 'Unit of Measurement',
                            labelText: 'Unit',
                            onChanged: (v) => setDialogState(() {
                              if (v != null) selectedUnit = v;
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: ppuCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Price / Unit (₹)',
                            ),
                            onChanged: (_) => calculateTotal(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Total (₹) *',
                            ),
                            onChanged: (_) => calculatePricePerUnit(),
                            validator: (v) {
                              final val = double.tryParse((v ?? '').replaceAll(',', '').trim()) ?? 0;
                              return val <= 0 ? 'Enter total' : null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: selectedVendorId,
                      decoration: const InputDecoration(labelText: 'Vendor *'),
                      items: _vendors.map(
                        (v) => DropdownMenuItem<int>(
                          value: v['id'] as int,
                          child: Text(v['name']?.toString() ?? 'Vendor #${v['id']}'),
                        ),
                      ).toList(),
                      onChanged: (v) => setDialogState(() => selectedVendorId = v),
                      validator: (v) => v == null ? 'Please select a vendor' : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: selectedEmpId,
                      decoration: const InputDecoration(labelText: 'Handled By *'),
                      items: _employees.map(
                        (e) => DropdownMenuItem<int>(
                          value: e['id'] as int,
                          child: Text(e['name']?.toString() ?? 'Employee #${e['id']}'),
                        ),
                      ).toList(),
                      onChanged: (v) => setDialogState(() => selectedEmpId = v),
                      validator: (v) => v == null ? 'Please select an employee' : null,
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text("Date"),
                      subtitle: Text(
                        "${selectedDateTime.day}/${selectedDateTime.month}/${selectedDateTime.year}",
                      ),
                      trailing: const Icon(Icons.calendar_today),
                      onTap: () async {
                        final d = await showDatePicker(
                          context: context,
                          initialDate: selectedDateTime,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (d != null) setDialogState(() => selectedDateTime = d);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (!formKey.currentState!.validate()) return;
                  setDialogState(() => _isLoading = true);

                  try {
                    final api = Provider.of<ApiService>(context, listen: false);
                    final prodObj = _products.cast<Map<String, dynamic>?>().firstWhere(
                      (p) => p?['id'] == selectedProductId,
                      orElse: () => null,
                    );
                    if (prodObj == null) {
                      throw Exception('Please select a valid material');
                    }

                    final double enteredQty = double.tryParse(qtyCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
                    final double convFactor = (prodObj['conversion_factor'] as num?)?.toDouble() ?? 1.0;
                    final double safeConv = convFactor > 0 ? convFactor : 1.0;
                    final String secUnit = prodObj['secondary_unit']?.toString().trim() ?? '';

                    double primaryQty = enteredQty;
                    double? secondaryQty;
                    if (secUnit.isNotEmpty && selectedUnit == secUnit) {
                      secondaryQty = enteredQty;
                      primaryQty = enteredQty * safeConv;
                    } else {
                      primaryQty = enteredQty;
                      if (secUnit.isNotEmpty) {
                        secondaryQty = enteredQty / safeConv;
                      }
                    }

                    double ppu = double.tryParse(ppuCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
                    double cost = double.tryParse(costCtrl.text.replaceAll(',', '').trim()) ?? 0.0;
                    if (cost <= 0 && ppu > 0 && enteredQty > 0) {
                      cost = enteredQty * ppu;
                    } else if (ppu <= 0 && cost > 0 && enteredQty > 0) {
                      ppu = cost / enteredQty;
                    }

                    final data = <String, dynamic>{
                      'product_id': selectedProductId,
                      'quantity_primary': primaryQty,
                      'quantity_secondary': secondaryQty,
                      'unit_type': selectedUnit,
                      'price_per_unit': ppu,
                      'handled_by_employee_id': selectedEmpId,
                      'vendor_id': selectedVendorId,
                      'cost': cost,
                      'date': selectedDateTime.toIso8601String(),
                    };

                    if (isEdit) {
                      await api.updateRawMaterial(item['id'], data);
                    } else {
                      await api.addRawMaterial(data);
                    }

                    if (context.mounted) Navigator.pop(dialogCtx);
                    _loadData();
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('Error: $e'),
                        backgroundColor: Colors.red,
                        duration: const Duration(seconds: 10),
                      ));
                    }
                  } finally {
                    if (mounted) {
                      setDialogState(() => _isLoading = false);
                    }
                  }
                },
                child: Text(isEdit ? 'Update' : 'Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);

    final filtered = _items.where((item) {
      if (_selectedVendorId != null && item['vendor_id'] != _selectedVendorId)
        return false;
      if (_startDate != null && _endDate != null) {
        final d = DateTime.parse(item['date']).toLocal();
        final dateOnly = DateTime(d.year, d.month, d.day);
        if (dateOnly.isBefore(_startDate!) || dateOnly.isAfter(_endDate!))
          return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        // Filter & Action Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
          child: Row(
            children: [
              ActionChip(
                avatar: Icon(
                  Icons.filter_list,
                  size: 16,
                  color: (_startDate != null || _selectedVendorId != null)
                      ? Colors.blue
                      : null,
                ),
                label: Text(
                  (_startDate != null || _selectedVendorId != null)
                      ? "Filters Active"
                      : "Filters",
                ),
                onPressed: () => _showFilterSheet(),
              ),
              if (_startDate != null || _selectedVendorId != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.red),
                    onPressed: () => setState(() {
                      _startDate = null;
                      _endDate = null;
                      _selectedVendorId = null;
                    }),
                    tooltip: "Clear Filters",
                  ),
                ),
              const Spacer(),
              if (company.isSuperAdmin || company.hasPermission('purchases', 'create'))
                ElevatedButton.icon(
                  onPressed: () => _showAddEditDialog(),
                  icon: const Icon(Icons.add),
                  label: const Text("Add Purchase"),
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
                width: 80,
                child: Text(
                  "Date",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Material",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  "Cost / Paid",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  "Status / Bal",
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
              final item = filtered[index];
              final p = item['product'] ?? {};
              final dt = DateTime.parse(item['date']).toLocal();
              final emp = _employees.firstWhere(
                (e) => e['id'] == item['handled_by_employee_id'],
                orElse: () => <String, dynamic>{'name': 'Unknown'},
              );

              return Card(
                margin: const EdgeInsets.symmetric(
                  horizontal: 4.0,
                  vertical: 2.0,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8.0),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 40,
                        child: PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (value) {
                            if (value == 'edit') _showAddEditDialog(item);
                            if (value == 'details') _showDetails(item);
                            if (value == 'payment') _showPaymentDialog(item);
                            if (value == 'delete') _deleteItem(item['id']);
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                              value: 'details',
                              child: ListTile(
                                leading: Icon(Icons.info),
                                title: Text("Details"),
                              ),
                            ),
                            if (company.isSuperAdmin || company.hasPermission('purchases', 'update'))
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit),
                                  title: Text("Edit"),
                                ),
                              ),
                            if (company.isSuperAdmin || company.hasPermission('purchases', 'update'))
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
                            if (company.isSuperAdmin || company.hasPermission('purchases', 'delete'))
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
                        width: 80,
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p['name'] ?? 'Unknown',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              "By: ${emp['name']}",
                              style: const TextStyle(fontSize: 10),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              "₹${item['cost']}",
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if ((item['paid_amount'] ?? 0) > 0) ...[
                              Text(
                                "Paid: ₹${item['paid_amount']}",
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Colors.blueGrey,
                                ),
                              ),
                              if (item['payment_account'] != null && item['payment_account'].toString().isNotEmpty)
                                Text(
                                  "A/C: ${item['payment_account']}",
                                  style: const TextStyle(
                                    fontSize: 8,
                                    color: Colors.indigo,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              item['payment_status'] ?? 'Unpaid',
                              style: TextStyle(
                                fontSize: 10,
                                color: _getStatusColor(
                                  item['payment_status'] ?? 'Unpaid',
                                ),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if ((item['payment_status'] ?? 'Unpaid') != 'Paid')
                              Text(
                                "Bal: ₹${CalculationService.calculatePendingBalance(totalAmount: (item['cost'] ?? 0).toDouble(), paidAmount: (item['paid_amount'] ?? 0).toDouble(), discount: (item['discount'] ?? 0).toDouble())}",
                                style: const TextStyle(
                                  fontSize: 9,
                                  color: Colors.red,
                                ),
                              ),
                          ],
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
                "Purchases: ${filtered.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                "Total Cost: ₹${filtered.fold<double>(0, (sum, item) => sum + (item['cost'] ?? 0)).toStringAsFixed(2)}",
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.redAccent,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// --- TAB 2: PURCHASE INVOICES (BILL VIEW) ---
class PurchaseInvoicesTab extends StatefulWidget {
  const PurchaseInvoicesTab({super.key});
  @override
  State<PurchaseInvoicesTab> createState() => _PurchaseInvoicesTabState();
}

class _PurchaseInvoicesTabState extends State<PurchaseInvoicesTab> {
  List<dynamic> _items = [];
  List<dynamic> _employees = [];
  List<dynamic> _vendors = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final items = await api.getRawMaterials();
      final emps = await api.getEmployees();
      final vends = await api.getVendors();
      if (mounted) {
        setState(() {
          _items = items;
          _employees = emps;
          _vendors = vends;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showDetails(dynamic item) {
    final dt = DateTime.parse(item['date']).toLocal();
    final emp = _employees.firstWhere(
      (e) => e['id'] == item['handled_by_employee_id'],
      orElse: () => <String, dynamic>{'name': 'Unknown'},
    );
    final vendor = _vendors.firstWhere(
      (v) => v['id'] == item['vendor_id'],
      orElse: () => <String, dynamic>{'name': 'None'},
    );
    final p = item['product'] ?? {};

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Purchase Invoice Details"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow("Material", p['name'] ?? 'Unknown'),
              _detailRow(
                "Quantity",
                "${item['unit_type'] == p['secondary_unit'] ? (item['quantity_secondary'] ?? 0) : item['quantity_primary']} ${item['unit_type'] ?? ''}",
              ),
              if (p['secondary_unit'] != null)
                _detailRow(
                  "Equivalent",
                  "${item['unit_type'] == p['secondary_unit'] ? item['quantity_primary'] : (item['quantity_secondary'] ?? 0)} ${item['unit_type'] == p['secondary_unit'] ? p['primary_unit'] : p['secondary_unit']}",
                ),
              _detailRow("Price per Unit", "₹${item['price_per_unit'] ?? 0}"),
              _detailRow("Date", "${dt.day}/${dt.month}/${dt.year}"),
              _detailRow("Vendor", vendor['name']),
              _detailRow("Handled By", emp['name']),
              const Divider(),
              const Text(
                "Payment Summary",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
              _detailRow("Total Cost", "₹${item['cost']}"),
              _detailRow("Paid Amount", "₹${item['paid_amount'] ?? 0.0}"),
              _detailRow("Discount", "₹${item['discount'] ?? 0.0}"),
              _detailRow(
                "Balance",
                "₹${CalculationService.calculatePendingBalance(totalAmount: (item['cost'] ?? 0).toDouble(), paidAmount: (item['paid_amount'] ?? 0).toDouble(), discount: (item['discount'] ?? 0).toDouble())}",
              ),
              _detailRow("Status", item['payment_status'] ?? 'Unpaid'),
              if (item['payment_account'] != null && item['payment_account'].toString().isNotEmpty)
                _detailRow("Payment Account", item['payment_account'].toString()),
              if (item['payment_date'] != null)
                _detailRow("Payment Date", item['payment_date'].split('T')[0]),
            ],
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

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("$label: ", style: const TextStyle(fontWeight: FontWeight.bold)),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return ListView.builder(
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final item = _items[i];
        return Card(
          margin: const EdgeInsets.all(8),
          child: ListTile(
            leading: const Icon(Icons.receipt_long, color: Colors.blue),
            title: Text(
              "Invoice #${item['id']} - ${item['product']?['name'] ?? ''}",
            ),
            subtitle: Text(item['date'].split('T')[0]),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "₹${item['cost']}",
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.visibility, color: Colors.blue),
                  onPressed: () => _showDetails(item),
                  tooltip: 'View Details',
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// --- TAB 3: VENDORS ---
class VendorsTab extends StatefulWidget {
  const VendorsTab({super.key});
  @override
  State<VendorsTab> createState() => _VendorsTabState();
}

class _VendorsTabState extends State<VendorsTab> {
  List<dynamic> _vendors = [];
  List<String> _vendorGroups = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadVendors();
  }

  Future<void> _loadVendors() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final vendors = await api.getVendors();
    final groupConfigs = await api.getAppConfigurations(category: 'Vendor Group', status: 'Active');
    
    List<String> groups = ['None'];
    for (var g in groupConfigs) {
      if (g['name'] != null && g['name'].toString().isNotEmpty && g['name'] != 'None') {
        groups.add(g['name'].toString());
      }
    }

    if (mounted) {
      setState(() {
        _vendors = vendors;
        _vendorGroups = groups;
        _isLoading = false;
      });
    }
  }

  void _showDetails(dynamic vendor) {
    List<dynamic> banks = [];
    List<dynamic> upis = [];
    try {
      if (vendor['bank_accounts'] != null)
        banks = jsonDecode(vendor['bank_accounts']);
      if (vendor['upi_ids'] != null) upis = jsonDecode(vendor['upi_ids']);
    } catch (_) {}

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(vendor['name']),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoRow("Contact Person", vendor['contact_person'] ?? '-'),
              _infoRow("Phone", vendor['phone'] ?? '-'),
              _infoRow("Address", vendor['address'] ?? '-'),
              _infoRow("GSTIN", vendor['gstin'] ?? '-'),
              _infoRow("State", vendor['state'] ?? '-'),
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

  void _showAddEditDialog([dynamic vendor]) {
    final isEdit = vendor != null;
    final nameCtrl = TextEditingController(text: isEdit ? vendor['name'] : '');
    final contactCtrl = TextEditingController(
      text: isEdit ? vendor['contact_person'] : '',
    );
    final phoneCtrl = TextEditingController(
      text: isEdit ? vendor['phone'] : '',
    );
    final addressCtrl = TextEditingController(
      text: isEdit ? vendor['address'] : '',
    );
    final gstinCtrl = TextEditingController(
      text: isEdit ? vendor['gstin'] : '',
    );
    final stateCtrl = TextEditingController(
      text: isEdit ? vendor['state'] : '',
    );
    String selectedGroup = (isEdit && vendor['vendor_group'] != null && _vendorGroups.contains(vendor['vendor_group']))
        ? vendor['vendor_group']
        : 'None';

    List<Map<String, String>> banks = [];
    List<Map<String, String>> upis = [];

    if (isEdit) {
      try {
        if (vendor['bank_accounts'] != null) {
          banks = List<Map<String, String>>.from(
            jsonDecode(
              vendor['bank_accounts'],
            ).map((x) => Map<String, String>.from(x)),
          );
        }
        if (vendor['upi_ids'] != null) {
          upis = List<Map<String, String>>.from(
            jsonDecode(
              vendor['upi_ids'],
            ).map((x) => Map<String, String>.from(x)),
          );
        }
      } catch (_) {}
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(isEdit ? "Edit Vendor" : "Add Vendor"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: "Vendor Name"),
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
                  labelText: "Vendor Group",
                  items: _vendorGroups,
                  lookupCategory: "Vendor Group",
                  onRefreshRequested: () async {
                    final groupConfigs = await Provider.of<ApiService>(context, listen: false)
                        .getAppConfigurations(category: 'Vendor Group', status: 'Active');
                    final fresh = groupConfigs.map((c) => c['name']?.toString() ?? '').where((n) => n.isNotEmpty).toList();
                    if (fresh.isNotEmpty) {
                      setDialogState(() {
                        _vendorGroups = fresh;
                      });
                    }
                  },
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        if (!_vendorGroups.contains(v)) _vendorGroups.add(v);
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
                            controller: TextEditingController(text: b['ac_no']),
                          ),
                          TextField(
                            onChanged: (v) => b['ifsc'] = v,
                            decoration: const InputDecoration(
                              labelText: "IFSC",
                            ),
                            controller: TextEditingController(text: b['ifsc']),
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
                          decoration: const InputDecoration(labelText: "Label"),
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
                          controller: TextEditingController(text: u['upi_id']),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.remove_circle,
                          color: Colors.red,
                        ),
                        onPressed: () => setDialogState(() => upis.removeAt(i)),
                      ),
                    ],
                  );
                }),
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
                final api = Provider.of<ApiService>(context, listen: false);
                final data = {
                  'name': nameCtrl.text,
                  'contact_person': contactCtrl.text,
                  'phone': phoneCtrl.text,
                  'address': addressCtrl.text,
                  'gstin': gstinCtrl.text,
                  'state': stateCtrl.text,
                  'vendor_group': selectedGroup == 'None' ? null : selectedGroup,
                  'bank_accounts': jsonEncode(banks),
                  'upi_ids': jsonEncode(upis),
                };
                try {
                  if (isEdit) {
                    await api.updateVendor(vendor['id'], data);
                  } else {
                    await api.addVendor(data);
                  }
                  await _loadVendors();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Error saving vendor: Please restart app to apply database update',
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

  Future<void> _deleteVendor(int id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Vendor"),
        content: const Text(
          "Are you sure? This will not remove their purchase history.",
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
      await Provider.of<ApiService>(context, listen: false).deleteVendor(id);
      _loadVendors();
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
                "Total Vendors: ${_vendors.length}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              ElevatedButton.icon(
                onPressed: () => _showAddEditDialog(),
                icon: const Icon(Icons.add),
                label: const Text("Add Vendor"),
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
                  "Vendor Name",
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
            itemCount: _vendors.length,
            itemBuilder: (context, index) {
              final v = _vendors[index];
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
                            if (val == 'details') _showDetails(v);
                            if (val == 'edit') _showAddEditDialog(v);
                            if (val == 'delete') _deleteVendor(v['id']);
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
                          v['name'],
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              v['contact_person'] ?? '-',
                              style: const TextStyle(fontSize: 12),
                            ),
                            Text(
                              v['phone'] ?? '-',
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
                          v['address'] ?? '-',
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
