import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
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

          return Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.category, color: Colors.blue),
              title: Text(
                p['name'],
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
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
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          "$pStock ${p['primary_unit']}",
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                          ),
                        ),
                      ] else ...[
                        Text(
                          "$pStock ${p['primary_unit']}",
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (sUnit.isNotEmpty)
                          Text(
                            "${sStock.toStringAsFixed(2)} $sUnit",
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.grey,
                            ),
                          ),
                      ],
                    ],
                  ),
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
