with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

text = text.replace(r"[\'Piece\', \'Nos\', \'Set\', \'Pair\', \'Litre\', \'Kg\', \'Meter\', \'Box\', \'Pack\', \'Roll\', \'Other\']", "['Piece', 'Nos', 'Set', 'Pair', 'Litre', 'Kg', 'Meter', 'Box', 'Pack', 'Roll', 'Other']")

bad_load = '''      final units = await api.getConfigList('Spare Part Unit');
      if (units.isNotEmpty) {
        if (mounted) setState(() => _sparePartUnits = units.map((e) => e['name'].toString()).toList());
      }'''
good_load = '''      final units = api.getConfigList('Spare Part Unit', ['Piece', 'Nos', 'Set', 'Pair', 'Litre', 'Kg', 'Meter', 'Box', 'Pack', 'Roll', 'Other']);
      if (units.isNotEmpty) {
        if (mounted) setState(() => _sparePartUnits = units);
      }'''

text = text.replace(bad_load, good_load)

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)
print('Fixed!')
