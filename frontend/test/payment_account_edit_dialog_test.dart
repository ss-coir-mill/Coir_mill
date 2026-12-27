import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/screens/payment_account_screen.dart';
import 'package:frontend/services/api_service.dart';

class _FakePaymentAccountApiService extends ApiService {
  List<Map<String, dynamic>> accounts = [
    {
      'id': 10,
      'name': 'SBI Bank',
      'category': 'Payment Account',
      'status': 'Active',
      'opening_balance': 5000.0,
      'current_balance': 5000.0,
      'extra_data': jsonEncode({
        'holder_name': 'SS Coir',
        'bank_name': 'SBI',
        'account_number': '123456',
        'ifsc': 'SBIN0001',
        'branch': 'Pollachi',
        'account_type': 'Current Account',
        'opening_balance': 5000.0,
      }),
    },
  ];

  int? lastUpdatedId;
  Map<String, dynamic>? lastUpdatedPayload;

  @override
  Future<List<String>> getActivePaymentAccountTypes() async => [
        'Petty Cash',
        'Current Account',
        'Savings Account',
      ];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return accounts.map((a) => Map<String, dynamic>.from(a)).toList();
    }
    return [];
  }

  @override
  Future<bool> updateAppConfiguration(int id, Map<String, dynamic> data) async {
    lastUpdatedId = id;
    lastUpdatedPayload = Map<String, dynamic>.from(data);
    final idx = accounts.indexWhere((a) => a['id'] == id);
    if (idx >= 0) {
      final ed = jsonDecode(data['extra_data']);
      accounts[idx] = {
        ...accounts[idx],
        'name': data['name'],
        'status': data['status'],
        'opening_balance': ed['opening_balance'],
        'current_balance': ed['opening_balance'],
        'extra_data': data['extra_data'],
      };
    }
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Edit Payment Account updates account and closes Edit dialog on Save', (tester) async {
    final api = _FakePaymentAccountApiService();

    await tester.pumpWidget(
      Provider<ApiService>.value(
        value: api,
        child: const MaterialApp(
          home: Scaffold(body: PaymentAccountScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SBI Bank'), findsOneWidget);

    await tester.tap(find.byTooltip('Edit Account'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Payment Account'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Account Alias (Name) *'),
      'SBI Main Account',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Opening Balance (₹)'),
      '7500.00',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();

    expect(api.lastUpdatedId, 10);
    expect(api.lastUpdatedPayload?['name'], 'SBI Main Account');
    expect(find.text('Edit Payment Account'), findsNothing);
    expect(find.text('SBI Main Account'), findsOneWidget);
  });
}
