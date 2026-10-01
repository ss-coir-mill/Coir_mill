import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    lines = f.readlines()

start_idx = -1
end_idx = -1
for i, line in enumerate(lines):
    if '── SPARE PARTS USED SECTION' in line:
        start_idx = i
    if '// Cost Breakdown' in line and start_idx != -1 and end_idx == -1:
        end_idx = i

if start_idx != -1 and end_idx != -1:
    parts_ui = ''.join(lines[start_idx:end_idx-2])
    print('Found parts UI length:', len(parts_ui))
    
    # methods
    methods_start = -1
    methods_end = -1
    for i, line in enumerate(lines):
        if '  void _addNewPartRow()' in line:
            methods_start = i
        if '  @override' in line and 'Widget build(BuildContext context)' in lines[i+1] and methods_start != -1 and methods_end == -1:
            methods_end = i
    
    if methods_start != -1 and methods_end != -1:
        methods_code = ''.join(lines[methods_start:methods_end])
        print('Found methods code length:', len(methods_code))
        
        expense_start = -1
        expense_end = -1
        for i, line in enumerate(lines):
            if "if (_expenseType == 'Spare Parts') ...[" in line:
                expense_start = i
            if "] else ...[" in line and expense_start != -1 and expense_end == -1:
                expense_end = i
                
        if expense_start != -1 and expense_end != -1:
            print('Found expense UI')
            new_lines = lines[:expense_start] + ["                        if (_expenseType == 'Spare Parts') ...[\n", parts_ui, "                        ] else ...[\n"] + lines[expense_end+1:]
            
            # Inject methods
            pick_receipt = -1
            for i, line in enumerate(new_lines):
                if '  Future<void> _pickReceiptPhoto() async {' in line:
                    pick_receipt = i
                    break
            
            if pick_receipt != -1:
                new_lines.insert(pick_receipt, methods_code + '\n')
                
                with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
                    f.writelines(new_lines)
                print('Success!')
            else:
                print('Could not find _pickReceiptPhoto')
        else:
            print('Could not find expense UI', expense_start, expense_end)
    else:
        print('Could not find methods')
else:
    print('Could not find parts UI')
