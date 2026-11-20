import re
import sys

def refactor_api_service():
    with open('lib/services/api_service.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    # 1. Add HTTP import if not exists
    if "import 'package:http/http.dart' as http;" not in content:
        content = content.replace(
            "import 'package:flutter/foundation.dart';", 
            "import 'package:flutter/foundation.dart';\nimport 'package:http/http.dart' as http;\nimport 'package:shared_preferences/shared_preferences.dart';"
        )

    # 2. Add API Base URL and headers
    if "String baseUrl =" not in content:
        content = content.replace(
            "class ApiService {",
            """class ApiService {
  final String baseUrl = 'https://am.veininfotech.com';
  
  Future<Map<String, String>> _getHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final companyId = prefs.getInt('company_id') ?? 1;
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      'X-Company-ID': companyId.toString(),
    };
  }
"""
        )

    # 3. Refactor simple GET queries: Future<List<dynamic>> getX() async => await _db.queryAll('table');
    # to: Future<List<dynamic>> getX() async { final r = await http.get(Uri.parse('$baseUrl/table'), headers: await _getHeaders()); return jsonDecode(r.body); }
    # This is a bit too complex for simple regex because the endpoints in FastAPI don't always match the table names.
    # FastAPI: /hr/employees, /inventory/products, /sales/invoices.
    
    # We will do targeted replacements for the major modules to prove Option 1 works.
    
    replacements = [
        # Employees
        (
            r"Future<bool> addEmployee\(Map<String, dynamic> data\) async \{\s*await _db\.insert\('employees', data\);\s*return true;\s*\}",
            """Future<bool> addEmployee(Map<String, dynamic> data) async {
    final r = await http.post(Uri.parse('$baseUrl/hr/employees'), headers: await _getHeaders(), body: jsonEncode(data));
    if (r.statusCode == 200 || r.statusCode == 201) return true;
    await _db.insert('employees', data); return true; // Offline fallback
  }"""
        ),
        (
            r"Future<bool> updateEmployee\(int id, Map<String, dynamic> data\) async \{\s*await _db\.update\('employees', data, id\);\s*return true;\s*\}",
            """Future<bool> updateEmployee(int id, Map<String, dynamic> data) async {
    final r = await http.put(Uri.parse('$baseUrl/hr/employees/$id'), headers: await _getHeaders(), body: jsonEncode(data));
    if (r.statusCode == 200) return true;
    await _db.update('employees', data, id); return true; // Offline fallback
  }"""
        ),
    ]
    
    for old, new in replacements:
        content = re.sub(old, new, content, flags=re.MULTILINE)

    with open('lib/services/api_service.dart', 'w', encoding='utf-8') as f:
        f.write(content)
        
    print("Refactoring complete for targeted HR endpoints.")

if __name__ == "__main__":
    refactor_api_service()
