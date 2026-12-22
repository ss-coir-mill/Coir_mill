import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/widgets/employee_advance_dialog.dart';
import 'package:frontend/widgets/invoice_payment_dialog.dart';
import 'package:frontend/widgets/payment_splits_editor.dart';

class _FakeMultiPayApiService extends ApiService {
  int? lastAdvanceEmpId;
  double? lastAdvanceAmount;
  List<Map<String, dynamic>>? lastAdvanceSplits;

  int? lastGstInvId;
  Map<String, dynamic>? lastGstPayload;

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {'id': 1, 'name': 'Cash Drawer', 'account_type': 'Cash', 'current_balance': 50000.0},
        {'id': 2, 'name': 'SBI Current', 'account_type': 'Bank', 'current_balance': 100000.0},
      ];
    }
    if (category == 'Payment Mode') {
      return [
        {'id': 1, 'name': 'Cash'},
        {'id': 2, 'name': 'UPI'},
        {'id': 3, 'name': 'Bank Transfer'},
      ];
    }
    return [];
  }

  @override
  Future<List<dynamic>> getEmployees({bool includeInactive = false}) async => [
        {'id': 12, 'name': 'Murugan', 'wage_type': 'Daily', 'wage_rate': 500.0, 'is_active': true},
      ];

  @override
  Future<double> getEmployeeAdvanceBalance(int empId) async => 0.0;

  @override
  Future<bool> addEmployeeAdvance(
    int employeeId,
    double amount,
    String date, {
    String paymentAccount = 'Cash',
    String paymentAccountType = 'Cash',
    int? accountId,
    String? referenceNumber,
    String? remarks,
    List<Map<String, dynamic>>? paymentSplits,
  }) async {
    lastAdvanceEmpId = employeeId;
    lastAdvanceAmount = amount;
    lastAdvanceSplits = paymentSplits;
    return true;
  }

  @override
  Future<Map<String, dynamic>> recordGstInvoicePayment(
    int invoiceId,
    Map<String, dynamic> payload, {
    String? idempotencyKey,
  }) async {
    lastGstInvId = invoiceId;
    lastGstPayload = Map<String, dynamic>.from(payload);
    return {'id': invoiceId, 'status': 'Paid', 'balance_amount': 0.0};
  }
}

void main() {
  group('PaymentSplitsHelper & Payroll Carry-Forward Unit Tests', () {
    test('PaymentSplitsHelper computes exact totals, validates mismatches, and formats detail splits', () {
      final rows = [
        PaymentSplitEntry(
          paymentAccountId: 1,
          paymentAccountName: 'Cash Account',
          paymentMode: 'Cash',
          initialAmount: '1000.00',
        ),
        PaymentSplitEntry(
          paymentAccountId: 2,
          paymentAccountName: 'SBI Bank',
          paymentMode: 'Bank Transfer',
          initialAmount: '2000.00',
        ),
        PaymentSplitEntry(
          paymentAccountId: 3,
          paymentAccountName: 'HDFC Bank',
          paymentMode: 'NEFT',
          initialAmount: '5000.00',
        ),
      ];

      expect(PaymentSplitsHelper.totalAmount(rows), 8000.0);
      expect(PaymentSplitsHelper.validate(rows, expectedTotal: 8000.0), isNull);
      expect(PaymentSplitsHelper.validate(rows, expectedTotal: 7500.0), isNotNull);

      final payload = PaymentSplitsHelper.toPayloadList(rows);
      expect(payload.length, 3);
      expect(payload[0]['payment_account_id'], 1);
      expect(payload[2]['amount'], 5000.0);

      final detailJson = jsonEncode({'payment_splits': payload});
      final parsed = PaymentSplitsHelper.parseSplitsFromDetail(detailJson);
      expect(parsed.length, 3);
      final summary = PaymentSplitsHelper.formatSplitSummaryFromDetail(detailJson);
      expect(summary, contains('Cash Account'));
      expect(summary, contains('HDFC Bank'));

      for (final r in rows) {
        r.dispose();
      }
    });

    test('CalculationService.resolvePayrollDisplayTotals preserves separated current gross & previous balance', () {
      final res = CalculationService.resolvePayrollDisplayTotals({
        'gross_salary': 9000.0,
        'current_period_gross_salary': 5000.0,
        'previous_balance': 4000.0,
        'permission_deduction': 0.0,
        'advance_deduction': 0.0,
        'paid_amount': 5500.0,
        'balance': 3500.0,
        'calculation_breakdown': {
          'current_period_gross_salary': 5000.0,
          'previous_balance': 4000.0,
        },
      });

      expect(res['current_period_gross_salary'], 5000.0);
      expect(res['previous_balance'], 4000.0);
      expect(res['pre_deduction_gross'], 9000.0);
      expect(res['final_net_salary'], 9000.0);
    });
  });

  group('Multi-Payment UI Widget Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('PaymentSplitsEditor adds, sums, and removes split rows cleanly', (tester) async {
      final accounts = [
        {'id': 1, 'name': 'Cash Drawer', 'current_balance': 10000.0},
        {'id': 2, 'name': 'SBI Current', 'current_balance': 25000.0},
      ];
      final entries = <PaymentSplitEntry>[
        PaymentSplitEntry(
          paymentAccountId: 1,
          paymentAccountName: 'Cash Drawer',
          paymentMode: 'Cash',
          initialAmount: '1000',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return SingleChildScrollView(
                  child: PaymentSplitsEditor(
                    keyPrefix: 'test_splits',
                    entries: entries,
                    accounts: accounts,
                    paymentModes: const ['Cash', 'UPI'],
                    expectedTotal: 3000.0,
                    onAddRow: () => setState(() => entries.add(PaymentSplitEntry(paymentMode: 'UPI'))),
                    onRemoveRow: (i) => setState(() => entries.removeAt(i).dispose()),
                    onChanged: () => setState(() {}),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('test_splits_add_btn')));
      await tester.pumpAndSettle();
      expect(entries.length, 2);
      expect(find.byKey(const Key('test_splits_mode_0')), findsOneWidget);
      expect(find.byKey(const Key('test_splits_mode_1')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('test_splits_amt_1')), '2000');
      await tester.pumpAndSettle();
      expect(PaymentSplitsHelper.totalAmount(entries), 3000.0);
      expect(find.byKey(const Key('test_splits_del_1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('test_splits_del_1')));
      await tester.pumpAndSettle();
      expect(entries.length, 1);

      for (final e in entries) {
        e.dispose();
      }
    });

    testWidgets('EmployeeAdvanceDialog submits multi-account splits payload', (tester) async {
      final api = _FakeMultiPayApiService();
      final companyProvider = CompanyProvider()..userGlobalRole = 'SuperAdmin';
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: EmployeeAdvanceDialog(
                initialEmployeeId: 12,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Add a second split row
      await tester.ensureVisible(find.byKey(const Key('emp_adv_splits_add_btn')));
      await tester.tap(find.byKey(const Key('emp_adv_splits_add_btn')));
      await tester.pumpAndSettle();

      // Select accounts & enter amounts: Row 0 = Cash Drawer 1000, Row 1 = SBI Current 2000
      await tester.tap(find.byKey(const Key('emp_adv_splits_acc_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Cash Drawer').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('emp_adv_splits_amt_0')), '1000');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('emp_adv_splits_acc_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('SBI Current').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('emp_adv_splits_amt_1')), '2000');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Record Advance'));
      await tester.tap(find.text('Record Advance'));
      await tester.pumpAndSettle();

      expect(api.lastAdvanceEmpId, 12);
      expect(api.lastAdvanceAmount, 3000.0);
      expect(api.lastAdvanceSplits, isNotNull);
      expect(api.lastAdvanceSplits!.length, 2);
      expect(api.lastAdvanceSplits![0]['amount'], 1000.0);
      expect(api.lastAdvanceSplits![1]['amount'], 2000.0);
    });

    testWidgets('InvoicePaymentDialog toggles Split Across Multiple Accounts and posts payment_splits', (tester) async {
      final api = _FakeMultiPayApiService();
      final companyProvider = CompanyProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: InvoicePaymentDialog(
                isPurchase: false,
                invoice: {
                  'id': 701,
                  'invoice_no': 'GST-SPLIT-701',
                  'date': '20/10/2026',
                  'customer_name': 'Coir Buyers Ltd',
                  'grand_total': 5000.0,
                  'paid_amount': 0.0,
                  'discount': 0.0,
                  'balance_amount': 5000.0,
                  'status': 'Unpaid',
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('inv_pay_amount_field')));
      await tester.enterText(find.byKey(const Key('inv_pay_amount_field')), '5000');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('inv_pay_enable_splits_btn')));
      await tester.tap(find.byKey(const Key('inv_pay_enable_splits_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('inv_pay_splits_acc_0')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Cash Drawer').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('inv_pay_splits_amt_0')), '2000');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('inv_pay_splits_acc_1')));
      await tester.tap(find.byKey(const Key('inv_pay_splits_acc_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('SBI Current').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('inv_pay_splits_amt_1')), '3000');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.tap(find.byKey(const Key('inv_pay_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.lastGstInvId, 701);
      expect(api.lastGstPayload, isNotNull);
      expect(api.lastGstPayload!['amount'], 5000.0);
      final splits = api.lastGstPayload!['payment_splits'] as List?;
      expect(splits, isNotNull);
      expect(splits!.length, 2);
      expect(splits[0]['amount'], 2000.0);
      expect(splits[1]['amount'], 3000.0);
    });

    testWidgets('JobWorkAddDialog pre-fills Remark from Job Work Type and saves edited remarks', (tester) async {
      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobWorkAddDialog(
              jobTypes: const [
                {'id': 1, 'name': 'Coir Baling', 'remarks': 'Standard 35kg bundle'},
                {'id': 2, 'name': 'Fiber Sorting', 'remarks': 'Check clean grade'},
              ],
              employees: const [
                {'id': 10, 'name': 'Senthil', 'designation': 'Operator'},
              ],
              onSave: (payload) async {
                savedPayload = payload;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default selected job type auto-fills remark
      final remField = tester.widget<TextFormField>(find.byKey(const Key('jw_remarks_field')));
      expect(remField.controller?.text, 'Standard 35kg bundle');

      // Switch Job Work Type before manual edit -> remark updates automatically
      await tester.tap(find.byKey(const Key('jw_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fiber Sorting').last);
      await tester.pumpAndSettle();
      expect(remField.controller?.text, 'Check clean grade');

      // Enter custom remark, price, qty, and select employee
      await tester.enterText(find.byKey(const Key('jw_remarks_field')), 'Check clean grade\nEvening batch');
      await tester.enterText(find.byKey(const Key('jw_price_field')), '30');
      await tester.enterText(find.byKey(const Key('jw_qty_field')), '5');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Senthil'));
      await tester.tap(find.text('Senthil'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('jw_save_btn')));
      await tester.tap(find.byKey(const Key('jw_save_btn')));
      await tester.pumpAndSettle();

      expect(savedPayload, isNotNull);
      expect(savedPayload!['jobType'], 'Fiber Sorting');
      expect(savedPayload!['remarks'], 'Check clean grade\nEvening batch');
    });
  });
}
