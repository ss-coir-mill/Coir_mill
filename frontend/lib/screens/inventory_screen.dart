import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(title: 'Inventory Status', body: const StockTab());
  }
}

// --- Stock Status Tab ---
class StockTab extends StatefulWidget {
  const StockTab({super.key});

  @override
  State<StockTab> createState() => _StockTabState();
}

class _StockTabState extends State<StockTab> {
  List<dynamic> _products = [];
  bool _isLoading = true;
  DateTime? _selectedDate;
  String _defaultUnit = 'Primary';

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() => _isLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final unitPref = prefs.getString('default_inventory_unit') ?? 'Primary';

      List<dynamic> products;
      if (_selectedDate != null) {
        final endOfDay = DateTime(
          _selectedDate!.year,
          _selectedDate!.month,
          _selectedDate!.day,
          23,
          59,
          59,
        );
        products = await api.getStockAtDate(endOfDay.toIso8601String());
      } else {
        products = await api.getProducts();
      }

      setState(() {
        _products = products;
        _defaultUnit = unitPref;
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _showAdjustStockDialog(Map<String, dynamic> product) async {
    final primaryUnit = product['primary_unit'] ?? 'Primary';
    final currentStock = (product['stock_primary'] as num? ?? 0.0).toDouble();
    final stockCtrl = TextEditingController(text: currentStock.toStringAsFixed(2));
    final reasonCtrl = TextEditingController(text: 'Physical Stock Reconciliation');

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Adjust Stock: ${product['name']}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: currentStock < 0 ? Colors.red.shade50 : Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(currentStock < 0 ? Icons.warning_amber : Icons.info_outline,
                        color: currentStock < 0 ? Colors.red.shade800 : Colors.blue.shade800, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Current Stock: ${currentStock.toStringAsFixed(2)} $primaryUnit',
                        style: TextStyle(
                          color: currentStock < 0 ? Colors.red.shade900 : Colors.blue.shade900,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: stockCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'New Stock ($primaryUnit)',
                  border: const OutlineInputBorder(),
                  helperText: 'Enter physical warehouse stock count',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason for Adjustment',
                  border: OutlineInputBorder(),
                  helperText: 'e.g. Opening Balance, Physical Count Reconciliation',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blue,
              foregroundColor: Colors.white,
            ),
            child: const Text('Save Stock'),
          ),
        ],
      ),
    );

    if (result == true && mounted) {
      final newStock = double.tryParse(stockCtrl.text.trim());
      if (newStock != null) {
        final api = Provider.of<ApiService>(context, listen: false);
        await api.adjustStock(product['id'], newStock, reasonCtrl.text.trim());
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Stock updated for ${product['name']} to $newStock $primaryUnit'),
            backgroundColor: Colors.green,
          ),
        );
        _loadData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    // Group products by category
    Map<String, List<dynamic>> groupedProducts = {};
    for (var p in _products) {
      String category = 'Uncategorized';
      if (p['product_type'] != null && p['product_type']['name'] != null) {
        category = p['product_type']['name'];
      }
      groupedProducts.putIfAbsent(category, () => []).add(p);
    }

    final categories = groupedProducts.keys.toList()..sort();

    List<Widget> productWidgets = [];
    for (var category in categories) {
      productWidgets.add(
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text(
            "$category Stock",
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 18,
              color: Colors.blue,
            ),
          ),
        ),
      );

      productWidgets.addAll(
        groupedProducts[category]!.map((p) {
          final double pStock = (p['stock_primary'] ?? 0.0).toDouble();
          final double sStock = pStock / (p['conversion_factor'] ?? 1.0);
          final String sUnit = p['secondary_unit'] ?? '';
          final bool isNegative = pStock < 0;

          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            elevation: isNegative ? 2 : 1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: isNegative ? BorderSide(color: Colors.red.shade300, width: 1.2) : BorderSide.none,
            ),
            child: ListTile(
              leading: Icon(
                isNegative ? Icons.warning : Icons.category,
                color: isNegative ? Colors.red : Colors.blue,
              ),
              title: Text(
                p['name'],
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: isNegative
                  ? Text(
                      'Negative stock: requires purchase or stock adjustment',
                      style: TextStyle(color: Colors.red.shade700, fontSize: 11),
                    )
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Stock values
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (_defaultUnit == 'Secondary' && sUnit.isNotEmpty) ...[
                        Text(
                          "${sStock.toStringAsFixed(2)} $sUnit",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        Text(
                          "$pStock ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 11,
                            color: isNegative ? Colors.red.shade600 : Colors.grey,
                          ),
                        ),
                      ] else ...[
                        Text(
                          "$pStock ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        if (sUnit.isNotEmpty)
                          Text(
                            "${sStock.toStringAsFixed(2)} $sUnit",
                            style: TextStyle(
                              fontSize: 11,
                              color: isNegative ? Colors.red.shade600 : Colors.grey,
                            ),
                          ),
                      ],
                    ],
                  ),
                  if (Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'update') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'manage') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'create')) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.tune, color: Colors.blueGrey),
                      tooltip: 'Adjust Stock / Reconcile',
                      onPressed: () => _showAdjustStockDialog(p),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _selectedDate == null
                    ? "Current Stock"
                    : "Stock As Of: ${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  if (_selectedDate != null)
                    IconButton(
                      icon: const Icon(Icons.clear, color: Colors.red),
                      onPressed: () {
                        setState(() => _selectedDate = null);
                        _loadData();
                      },
                    ),
                  ElevatedButton.icon(
                    icon: const Icon(Icons.calendar_month),
                    label: const Text("Select Date"),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _selectedDate ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (d != null) {
                        setState(() => _selectedDate = d);
                        _loadData();
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(child: ListView(children: [...productWidgets])),
      ],
    );
  }
}
