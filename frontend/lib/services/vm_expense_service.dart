import \'database_helper.dart\';

class VMExpenseService {
  final DatabaseHelper _db = DatabaseHelper();

  // Expenses
  Future<List<Map<String, dynamic>>> getExpenses() async {
    final db = await _db.database;
    return await db.query('expenses', orderBy: 'expense_date DESC');
  }

  Future<int> addExpense(Map<String, dynamic> data) async {
    final db = await _db.database;
    return await db.insert('expenses', data);
  }

  Future<int> updateExpense(int id, Map<String, dynamic> data) async {
    final db = await _db.database;
    return await db.update('expenses', data, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteExpense(int id) async {
    final db = await _db.database;
    return await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
  }

  // Expense Types
  Future<List<Map<String, dynamic>>> getExpenseTypes() async {
    final db = await _db.database;
    return await db.query('expense_types', orderBy: 'display_order ASC');
  }

  // Initial seed data
  Future<void> seedExpenseTypes() async {
    final db = await _db.database;
    final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM expense_types')) ?? 0;
    if (count == 0) {
      final defaultTypes = ['Spare Part', 'Service', 'Repair', 'Preventive Maintenance', 'Breakdown Maintenance', 'Fuel', 'Lubricant', 'Tyre', 'Battery', 'Inspection', 'Washing / Cleaning', 'Transportation', 'Driver Expense', 'Other'];
      for (int i = 0; i < defaultTypes.length; i++) {
        await db.insert('expense_types', {'name': defaultTypes[i], 'display_order': i + 1});
      }
    }
  }

    Future<void> seedExpenseCostFields() async {
    final db = await _db.database;
    
    // Clear old seeded fields
    await db.delete('expense_cost_fields');
    
    final List<Map<String, dynamic>> defaultFields = [
      {'expense_type': 'All', 'name': 'Base Cost / Material Cost', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 1},
      {'expense_type': 'All', 'name': 'Labour Cost', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 2},
      {'expense_type': 'All', 'name': 'Service Charges', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 3},
      {'expense_type': 'All', 'name': 'Transportation / Delivery', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 4},
      {'expense_type': 'All', 'name': 'Other Charges', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 5},
      {'expense_type': 'All', 'name': 'Other Details', 'field_type': 'Text', 'calculation_type': 'None', 'required': 0, 'display_order': 6},
      {'expense_type': 'All', 'name': 'Discount', 'field_type': 'Amount', 'calculation_type': 'Subtract', 'required': 0, 'display_order': 7},
      {'expense_type': 'All', 'name': 'Tax / GST', 'field_type': 'Amount', 'calculation_type': 'Add', 'required': 0, 'display_order': 8},
      {'expense_type': 'All', 'name': 'Total Cost', 'field_type': 'Calculated', 'calculation_type': 'None', 'required': 1, 'display_order': 9},
      {'expense_type': 'All', 'name': 'Paid Amount', 'field_type': 'Amount', 'calculation_type': 'None', 'required': 1, 'display_order': 10},
      {'expense_type': 'All', 'name': 'Pending Amount', 'field_type': 'Calculated', 'calculation_type': 'None', 'required': 1, 'display_order': 11},
    ];

    for (var field in defaultFields) {
      await db.insert('expense_cost_fields', field);
    }
  }

  Future<List<Map<String, dynamic>>> getCostFields() async {
    final db = await _db.database;
    return await db.query('expense_cost_fields', where: 'active = 1', orderBy: 'display_order ASC');
  }

  
}
