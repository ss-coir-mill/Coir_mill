import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/admin/organization_management_screen.dart';
import 'package:frontend/screens/admin/company_management_screen.dart';
import 'package:frontend/screens/admin/role_management_screen.dart';
import 'package:frontend/screens/admin/audit_log_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget createTestWidget(Widget child) {
    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => ApiService()),
        ChangeNotifierProvider<CompanyProvider>(create: (_) => CompanyProvider()),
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
      'company_id': 1,
      'company_name': 'SS Coir Mill',
      'company_role': 'CompanyAdmin',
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

      expect(find.text('Role & Permission Matrix'), findsOneWidget);
      expect(find.text('Create Role'), findsOneWidget);
      expect(find.byIcon(Icons.add_moderator), findsOneWidget);
    });
  });

  group('Admin Audit Log Screen Tests', () {
    testWidgets('Renders audit log filters and search bar', (WidgetTester tester) async {
      await tester.pumpWidget(createTestWidget(const AuditLogScreen()));
      await tester.pump();

      expect(find.text('Audit Log & Activity Trail'), findsOneWidget);
      expect(find.text('Action: ALL'), findsOneWidget);
      expect(find.text('Entity: ALL'), findsOneWidget);
      expect(find.byIcon(Icons.search), findsOneWidget);
    });
  });
}
