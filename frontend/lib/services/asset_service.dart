import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'sync_service.dart';
import 'transaction_service.dart';

class AssetService {
  static final Map<String, Uint8List> _pictureCache = {};

  String _baseUrl = ApiService.defaultBaseUrl;

  Future<void> _initBaseUrl() async {
    _baseUrl = await ApiService.resolveBaseUrl();
  }

  Future<bool> _trySilentReauth() async {
    try {
      await _initBaseUrl();
      final prefs = await SharedPreferences.getInstance();
      final username = prefs.getString('saved_username')?.trim();
      final password = prefs.getString('saved_password');
      if (username == null || username.isEmpty || password == null || password.isEmpty) {
        return false;
      }
      final resp = await http.post(
        Uri.parse('$_baseUrl/auth/token'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'username': username, 'password': password},
      ).timeout(const Duration(seconds: 20));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final newToken = data['access_token']?.toString();
        if (newToken != null && newToken.isNotEmpty) {
          await prefs.setString('jwt_token', newToken);
          return true;
        }
      }
    } catch (e) {
      debugPrint('[AssetService] Silent reauth error: $e');
    }
    return false;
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

  String? lastDocumentError;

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

  Future<List<Map<String, dynamic>>> listAssetDocuments(int assetId, {bool includeAllVersions = false}) =>
      getAssetDocuments(assetId, includeAllVersions: includeAllVersions);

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
        String detail = 'Create failed (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        debugPrint('[AssetService] createAsset failed: ${res.statusCode} $detail');
        throw Exception(detail);
      }
    } catch (e) {
      debugPrint('[AssetService] createAsset error: $e');
      rethrow;
    }
  }

  // ── Update Physical Asset ──────────────────────────────────────────────────
  Future<Map<String, dynamic>?> updateAsset(int assetId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 20));

      if (res.statusCode == 200) {
        SyncService.notifyDataChanged();
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        String detail = 'Update failed (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        debugPrint('[AssetService] updateAsset failed: $detail');
        throw Exception(detail);
      }
    } catch (e) {
      debugPrint('[AssetService] updateAsset error: $e');
      rethrow;
    }
  }

  // ── Delete / Decommission Asset ────────────────────────────────────────────
  Future<Map<String, dynamic>> deleteAsset(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return {'success': true, 'status': data['status'], 'message': data['message'] ?? 'Asset removed or decommissioned.'};
      } else {
        String detail = 'Delete failed (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        debugPrint('[AssetService] deleteAsset failed: $detail');
        return {'success': false, 'error': detail};
      }
    } catch (e) {
      debugPrint('[AssetService] deleteAsset error: $e');
      return {'success': false, 'error': e.toString()};
    }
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
    lastDocumentError = null;
    try {
      await _initBaseUrl();
      var headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents?include_all_versions=$includeAllVersions');
      var res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 401 && await _trySilentReauth()) {
        headers = await _getHeaders();
        res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      }
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } else {
        String detail = 'Failed to load documents (HTTP ${res.statusCode})';
        try {
          final body = jsonDecode(res.body);
          if (body is Map && body['detail'] != null) detail = body['detail'].toString();
        } catch (_) {}
        lastDocumentError = detail;
        debugPrint('[AssetService] getAssetDocuments failed: ${res.statusCode} $detail');
      }
    } catch (e) {
      lastDocumentError = 'Network error loading documents: $e';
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
    await _initBaseUrl();
    final prefs = await SharedPreferences.getInstance();
    var token = prefs.getString('jwt_token') ?? '';
    final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
    final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');

    Future<http.Response> sendUpload(String activeToken) async {
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents');
      final request = http.MultipartRequest('POST', uri);

      request.headers['Authorization'] = 'Bearer $activeToken';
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

      final streamedResponse = await request.send().timeout(const Duration(seconds: 45));
      return await http.Response.fromStream(streamedResponse);
    }

    var response = await sendUpload(token);
    if (response.statusCode == 401 && await _trySilentReauth()) {
      token = (await SharedPreferences.getInstance()).getString('jwt_token') ?? token;
      response = await sendUpload(token);
    }

    if (response.statusCode == 200 || response.statusCode == 201) {
      SyncService.notifyDataChanged();
      return jsonDecode(response.body) as Map<String, dynamic>;
    }

    String detail = 'Document upload failed (HTTP ${response.statusCode})';
    try {
      final err = jsonDecode(response.body);
      if (err is Map && err['detail'] != null) {
        detail = err['detail'].toString();
      }
    } catch (_) {}
    debugPrint('[AssetService] uploadAssetDocument failed: ${response.statusCode} $detail');
    throw Exception(detail);
  }

  Future<bool> updateAssetDocument(int assetId, int docId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      var headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents/$docId');
      var res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      if (res.statusCode == 401 && await _trySilentReauth()) {
        headers = await _getHeaders();
        res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 15));
      }
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('[AssetService] updateAssetDocument error: $e');
      return false;
    }
  }

  Future<bool> deleteAssetDocument(int assetId, int docId) async {
    try {
      await _initBaseUrl();
      var headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/documents/$docId');
      var res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 401 && await _trySilentReauth()) {
        headers = await _getHeaders();
        res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      }
      if (res.statusCode == 200) {
        SyncService.notifyDataChanged();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[AssetService] deleteAssetDocument error: $e');
      return false;
    }
  }

  Future<Uint8List?> downloadAssetDocument(int assetId, int docId, {bool asAttachment = false}) async {
    try {
      await _initBaseUrl();
      var headers = await _getHeaders();
      final uri = Uri.parse(
        '$_baseUrl/api/v1/assets/$assetId/documents/$docId/download${asAttachment ? '?download=true' : ''}',
      );
      var res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 45));
      if (res.statusCode == 401 && await _trySilentReauth()) {
        headers = await _getHeaders();
        res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 45));
      }
      if (res.statusCode == 200) {
        return res.bodyBytes;
      } else {
        debugPrint('[AssetService] downloadAssetDocument failed: ${res.statusCode}');
      }
    } catch (e) {
      debugPrint('[AssetService] downloadAssetDocument error: $e');
    }
    return null;
  }

  // ── Maintenance Operations ─────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> listMaintenanceRecords({
    int? assetId,
    int? assetTypeId,
    String? statusFilter,
    String? paymentStatus,
    DateTime? fromDate,
    DateTime? toDate,
    String? search,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final params = <String, String>{};
      if (assetId != null) params['asset_id'] = assetId.toString();
      if (assetTypeId != null) params['asset_type_id'] = assetTypeId.toString();
      if (statusFilter != null && statusFilter.isNotEmpty && statusFilter != 'All') {
        params['status_filter'] = statusFilter;
      }
      if (paymentStatus != null && paymentStatus.isNotEmpty && paymentStatus != 'All') {
        params['payment_status'] = paymentStatus;
      }
      if (fromDate != null) {
        params['from_date'] = '${fromDate.year}-${fromDate.month.toString().padLeft(2, '0')}-${fromDate.day.toString().padLeft(2, '0')}';
      }
      if (toDate != null) {
        params['to_date'] = '${toDate.year}-${toDate.month.toString().padLeft(2, '0')}-${toDate.day.toString().padLeft(2, '0')}';
      }
      if (search != null && search.trim().isNotEmpty) params['search'] = search.trim();

      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance').replace(queryParameters: params);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetService] listMaintenanceRecords error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> getMaintenanceDetail(int id) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$id');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] getMaintenanceDetail error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> getAssetMaintenanceConfig(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/asset-config/$assetId');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] getAssetMaintenanceConfig error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> createMaintenanceRecord(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance');
      final res = await http.post(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 25));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        final err = jsonDecode(res.body);
        final detail = err is Map ? err['detail'] ?? res.body : res.body;
        throw Exception(detail.toString());
      }
    } catch (e) {
      debugPrint('[AssetService] createMaintenanceRecord error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> uploadMaintenanceDocument({
    required int maintenanceId,
    required String title,
    required String documentCategory,
    required String fileName,
    required List<int> fileBytes,
    int? requirementId,
    String? documentNumber,
    DateTime? effectiveDate,
    DateTime? expiryDate,
    String? comments,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId/documents');
      final request = http.MultipartRequest('POST', uri);

      request.headers['Authorization'] = headers['Authorization'] ?? '';
      if (headers.containsKey('X-Company-ID')) {
        request.headers['X-Company-ID'] = headers['X-Company-ID']!;
      }

      request.fields['title'] = title;
      request.fields['document_category'] = documentCategory;
      if (requirementId != null) request.fields['requirement_id'] = requirementId.toString();
      if (documentNumber != null) request.fields['document_number'] = documentNumber;
      if (effectiveDate != null) request.fields['effective_date'] = effectiveDate.toIso8601String();
      if (expiryDate != null) request.fields['expiry_date'] = expiryDate.toIso8601String();
      if (comments != null) request.fields['comments'] = comments;

      request.files.add(http.MultipartFile.fromBytes(
        'file',
        fileBytes,
        filename: fileName,
      ));

      final streamedResponse = await request.send().timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse);
      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[AssetService] uploadMaintenanceDocument error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> updateMaintenanceRecord(int maintenanceId, Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId');
      final res = await http.put(uri, headers: headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 25));
      if (res.statusCode == 200) {
        SyncService.notifyDataChanged();
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        String detail = 'Failed to update maintenance (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        debugPrint('[AssetService] updateMaintenanceRecord failed: $detail');
        throw Exception(detail);
      }
    } catch (e) {
      debugPrint('[AssetService] updateMaintenanceRecord error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>> deleteMaintenanceRecord(int maintenanceId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        SyncService.notifyDataChanged();
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return {'success': true, 'status': data['status'], 'message': data['message'] ?? 'Record removed or cancelled.'};
      } else {
        String detail = 'Failed to delete record (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) {
            detail = err['detail'].toString();
          }
        } catch (_) {}
        debugPrint('[AssetService] deleteMaintenanceRecord failed: $detail');
        return {'success': false, 'error': detail};
      }
    } catch (e) {
      debugPrint('[AssetService] deleteMaintenanceRecord error: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Uint8List?> getAssetPictureBytes(
    int assetId, {
    int? imageVersionId,
    bool asDownload = false,
    bool forceRefresh = false,
  }) async {
    final cacheKey = '${assetId}_${imageVersionId ?? 0}';
    if (!asDownload && !forceRefresh && _pictureCache.containsKey(cacheKey)) {
      return _pictureCache[cacheKey];
    }
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse(
        '$_baseUrl/api/v1/assets/$assetId/picture${asDownload ? '?download=true' : ''}',
      );
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        if (!asDownload) {
          if (_pictureCache.length > 80) _pictureCache.clear();
          _pictureCache[cacheKey] = res.bodyBytes;
        }
        return res.bodyBytes;
      }
    } catch (e) {
      debugPrint('[AssetService] getAssetPictureBytes error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> uploadAssetPicture({
    required int assetId,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      headers.remove('Content-Type');
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/picture');
      final request = http.MultipartRequest('POST', uri)..headers.addAll(headers);
      request.files.add(
        http.MultipartFile.fromBytes('file', fileBytes, filename: fileName),
      );
      final streamed = await request.send().timeout(const Duration(seconds: 30));
      final res = await http.Response.fromStream(streamed);
      if (res.statusCode == 200 || res.statusCode == 201) {
        _pictureCache.removeWhere((k, _) => k.startsWith('${assetId}_'));
        SyncService.notifyDataChanged();
        return jsonDecode(res.body) as Map<String, dynamic>;
      } else {
        String detail = 'Picture upload failed (${res.statusCode})';
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map && decoded['detail'] != null) {
            detail = decoded['detail'].toString();
          }
        } catch (_) {}
        throw Exception(detail);
      }
    } catch (e) {
      debugPrint('[AssetService] uploadAssetPicture error: $e');
      rethrow;
    }
  }

  Future<bool> deleteAssetPicture(int assetId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/assets/$assetId/picture');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        _pictureCache.removeWhere((k, _) => k.startsWith('${assetId}_'));
        SyncService.notifyDataChanged();
        return true;
      }
    } catch (e) {
      debugPrint('[AssetService] deleteAssetPicture error: $e');
    }
    return false;
  }
}
