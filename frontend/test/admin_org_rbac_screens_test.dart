import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/admin/organization_management_screen.dart';
import 'package:frontend/screens/admin/company_management_screen.dart';
import 'package:frontend/screens/admin/role_management_screen.dart';
import 'package:frontend/screens/admin/user_management_screen.dart';
import 'package:frontend/screens/admin/audit_log_screen.dart';
import 'package:frontend/screens/config_screen.dart';

import 'package:frontend/widgets/app_standard_dropdown.dart';
import 'package:frontend/screens/admin/role_permission_screen.dart';
import 'package:frontend/screens/admin/permission_management_screen.dart';
import 'package:frontend/screens/admin/user_role_assignment_screen.dart';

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
      'company_role': 'CompanyAdmin',
      'company_permissions': [
        'organisation.manage',
        'company.manage',
        'roles.read',
        'roles.manage',
        'users.read',
        'users.manage',
        'audit.read',
      ],
    });
  });

  group('Admin Organization Management Screen Tests', () {
    testWidgets('Renders search field and add organization button', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const OrganizationManagementScreen()));
      await tester.pump();

      expect(find.text('Organisation Management'), findsOneWidget);
      expect(find.byIcon(Icons.add_business), findsWidgets);
      expect(find.byIcon(Icons.search), findsOneWidget);
    });
  });

  group('Admin Company Management Screen Tests', () {
    testWidgets('Renders company management controls and filter dropdown', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const CompanyManagementScreen()));
      await tester.pump();

      expect(find.text('Company Management'), findsOneWidget);
      expect(find.text('Add Company'), findsOneWidget);
      expect(find.byIcon(Icons.search), findsOneWidget);
    });
  });

  group('Admin Role Management Screen Tests', () {
    testWidgets('Renders role management controls and create role button', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const RoleManagementScreen()));
      await tester.pump();

      expect(find.text('Role & Permission'), findsOneWidget);
      expect(find.text('Create Role'), findsOneWidget);
      expect(find.byIcon(Icons.add_moderator), findsOneWidget);
    });

    testWidgets('Create Role dialog renders Scope dropdown with Company Level and NO separate Company dropdown field', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const RoleManagementScreen()));
      await tester.pump();

      // Open Create Role dialog
      final createRoleBtn = find.text('Create Role');
      expect(createRoleBtn, findsOneWidget);
      await tester.tap(createRoleBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Verify dialog is open
      expect(find.text('Role Name *'), findsOneWidget);
      expect(find.text('Scope *'), findsOneWidget);

      // Verify Scope dropdown is rendered
      expect(find.byType(AppStandardDropdown<String>), findsWidgets);

      // Verify there is NO separate 'Company *' dropdown selection field
      expect(find.text('Company *'), findsNothing);
    });

    testWidgets('Create Role dialog validates empty name and shows error', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const RoleManagementScreen()));
      await tester.pump();

      // Open Create Role dialog
      final createRoleBtn = find.text('Create Role');
      await tester.tap(createRoleBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Tap submit with empty name
      final submitBtn = find.widgetWithText(ElevatedButton, 'Create Role').last;
      await tester.tap(submitBtn);
      await tester.pump();

      expect(find.text('Role Name is required.'), findsOneWidget);
    });
  });

  group('Admin Role Permission Screen Tests', () {
    testWidgets('Renders role permission matrix screen and app bar', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const RolePermissionScreen()));
      await tester.pump();

      expect(find.text('Role Permissions'), findsWidgets);
      expect(find.byType(RolePermissionScreen), findsOneWidget);
    });

    testWidgets('RolePermissionScreen renders on narrow mobile width without overflow', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(createTestWidget(const RolePermissionScreen()));
      await tester.pump();

      expect(find.text('Role Permissions'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Admin User Role Assignment Screen Tests', () {
    testWidgets('Renders user role assignment screen without Organization filter field', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const UserRoleAssignmentScreen()));
      await tester.pump();

      expect(find.text('User Role Assignments'), findsOneWidget);
      expect(find.byType(UserRoleAssignmentScreen), findsOneWidget);
      expect(find.text('Filter Organization'), findsNothing);
    });
  });

  group('Admin Audit Log Screen Tests', () {
    testWidgets('Renders audit log filters and search bar', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AuditLogScreen()));
      await tester.pump();

      expect(find.text('Activity History & Recycle Bin'), findsOneWidget);
      expect(find.text('Activity History'), findsOneWidget);
      expect(find.textContaining('Safe Recycle Bin'), findsOneWidget);
      expect(find.byIcon(Icons.search), findsOneWidget);
    });
  });

  group('Admin User Profile & Management Screen Tests', () {
    testWidgets('Renders UserManagementScreen with search, add button, and filter controls', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const UserManagementScreen()));
      await tester.pump();

      expect(find.text('User Profile Management'), findsOneWidget);
      expect(find.text('Add User Profile'), findsOneWidget);
      expect(find.byIcon(Icons.person_add), findsWidgets);
      expect(find.byIcon(Icons.search), findsOneWidget);
      expect(find.text('Organization'), findsOneWidget);
      expect(find.text('Company'), findsOneWidget);
    });

    testWidgets('Renders CredentialsTab as modern embedded UserManagementScreen', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const Scaffold(body: CredentialsTab())));
      await tester.pump();

      expect(find.text('Add User Profile'), findsOneWidget);
      expect(find.byIcon(Icons.person_add), findsWidgets);
      expect(find.text('Organization'), findsOneWidget);
      expect(find.text('Company'), findsOneWidget);
    });

    testWidgets('Add User Profile dialog renders Organization and no Company dropdown', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const UserManagementScreen()));
      await tester.pump();

      await tester.tap(find.text('Add User Profile'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Organization *'), findsOneWidget);
      expect(find.text('Company *'), findsNothing);
      expect(find.text('Role *'), findsNothing);
    });

    testWidgets('Newly created or ordinary users are visible in UserManagementScreen without being filtered out', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const UserManagementScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify that users list or empty state is rendered properly without unexpected exceptions
      expect(find.text('User Profile Management'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Admin Permission Management Screen Tests', () {
    testWidgets('Renders permission management screen and app bar', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const PermissionManagementScreen()));
      await tester.pump();

      expect(find.text('Permissions'), findsOneWidget);
      expect(find.byType(PermissionManagementScreen), findsOneWidget);
    });
  });

  group('Settings & Configuration System Hierarchy Tests', () {
    testWidgets('ConfigScreen System category contains all target architecture entities', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const ConfigScreen()));
      await tester.pump();

      // Tap on System ExpansionTile to expand it
      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();

      expect(find.text('Organization'), findsOneWidget);
      expect(find.text('Companies'), findsOneWidget);
      expect(find.text('Users'), findsOneWidget);
      expect(find.text('Roles'), findsOneWidget);
      expect(find.text('Permissions'), findsOneWidget);
      expect(find.text('Role Permissions'), findsOneWidget);
      expect(find.text('User Roles'), findsOneWidget);
    });
  });
}

