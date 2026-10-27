import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/admin/super_admin_landing_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget createTestWidget({CompanyProvider? provider}) {
    final compProvider = provider ?? CompanyProvider();
    compProvider.isGlobalAdmin = true;
    compProvider.userGlobalRole = 'SuperAdmin';
    compProvider.currentRole = 'SuperAdmin';

    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: SuperAdminLandingScreen(
          initialOrganisations: const [
            {
              'id': 10,
              'name': 'SS Global Industries',
              'code': 'SSGI',
              'founder_name': 'Saravanan',
              'status': 'Active',
            }
          ],
          initialCompanies: const [
            {
              'id': 101,
              'name': 'SS Coir Mill Unit 1',
              'code': 'SSCM1',
              'organization_id': 10,
              'status': 'Active',
            }
          ],
        ),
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

  group('SuperAdminLandingScreen Widget Tests', () {
    testWidgets('Renders Super Admin Command Center, badges, and KPI stats', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Super Admin Command Center'), findsOneWidget);
      expect(find.text('GLOBAL SUPER ADMIN'), findsOneWidget);
      expect(find.text('Organizations'), findsWidgets);
      expect(find.text('Companies'), findsWidgets);
      expect(find.text('1. Select Organization'), findsOneWidget);
      expect(find.text('SS Global Industries'), findsOneWidget);
    });

    testWidgets('Tapping Organizations count box button opens SuperAdminOrganizationsPage', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pump(const Duration(milliseconds: 50));

      // Tap on Organizations KPI count box
      await tester.tap(find.text('Tap to view organizations ->'));
      await tester.pumpAndSettle();

      expect(find.byType(SuperAdminOrganizationsPage), findsOneWidget);
      expect(find.textContaining('Organizations Registered'), findsWidgets);
      expect(find.text('SS Global Industries'), findsWidgets);

      // Tapping on organization in the page opens SuperAdminOrgCompaniesPage
      await tester.tap(find.text('SS Global Industries').first);
      await tester.pumpAndSettle();

      expect(find.byType(SuperAdminOrgCompaniesPage), findsOneWidget);
      expect(find.text('Work Org-Wide as Org Admin'), findsOneWidget);
      expect(find.text('SS Coir Mill Unit 1'), findsWidgets);
      expect(find.text('Open Company'), findsOneWidget);
    });

    testWidgets('Tapping Companies count box button opens SuperAdminCompaniesPage', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget());
      await tester.pump(const Duration(milliseconds: 50));

      // Tap on Companies KPI count box
      await tester.tap(find.textContaining('Tap to view companies'));
      await tester.pumpAndSettle();

      expect(find.byType(SuperAdminCompaniesPage), findsOneWidget);
      expect(find.text('SS Coir Mill Unit 1'), findsOneWidget);
      expect(find.text('Open Company'), findsOneWidget);
    });

    testWidgets('Selecting an organization displays company drilldown and Org Admin actions', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createTestWidget());
      await tester.pump(const Duration(milliseconds: 50));

      // Tap on the organization card
      await tester.tap(find.text('SS Global Industries').first);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Act as Org Admin (Org-Wide)'), findsOneWidget);
      expect(find.text('Work Org-Wide'), findsOneWidget);
      expect(find.text('SS Coir Mill Unit 1'), findsWidgets);
      expect(find.text('Act as Org Admin'), findsWidgets);
    });

    test('CompanyProvider actAsOrgAdmin org-wide updates org context and clears company', () async {
      final compProvider = CompanyProvider();
      compProvider.isGlobalAdmin = true;
      compProvider.userGlobalRole = 'SuperAdmin';
      compProvider.currentRole = 'SuperAdmin';
      final api = ApiService();

      await compProvider.actAsOrgAdmin(api, orgId: 10, orgName: 'SS Global Industries');

      expect(compProvider.currentOrgId, 10);
      expect(compProvider.currentOrgName, 'SS Global Industries');
      expect(compProvider.currentCompanyId, isNull);
      expect(compProvider.companyName, contains('SS Global Industries'));
      expect(compProvider.isOrgAdmin, isTrue);
      expect(compProvider.isSuperAdmin, isTrue);
    });

    test('CompanyProvider actAsOrgAdmin with specific company sets both org and company', () async {
      final compProvider = CompanyProvider();
      compProvider.isGlobalAdmin = true;
      compProvider.userGlobalRole = 'SuperAdmin';
      compProvider.currentRole = 'SuperAdmin';
      compProvider.availableCompanies = [
        {
          'id': 101,
          'name': 'SS Coir Mill Unit 1',
          'code': 'SSCM1',
          'organization_id': 10,
        }
      ];
      final api = ApiService();

      await compProvider.actAsOrgAdmin(
        api,
        orgId: 10,
        orgName: 'SS Global Industries',
        company: {
          'id': 101,
          'name': 'SS Coir Mill Unit 1',
          'code': 'SSCM1',
          'organization_id': 10,
        },
      );

      expect(compProvider.currentOrgId, 10);
      expect(compProvider.currentOrgName, 'SS Global Industries');
      expect(compProvider.currentCompanyId, 101);
      expect(compProvider.companyName.isNotEmpty, isTrue);
      expect(compProvider.isOrgAdmin, isTrue);
    });
  });
}
