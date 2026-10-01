import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

parts_match = re.search(r'(                        // ── SPARE PARTS USED SECTION.*?)(?=                        const SizedBox\(height: 14\);\n\n\s*// Cost Breakdown)', text, re.DOTALL)

if parts_match:
    parts_ui = parts_match.group(1)
    
    methods_match = re.search(r'(  void _addNewPartRow\(\).*?)(?=\n\s*@override\n\s*Widget build\(BuildContext context\))', text, re.DOTALL)
    if methods_match:
        methods_code = methods_match.group(1)
        
        # Inject methods into Expense State
        text = re.sub(
            r'(  Future<void> _pickReceiptPhoto\(\) async \{)',
            methods_code.replace('\\', '\\\\') + r'\n\n\1',
            text, count=1
        )
        
        expense_ui_match = re.search(r'(                        if \(_expenseType == \'Spare Parts\'\) \.\.\.\[.*?)(?=                        // ─────────────────────────────────────────────────────────────────────────────\n\s*// FINANCIAL DETAILS)', text, re.DOTALL)
        
        if expense_ui_match:
            new_ui = f"""                        if (_expenseType == 'Spare Parts') ...[
{parts_ui}
                        ],
"""
            text = text.replace(expense_ui_match.group(1), new_ui)
            
            with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
                f.write(text)
            print('Successfully transplanted Spare Parts UI to Expense Dialog.')
        else:
            print('Expense UI not found.')
    else:
        print('Methods not found.')
else:
    print('Parts UI not found.')
