import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/assets/asset_form_screen.dart';
import 'package:frontend/screens/assets/maintenance_form_screen.dart';
import 'package:frontend/screens/config/asset_configuration_screen.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/asset_config_service.dart';
import 'package:frontend/services/asset_service.dart';
import 'package:frontend/services/transaction_service.dart';

class _SuperAdminProvider extends CompanyProvider {
  _SuperAdminProvider() {
    isGlobalAdmin = true;
    currentRole = 'SuperAdmin';
    userGlobalRole = 'SuperAdmin';
  }

  @override
  bool get isSuperAdmin => true;

  @override
  bool get isOrgAdmin => true;

  @override
  bool hasPermission(String module, String action) => true;
}

class _FakeAssetService extends AssetService {
  final List<Map<String, dynamic>> assets;
  final Map<String, dynamic>? detail;
  final Map<String, dynamic>? maintConfig;

  _FakeAssetService({
    required this.assets,
    this.detail,
    this.maintConfig,
  });

  @override
  Future<List<Map<String, dynamic>>> getAssets({
    int? assetTypeId,
    String? statusFilter,
    String? search,
    bool includeInactive = false,
  }) async =>
      assets;

  @override
  Future<Map<String, dynamic>?> getAssetDetail(int assetId) async => detail;

  @override
  Future<Map<String, dynamic>?> getAssetMaintenanceConfig(int assetId) async => maintConfig;

  @override
  Future<List<Map<String, dynamic>>> listAssetDocuments(int assetId, {bool includeAllVersions = false}) async => [];

  @override
  Future<List<Map<String, dynamic>>> getMaintenancePayments(int maintenanceId) async => [];

  @override
  Future<List<Map<String, dynamic>>> getMaintenanceDocuments(int maintenanceId) async => [];
}

class _FakeConfigService extends AssetConfigService {
  final List<Map<String, dynamic>> types;
  final Map<String, dynamic>? schema;
  final Map<String, dynamic>? maintCfg;

  _FakeConfigService({
    required this.types,
    this.schema,
    this.maintCfg,
  });

  @override
  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async => types;

  @override
  Future<Map<String, dynamic>?> getFormSchema(int assetTypeId, {int? versionId}) async => schema;

  @override
  Future<Map<String, dynamic>?> getCategoryMaintenanceConfig(int assetTypeId) async => maintCfg;

  @override
  Future<bool> checkIsSystemAdmin(BuildContext context) async => true;

  @override
  Future<Map<String, dynamic>?> getDefaultCoreFields() async => {
        'protected_field_codes': ['asset_code', 'name'],
      };
}

class _FakeTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {'name': 'Petty Cash', 'current_balance': 5000.0},
        {'name': 'Current Bank', 'current_balance': 25000.0},
      ];
}

Widget _wrapWithProviders(
  Widget child, {
  Size size = const Size(1280, 800),
  double textScale = 1.0,
}) {
  return MultiProvider(
    providers: [
      Provider<ApiService>(create: (_) => ApiService()),
      ChangeNotifierProvider<CompanyProvider>(create: (_) => _SuperAdminProvider()),
    ],
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt',
      'is_global_admin': true,
      'company_id': 1,
      'company_name': 'SS Coir Mill',
      'company_role': 'SuperAdmin',
      'company_permissions': jsonEncode(['*']),
    });
  });

  tearDown(() {
    AssetConfigService.setClientForTesting(null);
  });

  group('Full-Page Asset & Maintenance Forms', () {
    testWidgets('AssetFormScreen renders structured plain-English sections, Cancel + Save, and preserves edit values', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fakeAssetSvc = _FakeAssetService(
        assets: [],
        detail: {
          'id': 10,
          'asset_type_id': 1,
          'asset_code': 'FIB-001',
          'name': 'Fiber Decorticator',
          'model': 'FD-200',
          'purchase_cost': 450000.0,
          'salvage_value': 35000.0,
          'status': 'Active',
          'field_values': [],
        },
      );
      final fakeConfigSvc = _FakeConfigService(
        types: [
          {'id': 1, 'name': 'Fiber Machineries', 'category': 'Machinery', 'code': 'FIBER_MACH'},
        ],
        schema: {
          'asset_type': {
            'id': 1,
            'name': 'Fiber Machineries',
            'category': 'Machinery',
            'show_core_specifications': true,
          },
          'sections': [
            {
              'section': {'id': 1, 'name': 'Technical Specs'},
              'fields': [
                {'id': 101, 'field_name': 'Motor Power', 'field_code': 'motor_hp', 'field_type': 'number', 'unit': 'HP'},
              ],
            }
          ],
          'unsectioned_fields': [],
          'document_requirements': [],
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          AssetFormScreen(
            asset: const {'id': 10, 'asset_type_id': 1, 'asset_code': 'FIB-001'},
            assetService: fakeAssetSvc,
            configService: fakeConfigSvc,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Structured sections without [Core] or Unified Specifications jargon
      expect(find.text('Basic Details & Category'), findsOneWidget);
      expect(find.text('Acquisition & Valuation'), findsOneWidget);
      expect(find.text('Fiber Machineries Specifications'), findsOneWidget);
      expect(find.textContaining('[Core]'), findsNothing);
      expect(find.text('Unified Specifications'), findsNothing);

      // Visible Cancel and Save actions
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('SAVE ASSET CHANGES'), findsOneWidget);

      // Preserved purchase_cost and salvage_value on edit
      expect(find.text('450000.0'), findsOneWidget);
      expect(find.text('35000.0'), findsOneWidget);
    });

    testWidgets('MaintenanceFormScreen opens as full-page Scaffold, totals Service Items + Particulars, hides redundant manual cost fields', (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final fakeAssetSvc = _FakeAssetService(
        assets: [
          {'id': 10, 'name': 'Bale Press #1', 'asset_code': 'AST-001', 'asset_type_id': 1, 'asset_type_name': 'Machinery'},
        ],
        detail: {
          'id': 10,
          'name': 'Bale Press #1',
          'asset_code': 'AST-001',
          'asset_type_id': 1,
          'asset_type_name': 'Machinery',
          'field_values': [],
        },
        maintConfig: {
          'asset_code': 'AST-001',
          'asset_name': 'Bale Press #1',
          'is_maintenance_enabled': true,
          'fields': [
            {'field_name': 'Labour Cost', 'field_code': 'labour_cost', 'field_type': 'currency'},
            {'field_name': 'Parts Cost', 'field_code': 'parts_cost', 'field_type': 'currency'},
            {'field_name': 'Meter Reading', 'field_code': 'meter_reading', 'field_type': 'number'},
          ],
          'document_requirements': [],
        },
      );
      final fakeConfigSvc = _FakeConfigService(
        types: const [],
        maintCfg: {
          'is_maintenance_enabled': true,
          'fields': [
            {'field_name': 'Labour Cost', 'field_code': 'labour_cost', 'field_type': 'currency'},
            {'field_name': 'Parts Cost', 'field_code': 'parts_cost', 'field_type': 'currency'},
            {'field_name': 'Meter Reading', 'field_code': 'meter_reading', 'field_type': 'number'},
          ],
          'document_requirements': [],
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          MaintenanceFormScreen(
            preselectedAssetId: 10,
            assetService: fakeAssetSvc,
            configService: fakeConfigSvc,
            txnService: _FakeTxnService(),
          ),
          size: const Size(412, 915),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      // Must render as a full page (Scaffold, NO AlertDialog)
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Log Asset Maintenance'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('LOG MAINTENANCE'), findsOneWidget);

      // Redundant manual Labour Cost / Parts Cost fields must stay hidden on new entries
      expect(find.text('Labour Cost'), findsNothing);
      expect(find.text('Parts Cost'), findsNothing);
      expect(find.textContaining('Meter Reading'), findsWidgets);

      // Add 1 Service Item and 1 Particular, verify totals
      final verticalScroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ).first;
      await tester.scrollUntilVisible(find.text('Add Item'), 120, scrollable: verticalScroll);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add Item'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Item'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Enter qty').first,
        '2',
      );
      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Unit rate').first,
        '750',
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('Add Particular'), 120, scrollable: verticalScroll);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add Particular'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Particular'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Enter amount').first,
        '500',
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('1500.00'), findsWidgets);
      expect(find.textContaining('500.00'), findsWidgets);
      expect(find.textContaining('2000.00'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Asset Configuration & Cost Price Clarification UI', () {
    testWidgets('AssetConfigurationScreen Field Lookup clarifies Asset Purchase & Valuation vs Maintenance', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      AssetConfigService.setClientForTesting(
        MockClient((req) async {
          final p = req.url.path;
          const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
          if (p.endsWith('/types')) {
            return http.Response.bytes(utf8.encode(jsonEncode([])), 200, headers: jsonHeaders);
          }
          if (p.endsWith('/core-fields/defaults')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'protected_field_codes': ['asset_code', 'name'],
                'core_fields': [
                  {
                    'field_name': 'Asset Purchase Cost',
                    'field_code': 'purchase_cost',
                    'field_type': 'currency',
                    'unit': '₹',
                    'description': 'Original acquisition price used for Asset Valuation & TCO (NOT maintenance expense)',
                  },
                ],
              })),
              200,
              headers: jsonHeaders,
            );
          }
          if (p.endsWith('/lookup-library')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode([
                {
                  'id': 9,
                  'category': 'Common Asset Fields',
                  'field_name': 'Landed Cost',
                  'field_code': 'common_landed_cost',
                  'display_label': 'Asset Total Landed Cost (₹)',
                  'data_type': 'currency',
                  'unit': 'INR',
                  'description': 'Asset acquisition & valuation cost — NOT maintenance expense',
                  'is_active': true,
                  'source': 'suggestion',
                },
              ])),
              200,
              headers: jsonHeaders,
            );
          }
          return http.Response('{}', 200, headers: jsonHeaders);
        }),
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          const AssetConfigurationScreen(initialTabIndex: 1),
          size: const Size(390, 844),
          textScale: 1.3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Field Lookup Catalog'), findsOneWidget);
      expect(find.text('Add Field'), findsOneWidget);
      final verticalListScroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ).first;
      await tester.scrollUntilVisible(
        find.text('Asset Purchase & Valuation'),
        150,
        scrollable: verticalListScroll,
      );
      expect(find.text('Asset Purchase & Valuation'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AssetCategoryCreateScreen blocks duplicate fields and omits manual Labour/Parts cost chips', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      AssetConfigService.setClientForTesting(
        MockClient((req) async {
          final p = req.url.path;
          if (p.endsWith('/types')) return http.Response(jsonEncode([]), 200);
          if (p.endsWith('/core-fields/defaults')) {
            return http.Response(
              jsonEncode({
                'protected_field_codes': ['asset_code', 'name'],
                'core_fields': [
                  {'field_name': 'Asset Code', 'field_code': 'asset_code', 'field_type': 'text', 'is_required': true},
                  {'field_name': 'Asset Name', 'field_code': 'name', 'field_type': 'text', 'is_required': true},
                ],
              }),
              200,
            );
          }
          if (p.endsWith('/lookup-library')) return http.Response(jsonEncode([]), 200);
          return http.Response('{}', 200);
        }),
      );

      await tester.pumpWidget(_wrapWithProviders(const AssetCategoryCreateScreen(), size: const Size(900, 900)));
      await tester.pumpAndSettle();

      expect(find.text('Create Asset Category'), findsWidgets);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Labour Cost'), findsNothing);
      expect(find.text('Parts Cost'), findsNothing);

      // Open Add Field form and add a custom field
      final pageScroll = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ).first;
      await tester.scrollUntilVisible(find.text('Add Field'), 150, scrollable: pageScroll);
      await tester.ensureVisible(find.text('Add Field'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Field'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.widgetWithText(TextField, 'Field Label *').first,
        120,
        scrollable: pageScroll,
      );
      await tester.ensureVisible(find.widgetWithText(TextField, 'Field Label *').first);
      await tester.enterText(find.widgetWithText(TextField, 'Field Label *').first, 'Drum RPM');
      await tester.scrollUntilVisible(find.text('Add Field to Category'), 120, scrollable: pageScroll);
      await tester.ensureVisible(find.text('Add Field to Category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Field to Category'));
      await tester.pumpAndSettle();

      expect(find.text('Drum RPM'), findsWidgets);

      // Attempt to add duplicate field with different casing -> blocked with SnackBar
      await tester.scrollUntilVisible(find.text('Add Field'), -150, scrollable: pageScroll);
      await tester.ensureVisible(find.text('Add Field'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Field'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.widgetWithText(TextField, 'Field Label *').first,
        120,
        scrollable: pageScroll,
      );
      await tester.ensureVisible(find.widgetWithText(TextField, 'Field Label *').first);
      await tester.enterText(find.widgetWithText(TextField, 'Field Label *').first, 'drum rpm');
      await tester.scrollUntilVisible(find.text('Add Field to Category'), 120, scrollable: pageScroll);
      await tester.ensureVisible(find.text('Add Field to Category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Field to Category'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Duplicate field'), findsOneWidget);
    });
  });
}
