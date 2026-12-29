import 'package:flutter/material.dart';

/// Represents a grouped subset of active non-Company employees sorted by
/// Employee Type and Employee Category (Wage Type).
class EmployeeCategoryTypeGroup {
  final String employeeType;
  final String category;
  final List<dynamic> employees;

  const EmployeeCategoryTypeGroup({
    required this.employeeType,
    required this.category,
    required this.employees,
  });

  String get groupKey => '${employeeType}__$category';
  String get title => '$employeeType • $category (${employees.length})';
}

/// Partitioned result shared across Employees and Attendance screens so both
/// follow identical grouping, default visibility, inactive separation, and filtering.
class PartitionedEmployeeGroups {
  final List<dynamic> companyActive;
  final List<EmployeeCategoryTypeGroup> otherActiveGroups;
  final List<dynamic> inactive;

  const PartitionedEmployeeGroups({
    required this.companyActive,
    required this.otherActiveGroups,
    required this.inactive,
  });

  bool get isAllEmpty =>
      companyActive.isEmpty && otherActiveGroups.isEmpty && inactive.isEmpty;

  int get totalCount =>
      companyActive.length +
      otherActiveGroups.fold<int>(0, (s, g) => s + g.employees.length) +
      inactive.length;
}

/// Canonical Employee Type & Category helpers reused consistently across
/// Employees, Attendance, Job Work, Payroll, Daily Ledger, and Reports.
class EmployeeTypeHelper {
  static const String companyEmployee = 'Company Employee';
  static const String externalEmployee = 'External Employee';
  static const String internTrainee = 'Intern / Trainee';
  static const String temporarySeasonal = 'Temporary / Seasonal';
  static const String consultant = 'Consultant';

  static const List<String> options = <String>[
    companyEmployee,
    externalEmployee,
    internTrainee,
    temporarySeasonal,
    consultant,
  ];

  static final List<String> _configuredLookupOptions = <String>[];

  static void syncOptionsFromLookupValues(List<dynamic> rawValues) {
    final seen = <String>{};
    final next = <String>[];
    for (final item in rawValues) {
      final rawName = item is Map ? (item['name'] ?? item['value'] ?? '') : item;
      final normalized = normalize(rawName);
      if (normalized.isNotEmpty && seen.add(normalized.toLowerCase())) {
        next.add(normalized);
      }
    }
    _configuredLookupOptions
      ..clear()
      ..addAll(next);
  }

  static List<String> allOptions({Iterable<dynamic> extra = const []}) {
    final seen = <String>{};
    final result = <String>[];
    void addOpt(dynamic raw) {
      final t = normalize(raw);
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        result.add(t);
      }
    }
    for (final o in options) {
      addOpt(o);
    }
    for (final o in _configuredLookupOptions) {
      addOpt(o);
    }
    for (final o in extra) {
      final rawStr = (o ?? '').toString().trim();
      if (rawStr.isNotEmpty) addOpt(rawStr);
    }
    return result;
  }

  static const List<String> defaultCategories = <String>[
    'Monthly',
    'Weekly',
    'Daily',
    'Hourly',
  ];

  static String normalize(dynamic raw) {
    final val = (raw ?? '').toString().trim();
    if (val.isEmpty) return companyEmployee;
    switch (val.toLowerCase()) {
      case 'company employee':
      case 'company':
      case 'internal':
      case 'internal payroll staff':
        return companyEmployee;
      case 'external employee':
      case 'external':
      case 'contractor':
      case 'freelancer':
      case 'agency':
      case 'vendor worker':
        return externalEmployee;
      case 'intern / trainee':
      case 'intern':
      case 'trainee':
        return internTrainee;
      case 'temporary / seasonal':
      case 'temporary':
      case 'seasonal':
        return temporarySeasonal;
      case 'consultant':
        return consultant;
      default:
        return val;
    }
  }

  static String normalizeCategory(dynamic raw) {
    final val = (raw ?? '').toString().trim();
    if (val.isEmpty) return 'Daily';
    switch (val.toLowerCase()) {
      case 'monthly':
        return 'Monthly';
      case 'weekly':
        return 'Weekly';
      case 'daily':
        return 'Daily';
      case 'hourly':
        return 'Hourly';
      default:
        return val;
    }
  }

  static bool isActive(dynamic emp) {
    if (emp is! Map) return true;
    final v = emp['is_active'];
    if (v == null) return true;
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = v.toString().trim().toLowerCase();
    return s != 'false' && s != '0' && s != 'inactive';
  }

  static List<String> categoryOptions(List<dynamic> employees, {List<String> configured = const []}) {
    final seen = <String>{'all'};
    final result = <String>['ALL'];
    for (final c in defaultCategories) {
      if (seen.add(c.toLowerCase())) result.add(c);
    }
    for (final c in configured) {
      final t = c.trim();
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        result.add(t);
      }
    }
    for (final emp in employees) {
      if (emp is! Map) continue;
      final t = normalizeCategory(emp['wage_type']);
      if (seen.add(t.toLowerCase())) {
        result.add(t);
      }
    }
    return result;
  }

  static List<String> employeeTypeOptions(
    List<dynamic> employees, {
    List<String> configured = const [],
  }) {
    final seen = <String>{'all'};
    final result = <String>['ALL'];
    final baseTypes = configured.isNotEmpty ? configured : options;
    for (final et in baseTypes) {
      final t = et.trim();
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        result.add(t);
      }
    }
    for (final emp in employees) {
      if (emp is! Map) continue;
      final et = normalize(emp['employee_type']);
      if (seen.add(et.toLowerCase())) {
        result.add(et);
      }
    }
    return result;
  }

  /// Resolves selectable Employee Type dropdown values from centralized configuration,
  /// preserving canonical defaults when unconfigured and keeping any legacy [currentValue].
  static List<String> assignableOptions({
    List<String> configured = const [],
    String? currentValue,
  }) {
    final seen = <String>{};
    final result = <String>[];
    final baseTypes = configured.isNotEmpty ? configured : options;
    for (final et in baseTypes) {
      final t = et.trim();
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        result.add(t);
      }
    }
    final cur = (currentValue ?? '').trim();
    if (cur.isNotEmpty && seen.add(cur.toLowerCase())) {
      result.add(cur);
    }
    return result;
  }

  static bool matchesFilters(
    dynamic emp, {
    required String selectedCategory,
    required String selectedEmployeeType,
    String searchQuery = '',
  }) {
    if (emp is! Map) return false;
    final cat = normalizeCategory(emp['wage_type']);
    if (selectedCategory != 'ALL' && cat.toLowerCase() != selectedCategory.toLowerCase()) {
      return false;
    }
    final empType = normalize(emp['employee_type']);
    if (selectedEmployeeType != 'ALL' && empType.toLowerCase() != selectedEmployeeType.toLowerCase()) {
      return false;
    }
    final q = searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      final name = (emp['name'] ?? '').toString().toLowerCase();
      final desig = (emp['designation'] ?? '').toString().toLowerCase();
      final phone = (emp['phone'] ?? '').toString().toLowerCase();
      if (!name.contains(q) &&
          !desig.contains(q) &&
          !phone.contains(q) &&
          !empType.toLowerCase().contains(q) &&
          !cat.toLowerCase().contains(q)) {
        return false;
      }
    }
    return true;
  }

  /// Splits matching employees into:
  /// - [companyActive]: Active Company Employees (main default list)
  /// - [otherActiveGroups]: Active non-Company employees grouped by Employee Type & Employee Category
  /// - [inactive]: Matching Inactive Employees in a separate section
  static PartitionedEmployeeGroups partitionAndGroup(
    List<dynamic> employees, {
    required String selectedCategory,
    required String selectedEmployeeType,
    String searchQuery = '',
    List<String> configuredOrder = const [],
  }) {
    final List<dynamic> companyActive = [];
    final List<dynamic> inactive = [];
    final Map<String, EmployeeCategoryTypeGroup> groupMap = {};

    for (final emp in employees) {
      if (!matchesFilters(
        emp,
        selectedCategory: selectedCategory,
        selectedEmployeeType: selectedEmployeeType,
        searchQuery: searchQuery,
      )) {
        continue;
      }
      if (!isActive(emp)) {
        inactive.add(emp);
        continue;
      }
      final et = normalize(emp['employee_type']);
      if (et == companyEmployee) {
        companyActive.add(emp);
      } else {
        final cat = normalizeCategory(emp['wage_type']);
        final key = '${et}__$cat';
        final existing = groupMap[key];
        if (existing == null) {
          groupMap[key] = EmployeeCategoryTypeGroup(
            employeeType: et,
            category: cat,
            employees: [emp],
          );
        } else {
          existing.employees.add(emp);
        }
      }
    }

    int typeRank(String et) {
      if (configuredOrder.isNotEmpty) {
        final cfgIdx = configuredOrder.indexWhere((o) => o.trim().toLowerCase() == et.toLowerCase());
        if (cfgIdx >= 0) return cfgIdx;
      }
      final idx = options.indexWhere((o) => o.toLowerCase() == et.toLowerCase());
      return idx >= 0 ? (configuredOrder.length + idx) : 9999;
    }

    int catRank(String cat) {
      final idx = defaultCategories.indexWhere((c) => c.toLowerCase() == cat.toLowerCase());
      return idx >= 0 ? idx : 99;
    }

    final sortedGroups = groupMap.values.toList()
      ..sort((a, b) {
        final tr = typeRank(a.employeeType).compareTo(typeRank(b.employeeType));
        if (tr != 0) return tr;
        final etAlpha = a.employeeType.toLowerCase().compareTo(b.employeeType.toLowerCase());
        if (etAlpha != 0) return etAlpha;
        final cr = catRank(a.category).compareTo(catRank(b.category));
        if (cr != 0) return cr;
        return a.category.compareTo(b.category);
      });

    return PartitionedEmployeeGroups(
      companyActive: companyActive,
      otherActiveGroups: sortedGroups,
      inactive: inactive,
    );
  }

  static String shortLabel(dynamic raw) {
    final t = normalize(raw);
    switch (t) {
      case companyEmployee:
        return 'Company';
      case externalEmployee:
        return 'External';
      case internTrainee:
        return 'Intern';
      case temporarySeasonal:
        return 'Temporary';
      case consultant:
        return 'Consultant';
      default:
        return t;
    }
  }

  static String subtitleHint(String type) {
    switch (normalize(type)) {
      case companyEmployee:
        return 'Internal payroll staff';
      case externalEmployee:
        return 'Contractor, freelancer, agency / vendor worker';
      case internTrainee:
        return 'Intern or trainee on training/stipend';
      case temporarySeasonal:
        return 'Temporary or seasonal workforce';
      case consultant:
        return 'External advisory / specialist consultant';
      default:
        return '';
    }
  }

  static Color badgeColor(String type, {bool isDark = false}) {
    switch (normalize(type)) {
      case companyEmployee:
        return isDark ? Colors.indigo.shade900.withValues(alpha: 0.45) : Colors.indigo.shade50;
      case externalEmployee:
        return isDark ? Colors.deepPurple.shade900.withValues(alpha: 0.45) : Colors.deepPurple.shade50;
      case internTrainee:
        return isDark ? Colors.amber.shade900.withValues(alpha: 0.45) : Colors.amber.shade50;
      case temporarySeasonal:
        return isDark ? Colors.brown.shade900.withValues(alpha: 0.45) : Colors.brown.shade50;
      case consultant:
        return isDark ? Colors.cyan.shade900.withValues(alpha: 0.45) : Colors.cyan.shade50;
      default:
        return isDark ? Colors.blueGrey.shade800 : Colors.blueGrey.shade50;
    }
  }

  static Color textColor(String type, {bool isDark = false}) {
    switch (normalize(type)) {
      case companyEmployee:
        return isDark ? Colors.indigo.shade200 : Colors.indigo.shade800;
      case externalEmployee:
        return isDark ? Colors.deepPurple.shade200 : Colors.deepPurple.shade800;
      case internTrainee:
        return isDark ? Colors.amber.shade200 : Colors.amber.shade900;
      case temporarySeasonal:
        return isDark ? Colors.brown.shade200 : Colors.brown.shade800;
      case consultant:
        return isDark ? Colors.cyan.shade200 : Colors.cyan.shade800;
      default:
        return isDark ? Colors.blueGrey.shade200 : Colors.blueGrey.shade800;
    }
  }
}
