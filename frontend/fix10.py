import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Remove the injected dispose and _save from Expense
# We know they were injected right after `void _removePartRow(int index) { ... }`
# The injected block is from `  @override\n  void dispose() {` to before `  Future<void> _pickReceiptPhoto() async {`
# Let's find `_removePartRow` in Expense
expense_state_match = re.search(r'class _AddEditAssetExpenseDialogState extends State<AddEditAssetExpenseDialog> \{.*?(class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog>)', text, re.DOTALL)
if expense_state_match:
    expense_state = expense_state_match.group(0)
    
    # We need to remove the injected methods inside expense_state.
    # The injected methods are: dispose(), _save() (the maintenance one)
    # They start right after _removePartRow and end before _pickReceiptPhoto
    
    injected_match = re.search(r'(  void _removePartRow\(int index\) \{.*?_recalcPartsTotal\(\);\n  \}\n).*?  Future<void> _pickReceiptPhoto', expense_state, re.DOTALL)
    if injected_match:
        expense_state = expense_state.replace(injected_match.group(0), injected_match.group(1) + '\n  Future<void> _pickReceiptPhoto')
        
    # 2. Fix _getEffectivePartsMaint -> _getEffectiveParts in Expense
    expense_state = expense_state.replace('_getEffectivePartsMaint', '_getEffectiveParts')
    expense_state = expense_state.replace('_getEffectiveCategoriesMaint', '_getEffectiveCategories')
    expense_state = expense_state.replace('_loadDbPartsForCategoryMaint', '_loadDbPartsForCategory')
    
    # 3. Fix _selectedCategory, _selectedSparePart errors in Expense payload
    # Remove the lines referring to them in the payload
    expense_state = re.sub(r"\s*'spare_part_category': _expenseType == 'Spare Parts'.*?\n", '\n', expense_state)
    expense_state = re.sub(r"\s*'spare_part_name': _expenseType == 'Spare Parts'.*?\n", '\n', expense_state)
    expense_state = re.sub(r"\s*'custom_spare_part_name': \(_expenseType == 'Spare Parts'.*?\n", '\n', expense_state)

    # Replace the old expense_state back into text
    text = text.replace(expense_state_match.group(0), expense_state)
    
    # Wait, there's also an error in Maintenance Dialog payload:
    # "partsPayload is already declared in this scope." in line 2212
    # This is because fix5.py duplicated partsPayload!
    # Let's fix Maintenance payload
    maint_state_match = re.search(r'class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog> \{.*', text, re.DOTALL)
    if maint_state_match:
        maint_state = maint_state_match.group(0)
        
        dup_payload_match = re.search(r'      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n\s*\}\)\.toList\(\);', maint_state, re.DOTALL)
        if dup_payload_match:
            # We replace the double declaration with a single one
            single_payload = re.sub(r'      final partsPayload = _partsRows\.map\(\(r\) => \{.*?\n\s*\}\)\.toList\(\);\n\n      final partsPayload', '      final partsPayload', dup_payload_match.group(0), count=1, flags=re.DOTALL)
            maint_state = maint_state.replace(dup_payload_match.group(0), single_payload)
            
        # Wait, also fix5.py injected `'parts': _expenseType == 'Spare Parts' ? partsPayload : [],` into Maintenance payload!
        # _expenseType isn't defined in Maintenance.
        # It should just be `'parts': partsPayload,`
        maint_state = maint_state.replace("'parts': _expenseType == 'Spare Parts' ? partsPayload : [],", "'parts': partsPayload,")
        
        text = text.replace(maint_state_match.group(0), maint_state)

    with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
        f.write(text)
    print('Fixed all issues!')
else:
    print('Failed to find Expense state')
