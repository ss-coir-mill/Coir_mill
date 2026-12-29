import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../utils/employee_type_helper.dart';
import '../widgets/remark_display.dart';

class EmployeeReportTab extends StatefulWidget {
  final Map<String, dynamic> employee;
  final void Function(Map<String, dynamic> payroll)? onOpenPayroll;

  const EmployeeReportTab({
    super.key,
    required this.employee,
    this.onOpenPayroll,
  });

  @override
  State<EmployeeReportTab> createState() => _EmployeeReportTabState();
}

class _EmployeeReportTabState extends State<EmployeeReportTab> {
  String _preset = 'All Time';
  String? _fromDate;
  String? _toDate;
  bool _isLoading = true;
  bool _isExportingPdf = false;
  String? _error;
  Map<String, dynamic>? _report;
  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _loadReport();
    _syncListener = () {
      if (mounted && !_isLoading) {
        _loadReport();
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  int get _empId =>
      int.tryParse(widget.employee['id'].toString()) ??
      widget.employee['id'] as int;

  String _fmtDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  void _applyPreset(String preset) {
    final now = DateTime.now();
    String? from;
    String? to;

    switch (preset) {
      case 'Today':
        from = _fmtDate(now);
        to = _fmtDate(now);
        break;
      case 'This Month':
        from = _fmtDate(DateTime(now.year, now.month, 1));
        to = _fmtDate(DateTime(now.year, now.month + 1, 0));
        break;
      case 'Last Month':
        final firstLast = DateTime(now.year, now.month - 1, 1);
        final lastLast = DateTime(now.year, now.month, 0);
        from = _fmtDate(firstLast);
        to = _fmtDate(lastLast);
        break;
      case 'Quarterly':
        final qStartMonth = ((now.month - 1) ~/ 3) * 3 + 1;
        from = _fmtDate(DateTime(now.year, qStartMonth, 1));
        to = _fmtDate(DateTime(now.year, qStartMonth + 3, 0));
        break;
      case 'Yearly':
        from = _fmtDate(DateTime(now.year, 1, 1));
        to = _fmtDate(DateTime(now.year, 12, 31));
        break;
      case 'All Time':
      default:
        from = null;
        to = null;
        break;
    }

    setState(() {
      _preset = preset;
      _fromDate = from;
      _toDate = to;
    });
    _loadReport();
  }

  Future<void> _pickCustomDate({required bool isFrom}) async {
    final baseStr = isFrom ? _fromDate : _toDate;
    final initial = DateTime.tryParse(baseStr ?? '') ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _preset = 'Custom';
      if (isFrom) {
        _fromDate = _fmtDate(picked);
        if (_toDate != null && _toDate!.compareTo(_fromDate!) < 0) {
          _toDate = _fromDate;
        }
      } else {
        _toDate = _fmtDate(picked);
        if (_fromDate != null && _fromDate!.compareTo(_toDate!) > 0) {
          _fromDate = _toDate;
        }
      }
    });
    _loadReport();
  }

  Future<void> _loadReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final data = await api.getEmployeeFullReport(
        _empId,
        fromDate: _fromDate,
        toDate: _toDate,
      );
      if (!mounted) return;
      setState(() {
        _report = data;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  double _numVal(dynamic v) => (v as num?)?.toDouble() ?? double.tryParse('$v') ?? 0.0;
  int _intVal(dynamic v) => (v as num?)?.toInt() ?? int.tryParse('$v') ?? 0;

  String _rs(dynamic v) => '${FormatService.currencySymbol}${_numVal(v).toStringAsFixed(2)}';
  String _pdfRs(dynamic v) => '${FormatService.pdfCurrencySymbol} ${_numVal(v).toStringAsFixed(2)}';

  List<Map<String, dynamic>> _listOfMaps(String key) {
    final raw = _report?[key];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> _exportPdfReport() async {
    if (_report == null || _isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      final emp = Map<String, dynamic>.from((_report!['employee'] as Map?) ?? widget.employee);
      final sum = Map<String, dynamic>.from((_report!['summary'] as Map?) ?? {});
      final attendances = _listOfMaps('attendances');
      final salaryWages = _listOfMaps('salary_wages');
      final advances = _listOfMaps('advances');
      final jobWorks = _listOfMaps('job_works');
      final payrolls = _listOfMaps('payrolls');

      final periodLabel = (_fromDate == null && _toDate == null)
          ? 'All Time'
          : '${_fromDate ?? '...'} to ${_toDate ?? '...'}';

      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (ctx) => [
            pw.Header(
              level: 0,
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'EMPLOYEE COMPREHENSIVE REPORT',
                        style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                      ),
                      pw.Text(
                        '${emp['name'] ?? ''} (${emp['designation'] ?? 'Staff'}) • ${EmployeeTypeHelper.normalize(emp['employee_type'])} • ${emp['wage_type'] ?? ''}',
                        style: const pw.TextStyle(fontSize: 11),
                      ),
                    ],
                  ),
                  pw.Text(
                    'Period: $periodLabel',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Text('1. Overview Summary', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headers: const ['Metric', 'Value', 'Metric', 'Value'],
              data: [
                [
                  'Present / Half / Absent',
                  '${_intVal(sum['present_days'])} / ${_intVal(sum['half_days'])} / ${_intVal(sum['absent_days'])}',
                  'Hours / Permission Hrs',
                  '${_numVal(sum['total_hours_worked']).toStringAsFixed(1)}h / ${_numVal(sum['total_permission_hours']).toStringAsFixed(1)}h',
                ],
                [
                  'Attendance Salary Total',
                  _pdfRs(sum['total_attendance_salary']),
                  'Salary / Wage Records',
                  '${_intVal(sum['salary_wages_count'])} (${_pdfRs(sum['salary_wages_total'])})',
                ],
                [
                  'Job Work Entries / Share',
                  '${_intVal(sum['job_work_count'])} (${_pdfRs(sum['job_work_total'])})',
                  'Current Advance Balance',
                  _numVal(sum['opening_advance_balance']) != 0
                      ? '${_pdfRs(sum['current_advance_balance'])} (Op: ${_pdfRs(sum['opening_advance_balance'])})'
                      : _pdfRs(sum['current_advance_balance']),
                ],
                [
                  'Payroll Gross / Net',
                  '${_pdfRs(sum['payroll_gross_salary'])} / ${_pdfRs(sum['payroll_net_salary'])}',
                  'Payroll Paid / Balance Due',
                  '${_pdfRs(sum['payroll_paid_amount'])} / ${_pdfRs(sum['payroll_balance_due'])}',
                ],
              ],
            ),
            if (attendances.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('2. Attendance Log (${attendances.length})', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['Date', 'Status', 'Worked Hrs', 'Perm Hrs', 'Net Hrs', 'Perm Reason', 'Day Salary', 'Deduction', 'Final Payable', 'Holiday Pay'],
                data: attendances
                    .map((a) {
                      final payable = a['final_payable_salary'] ?? a['calculated_daily_salary'];
                      final beforePerm = a['daily_salary_before_permission'] ?? a['calculated_daily_salary'];
                      final appDed = a['applicable_deduction'] ?? a['permission_deduction'];
                      final permSt = (a['permission_status'] ?? '').toString().trim();
                      final hrsMap = CalculationService.calculateAttendanceWorkingHours(
                        status: a['status']?.toString(),
                        hoursWorked: a['hours_worked'],
                        permissionHours: a['permission_hours'],
                        permissionStatus: a['permission_status'],
                      );
                      final phVal = _numVal(a['permission_hours']);
                      return [
                        '${a['date'] ?? ''}',
                        '${a['status'] ?? ''}',
                        CalculationService.formatWorkingHoursMinutes(hrsMap['total_hours'] ?? 0.0),
                        phVal > 0 ? '${phVal.toStringAsFixed(1)}h${permSt.isNotEmpty ? ' ($permSt)' : ''}' : '0.0',
                        CalculationService.formatWorkingHoursMinutes(hrsMap['net_hours'] ?? 0.0),
                        '${a['permission_reason'] ?? '-'}',
                        _pdfRs(beforePerm),
                        _pdfRs(appDed),
                        _pdfRs(payable),
                        _pdfRs(a['holiday_additional_pay']),
                      ];
                    })
                    .toList(),
              ),
            ],
            if (advances.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('3. Salary Advances & Deductions (${advances.length})', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['Date', 'Type', 'Account / Source', 'Payroll #', 'Remark', 'Amount'],
                data: advances
                    .map((a) => [
                          '${a['date'] ?? ''}',
                          '${a['type'] ?? ''}',
                          '${a['payment_account'] ?? ''}',
                          a['payroll_id'] != null ? '#${a['payroll_id']}' : '-',
                          splitRemarks(a['remarks']).join('; '),
                          _pdfRs(a['amount']),
                        ])
                    .toList(),
              ),
            ],
            if (jobWorks.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('4. Job Work Entries (${jobWorks.length})', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['Date', 'Job Work Type', 'Qty x Rate', 'Workers', 'Remark', 'Employee Share'],
                data: jobWorks
                    .map((j) => [
                          '${j['date'] ?? ''}',
                          '${j['job_type'] ?? ''}',
                          '${_numVal(j['quantity']).toStringAsFixed(1)} x ${_numVal(j['price_per_unit']).toStringAsFixed(2)}',
                          '${_intVal(j['worker_count'])}',
                          (j['remarks'] ?? '').toString().trim(),
                          _pdfRs(j['share_per_employee']),
                        ])
                    .toList(),
              ),
            ],
            if (salaryWages.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('5. Salary & Wage Items (${salaryWages.length})', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['Date', 'Description', 'Status', 'Amount'],
                data: salaryWages
                    .map((w) => [
                          '${w['date'] ?? ''}',
                          '${w['description'] ?? ''}',
                          w['is_paid'] == true ? 'Settled' : 'Open',
                          _pdfRs(w['amount']),
                        ])
                    .toList(),
              ),
            ],
            if (payrolls.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('6. Payrolls (${payrolls.length})', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: const ['ID', 'Period', 'Gross', 'Adv Ded', 'Perm Ded', 'Net', 'Paid', 'Due', 'Status'],
                data: payrolls
                    .map((p) => [
                          '#${p['id']}',
                          '${p['from_date']} to ${p['to_date']}',
                          _pdfRs(p['gross_salary']),
                          _pdfRs(p['advance_deduction']),
                          _pdfRs(p['permission_deduction']),
                          _pdfRs(p['net_salary']),
                          _pdfRs(p['paid_amount']),
                          _pdfRs(p['balance']),
                          '${p['status'] ?? ''}',
                        ])
                    .toList(),
              ),
            ],
          ],
        ),
      );

      final safeName = (emp['name'] ?? 'Employee')
          .toString()
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      await Printing.sharePdf(
        bytes: await doc.save(),
        filename: 'Employee_Report_${safeName}_${_empId}.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF export failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
    }
  }

  Widget _kpiCard(String title, String value, String subtitle, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionTile({
    required String title,
    required IconData icon,
    required Color color,
    required int count,
    required String trailingTotal,
    required List<Widget> children,
    bool initiallyExpanded = true,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        leading: Icon(icon, color: color),
        title: Text(
          '$title ($count)',
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        trailing: Text(
          trailingTotal,
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: color),
        ),
        children: children.isEmpty
            ? [
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('No records found for selected period.', style: TextStyle(color: Colors.grey)),
                ),
              ]
            : children,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reportEmp = (_report?['employee'] as Map?) ?? widget.employee;
    final empTypeLabel = EmployeeTypeHelper.normalize(reportEmp['employee_type']);
    final sum = Map<String, dynamic>.from((_report?['summary'] as Map?) ?? {});
    final attendances = _listOfMaps('attendances');
    final salaryWages = _listOfMaps('salary_wages');
    final advances = _listOfMaps('advances');
    final jobWorks = _listOfMaps('job_works');
    final payrolls = _listOfMaps('payrolls');

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? Theme.of(context).colorScheme.surface
                : Colors.grey.shade50,
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white12
                    : Colors.grey.shade200,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${reportEmp['name'] ?? ''}${(reportEmp['designation'] ?? '').toString().trim().isNotEmpty ? ' • ${reportEmp['designation']}' : ''}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: EmployeeTypeHelper.badgeColor(empTypeLabel, isDark: Theme.of(context).brightness == Brightness.dark),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      empTypeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EmployeeTypeHelper.textColor(empTypeLabel, isDark: Theme.of(context).brightness == Brightness.dark),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final preset in ['All Time', 'Today', 'This Month', 'Last Month', 'Quarterly', 'Yearly'])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(preset, style: const TextStyle(fontSize: 12)),
                          selected: _preset == preset,
                          onSelected: (_) => _applyPreset(preset),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _pickCustomDate(isFrom: true),
                    icon: const Icon(Icons.date_range, size: 16),
                    label: Text(_fromDate != null ? FormatService.formatDate(_fromDate) : 'From Date', style: const TextStyle(fontSize: 12)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _pickCustomDate(isFrom: false),
                    icon: const Icon(Icons.date_range, size: 16),
                    label: Text(_toDate != null ? FormatService.formatDate(_toDate) : 'To Date', style: const TextStyle(fontSize: 12)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Refresh Report',
                    onPressed: _loadReport,
                  ),
                  ElevatedButton.icon(
                    onPressed: (_report == null || _isExportingPdf) ? null : _exportPdfReport,
                    icon: _isExportingPdf
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.picture_as_pdf, size: 16),
                    label: const Text('Download PDF', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: _loadReport, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        GridView.count(
                          crossAxisCount: MediaQuery.sizeOf(context).width > 700 ? 4 : 2,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: (1.55 / MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.5)).clamp(1.0, 1.55),
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          children: [
                            _kpiCard(
                              'Attendance',
                              '${_intVal(sum['present_days'])}P / ${_intVal(sum['half_days'])}H / ${_intVal(sum['absent_days'])}A',
                              '${_numVal(sum['total_hours_worked']).toStringAsFixed(1)}h worked • ${_numVal(sum['total_permission_hours']).toStringAsFixed(1)}h perm',
                              Colors.teal.shade700,
                              Icons.fact_check_outlined,
                            ),
                            _kpiCard(
                              'Salary & Wages',
                              _rs(sum['salary_wages_total']),
                              'Attendance Calc: ${_rs(sum['total_attendance_salary'])}',
                              Colors.indigo.shade700,
                              Icons.payments_outlined,
                            ),
                            _kpiCard(
                              'Advance Balance',
                              _rs(sum['current_advance_balance']),
                              '${_numVal(sum['opening_advance_balance']) != 0 || sum['advance_period_name'] != null ? 'Op: ${_rs(sum['opening_advance_balance'])} • ' : ''}Given: ${_rs(sum['period_advance_taken'])} • Ded: ${_rs(sum['period_advance_deducted'])}',
                              _numVal(sum['current_advance_balance']) > 0 ? Colors.orange.shade800 : Colors.green.shade700,
                              Icons.account_balance_wallet_outlined,
                            ),
                            _kpiCard(
                              'Job Work & Payroll',
                              _rs(sum['payroll_net_salary']),
                              'Job Work: ${_rs(sum['job_work_total'])} • Due: ${_rs(sum['payroll_balance_due'])}',
                              Colors.deepPurple.shade700,
                              Icons.receipt_long_outlined,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // 1. Attendance & Permissions
                        _sectionTile(
                          title: 'Attendance & Permissions',
                          icon: Icons.calendar_month,
                          color: Colors.teal.shade700,
                          count: attendances.length,
                          trailingTotal: _rs(sum['total_attendance_salary']),
                          children: attendances.map((a) {
                            final theme = Theme.of(context);
                            final isDark = theme.brightness == Brightness.dark;
                            final st = (a['status'] ?? '').toString();
                            final ph = _numVal(a['permission_hours']);
                            final permDed = _numVal(a['permission_deduction']);
                            final appDed = a['applicable_deduction'] != null
                                ? _numVal(a['applicable_deduction'])
                                : permDed;
                            final permStatus = (a['permission_status'] ?? '').toString().trim();
                            final permReason = (a['permission_reason'] ?? '').toString().trim();
                            final permType = (a['permission_type'] ?? '').toString().trim();
                            final notes = (a['notes'] ?? '').toString().trim();
                            final hol = _numVal(a['holiday_additional_pay']);
                            final grossSal = _numVal(a['calculated_daily_salary']);
                            final beforePermSal = a['daily_salary_before_permission'] != null
                                ? _numVal(a['daily_salary_before_permission'])
                                : grossSal;
                            final netPay = a['final_payable_salary'] != null ? _numVal(a['final_payable_salary']) : grossSal;
                            final hasAdjustment = (beforePermSal - netPay) > 0.01 || appDed > 0.01;
                            final isRejectedPerm = permStatus.toLowerCase() == 'rejected';
                            return ListTile(
                              dense: true,
                              title: Text(
                                '${FormatService.formatDate(a['date'], fallback: '${a['date'] ?? ''}')}  •  $st',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Builder(
                                    builder: (_) {
                                      final hrsMap = CalculationService.calculateAttendanceWorkingHours(
                                        status: st,
                                        hoursWorked: a['hours_worked'],
                                        permissionHours: a['permission_hours'],
                                        permissionStatus: permStatus,
                                      );
                                      final totalFmt = CalculationService.formatWorkingHoursMinutes(hrsMap['total_hours'] ?? 0.0);
                                      final netFmt = CalculationService.formatWorkingHoursMinutes(hrsMap['net_hours'] ?? 0.0);
                                      return Text(
                                        'Net: $netFmt (Total: $totalFmt)'
                                        '${ph > 0 ? ' • Perm: ${ph.toStringAsFixed(1)}h${permStatus.isNotEmpty ? ' [$permStatus]' : ''}${permType.isNotEmpty ? ' ($permType)' : ''}' : ''}'
                                        '${hol > 0 ? ' • Hol Pay: ${_rs(hol)}' : ''}'
                                        '${a['is_closed'] == true ? ' • Locked' : ''}',
                                      );
                                    },
                                  ),
                                  if (ph > 0 || hasAdjustment)
                                    Text(
                                      'Day Salary: ${_rs(beforePermSal)}'
                                      '${appDed > 0 ? ' • Deduction: -${_rs(appDed)}' : (isRejectedPerm ? ' • Deduction: ${_rs(0)} (Rejected)' : '')}'
                                      ' • Final Payable: ${_rs(netPay)}',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                        color: appDed > 0
                                            ? (isDark ? Colors.red.shade300 : Colors.red.shade800)
                                            : (isDark ? Colors.tealAccent.shade200 : Colors.teal.shade800),
                                      ),
                                    ),
                                  if (permReason.isNotEmpty || ph > 0)
                                    Text(
                                      'Permission Reason: ${permReason.isNotEmpty ? permReason : 'Not specified'}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark ? Colors.amber.shade200 : Colors.orange.shade900,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  if (notes.isNotEmpty && notes != permReason)
                                    Text(
                                      'Notes: $notes',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                                      ),
                                    ),
                                ],
                              ),
                              trailing: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _rs(netPay),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: hasAdjustment
                                          ? (isDark ? Colors.tealAccent.shade200 : Colors.indigo.shade900)
                                          : null,
                                    ),
                                  ),
                                  if (beforePermSal > netPay + 0.01)
                                    Text(
                                      'Day: ${_rs(beforePermSal)}',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                                        decoration: TextDecoration.lineThrough,
                                      ),
                                    ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),

                        // 2. Advances & Deductions
                        _sectionTile(
                          title: 'Advances & Deductions',
                          icon: FormatService.currencyIcon,
                          color: Colors.orange.shade800,
                          count: advances.length,
                          trailingTotal: 'Bal: ${_rs(sum['current_advance_balance'])}',
                          children: advances.map((adv) {
                            final isTaken = adv['type'] == 'Advance Given';
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                isTaken ? Icons.arrow_upward : Icons.arrow_downward,
                                color: isTaken ? Colors.red.shade700 : Colors.green.shade700,
                                size: 18,
                              ),
                              title: Text('${adv['type']}  •  ${adv['date']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${adv['payment_account'] ?? ''}'
                                    '${adv['payroll_id'] != null ? ' • Payroll #${adv['payroll_id']}' : ''}',
                                  ),
                                  RemarkDisplayWidget(remarks: adv['remarks'], dense: true),
                                ],
                              ),
                              trailing: Text(
                                _rs(adv['amount']),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isTaken ? Colors.red.shade700 : Colors.green.shade700,
                                ),
                              ),
                            );
                          }).toList(),
                        ),

                        // 3. Job Work Entries
                        _sectionTile(
                          title: 'Job Work',
                          icon: Icons.work_outline,
                          color: Colors.blue.shade800,
                          count: jobWorks.length,
                          trailingTotal: _rs(sum['job_work_total']),
                          children: jobWorks.map((jw) {
                            return ListTile(
                              dense: true,
                              title: Text('${jw['job_type']}  •  ${jw['date']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Qty: ${_numVal(jw['quantity']).toStringAsFixed(1)} @ ${_rs(jw['price_per_unit'])} • Split among ${_intVal(jw['worker_count'])} worker(s)',
                                  ),
                                  RemarkDisplayWidget(remarks: jw['remarks'], dense: true),
                                ],
                              ),
                              trailing: Text(
                                _rs(jw['share_per_employee']),
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue.shade800),
                              ),
                            );
                          }).toList(),
                        ),

                        // 4. Salary & Wage Items
                        _sectionTile(
                          title: 'Salary & Wage Entries',
                          icon: Icons.payments_outlined,
                          color: Colors.indigo.shade700,
                          count: salaryWages.length,
                          trailingTotal: _rs(sum['salary_wages_total']),
                          initiallyExpanded: false,
                          children: salaryWages.map((w) {
                            return ListTile(
                              dense: true,
                              title: Text('${w['description']}', style: const TextStyle(fontWeight: FontWeight.w500)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${w['date']}'
                                    '${w['is_paid'] == true ? ' • Settled' : ' • Open'}'
                                    '${w['payroll_id'] != null ? ' (Payroll #${w['payroll_id']})' : ''}',
                                  ),
                                  RemarkDisplayWidget(remarks: w['remarks'], dense: true),
                                ],
                              ),
                              trailing: Text(_rs(w['amount']), style: const TextStyle(fontWeight: FontWeight.bold)),
                            );
                          }).toList(),
                        ),

                        // 5. Payroll History
                        _sectionTile(
                          title: 'Payroll History',
                          icon: Icons.receipt_long,
                          color: Colors.deepPurple.shade700,
                          count: payrolls.length,
                          trailingTotal: 'Paid: ${_rs(sum['payroll_paid_amount'])}',
                          children: payrolls.map((p) {
                            final due = _numVal(p['balance']);
                            return ListTile(
                              dense: true,
                              onTap: widget.onOpenPayroll != null ? () => widget.onOpenPayroll!(p) : null,
                              title: Text(
                                'Payroll #${p['id']} (${p['from_date']} to ${p['to_date']})',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Gross: ${_rs(p['gross_salary'])} • AdvDed: ${_rs(p['advance_deduction'])} • Net: ${_rs(p['net_salary'])} • Paid: ${_rs(p['paid_amount'])} (${p['status']})',
                                  ),
                                  RemarkDisplayWidget(remarks: p['remarks'], dense: true),
                                ],
                              ),
                              trailing: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    'Due: ${_rs(due)}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12.5,
                                      color: due > 0.01 ? Colors.red.shade700 : Colors.green.shade700,
                                    ),
                                  ),
                                  Text(
                                    (p['payment_account'] ?? '').toString(),
                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
        ),
      ],
    );
  }
}
