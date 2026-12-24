import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/employees_screen.dart';
import 'package:frontend/services/api_service.dart';

class _FakeEmployeesApiService extends ApiService {
  final List<dynamic> mockEmployees;

  _FakeEmployeesApiService(this.mockEmployees);

  @override
  Future<List<dynamic>> getEmployees() async => mockEmployees;

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildTestApp(List<dynamic> employees) {
    final cp = CompanyProvider();
    cp.isGlobalAdmin = false;
    cp.setActiveCompany(ApiService(), {
      'id': 1,
      'name': 'SS Coir Mill',
      'code': 'SSCM',
      'role': 'Manager',
      'permissions': ['hr.view', 'hr.employees.view'],
    });

    return MultiProvider(
      providers: [
        Provider<ApiService>(create: (_) => _FakeEmployeesApiService(employees)),
        ChangeNotifierProvider<CompanyProvider>.value(value: cp),
      ],
      child: const MaterialApp(
        home: Scaffold(body: EmployeesTab()),
      ),
    );
  }

  testWidgets('Category & Employee Type dropdowns filter employees by ALL, Monthly, Daily, Hourly', (WidgetTester tester) async {
    await tester.pumpWidget(buildTestApp([
      {'id': 1, 'name': 'Ramesh', 'designation': 'Manager', 'phone': '111', 'wage_type': 'Monthly', 'wage_rate': 25000, 'employee_type': 'Company Employee'},
      {'id': 2, 'name': 'Suresh', 'designation': 'Operator', 'phone': '222', 'wage_type': 'Daily', 'wage_rate': 600, 'employee_type': 'Company Employee'},
      {'id': 3, 'name': 'Ganesh', 'designation': 'Helper', 'phone': '333', 'wage_type': '', 'wage_rate': 500},
      {'id': 4, 'name': 'Mahesh', 'designation': 'Loader', 'phone': '444', 'wage_type': 'Hourly', 'wage_rate': 90, 'employee_type': 'Company Employee'},
    ]));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('emp_category_filter_dropdown')), findsOneWidget);
    expect(find.byKey(const Key('emp_type_filter_dropdown')), findsOneWidget);

    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Ganesh'), findsOneWidget);
    expect(find.text('Mahesh'), findsOneWidget);

    await tester.tap(find.byKey(const Key('emp_category_filter_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Monthly (1)').last);
    await tester.pumpAndSettle();
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Suresh'), findsNothing);
    expect(find.text('Ganesh'), findsNothing);
    expect(find.text('Mahesh'), findsNothing);

    await tester.tap(find.byKey(const Key('emp_category_filter_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily (2)').last);
    await tester.pumpAndSettle();
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Ganesh'), findsOneWidget);
    expect(find.text('Ramesh'), findsNothing);
    expect(find.text('Mahesh'), findsNothing);

    await tester.tap(find.byKey(const Key('emp_category_filter_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hourly (1)').last);
    await tester.pumpAndSettle();
    expect(find.text('Mahesh'), findsOneWidget);
    expect(find.text('Ramesh'), findsNothing);
    expect(find.text('Suresh'), findsNothing);

    await tester.tap(find.byKey(const Key('emp_category_filter_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ALL (4)').last);
    await tester.pumpAndSettle();
    expect(find.text('Ramesh'), findsOneWidget);
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.text('Ganesh'), findsOneWidget);
    expect(find.text('Mahesh'), findsOneWidget);
  });

  testWidgets('Empty category shows fallback message and Show ALL resets filter', (WidgetTester tester) async {
    await tester.pumpWidget(buildTestApp([
      {'id': 1, 'name': 'Ramesh', 'designation': 'Manager', 'phone': '111', 'wage_type': 'Monthly', 'wage_rate': 25000},
    ]));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('emp_category_filter_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hourly (0)').last);
    await tester.pumpAndSettle();

    expect(find.text('No Hourly employees found.'), findsOneWidget);
    expect(find.text('Show ALL'), findsOneWidget);

    await tester.tap(find.text('Show ALL'));
    await tester.pumpAndSettle();

    expect(find.text('Ramesh'), findsOneWidget);
  });
}
