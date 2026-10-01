import re

with open('lib/services/database_helper.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Add to CREATE TABLE
create_pattern = re.search(r'(      CREATE TABLE employees \(\n        id INTEGER PRIMARY KEY AUTOINCREMENT,\n        name TEXT,\n        designation TEXT,\n        phone TEXT,\n        wage_type TEXT,\n        wage_rate REAL DEFAULT 0.0\n      \))', text)

if create_pattern:
    new_create = '''      CREATE TABLE employees (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        designation TEXT,
        phone TEXT,
        wage_type TEXT,
        wage_rate REAL DEFAULT 0.0,
        address TEXT,
        joining_date TEXT,
        blood_group TEXT,
        emergency_contact TEXT,
        aadhaar_number TEXT
      )'''
    text = text.replace(create_pattern.group(1), new_create)
    print("Updated CREATE TABLE")
else:
    print("CREATE TABLE not found")

# Add to _ensureWageAndPayrollColumns or similar upgrade path
# We can just add another ALTER TABLE block at the end of _onUpgrade
upgrade_pattern = re.search(r'(    if \(oldVersion < 20\) \{\n      await _ensureWageAndPayrollColumns\(db\);\n    \})', text)

if upgrade_pattern:
    new_upgrade = upgrade_pattern.group(1) + '''
    if (oldVersion < 21) {
      try { await db.execute('ALTER TABLE employees ADD COLUMN address TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN joining_date TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN blood_group TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN emergency_contact TEXT'); } catch (_) {}
      try { await db.execute('ALTER TABLE employees ADD COLUMN aadhaar_number TEXT'); } catch (_) {}
    }'''
    text = text.replace(upgrade_pattern.group(1), new_upgrade)
    print("Updated _onUpgrade")
    
    # Also update DB version from 20 to 21
    version_pattern = re.search(r'static const int _databaseVersion = (\d+);', text)
    if version_pattern:
        old_version = version_pattern.group(1)
        if int(old_version) < 21:
            text = text.replace(f'static const int _databaseVersion = {old_version};', 'static const int _databaseVersion = 21;')
            print("Updated DB version")

with open('lib/services/database_helper.dart', 'w', encoding='utf-8') as f:
    f.write(text)
