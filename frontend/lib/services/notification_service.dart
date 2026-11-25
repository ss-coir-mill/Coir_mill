import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class NotificationService {
  String _baseUrl = 'https://coir-mill.onrender.com';

  Future<void> _initBaseUrl() async {
    const envApiUrl = String.fromEnvironment('API_URL');
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == 'localhost' || host == '127.0.0.1') {
        _baseUrl = envApiUrl.isNotEmpty ? envApiUrl : 'http://127.0.0.1:8000';
        return;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('custom_base_url');
    if (stored != null &&
        stored.trim().isNotEmpty &&
        !stored.contains('veininfotech.com') &&
        (kIsWeb || (!stored.contains('127.0.0.1') && !stored.contains('localhost')))) {
      _baseUrl = stored.trim();
    } else {
      _baseUrl = envApiUrl.isNotEmpty ? envApiUrl : 'https://coir-mill.onrender.com';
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

  // ── Provider Dashboard ──────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> getDashboard() async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/dashboard');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[NotificationService] getDashboard error: $e');
    }
    return null;
  }

  // ── Provider CRUD & Lifecycle ───────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getProviders({String? channel}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      String url = '$_baseUrl/api/v1/system/notifications/providers';
      if (channel != null && channel.isNotEmpty) {
        url += '?channel=$channel';
      }
      final res = await http.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['providers'] is List) {
          return List<Map<String, dynamic>>.from(data['providers']);
        }
      }
    } catch (e) {
      debugPrint('[NotificationService] getProviders error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>> createProvider(Map<String, dynamic> data) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers');
    final res = await http.post(uri, headers: headers, body: jsonEncode(data)).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to create notification provider');
  }

  Future<Map<String, dynamic>> updateProvider(int id, Map<String, dynamic> data) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers/$id');
    final res = await http.put(uri, headers: headers, body: jsonEncode(data)).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to update notification provider');
  }

  Future<Map<String, dynamic>> activateProvider(int id) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers/$id/activate');
    final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to activate notification provider');
  }

  Future<Map<String, dynamic>> deactivateProvider(int id) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers/$id/deactivate');
    final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to deactivate notification provider');
  }

  Future<Map<String, dynamic>> reactivateProvider(int id) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers/$id/reactivate');
    final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to reactivate notification provider');
  }

  Future<Map<String, dynamic>> deleteProvider(int id, String confirmationCode) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/providers/$id?confirmation_code=$confirmationCode');
    final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Failed to delete notification provider');
  }

  // ── Health Monitoring ───────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> manualHealthCheck({int? providerId}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      String url = '$_baseUrl/api/v1/system/notifications/providers/health-check';
      if (providerId != null) {
        url += '?provider_id=$providerId';
      }
      final res = await http.post(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[NotificationService] manualHealthCheck error: $e');
    }
    return null;
  }

  // ── Failed Notifications & Manual Recovery ──────────────────────────────────
  Future<Map<String, dynamic>?> getFailedNotifications({
    String? channel,
    String? failureStatus,
    String? category,
    String? recipient,
    String? failureReason,
    int page = 1,
    int pageSize = 25,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final queryParams = <String, String>{
        'page': page.toString(),
        'page_size': pageSize.toString(),
      };
      if (channel != null && channel.isNotEmpty) queryParams['channel'] = channel;
      if (failureStatus != null && failureStatus.isNotEmpty) queryParams['failure_status'] = failureStatus;
      if (category != null && category.isNotEmpty) queryParams['category'] = category;
      if (recipient != null && recipient.isNotEmpty) queryParams['recipient'] = recipient;
      if (failureReason != null && failureReason.isNotEmpty) queryParams['failure_reason'] = failureReason;

      final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/failed').replace(queryParameters: queryParams);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[NotificationService] getFailedNotifications error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> getNotificationDetails(int id) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/$id/details');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[NotificationService] getNotificationDetails error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>> manualResendNotification(int id) async {
    await _initBaseUrl();
    final headers = await _getHeaders();
    final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/$id/resend');
    final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = jsonDecode(res.body);
    if (res.statusCode == 200) {
      return body as Map<String, dynamic>;
    }
    throw Exception(body['detail'] ?? 'Manual resend failed');
  }

  // ── Provider Configuration Audits ───────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getProviderAudits({int limit = 50}) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/system/notifications/audits?limit=$limit');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['audits'] is List) {
          return List<Map<String, dynamic>>.from(data['audits']);
        }
      }
    } catch (e) {
      debugPrint('[NotificationService] getProviderAudits error: $e');
    }
    return [];
  }
}

