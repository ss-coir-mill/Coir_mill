import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/access_denied_screen.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/financial_period_ledger_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';
import 'package:frontend/widgets/custom_scaffold.dart';
import 'package:frontend/widgets/payment_splits_editor.dart';

class _AuditCompanyProvider extends CompanyProvider {
  _AuditCompanyProvider() {
    isGlobalAdmin = false;
    userGlobalRole = 'Admin';
    currentRole = 'Admin';
    currentOrgId = 100000;
    currentOrgName = 'SS Coir Group Long Organization Name';
    currentCompanyId = 100008;
    companyName = 'SS Coir Mill Manufacturing Unit';
    setAvailableEntities(
      orgs: const [
        {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Group Long Organization Name'},
      ],
      companies: const [
        {'id': 100008, 'name': 'SS Coir Mill Manufacturing Unit', 'organisation_id': 100000},
      ],
      permissions: const [
        'dashboard.view',
        'ledger.periods.view',
        'ledger.periods.manage',
        'ledger.periods.close',
        'ledger.periods.reopen',
        'ledger.daily.view',
        'hr.view',
        'purchases.view',
        'sales.view',
      ],
    );
  }
}

class _FakeAuditApi extends ApiService {
  @override
  Future<List<Map<String, dynamic>>> fetchCompanies({int? organisationId}) async => [
        {'id': 100008, 'name': 'SS Coir Mill Manufacturing Unit', 'organisation_id': 100000},
      ];

  @override
  Future<List<Map<String, dynamic>>> getFinancialPeriods({int? companyId}) async => [
        {
          'id': 1,
          'company_id': companyId ?? 100008,
          'name': 'FY 2026-27 (Main Accounting Period)',
          'start_date': '2026-04-01',
          'end_date': '2027-03-31',
          'status': 'Open',
          'is_initial': true,
        },
      ];

  @override
  Future<Map<String, dynamic>> getPeriodBalances({
    required int periodId,
    String? entityType,
    int? entityId,
    String? fromDate,
    String? toDate,
    bool includeTransactions = false,
    int? companyId,
  }) async =>
      {
        'period': {'id': 1, 'name': 'FY 2026-27', 'status': 'Open', 'is_initial': true},
        'items': [
          {
            'entity_type': entityType ?? 'payment_account',
            'entity_id': 590,
            'entity_name': 'Canara Bank Current Account - Primary Operations',
            'entity_meta': 'Bank • A/C 1234567890',
            'opening_signed': 50000.0,
            'opening_balance': 50000.0,
            'opening_direction': 'debit',
            'opening_direction_label': 'Dr (Available)',
            'opening_source_type': 'manual',
            'total_increases': 25000.0,
            'total_decreases': 10000.0,
            'closing_signed': 65000.0,
            'closing_balance': 65000.0,
            'closing_direction': 'debit',
            'closing_direction_label': 'Dr (Available)',
            'transaction_count': 8,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> getSuggestedFinancialPeriod({int fyStartMonth = 4, int? companyId}) async => {
        'name': 'FY 2027-28',
        'start_date': '2027-04-01',
        'end_date': '2028-03-31',
        'fy_start_month': fyStartMonth,
      };
}

void main() {
  test('FormatService resolvedFontScale maps presets and avoids double-scaling textTheme', () async {
    await FormatService.instance.applySettings(
      orgId: 100000,
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      preferences: {
        'theme_mode': 'Dark Mode',
        'use_default_theme': true,
        'font_size': 'Extra Large',
        'table_density': 'Compact',
      },
      persist: false,
    );

    expect(FormatService.instance.resolvedFontScale, closeTo(1.16, 0.001));
    final defaultTheme = FormatService.instance.buildTheme(isDark: true);
    expect(defaultTheme.visualDensity, VisualDensity.compact);
    // Body medium should stay at base size (~14) because MaterialApp.builder applies MediaQuery.textScaler
    expect(defaultTheme.textTheme.bodyMedium?.fontSize ?? 14.0, lessThanOrEqualTo(16.0));
  });

  testWidgets('CustomScaffold & DashboardScreen render on 360x740 Dark Mode with Extra Large text scale without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await FormatService.instance.applySettings(
      orgId: 100000,
      dateFormat: 'dd/MM/yyyy',
      currencySymbol: '₹',
      currencyCode: 'INR',
      preferences: {
        'theme_mode': 'Dark Mode',
        'use_default_theme': false,
        'font_size': 'Extra Large',
        'primary_color': '#009688',
        'secondary_color': '#1A237E',
      },
      persist: false,
    );

    final darkTheme = FormatService.instance.buildTheme(isDark: true);
    final api = _FakeAuditApi();
    final cp = _AuditCompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          theme: darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(FormatService.instance.resolvedFontScale),
            ),
            child: child!,
          ),
          home: const DashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(CustomScaffold), findsOneWidget);
    expect(find.text('Billing & Operations'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AccessDeniedScreen renders on 360x640 Dark Mode with 1.35x text scale without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final darkTheme = FormatService.instance.buildTheme(isDark: true);
    final cp = _AuditCompanyProvider();

    await tester.pumpWidget(
      ChangeNotifierProvider<CompanyProvider>.value(
        value: cp,
        child: MaterialApp(
          theme: darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.35)),
            child: child!,
          ),
          home: const AccessDeniedScreen(
            module: 'Payroll & Financial Period Management',
            action: 'approve',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Access Denied'), findsWidgets);
    expect(find.text('Return to Dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FinancialPeriodLedgerScreen renders responsive controls and entity cards on 360x740 without overflow', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final api = _FakeAuditApi();
    final cp = _AuditCompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: FinancialPeriodLedgerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Canara Bank Current Account - Primary Operations'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PaymentSplitsEditor stacks fields cleanly inside narrow 280px container without overflow', (tester) async {
    final entries = [
      PaymentSplitEntry(
        paymentAccountId: 1,
        paymentAccountName: 'Canara Bank Current Account (Main Mill)',
        paymentMode: 'NEFT/RTGS Transfer',
        initialAmount: '2500',
        initialReference: 'UTR1234567890',
      ),
    ];
    addTearDown(() {
      for (final e in entries) {
        e.dispose();
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: SingleChildScrollView(
                child: PaymentSplitsEditor(
                  keyPrefix: 'audit_split',
                  entries: entries,
                  accounts: const [
                    {'id': 1, 'name': 'Canara Bank Current Account (Main Mill)'},
                    {'id': 2, 'name': 'Petty Cash'},
                  ],
                  paymentModes: const ['Cash', 'NEFT/RTGS Transfer', 'UPI'],
                  showReference: true,
                  expectedTotal: 2500,
                  onChanged: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Payment Accounts & Split Amounts'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
