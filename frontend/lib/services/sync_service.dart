import 'dart:convert';
import 'package:http/http.dart' as http;
import 'database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SyncService {
  static const String defaultBaseUrl = 'https://am.veininfotech.com';

  Future<String> _getBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('custom_base_url') ?? defaultBaseUrl;
  }

  final DatabaseHelper _db = DatabaseHelper();
  
  Future<String?> _getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }

  Future<int?> _getCompanyId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('company_id') ?? 1; // Defaulting to legacy company 1
  }

  Future<Map<String, String>> _getHeaders() async {
    final token = await _getToken();
    final companyId = await _getCompanyId();
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      'X-Company-ID': companyId.toString(),
    };
  }

  Future<bool> syncDailyLedger() async {
    try {
      final baseUrl = await _getBaseUrl();
      final headers = await _getHeaders();
      
      // Sync Accounts
      final rawAccounts = await _db.queryAll('accounts');
      final accounts = rawAccounts.map((a) => {...a, 'offline_id': 'mob_acc_${a["id"]}'}).toList();
      if (accounts.isNotEmpty) {
        final response = await http.post(
          Uri.parse('$baseUrl/ledger/accounts'),
          headers: headers,
          body: jsonEncode(accounts),
        );
        if (response.statusCode != 200) {
          print("Failed to sync accounts: ${response.body}");
          return false;
        }
      }

      // Sync Transactions
      final rawTxns = await _db.queryAll('transactions');
      final transactions = rawTxns.map((t) => {...t, 'offline_id': 'mob_txn_${t["id"]}'}).toList();
      if (transactions.isNotEmpty) {
        final response = await http.post(
          Uri.parse('$baseUrl/ledger/transactions'),
          headers: headers,
          body: jsonEncode(transactions),
        );
        if (response.statusCode != 200) {
          print("Failed to sync transactions: ${response.body}");
          return false;
        }
      }

      // Sync Inventory Ledger
      final inventory = await _db.queryAll('inventory_ledger');
      if (inventory.isNotEmpty) {
        // Assume we have an endpoint for this too
        // await http.post(...)
      }

      print("Daily Ledger synced to cloud successfully!");
      return true;
    } catch (e) {
      print("Sync error: $e");
      return false;
    }
  }

  // A generic full database sync could be orchestrated here
  Future<bool> syncAll() async {
    await syncDailyLedger();
    // Add sync methods for employees, invoices, products, etc.
    return true;
  }
}


