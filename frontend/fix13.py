import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

expense_state_match = re.search(r'class _AddEditAssetExpenseDialogState extends State<AddEditAssetExpenseDialog> \{.*?(class _AddEditAssetMaintenanceDialogState extends State<AddEditAssetMaintenanceDialog>)', text, re.DOTALL)
if expense_state_match:
    expense_state = expense_state_match.group(1)
    
    # 1. Remove _selectedCategory and _selectedSparePart from initState
    expense_state = re.sub(r"\s*_selectedCategory = d\['spare_part_category'\];", "", expense_state)
    expense_state = re.sub(r"\s*_selectedSparePart = d\['spare_part_name'\];", "", expense_state)
    
    # 2. Remove the _loadDbPartsForCategory call inside _loadDbCategories
    expense_state = re.sub(r"\s*if \(_selectedCategory != null && cats\.contains\(_selectedCategory\)\) \{\n\s*_loadDbPartsForCategory\(_selectedCategory!\);\n\s*\}", "", expense_state)
    
    # 3. Remove parts from build
    expense_state = re.sub(r"\s*final parts = \(_selectedCategory != null\)\n\s*\? _getEffectiveParts\(_selectedCategory!\)\n\s*: <String>\[\];", "", expense_state)

    text = text.replace(expense_state_match.group(1), expense_state)
    
    with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
        f.write(text)
    print("Fixed build method references.")
else:
    print("Error: Could not find expense state.")
