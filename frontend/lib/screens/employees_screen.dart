import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/governance_badge.dart';
import '../services/governance_service.dart';
import '../widgets/request_edit_delete_dialog.dart';

String getWageRateUnit(String wageType) {
  switch (wageType) {
    case 'Hourly':
      return '/ Hour';
    case 'Daily':
      return '/ Day';
    case 'Monthly':
      return '/ Month';
    default:
      return '';
  }
}

String formatWageRate(String? type, dynamic rate) {
  final double r = (rate as num?)?.toDouble() ?? 0.0;
  final String formattedRate = r == r.roundToDouble()
      ? r.toInt().toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]},',
        )
      : r.toStringAsFixed(2);
  final String unit = getWageRateUnit(type ?? '');
  return '₹$formattedRate $unit'.trim();
}

class EmployeesTab extends StatefulWidget {
  const EmployeesTab({super.key});

  @override
  State<EmployeesTab> createState() => _EmployeesTabState();
}

class _EmployeesTabState extends State<EmployeesTab> {
  final GovernanceService _governanceService = GovernanceService(ApiService());
  bool _isVerificationEnabled = false;
  bool _canCurrentUserVerify = false;

  bool _isTrue(dynamic val) => val == true || val == 1 || val == '1' || val == 'true';
  List<dynamic> _employees = [];
  bool _isLoading = true;
  VoidCallback? _syncListener;

  Future<void> _rejectSingleEmployee(dynamic empId) async {
    final id = int.tryParse(empId.toString());
    if (id == null) return;
    final reason = await showGovernanceRejectDialog(
      context: context,
      entityType: 'employee',
      entityId: id,
      recordTitle: 'Employee #$id',
    );
    if (reason == null || !mounted) return;
    try {
      await _governanceService.rejectRecord('employee', id, reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Employee #$id rejected successfully.'),
            backgroundColor: Colors.orange.shade700,
          ),
        );
      }
      _loadEmployees();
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

  Future<void> _verifySingleEmployee(dynamic empId) async {
    final id = int.tryParse(empId.toString());
    if (id == null) return;
    try {
      await _governanceService.verifyRecord('employee', id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Employee #$id verified & sealed successfully!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadEmployees();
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

  Future<void> _verifyAllEmployees() async {
    final unverifiedIds = _employees
        .where((e) => !_isTrue(e['is_verified']) && !_isTrue(e['is_locked']))
        .map((e) => int.tryParse(e['id'].toString()))
        .whereType<int>()
        .toList();

    if (unverifiedIds.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('All employee records are already verified & sealed!'),
          ),
        );
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify All Employees'),
        content: Text(
          'Are you sure you want to verify and seal ${unverifiedIds.length} employee records? '
          'Once sealed, they will be locked for lower-level users.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
            child: Text('Verify ${unverifiedIds.length} Employees'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final res = await _governanceService.verifyBulk(
        entityType: 'employee',
        entityIds: unverifiedIds,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk verification complete: ${res['verified_count'] ?? unverifiedIds.length} employees sealed!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadEmployees();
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

  @override
  void initState() {
    super.initState();
    _loadEmployees(initial: true);

    _syncListener = () {
      if (mounted) _loadEmployees(initial: false);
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

  Future<void> _loadEmployees({bool initial = false}) async {
    if (initial && _employees.isEmpty && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final emps = await api.getEmployees();
      bool verifReq = false;
      bool canVerify = false;
      try {
        final pol = await _governanceService.resolveEffectivePolicy('employees', processCode: 'hr.employees.create');
        verifReq = pol['verification_required'] == true;
        canVerify = pol['can_current_user_verify'] == true;
      } catch (_) {}
      if (mounted) {
        setState(() {
          _employees = emps;
          _isVerificationEnabled = verifReq;
          _canCurrentUserVerify = canVerify;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showAddDialog() async {
    final api = Provider.of<ApiService>(context, listen: false);
    List<String> wageTypes = api.getConfigList('Wage Type', [
      'Hourly',
      'Daily',
      'Monthly',
    ]);

    final nameCtrl = TextEditingController();
    final desigCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final wageRateCtrl = TextEditingController();
    final permissionRateCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final joiningDateCtrl = TextEditingController(
      text: DateTime.now().toIso8601String().split('T').first,
    );
    final bloodGroupCtrl = TextEditingController();
    final emergencyContactCtrl = TextEditingController();
    final aadhaarCtrl = TextEditingController();

    String selectedWageType = wageTypes.isNotEmpty ? wageTypes.first : 'Daily';
    String? errorMessage;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final String unit = getWageRateUnit(selectedWageType);

            return AlertDialog(
              title: const Text('Add Employee'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (errorMessage != null)
                      Container(
                        padding: const EdgeInsets.all(8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Text(
                          errorMessage!,
                          style: TextStyle(
                            color: Colors.red.shade800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Name *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: desigCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Designation',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: addressCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Address',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: joiningDateCtrl,
                      readOnly: true,
                      decoration: const InputDecoration(
                        labelText: 'Joining Date',
                        border: OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: Icon(Icons.calendar_today),
                      ),
                      onTap: () async {
                        DateTime? pickedDate = await showDatePicker(
                          context: context,
                          initialDate: DateTime.tryParse(joiningDateCtrl.text) ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2101),
                        );
                        if (pickedDate != null) {
                          setDialogState(() {
                            joiningDateCtrl.text = pickedDate.toIso8601String().split('T').first;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: bloodGroupCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Blood Group',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emergencyContactCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Emergency Contact',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: aadhaarCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Aadhaar Number',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ContextualLookupDropdown(
                      value: wageTypes.contains(selectedWageType)
                          ? selectedWageType
                          : (wageTypes.isNotEmpty ? wageTypes.first : 'Daily'),
                      labelText: 'Wage Type *',
                      items: wageTypes,
                      lookupCategory: 'Wage Type',
                      onRefreshRequested: () async {
                        final api = Provider.of<ApiService>(context, listen: false);
                        final fresh = api.getConfigList('Wage Type', wageTypes);
                        setDialogState(() {
                          wageTypes = fresh;
                        });
                      },
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            if (!wageTypes.contains(val)) wageTypes.add(val);
                            selectedWageType = val;
                            errorMessage = null;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: wageRateCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Wage Rate *',
                        border: const OutlineInputBorder(),
                        prefixText: '₹ ',
                        suffixText: unit,
                        helperText: selectedWageType == 'Hourly'
                            ? 'e.g. 150 (₹150 / Hour)'
                            : selectedWageType == 'Daily'
                            ? 'e.g. 800 (₹800 / Day)'
                            : 'e.g. 25000 (₹25,000 / Month)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(

                      controller: permissionRateCtrl,

                      readOnly: true,

                      decoration: const InputDecoration(

                        labelText: 'Permission Rate',

                        border: OutlineInputBorder(),

                        isDense: true,

                        prefixText: '₹ ',

                        suffixIcon: Icon(Icons.calculate),

                        helperText: 'Tap to calculate from wage rate',

                      ),

                      onTap: () async {

                        final wrText = wageRateCtrl.text.trim();

                        if (wrText.isEmpty) return;

                        final wr = double.tryParse(wrText);

                        if (wr == null || wr <= 0) return;

                        final convertCtrl = TextEditingController();

                        final result = await showDialog<String>(

                          context: context,

                          builder: (ctx) => AlertDialog(

                            title: const Text('Calculate Permission Rate'),

                            content: TextField(

                              controller: convertCtrl,

                              keyboardType: TextInputType.number,

                              decoration: const InputDecoration(labelText: 'Conversion Rate (e.g. 8)'),

                            ),

                            actions: [

                              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),

                              FilledButton(onPressed: () => Navigator.pop(ctx, convertCtrl.text), child: const Text('Calculate')),

                            ],

                          ),

                        );

                        if (result != null && result.isNotEmpty) {

                          final cr = double.tryParse(result);

                          if (cr != null && cr > 0) {

                            setDialogState(() {

                              permissionRateCtrl.text = (wr / cr).toStringAsFixed(2);

                            });

                          }

                        }

                      },

                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    if (name.isEmpty) {
                      setDialogState(
                        () => errorMessage = 'Employee name is required',
                      );
                      return;
                    }
                    if (selectedWageType.isEmpty) {
                      setDialogState(
                        () => errorMessage = 'Wage Type is required',
                      );
                      return;
                    }
                    final rate = double.tryParse(wageRateCtrl.text.trim());
                    if (rate == null || rate <= 0) {
                      setDialogState(
                        () => errorMessage = 'Wage Rate must be greater than 0',
                      );
                      return;
                    }

                    Navigator.pop(context);
                    try {
                      await api.addEmployee({
                        'name': name,
                        'designation': desigCtrl.text.trim(),
                        'phone': phoneCtrl.text.trim(),
                        'wage_type': selectedWageType,
                        'wage_rate': rate,
                        'permission_rate': double.tryParse(permissionRateCtrl.text.trim()),
                        'address': addressCtrl.text.trim(),
                        'joining_date': joiningDateCtrl.text.trim(),
                        'blood_group': bloodGroupCtrl.text.trim(),
                        'emergency_contact': emergencyContactCtrl.text.trim(),
                        'aadhaar_number': aadhaarCtrl.text.trim(),
                      });
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to add employee: $e')),
                        );
                      }
                    }
                    _loadEmployees();
                  },
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openEmployeeDetails(Map<String, dynamic> emp) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => EmployeeDetailScreen(
          employee: emp,
          onEmployeeUpdated: _loadEmployees,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final canCreate = companyProvider.hasPermission('hr', 'create') ||
        companyProvider.hasPermission('hr', 'manage');

    return _isLoading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    if (canCreate)
                      ElevatedButton.icon(
                        onPressed: _showAddDialog,
                        icon: const Icon(Icons.person_add),
                        label: const Text('Add Employee'),
                      ),
                    if (_isVerificationEnabled && _canCurrentUserVerify) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _verifyAllEmployees,
                        icon: const Icon(Icons.verified_user, color: Colors.indigo),
                        label: const Text('Verify All Employees'),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: _employees.isEmpty
                    ? const Center(
                        child: Text('No employees found. Add one above.'),
                      )
                    : ListView.builder(
                        itemCount: _employees.length,
                        itemBuilder: (context, idx) {
                          final emp = _employees[idx];
                          final wageType =
                              emp['wage_type']?.toString() ?? 'Daily';
                          final wageRate = emp['wage_rate'];

                          Color badgeColor;
                          Color badgeTextColor;
                          Color badgeBorderColor;
                          if (wageType == 'Hourly') {
                            badgeColor = Colors.orange.shade50;
                            badgeTextColor = Colors.orange.shade800;
                            badgeBorderColor = Colors.orange.shade300;
                          } else if (wageType == 'Daily') {
                            badgeColor = Colors.blue.shade50;
                            badgeTextColor = Colors.blue.shade800;
                            badgeBorderColor = Colors.blue.shade300;
                          } else {
                            badgeColor = Colors.teal.shade50;
                            badgeTextColor = Colors.teal.shade800;
                            badgeBorderColor = Colors.teal.shade300;
                          }

                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: ListTile(
                              onTap: () => _openEmployeeDetails(emp),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      emp['name'] ?? '',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                  if (_isVerificationEnabled)
                                    GovernanceStatusBadge(
                                      state: _isTrue(emp['is_unlocked'])
                                          ? RecordLockState.unlocked
                                          : (_isTrue(emp['is_rejected'])
                                              ? RecordLockState.rejected
                                              : (_isTrue(emp['is_verified']) || _isTrue(emp['is_locked'])
                                                  ? RecordLockState.verified
                                                  : RecordLockState.unverified)),
                                    ),
                                ],
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 2),
                                  Text(
                                    '${emp['designation']} • ${emp['phone']}',
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: badgeColor,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: badgeBorderColor,
                                          ),
                                        ),
                                        child: Text(
                                          wageType,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: badgeTextColor,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        formatWageRate(wageType, wageRate),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                          color: Colors.black87,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_isVerificationEnabled &&
                                      _canCurrentUserVerify &&
                                      !_isTrue(emp['is_verified']) &&
                                      !_isTrue(emp['is_locked']) &&
                                      !_isTrue(emp['is_rejected'])) ...[
                                    IconButton(
                                      icon: const Icon(Icons.check_circle_outline, color: Colors.indigo, size: 20),
                                      tooltip: 'Verify & Seal Employee Record',
                                      onPressed: () => _verifySingleEmployee(emp['id']),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.cancel_outlined, color: Colors.red, size: 20),
                                      tooltip: 'Reject Employee Record',
                                      onPressed: () => _rejectSingleEmployee(emp['id']),
                                    ),
                                  ],
                                  IconButton(
                                    icon: const Icon(
                                      Icons.arrow_forward_ios,
                                      size: 16,
                                    ),
                                    onPressed: () => _openEmployeeDetails(emp),
                                    tooltip: 'View Employee',
                                  ),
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

class EmployeeDetailScreen extends StatefulWidget {
  final Map<String, dynamic> employee;
  final VoidCallback onEmployeeUpdated;

  const EmployeeDetailScreen({
    super.key,
    required this.employee,
    required this.onEmployeeUpdated,
  });

  @override
  State<EmployeeDetailScreen> createState() => _EmployeeDetailScreenState();
}

class _EmployeeDetailScreenState extends State<EmployeeDetailScreen> {
  bool _isLoading = false;
  bool _isSaving = false;
  late Map<String, dynamic> _empData;

  // Edit Info Controllers
  late TextEditingController _nameCtrl;
  late TextEditingController _desigCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _wageRateCtrl;
  late TextEditingController _permissionRateCtrl;
  late String _selectedWageType;
  late TextEditingController _addressCtrl;
  late TextEditingController _joiningDateCtrl;
  late TextEditingController _bloodGroupCtrl;
  late TextEditingController _emergencyContactCtrl;
  late TextEditingController _aadhaarCtrl;

  // Accounts state
  List<Map<String, dynamic>> _accountHistory = [];
  List<Map<String, dynamic>> _payrollHistory = [];
  double _advanceBalance = 0.0;
  double _payrollBalanceDue = 0.0;
  final TextEditingController _advanceAmountCtrl = TextEditingController();
  DateTime _selectedAdvanceDate = DateTime.now();
  String _selectedPaymentAccountType = 'Cash';
  List<Map<String, dynamic>> _paymentAccounts = [];
  String? _selectedRealPaymentAccount;

  @override
  void initState() {
    super.initState();
    _empData = Map<String, dynamic>.from(widget.employee);
    _initEditForm();
    _loadAccountData();
  }

  void _initEditForm() {
    final emp = _empData;
    _nameCtrl = TextEditingController(text: emp['name']?.toString() ?? '');
    _desigCtrl = TextEditingController(
      text: emp['designation']?.toString() ?? '',
    );
    _phoneCtrl = TextEditingController(text: emp['phone']?.toString() ?? '');
    final wt = emp['wage_type']?.toString() ?? 'Daily';
    _selectedWageType = (wt == 'Per Unit' || wt.isEmpty) ? 'Daily' : wt;
    final wr = (emp['wage_rate'] as num?)?.toDouble() ?? 0.0;
    _wageRateCtrl = TextEditingController(
      text: wr > 0 ? wr.toStringAsFixed(wr == wr.roundToDouble() ? 0 : 2) : '',
    );
    final pr = (emp['permission_rate'] as num?)?.toDouble() ?? 0.0;
    _permissionRateCtrl = TextEditingController(
      text: pr > 0 ? pr.toStringAsFixed(pr == pr.roundToDouble() ? 0 : 2) : '',
    );
    _addressCtrl = TextEditingController(
      text: emp['address']?.toString() ?? '',
    );
    _joiningDateCtrl = TextEditingController(
      text: emp['joining_date']?.toString() ?? '',
    );
    _bloodGroupCtrl = TextEditingController(
      text: emp['blood_group']?.toString() ?? '',
    );
    _emergencyContactCtrl = TextEditingController(
      text: emp['emergency_contact']?.toString() ?? '',
    );
    _aadhaarCtrl = TextEditingController(
      text: emp['aadhaar_number']?.toString() ?? '',
    );
  }

  Future<void> _loadAccountData() async {
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final history = await api.getEmployeeAccountHistory(
        _empData['id'],
      );
      final payrolls = await api.getEmployeePayrolls(_empData['id']);
      final balance = await api.getEmployeeAdvanceBalance(
        _empData['id'],
      );
      final accounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      double balanceDue = 0.0;
      for (var p in payrolls) {
        if (p['status'] == 'Unpaid' || p['status'] == 'Partial' || p['status'] == 'Overpaid') {
          balanceDue += (p['balance'] as num?)?.toDouble() ?? 0.0;
        }
      }
      if (mounted) {
        setState(() {
          _accountHistory = history;
          _payrollHistory = payrolls;
          _advanceBalance = balance;
          _payrollBalanceDue = balanceDue.roundToDouble();
          _paymentAccounts = accounts;
          if (_paymentAccounts.isNotEmpty && _selectedRealPaymentAccount == null) {
            _selectedRealPaymentAccount = _paymentAccounts.first['name'].toString();
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _saveEmployeeInfo() async {
    final rate = double.tryParse(_wageRateCtrl.text.trim());
    if (rate == null || rate <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid Wage Rate greater than 0'),
        ),
      );
      return;
    }
    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
      final updatedData = {
        'name': _nameCtrl.text.trim(),
        'designation': _desigCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'wage_type': _selectedWageType,
        'wage_rate': rate,
        'permission_rate': double.tryParse(_permissionRateCtrl.text.trim()) ?? 0.0,
        'address': _addressCtrl.text.trim(),
        'joining_date': _joiningDateCtrl.text.trim(),
        'blood_group': _bloodGroupCtrl.text.trim(),
        'emergency_contact': _emergencyContactCtrl.text.trim(),
        'aadhaar_number': _aadhaarCtrl.text.trim(),
      };
      await api.updateEmployee(empId, updatedData);
      _empData.addAll(updatedData);
      widget.onEmployeeUpdated();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Employee updated successfully')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update employee: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _payAdvance() async {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final canDisburse = !company.isReadOnly && (
      company.isSuperAdmin ||
      company.hasPermission('hr.advances', 'disburse')
    );
    if (!canDisburse) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: You do not have permission to disburse employee advances.')),
      );
      return;
    }

    final amount = double.tryParse(_advanceAmountCtrl.text);
    if (amount == null || amount <= 0) return;

    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final date = _selectedAdvanceDate.toIso8601String().split('T').first;
      final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
      await api.addEmployeeAdvance(
        empId, 
        amount, 
        date, 
        paymentAccount: _selectedRealPaymentAccount ?? 'Cash',
        paymentAccountType: _selectedPaymentAccountType,
      );
      _advanceAmountCtrl.clear();
      setState(() {
        _selectedAdvanceDate = DateTime.now();
      });
      await _loadAccountData();
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _selectAdvanceDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedAdvanceDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked != null && picked != _selectedAdvanceDate) {
      setState(() {
        _selectedAdvanceDate = picked;
      });
    }
  }

  Widget _buildInfoTab() {
    final api = Provider.of<ApiService>(context, listen: false);
    List<String> wageTypes = api.getConfigList('Wage Type', [
      'Hourly',
      'Daily',
      'Monthly',
    ]);
    // Ensure the current wage type is in the list
    if (!wageTypes.contains(_selectedWageType)) {
      _selectedWageType = wageTypes.isNotEmpty ? wageTypes.first : 'Daily';
    }

    return StatefulBuilder(
      builder: (context, setTabState) {
        final String unit = getWageRateUnit(_selectedWageType);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _desigCtrl,
                decoration: const InputDecoration(
                  labelText: 'Designation',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phoneCtrl,
                decoration: const InputDecoration(
                  labelText: 'Phone',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _addressCtrl,
                decoration: const InputDecoration(
                  labelText: 'Address',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _joiningDateCtrl,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Joining Date',
                  border: OutlineInputBorder(),
                  suffixIcon: Icon(Icons.calendar_today),
                ),
                onTap: () async {
                  DateTime? pickedDate = await showDatePicker(
                    context: context,
                    initialDate: DateTime.tryParse(_joiningDateCtrl.text) ?? DateTime.now(),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2101),
                  );
                  if (pickedDate != null) {
                    setTabState(() {
                      _joiningDateCtrl.text = pickedDate.toIso8601String().split('T').first;
                    });
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _bloodGroupCtrl,
                decoration: const InputDecoration(
                  labelText: 'Blood Group',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _emergencyContactCtrl,
                decoration: const InputDecoration(
                  labelText: 'Emergency Contact',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _aadhaarCtrl,
                decoration: const InputDecoration(
                  labelText: 'Aadhaar Number',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              ContextualLookupDropdown(
                value: wageTypes.contains(_selectedWageType)
                    ? _selectedWageType
                    : (wageTypes.isNotEmpty ? wageTypes.first : 'Daily'),
                labelText: 'Wage Type',
                items: wageTypes,
                lookupCategory: 'Wage Type',
                onRefreshRequested: () async {
                  final api = Provider.of<ApiService>(context, listen: false);
                  final fresh = api.getConfigList('Wage Type', wageTypes);
                  setState(() {
                    wageTypes = fresh;
                  });
                },
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      if (!wageTypes.contains(val)) wageTypes.add(val);
                      _selectedWageType = val;
                    });
                    setTabState(() {});
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _wageRateCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Wage Rate',
                  border: const OutlineInputBorder(),
                  prefixText: '₹ ',
                  suffixText: unit,
                  helperText: _selectedWageType == 'Hourly'
                      ? 'e.g. 150 (₹150 / Hour)'
                      : _selectedWageType == 'Daily'
                      ? 'e.g. 800 (₹800 / Day)'
                      : 'e.g. 25000 (₹25,000 / Month)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(

                controller: _permissionRateCtrl,

                readOnly: true,

                decoration: const InputDecoration(

                  labelText: 'Permission Rate',

                  border: OutlineInputBorder(),

                  isDense: true,

                  prefixText: '₹ ',

                  suffixIcon: Icon(Icons.calculate),

                  helperText: 'Tap to calculate from wage rate',

                ),

                onTap: () async {

                  final wrText = _wageRateCtrl.text.trim();

                  if (wrText.isEmpty) return;

                  final wr = double.tryParse(wrText);

                  if (wr == null || wr <= 0) return;

                  final convertCtrl = TextEditingController();

                  final result = await showDialog<String>(

                    context: context,

                    builder: (ctx) => AlertDialog(

                      title: const Text('Calculate Permission Rate'),

                      content: TextField(

                        controller: convertCtrl,

                        keyboardType: TextInputType.number,

                        decoration: const InputDecoration(labelText: 'Conversion Rate (e.g. 8)'),

                      ),

                      actions: [

                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),

                        FilledButton(onPressed: () => Navigator.pop(ctx, convertCtrl.text), child: const Text('Calculate')),

                      ],

                    ),

                  );

                  if (result != null && result.isNotEmpty) {

                    final cr = double.tryParse(result);

                    if (cr != null && cr > 0) {

                      setTabState(() {

                        _permissionRateCtrl.text = (wr / cr).toStringAsFixed(2);

                      });

                    }

                  }

                },

              ),
              const SizedBox(height: 20),
              if (_empData['is_verified'] == true || _empData['is_locked'] == true) ...[
                if (!Provider.of<CompanyProvider>(context, listen: false).isCompanyAdmin &&
                    !Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'manage')) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock, color: Colors.amber.shade900),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'This employee profile has been verified & sealed by Admin. Lower-level users cannot edit information.',
                            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amber.shade900, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                    ),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 12),
                  if (Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'update') ||
                      Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'manage'))
                    if (!((_empData['is_verified'] == true || _empData['is_locked'] == true) &&
                          !Provider.of<CompanyProvider>(context, listen: false).isCompanyAdmin &&
                          !Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'manage')))
                      ElevatedButton(
                        onPressed: _isSaving ? null : _saveEmployeeInfo,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                        ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Text('Save Information'),
                      ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAdvanceTab() {
    // Account Ledger
    List<Map<String, dynamic>> advanceHistory = [];
    
    for (var p in _payrollHistory) {
      final netSalary = (p['net_salary'] as num?)?.toDouble() ?? 0.0;
      final paidAmount = (p['paid_amount'] as num?)?.toDouble() ?? 0.0;
      final fromDate = p['from_date'] ?? '';
      final toDate = p['to_date'] ?? '';
      
      advanceHistory.add({
        'date': p['create_date'] ?? '',
        'description': 'Salary ($fromDate to $toDate)',
        'debit': netSalary, // Co. owes
        'credit': paidAmount, // Co. paid
        'balance': 0.0,
      });
    }

    for (var acc in _accountHistory) {
      final amount = (acc['amount'] as num?)?.toDouble() ?? 0.0;
      final desc = acc['description']?.toString() ?? '';
      final date = acc['date']?.toString() ?? '';
      
      double debit = 0.0;
      double credit = 0.0;
      if (desc == 'Advance' || desc == 'Payment') {
        credit = amount;
      } else if (desc == 'Advance Deduction') {
        debit = amount;
      }
      
      advanceHistory.add({
        'date': date,
        'description': desc,
        'debit': debit,
        'credit': credit,
        'balance': 0.0,
        'payment_account': acc['payment_account'],
        'payment_account_type': acc['payment_account_type'],
        'balance_after': acc['balance_after'],
      });
    }

    // Sort by date ascending to calculate running balance
    advanceHistory.sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));

    double runningBalance = 0.0;
    for (var i = 0; i < advanceHistory.length; i++) {
        runningBalance += (advanceHistory[i]['debit'] as double) - (advanceHistory[i]['credit'] as double);
        advanceHistory[i]['balance'] = runningBalance;
    }

    advanceHistory = advanceHistory.reversed.toList();

    return SingleChildScrollView(
      child: Column(
        children: [
          // Balance Card
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  color: Colors.blue.shade50,
                  child: Column(
                    children: [
                      const Text(
                        'Total Advance (You Owe)',
                        style: TextStyle(fontSize: 13, color: Colors.black54),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '₹${_advanceBalance.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: _advanceBalance > 0
                              ? Colors.red.shade700
                              : Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  color: Colors.green.shade50,
                  child: Column(
                    children: [
                      const Text(
                        'Total Balance (Co. Owes)',
                        style: TextStyle(fontSize: 13, color: Colors.black54),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '₹${_payrollBalanceDue.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: _payrollBalanceDue > 0
                              ? Colors.green.shade800
                              : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Pay Advance Form
          Builder(
            builder: (context) {
              final company = Provider.of<CompanyProvider>(context);
              final canDisburse = !company.isReadOnly && (
                company.isSuperAdmin ||
                company.hasPermission('hr.advances', 'disburse')
              );

              if (!canDisburse) {
                return Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline, color: Colors.amber.shade800, size: 20),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'You do not have permission to disburse employee advances.',
                          style: TextStyle(fontSize: 13, color: Colors.black87),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _advanceAmountCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Advance Amount (₹)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _selectAdvanceDate,
                          icon: const Icon(Icons.calendar_today, size: 18),
                          label: Text(
                            _selectedAdvanceDate.toIso8601String().split('T').first,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    StatefulBuilder(
                      builder: (context, setState) {
                        final api = Provider.of<ApiService>(context, listen: false);
                        final paymentAccountTypes = api.getConfigList('Payment Account Type', [
                          'Cash', 'Bank Transfer', 'UPI', 'Cheque',
                        ]);
                        if (!paymentAccountTypes.contains(_selectedPaymentAccountType)) {
                          _selectedPaymentAccountType = paymentAccountTypes.isNotEmpty ? paymentAccountTypes.first : 'Cash';
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: ContextualLookupDropdown(
                                value: _selectedPaymentAccountType,
                                labelText: 'Payment Method Type',
                                items: paymentAccountTypes,
                                lookupCategory: 'Payment Account Type',
                                onRefreshRequested: () async {
                                  final fresh = Provider.of<ApiService>(context, listen: false).getConfigList('Payment Account Type', paymentAccountTypes);
                                  this.setState(() {
                                    if (!fresh.contains(_selectedPaymentAccountType) && fresh.isNotEmpty) {
                                      _selectedPaymentAccountType = fresh.first;
                                    }
                                  });
                                },
                                onChanged: (v) {
                                  if (v != null) this.setState(() => _selectedPaymentAccountType = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ContextualLookupDropdown(
                                value: _selectedRealPaymentAccount,
                                labelText: 'Payment Account',
                                items: _paymentAccounts.map((a) => a['name'].toString()).toList(),
                                lookupCategory: 'Payment Account',
                                onRefreshRequested: () async {
                                  final api = Provider.of<ApiService>(context, listen: false);
                                  final accounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
                                  this.setState(() {
                                    _paymentAccounts = accounts;
                                  });
                                },
                                onChanged: (v) {
                                  if (v != null) this.setState(() => _selectedRealPaymentAccount = v);
                                },
                              ),
                            ),
                          ],
                        );
                      }
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _isLoading ? null : _payAdvance,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: const Text('Pay Advance'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          const Divider(height: 1),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Account Ledger',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
          ),

          advanceHistory.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No ledger history.'),
                )
              : ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: advanceHistory.length,
                    itemBuilder: (context, index) {
                      final item = advanceHistory[index];
                      final debit = item['debit'] as double;
                      final credit = item['credit'] as double;
                      final date = item['date'];
                      final purpose = item['description'];
                      final account = item['payment_account'] ?? 'Company';
                      final accountType = item['payment_account_type'] ?? '';
                      final isDebit = debit > 0;
                      
                      final counterparty = _empData['name'] ?? 'Employee';
                      final bal = item['balance'] ?? 0.0;
                      final amount = isDebit ? debit : credit;
                      
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        elevation: 2,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: Text('Date: $date | Purpose: $purpose', style: const TextStyle(fontWeight: FontWeight.bold))),
                                  const SizedBox(width: 8),
                                  Text('Bal: ₹${bal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue)),
                                ],
                              ),
                              const Divider(),
                              Row(
                                children: [
                                  Expanded(child: Text(account, style: const TextStyle(fontWeight: FontWeight.w500))),
                                  const Text(' | ', style: TextStyle(color: Colors.grey)),
                                  Expanded(child: Text(counterparty, style: const TextStyle(color: Colors.black87))),
                                  const Text(' | ', style: TextStyle(color: Colors.grey)),
                                  Text(
                                    isDebit ? '- ${amount.toStringAsFixed(2)}' : '+ ${amount.toStringAsFixed(2)}', 
                                    style: TextStyle(color: isDebit ? Colors.red : Colors.green, fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
        ],
      ),
    );
  }

  Widget _buildPayrollTab() {
    if (_payrollHistory.isEmpty) {
      return const Center(child: Text('No payroll history available.'));
    }

    return ListView.separated(
      itemCount: _payrollHistory.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final payroll = _payrollHistory[index];
        final fromDate = payroll['from_date'] ?? '';
        final toDate = payroll['to_date'] ?? '';
        final createDate = payroll['create_date'] ?? '';
        final netSalary = (payroll['net_salary'] as num?)?.toDouble() ?? 0.0;
        final id = payroll['id'];

        return ListTile(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => EmployeePayrollDetailScreen(
                  payroll: payroll,
                  employeeName: _empData['name']?.toString() ?? 'Employee',
                ),
              ),
            );
          },
          leading: CircleAvatar(
            backgroundColor: Colors.indigo.shade50,
            child: Icon(Icons.receipt_long, color: Colors.indigo.shade700),
          ),
          title: Text('Payroll #$id  •  $createDate'),
          subtitle: Text('Period: $fromDate to $toDate'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '₹${netSalary.toStringAsFixed(0)}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        );
      },
    );
  }

  Future<void> _deleteEmployee() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Employee'),
        content: const Text(
          'Are you sure you want to remove this employee? This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        final api = Provider.of<ApiService>(context, listen: false);
        final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
        await api.deleteEmployee(empId);
        widget.onEmployeeUpdated();
        if (mounted) Navigator.pop(context);
      } finally {
        if (mounted) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  final GovernanceService _governanceService = GovernanceService(ApiService());

  Future<void> _verifyCurrentEmployee() async {
    final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
    try {
      await _governanceService.verifyRecord('employee', empId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Employee #${_empData['name']} verified & sealed successfully!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
        setState(() {
          _empData['is_verified'] = true;
          _empData['is_locked'] = true;
        });
      }
      widget.onEmployeeUpdated();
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

  Future<void> _rejectCurrentEmployee() async {
    final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
    final reasonController = TextEditingController();
    final shouldReject = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Employee Record'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter reason for rejecting this employee record:'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'e.g. Incomplete documentation or incorrect wage',
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              if (reasonController.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );

    if (shouldReject == true) {
      try {
        await _governanceService.rejectRecord(
          'employee',
          empId,
          reasonController.text.trim(),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Employee record rejected successfully.'),
              backgroundColor: Colors.orange,
            ),
          );
          setState(() {
            _empData['is_rejected'] = true;
            _empData['is_verified'] = false;
            _empData['is_locked'] = false;
          });
        }
        widget.onEmployeeUpdated();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Rejection failed: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final isVerified = _empData['is_verified'] == true || _empData['is_locked'] == true;
    final isHigherLevel = companyProvider.isCompanyAdmin || companyProvider.hasPermission('hr', 'manage');
    final isVerifReq = _governanceService.isVerificationRequiredSync('employees', sectionName: 'Employees', processCode: 'hr.employees.edit');

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Expanded(
                child: Text(_empData['name']?.toString().isNotEmpty == true ? _empData['name'].toString() : 'Employee'),
              ),
              if (isVerifReq)
                GovernanceStatusBadge(
                  state: _empData['is_unlocked'] == true
                      ? RecordLockState.unlocked
                      : (isVerified ? RecordLockState.verified : RecordLockState.unverified),
                ),
            ],
          ),
          actions: [
            if (isVerifReq && !isVerified && (isHigherLevel || companyProvider.hasPermission('hr.employees', 'edit') || companyProvider.hasPermission('governance.verification.action', 'verify'))) ...[
              IconButton(
                icon: const Icon(Icons.check_circle_outline, color: Colors.indigo),
                tooltip: 'Verify & Seal Employee Profile',
                onPressed: _verifyCurrentEmployee,
              ),
              IconButton(
                icon: const Icon(Icons.cancel_outlined, color: Colors.red),
                tooltip: 'Reject Employee Profile',
                onPressed: _rejectCurrentEmployee,
              ),
            ],
            if (isVerified) ...[
              if (companyProvider.hasPermission('hr.employees', 'edit') || companyProvider.hasPermission('hr', 'edit') || companyProvider.hasPermission('hr', 'manage'))
                IconButton(
                  icon: const Icon(Icons.edit_note, color: Colors.orange),
                  tooltip: 'Request Edit',
                  onPressed: () => showRequestEditDeleteDialog(
                    context: context,
                    targetTable: 'employees',
                    targetRecordId: int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int,
                    requestType: 'EDIT',
                    onSubmitted: () {
                      widget.onEmployeeUpdated();
                    },
                  ),
                ),
              if (companyProvider.hasPermission('hr.employees', 'delete') || companyProvider.hasPermission('hr', 'delete') || companyProvider.hasPermission('hr', 'manage'))
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  tooltip: 'Request Delete',
                  onPressed: () => showRequestEditDeleteDialog(
                    context: context,
                    targetTable: 'employees',
                    targetRecordId: int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int,
                    requestType: 'DELETE',
                    onSubmitted: () {
                      widget.onEmployeeUpdated();
                      if (mounted) Navigator.pop(context);
                    },
                  ),
                ),
            ] else ...[
              if (companyProvider.hasPermission('hr.employees', 'delete') || companyProvider.hasPermission('hr', 'delete') || companyProvider.hasPermission('hr', 'manage'))
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  tooltip: 'Remove Employee',
                  onPressed: _deleteEmployee,
                ),
            ],
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Account Ledger'),
              Tab(text: 'Payroll History'),
              Tab(text: 'Employee Info'),
            ],
          ),
        ),
        body: _isLoading && _accountHistory.isEmpty && _payrollHistory.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _buildAdvanceTab(),
                  _buildPayrollTab(),
                  _buildInfoTab(),
                ],
              ),
      ),
    );
  }
}

class EmployeePayrollDetailScreen extends StatefulWidget {
  final Map<String, dynamic> payroll;
  final String employeeName;

  const EmployeePayrollDetailScreen({
    super.key,
    required this.payroll,
    required this.employeeName,
  });

  @override
  State<EmployeePayrollDetailScreen> createState() =>
      _EmployeePayrollDetailScreenState();
}

class _EmployeePayrollDetailScreenState
    extends State<EmployeePayrollDetailScreen> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _wages = [];
  double _advanceBalance = 0;

  @override
  void initState() {
    super.initState();
    _loadPayrollDetails();
  }

  Future<void> _loadPayrollDetails() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final details = await api.getPayrollDetail(widget.payroll['id']);

    final empId = widget.payroll['employee_id'] as int;
    final toDate = widget.payroll['to_date'] as String;
    final bal = await api.getEmployeeAdvanceBalanceTillDate(empId, toDate);

    setState(() {
      _advanceBalance = bal;
      _wages = details
          .where(
            (d) =>
                d['description'].toString().startsWith('Job Work') ||
                d['description'].toString().startsWith('Salary'),
          )
          .toList();
      _isLoading = false;
    });
  }

  Widget _summaryRow(
    String label,
    double amount,
    Color color, {
    bool isBold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          Text(
            '₹${amount.toStringAsFixed(0)}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _generatePdfPayslip() async {
    final pdf = pw.Document();

    final gross = (widget.payroll['gross_salary'] as num?)?.toDouble() ?? 0.0;
    final ded =
        (widget.payroll['advance_deduction'] as num?)?.toDouble() ?? 0.0;
    final paid = (widget.payroll['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final permHours = (widget.payroll['permission_hours'] as num?)?.toDouble() ?? 0.0;
    final permDeduction = (widget.payroll['permission_deduction'] as num?)?.toDouble() ?? 0.0;
    final jobworkSalary = (widget.payroll['jobwork_salary'] as num?)?.toDouble() ?? 0.0;
    final roundOff = (widget.payroll['round_off'] as num?)?.toDouble() ?? 0.0;

    pdf.addPage(
      pw.Page(
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Center(
                child: pw.Text(
                  'PAYSLIP',
                  style: pw.TextStyle(
                    fontSize: 24,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.SizedBox(height: 20),
              pw.Text(
                'Employee: ${widget.employeeName}',
                style: pw.TextStyle(
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text('Payroll #${widget.payroll['id']}'),
              pw.Text(
                'Period: ${widget.payroll['from_date']} to ${widget.payroll['to_date']}',
              ),
              pw.Text('Processed on: ${widget.payroll['create_date']}'),
              pw.SizedBox(height: 20),

              pw.Text(
                'Wages Details:',
                style: pw.TextStyle(
                  fontSize: 16,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Divider(),
              ..._wages.map((wage) {
                final desc = wage['description'] ?? '';
                final amt = (wage['amount'] as num?)?.toDouble() ?? 0.0;
                final date = wage['date'] ?? '';
                return pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            desc,
                            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                          ),
                          pw.Text(
                            date,
                            style: const pw.TextStyle(
                              fontSize: 10,
                              color: PdfColors.grey700,
                            ),
                          ),
                        ],
                      ),
                      pw.Text('Rs ${amt.toStringAsFixed(0)}'),
                    ],
                  ),
                );
              }),
              if (widget.payroll['allowances'] != null && (widget.payroll['allowances'] as num).toDouble() - jobworkSalary > 0) ...[
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        'Previous Balance Due',
                        style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.green700),
                      ),
                      pw.Text(
                        'Rs ${((widget.payroll['allowances'] as num).toDouble() - jobworkSalary).toStringAsFixed(0)}',
                        style: pw.TextStyle(color: PdfColors.green700),
                      ),
                    ],
                  ),
                ),
              ],
              pw.Divider(),
              pw.SizedBox(height: 10),

              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Total Salary (Gross)',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  pw.Text(
                    'Rs ${gross.toStringAsFixed(0)}',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Advance Deduction'),
                  pw.Text(
                    'Rs ${ded.toStringAsFixed(0)}',
                    style: const pw.TextStyle(color: PdfColors.red700),
                  ),
                ],
              ),
              if (permDeduction > 0) ...[
                pw.SizedBox(height: 5),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Permission Deduction ($permHours hrs)'),
                    pw.Text(
                      'Rs ${permDeduction.toStringAsFixed(0)}',
                      style: const pw.TextStyle(color: PdfColors.red700),
                    ),
                  ],
                ),
              ],
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Net Salary', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16, color: PdfColors.green800)),
                  pw.Text('Rs ${(gross - ded - permDeduction).toStringAsFixed(0)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16, color: PdfColors.green800)),
                ],
              ),
              pw.Divider(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Total Paid',
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  pw.Text(
                    'Rs ${paid.toStringAsFixed(0)}',
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    await Printing.sharePdf(
      bytes: await pdf.save(),
      filename: 'Payslip_${widget.employeeName}_${widget.payroll['id']}.pdf',
    );
  }

  @override
  Widget build(BuildContext context) {
    final attendanceSalary =
        (widget.payroll['attendance_salary'] as num?)?.toDouble() ?? 0.0;
    final jobworkSalary =
        (widget.payroll['jobwork_salary'] as num?)?.toDouble() ?? 0.0;
    final grossSalary =
        (widget.payroll['gross_salary'] as num?)?.toDouble() ?? 0.0;
    final advanceReceived =
        (widget.payroll['advance_received'] as num?)?.toDouble() ?? 0.0;
    final advanceDeduction =
        (widget.payroll['advance_deduction'] as num?)?.toDouble() ?? 0.0;
    final permDeduction =
        (widget.payroll['permission_deduction'] as num?)?.toDouble() ?? 0.0;
    final roundOff = (widget.payroll['round_off'] as num?)?.toDouble() ?? 0.0;
    final paidAmount =
        (widget.payroll['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final balance = (widget.payroll['balance'] as num?)?.toDouble() ?? 0.0;
    
    final unroundedNet = grossSalary - advanceDeduction - permDeduction;
    final roundedNet = (widget.payroll['net_salary'] as num?)?.toDouble() ?? unroundedNet;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.employeeName} - Payroll #${widget.payroll['id']}',
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            tooltip: 'Download PDF',
            onPressed: _generatePdfPayslip,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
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
                      'Period: ${widget.payroll['from_date']}  to  ${widget.payroll['to_date']}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.blue.shade800,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 24),

                  const Text(
                    'EARNINGS',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      letterSpacing: 1,
                    ),
                  ),
                  const Divider(height: 16),
                  _summaryRow(
                    'Attendance Salary',
                    attendanceSalary,
                    Colors.black87,
                  ),
                  _summaryRow('Job Work Salary', jobworkSalary, Colors.black87),
                  const Divider(height: 16),
                  _summaryRow(
                    'Gross Salary',
                    grossSalary,
                    Colors.blue.shade800,
                    isBold: true,
                  ),
                  const SizedBox(height: 24),

                  const Text(
                    'ADVANCES',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      letterSpacing: 1,
                    ),
                  ),
                  const Divider(height: 16),
                  _summaryRow(
                    'Total Advance Balance',
                    _advanceBalance,
                    _advanceBalance > 0
                        ? Colors.red.shade700
                        : Colors.green.shade700,
                    isBold: true,
                  ),
                  _summaryRow(
                    'Advance Deduction',
                    advanceDeduction,
                    Colors.red.shade700,
                  ),
                  const SizedBox(height: 24),

                  const Text(
                    'SUMMARY',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      letterSpacing: 1,
                    ),
                  ),
                  const Divider(height: 16),
                  _summaryRow(
                    'Net Salary',
                    unroundedNet,
                    Colors.black87,
                    isBold: true,
                  ),
                  _summaryRow(
                    'Round Off',
                    roundedNet,
                    Colors.green.shade800,
                    isBold: true,
                  ),
                  _summaryRow('Payment Paid', paidAmount, Colors.blue.shade700),
                  const Divider(height: 16),
                  _summaryRow(
                    'Balance Due',
                    (roundedNet - paidAmount),
                    (roundedNet - paidAmount) > 0 ? Colors.green.shade800 : ((roundedNet - paidAmount) < 0 ? Colors.red.shade800 : Colors.grey),
                    isBold: true,
                  ),
                  const SizedBox(height: 32),

                  if (_wages.isNotEmpty) ...[
                    const Text(
                      'WAGES DETAILS',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        letterSpacing: 1,
                      ),
                    ),
                    const Divider(height: 16),
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _wages.length,
                      itemBuilder: (context, idx) {
                        final wage = _wages[idx];
                        final String desc = wage['description'] ?? '';
                        final double amt =
                            (wage['amount'] as num?)?.toDouble() ?? 0.0;
                        final String date = wage['date'] ?? '';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      desc,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                    Text(
                                      date,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                '₹${amt.toStringAsFixed(0)}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
