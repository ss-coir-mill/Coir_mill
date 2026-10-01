with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

text = text.replace("_selectedCategory = d['spare_part_category'];", "")
text = text.replace("_selectedSparePart = d['spare_part_name'];", "")

bad_block1 = """        if (_selectedCategory != null && cats.contains(_selectedCategory)) {
          _loadDbPartsForCategory(_selectedCategory!);
        }"""
text = text.replace(bad_block1, "")

bad_block2 = """    final parts = (_selectedCategory != null)
        ? _getEffectiveParts(_selectedCategory!)
        : <String>[];"""
text = text.replace(bad_block2, "")

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)
print('Fixed!')
