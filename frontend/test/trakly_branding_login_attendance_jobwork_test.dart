import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/dashboard_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/screens/login_screen.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/calculation_service.dart';
import 'package:frontend/widgets/app_standard_dropdown.dart';
import 'package:frontend/widgets/custom_scaffold.dart';

class _TestBrandingApi extends ApiService {
  final Map<int, Map<String, dynamic>> profilesByCompany;
  int activeCompanyId = 1;

  _TestBrandingApi(this.profilesByCompany);

  @override
  Future<void> setActiveCompany({
    required int id,
    required String name,
    String? code,
    String? role,
    List<dynamic>? permissions,
    int? organisationId,
    String? organisationName,
    String? dbName,
    String? dbHost,
    int? dbPort,
    String? dbUser,
    String? dbPassword,
  }) async {
    activeCompanyId = id;
  }

  @override
  Future<Map<String, dynamic>?> getCompanyProfile({int? companyId}) async {
    return profilesByCompany[companyId ?? activeCompanyId];
  }

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => {'global_enforced': false};

  @override
  Future<void> loadAppConfigurationsCache() async {}

  @override
  Future<bool> hasToken() async => true;

  @override
  ImageProvider? buildMediaImageProvider(String? rawPath) {
    if (rawPath == null || rawPath.trim().isEmpty) return null;
    // 1x1 valid transparent PNG bytes so widget tests verify Image rendering without network calls
    return MemoryImage(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
  }
}

class _DelayedLoginApi extends ApiService {
  int loginCallCount = 0;
  int profileFetchCount = 0;
  Completer<String?>? loginCompleter;
  bool shouldFailNext = false;

  @override
  Future<String> initBaseUrl() async => 'https://api.am.veininfotech.com';

  @override
  String get baseUrl => 'https://api.am.veininfotech.com';

  @override
  Future<bool> hasToken() async => true;

  @override
  Future<Map<String, dynamic>> getGlobalFormatSettings() async => {'global_enforced': false};

  @override
  Future<String?> login(String username, String password, {bool rememberMe = true}) async {
    loginCallCount += 1;
    if (loginCompleter != null && !loginCompleter!.isCompleted) {
      return loginCompleter!.future;
    }
    if (shouldFailNext) {
      return 'Invalid credentials';
    }
    return null;
  }

  @override
  Future<Map<String, dynamic>?> fetchUserProfile() async {
    profileFetchCount += 1;
    return {
      'id': 5,
      'username': 'manager1',
      'role': 'CompanyAdmin',
      'is_global_admin': false,
      'organisations': [
        {'id': 10, 'name': 'SS Group'},
      ],
      'companies': [
        {
          'id': 1,
          'name': 'SS Coir Mill',
          'organisation_id': 10,
          'role': 'CompanyAdmin',
          'status': 'Active',
          'logo_filename': '/uploads/company_1.png',
          'permissions': ['dashboard.view'],
        },
      ],
      'permissions': ['dashboard.view'],
      'global_format_settings': {'global_enforced': false},
    };
  }
}

class _AttendanceApi extends ApiService {
  @override
  Future<List<dynamic>> getEmployees() async => [
        {
          'id': 1,
          'name': 'Arun Kumar',
          'designation': 'Spinner',
          'wage_type': 'Daily',
          'wage_rate': 600.0,
          'daily_working_hours': 8.0,
          'employee_type': 'Company Employee',
          'is_active': true,
        },
        {
          'id': 2,
          'name': 'Bala Murugan',
          'designation': 'Loader',
          'wage_type': 'Monthly',
          'wage_rate': 18000.0,
          'daily_working_hours': 9.0,
          'employee_type': 'Company Employee',
          'is_active': true,
        },
      ];

  @override
  Future<List<dynamic>> getAttendance(String dateStr) async {
    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return [
      {
        'id': 101,
        'employee_id': 1,
        'date': todayKey,
        'status': 'Present',
        'hours_worked': 8.0,
        'permission_hours': 0.0,
        'is_closed': 0,
      },
      {
        'id': 102,
        'employee_id': 2,
        'date': todayKey,
        'status': 'Present',
        'hours_worked': 9.0,
        'permission_hours': 1.0,
        'is_closed': 0,
      },
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? fromDate,
    String? toDate,
    String? holidayDate,
    bool forAttendance = false,
  }) async =>
      [];

  @override
  Future<List<dynamic>> getHrSchedules() async => [];

  @override
  List<String> getConfigList(String category, List<String> fallback) => fallback;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Company-Branded Navigation Bar', () {
    testWidgets('displays company logo, name and page title in left/primary area and uses clean fallback icon when logo missing', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = _TestBrandingApi({
        1: {'id': 1, 'company_name': 'Alpha Coir Mill', 'logo_filename': '/uploads/alpha.png'},
        2: {'id': 2, 'company_name': 'Beta Fibre Works', 'logo_filename': null},
      });
      final cp = CompanyProvider()
        ..isGlobalAdmin = false
        ..userGlobalRole = 'Manager';
      await cp.setActiveCompany(api, {
        'id': 1,
        'name': 'Alpha Coir Mill',
        'role': 'Manager',
        'logo_filename': '/uploads/alpha.png',
        'permissions': ['dashboard.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(
            home: CustomScaffold(
              title: 'HR & Payroll',
              body: SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final brandingFinder = find.byKey(const Key('navbar_company_branding'));
      final brandingRect = tester.getRect(brandingFinder);
      final bellRect = tester.getRect(find.byKey(const Key('navbar_notification_bell')));
      expect(brandingRect.left, lessThan(bellRect.left));
      expect(brandingRect.left, lessThan(220));
      expect(find.descendant(of: brandingFinder, matching: find.text('Alpha Coir Mill')), findsOneWidget);
      expect(find.descendant(of: brandingFinder, matching: find.text('HR & Payroll')), findsOneWidget);
      expect(find.byKey(const ValueKey('company_logo_img_1_/uploads/alpha.png')), findsOneWidget);

      // Switch to Company 2 with NO uploaded logo -> prior company logo must clear immediately and show fallback business icon (never Trakly icon)
      await cp.setActiveCompany(api, {
        'id': 2,
        'name': 'Beta Fibre Works',
        'role': 'Manager',
        'logo_filename': null,
        'permissions': ['dashboard.view'],
      });
      await tester.pumpAndSettle();

      expect(cp.logoFilename, isNull);
      expect(find.descendant(of: brandingFinder, matching: find.text('Beta Fibre Works')), findsOneWidget);
      expect(find.byKey(const ValueKey('company_logo_img_1_/uploads/alpha.png')), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('navbar_company_logo')), matching: find.byIcon(Icons.business)), findsOneWidget);
    });

    testWidgets('renders compactly on 360px mobile screen with 1.3x font scale without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final api = _TestBrandingApi({
        1: {'id': 1, 'company_name': 'Very Long Coir Manufacturing Company Name Pvt Ltd', 'logo_filename': null},
      });
      final cp = CompanyProvider()
        ..isGlobalAdmin = false
        ..userGlobalRole = 'Manager';
      await cp.setActiveCompany(api, {
        'id': 1,
        'name': 'Very Long Coir Manufacturing Company Name Pvt Ltd',
        'role': 'Manager',
        'permissions': ['dashboard.view'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(360, 740), textScaler: TextScaler.linear(1.3)),
              child: CustomScaffold(
                title: 'Purchases & Sales',
                actions: [
                  IconButton(onPressed: () {}, icon: const Icon(Icons.notifications_outlined)),
                ],
                body: const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('navbar_company_branding')), findsOneWidget);
      expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    });
  });

  group('2. Login Speed & Loading State', () {
    testWidgets('shows Signing in..., disables button to block duplicate submits, avoids double profile fetch on first login, and shows retry on error', (tester) async {
      final api = _DelayedLoginApi();
      api.loginCompleter = Completer<String?>();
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

      await tester.enterText(find.byKey(const Key('login_username_field')), 'manager1');
      await tester.enterText(find.byKey(const Key('login_password_field')), 'secret123');
      await tester.tap(find.byKey(const Key('login_submit_btn')));
      await tester.pump();

      expect(find.text('Signing in...'), findsOneWidget);
      final FilledButton btn = tester.widget(find.byKey(const Key('login_submit_btn')));
      expect(btn.onPressed, isNull);
      expect(api.loginCallCount, 1);

      // Second tap while in-flight must not trigger duplicate login request
      await tester.tap(find.byKey(const Key('login_submit_btn')), warnIfMissed: false);
      await tester.pump();
      expect(api.loginCallCount, 1);

      // Return error -> displays error banner with Retry option
      api.loginCompleter!.complete('Invalid username or password.');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('login_error_banner')), findsOneWidget);
      expect(find.byKey(const Key('login_retry_btn')), findsOneWidget);
      expect(find.text('Sign In'), findsOneWidget);

      // Complete Retry successfully -> single authorized company enters DashboardScreen without duplicate /auth/me fetch
      api.loginCompleter = null;
      api.shouldFailNext = false;
      await tester.tap(find.byKey(const Key('login_retry_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(api.profileFetchCount, 1);
    });
  });

  group('3. Attendance Net Working Hours', () {
    test('calculates Net Working Hours accurately with permission, multiple entries, rejected permission, and missing check-in/out', () {
      // 9h total - 1h permission = 8h 00m
      final basic = CalculationService.calculateAttendanceWorkingHours(
        status: 'Present',
        hoursWorked: 9.0,
        permissionHours: 1.0,
        defaultDailyHours: 9.0,
      );
      expect(basic['total_hours'], closeTo(9.0, 0.001));
      expect(basic['permission_hours'], closeTo(1.0, 0.001));
      expect(basic['net_hours'], closeTo(8.0, 0.001));
      expect(CalculationService.formatWorkingHoursMinutes(basic['net_hours']!), '8h 00m');

      // Multiple permission entries without double deduction (deduplicated by ID)
      final multi = CalculationService.calculateAttendanceWorkingHours(
        status: 'Present',
        hoursWorked: 9.0,
        permissionEntries: const [
          {'id': 1, 'permission_hours': 0.5, 'permission_status': 'Approved'},
          {'id': 1, 'permission_hours': 0.5, 'permission_status': 'Approved'},
          {'id': 2, 'permission_hours': 0.75, 'permission_status': 'Approved'},
          {'id': 3, 'permission_hours': 1.0, 'permission_status': 'Rejected'},
        ],
      );
      expect(multi['permission_hours'], closeTo(1.25, 0.001));
      expect(multi['net_hours'], closeTo(7.75, 0.001));
      expect(CalculationService.formatWorkingHoursMinutes(multi['net_hours']!), '7h 45m');

      // Missing check-out safe handling: returns 0h 00m cleanly instead of negative/crash
      final missing = CalculationService.calculateAttendanceWorkingHours(
        status: 'Present',
        hoursWorked: null,
        permissionHours: 1.0,
        defaultDailyHours: 8.0,
        checkIn: '09:00',
        checkOut: null,
      );
      expect(missing['net_hours'], 0.0);
      expect(CalculationService.formatWorkingHoursMinutes(missing['net_hours']!), '0h 00m');
    });

    testWidgets('AttendanceViewerTab renders formatted Net Working Hours instead of ✓ tick', (tester) async {
      final api = _AttendanceApi();
      final cp = CompanyProvider()..isGlobalAdmin = false;
      await cp.setActiveCompany(api, {
        'id': 1,
        'name': 'SS Coir Mill',
        'role': 'Manager',
        'permissions': ['hr.view', 'hr.attendance.view', 'hr.attendance.mark'],
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiService>.value(value: api),
            ChangeNotifierProvider<CompanyProvider>.value(value: cp),
          ],
          child: const MaterialApp(home: Scaffold(body: AttendanceViewerTab())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('✓'), findsNothing);
      expect(find.text('8h 00m'), findsNWidgets(2)); // 8h - 0h = 8h 00m and 9h - 1h = 8h 00m
      expect(find.text('-1h p'), findsOneWidget);
    });
  });

  group('4. Job Work Default Overtime Selection', () {
    testWidgets('JobWorkAddDialog defaults to Overtime while allowing switching to other Job Types', (tester) async {
      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JobWorkAddDialog(
              jobTypes: const [
                {'id': 1, 'name': 'Curling', 'remarks': 'Standard curling'},
                {'id': 2, 'name': 'Overtime', 'remarks': 'Extra shift work'},
                {'id': 3, 'name': 'Baling', 'remarks': 'Bale packing'},
              ],
              employees: const [
                {'id': 1, 'name': 'Worker A', 'designation': 'Spinner', 'employee_type': 'Company Employee'},
              ],
              onSave: (payload) async {
                savedPayload = payload;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default selected Job Type should be Overtime
      final dropdown = tester.widget<AppStandardDropdown<String>>(find.byKey(const Key('jw_type_dropdown')));
      expect(dropdown.value, 'Overtime');
      expect(find.text('Overtime'), findsOneWidget);
      final remField = tester.widget<TextFormField>(find.byKey(const Key('jw_remarks_field')));
      expect(remField.controller?.text, 'Extra shift work');

      // Can switch to Curling and save without issue
      await tester.tap(find.byKey(const Key('jw_type_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Curling').last);
      await tester.pumpAndSettle();
      expect(remField.controller?.text, 'Standard curling');

      await tester.enterText(find.byKey(const Key('jw_price_field')), '100');
      await tester.tap(find.text('Worker A'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('jw_save_btn')));
      await tester.tap(find.byKey(const Key('jw_save_btn')));
      await tester.pumpAndSettle();

      expect(savedPayload?['jobType'], 'Curling');
    });
  });
}
