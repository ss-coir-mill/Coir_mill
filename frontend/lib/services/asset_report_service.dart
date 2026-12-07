import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AssetReportService {
  static http.Client? _testClient;

  @visibleForTesting
  static void setClientForTesting(http.Client? client) {
    _testClient = client;
  }

  Future<http.Response> _get(Uri uri, Map<String, String> headers) {
    if (_testClient != null) {
      return _testClient!.get(uri, headers: headers).timeout(const Duration(seconds: 15));
    }
    return http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
  }

  String _baseUrl = 'https://coir-mill.onrender.com';

  Future<void> _initBaseUrl() async {
    const envApiUrl = String.fromEnvironment('API_URL');
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('custom_base_url');
    if (stored != null &&
        stored.trim().isNotEmpty &&
        !stored.contains('veininfotech.com') &&
        !stored.contains('127.0.0.1') &&
        !stored.contains('localhost')) {
      _baseUrl = stored.trim();
    } else {
      _baseUrl = envApiUrl.isNotEmpty ? envApiUrl : 'https://coir-mill.onrender.com';
      await prefs.setString('custom_base_url', _baseUrl);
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

  // ── Asset Register Report ──────────────────────────────────────────────────
  Future<Map<String, dynamic>?> getAssetRegisterReport({
    String? category,
    String? statusFilter,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();

      final params = <String, String>{};
      if (category != null && category.isNotEmpty) params['category'] = category;
      if (statusFilter != null && statusFilter.isNotEmpty) params['status_filter'] = statusFilter;

      final uri = Uri.parse('$_baseUrl/api/v1/asset-reports/register').replace(queryParameters: params);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      }
    } catch (e) {
      debugPrint('[AssetReportService] getAssetRegisterReport error: $e');
    }
    return null;
  }

  // ── Total Cost of Ownership (TCO) ──────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getTCOReport({int limit = 50}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-reports/tco?limit=$limit');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetReportService] getTCOReport error: $e');
    }
    return [];
  }

  // ── Maintenance & Statutory Reminders ──────────────────────────────────────
  Future<List<Map<String, dynamic>>> getReminders({int daysAhead = 30}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-reports/reminders?days_ahead=$daysAhead');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetReportService] getReminders error: $e');
    }
    return [];
  }

  // ── Multi-Stage Document Expiry Pipeline ──────────────────────────────────
  Future<Map<String, dynamic>?> getDocumentExpiries({String? stage}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final params = <String, String>{};
      if (stage != null && stage.isNotEmpty) params['stage'] = stage;

      final uri = Uri.parse('$_baseUrl/api/v1/asset-reports/document-expiries').replace(queryParameters: params.isNotEmpty ? params : null);
      final res = await _get(uri, headers);

      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      }
    } catch (e) {
      debugPrint('[AssetReportService] getDocumentExpiries error: $e');
    }
    return null;
  }

  // ── Unified Expiry Notifications (Documents & Custom/Default Date Fields) ─
  Future<Map<String, dynamic>?> getExpiryNotifications({
    int maxDaysAhead = 31,
    String? milestone,
    String? referenceDate,
    bool exactOnly = false,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final params = <String, String>{
        'max_days_ahead': maxDaysAhead.toString(),
      };
      if (milestone != null && milestone.isNotEmpty) params['milestone'] = milestone;
      if (referenceDate != null && referenceDate.isNotEmpty) params['reference_date'] = referenceDate;
      if (exactOnly) params['exact_only'] = 'true';

      final uri = Uri.parse('$_baseUrl/api/v1/asset-reports/expiry-notifications').replace(queryParameters: params);
      final res = await _get(uri, headers);

      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      }
    } catch (e) {
      debugPrint('[AssetReportService] getExpiryNotifications error: $e');
    }
    return null;
  }

  // ── CSV Export URL ─────────────────────────────────────────────────────────
  Future<String> getCsvExportUrl() async {
    await _initBaseUrl();
    return '$_baseUrl/api/v1/asset-reports/export/csv';
  }
}

