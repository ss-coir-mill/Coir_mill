import re

def update_ui():
    with open('lib/screens/employees_screen.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Add permissionRateCtrl to Add Dialog
    if "final permissionRateCtrl = TextEditingController();" not in content:
        content = content.replace(
            "final wageRateCtrl = TextEditingController();",
            "final wageRateCtrl = TextEditingController();\n    final permissionRateCtrl = TextEditingController();"
        )

    # 2. Add Permission Rate field to Add Dialog UI (line 226)
    add_wage_field_pattern = r"(\s*)(TextField\(\s*controller: wageRateCtrl,[\s\S]*?isDense: true,\s*\),\s*\),)"
    
    add_permission_field = r"""\1\2\1const SizedBox(height: 12),\1TextField(
\1  controller: permissionRateCtrl,
\1  readOnly: true,
\1  decoration: const InputDecoration(
\1    labelText: 'Permission Rate',
\1    border: OutlineInputBorder(),
\1    isDense: true,
\1    prefixText: '₹ ',
\1    suffixIcon: Icon(Icons.calculate),
\1    helperText: 'Tap to calculate from wage rate',
\1  ),
\1  onTap: () async {
\1    final wrText = wageRateCtrl.text.trim();
\1    if (wrText.isEmpty) return;
\1    final wr = double.tryParse(wrText);
\1    if (wr == null || wr <= 0) return;
\1    final convertCtrl = TextEditingController();
\1    final result = await showDialog<String>(
\1      context: context,
\1      builder: (ctx) => AlertDialog(
\1        title: const Text('Calculate Permission Rate'),
\1        content: TextField(
\1          controller: convertCtrl,
\1          keyboardType: TextInputType.number,
\1          decoration: const InputDecoration(labelText: 'Conversion Rate (e.g. 8)'),
\1        ),
\1        actions: [
\1          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
\1          FilledButton(onPressed: () => Navigator.pop(ctx, convertCtrl.text), child: const Text('Calculate')),
\1        ],
\1      ),
\1    );
\1    if (result != null && result.isNotEmpty) {
\1      final cr = double.tryParse(result);
\1      if (cr != null && cr > 0) {
\1        setDialogState(() {
\1          permissionRateCtrl.text = (wr / cr).toStringAsFixed(2);
\1        });
\1      }
\1    }
\1  },
\1),"""
    content = re.sub(add_wage_field_pattern, add_permission_field, content, count=1)

    # 3. Add to API payload in Add Dialog
    if "'permission_rate'" not in content:
        content = content.replace(
            "'wage_rate': rate,",
            "'wage_rate': rate,\n                      'permission_rate': double.tryParse(permissionRateCtrl.text.trim()),"
        )

    # 4. Add _permissionRateCtrl to Edit Dialog
    if "late TextEditingController _permissionRateCtrl;" not in content:
        content = content.replace(
            "late TextEditingController _wageRateCtrl;",
            "late TextEditingController _wageRateCtrl;\n  late TextEditingController _permissionRateCtrl;"
        )

    # 5. Init _permissionRateCtrl
    if "_permissionRateCtrl = TextEditingController(" not in content:
        content = content.replace(
            "_wageRateCtrl = TextEditingController(\n      text: wr > 0 ? wr.toStringAsFixed(wr == wr.roundToDouble() ? 0 : 2) : '',\n    );",
            "_wageRateCtrl = TextEditingController(\n      text: wr > 0 ? wr.toStringAsFixed(wr == wr.roundToDouble() ? 0 : 2) : '',\n    );\n    final pr = (emp['permission_rate'] as num?)?.toDouble() ?? 0.0;\n    _permissionRateCtrl = TextEditingController(\n      text: pr > 0 ? pr.toStringAsFixed(pr == pr.roundToDouble() ? 0 : 2) : '',\n    );"
        )

    # 6. Add to API payload in Edit Dialog
    content = content.replace(
        "'wage_rate': rate,",
        "'wage_rate': rate,\n      'permission_rate': double.tryParse(_permissionRateCtrl.text.trim()),"
    )

    # 7. Add Permission Rate field to Edit Dialog UI
    edit_wage_field_pattern = r"(\s*)(TextField\(\s*controller: _wageRateCtrl,[\s\S]*?isDense: true,\s*\),\s*\),)"
    edit_permission_field = r"""\1\2\1const SizedBox(height: 12),\1TextField(
\1  controller: _permissionRateCtrl,
\1  readOnly: true,
\1  decoration: const InputDecoration(
\1    labelText: 'Permission Rate',
\1    border: OutlineInputBorder(),
\1    isDense: true,
\1    prefixText: '₹ ',
\1    suffixIcon: Icon(Icons.calculate),
\1    helperText: 'Tap to calculate from wage rate',
\1  ),
\1  onTap: () async {
\1    final wrText = _wageRateCtrl.text.trim();
\1    if (wrText.isEmpty) return;
\1    final wr = double.tryParse(wrText);
\1    if (wr == null || wr <= 0) return;
\1    final convertCtrl = TextEditingController();
\1    final result = await showDialog<String>(
\1      context: context,
\1      builder: (ctx) => AlertDialog(
\1        title: const Text('Calculate Permission Rate'),
\1        content: TextField(
\1          controller: convertCtrl,
\1          keyboardType: TextInputType.number,
\1          decoration: const InputDecoration(labelText: 'Conversion Rate (e.g. 8)'),
\1        ),
\1        actions: [
\1          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
\1          FilledButton(onPressed: () => Navigator.pop(ctx, convertCtrl.text), child: const Text('Calculate')),
\1        ],
\1      ),
\1    );
\1    if (result != null && result.isNotEmpty) {
\1      final cr = double.tryParse(result);
\1      if (cr != null && cr > 0) {
\1        setTabState(() {
\1          _permissionRateCtrl.text = (wr / cr).toStringAsFixed(2);
\1        });
\1      }
\1    }
\1  },
\1),"""
    
    # We must only replace the second occurrence (Edit dialog) or replace both with respective state setters.
    # Since we did count=1 for Add dialog, we can do count=1 again, but the state setter is `setTabState` for Edit.
    content = re.sub(edit_wage_field_pattern, edit_permission_field, content, count=1)

    with open('lib/screens/employees_screen.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
    print("UI updated successfully.")

if __name__ == "__main__":
    update_ui()
