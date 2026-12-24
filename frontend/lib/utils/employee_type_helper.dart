import 'package:flutter/material.dart';

/// Canonical Employee Type values & presentation helpers reused across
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
