import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/transaction_source_registry.dart';
import 'package:frontend/screens/transaction_module_selection_screen.dart';
import 'package:frontend/screens/hr_payroll_workflow_selection_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/widgets/employee_advance_dialog.dart';
import 'package:frontend/services/api_service.dart';

class MockCompanyProvider extends CompanyProvider {
  @override
  bool get isSuperAdmin => true;

  @override
  bool hasPermission(String module, String action) => true;

  @override
  bool hasModuleAccess(String module) => true;

  @override
  String? getLogoUrl() => null;

  @override
  String get companyName => 'SS Coir Mill';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'company_id': 1031,
      'company_name': 'SS Coir Mill',
    });
  });

  group('1. Module Registry & Vehicle Omission Verification', () {
    test('Vehicle Management is excluded from direct transaction entry sources', () {
      final mockCompany = MockCompanyProvider();
      final creationSources = TransactionSourceRegistry.getAuthorizedSourcesForCreation(mockCompany);

      final vehicleCreation = creationSources.where((s) => s.moduleKey == 'VEHICLE');
      expect(vehicleCreation.isEmpty, isTrue,
          reason: 'Vehicle Management must NOT be available for direct transaction entry from Daily Ledger');

      // Verify that other core modules are present
      final moduleKeys = creationSources.map((s) => s.moduleKey).toList();
      expect(moduleKeys.contains('PURCHASE'), isTrue);
      expect(moduleKeys.contains('SALES'), isTrue);
      expect(moduleKeys.contains('HR_PAYROLL'), isTrue);
      expect(moduleKeys.contains('ASSET_MAINTENANCE'), isTrue);
      expect(moduleKeys.contains('GENERAL'), isTrue);
    });

    test('Vehicle Management is preserved in registry and resolves for historical ledger transactions', () {
      final allSources = TransactionSourceRegistry.getSources();
      final vehicleSource = allSources.firstWhere((s) => s.moduleKey == 'VEHICLE');
      expect(vehicleSource.displayName, equals('Vehicle Management'));
      expect(vehicleSource.isAvailableForDirectEntry, isFalse);

      // Verify resolution from historical vehicle transaction
      final resolved = TransactionSourceRegistry.resolveFromTransaction({
        'source_module': 'VEHICLE',
        'module': 'VEHICLE',
        'category': 'Diesel Expense',
      });
      expect(resolved.moduleKey, equals('VEHICLE'));
      expect(resolved.displayName, equals('Vehicle Management'));
    });

    testWidgets('HR & Payroll transaction entry directs to HrPayrollWorkflowSelectionScreen', (tester) async {
      final hrSource = TransactionSourceRegistry.getSource('HR_PAYROLL')!;
      expect(hrSource.displayName, equals('HR & Payroll'));

      late Widget builderWidget;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              builderWidget = hrSource.transactionEntryBuilder(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(builderWidget is HrPayrollWorkflowSelectionScreen, isTrue,
          reason: 'HR & Payroll entry must route to the three-way workflow selection screen');
    });
  });

  group('2. Transaction Module Selection Screen Widget Test', () {
    testWidgets('Module selection screen does not render Vehicle Management', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      final mockCompany = MockCompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: mockCompany),
            Provider<ApiService>.value(value: ApiService()),
          ],
          child: const MaterialApp(
            home: TransactionModuleSelectionScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify headers and modules
      expect(find.text('Select Transaction Module'), findsOneWidget);
      expect(find.text('HR & Payroll'), findsOneWidget);
      expect(find.text('Purchase'), findsOneWidget);
      expect(find.text('Sales & Billing'), findsOneWidget);
      expect(find.text('Asset Management'), findsOneWidget);
      expect(find.text('General Transaction'), findsOneWidget);

      // Verify Vehicle Management is NOT displayed
      expect(find.text('Vehicle Management'), findsNothing);
    });
  });

  group('3. HR & Payroll Workflow Selection Screen Widget Test', () {
    testWidgets('Renders all 3 distinct HR & Payroll workflow cards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      final mockCompany = MockCompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: mockCompany),
            Provider<ApiService>.value(value: ApiService()),
          ],
          child: const MaterialApp(
            home: HrPayrollWorkflowSelectionScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header verification
      expect(find.text('HR & Payroll Workflows'), findsOneWidget);
      expect(find.text('HR & Payroll Transaction Workflows'), findsOneWidget);

      // Option A: Employee Advance
      expect(find.text('Employee Advance'), findsOneWidget);
      expect(find.text('Financial Payment'), findsOneWidget);
      expect(find.text('Record Advance'), findsOneWidget);

      // Option B: Job Work Entry
      expect(find.text('Job Work Entry'), findsOneWidget);
      expect(find.text('Operational Record'), findsOneWidget);
      expect(find.text('Log Job Work'), findsOneWidget);

      // Option C: Create Payroll (Card title + Action button)
      expect(find.text('Create Payroll'), findsNWidgets(2));
      expect(find.text('Direct Payroll Run'), findsOneWidget);
    });
  });

  group('4. Employee Advance Dialog Form Structure Test', () {
    testWidgets('Renders form fields, accounts, and modes correctly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      final mockCompany = MockCompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: mockCompany),
            Provider<ApiService>.value(value: ApiService()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: EmployeeAdvanceDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Record Employee Advance'), findsOneWidget);
      expect(find.text('Advance Amount *'), findsOneWidget);
      expect(find.text('Payment Account *'), findsOneWidget);
      expect(find.text('Payment Mode *'), findsOneWidget);
      expect(find.text('Reference # / Voucher # (Optional)'), findsOneWidget);
      expect(find.text('Remarks / Reason (Optional)'), findsOneWidget);
      expect(find.text('Record Advance'), findsOneWidget);
    });
  });
}
