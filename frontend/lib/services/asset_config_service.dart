import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AssetConfigService {
  String _baseUrl = 'https://coir-mill.onrender.com';

  Future<void> _initBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    String? stored = prefs.getString('custom_base_url');
    if (stored == null || stored.isEmpty || stored.contains('veininfotech.com') || stored.contains('onrender.com')) {
      stored = "http://127.0.0.1:8000";
      await prefs.setString('custom_base_url', "http://127.0.0.1:8000");
    }
    _baseUrl = stored.trim();
  }

  Future<Map<String, String>> _getHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      if (companyId != null && companyId > 0) 'X-Company-ID': companyId.toString(),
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

  Future<Map<String, dynamic>?> createUnifiedAssetCategory(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/categories/unified-create');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createUnifiedAssetCategory error: $e');
      rethrow;
    }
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

  Future<Map<String, dynamic>> deleteAssetType(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return {
          'success': true,
          'action': data['action'] ?? data['status'] ?? 'deleted',
          'message': data['message'] ?? 'Category removed successfully.',
          'data': data,
        };
      } else {
        String errMsg = 'Failed to delete category (HTTP ${res.statusCode})';
        try {
          final errData = jsonDecode(res.body);
          if (errData is Map && errData.containsKey('detail')) {
            errMsg = errData['detail'].toString();
          }
        } catch (_) {}
        return {
          'success': false,
          'error': errMsg,
          'statusCode': res.statusCode,
        };
      }
    } catch (e) {
      debugPrint('[AssetConfigService] deleteAssetType error: $e');
      return {
        'success': false,
        'error': 'Network or connection error: $e',
      };
    }
  }

  Future<Map<String, dynamic>> reactivateAssetType(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/reactivate');
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return {
          'success': true,
          'message': data['message'] ?? 'Category restored successfully.',
          'data': data,
        };
      } else {
        String errMsg = 'Failed to restore category (HTTP ${res.statusCode})';
        try {
          final errData = jsonDecode(res.body);
          if (errData is Map && errData.containsKey('detail')) {
            errMsg = errData['detail'].toString();
          }
        } catch (_) {}
        return {
          'success': false,
          'error': errMsg,
          'statusCode': res.statusCode,
        };
      }
    } catch (e) {
      debugPrint('[AssetConfigService] reactivateAssetType error: $e');
      return {
        'success': false,
        'error': 'Network or connection error: $e',
      };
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
  Future<Map<String, dynamic>?> getFormSchema(int typeId, {int? versionId}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      var urlStr = '$_baseUrl/api/v1/asset-config/types/$typeId/schema';
      if (versionId != null) {
        urlStr += '?version_id=$versionId';
      }
      final uri = Uri.parse(urlStr);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getFormSchema error: $e');
    }
    return null;
  }

  // ── Asset Document Requirements ──────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getDocumentRequirements(int typeId, {bool includeInactive = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/document-requirements?include_inactive=$includeInactive');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getDocumentRequirements error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> createDocumentRequirement(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/document-requirements');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createDocumentRequirement error: $e');
    }
    return null;
  }

  Future<bool> updateDocumentRequirement(int reqId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/document-requirements/$reqId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] updateDocumentRequirement error: $e');
      return false;
    }
  }

  Future<bool> deleteDocumentRequirement(int reqId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/document-requirements/$reqId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] deleteDocumentRequirement error: $e');
      return false;
    }
  }

  // ── Category Versioning ──────────────────────────────────────────────────
  Future<Map<String, dynamic>?> publishCategoryVersion(int typeId, {String? changeSummary}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/publish-version');
      final payload = {'change_summary': changeSummary ?? 'Version update'};
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] publishCategoryVersion error: $e');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getCategoryVersions(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/versions');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getCategoryVersions error: $e');
    }
    return [];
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

  // ── Central Asset Field Lookup Library (Phases 3 & 4) ──────────────────────
  Future<List<Map<String, dynamic>>> getLookupLibrary({
    String? category,
    String? subtype,
    String? dataType,
    String? search,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final queryParams = <String, String>{};
      if (category != null && category.isNotEmpty) queryParams['category'] = category;
      if (subtype != null && subtype.isNotEmpty) queryParams['subtype'] = subtype;
      if (dataType != null && dataType.isNotEmpty) queryParams['data_type'] = dataType;
      if (search != null && search.isNotEmpty) queryParams['search'] = search;

      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library').replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getLookupLibrary error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> addFromLookup(
    int typeId, {
    required int lookupFieldId,
    int? sectionId,
    int? sortOrder,
    bool? isRequired,
    String? customLabel,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/add-from-lookup');
      final payload = <String, dynamic>{
        'lookup_field_id': lookupFieldId,
        if (sectionId != null) 'section_id': sectionId,
        if (sortOrder != null) 'sort_order': sortOrder,
        if (isRequired != null) 'is_required': isRequired,
        if (customLabel != null && customLabel.trim().isNotEmpty) 'custom_label': customLabel.trim(),
      };
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] addFromLookup error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> toggleFieldVisibility(int fieldId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/fields/$fieldId/toggle-visibility');
      final res = await http.put(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] toggleFieldVisibility error: $e');
    }
    return null;
  }

  Future<bool> reorderFields(List<Map<String, dynamic>> items) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/fields/reorder');
      final payload = {'items': items};
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetConfigService] reorderFields error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> restoreTypeDefaults(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/restore-defaults');
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] restoreTypeDefaults error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> createCustomLookupField(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library/custom');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createCustomLookupField error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> updateUnifiedAssetCategory(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/categories/$typeId/unified-update');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetConfigService] updateUnifiedAssetCategory error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> getCategoryFullConfig(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/full-config');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getCategoryFullConfig error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> getCategoryMaintenanceConfig(int typeId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types/$typeId/maintenance-config');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getCategoryMaintenanceConfig error: $e');
    }
    return null;
  }
}
