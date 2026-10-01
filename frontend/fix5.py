import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Add _partsRows to AddEditAssetExpenseDialogState
text = text.replace(
'''  String? _selectedCategory;
  String? _selectedSparePart;''',
'''  final List<_MaintenanceSparePartRow> _partsRows = [];'''
)

# 2. Modify _save in Expense
# Replace validation
text = text.replace(
'''    if (_expenseType == 'Spare Parts') {
      if (_selectedCategory == null || _selectedCategory!.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Spare Part Category is required!')));
        return;
      }
      if (_selectedSparePart == null || _selectedSparePart!.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Spare Part is required!')));
        return;
      }
      if (_selectedSparePart == 'Others' && _customPartCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Custom Spare Part Name is required when Spare Part is "Others"!')));
        return;
      }
      final q = double.tryParse(_quantityCtrl.text.trim()) ?? 0.0;
      if (q <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Quantity must be greater than 0!')));
        return;
      }
    }''',
'''    if (_expenseType == 'Spare Parts') {
      if (_partsRows.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please add at least one spare part!')));
        return;
      }
      for (int i = 0; i < _partsRows.length; i++) {
        final r = _partsRows[i];
        if (r.category.isEmpty || r.sparePart.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Select Category and Part for Row #${i + 1}!')));
          return;
        }
        if (r.sparePart == 'Others' && r.customNameCtrl.text.trim().isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Custom Name required for Row #${i + 1}!')));
          return;
        }
        if (r.quantity <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Quantity must be > 0 for Row #${i + 1}!')));
          return;
        }
        if (r.unitPrice < 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Unit Price cannot be negative for Row #${i + 1}!')));
          return;
        }
      }
    }'''
)

# 3. Update description logic in _save
text = text.replace(
'''      String description = _descCtrl.text.trim();
      if (_expenseType == 'Spare Parts' && description.isEmpty) {
        final partName = _selectedSparePart == 'Others' ? _customPartCtrl.text.trim() : (_selectedSparePart ?? '');
        description = 'Spare Part: $partName (${_selectedCategory ?? ''})';
      }''',
'''      String description = _descCtrl.text.trim();
      if (_expenseType == 'Spare Parts' && description.isEmpty && _partsRows.isNotEmpty) {
        final firstPart = _partsRows.first;
        final partName = firstPart.sparePart == 'Others' ? firstPart.customNameCtrl.text.trim() : firstPart.sparePart;
        description = 'Spare Parts: $partName' + (_partsRows.length > 1 ? ' + ${_partsRows.length - 1} more' : '');
      }'''
)

# 4. Add partsPayload
text = text.replace(
'''      final payload = {
        'asset_id': _selectedAssetId,''',
'''      final partsPayload = _partsRows.map((r) => {
        'category': r.category,
        'spare_part': r.sparePart,
        'custom_part_name': r.sparePart == 'Others' ? r.customNameCtrl.text.trim() : null,
        'unit': r.unit,
        'quantity': r.quantity,
        'unit_price': r.unitPrice,
        'total_cost': r.total,
      }).toList();

      final payload = {
        'asset_id': _selectedAssetId,
        'parts': _expenseType == 'Spare Parts' ? partsPayload : [],'''
)

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print('Done parts injection')
