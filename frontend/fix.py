with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

text = text.replace("\\'", "'")

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print('Done')
