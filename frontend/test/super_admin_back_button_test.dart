import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/admin/super_admin_landing_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget buildTestApp(Widget home) {
    final compProvider = CompanyProvider();
    compProvider.isGlobalAdmin = true;
    compProvider.userGlobalRole = 'SuperAdmin';
    compProvider.currentRole = 'SuperAdmin';

    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: home,
      ),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'is_global_admin': true,
      'company_name': 'Account Manager',
    });
  });

  group('Super Admin Back Button Verification Tests', () {
    testWidgets('1. SuperAdminLandingScreen has a back button in AppBar', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminLandingScreen(
            initialOrganisations: [
              {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'}
            ],
            initialCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final backBtn = find.byTooltip('Back to Dashboard');
      expect(backBtn, findsOneWidget);
    });

    testWidgets('2. SuperAdminOrganizationsPage has leading back button and action Back button', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminOrganizationsPage(
            initialOrganisations: [
              {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'}
            ],
            initialCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Check leading back button
      final leadingBack = find.byTooltip('Back to Command Center');
      expect(leadingBack, findsOneWidget);

      // Check action Back text button
      final actionBack = find.widgetWithText(TextButton, 'Back');
      expect(actionBack, findsOneWidget);
    });

    testWidgets('3. SuperAdminCompaniesPage has leading back button and action Back button', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminCompaniesPage(
            initialCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
            initialOrganisations: [
              {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final leadingBack = find.byTooltip('Back to Command Center');
      expect(leadingBack, findsOneWidget);

      final actionBack = find.widgetWithText(TextButton, 'Back');
      expect(actionBack, findsOneWidget);
    });

    testWidgets('4. SuperAdminOrgCompaniesPage has leading back button and action Back button', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminOrgCompaniesPage(
            org: {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'},
            allCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final leadingBack = find.byTooltip('Back to Organizations');
      expect(leadingBack, findsOneWidget);

      final actionBack = find.widgetWithText(TextButton, 'Back');
      expect(actionBack, findsOneWidget);
    });

    testWidgets('5. Full navigation round-trip from Landing -> Organizations -> Back to Landing', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminLandingScreen(
            initialOrganisations: [
              {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'}
            ],
            initialCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Navigate to Organizations page
      await tester.tap(find.text('Tap to view organizations ->'));
      await tester.pumpAndSettle();

      expect(find.byType(SuperAdminOrganizationsPage), findsOneWidget);

      // Tap the Back button
      await tester.tap(find.byTooltip('Back to Command Center'));
      await tester.pumpAndSettle();

      // Should be back on the landing screen
      expect(find.byType(SuperAdminLandingScreen), findsOneWidget);
      expect(find.text('Super Admin Command Center'), findsOneWidget);
    });

    testWidgets('6. Full navigation round-trip from Landing -> Companies -> Back to Landing', (WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestApp(
          const SuperAdminLandingScreen(
            initialOrganisations: [
              {'id': 10, 'name': 'SS Global Industries', 'code': 'SSGI'}
            ],
            initialCompanies: [
              {'id': 101, 'name': 'SS Coir Mill Unit 1', 'organization_id': 10}
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Navigate to Companies page
      await tester.tap(find.textContaining('Tap to view companies'));
      await tester.pumpAndSettle();

      expect(find.byType(SuperAdminCompaniesPage), findsOneWidget);

      // Tap the action Back button
      await tester.tap(find.widgetWithText(TextButton, 'Back'));
      await tester.pumpAndSettle();

      // Should be back on the landing screen
      expect(find.byType(SuperAdminLandingScreen), findsOneWidget);
      expect(find.text('Super Admin Command Center'), findsOneWidget);
    });
  });
}
