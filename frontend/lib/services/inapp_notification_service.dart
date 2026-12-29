import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'local_notification_service.dart';
import 'sync_service.dart';

/// Centralized, real-time Notification Feed state & API wrapper for Trakly.
class InAppNotificationFeed extends ChangeNotifier {
  InAppNotificationFeed._internal();
  static final InAppNotificationFeed instance = InAppNotificationFeed._internal();

  int _unreadCount = 0;
  int? _lastNotifiedId;
  bool _isLoading = false;
  Timer? _pollTimer;
  VoidCallback? _syncListener;
  int? _boundCompanyId;
  String? _boundToken;
  int _activeHosts = 0;

  int get unreadCount => _unreadCount;
  bool get isLoading => _isLoading;

  Future<Map<String, String>> _buildHeaders({int? companyIdOverride}) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';
    final cid = companyIdOverride ?? prefs.getInt('company_id') ?? prefs.getInt('selected_company_id');
    final h = <String, String>{
      'Content-Type': 'application/json',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    if (cid != null && cid > 0) {
      h['X-Company-ID'] = cid.toString();
    }
    return h;
  }

  Future<String> _baseUrl() async {
    final api = ApiService();
    await api.initBaseUrl();
    return api.baseUrl;
  }

  void retainPolling({int? companyId}) {
    _activeHosts++;
    startPolling(companyId: companyId);
  }

  void releasePolling() {
    if (_activeHosts > 0) _activeHosts--;
    if (_activeHosts == 0) {
      _pollTimer?.cancel();
      _pollTimer = null;
      if (_syncListener != null) {
        SyncService.dataChangeNotifier.removeListener(_syncListener!);
      }
    }
  }

  void startPolling({int? companyId}) {
    if (_pollTimer != null && _pollTimer!.isActive && _boundCompanyId == companyId) {
      return;
    }
    _boundCompanyId = companyId;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      refreshUnreadCount(companyId: _boundCompanyId);
    });
    _syncListener ??= () {
      refreshUnreadCount(companyId: _boundCompanyId);
    };
    SyncService.dataChangeNotifier.removeListener(_syncListener!);
    SyncService.dataChangeNotifier.addListener(_syncListener!);
    refreshUnreadCount(companyId: companyId);
  }

  void stopPolling() {
    _activeHosts = 0;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    _unreadCount = 0;
    _lastNotifiedId = null;
    _boundToken = null;
    LocalNotificationService.instance.resetForAccountSwitch();
    notifyListeners();
  }

  Future<void> refreshUnreadCount({int? companyId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tok = prefs.getString('jwt_token') ?? '';
      if (tok.isEmpty) return;
      if (_boundToken != null && _boundToken != tok) {
        _lastNotifiedId = null;
        await LocalNotificationService.instance.resetForAccountSwitch();
      }
      _boundToken = tok;

      final base = await _baseUrl();
      final headers = await _buildHeaders(companyIdOverride: companyId);
      final q = <String, String>{};
      if (companyId != null && companyId > 0) q['company_id'] = companyId.toString();
      final uri = Uri.parse('$base/api/v1/inapp-notifications/unread-count')
          .replace(queryParameters: q.isEmpty ? null : q);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final cnt = (data['unread_count'] as num?)?.toInt() ?? 0;
        final latestId = (data['latest_id'] as num?)?.toInt();
        final latestTitle = data['latest_title']?.toString() ?? '';
        final latestMsg = data['latest_message']?.toString() ?? '';
        final latestType = (data['latest_type'] ?? '').toString().toLowerCase();

        final bool changed = cnt != _unreadCount;
        _unreadCount = cnt;

        final skipWebAppUpdate = kIsWeb && latestType == 'app_update';
        if (!skipWebAppUpdate &&
            latestId != null &&
            _lastNotifiedId != null &&
            latestId > _lastNotifiedId! &&
            latestTitle.isNotEmpty) {
          final activeCid = companyId ?? prefs.getInt('company_id') ?? 0;
          await LocalNotificationService.instance.dispatchIfNew(
            notificationId: latestId,
            title: latestTitle,
            body: latestMsg,
            scopeKey: 'c$activeCid',
            payload: {
              'id': latestId,
              'notification_type': data['latest_type'],
              'module': data['latest_module'],
              'target_route': data['latest_target_route'],
              'entity_id': data['latest_entity_id'],
              'entity_type': data['latest_entity_type'],
              'company_id': data['latest_company_id'],
              'required_permission': data['latest_required_permission'],
              'target_params': data['latest_target_params'],
              'title': latestTitle,
              'message': latestMsg,
            },
          );
        }
        if (latestId != null) {
          _lastNotifiedId = latestId;
        }
        if (changed) notifyListeners();
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> fetchNotifications({
    int page = 1,
    int pageSize = 25,
    int? companyId,
    String? module,
    String? notificationType,
    int? actorUserId,
    String? fromDate,
    String? toDate,
    bool? isRead,
    String? search,
    bool syncExpiries = false,
  }) async {
    _isLoading = page == 1;
    notifyListeners();
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders();
      final params = <String, String>{
        'page': page.toString(),
        'page_size': pageSize.toString(),
        if (syncExpiries) 'sync_expiries': 'true',
        if (companyId != null && companyId > 0) 'company_id': companyId.toString(),
        if (module != null && module.isNotEmpty && module != 'ALL') 'module': module,
        if (notificationType != null && notificationType.isNotEmpty && notificationType != 'ALL')
          'notification_type': notificationType,
        if (actorUserId != null && actorUserId > 0) 'actor_user_id': actorUserId.toString(),
        if (fromDate != null && fromDate.isNotEmpty) 'from_date': fromDate,
        if (toDate != null && toDate.isNotEmpty) 'to_date': toDate,
        if (isRead != null) 'is_read': isRead ? 'true' : 'false',
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      };
      final uri = Uri.parse('$base/api/v1/inapp-notifications').replace(queryParameters: params);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        _unreadCount = (decoded['unread_count'] as num?)?.toInt() ?? _unreadCount;
        return decoded;
      }
      throw Exception('Failed to load notifications (${res.statusCode})');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> markRead(int notificationId, {bool read = true}) async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders();
      final uri = Uri.parse('$base/api/v1/inapp-notifications/$notificationId/read')
          .replace(queryParameters: {'read': read ? 'true' : 'false'});
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        _unreadCount = read
            ? (_unreadCount > 0 ? _unreadCount - 1 : 0)
            : _unreadCount + 1;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> markAllRead() async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders();
      final uri = Uri.parse('$base/api/v1/inapp-notifications/read-all');
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        _unreadCount = 0;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<bool> deleteNotification(int notificationId) async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders();
      final uri = Uri.parse('$base/api/v1/inapp-notifications/$notificationId');
      final res = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        await refreshUnreadCount(companyId: _boundCompanyId);
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<int> syncAssetExpiriesNow({int? companyId}) async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders(companyIdOverride: companyId);
      final uri = Uri.parse('$base/api/v1/inapp-notifications/sync-expiries').replace(
        queryParameters: companyId != null ? {'company_id': companyId.toString()} : null,
      );
      final res = await http.post(uri, headers: headers).timeout(const Duration(seconds: 25));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        await refreshUnreadCount(companyId: _boundCompanyId);
        return (decoded['created_count'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    return 0;
  }

  Future<List<int>> getExpiryReminderIntervals({int? companyId}) async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders(companyIdOverride: companyId);
      final uri = Uri.parse('$base/api/v1/inapp-notifications/expiry-intervals');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final raw = data['intervals'] as List<dynamic>? ?? [30, 15, 7, 1];
        return raw.map((e) => (e as num).toInt()).toList();
      }
    } catch (_) {}
    return [30, 15, 7, 1];
  }

  Future<bool> saveExpiryReminderIntervals(List<int> intervals, {int? companyId}) async {
    try {
      final base = await _baseUrl();
      final headers = await _buildHeaders(companyIdOverride: companyId);
      final uri = Uri.parse('$base/api/v1/inapp-notifications/expiry-intervals');
      final res = await http
          .put(uri, headers: headers, body: jsonEncode({'intervals': intervals}))
          .timeout(const Duration(seconds: 12));
      return res.statusCode == 200;
    } catch (_) {}
    return false;
  }
}
