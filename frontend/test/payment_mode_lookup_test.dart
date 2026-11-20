import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/database_helper.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/payment_account_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget createTestWidget(Widget child, {CompanyProvider? provider}) {
    final compProvider = provider ?? CompanyProvider();
    if (provider == null) {
      compProvider.isGlobalAdmin = true;
      compProvider.currentRole = 'SuperAdmin';
    }
    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: Scaffold(body: child),
      ),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'is_global_admin': true,
      'company_id': 1031,
      'company_name': 'SS Coir Mill',
      'company_role': 'SuperAdmin',
      'company_permissions': ['*'],
    });
  });

  group('Payment Mode and Account Type Centralised Lookup Tests', () {
    test('1. DatabaseHelper provides 10 default Payment Modes', () {
      final defaults = DatabaseHelper.getDefaultsForCategory('Payment Mode');
      expect(defaults.length, 10);
      expect(defaults, contains('Cash'));
      expect(defaults, contains('UPI'));
      expect(defaults, contains('Bank Transfer'));
      expect(defaults, contains('NEFT'));
      expect(defaults, contains('RTGS'));
      expect(defaults, contains('IMPS'));
      expect(defaults, contains('Cheque'));
      expect(defaults, contains('Debit Card'));
      expect(defaults, contains('Credit Card'));
      expect(defaults, contains('Other'));
    });

    test('2. ApiService fallback defaults return active Payment Modes and Account Types', () async {
      final api = ApiService();
      final modes = await api.getActivePaymentModes();
      expect(modes, isNotEmpty);
      expect(modes, contains('Cash'));
      expect(modes, contains('UPI'));

      final types = await api.getActivePaymentAccountTypes();
      expect(types, isNotEmpty);
      expect(types, contains('Cash'));
    });

    testWidgets('3. ConfigScreen contains Finance card with Payment Mode entry', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pumpAndSettle();

      final financeCardFinder = find.text('Finance');
      expect(financeCardFinder, findsOneWidget);
      await tester.ensureVisible(financeCardFinder);
      await tester.pumpAndSettle();

      // Tap to expand Finance category
      await tester.tap(financeCardFinder);
      await tester.pumpAndSettle();

      // Verify Payment Mode is present
      final paymentModeFinder = find.text('Payment Mode');
      expect(paymentModeFinder, findsOneWidget);
    });

    testWidgets('4. Tapping Payment Mode navigates to AppConfigList for Payment Mode', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pumpAndSettle();

      final financeCardFinder = find.text('Finance');
      await tester.ensureVisible(financeCardFinder);
      await tester.tap(financeCardFinder);
      await tester.pumpAndSettle();

      final paymentModeFinder = find.text('Payment Mode');
      await tester.tap(paymentModeFinder);
      await tester.pumpAndSettle();

      // AppConfigList screen title should be Payment Mode
      expect(find.text('Payment Mode'), findsWidgets);
      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('5. PaymentAccountScreen loads and displays Account Type lookup integration', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget(const PaymentAccountScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Add Account'), findsOneWidget);
      expect(find.text('Search Payment Accounts...'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsOneWidget);
    });
  });
}
