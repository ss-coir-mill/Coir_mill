import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'dart:math' as math;
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/styled_tab_bar.dart';
import 'attendance_view_screen.dart';
import 'employees_screen.dart';
import 'config_screen.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../services/transaction_service.dart';
import '../widgets/governance_badge.dart';
import '../services/governance_service.dart';
import '../widgets/request_edit_delete_dialog.dart';
import '../widgets/remark_display.dart';
import '../widgets/payment_splits_editor.dart';
import '../widgets/form_validation_helper.dart';
import '../utils/employee_type_helper.dart';

class HrEmployeesScreen extends StatelessWidget {
  final int initialTabIndex;
  final bool autoOpenAddJobWork;
  final bool autoOpenCreatePayroll;

  const HrEmployeesScreen({
    super.key,
    this.initialTabIndex = 0,
    this.autoOpenAddJobWork = false,
    this.autoOpenCreatePayroll = false,
  });

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final bool canEmp = cp.hasSuperAdminAuthority || cp.hasPermission('hr.employees', 'view') || cp.hasPermission('hr', 'read') || cp.hasPermission('hr', 'manage');
    final bool canAtt = cp.hasSuperAdminAuthority || cp.hasPermission('hr.attendance', 'view') || cp.hasPermission('hr.attendance', 'mark') || cp.hasPermission('hr', 'read') || cp.hasPermission('hr', 'manage');
    final bool canJw = cp.hasSuperAdminAuthority || cp.hasPermission('hr.job_work', 'view') || cp.hasPermission('hr', 'read') || cp.hasPermission('hr', 'manage');
    final bool canPay = cp.hasSuperAdminAuthority || cp.hasPermission('hr.payroll', 'view') || cp.hasPermission('hr.payroll', 'calculate') || cp.hasPermission('hr', 'read') || cp.hasPermission('hr', 'manage');

    final tabs = <Tab>[];
    final views = <Widget>[];
    if (canEmp) {
      tabs.add(const Tab(text: 'Employees', icon: Icon(Icons.people)));
      views.add(const EmployeesTab());
    }
    if (canAtt) {
      tabs.add(const Tab(text: 'Attendance', icon: Icon(Icons.calendar_month)));
      views.add(const AttendanceViewerTab());
    }
    if (canJw) {
      tabs.add(const Tab(text: 'Job Work', icon: Icon(Icons.work)));
      views.add(JobWorkTab(autoOpenAddDialog: autoOpenAddJobWork));
    }
    if (canPay) {
      tabs.add(const Tab(text: 'Payroll', icon: Icon(Icons.payments)));
      views.add(WagesTab(autoOpenCreatePayroll: autoOpenCreatePayroll));
    }
    if (tabs.isEmpty) {
      return const CustomScaffold(
        title: 'HR & Payroll',
        requiredModule: 'hr',
        body: Center(child: Text('You do not have permission to view HR & Payroll sections.')),
      );
    }

    return DefaultTabController(
      length: tabs.length,
      initialIndex: initialTabIndex.clamp(0, tabs.length - 1),
      child: CustomScaffold(
        title: 'HR & Payroll',
        bottom: AppStyledTabBar(tabs: tabs),
        body: TabBarView(children: views),
      ),
    );
  }
}

class AttendanceTab extends StatefulWidget {
  const AttendanceTab({super.key});

  @override
  State<AttendanceTab> createState() => _AttendanceTabState();
}

class _AttendanceTabState extends State<AttendanceTab> {
  DateTime _selectedDate = DateTime.now();
  List<dynamic> _employees = [];
  List<String> _configuredEmployeeTypes = List<String>.from(EmployeeTypeHelper.options);
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isHolidayDate = false;
  String _holidayNames = '';
  double _workingDaysPerWeek = 6.0;
  String? _weeklyOffDaysStr;
  String _paidHolidayPolicy = 'Paid';
  String _holidayAddPayMode = 'None';
  double _holidayAddPayValue = 0.0;
  String _selectedCategory = 'ALL';
  String _selectedEmployeeType = 'ALL';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  final Map<int, Map<String, dynamic>> _attendanceData = {};
  final Map<int, TextEditingController> _hoursControllers = {};
  final Map<int, TextEditingController> _permHoursControllers = {};
  final Map<int, TextEditingController> _permReasonControllers = {};
  bool _suppressDataChangeReload = false;

  @override
  void initState() {
    super.initState();
    _loadData();
    SyncService.dataChangeNotifier.addListener(_onDataChange);
  }

  void _onDataChange() {
    if (mounted && !_suppressDataChangeReload) _loadData();
  }

  void _disposeRowControllers() {
    for (final m in [
      _hoursControllers,
      _permHoursControllers,
      _permReasonControllers,
    ]) {
      for (final ctrl in m.values) {
        ctrl.dispose();
      }
      m.clear();
    }
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onDataChange);
    _searchCtrl.dispose();
    _disposeRowControllers();
    super.dispose();
  }

  double _empDailyHours(Map<String, dynamic> emp) {
    final raw = emp['daily_working_hours'];
    if (raw != null && raw.toString().trim().isNotEmpty) {
      final dh = (raw as num?)?.toDouble() ?? double.tryParse(raw.toString()) ?? 8.0;
      if (dh >= 0) return dh;
    }
    return 8.0;
  }

  bool _isActiveEmp(dynamic emp) => EmployeeTypeHelper.isActive(emp);

  List<String> _getAttendanceCategoryOptions(ApiService api) {
    final configured = api.getConfigList('Wage Type', EmployeeTypeHelper.defaultCategories);
    return EmployeeTypeHelper.categoryOptions(_employees, configured: configured);
  }

  List<String> _getAttendanceEmpTypeOptions() => EmployeeTypeHelper.employeeTypeOptions(
        _employees,
        configured: _configuredEmployeeTypes,
      );

  bool _matchesAttendanceFilters(dynamic emp, {required String activeCategory, required String activeEmpType}) {
    return EmployeeTypeHelper.matchesFilters(
      emp,
      selectedCategory: activeCategory,
      selectedEmployeeType: activeEmpType,
      searchQuery: _searchQuery,
    );
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final dateStr = _selectedDate.toIso8601String().split('T').first;
    final results = await Future.wait<dynamic>([
      api.getHrScheduleSettings(),
      api.getEmployees(),
      api.getAttendance(dateStr),
      api.getHolidays(holidayDate: dateStr, forAttendance: true),
      api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options),
    ]);
    if (!mounted) return;
    final settings = results[0] as Map<String, dynamic>;
    final allEmps = results[1] as List<dynamic>;
    final existingAtt = results[2] as List<dynamic>;
    final hols = results[3] as List<dynamic>;
    final activeEmpTypes = results[4] as List<String>;

    final Map<int, dynamic> attMap = {};
    for (var att in existingAtt) {
      attMap[att['employee_id']] = att;
    }
    final emps = List<dynamic>.from(allEmps);

    final Map<int, Map<String, dynamic>> newAttendanceData = {};
    final Map<int, TextEditingController> newHoursControllers = {};
    final Map<int, TextEditingController> newPermHoursControllers = {};
    final Map<int, TextEditingController> newPermReasonControllers = {};

    final bool isHol = hols.isNotEmpty;
    final String holNames = hols
        .map((h) => h['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .join(', ');

    for (var emp in emps) {
      final int empId = emp['id'];
      final existing = attMap[empId];
      final double defDailyHrs = _empDailyHours(emp as Map<String, dynamic>);
      final String status = existing != null
          ? (existing['status']?.toString() ?? 'Present')
          : (isHol ? 'Holiday / Not Worked' : 'Present');
      double hours = defDailyHrs;
      if (existing != null) {
        final rawH = (existing['hours_worked'] as num?)?.toDouble() ?? 0.0;
        if (status == 'Absent' || status == 'Holiday / Not Worked') {
          hours = 0.0;
        } else if (status == 'Half Day') {
          hours = rawH > 0 ? rawH : (defDailyHrs * 0.5);
        } else {
          hours = rawH > 0 ? rawH : defDailyHrs;
        }
      } else if (status == 'Holiday / Not Worked') {
        hours = 0.0;
      }

      final double permHours = (existing?['permission_hours'] as num?)?.toDouble() ?? 0.0;
      final String permReason = existing?['permission_reason']?.toString() ?? '';

      newAttendanceData[empId] = {
        'status': status,
        'hours_worked': hours,
        'notes': existing != null ? (existing['notes'] ?? '') : '',
        'is_closed': existing?['is_closed'] == true,
        'has_existing': existing != null,
        'include_in_save': _isActiveEmp(emp) || existing != null,
      };
      newHoursControllers[empId] = TextEditingController(
        text: hours == hours.roundToDouble() ? hours.toInt().toString() : hours.toString(),
      );
      newPermHoursControllers[empId] = TextEditingController(
        text: permHours > 0 ? permHours.toString() : '',
      );
      newPermReasonControllers[empId] = TextEditingController(text: permReason);
    }

    if (!mounted) {
      for (final m in [newHoursControllers, newPermHoursControllers, newPermReasonControllers]) {
        for (final ctrl in m.values) {
          ctrl.dispose();
        }
      }
      return;
    }

    final oldControllers = <TextEditingController>[
      ..._hoursControllers.values,
      ..._permHoursControllers.values,
      ..._permReasonControllers.values,
    ];

    setState(() {
      _attendanceData
        ..clear()
        ..addAll(newAttendanceData);
      _hoursControllers
        ..clear()
        ..addAll(newHoursControllers);
      _permHoursControllers
        ..clear()
        ..addAll(newPermHoursControllers);
      _permReasonControllers
        ..clear()
        ..addAll(newPermReasonControllers);
      _employees = emps;
      _configuredEmployeeTypes = activeEmpTypes.isNotEmpty ? activeEmpTypes : EmployeeTypeHelper.options;
      _isHolidayDate = isHol;
      _holidayNames = holNames;
      _workingDaysPerWeek = (settings['working_days_per_week'] as num?)?.toDouble() ?? 6.0;
      _weeklyOffDaysStr = settings['weekly_off_days_str']?.toString();
      _paidHolidayPolicy = settings['paid_holiday_policy']?.toString() ?? 'Paid';
      _holidayAddPayMode = settings['holiday_additional_pay_mode']?.toString() ?? 'None';
      _holidayAddPayValue = (settings['holiday_additional_pay_value'] as num?)?.toDouble() ?? 0.0;
      _isLoading = false;
    });

    if (oldControllers.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final ctrl in oldControllers) {
          ctrl.dispose();
        }
      });
    }
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked!= null && picked!= _selectedDate) {
      if (mounted) {
        setState(() => _selectedDate = picked);
        _loadData();
      }
    }
  }

  Future<void> _saveAttendance() async {
    if (!mounted) return;
    setState(() => _isSaving = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final dateStr = _selectedDate.toIso8601String().split('T').first;
    final messenger = ScaffoldMessenger.of(context);

    _suppressDataChangeReload = true;
    try {
      // Validate unlocked inputs before submitting any records
      for (var emp in _employees) {
        final int empId = emp['id'];
        final data = _attendanceData[empId];
        if (data == null || data['is_closed'] == true || data['include_in_save'] != true) continue;
        final String empName = emp['name']?.toString() ?? 'Employee';
        final String st = data['status']?.toString() ?? 'Present';
        final bool unworked = st == 'Absent' || st == 'Holiday / Not Worked';

        if (!unworked) {
          final String hrsText = _hoursControllers[empId]?.text.trim() ?? '';
          final double? parsedHrs = hrsText.isEmpty ? _empDailyHours(emp) : double.tryParse(hrsText);
          if (parsedHrs == null || parsedHrs < 0) {
            messenger.showSnackBar(
              SnackBar(content: Text('Invalid Actual Working Hours for $empName.'), backgroundColor: Colors.red),
            );
            return;
          }
          final String permText = _permHoursControllers[empId]?.text.trim() ?? '';
          final double? parsedPerm = permText.isEmpty ? 0.0 : double.tryParse(permText);
          if (parsedPerm == null || parsedPerm < 0) {
            messenger.showSnackBar(
              SnackBar(content: Text('Invalid Permission Hours for $empName.'), backgroundColor: Colors.red),
            );
            return;
          }
        }
      }

      int savedCount = 0;
      int skippedLockedCount = 0;
      for (var emp in _employees) {
        final int empId = emp['id'];
        final data = _attendanceData[empId];
        if (data != null && data['include_in_save'] == true) {
          if (data['is_closed'] == true) {
            skippedLockedCount++;
            continue;
          }
          final String st = data['status']?.toString() ?? 'Present';
          final bool unworked = st == 'Absent' || st == 'Holiday / Not Worked';
          final String hrsText = _hoursControllers[empId]?.text.trim() ?? '';
          final double hours = unworked
              ? 0.0
              : (hrsText.isEmpty ? _empDailyHours(emp) : (double.tryParse(hrsText) ?? _empDailyHours(emp)));
          final String permText = _permHoursControllers[empId]?.text.trim() ?? '';
          final double permHrs = unworked
              ? 0.0
              : (permText.isEmpty ? 0.0 : (double.tryParse(permText) ?? 0.0));

          await api.saveAttendanceRecord({
            'employee_id': empId,
            'date': dateStr,
            'status': st,
            'hours_worked': hours,
            'permission_hours': permHrs,
            'permission_reason': unworked ? null : _permReasonControllers[empId]?.text.trim(),
            'notes': data['notes'],
          });
          savedCount++;
        }
      }
      if (mounted) {
        await _loadData();
        if (savedCount == 0 && skippedLockedCount > 0) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Attendance for all employees on this date is already locked inside a saved payroll batch.'),
              backgroundColor: Colors.orange,
            ),
          );
        } else {
          final msg = skippedLockedCount > 0
              ? 'Updated $savedCount attendance record(s); skipped $skippedLockedCount locked in payroll.'
              : 'Attendance registered successfully!';
          messenger.showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: Colors.green),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Failed to save attendance: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      _suppressDataChangeReload = false;
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final dateFormatted = FormatService.formatDate(_selectedDate);
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final bool canEnterPerm = !cp.isReadOnly &&
        (cp.isSuperAdmin ||
            cp.isCompanyAdmin ||
            cp.hasPermission('hr', 'manage') ||
            cp.hasPermission('hr.attendance', 'permission_entry'));

    final api = Provider.of<ApiService>(context, listen: false);
    final categories = _getAttendanceCategoryOptions(api);
    final activeCategory = categories.any((c) => c.toLowerCase() == _selectedCategory.toLowerCase())
        ? categories.firstWhere((c) => c.toLowerCase() == _selectedCategory.toLowerCase())
        : 'ALL';
    final empTypes = _getAttendanceEmpTypeOptions();
    final activeEmpType = empTypes.any((t) => t.toLowerCase() == _selectedEmployeeType.toLowerCase())
        ? empTypes.firstWhere((t) => t.toLowerCase() == _selectedEmployeeType.toLowerCase())
        : 'ALL';
    final allActiveEmployees = _employees.where(_isActiveEmp).toList();
    final partitioned = EmployeeTypeHelper.partitionAndGroup(
      _employees,
      selectedCategory: activeCategory,
      selectedEmployeeType: activeEmpType,
      searchQuery: _searchQuery,
      configuredOrder: _configuredEmployeeTypes,
    );
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final hasSpecificNonCompanyFilter = activeEmpType != 'ALL' && activeEmpType != EmployeeTypeHelper.companyEmployee;

    Widget buildAttendanceCard(Map<String, dynamic> emp, {bool isInactiveCard = false}) {
      final String empType = EmployeeTypeHelper.normalize(emp['employee_type']);
      final bool isDark = Theme.of(context).brightness == Brightness.dark;
      final int empId = emp['id'];
      final String wageType = emp['wage_type']?.toString() ?? 'Daily';
      final double wageRate = (emp['wage_rate'] as num?)?.toDouble() ?? 0.0;
      final double defDailyHrs = _empDailyHours(emp);
      final data = _attendanceData[empId] ?? {'status': 'Present', 'hours_worked': defDailyHrs, 'include_in_save': !isInactiveCard};
      final String st = data['status']?.toString() ?? 'Present';
      final bool isClosed = data['is_closed'] == true;
      final bool hasExisting = data['has_existing'] == true;
      final bool includeInSave = data['include_in_save'] == true;
      final bool unworked = st == 'Absent' || st == 'Holiday / Not Worked';

      final double actualHrs = unworked
          ? 0.0
          : (double.tryParse(_hoursControllers[empId]?.text.trim() ?? '') ?? defDailyHrs);
      final double permHrs = unworked
          ? 0.0
          : (double.tryParse(_permHoursControllers[empId]?.text.trim() ?? '') ?? 0.0);

      final calc = CalculationService.calculateDailyAttendanceCompensation(
        wageType: wageType,
        wageRate: wageRate,
        dailyWorkingHours: defDailyHrs,
        storedConversionRate: (emp['permission_rate'] as num?)?.toDouble() ?? 0.0,
        conversionRateMode: emp['permission_rate_mode']?.toString() ?? '',
        attDate: _selectedDate,
        status: st,
        hoursWorked: actualHrs,
        permissionHours: permHrs,
        salaryAdjustment: 0.0,
        isHoliday: _isHolidayDate,
        workingDaysPerWeek: _workingDaysPerWeek,
        weeklyOffDaysStr: _weeklyOffDaysStr,
        paidHolidayPolicy: _paidHolidayPolicy,
        holidayAdditionalPayMode: _holidayAddPayMode,
        holidayAdditionalPayValue: _holidayAddPayValue,
      );

      final List<ButtonSegment<String>> segments = [
        const ButtonSegment(value: 'Present', label: Text('Present')),
        const ButtonSegment(value: 'Half Day', label: Text('Half Day')),
        const ButtonSegment(value: 'Absent', label: Text('Absent')),
        if (_isHolidayDate)
          const ButtonSegment(value: 'Holiday / Not Worked', label: Text('Holiday')),
      ];

      return Card(
        margin: const EdgeInsets.symmetric(vertical: 6),
        color: (isInactiveCard && !includeInSave)
            ? (isDark ? Colors.grey.shade900 : Colors.grey.shade50)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(emp['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: EmployeeTypeHelper.badgeColor(empType, isDark: isDark),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                EmployeeTypeHelper.shortLabel(empType),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: EmployeeTypeHelper.textColor(empType, isDark: isDark),
                                ),
                              ),
                            ),
                            if (isInactiveCard)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade200,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  hasExisting ? 'Inactive (Existing)' : 'Inactive',
                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey.shade800),
                                ),
                              ),
                            if (isClosed)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.amber.shade100,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.amber.shade400),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock, size: 12, color: Colors.amber.shade900),
                                    const SizedBox(width: 3),
                                    Text('Locked in Payroll', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.amber.shade900)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        Text(
                          '${emp['designation'] ?? ''} • $wageType (${FormatService.currencySymbol}${wageRate.toStringAsFixed(0)}) • ${defDailyHrs.toStringAsFixed(1)} hrs/day • Conv: ${FormatService.currencySymbol}${calc['effective_conversion_rate']!.toStringAsFixed(2)}/hr',
                          style: TextStyle(color: Colors.grey[700], fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: (isInactiveCard && !includeInSave) ? Colors.grey.shade200 : Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: (isInactiveCard && !includeInSave) ? Colors.grey.shade400 : Colors.teal.shade200),
                    ),
                    child: Text(
                      (isInactiveCard && !includeInSave)
                          ? 'Excluded (Not Marked)'
                          : 'Payable: ${FormatService.currencySymbol}${calc['final_payable_salary']!.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: (isInactiveCard && !includeInSave) ? Colors.grey.shade700 : Colors.teal.shade900,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
              if (isInactiveCard && !hasExisting && !isClosed) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  key: Key('att_include_inactive_$empId'),
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  value: includeInSave,
                  onChanged: (v) {
                    setState(() {
                      _attendanceData[empId]!['include_in_save'] = v;
                    });
                  },
                  title: const Text(
                    'Include in this date attendance entry',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Disabled by default so inactive employees are not accidentally marked Present.',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
              if (!isInactiveCard || includeInSave) ...[
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text('Status: ', style: TextStyle(fontWeight: FontWeight.w500)),
                      const SizedBox(width: 6),
                      SegmentedButton<String>(
                        segments: segments,
                        selected: {segments.any((s) => s.value == st) ? st : 'Present'},
                        onSelectionChanged: isClosed ? null : (newSelection) {
                          final chosen = newSelection.first;
                          setState(() {
                            _attendanceData[empId]!['include_in_save'] = true;
                            _attendanceData[empId]!['status'] = chosen;
                            if (chosen == 'Absent' || chosen == 'Holiday / Not Worked') {
                              _hoursControllers[empId]?.text = '0';
                              _permHoursControllers[empId]?.text = '';
                            } else if (chosen == 'Half Day') {
                              _hoursControllers[empId]?.text = (defDailyHrs * 0.5).toStringAsFixed(1);
                            } else {
                              _hoursControllers[empId]?.text = defDailyHrs == defDailyHrs.roundToDouble()
                                  ? defDailyHrs.toInt().toString()
                                  : defDailyHrs.toString();
                            }
                          });
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!unworked)
                      SizedBox(
                        width: 130,
                        child: TextField(
                          controller: _hoursControllers[empId],
                          readOnly: isClosed,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Actual Hours',
                            isDense: true,
                            border: OutlineInputBorder(),
                            suffixText: 'hrs',
                          ),
                        ),
                      ),
                    if (!unworked)
                      SizedBox(
                        width: 140,
                        child: TextField(
                          controller: _permHoursControllers[empId],
                          readOnly: isClosed || !canEnterPerm,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Permission Hours',
                            hintText: 'Enter hrs',
                            isDense: true,
                            border: OutlineInputBorder(),
                            suffixText: 'hrs',
                          ),
                        ),
                      ),
                    if (!unworked)
                      SizedBox(
                        width: 180,
                        child: TextField(
                          controller: _permReasonControllers[empId],
                          readOnly: isClosed || !canEnterPerm,
                          decoration: const InputDecoration(
                            labelText: 'Permission Reason',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.grey.shade900 : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: isDark ? Colors.grey.shade700 : Colors.grey.shade200),
                  ),
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      Builder(builder: (_) {
                        final hrsInfo = CalculationService.calculateAttendanceWorkingHours(
                          status: st,
                          hoursWorked: actualHrs,
                          permissionHours: permHrs,
                          defaultDailyHours: defDailyHrs,
                        );
                        final netStr = CalculationService.formatWorkingHoursMinutes(hrsInfo['net_hours'] ?? 0.0);
                        final totStr = CalculationService.formatWorkingHoursMinutes(hrsInfo['total_hours'] ?? 0.0);
                        final pStr = CalculationService.formatWorkingHoursMinutes(hrsInfo['permission_hours'] ?? 0.0);
                        return Text(
                          'Net Hrs: $netStr ($totStr${(hrsInfo['permission_hours'] ?? 0.0) > 0 ? ' - $pStr perm' : ''})',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: isDark ? Colors.tealAccent.shade200 : Colors.teal.shade800),
                        );
                      }),
                      Text('Calc Daily: ${FormatService.currencySymbol}${calc['calculated_daily_salary']!.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                      if (calc['holiday_additional_pay']! > 0)
                        Text('Holiday Bonus: +${FormatService.currencySymbol}${calc['holiday_additional_pay']!.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.amber.shade900)),
                      if (calc['permission_deduction']! > 0)
                        Text('Perm Deduction: -${FormatService.currencySymbol}${calc['permission_deduction']!.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.red.shade700)),
                      Text('Final Payable: ${FormatService.currencySymbol}${calc['final_payable_salary']!.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.teal.shade200 : Colors.teal.shade900)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).primaryColor.withValues(alpha: 0.08),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    tooltip: 'Previous Day',
                    onPressed: () {
                      setState(() => _selectedDate = _selectedDate.subtract(const Duration(days: 1)));
                      _loadData();
                    },
                  ),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _selectDate,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        children: [
                          Icon(Icons.calendar_today, size: 18, color: Theme.of(context).primaryColor),
                          const SizedBox(width: 8),
                          Text(
                            dateFormatted,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.arrow_drop_down, size: 18),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    tooltip: 'Next Day',
                    onPressed: () {
                      setState(() => _selectedDate = _selectedDate.add(const Duration(days: 1)));
                      _loadData();
                    },
                  ),
                ],
              ),
              Row(
                children: [
                  if (_isHolidayDate)
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade100,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.amber.shade400),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.celebration, size: 16, color: Colors.amber.shade900),
                          const SizedBox(width: 4),
                          Text(
                            'Holiday: $_holidayNames',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                          ),
                        ],
                      ),
                    ),
                  Builder(builder: (vCtx) {
                    final cp = Provider.of<CompanyProvider>(vCtx);
                    final canViewAtt = cp.hasSuperAdminAuthority || cp.hasPermission('hr.attendance', 'view') || cp.hasPermission('hr', 'read') || cp.hasPermission('hr', 'manage');
                    if (!canViewAtt) return const SizedBox.shrink();
                    return ElevatedButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (context) => const AttendanceViewScreen()),
                        );
                      },
                      icon: const Icon(Icons.grid_view, size: 18),
                      label: const Text('View Attendance'),
                    );
                  }),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const Key('att_search_field'),
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search attendance by name, designation, phone, type...',
              prefixIcon: const Icon(Icons.search, size: 19),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('att_category_filter_dropdown'),
                  value: activeCategory,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Employee Category',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: categories.map((cat) {
                    final cnt = allActiveEmployees
                        .where((e) => _matchesAttendanceFilters(e, activeCategory: cat, activeEmpType: activeEmpType))
                        .length;
                    return DropdownMenuItem<String>(
                      value: cat,
                      child: Text('$cat ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedCategory = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('att_type_filter_dropdown'),
                  value: activeEmpType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Employee Type',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: empTypes.map((et) {
                    final cnt = allActiveEmployees
                        .where((e) => _matchesAttendanceFilters(e, activeCategory: activeCategory, activeEmpType: et))
                        .length;
                    return DropdownMenuItem<String>(
                      value: et,
                      child: Text('$et ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedEmployeeType = v);
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: partitioned.isAllEmpty
             ? Center(
                 child: Column(
                   mainAxisSize: MainAxisSize.min,
                   children: [
                     Text(
                       _employees.isEmpty
                           ? 'No employees found. Add employees first.'
                           : 'No matching employees for current filters.',
                     ),
                     if (_employees.isNotEmpty) ...[
                       const SizedBox(height: 6),
                       TextButton(
                         onPressed: () {
                           _searchCtrl.clear();
                           setState(() {
                             _selectedCategory = 'ALL';
                             _selectedEmployeeType = 'ALL';
                             _searchQuery = '';
                           });
                         },
                         child: const Text('Reset Filters'),
                       ),
                     ],
                   ],
                 ),
               )
              : ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    if (partitioned.companyActive.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
                        child: Row(
                          children: [
                            Icon(Icons.business_center_outlined, size: 16, color: Theme.of(context).primaryColor),
                            const SizedBox(width: 6),
                            Text(
                              'Company Employees (${partitioned.companyActive.length})',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                                color: Theme.of(context).primaryColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      ...partitioned.companyActive
                          .map((emp) => buildAttendanceCard(Map<String, dynamic>.from(emp as Map))),
                    ],
                    for (final grp in partitioned.otherActiveGroups)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Card(
                          elevation: 1,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: EmployeeTypeHelper.textColor(
                                grp.employeeType,
                                isDark: Theme.of(context).brightness == Brightness.dark,
                              ).withValues(alpha: 0.35),
                            ),
                          ),
                          child: ExpansionTile(
                            key: Key('att_group_${grp.groupKey}_${hasSearch || hasSpecificNonCompanyFilter}'),
                            initiallyExpanded: hasSearch || hasSpecificNonCompanyFilter,
                            leading: Icon(
                              Icons.groups_2_outlined,
                              color: EmployeeTypeHelper.textColor(
                                grp.employeeType,
                                isDark: Theme.of(context).brightness == Brightness.dark,
                              ),
                            ),
                            title: Text(
                              grp.title,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                            ),
                            subtitle: Text(
                              EmployeeTypeHelper.subtitleHint(grp.employeeType),
                              style: const TextStyle(fontSize: 11),
                            ),
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Column(
                                  children: grp.employees
                                      .map((emp) => buildAttendanceCard(Map<String, dynamic>.from(emp as Map)))
                                      .toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (partitioned.inactive.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Card(
                          elevation: 1,
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.grey.shade900
                              : Colors.grey.shade100,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: Colors.grey.shade400),
                          ),
                          child: ExpansionTile(
                            key: Key('att_inactive_employees_section_$hasSearch'),
                            initiallyExpanded: hasSearch,
                            leading: Icon(Icons.person_off_outlined, color: Colors.grey.shade700),
                            title: Text(
                              'Inactive Employees (${partitioned.inactive.length})',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                            ),
                            subtitle: const Text(
                              'Collapsed by default • Not included in new attendance unless explicitly enabled',
                              style: TextStyle(fontSize: 11),
                            ),
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Column(
                                  children: partitioned.inactive
                                      .map((emp) => buildAttendanceCard(
                                            Map<String, dynamic>.from(emp as Map),
                                            isInactiveCard: true,
                                          ))
                                      .toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        Builder(builder: (sCtx) {
          final cp = Provider.of<CompanyProvider>(sCtx);
          final canMark = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('hr.attendance', 'mark') || cp.hasPermission('hr', 'create') || cp.hasPermission('hr', 'manage'));
          if (!canMark) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.all(12.0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 48),
              child: ElevatedButton.icon(
                onPressed: _isSaving ? null : _saveAttendance,
                icon: _isSaving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.check_circle),
                label: Text(_isSaving ? 'Saving...' : 'Register Attendance', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
          );
        }),
      ],
    );
  }
}

class WagesTab extends StatefulWidget {
  final bool autoOpenCreatePayroll;
  const WagesTab({super.key, this.autoOpenCreatePayroll = false});

  @override
  State<WagesTab> createState() => _WagesTabState();
}

class _WagesTabState extends State<WagesTab> {
  GovernanceService get _governanceService =>
      GovernanceService(Provider.of<ApiService>(context, listen: false));
  bool _isPayrollVerificationEnabled = false;
  bool _canCurrentUserVerifyPayroll = false;
  bool _isTrue(dynamic val) => val == true || val == 1 || val == '1' || val == 'true';
  List<Map<String, dynamic>> _payrollHistory = [];
  bool _isLoading = true;

  int _getBatchId(Map<String, dynamic> batch) {
    if (batch['id'] != null) {
      final id = int.tryParse(batch['id'].toString());
      if (id != null) return id;
    }
    final rawDate = '${batch['from_date']}_${batch['to_date']}_${batch['create_date']}';
    return rawDate.hashCode.abs();
  }

  Future<void> _verifySinglePayroll(Map<String, dynamic> batch) async {
    final batchId = _getBatchId(batch);
    try {
      await _governanceService.verifyRecord('payroll', batchId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Payroll batch (${batch['from_date']} → ${batch['to_date']}) verified & sealed!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
        setState(() {
          batch['is_verified'] = true;
          batch['is_locked'] = true;
        });
      }
      _loadPayrollHistory();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Verification failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _rejectSinglePayroll(Map<String, dynamic> batch) async {
    final batchId = _getBatchId(batch);
    final reason = await showGovernanceRejectDialog(
      context: context,
      entityType: 'payroll',
      entityId: batchId,
      recordTitle: 'Payroll (${batch['from_date']} → ${batch['to_date']})',
    );
    if (reason == null || !mounted) return;
    try {
      await _governanceService.rejectRecord('payroll', batchId, reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Payroll batch rejected.'),
            backgroundColor: Colors.orange.shade700,
          ),
        );
        setState(() {
          batch['is_rejected'] = true;
        });
      }
      _loadPayrollHistory();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rejection failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _verifyAllVisiblePayrolls() async {
    final unverified = _payrollHistory
        .where((b) => !_isTrue(b['is_verified']) && !_isTrue(b['is_locked']))
        .toList();

    if (unverified.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('All visible payroll batches are already verified & sealed!'),
          ),
        );
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify All Visible Payrolls'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to verify and seal ${unverified.length} payroll batches? '
            'Once sealed, they will be locked against deletion or alteration by lower-level users.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
            child: Text('Verify ${unverified.length} Batches'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final batchIds = unverified.map((b) => _getBatchId(b)).toList();
    try {
      final res = await _governanceService.verifyBulk(
        entityType: 'payroll',
        entityIds: batchIds,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk verification complete: ${res['verified_count'] ?? batchIds.length} batches sealed!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadPayrollHistory();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk verification failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _loadPayrollHistory();
    _syncListener = () {
      if (mounted && !_isLoading) {
        _loadPayrollHistory();
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
    if (widget.autoOpenCreatePayroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showCreatePayrollDialog();
        }
      });
    }
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  Future<void> _loadPayrollHistory() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    List<Map<String, dynamic>> data = [];
    bool verifReq = false;
    bool canVerify = false;
    try {
      data = await api.getPayrollHistory();
    } catch (_) {}
    try {
      final pol = await GovernanceService(api).resolveEffectivePolicy(
        'payrolls',
        processCode: 'hr.payroll.create',
      );
      verifReq = pol['verification_required'] == true;
      canVerify = pol['can_current_user_verify'] == true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _payrollHistory = data;
      _isPayrollVerificationEnabled = verifReq;
      _canCurrentUserVerifyPayroll = canVerify;
      _isLoading = false;
    });
  }

  Future<void> _showCreatePayrollDialog() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final allEmployees = await api.getEmployees();
    if (!mounted) return;

    final now = DateTime.now();
    DateTime fromDate = DateTime(now.year, now.month, 1);
    DateTime toDate = DateTime(now.year, now.month, now.day);
    final fromCtrl = TextEditingController(text: FormatService.formatDate(fromDate));
    final toCtrl = TextEditingController(text: FormatService.formatDate(toDate));
    final payrollRemarkCtrl = TextEditingController();
    final empSearchCtrl = TextEditingController();

    final configuredCategories = api.getConfigList('Wage Type', EmployeeTypeHelper.defaultCategories);
    final configuredEmpTypes = await api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options);
    if (!mounted) return;
    final categories = EmployeeTypeHelper.categoryOptions(allEmployees, configured: configuredCategories);
    final empTypes = EmployeeTypeHelper.employeeTypeOptions(allEmployees, configured: configuredEmpTypes);
    String selectedCategory = 'ALL';
    String selectedEmployeeType = 'ALL';
    String empSearchQuery = '';
    // Never auto-select all employees; user chooses specific employees or explicitly clicks Select All.
    Set<int> selectedEmployeeIds = {};

    int? parseEmpId(Map<String, dynamic> emp) {
      final raw = emp['id'];
      if (raw is int) return raw;
      if (raw is num) return raw.toInt();
      return int.tryParse(raw?.toString() ?? '');
    }

    List<String> resolveTargetWageTypes() {
      final chosen = <String>{};
      for (final e in allEmployees) {
        if (e is! Map) continue;
        final id = parseEmpId(Map<String, dynamic>.from(e));
        if (id != null && selectedEmployeeIds.contains(id)) {
          chosen.add(EmployeeTypeHelper.normalizeCategory(e['wage_type']));
        }
      }
      if (chosen.isNotEmpty) return chosen.toList();
      return categories.where((c) => c != 'ALL').toList();
    }

    Map<String, dynamic>? previewData;
    bool isLoadingPreview = false;
    String? previewError;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final isDark = Theme.of(dialogCtx).brightness == Brightness.dark;
            final activeCategory = categories.contains(selectedCategory) ? selectedCategory : 'ALL';
            final activeEmpType = empTypes.contains(selectedEmployeeType) ? selectedEmployeeType : 'ALL';
            final allActiveEmployees = allEmployees.where(EmployeeTypeHelper.isActive).toList();
            final partitioned = EmployeeTypeHelper.partitionAndGroup(
              allEmployees,
              selectedCategory: activeCategory,
              selectedEmployeeType: activeEmpType,
              searchQuery: empSearchQuery,
              configuredOrder: configuredEmpTypes,
            );
            final activeFilteredEmployees = <Map<String, dynamic>>[
              ...partitioned.companyActive.map((e) => Map<String, dynamic>.from(e as Map)),
              ...partitioned.otherActiveGroups.expand(
                (g) => g.employees.map((e) => Map<String, dynamic>.from(e as Map)),
              ),
            ];
            final bool hasSearch = empSearchQuery.trim().isNotEmpty;
            final bool hasSpecificNonCompanyFilter =
                activeEmpType != 'ALL' && activeEmpType != EmployeeTypeHelper.companyEmployee;

            Future<void> runPreview() async {
              if (selectedEmployeeIds.isEmpty) {
                setDialogState(() {
                  previewError = 'Select at least one employee first.';
                  previewData = null;
                });
                return;
              }
              setDialogState(() {
                isLoadingPreview = true;
                previewError = null;
              });
              try {
                final res = await api.previewPayroll(
                  FormatService.toIsoDate(fromCtrl.text),
                  FormatService.toIsoDate(toCtrl.text),
                  resolveTargetWageTypes(),
                  selectedEmployeeIds.toList(),
                );
                if (dialogCtx.mounted) {
                  setDialogState(() {
                    previewData = res;
                    isLoadingPreview = false;
                  });
                }
              } catch (e) {
                if (dialogCtx.mounted) {
                  setDialogState(() {
                    isLoadingPreview = false;
                    previewError = e.toString().replaceFirst('Exception: ', '');
                  });
                }
              }
            }

            Widget buildEmpCheckbox(Map<String, dynamic> emp, {bool isInactive = false}) {
              final empId = parseEmpId(emp);
              if (empId == null) return const SizedBox.shrink();
              final empType = EmployeeTypeHelper.normalize(emp['employee_type']);
              final cat = EmployeeTypeHelper.normalizeCategory(emp['wage_type']);
              return CheckboxListTile(
                dense: true,
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        emp['name']?.toString() ?? '',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(
                        color: EmployeeTypeHelper.badgeColor(empType, isDark: isDark),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        EmployeeTypeHelper.shortLabel(empType),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: EmployeeTypeHelper.textColor(empType, isDark: isDark),
                        ),
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  '$cat • ${(emp['daily_working_hours'] ?? 8)} hrs/day${isInactive ? ' • Inactive' : ''}',
                ),
                value: selectedEmployeeIds.contains(empId),
                onChanged: (bool? checked) {
                  setDialogState(() {
                    if (checked == true) {
                      selectedEmployeeIds.add(empId);
                    } else {
                      selectedEmployeeIds.remove(empId);
                    }
                    previewData = null;
                    previewError = null;
                  });
                },
              );
            }

            final previewList = (previewData?['employees'] as List?)
                    ?.map((e) => Map<String, dynamic>.from(e as Map))
                    .toList() ??
                [];
            final missingAttendanceList = (previewData?['missing_attendance'] as List?)
                    ?.map((e) => Map<String, dynamic>.from(e as Map))
                    .toList() ??
                [];

            return AlertDialog(
              title: const Text('Create Payroll'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select date range & employees (Company Employees & Other Employee Types), then Preview attendance-based earnings across calendar months, holidays, permission deductions, and daily adjustments.',
                        style: TextStyle(fontSize: 13, color: Colors.grey),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('payroll_emp_search_field'),
                        controller: empSearchCtrl,
                        decoration: InputDecoration(
                          hintText: 'Search employees by name, category, type...',
                          prefixIcon: const Icon(Icons.search, size: 19),
                          suffixIcon: empSearchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 18),
                                  onPressed: () {
                                    empSearchCtrl.clear();
                                    setDialogState(() {
                                      empSearchQuery = '';
                                      previewData = null;
                                    });
                                  },
                                )
                              : null,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onChanged: (v) => setDialogState(() {
                          empSearchQuery = v;
                          previewData = null;
                        }),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const Key('payroll_category_filter_dropdown'),
                              value: activeCategory,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Employee Category',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              ),
                              items: categories.map((cat) {
                                final cnt = allActiveEmployees
                                    .where((e) => EmployeeTypeHelper.matchesFilters(
                                          e,
                                          selectedCategory: cat,
                                          selectedEmployeeType: activeEmpType,
                                          searchQuery: empSearchQuery,
                                        ))
                                    .length;
                                return DropdownMenuItem<String>(
                                  value: cat,
                                  child: Text('$cat ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                );
                              }).toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setDialogState(() {
                                    selectedCategory = v;
                                    previewData = null;
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const Key('payroll_type_filter_dropdown'),
                              value: activeEmpType,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Employee Type',
                                border: OutlineInputBorder(),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              ),
                              items: empTypes.map((et) {
                                final cnt = allActiveEmployees
                                    .where((e) => EmployeeTypeHelper.matchesFilters(
                                          e,
                                          selectedCategory: activeCategory,
                                          selectedEmployeeType: et,
                                          searchQuery: empSearchQuery,
                                        ))
                                    .length;
                                return DropdownMenuItem<String>(
                                  value: et,
                                  child: Text('$et ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                );
                              }).toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setDialogState(() {
                                    selectedEmployeeType = v;
                                    previewData = null;
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ExpansionTile(
                        initiallyExpanded: true,
                        title: Text('Select Employees (${selectedEmployeeIds.length} selected of ${activeFilteredEmployees.length})'),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            child: Row(
                              children: [
                                TextButton.icon(
                                  onPressed: activeFilteredEmployees.isEmpty
                                      ? null
                                      : () => setDialogState(() {
                                            for (final emp in activeFilteredEmployees) {
                                              final id = parseEmpId(emp);
                                              if (id != null) selectedEmployeeIds.add(id);
                                            }
                                            previewData = null;
                                            previewError = null;
                                          }),
                                  icon: const Icon(Icons.select_all, size: 16),
                                  label: const Text('Select All'),
                                ),
                                const SizedBox(width: 8),
                                TextButton.icon(
                                  onPressed: selectedEmployeeIds.isEmpty
                                      ? null
                                      : () => setDialogState(() {
                                            selectedEmployeeIds.clear();
                                            previewData = null;
                                          }),
                                  icon: const Icon(Icons.clear_all, size: 16),
                                  label: const Text('Deselect All'),
                                ),
                              ],
                            ),
                          ),
                          if (partitioned.isAllEmpty)
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: Text('No matching employees for current filters.'),
                            ),
                          if (partitioned.companyActive.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Company Employees (${partitioned.companyActive.length})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: Theme.of(dialogCtx).primaryColor,
                                  ),
                                ),
                              ),
                            ),
                            ...partitioned.companyActive
                                .map((emp) => buildEmpCheckbox(Map<String, dynamic>.from(emp as Map))),
                          ],
                          for (final grp in partitioned.otherActiveGroups)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              child: Card(
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(
                                    color: EmployeeTypeHelper.textColor(grp.employeeType, isDark: isDark)
                                        .withValues(alpha: 0.35),
                                  ),
                                ),
                                child: ExpansionTile(
                                  key: Key('payroll_emp_group_${grp.groupKey}_${hasSearch || hasSpecificNonCompanyFilter || partitioned.companyActive.isEmpty}'),
                                  initiallyExpanded: hasSearch || hasSpecificNonCompanyFilter || partitioned.companyActive.isEmpty,
                                  dense: true,
                                  leading: Icon(
                                    Icons.groups_2_outlined,
                                    size: 18,
                                    color: EmployeeTypeHelper.textColor(grp.employeeType, isDark: isDark),
                                  ),
                                  title: Text(
                                    grp.title,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                                  ),
                                  subtitle: Text(
                                    EmployeeTypeHelper.subtitleHint(grp.employeeType),
                                    style: const TextStyle(fontSize: 10.5),
                                  ),
                                  children: grp.employees
                                      .map((emp) => buildEmpCheckbox(Map<String, dynamic>.from(emp as Map)))
                                      .toList(),
                                ),
                              ),
                            ),
                          if (partitioned.inactive.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              child: Card(
                                elevation: 0,
                                color: isDark ? Colors.grey.shade900 : Colors.grey.shade100,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  side: BorderSide(color: Colors.grey.shade400),
                                ),
                                child: ExpansionTile(
                                  key: Key('payroll_inactive_employees_section_$hasSearch'),
                                  initiallyExpanded: hasSearch,
                                  dense: true,
                                  leading: Icon(Icons.person_off_outlined, size: 18, color: Colors.grey.shade700),
                                  title: Text(
                                    'Inactive Employees (${partitioned.inactive.length})',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                                  ),
                                  subtitle: const Text(
                                    'Collapsed by default • Excluded from Select All',
                                    style: TextStyle(fontSize: 10.5),
                                  ),
                                  children: partitioned.inactive
                                      .map((emp) => buildEmpCheckbox(Map<String, dynamic>.from(emp as Map), isInactive: true))
                                      .toList(),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final date = await showDatePicker(context: dialogCtx, initialDate: fromDate, firstDate: DateTime(2020), lastDate: DateTime(2030));
                                if (date != null) {
                                  setDialogState(() {
                                    fromDate = date;
                                    fromCtrl.text = FormatService.formatDate(date);
                                    previewData = null;
                                  });
                                }
                              },
                              child: IgnorePointer(
                                child: TextField(
                                  controller: fromCtrl,
                                  decoration: appInputDecoration(
                                    label: 'From Date',
                                    required: true,
                                    suffixIcon: const Icon(Icons.calendar_today),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final date = await showDatePicker(context: dialogCtx, initialDate: toDate, firstDate: DateTime(2020), lastDate: DateTime(2030));
                                if (date != null) {
                                  setDialogState(() {
                                    toDate = date;
                                    toCtrl.text = FormatService.formatDate(date);
                                    previewData = null;
                                    previewError = null;
                                  });
                                }
                              },
                              child: IgnorePointer(
                                child: TextField(
                                  controller: toCtrl,
                                  decoration: appInputDecoration(
                                    label: 'To Date',
                                    required: true,
                                    suffixIcon: const Icon(Icons.calendar_today),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: payrollRemarkCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Payroll Remark (Optional)',
                          hintText: 'Add note for this payroll batch',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: isLoadingPreview ? null : runPreview,
                            icon: isLoadingPreview
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.preview, size: 18),
                            label: const Text('Preview Breakdown'),
                          ),
                          if (previewData != null) ...[
                            const SizedBox(width: 12),
                            Text(
                              'Net Total: ${FormatService.currencySymbol}${((previewData!['total_net_salary'] as num?) ?? 0).toStringAsFixed(2)}',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                            ),
                          ],
                        ],
                      ),
                      if (previewError != null) ...[
                        const SizedBox(height: 8),
                        Text(previewError!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                      ],
                      if (missingAttendanceList.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.orange.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Incomplete Attendance Detected (Missing dates are NOT auto-paid):',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.orange.shade900),
                              ),
                              const SizedBox(height: 4),
                              ...missingAttendanceList.map((m) {
                                final dates = (m['dates'] as List?)?.join(', ') ?? '';
                                return Text(
                                  '• ${m['employee_name']}: $dates',
                                  style: TextStyle(fontSize: 11, color: Colors.orange.shade900),
                                );
                              }),
                            ],
                          ),
                        ),
                      ],
                      if (previewList.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          constraints: const BoxConstraints(maxHeight: 260),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade300),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: previewList.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, i) {
                              final p = previewList[i];
                              final overlap = p['has_overlapping_payroll'] == true;
                              final missingDates = (p['missing_attendance_dates'] as List?) ?? [];
                              final attSal = ((p['attendance_salary'] as num?) ?? (p['base_wage'] as num?) ?? 0).toDouble();
                              final actualDays = ((p['actual_working_days'] as num?) ?? (p['eligible_working_days'] as num?) ?? 0).toDouble();
                              final otherAllow = ((p['other_allowances'] as num?) ?? (p['allowances'] as num?) ?? 0).toDouble();
                              final advRec = ((p['advance_deduction'] as num?) ?? 0).toDouble();
                              return Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${p['employee_name']} (${EmployeeTypeHelper.shortLabel(p['employee_type'])}, ${p['wage_type']}, ${p['daily_working_hours']}h/d)',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                        ),
                                        Text(
                                          'Net: ${FormatService.currencySymbol}${((p['net_salary'] as num?) ?? 0).toStringAsFixed(2)}',
                                          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade800, fontSize: 13),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Elig Days: ${p['eligible_working_days']} • Actual Days: ${actualDays.toStringAsFixed(2)} • Worked Hrs: ${p['actual_working_hours']} • Att Salary: ${FormatService.currencySymbol}${attSal.toStringAsFixed(2)}',
                                      style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                                    ),
                                    Text(
                                      'Info (already in daily pay): Perm ${p['permission_hours'] ?? 0}h (-${FormatService.currencySymbol}${p['permission_deduction'] ?? 0}) • Allowances: ${FormatService.currencySymbol}${otherAllow.toStringAsFixed(2)} • Adv Recovery: ${FormatService.currencySymbol}${advRec.toStringAsFixed(2)}',
                                      style: TextStyle(fontSize: 11, color: Colors.indigo.shade700),
                                    ),
                                    if ((((p['previous_balance'] as num?) ?? 0).toDouble()).abs() > 0.01)
                                      Text(
                                        'Prev Balance Carried Forward: ${FormatService.currencySymbol}${((p['previous_balance'] as num?) ?? 0).toStringAsFixed(2)}',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.deepOrange.shade800),
                                      ),
                                    if (missingDates.isNotEmpty)
                                      Text(
                                        'Missing Attendance (${missingDates.length}d): ${missingDates.join(', ')}',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.orange.shade900),
                                      ),
                                    if (overlap)
                                      Text(
                                        'Overlap warning: already payrolled (${(p['overlapping_periods'] as List).join(', ')})',
                                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.red.shade700),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
                FilledButton.icon(
                  onPressed: () async {
                    if (toDate.isBefore(fromDate)) {
                      setDialogState(() {
                        previewError = 'To Date cannot be before From Date.';
                      });
                      return;
                    }
                    if (selectedEmployeeIds.isEmpty) {
                      setDialogState(() {
                        previewError = 'Please select at least one employee before creating payroll.';
                      });
                      return;
                    }
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(dialogCtx);
                    try {
                      final count = await api.createPayroll(
                        FormatService.toIsoDate(fromCtrl.text),
                        FormatService.toIsoDate(toCtrl.text),
                        resolveTargetWageTypes(),
                        selectedEmployeeIds.toList(),
                        remarks: payrollRemarkCtrl.text.trim(),
                      );
                      if (!mounted) return;
                      await _loadPayrollHistory();
                      if (count == 0) {
                        messenger.showSnackBar(const SnackBar(
                          content: Text('No payroll created — no employees with wage data or attendance in this period.'),
                          duration: Duration(seconds: 4),
                        ));
                      } else {
                        messenger.showSnackBar(SnackBar(
                          content: Text('Payroll created for $count employee(s)!'),
                          backgroundColor: Colors.green,
                        ));
                      }
                    } catch (e) {
                      if (!mounted) return;
                      await _loadPayrollHistory();
                      messenger.showSnackBar(SnackBar(
                        content: Text('Error creating payroll: ${e.toString().replaceFirst("Exception: ", "")}'),
                        backgroundColor: Colors.red,
                        duration: const Duration(seconds: 6),
                      ));
                    }
                  },
                  icon: const Icon(Icons.payments),
                  label: const Text('Create Payroll'),
                ),
              ],
            );
          },
        );
      },
    ).then((_) {
      fromCtrl.dispose();
      toCtrl.dispose();
      payrollRemarkCtrl.dispose();
      empSearchCtrl.dispose();
    });
  }
  void _openPayrollBatchScreen(Map<String, dynamic> batch) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PayrollBatchScreen(
          batch: batch,
          onPayrollUpdated: _loadPayrollHistory,
        ),
      ),
    );
  }

  Widget _payslipRow(String label, double amount, Color color, {bool bold = false, double fontSize = 14}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: fontSize - 1, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          Text(
            '${FormatService.currencySymbol}${amount.toStringAsFixed(0)}',
            style: TextStyle(fontSize: fontSize, fontWeight: bold ? FontWeight.bold : FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        // Create Payroll button
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: Theme.of(context).primaryColor.withValues(alpha: 0.06),
          child: Row(
            children: [
              const Expanded(
                child: Text('Payroll History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ),
              Builder(builder: (pCtx) {
                final cp = Provider.of<CompanyProvider>(pCtx);
                final canCalc = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('hr.payroll', 'calculate') || cp.hasPermission('hr', 'create') || cp.hasPermission('hr', 'manage'));
                if (!canCalc) return const SizedBox.shrink();
                return FilledButton.icon(
                  onPressed: _showCreatePayrollDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Create Payroll'),
                );
              }),
              if (_isPayrollVerificationEnabled && _canCurrentUserVerifyPayroll) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _verifyAllVisiblePayrolls,
                  icon: const Icon(Icons.verified_user, color: Colors.indigo, size: 18),
                  label: const Text('Verify All Visible'),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _payrollHistory.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.payments_outlined, size: 64, color: Colors.grey),
                      SizedBox(height: 12),
                      Text('No payroll history yet', style: TextStyle(fontSize: 16, color: Colors.grey)),
                      SizedBox(height: 4),
                      Text('Create a payroll to get started', style: TextStyle(fontSize: 13, color: Colors.grey)),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: _payrollHistory.length,
                  itemBuilder: (context, idx) {
                    final batch = _payrollHistory[idx];
                    final fromDate = batch['from_date']?.toString() ?? '';
                    final toDate = batch['to_date']?.toString() ?? '';
                    final createDate = batch['create_date']?.toString() ?? '';
                    final paymentDate = batch['payment_date']?.toString().trim() ?? '';
                    final empCount = (batch['employee_count'] as num? ?? 0).toInt();
                    final totalGross = ((batch['total_gross'] as num?) ?? 0).toDouble();
                    final totalNet = ((batch['total_net'] as num?) ?? 0).toDouble();
                    final totalPaid = ((batch['total_paid'] as num?) ?? 0).toDouble();

                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: InkWell(
                        onTap: () => _openPayrollBatchScreen(batch),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.date_range, size: 18, color: Colors.blue.shade700),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '$fromDate  →  $toDate',
                                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.blue.shade800),
                                    ),
                                  ),
                                  if (_isPayrollVerificationEnabled) ...[
                                    GovernanceStatusBadge(
                                      state: batch['is_unlocked'] == true
                                          ? RecordLockState.unlocked
                                          : (batch['is_verified'] == true || batch['is_locked'] == true
                                              ? RecordLockState.verified
                                              : RecordLockState.unverified),
                                    ),
                                    const SizedBox(width: 4),
                                    if (!_isTrue(batch['is_verified']) && !_isTrue(batch['is_locked']) && !_isTrue(batch['is_rejected']) && _canCurrentUserVerifyPayroll) ...[
                                      IconButton(
                                        icon: const Icon(Icons.check_circle_outline, color: Colors.indigo, size: 20),
                                        tooltip: 'Verify & Seal This Payroll Batch',
                                        onPressed: () => _verifySinglePayroll(batch),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.cancel_outlined, color: Colors.red, size: 20),
                                        tooltip: 'Reject This Payroll Batch',
                                        onPressed: () => _rejectSinglePayroll(batch),
                                      ),
                                    ],
                                  ],
                                  if (batch['is_verified'] == true || batch['is_locked'] == true) ...[
                                    Builder(
                                      builder: (context) {
                                        final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
                                        final canEdit = companyProvider.hasPermission('hr.payroll', 'calculate') ||
                                            companyProvider.hasPermission('hr.payroll', 'edit') ||
                                            companyProvider.hasPermission('hr', 'edit') ||
                                            companyProvider.hasPermission('hr', 'manage');
                                        final canDelete = companyProvider.hasPermission('hr.payroll', 'delete') ||
                                            companyProvider.hasPermission('hr', 'delete') ||
                                            companyProvider.hasPermission('hr', 'manage');

                                        if (!canEdit && !canDelete) return const SizedBox.shrink();

                                        return PopupMenuButton<String>(
                                          icon: const Icon(Icons.more_vert, size: 20, color: Colors.blueGrey),
                                          tooltip: 'Request Actions',
                                          onSelected: (val) {
                                            final batchId = _getBatchId(batch);
                                            if (val == 'request_edit') {
                                              showRequestEditDeleteDialog(
                                                context: context,
                                                targetTable: 'payrolls',
                                                targetRecordId: batchId,
                                                requestType: 'EDIT',
                                                onSubmitted: _loadPayrollHistory,
                                              );
                                            } else if (val == 'request_delete') {
                                              showRequestEditDeleteDialog(
                                                context: context,
                                                targetTable: 'payrolls',
                                                targetRecordId: batchId,
                                                requestType: 'DELETE',
                                                onSubmitted: _loadPayrollHistory,
                                              );
                                            }
                                          },
                                          itemBuilder: (ctx) => [
                                            if (canEdit)
                                              const PopupMenuItem(
                                                value: 'request_edit',
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.edit_note, color: Colors.orange, size: 18),
                                                    SizedBox(width: 8),
                                                    Text('Request Edit'),
                                                  ],
                                                ),
                                              ),
                                            if (canDelete)
                                              const PopupMenuItem(
                                                value: 'request_delete',
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                                    SizedBox(width: 8),
                                                    Text('Request Delete'),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        );
                                      },
                                    ),
                                  ] else if (!Provider.of<CompanyProvider>(context, listen: false).isReadOnly &&
                                      (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                                          Provider.of<CompanyProvider>(context, listen: false).isCompanyAdmin ||
                                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr.payroll', 'delete') ||
                                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr.payroll', 'calculate') ||
                                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'delete') ||
                                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'manage')))
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                      tooltip: 'Delete this payroll',
                                      onPressed: () async {
                                        final confirm = await showDialog<bool>(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: const Text('Delete Payroll?'),
                                            content: SingleChildScrollView(
                                              child: Text(
                                                'This will delete the payroll batch for:\n'
                                                '$fromDate → $toDate\n\n'
                                                '• All $empCount employee payroll record(s), payroll payments, advance deductions, and Daily Ledger entries will be removed (Employee Account Ledger will be updated).\n'
                                                '• Attendance records for this period will be re-opened.\n'
                                                '• Job work wages and paid employee advances will be unlinked (not deleted).\n\n'
                                                'This action cannot be undone.',
                                              ),
                                            ),
                                            actions: [
                                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                              FilledButton(
                                                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                                onPressed: () => Navigator.pop(ctx, true),
                                                child: const Text('Delete'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirm == true && mounted) {
                                          try {
                                            final api = Provider.of<ApiService>(context, listen: false);
                                            await api.deletePayrollBatch(fromDate, toDate, createDate);
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Payroll batch deleted.'), backgroundColor: Colors.orange),
                                              );
                                              await _loadPayrollHistory();
                                            }
                                          } catch (e) {
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: Text('Failed to delete payroll: ${e.toString().replaceFirst("Exception: ", "")}'),
                                                  backgroundColor: Colors.red,
                                                ),
                                              );
                                            }
                                          }
                                        }
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  _infoBadge('Employees', '$empCount', Colors.indigo),
                                  _infoBadge('Gross', '${FormatService.currencySymbol}${totalGross.toStringAsFixed(0)}', Colors.blue),
                                  _infoBadge('Net', '${FormatService.currencySymbol}${totalNet.toStringAsFixed(0)}', Colors.green),
                                  _infoBadge('Paid', '${FormatService.currencySymbol}${totalPaid.toStringAsFixed(0)}', Colors.teal),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                paymentDate.isNotEmpty
                                    ? 'Payment Date: ${FormatService.formatDate(paymentDate)}'
                                    : 'Payment Date: Not Paid',
                                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        Builder(builder: (clrCtx) {
          final cp = Provider.of<CompanyProvider>(clrCtx);
          final canClear = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('hr.payroll', 'clear') || cp.hasPermission('hr', 'manage'));
          if (!canClear) return const SizedBox.shrink();
          return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Clear Payroll Data'),
                    content: const Text(
                      'This will delete all payroll records, payroll payments, advance deductions, and linked Daily Ledger entries for this company.\n\n'
                      'Attendance records will be re-opened. Employee Advances and Job Work records will be preserved.\n\n'
                      'This action cannot be undone.',
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Colors.red),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Clear All'),
                      ),
                    ],
                  ),
                );
                if (confirm == true && mounted) {
                  try {
                    final api = Provider.of<ApiService>(context, listen: false);
                    await api.clearPayrollData();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Payroll data cleared & Employee Account Ledger updated.'),
                          backgroundColor: Colors.orange,
                        ),
                      );
                      await _loadPayrollHistory();
                    }
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Failed to clear payroll data: ${e.toString().replaceFirst("Exception: ", "")}'),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  }
                }
              },
              icon: const Icon(Icons.delete_sweep, color: Colors.red),
              label: const Text('Clear Payroll Data', style: TextStyle(color: Colors.red)),
              style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.red)),
            ),
          ),
        );
        }),
      ],
    );
  }

  Widget _infoBadge(String label, String value, MaterialColor color) {
    return Container(
      constraints: const BoxConstraints(minWidth: 74),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.shade50,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: color.shade800)),
          Text(label, style: TextStyle(fontSize: 10, color: color.shade600)),
        ],
      ),
    );
  }
}

class AttendanceViewerTab extends StatefulWidget {
  const AttendanceViewerTab({super.key});

  @override
  State<AttendanceViewerTab> createState() => _AttendanceViewerTabState();
}

class _AttendanceViewerTabState extends State<AttendanceViewerTab> {
  DateTime _currentDate = DateTime.now();
  String _viewType = 'Weekly';
  List<dynamic> _employees = [];
  List<String> _configuredEmployeeTypes = List<String>.from(EmployeeTypeHelper.options);
  Map<int, Map<String, dynamic>> _attendanceMap = {};
  List<Map<String, dynamic>> _holidays = [];
  Map<String, List<Map<String, dynamic>>> _holidaysByDate = {};
  bool _isLoading = true;
  bool _isAttendanceVerificationEnabled = false;
  final GovernanceService _governanceService = GovernanceService(ApiService());

  String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  List<Map<String, dynamic>> _holidaysOn(DateTime d) =>
      _holidaysByDate[_dateKey(d)] ?? const [];

  String _holidayNamesFor(List<Map<String, dynamic>> holidays) => holidays
      .map((h) => h['name']?.toString() ?? '')
      .where((s) => s.isNotEmpty)
      .join(', ');

  Future<void> _verifyVisibleAttendance() async {
    final List<int> unverifiedIds = [];
    for (var empMap in _attendanceMap.values) {
      for (var att in empMap.values) {
        if (att is Map && att['id'] != null) {
          final isLocked = att['is_verified'] == 1 || att['is_verified'] == true || att['is_locked'] == 1 || att['is_locked'] == true;
          if (!isLocked) {
            final id = int.tryParse(att['id'].toString()) ?? 0;
            if (id > 0) unverifiedIds.add(id);
          }
        }
      }
    }
    final cleanIds = unverifiedIds.toSet().toList();
    if (cleanIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All visible attendance records are already verified and sealed.')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify Attendance Records'),
        content: Text(
          'Are you sure you want to verify and seal ${cleanIds.length} attendance record(s) for the current period?\n\n'
          'Once sealed, they will be locked against unauthorized modifications by lower-level users.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.verified),
            label: Text('Verify ${cleanIds.length} Record(s)'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isLoading = true);
    try {
      final res = await _governanceService.verifyBulk(
        entityType: 'attendances',
        entityIds: cleanIds,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${res['verified_count'] ?? cleanIds.length} attendance record(s) successfully verified and sealed!'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Verification error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) _loadData();
    }
  }

  String _selectedCategory = 'ALL';
  String _selectedEmployeeType = 'ALL';
  String _searchQuery = '';
  bool _showCalendarPanel = false;
  bool? _filtersExpandedOverride;
  bool _showHolidaysPanel = false;
  int _visibleCompanyLimit = 50;
  final TextEditingController _searchCtrl = TextEditingController();
  final Map<String, bool> _expandedGroups = {};
  final Map<String, bool> _autoExpandOverrides = {};

  void _scrollToDayInView(DateTime targetDate, List<DateTime> dates) {
    final idx = dates.indexWhere((d) =>
        d.year == targetDate.year && d.month == targetDate.month && d.day == targetDate.day);
    if (idx < 0 || !_headerHorizCtrl.hasClients) return;
    const double cellW = 38.0;
    final double targetOffset = (idx * cellW - 80.0).clamp(0.0, _headerHorizCtrl.position.maxScrollExtent);
    _headerHorizCtrl.jumpTo(targetOffset);
    _syncAllHorizFrom(_headerHorizCtrl);
  }

  Future<void> _jumpToDate(DateTime targetDate) async {
    final dates = _displayDates;
    final inWindow = dates.any((d) =>
        d.year == targetDate.year && d.month == targetDate.month && d.day == targetDate.day);
    setState(() {
      _currentDate = targetDate;
    });
    if (!inWindow) {
      await _loadData();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToDayInView(targetDate, _displayDates);
      });
    } else {
      _scrollToDayInView(targetDate, dates);
    }
  }

  bool _suppressViewDataChangeReload = false;
  final ScrollController _headerHorizCtrl = ScrollController();
  final ScrollController _bodyHorizCtrl = ScrollController();
  final ScrollController _vertBodyCtrl = ScrollController();
  final Map<String, ScrollController> _extraHorizCtrls = {};
  bool _syncingHorizScroll = false;

  ScrollController _horizCtrlFor(String key) {
    return _extraHorizCtrls.putIfAbsent(key, () {
      final initialOffset = _headerHorizCtrl.hasClients ? _headerHorizCtrl.offset : 0.0;
      final ctrl = ScrollController(initialScrollOffset: initialOffset);
      ctrl.addListener(() => _syncAllHorizFrom(ctrl));
      return ctrl;
    });
  }

  void _syncAllHorizFrom(ScrollController source) {
    if (_syncingHorizScroll || !source.hasClients) return;
    _syncingHorizScroll = true;
    final targetOffset = source.offset;
    final targets = <ScrollController>[
      _headerHorizCtrl,
      _bodyHorizCtrl,
      ..._extraHorizCtrls.values,
    ];
    for (final ctrl in targets) {
      if (identical(ctrl, source) || !ctrl.hasClients) continue;
      final clamped = targetOffset.clamp(0.0, ctrl.position.maxScrollExtent);
      if ((ctrl.offset - clamped).abs() > 0.5) {
        ctrl.jumpTo(clamped);
      }
    }
    _syncingHorizScroll = false;
  }

  @override
  void initState() {
    super.initState();
    _headerHorizCtrl.addListener(() => _syncAllHorizFrom(_headerHorizCtrl));
    _bodyHorizCtrl.addListener(() => _syncAllHorizFrom(_bodyHorizCtrl));
    _loadData();
    SyncService.dataChangeNotifier.addListener(_onDataChange);
  }

  void _onDataChange() {
    if (mounted && !_suppressViewDataChangeReload) _loadData();
  }

  @override
  void dispose() {
    _headerHorizCtrl.dispose();
    _bodyHorizCtrl.dispose();
    _vertBodyCtrl.dispose();
    for (final ctrl in _extraHorizCtrls.values) {
      ctrl.dispose();
    }
    _extraHorizCtrls.clear();
    _searchCtrl.dispose();
    SyncService.dataChangeNotifier.removeListener(_onDataChange);
    super.dispose();
  }

  List<String> _getCategoryOptions(ApiService api) {
    final configured = api.getConfigList('Wage Type', EmployeeTypeHelper.defaultCategories);
    return EmployeeTypeHelper.categoryOptions(_employees, configured: configured);
  }

  List<String> _getEmployeeTypeOptions() => EmployeeTypeHelper.employeeTypeOptions(
        _employees,
        configured: _configuredEmployeeTypes,
      );

  bool _isSectionExpanded(String key, {required bool autoExpand}) {
    if (autoExpand) {
      return _autoExpandOverrides[key] ?? true;
    }
    return _expandedGroups[key] ?? false;
  }

  void _toggleSection(String key, {required bool autoExpand}) {
    setState(() {
      final current = _isSectionExpanded(key, autoExpand: autoExpand);
      if (autoExpand) {
        _autoExpandOverrides[key] = !current;
      } else {
        _expandedGroups[key] = !current;
      }
    });
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final rawEmps = await api.getEmployees();
    final activeEmpTypes = await api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options);
    if (!mounted) return;
    final isVerifReq = await _governanceService.isVerificationRequired('attendances', sectionName: 'Attendance');
    if (!mounted) return;

    final dates = _displayDates;
    final firstMonth = "${dates.first.year}-${dates.first.month.toString().padLeft(2, '0')}";
    final lastMonth = "${dates.last.year}-${dates.last.month.toString().padLeft(2, '0')}";

    final attData = await api.getAttendance(firstMonth);
    if (!mounted) return;
    List<dynamic> allAttData = List.from(attData);
    if (firstMonth!= lastMonth) {
      final attData2 = await api.getAttendance(lastMonth);
      if (!mounted) return;
      allAttData.addAll(attData2);
    }

    final holidayList = await api.getHolidays(
      fromDate: _dateKey(dates.first),
      toDate: _dateKey(dates.last),
      forAttendance: true,
    );
    if (!mounted) return;
    final Map<String, List<Map<String, dynamic>>> holidayMap = {};
    for (final h in holidayList) {
      final hDate = (h['holiday_date'] ?? '').toString().split('T').first.split(' ').first;
      if (hDate.isNotEmpty) {
        holidayMap.putIfAbsent(hDate, () => []).add(h);
      }
    }

    // Retain all employees (active + inactive) so EmployeeTypeHelper can partition
    // them cleanly into Active Company Employees, Other Active Type/Category groups,
    // and the collapsed Inactive Employees section without losing historical records.
    final emps = rawEmps.where((e) => e is Map).toList();

    final Map<int, Map<String, dynamic>> map = {};
    for (var emp in emps) {
      map[emp['id']] = {};
    }

    for (var att in allAttData) {
      final int empId = int.tryParse(att['employee_id']?.toString() ?? '0') ?? 0;
      final String date = att['date'].toString().split('T').first.split(' ').first;
      if (map.containsKey(empId)) {
        map[empId]![date] = att;
      }
    }

    if (!mounted) return;
    setState(() {
      _employees = emps;
      if (activeEmpTypes.isNotEmpty) {
        _configuredEmployeeTypes = activeEmpTypes;
      }
      _attendanceMap = map;
      _holidays = holidayList;
      _holidaysByDate = holidayMap;
      _isAttendanceVerificationEnabled = isVerifReq;
      _isLoading = false;
    });
  }

  List<DateTime> get _displayDates {
    if (_viewType == 'Monthly') {
      final daysInMonth = DateUtils.getDaysInMonth(_currentDate.year, _currentDate.month);
      return List.generate(daysInMonth, (i) => DateTime(_currentDate.year, _currentDate.month, i + 1));
    } else {
      final weekday = _currentDate.weekday;
      final monday = _currentDate.subtract(Duration(days: weekday - 1));
      return List.generate(7, (i) => monday.add(Duration(days: i)));
    }
  }

  void _changeDate(int monthsDelta, int weeksDelta) {
    setState(() {
      if (_viewType == 'Monthly') {
        _currentDate = DateTime(_currentDate.year, _currentDate.month + monthsDelta, 1);
      } else {
        _currentDate = _currentDate.add(Duration(days: 7 * weeksDelta));
      }
    });
    if (mounted) _loadData();
  }

  int _getWeekNumber(DateTime date) {
    final startOfYear = DateTime(date.year, 1, 1);
    final firstMonday = startOfYear.add(Duration(days: (8 - startOfYear.weekday) % 7));
    if (date.isBefore(firstMonday)) return 1;
    return ((date.difference(firstMonday).inDays) / 7).floor() + 2;
  }

  /// User-friendly calendar dialog to easily redirect and pick months & years, with Weekly & Monthly options
  Future<void> _showMonthYearPicker(BuildContext context) async {
    String selectedViewMode = _viewType;
    int selectedYear = _currentDate.year;
    int selectedMonth = _currentDate.month;
    DateTime selectedDate = _currentDate;
    final now = DateTime.now();

    final List<String> monthShort = [
      'Jan', 'Feb', 'Mar', 'Apr',
      'May', 'Jun', 'Jul', 'Aug',
      'Sep', 'Oct', 'Nov', 'Dec'
    ];

    await showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final theme = Theme.of(context);

            // Compute weeks for selected year & month if in Weekly mode
            List<Map<String, dynamic>> weeksInMonth = [];
            if (selectedViewMode == 'Weekly') {
              final daysInMonth = DateUtils.getDaysInMonth(selectedYear, selectedMonth);
              DateTime ptr = DateTime(selectedYear, selectedMonth, 1);
              int weekIdx = 1;
              while (ptr.month == selectedMonth) {
                final startDay = ptr.day;
                final endDay = math.min(startDay + 6, daysInMonth);
                final weekLabel = "Week $weekIdx ($startDay-$endDay ${monthShort[selectedMonth - 1]})";
                final wDate = DateTime(selectedYear, selectedMonth, startDay);
                weeksInMonth.add({
                  'label': weekLabel,
                  'date': wDate,
                  'index': weekIdx,
                });
                weekIdx++;
                ptr = ptr.add(const Duration(days: 7));
              }
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: theme.primaryColor.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.calendar_month, color: theme.primaryColor, size: 22),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        'Redirect Calendar',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(dialogCtx),
                    tooltip: 'Close',
                  ),
                ],
              ),
              content: SizedBox(
                width: 380,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Weekly / Monthly Option Switcher inside the Dialog
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 14),
                        child: SegmentedButton<String>(
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment(
                              value: 'Monthly',
                              icon: Icon(Icons.calendar_view_month, size: 16),
                              label: Text('Monthly View'),
                            ),
                            ButtonSegment(
                              value: 'Weekly',
                              icon: Icon(Icons.view_week, size: 16),
                              label: Text('Weekly View'),
                            ),
                          ],
                          selected: {selectedViewMode},
                          onSelectionChanged: (val) {
                            setDialogState(() {
                              selectedViewMode = val.first;
                            });
                          },
                        ),
                      ),

                      // Year selector banner with previous/next buttons and quick dropdown
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.primaryColor.withOpacity(0.06),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: theme.primaryColor.withOpacity(0.2)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.chevron_left),
                              tooltip: 'Previous Year',
                              onPressed: () {
                                setDialogState(() {
                                  if (selectedYear > 2015) selectedYear--;
                                });
                              },
                            ),
                            DropdownButtonHideUnderline(
                              child: DropdownButton<int>(
                                value: selectedYear,
                                icon: const Icon(Icons.arrow_drop_down),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: theme.primaryColor,
                                ),
                                items: List.generate(21, (i) => 2020 + i).map((y) {
                                  return DropdownMenuItem<int>(
                                    value: y,
                                    child: Text(
                                      '$y',
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (newYear) {
                                  if (newYear != null) {
                                    setDialogState(() => selectedYear = newYear);
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.chevron_right),
                              tooltip: 'Next Year',
                              onPressed: () {
                                setDialogState(() {
                                  if (selectedYear < 2040) selectedYear++;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 12 Months Grid
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 2.2,
                        ),
                        itemCount: 12,
                        itemBuilder: (ctx, idx) {
                          final monthNum = idx + 1;
                          final isSelected = (selectedMonth == monthNum);
                          final isThisMonth = (now.year == selectedYear && now.month == monthNum);

                          return Material(
                            color: isSelected
                                ? theme.primaryColor
                                : (isThisMonth ? theme.primaryColor.withOpacity(0.12) : Colors.grey.shade100),
                            borderRadius: BorderRadius.circular(12),
                            elevation: isSelected ? 2 : 0,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                setDialogState(() {
                                  selectedMonth = monthNum;
                                  selectedDate = DateTime(selectedYear, selectedMonth, 1);
                                });
                              },
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isSelected
                                        ? theme.primaryColor
                                        : (isThisMonth ? theme.primaryColor.withOpacity(0.5) : Colors.grey.shade300),
                                    width: isSelected || isThisMonth ? 1.5 : 0.8,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      monthShort[idx],
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isSelected
                                            ? Colors.white
                                            : (isThisMonth ? theme.primaryColor : Colors.black87),
                                      ),
                                    ),
                                    if (isThisMonth)
                                      Text(
                                        'Current',
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w600,
                                          color: isSelected ? Colors.white.withOpacity(0.9) : theme.primaryColor,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),

                      // If Weekly mode: Show selectable weeks for the selected month
                      if (selectedViewMode == 'Weekly' && weeksInMonth.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Select Week:',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: weeksInMonth.map((w) {
                            final wDate = w['date'] as DateTime;
                            final isWeekSelected = (selectedDate.year == wDate.year &&
                                selectedDate.month == wDate.month &&
                                (selectedDate.day - wDate.day).abs() < 4);

                            return ChoiceChip(
                              label: Text(w['label']),
                              selected: isWeekSelected,
                              selectedColor: theme.primaryColor.withOpacity(0.2),
                              labelStyle: TextStyle(
                                fontSize: 11,
                                fontWeight: isWeekSelected ? FontWeight.bold : FontWeight.normal,
                                color: isWeekSelected ? theme.primaryColor : Colors.black87,
                              ),
                              onSelected: (selected) {
                                if (selected) {
                                  setDialogState(() {
                                    selectedDate = wDate;
                                  });
                                }
                              },
                            );
                          }).toList(),
                        ),
                      ],

                      const SizedBox(height: 14),

                      // Quick Shortcuts: "This Month / Week" & "Exact Date"
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.today, size: 16),
                              label: Text(
                                selectedViewMode == 'Weekly' ? 'Current Week' : 'Current Month',
                                style: const TextStyle(fontSize: 12),
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selectedYear = now.year;
                                  selectedMonth = now.month;
                                  selectedDate = now;
                                });
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.event, size: 16),
                              label: const Text('Exact Date', style: TextStyle(fontSize: 12)),
                              onPressed: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: selectedDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2040),
                                );
                                if (picked != null) {
                                  Navigator.pop(dialogCtx);
                                  setState(() {
                                    _viewType = selectedViewMode;
                                    _currentDate = picked;
                                  });
                                  _loadData();
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  ),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('Apply'),
                  onPressed: () {
                    Navigator.pop(dialogCtx);
                    setState(() {
                      _viewType = selectedViewMode;
                      if (selectedViewMode == 'Monthly') {
                        _currentDate = DateTime(selectedYear, selectedMonth, 1);
                      } else {
                        _currentDate = selectedDate;
                      }
                    });
                    _loadData();
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showHolidayManagementDialog() async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final canView = cp.hasPermission('hr.holidays', 'view');
    final canCreate = cp.hasPermission('hr.holidays', 'create');
    final canEdit = cp.hasPermission('hr.holidays', 'edit');
    final canDelete = cp.hasPermission('hr.holidays', 'delete');
    final canManageOrgWide = cp.isSuperAdmin || cp.isOrganisationLevelUser || cp.isOrgAdmin;

    List<Map<String, dynamic>> holidays = [];
    bool loading = canView;
    String? errorMsg;
    bool fetchedOnce = false;

    await showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            Future<void> fetchAllHolidays() async {
              if (!canView) return;
              setDialogState(() {
                loading = true;
                errorMsg = null;
              });
              try {
                final list = await api.getHolidays();
                if (dialogCtx.mounted) {
                  setDialogState(() {
                    holidays = list;
                    loading = false;
                  });
                }
              } catch (e) {
                if (dialogCtx.mounted) {
                  setDialogState(() {
                    loading = false;
                    errorMsg = e.toString().replaceFirst('Exception: ', '');
                  });
                }
              }
            }

            if (!fetchedOnce) {
              fetchedOnce = true;
              if (canView) {
                Future.microtask(fetchAllHolidays);
              }
            }

            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.celebration, color: Colors.amber),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('Holiday Management')),
                  if (canCreate)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Holiday'),
                      onPressed: () async {
                        final saved = await _showAddOrEditHolidayFormDialog(
                          parentContext: dialogCtx,
                          canManageOrgWide: canManageOrgWide,
                        );
                        if (saved == true) {
                          if (canView) await fetchAllHolidays();
                          await _loadData();
                        }
                      },
                    ),
                ],
              ),
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 560,
                  maxHeight: MediaQuery.sizeOf(context).height * 0.72,
                ),
                child: !canView
                    ? Center(
                        child: Text(
                          canCreate
                              ? 'Use "Add Holiday" above to configure holidays.\n(Grant "View Holidays" permission to browse the full list.)'
                              : 'You do not have permission to view configured holidays.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                      )
                    : loading
                        ? const Center(child: CircularProgressIndicator())
                        : errorMsg != null
                            ? Center(
                                child: Text(
                                  errorMsg!,
                                  style: const TextStyle(color: Colors.red),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : holidays.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No holidays configured yet.\nHolidays apply to all employees without disabling attendance entry.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.grey),
                                    ),
                                  )
                                : ListView.separated(
                                    itemCount: holidays.length,
                                    separatorBuilder: (_, _) => const Divider(height: 1),
                                    itemBuilder: (_, idx) {
                                      final h = holidays[idx];
                                      final isOrgScope = (h['scope']?.toString().toLowerCase() ?? 'company') == 'organisation';
                                      final canModifyItem = !isOrgScope || canManageOrgWide;
                                      final hDateStr = (h['holiday_date'] ?? '').toString();
                                      final hName = (h['name'] ?? '').toString();
                                      final hDesc = (h['description'] ?? '').toString();
                                      String displayDate = hDateStr;
                                      try {
                                        final parsed = DateTime.parse(hDateStr);
                                        displayDate = FormatService.formatDate(parsed);
                                      } catch (_) {}

                                      return ListTile(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                        leading: Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.shade100,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Icon(Icons.event_available, color: Colors.amber.shade900, size: 20),
                                        ),
                                        title: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                hName,
                                                style: const TextStyle(fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: isOrgScope ? Colors.indigo.shade50 : Colors.teal.shade50,
                                                borderRadius: BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: isOrgScope ? Colors.indigo.shade200 : Colors.teal.shade200,
                                                ),
                                              ),
                                              child: Text(
                                                isOrgScope ? 'Org-Wide' : 'Company',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: isOrgScope ? Colors.indigo.shade800 : Colors.teal.shade800,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        subtitle: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(displayDate, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                            if (hDesc.isNotEmpty)
                                              Text(hDesc, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                                            if ((h['created_by_name']?.toString() ?? '').isNotEmpty || (h['created_at']?.toString() ?? '').isNotEmpty)
                                              Text(
                                                'Created By: ${h['created_by_name'] ?? 'Admin'}'
                                                '${(h['created_at']?.toString() ?? '').isNotEmpty ? ' • ${h['created_at'].toString().split('T').first}' : ''}',
                                                style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                                              ),
                                          ],
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (canEdit && canModifyItem)
                                              IconButton(
                                                icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.blue),
                                                tooltip: 'Edit Holiday',
                                                onPressed: () async {
                                                  final updated = await _showAddOrEditHolidayFormDialog(
                                                    parentContext: dialogCtx,
                                                    existing: h,
                                                    canManageOrgWide: canManageOrgWide,
                                                  );
                                                  if (updated == true) {
                                                    await fetchAllHolidays();
                                                    await _loadData();
                                                  }
                                                },
                                              ),
                                            if (canDelete && canModifyItem)
                                              IconButton(
                                                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                                tooltip: 'Delete Holiday',
                                                onPressed: () async {
                                                  final confirm = await showDialog<bool>(
                                                    context: dialogCtx,
                                                    builder: (cCtx) => AlertDialog(
                                                      title: const Text('Delete Holiday?'),
                                                      content: Text('Delete holiday "$hName" on $hDateStr? Historical attendance records will remain unchanged.'),
                                                      actions: [
                                                        TextButton(
                                                          onPressed: () => Navigator.pop(cCtx, false),
                                                          child: const Text('Cancel'),
                                                        ),
                                                        ElevatedButton(
                                                          style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                                                          onPressed: () => Navigator.pop(cCtx, true),
                                                          child: const Text('Delete'),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                  if (confirm == true) {
                                                    try {
                                                      await api.deleteHoliday(h['id'] as int);
                                                      await fetchAllHolidays();
                                                      await _loadData();
                                                    } catch (e) {
                                                      if (mounted) {
                                                        ScaffoldMessenger.of(context).showSnackBar(
                                                          SnackBar(
                                                            content: Text(e.toString().replaceFirst('Exception: ', '')),
                                                            backgroundColor: Colors.red,
                                                          ),
                                                        );
                                                      }
                                                    }
                                                  }
                                                },
                                              ),
                                            if ((canEdit || canDelete) && !canModifyItem)
                                              const Tooltip(
                                                message: 'Organization-wide holiday managed by Org Admin',
                                                child: Padding(
                                                  padding: EdgeInsets.symmetric(horizontal: 6),
                                                  child: Icon(Icons.lock_outline, size: 16, color: Colors.grey),
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Close'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<bool?> _showAddOrEditHolidayFormDialog({
    required BuildContext parentContext,
    Map<String, dynamic>? existing,
    required bool canManageOrgWide,
  }) async {
    final isEdit = existing != null;
    DateTime selectedDate = _currentDate;
    if (isEdit && existing['holiday_date'] != null) {
      try {
        selectedDate = DateTime.parse(existing['holiday_date'].toString());
      } catch (_) {}
    }
    final nameCtrl = TextEditingController(text: existing?['name']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    String selectedScope = (existing?['scope']?.toString().toLowerCase() == 'organisation' && canManageOrgWide)
        ? 'organisation'
        : 'company';
    final coordinator = FormValidationCoordinator();

    return showDialog<bool>(
      context: parentContext,
      builder: (formCtx) {
        bool saving = false;
        return StatefulBuilder(
          builder: (formCtx, setFormState) {
            final dateStr = _dateKey(selectedDate);
            return AlertDialog(
              title: Text(isEdit ? 'Edit Holiday' : 'Add Holiday'),
              content: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: AppRequiredLegend(),
                      ),
                      ValidationSummaryBanner(coordinator: coordinator),
                      const AppRequiredLabel(
                        'Holiday Date',
                        isRequired: true,
                        style: TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      InkWell(
                        onTap: saving
                            ? null
                            : () async {
                                final picked = await showDatePicker(
                                  context: formCtx,
                                  initialDate: selectedDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2035),
                                );
                                if (picked != null) {
                                  setFormState(() => selectedDate = picked);
                                }
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade400),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_today, size: 16, color: Colors.amber),
                              const SizedBox(width: 8),
                              Text(FormatService.formatDate(selectedDate), style: const TextStyle(fontWeight: FontWeight.bold)),
                              const Spacer(),
                              const Icon(Icons.edit_calendar, size: 16, color: Colors.grey),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: nameCtrl,
                        enabled: !saving,
                        decoration: appInputDecoration(
                          label: 'Holiday Name',
                          required: true,
                          hintText: 'e.g. Pongal, Republic Day',
                        ),
                        validator: (val) => AppValidators.requiredText(val, 'Holiday Name'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: descCtrl,
                        enabled: !saving,
                        maxLines: 2,
                        decoration: appInputDecoration(
                          label: 'Description (Optional)',
                          hintText: 'Optional note about this holiday',
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (canManageOrgWide) ...[
                        DropdownButtonFormField<String>(
                          initialValue: selectedScope,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Applies To',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'company', child: Text('Current Company Only', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'organisation', child: Text('All Companies in Organization (Org-Wide)', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: saving ? null : (v) => setFormState(() => selectedScope = v ?? 'company'),
                        ),
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.teal.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.teal.shade200),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.business, size: 16, color: Colors.teal),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Scope: Current Company Only (all employees of this company)',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(formCtx, false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (!await coordinator.validateAndFocus()) return;
                          if (!formCtx.mounted) return;
                          setFormState(() => saving = true);
                          try {
                            final api = Provider.of<ApiService>(context, listen: false);
                            if (isEdit) {
                              await api.updateHoliday(
                                holidayId: existing['id'] as int,
                                holidayDate: dateStr,
                                name: nameCtrl.text.trim(),
                                description: descCtrl.text.trim(),
                                scope: selectedScope,
                              );
                            } else {
                              await api.createHoliday(
                                holidayDate: dateStr,
                                name: nameCtrl.text.trim(),
                                description: descCtrl.text.trim(),
                                scope: selectedScope,
                              );
                            }
                            if (formCtx.mounted) Navigator.pop(formCtx, true);
                          } catch (e) {
                            setFormState(() => saving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(e.toString().replaceFirst('Exception: ', '')),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          }
                        },
                  child: saving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(isEdit ? 'Update' : 'Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showEditAttendanceDialog(DateTime date, Map<String, dynamic> emp) {
    final dateStr = date.toIso8601String().split('T').first;
    final existingRecord = _attendanceMap[emp['id']]?[dateStr];
    final bool isRecordLocked = existingRecord != null &&
        ((existingRecord['is_closed'] == 1 ||
                existingRecord['is_closed'] == true ||
                ((existingRecord['payroll_id'] as num?)?.toInt() ?? 0) > 0) ||
            (_isAttendanceVerificationEnabled &&
                (existingRecord['is_verified'] == 1 ||
                    existingRecord['is_verified'] == true ||
                    existingRecord['is_locked'] == 1 ||
                    existingRecord['is_locked'] == true))) &&
        existingRecord['is_unlocked'] != true;
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final bool canEnterPerm = !cp.isReadOnly &&
        (cp.isSuperAdmin ||
            cp.isCompanyAdmin ||
            cp.hasPermission('hr', 'manage') ||
            cp.hasPermission('hr.attendance', 'permission_entry'));

    final String wageType = emp['wage_type']?.toString() ?? 'Daily';
    final rawDh = emp['daily_working_hours'];
    final double empDailyHours = (rawDh != null && ((rawDh as num?)?.toDouble() ?? -1) >= 0)
        ? (rawDh as num).toDouble()
        : 8.0;
    final bool isHolDay = _holidaysOn(date).isNotEmpty;
    final List<String> statusOptions = [
      'Present',
      'Half Day',
      'Absent',
      if (isHolDay) 'Holiday / Not Worked',
    ];
    String status = existingRecord?['status']?.toString() ?? (isHolDay ? 'Holiday / Not Worked' : 'Present');
    if (!statusOptions.contains(status)) status = 'Present';

    double initHours = (existingRecord?['hours_worked'] as num?)?.toDouble() ?? 0.0;
    if (initHours <= 0) {
      if (status == 'Present') initHours = empDailyHours;
      if (status == 'Half Day') initHours = empDailyHours * 0.5;
    }
    final hoursCtrl = TextEditingController(
      text: initHours == initHours.roundToDouble() ? initHours.toInt().toString() : initHours.toString(),
    );
    final notesCtrl = TextEditingController(text: existingRecord?['notes']?.toString() ?? '');
    final existingPerm = (existingRecord?['permission_hours'] as num?)?.toDouble() ?? 0.0;
    final permHoursCtrl = TextEditingController(text: existingPerm > 0 ? existingPerm.toString() : '');
    final permReasonCtrl = TextEditingController(text: existingRecord?['permission_reason']?.toString() ?? '');

    final double empWageRate = (emp['wage_rate'] as num?)?.toDouble() ?? 0.0;
    final double empPermRateCfg = (emp['permission_rate'] as num?)?.toDouble() ?? 0.0;
    final String permRateMode = emp['permission_rate_mode']?.toString() ?? '';

    final bool isInactiveEmp = !EmployeeTypeHelper.isActive(emp);
    final bool needsInactiveConfirm = isInactiveEmp && existingRecord == null;

    String? validationError;
    bool confirmInactiveEntry = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final dlgCoordinator = FormValidationCoordinator();
        bool isSaving = false;
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final bool isUnworked = status == 'Absent' || status == 'Holiday / Not Worked';
            final double hrsVal = isUnworked ? 0.0 : (double.tryParse(hoursCtrl.text.trim()) ?? empDailyHours);
            final double pHrsVal = isUnworked ? 0.0 : (double.tryParse(permHoursCtrl.text.trim()) ?? 0.0);

            final calc = CalculationService.calculateDailyAttendanceCompensation(
              wageType: wageType,
              wageRate: empWageRate,
              dailyWorkingHours: empDailyHours,
              storedConversionRate: empPermRateCfg,
              conversionRateMode: permRateMode,
              attDate: date,
              status: status,
              hoursWorked: hrsVal,
              permissionHours: pHrsVal,
              salaryAdjustment: 0.0,
              isHoliday: isHolDay,
            );
            final double effectivePermRate = calc['effective_conversion_rate'] ?? 0.0;

            return AlertDialog(
              title: Row(
                children: [
                  Expanded(child: Text('Attendance: ${emp['name']}')),
                  if (_isAttendanceVerificationEnabled)
                    GovernanceStatusBadge(
                      state: isRecordLocked ? RecordLockState.verified : RecordLockState.unverified,
                    ),
                ],
              ),
              content: SingleChildScrollView(
                child: Form(
                  key: dlgCoordinator.formKey,
                  autovalidateMode: dlgCoordinator.autovalidateMode,
                  onChanged: dlgCoordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValidationSummaryBanner(coordinator: dlgCoordinator),
                      if (isRecordLocked) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock, color: Colors.amber.shade900, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'This record is verified or locked inside a saved payroll. Modification requires Administrator approval.',
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (needsInactiveConfirm) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: SwitchListTile(
                          key: Key('att_viewer_confirm_inactive_${emp['id']}'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: confirmInactiveEntry,
                          onChanged: isSaving
                              ? null
                              : (v) => setDialogState(() => confirmInactiveEntry = v),
                          title: const Text(
                            'Inactive Employee — Confirm New Entry',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                          subtitle: const Text(
                            'Inactive employees are excluded unless explicitly confirmed.',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ),
                    ],
                    Text(
                      'Date: $dateStr • $wageType (${FormatService.currencySymbol}${empWageRate.toStringAsFixed(0)}) • ${empDailyHours.toStringAsFixed(1)} hrs/day',
                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey, fontSize: 12),
                    ),
                    if (isHolDay) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade400),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.celebration, color: Colors.amber.shade900, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Holiday: ${_holidayNamesFor(_holidaysOn(date))}',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amber.shade900),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    existingRecord == null
                                        ? 'Holiday / Not Worked. You can record worked attendance if employee worked.'
                                        : 'Recorded attendance reflects holiday status without blocking.',
                                    style: TextStyle(fontSize: 11, color: Colors.amber.shade900),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Text('Status', style: TextStyle(fontSize: 13, color: Colors.grey, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    ...statusOptions.map((s) {
                      Color tileColor;
                      IconData icon;
                      if (s == 'Present') {
                        tileColor = Colors.green.shade50;
                        icon = Icons.check_circle_outline;
                      } else if (s == 'Half Day') {
                        tileColor = Colors.orange.shade50;
                        icon = Icons.timelapse;
                      } else if (s == 'Holiday / Not Worked') {
                        tileColor = Colors.amber.shade50;
                        icon = Icons.celebration;
                      } else {
                        tileColor = Colors.red.shade50;
                        icon = Icons.cancel_outlined;
                      }
                      void onSelectStatus(String chosen) {
                        setDialogState(() {
                          status = chosen;
                          if (chosen == 'Absent' || chosen == 'Holiday / Not Worked') {
                            hoursCtrl.text = '0';
                            permHoursCtrl.text = '0';
                            permReasonCtrl.text = '';
                          } else if (chosen == 'Half Day') {
                            hoursCtrl.text = (empDailyHours * 0.5).toStringAsFixed(1);
                          } else {
                            hoursCtrl.text = empDailyHours == empDailyHours.roundToDouble()
                                ? empDailyHours.toInt().toString()
                                : empDailyHours.toString();
                          }
                        });
                      }
                      final isDarkDlg = Theme.of(context).brightness == Brightness.dark;
                      final activeTileColor = isDarkDlg
                          ? tileColor.withValues(alpha: 0.18)
                          : tileColor;
                      return GestureDetector(
                        onTap: () => onSelectStatus(s),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: status == s
                                ? activeTileColor
                                : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                            border: Border.all(
                              color: status == s ? Colors.teal.shade400 : Theme.of(context).dividerColor,
                              width: status == s ? 2 : 1,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Radio<String>(
                                value: s,
                                groupValue: status,
                                onChanged: (v) => v != null ? onSelectStatus(v) : null,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                              ),
                              const SizedBox(width: 6),
                              Icon(icon, size: 18, color: Theme.of(context).colorScheme.onSurface),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(s, style: TextStyle(fontWeight: status == s ? FontWeight.bold : FontWeight.normal)),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    if (!isUnworked) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: hoursCtrl,
                        onChanged: (_) => setDialogState(() {}),
                        decoration: appInputDecoration(
                          label: 'Actual Working Hours (Default: ${empDailyHours.toStringAsFixed(1)} hrs)',
                          hintText: 'Leave blank for ${empDailyHours.toStringAsFixed(1)} hrs',
                          suffixText: 'hrs',
                        ),
                        validator: (v) => AppValidators.numberField(
                          v,
                          'Actual Working Hours',
                          required: false,
                          allowZero: true,
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      ),
                    ],
                    if (!isUnworked) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Permission / Less Time Worked (Conv. Rate: ${FormatService.currencySymbol}${effectivePermRate.toStringAsFixed(2)}/hr)',
                        style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      TextFormField(
                        controller: permHoursCtrl,
                        readOnly: !canEnterPerm,
                        onChanged: (_) => setDialogState(() {}),
                        decoration: appInputDecoration(
                          label: 'Permission Hours',
                          hintText: 'Enter permission hrs',
                          helperText: canEnterPerm ? null : 'Permission entry restricted to authorized users',
                        ),
                        validator: (v) => AppValidators.numberField(
                          v,
                          'Permission Hours',
                          required: false,
                          allowZero: true,
                        ),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: permReasonCtrl,
                        readOnly: !canEnterPerm,
                        decoration: appInputDecoration(
                          label: 'Permission Reason',
                          hintText: 'Enter permission reason',
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Builder(
                        builder: (_) {
                          final hrsInfo = CalculationService.calculateAttendanceWorkingHours(
                            status: status,
                            hoursWorked: hrsVal,
                            permissionHours: pHrsVal,
                            defaultDailyHours: empDailyHours,
                          );
                          final totalFmt = CalculationService.formatWorkingHoursMinutes(hrsInfo['total_hours']!);
                          final permFmt = CalculationService.formatWorkingHoursMinutes(hrsInfo['permission_hours']!);
                          final netFmt = CalculationService.formatWorkingHoursMinutes(hrsInfo['net_hours']!);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Total Working Duration: $totalFmt${hrsInfo['permission_hours']! > 0 ? ' • Permission: -$permFmt' : ''}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text(
                                'Net Working Hours: $netFmt',
                                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                              ),
                              const SizedBox(height: 4),
                              Text('Calculated Daily Salary: ${FormatService.currencySymbol}${calc['calculated_daily_salary']!.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                              if (calc['holiday_additional_pay']! > 0)
                                Text('Holiday Bonus: +${FormatService.currencySymbol}${calc['holiday_additional_pay']!.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                              Text('Permission Deduction: -${FormatService.currencySymbol}${calc['permission_deduction']!.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.red.shade700)),
                              const Divider(height: 10),
                              Text('Final Payable Salary: ${FormatService.currencySymbol}${calc['final_payable_salary']!.toStringAsFixed(2)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: notesCtrl,
                      decoration: appInputDecoration(
                        label: 'Notes (Optional)',
                        hintText: 'Enter attendance notes',
                      ),
                    ),
                    if (validationError != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Text(
                          validationError!,
                          style: TextStyle(fontSize: 12, color: Colors.red.shade800, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () {
                    if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: (isSaving || isRecordLocked || (needsInactiveConfirm && !confirmInactiveEntry)) ? null : () async {
                    if (!await dlgCoordinator.validateAndFocus()) {
                      setDialogState(() {});
                      return;
                    }
                    final hrsText = hoursCtrl.text.trim();
                    final parsedHours = isUnworked ? 0.0 : (hrsText.isEmpty ? empDailyHours : double.parse(hrsText));
                    final permText = permHoursCtrl.text.trim();
                    final parsedPermHours = isUnworked ? 0.0 : (permText.isEmpty ? 0.0 : double.parse(permText));
                    final permReasonStr = isUnworked ? '' : permReasonCtrl.text.trim();

                    setDialogState(() {
                      validationError = null;
                      isSaving = true;
                    });
                    final api = Provider.of<ApiService>(context, listen: false);
                    _suppressViewDataChangeReload = true;
                    try {
                      await api.saveAttendanceRecord({
                        'employee_id': emp['id'],
                        'date': dateStr,
                        'status': status,
                        'hours_worked': parsedHours,
                        'permission_hours': isUnworked ? 0.0 : parsedPermHours,
                        'permission_reason': permReasonStr,
                        'notes': notesCtrl.text,
                      });
                      _suppressViewDataChangeReload = false;
                      if (dialogCtx.mounted) {
                        Navigator.of(dialogCtx).pop();
                      }
                      if (mounted) {
                        await _loadData();
                      }
                    } catch (e) {
                      _suppressViewDataChangeReload = false;
                      final errText = e.toString().replaceFirst('Exception: ', '');
                      if (dialogCtx.mounted) {
                        setDialogState(() {
                          isSaving = false;
                          validationError = 'Failed to save attendance: $errText';
                        });
                      }
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Failed to save attendance: $errText'),
                            backgroundColor: Colors.red,
                          ),
                        );
                      }
                    }
                  },
                  child: isSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    ).then((_) {
      hoursCtrl.dispose();
      notesCtrl.dispose();
      permHoursCtrl.dispose();
      permReasonCtrl.dispose();
    });
  }

  Widget _buildCell(DateTime date, Map<String, dynamic> emp, {double rowHeight = 34.0}) {
    final int empId = emp['id'];
    final rawDh = emp['daily_working_hours'];
    final double empDailyHours = (rawDh != null && ((rawDh as num?)?.toDouble() ?? -1) > 0)
        ? (rawDh as num).toDouble()
        : 8.0;
    final dateStr = _dateKey(date);
    final record = _attendanceMap[empId]?[dateStr];
    final dayHolidays = _holidaysOn(date);
    final isHoliday = dayHolidays.isNotEmpty;
    final isSelectedDay = date.year == _currentDate.year &&
        date.month == _currentDate.month &&
        date.day == _currentDate.day;
    final holidayNames = _holidayNamesFor(dayHolidays);
    String text = '';
    String? permSubText;
    String? breakdownTooltip;
    Color color = isSelectedDay
        ? Theme.of(context).primaryColor.withValues(alpha: 0.06)
        : Colors.green.shade50;
    bool isClosed = false;
    bool isHalfDayCell = false;
    if (record != null) {
      isClosed = (record['is_closed'] == 1 ||
          record['is_closed'] == true ||
          ((record['payroll_id'] as num?)?.toInt() ?? 0) > 0);
      final status = record['status']?.toString() ?? '';
      if (status == 'Present' || status == 'Half Day') {
        final hrsMap = CalculationService.calculateAttendanceWorkingHours(
          status: status,
          hoursWorked: record['hours_worked'],
          permissionHours: record['permission_hours'],
          permissionEntries: record['permission_entries'] is List
              ? record['permission_entries'] as List<dynamic>
              : null,
          defaultDailyHours: empDailyHours,
          permissionStatus: record['permission_status'],
          checkIn: record['check_in'] ?? record['check_in_time'],
          checkOut: record['check_out'] ?? record['check_out_time'],
        );
        final double totalHrs = hrsMap['total_hours'] ?? 0.0;
        final double permHrs = hrsMap['permission_hours'] ?? 0.0;
        final double netHrs = hrsMap['net_hours'] ?? 0.0;
        text = CalculationService.formatWorkingHoursMinutes(netHrs);
        if (permHrs > 0) {
          permSubText = '-${CalculationService.formatCompactHoursMinutes(permHrs)} p';
        }
        breakdownTooltip = '$status • Total: ${CalculationService.formatWorkingHoursMinutes(totalHrs)}'
            '${permHrs > 0 ? ' − Perm: ${CalculationService.formatWorkingHoursMinutes(permHrs)}' : ''}'
            ' = Net: $text';
        isHalfDayCell = status == 'Half Day';
        color = isClosed
            ? Colors.grey.shade200
            : (isHalfDayCell ? Colors.orange.shade100 : Colors.green.shade200);
      } else if (status == 'Absent') {
        text = '✗';
        color = isClosed ? Colors.grey.shade200 : Colors.red.shade200;
      } else if (status.toLowerCase().contains('holiday')) {
        text = 'H';
        color = isClosed ? Colors.grey.shade200 : Colors.amber.shade100;
      }
    } else if (isHoliday) {
      text = 'H';
      color = Colors.amber.shade100;
    }

    final borderColor = isClosed
        ? Colors.grey.shade300
        : (isSelectedDay
            ? Theme.of(context).primaryColor.withValues(alpha: 0.75)
            : (isHoliday ? (record != null ? Colors.amber.shade700 : Colors.amber.shade400) : (isHalfDayCell ? Colors.orange.shade300 : Colors.green.shade300)));
    final borderWidth = isSelectedDay
        ? 1.4
        : ((isHoliday && record != null && !isClosed) ? 1.4 : 0.7);
    final textColor = isClosed
        ? Colors.grey.shade500
        : (text == 'H'
            ? Colors.amber.shade900
            : (text == '✗'
                ? Colors.red.shade800
                : (isHalfDayCell
                    ? Colors.orange.shade900
                    : (text.contains('h') ? Colors.green.shade900 : Colors.black87))));

    final cell = InkWell(
      onTap: () => _showEditAttendanceDialog(date, emp),
      child: Container(
        width: 56,
        height: rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, border: Border.all(color: borderColor, width: borderWidth)),
        child: permSubText == null
            ? Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: text.length > 2 ? 10 : 12.5,
                  fontWeight: FontWeight.bold,
                  color: textColor,
                ),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                      height: 1.05,
                    ),
                  ),
                  Text(
                    permSubText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 8.0,
                      fontWeight: FontWeight.w600,
                      color: isClosed ? Colors.grey.shade500 : Colors.deepOrange.shade800,
                      height: 1.05,
                    ),
                  ),
                ],
              ),
      ),
    );

    if (!isHoliday && breakdownTooltip == null) return cell;
    final String tipMsg = [
      if (breakdownTooltip != null) breakdownTooltip,
      if (isHoliday)
        (record == null
            ? 'Holiday: $holidayNames • Holiday / Not Worked (Tap to enter attendance if worked)'
            : 'Holiday: $holidayNames • Attendance: ${record['status']} (Worked)'),
    ].join('\n');
    return Tooltip(
      message: tipMsg,
      child: cell,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final dates = _displayDates;
    final now = DateTime.now();
    final isCurrentMonth = (_currentDate.year == now.year && _currentDate.month == now.month);
    final api = Provider.of<ApiService>(context, listen: false);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final categories = _getCategoryOptions(api);
    final empTypes = _getEmployeeTypeOptions();
    final activeCategory = categories.contains(_selectedCategory) ? _selectedCategory : 'ALL';
    final activeEmpType = empTypes.contains(_selectedEmployeeType) ? _selectedEmployeeType : 'ALL';
    final allActiveEmployees = _employees.where(EmployeeTypeHelper.isActive).toList();
    final partitioned = EmployeeTypeHelper.partitionAndGroup(
      _employees,
      selectedCategory: activeCategory,
      selectedEmployeeType: activeEmpType,
      searchQuery: _searchQuery,
      configuredOrder: _configuredEmployeeTypes,
    );
    final bool hasSearch = _searchQuery.trim().isNotEmpty;
    final bool hasSpecificNonCompanyFilter =
        activeEmpType != 'ALL' && activeEmpType != EmployeeTypeHelper.companyEmployee;
    final double textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final double rowH = (34.0 * textScale.clamp(1.0, 1.32));
    final double headerRowH = (38.0 * textScale.clamp(1.0, 1.30));
    final double empColW = MediaQuery.sizeOf(context).width < 400 ? 112.0 : 124.0;

    Widget buildMatrixRowsForGroup({
      required List<dynamic> groupEmployees,
      required ScrollController horizController,
      Key? horizKey,
      bool isInactiveGroup = false,
    }) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: groupEmployees.map((emp) {
              final empType = EmployeeTypeHelper.normalize(emp['employee_type']);
              final isCompanyType = empType == EmployeeTypeHelper.companyEmployee;
              final bool showSub = !isCompanyType || isInactiveGroup;
              return Container(
                width: empColW,
                height: showSub ? (rowH + 6.0) : rowH,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.only(left: 7, right: 4),
                decoration: BoxDecoration(
                  color: isInactiveGroup ? (isDark ? Colors.grey.shade900 : Colors.grey.shade100) : null,
                  border: Border(
                    left: BorderSide(color: Colors.grey.shade300, width: 0.5),
                    bottom: BorderSide(color: Colors.grey.shade300, width: 0.5),
                    right: BorderSide(color: Colors.grey.shade300, width: 0.5),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      emp['name']?.toString() ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: isInactiveGroup ? Colors.grey.shade600 : null,
                      ),
                    ),
                    if (showSub)
                      Text(
                        isInactiveGroup
                            ? '$empType • Inactive'
                            : EmployeeTypeHelper.normalizeCategory(emp['wage_type']),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          color: isInactiveGroup
                              ? Colors.grey.shade600
                              : EmployeeTypeHelper.textColor(empType, isDark: isDark),
                        ),
                      ),
                  ],
                ),
              );
            }).toList(),
          ),
          Expanded(
            child: SingleChildScrollView(
              key: horizKey,
              controller: horizController,
              scrollDirection: Axis.horizontal,
              child: Column(
                children: groupEmployees.map((emp) {
                  final empType = EmployeeTypeHelper.normalize(emp['employee_type']);
                  final bool showSub = empType != EmployeeTypeHelper.companyEmployee || isInactiveGroup;
                  final double cellH = showSub ? (rowH + 6.0) : rowH;
                  return Row(
                    children: dates.map((d) => _buildCell(d, emp, rowHeight: cellH)).toList(),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      );
    }

    Widget buildCollapsibleMatrixSection({
      required Key headerKey,
      required String sectionKey,
      required String title,
      required String subtitle,
      required IconData icon,
      required Color accentColor,
      required bool autoExpand,
      required List<dynamic> groupEmployees,
      bool isInactiveGroup = false,
    }) {
      final isExpanded = _isSectionExpanded(sectionKey, autoExpand: autoExpand);
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              key: headerKey,
              onTap: () => _toggleSection(sectionKey, autoExpand: autoExpand),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isInactiveGroup
                      ? (isDark ? Colors.grey.shade900 : Colors.grey.shade200)
                      : accentColor.withValues(alpha: 0.1),
                  border: Border.all(
                    color: isInactiveGroup
                        ? Colors.grey.shade400
                        : accentColor.withValues(alpha: 0.35),
                  ),
                  borderRadius: isExpanded
                      ? const BorderRadius.vertical(top: Radius.circular(8))
                      : BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 17, color: accentColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            subtitle,
                            style: TextStyle(fontSize: 10.5, color: isDark ? Colors.grey.shade400 : Colors.grey.shade700),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      isExpanded ? Icons.expand_less : Icons.expand_more,
                      color: accentColor,
                    ),
                  ],
                ),
              ),
            ),
            if (isExpanded)
              buildMatrixRowsForGroup(
                groupEmployees: groupEmployees,
                horizController: _horizCtrlFor(sectionKey),
                isInactiveGroup: isInactiveGroup,
              ),
          ],
        ),
      );
    }

    String dateTitle;
    String dateSubtitle = '';
    if (_viewType == 'Monthly') {
      dateTitle = DateFormat('MMMM yyyy').format(_currentDate);
      dateSubtitle = "${dates.length} days";
    } else {
      final f = DateFormat('dd MMM');
      dateTitle = "${f.format(dates.first)} – ${f.format(dates.last)} ${dates.last.year}";
      dateSubtitle = "Week ${_getWeekNumber(_currentDate)}";
    }

    int activeFiltersCount = 0;
    final List<String> activeFilterParts = [];
    if (activeEmpType != 'ALL') {
      activeFiltersCount++;
      activeFilterParts.add(activeEmpType);
    }
    if (activeCategory != 'ALL') {
      activeFiltersCount++;
      activeFilterParts.add(activeCategory);
    }
    if (_searchQuery.trim().isNotEmpty) {
      activeFiltersCount++;
      activeFilterParts.add('"${_searchQuery.trim()}"');
    }
    final String activeFilterSummary =
        activeFilterParts.isEmpty ? 'All' : activeFilterParts.join(' • ');
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final bool isWideScreen = screenWidth >= 600.0;
    final bool isFiltersOpen = _filtersExpandedOverride ?? isWideScreen;

    final cp = Provider.of<CompanyProvider>(context);
    final bool canViewHolidays = cp.hasPermission('hr.holidays', 'view') ||
        cp.hasPermission('hr.holidays', 'create') ||
        cp.hasPermission('hr.holidays', 'edit') ||
        cp.hasPermission('hr.holidays', 'delete');
    final bool canVerifyAtt = _isAttendanceVerificationEnabled &&
        (cp.isCompanyAdmin ||
            cp.hasPermission('hr', 'manage') ||
            cp.hasPermission('hr.attendance', 'verify') ||
            cp.hasPermission('hr.attendance', 'mark'));

    final Widget compactCommandBar = Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).primaryColor.withValues(alpha: 0.06),
        border: Border(bottom: BorderSide(color: Colors.grey.shade300, width: 0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            key: const Key('att_calendar_bar_scroll'),
            spacing: 5,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                    icon: const Icon(Icons.chevron_left, size: 17),
                    tooltip: _viewType == 'Monthly' ? 'Previous Month' : 'Previous Week',
                    onPressed: () => _changeDate(_viewType == 'Monthly' ? -1 : 0, _viewType == 'Weekly' ? -1 : 0),
                  ),
                  const SizedBox(width: 3),
                  InkWell(
                    borderRadius: BorderRadius.circular(7),
                    onTap: () => _showMonthYearPicker(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDark ? Theme.of(context).cardColor : Colors.white,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: Theme.of(context).primaryColor.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.calendar_month, size: 14, color: Theme.of(context).primaryColor),
                          const SizedBox(width: 4),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: isWideScreen ? 200 : 175),
                            child: Text(
                              dateTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: Theme.of(context).primaryColor,
                              ),
                            ),
                          ),
                          const Icon(Icons.arrow_drop_down, size: 16),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 3),
                  IconButton.filledTonal(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                    icon: const Icon(Icons.chevron_right, size: 17),
                    tooltip: _viewType == 'Monthly' ? 'Next Month' : 'Next Week',
                    onPressed: () => _changeDate(_viewType == 'Monthly' ? 1 : 0, _viewType == 'Weekly' ? 1 : 0),
                  ),
                ],
              ),
              OutlinedButton.icon(
                key: const Key('att_toggle_calendar_btn'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: _showCalendarPanel ? Theme.of(context).primaryColor.withValues(alpha: 0.12) : null,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                ),
                icon: Icon(_showCalendarPanel ? Icons.event_available : Icons.calendar_today_outlined, size: 13),
                label: Text(
                  isWideScreen ? 'Calendar ($_viewType)' : 'Calendar',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
                onPressed: () => setState(() => _showCalendarPanel = !_showCalendarPanel),
              ),
              OutlinedButton.icon(
                key: const Key('att_toggle_filters_btn'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: (isFiltersOpen || activeFiltersCount > 0) ? Colors.teal.withValues(alpha: 0.12) : null,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                ),
                icon: Icon(isFiltersOpen ? Icons.filter_list_off : Icons.filter_list, size: 13),
                label: Text(
                  activeFiltersCount > 0 ? 'Filters ($activeFiltersCount)' : 'Filters',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
                onPressed: () => setState(() => _filtersExpandedOverride = !isFiltersOpen),
              ),
              if (activeFiltersCount > 0)
                IconButton(
                  key: const Key('att_reset_filters_btn'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.clear_all, size: 17, color: Colors.red),
                  tooltip: 'Reset Filters',
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {
                      _selectedCategory = 'ALL';
                      _selectedEmployeeType = 'ALL';
                      _searchQuery = '';
                      _autoExpandOverrides.clear();
                    });
                  },
                ),
              if (_holidays.isNotEmpty)
                ActionChip(
                  key: const Key('att_toggle_holidays_btn'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  backgroundColor: _showHolidaysPanel ? Colors.amber.shade200 : Colors.amber.shade50,
                  side: BorderSide(color: Colors.amber.shade400),
                  avatar: Icon(Icons.celebration, size: 13, color: Colors.amber.shade900),
                  label: Text(
                    '${_holidays.length} Holiday${_holidays.length > 1 ? 's' : ''}',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                  ),
                  onPressed: () => setState(() => _showHolidaysPanel = !_showHolidaysPanel),
                ),
              if (canViewHolidays)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    foregroundColor: Colors.amber.shade900,
                    side: BorderSide(color: Colors.amber.shade600),
                  ),
                  icon: Icon(Icons.event_note, size: 13, color: Colors.amber.shade800),
                  label: const Text('Holidays', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                  onPressed: _showHolidayManagementDialog,
                ),
              if (!isCurrentMonth || (_viewType == 'Weekly' && _currentDate.difference(now).inDays.abs() > 3))
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  avatar: const Icon(Icons.today, size: 13),
                  label: const Text('Today', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  onPressed: () => _jumpToDate(DateTime.now()),
                ),
              if (canVerifyAtt)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  ),
                  icon: const Icon(Icons.verified_user, size: 13, color: Colors.indigo),
                  label: const Text('Verify', style: TextStyle(fontSize: 11)),
                  onPressed: _verifyVisibleAttendance,
                ),
            ],
          ),

          // Collapsible Compact Calendar & Quick Day Picker Panel
          if (_showCalendarPanel) ...[
            const SizedBox(height: 4),
            Container(
              key: const Key('att_calendar_panel'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: isDark ? Theme.of(context).cardColor : Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Theme.of(context).primaryColor.withValues(alpha: 0.25)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        SegmentedButton<String>(
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          segments: const [
                            ButtonSegment(value: 'Weekly', icon: Icon(Icons.view_week_outlined, size: 14), label: Text('Weekly', style: TextStyle(fontSize: 11.5))),
                            ButtonSegment(value: 'Monthly', icon: Icon(Icons.calendar_view_month_outlined, size: 14), label: Text('Monthly', style: TextStyle(fontSize: 11.5))),
                          ],
                          selected: {_viewType},
                          onSelectionChanged: (newSelection) {
                            setState(() => _viewType = newSelection.first);
                            if (mounted) _loadData();
                          },
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          ),
                          icon: const Icon(Icons.edit_calendar, size: 14),
                          label: const Text('Pick Date', style: TextStyle(fontSize: 11.5)),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _currentDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null && mounted) {
                              await _jumpToDate(picked);
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(0, 30),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          ),
                          icon: const Icon(Icons.today, size: 14),
                          label: const Text('Today', style: TextStyle(fontSize: 11.5)),
                          onPressed: () => _jumpToDate(DateTime.now()),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: dates.map((d) {
                        final selected = d.year == _currentDate.year && d.month == _currentDate.month && d.day == _currentDate.day;
                        final isHol = _holidaysOn(d).isNotEmpty;
                        return Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                            selected: selected,
                            selectedColor: Theme.of(context).primaryColor.withValues(alpha: 0.18),
                            backgroundColor: isHol ? Colors.amber.shade50 : null,
                            label: Text(
                              '${d.day} ${DateFormat('E').format(d).substring(0, 2)}${isHol ? ' ★' : ''}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                                color: isHol ? Colors.amber.shade900 : null,
                              ),
                            ),
                            onSelected: (_) => _jumpToDate(d),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Compact Single-Line Holiday Strip (when collapsed) + Collapsible Holidays Panel
          if (_holidays.isNotEmpty && !_showHolidaysPanel) ...[
            const SizedBox(height: 3),
            InkWell(
              onTap: () => setState(() => _showHolidaysPanel = true),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: Colors.amber.shade300, width: 0.7),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Holiday: ${_holidays.map((h) => '${h['name']} (${h['holiday_date']})').join(' • ')}',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(Icons.expand_more, size: 14, color: Colors.amber.shade900),
                  ],
                ),
              ),
            ),
          ],
          if (_holidays.isNotEmpty && _showHolidaysPanel) ...[
            const SizedBox(height: 4),
            Container(
              key: const Key('att_holidays_panel'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.celebration, size: 14, color: Colors.amber.shade900),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          'Period Holidays (${_holidays.length}) • Tap to focus',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5, color: Colors.amber.shade900),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _showHolidaysPanel = false),
                        child: Icon(Icons.expand_less, size: 16, color: Colors.amber.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _holidays.map((h) {
                        final hDateRaw = (h['holiday_date'] ?? '').toString().split('T').first.split(' ').first;
                        final parsed = DateTime.tryParse(hDateRaw);
                        final scopeLbl = (h['scope'] ?? '').toString() == 'organisation' ? 'Org' : 'Company';
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: Colors.white,
                            side: BorderSide(color: Colors.amber.shade400),
                            avatar: Icon(Icons.event, size: 13, color: Colors.amber.shade800),
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 190),
                              child: Text(
                                '${h['name']} • ${parsed != null ? FormatService.formatDate(parsed) : hDateRaw} ($scopeLbl)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ),
                            onPressed: parsed == null ? null : () => _jumpToDate(parsed),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Collapsible (Mobile) / Compact Single-Row (Wide) Search + Category + Type Filters Bar
          if (isFiltersOpen) ...[
            const SizedBox(height: 4),
            LayoutBuilder(
              builder: (context, fBox) {
                final searchWidget = TextField(
                  key: const Key('att_search_field'),
                  controller: _searchCtrl,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search employees...',
                    prefixIcon: const Icon(Icons.search, size: 16),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 30),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 15),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {
                                _searchQuery = '';
                                _autoExpandOverrides.clear();
                              });
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onChanged: (v) => setState(() {
                    _searchQuery = v;
                    _autoExpandOverrides.clear();
                  }),
                );
                final catFilter = DropdownButtonFormField<String>(
                  key: const Key('att_category_filter_dropdown'),
                  value: activeCategory,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                  items: categories.map((cat) {
                    final cnt = allActiveEmployees
                        .where((e) => EmployeeTypeHelper.matchesFilters(
                              e,
                              selectedCategory: cat,
                              selectedEmployeeType: activeEmpType,
                              searchQuery: _searchQuery,
                            ))
                        .length;
                    return DropdownMenuItem<String>(
                      value: cat,
                      child: Text('$cat ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _selectedCategory = v;
                        _autoExpandOverrides.clear();
                      });
                    }
                  },
                );
                final typeFilter = DropdownButtonFormField<String>(
                  key: const Key('att_type_filter_dropdown'),
                  value: activeEmpType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Type',
                    border: OutlineInputBorder(),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                  items: empTypes.map((et) {
                    final cnt = allActiveEmployees
                        .where((e) => EmployeeTypeHelper.matchesFilters(
                              e,
                              selectedCategory: activeCategory,
                              selectedEmployeeType: et,
                              searchQuery: _searchQuery,
                            ))
                        .length;
                    return DropdownMenuItem<String>(
                      value: et,
                      child: Text('$et ($cnt)', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _selectedEmployeeType = v;
                        _autoExpandOverrides.clear();
                      });
                    }
                  },
                );
                if (fBox.maxWidth >= 560) {
                  return Row(
                    children: [
                      Expanded(flex: 3, child: searchWidget),
                      const SizedBox(width: 6),
                      Expanded(flex: 2, child: catFilter),
                      const SizedBox(width: 6),
                      Expanded(flex: 2, child: typeFilter),
                    ],
                  );
                }
                if (fBox.maxWidth >= 320) {
                  return Column(
                    children: [
                      searchWidget,
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(child: catFilter),
                          const SizedBox(width: 6),
                          Expanded(child: typeFilter),
                        ],
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    searchWidget,
                    const SizedBox(height: 4),
                    catFilter,
                    const SizedBox(height: 4),
                    typeFilter,
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );

    final String activeFocusDateStr = FormatService.formatDate(_currentDate);
    final Widget pinnedDateAndColumnHeader = Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      padding: const EdgeInsets.fromLTRB(8, 2, 8, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Always-visible Sticky Selected Date + Active Filter Summary Strip
          Container(
            key: const Key('att_pinned_selected_date_bar'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Theme.of(context).primaryColor.withValues(alpha: 0.11),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
              border: Border.all(color: Theme.of(context).primaryColor.withValues(alpha: 0.28)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _showMonthYearPicker(context),
                    child: Row(
                      children: [
                        Icon(Icons.event_available, size: 13, color: Theme.of(context).primaryColor),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '$activeFocusDateStr • $dateTitle${dateSubtitle.isNotEmpty ? ' ($dateSubtitle)' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11.5,
                              color: Theme.of(context).primaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  key: const Key('att_active_filter_summary'),
                  onTap: () => setState(() => _filtersExpandedOverride = !isFiltersOpen),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: activeFiltersCount > 0
                          ? Colors.teal.withValues(alpha: 0.16)
                          : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: screenWidth * 0.42),
                      child: Text(
                        activeFiltersCount > 0 ? activeFilterSummary : 'All Employees',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: activeFiltersCount > 0 ? Colors.teal.shade700 : (isDark ? Colors.grey.shade300 : Colors.grey.shade800),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Fixed Employee + Date Day Column Header Row
          Row(
            children: [
              Container(
                width: empColW,
                height: headerRowH,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.only(left: 7, right: 4),
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey.shade800 : Colors.grey.shade200,
                  border: Border.all(color: Colors.grey.shade300, width: 0.6),
                ),
                child: const Text('Employee', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const Key('att_date_header_scroll'),
                  controller: _headerHorizCtrl,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: dates.map((d) {
                      final dayHolidays = _holidaysOn(d);
                      final isHol = dayHolidays.isNotEmpty;
                      final isToday = d.year == now.year && d.month == now.month && d.day == now.day;
                      final isSelectedDay = d.year == _currentDate.year &&
                          d.month == _currentDate.month &&
                          d.day == _currentDate.day;
                      final weekdayShort = DateFormat('E').format(d).substring(0, 2);
                      final holBox = InkWell(
                        onTap: () => _jumpToDate(d),
                        child: Container(
                          key: Key('att_date_header_${d.day}'),
                          width: 56,
                          height: headerRowH,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isSelectedDay
                                ? Theme.of(context).primaryColor.withValues(alpha: 0.22)
                                : (isHol
                                    ? Colors.amber.shade100
                                    : (isToday
                                        ? Theme.of(context).primaryColor.withValues(alpha: 0.12)
                                        : (isDark ? Colors.grey.shade800 : Colors.grey.shade200))),
                            border: Border.all(
                              color: isSelectedDay
                                  ? Theme.of(context).primaryColor
                                  : (isToday
                                      ? Theme.of(context).primaryColor.withValues(alpha: 0.7)
                                      : (isHol ? Colors.amber.shade400 : Colors.grey.shade300)),
                              width: isSelectedDay ? 1.6 : (isToday ? 1.2 : (isHol ? 0.9 : 0.5)),
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '${d.day}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isSelectedDay
                                      ? Theme.of(context).primaryColor
                                      : (isHol
                                          ? Colors.amber.shade900
                                          : (d.weekday == 7
                                              ? Colors.red
                                              : (isToday ? Theme.of(context).primaryColor : (isDark ? Colors.white : Colors.black87)))),
                                  fontSize: 11.5,
                                  height: 1.05,
                                ),
                              ),
                              Text(
                                isHol ? 'H' : weekdayShort,
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: isHol || isToday || isSelectedDay ? FontWeight.bold : FontWeight.w500,
                                  color: isHol
                                      ? Colors.amber.shade900
                                      : (d.weekday == 7 ? Colors.red.shade400 : Colors.grey.shade600),
                                  height: 1.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (!isHol) return holBox;
                      return Tooltip(
                        message: 'Holiday: ${_holidayNamesFor(dayHolidays)}',
                        child: holBox,
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 1),
        ],
      ),
    );

    final screenHeight = MediaQuery.sizeOf(context).height;
    final bool anyExpandedPanel = _showCalendarPanel || _showHolidaysPanel || isFiltersOpen;
    final double maxControlsHeight = anyExpandedPanel
        ? (screenHeight * 0.28).clamp(96.0, 200.0)
        : double.infinity;
    final List<dynamic> visibleCompanyActive = partitioned.companyActive.length > _visibleCompanyLimit
        ? partitioned.companyActive.sublist(0, _visibleCompanyLimit)
        : partitioned.companyActive;

    return Column(
      children: [
        // Independently scrollable Command, Calendar, Holidays & Filters panel
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxControlsHeight),
          child: SingleChildScrollView(
            key: const Key('att_controls_independent_scroll'),
            child: compactCommandBar,
          ),
        ),
        if (partitioned.isAllEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _employees.isEmpty
                        ? 'No employees found.'
                        : 'No matching employees for current filters.',
                  ),
                  if (_employees.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {
                          _selectedCategory = 'ALL';
                          _selectedEmployeeType = 'ALL';
                          _searchQuery = '';
                          _autoExpandOverrides.clear();
                        });
                      },
                      child: const Text('Reset Filters'),
                    ),
                  ],
                ],
              ),
            ),
          )
        else ...[
          // Pinned Selected Date Strip + Employee/Day Header stays fixed above attendance rows
          pinnedDateAndColumnHeader,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Scrollbar(
                controller: _vertBodyCtrl,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  key: const Key('att_vertical_body_scroll'),
                  controller: _vertBodyCtrl,
                  scrollDirection: Axis.vertical,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (partitioned.companyActive.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                          child: Row(
                            children: [
                              Icon(Icons.business_center_outlined, size: 14, color: Theme.of(context).primaryColor),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  'Company Employees (${partitioned.companyActive.length})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: Theme.of(context).primaryColor,
                                  ),
                                ),
                              ),
                              if (visibleCompanyActive.length < partitioned.companyActive.length)
                                Text(
                                  'Showing ${visibleCompanyActive.length} of ${partitioned.companyActive.length}',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                ),
                            ],
                          ),
                        ),
                        buildMatrixRowsForGroup(
                          groupEmployees: visibleCompanyActive,
                          horizController: _bodyHorizCtrl,
                          horizKey: const Key('att_body_horiz_scroll'),
                        ),
                        if (visibleCompanyActive.length < partitioned.companyActive.length)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Wrap(
                              spacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                                  onPressed: () => setState(() => _visibleCompanyLimit += 50),
                                  child: Text(
                                    'Load 50 More (+${partitioned.companyActive.length - visibleCompanyActive.length})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                TextButton(
                                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                  onPressed: () => setState(() => _visibleCompanyLimit = partitioned.companyActive.length),
                                  child: const Text('Show All'),
                                ),
                              ],
                            ),
                          ),
                      ],
                      for (final grp in partitioned.otherActiveGroups)
                        buildCollapsibleMatrixSection(
                          headerKey: Key('att_group_${grp.groupKey}'),
                          sectionKey: grp.groupKey,
                          title: grp.title,
                          subtitle: EmployeeTypeHelper.subtitleHint(grp.employeeType),
                          icon: Icons.groups_2_outlined,
                          accentColor: EmployeeTypeHelper.textColor(grp.employeeType, isDark: isDark),
                          autoExpand: hasSearch || hasSpecificNonCompanyFilter,
                          groupEmployees: grp.employees,
                        ),
                      if (partitioned.inactive.isNotEmpty)
                        buildCollapsibleMatrixSection(
                          headerKey: const Key('att_inactive_employees_section'),
                          sectionKey: '_inactive',
                          title: 'Inactive Employees (${partitioned.inactive.length})',
                          subtitle: 'Collapsed by default • Confirmation required for new attendance',
                          icon: Icons.person_off_outlined,
                          accentColor: Colors.grey.shade700,
                          autoExpand: hasSearch,
                          groupEmployees: partitioned.inactive,
                          isInactiveGroup: true,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// --- Job Work Tab ---
class JobWorkTab extends StatefulWidget {
  final bool autoOpenAddDialog;
  const JobWorkTab({super.key, this.autoOpenAddDialog = false});

  @override
  State<JobWorkTab> createState() => _JobWorkTabState();
}

class _JobWorkTabState extends State<JobWorkTab> {
  List<dynamic> _entries = [];
  bool _isLoading = true;
  bool _isJobWorkVerificationEnabled = false;
  bool _canCurrentUserVerifyJobWork = false;
  bool _isTrue(dynamic val) => val == true || val == 1 || val == '1' || val == 'true';
  final GovernanceService _governanceService = GovernanceService(ApiService());

  Future<void> _deleteJobWorkEntry(Map<String, dynamic> item) async {
    final int? entryId = int.tryParse(item['id']?.toString() ?? '');
    if (entryId == null || entryId <= 0) return;

    final String jobType = item['job_type']?.toString() ?? 'Job Work';
    final String dateStr = item['date']?.toString() ?? '';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Job Work Entry?'),
        content: SingleChildScrollView(
          child: Text(
            'Delete "$jobType" ($dateStr)?\n\nThis will also remove any linked unpaid employee wage splits for this entry.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteJobWorkEntry(entryId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Job Work entry "$jobType" deleted.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
        await _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to delete job work: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _rejectSingleJobWork(int id, String title) async {
    final reason = await showGovernanceRejectDialog(
      context: context,
      entityType: 'job_work_entries',
      entityId: id,
      recordTitle: title,
    );
    if (reason == null || !mounted) return;
    try {
      await _governanceService.rejectRecord('job_work_entries', id, reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Job Work entry rejected.'), backgroundColor: Colors.orange),
        );
        _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rejection failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _verifySingleJobWork(int id) async {
    try {
      await _governanceService.verifyRecord('job_work_entries', id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Job Work entry verified and sealed successfully!'), backgroundColor: Colors.teal),
        );
        _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Verification failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _verifyAllJobWork() async {
    final unverified = _entries.where((item) =>
      item['is_verified'] != true && item['is_verified'] != 1 &&
      item['is_locked'] != true && item['is_locked'] != 1
    ).toList();

    if (unverified.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All visible Job Work entries are already verified and sealed.')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify All Job Work Entries'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to verify and seal ${unverified.length} Job Work entry/entries?\n\n'
            'Once sealed, they will be locked against unauthorized modifications by lower-level users.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.verified),
            label: Text('Verify ${unverified.length} Entries'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isLoading = true);
    try {
      final ids = unverified.map((e) => int.tryParse(e['id'].toString()) ?? 0).where((id) => id > 0).toList();
      final res = await _governanceService.verifyBulk(
        entityType: 'job_work_entries',
        entityIds: ids,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${res['verified_count'] ?? ids.length} Job Work entries verified and sealed!'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk verification error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) _loadData();
    }
  }

  @override
  void initState() {
    super.initState();
    _loadData();
    if (widget.autoOpenAddDialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showAddDialog();
        }
      });
    }
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    bool isReq = false;
    bool canVerify = false;
    try {
      final pol = await _governanceService.resolveEffectivePolicy('wage_records', processCode: 'hr.job_work.create');
      isReq = pol['verification_required'] == true;
      canVerify = pol['can_current_user_verify'] == true;
    } catch (_) {}
    final data = await api.getJobWorkEntries();
    if (mounted) {
      setState(() {
        _entries = data;
        _isJobWorkVerificationEnabled = isReq;
        _canCurrentUserVerifyJobWork = canVerify;
        _isLoading = false;
      });
    }
  }

  void _showAddDialog() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final rawJobTypes = await api.getJobTypes();
    final allEmployees = await api.getEmployees();
    final employees = allEmployees.where((e) {
      if (e is! Map) return true;
      final val = e['is_active'];
      if (val == null) return true;
      if (val is bool) return val;
      if (val is num) return val != 0;
      return !{'false', '0', 'inactive'}.contains(val.toString().trim().toLowerCase());
    }).toList();

    if (!mounted) return;

    List<Map<String, dynamic>> deduplicateJobTypes(List<dynamic> rawList) {
      final Set<String> seenNames = {};
      final List<Map<String, dynamic>> clean = [];
      for (final jt in rawList) {
        if (jt is! Map) continue;
        final name = jt['name']?.toString().trim() ?? '';
        if (name.isNotEmpty && !seenNames.contains(name)) {
          seenNames.add(name);
          clean.add(Map<String, dynamic>.from(jt));
        }
      }
      return clean;
    }

    final List<Map<String, dynamic>> jobTypes = deduplicateJobTypes(rawJobTypes);
    if (!jobTypes.any((jt) => (jt['name']?.toString().trim().toLowerCase() ?? '') == 'overtime')) {
      try {
        await api.addJobType({'name': 'Overtime', 'remarks': ''});
        final refreshed = await api.getJobTypes();
        jobTypes
          ..clear()
          ..addAll(deduplicateJobTypes(refreshed));
      } catch (_) {}
      if (!jobTypes.any((jt) => (jt['name']?.toString().trim().toLowerCase() ?? '') == 'overtime')) {
        jobTypes.insert(0, {'name': 'Overtime', 'remarks': ''});
      }
    }
    if (!mounted) return;

    if (employees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No employees found. Please add employees first.')),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (dialogCtx) => JobWorkAddDialog(
        jobTypes: jobTypes,
        employees: employees,
        onOpenJobWorkTypesSettings: () async {
          await Navigator.push(
            dialogCtx,
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Job Work Types')),
                body: const JobTypesTab(),
              ),
            ),
          );
          final updated = await api.getJobTypes();
          return deduplicateJobTypes(updated);
        },
        onSave: (payload) async {
          if (mounted) {
            setState(() => _isLoading = true);
          }
          try {
            await api.addJobWorkEntry(
              jobType: payload['jobType'] as String,
              pricePerUnit: payload['pricePerUnit'] as double,
              quantity: payload['quantity'] as double,
              date: payload['date'] as String,
              selectedEmployees: List<Map<String, dynamic>>.from(
                payload['selectedEmployees'] as List,
              ),
              remarks: payload['remarks'] as String?,
            );
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Job Work entry saved successfully!'),
                  backgroundColor: Colors.teal,
                ),
              );
            }
          } catch (e) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Failed to save Job Work entry: $e'),
                  backgroundColor: Colors.red,
                ),
              );
            }
          } finally {
            if (mounted) {
              _loadData();
            }
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Builder(builder: (jwCtx) {
            final cp = Provider.of<CompanyProvider>(jwCtx);
            final canCreateJw = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.hasPermission('hr.job_work', 'create') || cp.hasPermission('hr', 'create') || cp.hasPermission('hr', 'manage'));
            final canViewTypes = cp.hasSuperAdminAuthority || cp.hasPermission('lookup.job_type', 'view') || cp.hasPermission('settings.lookups', 'view') || cp.hasPermission('hr', 'manage');
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (canCreateJw)
                  ElevatedButton.icon(
                    onPressed: _showAddDialog,
                    icon: const Icon(Icons.add_task),
                    label: const Text('Add Job Work Entry'),
                  ),
                if (canViewTypes)
                  OutlinedButton.icon(
                    key: const Key('jw_tab_open_types_btn'),
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => Scaffold(
                            appBar: AppBar(title: const Text('Job Work Types')),
                            body: const JobTypesTab(),
                          ),
                        ),
                      );
                      if (mounted) _loadData();
                    },
                    icon: const Icon(Icons.work_history_outlined, size: 18),
                    label: const Text('Job Work Types'),
                  ),
                if (_isJobWorkVerificationEnabled && _canCurrentUserVerifyJobWork)
                  OutlinedButton.icon(
                    onPressed: _verifyAllJobWork,
                    icon: const Icon(Icons.verified_user, color: Colors.indigo),
                    label: const Text('Verify All Visible'),
                  ),
              ],
            );
          }),
        ),
        Expanded(
          child: _entries.isEmpty
              ? const Center(child: Text('No Job Work entries found. Add one to get started.'))
              : ListView.builder(
                  itemCount: _entries.length,
                  itemBuilder: (context, idx) {
                    final item = _entries[idx];
                    final double total = (item['total_amount'] as num? ?? 0).toDouble();
                    final double share = (item['share_per_employee'] as num? ?? 0).toDouble();
                    final double price = (item['price_per_unit'] as num? ?? 0).toDouble();
                    final double qty = (item['quantity'] as num? ?? 0).toDouble();
                    final String empNames = item['employee_names']?.toString() ?? 'None';

                    final bool isVerified = item['is_verified'] == true || item['is_verified'] == 1 ||
                        item['is_locked'] == true || item['is_locked'] == 1;
                    final bool isUnlocked = item['is_unlocked'] == true || item['is_unlocked'] == 1;
                    final bool isRejected = item['is_rejected'] == true || item['is_rejected'] == 1;
                    final lockState = isUnlocked
                        ? RecordLockState.unlocked
                        : (isRejected
                            ? RecordLockState.rejected
                            : (isVerified ? RecordLockState.verified : RecordLockState.unverified));

                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      item['job_type'] ?? '',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                    ),
                                    if (_isJobWorkVerificationEnabled) ...[
                                      const SizedBox(width: 8),
                                      GovernanceStatusBadge(state: lockState),
                                    ],
                                  ],
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${FormatService.currencySymbol}${total.toStringAsFixed(2)}',
                                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.blue.shade800),
                                    ),
                                    if (_isJobWorkVerificationEnabled && _canCurrentUserVerifyJobWork && !isVerified && !isRejected) ...[
                                      const SizedBox(width: 4),
                                      IconButton(
                                        icon: const Icon(Icons.check_circle_outline, color: Colors.indigo, size: 20),
                                        tooltip: 'Verify & Seal Job Work Entry',
                                        onPressed: () => _verifySingleJobWork(int.tryParse(item['id'].toString()) ?? 0),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.cancel_outlined, color: Colors.red, size: 20),
                                        tooltip: 'Reject Job Work Entry',
                                        onPressed: () => _rejectSingleJobWork(int.tryParse(item['id'].toString()) ?? 0, 'Job Work #' + item['id'].toString()),
                                      ),
                                    ],
                                    if (!isVerified || isUnlocked)
                                      Builder(
                                        builder: (context) {
                                          final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
                                          final canDelete = companyProvider.isSuperAdmin ||
                                              companyProvider.isCompanyAdmin ||
                                              companyProvider.hasPermission('hr.job_work', 'delete') ||
                                              companyProvider.hasPermission('hr', 'delete') ||
                                              companyProvider.hasPermission('hr', 'manage');
                                          if (!canDelete) return const SizedBox.shrink();
                                          return IconButton(
                                            icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                            tooltip: 'Delete Job Work Entry',
                                            onPressed: () => _deleteJobWorkEntry(Map<String, dynamic>.from(item)),
                                          );
                                        },
                                      ),
                                    if (isVerified && !isUnlocked) ...[
                                      Builder(
                                        builder: (context) {
                                          final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
                                          final canEdit = companyProvider.hasPermission('hr.job_work', 'edit') ||
                                              companyProvider.hasPermission('hr.payroll', 'calculate') ||
                                              companyProvider.hasPermission('hr', 'edit') ||
                                              companyProvider.hasPermission('hr', 'manage');
                                          final canDelete = companyProvider.hasPermission('hr.job_work', 'delete') ||
                                              companyProvider.hasPermission('hr.payroll', 'delete') ||
                                              companyProvider.hasPermission('hr', 'delete') ||
                                              companyProvider.hasPermission('hr', 'manage');

                                          if (!canEdit && !canDelete) return const SizedBox.shrink();

                                          return PopupMenuButton<String>(
                                            icon: const Icon(Icons.more_vert, size: 20, color: Colors.grey),
                                            tooltip: 'Record Actions',
                                            onSelected: (val) {
                                              final recId = int.tryParse(item['id'].toString()) ?? 0;
                                              if (val == 'request_edit') {
                                                showRequestEditDeleteDialog(
                                                  context: context,
                                                  targetTable: 'wage_records',
                                                  targetRecordId: recId,
                                                  requestType: 'EDIT',
                                                  onSubmitted: _loadData,
                                                );
                                              } else if (val == 'request_delete') {
                                                showRequestEditDeleteDialog(
                                                  context: context,
                                                  targetTable: 'wage_records',
                                                  targetRecordId: recId,
                                                  requestType: 'DELETE',
                                                  onSubmitted: _loadData,
                                                );
                                              }
                                            },
                                            itemBuilder: (ctx) => [
                                              if (canEdit)
                                                const PopupMenuItem(
                                                  value: 'request_edit',
                                                  child: Row(
                                                    children: [
                                                      Icon(Icons.edit_note, color: Colors.orange, size: 18),
                                                      SizedBox(width: 8),
                                                      Text('Request Edit'),
                                                    ],
                                                  ),
                                                ),
                                              if (canDelete)
                                                const PopupMenuItem(
                                                  value: 'request_delete',
                                                  child: Row(
                                                    children: [
                                                      Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                                      SizedBox(width: 8),
                                                      Text('Request Delete'),
                                                    ],
                                                  ),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Date: ${FormatService.formatDate(item['date'])}  •  ${qty.toStringAsFixed(1)} units @ ${FormatService.currencySymbol}${price.toStringAsFixed(2)}/unit',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                            ),
                            const Divider(height: 12),
                            Row(
                              children: [
                                const Icon(Icons.people, size: 16, color: Colors.grey),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Employees: $empNames',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Equal Split: ${FormatService.currencySymbol}${share.toStringAsFixed(2)} each',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade700),
                            ),
                            RemarkDisplayWidget(remarks: item['remarks'], dense: true),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class PayrollBatchScreen extends StatefulWidget {
  final Map<String, dynamic> batch;
  final VoidCallback onPayrollUpdated;

  const PayrollBatchScreen({super.key, required this.batch, required this.onPayrollUpdated});

  @override
  State<PayrollBatchScreen> createState() => _PayrollBatchScreenState();
}

class _PayrollBatchScreenState extends State<PayrollBatchScreen> {
  List<Map<String, dynamic>> _employees = [];
  bool _isLoading = true;
  String _selectedEmployeeType = 'ALL';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _loadData();
    _syncListener = () {
      if (mounted && !_isLoading) {
        _loadData();
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final fromDate = widget.batch['from_date']?.toString() ?? '';
    final toDate = widget.batch['to_date']?.toString() ?? '';
    final createDate = widget.batch['create_date']?.toString() ?? '';
    final emps = await api.getPayrollsByBatch(fromDate, toDate, createDate);
    if (!mounted) return;
    setState(() {
      _employees = emps;
      _isLoading = false;
    });
  }

  double _resolveBatchRowFinalNetSalary(Map<String, dynamic> emp) {
    final resolved = CalculationService.resolvePayrollDisplayTotals(emp);
    return (resolved['final_net_salary'] as num).toDouble();
  }

  void _openPayslip(Map<String, dynamic> payroll) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PayslipScreen(
          payroll: payroll,
          onUpdated: () {
            if (mounted) _loadData();
            widget.onPayrollUpdated();
          },
        ),
      ),
    );
  }

  String _effectivePayrollStatus(Map<String, dynamic> emp) {
    final rawStatus = (emp['status'] ?? 'Unpaid').toString();
    if (rawStatus == 'Carried Forward') return rawStatus;
    final bal = (emp['balance'] as num?)?.toDouble() ?? 0.0;
    final paid = (emp['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final advDed = (emp['advance_deduction'] as num?)?.toDouble() ?? 0.0;
    final gross = (emp['gross_salary'] as num?)?.toDouble() ?? 0.0;
    final netSal = (emp['net_salary'] as num?)?.toDouble() ?? 0.0;
    final permDed = (emp['permission_deduction'] as num?)?.toDouble() ?? 0.0;

    bool attIncludesPermAndAdj = false;
    final rawBd = emp['calculation_breakdown'];
    if (rawBd is String && rawBd.trim().isNotEmpty) {
      try {
        final dec = jsonDecode(rawBd);
        if (dec is Map) attIncludesPermAndAdj = dec['attendance_salary_is_final_payable'] == true;
      } catch (_) {}
    } else if (rawBd is Map) {
      attIncludesPermAndAdj = rawBd['attendance_salary_is_final_payable'] == true;
    }

    final double roundedPermDed = CalculationService.applyRoundOff(
      permDed,
      FormatService.permissionDeductionRoundOffRule,
    );
    final double formulaNet = CalculationService.calculateNetSalary(
      grossSalary: gross,
      advanceDeduction: advDed,
      permissionDeduction: attIncludesPermAndAdj ? 0.0 : roundedPermDed,
      salaryAdjustment: 0.0,
    );
    final double effectiveNet = emp['net_salary'] != null ? netSal : formulaNet;
    final double? uiBalance = (gross > 0 || emp['net_salary'] != null)
        ? CalculationService.calculatePayrollBalance(
            netSalary: effectiveNet,
            paidAmount: paid,
          )
        : null;

    final bool hasSettlementActivity = paid > 0 || advDed > 0 || netSal <= 0.5 || rawStatus == 'Partial' || rawStatus == 'Paid';
    if ((bal.abs() < 0.5 && hasSettlementActivity) ||
        (uiBalance != null && uiBalance.abs() < 0.5 && (paid > 0 || advDed > 0 || netSal <= 0.5))) {
      return 'Paid';
    }
    if (bal < -0.5) return 'Overpaid';
    if (bal >= 0.5 && (paid > 0 || advDed > 0)) return 'Partial';
    if (bal >= 0.5) return 'Unpaid';
    return rawStatus;
  }

  bool _flagIsTrue(dynamic val) =>
      val == true || val == 1 || val?.toString().toLowerCase() == 'true' || val?.toString() == '1';

  Future<void> _deletePayrollRow(Map<String, dynamic> emp) async {
    final payrollId = (emp['id'] as num?)?.toInt();
    if (payrollId == null) return;
    final empName = emp['employee_name']?.toString() ?? 'Employee';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Employee Payroll?'),
        content: SingleChildScrollView(
          child: Text(
            'Delete payroll for $empName?\n\n'
            '• The payroll record, its payroll payments, advance deductions, and Daily Ledger entries will be removed (Employee Account Ledger will be updated).\n'
            '• Attendance for this employee in this period will be re-opened.\n'
            '• Job work wages and paid employee advances will be preserved.\n\n'
            'This action cannot be undone.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deletePayroll(payrollId);
      widget.onPayrollUpdated();
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Payroll deleted for $empName. Account Ledger updated.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to delete payroll: ${e.toString().replaceFirst("Exception: ", "")}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final fromDate = widget.batch['from_date']?.toString() ?? '';
    final toDate = widget.batch['to_date']?.toString() ?? '';
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final canDeletePayroll = !companyProvider.isReadOnly &&
        (companyProvider.isSuperAdmin ||
            companyProvider.isCompanyAdmin ||
            companyProvider.hasPermission('hr.payroll', 'delete') ||
            companyProvider.hasPermission('hr.payroll', 'calculate') ||
            companyProvider.hasPermission('hr', 'delete') ||
            companyProvider.hasPermission('hr', 'manage'));

    return Scaffold(
      appBar: AppBar(
        title: Text('Payroll: $fromDate to $toDate', style: const TextStyle(fontSize: 16)),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _employees.isEmpty
              ? const Center(child: Text('No employee records found.'))
              : Builder(builder: (context) {
                  final filteredBatch = _employees.where((emp) {
                    final et = EmployeeTypeHelper.normalize(emp['employee_type']);
                    if (_selectedEmployeeType != 'ALL' &&
                        et.toLowerCase() != _selectedEmployeeType.toLowerCase()) {
                      return false;
                    }
                    final q = _searchQuery.trim().toLowerCase();
                    if (q.isNotEmpty) {
                      final n = (emp['employee_name'] ?? '').toString().toLowerCase();
                      final d = (emp['designation'] ?? '').toString().toLowerCase();
                      if (!n.contains(q) && !d.contains(q) && !et.toLowerCase().contains(q)) {
                        return false;
                      }
                    }
                    return true;
                  }).toList();
                  final isDark = Theme.of(context).brightness == Brightness.dark;
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: InputDecoration(
                            hintText: 'Search employee or employee type...',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onChanged: (v) => setState(() => _searchQuery = v),
                        ),
                      ),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                        child: Row(
                          children: ['ALL', ...EmployeeTypeHelper.options].map((et) {
                            final isSel = et == _selectedEmployeeType;
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(et == 'ALL' ? 'All (${_employees.length})' : et),
                                selected: isSel,
                                visualDensity: VisualDensity.compact,
                                labelStyle: TextStyle(fontSize: 11.5, fontWeight: isSel ? FontWeight.bold : FontWeight.w500),
                                onSelected: (_) => setState(() => _selectedEmployeeType = et),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      Expanded(
                        child: filteredBatch.isEmpty
                            ? const Center(child: Text('No matching payroll records.'))
                            : ListView.builder(
                                itemCount: filteredBatch.length,
                                itemBuilder: (context, idx) {
                                  final emp = filteredBatch[idx];
                                  final empTypeLabel = EmployeeTypeHelper.normalize(emp['employee_type']);
                                  final effStatus = _effectivePayrollStatus(emp);
                    final bal = (emp['balance'] as num?)?.toDouble() ?? 0.0;
                    final payrollId = (emp['id'] as num?)?.toInt();
                    final isLocked = (_flagIsTrue(emp['is_verified']) || _flagIsTrue(emp['is_locked'])) &&
                        !_flagIsTrue(emp['is_unlocked']);
                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: InkWell(
                        onTap: () => _openPayslip(emp),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            emp['employee_name'] ?? '',
                                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: EmployeeTypeHelper.badgeColor(empTypeLabel, isDark: isDark),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            EmployeeTypeHelper.shortLabel(empTypeLabel),
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: EmployeeTypeHelper.textColor(empTypeLabel, isDark: isDark),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(emp['designation'] ?? '', style: TextStyle(fontSize: 13, color: Colors.grey[600])),
                                    Builder(builder: (_) {
                                      final disp = CalculationService.resolvePayrollDisplayTotals(emp);
                                      final double prevBalRow = (disp['previous_balance'] as num?)?.toDouble() ?? 0.0;
                                      final double curGrossRow = (disp['current_period_gross_salary'] as num?)?.toDouble() ?? 0.0;
                                      if (prevBalRow.abs() <= 0.01) return const SizedBox.shrink();
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 3),
                                        child: Text(
                                          'Prev Due: ${FormatService.formatCurrency(prevBalRow)} + Current: ${FormatService.formatCurrency(curGrossRow)}',
                                          style: TextStyle(fontSize: 11, color: Colors.deepOrange.shade800, fontWeight: FontWeight.w600),
                                        ),
                                      );
                                    }),
                                    if (((emp['payment_date'] ?? emp['ledger_payment_date'] ?? emp['wr_payment_date'])?.toString().trim() ?? '').isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Payment Date: ${FormatService.formatDate(emp['payment_date'] ?? emp['ledger_payment_date'] ?? emp['wr_payment_date'])}',
                                        style: TextStyle(fontSize: 11.5, color: Colors.teal.shade700, fontWeight: FontWeight.w500),
                                      ),
                                    ],
                                    RemarkDisplayWidget(remarks: emp['remarks'], dense: true),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (effStatus == 'Unpaid') ...[
                                    Text(
                                      '${FormatService.currencySymbol}${_resolveBatchRowFinalNetSalary(emp).toStringAsFixed(0)}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                                    ),
                                    Text(
                                      'Final Net Salary',
                                      style: TextStyle(fontSize: 10.5, color: Colors.green.shade700, fontWeight: FontWeight.w600),
                                    ),
                                  ] else ...[
                                    Text(
                                      '${FormatService.currencySymbol}${((emp['net_salary'] as num?) ?? 0).toStringAsFixed(0)}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                                    ),
                                    if (bal.abs() >= 0.5 &&
                                        (effStatus == 'Partial' || effStatus == 'Overpaid'))
                                      Text(
                                        'Bal: ${FormatService.currencySymbol}${bal.toStringAsFixed(0)}',
                                        style: TextStyle(fontSize: 11, color: Colors.orange.shade800),
                                      ),
                                  ],
                                  const SizedBox(height: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: effStatus == 'Paid'
                                          ? Colors.green.shade50
                                          : effStatus == 'Partial'
                                              ? Colors.orange.shade50
                                              : Colors.red.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      effStatus,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: effStatus == 'Paid'
                                            ? Colors.green.shade700
                                            : effStatus == 'Partial'
                                                ? Colors.orange.shade700
                                                : Colors.red.shade700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (canDeletePayroll && !isLocked && payrollId != null) ...[
                                const SizedBox(width: 4),
                                IconButton(
                                  key: Key('payroll_row_delete_$payrollId'),
                                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                  tooltip: 'Delete employee payroll',
                                  onPressed: () => _deletePayrollRow(emp),
                                ),
                              ],
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right, color: Colors.grey),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}),
    );
  }
}

class PayslipScreen extends StatefulWidget {
  final Map<String, dynamic> payroll;
  final VoidCallback onUpdated;

  const PayslipScreen({super.key, required this.payroll, required this.onUpdated});

  @override
  State<PayslipScreen> createState() => _PayslipScreenState();
}

class _PayslipScreenState extends State<PayslipScreen> {
  bool _isLoading = true;
  final FormValidationCoordinator _coordinator = FormValidationCoordinator();
  List<Map<String, dynamic>> _details = [];
  List<Map<String, dynamic>> _permissionEntries = [];
  List<Map<String, dynamic>> _advanceEntries = [];
  double _advanceBalance = 0;
  List<Map<String, dynamic>> _paymentAccountOptions = [];
  List<String> _paymentModes = ['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'Cheque', 'Other'];
  int? _selectedPaymentAccountId;
  String? _selectedPaymentAccountName;
  final List<PaymentSplitEntry> _paymentSplitEntries = [];

  late TextEditingController _deductionCtrl;
  late TextEditingController _permDedCtrl;
  late TextEditingController _netSalaryCtrl;
  late TextEditingController _paidCtrl;
  late TextEditingController _remarkCtrl;
  late DateTime _paymentDate;
  bool _netSalaryManuallyEdited = false;
  bool _permDedManuallyEdited = false;

  late double attendanceSalary;
  late double jobworkSalary;
  late double grossSalary;
  late double advanceReceived;

  Map<String, dynamic> _bdMap() {
    final rawBd = widget.payroll['calculation_breakdown'];
    if (rawBd is String && rawBd.trim().isNotEmpty) {
      try {
        final dec = jsonDecode(rawBd);
        if (dec is Map) return Map<String, dynamic>.from(dec);
      } catch (_) {}
    } else if (rawBd is Map) {
      return Map<String, dynamic>.from(rawBd);
    }
    return {};
  }

  bool _isAttendanceIncludesPermAndAdj() =>
      _bdMap()['attendance_salary_is_final_payable'] == true;

  double _savedPermissionDeduction() =>
      ((widget.payroll['permission_deduction'] as num?) ?? 0).toDouble();

  double _rawPermissionDeduction() =>
      (_bdMap()['raw_permission_deduction'] as num?)?.toDouble() ?? _savedPermissionDeduction();

  double _configuredPermissionDeduction() {
    final resolved = CalculationService.resolvePayrollDisplayTotals(widget.payroll);
    return (resolved['permission_deduction'] as num).toDouble();
  }

  double _effectivePermDeduction() {
    if (_permDedManuallyEdited && FormatService.isPermissionDeductionEditable) {
      return double.tryParse(_permDedCtrl.text.trim()) ?? _configuredPermissionDeduction();
    }
    return _configuredPermissionDeduction();
  }

  double _computeAutoNetSalary(double advanceDeduction, [double? permOverride]) {
    final bool attIncl = _isAttendanceIncludesPermAndAdj();
    final double savedPerm = _savedPermissionDeduction();
    final double effPerm = permOverride ?? _effectivePermDeduction();
    // grossSalary already reflects savedPerm when attendance_salary_is_final_payable is true
    final double netBeforeRounding = attIncl
        ? (grossSalary + savedPerm - effPerm - advanceDeduction)
        : (grossSalary - effPerm - advanceDeduction);
    return CalculationService.applyRoundOff(
      netBeforeRounding,
      FormatService.finalNetSalaryRoundOffRule,
    );
  }

  String _formatEditableNetSalary(double value) {
    final double cleaned = double.parse(value.toStringAsFixed(2));
    return cleaned == cleaned.roundToDouble()
        ? cleaned.toStringAsFixed(0)
        : cleaned.toStringAsFixed(2);
  }

  @override
  void initState() {
    super.initState();
    attendanceSalary = ((widget.payroll['attendance_salary'] as num?) ?? 0).toDouble();
    jobworkSalary = ((widget.payroll['jobwork_salary'] as num?) ?? 0).toDouble();
    grossSalary = ((widget.payroll['gross_salary'] as num?) ?? 0).toDouble();
    advanceReceived = ((widget.payroll['advance_received'] as num?) ?? 0).toDouble();

    final deduction = ((widget.payroll['advance_deduction'] as num?) ?? 0).toDouble();
    final paid = ((widget.payroll['paid_amount'] as num?) ?? 0).toDouble();
    final resolved = CalculationService.resolvePayrollDisplayTotals(widget.payroll);
    final double initialPerm = (resolved['permission_deduction'] as num).toDouble();
    _permDedManuallyEdited = resolved['manual_perm_override'] == true;
    final double autoInitialNet = _computeAutoNetSalary(deduction, initialPerm);
    final double? savedNet = (widget.payroll['net_salary'] as num?)?.toDouble();
    final bool useSavedNet = (resolved['is_locked_status'] == true || resolved['manual_net_override'] == true) && savedNet != null;

    double initialNet = useSavedNet ? savedNet : autoInitialNet;
    _netSalaryManuallyEdited = useSavedNet && (savedNet - autoInitialNet).abs() > 0.01;

    _deductionCtrl = TextEditingController(
      text: deduction > 0 ? deduction.toStringAsFixed(deduction == deduction.roundToDouble() ? 0 : 2) : '',
    );
    _permDedCtrl = TextEditingController(text: _formatEditableNetSalary(initialPerm));
    _netSalaryCtrl = TextEditingController(text: _formatEditableNetSalary(initialNet));
    _paidCtrl = TextEditingController(
      text: paid > 0 ? paid.toStringAsFixed(paid == paid.roundToDouble() ? 0 : 2) : '',
    );
    _remarkCtrl = TextEditingController();
    _paymentDate = FormatService.tryParseDate(
          widget.payroll['payment_date'] ??
              widget.payroll['ledger_payment_date'] ??
              widget.payroll['wr_payment_date'],
        ) ??
        DateTime.now();

    _loadData();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    for (final s in _paymentSplitEntries) {
      s.dispose();
    }
    _deductionCtrl.dispose();
    _permDedCtrl.dispose();
    _netSalaryCtrl.dispose();
    _paidCtrl.dispose();
    _remarkCtrl.dispose();
    super.dispose();
  }

  String _formatAccountLabel(Map<String, dynamic> acc) {
    final name = acc['name']?.toString() ?? '';
    String accType = '';
    String bankName = '';
    try {
      final rawEd = acc['extra_data'];
      if (rawEd != null && rawEd.toString().trim().isNotEmpty) {
        final ed = rawEd is Map ? rawEd : jsonDecode(rawEd.toString());
        accType = (ed['account_type'] ?? '').toString().trim();
        bankName = (ed['bank_name'] ?? '').toString().trim();
      }
    } catch (_) {}
    final details = [if (accType.isNotEmpty) accType, if (bankName.isNotEmpty) bankName].join(' • ');
    return details.isNotEmpty ? '$name ($details)' : name;
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final payrollId = widget.payroll['id'] as int;
    final empId = widget.payroll['employee_id'] as int;

    final details = await api.getPayrollDetail(payrollId);
    if (!mounted) return;
    Map<String, dynamic> breakdownData = {};
    try {
      breakdownData = await api.getPayrollDeductionBreakdown(payrollId);
    } catch (_) {}
    if (!mounted) return;
    final toDate = widget.payroll['to_date'] as String;
    final bal = await api.getEmployeeAdvanceBalanceTillDate(empId, toDate);
    if (!mounted) return;

    List<Map<String, dynamic>> loadedOptions = [];
    List<String> loadedModes = ['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'Cheque', 'Other'];
    int? chosenId;
    String? chosenName;
    String? savedTxnMode;
    try {
      try {
        final modeConfigs = await api.getAppConfigurations(category: 'Payment Mode', status: 'Active');
        final parsedModes = modeConfigs
            .map((m) => (m['name'] ?? '').toString().trim())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList();
        if (parsedModes.isNotEmpty) {
          loadedModes = parsedModes;
        }
      } catch (_) {}

      // Strictly fetch active accounts from Settings & Config -> Finance -> Payment Account Lookup
      final activeConfigs = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      final seenIds = <int>{};
      for (final raw in activeConfigs) {
        final m = Map<String, dynamic>.from(raw);
        final id = int.tryParse(m['id']?.toString() ?? '');
        final nm = (m['name']?.toString() ?? '').trim();
        final activeFlag = (m['status']?.toString() ?? 'Active').toLowerCase() == 'active';
        if (id != null && nm.isNotEmpty && activeFlag && seenIds.add(id)) {
          loadedOptions.add(m);
        }
      }

      // Restore previously selected account ID (preferred) or name/ledger transaction
      final rawSavedId = widget.payroll['payment_account_id'];
      final savedId = rawSavedId is int ? rawSavedId : int.tryParse(rawSavedId?.toString() ?? '');
      String? savedName = widget.payroll['payment_account']?.toString().trim();
      final existingTxn = await TransactionService().getTransactionBySource('HR_PAYROLL', payrollId, 'PAYROLL_PAYMENT');
      savedTxnMode = existingTxn?['subcategory']?.toString().trim();
      if ((savedName == null || savedName.isEmpty) && savedId == null) {
        savedName = existingTxn?['payment_account']?.toString().trim();
      }

      if (savedId != null) {
        final match = loadedOptions.where((a) => int.tryParse(a['id'].toString()) == savedId).toList();
        if (match.isNotEmpty) {
          chosenId = savedId;
          chosenName = match.first['name']?.toString();
        }
      }
      if (chosenId == null && savedName != null && savedName.isNotEmpty) {
        final match = loadedOptions.where((a) => a['name']?.toString().trim() == savedName).toList();
        if (match.isNotEmpty) {
          chosenId = int.tryParse(match.first['id'].toString());
          chosenName = match.first['name']?.toString();
        } else {
          chosenName = savedName;
        }
      }
      if (chosenId == null && (savedName == null || savedName.isEmpty)) {
        final explicitDef = TransactionService.findExplicitDefaultAccount(loadedOptions);
        if (explicitDef != null) {
          chosenId = int.tryParse(explicitDef['id'].toString());
          chosenName = explicitDef['name']?.toString();
        }
      }
    } catch (_) {}

    double alreadyCountedDed = 0.0;
    DateTime? inferredPaymentDate;
    for (final d in details) {
      final dDesc = d['description']?.toString() ?? '';
      if (dDesc == 'Advance Deduction') {
        final dDate = (d['date']?.toString() ?? '').split('T').first;
        if (dDate.isEmpty || toDate.isEmpty || dDate.compareTo(toDate) <= 0) {
          alreadyCountedDed += (d['amount'] as num?)?.toDouble() ?? 0.0;
        }
      }
      if ((dDesc == 'Payment' || dDesc == 'Advance Deduction') && inferredPaymentDate == null) {
        inferredPaymentDate = FormatService.tryParseDate(d['date']);
      }
    }

    final explicitSavedDate = FormatService.tryParseDate(
      widget.payroll['payment_date'] ??
          widget.payroll['ledger_payment_date'] ??
          widget.payroll['wr_payment_date'],
    );

    final List<Map<String, dynamic>> permEntries = [];
    final rawPermList = breakdownData['permission_entries'];
    if (rawPermList is List && rawPermList.isNotEmpty) {
      for (final item in rawPermList) {
        if (item is Map) permEntries.add(Map<String, dynamic>.from(item));
      }
    } else {
      final rawBd = widget.payroll['calculation_breakdown'];
      Map<String, dynamic> bd = {};
      if (rawBd is String && rawBd.trim().isNotEmpty) {
        try {
          final dec = jsonDecode(rawBd);
          if (dec is Map) bd = Map<String, dynamic>.from(dec);
        } catch (_) {}
      } else if (rawBd is Map) {
        bd = Map<String, dynamic>.from(rawBd);
      }
      final dailyEntries = bd['daily_entries'];
      if (dailyEntries is List) {
        for (final entry in dailyEntries) {
          if (entry is! Map) continue;
          final ph = (entry['permission_hours'] as num?)?.toDouble() ?? 0.0;
          final pd = (entry['permission_deduction'] as num?)?.toDouble() ?? 0.0;
          final pr = (entry['permission_reason']?.toString() ?? '').trim();
          if (ph > 0 || pd > 0 || pr.isNotEmpty) {
            permEntries.add({
              'date': (entry['date']?.toString() ?? '').split('T').first,
              'status': entry['status']?.toString() ?? '',
              'permission_hours': ph,
              'permission_reason': pr.isNotEmpty ? pr : null,
              'permission_deduction': pd,
            });
          }
        }
      }
    }

    final List<Map<String, dynamic>> advEntries = [];
    final rawAdvList = breakdownData['advance_entries'];
    if (rawAdvList is List && rawAdvList.isNotEmpty) {
      for (final item in rawAdvList) {
        if (item is Map) advEntries.add(Map<String, dynamic>.from(item));
      }
    } else {
      for (final d in details) {
        final dDesc = d['description']?.toString().trim() ?? '';
        if (dDesc == 'Advance' || dDesc == 'Advance Deduction') {
          advEntries.add(Map<String, dynamic>.from(d));
        }
      }
    }

    if (!mounted) return;
    final rawBdCur = _bdMap();
    final savedSplitsRaw = rawBdCur['payment_splits'];
    for (final old in _paymentSplitEntries) {
      old.dispose();
    }
    _paymentSplitEntries.clear();
    if (savedSplitsRaw is List && savedSplitsRaw.isNotEmpty) {
      for (final s in savedSplitsRaw) {
        if (s is! Map) continue;
        final aid = (s['payment_account_id'] as num?)?.toInt();
        final aname = s['payment_account']?.toString();
        final amode = s['payment_mode']?.toString();
        final aamt = (s['amount'] as num?)?.toDouble() ?? 0.0;
        _paymentSplitEntries.add(
          PaymentSplitEntry(
            paymentAccountId: aid,
            paymentAccountName: aname,
            paymentMode: amode,
            initialAmount: aamt > 0 ? aamt.toStringAsFixed(2) : '',
            initialReference: (s['reference_no'] ?? '').toString(),
          ),
        );
      }
    }
    if (_paymentSplitEntries.isEmpty) {
      final double initPaid = double.tryParse(_paidCtrl.text.trim()) ?? 0.0;
      final defaultMode = (savedTxnMode != null && savedTxnMode.isNotEmpty)
          ? savedTxnMode
          : (loadedModes.isNotEmpty ? loadedModes.first : 'Cash');
      _paymentSplitEntries.add(
        PaymentSplitEntry(
          paymentAccountId: chosenId,
          paymentAccountName: chosenName,
          paymentMode: defaultMode,
          initialAmount: initPaid > 0 ? initPaid.toStringAsFixed(2) : '',
        ),
      );
    }

    setState(() {
      _details = details;
      _permissionEntries = permEntries;
      _advanceEntries = advEntries;
      _advanceBalance = double.parse((bal + alreadyCountedDed).toStringAsFixed(2));
      _paymentAccountOptions = loadedOptions;
      _paymentModes = loadedModes;
      _selectedPaymentAccountId = chosenId;
      _selectedPaymentAccountName = chosenName;
      if (explicitSavedDate != null) {
        _paymentDate = explicitSavedDate;
      } else if (inferredPaymentDate != null) {
        _paymentDate = inferredPaymentDate;
      }
      _isLoading = false;
    });
  }

  Widget _payslipRow(String label, double amount, Color color, {bool bold = false, double fontSize = 14, String? customValue}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(label, style: TextStyle(fontSize: fontSize - 1, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
          ),
          const SizedBox(width: 8),
          Text(
            customValue ?? '${FormatService.currencySymbol}${amount.toStringAsFixed(0)}',
            style: TextStyle(fontSize: fontSize, fontWeight: bold ? FontWeight.bold : FontWeight.w600, color: customValue != null ? Colors.black87 : color),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePaid() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;
    final deduction = double.tryParse(_deductionCtrl.text.trim().isEmpty ? '0' : _deductionCtrl.text.trim());
    final double paidInput = double.tryParse(_paidCtrl.text.trim().isEmpty ? '0' : _paidCtrl.text.trim()) ?? 0.0;
    final double splitSum = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
    final double paid = _paymentSplitEntries.length > 1
        ? splitSum
        : (paidInput > 0 ? paidInput : splitSum);
    if (deduction == null || deduction < 0 || paid < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter valid non-negative payment and deduction amounts.'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_paymentSplitEntries.length == 1 && _paymentSplitEntries.first.amount <= 0 && paid > 0) {
      _paymentSplitEntries.first.amountCtrl.text = paid.toStringAsFixed(2);
    }

    final rawNetText = _netSalaryCtrl.text.trim();
    final editedNetSalary = double.tryParse(rawNetText);
    if (rawNetText.isEmpty || editedNetSalary == null || !editedNetSalary.isFinite) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid Final Net Salary amount.'), backgroundColor: Colors.red),
      );
      return;
    }

    if (paid > 0 && _paymentAccountOptions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No active Payment Account is configured in Settings & Config → Finance → Payment Accounts.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (paid > 0) {
      final splitErr = PaymentSplitsHelper.validate(_paymentSplitEntries, expectedTotal: paid);
      if (splitErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(splitErr), backgroundColor: Colors.red),
        );
        return;
      }
    }

    final splitsPayload = paid > 0 ? PaymentSplitsHelper.toPayloadList(_paymentSplitEntries) : null;
    final primarySplit = (splitsPayload != null && splitsPayload.isNotEmpty) ? splitsPayload.first : null;

    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final date = FormatService.toIsoDate(_paymentDate);

    final double rawPermDed = _effectivePermDeduction();
    final double netSalary = double.parse(editedNetSalary.toStringAsFixed(2));
    final double uiBalance = double.parse((netSalary - paid).toStringAsFixed(2));
    final bool isSettledToZero = uiBalance.abs() < 0.5 && (paid > 0 || deduction > 0 || netSalary.abs() <= 0.5);

    try {
      await api.updatePayrollPayment(
        widget.payroll['id'],
        deduction,
        paid,
        date,
        paymentAccount: (primarySplit?['payment_account'] ?? _selectedPaymentAccountName)?.toString(),
        accountId: (primarySplit?['payment_account_id'] as int?) ?? _selectedPaymentAccountId,
        paymentMode: primarySplit?['payment_mode']?.toString(),
        paymentSplits: splitsPayload,
        forcePaidWhenZeroBalance: isSettledToZero,
        remarks: _remarkCtrl.text.trim(),
        netSalary: netSalary,
        permissionDeduction: rawPermDed,
      );
      widget.onUpdated();

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating payroll: ${e.toString().replaceFirst("Exception: ", "")}'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final empName = widget.payroll['employee_name'] ?? '';
    final fromDate = widget.payroll['from_date'] ?? '';
    final toDate = widget.payroll['to_date'] ?? '';
    final wageType = widget.payroll['wage_type']?.toString() ?? '';
    final hourlyRate = (widget.payroll['hourly_based_salary'] as num? ?? 0).toDouble();
    final totalPermHours = (widget.payroll['permission_hours'] as num? ?? 0).toDouble();
    final permDeduction = _effectivePermDeduction();
    final dailyWorkingHrs = (widget.payroll['daily_working_hours'] as num? ?? 8).toDouble();
    final effConvRate = (widget.payroll['effective_conversion_rate'] as num? ?? hourlyRate).toDouble();
    final eligDays = (widget.payroll['eligible_working_days'] as num? ?? widget.payroll['payable_days'] as num? ?? 0).toDouble();
    final actualHrs = (widget.payroll['actual_working_hours'] as num? ?? widget.payroll['payable_hours'] as num? ?? 0).toDouble();
    final holWorkedDays = (widget.payroll['holiday_worked_days'] as num? ?? 0).toDouble();
    final holAddPay = (widget.payroll['holiday_additional_pay'] as num? ?? 0).toDouble();

    Map<String, dynamic> bdMap = {};
    final rawBd = widget.payroll['calculation_breakdown'];
    if (rawBd is String && rawBd.trim().isNotEmpty) {
      try {
        final dec = jsonDecode(rawBd);
        if (dec is Map) bdMap = Map<String, dynamic>.from(dec);
      } catch (_) {}
    } else if (rawBd is Map) {
      bdMap = Map<String, dynamic>.from(rawBd);
    }
    final bool attendanceIncludesPermAndAdj = bdMap['attendance_salary_is_final_payable'] == true;
    final double actualDays = ((bdMap['actual_working_days'] as num?) ?? eligDays).toDouble();
    final double preDeductionGrossSalary = () {
      if (bdMap['base_wage'] != null) {
        final double bw = (bdMap['base_wage'] as num).toDouble();
        final double ha = (bdMap['holiday_additional_pay'] as num?)?.toDouble() ?? holAddPay;
        final double adj = (bdMap['daily_salary_adjustments'] as num?)?.toDouble() ??
            (widget.payroll['daily_salary_adjustments'] as num?)?.toDouble() ??
            0.0;
        final double oa = (bdMap['other_allowances'] as num?)?.toDouble() ??
            ((widget.payroll['allowances'] as num?)?.toDouble() ?? jobworkSalary);
        return double.parse((bw + ha + adj + oa).toStringAsFixed(2));
      }
      if (attendanceIncludesPermAndAdj) {
        return double.parse((grossSalary + _savedPermissionDeduction()).toStringAsFixed(2));
      }
      return grossSalary;
    }();
    final double preDeductionAttendanceSalary = attendanceIncludesPermAndAdj
        ? (bdMap['base_wage'] != null
            ? ((bdMap['base_wage'] as num).toDouble() +
                ((bdMap['holiday_additional_pay'] as num?)?.toDouble() ?? holAddPay) +
                ((bdMap['daily_salary_adjustments'] as num?)?.toDouble() ??
                    (widget.payroll['daily_salary_adjustments'] as num?)?.toDouble() ??
                    0.0))
            : double.parse((attendanceSalary + _savedPermissionDeduction()).toStringAsFixed(2)))
        : attendanceSalary;

    final currentDeduction = double.tryParse(_deductionCtrl.text) ?? 0;
    final currentPaid = double.tryParse(_paidCtrl.text) ?? 0;
    final double currentAdvanceBalance =
        double.parse((_advanceBalance - currentDeduction).toStringAsFixed(2));
    final double autoNetSalary = _computeAutoNetSalary(currentDeduction);
    final double netSalary = double.tryParse(_netSalaryCtrl.text.trim()) ?? autoNetSalary;
    final double payableSalaryCap = netSalary > 0 ? netSalary : 0.0;
    final double previewSalaryPaid = currentPaid > payableSalaryCap ? payableSalaryCap : currentPaid;
    final double previewExcessAdvance = currentPaid > payableSalaryCap
        ? double.parse((currentPaid - previewSalaryPaid).toStringAsFixed(2))
        : 0.0;
    final double currentBalance = previewExcessAdvance > 0
        ? double.parse((netSalary - previewSalaryPaid).toStringAsFixed(2))
        : double.parse((netSalary - currentPaid).toStringAsFixed(2));
    final double projectedAdvanceBalance = double.parse(
      (currentAdvanceBalance + previewExcessAdvance).toStringAsFixed(2),
    );
    final int paymentEntriesCount = _details.where((d) => (d['description'] ?? '').toString().trim() == 'Payment').length;
    final int paymentCount = paymentEntriesCount > 0 ? paymentEntriesCount : (currentPaid > 0 ? 1 : 0);

    final bool hasMatchingDropdownId = _selectedPaymentAccountId != null &&
        _paymentAccountOptions.any((a) => int.tryParse(a['id'].toString()) == _selectedPaymentAccountId);
    final String paidAccountDisplay = () {
      if (hasMatchingDropdownId) {
        final found = _paymentAccountOptions.firstWhere(
          (a) => int.tryParse(a['id'].toString()) == _selectedPaymentAccountId,
        );
        return _formatAccountLabel(found);
      }
      return _selectedPaymentAccountName ?? widget.payroll['payment_account']?.toString() ?? '-';
    }();

    return Scaffold(
      appBar: AppBar(
        title: Text('Payslip: $empName', style: const TextStyle(fontSize: 16)),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _coordinator.formKey,
                autovalidateMode: _coordinator.autovalidateMode,
                onChanged: _coordinator.onFormChanged,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Period: $fromDate  to  $toDate',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.blue.shade800),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ValidationSummaryBanner(coordinator: _coordinator),
                    const SizedBox(height: 12),

                  // 1. Gross Salary (Before Any Deductions) & Collapsible Earning Details
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: Colors.blue.shade200),
                    ),
                    child: ExpansionTile(
                      key: const Key('payslip_earning_details_tile'),
                      initiallyExpanded: false,
                      title: const Text('1. Gross Salary', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      subtitle: Text(
                        'Gross Salary (Before Deductions): ${FormatService.formatCurrency(preDeductionGrossSalary)}',
                        style: TextStyle(fontSize: 12.5, color: Colors.blue.shade800, fontWeight: FontWeight.w600),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      children: [
                        _payslipRow('Wage Type', 0, Colors.transparent, customValue: wageType),
                        _payslipRow('Daily Working Hours', 0, Colors.transparent, customValue: '${dailyWorkingHrs.toStringAsFixed(1)} hrs/day'),
                        _payslipRow('Conversion Rate', effConvRate, Theme.of(context).colorScheme.onSurface, customValue: '${FormatService.currencySymbol}${effConvRate.toStringAsFixed(2)}/hr'),
                        if (eligDays > 0 || actualDays > 0 || actualHrs > 0)
                          _payslipRow(
                            'Eligible / Actual Days & Hours',
                            0,
                            Colors.transparent,
                            customValue: '${eligDays.toStringAsFixed(1)}d / ${actualDays.toStringAsFixed(1)}d (${actualHrs.toStringAsFixed(1)} hrs)',
                          ),
                        if (wageType == 'Hourly')
                          _payslipRow('Hourly Based Salary', hourlyRate, Theme.of(context).colorScheme.onSurface),
                        _payslipRow(
                          'Attendance Salary (Before Permission)',
                          preDeductionAttendanceSalary,
                          Theme.of(context).colorScheme.onSurface,
                        ),
                        if (holWorkedDays > 0 || holAddPay > 0)
                          _payslipRow('Holiday Bonus ($holWorkedDays d)', holAddPay, Colors.amber.shade900),
                        _payslipRow('Other Allowances (Job Work)', jobworkSalary, Theme.of(context).colorScheme.onSurface),
                        if (((bdMap['previous_balance'] as num?)?.toDouble() ??
                                (((widget.payroll['allowances'] as num?)?.toDouble() ?? 0.0) - jobworkSalary))
                            .abs() > 0.01)
                          _payslipRow(
                            'Previous Balance Carried Forward',
                            (bdMap['previous_balance'] as num?)?.toDouble() ??
                                (((widget.payroll['allowances'] as num?)?.toDouble() ?? 0.0) - jobworkSalary),
                            Colors.deepOrange.shade800,
                            bold: true,
                          ),
                        const Divider(height: 16),
                        _payslipRow(
                          'Current Period Gross Salary',
                          (bdMap['current_period_gross_salary'] as num?)?.toDouble() ??
                              (preDeductionGrossSalary -
                                  ((bdMap['previous_balance'] as num?)?.toDouble() ??
                                      (((widget.payroll['allowances'] as num?)?.toDouble() ?? 0.0) - jobworkSalary))),
                          Colors.blue.shade700,
                          bold: true,
                        ),
                        _payslipRow('Total Gross (Current + Prev Due)', preDeductionGrossSalary, Colors.blue.shade800, bold: true, fontSize: 16),
                      ],
                    ),
                  ),
                  if (((bdMap['previous_balance'] as num?)?.toDouble() ??
                              (((widget.payroll['allowances'] as num?)?.toDouble() ?? 0.0) - jobworkSalary))
                          .abs() >
                      0.01) ...[
                    const SizedBox(height: 10),
                    Builder(builder: (_) {
                      final double prevDue = (bdMap['previous_balance'] as num?)?.toDouble() ??
                          (((widget.payroll['allowances'] as num?)?.toDouble() ?? 0.0) - jobworkSalary);
                      final double prevPaidAlloc = prevDue > 0 ? currentPaid.clamp(0.0, prevDue) : 0.0;
                      final double remPrevDue = prevDue > 0
                          ? double.parse((prevDue - prevPaidAlloc).toStringAsFixed(2))
                          : prevDue;
                      final List carriedFrom = (bdMap['carried_from_payrolls'] is List)
                          ? (bdMap['carried_from_payrolls'] as List)
                          : const [];
                      return Container(
                        key: const Key('payslip_previous_balance_banner'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Previous Period Balance Carried Forward',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Colors.amber.shade900),
                            ),
                            if (carriedFrom.isNotEmpty)
                              Text(
                                'From: ${carriedFrom.whereType<Map>().map((c) => '${c['from_date']} to ${c['to_date']} (${FormatService.formatCurrency((c['balance'] as num?)?.toDouble() ?? 0)})').join(', ')}',
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade800),
                              ),
                            const SizedBox(height: 4),
                            _payslipRow('Previous Outstanding Balance', prevDue, Colors.deepOrange.shade800, bold: true),
                            if (currentPaid > 0 && prevDue > 0) ...[
                              _payslipRow('Applied to Previous Balance', -prevPaidAlloc, Colors.green.shade700),
                              _payslipRow('Remaining Previous Balance', remPrevDue, remPrevDue > 0 ? Colors.red.shade700 : Colors.green.shade700, bold: true),
                            ],
                          ],
                        ),
                      );
                    }),
                  ],
                  const SizedBox(height: 14),

                  // 2. Permission Deduction Salary & Detailed Breakdown
                  Card(
                    key: const Key('payslip_permission_deduction_section'),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: Colors.red.shade200),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '2. PERMISSION DEDUCTION SALARY',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.6),
                          ),
                          const Divider(height: 14),
                          if (widget.payroll['status'] != 'Paid' &&
                              FormatService.isPermissionDeductionEditable)
                            TextField(
                              key: const Key('payslip_permission_deduction_field'),
                              controller: _permDedCtrl,
                              decoration: InputDecoration(
                                labelText: 'Permission Deduction Salary (Editable)',
                                border: const OutlineInputBorder(),
                                prefixText: '${FormatService.currencySymbol} ',
                                isDense: true,
                                helperText: _permDedManuallyEdited
                                    ? 'Manual override (auto: ${FormatService.currencySymbol}${_configuredPermissionDeduction().toStringAsFixed(2)})'
                                    : 'Editable • Auto initial: ${FormatService.currencySymbol}${_configuredPermissionDeduction().toStringAsFixed(2)}',
                                suffixIcon: _permDedManuallyEdited
                                    ? IconButton(
                                        icon: const Icon(Icons.refresh, size: 18),
                                        tooltip: 'Reset to auto-calculated Permission Deduction',
                                        onPressed: () {
                                          setState(() {
                                            _permDedManuallyEdited = false;
                                            final autoP = _configuredPermissionDeduction();
                                            _permDedCtrl.text = _formatEditableNetSalary(autoP);
                                            if (!_netSalaryManuallyEdited) {
                                              final advD = double.tryParse(_deductionCtrl.text.trim()) ?? 0.0;
                                              _netSalaryCtrl.text = _formatEditableNetSalary(_computeAutoNetSalary(advD, autoP));
                                            }
                                          });
                                        },
                                      )
                                    : null,
                              ),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (v) {
                                final newPerm = double.tryParse(v.trim()) ?? 0.0;
                                setState(() {
                                  _permDedManuallyEdited = true;
                                  if (!_netSalaryManuallyEdited) {
                                    final advD = double.tryParse(_deductionCtrl.text.trim()) ?? 0.0;
                                    _netSalaryCtrl.text = _formatEditableNetSalary(_computeAutoNetSalary(advD, newPerm));
                                  }
                                });
                              },
                            )
                          else
                            _payslipRow(
                              'Permission Deduction Salary',
                              permDeduction,
                              Colors.red.shade700,
                              bold: true,
                              customValue:
                                  '${FormatService.currencySymbol}${permDeduction == permDeduction.roundToDouble() ? permDeduction.toStringAsFixed(0) : permDeduction.toStringAsFixed(2)}',
                            ),
                          if (totalPermHours > 0 || attendanceIncludesPermAndAdj)
                            Padding(
                              padding: const EdgeInsets.only(top: 2, bottom: 4),
                              child: Text(
                                attendanceIncludesPermAndAdj
                                    ? 'Permission Deduction (Included in Daily Pay) • Total Permission Hours: $totalPermHours hrs'
                                    : 'Total Permission Hours: $totalPermHours hrs',
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                              ),
                            ),
                          if (_permissionEntries.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            ExpansionTile(
                              key: const Key('payslip_permission_details_tile'),
                              tilePadding: EdgeInsets.zero,
                              childrenPadding: const EdgeInsets.only(top: 4),
                              initiallyExpanded: true,
                              title: Text(
                                'Permission Details (${_permissionEntries.length})',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              children: _permissionEntries.map((pe) {
                                final dDate = pe['date']?.toString() ?? '';
                                final hrs = (pe['permission_hours'] as num?)?.toDouble() ?? 0.0;
                                final amt = (pe['permission_deduction'] as num?)?.toDouble() ?? 0.0;
                                final reason = (pe['permission_reason']?.toString() ?? '').trim();
                                final st = (pe['status']?.toString() ?? '').trim();
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${FormatService.formatDate(dDate)} • ${hrs.toStringAsFixed(2)} hrs${st.isNotEmpty ? ' ($st)' : ''}',
                                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                                            ),
                                            if (reason.isNotEmpty)
                                              Text(
                                                'Reason: $reason',
                                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '-${FormatService.currencySymbol}${amt.toStringAsFixed(amt == amt.roundToDouble() ? 0 : 2)}',
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.red.shade700),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ] else if (permDeduction > 0 || totalPermHours > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Permission summary: $totalPermHours hrs recorded in period ($fromDate to $toDate)',
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 3. Advance Payment Deduction Salary & Detailed Records
                  Card(
                    key: const Key('payslip_advance_deduction_section'),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(color: Colors.orange.shade200),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '3. ADVANCE PAYMENT DEDUCTION SALARY',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.6),
                          ),
                          const Divider(height: 14),
                          _payslipRow(
                            'Total Advance Balance',
                            currentAdvanceBalance,
                            currentAdvanceBalance > 0 ? Colors.red.shade700 : Colors.green.shade700,
                            bold: true,
                          ),
                          const SizedBox(height: 8),
                          if (widget.payroll['status'] == 'Paid')
                            _payslipRow(
                              'Advance Payment Deduction Salary',
                              double.tryParse(_deductionCtrl.text) ?? 0,
                              Colors.red.shade700,
                              bold: true,
                            )
                          else
                            TextFormField(
                              controller: _deductionCtrl,
                              decoration: appInputDecoration(
                                label: 'Advance Deduction',
                                hintText: 'Enter advance deduction',
                                helperText: 'Advance Payment Deduction Salary: ${FormatService.formatCurrency(currentDeduction)}',
                                prefixText: '${FormatService.currencySymbol} ',
                              ),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              validator: (v) => AppValidators.numberField(
                                v,
                                'Advance Deduction',
                                required: false,
                                allowZero: true,
                              ),
                              onChanged: (v) {
                                final newDed = double.tryParse(v.trim()) ?? 0.0;
                                setState(() {
                                  if (!_netSalaryManuallyEdited) {
                                    _netSalaryCtrl.text = _formatEditableNetSalary(_computeAutoNetSalary(newDed));
                                  }
                                });
                              },
                            ),
                          if (_advanceEntries.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ExpansionTile(
                              key: const Key('payslip_advance_details_tile'),
                              tilePadding: EdgeInsets.zero,
                              childrenPadding: const EdgeInsets.only(top: 4),
                              initiallyExpanded: true,
                              title: Text(
                                'Advance & Recovery Records (${_advanceEntries.length})',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              children: _advanceEntries.map((ae) {
                                final dDate = ae['date']?.toString() ?? '';
                                final desc = ae['description']?.toString() ?? 'Advance';
                                final rem = (ae['remarks']?.toString() ?? '').trim();
                                final amt = (ae['amount'] as num?)?.toDouble() ?? 0.0;
                                final isRecovery = desc == 'Advance Deduction';
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '$desc • ${FormatService.formatDate(dDate)}',
                                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                                            ),
                                            if (rem.isNotEmpty)
                                              Text(
                                                'Reference / Reason: $rem',
                                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '${isRecovery ? '-' : '+'}${FormatService.currencySymbol}${amt.toStringAsFixed(amt == amt.roundToDouble() ? 0 : 2)}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold,
                                          color: isRecovery ? Colors.red.shade700 : Colors.orange.shade800,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 4. Final Net Salary (Gross - Permission Deduction - Advance Deduction)
                  Container(
                    key: const Key('payslip_net_salary_section'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.green.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '4. FINAL NET SALARY',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 0.8, color: Colors.green.shade900),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.green.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text('Payable Salary', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.green.shade900)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Gross (${FormatService.currencySymbol}${preDeductionGrossSalary.toStringAsFixed(0)}) − Permission (${FormatService.currencySymbol}${permDeduction.toStringAsFixed(0)}) − Advance (${FormatService.currencySymbol}${currentDeduction.toStringAsFixed(0)})',
                          style: TextStyle(fontSize: 11, color: Colors.green.shade800),
                        ),
                        const Divider(height: 14),
                        if (widget.payroll['status'] == 'Paid')
                          _payslipRow('Final Net Salary', netSalary, Colors.green.shade800, bold: true, fontSize: 17)
                        else
                          TextFormField(
                            key: const Key('payslip_final_net_salary_field'),
                            controller: _netSalaryCtrl,
                            readOnly: !FormatService.isFinalNetSalaryEditable,
                            decoration: appInputDecoration(
                              label: 'Final Net Salary',
                              required: true,
                              hintText: 'Enter final net salary',
                              prefixText: '${FormatService.currencySymbol} ',
                              helperText: FormatService.isFinalNetSalaryEditable
                                  ? (_netSalaryManuallyEdited
                                      ? 'Manual override (auto: ${FormatService.currencySymbol}${_formatEditableNetSalary(autoNetSalary)})'
                                      : 'Editable • Auto initial: ${FormatService.currencySymbol}${_formatEditableNetSalary(autoNetSalary)}')
                                  : (FormatService.isRoundOffEnabledRule(FormatService.finalNetSalaryRoundOffRule)
                                      ? 'Auto-rounded (${FormatService.finalNetSalaryRoundOff}) via Global Round-Off Settings'
                                      : 'Round-Off: None (exact calculated amount)'),
                              suffixIcon: (_netSalaryManuallyEdited && FormatService.isFinalNetSalaryEditable)
                                  ? IconButton(
                                      icon: const Icon(Icons.refresh, size: 18),
                                      tooltip: 'Reset to auto-calculated Final Net Salary',
                                      onPressed: () {
                                        setState(() {
                                          _netSalaryManuallyEdited = false;
                                          _netSalaryCtrl.text = _formatEditableNetSalary(autoNetSalary);
                                        });
                                      },
                                    )
                                  : null,
                            ),
                            validator: (v) => AppValidators.numberField(
                              v,
                              'Final Net Salary',
                              required: true,
                              allowZero: true,
                              allowNegative: true,
                            ),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Colors.green.shade800,
                            ),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                            onChanged: FormatService.isFinalNetSalaryEditable
                                ? (_) => setState(() => _netSalaryManuallyEdited = true)
                                : null,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  Container(
                    key: const Key('payslip_payment_count_section'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'SETTLEMENT & PAYMENT COUNT',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 0.8, color: Colors.blue.shade900),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade700,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Payment Count: $paymentCount',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 14),
                        if (widget.payroll['status'] == 'Paid') ...[
                          _payslipRow('Payment Date', 0, Colors.grey.shade700, customValue: FormatService.formatDate(_paymentDate)),
                          Builder(builder: (_) {
                            final double salPaidVal = (bdMap['salary_paid_amount'] as num?)?.toDouble() ??
                                (double.tryParse(_paidCtrl.text) ?? 0.0);
                            final double exAdvVal = (bdMap['excess_advance_amount'] as num?)?.toDouble() ?? 0.0;
                            final double totCashVal = (bdMap['total_cash_paid'] as num?)?.toDouble() ??
                                (salPaidVal + exAdvVal);
                            final String salRef = (bdMap['salary_payment_reference']?.toString() ?? '').trim();
                            final String advRef = (bdMap['excess_advance_reference']?.toString() ?? '').trim();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _payslipRow(
                                  salRef.isNotEmpty ? 'Salary Payment ($salRef)' : 'Salary Payment',
                                  salPaidVal,
                                  Colors.blue.shade700,
                                ),
                                if (exAdvVal > 0.01) ...[
                                  _payslipRow(
                                    advRef.isNotEmpty
                                        ? 'Excess Allocated to Employee Advance ($advRef)'
                                        : 'Excess Allocated to Employee Advance',
                                    exAdvVal,
                                    Colors.deepOrange.shade800,
                                    bold: true,
                                  ),
                                  _payslipRow(
                                    'Total Cash / Bank Paid',
                                    totCashVal,
                                    Colors.indigo.shade800,
                                    bold: true,
                                  ),
                                ],
                              ],
                            );
                          }),
                          if (bdMap['payment_splits'] is List && (bdMap['payment_splits'] as List).length > 1) ...[
                            const SizedBox(height: 4),
                            const Text('Payment Breakdown:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                            ...(bdMap['payment_splits'] as List).whereType<Map>().map(
                                  (sp) => _payslipRow(
                                    '  • ${sp['payment_account'] ?? ''} (${sp['payment_mode'] ?? 'Bank'})',
                                    (sp['amount'] as num?)?.toDouble() ?? 0.0,
                                    Colors.blueGrey.shade800,
                                  ),
                                ),
                          ] else ...[
                            _payslipRow('Payment Account', 0, Colors.grey.shade700, customValue: paidAccountDisplay),
                            if (_paymentSplitEntries.isNotEmpty &&
                                (_paymentSplitEntries.first.paymentMode ?? '').trim().isNotEmpty)
                              _payslipRow(
                                'Payment Mode',
                                0,
                                Colors.grey.shade700,
                                customValue: _paymentSplitEntries.first.paymentMode!.trim(),
                              ),
                          ],
                        ] else ...[
                    InkWell(
                      key: const Key('payslip_payment_date_field'),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _paymentDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && mounted) {
                          setState(() => _paymentDate = picked);
                        }
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Payment Date',
                          border: OutlineInputBorder(),
                          suffixIcon: Icon(Icons.calendar_today, size: 18),
                        ),
                        child: Text(
                          FormatService.formatDate(_paymentDate),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('payslip_payment_paid_field'),
                      controller: _paidCtrl,
                      decoration: appInputDecoration(
                        label: 'Payment Paid (Total)',
                        hintText: 'Enter paid amount',
                        prefixText: '${FormatService.currencySymbol} ',
                      ),
                      validator: (v) => AppValidators.numberField(
                        v,
                        'Payment Paid',
                        required: false,
                        allowZero: true,
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) {
                        final parsed = double.tryParse(v.trim()) ?? 0.0;
                        if (_paymentSplitEntries.length == 1) {
                          _paymentSplitEntries.first.amountCtrl.text = parsed > 0 ? parsed.toStringAsFixed(2) : '';
                        }
                        setState(() {});
                      },
                    ),
                    const SizedBox(height: 12),
                    if (_paymentAccountOptions.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade400),
                        ),
                        child: Text(
                          'No active Payment Account available in Settings & Config → Finance → Payment Accounts.',
                          style: TextStyle(fontSize: 12, color: Colors.amber.shade900, fontWeight: FontWeight.w500),
                        ),
                      )
                    else
                      PaymentSplitsEditor(
                        keyPrefix: 'payslip_splits',
                        entries: _paymentSplitEntries,
                        accounts: _paymentAccountOptions,
                        paymentModes: _paymentModes,
                        expectedTotal: (double.tryParse(_paidCtrl.text.trim()) ?? 0.0) > 0
                            ? double.tryParse(_paidCtrl.text.trim())
                            : null,
                        showPaymentMode: true,
                        showReference: true,
                        title: 'Payment Account(s), Mode & Split Amounts',
                        onChanged: () {
                          final tot = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                          if (_paymentSplitEntries.length > 1 || (tot > 0 && _paidCtrl.text.trim().isEmpty)) {
                            _paidCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                          }
                          if (_paymentSplitEntries.isNotEmpty) {
                            _selectedPaymentAccountId = _paymentSplitEntries.first.paymentAccountId;
                            _selectedPaymentAccountName = _paymentSplitEntries.first.paymentAccountName;
                          }
                          setState(() {});
                        },
                        onAddRow: () {
                          setState(() {
                            final def = TransactionService.findExplicitDefaultAccount(_paymentAccountOptions) ??
                                (_paymentAccountOptions.isNotEmpty ? _paymentAccountOptions.first : <String, dynamic>{});
                            _paymentSplitEntries.add(
                              PaymentSplitEntry(
                                paymentAccountId: int.tryParse(def['id']?.toString() ?? ''),
                                paymentAccountName: def['name']?.toString(),
                                paymentMode: _paymentModes.isNotEmpty ? _paymentModes.first : 'Cash',
                              ),
                            );
                          });
                        },
                        onRemoveRow: (idx) {
                          setState(() {
                            _paymentSplitEntries.removeAt(idx).dispose();
                            if (_paymentSplitEntries.length > 1) {
                              final tot = PaymentSplitsHelper.totalAmount(_paymentSplitEntries);
                              _paidCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                            }
                          });
                        },
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _remarkCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Payment Remark (Optional)',
                        hintText: 'Add remark for this payroll payment',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                      ],
                    ),
                  ),
                  if ((widget.payroll['remarks'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    RemarkDisplayWidget(remarks: widget.payroll['remarks'], label: 'Remark'),
                  ],
                  const SizedBox(height: 16),
                  _payslipRow(
                    'Balance Due',
                    currentBalance,
                    currentBalance > 0 ? Colors.green.shade800 : (currentBalance < 0 ? Colors.red.shade800 : Colors.grey),
                    bold: true,
                    fontSize: 18,
                  ),
                  if (widget.payroll['status'] != 'Paid' && previewExcessAdvance > 0.01) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const Key('payslip_excess_advance_preview_card'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.deepOrange.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.deepOrange.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Excess Payment → Employee Advance Allocation',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                              color: Colors.deepOrange.shade900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _payslipRow('Salary Payment', previewSalaryPaid, Colors.blue.shade800),
                          _payslipRow('Excess Amount → Employee Advance Created', previewExcessAdvance, Colors.deepOrange.shade800, bold: true),
                          _payslipRow('Remaining Salary Balance', 0, Colors.green.shade700, bold: true),
                          _payslipRow(
                            'Projected Employee Advance Balance',
                            projectedAdvanceBalance,
                            projectedAdvanceBalance > 0 ? Colors.red.shade700 : Colors.green.shade700,
                            bold: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 32),

                  if (widget.payroll['status'] == 'Carried Forward')
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Text(
                        'This balance has been carried forward to a later payroll period. Record or view payment on the latest payroll.',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                      ),
                    )
                  else if (widget.payroll['status'] != 'Paid')
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _handlePaid,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          backgroundColor: Colors.teal.shade600,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Update & Save', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  
                  if (_details.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: Colors.grey.shade300),
                      ),
                      child: ExpansionTile(
                        key: const Key('payslip_transactions_details_tile'),
                        initiallyExpanded: true,
                        title: const Text('Transactions Details', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        subtitle: Text('${_details.length} entr${_details.length == 1 ? 'y' : 'ies'}', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        children: [
                          ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _details.length,
                            itemBuilder: (context, idx) {
                              final item = _details[idx];
                              final double amt = (item['amount'] as num? ?? 0).toDouble();
                              final String desc = (item['description'] ?? '').toString().trim();
                              final String date = item['date'] ?? '';
                              final int? wageId = (item['id'] as num?)?.toInt();
                              final int pid = widget.payroll['id'] as int;
                              final bool isSettlement = desc == 'Payment' || desc == 'Advance Deduction';
                              final bool isAdvance = desc == 'Advance';
                              final cp = Provider.of<CompanyProvider>(context, listen: false);
                              final bool canDel = !cp.isReadOnly && (
                                cp.isSuperAdmin ||
                                cp.isCompanyAdmin ||
                                cp.hasPermission('hr', 'delete') ||
                                cp.hasPermission('hr.payroll', 'delete') ||
                                cp.hasPermission('hr.payroll', 'disburse') ||
                                cp.hasPermission('hr.advances', 'delete')
                              );
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(desc, style: const TextStyle(fontSize: 14)),
                                          Text(FormatService.formatDate(date, fallback: date), style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                                        ],
                                      ),
                                    ),
                                    Text('${FormatService.currencySymbol}${amt.toStringAsFixed(0)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                    if (canDel && (isSettlement || (isAdvance && wageId != null && wageId > 0))) ...[
                                      const SizedBox(width: 4),
                                      IconButton(
                                        key: Key('payslip_txn_delete_${wageId ?? idx}'),
                                        icon: const Icon(Icons.delete_outline, color: Colors.red, size: 19),
                                        tooltip: isAdvance ? 'Delete Advance Ledger Entry' : 'Delete Payroll Settlement Entry',
                                        onPressed: () async {
                                          final confirm = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: Text(isAdvance ? 'Delete Advance Entry?' : 'Delete Settlement Entry?'),
                                              content: SingleChildScrollView(
                                                child: Text(
                                                  isAdvance
                                                      ? 'Delete this Advance entry from Account Ledger & Daily Ledger?\n(Blocked if Payroll is Paid/Deducted or Verified/Locked.)'
                                                      : 'Delete this Payroll $desc settlement from Employee Account Ledger & Daily Ledger and reset Payroll #$pid to Unpaid?\n(Blocked if Payroll is Verified/Locked.)',
                                                ),
                                              ),
                                              actions: [
                                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                                FilledButton(
                                                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                                                  onPressed: () => Navigator.pop(ctx, true),
                                                  child: const Text('Delete'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (confirm != true || !mounted) return;
                                          final api = Provider.of<ApiService>(context, listen: false);
                                          try {
                                            if (isAdvance && wageId != null) {
                                              await api.deleteEmployeeAdvance(wageId);
                                              await _loadData();
                                              widget.onUpdated();
                                            } else if (isSettlement) {
                                              await api.deletePayrollSettlement(pid);
                                              widget.onUpdated();
                                              if (mounted) Navigator.pop(context);
                                            }
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: const Text('Account Ledger detail deleted and balances updated.'),
                                                  backgroundColor: Colors.green.shade700,
                                                ),
                                              );
                                            }
                                          } catch (e) {
                                            if (mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(
                                                  content: Text('Cannot delete entry: ${e.toString().replaceFirst('Exception: ', '')}'),
                                                  backgroundColor: Colors.red.shade700,
                                                ),
                                              );
                                            }
                                          }
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
                ),
              ),
            ),
    );
  }
}

class JobWorkAddDialog extends StatefulWidget {
  final List<Map<String, dynamic>> jobTypes;
  final List<dynamic> employees;
  final Future<void> Function(Map<String, dynamic> payload) onSave;
  final Future<List<Map<String, dynamic>>> Function()? onOpenJobWorkTypesSettings;

  const JobWorkAddDialog({
    super.key,
    required this.jobTypes,
    required this.employees,
    required this.onSave,
    this.onOpenJobWorkTypesSettings,
  });

  @override
  State<JobWorkAddDialog> createState() => _JobWorkAddDialogState();
}

class _JobWorkAddDialogState extends State<JobWorkAddDialog> {
  static const String _addJobWorkTypeValue = '__add_new_job_work_type__';
  final _coordinator = FormValidationCoordinator();
  late List<Map<String, dynamic>> _jobTypes;
  late String _selectedJobType;
  final TextEditingController _priceCtrl = TextEditingController();
  final TextEditingController _qtyCtrl = TextEditingController(text: '1');
  late DateTime _selectedDate;
  late TextEditingController _dateCtrl;
  final TextEditingController _remarksCtrl = TextEditingController();
  bool _remarksManuallyEdited = false;
  final TextEditingController _empSearchCtrl = TextEditingController();
  final ScrollController _empScrollCtrl = ScrollController();
  final List<Map<String, dynamic>> _selectedEmployees = [];
  String _empTypeFilter = 'ALL';

  void _syncRemarksFromSelectedJobType({bool force = false}) {
    if (!force && _remarksManuallyEdited) return;
    final match = _jobTypes.cast<Map<String, dynamic>?>().firstWhere(
          (jt) => (jt?['name']?.toString().trim() ?? '') == _selectedJobType.trim(),
          orElse: () => null,
        );
    final typeRemark = (match?['remarks'] ?? '').toString().trim();
    _remarksCtrl.text = typeRemark;
  }

  @override
  void initState() {
    super.initState();
    _jobTypes = widget.jobTypes.map((e) => Map<String, dynamic>.from(e)).toList();
    final overtimeMatch = _jobTypes.cast<Map<String, dynamic>?>().firstWhere(
          (jt) => (jt?['name']?.toString().trim().toLowerCase() ?? '') == 'overtime',
          orElse: () => null,
        );
    _selectedJobType = overtimeMatch != null
        ? (overtimeMatch['name']?.toString() ?? '')
        : (_jobTypes.isNotEmpty ? (_jobTypes.first['name']?.toString() ?? '') : '');
    _selectedDate = DateTime.now();
    _dateCtrl = TextEditingController(
      text: FormatService.formatDate(_selectedDate),
    );
    _syncRemarksFromSelectedJobType(force: true);
  }

  Future<void> _openJobWorkTypesSettingsPage() async {
    final prevNames = _jobTypes.map((jt) => (jt['name'] ?? '').toString().trim()).toSet();
    List<Map<String, dynamic>> refreshed;
    if (widget.onOpenJobWorkTypesSettings != null) {
      refreshed = await widget.onOpenJobWorkTypesSettings!();
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Job Work Types')),
            body: const JobTypesTab(),
          ),
        ),
      );
      if (!mounted) return;
      final api = Provider.of<ApiService>(context, listen: false);
      final raw = await api.getJobTypes();
      final seen = <String>{};
      refreshed = [];
      for (final item in raw) {
        if (item is! Map) continue;
        final n = (item['name'] ?? '').toString().trim();
        if (n.isNotEmpty && seen.add(n)) {
          refreshed.add(Map<String, dynamic>.from(item));
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _jobTypes = refreshed;
      final newOne = refreshed.firstWhere(
        (jt) => !prevNames.contains((jt['name'] ?? '').toString().trim()),
        orElse: () => <String, dynamic>{},
      );
      if (newOne.isNotEmpty) {
        _selectedJobType = (newOne['name'] ?? '').toString().trim();
      } else if (!_jobTypes.any((jt) => (jt['name'] ?? '').toString() == _selectedJobType)) {
        _selectedJobType = _jobTypes.isNotEmpty ? (_jobTypes.first['name'] ?? '').toString() : '';
      }
      _syncRemarksFromSelectedJobType();
    });
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _priceCtrl.dispose();
    _qtyCtrl.dispose();
    _dateCtrl.dispose();
    _remarksCtrl.dispose();
    _empSearchCtrl.dispose();
    _empScrollCtrl.dispose();
    super.dispose();
  }

  bool _isEmployeeSelected(dynamic empId) =>
      _selectedEmployees.any((e) => e['id'] == empId);

  void _toggleEmployee(Map<String, dynamic> emp, bool checked) {
    setState(() {
      if (checked) {
        if (!_isEmployeeSelected(emp['id'])) {
          _selectedEmployees.add(emp);
        }
      } else {
        _selectedEmployees.removeWhere((e) => e['id'] == emp['id']);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final price = double.tryParse(_priceCtrl.text) ?? 0.0;
    final qty = double.tryParse(_qtyCtrl.text) ?? 0.0;
    final total = price * qty;
    final empShare =
        _selectedEmployees.isNotEmpty ? total / _selectedEmployees.length : 0.0;

    final query = _empSearchCtrl.text.trim().toLowerCase();
    final filteredEmployees = widget.employees.where((e) {
      if (e is! Map) return false;
      final et = EmployeeTypeHelper.normalize(e['employee_type']);
      if (_empTypeFilter != 'ALL' && et.toLowerCase() != _empTypeFilter.toLowerCase()) {
        return false;
      }
      if (query.isEmpty) return true;
      final name = (e['name'] ?? '').toString().toLowerCase();
      final desig = (e['designation'] ?? '').toString().toLowerCase();
      return name.contains(query) || desig.contains(query) || et.toLowerCase().contains(query);
    }).toList();

    final mq = MediaQuery.of(context);
    final double usableHeight = math.max(
      280.0,
      mq.size.height - mq.viewInsets.bottom,
    );
    final double listHeight = math.min(
      360.0,
      math.max(240.0, usableHeight * 0.40),
    );

    final bool allFilteredSelected = filteredEmployees.isNotEmpty &&
        filteredEmployees.every((e) => _isEmployeeSelected((e as Map)['id']));

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      titlePadding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      title: const Text('Add Job Work Entry'),
      content: SizedBox(
        width: double.maxFinite,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 540,
            maxHeight: usableHeight * 0.78,
          ),
          child: SingleChildScrollView(
            child: Form(
              key: _coordinator.formKey,
              autovalidateMode: _coordinator.autovalidateMode,
              onChanged: _coordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: AppRequiredLegend(),
                  ),
                  ValidationSummaryBanner(coordinator: _coordinator),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('jw_type_dropdown'),
                          value: _jobTypes.any(
                                  (jt) => (jt['name']?.toString() ?? '') == _selectedJobType)
                              ? _selectedJobType
                              : null,
                          isExpanded: true,
                          hint: const Text('Select or add Job Work Type'),
                          validator: (v) => AppValidators.requiredDropdown(v, 'Job Work Type'),
                          items: [
                            ..._jobTypes.map((jt) {
                              final name = jt['name']?.toString() ?? '';
                              return DropdownMenuItem<String>(
                                value: name,
                                child: Text(name, overflow: TextOverflow.ellipsis),
                              );
                            }),
                            DropdownMenuItem<String>(
                              value: _addJobWorkTypeValue,
                              child: Row(
                                children: [
                                  Icon(Icons.add_circle_outline, size: 17, color: theme.primaryColor),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Add Job Work Type (Settings & Config)',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: theme.primaryColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          onChanged: (v) async {
                            if (v == _addJobWorkTypeValue) {
                              await _openJobWorkTypesSettingsPage();
                            } else if (v != null) {
                              setState(() {
                                _selectedJobType = v;
                                _syncRemarksFromSelectedJobType();
                              });
                            }
                          },
                          decoration: appInputDecoration(
                            label: 'Job Work Type',
                            required: true,
                            hintText: 'Select Job Work Type',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const Key('jw_add_type_btn'),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        onPressed: _openJobWorkTypesSettingsPage,
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('Add Type', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          key: const Key('jw_price_field'),
                          controller: _priceCtrl,
                          decoration: appInputDecoration(
                            label: 'Price / Unit (${FormatService.currencySymbol})',
                            required: true,
                            hintText: 'Enter price per unit',
                            prefixText: '${FormatService.currencySymbol} ',
                          ),
                          validator: (v) => AppValidators.numberField(
                            v,
                            'Price / Unit',
                            required: true,
                            allowZero: false,
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          key: const Key('jw_qty_field'),
                          controller: _qtyCtrl,
                          decoration: appInputDecoration(
                            label: 'Quantity',
                            required: true,
                            hintText: 'Enter quantity',
                          ),
                          validator: (v) => AppValidators.numberField(
                            v,
                            'Quantity',
                            required: true,
                            allowZero: false,
                          ),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 10),
                InkWell(
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _selectedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (date != null && mounted) {
                      setState(() {
                        _selectedDate = date;
                        _dateCtrl.text = FormatService.formatDate(date);
                      });
                    }
                  },
                  child: IgnorePointer(
                    child: TextField(
                      controller: _dateCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Date',
                        isDense: true,
                        suffixIcon: Icon(Icons.calendar_today, size: 18),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('jw_remarks_field'),
                  controller: _remarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Remark (Optional)',
                    hintText: 'Add remark(s) — one per line for multiple remarks',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  maxLines: 2,
                  onChanged: (_) => _remarksManuallyEdited = true,
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.blueGrey.shade800
                        : Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Total Amount:',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${FormatService.currencySymbol}${total.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isDark
                                  ? Colors.lightBlue.shade200
                                  : Colors.blue.shade800,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                      if (_selectedEmployees.isNotEmpty) ...[
                        const Divider(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Per Employee (${_selectedEmployees.length}):',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${FormatService.currencySymbol}${empShare.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? Colors.greenAccent.shade200
                                    : Colors.green.shade800,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Assign Employees (${_selectedEmployees.length}/${widget.employees.length})',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Text(
                            ' *',
                            style: TextStyle(
                              color: Color(0xFFC62828),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: filteredEmployees.isEmpty
                          ? null
                          : () {
                              setState(() {
                                if (allFilteredSelected) {
                                  final filteredIds = filteredEmployees
                                      .map((e) => (e as Map)['id'])
                                      .toSet();
                                  _selectedEmployees.removeWhere(
                                    (e) => filteredIds.contains(e['id']),
                                  );
                                } else {
                                  for (final raw in filteredEmployees) {
                                    final emp = Map<String, dynamic>.from(
                                      raw as Map,
                                    );
                                    if (!_isEmployeeSelected(emp['id'])) {
                                      _selectedEmployees.add(emp);
                                    }
                                  }
                                }
                              });
                            },
                      child: Text(
                        allFilteredSelected ? 'Clear All' : 'Select All',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: ['ALL', ...EmployeeTypeHelper.options].map((et) {
                      final isSel = et == _empTypeFilter;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(et == 'ALL' ? 'All' : EmployeeTypeHelper.shortLabel(et)),
                          selected: isSel,
                          visualDensity: VisualDensity.compact,
                          labelStyle: TextStyle(fontSize: 11, fontWeight: isSel ? FontWeight.bold : FontWeight.w500),
                          onSelected: (_) => setState(() => _empTypeFilter = et),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('jw_emp_search_field'),
                  controller: _empSearchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search employee...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              _empSearchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                FormField<int>(
                  key: ValueKey('jw_emp_sel_${_selectedEmployees.length}'),
                  initialValue: _selectedEmployees.length,
                  validator: (_) => _selectedEmployees.isEmpty
                      ? 'Please select at least one employee'
                      : null,
                  builder: (empFieldState) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: listHeight,
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: empFieldState.hasError
                                ? const Color(0xFFC62828)
                                : (isDark
                                    ? Colors.grey.shade700
                                    : Colors.grey.shade300),
                            width: empFieldState.hasError ? 1.5 : 1,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        ),
                  child: filteredEmployees.isEmpty
                      ? const Center(
                          child: Text(
                            'No matching employees found.',
                            style: TextStyle(color: Colors.grey, fontSize: 13),
                          ),
                        )
                      : Scrollbar(
                          controller: _empScrollCtrl,
                          thumbVisibility: true,
                          child: ListView.separated(
                            key: const Key('jw_assign_employee_list'),
                            controller: _empScrollCtrl,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: filteredEmployees.length,
                            separatorBuilder: (_, __) => Divider(
                              height: 1,
                              color: isDark
                                  ? Colors.grey.shade800
                                  : Colors.grey.shade200,
                            ),
                            itemBuilder: (context, idx) {
                              final emp = Map<String, dynamic>.from(
                                filteredEmployees[idx] as Map,
                              );
                              final isSelected = _isEmployeeSelected(emp['id']);
                              final name =
                                  (emp['name'] ?? '').toString().trim();
                              final designation =
                                  (emp['designation'] ?? '').toString().trim();
                              return Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  onTap: () => _toggleEmployee(emp, !isSelected),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 42,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: Checkbox(
                                              value: isSelected,
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onChanged: (checked) =>
                                                  _toggleEmployee(
                                                emp,
                                                checked == true,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        name,
                                                        maxLines: 1,
                                                        overflow:
                                                            TextOverflow.ellipsis,
                                                        textAlign: TextAlign.left,
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 13.5,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: EmployeeTypeHelper.badgeColor(
                                                          EmployeeTypeHelper.normalize(emp['employee_type']),
                                                          isDark: isDark,
                                                        ),
                                                        borderRadius: BorderRadius.circular(5),
                                                      ),
                                                      child: Text(
                                                        EmployeeTypeHelper.shortLabel(emp['employee_type']),
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight: FontWeight.w600,
                                                          color: EmployeeTypeHelper.textColor(
                                                            EmployeeTypeHelper.normalize(emp['employee_type']),
                                                            isDark: isDark,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                if (designation.isNotEmpty)
                                                  Text(
                                                    designation,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.left,
                                                    style: TextStyle(
                                                      fontSize: 11.5,
                                                      color: isDark
                                                          ? Colors.grey.shade400
                                                          : Colors
                                                              .grey.shade700,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (isSelected && empShare > 0) ...[
                                            const SizedBox(width: 8),
                                            Text(
                                              '${FormatService.currencySymbol}${empShare.toStringAsFixed(2)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: isDark
                                                    ? Colors.greenAccent.shade200
                                                    : Colors.green.shade800,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
                if (empFieldState.hasError)
                  Padding(
                    padding: const EdgeInsets.only(left: 12, top: 6),
                    child: Text(
                      empFieldState.errorText!,
                      style: const TextStyle(color: Color(0xFFC62828), fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
              ],
            ),
            ),
              ],
            ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('jw_save_btn'),
          onPressed: () async {
            if (!await _coordinator.validateAndFocus()) return;
            if (!mounted) return;
            if (_selectedJobType.isEmpty || price <= 0 || qty <= 0 || _selectedEmployees.isEmpty) {
              return;
            }

            Navigator.pop(context);
            await widget.onSave({
              'jobType': _selectedJobType,
              'pricePerUnit': price,
              'quantity': qty,
              'date': FormatService.toIsoDate(_dateCtrl.text),
              'selectedEmployees': List<Map<String, dynamic>>.from(
                _selectedEmployees,
              ),
              'remarks': _remarksCtrl.text.trim(),
            });
          },
          child: const Text('Save Job Work'),
        ),
      ],
    );
  }
}
