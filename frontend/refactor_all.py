import re
import sys

def refactor_all_modules():
    with open('lib/services/api_service.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    endpoints = [
        ('Product', '/inventory/products', 'products'),
        ('Client', '/sales/clients', 'clients'),
        ('Invoice', '/sales/invoices', 'invoices'),
        ('Vendor', '/vendors', 'vendors'),
        ('RawMaterial', '/inventory/raw-materials', 'raw_material_purchases'),
        ('JobType', '/config/job-types', 'job_types'),
        ('AppConfiguration', '/config/app-configs', 'app_configurations'),
        ('ProductType', '/inventory/product-types', 'product_types'),
    ]

    for entity_name, api_path, table_name in endpoints:
        add_pattern = r"Future<bool> add" + entity_name + r"\(Map<String, dynamic> data\) async \{\s*await _db\.insert\('" + table_name + r"', data\);\s*return true;\s*\}"
        add_replacement = f"""Future<bool> add{entity_name}(Map<String, dynamic> data) async {{
    try {{
      final r = await http.post(Uri.parse('$baseUrl{api_path}'), headers: await _getHeaders(), body: jsonEncode(data));
      if (r.statusCode == 200 || r.statusCode == 201) return true;
    }} catch (e) {{ print('Cloud API error: $e'); }}
    await _db.insert('{table_name}', data); return true; // Offline fallback
  }}"""
        content = re.sub(add_pattern, add_replacement, content, flags=re.MULTILINE)

        update_pattern = r"Future<bool> update" + entity_name + r"\(int id, Map<String, dynamic> data\) async \{\s*await _db\.update\('" + table_name + r"', data, id\);\s*return true;\s*\}"
        update_replacement = f"""Future<bool> update{entity_name}(int id, Map<String, dynamic> data) async {{
    try {{
      final r = await http.put(Uri.parse('$baseUrl{api_path}/$id'), headers: await _getHeaders(), body: jsonEncode(data));
      if (r.statusCode == 200) return true;
    }} catch (e) {{ print('Cloud API error: $e'); }}
    await _db.update('{table_name}', data, id); return true; // Offline fallback
  }}"""
        content = re.sub(update_pattern, update_replacement, content, flags=re.MULTILINE)

    with open('lib/services/api_service.dart', 'w', encoding='utf-8') as f:
        f.write(content)

    print("Refactoring completed for all core modules.")

if __name__ == "__main__":
    refactor_all_modules()
