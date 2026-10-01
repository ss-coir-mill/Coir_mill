import sys, re

path = 'frontend/lib/widgets/asset_dialogs.dart'
with open(path, 'r', encoding='utf-8') as f:
    content = f.read()

submit_replacer = '''    final data = {
      'asset_id': _selectedAssetId,
      'expense_type': _expenseType,
      'expense_date': _expenseDate.toIso8601String(),
      'description': _descCtrl.text.trim(),
      'vendor': _vendorCtrl.text.trim(),
      'bill_number': _billNumCtrl.text.trim(),
      'payment_method': _paymentMethod,
      'notes': _notesCtrl.text.trim(),
      'amount': double.tryParse(_totalCostCtrl.text.trim()),
      'base_cost': double.tryParse(_baseCostCtrl.text.trim()) ?? 0.0,
      'labour_cost': double.tryParse(_labourCostCtrl.text.trim()) ?? 0.0,
      'service_charges': double.tryParse(_serviceChargesCtrl.text.trim()) ?? 0.0,
      'transportation_cost': double.tryParse(_transportationCostCtrl.text.trim()) ?? 0.0,
      'other_charges': double.tryParse(_otherChargesCtrl.text.trim()) ?? 0.0,
      'other_details': _otherDetailsCtrl.text.trim(),
      'discount': double.tryParse(_discountCtrl.text.trim()) ?? 0.0,
      'tax_amount': double.tryParse(_taxCtrl.text.trim()) ?? 0.0,
      'total_amount': double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0,
      'paid_amount': double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0,
      'pending_amount': double.tryParse(_pendingAmountCtrl.text.trim()) ?? 0.0,
      'payment_status': (double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0) >= (double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0) && (double.tryParse(_totalCostCtrl.text.trim()) ?? 0.0) > 0 ? 'Paid' : ((double.tryParse(_paidAmountCtrl.text.trim()) ?? 0.0) > 0 ? 'Partially Paid' : 'Unpaid'),
      'asset_type': isVehicle ? 'VEHICLE' : 'MACHINE',
      'custom_spare_part_name': _customPartCtrl.text.trim(),
      if (_billPhotoPath != null) 'bill_photo_path': _billPhotoPath,
    };'''

# Need to replace the final data = { ... }; block
content = re.sub(r'    final data = \{.*?\n.*?\} \? \'VEHICLE\' : \'MACHINE\',.*?\n    \};', submit_replacer, content, flags=re.DOTALL)

with open(path, 'w', encoding='utf-8') as f:
    f.write(content)
print('Submit logic replaced')
