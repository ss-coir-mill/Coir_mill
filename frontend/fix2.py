import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Fix multiline final List<String>
text = re.sub(r'final List<String> _machineTypes = \[.*?\];', r'List<String> _machineTypes = [];', text, flags=re.DOTALL)
text = re.sub(r'final List<String> _vehicleExpenseTypes = \[.*?\];', r'List<String> _vehicleExpenseTypes = [];', text, flags=re.DOTALL)
text = re.sub(r'final List<String> _machineExpenseTypes = \[.*?\];', r'List<String> _machineExpenseTypes = [];', text, flags=re.DOTALL)
text = re.sub(r'final List<String> _maintenanceTypes = \[.*?\];', r'List<String> _maintenanceTypes = [];', text, flags=re.DOTALL)
text = re.sub(r'final List<String> _documentTypes = \[.*?\];', r'List<String> _documentTypes = [];', text, flags=re.DOTALL)

# Fix _maintenanceType -> _typeCtrl.text
text = text.replace('if (!_maintenanceTypes.contains(_maintenanceType)) _maintenanceType = _maintenanceTypes.first;', 'if (!_maintenanceTypes.contains(_typeCtrl.text)) _typeCtrl.text = _maintenanceTypes.first;')

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print('Fixed.')
