import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# 1. Update payload in _save() for Maintenance
text = text.replace(
'''            'custom_part_name': r.sparePart == 'Others' ? r.customNameCtrl.text.trim() : null,
            'quantity': r.quantity,''',
'''            'custom_part_name': r.sparePart == 'Others' ? r.customNameCtrl.text.trim() : null,
            'unit': r.unit,
            'quantity': r.quantity,'''
)

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)

with open('lib/services/api_service.dart', 'r', encoding='utf-8') as f:
    text_api = f.read()

text_api = text_api.replace(
'''            'custom_part_name': p['custom_part_name'] ?? '',
            'quantity': q,''',
'''            'custom_part_name': p['custom_part_name'] ?? '',
            'unit': p['unit'] ?? '',
            'quantity': q,'''
)
text_api = text_api.replace(
'''          'custom_part_name': singleCustom ?? '',
          'quantity': singleQty,''',
'''          'custom_part_name': singleCustom ?? '',
          'unit': data['unit'] ?? '',
          'quantity': singleQty,'''
)
with open('lib/services/api_service.dart', 'w', encoding='utf-8') as f:
    f.write(text_api)

print('Updated payloads.')
