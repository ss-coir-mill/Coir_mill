import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AssetConfigService {
  String _baseUrl = 'https://coir-mill.onrender.com';

  Future<void> _initBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('custom_base_url');
    if (stored != null && stored.trim().isNotEmpty) {
      _baseUrl = stored.trim();
    }
  }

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

  // ── Asset Types ────────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types?include_inactive=$includeInactive');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getAssetTypes error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> createAssetType(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createAssetType error: $e');
    }
    return null;
  }

  Future<bool> updateAssetType(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] updateAssetType error: $e');
      return false;
    }
  }

  Future<bool> deleteAssetType(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] deleteAssetType error: $e');
      return false;
    }
  }

  // ── Asset Sections (Decision 05: Option C) ──────────────────────────────────
  Future<List<Map<String, dynamic>>> getSections(int typeId, {bool includeInactive = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/sections?include_inactive=$includeInactive');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getSections error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> createSection(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/sections');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createSection error: $e');
    }
    return null;
  }

  Future<bool> updateSection(int sectionId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/sections/$sectionId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] updateSection error: $e');
      return false;
    }
  }

  Future<bool> deleteSection(int sectionId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/sections/$sectionId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] deleteSection error: $e');
      return false;
    }
  }

  // ── Asset Field Definitions ────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getFields(int typeId, {bool includeInactive = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/fields?include_inactive=$includeInactive');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getFields error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> createField(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/fields');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createField error: $e');
    }
    return null;
  }

  Future<bool> updateField(int fieldId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/fields/$fieldId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] updateField error: $e');
      return false;
    }
  }

  Future<bool> deleteField(int fieldId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/fields/$fieldId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] deleteField error: $e');
      return false;
    }
  }

  // ── Consolidated Form Schema (For DynamicFormRenderer) ─────────────────────
  Future<Map<String, dynamic>?> getFormSchema(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/schema');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getFormSchema error: $e');
    }
    return null;
  }

  // ── Seeding Predefined Templates ───────────────────────────────────────────
  Future<Map<String, dynamic>?> seedTemplates({bool forceReseed = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/seed-templates?force_reseed=$forceReseed');
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] seedTemplates error: $e');
    }
    return null;
  }
}

