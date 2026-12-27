import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/format_service.dart';

class _OwnerProvider extends CompanyProvider {
  _OwnerProvider() {
    isGlobalAdmin = false;
    userGlobalRole = 'OrgAdmin';
    currentRole = 'Owner';
    currentOrgId = 100000;
    currentOrgName = 'SS Coir Org';
    currentCompanyId = 100008;
    companyName = 'SS Coir Mill';
    setAvailableEntities(
      orgs: const [
        {'id': 100000, 'organization_id': 100000, 'org_name': 'SS Coir Org', 'name': 'SS Coir Org'},
      ],
      companies: const [
        {'id': 100008, 'name': 'SS Coir Mill', 'organisation_id': 100000, 'organization_id': 100000},
      ],
      permissions: const ['hr.read', 'hr.payroll.view', 'hr.payroll.calculate'],
    );
  }
}

class _LivePayloadFakeApi extends ApiService {
  @override
  Future<List<Map<String, dynamic>>> getPayrollHistory() async {
    return [
      {
        'from_date': '2026-11-22',
        'to_date': '2026-12-23',
        'create_date': '2026-12-24',
        'payment_date': '2026-12-23',
        'employee_count': 1,
        'total_gross': 10230.0,
        'total_net': 10230.0,
        'total_paid': 10230.0,
      },
      {
        'from_date': '2026-12-15',
        'to_date': '2026-12-21',
        'create_date': '2026-12-22',
        'payment_date': '2026-12-22',
        'employee_count': 12,
        'total_gross': 36430.5,
        'total_net': 20860.0,
        'total_paid': 20620.0,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getPayrollsByBatch(String fromDate, String toDate, String createDate) async {
    return [
      {
        'id': 177,
        'company_id': 100008,
        'employee_id': 88952,
        'employee_name': 'Siva Kumar',
        'designation': 'Supervisor',
        'employee_type': 'Company Employee',
        'from_date': '2026-11-22',
        'to_date': '2026-12-23',
        'create_date': '2026-12-24',
        'status': 'Paid',
        'gross_salary': 10230.0,
        'net_salary': 10230.0,
        'paid_amount': 10230.0,
        'balance': 0.0,
      }
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'company_id': 100008,
      'custom_base_url': 'https://api.am.veininfotech.com',
    });
    await FormatService.instance.resetToDefaults(clearGlobal: true);
  });

  for (final size in [const Size(360, 800), const Size(1280, 800)]) {
    testWidgets('HrEmployeesScreen Payroll tab displays payroll batch list cleanly at ${size.width.toInt()}px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final cp = _OwnerProvider();
      final api = _LivePayloadFakeApi();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
            Provider<ApiService>.value(value: api),
          ],
          child: const MaterialApp(
            home: HrEmployeesScreen(initialTabIndex: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Payroll History'), findsOneWidget);
      expect(find.text('No payroll history yet'), findsNothing);
      expect(find.text('2026-11-22  →  2026-12-23'), findsOneWidget);
      expect(find.text('2026-12-15  →  2026-12-21'), findsOneWidget);

      await tester.tap(find.text('2026-11-22  →  2026-12-23'));
      await tester.pumpAndSettle();
      expect(find.text('Siva Kumar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
