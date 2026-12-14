import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const CustomScaffold(
      title: 'Inventory Status',
      requiredModule: 'inventory',
      body: StockTab(),
    );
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
  bool _didAutoReconcile = false;
  VoidCallback? _dataChangeListener;

  @override
  void initState() {
    super.initState();
    _loadData();
    _dataChangeListener = () {
      if (mounted) _loadData();
    };
    SyncService.dataChangeNotifier.addListener(_dataChangeListener!);
  }

  @override
  void dispose() {
    if (_dataChangeListener != null) {
      SyncService.dataChangeNotifier.removeListener(_dataChangeListener!);
    }
    super.dispose();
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
        if (!_didAutoReconcile) {
          _didAutoReconcile = true;
          await api.reconcileStock(forceFromBills: false, notify: false);
        }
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
    final primaryUnit = (product['primary_unit'] ?? 'Primary').toString().trim();
    final rawSecUnit = product['secondary_unit']?.toString().trim();
    final hasSecondary = CalculationService.hasSecondaryUnit(rawSecUnit);
    final api = Provider.of<ApiService>(context, listen: false);
    final pid = product['id'] is int
        ? product['id'] as int
        : int.parse(product['id'].toString());

    Map<String, dynamic>? savedResult;
    final submitted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AdjustStockDialog(
        product: product,
        onSave: ({
          required double primaryQty,
          double? secondaryQty,
          required String reason,
          required String lastEditedUnit,
          required String idempotencyKey,
        }) async {
          await api.adjustStock(
            pid,
            primaryQty,
            reason,
            newStockSecondary: secondaryQty,
            lastEditedUnit: lastEditedUnit,
            idempotencyKey: idempotencyKey,
          );
          savedResult = {
            'primary': primaryQty,
            'secondary': secondaryQty,
          };
        },
      ),
    );

    if (submitted == true && savedResult != null && mounted) {
      final pDisplay = CalculationService.formatStockQuantity(savedResult!['primary'] as double);
      final sVal = savedResult!['secondary'] as double?;
      final summary = (hasSecondary && sVal != null)
          ? '$pDisplay $primaryUnit (${CalculationService.formatStockQuantity(sVal)} ${rawSecUnit!})'
          : '$pDisplay $primaryUnit';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Stock updated for ${CalculationService.formatProductDisplayName(product['name'], product: product)} to $summary'),
          backgroundColor: Colors.green,
        ),
      );
      _loadData();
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
          final double pStock = (p['stock_primary'] as num? ?? 0.0).toDouble();
          final double convFactor = (p['conversion_factor'] as num? ?? 1.0).toDouble();
          final double sStock = convFactor > 0 ? (pStock / convFactor) : pStock;
          final String sUnit = p['secondary_unit']?.toString() ?? '';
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
                CalculationService.formatProductDisplayName(p['name'], product: p),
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
                          "${CalculationService.formatStockQuantity(sStock)} $sUnit",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        Text(
                          "${CalculationService.formatStockQuantity(pStock)} ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 11,
                            color: isNegative ? Colors.red.shade600 : Colors.grey,
                          ),
                        ),
                      ] else ...[
                        Text(
                          "${CalculationService.formatStockQuantity(pStock)} ${p['primary_unit']}",
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isNegative ? Colors.red.shade800 : null,
                          ),
                        ),
                        if (sUnit.isNotEmpty)
                          Text(
                            "${CalculationService.formatStockQuantity(sStock)} $sUnit",
                            style: TextStyle(
                              fontSize: 11,
                              color: isNegative ? Colors.red.shade600 : Colors.grey,
                            ),
                          ),
                      ],
                    ],
                  ),
                  if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'create') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'manage') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'update') ||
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
                    : "Stock As Of: ${FormatService.formatDate(_selectedDate)}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Row(
                children: [
                  if (_selectedDate == null &&
                      (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'create') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory.adjustments', 'manage') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'update') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('inventory', 'manage')))
                    Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.sync, size: 18),
                        label: const Text("Sync Stock"),
                        onPressed: () async {
                          final api = Provider.of<ApiService>(context, listen: false);
                          final messenger = ScaffoldMessenger.of(context);
                          final ok = await api.reconcileStock(forceFromBills: true, notify: false);
                          if (!mounted) return;
                          await _loadData();
                          if (!mounted) return;
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? 'Stock recalculated from Purchases, Production & Sales'
                                    : 'Unable to recalculate stock from server',
                              ),
                              backgroundColor: ok ? Colors.green : Colors.orange,
                            ),
                          );
                        },
                      ),
                    ),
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

typedef AdjustStockSaveCallback = Future<void> Function({
  required double primaryQty,
  double? secondaryQty,
  required String reason,
  required String lastEditedUnit,
  required String idempotencyKey,
});

/// Dialog allowing physical stock reconciliation via either Primary or Secondary unit.
class AdjustStockDialog extends StatefulWidget {
  final Map<String, dynamic> product;
  final AdjustStockSaveCallback onSave;

  const AdjustStockDialog({
    super.key,
    required this.product,
    required this.onSave,
  });

  @override
  State<AdjustStockDialog> createState() => _AdjustStockDialogState();
}

class _AdjustStockDialogState extends State<AdjustStockDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _primaryCtrl;
  late final TextEditingController _secondaryCtrl;
  late final TextEditingController _reasonCtrl;

  late final String _primaryUnit;
  late final String _secondaryUnit;
  late final bool _hasSecondary;
  late final double _convFactor;
  late final bool _hasValidConv;
  late final double _currentPrimary;
  late final double? _currentSecondary;
  late final String _idempotencyKey;

  bool _isUpdating = false;
  bool _isSubmitting = false;
  String _lastEditedUnit = 'primary';
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _primaryUnit = (widget.product['primary_unit'] ?? 'Primary').toString().trim();
    final rawSec = widget.product['secondary_unit']?.toString().trim();
    _hasSecondary = CalculationService.hasSecondaryUnit(rawSec);
    _secondaryUnit = _hasSecondary ? rawSec! : '';
    _convFactor = (widget.product['conversion_factor'] as num?)?.toDouble() ?? 1.0;
    _hasValidConv = CalculationService.isValidConversionFactor(_convFactor);
    _currentPrimary = (widget.product['stock_primary'] as num? ?? 0.0).toDouble();
    final curSec = (_hasSecondary && _hasValidConv)
        ? CalculationService.convertPrimaryToSecondary(_currentPrimary, _convFactor)
        : null;
    _currentSecondary = curSec;

    _primaryCtrl = TextEditingController(
      text: CalculationService.formatStockQuantity(_currentPrimary),
    );
    _secondaryCtrl = TextEditingController(
      text: curSec != null ? CalculationService.formatStockQuantity(curSec) : '',
    );
    _reasonCtrl = TextEditingController(text: 'Physical Stock Reconciliation');
    _idempotencyKey =
        'adj_${widget.product['id']}_${DateTime.now().microsecondsSinceEpoch}';
  }

  @override
  void dispose() {
    _primaryCtrl.dispose();
    _secondaryCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  void _onQuantityChanged(String rawValue, {required bool fromPrimary}) {
    if (_isUpdating) return;
    _lastEditedUnit = fromPrimary ? 'primary' : 'secondary';
    if (_submitError != null) {
      setState(() => _submitError = null);
    }
    if (!_hasSecondary || !_hasValidConv) return;

    final targetCtrl = fromPrimary ? _secondaryCtrl : _primaryCtrl;
    _isUpdating = true;
    try {
      final trimmed = rawValue.trim();
      if (trimmed.isEmpty) {
        targetCtrl.clear();
        return;
      }
      final parsed = double.tryParse(trimmed);
      if (parsed == null || !parsed.isFinite || parsed < 0) return;
      final converted = fromPrimary
          ? CalculationService.convertPrimaryToSecondary(parsed, _convFactor)
          : CalculationService.convertSecondaryToPrimary(parsed, _convFactor);
      final formatted = CalculationService.formatStockQuantity(converted);
      targetCtrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    } finally {
      _isUpdating = false;
    }
  }

  String? _validateQuantity(String? value, String unitLabel) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return 'Enter $unitLabel quantity';
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) return 'Enter a valid number';
    if (parsed < 0) return 'Quantity cannot be negative';
    return null;
  }

  Future<void> _handleSave() async {
    if (_isSubmitting) return;
    if (_hasSecondary && !_hasValidConv) {
      setState(() {
        _submitError =
            'Invalid product conversion ratio ($_convFactor). Configure a valid conversion factor before adjusting stock.';
      });
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final rawPri = double.parse(_primaryCtrl.text.trim());
    double finalPrimary;
    double? finalSecondary;

    if (_hasSecondary) {
      final rawSec = double.parse(_secondaryCtrl.text.trim());
      if (!CalculationService.areStockQuantitiesConsistent(
        primaryQty: rawPri,
        secondaryQty: rawSec,
        conversionFactor: _convFactor,
      )) {
        setState(() {
          _submitError =
              'Primary and Secondary quantities do not match the configured conversion ratio.';
        });
        return;
      }
      if (_lastEditedUnit == 'secondary') {
        finalSecondary = CalculationService.roundStockQuantity(rawSec);
        finalPrimary = CalculationService.convertSecondaryToPrimary(rawSec, _convFactor);
      } else {
        finalPrimary = CalculationService.roundStockQuantity(rawPri);
        finalSecondary = CalculationService.convertPrimaryToSecondary(rawPri, _convFactor);
      }
    } else {
      finalPrimary = CalculationService.roundStockQuantity(rawPri);
      finalSecondary = null;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    try {
      await widget.onSave(
        primaryQty: finalPrimary,
        secondaryQty: finalSecondary,
        reason: _reasonCtrl.text.trim().isEmpty
            ? 'Physical Stock Reconciliation'
            : _reasonCtrl.text.trim(),
        lastEditedUnit: _lastEditedUnit,
        idempotencyKey: _idempotencyKey,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = e.toString().replaceAll('Exception:', '').trim();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNegativeCurrent = _currentPrimary < 0;
    final currentPriStr = CalculationService.formatStockQuantity(_currentPrimary);
    final curSec = _currentSecondary;
    final currentText = curSec != null
        ? '$currentPriStr $_primaryUnit (${CalculationService.formatStockQuantity(curSec)} $_secondaryUnit)'
        : '$currentPriStr $_primaryUnit';

    return AlertDialog(
      title: Text('Adjust Stock: ${CalculationService.formatProductDisplayName(widget.product['name'], product: widget.product)}'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isNegativeCurrent ? Colors.red.shade50 : Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(
                      isNegativeCurrent ? Icons.warning_amber : Icons.info_outline,
                      color: isNegativeCurrent ? Colors.red.shade800 : Colors.blue.shade800,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Current Stock: $currentText',
                            style: TextStyle(
                              color: isNegativeCurrent ? Colors.red.shade900 : Colors.blue.shade900,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _hasSecondary
                                ? 'Conversion: 1 $_secondaryUnit = ${CalculationService.formatStockQuantity(_convFactor)} $_primaryUnit'
                                : 'No secondary unit configured',
                            style: TextStyle(
                              color: isNegativeCurrent ? Colors.red.shade700 : Colors.blue.shade700,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_hasSecondary && !_hasValidConv) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.orange.shade300),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, color: Colors.orange.shade900, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Invalid conversion ratio ($_convFactor). Update product configuration first.',
                          style: TextStyle(color: Colors.orange.shade900, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('adjust_primary_field'),
                controller: _primaryCtrl,
                enabled: !_isSubmitting,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Primary Quantity ($_primaryUnit)',
                  border: const OutlineInputBorder(),
                  helperText: _hasSecondary
                      ? 'Enter $_primaryUnit count to auto-calculate $_secondaryUnit'
                      : 'Enter physical warehouse stock count',
                ),
                onChanged: (val) => _onQuantityChanged(val, fromPrimary: true),
                validator: (val) => _validateQuantity(val, _primaryUnit),
              ),
              if (_hasSecondary) ...[
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('adjust_secondary_field'),
                  controller: _secondaryCtrl,
                  enabled: !_isSubmitting && _hasValidConv,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Secondary Quantity ($_secondaryUnit)',
                    border: const OutlineInputBorder(),
                    helperText: 'Enter $_secondaryUnit count to auto-calculate $_primaryUnit',
                  ),
                  onChanged: (val) => _onQuantityChanged(val, fromPrimary: false),
                  validator: (val) => _validateQuantity(val, _secondaryUnit),
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('adjust_reason_field'),
                controller: _reasonCtrl,
                enabled: !_isSubmitting,
                decoration: const InputDecoration(
                  labelText: 'Reason for Adjustment',
                  border: OutlineInputBorder(),
                  helperText: 'e.g. Opening Balance, Physical Count Reconciliation',
                ),
              ),
              if (_submitError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _submitError!,
                  style: TextStyle(
                    color: Colors.red.shade700,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('adjust_cancel_button'),
          onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          key: const Key('adjust_save_button'),
          onPressed: _isSubmitting ? null : _handleSave,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.blue,
            foregroundColor: Colors.white,
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : const Text('Save Stock'),
        ),
      ],
    );
  }
}
