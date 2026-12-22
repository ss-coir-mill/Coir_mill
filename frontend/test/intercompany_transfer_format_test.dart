import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/intercompany_transfer_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _FakeIctApiService extends ApiService {
  Map<String, dynamic>? lastTransferPayload;

  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'UPI', 'NEFT', 'Bank Transfer'];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({String? category, String? status}) async => const [];

  @override
  Future<Map<String, dynamic>> getIntercompanyTransferTargets() async => {
        'organization_id': 1,
        'source_company_id': 1,
        'source_company_name': 'Alpha Coir Mill',
        'companies': [
          {
            'id': 2,
            'name': 'Beta Export Co',
            'code': 'BEC',
            'payment_accounts': [
              {'id': 201, 'name': 'Beta SBI Bank', 'type': 'Bank', 'is_default': true},
            ],
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> createIntercompanyTransfer({
    required int targetCompanyId,
    int? sourceAccountId,
    String? sourceAccountName,
    List<Map<String, dynamic>>? sourceSplits,
    int? targetAccountId,
    String? targetAccountName,
    String? targetPaymentMode,
    List<Map<String, dynamic>>? targetSplits,
    required double amount,
    String? txnDate,
    String? paymentMode,
    String? reference,
    String? notes,
  }) async {
    lastTransferPayload = {
      'target_company_id': targetCompanyId,
      'source_account_id': sourceAccountId,
      'source_account_name': sourceAccountName,
      'source_splits': sourceSplits,
      'target_account_id': targetAccountId,
      'target_account_name': targetAccountName,
      'target_payment_mode': targetPaymentMode,
      'target_splits': targetSplits,
      'amount': amount,
      'txn_date': txnDate,
      'payment_mode': paymentMode,
      'reference': reference,
      'notes': notes,
    };
    return {
      'status': 'completed',
      'target_company_name': 'Beta Export Co',
      'target_account_name': targetAccountName,
      'transfer_ref': 'ICT-TEST-001',
      'source_new_balance': 45000.0,
    };
  }
}

class _FakeIctTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {
          'id': 101,
          'company_id': 1,
          'name': 'Alpha HDFC Bank',
          'type': 'Bank',
          'current_balance': 50000.0,
          'active': 1,
          'is_default': true,
        },
        {
          'id': 102,
          'company_id': 1,
          'name': 'Petty Cash',
          'type': 'Cash',
          'current_balance': 8000.0,
          'active': 1,
          'is_default': false,
        },
      ];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Transaction Between Companies displays Transfer Date -> Total Amount -> From -> To order with Payment Mode on both sides',
      (tester) async {
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';
    final fakeApi = _FakeIctApiService();
    final fakeTxn = _FakeIctTxnService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: IntercompanyTransferScreen(apiService: fakeApi, txnService: fakeTxn),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    final dateFinder = find.byKey(const Key('ict_transfer_date_field'));
    final amtFinder = find.byKey(const Key('ict_total_amount_field'));
    final fromFinder = find.text('From : Alpha Coir Mill');
    final srcDetailsFinder = find.text('Payment details');
    final toFinder = find.text('To : Beta Export Co');
    final tgtDetailsFinder = find.text('Payment Details');

    expect(dateFinder, findsOneWidget);
    expect(amtFinder, findsOneWidget);
    expect(fromFinder, findsOneWidget);
    expect(srcDetailsFinder, findsOneWidget);
    expect(toFinder, findsOneWidget);
    expect(tgtDetailsFinder, findsOneWidget);

    // Verify top-to-bottom section ordering requested by user
    final yDate = tester.getTopLeft(dateFinder).dy;
    final yAmt = tester.getTopLeft(amtFinder).dy;
    final yFrom = tester.getTopLeft(fromFinder).dy;
    final ySrcDet = tester.getTopLeft(srcDetailsFinder).dy;
    final yTo = tester.getTopLeft(toFinder).dy;
    final yTgtDet = tester.getTopLeft(tgtDetailsFinder).dy;

    expect(yDate < yAmt, isTrue);
    expect(yAmt < yFrom, isTrue);
    expect(yFrom < ySrcDet, isTrue);
    expect(ySrcDet < yTo, isTrue);
    expect(yTo < yTgtDet, isTrue);

    // Payment Mode dropdowns exist on BOTH From and To payment details
    final srcModeFinder = find.byKey(const Key('ict_src_splits_mode_0'));
    final tgtModeFinder = find.byKey(const Key('ict_tgt_splits_mode_0'));
    expect(srcModeFinder, findsOneWidget);
    expect(tgtModeFinder, findsOneWidget);

    // Enter amount and pick distinct Payment Modes for From & To
    await tester.enterText(amtFinder, '5000');
    await tester.pumpAndSettle();

    await tester.ensureVisible(srcModeFinder);
    await tester.tap(srcModeFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UPI').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(tgtModeFinder);
    await tester.tap(tgtModeFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('NEFT').last);
    await tester.pumpAndSettle();

    final submitBtn = find.text('Send Amount & Update Both Ledgers');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(fakeApi.lastTransferPayload, isNotNull);
    expect(fakeApi.lastTransferPayload!['amount'], 5000.0);
    expect(fakeApi.lastTransferPayload!['payment_mode'], 'UPI');
    expect(fakeApi.lastTransferPayload!['target_payment_mode'], 'NEFT');
    expect((fakeApi.lastTransferPayload!['source_splits'] as List).first['payment_mode'], 'UPI');
    expect((fakeApi.lastTransferPayload!['target_splits'] as List).first['payment_mode'], 'NEFT');
  });
}
