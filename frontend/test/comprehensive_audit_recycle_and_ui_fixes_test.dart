import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/admin/audit_log_screen.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/admin/user_management_screen.dart';
import 'package:frontend/screens/billing_screen.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/services/transaction_service.dart';
import 'package:frontend/widgets/appearance_format_settings_sections.dart';
import 'package:frontend/widgets/styled_tab_bar.dart';

class _TestSuperProvider extends CompanyProvider {
  _TestSuperProvider() {
    isGlobalAdmin = true;
    userGlobalRole = 'SuperAdmin';
    currentRole = 'SuperAdmin';
    currentOrgId = 1;
    currentOrgName = 'SS Coir Org';
    currentCompanyId = 1;
    companyName = 'SS Coir Mill';
    setAvailableEntities(
      orgs: const [
        {'id': 1, 'organization_id': 1, 'org_name': 'SS Coir Org', 'name': 'SS Coir Org'},
      ],
      companies: const [
        {'id': 1, 'name': 'SS Coir Mill', 'organisation_id': 1, 'organization_id': 1},
      ],
      permissions: const ['*'],
    );
  }
}

class _ComprehensiveFakeApi extends ApiService {
  List<int>? lastBulkRestoredIds;
  List<Map<String, dynamic>>? lastReversedItems;

  @override
  Future<Map<String, dynamic>> fetchPaginatedAuditLogs({
    int? companyId,
    int? organisationId,
    int? userId,
    String? action,
    String? entityType,
    String? module,
    String? entityId,
    String? dateFrom,
    String? dateTo,
    String? search,
    bool reversibleOnly = false,
    int limit = 50,
    int offset = 0,
  }) async {
    return {
      'items': [
        {
          'id': 101,
          'action': 'UPDATE',
          'action_label': 'Updated',
          'module': 'Billing & Operations',
          'entity_type': 'vendors',
          'entity_name': 'Vendor',
          'entity_label': 'Kaveri Fibre Suppliers',
          'entity_id': '95001',
          'company_name': 'SS Coir Mill',
          'actor_name': 'Sreekumar Admin',
          'username': 'sreekumar',
          'actor_profile_pic': null,
          'summary': 'Updated Vendor Kaveri Fibre Suppliers',
          'changes': [
            {
              'field_key': 'phone',
              'field': 'Phone',
              'before': '9000000000',
              'after': '9876543210',
            }
          ],
          'created_at': '2026-12-26T10:30:00Z',
          'is_reversible': false,
        },
        {
          'id': 102,
          'action': 'CREATE',
          'action_label': 'Created',
          'module': 'Financial Ledger',
          'entity_type': 'transactions',
          'entity_name': 'Ledger Transaction',
          'entity_label': 'Cash Receipt #95001',
          'entity_id': '95001',
          'company_name': 'SS Coir Mill',
          'actor_name': 'Ravi Clerk',
          'username': 'ravi',
          'actor_profile_pic': null,
          'summary': 'Recorded receipt of 500.00 in Cash',
          'changes': [],
          'created_at': '2026-12-26T11:00:00Z',
          'is_reversible': true,
        },
      ],
      'total': 2,
      'limit': limit,
      'offset': offset,
      'filter_options': {
        'actions': ['UPDATE', 'CREATE'],
        'modules': ['Billing & Operations', 'Financial Ledger'],
        'entity_types': ['vendors', 'transactions'],
        'actors': [
          {'user_id': 1, 'name': 'Sreekumar Admin', 'username': 'sreekumar'},
        ],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> fetchRecycleBinItems({
    int? companyId,
    String status = 'BINNED',
    bool? restorableOnly,
    String? module,
    String? entityType,
    int? userId,
    String? dateFrom,
    String? dateTo,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    return {
      'items': [
        {
          'id': 501,
          'module': 'Billing & Operations',
          'entity_type': 'vendors',
          'entity_name': 'Vendor',
          'entity_id': '95001',
          'entity_label': 'Kaveri Fibre Suppliers',
          'status': 'BINNED',
          'restore_strategy': 'restore_record',
          'summary': 'Deleted Vendor Kaveri Fibre Suppliers',
          'deleted_by_name': 'Sreekumar Admin',
          'deleted_by_username': 'sreekumar',
          'deleted_at': '2026-12-26T11:15:00Z',
          'snapshot_preview': {'name': 'Kaveri Fibre Suppliers', 'phone': '9876543210'},
        },
      ],
      'total': 1,
      'limit': limit,
      'offset': offset,
    };
  }

  @override
  Future<Map<String, dynamic>> bulkRestoreRecycleBinItems(List<int> ids, {int? companyId}) async {
    lastBulkRestoredIds = List<int>.from(ids);
    return {'status': 'restored', 'restored_count': ids.length};
  }

  @override
  Future<Map<String, dynamic>> reverseAuditRecords(List<Map<String, dynamic>> items, {int? companyId}) async {
    lastReversedItems = List<Map<String, dynamic>>.from(items);
    return {'status': 'reversed', 'reversed_count': items.length};
  }

  @override
  Future<List<Map<String, dynamic>>> fetchSystemPermissions() async => [
        {
          'id': 1,
          'permission_code': 'system.audit.view',
          'name': 'View Activity History & Audit Trail',
          'module': 'system',
          'screen': 'Audit Trail & Recycle Bin',
          'action': 'view',
          'description': 'View human-readable activity logs.',
          'scope': 'company',
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchRoles({int? companyId, String? scope}) async => [
        {'id': 2, 'name': 'Accounts Clerk', 'code': 'CLERK', 'scope': 'company', 'organisation_id': 1, 'is_system_role': false},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchCompanies({int? organisationId}) async => [
        {'id': 1, 'name': 'SS Coir Mill', 'organisation_id': 1, 'organization_id': 1},
      ];

  @override
  Future<List<dynamic>> getUsers({int? organisationId, int? companyId, int limit = 500}) async => [
        {'id': 10, 'username': 'ravi_clerk', 'name': 'Ravi Kumar', 'role': 'Accounts Clerk', 'organization_id': 1, 'company_id': 1},
        {'id': 11, 'username': 'meena_mgr', 'name': 'Meena Devi', 'role': 'Factory Manager', 'organization_id': 1, 'company_id': 1},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchUserRoleAssignments({int? companyId, int? userId}) async => [
        {'user_id': 10, 'role_id': 2, 'company_id': 1, 'is_active': true, 'status': 'Active'},
      ];

  @override
  Future<List<int>> fetchRolePermissions(int roleId) async => [1];

  @override
  Future<Map<String, dynamic>?> fetchUserEffectivePermissionsReport(int userId, {int? companyId}) async {
    return {
      'user_id': userId,
      'username': userId == 10 ? 'ravi_clerk' : 'meena_mgr',
      'name': userId == 10 ? 'Ravi Kumar' : 'Meena Devi',
      'company_id': companyId ?? 1,
      'role_name': 'Accounts Clerk',
      'assigned_role_name': 'Accounts Clerk',
      'role_scope': 'company',
      'is_system_admin': false,
      'is_read_only': false,
      'assigned_roles': [
        {'role_id': 2, 'role_name': 'Accounts Clerk', 'role_scope': 'company', 'company_name': 'SS Coir Mill'},
      ],
      'effective_permissions': ['system.audit.view'],
      'capabilities': [
        {
          'code': 'system.audit.view',
          'name': 'View Activity History & Audit Trail',
          'module': 'System Administration',
          'screen': 'Audit Trail & Recycle Bin',
          'action': 'view',
          'description': 'View human-readable activity logs.',
        }
      ],
    };
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await FormatService.instance.resetToDefaults(clearGlobal: true);
  });

  testWidgets('AuditLogScreen renders humanized diffs, reversal flow & bulk restore', (tester) async {
    final fakeApi = _ComprehensiveFakeApi();
    final cp = _TestSuperProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: AuditLogScreen(apiService: fakeApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Activity History'), findsOneWidget);
    expect(find.text('Sreekumar Admin'), findsOneWidget);
    expect(find.text('Updated Vendor Kaveri Fibre Suppliers'), findsOneWidget);
    expect(find.textContaining('Phone: 9000000000 -> 9876543210'), findsOneWidget);
    expect(find.text('Compensating Reversal'), findsOneWidget);

    // Trigger compensating reversal
    await tester.tap(find.text('Compensating Reversal'));
    await tester.pumpAndSettle();
    expect(find.text('Create Compensating Reversal?'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      ).first,
      'Duplicate entry cleanup',
    );
    await tester.tap(find.text('Create Reversal'));
    await tester.pumpAndSettle();
    expect(fakeApi.lastReversedItems, isNotNull);
    expect(fakeApi.lastReversedItems!.first['entity_type'], 'transactions');

    // Switch to Safe Recycle Bin tab and bulk-restore selected item
    await tester.tap(find.textContaining('Safe Recycle Bin'));
    await tester.pumpAndSettle();
    expect(find.text('Kaveri Fibre Suppliers'), findsOneWidget);

    final cb = find.byType(Checkbox).last;
    await tester.tap(cb);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recycle_bin_bulk_restore_btn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Restore 1 Selected Record'), findsOneWidget);
    await tester.tap(find.text('Restore 1'));
    await tester.pumpAndSettle();
    expect(fakeApi.lastBulkRestoredIds, equals([501]));
  });

  testWidgets('RolePermissionScreen User Effective Capabilities shows eligible users & plain capabilities', (tester) async {
    final fakeApi = _ComprehensiveFakeApi();
    final cp = _TestSuperProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: RolePermissionScreen(apiService: fakeApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('User Effective Capabilities'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Eligible Users'), findsWidgets);
    expect(find.text('Ravi Kumar'), findsWidgets);
    expect(find.text('Meena Devi'), findsWidgets);
    expect(find.textContaining('Primary Role: Accounts Clerk'), findsOneWidget);
    expect(find.text('Granted Business Capabilities (Plain-Language Breakdown)'), findsOneWidget);
    expect(find.text('View Activity History & Audit Trail'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Format & Appearance sections all default collapsed cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(380, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _TestSuperProvider();
    final fakeApi = _ComprehensiveFakeApi();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: FormatSettingsPanel(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Data & Currency Format'), findsOneWidget);
    expect(find.text('Round-Off Settings'), findsOneWidget);
    expect(find.text('A. Font Style'), findsOneWidget);
    // Sections must start collapsed so inner Round-Off subsection label stays hidden until expanded
    expect(find.text('1. HR & Payroll → Conversion Rate'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('DailyLedgerScreen shows inline Search bar and Add Transaction button without overflow', (tester) async {
    tester.view.physicalSize = const Size(380, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _TestSuperProvider();
    final fakeApi = _ComprehensiveFakeApi();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: MaterialApp(
          home: DailyLedgerScreen(txnService: TransactionService()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('daily_ledger_inline_search')), findsOneWidget);
    expect(find.byKey(const Key('daily_ledger_add_txn_btn')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BillingScreen renders aligned module tabs cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _TestSuperProvider();
    final fakeApi = _ComprehensiveFakeApi();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(
          home: BillingScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Purchases'), findsWidgets);
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('Sales'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('UserManagementScreen displays Profile Photo controls inside Add User dialog cleanly', (tester) async {
    tester.view.physicalSize = const Size(420, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _TestSuperProvider();
    final fakeApi = _ComprehensiveFakeApi();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(
          home: UserManagementScreen(isEmbedded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add User Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Profile Photo'), findsOneWidget);
    expect(find.text('Choose Photo'), findsOneWidget);
    expect(find.text('Take Photo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AuditLogScreen handles dict filter_options without assertion crash, searchable picker, detail dialog & snapshot-only recycle bin', (tester) async {
    tester.view.physicalSize = const Size(1100, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final liveApi = _LiveShapedAuditFakeApi();
    final cp = _TestSuperProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: liveApi),
        ],
        child: MaterialApp(
          home: AuditLogScreen(apiService: liveApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Filters with dict-shaped options & multiple actors (previously threw DropdownButton Assertion failed)
    await tester.tap(find.byKey(const Key('audit_toggle_filters_btn')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Select User dropdown using backend 'id' key
    await tester.tap(find.byKey(const Key('audit_user_filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ravi Kumar').last);
    await tester.pumpAndSettle();
    expect(liveApi.lastRequestedUserId, equals(22));

    // Action picker has > 8 choices -> opens searchable picker dialog
    await tester.tap(find.byKey(const Key('audit_action_filter')));
    await tester.pumpAndSettle();
    expect(find.text('Select Action'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Payroll Payment Recorded')));
    await tester.pumpAndSettle();
    expect(liveApi.lastRequestedAction, equals('PAYROLL_PAYMENT_RECORDED'));

    // Hide and reopen filters -> selections remain intact
    await tester.tap(find.byKey(const Key('audit_toggle_filters_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audit_toggle_filters_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Payroll Payment Recorded'), findsWidgets);

    // Tap activity item to inspect user-friendly Record Detail Dialog
    await tester.tap(find.text('Recorded payroll payment for Muthu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Performed by'), findsOneWidget);
    expect(find.text('Business Details & Figures'), findsOneWidget);
    expect(find.text('Compensating Reversal Available'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Switch to Safe Recycle Bin tab -> shows Reactivate item + SNAPSHOT ONLY item + Restorable filter chip
    await tester.tap(find.textContaining('Safe Recycle Bin'));
    await tester.pumpAndSettle();
    expect(find.text('Office Furniture (111)'), findsOneWidget);
    expect(find.text('DECOMMISSIONED'), findsOneWidget);
    expect(find.text('Reactivate'), findsOneWidget);
    expect(find.text('Payroll #44'), findsOneWidget);
    expect(find.text('SNAPSHOT ONLY'), findsOneWidget);
    expect(find.textContaining('Recorded before Safe Recycle Bin was enabled'), findsOneWidget);
    await tester.tap(find.byKey(const Key('bin_chip_restorable')));
    await tester.pumpAndSettle();
    expect(liveApi.lastRestorableOnly, isTrue);
    expect(find.text('Office Furniture (111)'), findsOneWidget);
    expect(find.text('Payroll #44'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Primary and Secondary AppStyledTabBar strips render distinct backgrounds aligned at left edge', (tester) async {
    tester.view.physicalSize = const Size(900, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final cp = _TestSuperProvider();
    final fakeApi = _ComprehensiveFakeApi();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          Provider<ApiService>.value(value: fakeApi),
        ],
        child: const MaterialApp(
          home: BillingScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final bars = find.byType(AppStyledTabBar);
    expect(bars, findsNWidgets(2));
    final tabBars = tester.widgetList<TabBar>(find.byType(TabBar)).toList();
    expect(tabBars.length, equals(2));
    for (final tb in tabBars) {
      expect(tb.isScrollable, isFalse);
      expect(tb.tabAlignment, equals(TabAlignment.fill));
    }
    final tbRects = find.byType(TabBar).evaluate().map((e) => (e.renderObject as RenderBox).localToGlobal(Offset.zero) & (e.renderObject as RenderBox).size).toList();
    expect(tbRects[0].left, equals(tbRects[1].left));
    expect(tbRects[0].right, equals(tbRects[1].right));
    expect(tbRects[0].width, greaterThan(850.0));
    final r1 = tester.getRect(bars.first);
    final r2 = tester.getRect(bars.last);
    final topRect = r1.top <= r2.top ? r1 : r2;
    final bottomRect = r1.top <= r2.top ? r2 : r1;
    expect(topRect.left, equals(bottomRect.left));
    expect(topRect.right, equals(bottomRect.right));
    expect(topRect.width, equals(900.0));
    expect(bottomRect.width, equals(900.0));
    expect(bottomRect.top, greaterThanOrEqualTo(topRect.bottom - 1.0));
    expect(tester.takeException(), isNull);
  });
}

class _LiveShapedAuditFakeApi extends _ComprehensiveFakeApi {
  int? lastRequestedUserId;
  String? lastRequestedAction;
  bool lastReversibleOnly = false;
  bool? lastRestorableOnly;

  @override
  Future<Map<String, dynamic>> fetchPaginatedAuditLogs({
    int? companyId,
    int? organisationId,
    int? userId,
    String? action,
    String? entityType,
    String? module,
    String? entityId,
    String? dateFrom,
    String? dateTo,
    String? search,
    bool reversibleOnly = false,
    int limit = 50,
    int offset = 0,
  }) async {
    lastRequestedUserId = userId;
    lastRequestedAction = action;
    lastReversibleOnly = reversibleOnly;
    return {
      'items': [
        {
          'id': 301,
          'action': 'PAYROLL_PAYMENT_RECORDED',
          'action_label': 'Payroll Payment Recorded',
          'module': 'HR & Payroll',
          'entity_type': 'payrolls',
          'entity_name': 'Payroll',
          'entity_label': 'Muthu Payroll',
          'entity_id': '88',
          'company_name': 'SS Coir Mill',
          'actor_name': 'Sreekumar Admin',
          'username': 'sreekumar',
          'actor_profile_pic': null,
          'summary': 'Recorded payroll payment for Muthu',
          'after_data': {'net_salary': 5000, 'paid_amount': 5000, 'payment_account': 'Cash'},
          'changes': [
            {'field_key': 'paid_amount', 'field': 'Paid Amount', 'before': '0', 'after': '5000'},
          ],
          'created_at': '2026-12-26T12:00:00Z',
          'is_reversible': true,
          'reversibility_reason': 'Credits back the paid salary to payment account(s) and reopens Unpaid balance.',
        },
      ],
      'total': 1,
      'limit': limit,
      'offset': offset,
      'filter_options': {
        'actions': [
          {'code': 'CREATE', 'label': 'Created'},
          {'code': 'UPDATE', 'label': 'Updated'},
          {'code': 'DELETE', 'label': 'Deleted'},
          {'code': 'PAYMENT', 'label': 'Payment Recorded'},
          {'code': 'PAYROLL_CALCULATED', 'label': 'Payroll Calculated'},
          {'code': 'PAYROLL_PAYMENT_RECORDED', 'label': 'Payroll Payment Recorded'},
          {'code': 'EMPLOYEE_ADVANCE_CREATED', 'label': 'Employee Advance Created'},
          {'code': 'COMPENSATING_REVERSAL', 'label': 'Compensating Reversal'},
          {'code': 'UPSERT_OPENING_BALANCE', 'label': 'Opening Balance Updated'},
        ],
        'modules': ['Billing & Operations', 'HR & Payroll', 'Asset Management'],
        'entity_types': [
          {'code': 'payrolls', 'label': 'Payroll', 'module': 'HR & Payroll'},
          {'code': 'asset_maintenance_records', 'label': 'Asset Maintenance', 'module': 'Asset Management'},
        ],
        'actors': [
          {'id': 1, 'username': 'sreekumar', 'name': 'Sreekumar Admin'},
          {'id': 22, 'username': 'ravi', 'name': 'Ravi Kumar'},
        ],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> fetchRecycleBinItems({
    int? companyId,
    String status = 'BINNED',
    bool? restorableOnly,
    String? module,
    String? entityType,
    int? userId,
    String? dateFrom,
    String? dateTo,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    lastRestorableOnly = restorableOnly;
    final allItems = [
        {
          'id': 601,
          'module': 'Asset Management',
          'entity_type': 'universal_assets',
          'entity_name': 'Asset',
          'entity_id': '40',
          'entity_label': 'Office Furniture (111)',
          'status': 'BINNED',
          'restore_strategy': 'reactivate',
          'can_restore': true,
          'summary': "Decommissioned asset 'Office Furniture' (111) — reactivating restores it to Active Assets.",
          'deleted_by_name': 'System',
          'deleted_by_username': 'system',
          'deleted_at': '2026-12-20T09:00:00Z',
          'snapshot_preview': {'name': 'Office Furniture', 'asset_code': '111', 'status': 'Decommissioned'},
        },
        {
          'id': 602,
          'module': 'HR & Payroll',
          'entity_type': 'payrolls',
          'entity_name': 'Payroll',
          'entity_id': '44',
          'entity_label': 'Payroll #44',
          'status': 'BINNED',
          'restore_strategy': 'unsupported_partial_snapshot',
          'can_restore': false,
          'non_restorable_reason': 'Recorded before Safe Recycle Bin was enabled — only summary fields exist in historical audit logs, so auto-restore is blocked to prevent incomplete data.',
          'summary': 'Deleted Payroll #44 (Historical audit log captured summary fields only)',
          'deleted_by_name': 'Sreekumar Admin',
          'deleted_by_username': 'sreekumar',
          'deleted_at': '2026-12-18T10:00:00Z',
          'snapshot_preview': {'net_salary': 4500.0},
        },
      ];
    final filtered = restorableOnly == null
        ? allItems
        : allItems.where((x) => (x['can_restore'] == true) == restorableOnly).toList();
    return {
      'items': filtered,
      'total': filtered.length,
      'restorable_count': 1,
      'snapshot_only_count': 1,
      'limit': limit,
      'offset': offset,
    };
  }
}
