import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../providers/company_provider.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/request_edit_delete_dialog.dart';

class AttendanceViewScreen extends StatefulWidget {
  const AttendanceViewScreen({Key? key}) : super(key: key);

  @override
  _AttendanceViewScreenState createState() => _AttendanceViewScreenState();
}

class _AttendanceViewScreenState extends State<AttendanceViewScreen> {
  final ApiService api = ApiService();
  bool _isLoading = true;
  List<dynamic> _attendanceRecords = [];
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchAttendance();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchAttendance() async {
    setState(() => _isLoading = true);
    final records = await api.getAllAttendance();
    if (!mounted) return;
    setState(() {
      _attendanceRecords = records;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _attendanceRecords
        : _attendanceRecords.where((r) {
            return (r['date'] ?? '').toString().toLowerCase().contains(q) ||
                (r['employee_name'] ?? '').toString().toLowerCase().contains(q) ||
                (r['status'] ?? '').toString().toLowerCase().contains(q) ||
                (r['notes'] ?? '').toString().toLowerCase().contains(q);
          }).toList();

    return CustomScaffold(
      title: 'All Attendance Records',
      onRefresh: _fetchAttendance,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          onPressed: _fetchAttendance,
        )
      ],
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search date, employee, status or notes...',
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
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (v) => setState(() => _searchQuery = v),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(child: Text('No attendance records found.'))
                      : Scrollbar(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: DataTable(
                      headingRowColor: WidgetStateProperty.resolveWith(
                          (states) => Theme.of(context).primaryColor.withValues(alpha: 0.1)),
                      columns: const [
                        DataColumn(label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Employee', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Net Hours', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Notes', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                      ],
                      rows: filtered.map((record) {
                        return DataRow(
                          cells: [
                            DataCell(Text(record['date'] ?? '')),
                            DataCell(Text(record['employee_name'] ?? '')),
                            DataCell(Text(record['status'] ?? '')),
                            DataCell(Builder(
                              builder: (_) {
                                final hrsMap = CalculationService.calculateAttendanceWorkingHours(
                                  status: record['status']?.toString(),
                                  hoursWorked: record['hours_worked'],
                                  permissionHours: record['permission_hours'],
                                  permissionStatus: record['permission_status'],
                                  checkIn: record['check_in'] ?? record['check_in_time'],
                                  checkOut: record['check_out'] ?? record['check_out_time'],
                                );
                                final netStr = CalculationService.formatWorkingHoursMinutes(hrsMap['net_hours'] ?? 0.0);
                                final permH = hrsMap['permission_hours'] ?? 0.0;
                                final totalStr = CalculationService.formatWorkingHoursMinutes(hrsMap['total_hours'] ?? 0.0);
                                return Text(
                                  permH > 0
                                      ? '$netStr (Total: $totalStr, Perm: ${CalculationService.formatWorkingHoursMinutes(permH)})'
                                      : netStr,
                                );
                              },
                            )),
                            DataCell(Text(record['notes'] ?? '')),
                            DataCell(() {
                              final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
                              final canEdit = companyProvider.hasPermission('hr.attendance', 'mark') ||
                                  companyProvider.hasPermission('hr.attendance', 'edit') ||
                                  companyProvider.hasPermission('hr', 'edit') ||
                                  companyProvider.hasPermission('hr', 'manage');
                              final canDelete = companyProvider.hasPermission('hr.attendance', 'delete') ||
                                  companyProvider.hasPermission('hr', 'delete') ||
                                  companyProvider.hasPermission('hr', 'manage');

                              final isVerified = record['is_verified'] == true || record['is_verified'] == 1 || record['is_locked'] == true;
                              final isRejected = record['is_rejected'] == true || record['is_rejected'] == 1;

                              // Verified Record: Only show Request Edit/Delete according to actual permission
                              if (isVerified) {
                                if (!canEdit && !canDelete) {
                                  return const SizedBox.shrink();
                                }
                                return PopupMenuButton<String>(
                                  icon: const Icon(Icons.more_vert, size: 20, color: Colors.grey),
                                  tooltip: 'Record Actions',
                                  onSelected: (val) {
                                    final recId = int.tryParse(record['id']?.toString() ?? '') ?? 0;
                                    if (val == 'request_edit') {
                                      showRequestEditDeleteDialog(
                                        context: context,
                                        targetTable: 'attendances',
                                        targetRecordId: recId,
                                        requestType: 'EDIT',
                                        onSubmitted: _fetchAttendance,
                                      );
                                    } else if (val == 'request_delete') {
                                      showRequestEditDeleteDialog(
                                        context: context,
                                        targetTable: 'attendances',
                                        targetRecordId: recId,
                                        requestType: 'DELETE',
                                        onSubmitted: _fetchAttendance,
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
                              }

                              // Rejected or Draft record: direct edit / delete per permissions without unlock request
                              if (!canEdit && !canDelete) {
                                return const SizedBox.shrink();
                              }

                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isRejected)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      margin: const EdgeInsets.only(right: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.red.shade50,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(color: Colors.red.shade200),
                                      ),
                                      child: const Text('REJECTED', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold)),
                                    ),
                                  if (canEdit)
                                    IconButton(
                                      icon: Icon(Icons.edit, size: 18, color: isRejected ? Colors.orange : Colors.grey),
                                      tooltip: isRejected ? 'Edit Rejected Attendance' : 'Edit Attendance',
                                      onPressed: () {
                                        // Edit attendance logic
                                      },
                                    ),
                                ],
                              );
                            }()),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
    );
  }
}
