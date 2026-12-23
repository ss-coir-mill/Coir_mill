import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'transaction_service.dart';
import 'sync_service.dart';

class AssetMaintenanceService {
  String _baseUrl = 'https://coir-mill.onrender.com';
  final TransactionService _txnService = TransactionService();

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
    } catch (_) {}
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

  // ── Query Maintenance Hub Records ──────────────────────────────────────────
  Future<List<Map<String, dynamic>>> getMaintenanceRecords({
    int? assetId,
    String? statusFilter,
    String? paymentStatus,
    String? search,
  }) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();

      final params = <String, String>{};
      if (assetId != null) params['asset_id'] = assetId.toString();
      if (statusFilter != null && statusFilter.isNotEmpty) params['status_filter'] = statusFilter;
      if (paymentStatus != null && paymentStatus.isNotEmpty) params['payment_status'] = paymentStatus;
      if (search != null && search.trim().isNotEmpty) params['search'] = search.trim();

      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance').replace(queryParameters: params);
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final List<dynamic> data = jsonDecode(res.body);
        return data.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[AssetMaintenanceService] getMaintenanceRecords error: $e');
    }
    return [];
  }

  // ── Get Maintenance Record Details (Particulars + Payments) ─────────────────
  Future<Map<String, dynamic>?> getMaintenanceDetail(int maintenanceId) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId');
      final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      }
    } catch (e) {
      debugPrint('[AssetMaintenanceService] getMaintenanceDetail error: $e');
    }
    return null;
  }

  // ── Log Maintenance Event with Particulars & Initial Payment (Decision 20) ─
  Future<Map<String, dynamic>> createMaintenanceRecord(Map<String, dynamic> payload) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance');
      final res = await http.post(
        uri,
        headers: headers,
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 20));

      if (res.statusCode == 201) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        // Phase 7: Post initial payment voucher to Central Transaction Ledger if present
        final payments = data['payments'] as List<dynamic>?;
        if (payments != null && payments.isNotEmpty) {
          for (final pv in payments) {
            await _syncVoucherToCentralLedger(
              maintenanceId: data['id'] as int,
              maintenanceCode: data['maintenance_code']?.toString() ?? 'MNT',
              voucher: Map<String, dynamic>.from(pv as Map),
            );
          }
        }
        return {'success': true, 'data': data};
      } else {
        final err = jsonDecode(res.body);
        return {'success': false, 'error': err['detail'] ?? 'Failed to log maintenance event'};
      }
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  // ── Record Payment Voucher (Advance, Part Payment, Settlement, Refund) ─────
  Future<Map<String, dynamic>> recordPayment(int maintenanceId, Map<String, dynamic> paymentData) async {
    try {
      await _initBaseUrl();
      final headers = await _getHeaders();
      final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId/payments');
      final res = await http.post(
        uri,
        headers: headers,
        body: jsonEncode(paymentData),
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200 || res.statusCode == 201) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        // Phase 7: Post new payment voucher to Central Transaction Ledger (Decision 20)
        String? ledgerError;
        final payments = data['payments'] as List<dynamic>?;
        if (payments != null && payments.isNotEmpty) {
          final latestVoucher = Map<String, dynamic>.from(payments.last as Map);
          ledgerError = await _syncVoucherToCentralLedger(
            maintenanceId: maintenanceId,
            maintenanceCode: data['maintenance_code']?.toString() ?? 'MNT',
            voucher: latestVoucher,
          );
        }
        SyncService.notifyDataChanged();
        return {'success': true, 'data': data, if (ledgerError != null) 'ledgerWarning': ledgerError};
      } else {
        String detail = 'Failed to record payment voucher (${res.statusCode})';
        try {
          final err = jsonDecode(res.body);
          if (err is Map && err['detail'] != null) detail = err['detail'].toString();
        } catch (_) {}
        return {'success': false, 'error': detail};
      }
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  // ── Phase 7: Post Voucher to Central Transaction Ledger ────────────────────
  Future<String?> _syncVoucherToCentralLedger({
    required int maintenanceId,
    required String maintenanceCode,
    required Map<String, dynamic> voucher,
  }) async {
    try {
      final double amount = (voucher['amount'] as num?)?.toDouble() ?? 0.0;
      if (amount <= 0) return null;

      final String paymentType = voucher['payment_type']?.toString() ?? 'Part Payment';
      final bool isRefund = paymentType.toLowerCase() == 'refund';
      final String txnType = isRefund ? 'Credit' : 'Debit';
      final String paymentAccount = voucher['payment_account']?.toString() ?? 'Cash';
      final int? voucherId = voucher['id'] is int ? voucher['id'] as int : int.tryParse(voucher['id']?.toString() ?? '');
      if (voucherId == null) return 'Missing voucher ID for ledger sync.';
      final String dateStr = voucher['payment_date'] != null
          ? voucher['payment_date'].toString().split('T')[0]
          : DateTime.now().toIso8601String().split('T')[0];

      await _txnService.saveTransaction(
        txnDate: dateStr,
        txnType: txnType,
        module: 'Asset',
        category: 'Asset Maintenance',
        subcategory: paymentType,
        detail: 'Maintenance Voucher: ${voucher['voucher_number'] ?? 'V-$voucherId'}',
        amount: amount,
        paymentAccount: paymentAccount,
        relatedRecordId: maintenanceId,
        sourceModule: 'ASSET_MAINTENANCE',
        sourceSection: 'MAINTENANCE_VOUCHER',
        sourceRecordId: voucherId,
        sourceTransactionType: paymentType,
        reference: voucher['reference_number']?.toString(),
        description: 'Asset Maintenance ${isRefund ? "Refund" : "Payment"} - $maintenanceCode - $paymentType',
      );
      debugPrint('[AssetMaintenanceService] Synced voucher $voucherId to Central Ledger.');
      return null;
    } catch (e) {
      debugPrint('[AssetMaintenanceService] Central ledger post error: $e');
      return e.toString().replaceAll('Exception:', '').trim();
    }
  }

  // ── Upload Attached Document / Bill (Decision 34 MySQL LONGBLOB) ───────────
  Future<Map<String, dynamic>> uploadDocument({
    required int maintenanceId,
    required String title,
    required String documentCategory,
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    try {
      await _initBaseUrl();
      final prefs = await SharedPreferences.getInstance();
      var token = prefs.getString('jwt_token') ?? '';
      final rawCompId = prefs.get('company_id') ?? prefs.get('selected_company_id');
      final companyId = rawCompId is int ? rawCompId : int.tryParse(rawCompId?.toString() ?? '');

      Future<http.Response> sendReq(String activeToken) async {
        final uri = Uri.parse('$_baseUrl/api/v1/asset-maintenance/$maintenanceId/documents');
        final request = http.MultipartRequest('POST', uri);
        request.headers['Authorization'] = 'Bearer $activeToken';
        if (companyId != null && companyId > 0) {
          request.headers['X-Company-ID'] = companyId.toString();
        }
        request.fields['title'] = title;
        request.fields['document_category'] = documentCategory;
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

      var res = await sendReq(token);
      if (res.statusCode == 401 && await _trySilentReauth()) {
        token = (await SharedPreferences.getInstance()).getString('jwt_token') ?? token;
        res = await sendReq(token);
      }

      if (res.statusCode == 201 || res.statusCode == 200) {
        SyncService.notifyDataChanged();
        return {'success': true, 'data': jsonDecode(res.body)};
      } else {
        final err = jsonDecode(res.body);
        return {'success': false, 'error': err['detail'] ?? 'Document upload failed'};
      }
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Uint8List?> downloadDocumentBytes(int docId, {bool asAttachment = false}) async {
    try {
      await _initBaseUrl();
      var headers = await _getHeaders();
      final uri = Uri.parse(
        '$_baseUrl/api/v1/asset-maintenance/documents/$docId/download${asAttachment ? '?download=true' : ''}',
      );
      var res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 45));
      if (res.statusCode == 401 && await _trySilentReauth()) {
        headers = await _getHeaders();
        res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 45));
      }
      if (res.statusCode == 200) {
        return res.bodyBytes;
      }
    } catch (e) {
      debugPrint('[AssetMaintenanceService] downloadDocumentBytes error: $e');
    }
    return null;
  }

  // ── Get Document Download URL ──────────────────────────────────────────────
  Future<String> getDocumentDownloadUrl(int docId) async {
    await _initBaseUrl();
    return '$_baseUrl/api/v1/asset-maintenance/documents/$docId/download';
  }
}
