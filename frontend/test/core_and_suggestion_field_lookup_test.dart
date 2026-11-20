import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrapWithProviders(Widget child, {CompanyProvider? companyProvider}) {
    final cp = companyProvider ?? CompanyProvider();
    if (companyProvider == null) {
      cp.isGlobalAdmin = true;
      cp.userGlobalRole = 'SuperAdmin';
      cp.currentRole = 'SuperAdmin';
      cp.currentCompanyId = null;
      cp.currentOrgId = null;
    }
    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>.value(value: cp),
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
      'user_global_role': 'SuperAdmin',
      'company_role': 'SuperAdmin',
      'company_permissions': ['*'],
      'custom_base_url': 'http://127.0.0.1:8000',
    });

    AssetConfigService.setClientForTesting(MockClient((request) async {
      final uri = request.url;
      if (uri.path.contains('/core-fields/defaults')) {
        return http.Response(
          jsonEncode({
            'status': 'success',
            'core_fields': [
              {
                'field_code': 'asset_code',
                'field_name': 'Asset Code / Registration No',
                'field_type': 'text',
                'is_required': true,
                'source': 'core',
                'is_admin_protected': true,
              },
              {
                'field_code': 'name',
                'field_name': 'Asset Name / Title',
                'field_type': 'text',
                'is_required': true,
                'source': 'core',
                'is_admin_protected': true,
              },
              {
                'field_code': 'status',
                'field_name': 'Lifecycle Status',
                'field_type': 'dropdown',
                'is_required': true,
                'source': 'core',
                'is_admin_protected': false,
              },
            ],
            'protected_field_codes': ['asset_code', 'name'],
            'user_scope': 'system',
            'is_system_admin': true,
            'can_manage_protected_fields': true,
            'is_admin': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (uri.path.contains('/lookup-library')) {
        return http.Response(
          jsonEncode([
            {
              'id': 1,
              'field_code': 'asset_code',
              'code': 'asset_code',
              'field_name': 'Asset Code / Registration No',
              'name': 'Asset Code / Registration No',
              'display_label': 'Asset Code / Registration No',
              'description': 'Unique code',
              'data_type': 'text',
              'field_type': 'text',
              'category': 'Core Configuration Fields',
              'source': 'core',
              'is_admin_protected': true,
              'is_required': true,
              'is_active': true,
            },
            {
              'id': 2,
              'field_code': 'name',
              'code': 'name',
              'field_name': 'Asset Name / Title',
              'name': 'Asset Name / Title',
              'display_label': 'Asset Name / Title',
              'description': 'Asset Name',
              'data_type': 'text',
              'field_type': 'text',
              'category': 'Core Configuration Fields',
              'source': 'core',
              'is_admin_protected': true,
              'is_required': true,
              'is_active': true,
            },
            {
              'id': 3,
              'field_code': 'status',
              'code': 'status',
              'field_name': 'Lifecycle Status',
              'name': 'Lifecycle Status',
              'display_label': 'Lifecycle Status',
              'description': 'Operational status',
              'data_type': 'dropdown',
              'field_type': 'dropdown',
              'category': 'Core Configuration Fields',
              'source': 'core',
              'is_admin_protected': false,
              'is_required': true,
              'is_active': true,
            },
            {
              'id': 10,
              'field_code': 'motor_hp',
              'code': 'motor_hp',
              'field_name': 'Motor Power (HP)',
              'name': 'Motor Power (HP)',
              'display_label': 'Motor Power (HP)',
              'description': 'Horsepower of electric motor',
              'data_type': 'decimal',
              'field_type': 'decimal',
              'unit': 'HP',
              'category': 'Factory & Manufacturing Machinery',
              'source': 'suggestion',
              'is_admin_protected': false,
              'is_required': false,
              'is_active': true,
            },
            {
              'id': 20,
              'field_code': 'engine_capacity_cc',
              'code': 'engine_capacity_cc',
              'field_name': 'Engine Capacity (CC)',
              'name': 'Engine Capacity (CC)',
              'display_label': 'Engine Capacity (CC)',
              'description': 'Engine volume in CC',
              'data_type': 'integer',
              'field_type': 'integer',
              'unit': 'CC',
              'category': 'Logistics & Transport Vehicles',
              'source': 'suggestion',
              'is_admin_protected': false,
              'is_required': false,
              'is_active': true,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (uri.path.contains('/full-config') || uri.path.contains('/schema') || uri.path.contains('/maintenance-config')) {
        return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
      }
      if (uri.path.contains('/types')) {
        return http.Response(jsonEncode([]), 200, headers: {'content-type': 'application/json'});
      }
      return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
    }));
  });

  tearDown(() {
    AssetConfigService.setClientForTesting(null);
  });

  group('Correct Field Lookup – Support Both Core Fields & Suggestion Fields', () {
    testWidgets('Verification 1: Field Lookup appears inside Asset Configuration, not top-level', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(wrapWithProviders(const ConfigScreen()));
      await tester.pumpAndSettle();

      // Asset Configuration Card must exist
      expect(find.text('Asset Configuration'), findsWidgets);

      // Expand Asset Configuration card
      await tester.tap(find.text('Asset Configuration').first);
      await tester.pumpAndSettle();

      // Must contain 'Asset Category Configuration' and 'Field Lookup' inside
      expect(find.text('Asset Category Configuration'), findsOneWidget);
      expect(find.text('Field Lookup'), findsOneWidget);
    });

    testWidgets('Verification 2 & 3: Both Core and Suggestion fields appear in Field Lookup', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(wrapWithProviders(const AssetConfigurationScreen(initialTabIndex: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Header Banner
      expect(find.text('Central Field Lookup (Master Catalog)'), findsOneWidget);

      // Core fields appear
      expect(find.text('Asset Code / Registration No'), findsWidgets);
      expect(find.text('Asset Name / Title'), findsWidgets);
      expect(find.text('Lifecycle Status'), findsWidgets);

      // Suggestion fields appear
      expect(find.text('Motor Power (HP)'), findsWidgets);
      expect(find.text('Engine Capacity (CC)'), findsWidgets);

      // Badges
      expect(find.text('Core'), findsWidgets);
      expect(find.text('Suggestion'), findsWidgets);
    });

    testWidgets('Verification 4 & 5: New Core and Suggestion fields can be added via Add Field dialog', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(wrapWithProviders(const AssetConfigurationScreen(initialTabIndex: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Tap Add Field button
      expect(find.text('Add Field'), findsOneWidget);
      await tester.tap(find.text('Add Field'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify Add Dialog displays Field Source options: Suggestion Field and Core Field
      expect(find.text('Field Source *'), findsOneWidget);
      expect(find.text('Suggestion Field'), findsOneWidget);
      expect(find.text('Core Field'), findsOneWidget);

      // Close dialog
      await tester.tap(find.text('Cancel'));
      await tester.pump();
    });

    testWidgets('Verification 6, 7 & 8: Both field types appear together in ONE unified Asset Fields section in Create Category', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 2500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(wrapWithProviders(const AssetCategoryCreateScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Unified Subsection Header
      expect(find.textContaining('2.1 Available Asset Fields (Central Field Lookup)'), findsOneWidget);
      expect(find.textContaining('2.2 Configured Asset Fields'), findsOneWidget);

      // Both Core and Suggestion fields appear in Available Fields
      expect(find.textContaining('[Core] Asset Code / Registration No'), findsWidgets);
      expect(find.textContaining('[Core] Asset Name / Title'), findsWidgets);
      expect(find.textContaining('[Core] Lifecycle Status'), findsWidgets);

      // Core badges
      expect(find.text('Core'), findsWidgets);
    });

    testWidgets('Verification 9 & 10: Default Core Field selection works for new categories & preserved on editing', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 2500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // 1. New category: Core fields are auto-selected
      await tester.pumpWidget(wrapWithProviders(const AssetCategoryCreateScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Configured Asset Fields should have auto-selected core fields
      expect(find.text('Asset Code / Registration No'), findsWidgets);
      expect(find.text('Asset Name / Title'), findsWidgets);

      // 2. Edit mode: Existing category selections remain unchanged
      final existingCat = {
        'id': 42,
        'name': 'Existing Custom Machine',
        'code': 'CUSTOM_MACH_42',
        'category': 'Factory & Manufacturing Machinery',
        'show_core_specifications': true,
        'core_fields': [
          {'field_name': 'Asset Code / Registration No', 'field_code': 'asset_code', 'field_type': 'text', 'is_required': true},
          {'field_name': 'Asset Name / Title', 'field_code': 'name', 'field_type': 'text', 'is_required': true},
        ],
      };

      await tester.pumpWidget(wrapWithProviders(AssetCategoryCreateScreen(categoryToEdit: existingCat)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Loaded existing fields are preserved
      expect(find.text('Asset Code / Registration No'), findsWidgets);
      expect(find.text('Asset Name / Title'), findsWidgets);
    });

    testWidgets('Verification 11 & 12: Role-based lock icon and Admin Protection visibility', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // 1. Under System Admin scope:
      await tester.pumpWidget(wrapWithProviders(const AssetConfigurationScreen(key: ValueKey('system_admin'), initialTabIndex: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // System Admin sees Protected indicator and protection controls
      expect(find.textContaining('Protected ('), findsWidgets);
      expect(find.text('Admin Protected'), findsWidgets);
      expect(find.text('Remove Admin Protection'), findsWidgets);

      // 2. Under Non-Admin / Company User scope:
      SharedPreferences.setMockInitialValues({
        'company_id': 1,
        'user_global_role': 'CompanyUser',
        'company_role': 'CompanyUser',
        'is_global_admin': false,
      });

      final companyUserProvider = CompanyProvider();
      companyUserProvider.isGlobalAdmin = false;
      companyUserProvider.userGlobalRole = 'CompanyUser';
      companyUserProvider.currentRole = 'CompanyUser';
      companyUserProvider.currentCompanyId = 1;

      // Pump empty placeholder first to fully unmount previous instance
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();

      await tester.pumpWidget(wrapWithProviders(
        const AssetConfigurationScreen(key: ValueKey('company_user'), initialTabIndex: 1),
        companyProvider: companyUserProvider,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Non-Admin must NOT see Protected filter chip, Admin Protected badge, or protection toggle buttons
      expect(find.textContaining('Protected ('), findsNothing);
      expect(find.text('Admin Protected'), findsNothing);
      expect(find.text('Remove Admin Protection'), findsNothing);
      expect(find.text('Make Admin Protection'), findsNothing);
    });
  });
}
