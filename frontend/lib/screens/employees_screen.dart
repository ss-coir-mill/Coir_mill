import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import '../utils/employee_type_helper.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/document_capture_helper.dart';
import '../widgets/searchable_lookup_dropdown.dart';
import 'config_screen.dart';
import '../widgets/employee_report_tab.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/governance_badge.dart';
import '../services/governance_service.dart';
import '../widgets/payment_splits_editor.dart';
import '../widgets/request_edit_delete_dialog.dart';
import '../widgets/remark_display.dart';
import '../widgets/styled_tab_bar.dart';
import 'financial_period_ledger_screen.dart';

Widget _buildEmployeeAvatar(
  ApiService api, {
  required String name,
  String? profilePicUrl,
  Uint8List? previewBytes,
  double radius = 22,
  VoidCallback? onTap,
}) {
  final trimmed = name.trim();
  final initials = trimmed.isEmpty
      ? ''
      : trimmed
          .split(RegExp(r'\s+'))
          .where((p) => p.isNotEmpty)
          .take(2)
          .map((p) => p[0].toUpperCase())
          .join();
  final ImageProvider? provider = previewBytes != null
      ? MemoryImage(previewBytes)
      : api.buildMediaImageProvider(profilePicUrl);

  final Widget avatar = CircleAvatar(
    radius: radius,
    backgroundColor: Colors.teal.shade50,
    backgroundImage: provider,
    child: provider == null
        ? (initials.isNotEmpty
            ? Text(
                initials,
                style: TextStyle(
                  color: Colors.teal.shade800,
                  fontWeight: FontWeight.bold,
                  fontSize: radius * 0.65,
                ),
              )
            : Icon(Icons.person, color: Colors.teal.shade700, size: radius))
        : null,
  );
  if (onTap == null) return avatar;
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(radius + 4),
    child: avatar,
  );
}

Future<PickedDocumentAttachment?> _pickEmployeePhotoFromFile(BuildContext context) async {
  const maxBytes = 5 * 1024 * 1024;
  const allowedExts = {'jpg', 'jpeg', 'png', 'webp', 'gif'};
  final picked = await DocumentCaptureHelper.pickFile(context, maxBytes: maxBytes);
  if (picked == null) return null;
  final ext = picked.fileName.contains('.')
      ? picked.fileName.split('.').last.toLowerCase()
      : '';
  if (!allowedExts.contains(ext) && !picked.mimeType.startsWith('image/')) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select an image file (JPG, PNG, WEBP, or GIF).'),
          backgroundColor: Colors.red,
        ),
      );
    }
    return null;
  }
  return picked;
}

Future<void> _showEmployeePhotoViewerDialog(
  BuildContext context, {
  required String name,
  Uint8List? previewBytes,
  String? profilePicUrl,
}) async {
  final api = Provider.of<ApiService>(context, listen: false);
  final provider = previewBytes != null
      ? MemoryImage(previewBytes) as ImageProvider
      : api.buildMediaImageProvider(profilePicUrl);
  if (provider == null) return;
  bool downloading = false;

  await showDialog<void>(
    context: context,
    builder: (dlgCtx) => StatefulBuilder(
      builder: (ctx, setDlgState) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    const Icon(Icons.person_outline, color: Colors.teal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name.isNotEmpty ? name : 'Employee Photo',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(dlgCtx),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: Container(
                  width: double.infinity,
                  color: Colors.black12,
                  padding: const EdgeInsets.all(12),
                  child: InteractiveViewer(
                    child: Image(
                      image: provider,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Text('Unable to load employee photo'),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(dlgCtx),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const Key('employee_photo_download_btn'),
                      onPressed: downloading
                          ? null
                          : () async {
                              setDlgState(() => downloading = true);
                              try {
                                final bytes = previewBytes ?? await api.downloadMediaBytes(profilePicUrl!);
                                final safeName = '${name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')}_photo.jpg';
                                if (ctx.mounted) {
                                  await DocumentCaptureHelper.saveDocumentBytes(
                                    ctx,
                                    bytes: bytes,
                                    fileName: safeName,
                                    mimeType: 'image/jpeg',
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      content: Text('Download failed: $e'),
                                      backgroundColor: Colors.red,
                                    ),
                                  );
                                }
                              } finally {
                                if (ctx.mounted) {
                                  setDlgState(() => downloading = false);
                                }
                              }
                            },
                      icon: downloading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.download, size: 18),
                      label: const Text('Download Picture'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String getWageRateUnit(String wageType) {
  switch (wageType) {
    case 'Hourly':
      return '/ Hour';
    case 'Daily':
      return '/ Day';
    case 'Weekly':
      return '/ Week';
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
  return '${FormatService.currencySymbol}$formattedRate $unit'.trim();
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
  bool _isEmployeeActive(dynamic emp) => EmployeeTypeHelper.isActive(emp);

  List<dynamic> _employees = [];
  List<String> _configuredEmployeeTypes = List<String>.from(EmployeeTypeHelper.options);
  bool _isLoading = true;
  String _selectedCategory = 'ALL';
  String _selectedEmployeeType = 'ALL';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  VoidCallback? _syncListener;

  String _normalizeWageType(dynamic raw) => EmployeeTypeHelper.normalizeCategory(raw);

  List<String> _getEmployeeTypeOptions() => EmployeeTypeHelper.employeeTypeOptions(
        _employees,
        configured: _configuredEmployeeTypes,
      );

  List<String> _getCategoryOptions(ApiService api) {
    final configured = api.getConfigList('Wage Type', EmployeeTypeHelper.defaultCategories);
    return EmployeeTypeHelper.categoryOptions(_employees, configured: configured);
  }

  bool _matchesEmployeeFilters(dynamic emp, {required String activeCategory, required String activeEmpType}) {
    return EmployeeTypeHelper.matchesFilters(
      emp,
      selectedCategory: activeCategory,
      selectedEmployeeType: activeEmpType,
      searchQuery: _searchQuery,
    );
  }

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

  Future<void> _deleteSingleEmployee(Map<String, dynamic> emp) async {
    final empId = int.tryParse(emp['id'].toString());
    if (empId == null) return;
    final bool isVerified = _isTrue(emp['is_verified']) || _isTrue(emp['is_locked']);
    final bool isUnlocked = _isTrue(emp['is_unlocked']);
    if (_isVerificationEnabled && isVerified && !isUnlocked) {
      await showRequestEditDeleteDialog(
        context: context,
        targetTable: 'employees',
        targetRecordId: empId,
        requestType: 'DELETE',
        onSubmitted: () => _loadEmployees(),
      );
      return;
    }

    final empName = (emp['name'] ?? 'this employee').toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Employee'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to remove "$empName"? This action cannot be undone.',
          ),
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
    if (confirm != true || !mounted) return;

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteEmployee(empId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Employee "$empName" deleted successfully.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      await _loadEmployees();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to delete employee: ${e.toString().replaceFirst('Exception: ', '')}'),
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
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to verify and seal ${unverifiedIds.length} employee records? '
            'Once sealed, they will be locked for lower-level users.',
          ),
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
    _searchCtrl.dispose();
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
      bool verifReq = false;
      bool canVerify = false;
      final results = await Future.wait<dynamic>([
        api.getEmployees(),
        _governanceService
            .resolveEffectivePolicy('employees', processCode: 'hr.employees.create')
            .catchError((_) => <String, dynamic>{}),
        api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options),
      ]);
      final emps = results[0] as List<dynamic>;
      final pol = results[1] as Map<String, dynamic>;
      final cfgTypes = results[2] as List<String>;
      verifReq = pol['verification_required'] == true;
      canVerify = pol['can_current_user_verify'] == true;
      if (mounted) {
        setState(() {
          _employees = emps;
          _configuredEmployeeTypes = cfgTypes.isNotEmpty ? cfgTypes : EmployeeTypeHelper.options;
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
      'Weekly',
      'Monthly',
    ]);

    List<String> designations = await api.getActiveDesignations().catchError((_) => <String>[]);
    List<String> employeeTypes = await api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options);

    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final wageRateCtrl = TextEditingController();
    final settings = await api.getHrScheduleSettings();
    final double defaultStdHours = (settings['std_hours_per_day'] as num?)?.toDouble() ?? 8.0;
    final double weekWorkingDays = (settings['working_days_per_week'] as num?)?.toDouble() ?? 6.0;
    final String? weeklyOffStr = settings['weekly_off_days_str']?.toString();
    final dailyHoursCtrl = TextEditingController(
      text: defaultStdHours == defaultStdHours.roundToDouble()
          ? defaultStdHours.toInt().toString()
          : defaultStdHours.toString(),
    );
    final permissionRateCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final joiningDateCtrl = TextEditingController(
      text: DateTime.now().toIso8601String().split('T').first,
    );
    final bloodGroupCtrl = TextEditingController();
    final emergencyContactCtrl = TextEditingController();
    final aadhaarCtrl = TextEditingController();

    String selectedDesignation = '';
    String selectedEmployeeType = employeeTypes.isNotEmpty ? employeeTypes.first : EmployeeTypeHelper.companyEmployee;
    String selectedWageType = wageTypes.isNotEmpty ? wageTypes.first : 'Daily';
    String conversionMode = 'auto';
    double autoConversionRate = 0.0;
    PickedDocumentAttachment? pendingPhoto;
    String? errorMessage;
    final coordinator = FormValidationCoordinator();

    if (!mounted) {
      coordinator.dispose();
      return;
    }
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final bool canOverrideRate = cp.isSuperAdmin ||
        cp.hasPermission('hr.employees', 'override_conversion_rate') ||
        FormatService.isConversionRateEditable;

    void recomputeAddAutoRate(StateSetter setDialogState) {
      final wr = double.tryParse(wageRateCtrl.text.trim()) ?? 0.0;
      final dh = double.tryParse(dailyHoursCtrl.text.trim()) ?? 0.0;
      if (wr > 0 && (dh > 0 || selectedWageType.toLowerCase() == 'hourly')) {
        autoConversionRate = CalculationService.computeAutoConversionRate(
          wageType: selectedWageType,
          wageRate: wr,
          dailyWorkingHours: dh,
          workingDaysPerWeek: weekWorkingDays,
          referenceDate: DateTime.now(),
          weeklyOffDaysStr: weeklyOffStr,
        );
      } else {
        autoConversionRate = 0.0;
      }
      if (conversionMode == 'auto') {
        permissionRateCtrl.text = autoConversionRate > 0 ? autoConversionRate.toStringAsFixed(2) : '';
      }
      setDialogState(() {});
    }

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final String unit = getWageRateUnit(selectedWageType);

            return AlertDialog(
              title: const Text('Add Employee'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: SingleChildScrollView(
                  child: Form(
                    key: coordinator.formKey,
                    autovalidateMode: coordinator.autovalidateMode,
                    onChanged: coordinator.onFormChanged,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: AppRequiredLegend(),
                        ),
                        ValidationSummaryBanner(coordinator: coordinator),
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
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.teal.shade200),
                          ),
                          child: Row(
                            children: [
                              _buildEmployeeAvatar(
                                api,
                                name: nameCtrl.text.trim(),
                                previewBytes: pendingPhoto?.bytes,
                                radius: 28,
                                onTap: pendingPhoto != null
                                    ? () => _showEmployeePhotoViewerDialog(
                                          context,
                                          name: nameCtrl.text.trim(),
                                          previewBytes: pendingPhoto!.bytes,
                                        )
                                    : null,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Profile Picture (Optional)',
                                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        OutlinedButton.icon(
                                          key: const Key('add_emp_take_photo_btn'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                          icon: const Icon(Icons.camera_alt_outlined, size: 15),
                                          label: const Text('Take Photo', style: TextStyle(fontSize: 12)),
                                          onPressed: () async {
                                            final picked = await DocumentCaptureHelper.takePhotoWithPreview(context);
                                            if (picked != null) {
                                              setDialogState(() => pendingPhoto = picked);
                                            }
                                          },
                                        ),
                                        OutlinedButton.icon(
                                          key: const Key('add_emp_choose_photo_btn'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                          icon: const Icon(Icons.photo_library_outlined, size: 15),
                                          label: Text(
                                            pendingPhoto != null ? 'Replace' : 'Choose Photo',
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                          onPressed: () async {
                                            final picked = await _pickEmployeePhotoFromFile(context);
                                            if (picked != null) {
                                              setDialogState(() => pendingPhoto = picked);
                                            }
                                          },
                                        ),
                                        if (pendingPhoto != null)
                                          TextButton.icon(
                                            style: TextButton.styleFrom(
                                              foregroundColor: Colors.red,
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                              visualDensity: VisualDensity.compact,
                                            ),
                                            icon: const Icon(Icons.close, size: 15),
                                            label: const Text('Remove', style: TextStyle(fontSize: 12)),
                                            onPressed: () => setDialogState(() => pendingPhoto = null),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextFormField(
                          controller: nameCtrl,
                          decoration: appInputDecoration(
                            label: 'Name',
                            required: true,
                            hintText: 'Enter employee name',
                          ),
                          onChanged: (_) {
                            if (errorMessage != null) setDialogState(() => errorMessage = null);
                          },
                          validator: (v) => AppValidators.requiredText(v, 'Employee Name'),
                        ),
                    const SizedBox(height: 12),
                    SearchableLookupDropdown(
                      key: const Key('emp_add_designation_dropdown'),
                      value: selectedDesignation,
                      items: designations,
                      lookupCategory: 'Designation',
                      labelText: 'Designation',
                      hintText: 'Select Designation',
                      addButtonLabel: '+ Add Designation',
                      onAddPressed: (navCtx) => Navigator.push<String>(
                        navCtx,
                        MaterialPageRoute(
                          builder: (_) => const HrLookupConfigScreen(
                            category: 'Designation',
                            title: 'Designation Configuration',
                            subtitle: 'Settings & Config → HR & Payroll → Designation Configuration',
                            descriptionText:
                                'Add, edit, or activate standardized designations for your employees.',
                            autoOpenAdd: true,
                          ),
                        ),
                      ),
                      onRefreshRequested: () async {
                        final fresh = await api.getActiveDesignations();
                        if (mounted) {
                          setDialogState(() => designations = fresh);
                        }
                        return fresh;
                      },
                      onChanged: (val) {
                        setDialogState(() {
                          selectedDesignation = (val ?? '').trim();
                          if (selectedDesignation.isNotEmpty &&
                              !designations.any((d) => d.toLowerCase() == selectedDesignation.toLowerCase())) {
                            designations = [...designations, selectedDesignation];
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: appInputDecoration(
                        label: 'Phone',
                        hintText: 'Enter 10-digit mobile number',
                      ),
                      validator: (v) => AppValidators.phone(v, required: false),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: addressCtrl,
                      decoration: appInputDecoration(
                        label: 'Address',
                        hintText: 'Enter residential address',
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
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
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Joining Date',
                          border: OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: Icon(Icons.calendar_today),
                        ),
                        child: Text(
                          joiningDateCtrl.text.trim().isEmpty
                              ? 'Select Date'
                              : FormatService.formatDate(joiningDateCtrl.text.trim()),
                        ),
                      ),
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
                    SearchableLookupDropdown(
                      key: const Key('emp_add_type_dropdown'),
                      value: selectedEmployeeType,
                      items: EmployeeTypeHelper.assignableOptions(
                        configured: employeeTypes,
                        currentValue: selectedEmployeeType,
                      ),
                      lookupCategory: 'Employee Type',
                      labelText: 'Employee Type',
                      hintText: 'Select Employee Type',
                      helperText: EmployeeTypeHelper.subtitleHint(selectedEmployeeType),
                      isRequired: true,
                      allowClear: false,
                      addButtonLabel: '+ Add Employee Type',
                      validator: (v) => AppValidators.requiredDropdown(v, 'Employee Type'),
                      onAddPressed: (navCtx) => Navigator.push<String>(
                        navCtx,
                        MaterialPageRoute(
                          builder: (_) => const HrLookupConfigScreen(
                            category: 'Employee Type',
                            title: 'Employee Type Configuration',
                            subtitle: 'Settings & Config → HR & Payroll → Employee Type Configuration',
                            descriptionText:
                                'Configure Employee Types (Company Employee, External Employee, Intern / Trainee, '
                                'Temporary / Seasonal, Consultant, or custom types). New types appear in filters and collapsible groups across Employees and Attendance.',
                            autoOpenAdd: true,
                          ),
                        ),
                      ),
                      onRefreshRequested: () async {
                        final fresh = await api.getActiveEmployeeTypes();
                        if (mounted) {
                          setDialogState(() => employeeTypes = fresh);
                        }
                        return fresh;
                      },
                      onChanged: (val) {
                        final next = (val ?? '').trim();
                        if (next.isNotEmpty) {
                          setDialogState(() {
                            selectedEmployeeType = next;
                            if (!employeeTypes.any((e) => e.toLowerCase() == next.toLowerCase())) {
                              employeeTypes = [...employeeTypes, next];
                            }
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    ContextualLookupDropdown(
                      value: wageTypes.contains(selectedWageType)
                          ? selectedWageType
                          : (wageTypes.isNotEmpty ? wageTypes.first : 'Daily'),
                      labelText: 'Wage Type',
                      isRequired: true,
                      items: wageTypes,
                      lookupCategory: 'Wage Type',
                      validator: (v) => AppValidators.requiredDropdown(v, 'Wage Type'),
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
                          recomputeAddAutoRate(setDialogState);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: dailyHoursCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => recomputeAddAutoRate(setDialogState),
                      decoration: appInputDecoration(
                        label: 'Daily Working Hours',
                        required: true,
                        hintText: 'Enter hours (e.g. 8)',
                        suffixText: 'hrs / day',
                        helperText: 'Working hours per day (0 allowed)',
                      ),
                      validator: (v) => AppValidators.numberField(
                        v,
                        'Daily Working Hours',
                        required: false,
                        allowZero: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: wageRateCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (_) => recomputeAddAutoRate(setDialogState),
                      decoration: appInputDecoration(
                        label: 'Salary / Wage Rate',
                        required: true,
                        hintText: 'Enter wage rate',
                        prefixText: '${FormatService.currencySymbol} ',
                        suffixText: unit,
                        helperText: selectedWageType == 'Hourly'
                            ? 'Salary for 1 hour (e.g. 150, or 0)'
                            : selectedWageType == 'Daily'
                            ? 'Salary for 1 day (e.g. 800, or 0)'
                            : selectedWageType == 'Weekly'
                            ? 'Salary for 1 week (e.g. 4800, or 0)'
                            : 'Salary for 1 calendar month (e.g. 25000, or 0)',
                      ),
                      validator: (v) => AppValidators.numberField(
                        v,
                        'Salary / Wage Rate',
                        required: false,
                        allowZero: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Conversion Rate Mode:',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: conversionMode == 'manual' ? Colors.amber.shade100 : Colors.teal.shade50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: conversionMode == 'manual' ? Colors.amber.shade400 : Colors.teal.shade300,
                                ),
                              ),
                              child: Text(
                                conversionMode == 'manual' ? 'Manual Override' : 'Auto-Calculated',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: conversionMode == 'manual' ? Colors.amber.shade900 : Colors.teal.shade800,
                                ),
                              ),
                            ),
                            if (FormatService.isConversionRateEditable &&
                                (conversionMode != 'manual' || (double.tryParse(permissionRateCtrl.text.trim()) ?? -1) != 0)) ...[
                              const SizedBox(width: 6),
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                                  minimumSize: const Size(0, 24),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  conversionMode = 'manual';
                                  permissionRateCtrl.text = '0';
                                  setDialogState(() {});
                                },
                                child: Text('Set ${FormatService.currencySymbol}0', style: const TextStyle(fontSize: 11)),
                              ),
                            ],
                            if (conversionMode == 'manual') ...[
                              const SizedBox(width: 6),
                              TextButton(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                                  minimumSize: const Size(0, 24),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  conversionMode = 'auto';
                                  recomputeAddAutoRate(setDialogState);
                                },
                                child: Text('Use Auto (${FormatService.currencySymbol}${autoConversionRate.toStringAsFixed(2)})', style: const TextStyle(fontSize: 11)),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const Key('emp_add_conversion_rate_field'),
                      controller: permissionRateCtrl,
                      readOnly: !FormatService.isConversionRateEditable,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (val) {
                        if (!FormatService.isConversionRateEditable) return;
                        final trimmed = val.trim();
                        final parsed = trimmed.isEmpty ? 0.0 : double.tryParse(trimmed);
                        if (parsed != null && (parsed - autoConversionRate).abs() > 0.01) {
                          setDialogState(() => conversionMode = 'manual');
                        } else {
                          setDialogState(() => conversionMode = 'auto');
                        }
                      },
                      decoration: InputDecoration(
                        labelText: 'Conversion Rate (Permission Rate)',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        filled: !FormatService.isConversionRateEditable,
                        prefixText: '${FormatService.currencySymbol} ',
                        suffixText: '/ hr',
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.calculate),
                          tooltip: 'Recalculate Auto Conversion Rate',
                          onPressed: () {
                            conversionMode = 'auto';
                            recomputeAddAutoRate(setDialogState);
                          },
                        ),
                        helperText: FormatService.isConversionRateEditable
                            ? 'Auto = ${FormatService.currencySymbol}${autoConversionRate.toStringAsFixed(2)}/hr (Editable mode active)'
                            : 'Locked by Round-Off Mode (${FormatService.conversionRateRoundOff}) • Auto = ${FormatService.currencySymbol}${autoConversionRate.toStringAsFixed(2)}/hr',
                      ),
                    ),
                  ],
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
                  onPressed: () async {
                    if (!await coordinator.validateAndFocus()) return;
                    if (!context.mounted) return;
                    final name = nameCtrl.text.trim();
                    if (selectedWageType.isEmpty) {
                      setDialogState(
                        () => errorMessage = 'Wage Type is required',
                      );
                      return;
                    }
                    final dhText = dailyHoursCtrl.text.trim();
                    final dailyHrs = dhText.isEmpty ? 0.0 : double.tryParse(dhText);
                    if (dailyHrs == null || dailyHrs < 0) return;
                    final rateText = wageRateCtrl.text.trim();
                    final rate = rateText.isEmpty ? 0.0 : double.tryParse(rateText);
                    if (rate == null || rate < 0) return;
                    final prText = permissionRateCtrl.text.trim();
                    final parsedConv = prText.isEmpty ? (conversionMode == 'manual' ? 0.0 : autoConversionRate) : double.tryParse(prText);
                    if (parsedConv == null || parsedConv < 0) {
                      setDialogState(
                        () => errorMessage = 'Conversion Rate cannot be negative',
                      );
                      return;
                    }
                    if (!canOverrideRate &&
                        !FormatService.isConversionRateEditable &&
                        conversionMode == 'manual' &&
                        parsedConv > 0 &&
                        (parsedConv - autoConversionRate).abs() > 0.01) {
                      setDialogState(
                        () => errorMessage = 'Only ${FormatService.currencySymbol}0 or Auto Conversion Rate is allowed without override permission',
                      );
                      return;
                    }

                    Navigator.pop(context);
                    try {
                      final created = await api.addEmployeeReturningRecord({
                        'name': name,
                        'designation': selectedDesignation,
                        'phone': phoneCtrl.text.trim(),
                        'employee_type': selectedEmployeeType,
                        'wage_type': selectedWageType,
                        'wage_rate': rate,
                        'daily_working_hours': dailyHrs,
                        'permission_rate': conversionMode == 'manual' ? parsedConv : autoConversionRate,
                        'permission_rate_mode': conversionMode,
                        'calculated_permission_rate': autoConversionRate,
                        'address': addressCtrl.text.trim(),
                        'joining_date': joiningDateCtrl.text.trim(),
                        'blood_group': bloodGroupCtrl.text.trim(),
                        'emergency_contact': emergencyContactCtrl.text.trim(),
                        'aadhaar_number': aadhaarCtrl.text.trim(),
                      });
                      final createdId = int.tryParse('${created?['id'] ?? ''}');
                      if (pendingPhoto != null && createdId != null) {
                        try {
                          await api.uploadEmployeeProfilePictureBytes(
                            createdId,
                            pendingPhoto!.bytes,
                            pendingPhoto!.fileName,
                          );
                        } catch (picErr) {
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text('Employee added, but picture upload failed: $picErr'),
                                backgroundColor: Colors.orange.shade800,
                              ),
                            );
                          }
                        }
                      }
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
    ).whenComplete(() => coordinator.dispose());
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
    final api = Provider.of<ApiService>(context, listen: false);
    final canCreate = companyProvider.hasPermission('hr', 'create') ||
        companyProvider.hasPermission('hr', 'manage');
    final canDelete = !companyProvider.isReadOnly &&
        (companyProvider.isSuperAdmin ||
            companyProvider.isCompanyAdmin ||
            companyProvider.hasPermission('hr.employees', 'delete') ||
            companyProvider.hasPermission('hr', 'delete') ||
            companyProvider.hasPermission('hr', 'manage'));
    final categories = _getCategoryOptions(api);
    final activeCategory = categories.any((c) => c.toLowerCase() == _selectedCategory.toLowerCase())
        ? categories.firstWhere((c) => c.toLowerCase() == _selectedCategory.toLowerCase())
        : 'ALL';
    final empTypes = _getEmployeeTypeOptions();
    final activeEmpType = empTypes.any((t) => t.toLowerCase() == _selectedEmployeeType.toLowerCase())
        ? empTypes.firstWhere((t) => t.toLowerCase() == _selectedEmployeeType.toLowerCase())
        : 'ALL';
    final allActiveEmployees = _employees.where(_isEmployeeActive).toList();
    final partitioned = EmployeeTypeHelper.partitionAndGroup(
      _employees,
      selectedCategory: activeCategory,
      selectedEmployeeType: activeEmpType,
      searchQuery: _searchQuery,
      configuredOrder: _configuredEmployeeTypes,
    );
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final hasSpecificNonCompanyFilter = activeEmpType != 'ALL' && activeEmpType != EmployeeTypeHelper.companyEmployee;

    Widget buildEmployeeCard(dynamic emp, {bool isInactiveCard = false}) {
      final wageType = _normalizeWageType(emp['wage_type']);
      final empType = EmployeeTypeHelper.normalize(emp['employee_type']);
      final wageRate = emp['wage_rate'];
      final isDark = Theme.of(context).brightness == Brightness.dark;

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
        color: isInactiveCard
            ? (Theme.of(context).brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.grey.shade50)
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        child: ListTile(
          onTap: () => _openEmployeeDetails(emp),
          leading: _buildEmployeeAvatar(
            api,
            name: (emp['name'] ?? '').toString(),
            profilePicUrl: emp['profile_pic']?.toString(),
            radius: 22,
            onTap: (emp['profile_pic'] != null && emp['profile_pic'].toString().trim().isNotEmpty)
                ? () => _showEmployeePhotoViewerDialog(
                      context,
                      name: (emp['name'] ?? '').toString(),
                      profilePicUrl: emp['profile_pic'].toString(),
                    )
                : () => _openEmployeeDetails(emp),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  emp['name'] ?? '',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: isInactiveCard ? Colors.grey.shade700 : null,
                  ),
                ),
              ),
              if (isInactiveCard)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade400),
                  ),
                  child: Text(
                    'Inactive',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade800,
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
              Text('${emp['designation']} • ${emp['phone']}'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: EmployeeTypeHelper.badgeColor(empType, isDark: isDark),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: EmployeeTypeHelper.textColor(empType, isDark: isDark).withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      empType,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EmployeeTypeHelper.textColor(empType, isDark: isDark),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: badgeBorderColor),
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
                  Text(
                    formatWageRate(wageType, wageRate),
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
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
              if (canDelete)
                IconButton(
                  key: Key('emp_delete_${emp['id']}'),
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                  tooltip: 'Delete Employee',
                  onPressed: () => _deleteSingleEmployee(emp as Map<String, dynamic>),
                ),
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
    }

    return _isLoading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                child: SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (canCreate)
                        ElevatedButton.icon(
                          onPressed: _showAddDialog,
                          icon: const Icon(Icons.person_add),
                          label: const Text('Add Employee'),
                        ),
                      if (_isVerificationEnabled && _canCurrentUserVerify)
                        OutlinedButton.icon(
                          onPressed: _verifyAllEmployees,
                          icon: const Icon(Icons.verified_user, color: Colors.indigo),
                          label: const Text('Verify All Employees'),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                child: TextField(
                  key: const Key('emp_list_search_field'),
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search employees by name, designation, phone, type...',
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
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: AppStandardDropdown<String>(
                        key: const Key('emp_category_filter_dropdown'),
                        value: activeCategory,
                        items: categories,
                        labelText: 'Employee Category',
                        hintText: 'Select Employee Category',
                        itemLabel: (cat) {
                          final count = allActiveEmployees
                              .where((e) => _matchesEmployeeFilters(e, activeCategory: cat, activeEmpType: activeEmpType))
                              .length;
                          return '$cat ($count)';
                        },
                        onChanged: (v) {
                          if (v != null) setState(() => _selectedCategory = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppStandardDropdown<String>(
                        key: const Key('emp_type_filter_dropdown'),
                        value: activeEmpType,
                        items: empTypes,
                        labelText: 'Employee Type',
                        hintText: 'Select Employee Type',
                        itemLabel: (et) {
                          final count = allActiveEmployees
                              .where((e) => _matchesEmployeeFilters(e, activeCategory: activeCategory, activeEmpType: et))
                              .length;
                          return '$et ($count)';
                        },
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
                                  ? 'No employees found. Add one above.'
                                  : (activeCategory != 'ALL'
                                      ? 'No $activeCategory employees found.'
                                      : 'No matching employees found.'),
                            ),
                            if (_employees.isNotEmpty &&
                                (activeCategory != 'ALL' || activeEmpType != 'ALL' || _searchQuery.trim().isNotEmpty)) ...[
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() {
                                    _selectedCategory = 'ALL';
                                    _selectedEmployeeType = 'ALL';
                                    _searchQuery = '';
                                  });
                                },
                                child: const Text('Show ALL'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          if (partitioned.companyActive.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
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
                            ...partitioned.companyActive.map((emp) => buildEmployeeCard(emp)),
                          ] else if (activeEmpType == 'ALL' || activeEmpType == EmployeeTypeHelper.companyEmployee) ...[
                            if (partitioned.otherActiveGroups.isEmpty && partitioned.inactive.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        activeCategory == 'ALL'
                                            ? 'No active Company Employees.'
                                            : 'No $activeCategory Company Employees.',
                                        style: const TextStyle(color: Colors.grey),
                                      ),
                                      if (activeCategory != 'ALL') ...[
                                        const SizedBox(height: 6),
                                        TextButton(
                                          onPressed: () => setState(() => _selectedCategory = 'ALL'),
                                          child: const Text('Show ALL'),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                          ],
                          for (final grp in partitioned.otherActiveGroups)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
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
                                  key: Key('emp_group_${grp.groupKey}_${hasSearch || hasSpecificNonCompanyFilter}'),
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
                                    ...grp.employees.map((emp) => buildEmployeeCard(emp)),
                                    const SizedBox(height: 6),
                                  ],
                                ),
                              ),
                            ),
                          if (partitioned.inactive.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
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
                                  key: Key('inactive_employees_section_$hasSearch'),
                                  initiallyExpanded: hasSearch,
                                  leading: Icon(Icons.person_off_outlined, color: Colors.grey.shade700),
                                  title: Text(
                                    'Inactive Employees (${partitioned.inactive.length})',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: Theme.of(context).brightness == Brightness.dark
                                          ? Colors.grey.shade200
                                          : Colors.grey.shade800,
                                    ),
                                  ),
                                  subtitle: const Text(
                                    'Tap to view inactive employees and their preserved history',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                  children: [
                                    ...partitioned.inactive.map((emp) => buildEmployeeCard(emp, isInactiveCard: true)),
                                    const SizedBox(height: 6),
                                  ],
                                ),
                              ),
                            ),
                        ],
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
  String _selectedDesignation = '';
  List<String> _designations = [];
  List<String> _employeeTypes = List<String>.from(EmployeeTypeHelper.options);
  late TextEditingController _phoneCtrl;
  late TextEditingController _wageRateCtrl;
  late TextEditingController _dailyHoursCtrl;
  late TextEditingController _permissionRateCtrl;
  late String _selectedWageType;
  late String _selectedEmployeeType;
  String _permissionRateMode = 'auto';
  double _autoCalculatedRate = 0.0;
  double _weekWorkingDays = 6.0;
  String? _weeklyOffStr;
  late TextEditingController _addressCtrl;
  late TextEditingController _joiningDateCtrl;
  late TextEditingController _bloodGroupCtrl;
  late TextEditingController _emergencyContactCtrl;
  late TextEditingController _aadhaarCtrl;
  bool _isActive = true;
  String? _profilePicUrl;
  bool _isUploadingPhoto = false;

  // Accounts state
  List<Map<String, dynamic>> _accountHistory = [];
  List<Map<String, dynamic>> _payrollHistory = [];
  Map<String, dynamic>? _advanceLedgerPeriod;
  double _advanceBalance = 0.0;
  double _payrollBalanceDue = 0.0;
  final TextEditingController _advanceAmountCtrl = TextEditingController();
  final TextEditingController _advanceRemarksCtrl = TextEditingController();
  DateTime _selectedAdvanceDate = DateTime.now();
  String _selectedPaymentAccountType = 'Cash';
  List<Map<String, dynamic>> _paymentAccounts = [];
  String? _selectedRealPaymentAccount;
  bool _useAdvanceMultiSplits = false;
  final List<PaymentSplitEntry> _advanceSplitEntries = [];
  VoidCallback? _syncListener;
  VoidCallback? _formatListener;
  final FormValidationCoordinator _infoCoordinator = FormValidationCoordinator();
  final FormValidationCoordinator _advanceCoordinator = FormValidationCoordinator();

  @override
  void initState() {
    super.initState();
    _empData = Map<String, dynamic>.from(widget.employee);
    _initEditForm();
    _loadAccountData();
    _syncListener = () {
      if (mounted && !_isLoading) {
        _loadAccountData();
      }
    };
    _formatListener = () {
      if (mounted) {
        setState(() {
          _recomputeEditAutoRate();
        });
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
    FormatService.instance.addListener(_formatListener!);
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    if (_formatListener != null) {
      FormatService.instance.removeListener(_formatListener!);
    }
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _wageRateCtrl.dispose();
    _dailyHoursCtrl.dispose();
    _permissionRateCtrl.dispose();
    _addressCtrl.dispose();
    _joiningDateCtrl.dispose();
    _bloodGroupCtrl.dispose();
    _emergencyContactCtrl.dispose();
    _aadhaarCtrl.dispose();
    _advanceAmountCtrl.dispose();
    _advanceRemarksCtrl.dispose();
    _infoCoordinator.dispose();
    _advanceCoordinator.dispose();
    for (final s in _advanceSplitEntries) {
      s.dispose();
    }
    super.dispose();
  }

  void _initEditForm() {
    final emp = _empData;
    _nameCtrl = TextEditingController(text: emp['name']?.toString() ?? '');
    _selectedDesignation = (emp['designation']?.toString() ?? '').trim();
    _phoneCtrl = TextEditingController(text: emp['phone']?.toString() ?? '');
    final wt = (emp['wage_type']?.toString() ?? '').trim();
    _selectedWageType = wt.isEmpty ? 'Daily' : wt;
    _selectedEmployeeType = EmployeeTypeHelper.normalize(emp['employee_type']);
    final rawDh = emp['daily_working_hours'];
    final dh = (rawDh as num?)?.toDouble() ?? 8.0;
    _dailyHoursCtrl = TextEditingController(
      text: dh >= 0 ? dh.toStringAsFixed(dh == dh.roundToDouble() ? 0 : 2) : '8',
    );
    final wr = (emp['wage_rate'] as num?)?.toDouble() ?? 0.0;
    _wageRateCtrl = TextEditingController(
      text: wr >= 0 ? wr.toStringAsFixed(wr == wr.roundToDouble() ? 0 : 2) : '0',
    );
    _autoCalculatedRate = CalculationService.computeAutoConversionRate(
      wageType: _selectedWageType,
      wageRate: wr,
      dailyWorkingHours: dh >= 0 ? dh : 8.0,
      workingDaysPerWeek: _weekWorkingDays,
      referenceDate: DateTime.now(),
      weeklyOffDaysStr: _weeklyOffStr,
    );
    final pr = (emp['permission_rate'] as num?)?.toDouble() ?? 0.0;
    final storedMode = (emp['permission_rate_mode']?.toString() ?? '').trim().toLowerCase();
    if (storedMode == 'manual' || (storedMode.isEmpty && emp['permission_rate'] != null && (pr - _autoCalculatedRate).abs() > 0.05)) {
      _permissionRateMode = 'manual';
    } else {
      _permissionRateMode = 'auto';
    }
    final effPr = (_permissionRateMode == 'manual' && pr >= 0) ? pr : _autoCalculatedRate;
    _permissionRateCtrl = TextEditingController(
      text: effPr == 0 ? '0' : effPr.toStringAsFixed(2),
    );
    _addressCtrl = TextEditingController(
      text: emp['address']?.toString() ?? '',
    );
    _joiningDateCtrl = TextEditingController(
      text: emp['joining_date']?.toString() ?? '',
    );
    _profilePicUrl = emp['profile_pic']?.toString();
    _bloodGroupCtrl = TextEditingController(
      text: emp['blood_group']?.toString() ?? '',
    );
    _emergencyContactCtrl = TextEditingController(
      text: emp['emergency_contact']?.toString() ?? '',
    );
    _aadhaarCtrl = TextEditingController(
      text: emp['aadhaar_number']?.toString() ?? '',
    );
    final rawAct = emp['is_active'];
    if (rawAct == null) {
      _isActive = true;
    } else if (rawAct is bool) {
      _isActive = rawAct;
    } else if (rawAct is num) {
      _isActive = rawAct != 0;
    } else {
      final s = rawAct.toString().trim().toLowerCase();
      _isActive = s != 'false' && s != '0' && s != 'inactive';
    }
    // Load company schedule settings asynchronously for exact weekly off / working days
    Future.microtask(() async {
      if (!mounted) return;
      final api = Provider.of<ApiService>(context, listen: false);
      final s = await api.getHrScheduleSettings();
      if (!mounted) return;
      setState(() {
        _weekWorkingDays = (s['working_days_per_week'] as num?)?.toDouble() ?? 6.0;
        _weeklyOffStr = s['weekly_off_days_str']?.toString();
        _recomputeEditAutoRate();
      });
    });
  }

  void _recomputeEditAutoRate() {
    final wr = double.tryParse(_wageRateCtrl.text.trim()) ?? 0.0;
    final dh = double.tryParse(_dailyHoursCtrl.text.trim()) ?? 0.0;
    if (wr > 0 && (dh > 0 || _selectedWageType.toLowerCase() == 'hourly')) {
      _autoCalculatedRate = CalculationService.computeAutoConversionRate(
        wageType: _selectedWageType,
        wageRate: wr,
        dailyWorkingHours: dh,
        workingDaysPerWeek: _weekWorkingDays,
        referenceDate: DateTime.now(),
        weeklyOffDaysStr: _weeklyOffStr,
      );
    } else {
      _autoCalculatedRate = 0.0;
    }
    if (_permissionRateMode == 'auto') {
      _permissionRateCtrl.text = _autoCalculatedRate > 0 ? _autoCalculatedRate.toStringAsFixed(2) : '0';
    }
  }

  Future<void> _loadAccountData() async {
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final empIdRaw = _empData['id'];
      final int empIdInt = empIdRaw is int ? empIdRaw : (int.tryParse(empIdRaw.toString()) ?? 0);
      final history = await api.getEmployeeAccountHistory(empIdRaw);
      final payrolls = await api.getEmployeePayrolls(empIdRaw);
      final advPeriodLedger = empIdInt > 0 ? await api.getEmployeeAdvanceLedger(empIdInt) : null;
      final balance = (advPeriodLedger != null && advPeriodLedger['current_advance_balance'] != null)
          ? (advPeriodLedger['current_advance_balance'] as num).toDouble()
          : await api.getEmployeeAdvanceBalance(empIdRaw);
      final accounts = await api.getAppConfigurations(category: 'Payment Account', status: 'Active');
      final activeDesigs = await api.getActiveDesignations().catchError((_) => <String>[]);
      final activeEmpTypes = await api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options);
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
          _advanceLedgerPeriod = advPeriodLedger;
          _advanceBalance = balance;
          _payrollBalanceDue = balanceDue.roundToDouble();
          _paymentAccounts = accounts;
          _designations = activeDesigs;
          if (activeEmpTypes.isNotEmpty) {
            _employeeTypes = activeEmpTypes;
          }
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
    if (!await _infoCoordinator.validateAndFocus()) return;
    if (!mounted) return;
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final bool isVerifLocked =
        (_empData['is_verified'] == true || _empData['is_locked'] == true) &&
        !cp.isCompanyAdmin &&
        !cp.hasPermission('hr', 'manage');
    final bool canEditComp = !cp.isReadOnly &&
        !isVerifLocked &&
        (cp.isSuperAdmin ||
            cp.isCompanyAdmin ||
            cp.hasPermission('hr', 'manage') ||
            cp.hasPermission('hr.employees', 'configure_compensation') ||
            cp.hasPermission('hr.employees', 'edit') ||
            cp.hasPermission('hr', 'update'));
    final bool canOverrideConv = !cp.isReadOnly &&
        !isVerifLocked &&
        (cp.isSuperAdmin ||
            cp.isCompanyAdmin ||
            cp.hasPermission('hr', 'manage') ||
            cp.hasPermission('hr.employees', 'override_conversion_rate') ||
            FormatService.isConversionRateEditable);

    final dhText = _dailyHoursCtrl.text.trim();
    final dailyHours = dhText.isEmpty ? 0.0 : double.tryParse(dhText);
    if (canEditComp && (dailyHours == null || dailyHours < 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daily Working Hours cannot be negative')),
      );
      return;
    }
    final wrText = _wageRateCtrl.text.trim();
    final rate = wrText.isEmpty ? 0.0 : double.tryParse(wrText);
    if (canEditComp && (rate == null || rate < 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid Wage Rate (0 or greater)'),
        ),
      );
      return;
    }
    final prText = _permissionRateCtrl.text.trim();
    final parsedConv = prText.isEmpty
        ? (_permissionRateMode == 'manual' ? 0.0 : _autoCalculatedRate)
        : double.tryParse(prText);
    if (canEditComp && (parsedConv == null || parsedConv < 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conversion Rate cannot be negative')),
      );
      return;
    }
    if (canEditComp &&
        !canOverrideConv &&
        !FormatService.isConversionRateEditable &&
        _permissionRateMode == 'manual' &&
        (parsedConv ?? 0.0) > 0 &&
        ((parsedConv ?? 0.0) - _autoCalculatedRate).abs() > 0.01) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Only ${FormatService.currencySymbol}0 or Auto Conversion Rate is allowed without override permission'),
        ),
      );
      return;
    }

    // If source salary settings changed while conversion rate is manually overridden, confirm with user
    final oldWt = (_empData['wage_type']?.toString() ?? 'Daily').trim();
    final oldWr = (_empData['wage_rate'] as num?)?.toDouble() ?? 0.0;
    final oldDh = (_empData['daily_working_hours'] as num?)?.toDouble() ?? 8.0;
    final sourceChanged = canEditComp &&
        ((_selectedWageType != oldWt) ||
            ((rate ?? oldWr) - oldWr).abs() > 0.01 ||
            ((dailyHours ?? oldDh) - oldDh).abs() > 0.01);
    if (sourceChanged && _permissionRateMode == 'manual' && mounted) {
      final canResetOrKeep = canOverrideConv || FormatService.isConversionRateEditable || ((parsedConv ?? 0.0) == 0);
      if (canResetOrKeep) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Update Conversion Rate?'),
            content: SingleChildScrollView(
              child: Text(
                'Salary or Daily Working Hours changed while Conversion Rate is manually overridden '
                '(${FormatService.currencySymbol}${_permissionRateCtrl.text}/hr).\n\n'
                'Would you like to update it to the new Auto-Calculated rate (${FormatService.currencySymbol}${_autoCalculatedRate.toStringAsFixed(2)}/hr) or keep your manual override?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'keep'),
                child: const Text('Keep Manual Override'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, 'auto'),
                child: const Text('Update to Auto Rate'),
              ),
            ],
          ),
        );
        if (choice == 'auto') {
          setState(() {
            _permissionRateMode = 'auto';
            _recomputeEditAutoRate();
          });
        }
      }
    }

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
      final finalPrText = _permissionRateCtrl.text.trim();
      final finalConv = finalPrText.isEmpty
          ? (_permissionRateMode == 'manual' ? 0.0 : _autoCalculatedRate)
          : (double.tryParse(finalPrText) ?? _autoCalculatedRate);
      final updatedData = <String, dynamic>{
        'name': _nameCtrl.text.trim(),
        'designation': _selectedDesignation,
        'phone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'joining_date': _joiningDateCtrl.text.trim(),
        'blood_group': _bloodGroupCtrl.text.trim(),
        'emergency_contact': _emergencyContactCtrl.text.trim(),
        'aadhaar_number': _aadhaarCtrl.text.trim(),
        'employee_type': _selectedEmployeeType,
        'is_active': _isActive,
        if (canEditComp) ...{
          'wage_type': _selectedWageType,
          'wage_rate': rate ?? oldWr,
          'daily_working_hours': dailyHours ?? oldDh,
          'permission_rate': _permissionRateMode == 'manual' ? finalConv : _autoCalculatedRate,
          'permission_rate_mode': _permissionRateMode,
          'calculated_permission_rate': _autoCalculatedRate,
        },
      };
      await api.updateEmployee(empId, updatedData);
      if (mounted) {
        setState(() {
          _empData.addAll(updatedData);
          _recomputeEditAutoRate();
        });
      } else {
        _empData.addAll(updatedData);
      }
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

    if (!await _advanceCoordinator.validateAndFocus()) return;
    if (!mounted) return;
    final amount = _useAdvanceMultiSplits
        ? PaymentSplitsHelper.totalAmount(_advanceSplitEntries)
        : (double.tryParse(_advanceAmountCtrl.text) ?? 0.0);
    if (amount <= 0) return;

    List<Map<String, dynamic>>? splitsPayload;
    if (_useAdvanceMultiSplits) {
      final splitErr = PaymentSplitsHelper.validate(
        _advanceSplitEntries,
        expectedTotal: amount,
        requireAtLeastOnePositive: true,
      );
      if (splitErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(splitErr), backgroundColor: Colors.red.shade700),
        );
        return;
      }
      splitsPayload = PaymentSplitsHelper.toPayloadList(_advanceSplitEntries);
    }

    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final date = _selectedAdvanceDate.toIso8601String().split('T').first;
      final empId = int.tryParse(_empData['id'].toString()) ?? _empData['id'] as int;
      await api.addEmployeeAdvance(
        empId,
        amount,
        date,
        paymentAccount: _useAdvanceMultiSplits
            ? (PaymentSplitsHelper.summarize(_advanceSplitEntries))
            : (_selectedRealPaymentAccount ?? 'Cash'),
        paymentAccountType: _selectedPaymentAccountType,
        remarks: _advanceRemarksCtrl.text.trim(),
        paymentSplits: splitsPayload,
      );
      _advanceAmountCtrl.clear();
      _advanceRemarksCtrl.clear();
      for (final s in _advanceSplitEntries) {
        s.dispose();
      }
      _advanceSplitEntries.clear();
      setState(() {
        _useAdvanceMultiSplits = false;
        _selectedAdvanceDate = DateTime.now();
      });
      await _loadAccountData();
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _editAdvanceEntry(Map<String, dynamic> item) async {
    final int? wageId = (item['wage_id'] as num?)?.toInt();
    if (wageId == null || wageId <= 0) return;

    final parsedSplits = PaymentSplitsHelper.parseSplitsFromDetail(item['detail']);
    bool editUseMulti = parsedSplits.length > 1;
    final List<PaymentSplitEntry> editSplits = parsedSplits.isNotEmpty
        ? parsedSplits
            .map(
              (sp) => PaymentSplitEntry(
                paymentAccountId: int.tryParse(sp['payment_account_id']?.toString() ?? ''),
                paymentAccountName: sp['payment_account']?.toString(),
                paymentMode: sp['payment_mode']?.toString() ?? 'Cash',
                initialAmount: (((sp['amount'] as num?)?.toDouble() ?? 0.0)).toStringAsFixed(2),
                initialReference: (sp['reference_no'] ?? '').toString(),
              ),
            )
            .toList()
        : <PaymentSplitEntry>[];

    final amountCtrl = TextEditingController(
      text: ((item['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2),
    );
    DateTime pickedDate = DateTime.tryParse(item['date']?.toString() ?? '') ?? DateTime.now();
    String selectedAccount = item['payment_account']?.toString() ??
        _selectedRealPaymentAccount ??
        (_paymentAccounts.isNotEmpty ? _paymentAccounts.first['name'].toString() : 'Cash');
    final accountNames = <String>{
      ..._paymentAccounts.map((a) => a['name'].toString()),
      if (selectedAccount.isNotEmpty) selectedAccount,
    }.toList();
    final apiForModes = Provider.of<ApiService>(context, listen: false);
    final List<String> modeNames = apiForModes.getConfigList('Payment Mode', const [
      'Cash',
      'UPI',
      'Bank Transfer',
      'NEFT',
      'RTGS',
      'Cheque',
      'Other',
    ]);
    String selectedMode = (parsedSplits.isNotEmpty
            ? parsedSplits.first['payment_mode']?.toString()
            : (item['payment_mode'] ?? item['subcategory'])?.toString()) ??
        (modeNames.isNotEmpty ? modeNames.first : 'Cash');
    if (selectedMode.trim().isEmpty) {
      selectedMode = modeNames.isNotEmpty ? modeNames.first : 'Cash';
    } else if (!modeNames.contains(selectedMode)) {
      modeNames.insert(0, selectedMode);
    }
    final remarksCtrl = TextEditingController(
      text: (item['remarks'] ?? '').toString(),
    );

    final editCoord = FormValidationCoordinator();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Edit Employee Advance'),
          content: SingleChildScrollView(
            child: Form(
              key: editCoord.formKey,
              autovalidateMode: editCoord.autovalidateMode,
              onChanged: editCoord.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: AppRequiredLegend(),
                  ),
                  ValidationSummaryBanner(coordinator: editCoord),
                  TextFormField(
                    controller: amountCtrl,
                    readOnly: editUseMulti,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: appInputDecoration(
                      label: editUseMulti ? 'Total Advance Amount (Auto)' : 'Advance Amount',
                      required: true,
                      hintText: 'Enter advance amount',
                      prefixText: '${FormatService.currencySymbol} ',
                    ),
                    validator: (v) => AppValidators.numberField(
                      v,
                      'Advance Amount',
                      required: true,
                      allowZero: false,
                    ),
                  ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Date: ${FormatService.formatDate(pickedDate)}'),
                  trailing: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: pickedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (d != null) setDlgState(() => pickedDate = d);
                  },
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      setDlgState(() {
                        editUseMulti = !editUseMulti;
                        if (editUseMulti && editSplits.isEmpty) {
                          final matchedAcc = _paymentAccounts.cast<Map<String, dynamic>?>().firstWhere(
                                (a) => (a?['name'] ?? '').toString() == selectedAccount,
                                orElse: () => null,
                              );
                          editSplits.add(
                            PaymentSplitEntry(
                              paymentAccountId: int.tryParse(matchedAcc?['id']?.toString() ?? ''),
                              paymentAccountName: selectedAccount,
                              paymentMode: selectedMode,
                              initialAmount: amountCtrl.text.trim(),
                            ),
                          );
                        }
                      });
                    },
                    icon: Icon(editUseMulti ? Icons.looks_one_outlined : Icons.call_split, size: 16),
                    label: Text(editUseMulti ? 'Use Single Account' : 'Split Across Multiple Accounts', style: const TextStyle(fontSize: 12)),
                  ),
                ),
                if (editUseMulti)
                  PaymentSplitsEditor(
                    keyPrefix: 'emp_edit_adv_splits',
                    entries: editSplits,
                    accounts: _paymentAccounts,
                    paymentModes: modeNames,
                    showPaymentMode: true,
                    showReference: true,
                    onAddRow: () => setDlgState(() => editSplits.add(PaymentSplitEntry(paymentMode: selectedMode))),
                    onRemoveRow: (i) {
                      if (editSplits.length <= 1) return;
                      editSplits.removeAt(i).dispose();
                      amountCtrl.text = PaymentSplitsHelper.totalAmount(editSplits).toStringAsFixed(2);
                      setDlgState(() {});
                    },
                    onChanged: () {
                      amountCtrl.text = PaymentSplitsHelper.totalAmount(editSplits).toStringAsFixed(2);
                      setDlgState(() {});
                    },
                  )
                else ...[
                  AppStandardDropdown<String>(
                    value: selectedAccount,
                    items: accountNames,
                    labelText: 'Payment Account',
                    hintText: 'Select Payment Account',
                    onChanged: (v) {
                      if (v != null) setDlgState(() => selectedAccount = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  ContextualLookupDropdown(
                    key: const Key('emp_edit_adv_payment_mode_dropdown'),
                    value: selectedMode,
                    items: modeNames,
                    lookupCategory: 'Payment Mode',
                    labelText: 'Payment Mode',
                    onChanged: (v) {
                      if (v != null && v.trim().isNotEmpty) {
                        setDlgState(() => selectedMode = v.trim());
                      }
                    },
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: remarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Remarks (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (!await editCoord.validateAndFocus()) return;
                if (!ctx.mounted) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
    editCoord.dispose();
    if (confirmed != true || !mounted) {
      for (final s in editSplits) {
        s.dispose();
      }
      return;
    }

    final parsedAmt = editUseMulti
        ? PaymentSplitsHelper.totalAmount(editSplits)
        : double.tryParse(amountCtrl.text.trim());
    if (parsedAmt == null || parsedAmt <= 0) {
      for (final s in editSplits) {
        s.dispose();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid positive amount')),
      );
      return;
    }
    List<Map<String, dynamic>>? editSplitsPayload;
    if (editUseMulti) {
      final err = PaymentSplitsHelper.validate(editSplits, expectedTotal: parsedAmt);
      if (err != null) {
        for (final s in editSplits) {
          s.dispose();
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err), backgroundColor: Colors.red.shade700),
        );
        return;
      }
      editSplitsPayload = PaymentSplitsHelper.toPayloadList(editSplits);
    }
    for (final s in editSplits) {
      s.dispose();
    }

    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.updateEmployeeAdvance(wageId, {
        'amount': parsedAmt,
        'date': pickedDate.toIso8601String().split('T').first,
        if (editSplitsPayload != null) 'payment_splits': editSplitsPayload,
        'payment_account': selectedAccount,
        'payment_mode': selectedMode,
        'remarks': remarksCtrl.text.trim(),
      });
      await _loadAccountData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Advance updated and Daily Ledger synced.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update advance: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _deleteAdvanceEntry(Map<String, dynamic> item) async {
    final int? wageId = (item['wage_id'] as num?)?.toInt();
    if (wageId == null || wageId <= 0) return;

    final double amount = (item['amount'] as num?)?.toDouble() ?? 0.0;
    final String date = item['date']?.toString() ?? '';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Employee Advance?'),
        content: SingleChildScrollView(
          child: Text(
            'Delete Advance of ${FormatService.currencySymbol}${amount.toStringAsFixed(2)} dated $date?\n\n'
            '• This advance entry will be removed from Employee Account Ledger.\n'
            '• The linked Daily Ledger transaction will also be removed and payment account balance recalculated.',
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

    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteEmployeeAdvance(wageId);
      await _loadAccountData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Advance deleted and Daily Ledger synced.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to delete advance: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _deletePayrollSettlement(Map<String, dynamic> item) async {
    final int? pid = (item['payroll_id'] as num?)?.toInt();
    if (pid == null || pid <= 0) return;

    final String date = item['date']?.toString() ?? '';
    final String purpose = item['description']?.toString() ?? 'Payroll Settlement';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $purpose Entry?'),
        content: SingleChildScrollView(
          child: Text(
            'Delete Account Ledger $purpose entry for Payroll #$pid dated $date?\n\n'
            '• The payroll settlement and linked Daily Ledger transaction will be removed.\n'
            '• Employee Advance balance & Payment Account balance will be recalculated.\n'
            '• Payroll #$pid will return to Unpaid (blocked if Verified/Locked).',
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

    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deletePayrollSettlement(pid);
      await _loadAccountData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Account Ledger settlement deleted and balances recalculated.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cannot delete settlement: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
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
      'Weekly',
      'Monthly',
    ]);
    // Preserve existing wage type instead of overwriting custom/legacy values
    if (_selectedWageType.isNotEmpty && !wageTypes.contains(_selectedWageType)) {
      wageTypes = [...wageTypes, _selectedWageType];
    } else if (_selectedWageType.isEmpty) {
      _selectedWageType = wageTypes.isNotEmpty ? wageTypes.first : 'Daily';
    }

    return StatefulBuilder(
      builder: (context, setTabState) {
        final String unit = getWageRateUnit(_selectedWageType);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _infoCoordinator.formKey,
            autovalidateMode: _infoCoordinator.autovalidateMode,
            onChanged: _infoCoordinator.onFormChanged,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: AppRequiredLegend(),
                ),
                ValidationSummaryBanner(coordinator: _infoCoordinator),
                Builder(
                  builder: (photoCtx) {
                    final cp = Provider.of<CompanyProvider>(photoCtx, listen: false);
                    final canEditPhoto = !cp.isReadOnly &&
                        (cp.isSuperAdmin ||
                            cp.isCompanyAdmin ||
                            cp.hasPermission('hr', 'update') ||
                            cp.hasPermission('hr', 'manage') ||
                            cp.hasPermission('hr.employees', 'edit'));
                    final empId = int.tryParse('${_empData['id'] ?? ''}');
                    final hasPic = _profilePicUrl != null && _profilePicUrl!.trim().isNotEmpty;
                    return Container(
                      key: const Key('employee_edit_photo_card'),
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Row(
                        children: [
                          _buildEmployeeAvatar(
                            api,
                            name: _nameCtrl.text.trim(),
                            profilePicUrl: _profilePicUrl,
                            radius: 32,
                            onTap: hasPic
                                ? () => _showEmployeePhotoViewerDialog(
                                      photoCtx,
                                      name: _nameCtrl.text.trim(),
                                      profilePicUrl: _profilePicUrl,
                                    )
                                : null,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Employee Profile Picture (Optional)',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                ),
                                const SizedBox(height: 4),
                                if (_isUploadingPhoto)
                                  const LinearProgressIndicator(minHeight: 3)
                                else
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      if (hasPic)
                                        ActionChip(
                                          key: const Key('emp_photo_view_btn'),
                                          avatar: const Icon(Icons.zoom_in, size: 16),
                                          label: const Text('View / Download', style: TextStyle(fontSize: 12)),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => _showEmployeePhotoViewerDialog(
                                            photoCtx,
                                            name: _nameCtrl.text.trim(),
                                            profilePicUrl: _profilePicUrl,
                                          ),
                                        ),
                                      if (canEditPhoto && empId != null) ...[
                                        ActionChip(
                                          key: const Key('emp_photo_take_btn'),
                                          avatar: const Icon(Icons.camera_alt_outlined, size: 16),
                                          label: const Text('Take Photo', style: TextStyle(fontSize: 12)),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () async {
                                            final picked = await DocumentCaptureHelper.takePhotoWithPreview(photoCtx);
                                            if (picked == null) return;
                                            setState(() => _isUploadingPhoto = true);
                                            setTabState(() {});
                                            try {
                                              final newUrl = await api.uploadEmployeeProfilePictureBytes(
                                                empId,
                                                picked.bytes,
                                                picked.fileName,
                                              );
                                              if (mounted) {
                                                setState(() {
                                                  _profilePicUrl = newUrl;
                                                  _empData['profile_pic'] = newUrl;
                                                  _isUploadingPhoto = false;
                                                });
                                                setTabState(() {});
                                                widget.onEmployeeUpdated();
                                              }
                                            } catch (e) {
                                              if (mounted) {
                                                setState(() => _isUploadingPhoto = false);
                                                setTabState(() {});
                                                ScaffoldMessenger.of(photoCtx).showSnackBar(
                                                  SnackBar(content: Text('$e'), backgroundColor: Colors.red),
                                                );
                                              }
                                            }
                                          },
                                        ),
                                        ActionChip(
                                          key: const Key('emp_photo_choose_btn'),
                                          avatar: const Icon(Icons.photo_library_outlined, size: 16),
                                          label: Text(
                                            hasPic ? 'Replace Picture' : 'Choose Photo',
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () async {
                                            final picked = await _pickEmployeePhotoFromFile(photoCtx);
                                            if (picked == null) return;
                                            setState(() => _isUploadingPhoto = true);
                                            setTabState(() {});
                                            try {
                                              final newUrl = await api.uploadEmployeeProfilePictureBytes(
                                                empId,
                                                picked.bytes,
                                                picked.fileName,
                                              );
                                              if (mounted) {
                                                setState(() {
                                                  _profilePicUrl = newUrl;
                                                  _empData['profile_pic'] = newUrl;
                                                  _isUploadingPhoto = false;
                                                });
                                                setTabState(() {});
                                                widget.onEmployeeUpdated();
                                              }
                                            } catch (e) {
                                              if (mounted) {
                                                setState(() => _isUploadingPhoto = false);
                                                setTabState(() {});
                                                ScaffoldMessenger.of(photoCtx).showSnackBar(
                                                  SnackBar(content: Text('$e'), backgroundColor: Colors.red),
                                                );
                                              }
                                            }
                                          },
                                        ),
                                        if (hasPic)
                                          ActionChip(
                                            key: const Key('emp_photo_delete_btn'),
                                            avatar: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                                            label: const Text(
                                              'Remove',
                                              style: TextStyle(fontSize: 12, color: Colors.red),
                                            ),
                                            visualDensity: VisualDensity.compact,
                                            onPressed: () async {
                                              setState(() => _isUploadingPhoto = true);
                                              setTabState(() {});
                                              try {
                                                await api.deleteEmployeeProfilePicture(empId);
                                                if (mounted) {
                                                  setState(() {
                                                    _profilePicUrl = null;
                                                    _empData['profile_pic'] = null;
                                                    _isUploadingPhoto = false;
                                                  });
                                                  setTabState(() {});
                                                  widget.onEmployeeUpdated();
                                                }
                                              } catch (e) {
                                                if (mounted) {
                                                  setState(() => _isUploadingPhoto = false);
                                                  setTabState(() {});
                                                  ScaffoldMessenger.of(photoCtx).showSnackBar(
                                                    SnackBar(content: Text('$e'), backgroundColor: Colors.red),
                                                  );
                                                }
                                              }
                                            },
                                          ),
                                      ],
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                TextFormField(
                  controller: _nameCtrl,
                  decoration: appInputDecoration(
                    label: 'Name',
                    required: true,
                    hintText: 'Enter employee name',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Employee Name'),
                ),
                const SizedBox(height: 12),
                SearchableLookupDropdown(
                  key: const Key('emp_edit_designation_dropdown'),
                  value: _selectedDesignation,
                  items: _designations,
                  lookupCategory: 'Designation',
                  labelText: 'Designation',
                  hintText: 'Select Designation',
                  addButtonLabel: '+ Add Designation',
                  onAddPressed: (navCtx) => Navigator.push<String>(
                    navCtx,
                    MaterialPageRoute(
                      builder: (_) => const HrLookupConfigScreen(
                        category: 'Designation',
                        title: 'Designation Configuration',
                        subtitle: 'Settings & Config → HR & Payroll → Designation Configuration',
                        descriptionText:
                            'Add, edit, or activate standardized designations for your employees.',
                        autoOpenAdd: true,
                      ),
                    ),
                  ),
                  onRefreshRequested: () async {
                    final fresh = await api.getActiveDesignations();
                    if (mounted) {
                      setState(() => _designations = fresh);
                    }
                    return fresh;
                  },
                  onChanged: (val) {
                    setState(() {
                      _selectedDesignation = (val ?? '').trim();
                      if (_selectedDesignation.isNotEmpty &&
                          !_designations.any((d) => d.toLowerCase() == _selectedDesignation.toLowerCase())) {
                        _designations = [..._designations, _selectedDesignation];
                      }
                    });
                    setTabState(() {});
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: appInputDecoration(
                    label: 'Phone',
                    hintText: 'Enter 10-digit mobile number',
                  ),
                  validator: (v) => AppValidators.phone(v, required: false),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _addressCtrl,
                  decoration: appInputDecoration(
                    label: 'Address',
                    hintText: 'Enter residential address',
                  ),
                ),
              const SizedBox(height: 12),
              InkWell(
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
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Joining Date',
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.calendar_today),
                  ),
                  child: Text(
                    _joiningDateCtrl.text.trim().isEmpty
                        ? 'Select Date'
                        : FormatService.formatDate(_joiningDateCtrl.text.trim()),
                  ),
                ),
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
              Builder(
                builder: (context) {
                  final cp = Provider.of<CompanyProvider>(context, listen: false);
                  final bool isVerifLocked =
                      (_empData['is_verified'] == true || _empData['is_locked'] == true) &&
                      !cp.isCompanyAdmin &&
                      !cp.hasPermission('hr', 'manage');
                  final bool canChangeStatus = !cp.isReadOnly &&
                      !isVerifLocked &&
                      (cp.isSuperAdmin ||
                          cp.isCompanyAdmin ||
                          cp.hasPermission('hr', 'update') ||
                          cp.hasPermission('hr', 'manage') ||
                          cp.hasPermission('hr.employees', 'edit'));
                  final isDark = Theme.of(context).brightness == Brightness.dark;
                  return Material(
                    color: _isActive
                        ? (isDark ? Colors.green.withValues(alpha: 0.14) : Colors.green.shade50)
                        : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: BorderSide(
                        color: _isActive ? Colors.green.shade300 : Colors.grey.shade400,
                      ),
                    ),
                    child: SwitchListTile(
                      key: const Key('employee_status_switch'),
                      value: _isActive,
                      activeColor: Colors.green.shade700,
                      onChanged: canChangeStatus
                          ? (val) {
                              setState(() => _isActive = val);
                              setTabState(() {});
                            }
                          : null,
                      title: Text(
                        'Employee Status: ${_isActive ? "Active" : "Inactive"}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: _isActive ? Colors.green.shade900 : Colors.grey.shade800,
                        ),
                      ),
                      subtitle: Text(
                        _isActive
                            ? 'Shown by default in Employees, Attendance & Payroll.'
                            : 'Moved to Inactive Employees section; all history and balances are preserved.',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (context) {
                  final empTypeItems = EmployeeTypeHelper.assignableOptions(
                    configured: _employeeTypes,
                    currentValue: _selectedEmployeeType,
                  );
                  return SearchableLookupDropdown(
                    key: const Key('emp_edit_type_dropdown'),
                    value: _selectedEmployeeType,
                    items: empTypeItems,
                    lookupCategory: 'Employee Type',
                    labelText: 'Employee Type',
                    hintText: 'Select Employee Type',
                    helperText: EmployeeTypeHelper.subtitleHint(_selectedEmployeeType),
                    allowClear: false,
                    addButtonLabel: '+ Add Employee Type',
                    onAddPressed: (navCtx) => Navigator.push<String>(
                      navCtx,
                      MaterialPageRoute(
                        builder: (_) => const HrLookupConfigScreen(
                          category: 'Employee Type',
                          title: 'Employee Type Configuration',
                          subtitle: 'Settings & Config → HR & Payroll → Employee Type Configuration',
                          descriptionText:
                              'Configure Employee Types (Company Employee, External Employee, Intern / Trainee, '
                              'Temporary / Seasonal, Consultant, or custom types). New types appear in filters and collapsible groups across Employees and Attendance.',
                          autoOpenAdd: true,
                        ),
                      ),
                    ),
                    onRefreshRequested: () async {
                      final api = Provider.of<ApiService>(context, listen: false);
                      final fresh = await api.getActiveEmployeeTypes();
                      if (mounted) {
                        setState(() => _employeeTypes = fresh);
                        setTabState(() {});
                      }
                      return fresh;
                    },
                    onChanged: (val) {
                      final next = (val ?? '').trim();
                      if (next.isNotEmpty) {
                        setState(() {
                          _selectedEmployeeType = next;
                          if (!_employeeTypes.any((e) => e.toLowerCase() == next.toLowerCase())) {
                            _employeeTypes = [..._employeeTypes, next];
                          }
                        });
                        setTabState(() {});
                      }
                    },
                  );
                },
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
                      _recomputeEditAutoRate();
                    });
                    setTabState(() {});
                  }
                },
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (context) {
                  final cp = Provider.of<CompanyProvider>(context, listen: false);
                  final bool isVerifLocked =
                      (_empData['is_verified'] == true || _empData['is_locked'] == true) &&
                      !cp.isCompanyAdmin &&
                      !cp.hasPermission('hr', 'manage');
                  final bool canEditComp = !cp.isReadOnly &&
                      !isVerifLocked &&
                      (cp.isSuperAdmin ||
                       cp.isCompanyAdmin ||
                       cp.hasPermission('hr', 'manage') ||
                       cp.hasPermission('hr.employees', 'configure_compensation') ||
                       cp.hasPermission('hr.employees', 'edit') ||
                       cp.hasPermission('hr', 'update'));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _dailyHoursCtrl,
                        enabled: canEditComp,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => setTabState(() => _recomputeEditAutoRate()),
                        decoration: appInputDecoration(
                          label: 'Daily Working Hours',
                          required: true,
                          hintText: 'Enter hours (e.g. 8)',
                          suffixText: 'hrs / day',
                          helperText: 'Working hours per day (0 allowed)',
                        ),
                        validator: (v) => canEditComp
                            ? AppValidators.numberField(
                                v,
                                'Daily Working Hours',
                                required: false,
                                allowZero: true,
                              )
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _wageRateCtrl,
                        enabled: canEditComp,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setTabState(() => _recomputeEditAutoRate()),
                        decoration: appInputDecoration(
                          label: 'Salary / Wage Rate',
                          required: true,
                          hintText: 'Enter wage rate',
                          prefixText: '${FormatService.currencySymbol} ',
                          suffixText: unit,
                          helperText: _selectedWageType == 'Hourly'
                              ? 'Salary for 1 hour (e.g. 150, or 0)'
                              : _selectedWageType == 'Daily'
                              ? 'Salary for 1 day (e.g. 800, or 0)'
                              : _selectedWageType == 'Weekly'
                              ? 'Salary for 1 week (e.g. 4800, or 0)'
                              : 'Salary for 1 calendar month (e.g. 25000, or 0)',
                        ),
                        validator: (v) => canEditComp
                            ? AppValidators.numberField(
                                v,
                                'Salary / Wage Rate',
                                required: false,
                                allowZero: true,
                              )
                            : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Conversion Rate Mode:',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                          ),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _permissionRateMode == 'manual' ? Colors.amber.shade100 : Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: _permissionRateMode == 'manual' ? Colors.amber.shade400 : Colors.teal.shade300,
                                  ),
                                ),
                                child: Text(
                                  _permissionRateMode == 'manual' ? 'Manual Override' : 'Auto-Calculated',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _permissionRateMode == 'manual' ? Colors.amber.shade900 : Colors.teal.shade800,
                                  ),
                                ),
                              ),
                              if (canEditComp &&
                                  FormatService.isConversionRateEditable &&
                                  (_permissionRateMode != 'manual' || (double.tryParse(_permissionRateCtrl.text.trim()) ?? -1) != 0)) ...[
                                const SizedBox(width: 6),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                                    minimumSize: const Size(0, 24),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => setTabState(() {
                                    _permissionRateMode = 'manual';
                                    _permissionRateCtrl.text = '0';
                                  }),
                                  child: Text('Set ${FormatService.currencySymbol}0', style: const TextStyle(fontSize: 11)),
                                ),
                              ],
                              if (_permissionRateMode == 'manual' && canEditComp) ...[
                                const SizedBox(width: 6),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                                    minimumSize: const Size(0, 24),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => setTabState(() {
                                    _permissionRateMode = 'auto';
                                    _recomputeEditAutoRate();
                                  }),
                                  child: Text('Reset to Auto (${FormatService.currencySymbol}${_autoCalculatedRate.toStringAsFixed(2)})', style: const TextStyle(fontSize: 11)),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('emp_edit_conversion_rate_field'),
                        controller: _permissionRateCtrl,
                        readOnly: !canEditComp || !FormatService.isConversionRateEditable,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (val) {
                          if (!canEditComp || !FormatService.isConversionRateEditable) return;
                          final trimmed = val.trim();
                          final parsed = trimmed.isEmpty ? 0.0 : double.tryParse(trimmed);
                          setTabState(() {
                            if (parsed != null && (parsed - _autoCalculatedRate).abs() > 0.01) {
                              _permissionRateMode = 'manual';
                            } else {
                              _permissionRateMode = 'auto';
                            }
                          });
                        },
                        decoration: InputDecoration(
                          labelText: 'Conversion Rate (Permission Rate)',
                          border: const OutlineInputBorder(),
                          isDense: true,
                          filled: !canEditComp || !FormatService.isConversionRateEditable,
                          prefixText: '${FormatService.currencySymbol} ',
                          suffixText: '/ hr',
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.calculate),
                            tooltip: 'Recalculate Auto Rate',
                            onPressed: canEditComp
                                ? () => setTabState(() {
                                      _permissionRateMode = 'auto';
                                      _recomputeEditAutoRate();
                                    })
                                : null,
                          ),
                          helperText: FormatService.isConversionRateEditable
                              ? 'Auto = ${FormatService.currencySymbol}${_autoCalculatedRate.toStringAsFixed(2)}/hr (Editable mode active)'
                              : 'Locked by Round-Off Mode (${FormatService.conversionRateRoundOff}) • Auto = ${FormatService.currencySymbol}${_autoCalculatedRate.toStringAsFixed(2)}/hr',
                        ),
                      ),
                    ],
                  );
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
                  if (!Provider.of<CompanyProvider>(context, listen: false).isReadOnly &&
                      (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                       Provider.of<CompanyProvider>(context, listen: false).isCompanyAdmin ||
                       Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'update') ||
                       Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr', 'manage') ||
                       Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr.employees', 'edit') ||
                       Provider.of<CompanyProvider>(context, listen: false).hasPermission('hr.employees', 'configure_compensation')))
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
          ),
        );
      },
    );
  }

  String _cleanLedgerDate(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return '';
    return s.split('T').first.split(' ').first;
  }

  String _sortLedgerDateKey(dynamic raw) {
    final s = _cleanLedgerDate(raw);
    if (s.isEmpty) return '';
    if (s.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(s)) {
      return s.substring(0, 10);
    }
    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(s);
    if (dmy != null) {
      return '${dmy.group(3)}-${dmy.group(2)!.padLeft(2, '0')}-${dmy.group(1)!.padLeft(2, '0')}';
    }
    return s;
  }

  String _formatLedgerMonthLabel(String yyyyMm) {
    const monthNames = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    final parts = yyyyMm.split('-');
    if (parts.length == 2) {
      final year = int.tryParse(parts[0]);
      final month = int.tryParse(parts[1]);
      if (year != null && month != null && month >= 1 && month <= 12) {
        return '${monthNames[month - 1]} $year';
      }
    }
    return yyyyMm;
  }

  Widget _buildMonthlyAdvanceStat(String label, double amount, Color color, {bool bold = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 2),
        Text(
          '${FormatService.currencySymbol}${amount.toStringAsFixed(2)}',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _buildAdvanceTab() {
    // Account Ledger (only actual Advance disbursements & Payroll settlements — NOT payroll creation)
    final List<Map<String, dynamic>> advanceHistory = [];
    final Map<int, List<Map<String, dynamic>>> groupedPayrollSettlements = {};

    for (var acc in _accountHistory) {
      final desc = acc['description']?.toString().trim() ?? '';
      final pid = (acc['payroll_id'] as num?)?.toInt() ?? 0;
      if (pid > 0 && (desc == 'Payment' || desc == 'Advance Deduction')) {
        groupedPayrollSettlements.putIfAbsent(pid, () => []).add(acc);
        continue;
      }

      final amount = (acc['amount'] as num?)?.toDouble() ?? 0.0;
      final date = _cleanLedgerDate(acc['date']);
      final accountName = (acc['payment_account'] ?? acc['payroll_payment_account'] ?? 'Company').toString();
      final itemRemarks = (acc['remarks'] ?? acc['txn_remarks'] ?? '').toString().trim();
      final rawId = (acc['id'] as num?)?.toInt() ?? 0;
      final sortId = rawId >= 0
          ? rawId
          : ((acc['source_record_id'] as num?)?.toInt() ?? rawId.abs());
      final sortTs = (acc['created_at'] ?? acc['payment_txn_date'] ?? acc['date'] ?? '').toString().trim();
      final bool isGenParty = acc['is_general_party_txn'] == true;
      final bool isExcessAdv = acc['is_excess_salary_advance'] == 1 ||
          acc['is_excess_salary_advance'] == true ||
          itemRemarks.toLowerCase().contains('excess salary payment');
      final String refCode = (acc['reference'] ?? '').toString().trim();
      final String purposeLabel = () {
        if (desc == 'Advance' && isExcessAdv) {
          return refCode.isNotEmpty
              ? 'Excess Salary → Employee Advance ($refCode)'
              : 'Excess Salary → Employee Advance';
        }
        if (isGenParty && desc == 'Advance Deduction') {
          return (acc['display_label']?.toString().trim().isNotEmpty ?? false)
              ? 'Advance Repayment (${acc['display_label']})'
              : 'Advance Repayment (Received)';
        }
        if (isGenParty && desc == 'Advance') {
          return (acc['display_label']?.toString().trim().isNotEmpty ?? false)
              ? 'Advance Issued (${acc['display_label']})'
              : 'Advance Issued';
        }
        if (desc == 'Advance') return 'Advance Issued';
        if (desc == 'Advance Deduction') return 'Advance Deducted';
        return desc;
      }();
      final String rowLabel = desc == 'Advance'
          ? (isExcessAdv ? 'Excess Salary Advance' : 'Advance Issued')
          : (desc == 'Advance Deduction'
              ? (isGenParty ? 'Advance Repayment' : 'Advance Deduction')
              : desc);
      final double advDelta = desc == 'Advance'
          ? amount
          : (desc == 'Advance Deduction' ? -amount : 0.0);

      advanceHistory.add({
        'date': date,
        'sort_id': sortId,
        'sort_ts': sortTs,
        'wage_id': rawId,
        'payroll_id': pid,
        'amount': amount,
        'payment_account': accountName.isNotEmpty ? accountName : 'Cash',
        'can_delete': desc == 'Advance' && !isExcessAdv && !isGenParty,
        'description': purposeLabel,
        'reference': refCode,
        'remarks': itemRemarks,
        'advance_delta': advDelta,
        'balance': 0.0,
        'sub_rows': [
          {
            'account': accountName.isNotEmpty ? accountName : 'Company',
            'amount': amount,
            'is_debit': desc == 'Advance Deduction',
            'label': rowLabel,
          },
        ],
      });
    }

    for (final entry in groupedPayrollSettlements.entries) {
      final rows = entry.value;
      double payAmt = 0.0;
      double advDedAmt = 0.0;
      String date = '';
      String accountName = '';
      String? batchRemarks;
      String sortTs = '';
      int sortId = 0;

      for (final r in rows) {
        final desc = r['description']?.toString().trim() ?? '';
        final amt = (r['amount'] as num?)?.toDouble() ?? 0.0;
        final rid = (r['id'] as num?)?.toInt() ?? 0;
        if (rid > sortId) sortId = rid;
        final tsCandidate = (r['created_at'] ?? r['payment_txn_date'] ?? r['date'] ?? '').toString().trim();
        if (tsCandidate.compareTo(sortTs) > 0) sortTs = tsCandidate;
        batchRemarks = appendRemarkText(batchRemarks, r['remarks'] ?? r['payroll_remarks']);
        if (desc == 'Payment') {
          payAmt += amt;
        } else if (desc == 'Advance Deduction') {
          advDedAmt += amt;
        }
        final dCandidate = _cleanLedgerDate(r['payment_txn_date'] ?? r['date']);
        if (date.isEmpty && dCandidate.isNotEmpty) date = dCandidate;
        final accCandidate = (r['payment_account'] ?? r['payroll_payment_account'] ?? '').toString().trim();
        if (accountName.isEmpty && accCandidate.isNotEmpty) accountName = accCandidate;
      }

      if (accountName.isEmpty) {
        accountName = payAmt > 0 ? 'Cash' : 'Advance';
      }

      final List<Map<String, dynamic>> subRows = [];
      if (payAmt > 0) {
        subRows.add({
          'account': accountName,
          'amount': payAmt,
          'is_debit': false,
          'label': 'Payment Amount',
        });
      }
      if (advDedAmt > 0) {
        subRows.add({
          'account': accountName,
          'amount': advDedAmt,
          'is_debit': true,
          'label': 'Advance Deduction',
        });
      }
      if (subRows.isEmpty) continue;

      final String purpose;
      if (payAmt > 0 && advDedAmt > 0) {
        purpose = 'Payment & Advance';
      } else if (payAmt > 0) {
        purpose = 'Payment';
      } else {
        purpose = 'Advance Deduction';
      }

      final double totalAmt = payAmt + advDedAmt;
      final double finalAmt = (totalAmt - advDedAmt).clamp(0.0, double.infinity);

      advanceHistory.add({
        'date': date,
        'sort_id': sortId,
        'sort_ts': sortTs,
        'payroll_id': entry.key,
        'can_delete_settlement': true,
        'description': purpose,
        'remarks': batchRemarks ?? '',
        'advance_delta': -advDedAmt,
        'balance': 0.0,
        'payment_account': accountName,
        'total_amount': totalAmt,
        'advance_amount': advDedAmt,
        'final_amount': finalAmt,
        'sub_rows': subRows,
      });
    }

    final bool hasPeriodAdvance =
        _advanceLedgerPeriod != null && _advanceLedgerPeriod!['has_period'] == true;
    final Map<String, dynamic>? activeAdvPeriod =
        hasPeriodAdvance && _advanceLedgerPeriod!['period'] is Map
            ? Map<String, dynamic>.from(_advanceLedgerPeriod!['period'] as Map)
            : null;
    final String? pStart = activeAdvPeriod?['start_date']?.toString();
    final String? pEnd = activeAdvPeriod?['end_date']?.toString();
    final double periodOpeningSigned =
        (_advanceLedgerPeriod?['opening_signed'] as num?)?.toDouble() ?? 0.0;
    final double periodOpeningAbs =
        (_advanceLedgerPeriod?['opening_balance'] as num?)?.toDouble() ?? periodOpeningSigned.abs();
    final String periodOpeningDirLabel =
        (_advanceLedgerPeriod?['opening_direction_label'] ?? (periodOpeningSigned >= 0 ? 'Dr (Recoverable)' : 'Cr (Owed)'))
            .toString();

    // Sort by date ascending (then timestamp / record id) to calculate running Advance balance
    advanceHistory.sort((a, b) {
      final dc = _sortLedgerDateKey(a['date']).compareTo(_sortLedgerDateKey(b['date']));
      if (dc != 0) return dc;
      final tc = (a['sort_ts']?.toString() ?? '').compareTo(b['sort_ts']?.toString() ?? '');
      if (tc != 0) return tc;
      return ((a['sort_id'] as int?) ?? 0).compareTo((b['sort_id'] as int?) ?? 0);
    });

    final List<Map<String, dynamic>> scopedAdvanceHistory = [];
    double runningBalance = hasPeriodAdvance ? periodOpeningSigned : 0.0;
    for (var i = 0; i < advanceHistory.length; i++) {
      final entry = advanceHistory[i];
      final d = (entry['date'] ?? '').toString();
      if (hasPeriodAdvance && pStart != null && pStart.isNotEmpty && d.isNotEmpty && d.compareTo(pStart) < 0) {
        continue;
      }
      if (hasPeriodAdvance && pEnd != null && pEnd.isNotEmpty && d.isNotEmpty && d.compareTo(pEnd) > 0) {
        continue;
      }
      runningBalance += (entry['advance_delta'] as double);
      entry['balance'] = runningBalance;
      scopedAdvanceHistory.add(entry);
    }

    if (hasPeriodAdvance && activeAdvPeriod != null) {
      scopedAdvanceHistory.insert(0, {
        'is_opening_entry': true,
        'date': _advanceLedgerPeriod?['opening_date']?.toString() ?? pStart ?? '',
        'description': 'Opening Balance (${activeAdvPeriod['name'] ?? 'Active Period'})',
        'opening_source_type': (_advanceLedgerPeriod?['opening_source_type'] ?? 'manual').toString(),
        'opening_direction_label': periodOpeningDirLabel,
        'opening_amount': periodOpeningAbs,
        'remarks': _advanceLedgerPeriod?['opening_remarks'] ?? '',
        'reference': _advanceLedgerPeriod?['opening_reference'] ?? '',
        'balance': periodOpeningSigned,
        'sub_rows': [],
      });
    }

    final displayHistory = scopedAdvanceHistory.reversed.toList();
    final regularDisplayHistory =
        displayHistory.where((item) => item['is_opening_entry'] != true).toList();
    final Map<String, dynamic>? openingEntry = displayHistory
        .cast<Map<String, dynamic>?>()
        .firstWhere((item) => item?['is_opening_entry'] == true, orElse: () => null);

    // Build monthly Advance Transactions summary (chronological for running balances, then reversed to descending).
    // Prefer live backend movements from _advanceLedgerPeriod['transactions'] (works on Web & mobile),
    // falling back to local SQLite scopedAdvanceHistory when offline.
    final List<Map<String, dynamic>> rawAdvMovements = [];
    final dynamic apiAdvTxnsRaw = _advanceLedgerPeriod?['transactions'];
    if (apiAdvTxnsRaw is List && apiAdvTxnsRaw.isNotEmpty) {
      for (final raw in apiAdvTxnsRaw) {
        if (raw is! Map) continue;
        final double inc = (raw['increase'] as num?)?.toDouble() ?? 0.0;
        final double dec = (raw['decrease'] as num?)?.toDouble() ?? 0.0;
        final double delta = double.parse((inc - dec).toStringAsFixed(2));
        if (delta.abs() <= 0.0001 && inc <= 0.0001 && dec <= 0.0001) continue;
        rawAdvMovements.add({
          'date': _cleanLedgerDate(raw['date']),
          'sort_id': (raw['source_id'] as num?)?.toInt() ?? 0,
          'description': (raw['description'] ?? (inc > 0 ? 'Advance Given' : 'Advance Returned')).toString(),
          'remarks': (raw['remarks'] ?? '').toString().trim(),
          'received': inc,
          'returned': dec,
          'delta': delta,
        });
      }
      rawAdvMovements.sort((a, b) {
        final dc = _sortLedgerDateKey(a['date']).compareTo(_sortLedgerDateKey(b['date']));
        if (dc != 0) return dc;
        return ((a['sort_id'] as int?) ?? 0).compareTo((b['sort_id'] as int?) ?? 0);
      });
    } else {
      for (final entry in scopedAdvanceHistory) {
        if (entry['is_opening_entry'] == true) continue;
        final double advDelta = (entry['advance_delta'] as num?)?.toDouble() ?? 0.0;
        if (advDelta.abs() <= 0.0001) continue;
        rawAdvMovements.add({
          'date': entry['date'] ?? '',
          'sort_id': (entry['sort_id'] as int?) ?? 0,
          'description': entry['description'] ?? '',
          'remarks': (entry['remarks'] ?? '').toString().trim(),
          'received': advDelta > 0 ? advDelta : 0.0,
          'returned': advDelta < 0 ? -advDelta : 0.0,
          'delta': advDelta,
        });
      }
    }

    final List<Map<String, dynamic>> monthlyAdvanceGroupsAsc = [];
    final Map<String, Map<String, dynamic>> monthGroupByKey = {};
    double monthRunningBal = hasPeriodAdvance ? periodOpeningSigned : 0.0;
    for (final mv in rawAdvMovements) {
      final normDate = _sortLedgerDateKey(mv['date']);
      final monthKey = normDate.length >= 7 ? normDate.substring(0, 7) : 'Unknown';
      final group = monthGroupByKey.putIfAbsent(monthKey, () {
        final created = <String, dynamic>{
          'month_key': monthKey,
          'month_label': _formatLedgerMonthLabel(monthKey),
          'opening_balance': monthRunningBal,
          'advance_received': 0.0,
          'advance_returned': 0.0,
          'closing_balance': monthRunningBal,
          'transactions': <Map<String, dynamic>>[],
        };
        monthlyAdvanceGroupsAsc.add(created);
        return created;
      });

      final double txOpening = monthRunningBal;
      final double received = (mv['received'] as num?)?.toDouble() ?? 0.0;
      final double returned = (mv['returned'] as num?)?.toDouble() ?? 0.0;
      final double delta = (mv['delta'] as num?)?.toDouble() ?? (received - returned);
      monthRunningBal = double.parse((monthRunningBal + delta).toStringAsFixed(2));

      group['advance_received'] = double.parse(
        (((group['advance_received'] as num?)?.toDouble() ?? 0.0) + received).toStringAsFixed(2),
      );
      group['advance_returned'] = double.parse(
        (((group['advance_returned'] as num?)?.toDouble() ?? 0.0) + returned).toStringAsFixed(2),
      );
      group['closing_balance'] = monthRunningBal;
      (group['transactions'] as List<Map<String, dynamic>>).add({
        'date': mv['date'] ?? '',
        'description': mv['description'] ?? '',
        'remarks': mv['remarks'] ?? '',
        'received': received,
        'returned': returned,
        'opening_balance': txOpening,
        'closing_balance': monthRunningBal,
      });
    }
    final List<Map<String, dynamic>> monthlyAdvanceGroups =
        monthlyAdvanceGroupsAsc.reversed.map((g) {
      final txs = (g['transactions'] as List<Map<String, dynamic>>).reversed.toList();
      return {
        ...g,
        'transactions': txs,
      };
    }).toList();

    return SingleChildScrollView(
      child: Column(
        children: [
          // Balance Card
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: OutlinedButton.icon(
                onPressed: () {
                  final empId = _empData['id'];
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FinancialPeriodLedgerScreen(
                        initialEntityType: 'employee_advance',
                        initialEntityId: empId is int ? empId : int.tryParse(empId?.toString() ?? ''),
                        screenTitle: 'Employee Advance Period Ledger',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.date_range_outlined, size: 16),
                label: const Text('Period Opening & Closing Balances'),
              ),
            ),
          ),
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
                        '${FormatService.currencySymbol}${_advanceBalance.toStringAsFixed(2)}',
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
                        '${FormatService.currencySymbol}${_payrollBalanceDue.toStringAsFixed(2)}',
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
                      Expanded(
                        child: Text(
                          'You do not have permission to disburse employee advances.',
                          style: TextStyle(fontSize: 13, color: Theme.of(context).brightness == Brightness.dark ? Colors.amber.shade100 : Colors.black87),
                        ),
                      ),
                    ],
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _advanceCoordinator.formKey,
                  autovalidateMode: _advanceCoordinator.autovalidateMode,
                  onChanged: _advanceCoordinator.onFormChanged,
                  child: Column(
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: AppRequiredLegend(),
                        ),
                      ),
                      ValidationSummaryBanner(coordinator: _advanceCoordinator),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _advanceAmountCtrl,
                              readOnly: _useAdvanceMultiSplits,
                              decoration: appInputDecoration(
                                label: _useAdvanceMultiSplits
                                    ? 'Total Advance (${FormatService.currencySymbol})'
                                    : 'Advance Amount (${FormatService.currencySymbol})',
                                required: true,
                                hintText: 'Enter advance amount',
                              ),
                              validator: (v) {
                                if (_useAdvanceMultiSplits) return null;
                                return AppValidators.numberField(
                                  v,
                                  'Advance Amount',
                                  required: true,
                                  allowZero: false,
                                );
                              },
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            ),
                          ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _selectAdvanceDate,
                          icon: const Icon(Icons.calendar_today, size: 18),
                          label: Text(
                            FormatService.formatDate(_selectedAdvanceDate),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        key: const Key('emp_detail_enable_splits_btn'),
                        onPressed: () {
                          this.setState(() {
                            _useAdvanceMultiSplits = !_useAdvanceMultiSplits;
                            if (_useAdvanceMultiSplits && _advanceSplitEntries.isEmpty) {
                              final matchedAcc = _paymentAccounts.cast<Map<String, dynamic>?>().firstWhere(
                                    (a) => (a?['name'] ?? '').toString() == _selectedRealPaymentAccount,
                                    orElse: () => null,
                                  );
                              _advanceSplitEntries.add(
                                PaymentSplitEntry(
                                  paymentAccountId: int.tryParse(matchedAcc?['id']?.toString() ?? ''),
                                  paymentAccountName: _selectedRealPaymentAccount,
                                  paymentMode: _selectedPaymentAccountType,
                                  initialAmount: _advanceAmountCtrl.text.trim(),
                                ),
                              );
                            }
                          });
                        },
                        icon: Icon(_useAdvanceMultiSplits ? Icons.looks_one_outlined : Icons.call_split, size: 16),
                        label: Text(
                          _useAdvanceMultiSplits ? 'Use Single Account' : 'Split Across Multiple Accounts',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    if (_useAdvanceMultiSplits)
                      StatefulBuilder(
                        builder: (context, setSplitState) {
                          final api = Provider.of<ApiService>(context, listen: false);
                          final paymentModes = api.getConfigList('Payment Mode', [
                            'Cash', 'Bank Transfer', 'UPI', 'Cheque',
                          ]);
                          return PaymentSplitsEditor(
                            keyPrefix: 'emp_detail_adv_splits',
                            entries: _advanceSplitEntries,
                            accounts: _paymentAccounts,
                            paymentModes: paymentModes,
                            showPaymentMode: true,
                            showReference: true,
                            onAddRow: () {
                              this.setState(() {
                                _advanceSplitEntries.add(
                                  PaymentSplitEntry(
                                    paymentMode: paymentModes.isNotEmpty ? paymentModes.first : 'Cash',
                                  ),
                                );
                              });
                            },
                            onRemoveRow: (i) {
                              if (_advanceSplitEntries.length <= 1) return;
                              _advanceSplitEntries.removeAt(i).dispose();
                              final tot = PaymentSplitsHelper.totalAmount(_advanceSplitEntries);
                              _advanceAmountCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                              this.setState(() {});
                            },
                            onChanged: () {
                              final tot = PaymentSplitsHelper.totalAmount(_advanceSplitEntries);
                              _advanceAmountCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                              this.setState(() {});
                            },
                          );
                        },
                      )
                    else
                    StatefulBuilder(
                      builder: (context, setState) {
                        final api = Provider.of<ApiService>(context, listen: false);
                        final paymentModes = api.getConfigList('Payment Mode', [
                          'Cash', 'Bank Transfer', 'UPI', 'Cheque',
                        ]);
                        if (!paymentModes.contains(_selectedPaymentAccountType)) {
                          _selectedPaymentAccountType = paymentModes.isNotEmpty ? paymentModes.first : 'Cash';
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: ContextualLookupDropdown(
                                value: _selectedPaymentAccountType,
                                labelText: 'Payment Mode',
                                items: paymentModes,
                                lookupCategory: 'Payment Mode',
                                onRefreshRequested: () async {
                                  final refreshed = await Provider.of<ApiService>(context, listen: false)
                                      .getActivePaymentModes();
                                  this.setState(() {
                                    if (refreshed.isNotEmpty && !refreshed.contains(_selectedPaymentAccountType)) {
                                      _selectedPaymentAccountType = refreshed.first;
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
      final activeDesigs = await api.getActiveDesignations().catchError((_) => <String>[]);
      final activeEmpTypes = await api.getActiveEmployeeTypes().catchError((_) => EmployeeTypeHelper.options);
                                  this.setState(() {
                                    _paymentAccounts = accounts;
          _designations = activeDesigs;
          if (activeEmpTypes.isNotEmpty) {
            _employeeTypes = activeEmpTypes;
          }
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
                    TextField(
                      controller: _advanceRemarksCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Remark (Optional)',
                        hintText: 'Add remark for this advance',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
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

          regularDisplayHistory.isEmpty && monthlyAdvanceGroups.isEmpty && openingEntry == null
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No ledger history.'),
                )
              : ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: regularDisplayHistory.length,
                    itemBuilder: (context, index) {
                      final item = regularDisplayHistory[index];
                      final date = item['date'];
                      final purpose = item['description'];
                      final counterparty = _empData['name'] ?? 'Employee';
                      final bal = (item['balance'] as num?)?.toDouble() ?? 0.0;
                      final subRows = (item['sub_rows'] as List?)?.cast<Map<String, dynamic>>() ?? [];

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
                                  Text('Bal: ${FormatService.currencySymbol}${bal.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue)),
                                  if (item['can_delete'] == true || item['can_delete_settlement'] == true)
                                    Builder(
                                      builder: (ctx) {
                                        final cp = Provider.of<CompanyProvider>(ctx);
                                        final canDel = !cp.isReadOnly && (
                                          cp.isSuperAdmin ||
                                          cp.isCompanyAdmin ||
                                          cp.hasPermission('hr', 'manage') ||
                                          cp.hasPermission('hr', 'delete') ||
                                          cp.hasPermission('hr.advances', 'delete') ||
                                          cp.hasPermission('hr.advances', 'disburse') ||
                                          cp.hasPermission('hr.payroll', 'delete')
                                        );
                                        if (!canDel) return const SizedBox.shrink();
                                        if (item['can_delete_settlement'] == true) {
                                          final pid = (item['payroll_id'] as num?)?.toInt() ?? 0;
                                          return IconButton(
                                            key: Key('account_ledger_delete_settlement_$pid'),
                                            icon: const Icon(Icons.delete_outline, color: Colors.red, size: 19),
                                            tooltip: 'Delete Settlement Entry',
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                            onPressed: () => _deletePayrollSettlement(item),
                                          );
                                        }
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              icon: const Icon(Icons.edit_outlined, color: Colors.blueGrey, size: 18),
                                              tooltip: 'Edit Advance',
                                              padding: const EdgeInsets.only(right: 4),
                                              constraints: const BoxConstraints(),
                                              onPressed: () => _editAdvanceEntry(item),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.delete_outline, color: Colors.red, size: 19),
                                              tooltip: 'Delete Advance',
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(),
                                              onPressed: () => _deleteAdvanceEntry(item),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                ],
                              ),
                              const Divider(),
                              if (purpose == 'Payment & Advance' &&
                                  item['total_amount'] != null &&
                                  item['advance_amount'] != null)
                                Builder(
                                  builder: (context) {
                                    final sym = FormatService.currencySymbol;
                                    final payAcc = (item['payment_account']?.toString().trim().isNotEmpty ?? false)
                                        ? item['payment_account'].toString().trim()
                                        : (subRows.isNotEmpty ? (subRows.first['account']?.toString() ?? 'Cash') : 'Cash');
                                    final totalAmt = (item['total_amount'] as num).toDouble();
                                    final advAmt = (item['advance_amount'] as num).toDouble();
                                    final netAmt = ((item['final_amount'] as num?)?.toDouble() ?? (totalAmt - advAmt))
                                        .clamp(0.0, double.infinity);
                                    return Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          flex: 2,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                payAcc,
                                                style: const TextStyle(fontWeight: FontWeight.w600),
                                              ),
                                              Text(
                                                'Payment Account',
                                                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 4),
                                          child: Text('|', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                                        ),
                                        Expanded(
                                          flex: 2,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                counterparty.toString(),
                                                style: TextStyle(
                                                  color: Theme.of(context).colorScheme.onSurface,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              Text(
                                                'Employee Name',
                                                style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Padding(
                                          padding: EdgeInsets.symmetric(horizontal: 4),
                                          child: Text('|', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                                        ),
                                        Expanded(
                                          flex: 4,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text.rich(
                                                TextSpan(
                                                  children: [
                                                    TextSpan(
                                                      text: '$sym${totalAmt.toStringAsFixed(2)}',
                                                      style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurface),
                                                    ),
                                                    const TextSpan(
                                                      text: ' - ',
                                                      style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold),
                                                    ),
                                                    TextSpan(
                                                      text: '$sym${advAmt.toStringAsFixed(2)}',
                                                      style: TextStyle(fontWeight: FontWeight.w600, color: Colors.orange.shade800),
                                                    ),
                                                    const TextSpan(
                                                      text: ' = ',
                                                      style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold),
                                                    ),
                                                    TextSpan(
                                                      text: '$sym${netAmt.toStringAsFixed(2)}',
                                                      style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green),
                                                    ),
                                                  ],
                                                ),
                                                textAlign: TextAlign.right,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Total Amount - Advance = Amount',
                                                style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    );
                                  },
                                )
                              else
                              for (int rIdx = 0; rIdx < subRows.length; rIdx++) ...[
                                if (rIdx > 0) const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        subRows[rIdx]['account']?.toString() ?? 'Company',
                                        style: const TextStyle(fontWeight: FontWeight.w500),
                                      ),
                                    ),
                                    const Text(' | ', style: TextStyle(color: Colors.grey)),
                                    Expanded(
                                      child: Text(
                                        counterparty.toString(),
                                        style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Text(' | ', style: TextStyle(color: Colors.grey)),
                                    Flexible(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            (subRows[rIdx]['is_debit'] == true)
                                                ? '- ${((subRows[rIdx]['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}'
                                                : '+ ${((subRows[rIdx]['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}',
                                            style: TextStyle(
                                              color: (subRows[rIdx]['is_debit'] == true) ? Colors.red : Colors.green,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          if (subRows.length > 1 && (subRows[rIdx]['label']?.toString() ?? '').isNotEmpty)
                                            Text(
                                              subRows[rIdx]['label'].toString(),
                                              style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              RemarkDisplayWidget(remarks: item['remarks'], dense: true),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

          // Monthly Advance Transactions (collapsed by month, descending order) — above Opening Balance
          if (monthlyAdvanceGroups.isNotEmpty) ...[
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Advance Transactions (Monthly)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  Text(
                    '${monthlyAdvanceGroups.length} ${monthlyAdvanceGroups.length == 1 ? 'month' : 'months'}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            ...monthlyAdvanceGroups.map((group) {
              final monthKey = group['month_key']?.toString() ?? '';
              final monthLabel = group['month_label']?.toString() ?? monthKey;
              final openBal = (group['opening_balance'] as num?)?.toDouble() ?? 0.0;
              final advReceived = (group['advance_received'] as num?)?.toDouble() ?? 0.0;
              final advReturned = (group['advance_returned'] as num?)?.toDouble() ?? 0.0;
              final closeBal = (group['closing_balance'] as num?)?.toDouble() ?? 0.0;
              final txs = (group['transactions'] as List).cast<Map<String, dynamic>>();

              return Card(
                key: Key('employee_advance_month_$monthKey'),
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: Colors.orange.shade200),
                ),
                child: ExpansionTile(
                  initiallyExpanded: false,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  title: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        monthLabel,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.orange.shade200),
                        ),
                        child: Text(
                          '${txs.length} ${txs.length == 1 ? 'txn' : 'txns'}',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.orange.shade900),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        _buildMonthlyAdvanceStat('Opening Balance', openBal, Colors.blueGrey.shade800),
                        _buildMonthlyAdvanceStat('Advance Received', advReceived, Colors.orange.shade800),
                        _buildMonthlyAdvanceStat('Advance Returned', advReturned, Colors.green.shade700),
                        _buildMonthlyAdvanceStat(
                          'Closing Balance',
                          closeBal,
                          closeBal > 0 ? Colors.red.shade700 : Colors.green.shade700,
                          bold: true,
                        ),
                      ],
                    ),
                  ),
                  children: [
                    const Divider(height: 12),
                    ...txs.map((tx) {
                      final txDate = tx['date']?.toString() ?? '';
                      final txDesc = tx['description']?.toString() ?? 'Advance';
                      final txRem = (tx['remarks']?.toString() ?? '').trim();
                      final rec = (tx['received'] as num?)?.toDouble() ?? 0.0;
                      final ret = (tx['returned'] as num?)?.toDouble() ?? 0.0;
                      final txClose = (tx['closing_balance'] as num?)?.toDouble() ?? 0.0;
                      final isReceived = rec > 0;
                      final amt = isReceived ? rec : ret;

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${FormatService.formatDate(txDate, fallback: txDate)} • $txDesc',
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                  ),
                                  if (txRem.isNotEmpty)
                                    Text(
                                      txRem,
                                      style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${isReceived ? '+' : '-'}${FormatService.currencySymbol}${amt.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                    color: isReceived ? Colors.orange.shade800 : Colors.green.shade700,
                                  ),
                                ),
                                Text(
                                  'Bal: ${FormatService.currencySymbol}${txClose.toStringAsFixed(2)}',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              );
            }),
          ],

          // Opening Balance card at the very bottom
          if (openingEntry != null)
            Builder(
              builder: (context) {
                final openBal = (openingEntry['opening_amount'] as num?)?.toDouble() ?? 0.0;
                final bal = (openingEntry['balance'] as num?)?.toDouble() ?? 0.0;
                final openDate = (openingEntry['date'] ?? '').toString();
                final srcType = (openingEntry['opening_source_type'] ?? 'manual').toString();
                final dirLbl = (openingEntry['opening_direction_label'] ?? 'Dr (Recoverable)').toString();
                final remStr = (openingEntry['remarks'] ?? '').toString().trim();
                return Card(
                  key: const Key('employee_advance_opening_card'),
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: Colors.indigo.shade50,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: Colors.indigo.shade200),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '${FormatService.formatDate(openDate, fallback: openDate)} • ${openingEntry['description']}',
                                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade900),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Bal: ${FormatService.currencySymbol}${bal.toStringAsFixed(2)}',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade900),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Opening Advance: ${FormatService.currencySymbol}${openBal.toStringAsFixed(2)} ($dirLbl)',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              'Source: $srcType',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                            ),
                          ],
                        ),
                        if (remStr.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(remStr, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                        ],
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
        final resolvedNet = CalculationService.resolvePayrollDisplayTotals(payroll);
        final netSalary = (resolvedNet['final_net_salary'] as num).toDouble();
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
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Period: $fromDate to $toDate'),
              RemarkDisplayWidget(remarks: payroll['remarks'], dense: true),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${FormatService.currencySymbol}${netSalary.toStringAsFixed(0)}',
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
        content: const SingleChildScrollView(
          child: Text(
            'Are you sure you want to remove this employee? This action cannot be undone.',
          ),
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
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Employee deleted successfully.'),
              backgroundColor: Colors.green.shade700,
            ),
          );
          Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete employee: ${e.toString().replaceFirst('Exception: ', '')}'),
              backgroundColor: Colors.red.shade700,
            ),
          );
        }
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
    final rejectCoord = FormValidationCoordinator();
    final shouldReject = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reject Employee Record'),
        content: SingleChildScrollView(
          child: Form(
            key: rejectCoord.formKey,
            autovalidateMode: rejectCoord.autovalidateMode,
            onChanged: rejectCoord.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Enter reason for rejecting this employee record:'),
                const SizedBox(height: 8),
                const AppRequiredLegend(),
                const SizedBox(height: 8),
                ValidationSummaryBanner(coordinator: rejectCoord),
                TextFormField(
                  controller: reasonController,
                  decoration: appInputDecoration(
                    label: 'Reason for Rejection',
                    required: true,
                    hintText: 'e.g. Incomplete documentation or incorrect wage',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Reason for Rejection'),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              if (!await rejectCoord.validateAndFocus()) return;
              if (!ctx.mounted) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    rejectCoord.dispose();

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
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _buildEmployeeAvatar(
                  Provider.of<ApiService>(context, listen: false),
                  name: _empData['name']?.toString() ?? '',
                  profilePicUrl: _profilePicUrl,
                  radius: 18,
                  onTap: (_profilePicUrl != null && _profilePicUrl!.trim().isNotEmpty)
                      ? () => _showEmployeePhotoViewerDialog(
                            context,
                            name: _empData['name']?.toString() ?? 'Employee',
                            profilePicUrl: _profilePicUrl,
                          )
                      : null,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _empData['name']?.toString().isNotEmpty == true ? _empData['name'].toString() : 'Employee',
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      _selectedEmployeeType,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (!_isActive)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Inactive',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey.shade800),
                  ),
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
          bottom: const AppStyledTabBar(
            tabs: [
              Tab(text: 'Account Ledger'),
              Tab(text: 'Payroll History'),
              Tab(text: 'Employee Info'),
              Tab(text: 'Report'),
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
                  EmployeeReportTab(
                    employee: _empData,
                    onOpenPayroll: (payroll) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => EmployeePayrollDetailScreen(
                            payroll: payroll,
                            employeeName: (_empData['name'] ?? 'Employee').toString(),
                          ),
                        ),
                      );
                    },
                  ),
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
  List<Map<String, dynamic>> _permissionEntries = [];
  double _totalAdvance = 0;
  double _advanceBalance = 0;

  @override
  void initState() {
    super.initState();
    _loadPayrollDetails();
  }

  Future<void> _loadPayrollDetails() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final payrollId = widget.payroll['id'] as int;
    final details = await api.getPayrollDetail(payrollId);
    Map<String, dynamic> breakdownData = {};
    try {
      breakdownData = await api.getPayrollDeductionBreakdown(payrollId);
    } catch (_) {}

    final empId = widget.payroll['employee_id'] as int;
    final toDate = widget.payroll['to_date']?.toString() ?? '';
    final bal = await api.getEmployeeAdvanceBalanceTillDate(empId, toDate);
    double alreadyCountedDed = 0.0;
    for (final d in details) {
      if (d['description']?.toString() == 'Advance Deduction') {
        final dDate = (d['date']?.toString() ?? '').split('T').first;
        if (dDate.isEmpty || toDate.isEmpty || dDate.compareTo(toDate) <= 0) {
          alreadyCountedDed += (d['amount'] as num?)?.toDouble() ?? 0.0;
        }
      }
    }
    final savedAdvDed = (widget.payroll['advance_deduction'] as num?)?.toDouble() ?? 0.0;

    final List<Map<String, dynamic>> permEntries = [];
    final rawPermList = breakdownData['permission_entries'];
    if (rawPermList is List && rawPermList.isNotEmpty) {
      for (final item in rawPermList) {
        if (item is Map) permEntries.add(Map<String, dynamic>.from(item));
      }
    }
    if (!mounted) return;
    setState(() {
      _totalAdvance = double.parse((bal + alreadyCountedDed).toStringAsFixed(2));
      _advanceBalance = double.parse((bal + alreadyCountedDed - savedAdvDed).toStringAsFixed(2));
      _permissionEntries = permEntries;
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
            '${FormatService.currencySymbol}${amount.toStringAsFixed(0)}',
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

    final ded =
        (widget.payroll['advance_deduction'] as num?)?.toDouble() ?? 0.0;
    final paid = (widget.payroll['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final permHours = (widget.payroll['permission_hours'] as num?)?.toDouble() ?? 0.0;
    final jobworkSalary = (widget.payroll['jobwork_salary'] as num?)?.toDouble() ?? 0.0;
    final resolvedPdf = CalculationService.resolvePayrollDisplayTotals(widget.payroll);
    final permDeduction = (resolvedPdf['permission_deduction'] as num).toDouble();
    final pdfFinalNet = (resolvedPdf['final_net_salary'] as num).toDouble();
    final preDedGross = (resolvedPdf['pre_deduction_gross'] as num).toDouble();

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
                    '1. Gross Salary',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  pw.Text(
                    'Rs ${preDedGross.toStringAsFixed(0)}',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('2. Permission Deduction Salary ($permHours hrs)'),
                  pw.Text(
                    'Rs ${permDeduction.toStringAsFixed(0)}',
                    style: const pw.TextStyle(color: PdfColors.red700),
                  ),
                ],
              ),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('3. Advance Payment Deduction Salary'),
                  pw.Text(
                    'Rs ${ded.toStringAsFixed(0)}',
                    style: const pw.TextStyle(color: PdfColors.red700),
                  ),
                ],
              ),
              pw.SizedBox(height: 5),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('4. Final Net Salary', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16, color: PdfColors.green800)),
                  pw.Text(
                    'Rs ${pdfFinalNet.toStringAsFixed(0)}',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16, color: PdfColors.green800),
                  ),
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
    final resolvedDetail = CalculationService.resolvePayrollDisplayTotals(widget.payroll);
    final permDeduction = (resolvedDetail['permission_deduction'] as num).toDouble();
    final roundOff = (widget.payroll['round_off'] as num?)?.toDouble() ?? 0.0;
    final paidAmount =
        (widget.payroll['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final balance = (widget.payroll['balance'] as num?)?.toDouble() ?? 0.0;

    final bool attendanceIncludesPerm = resolvedDetail['att_incl'] == true;
    final double preDeductionGrossSalary = (resolvedDetail['pre_deduction_gross'] as num).toDouble();
    final double preDeductionAttendanceSalary = (resolvedDetail['pre_deduction_attendance'] as num).toDouble();
    final double roundedNet = (resolvedDetail['final_net_salary'] as num).toDouble();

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
                  if ((widget.payroll['remarks'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    RemarkDisplayWidget(remarks: widget.payroll['remarks'], label: 'Remark'),
                  ],
                  const SizedBox(height: 24),

                  // 1. Gross Salary (Before Any Deductions)
                  Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    child: ExpansionTile(
                      initiallyExpanded: false,
                      leading: Icon(Icons.account_balance_wallet_outlined, color: Colors.blue.shade700),
                      title: const Text(
                        '1. Gross Salary',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      subtitle: Text(
                        'Gross Salary (Before Deductions): ${FormatService.currencySymbol}${preDeductionGrossSalary.toStringAsFixed(0)}',
                        style: TextStyle(fontSize: 12, color: Colors.blue.shade700, fontWeight: FontWeight.w600),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      children: [
                        _summaryRow('Attendance Salary (Before Permission)', preDeductionAttendanceSalary, Theme.of(context).colorScheme.onSurface),
                        _summaryRow('Job Work Salary', jobworkSalary, Theme.of(context).colorScheme.onSurface),
                        const Divider(height: 12),
                        _summaryRow('Gross Salary', preDeductionGrossSalary, Colors.blue.shade800, isBold: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 2. Permission Deduction Salary
                  Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '2. PERMISSION DEDUCTION SALARY',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, letterSpacing: 0.7, color: Colors.red.shade900),
                          ),
                          const Divider(height: 14),
                          _summaryRow('Permission Deduction Salary', permDeduction, Colors.red.shade700, isBold: true),
                          if (_permissionEntries.isNotEmpty) ...[
                            const Divider(height: 12),
                            ..._permissionEntries.map((pe) {
                              final dDate = pe['date']?.toString() ?? '';
                              final hrs = (pe['permission_hours'] as num?)?.toDouble() ?? 0.0;
                              final amt = (pe['permission_deduction'] as num?)?.toDouble() ?? 0.0;
                              final reason = (pe['permission_reason']?.toString() ?? '').trim();
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('$dDate • ${hrs.toStringAsFixed(2)} hrs', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                                          if (reason.isNotEmpty)
                                            Text('Reason: $reason', style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700)),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '-${FormatService.currencySymbol}${amt.toStringAsFixed(amt == amt.roundToDouble() ? 0 : 2)}',
                                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.red.shade700),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 3. Advance Payment Deduction Salary
                  Card(
                    elevation: 1,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '3. ADVANCE PAYMENT DEDUCTION SALARY',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, letterSpacing: 0.7, color: Colors.orange.shade900),
                          ),
                          const Divider(height: 14),
                          _summaryRow(
                            'Total Advance',
                            _totalAdvance,
                            Colors.orange.shade800,
                            isBold: true,
                          ),
                          _summaryRow('Advance Deduction', advanceDeduction, Colors.red.shade700, isBold: true),
                          _summaryRow(
                            'Balance',
                            _advanceBalance,
                            _advanceBalance > 0 ? Colors.red.shade700 : Colors.green.shade700,
                            isBold: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 4. Final Net Salary
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.green.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '4. FINAL NET SALARY',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            letterSpacing: 0.8,
                            color: Colors.green.shade900,
                          ),
                        ),
                        const Divider(height: 14),
                        _summaryRow('Gross Salary', preDeductionGrossSalary, Colors.blue.shade800),
                        _summaryRow('Permission Deduction Salary', permDeduction, Colors.red.shade700),
                        _summaryRow('Advance Payment Deduction Salary', advanceDeduction, Colors.red.shade700),
                        const Divider(height: 10),
                        _summaryRow('Final Net Salary', roundedNet, Colors.green.shade800, isBold: true),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'SETTLEMENT & PAYMENT COUNT',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                letterSpacing: 0.8,
                                color: Colors.blue.shade900,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade100,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'Payment Count: ${paidAmount > 0 ? 1 : 0}',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blue.shade900),
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 14),
                        _summaryRow('Payment Paid', paidAmount, Colors.blue.shade700),
                        _summaryRow(
                          'Balance Due',
                          (roundedNet - paidAmount),
                          (roundedNet - paidAmount) > 0 ? Colors.green.shade800 : ((roundedNet - paidAmount) < 0 ? Colors.red.shade800 : Colors.grey),
                          isBold: true,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (_wages.isNotEmpty) ...[
                    Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      child: ExpansionTile(
                        initiallyExpanded: false,
                        leading: Icon(Icons.receipt_long_outlined, color: Colors.indigo.shade700),
                        title: const Text(
                          'Transactions Details',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        subtitle: Text(
                          '${_wages.length} wage/transaction line(s)',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                        children: [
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
                                      '${FormatService.currencySymbol}${amt.toStringAsFixed(0)}',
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
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
