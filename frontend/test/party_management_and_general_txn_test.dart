import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/screens/party_management_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakePartyApiService extends ApiService {
  final List<Map<String, dynamic>> createdMultiTxns = [];

  @override
  Future<List<dynamic>> getEmployees() async => [
        {'id': 11, 'name': 'Ravi Worker', 'wage_type': 'Daily', 'wage_rate': 500.0, 'is_active': true},
      ];

  @override
  Future<List<dynamic>> getVendors() async => [
        {'id': 21, 'name': 'Coconut Husk Supplier'},
      ];

  @override
  Future<List<dynamic>> getClients() async => [
        {'id': 31, 'company_name': 'Export Client X'},
      ];

  @override
  Future<List<Map<String, dynamic>>> getOtherParties({bool includeInactive = false}) async => [
        {'id': 41, 'name': 'Truck Owner Z', 'phone': '9999999999', 'address': 'Pollachi'},
      ];

  @override
  Future<Map<String, dynamic>?> getEntityPeriodBalances(
    String entityType, {
    int? periodId,
    int? companyId,
    String? asOfDate,
  }) async =>
      {'has_period': false, 'items': []};

  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'UPI', 'NEFT'];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async => [];

  @override
  Future<Map<String, dynamic>> createMultiSplitLedgerTransaction(
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    createdMultiTxns.add(payload);
    return {'status': 'success', 'source_record_id': 999};
  }
}

class _FakePartyTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 10000.0, 'active': 1, 'is_default': true},
        {'id': 2, 'name': 'SBI Bank', 'type': 'Bank', 'current_balance': 50000.0, 'active': 1},
      ];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('PartyManagementScreen displays Employees, Vendors, Clients, and Other Parties tabs', (tester) async {
    final fakeApi = _FakePartyApiService();
    final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(
          home: PartyManagementScreen(initialTabIndex: 3),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Party Management'), findsOneWidget);
    expect(find.text('Employees'), findsOneWidget);
    expect(find.text('Vendors'), findsOneWidget);
    expect(find.text('Clients'), findsOneWidget);
    expect(find.text('Other Parties'), findsOneWidget);
    expect(find.text('Truck Owner Z'), findsOneWidget);
  });

  testWidgets('GeneralTransactionScreen supports None/Employee/Vendor/Client/Other Parties linking', (tester) async {
    final fakeApi = _FakePartyApiService();
    final fakeTxn = _FakePartyTxnService();
    final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: GeneralTransactionScreen(apiService: fakeApi, txnService: fakeTxn),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Select party type: Other Parties
    final ptDrop = find.byKey(const Key('gen_party_type_dropdown'));
    await tester.ensureVisible(ptDrop);
    await tester.tap(ptDrop);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other Parties').last);
    await tester.pumpAndSettle();

    // Select Truck Owner Z
    final peDrop = find.byKey(const Key('gen_party_entity_dropdown'));
    await tester.ensureVisible(peDrop);
    await tester.tap(peDrop);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Truck Owner Z').last);
    await tester.pumpAndSettle();

    expect(find.text('Truck Owner Z'), findsWidgets);
  });
}
