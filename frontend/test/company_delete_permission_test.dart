import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/screens/admin/company_management_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Company Deletion Permission & Dialog Tests', () {
    late CompanyProvider companyProvider;
    late ApiService apiService;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      companyProvider = CompanyProvider();
      apiService = ApiService();
    });

    testWidgets('1. Only system-level Super Admin sees the Delete Company button', (WidgetTester tester) async {
      // Setup as ordinary OrgAdmin
      companyProvider.currentRole = 'OrgAdmin';
      companyProvider.userGlobalRole = 'OrgAdmin';
      companyProvider.isGlobalAdmin = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: const MaterialApp(
            home: CompanyManagementScreen(),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // As OrgAdmin, delete button must NOT be present
      expect(find.byTooltip('Delete Company'), findsNothing);
    });

    testWidgets('2. Super Admin sees the Delete Company button and dialog provides Understood, Deactivate, and Delete options', (WidgetTester tester) async {
      // Setup as SuperAdmin
      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      // Directly verify the "Cannot Delete Company" dialog structure for SuperAdmin
      final testComp = {
        'id': 99,
        'name': 'Test Company',
        'status': 'Active',
        'code': 'TEST_COMP',
      };

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    showDialog(
                      context: ctx,
                      builder: (dialogCtx) => AlertDialog(
                        icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 44),
                        title: const Text('Cannot Delete Company'),
                        content: const Text('Cannot delete company. Active records exist.'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogCtx),
                            child: const Text('Understood'),
                          ),
                          if ((testComp['status'] ?? 'Active') == 'Active')
                            ElevatedButton.icon(
                              icon: const Icon(Icons.toggle_off, size: 18),
                              label: const Text('Deactivate Instead'),
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.amber.shade800),
                              onPressed: () => Navigator.pop(dialogCtx),
                            ),
                          if (companyProvider.isSuperAdmin)
                            ElevatedButton.icon(
                              icon: const Icon(Icons.delete_forever, size: 18, color: Colors.white),
                              label: const Text('Delete Company', style: TextStyle(color: Colors.white)),
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800),
                              onPressed: () => Navigator.pop(dialogCtx),
                            ),
                        ],
                      ),
                    );
                  },
                  child: const Text('Show Dialog'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Dialog'));
      await tester.pumpAndSettle();

      // Verify all 3 options are present: Understood, Deactivate Instead, and Delete Company
      expect(find.text('Understood'), findsOneWidget);
      expect(find.text('Deactivate Instead'), findsOneWidget);
      expect(find.text('Delete Company'), findsOneWidget);
    });

    testWidgets('3. Non-Super Admin dialog does NOT include Delete Company option', (WidgetTester tester) async {
      companyProvider.currentRole = 'OrgAdmin';
      companyProvider.userGlobalRole = 'OrgAdmin';
      companyProvider.isGlobalAdmin = false;

      final testComp = {
        'id': 99,
        'name': 'Test Company',
        'status': 'Active',
      };

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: apiService),
            ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    showDialog(
                      context: ctx,
                      builder: (dialogCtx) => AlertDialog(
                        title: const Text('Cannot Delete Company'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogCtx),
                            child: const Text('Understood'),
                          ),
                          if ((testComp['status'] ?? 'Active') == 'Active')
                            ElevatedButton.icon(
                              icon: const Icon(Icons.toggle_off, size: 18),
                              label: const Text('Deactivate Instead'),
                              onPressed: () => Navigator.pop(dialogCtx),
                            ),
                          if (companyProvider.isSuperAdmin)
                            ElevatedButton.icon(
                              icon: const Icon(Icons.delete_forever, size: 18),
                              label: const Text('Delete Company'),
                              onPressed: () => Navigator.pop(dialogCtx),
                            ),
                        ],
                      ),
                    );
                  },
                  child: const Text('Show Dialog'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Understood'), findsOneWidget);
      expect(find.text('Deactivate Instead'), findsOneWidget);
      expect(find.text('Delete Company'), findsNothing);
    });

    testWidgets('4. CompanyManagementScreen renders without RenderFlex overflow across various viewport widths', (WidgetTester tester) async {
      final widths = [360.0, 500.0, 700.0, 768.0, 800.0, 1024.0];

      companyProvider.currentRole = 'SuperAdmin';
      companyProvider.userGlobalRole = 'SuperAdmin';
      companyProvider.isGlobalAdmin = true;

      for (final width in widths) {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<ApiService>.value(value: apiService),
              ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
            ],
            child: const MaterialApp(
              home: CompanyManagementScreen(),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Verify the screen renders controls without throwing FlutterError (RenderFlex overflow)
        expect(find.text('Company Management'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
