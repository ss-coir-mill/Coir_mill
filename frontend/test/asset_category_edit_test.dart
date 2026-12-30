import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config/asset_category_create_screen.dart';
import 'package:frontend/services/asset_config_service.dart';

class _TestAdminProvider extends CompanyProvider {
  _TestAdminProvider() {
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

class _FakeCategoryEditConfigService extends AssetConfigService {
  Map<String, dynamic>? lastUpdatePayload;

  @override
  bool checkIsSystemAdminSync(BuildContext context) => true;

  @override
  Future<bool> checkIsSystemAdmin(BuildContext context) async => true;

  @override
  Future<Map<String, dynamic>?> getDefaultCoreFields() async => {
        'protected_field_codes': ['asset_code', 'name'],
      };

  @override
  Future<List<Map<String, dynamic>>> getLookupLibrary({
    String? category,
    String? subtype,
    String? dataType,
    String? search,
    String? source,
    bool includeCore = false,
    bool includeInactive = false,
  }) async =>
      [
        {
          'id': 125,
          'field_name': 'Asset Picture',
          'display_label': 'Asset Picture',
          'field_code': 'asset_picture',
          'data_type': 'asset_picture',
          'category': 'Common Asset Fields',
          'source': 'suggestion',
          'is_required_by_default': false,
        },
        {
          'id': 119,
          'field_name': 'Fuel Type',
          'display_label': 'Fuel Type',
          'field_code': 'fuel_type',
          'data_type': 'text',
          'category': 'Logistics & Transport Vehicles',
          'source': 'suggestion',
          'is_required_by_default': false,
        },
      ];

  @override
  Future<Map<String, dynamic>?> getCategoryFullConfig(int typeId) async => {
        'category': {
          'id': typeId,
          'name': 'Vehicle',
          'code': 'VEHICLE',
          'category': 'Vehicle',
          'icon': 'directions_car',
          'is_maintenance_enabled': false,
          'show_core_specifications': true,
        },
        'core_fields': [
          {
            'field_name': 'Asset Code / Registration No',
            'field_code': 'asset_code',
            'field_type': 'text',
            'is_required': true,
            'is_locked': true,
            'is_admin_protected': true,
          },
          {
            'field_name': 'Asset Name / Title',
            'field_code': 'name',
            'field_type': 'text',
            'is_required': true,
            'is_locked': true,
            'is_admin_protected': true,
          },
        ],
        'asset_fields': [
          {
            'id': 1734,
            'field_name': 'Asset Picture',
            'field_code': 'asset_picture',
            'field_type': 'asset_picture',
            'lookup_field_id': null,
            'is_required': false,
            'sort_order': 0,
            'source': 'custom',
          },
          {
            'id': 1735,
            'field_name': 'Fuel Type',
            'field_code': 'fuel_type',
            'field_type': 'text',
            'lookup_field_id': 119,
            'is_required': false,
            'sort_order': 1,
            'source': 'library',
          },
        ],
        'asset_document_requirements': <Map<String, dynamic>>[],
        'maintenance_fields': <Map<String, dynamic>>[],
        'maintenance_document_requirements': <Map<String, dynamic>>[],
      };

  @override
  Future<List<Map<String, dynamic>>> getAssetTypes({bool includeInactive = false}) async => [
        {
          'id': 146,
          'name': 'Vehicle',
          'code': 'VEHICLE',
          'category': 'Vehicle',
          'is_active': true,
        },
      ];

  @override
  Future<Map<String, dynamic>?> updateUnifiedAssetCategory(int typeId, Map<String, dynamic> payload) async {
    lastUpdatePayload = payload;
    return {
      'id': typeId,
      'name': payload['name'],
      'code': 'VEHICLE',
      'category': payload['category'],
      'current_version': 8,
    };
  }
}

void main() {
  testWidgets('Editing field unit/required in existing category does not trigger duplicate error and persists changes', (tester) async {
    SharedPreferences.setMockInitialValues({'jwt_token': 'tok', 'company_id': 100008});
    final fakeConfig = _FakeCategoryEditConfigService();

    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ChangeNotifierProvider<CompanyProvider>(
        create: (_) => _TestAdminProvider(),
        child: MaterialApp(
          home: AssetCategoryCreateScreen(
            categoryToEdit: const {
              'id': 146,
              'name': 'Vehicle',
              'code': 'VEHICLE',
              'category': 'Vehicle',
              'icon': 'directions_car',
              'is_maintenance_enabled': false,
            },
            configService: fakeConfig,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Scroll down to 2.2 Configured Asset Fields so the Edit button is built
    final pageScroll = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    ).first;
    await tester.scrollUntilVisible(find.text('Fuel Type'), 250, scrollable: pageScroll);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Edit').last, 200, scrollable: pageScroll);
    await tester.pumpAndSettle();

    // Open Edit Field dialog for Fuel Type (keeping same name, adding unit)
    final editButtons = find.text('Edit');
    expect(editButtons, findsWidgets);
    await tester.ensureVisible(editButtons.last);
    await tester.tap(editButtons.last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Edit Field: Fuel Type'), findsOneWidget);
    final unitField = find.widgetWithText(TextField, 'Unit (Optional)');
    await tester.enterText(unitField, 'Liters');
    await tester.tap(find.text('Save Field'));
    await tester.pumpAndSettle();

    expect(find.textContaining('already exists in this category'), findsNothing);
    expect(find.textContaining('(Liters)'), findsOneWidget);

    // Save Changes should invoke updateUnifiedAssetCategory without false duplicate error
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();

    expect(fakeConfig.lastUpdatePayload, isNotNull);
    final fields = fakeConfig.lastUpdatePayload!['fields'] as List<dynamic>;
    final fuel = fields.firstWhere((f) => f['field_code'] == 'fuel_type');
    expect(fuel['unit'], 'Liters');
  });
}
