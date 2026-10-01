import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

expense_state_match = re.search(r'(class _AddEditAssetExpenseDialogState extends State<AddEditAssetExpenseDialog> \{.*?)(class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog>)', text, re.DOTALL)
if expense_state_match:
    expense_state = expense_state_match.group(1)
    
    # 1. Clean up _save()
    # We will remove EVERYTHING from the FIRST `  Future<void> _save() async {` to `  @override\n  Widget build(BuildContext context)`
    # And replace it with a single, clean `_save()`.
    
    clean_save = '''  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedAssetId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select an asset!')));
      return;
    }

    if (_expenseType == 'Spare Parts') {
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
    }

    final double amount = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Amount must be greater than 0!')));
      return;
    }

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);

      String description = _descCtrl.text.trim();
      if (_expenseType == 'Spare Parts' && description.isEmpty && _partsRows.isNotEmpty) {
        final firstPart = _partsRows.first;
        final partName = firstPart.sparePart == 'Others' ? firstPart.customNameCtrl.text.trim() : firstPart.sparePart;
        description = 'Spare Parts: $partName' + (_partsRows.length > 1 ? ' + ${_partsRows.length - 1} more' : '');
      }

      final partsPayload = _partsRows.map((r) => {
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
        'parts': _expenseType == 'Spare Parts' ? partsPayload : [],
        'expense_date': _expenseDate.toIso8601String().split('T')[0],
        'expense_type': _expenseType,
        'description': description,
        'parts_cost': double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0,
        'labour_cost': double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0,
        'other_cost': double.tryParse(_otherCostCtrl.text.trim()) ?? 0.0,
        'other_cost_desc': _otherCostDescCtrl.text.trim(),
        'amount': amount,
        'vendor': _vendorCtrl.text.trim(),
        'bill_number': _billNumCtrl.text.trim(),
        'payment_method': _paymentMethod,
        'bill_photo_path': _billPhotoPath,
        'notes': _notesCtrl.text.trim(),
      };

      if (widget.initialData == null) {
        await api.addAssetExpense(payload);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense added successfully')));
      } else {
        await api.updateAssetExpense(widget.initialData!['id'], payload);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense updated successfully')));
      }
      Navigator.pop(context, true);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }
'''
    
    # We remove all text from the FIRST `  Future<void> _save() async {` up to `  @override\n  Widget build(BuildContext context)`
    expense_state = re.sub(r'  Future<void> _save\(\) async \{.*?(?=  @override\n  Widget build\(BuildContext context\))', clean_save + '\n', expense_state, flags=re.DOTALL)
    
    # 2. Add `_recalcPartsTotal` if missing
    recalc_code = '''
  void _recalcPartsTotal() {
    if (_partsRows.isNotEmpty) {
      double totalParts = 0.0;
      for (var r in _partsRows) {
        totalParts += r.total;
      }
      setState(() {
        _partsCostCtrl.text = totalParts.toStringAsFixed(2);
      });
      _updateTotalCost();
    }
  }
'''
    if '_recalcPartsTotal' not in expense_state:
        # inject it before _save
        expense_state = expense_state.replace('  Future<void> _save()', recalc_code + '\n  Future<void> _save()')
        
    # 3. Add `_updateTotalCost` if missing, actually it should be `_onQtyOrPriceChanged` or something?
    # Wait, in the Expense dialog, is there `_updateTotalCost`?
    # No! Expense uses `_onQtyOrPriceChanged` ? Wait, in Expense `build`, `_partsCostCtrl` is read-only.
    # Let's see what `_updateTotalCost` was called in Expense:
    # `void _updateTotalCost() { ... }` or maybe not.
    # Let's replace `_updateTotalCost()` with the actual logic to calculate amount in Expense
    # In Expense, amount = parts_cost + labour_cost + other_cost.
    recalc_code = recalc_code.replace('_updateTotalCost();', '''
      final p = double.tryParse(_partsCostCtrl.text.trim()) ?? 0.0;
      final l = double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0;
      final o = double.tryParse(_otherCostCtrl.text.trim()) ?? 0.0;
      _amountCtrl.text = (p + l + o).toStringAsFixed(2);
''')
    expense_state = re.sub(r'  void _recalcPartsTotal\(\) \{.*?\}', recalc_code, expense_state, flags=re.DOTALL)
    
    text = text.replace(expense_state_match.group(1), expense_state)
    
    # Check Maintenance Dialog State for duplicate `partsPayload`
    maint_state_match = re.search(r'class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog> \{.*', text, re.DOTALL)
    if maint_state_match:
        maint_state = maint_state_match.group(0)
        
        # Remove duplicate `final partsPayload` in Maintenance _save()
        if maint_state.count('final partsPayload = _partsRows.map((r) => {') > 1:
            dup_payload_match = re.search(r'      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n\s*\}\)\.toList\(\);\n\n      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n\s*\}\)\.toList\(\);', maint_state, re.DOTALL)
            if dup_payload_match:
                single_payload = re.sub(r'      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n\s*\}\)\.toList\(\);\n\n      final partsPayload', '      final partsPayload', dup_payload_match.group(0), count=1, flags=re.DOTALL)
                maint_state = maint_state.replace(dup_payload_match.group(0), single_payload)
            
        text = text.replace(maint_state_match.group(0), maint_state)

    with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
        f.write(text)
    print('Applied fixes via fix12.py')
else:
    print('Error finding expense_state')
