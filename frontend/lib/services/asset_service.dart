import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'transaction_service.dart';

class AssetService {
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
    final companyId = prefs.getInt('company_id') ?? prefs.getInt('selected_company_id');
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      if (companyId != null && companyId > 0) 'X-Company-ID': companyId.toString(),
    };
  }

  // ── Query Assets Registry ──────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getAssets({
    int? assetTypeId,
    String? statusFilter,
    String? search,
    bool includeInactive = false,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();

      final params = <String, String>{
        'include_inactive': includeInactive.toString(),
      };
      if (assetTypeId != null) params['asset_type_id'] = assetTypeId.toString();
      if (statusFilter != null && statusFilter.isNotEmpty) params['status_filter'] = statusFilter;
      if (search != null && search.trim().isNotEmpty) params['search'] = search.trim();

      final uri = Uri.parse('$_baseUrl/api/v1/assets').replace(queryParameters: params);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetService] getAssets error: $e');
    }
    return [];
  }

  // ── Asset 360 Profile ──────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> getAssetDetail(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] getAssetDetail error: $e');
    }
    return null;
  }

  // ── Create Physical Asset ──────────────────────────────────────────────────
  Future<Map<String, dynamic>?> createAsset(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 20));

      if (res.statusCode == 200 || res.statusCode == 201) {
        final assetData = jsonDecode(res.body) as Map<String, dynamic>;
        final cost = (assetData['purchase_cost'] as num?)?.toDouble() ?? 0.0;
        if (cost > 0) {
          try {
            final txnService = TransactionService();
            final dateStr = assetData['purchase_date'] != null
                ? assetData['purchase_date'].toString().split('T')[0]
                : DateTime.now().toIso8601String().split('T')[0];
            await txnService.saveTransaction(
              txnDate: dateStr,
              txnType: 'Debit',
              module: 'ASSETS',
              category: 'Asset Purchase',
              subcategory: assetData['category'] ?? 'General',
              detail: 'Purchase of ${assetData['asset_code']} - ${assetData['name']}',
              amount: cost,
              paymentAccount: 'Bank',
              relatedRecordId: assetData['id'] as int,
              sourceModule: 'UNIVERSAL_ASSET_PURCHASE',
              sourceSection: 'ASSET_ACQUISITION',
              sourceRecordId: assetData['id'] as int,
              description: 'Asset Acquisition: ${assetData['asset_code']} (${assetData['name']})',
            );
          } catch (te) {
            debugPrint('[AssetService] Note posting purchase to ledger: $te');
          }
        }
        return assetData;
      } else {
        debugPrint('[AssetService] createAsset failed: ${res.statusCode} ${res.body}');
      }
    } catch (e) {
      debugPrint('[AssetService] createAsset error: $e');
    }
    return null;
  }

  // ── Update Physical Asset ──────────────────────────────────────────────────
  Future<Map<String, dynamic>?> updateAsset(int assetId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 20));

      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] updateAsset error: $e');
    }
    return null;
  }

  // ── Delete / Decommission Asset ────────────────────────────────────────────
  Future<Map<String, dynamic>?> deleteAsset(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] deleteAsset error: $e');
    }
    return null;
  }

  // ── Version Migration ──────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> upgradeAssetVersion(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/upgrade-version');
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] upgradeAssetVersion error: $e');
    }
    return null;
  }

  // ── Asset Documents (Decisions 33 & 34) ────────────────────────────────────
  Future<List<Map<String, dynamic>>> getAssetDocuments(int assetId, {bool includeAllVersions = false}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents?include_all_versions=$includeAllVersions');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetService] getAssetDocuments error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> uploadAssetDocument({
    required int assetId,
    required List<int> fileBytes,
    required String fileName,
    required String title,
    int? requirementId,
    String documentCategory = 'General',
    String? provider,
    String? documentNumber,
    String? effectiveDate,
    String? expiryDate,
    String? comments,
  }) async {
    try {
      await _initBaseUrl();
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token') ?? '';
      final companyId = prefs.getInt('company_id') ?? prefs.getInt('selected_company_id');

      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents');
      final request = http.MultipartRequest('POST', uri);

      request.headers['Authorization'] = 'Bearer $token';
      if (companyId != null && companyId > 0) {
        request.headers['X-Company-ID'] = companyId.toString();
      }

      request.fields['title'] = title;
      request.fields['document_category'] = documentCategory;
      if (requirementId != null) request.fields['requirement_id'] = requirementId.toString();
      if (provider != null && provider.isNotEmpty) request.fields['provider'] = provider;
      if (documentNumber != null && documentNumber.isNotEmpty) request.fields['document_number'] = documentNumber;
      if (effectiveDate != null && effectiveDate.isNotEmpty) request.fields['effective_date'] = effectiveDate;
      if (expiryDate != null && expiryDate.isNotEmpty) request.fields['expiry_date'] = expiryDate;
      if (comments != null && comments.isNotEmpty) request.fields['comments'] = comments;

      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: fileName,
        ),
      );

      final streamedResponse = await request.send().timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      } else {
        debugPrint('[AssetService] uploadAssetDocument failed: ${response.statusCode} ${response.body}');
      }
    } catch (e) {
      debugPrint('[AssetService] uploadAssetDocument error: $e');
    }
    return null;
  }

  Future<bool> updateAssetDocument(int assetId, int docId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents/$docId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetService] updateAssetDocument error: $e');
      return false;
    }
  }

  Future<bool> deleteAssetDocument(int assetId, int docId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents/$docId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetService] deleteAssetDocument error: $e');
      return false;
    }
  }
}

