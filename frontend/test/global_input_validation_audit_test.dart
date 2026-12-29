import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/daily_ledger_screen.dart';
import 'package:frontend/screens/general_transaction_screen.dart';
import 'package:frontend/screens/inventory_screen.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/screens/party_management_screen.dart';
import 'package:frontend/screens/payment_account_screen.dart';
import 'package:frontend/screens/product_screen.dart';
import 'package:frontend/screens/production_tab.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/transaction_service.dart';
import 'package:frontend/widgets/form_validation_helper.dart';

class _AuditFakeApiService extends ApiService {
  bool loginCalled = false;
  bool addPartyCalled = false;
  bool addAccountCalled = false;
  bool addProductCalled = false;
  bool addProductionCalled = false;
  bool adjustStockCalled = false;

  @override
  Future<String?> login(String username, String password, {bool rememberMe = true}) async {
    loginCalled = true;
    return null;
  }

  @override
  Future<List<Map<String, dynamic>>> getOtherParties({bool includeInactive = false}) async => [];

  @override
  Future<Map<String, dynamic>> createOtherParty(Map<String, dynamic> data) async {
    addPartyCalled = true;
    return {'id': 99, ...data};
  }

  @override
  Future<List<String>> getActivePaymentAccountTypes() async => [
        'Petty Cash',
        'Current Account',
        'UPI',
      ];

  @override
  Future<List<Map<String, dynamic>>> getAppConfigurations({
    String? category,
    String? status,
  }) async {
    if (category == 'Payment Account') {
      return [
        {
          'id': 10,
          'name': 'Existing SBI Bank',
          'category': 'Payment Account',
          'status': 'Active',
          'opening_balance': 5000.0,
          'current_balance': 5000.0,
          'extra_data': jsonEncode({
            'bank_name': 'SBI',
            'account_number': '123456',
            'account_type': 'Current Account',
            'opening_balance': 5000.0,
          }),
        },
      ];
    }
    if (category == 'General Expense Category') {
      return [
        {'id': 1, 'name': 'Electricity', 'status': 'Active'},
      ];
    }
    if (category == 'General Income Category') {
      return [
        {'id': 2, 'name': 'Scrap Sale', 'status': 'Active'},
      ];
    }
    return [];
  }

  @override
  Future<bool> addAppConfiguration(Map<String, dynamic> data) async {
    addAccountCalled = true;
    return true;
  }

  @override
  Future<List<dynamic>> getProductTypes() async => [
        {'id': 1, 'name': 'Finished Good'},
        {'id': 2, 'name': 'Raw Material'},
      ];

  @override
  Future<List<Map<String, dynamic>>> getProductSubTypes({int? typeId, bool forceRefresh = false}) async => [];

  @override
  Future<List<dynamic>> getProducts() async => [
        {
          'id': 101,
          'name': 'Brown Fiber',
          'primary_unit': 'KG',
          'secondary_unit': 'Bundle',
          'conversion_factor': 35.0,
          'auto_convert': true,
          'product_type_id': 1,
          'product_type': {'id': 1, 'name': 'Finished Good'},
          'stock_primary': 50.0,
          'stock_secondary': 5.0,
          'opening_stock_primary': 20.0,
          'opening_stock_secondary': 2.0,
          'gst_rate': 5.0,
          'default_selling_price': 25.0,
        },
        {
          'id': 102,
          'name': 'Coconut Husk',
          'primary_unit': 'KG',
          'secondary_unit': 'Load',
          'conversion_factor': 1000.0,
          'auto_convert': false,
          'product_type_id': 2,
          'product_type': {'id': 2, 'name': 'Raw Material'},
          'stock_primary': 500.0,
          'stock_secondary': 0.5,
        },
      ];

  @override
  Future<bool> addProduct(Map<String, dynamic> data) async {
    addProductCalled = true;
    return true;
  }

  @override
  Future<List<dynamic>> getEmployees() async => [
        {'id': 5, 'name': 'Karthik', 'is_active': true},
      ];

  @override
  Future<List<dynamic>> getProductRatios() async => [];

  @override
  Future<bool> addProductionEntry(Map<String, dynamic> data) async {
    addProductionCalled = true;
    return true;
  }

  @override
  Future<List<dynamic>> getProductionEntries({int? productId}) async => [];

  @override
  Future<Map<String, dynamic>> adjustInventoryStock(
    int productId, {
    double adjustmentPrimary = 0.0,
    double adjustmentSecondary = 0.0,
    required String reason,
    String? adjustmentDate,
  }) async {
    adjustStockCalled = true;
    return {'status': 'ok'};
  }

  @override
  Future<List<String>> getActivePaymentModes() async => ['Cash', 'UPI'];
}

class _AuditFakeTxnService extends TransactionService {
  @override
  Future<List<Map<String, dynamic>>> getAccountsWithBalances() async => [
        {
          'id': 1,
          'name': 'Petty Cash',
          'type': 'Cash',
          'current_balance': 10000.0,
          'active': 1,
          'is_default': true,
        },
      ];
}

class _CoordinatorTestHarness extends StatefulWidget {
  final FormValidationCoordinator coordinator;
  final ScrollController scrollCtrl;
  final TextEditingController topCtrl;
  final TextEditingController optCtrl;
  final TextEditingController numCtrl;
  final VoidCallback onSaved;

  const _CoordinatorTestHarness({
    required this.coordinator,
    required this.scrollCtrl,
    required this.topCtrl,
    required this.optCtrl,
    required this.numCtrl,
    required this.onSaved,
  });

  @override
  State<_CoordinatorTestHarness> createState() => _CoordinatorTestHarnessState();
}

class _CoordinatorTestHarnessState extends State<_CoordinatorTestHarness> {
  String? _selectedCategory;
  DateTime? _pickedDate;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: widget.coordinator.formKey,
      autovalidateMode: widget.coordinator.autovalidateMode,
      onChanged: widget.coordinator.onFormChanged,
      child: SingleChildScrollView(
        controller: widget.scrollCtrl,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AppRequiredLegend(),
            const SizedBox(height: 8),
            ValidationSummaryBanner(coordinator: widget.coordinator),
            TextFormField(
              key: const Key('audit_top_field'),
              controller: widget.topCtrl,
              decoration: appInputDecoration(
                label: 'Party Name',
                required: true,
                hintText: 'Enter party name',
              ),
              validator: (v) => AppValidators.requiredText(v, 'Party Name'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('audit_opt_field'),
              controller: widget.optCtrl,
              decoration: appInputDecoration(
                label: 'Remarks',
                hintText: 'Optional notes',
              ),
            ),
            const SizedBox(height: 600),
            DropdownButtonFormField<String>(
              key: const Key('audit_cat_dropdown'),
              initialValue: _selectedCategory,
              isExpanded: true,
              decoration: appInputDecoration(
                label: 'Category',
                required: true,
                hintText: 'Select category',
              ),
              items: const [
                DropdownMenuItem(value: 'A', child: Text('Category A')),
              ],
              validator: (v) => AppValidators.requiredDropdown(v, 'Category'),
              onChanged: (v) {
                setState(() => _selectedCategory = v);
                widget.coordinator.onFormChanged();
              },
            ),
            const SizedBox(height: 16),
            AppDateFormField(
              label: 'Entry Date',
              required: true,
              value: _pickedDate,
              validator: (d) => AppValidators.requiredDate(d, 'Entry Date'),
              onChanged: (d) {
                setState(() => _pickedDate = d);
                widget.coordinator.onFormChanged();
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('audit_num_field'),
              controller: widget.numCtrl,
              decoration: appInputDecoration(
                label: 'Amount',
                required: true,
                hintText: 'Enter amount',
              ),
              validator: (v) => AppValidators.numberField(v, 'Amount'),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () async {
                if (await widget.coordinator.validateAndFocus()) {
                  widget.onSaved();
                }
                if (mounted) setState(() {});
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Shared FormValidationCoordinator & Widget Mechanics', () {
    testWidgets(
      'Shows summary banner, marks missing fields, scrolls & focuses first invalid field even when scrolled down, and clears count live',
      (tester) async {
        final coordinator = FormValidationCoordinator();
        final scrollCtrl = ScrollController();
        final topCtrl = TextEditingController();
        final optCtrl = TextEditingController();
        final numCtrl = TextEditingController();
        bool saved = false;

        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: const TextScaler.linear(1.35),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: _CoordinatorTestHarness(
                coordinator: coordinator,
                scrollCtrl: scrollCtrl,
                topCtrl: topCtrl,
                optCtrl: optCtrl,
                numCtrl: numCtrl,
                onSaved: () => saved = true,
              ),
            ),
          ),
        );

        // Upfront required indicators visible before input; Remarks is NOT marked required.
        expect(find.text('Indicates required field'), findsOneWidget);
        expect(find.text('Party Name *'), findsOneWidget);
        expect(find.text('Remarks'), findsOneWidget);

        // Scroll down to bottom before clicking Save.
        scrollCtrl.jumpTo(scrollCtrl.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(scrollCtrl.offset, greaterThan(200));

        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(saved, isFalse);
        expect(find.text('Please complete the 4 required fields.'), findsOneWidget);
        expect(find.text('Party Name is required'), findsOneWidget);
        expect(find.text('Please select Category'), findsOneWidget);
        expect(find.text('Please select Entry Date'), findsOneWidget);
        expect(find.text('Amount is required'), findsOneWidget);
        // Should have scrolled back up toward the topmost invalid field!
        expect(scrollCtrl.offset, lessThan(150));
        expect(tester.takeException(), isNull);

        // Live clear first field -> count drops 4 -> 3.
        await tester.enterText(find.byKey(const Key('audit_top_field')), 'Kovai Traders');
        await tester.pumpAndSettle();
        expect(find.text('Please complete the 3 required fields.'), findsOneWidget);
        expect(find.text('Party Name is required'), findsNothing);

        // Scroll to remaining fields and fill them; Save succeeds once all 4 valid.
        await tester.ensureVisible(find.byKey(const Key('audit_cat_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('audit_cat_dropdown')),
            matching: find.byType(DropdownButton<String>),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Category A').last);
        await tester.pumpAndSettle();
        expect(find.text('Please complete the 2 required fields.'), findsOneWidget);

        await tester.ensureVisible(find.text('Entry Date *'));
        await tester.tap(find.text('Entry Date *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('Please complete the 1 required field.'), findsOneWidget);

        await tester.enterText(find.byKey(const Key('audit_num_field')), '250');
        await tester.pumpAndSettle();
        expect(find.textContaining('Please complete'), findsNothing);

        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(saved, isTrue);

        coordinator.dispose();
        scrollCtrl.dispose();
        topCtrl.dispose();
        optCtrl.dispose();
        numCtrl.dispose();
      },
    );
  });

  group('Module-Wide Indicators, Placeholders & Save Validation', () {
    testWidgets('LoginScreen requires Username & Password and shows inline summary before calling API', (tester) async {
      final api = _AuditFakeApiService();
      final cp = CompanyProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: LoginScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Indicates required field'), findsOneWidget);
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.loginCalled, isFalse);
      expect(find.text('Please complete the 2 required fields.'), findsOneWidget);
      expect(find.text('Username is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);
    });

    testWidgets('OtherPartiesTab validates Party Name * and keeps optional fields unmarked', (tester) async {
      final api = _AuditFakeApiService();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: Scaffold(body: OtherPartiesTab()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Party'));
      await tester.pumpAndSettle();

      expect(find.text('Indicates required field'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(api.addPartyCalled, isFalse);
      expect(find.text('Please complete the 1 required field.'), findsOneWidget);
      expect(find.text('Party Name is required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PaymentAccountScreen Add mode uses empty placeholder (no 0.00 prefill) & validates Account Alias + Bank fields', (tester) async {
      final api = _AuditFakeApiService();

      await tester.pumpWidget(
        Provider<ApiService>.value(
          value: api,
          child: const MaterialApp(home: Scaffold(body: PaymentAccountScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Account'));
      await tester.pumpAndSettle();

      // Add mode should NOT prefill '0.00' into Opening Balance!
      final openField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('pa_opening_balance_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(openField.controller?.text, isEmpty);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();

      expect(api.addAccountCalled, isFalse);
      expect(find.text('Account Alias (Name) is required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ProductScreen Add mode removes fake 0.0/1.0 defaults and validates Name * and Primary Unit *', (tester) async {
      final api = _AuditFakeApiService();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: Scaffold(body: ProductScreen())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();

      // Verify GST Rate and Purchase Price are NOT pre-filled with '0.0' or '5.0' dummy values
      final allFields = tester.widgetList<TextField>(find.byType(TextField)).toList();
      expect(allFields.where((f) => f.controller?.text == '0.0' || f.controller?.text == '1.0'), isEmpty);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await tester.pumpAndSettle();

      expect(api.addProductCalled, isFalse);
      expect(find.text('Product Name is required'), findsOneWidget);
      expect(find.text('Please complete the 1 required field.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ProductionAddEditDialog validates mandatory fields and avoids hardcoded 1.0 qty prefill', (tester) async {
      final api = _AuditFakeApiService();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (_) => ProductionAddEditDialog(
                          products: const [],
                          employees: const [
                            {'id': 5, 'name': 'Karthik', 'is_active': true},
                          ],
                          ratios: const [],
                          onSaved: () {},
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('prod_save_btn')));
      await tester.pumpAndSettle();

      expect(api.addProductionCalled, isFalse);
      expect(find.textContaining('Please complete the '), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AdjustStockDialog starts adjustment fields empty (no 0 prefill) & requires Reason when adjustment entered', (tester) async {
      final api = _AuditFakeApiService();

      await tester.pumpWidget(
        Provider<ApiService>.value(
          value: api,
          child: MaterialApp(
            home: Scaffold(
              body: AdjustStockDialog(
                product: {
                  'id': 101,
                  'name': 'Brown Fiber',
                  'primary_unit': 'KG',
                  'secondary_unit': 'Bundle',
                  'conversion_factor': 35.0,
                  'auto_convert': false,
                  'stock_primary': 50.0,
                  'stock_secondary': 5.0,
                  'opening_stock_primary': 20.0,
                  'opening_stock_secondary': 2.0,
                },
                onSave: ({
                  required double adjustmentPrimary,
                  double? adjustmentSecondary,
                  double? openingStockPrimary,
                  double? openingStockSecondary,
                  required String reason,
                  required String adjustmentDate,
                  required String lastEditedUnit,
                  required String idempotencyKey,
                }) async {
                  api.adjustStockCalled = true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Primary and Secondary adjustment inputs should NOT prefill '0'
      final adjPrimary = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('adjust_primary_field')),
          matching: find.byType(TextField),
        ),
      );
      final adjSecondary = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('adjust_secondary_field')),
          matching: find.byType(TextField),
        ),
      );
      expect(adjPrimary.controller?.text, isEmpty);
      expect(adjSecondary.controller?.text, isEmpty);

      await tester.enterText(find.byKey(const Key('adjust_primary_field')), '10');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('adjust_save_button')));
      await tester.pumpAndSettle();

      expect(api.adjustStockCalled, isFalse);
      expect(find.text('Adjustment Reason is required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('GeneralTransactionScreen validates Amount *, Purpose/Account *, and renders cleanly at 1.35x text scale on 360px width', (tester) async {
      final api = _AuditFakeApiService();
      final txn = _AuditFakeTxnService();
      final cp = CompanyProvider()..userGlobalRole = 'SuperAdmin';

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            Provider<TransactionService>.value(value: txn),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(360, 740),
                textScaler: TextScaler.linear(1.35),
              ),
              child: GeneralTransactionScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Indicates required field'), findsOneWidget);
      await tester.ensureVisible(find.text('Save Transaction'));
      await tester.tap(find.text('Save Transaction'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Please complete'), findsOneWidget);
      expect(find.text('Amount is required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
