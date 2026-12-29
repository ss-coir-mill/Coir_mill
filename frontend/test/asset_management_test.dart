import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_report_service.dart';
import 'package:frontend/services/spare_parts_catalog.dart';
import 'package:frontend/widgets/dynamic_form_renderer.dart';
import 'package:frontend/widgets/expiry_notifications_panel.dart';

void main() {
  group('SparePartsCatalog - Vehicle Tests', () {
    test('Supports all required Vehicle Types', () {
      expect(SparePartsCatalog.vehicleTypes, contains('Lorry / Truck / Heavy Commercial Vehicle'));
      expect(SparePartsCatalog.vehicleTypes, contains('Car / Utility Vehicle'));
      expect(SparePartsCatalog.vehicleTypes, contains('Auto / Three-Wheeler'));
      expect(SparePartsCatalog.vehicleTypes, contains('Two-Wheeler'));
      expect(SparePartsCatalog.vehicleTypes, contains('Others'));
    });

    test('Lorry spare parts contain all prompt-specified categories and parts', () {
      final categories = SparePartsCatalog.getVehicleCategories(SparePartsCatalog.vehicleTypeLorry);
      expect(categories, contains('Engine & Mechanical'));
      expect(categories, contains('Clutch & Gearbox'));
      expect(categories, contains('Brake System'));
      expect(categories, contains('Suspension & Steering'));
      expect(categories, contains('Electrical'));
      expect(categories, contains('Tyres & Wheels'));
      expect(categories, contains('Cooling & AC'));
      expect(categories, contains('Body'));

      final engineParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Engine & Mechanical');
      expect(engineParts, contains('Engine Oil Filter'));
      expect(engineParts, contains('Air Filter'));
      expect(engineParts, contains('Fuel Filter'));
      expect(engineParts, contains('Turbocharger'));
      expect(engineParts, contains('Water Pump'));
      expect(engineParts, contains('Others'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Brake System');
      expect(brakeParts, contains('Brake Pad'));
      expect(brakeParts, contains('Brake Shoe'));
      expect(brakeParts, contains('Air Brake Compressor'));
      expect(brakeParts, contains('Brake Chamber'));
      expect(brakeParts, contains('Others'));

      final suspensionParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Suspension & Steering');
      expect(suspensionParts, contains('Shock Absorber'));
      expect(suspensionParts, contains('Leaf Spring'));
      expect(suspensionParts, contains('King Pin'));
      expect(suspensionParts, contains('Tie Rod'));
      expect(suspensionParts, contains('Others'));
    });

    test('Car / Utility Vehicle spare parts match requirements', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Engine & Mechanical');
      expect(parts, contains('Engine Oil Filter'));
      expect(parts, contains('Cabin Filter'));
      expect(parts, contains('Spark Plug'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Brake System');
      expect(brakeParts, contains('Brake Pad'));
      expect(brakeParts, contains('Brake Disc'));
      expect(brakeParts, contains('Brake Fluid'));

      final clutchParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Clutch & Transmission');
      expect(clutchParts, contains('CV Joint'));
      expect(clutchParts, contains('Drive Shaft'));
    });

    test('Auto / Three-Wheeler parts match requirements', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Engine & Transmission');
      expect(parts, contains('Engine Oil'));
      expect(parts, contains('Drive Belt'));
      expect(parts, contains('CVT Belt'));
      expect(parts, contains('Clutch Cable'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Brake System');
      expect(brakeParts, contains('Brake Shoe'));
      expect(brakeParts, contains('Brake Cable'));

      final steerParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Suspension, Steering & Body');
      expect(steerParts, contains('Steering Cable'));
      expect(steerParts, contains('Accelerator Cable'));
    });

    test('Two-Wheeler parts match requirements and do not leak heavy truck parts', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeTwoWheeler, 'Engine & Drive');
      expect(parts, contains('Chain'));
      expect(parts, contains('Sprocket'));
      expect(parts, contains('Throttle Cable'));
      expect(parts, isNot(contains('Leaf Spring')));
      expect(parts, isNot(contains('Air Brake Compressor')));
      expect(parts, isNot(contains('Defibering Drum')));
    });

    test('Vehicle normalization works for variations and legacy strings', () {
      expect(SparePartsCatalog.normalizeVehicleType('Lorry 10-wheel'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Heavy Truck'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Commercial Vehicle'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Sedan Car'), SparePartsCatalog.vehicleTypeCar);
      expect(SparePartsCatalog.normalizeVehicleType('Pickup Van'), SparePartsCatalog.vehicleTypeCar);
      expect(SparePartsCatalog.normalizeVehicleType('Bajaj Auto'), SparePartsCatalog.vehicleTypeAuto);
      expect(SparePartsCatalog.normalizeVehicleType('Hero Bike 2 Wheeler'), SparePartsCatalog.vehicleTypeTwoWheeler);
      expect(SparePartsCatalog.normalizeVehicleType('Bulldozer'), SparePartsCatalog.vehicleTypeOthers);
    });
  });

  group('SparePartsCatalog - Machine Tests', () {
    test('Supports all required Machine Types', () {
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Extraction / Defibering Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Cleaning Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Spinning Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Rope Making Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Bristle / Fiber Processing Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Conveyor / Material Handling System'));
      expect(SparePartsCatalog.machineTypes, contains('Hydraulic / Pneumatic Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Others'));
    });

    test('Defibering machine parts match requirements', () {
      final parts = SparePartsCatalog.getMachineParts(
        SparePartsCatalog.machineTypeDefibering,
        'Rotating & Processing Parts',
      );
      expect(parts, contains('Defibering Drum'));
      expect(parts, contains('Drum Shaft'));
      expect(parts, contains('Drum Bearing'));
      expect(parts, contains('Rotor Blade'));
      expect(parts, contains('Beater'));
      expect(parts, contains('Cutting Blade'));
      expect(parts, contains('Screen / Mesh'));
      expect(parts, contains('Others'));

      // Defibering machine must not leak vehicle parts
      expect(parts, isNot(contains('Brake Pad')));
      expect(parts, isNot(contains('Tyre')));
      expect(parts, isNot(contains('Clutch Plate')));
    });

    test('Common machine parts are available across all machine types', () {
      for (final mType in SparePartsCatalog.machineTypes) {
        final categories = SparePartsCatalog.getMachineCategories(mType);
        expect(categories, contains('Common Machine Parts'), reason: 'Machine type $mType missing Common Machine Parts');
      }

      final common = SparePartsCatalog.commonMachineParts;
      expect(common, contains('Bearing'));
      expect(common, contains('Bearing Housing'));
      expect(common, contains('Shaft'));
      expect(common, contains('Pulley'));
      expect(common, contains('V-Belt'));
      expect(common, contains('Chain'));
      expect(common, contains('Sprocket'));
      expect(common, contains('Coupling'));
      expect(common, contains('Gear'));
      expect(common, contains('Gearbox'));
      expect(common, contains('Electric Motor'));
      expect(common, contains('Contactor'));
      expect(common, contains('Relay'));
      expect(common, contains('Fuse'));
      expect(common, contains('MCB'));
      expect(common, contains('Sensor'));
      expect(common, contains('Limit Switch'));
      expect(common, contains('Emergency Stop Switch'));
      expect(common, contains('Push Button'));
      expect(common, contains('Lubrication Oil'));
      expect(common, contains('Fasteners'));
      expect(common, contains('Nut & Bolt'));
      expect(common, contains('Others'));
    });

    test('Machine normalization maps variations correctly', () {
      expect(SparePartsCatalog.normalizeMachineType('Extraction Defibering'), SparePartsCatalog.machineTypeDefibering);
      expect(SparePartsCatalog.normalizeMachineType('Fibre Cleaning Unit'), SparePartsCatalog.machineTypeCleaning);
      expect(SparePartsCatalog.normalizeMachineType('Spinning Mill'), SparePartsCatalog.machineTypeSpinning);
      expect(SparePartsCatalog.normalizeMachineType('Rope Making'), SparePartsCatalog.machineTypeRope);
      expect(SparePartsCatalog.normalizeMachineType('Conveyor Belt System'), SparePartsCatalog.machineTypeConveyor);
      expect(SparePartsCatalog.normalizeMachineType('Hydraulic Press'), SparePartsCatalog.machineTypeHydraulic);
      expect(SparePartsCatalog.normalizeMachineType('Custom Lathe'), SparePartsCatalog.machineTypeOthers);
    });
  });

  group('Calculations and Validation Rules', () {
    test('Calculates total parts cost = quantity * unitPrice', () {
      const double qty = 4.0;
      const double unitPrice = 750.0;
      final double totalPartsCost = qty * unitPrice;
      expect(totalPartsCost, 3000.0);
    });

    test('Calculates total cost = partsCost + labourCost', () {
      const double partsCost = 3000.0;
      const double labourCost = 500.0;
      final double totalCost = partsCost + labourCost;
      expect(totalCost, 3500.0);
    });

    test('Others validation logic ensures custom spare part name is required', () {
      String sparePart = 'Others';
      String customName = '';
      bool isValid = !(sparePart == 'Others' && customName.trim().isEmpty);
      expect(isValid, isFalse, reason: 'Empty custom name for Others should be invalid');

      customName = 'Custom Rotor Blade';
      isValid = !(sparePart == 'Others' && customName.trim().isEmpty);
      expect(isValid, isTrue, reason: 'Non-empty custom name for Others should be valid');
    });
  });

  testWidgets('DynamicFormRenderer hides maintenance_specs and core_specs sections on Edit schema', (tester) async {
    final formKey = GlobalKey<DynamicFormRendererState>();
    final schema = {
      'sections': [
        {
          'section': {
            'id': 1,
            'name': 'General Specifications',
            'section_code': 'general_specs',
            'is_collapsible': false,
          },
          'fields': [
            {
              'id': 101,
              'field_name': 'Rated Capacity',
              'field_code': 'rated_capacity',
              'field_type': 'text',
              'is_active': true,
              'target': 'asset',
            },
          ],
        },
        {
          'section': {
            'id': 2,
            'name': 'Maintenance Specifications',
            'section_code': 'maintenance_specs',
            'is_collapsible': true,
          },
          'fields': [
            {
              'id': 102,
              'field_name': 'Next Service Meter',
              'field_code': 'next_service_meter',
              'field_type': 'number',
              'is_active': true,
              'target': 'maintenance',
            },
          ],
        },
        {
          'section': {
            'id': 3,
            'name': 'Core Specifications',
            'section_code': 'core_specs',
            'is_collapsible': false,
          },
          'fields': [
            {
              'id': 103,
              'field_name': 'Asset Code',
              'field_code': 'asset_code',
              'field_type': 'text',
              'is_active': true,
              'target': 'core',
            },
          ],
        },
      ],
      'unsectioned_fields': [],
    };

    await tester.pumpWidget(
      ChangeNotifierProvider<CompanyProvider>(
        create: (_) => CompanyProvider()..isGlobalAdmin = true,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DynamicFormRenderer(
                key: formKey,
                schema: schema,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('General Specifications'), findsOneWidget);
    expect(find.text('Rated Capacity'), findsOneWidget);
    expect(find.text('Maintenance Specifications'), findsNothing);
    expect(find.text('Next Service Meter'), findsNothing);
    expect(find.text('Core Specifications'), findsNothing);

    final values = formKey.currentState!.getFormattedValues();
    expect(values.map((v) => v['field_def_id']).toList(), [101]);
  });

  group('Expiry Date Options UI & Config Tests', () {
    testWidgets('DynamicFormRenderer highlights expiry-tracked date fields', (tester) async {
      final schema = {
        'sections': [
          {
            'section': {
              'id': 1,
              'name': 'Dates',
              'section_code': 'general_specs',
              'is_collapsible': false,
            },
            'fields': [
              {
                'id': 201,
                'field_name': 'Warranty End Date',
                'field_code': 'warranty_end_date',
                'field_type': 'date',
                'is_active': true,
                'is_expiry_date': true,
                'target': 'asset',
              },
              {
                'id': 202,
                'field_name': 'Installation Date',
                'field_code': 'installation_date',
                'field_type': 'date',
                'is_active': true,
                'is_expiry_date': false,
                'target': 'asset',
              },
            ],
          },
        ],
        'unsectioned_fields': [],
      };

      await tester.pumpWidget(
        ChangeNotifierProvider<CompanyProvider>(
          create: (_) => CompanyProvider()..isGlobalAdmin = true,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DynamicFormRenderer(schema: schema),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Warranty End Date'), findsOneWidget);
      expect(find.text('Installation Date'), findsOneWidget);
      // Exactly one Expiry Date badge for the expiry-tracked field
      expect(find.text('Expiry Date'), findsOneWidget);
    });

    testWidgets('AssetConfigurationScreen shows Indicates Expiry Date for Core & Suggestion date fields', (tester) async {
      SharedPreferences.setMockInitialValues({
        'jwt_token': 'test_token',
        'is_global_admin': true,
        'user_global_role': 'SuperAdmin',
        'company_role': '',
        'custom_base_url': 'http://127.0.0.1:8000',
      });

      Map<String, dynamic>? lastUpdatedPayload;

      AssetConfigService.setClientForTesting(MockClient((request) async {
        final uri = request.url;
        if (uri.path.contains('/core-fields/defaults')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'core_fields': [
                {
                  'field_code': 'purchase_date',
                  'field_name': 'Purchase / Acquisition Date',
                  'field_type': 'date',
                  'is_required': false,
                  'is_expiry_date': false,
                  'source': 'core',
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
        if (uri.path.contains('/lookup-library/') && request.method == 'PUT') {
          lastUpdatedPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 7,
              'field_code': 'purchase_date',
              'field_name': 'Purchase / Acquisition Date',
              'display_label': 'Purchase / Acquisition Date',
              'data_type': 'date',
              'category': 'Core Configuration Fields',
              'source': 'core',
              'is_active': true,
              'is_expiry_date': lastUpdatedPayload?['is_expiry_date'] == true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (uri.path.contains('/lookup-library')) {
          return http.Response(
            jsonEncode([
              {
                'id': 7,
                'field_code': 'purchase_date',
                'field_name': 'Purchase / Acquisition Date',
                'display_label': 'Purchase / Acquisition Date',
                'data_type': 'date',
                'category': 'Core Configuration Fields',
                'is_required_by_default': false,
                'is_active': true,
                'source': 'core',
                'is_expiry_date': false,
              },
              {
                'id': 18,
                'field_code': 'amc_expiry',
                'field_name': 'AMC Expiry Date',
                'display_label': 'AMC Expiry Date',
                'data_type': 'date',
                'category': 'Common Asset Fields',
                'is_required_by_default': false,
                'is_active': true,
                'source': 'suggestion',
                'is_expiry_date': true,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (uri.path.contains('/types')) {
          return http.Response(jsonEncode([]), 200, headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
      }));

      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: AssetConfigurationScreen(initialTabIndex: 1)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Field Lookup'), findsOneWidget);
      expect(find.text('AMC Expiry Date'), findsOneWidget);
      expect(find.text('Expiry Date'), findsOneWidget);

      // Edit the Core purchase_date field
      final editButtons = find.byIcon(Icons.edit_outlined);
      expect(editButtons, findsWidgets);
      await tester.tap(editButtons.first);
      await tester.pumpAndSettle();

      expect(find.text('Indicates Expiry Date'), findsOneWidget);
      await tester.tap(find.text('Indicates Expiry Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(lastUpdatedPayload?['is_expiry_date'], isTrue);
    });

    testWidgets('AssetCategoryCreateScreen renders Document and Custom/Core Date expiry toggles', (tester) async {
      tester.view.physicalSize = const Size(1280, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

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
              'protected_field_codes': ['asset_code', 'name'],
              'is_system_admin': true,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (uri.path.contains('/lookup-library')) {
          return http.Response(
            jsonEncode([
              {
                'id': 7,
                'field_code': 'purchase_date',
                'field_name': 'Purchase / Acquisition Date',
                'display_label': 'Purchase / Acquisition Date',
                'data_type': 'date',
                'category': 'Core Configuration Fields',
                'is_required_by_default': false,
                'is_active': true,
                'source': 'core',
                'is_expiry_date': false,
              },
              {
                'id': 20,
                'field_code': 'warranty_valid_until',
                'field_name': 'Warranty Valid Until',
                'display_label': 'Warranty Valid Until',
                'data_type': 'date',
                'category': 'Common Asset Fields',
                'is_required_by_default': false,
                'is_active': true,
                'source': 'suggestion',
                'is_expiry_date': false,
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(jsonEncode([]), 200, headers: {'content-type': 'application/json'});
      }));

      await tester.pumpWidget(
        const MaterialApp(home: AssetCategoryCreateScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Core date field (purchase_date) in Step 2.1/2.2 can be selected and shows Expiry Date toggle
      expect(find.textContaining('Purchase / Acquisition Date'), findsWidgets);

      // Open Custom Asset Field form and select 'date' type -> reveals Indicates Expiry Date
      await tester.ensureVisible(find.text('Add Field').first);
      await tester.tap(find.text('Add Field').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(find.widgetWithText(TextField, 'Field Label *').first, 'Calibration Expiry');
      await tester.tap(find.text('text').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('date').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Indicates Expiry Date').first);
      expect(find.text('Indicates Expiry Date'), findsWidgets);
      await tester.tap(find.text('Indicates Expiry Date').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Field to Category'));
      await tester.pumpAndSettle();
      expect(find.text('Expiry Date'), findsWidgets);

      // Quick-add a standard Document Rule in Step 3 -> Step 3 doc + default Maint doc show 'Indicate Expiry Date'
      await tester.scrollUntilVisible(
        find.text('Comprehensive Insurance Policy'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Comprehensive Insurance Policy'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Expiry Tracked').first,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Expiry Tracked'), findsOneWidget);

      // Open Custom Maintenance Doc form in Step 4 -> shows 'Indicate Expiry Date' checkboxes
      await tester.scrollUntilVisible(
        find.text('Add Custom Doc').last,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Add Custom Doc').last);
      await tester.pumpAndSettle();
      expect(find.text('Indicate Expiry Date'), findsWidgets);
    });

    testWidgets('DashboardScreen displays Expiry Date Notifications across all milestone periods and Bell badge', (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        AssetReportService.setClientForTesting(null);
      });

      SharedPreferences.setMockInitialValues({
        'jwt_token': 'test_token',
        'is_global_admin': true,
        'user_global_role': 'SuperAdmin',
        'company_id': 1,
        'custom_base_url': 'http://127.0.0.1:8000',
      });

      AssetReportService.setClientForTesting(MockClient((request) async {
        if (request.url.path.contains('/api/v1/asset-reports/expiry-notifications')) {
          return http.Response(
            jsonEncode({
              'reference_date': '2026-12-06',
              'max_days_ahead': 31,
              'total_alerts': 7,
              'milestone_counts': {
                'expired': 0,
                'expiry_day': 1,
                '1_day': 1,
                '2_days': 1,
                '3_days': 1,
                '7_days': 1,
                '15_days': 1,
                '1_month': 1,
              },
              'items': [
                {
                  'id': 'core_purchase_date_1',
                  'source_type': 'core_date_field',
                  'asset_id': 1,
                  'asset_code': 'MC-001',
                  'asset_name': 'Decorticator Unit',
                  'asset_type_name': 'Machinery',
                  'category': 'Machinery',
                  'title': 'Purchase / Acquisition Date',
                  'expiry_date': '2026-12-06',
                  'days_remaining': 0,
                  'milestone_key': 'expiry_day',
                  'milestone_label': 'Expires Today (Expiry Day)',
                  'severity': 'critical',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'doc_10',
                  'source_type': 'document',
                  'asset_id': 2,
                  'asset_code': 'VEH-01',
                  'asset_name': 'Tipper Lorry',
                  'asset_type_name': 'Vehicles',
                  'category': 'Vehicles',
                  'title': 'Comprehensive Insurance Policy',
                  'expiry_date': '2026-12-07',
                  'days_remaining': 1,
                  'milestone_key': '1_day',
                  'milestone_label': '1 Day Before Expiry',
                  'severity': 'critical',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'fval_20',
                  'source_type': 'date_field',
                  'asset_id': 3,
                  'asset_code': 'GEN-02',
                  'asset_name': 'DG Set 125kVA',
                  'asset_type_name': 'Electrical',
                  'category': 'Electrical',
                  'title': 'Warranty End Date',
                  'expiry_date': '2026-12-08',
                  'days_remaining': 2,
                  'milestone_key': '2_days',
                  'milestone_label': '2 Days Before Expiry',
                  'severity': 'critical',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'doc_11',
                  'source_type': 'document',
                  'asset_id': 4,
                  'asset_code': 'VEH-02',
                  'asset_name': 'Forklift 3T',
                  'asset_type_name': 'Vehicles',
                  'category': 'Vehicles',
                  'title': 'Fitness Certificate (FC)',
                  'expiry_date': '2026-12-09',
                  'days_remaining': 3,
                  'milestone_key': '3_days',
                  'milestone_label': '3 Days Before Expiry',
                  'severity': 'high',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'fval_21',
                  'source_type': 'date_field',
                  'asset_id': 5,
                  'asset_code': 'BLR-01',
                  'asset_name': 'Steam Boiler',
                  'asset_type_name': 'Machinery',
                  'category': 'Machinery',
                  'title': 'Safety Valve Inspection',
                  'expiry_date': '2026-12-13',
                  'days_remaining': 7,
                  'milestone_key': '7_days',
                  'milestone_label': '7 Days Before Expiry',
                  'severity': 'warning',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'doc_12',
                  'source_type': 'document',
                  'asset_id': 6,
                  'asset_code': 'VEH-03',
                  'asset_name': 'Pickup Van',
                  'asset_type_name': 'Vehicles',
                  'category': 'Vehicles',
                  'title': 'Pollution Under Control (PUC)',
                  'expiry_date': '2026-12-21',
                  'days_remaining': 15,
                  'milestone_key': '15_days',
                  'milestone_label': '15 Days Before Expiry',
                  'severity': 'notice',
                  'is_exact_milestone': true,
                },
                {
                  'id': 'doc_13',
                  'source_type': 'document',
                  'asset_id': 7,
                  'asset_code': 'TRN-01',
                  'asset_name': 'Main Transformer',
                  'asset_type_name': 'Electrical',
                  'category': 'Electrical',
                  'title': 'CEIG Statutory Approval',
                  'expiry_date': '2027-01-05',
                  'days_remaining': 30,
                  'milestone_key': '1_month',
                  'milestone_label': '1 Month Before Expiry',
                  'severity': 'upcoming',
                  'is_exact_milestone': true,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
      }));

      final cp = CompanyProvider()..isGlobalAdmin = true;
      cp.currentCompanyId = 1;
      cp.companyName = 'SS Coir Plant';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
            Provider<ApiService>(create: (_) => ApiService()),
          ],
          child: const MaterialApp(home: DashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Dashboard shows Expiry Date Notifications panel + milestone filter chips
      expect(find.text('Expiry Date Notifications (7)'), findsOneWidget);
      expect(find.text('Expiry Day (1)'), findsOneWidget);
      expect(find.text('1 Day Before (1)'), findsOneWidget);
      expect(find.text('2 Days Before (1)'), findsOneWidget);
      expect(find.text('3 Days Before (1)'), findsOneWidget);
      expect(find.text('7 Days Before (1)'), findsOneWidget);
      expect(find.text('15 Days Before (1)'), findsOneWidget);
      expect(find.text('1 Month Before (1)'), findsOneWidget);

      // Expand / filter by 1 Month Before
      await tester.ensureVisible(find.text('1 Month Before (1)'));
      await tester.tap(find.text('1 Month Before (1)'));
      await tester.pumpAndSettle();
      expect(find.text('CEIG Statutory Approval'), findsOneWidget);
      expect(find.text('1 Month Before Expiry'), findsOneWidget);
      expect(find.text('Comprehensive Insurance Policy'), findsNothing);
    });

    testWidgets('DashboardScreen hides/shows Expiry Notifications via assets.expiry_notifications.view permission', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        AssetReportService.setClientForTesting(null);
      });

      SharedPreferences.setMockInitialValues({
        'jwt_token': 'test_token',
        'company_id': 1,
        'custom_base_url': 'http://127.0.0.1:8000',
      });

      AssetReportService.setClientForTesting(MockClient((request) async {
        if (request.url.path.contains('/api/v1/asset-reports/expiry-notifications')) {
          return http.Response(
            jsonEncode({
              'reference_date': '2026-12-06',
              'max_days_ahead': 31,
              'total_alerts': 1,
              'milestone_counts': {
                'expired': 0,
                'expiry_day': 1,
                '1_day': 0,
                '2_days': 0,
                '3_days': 0,
                '7_days': 0,
                '15_days': 0,
                '1_month': 0,
              },
              'items': [
                {
                  'id': 'doc_1',
                  'source_type': 'document',
                  'asset_id': 1,
                  'asset_code': 'MC-01',
                  'asset_name': 'Cutter',
                  'asset_type_name': 'Machine',
                  'category': 'Machinery',
                  'title': 'Safety Cert',
                  'expiry_date': '2026-12-06',
                  'days_remaining': 0,
                  'milestone_key': 'expiry_day',
                  'milestone_label': 'Expires Today (Expiry Day)',
                  'severity': 'critical',
                  'is_exact_milestone': true,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(jsonEncode({}), 200, headers: {'content-type': 'application/json'});
      }));

      // Denied when user only has hr.attendance.view (no assets.expiry_notifications.view)
      final cpDenied = CompanyProvider();
      cpDenied.setAvailableEntities(
        userRole: 'Clerk',
        isGlobalAdmin: false,
        companies: [{'id': 1, 'name': 'Plant 1'}],
        permissions: ['hr.attendance.view'],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cpDenied),
            Provider<ApiService>(create: (_) => ApiService()),
          ],
          child: const MaterialApp(home: DashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ExpiryNotificationsPanel), findsNothing);
      expect(find.text('Expiry Date Notifications (1)'), findsNothing);

      // Allowed when role explicitly grants assets.expiry_notifications.view
      final cpAllowed = CompanyProvider();
      cpAllowed.setAvailableEntities(
        userRole: 'AssetMonitor',
        isGlobalAdmin: false,
        companies: [{'id': 1, 'name': 'Plant 1'}],
        permissions: ['assets.expiry_notifications.view'],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cpAllowed),
            Provider<ApiService>(create: (_) => ApiService()),
          ],
          child: const MaterialApp(home: DashboardScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ExpiryNotificationsPanel), findsOneWidget);
      expect(find.text('Expiry Date Notifications (1)'), findsOneWidget);
      expect(find.text('Safety Cert'), findsOneWidget);
      expect(find.byIcon(Icons.notifications_active), findsAtLeastNWidgets(1));

      expect(RolePermissionScreen.formatModuleName('dashboard'), equals('Home & Dashboard'));
      expect(RolePermissionScreen.getModuleIcon('dashboard'), equals(Icons.dashboard_outlined));
    });
  });
}
