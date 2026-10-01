import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

expense_state_match = re.search(r'(class _AddEditAssetExpenseDialogState extends State<AddEditAssetExpenseDialog> \{.*?)(class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog>)', text, re.DOTALL)
if expense_state_match:
    expense_state = expense_state_match.group(1)
    
    # Replace `] else ...[` with `],`
    expense_state = expense_state.replace('                        ] else ...[', '                        ],')
    
    # Make _partsCostCtrl readOnly
    expense_state = expense_state.replace(
        'controller: _partsCostCtrl,',
        'controller: _partsCostCtrl,\n                                        readOnly: _expenseType == \'Spare Parts\','
    )
    
    text = text.replace(expense_state_match.group(1), expense_state)
    
    with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
        f.write(text)
    print('Fixed UI rendering for Expense Dialog!')
else:
    print('Error: Could not find expense state.')
