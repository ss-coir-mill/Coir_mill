import re

with open('lib/services/api_service.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Replace addAssetExpense
add_expense_pattern = re.search(r'(  Future<bool> addAssetExpense\(Map<String, dynamic> data\) async \{.*?)(?=  Future<bool> updateAssetExpense)', text, re.DOTALL)

if add_expense_pattern:
    new_add = '''  Future<bool> addAssetExpense(Map<String, dynamic> data) async {
    final db = await _db.database;
    final now = DateTime.now().toIso8601String();
    
    List<Map<String, dynamic>> partsList = [];
    if (data['parts'] is List) {
      for (var p in data['parts']) {
        if (p is Map) partsList.add(Map<String, dynamic>.from(p));
      }
    }
    
    double parts = double.tryParse(data['parts_cost']?.toString() ?? '') ?? 0.0;
    if (partsList.isNotEmpty) {
      double sumParts = 0.0;
      for (var p in partsList) {
        final q = double.tryParse(p['quantity']?.toString() ?? '') ?? 1.0;
        final u = double.tryParse(p['unit_price']?.toString() ?? '') ?? 0.0;
        final t = double.tryParse(p['total_cost']?.toString() ?? '') ?? (q * u);
        p['total_cost'] = t;
        sumParts += t;
      }
      parts = sumParts;
    }

    final labour = double.tryParse(data['labour_cost']?.toString() ?? '') ?? 0.0;
    final other = double.tryParse(data['other_cost']?.toString() ?? '') ?? 0.0;
    double amount = double.tryParse(data['amount']?.toString() ?? '') ?? 0.0;
    
    if (parts > 0 || labour > 0 || other > 0) {
      amount = parts + labour + other;
    }
    if (amount <= 0) throw Exception('Expense amount must be greater than zero!');

    final singleCategory = partsList.isNotEmpty ? partsList.first['category'] : data['spare_part_category'];
    final singlePart = partsList.isNotEmpty ? partsList.first['spare_part'] : data['spare_part_name'];
    final singleCustom = partsList.isNotEmpty ? partsList.first['custom_part_name'] : data['custom_spare_part_name'];
    final singleQty = partsList.isNotEmpty ? partsList.first['quantity'] : (double.tryParse(data['quantity']?.toString() ?? '') ?? 1.0);
    final singlePrice = partsList.isNotEmpty ? partsList.first['unit_price'] : (double.tryParse(data['unit_price']?.toString() ?? '') ?? 0.0);

    return await db.transaction((txn) async {
      final expenseId = await txn.insert('asset_expenses', {
        'asset_id': data['asset_id'],
        'expense_date': data['expense_date'] ?? DateTime.now().toString().split(' ')[0],
        'expense_type': data['expense_type'] ?? 'Other',
        'description': data['description'] ?? '',
        'parts_cost': parts,
        'labour_cost': labour,
        'other_cost': other,
        'other_cost_desc': data['other_cost_desc'] ?? '',
        'amount': amount,
        'vendor': data['vendor'] ?? '',
        'bill_number': data['bill_number'] ?? '',
        'payment_method': data['payment_method'] ?? 'Cash',
        'bill_photo_path': data['bill_photo_path'],
        'spare_part_category': singleCategory,
        'spare_part_name': singlePart,
        'custom_spare_part_name': singleCustom,
        'quantity': singleQty,
        'unit_price': singlePrice,
        'notes': data['notes'] ?? '',
        'created_at': now,
        'updated_at': now,
      });

      if (partsList.isNotEmpty) {
        for (var p in partsList) {
          final q = double.tryParse(p['quantity']?.toString() ?? '') ?? 1.0;
          final u = double.tryParse(p['unit_price']?.toString() ?? '') ?? 0.0;
          final t = double.tryParse(p['total_cost']?.toString() ?? '') ?? (q * u);
          await txn.insert('asset_expense_parts', {
            'expense_id': expenseId,
            'category': p['category'] ?? '',
            'spare_part': p['spare_part'] ?? '',
            'custom_part_name': p['custom_part_name'] ?? '',
            'unit': p['unit'] ?? '',
            'quantity': q,
            'unit_price': u,
            'total_cost': t,
            'created_at': now,
          });
        }
      }
      return true;
    });
  }
'''
    text = text.replace(add_expense_pattern.group(1), new_add)


update_expense_pattern = re.search(r'(  Future<bool> updateAssetExpense\(int id, Map<String, dynamic> data\) async \{.*?)(?=  Future<bool> deleteAssetExpense)', text, re.DOTALL)
if update_expense_pattern:
    new_update = '''  Future<bool> updateAssetExpense(int id, Map<String, dynamic> data) async {
    final db = await _db.database;
    final now = DateTime.now().toIso8601String();
    
    List<Map<String, dynamic>> partsList = [];
    if (data['parts'] is List) {
      for (var p in data['parts']) {
        if (p is Map) partsList.add(Map<String, dynamic>.from(p));
      }
    }
    
    double parts = double.tryParse(data['parts_cost']?.toString() ?? '') ?? 0.0;
    if (partsList.isNotEmpty) {
      double sumParts = 0.0;
      for (var p in partsList) {
        final q = double.tryParse(p['quantity']?.toString() ?? '') ?? 1.0;
        final u = double.tryParse(p['unit_price']?.toString() ?? '') ?? 0.0;
        final t = double.tryParse(p['total_cost']?.toString() ?? '') ?? (q * u);
        p['total_cost'] = t;
        sumParts += t;
      }
      parts = sumParts;
    }

    final labour = double.tryParse(data['labour_cost']?.toString() ?? '') ?? 0.0;
    final other = double.tryParse(data['other_cost']?.toString() ?? '') ?? 0.0;
    double amount = double.tryParse(data['amount']?.toString() ?? '') ?? 0.0;
    
    if (parts > 0 || labour > 0 || other > 0) {
      amount = parts + labour + other;
    }
    if (amount <= 0) throw Exception('Expense amount must be greater than zero!');

    final singleCategory = partsList.isNotEmpty ? partsList.first['category'] : data['spare_part_category'];
    final singlePart = partsList.isNotEmpty ? partsList.first['spare_part'] : data['spare_part_name'];
    final singleCustom = partsList.isNotEmpty ? partsList.first['custom_part_name'] : data['custom_spare_part_name'];
    final singleQty = partsList.isNotEmpty ? partsList.first['quantity'] : (double.tryParse(data['quantity']?.toString() ?? '') ?? 1.0);
    final singlePrice = partsList.isNotEmpty ? partsList.first['unit_price'] : (double.tryParse(data['unit_price']?.toString() ?? '') ?? 0.0);

    return await db.transaction((txn) async {
      await txn.update('asset_expenses', {
        'expense_date': data['expense_date'] ?? DateTime.now().toString().split(' ')[0],
        'expense_type': data['expense_type'] ?? 'Other',
        'description': data['description'] ?? '',
        'parts_cost': parts,
        'labour_cost': labour,
        'other_cost': other,
        'other_cost_desc': data['other_cost_desc'] ?? '',
        'amount': amount,
        'vendor': data['vendor'] ?? '',
        'bill_number': data['bill_number'] ?? '',
        'payment_method': data['payment_method'] ?? 'Cash',
        'bill_photo_path': data['bill_photo_path'],
        'spare_part_category': singleCategory,
        'spare_part_name': singlePart,
        'custom_spare_part_name': singleCustom,
        'quantity': singleQty,
        'unit_price': singlePrice,
        'notes': data['notes'] ?? '',
        'updated_at': now,
      }, where: 'id = ?', whereArgs: [id]);

      await txn.delete('asset_expense_parts', where: 'expense_id = ?', whereArgs: [id]);
      if (partsList.isNotEmpty) {
        for (var p in partsList) {
          final q = double.tryParse(p['quantity']?.toString() ?? '') ?? 1.0;
          final u = double.tryParse(p['unit_price']?.toString() ?? '') ?? 0.0;
          final t = double.tryParse(p['total_cost']?.toString() ?? '') ?? (q * u);
          await txn.insert('asset_expense_parts', {
            'expense_id': id,
            'category': p['category'] ?? '',
            'spare_part': p['spare_part'] ?? '',
            'custom_part_name': p['custom_part_name'] ?? '',
            'unit': p['unit'] ?? '',
            'quantity': q,
            'unit_price': u,
            'total_cost': t,
            'created_at': now,
          });
        }
      }
      return true;
    });
  }
'''
    text = text.replace(update_expense_pattern.group(1), new_update)

with open('lib/services/api_service.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print('Updated api_service.dart')
