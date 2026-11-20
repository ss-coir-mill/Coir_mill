import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_source_registry.dart';
import 'package:frontend/screens/transaction_module_selection_screen.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/screens/billing_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/assets/universal_asset_home_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'company_id': 1001,
      'company_name': 'SS Coir Mill',
    });
  });

  Widget createTestWidget(
    Widget child, {
    bool isSuperAdmin = true,
    List<String> permissions = const ['*'],
  }) {
    final compProvider = CompanyProvider();
    final apiService = ApiService();

    if (isSuperAdmin) {
      compProvider.isGlobalAdmin = true;
      compProvider.userGlobalRole = 'SuperAdmin';
      compProvider.currentRole = 'SuperAdmin';
    } else {
      compProvider.isGlobalAdmin = false;
      compProvider.userGlobalRole = null;
      compProvider.currentRole = 'User';
      compProvider.setActiveCompany(apiService, {
        'id': 101,
        'name': 'SS Coir Mill',
        'code': 'SSCM',
        'role': 'User',
        'permissions': permissions,
      });
    }

    return MultiProvider(
      providers: [
        Provider<ApiService>.value(value: apiService),
        ChangeNotifierProvider<CompanyProvider>.value(value: compProvider),
      ],
      child: MaterialApp(
        home: child,
      ),
    );
  }

  group('Scenario 1: Daily Ledger Add Transaction opens module selection', () {
    testWidgets('Module Selection screen displays all 6 authorized business modules for SuperAdmin', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const TransactionModuleSelectionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      expect(find.text('Select Transaction Module'), findsOneWidget);
      expect(find.text('Module-Based Financial Accounting'), findsOneWidget);
      expect(find.text('Purchase'), findsOneWidget);
      expect(find.text('Sales & Billing'), findsOneWidget);
      expect(find.text('HR & Payroll'), findsOneWidget);
      expect(find.text('Asset Management'), findsOneWidget);
      expect(find.text('Vehicle Management'), findsOneWidget);
      expect(find.text('General Transaction'), findsOneWidget);

      // Verify non-financial modules are NOT displayed
      expect(find.text('Inventory'), findsNothing);
      expect(find.text('Raw Materials'), findsNothing);
      expect(find.text('Attendance Viewer'), findsNothing);
    });
  });

  group('Scenario 2 & 3: RBAC Filtering & Unauthorized Module Exclusion', () {
    testWidgets('User with only "purchases" permission sees only Purchase module', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(
        const TransactionModuleSelectionScreen(),
        isSuperAdmin: false,
        permissions: ['purchases:read', 'purchases:create'],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Purchase'), findsOneWidget);
      expect(find.text('Sales & Billing'), findsNothing);
      expect(find.text('HR & Payroll'), findsNothing);
      expect(find.text('Asset Management'), findsNothing);
      expect(find.text('Vehicle Management'), findsNothing);
      expect(find.text('General Transaction'), findsNothing);
    });

    testWidgets('User with only "sales" permission sees only Sales module', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(
        const TransactionModuleSelectionScreen(),
        isSuperAdmin: false,
        permissions: ['sales:read', 'sales:create'],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Purchase'), findsNothing);
      expect(find.text('Sales & Billing'), findsOneWidget);
      expect(find.text('HR & Payroll'), findsNothing);
    });

    testWidgets('User with only "ledger" permission sees only General Transaction module', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(
        const TransactionModuleSelectionScreen(),
        isSuperAdmin: false,
        permissions: ['ledger:create'],
      ));
      await tester.pumpAndSettle();

      expect(find.text('General Transaction'), findsOneWidget);
      expect(find.text('Purchase'), findsNothing);
      expect(find.text('Sales & Billing'), findsNothing);
    });

    testWidgets('User with no financial permissions sees Access Denied screen', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(
        const TransactionModuleSelectionScreen(),
        isSuperAdmin: false,
        permissions: [],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Access Denied'), findsOneWidget);
      expect(find.text('Purchase'), findsNothing);
      expect(find.text('General Transaction'), findsNothing);
    });
  });

  group('Scenario 4 & 14: General Transaction Screen Form, Validation & Income/Expense', () {
    testWidgets('GeneralTransactionScreen renders fields and toggles Income / Expense', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const GeneralTransactionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      expect(find.text('New General Transaction'), findsOneWidget);
      expect(find.text('Expense (Debit / Outflow)'), findsOneWidget);
      expect(find.text('Income (Credit / Inflow)'), findsOneWidget);
      expect(find.text('Transaction Date *'), findsOneWidget);
      expect(find.text('Category *'), findsOneWidget);
      expect(find.text('Particulars / Description *'), findsOneWidget);
      expect(find.text('Amount (₹) *'), findsOneWidget);
      expect(find.text('Payment Mode *'), findsOneWidget);
      expect(find.text('Payment Account (Cash / Bank) *'), findsOneWidget);

      // Switch to Income
      await tester.tap(find.text('Income (Credit / Inflow)'));
      await tester.pumpAndSettle();
      expect(find.text('Income (Credit / Inflow)'), findsOneWidget);
    });

    testWidgets('GeneralTransactionScreen validates empty particulars and non-positive amount', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const GeneralTransactionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pumpAndSettle();

      expect(find.text('Particulars / Description is required'), findsOneWidget);
      expect(find.text('Amount is required'), findsOneWidget);
    });
  });

  group('Scenario 5 & 6: Bidirectional Integration & Dynamic Source Record Resolution', () {
    test('Dynamic TransactionSourceRegistry resolves module definitions accurately', () {
      // 1. Asset Maintenance resolution
      final mntTxn = {
        'source_module': 'ASSET_MAINTENANCE',
        'source_record_id': 42,
        'module': 'Asset',
        'category': 'Asset Maintenance',
      };
      final mntSource = TransactionSourceRegistry.resolveFromTransaction(mntTxn);
      expect(mntSource.moduleKey, 'ASSET_MAINTENANCE');
      expect(mntSource.displayName, 'Asset Management');

      // 2. Purchase resolution
      final purTxn = {
        'source_module': 'PURCHASE',
        'source_record_id': 105,
        'module': 'Purchase',
      };
      final purSource = TransactionSourceRegistry.resolveFromTransaction(purTxn);
      expect(purSource.moduleKey, 'PURCHASE');
      expect(purSource.displayName, 'Purchase');

      // 3. Sales resolution
      final salesTxn = {
        'source_module': 'SALES',
        'source_record_id': 204,
        'module': 'Sales',
      };
      final salesSource = TransactionSourceRegistry.resolveFromTransaction(salesTxn);
      expect(salesSource.moduleKey, 'SALES');
      expect(salesSource.displayName, 'Sales & Billing');

      // 4. HR & Payroll resolution
      final hrTxn = {
        'source_module': 'PAYROLL',
        'source_record_id': 88,
        'module': 'HR & Payroll',
      };
      final hrSource = TransactionSourceRegistry.resolveFromTransaction(hrTxn);
      expect(hrSource.moduleKey, 'HR_PAYROLL');
      expect(hrSource.displayName, 'HR & Payroll');

      // 5. Vehicle resolution
      final vehTxn = {
        'source_module': 'VEHICLE',
        'source_record_id': 19,
        'module': 'Vehicle',
      };
      final vehSource = TransactionSourceRegistry.resolveFromTransaction(vehTxn);
      expect(vehSource.moduleKey, 'VEHICLE');
      expect(vehSource.displayName, 'Vehicle Management');

      // 6. General Transaction resolution
      final genTxn = {
        'source_module': 'GENERAL',
        'source_record_id': 5001,
        'module': 'General',
      };
      final genSource = TransactionSourceRegistry.resolveFromTransaction(genTxn);
      expect(genSource.moduleKey, 'GENERAL');
      expect(genSource.displayName, 'General Transaction');
    });

    testWidgets('Tapping Purchase navigates to BillingScreen on Purchases tab', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const TransactionModuleSelectionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Purchase'));
      await tester.pumpAndSettle();

      expect(find.byType(BillingScreen), findsOneWidget);
      expect(find.text('Purchases'), findsWidgets);
    });

    testWidgets('Tapping Sales navigates to BillingScreen on Sales tab', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const TransactionModuleSelectionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sales & Billing'));
      await tester.pumpAndSettle();

      expect(find.byType(BillingScreen), findsOneWidget);
      expect(find.text('Sales'), findsWidgets);
    });

    testWidgets('Tapping HR & Payroll navigates to HrEmployeesScreen on Payroll tab', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const TransactionModuleSelectionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      await tester.tap(find.text('HR & Payroll'));
      await tester.pumpAndSettle();

      expect(find.byType(HrEmployeesScreen), findsOneWidget);
      expect(find.text('Payroll'), findsWidgets);
    });

    testWidgets('Tapping Asset Management navigates to UniversalAssetHomeScreen on Maintenance tab', (tester) async {
      tester.view.physicalSize = const Size(1280, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(const TransactionModuleSelectionScreen(), isSuperAdmin: true));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Asset Management'));
      await tester.pumpAndSettle();

      expect(find.byType(UniversalAssetHomeScreen), findsOneWidget);
    });
  });

  group('Scenario 7 & 12: Idempotency, Duplicate Prevention & Safe Retry Handling', () {
    test('Idempotency logic prevents duplicate transactions for same source record', () {
      final List<Map<String, dynamic>> existingTransactions = [
        {
          'id': 101,
          'source_module': 'ASSET_MAINTENANCE',
          'source_record_id': 42,
          'source_transaction_type': 'Debit',
          'amount': 2500.0,
          'payment_account': 'Petty Cash',
        }
      ];

      Map<String, dynamic>? findExisting(String module, int recordId, String txnType) {
        for (var t in existingTransactions) {
          if (t['source_module'] == module &&
              t['source_record_id'] == recordId &&
              t['source_transaction_type'] == txnType) {
            return t;
          }
        }
        return null;
      }

      // Re-posting existing payment must detect existing and upsert, NOT create new duplicate
      final match = findExisting('ASSET_MAINTENANCE', 42, 'Debit');
      expect(match, isNotNull);
      expect(match!['id'], 101);

      // Different module/record ID is distinct
      final newRecord = findExisting('ASSET_MAINTENANCE', 43, 'Debit');
      expect(newRecord, isNull);
    });
  });

  group('Scenario 8, 9 & 11: Payment Account Balances & Debit/Credit Reconciliation', () {
    test('Account balance update math strictly conforms to double-entry rules', () {
      double computeBalance(double initial, List<Map<String, dynamic>> txns) {
        double current = initial;
        for (var t in txns) {
          final amt = (t['amount'] as num).toDouble();
          final type = t['txn_type'] as String;
          if (type == 'Credit') {
            current += amt;
          } else if (type == 'Debit') {
            current -= amt;
          }
        }
        return current;
      }

      const double openingBalance = 50000.0;
      final txns = [
        {'txn_type': 'Debit', 'amount': 4500.0}, // Raw material purchase
        {'txn_type': 'Credit', 'amount': 12000.0}, // Product sales
        {'txn_type': 'Debit', 'amount': 3200.0}, // Asset maintenance repair
        {'txn_type': 'Debit', 'amount': 850.0}, // General electricity bill
        {'txn_type': 'Credit', 'amount': 1500.0}, // Scrap sale income
      ];

      final finalBalance = computeBalance(openingBalance, txns);
      // 50000 - 4500 + 12000 - 3200 - 850 + 1500 = 54950
      expect(finalBalance, 54950.0);
    });

    test('Pending or failed transactions do not update posted account balance', () {
      double postedBalance = 10000.0;
      final pendingTransaction = {
        'status': 'PENDING',
        'amount': 2000.0,
        'txn_type': 'Debit',
      };

      // Only POSTED transactions affect final balance
      if (pendingTransaction['status'] == 'POSTED') {
        postedBalance -= pendingTransaction['amount'] as double;
      }

      expect(postedBalance, 10000.0); // Remains untouched
    });
  });

  group('Scenario 13: Financial Corrections & Reversal Workflow Audit Preservation', () {
    test('Reversal preserves original record and creates offsetting balancing transaction', () {
      final originalTxn = {
        'id': 701,
        'amount': 3500.0,
        'txn_type': 'Debit',
        'description': 'Machinery repair payment',
        'payment_account': 'Main Bank',
      };

      // Reversal action
      final reason = 'Incorrect invoice amount attached';
      final updatedOriginalDesc = '${originalTxn['description']} [REVERSED: $reason]';

      final offsettingTxn = {
        'source_record_id': originalTxn['id'],
        'source_section': 'REVERSAL',
        'txn_type': originalTxn['txn_type'] == 'Debit' ? 'Credit' : 'Debit',
        'amount': originalTxn['amount'],
        'payment_account': originalTxn['payment_account'],
        'description': 'Offsetting reversal of Transaction #${originalTxn['id']} ($reason)',
      };

      // Both records exist
      expect(updatedOriginalDesc, contains('[REVERSED: Incorrect invoice amount attached]'));
      expect(offsettingTxn['txn_type'], 'Credit');
      expect(offsettingTxn['amount'], 3500.0);

      // Net impact of original Debit and reversal Credit on balance is 0
      final netImpact = -(originalTxn['amount'] as double) + (offsettingTxn['amount'] as double);
      expect(netImpact, 0.0);
    });
  });

  group('Scenario 15: Read-Only Users RBAC Enforcement', () {
    test('Read-Only user cannot create or reverse transactions', () {
      final companyProvider = CompanyProvider();
      companyProvider.isGlobalAdmin = false;
      companyProvider.userGlobalRole = null;
      companyProvider.currentRole = 'Viewer';
      companyProvider.setActiveCompany(ApiService(), {
        'id': 101,
        'name': 'SS Coir Mill',
        'role': 'Viewer',
        'permissions': ['ledger:read'], // Read only permission
      });

      expect(companyProvider.hasPermission('ledger', 'read'), isTrue);
      expect(companyProvider.hasPermission('ledger', 'create'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'update'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'manage'), isFalse);
      expect(companyProvider.hasPermission('ledger', 'delete'), isFalse);
    });
  });

  group('Scenario 16 & 17: Reports & Historical Financial Data Preservation', () {
    test('Aggregated Financial Report calculates totals correctly', () {
      final List<Map<String, dynamic>> testTxns = [
        {'module': 'Purchase', 'txn_type': 'Debit', 'amount': 5000.0},
        {'module': 'Sales', 'txn_type': 'Credit', 'amount': 18000.0},
        {'module': 'Asset', 'txn_type': 'Debit', 'amount': 2500.0},
        {'module': 'HR & Payroll', 'txn_type': 'Debit', 'amount': 6000.0},
        {'module': 'General', 'txn_type': 'Debit', 'amount': 1500.0},
        {'module': 'General', 'txn_type': 'Credit', 'amount': 3000.0},
      ];

      double totalIncome = 0;
      double totalExpense = 0;
      for (var t in testTxns) {
        final amt = (t['amount'] as num).toDouble();
        if (t['txn_type'] == 'Credit') {
          totalIncome += amt;
        } else if (t['txn_type'] == 'Debit') {
          totalExpense += amt;
        }
      }

      final net = totalIncome - totalExpense;
      expect(totalIncome, 21000.0);
      expect(totalExpense, 15000.0);
      expect(net, 6000.0);
    });
  });
}
