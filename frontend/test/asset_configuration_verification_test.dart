import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';

class MockTestCompanyProvider extends CompanyProvider {
  final bool mockIsSuperAdmin;
  final bool mockIsOrgAdmin;
  final Set<String> mockPerms;

  MockTestCompanyProvider({
    this.mockIsSuperAdmin = false,
    this.mockIsOrgAdmin = false,
    this.mockPerms = const {},
  }) {
    isGlobalAdmin = mockIsSuperAdmin;
    currentRole = mockIsSuperAdmin ? 'SuperAdmin' : (mockIsOrgAdmin ? 'OrgAdmin' : 'User');
    userGlobalRole = currentRole;
  }

  @override
  bool get isSuperAdmin => mockIsSuperAdmin;

  @override
  bool get isOrgAdmin => mockIsOrgAdmin;

  @override
  bool hasPermission(String module, String action) {
    if (mockIsSuperAdmin) return true;
    final mLower = module.toLowerCase().trim();
    final aLower = action.toLowerCase().trim();
    if (mockPerms.contains('*') ||
        mockPerms.contains('$mLower.*') ||
        mockPerms.contains('$mLower.$aLower') ||
        mockPerms.contains('$mLower:$aLower')) {
      return true;
    }
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget createTestWidget(
    Widget child, {
    CompanyProvider? provider,
    Size? surfaceSize,
  }) {
    final compProvider = provider ?? MockTestCompanyProvider(mockIsSuperAdmin: true);
    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: child,
      ),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'is_global_admin': true,
      'company_id': 1,
      'company_name': 'SS Coir Mill',
      'company_role': 'SuperAdmin',
      'company_permissions': jsonEncode(['*']),
    });
  });

  group('Requirement 1 & 2: Independent Navigation & No Duplicates', () {
    testWidgets('Assets Configuration appears outside System in ConfigScreen', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pump();

      // Verify "System" and "Assets Configuration" are distinct category cards
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Assets Configuration'), findsOneWidget);

      // Expand System
      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();

      // Verify System items
      expect(find.text('Organization'), findsOneWidget);
      expect(find.text('Companies'), findsOneWidget);
      expect(find.text('Users'), findsOneWidget);

      // Verify that "Asset Configuration" is NOT inside the System card (no duplicate)
      // Only the dedicated "Assets Configuration" card title should exist
      expect(find.text('Asset Configuration'), findsNothing);
    });

    testWidgets('Assets Configuration card contains all 4 direct links', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pump();

      // Tap on Assets Configuration to expand it
      await tester.tap(find.text('Assets Configuration'));
      await tester.pumpAndSettle();

      expect(find.text('Asset Categories'), findsOneWidget);
      expect(find.text('Form Builder & Fields'), findsOneWidget);
      expect(find.text('Field Lookup Library'), findsOneWidget);
      expect(find.text('Templates Overview'), findsOneWidget);
    });
  });

  group('Requirement 3: Tab Direct Navigation via initialTabIndex', () {
    testWidgets('AssetConfigurationScreen with initialTabIndex 0 opens Asset Categories', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AssetConfigurationScreen(initialTabIndex: 0)));
      await tester.pump();

      final tabFinder = find.byType(TabBar);
      expect(tabFinder, findsOneWidget);
      final TabBar tabBar = tester.widget(tabFinder);
      expect(tabBar.controller?.index, equals(0));
    });

    testWidgets('AssetConfigurationScreen with initialTabIndex 1 opens Form Builder & Fields', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AssetConfigurationScreen(initialTabIndex: 1)));
      await tester.pump();

      final tabFinder = find.byType(TabBar);
      expect(tabFinder, findsOneWidget);
      final TabBar tabBar = tester.widget(tabFinder);
      expect(tabBar.controller?.index, equals(1));
    });

    testWidgets('AssetConfigurationScreen with initialTabIndex 2 opens Field Lookup Library', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AssetConfigurationScreen(initialTabIndex: 2)));
      await tester.pump();

      final tabFinder = find.byType(TabBar);
      expect(tabFinder, findsOneWidget);
      final TabBar tabBar = tester.widget(tabFinder);
      expect(tabBar.controller?.index, equals(2));
    });

    testWidgets('AssetConfigurationScreen with initialTabIndex 3 opens Templates Overview', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AssetConfigurationScreen(initialTabIndex: 3)));
      await tester.pump();

      final tabFinder = find.byType(TabBar);
      expect(tabFinder, findsOneWidget);
      final TabBar tabBar = tester.widget(tabFinder);
      expect(tabBar.controller?.index, equals(3));
    });
  });

  group('Requirement 5: Responsive Rendering across Viewport Sizes', () {
    final viewports = [
      {'name': 'Compact Mobile (320px)', 'size': const Size(320, 640)},
      {'name': 'Standard Mobile (360px)', 'size': const Size(360, 800)},
      {'name': 'Tablet Portrait (768px)', 'size': const Size(768, 1024)},
      {'name': 'Desktop (1280px)', 'size': const Size(1280, 800)},
    ];

    for (final vp in viewports) {
      testWidgets('Renders all 4 tabs on ${vp['name']} without horizontal overflow', (WidgetTester tester) async {
        final size = vp['size'] as Size;
        tester.view.physicalSize = Size(size.width, size.height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        for (int tabIdx = 0; tabIdx < 4; tabIdx++) {
          await tester.pumpWidget(createTestWidget(AssetConfigurationScreen(initialTabIndex: tabIdx)));
          await tester.pump();

          // Ensure no RenderFlex overflow exception
          expect(tester.takeException(), isNull, reason: 'Failed at ${vp['name']} on Tab $tabIdx');
        }
      });
    }
  });

  group('Requirement 8: RBAC Permission Evaluation', () {
    testWidgets('Ordinary user without asset permissions cannot see Assets Configuration', (WidgetTester tester) async {
      final restrictedProvider = MockTestCompanyProvider(
        mockIsSuperAdmin: false,
        mockIsOrgAdmin: false,
        mockPerms: {'config.read', 'sales.read'},
      );

      await tester.pumpWidget(createTestWidget(const ConfigScreen(), provider: restrictedProvider));
      await tester.pump();

      expect(find.text('Assets Configuration'), findsNothing);
    });

    testWidgets('OrgAdmin can see Assets Configuration', (WidgetTester tester) async {
      final orgAdminProvider = MockTestCompanyProvider(
        mockIsSuperAdmin: false,
        mockIsOrgAdmin: true,
        mockPerms: {'config.read'},
      );

      await tester.pumpWidget(createTestWidget(const ConfigScreen(), provider: orgAdminProvider));
      await tester.pump();

      expect(find.text('Assets Configuration'), findsOneWidget);
    });

    testWidgets('User with config.read AND assets.read can see Assets Configuration', (WidgetTester tester) async {
      final assetUserProvider = MockTestCompanyProvider(
        mockIsSuperAdmin: false,
        mockIsOrgAdmin: false,
        mockPerms: {'config.read', 'assets.read'},
      );

      await tester.pumpWidget(createTestWidget(const ConfigScreen(), provider: assetUserProvider));
      await tester.pump();

      expect(find.text('Assets Configuration'), findsOneWidget);
    });

    testWidgets('SuperAdmin can see Assets Configuration', (WidgetTester tester) async {
      final superAdminProvider = MockTestCompanyProvider(
        mockIsSuperAdmin: true,
      );

      await tester.pumpWidget(createTestWidget(const ConfigScreen(), provider: superAdminProvider));
      await tester.pump();

      expect(find.text('Assets Configuration'), findsOneWidget);
    });
  });
}
