import re

with open('lib/screens/employees_screen.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Add new controllers to _showAddDialog
add_dialog_pattern = re.search(r'(    final nameCtrl = TextEditingController\(\);\n    final desigCtrl = TextEditingController\(\);\n    final phoneCtrl = TextEditingController\(\);\n    final wageRateCtrl = TextEditingController\(\);)', text)

if add_dialog_pattern:
    new_add_ctrl = add_dialog_pattern.group(1) + '''
    final addressCtrl = TextEditingController();
    final joiningDateCtrl = TextEditingController(text: DateTime.now().toIso8601String().split('T').first);
    final bloodGroupCtrl = TextEditingController();
    final emergencyContactCtrl = TextEditingController();
    final aadhaarCtrl = TextEditingController();
'''
    text = text.replace(add_dialog_pattern.group(1), new_add_ctrl)

# Add UI fields in Add Dialog
add_ui_pattern = re.search(r'(                    TextField\(\n                      controller: phoneCtrl,\n                      keyboardType: TextInputType\.phone,\n                      decoration: const InputDecoration\(\n                        labelText: \'Phone\',\n                        border: OutlineInputBorder\(\),\n                        isDense: true,\n                      \),\n                    \),\n                    const SizedBox\(height: 12\),)', text)

if add_ui_pattern:
    new_add_ui = add_ui_pattern.group(1) + '''
                    TextField(
                      controller: addressCtrl,
                      decoration: const InputDecoration(labelText: 'Address', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: joiningDateCtrl,
                      decoration: const InputDecoration(labelText: 'Joining Date (YYYY-MM-DD)', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: bloodGroupCtrl,
                      decoration: const InputDecoration(labelText: 'Blood Group', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emergencyContactCtrl,
                      decoration: const InputDecoration(labelText: 'Emergency Contact', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: aadhaarCtrl,
                      decoration: const InputDecoration(labelText: 'Aadhaar Number', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 12),'''
    text = text.replace(add_ui_pattern.group(1), new_add_ui)

# Update api.addEmployee call
add_api_pattern = re.search(r'(                    await api\.addEmployee\(\{\n                      \'name\': name,\n                      \'designation\': desigCtrl\.text\.trim\(\),\n                      \'phone\': phoneCtrl\.text\.trim\(\),\n                      \'wage_type\': selectedWageType,\n                      \'wage_rate\': rate,\n                    \}\);)', text)

if add_api_pattern:
    new_add_api = '''                    await api.addEmployee({
                      'name': name,
                      'designation': desigCtrl.text.trim(),
                      'phone': phoneCtrl.text.trim(),
                      'wage_type': selectedWageType,
                      'wage_rate': rate,
                      'address': addressCtrl.text.trim(),
                      'joining_date': joiningDateCtrl.text.trim(),
                      'blood_group': bloodGroupCtrl.text.trim(),
                      'emergency_contact': emergencyContactCtrl.text.trim(),
                      'aadhaar_number': aadhaarCtrl.text.trim(),
                    });'''
    text = text.replace(add_api_pattern.group(1), new_add_api)

# Now update _EmployeeDetailScreenState
detail_state_pattern = re.search(r'(  late TextEditingController _wageRateCtrl;\n  late String _selectedWageType;)', text)

if detail_state_pattern:
    new_detail_state = detail_state_pattern.group(1) + '''
  late TextEditingController _addressCtrl;
  late TextEditingController _joiningDateCtrl;
  late TextEditingController _bloodGroupCtrl;
  late TextEditingController _emergencyContactCtrl;
  late TextEditingController _aadhaarCtrl;'''
    text = text.replace(detail_state_pattern.group(1), new_detail_state)

init_form_pattern = re.search(r'(    _wageRateCtrl = TextEditingController\(text: wr > 0 \? wr\.toStringAsFixed\(wr == wr\.roundToDouble\(\) \? 0 : 2\) : \'\'\);\n  \})', text)

if init_form_pattern:
    new_init_form = '''    _wageRateCtrl = TextEditingController(text: wr > 0 ? wr.toStringAsFixed(wr == wr.roundToDouble() ? 0 : 2) : '');
    _addressCtrl = TextEditingController(text: emp['address']?.toString() ?? '');
    _joiningDateCtrl = TextEditingController(text: emp['joining_date']?.toString() ?? '');
    _bloodGroupCtrl = TextEditingController(text: emp['blood_group']?.toString() ?? '');
    _emergencyContactCtrl = TextEditingController(text: emp['emergency_contact']?.toString() ?? '');
    _aadhaarCtrl = TextEditingController(text: emp['aadhaar_number']?.toString() ?? '');
  }'''
    text = text.replace(init_form_pattern.group(1), new_init_form)

update_api_pattern = re.search(r'(    await api\.updateEmployee\(widget\.employee\[\'id\'\], \{\n      \'name\': _nameCtrl\.text,\n      \'designation\': _desigCtrl\.text,\n      \'phone\': _phoneCtrl\.text,\n      \'wage_type\': _selectedWageType,\n      \'wage_rate\': rate,\n    \}\);)', text)

if update_api_pattern:
    new_update_api = '''    await api.updateEmployee(widget.employee['id'], {
      'name': _nameCtrl.text,
      'designation': _desigCtrl.text,
      'phone': _phoneCtrl.text,
      'wage_type': _selectedWageType,
      'wage_rate': rate,
      'address': _addressCtrl.text,
      'joining_date': _joiningDateCtrl.text,
      'blood_group': _bloodGroupCtrl.text,
      'emergency_contact': _emergencyContactCtrl.text,
      'aadhaar_number': _aadhaarCtrl.text,
    });'''
    text = text.replace(update_api_pattern.group(1), new_update_api)

detail_ui_pattern = re.search(r'(              TextField\(controller: _phoneCtrl, decoration: const InputDecoration\(labelText: \'Phone\', border: OutlineInputBorder\(\)\)\),\n              const SizedBox\(height: 12\),)', text)

if detail_ui_pattern:
    new_detail_ui = detail_ui_pattern.group(1) + '''
              TextField(controller: _addressCtrl, decoration: const InputDecoration(labelText: 'Address', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _joiningDateCtrl, decoration: const InputDecoration(labelText: 'Joining Date', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _bloodGroupCtrl, decoration: const InputDecoration(labelText: 'Blood Group', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _emergencyContactCtrl, decoration: const InputDecoration(labelText: 'Emergency Contact', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: _aadhaarCtrl, decoration: const InputDecoration(labelText: 'Aadhaar Number', border: OutlineInputBorder())),
              const SizedBox(height: 12),'''
    text = text.replace(detail_ui_pattern.group(1), new_detail_ui)


# Add Remove button to EmployeeDetailScreen
delete_method = '''
  Future<void> _deleteEmployee() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Employee'),
        content: const Text('Are you sure you want to remove this employee? This action cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteEmployee(widget.employee['id']);
      widget.onEmployeeUpdated();
      if (mounted) Navigator.pop(context);
    }
  }
'''

build_method_pattern = re.search(r'(  @override\n  Widget build\(BuildContext context\) \{)', text)
if build_method_pattern:
    text = text.replace(build_method_pattern.group(1), delete_method + "\n" + build_method_pattern.group(1))

# Add icon button to AppBar
appbar_pattern = re.search(r'(        title: Text\(widget\.employee\[\'name\'\] \?\? \'Employee Details\'\),\n      \),)', text)
if appbar_pattern:
    new_appbar = '''        title: Text(widget.employee['name'] ?? 'Employee Details'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: _deleteEmployee,
          ),
        ],
      ),'''
    text = text.replace(appbar_pattern.group(1), new_appbar)


with open('lib/screens/employees_screen.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print("Updated employees_screen.dart")

