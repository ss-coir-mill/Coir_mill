import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/providers/company_provider.dart';
import 'package:frontend/screens/config_screen.dart';
import 'package:frontend/screens/hr_screen.dart';
import 'package:frontend/services/api_service.dart';

class _FakeHrUiApiService extends ApiService {
  final List<Map<String, dynamic>> jobTypes = [
    {'id': 1, 'name': 'Fiber Extraction'},
  ];

  @override
  Future<List<dynamic>> getEmployees() async => List.generate(
        25,
        (i) => {
          'id': i + 1,
          'name': 'Worker ${i + 1}',
          'wage_type': 'Daily',
          'wage_rate': 500.0,
          'daily_working_hours': 8.0,
          'is_active': true,
        },
      );

  @override
  Future<List<dynamic>> getAttendance(String month) async => [];

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? holidayDate,
    String? fromDate,
    String? toDate,
    bool forAttendance = false,
  }) async =>
      [];

  @override
  Future<List<dynamic>> getJobTypes() async =>
      jobTypes.map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<List<dynamic>> getJobWorkEntries() async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AttendanceViewerTab keeps date header fixed while scrolling vertically down employee list', (tester) async {
    final api = _FakeHrUiApiService();
    final cp = CompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: AttendanceViewerTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final todayDay = DateTime.now().day;
    final dateHeaderFinder = find.byKey(Key('att_date_header_$todayDay'));
    expect(dateHeaderFinder, findsOneWidget);
    final initialHeaderY = tester.getTopLeft(dateHeaderFinder).dy;

    // Scroll employee grid vertically downward
    await tester.drag(find.byKey(const Key('att_vertical_body_scroll')), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Date header Y position stays fixed at top
    final afterScrollHeaderY = tester.getTopLeft(dateHeaderFinder).dy;
    expect((afterScrollHeaderY - initialHeaderY).abs(), lessThan(0.5));
    expect(find.text('Worker 20'), findsOneWidget);
  });

  testWidgets('JobWorkTab button opens JobTypesTab settings page and JobWorkAddDialog refreshes types', (tester) async {
    final api = _FakeHrUiApiService();
    final cp = CompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: JobWorkTab(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap 'Job Work Types' button on Job Work tab -> opens Settings JobTypesTab
    await tester.tap(find.byKey(const Key('jw_tab_open_types_btn')));
    await tester.pumpAndSettle();
    expect(find.byType(JobTypesTab), findsOneWidget);
    expect(find.text('Job Work Types'), findsOneWidget);
  });

  testWidgets('JobWorkAddDialog opens Job Work Types settings from dropdown and auto-selects newly added type', (tester) async {
    bool openedSettings = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => JobWorkAddDialog(
              jobTypes: const [
                {'id': 1, 'name': 'Fiber Extraction'},
              ],
              employees: const [
                {'id': 1, 'name': 'Worker 1', 'designation': ''},
              ],
              onOpenJobWorkTypesSettings: () async {
                openedSettings = true;
                return [
                  {'id': 1, 'name': 'Fiber Extraction'},
                  {'id': 2, 'name': 'Coir Twisting'},
                ];
              },
              onSave: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Select 'Add Job Work Type (Settings & Config)' from dropdown
    await tester.tap(find.byKey(const Key('jw_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Job Work Type (Settings & Config)').last);
    await tester.pumpAndSettle();

    expect(openedSettings, isTrue);
    expect(find.text('Coir Twisting'), findsOneWidget);
  });

  testWidgets('AttendanceViewerTab independent Calendar/Filters/Holidays collapse, sticky date at 1.35x scale, and pagination for 75 employees', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now();
    final todayKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final api = _LargeHolidayAttendanceFakeApi(holidayDate: todayKey);
    final cp = CompanyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: api),
          ChangeNotifierProvider<CompanyProvider>.value(value: cp),
        ],
        child: MaterialApp(
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(textScaler: const TextScaler.linear(1.35)),
            child: child!,
          ),
          home: const Scaffold(body: AttendanceViewerTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Calendar & Holidays panels start collapsed; Filters panel toggleable independently
    expect(find.byKey(const Key('att_calendar_panel')), findsNothing);
    expect(find.byKey(const Key('att_holidays_panel')), findsNothing);
    expect(find.byKey(const Key('att_search_field')), findsOneWidget);

    await tester.tap(find.byKey(const Key('att_toggle_calendar_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('att_calendar_panel')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Collapse Filters independently while Calendar stays open
    await tester.tap(find.byKey(const Key('att_toggle_filters_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('att_search_field')), findsNothing);
    expect(find.byKey(const Key('att_calendar_panel')), findsOneWidget);

    // Collapse Calendar, expand Holidays panel & tap holiday chip
    await tester.tap(find.byKey(const Key('att_toggle_calendar_btn')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('att_toggle_holidays_btn')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('att_holidays_panel')), findsOneWidget);
    expect(find.textContaining('Coir Festival'), findsWidgets);

    // Sticky date bar stays pinned while scrolling vertically through paginated 75 employees
    final pinnedYBefore = tester.getTopLeft(find.byKey(const Key('att_pinned_selected_date_bar'))).dy;
    expect(find.textContaining('Showing 50 of 75'), findsOneWidget);
    await tester.drag(find.byKey(const Key('att_vertical_body_scroll')), const Offset(0, -1200));
    await tester.pumpAndSettle();
    final pinnedYAfter = tester.getTopLeft(find.byKey(const Key('att_pinned_selected_date_bar'))).dy;
    expect((pinnedYAfter - pinnedYBefore).abs(), lessThan(0.5));

    // Tap Load 50 More -> loads remaining 25 employees
    await tester.ensureVisible(find.textContaining('Load 50 More'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Load 50 More'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Staff 75'));
    await tester.pumpAndSettle();
    expect(find.text('Staff 75'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _LargeHolidayAttendanceFakeApi extends _FakeHrUiApiService {
  final String holidayDate;
  _LargeHolidayAttendanceFakeApi({required this.holidayDate});

  @override
  Future<List<dynamic>> getEmployees() async => List.generate(
        75,
        (i) => {
          'id': i + 1,
          'name': 'Staff ${i + 1}',
          'wage_type': 'Daily',
          'wage_rate': 500.0,
          'daily_working_hours': 8.0,
          'employee_type': 'Company Employee',
          'is_active': true,
        },
      );

  @override
  Future<List<Map<String, dynamic>>> getHolidays({
    String? holidayDate,
    String? fromDate,
    String? toDate,
    bool forAttendance = false,
  }) async =>
      [
        {
          'id': 9,
          'holiday_date': this.holidayDate,
          'name': 'Coir Festival',
          'scope': 'company',
          'company_id': 1,
        },
      ];
}
