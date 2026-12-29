import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';
import 'package:frontend/widgets/app_standard_dropdown.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'jwt_token': 'test_token',
      'is_global_admin': true,
      'user_global_role': 'SuperAdmin',
      'company_role': '',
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
              'code': 'asset_code',
              'name': 'Asset Code / Registration No',
              'description': 'Primary unique asset identifier',
              'field_type': 'text',
              'category': 'Core Configuration Fields',
              'subtype': 'Core',
              'is_required': true,
              'is_system_default': true,
              'is_active': true,
              'source': 'core',
              'is_admin_protected': true,
            },
            {
              'id': 2,
              'code': 'name',
              'name': 'Asset Name / Title',
              'description': 'Official name or display label',
              'field_type': 'text',
              'category': 'Core Configuration Fields',
              'subtype': 'Core',
              'is_required': true,
              'is_system_default': true,
              'is_active': true,
              'source': 'core',
              'is_admin_protected': true,
            },
            {
              'id': 3,
              'code': 'status',
              'name': 'Lifecycle Status',
              'description': 'Current lifecycle status',
              'field_type': 'dropdown',
              'category': 'Core Configuration Fields',
              'subtype': 'Core',
              'is_required': true,
              'is_system_default': true,
              'is_active': true,
              'source': 'core',
              'is_admin_protected': false,
            },
            {
              'id': 10,
              'code': 'motor_hp',
              'name': 'Motor Power (HP)',
              'description': 'Rated horsepower of electric motor',
              'field_type': 'decimal',
              'category': 'Machinery',
              'subtype': 'Electrical',
              'unit': 'HP',
              'is_required': false,
              'is_system_default': false,
              'is_active': true,
              'source': 'suggestion',
              'is_admin_protected': false,
            },
            {
              'id': 20,
              'code': 'fuel_tank_cap',
              'name': 'Fuel Tank Capacity',
              'description': 'Total fuel capacity',
              'field_type': 'decimal',
              'category': 'Logistics & Transport Vehicles',
              'subtype': 'Fuel',
              'unit': 'L',
              'is_required': false,
              'is_system_default': false,
              'is_active': true,
              'source': 'suggestion',
              'is_admin_protected': false,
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

  group('Centralised Core Fields & Reusable Suggestion Fields Lookup Tests', () {
    testWidgets('AssetConfigurationScreen Tab 2 displays "Field Lookup" tab label and UI', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: AssetConfigurationScreen(initialTabIndex: 1),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Check tab title
      expect(find.text('Field Lookup'), findsOneWidget);
      expect(find.text('Asset Category Configuration'), findsOneWidget);

      // Verify central lookup catalog banner
      expect(find.text('Field Lookup Catalog'), findsOneWidget);

      // Verify "Add Field" button
      expect(find.text('Add Field'), findsOneWidget);

      // Verify Search input
      expect(find.byType(TextField), findsWidgets);
      expect(find.text('Search fields by name, key, or description...'), findsOneWidget);

      // Verify Source filter chips
      expect(find.textContaining('All ('), findsOneWidget);
      expect(find.textContaining('Core ('), findsOneWidget);
      expect(find.textContaining('Suggestions ('), findsOneWidget);

      // Verify Status filter chips
      expect(find.text('Active'), findsWidgets);
      expect(find.text('Inactive'), findsWidgets);
      expect(find.text('All Statuses'), findsWidgets);

      // Verify Industry Group filter label
      expect(find.text('Industry Group: '), findsOneWidget);
    });

    testWidgets('AssetCategoryCreateScreen renders dynamic fields and unified Asset Fields list', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 2500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: AssetCategoryCreateScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Verify Step 2 Asset Fields & Asset Picture section
      expect(find.text('Asset Fields & Asset Picture'), findsWidgets);
      expect(find.textContaining('2.1 Choose or Add Asset Fields'), findsOneWidget);

      // Verify Core fields from central lookup are present
      expect(find.textContaining('Asset Code / Registration No'), findsWidgets);
      expect(find.textContaining('Asset Name / Title'), findsWidgets);
      expect(find.textContaining('Lifecycle Status'), findsWidgets);

      // Verify Unified Configured Asset Fields section
      expect(find.textContaining('2.2 Configured Asset Fields'), findsOneWidget);

      // Verify unified field chips (Standard badge)
      expect(find.text('Standard'), findsWidgets);

      // Verify Custom field addition button and toggle
      expect(find.text('Add Field'), findsWidgets);
      await tester.ensureVisible(find.text('Add Field').first);
      await tester.tap(find.text('Add Field').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify "Save to Central Field Lookup for reuse" option
      expect(find.text('Save to Central Field Lookup for reuse'), findsOneWidget);
    });

    testWidgets('AssetCategoryCreateScreen preserves selected fields when changing Industry Group', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: AssetCategoryCreateScreen(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Count initially selected standard fields
      await tester.scrollUntilVisible(
        find.text('Standard').first,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final initialConfiguredCount = find.text('Standard').evaluate().length;
      expect(initialConfiguredCount, greaterThanOrEqualTo(2));

      // Change category group in Step 1 (e.g. from Machinery to Logistics & Transport Vehicles)
      final categoryGroupDropdown = find.byType(AppStandardDropdown<String>).first;
      await tester.ensureVisible(categoryGroupDropdown);
      await tester.tap(categoryGroupDropdown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      if (find.text('Logistics & Transport Vehicles').evaluate().isNotEmpty) {
        await tester.tap(find.text('Logistics & Transport Vehicles').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Verify that previously selected fields were NOT cleared or discarded
      final postChangeConfiguredCount = find.text('Standard').evaluate().length;
      expect(postChangeConfiguredCount, equals(initialConfiguredCount));
    });

    testWidgets('AssetCategoryCreateScreen edit mode preserves saved schema without resetting', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final mockSavedCategory = {
        'id': 99,
        'name': 'Existing Custom Category',
        'code': 'EXISTING_CUSTOM_CAT',
        'category': 'Logistics & Transport Vehicles',
        'description': 'A pre-existing vehicle category',
        'icon': 'directions_car',
        'show_core_specifications': true,
        'core_fields': [
          {'field_name': 'Asset Code / Registration No', 'field_code': 'asset_code', 'field_type': 'text', 'is_required': true},
          {'field_name': 'Asset Name / Title', 'field_code': 'name', 'field_type': 'text', 'is_required': true},
          {'field_name': 'Fuel Tank Capacity', 'field_code': 'fuel_tank_cap', 'field_type': 'decimal', 'unit': 'L', 'is_required': false},
        ],
      };

      await tester.pumpWidget(
        MaterialApp(
          home: AssetCategoryCreateScreen(categoryToEdit: mockSavedCategory),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Check that existing name and code text fields are loaded with prefilled controllers
      expect(
        find.byWidgetPredicate((w) => w is TextField && w.controller?.text == 'Existing Custom Category'),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) => w is TextField && w.controller?.text == 'EXISTING_CUSTOM_CAT'),
        findsOneWidget,
      );

      // Verify saved fields are present in Configured Asset Fields
      expect(find.text('Fuel Tank Capacity'), findsWidgets);
    });
  });
}
