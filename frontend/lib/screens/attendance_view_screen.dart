import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/custom_scaffold.dart';

class AttendanceViewScreen extends StatefulWidget {
  const AttendanceViewScreen({Key? key}) : super(key: key);

  @override
  _AttendanceViewScreenState createState() => _AttendanceViewScreenState();
}

class _AttendanceViewScreenState extends State<AttendanceViewScreen> {
  final ApiService api = ApiService();
  bool _isLoading = true;
  List<dynamic> _attendanceRecords = [];

  @override
  void initState() {
    super.initState();
    _fetchAttendance();
  }

  Future<void> _fetchAttendance() async {
    setState(() => _isLoading = true);
    final records = await api.getAllAttendance();
    setState(() {
      _attendanceRecords = records;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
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
          : _attendanceRecords.isEmpty
              ? const Center(child: Text('No attendance records found.'))
              : SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: MaterialStateProperty.resolveWith(
                          (states) => Theme.of(context).primaryColor.withOpacity(0.1)),
                      columns: const [
                        DataColumn(label: Text('Date', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Employee', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Hours', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Notes', style: TextStyle(fontWeight: FontWeight.bold))),
                      ],
                      rows: _attendanceRecords.map((record) {
                        return DataRow(
                          cells: [
                            DataCell(Text(record['date'] ?? '')),
                            DataCell(Text(record['employee_name'] ?? '')),
                            DataCell(Text(record['status'] ?? '')),
                            DataCell(Text(record['hours_worked']?.toString() ?? '')),
                            DataCell(Text(record['notes'] ?? '')),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
    );
  }
}
