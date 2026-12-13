import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/company_provider.dart';

class AssetConfigService {
  String _baseUrl = 'https://coir-mill.onrender.com';

  Future<void> _initBaseUrl() async {
    const envApiUrl = String.fromEnvironment('API_URL');
    final prefs = await SharedPreferences.getInstance();
    String? stored = prefs.getString('custom_base_url');
    if (stored != null &&
        stored.trim().isNotEmpty &&
        !stored.contains('veininfotech.com') &&
        !stored.contains('127.0.0.1') &&
        !stored.contains('localhost')) {
      _baseUrl = stored.trim();
    } else {
      _baseUrl = envApiUrl.isNotEmpty ? envApiUrl : "https://coir-mill.onrender.com";
      await prefs.setString('custom_base_url', _baseUrl);
    }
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

  static http.Client? _testingClient;
  static void setClientForTesting(http.Client? client) {
    _testingClient = client;
  }

  Future<http.Response> _httpGet(Uri uri, {Map<String, String>? headers}) {
    final client = _testingClient;
    if (client != null) return client.get(uri, headers: headers);
    return http.get(uri, headers: headers);
  }

  Future<http.Response> _httpPost(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) {
    final client = _testingClient;
    if (client != null) return client.post(uri, headers: headers, body: body, encoding: encoding);
    return http.post(uri, headers: headers, body: body, encoding: encoding);
  }

  Future<http.Response> _httpPut(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) {
    final client = _testingClient;
    if (client != null) return client.put(uri, headers: headers, body: body, encoding: encoding);
    return http.put(uri, headers: headers, body: body, encoding: encoding);
  }

  Future<http.Response> _httpDelete(Uri uri, {Map<String, String>? headers, Object? body, Encoding? encoding}) {
    final client = _testingClient;
    if (client != null) return client.delete(uri, headers: headers, body: body, encoding: encoding);
    return http.delete(uri, headers: headers, body: body, encoding: encoding);
  }


  // ── Asset Types ────────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/types?include_inactive=$includeInactive');
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 30));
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
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpDelete(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpDelete(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpDelete(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpDelete(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers).timeout(const Duration(seconds: 20));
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
    String? source,
    bool includeCore = true,
    bool includeInactive = false,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final queryParams = <String, String>{};
      if (category != null && category.isNotEmpty) queryParams['category'] = category;
      if (subtype != null && subtype.isNotEmpty) queryParams['subtype'] = subtype;
      if (dataType != null && dataType.isNotEmpty) queryParams['data_type'] = dataType;
      if (search != null && search.isNotEmpty) queryParams['search'] = search;
      if (source != null && source.isNotEmpty) queryParams['source'] = source;
      queryParams['include_core'] = includeCore.toString();
      queryParams['include_inactive'] = includeInactive.toString();

      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library').replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPut(uri, headers: headers).timeout(const Duration(seconds: 15));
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
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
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
      final res = await _httpPost(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] restoreTypeDefaults error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> createCustomLookupField(Map<String, dynamic> payload) async {
    return createLookupField(payload);
  }

  Future<Map<String, dynamic>?> createLookupField(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library');
      final res = await _httpPost(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetConfigService] createLookupField error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> updateLookupField(int fieldId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library/$fieldId');
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetConfigService] updateLookupField error: $e');
      rethrow;
    }
  }

  Future<bool> deleteLookupField(int fieldId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/lookup-library/$fieldId');
      final res = await _httpDelete(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200 || res.statusCode == 204) {
        return true;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetConfigService] deleteLookupField error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> updateUnifiedAssetCategory(int typeId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/categories/$typeId/unified-update');
      final res = await _httpPut(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 30));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 20));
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
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] getCategoryMaintenanceConfig error: $e');
    }
    return null;
  }

  // ── Core Configuration Fields Defaults ─────────────────────────────────────
  static const List<Map<String, dynamic>> _standardCoreFieldsBlueprint = [
    {
      'field_code': 'asset_code',
      'field_name': 'Asset Code / Registration No',
      'description': 'Unique asset identifier or vehicle registration number',
      'field_type': 'text',
      'is_required': true,
    },
    {
      'field_code': 'name',
      'field_name': 'Asset Name / Title',
      'description': 'Primary name, model title, or equipment designation',
      'field_type': 'text',
      'is_required': true,
    },
    {
      'field_code': 'model',
      'field_name': 'Model / Make',
      'description': 'Manufacturer name, machine make, or brand model',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'serial_number',
      'field_name': 'Serial / Engine No',
      'description': 'Chassis number, engine number, or equipment serial',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'location',
      'field_name': 'Physical Location / Area',
      'description': 'Physical installation location, facility floor, or department area',
      'field_type': 'text',
      'is_required': false,
    },
    {
      'field_code': 'status',
      'field_name': 'Lifecycle Status',
      'description': 'Operational status (Active, Maintenance, Breakdown, etc.)',
      'field_type': 'dropdown',
      'is_required': true,
    },
    {
      'field_code': 'purchase_date',
      'field_name': 'Purchase / Acquisition Date',
      'description': 'Acquisition, commissioning, or purchase invoice date',
      'field_type': 'date',
      'is_required': false,
    },
    {
      'field_code': 'purchase_cost',
      'field_name': 'Purchase Cost',
      'description': 'Original purchase invoice cost or capitalization amount',
      'field_type': 'currency',
      'unit': '₹',
      'is_required': false,
    },
    {
      'field_code': 'salvage_value',
      'field_name': 'Salvage / Scrap Value',
      'description': 'Estimated residual or scrap recovery value',
      'field_type': 'currency',
      'unit': '₹',
      'is_required': false,
    },
    {
      'field_code': 'assigned_to_id',
      'field_name': 'Assigned Custodian / Operator',
      'description': 'Employee or technician assigned as custodian',
      'field_type': 'employee_lookup',
      'is_required': false,
    },
    {
      'field_code': 'notes',
      'field_name': 'Notes / Remarks',
      'description': 'Special handling instructions, remarks, or observations',
      'field_type': 'textarea',
      'is_required': false,
    },
  ];

  static List<Map<String, dynamic>> _buildCoreFieldsWithProtection(Iterable<String> protectedCodes) {
    final set = protectedCodes.map((c) => c.trim().toLowerCase()).toSet();
    return _standardCoreFieldsBlueprint.map((cf) {
      final copy = Map<String, dynamic>.from(cf);
      final code = (copy['field_code'] as String).toLowerCase();
      final isProt = set.contains(code);
      copy['is_locked'] = isProt;
      copy['is_admin_protected'] = isProt;
      if (isProt) copy['is_required'] = true;
      return copy;
    }).toList();
  }

  /// Synchronous scope check using CompanyProvider.
  /// Returns false immediately if user is scoped into a company or organization,
  /// or if user holds a company/organization role.
  bool checkIsSystemAdminSync(BuildContext context) {
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (cp.isSystemLevelScope) return true;
      if (cp.isCompanyLevelUser || cp.isOrganisationLevelUser) {
        return false;
      }
      return cp.isSystemLevelScope;
    } catch (_) {
      return false;
    }
  }

  /// Authoritative check for whether the current user is an authorized System Level Admin
  /// operating in global mode (NOT an Organisation Level User and NOT a Company Level User).
  ///
  /// Reuses the exact same role-based RBAC verification across Asset Configuration and Asset Management.
  Future<bool> checkIsSystemAdmin(BuildContext context) async {
    // 1. CompanyProvider Scope Check: Strictly reject organisation or company level users
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (cp.isCompanyLevelUser || cp.isOrganisationLevelUser || cp.currentCompanyId != null || cp.currentOrgId != null) {
        return false;
      }
      if (!cp.isSystemLevelScope) {
        return false;
      }
    } catch (_) {}

    // 2. SharedPreferences Scope Check: Strictly reject organisation or company level users
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
      final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
      final rawOrgId = prefs.get('organisation_id') ?? prefs.get('selected_organisation_id');
      final orgId = rawOrgId is int ? rawOrgId : int.tryParse(rawOrgId?.toString() ?? '');
      if ((companyId != null && companyId > 0) || (orgId != null && orgId > 0)) {
        return false;
      }
      final companyRole = (prefs.getString('company_role') ?? '').toLowerCase().replaceAll(' ', '');
      final globalRole = (prefs.getString('user_global_role') ?? '').toLowerCase().replaceAll(' ', '');
      if (companyRole.contains('org') || companyRole.contains('company') || globalRole.contains('org') || globalRole.contains('company')) {
        return false;
      }
      final isGlobal = prefs.getBool('is_global_admin') ?? false;
      if (!isGlobal || globalRole != 'superadmin') {
        return false;
      }
    } catch (_) {}

    // 3. Authoritative backend response check
    try {
      final defRes = await getDefaultCoreFields();
      final userScope = (defRes?['user_scope'] ?? '').toString().toLowerCase();
      final canManage = defRes?['can_manage_protected_fields'] == true;
      final isSysAdmin = defRes?['is_system_admin'] == true || defRes?['is_admin'] == true;

      if (userScope == 'organisation' || userScope == 'company' || userScope == 'read_only') {
        return false;
      }
      return (userScope == 'system' && canManage && isSysAdmin);
    } catch (e) {
      debugPrint('[AssetConfigService] Error in checkIsSystemAdmin: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> getDefaultCoreFields() async {
    await _initBaseUrl();
    final headers = await _getHeaders();

    final prefs = await SharedPreferences.getInstance();
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
    final rawOrgId = prefs.get('organisation_id') ?? prefs.get('selected_organisation_id');
    final orgId = rawOrgId is int ? rawOrgId : int.tryParse(rawOrgId?.toString() ?? '');
    final companyRole = (prefs.getString('company_role') ?? '').toLowerCase().replaceAll(' ', '');
    final globalRole = (prefs.getString('user_global_role') ?? '').toLowerCase().replaceAll(' ', '');
    final isGlobal = prefs.getBool('is_global_admin') ?? false;

    final bool isSys = isGlobal || (globalRole == 'superadmin');
    final bool isCompanyLevel = !isSys && ((companyId != null && companyId > 0) || companyRole.contains('company') || globalRole.contains('company'));
    final bool isOrgLevel = !isSys && !isCompanyLevel && ((orgId != null && orgId > 0) || companyRole.contains('org') || globalRole.contains('org'));

    // 1. Try dedicated endpoint first
    try {
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/core-fields/defaults');
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        // Strict guard: Organisation Level and Company Level users must NEVER have admin capability
        if (isCompanyLevel || isOrgLevel) {
          decoded['user_scope'] = isCompanyLevel ? 'company' : 'organisation';
          decoded['is_system_admin'] = false;
          decoded['can_manage_protected_fields'] = false;
          decoded['is_admin'] = false;
        }
        return decoded;
      }
    } catch (e) {
      debugPrint('[AssetConfigService] Dedicated defaults endpoint unavailable: $e');
    }

    // 2. Fallback: Query live config item via /config/items
    try {
      final uri = Uri.parse('$_baseUrl/config/items?category=Asset%20Core%20Field%20Defaults');
      final res = await _httpGet(uri, headers: headers).timeout(const Duration(seconds: 12));
      List<String> protectedCodes = ['asset_code', 'name'];

      if (res.statusCode == 200) {
        final List<dynamic> items = jsonDecode(res.body);
        if (items.isNotEmpty) {
          final first = items.first as Map<String, dynamic>;
          final rawExtra = first['extra_data'];
          if (rawExtra != null) {
            try {
              final decoded = rawExtra is String ? jsonDecode(rawExtra) : rawExtra;
              if (decoded is List) {
                protectedCodes = decoded.map((e) => e.toString().trim().toLowerCase()).toList();
              }
            } catch (_) {}
          }
        }
      }

      String userScope = isCompanyLevel ? 'company' : (isOrgLevel ? 'organisation' : (isSys ? 'system' : 'company'));
      final canManage = isSys && userScope == 'system';

      return {
        'status': 'success',
        'core_fields': _buildCoreFieldsWithProtection(protectedCodes),
        'protected_field_codes': protectedCodes,
        'user_scope': userScope,
        'is_system_admin': canManage,
        'can_manage_protected_fields': canManage,
        'is_admin': canManage,
      };
    } catch (e) {
      debugPrint('[AssetConfigService] getDefaultCoreFields fallback error: $e');
    }

    return null;
  }

  Future<bool> updateDefaultCoreFields(List<String> protectedFieldCodes) async {
    final prefs = await SharedPreferences.getInstance();
    final isGlobal = prefs.getBool('is_global_admin') ?? false;
    final globalRole = (prefs.getString('user_global_role') ?? '').toLowerCase().replaceAll(' ', '');
    final bool isSys = isGlobal || globalRole == 'superadmin';
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');
    final rawOrgId = prefs.get('organisation_id') ?? prefs.get('selected_organisation_id');
    final orgId = rawOrgId is int ? rawOrgId : int.tryParse(rawOrgId?.toString() ?? '');
    if (!isSys && ((companyId != null && companyId > 0) || (orgId != null && orgId > 0))) {
      debugPrint('[AssetConfigService] updateDefaultCoreFields rejected: Organisation/Company level cannot modify protected defaults.');
      return false;
    }
    final cleanCodes = protectedFieldCodes.map((c) => c.trim().toLowerCase()).where((c) => c.isNotEmpty).toSet().toList();
    await _initBaseUrl();
    final headers = await _getHeaders();

    // 1. Try dedicated endpoint first
    try {
      final uri = Uri.parse('$_baseUrl/api/v1/asset-config/core-fields/defaults');
      final res = await http
          .put(uri, headers: headers, body: jsonEncode({'protected_field_codes': cleanCodes}))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        debugPrint('[AssetConfigService] Dedicated updateDefaultCoreFields succeeded.');
        return true;
      }
      debugPrint('[AssetConfigService] Dedicated update endpoint returned ${res.statusCode}');
    } catch (e) {
      debugPrint('[AssetConfigService] Dedicated updateDefaultCoreFields error: $e');
    }

    // 2. Fallback: Update live config item in app_configurations via /config/items
    try {
      // Step A: Find existing row ID from /config/items?category=Asset+Core+Field+Defaults
      final getUri = Uri.parse('$_baseUrl/config/items?category=Asset%20Core%20Field%20Defaults');
      final getRes = await _httpGet(getUri, headers: headers).timeout(const Duration(seconds: 12));

      int? existingId;
      if (getRes.statusCode == 200) {
        final List<dynamic> items = jsonDecode(getRes.body);
        if (items.isNotEmpty) {
          final first = items.first as Map<String, dynamic>;
          existingId = (first['id'] as num?)?.toInt();
        }
      }

      if (existingId != null && existingId > 0) {
        // Step B1: PUT /config/items/{existingId}
        final putUri = Uri.parse('$_baseUrl/config/items/$existingId');
        final putPayload = {
          'category': 'Asset Core Field Defaults',
          'name': 'default_locked_fields',
          'scope': 'system',
          'status': 'Active',
          'description': 'Admin-Protected Default Core Configuration Field Codes',
          'extra_data': jsonEncode(cleanCodes),
        };
        final putRes = await _httpPut(putUri, headers: headers, body: jsonEncode(putPayload)).timeout(const Duration(seconds: 15));
        if (putRes.statusCode == 200) {
          debugPrint('[AssetConfigService] Successfully updated protected fields via /config/items/$existingId');
          return true;
        } else {
          debugPrint('[AssetConfigService] PUT /config/items/$existingId failed: ${putRes.statusCode} ${putRes.body}');
        }
      } else {
        // Step B2: POST /config/items
        final postUri = Uri.parse('$_baseUrl/config/items');
        final postPayload = {
          'category': 'Asset Core Field Defaults',
          'name': 'default_locked_fields',
          'scope': 'system',
          'status': 'Active',
          'description': 'Admin-Protected Default Core Configuration Field Codes',
          'extra_data': jsonEncode(cleanCodes),
        };
        final postRes = await _httpPost(postUri, headers: headers, body: jsonEncode(postPayload)).timeout(const Duration(seconds: 15));
        if (postRes.statusCode == 200 || postRes.statusCode == 201) {
          debugPrint('[AssetConfigService] Successfully created protected fields via /config/items');
          return true;
        } else {
          debugPrint('[AssetConfigService] POST /config/items failed: ${postRes.statusCode} ${postRes.body}');
        }
      }
    } catch (e) {
      debugPrint('[AssetConfigService] Fallback /config/items update error: $e');
    }

    return false;
  }
}
