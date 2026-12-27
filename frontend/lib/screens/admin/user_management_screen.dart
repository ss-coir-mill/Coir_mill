import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../providers/company_provider.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/form_validation_helper.dart';

class UserManagementScreen extends StatefulWidget {
  final bool isEmbedded;
  final int? filterOrgId;
  final int? filterCompanyId;

  const UserManagementScreen({
    Key? key,
    this.isEmbedded = false,
    this.filterOrgId,
    this.filterCompanyId,
  }) : super(key: key);

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<dynamic> _users = [];
  List<Map<String, dynamic>> _organisations = [];
  List<Map<String, dynamic>> _companies = [];
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _accounts = [];

  String _searchQuery = '';
  int? _selectedOrgFilter;
  int? _selectedCompanyFilter;
  String _selectedStatusFilter = 'All';

  @override
  void initState() {
    super.initState();
    _selectedOrgFilter = widget.filterOrgId;
    _selectedCompanyFilter = widget.filterCompanyId;
    _loadData();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      int? initialOrg = _selectedOrgFilter;
      int? initialCompany = _selectedCompanyFilter;
      bool isSuper = false;

      if (mounted) {
        try {
          final cp = Provider.of<CompanyProvider>(context, listen: false);
          isSuper = cp.isSuperAdmin;
          if (!isSuper) {
            if (cp.currentOrgId != null) {
              initialOrg = cp.currentOrgId;
            }
            if (!cp.isOrgAdmin && cp.currentCompanyId != null) {
              initialCompany = cp.currentCompanyId;
            }
          }
        } catch (_) {}
      }

      final futures = await Future.wait([
        _api.fetchOrganisations(),
        _api.getUsers(organisationId: initialOrg, companyId: initialCompany),
        _api.fetchAccounts(),
        _api.fetchRoles().catchError((e) {
          debugPrint('[UserManagement] fetchRoles error: $e');
          return <Map<String, dynamic>>[];
        }),
        _api.fetchCompanies().catchError((e) {
          debugPrint('[UserManagement] fetchCompanies error: $e');
          return <Map<String, dynamic>>[];
        }),
      ]);

      final orgs = futures[0] as List<Map<String, dynamic>>;
      final users = futures[1] as List<dynamic>;
      final accounts = futures[2] as List<Map<String, dynamic>>;
      final roles = futures[3] as List<Map<String, dynamic>>;
      final allComps = futures[4] as List<Map<String, dynamic>>;

      // Deduplicate companies by id
      final seenCompIds = <int>{};
      final uniqueCompanies = <Map<String, dynamic>>[];
      for (final c in allComps) {
        final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '0') ?? 0;
        if (cid > 0 && seenCompIds.add(cid)) {
          uniqueCompanies.add(c);
        }
      }

      if (!isSuper && initialOrg == null && orgs.isNotEmpty) {
        initialOrg = orgs.first['id'] as int?;
      }

      if (mounted) {
        setState(() {
          _organisations = orgs;
          _companies = uniqueCompanies;
          _roles = roles;
          _users = users;
          _accounts = accounts;
          _selectedOrgFilter = initialOrg;
          _selectedCompanyFilter = initialCompany;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load user management data: $e';
          _isLoading = false;
        });
      }
    }
  }

  String _getOrgName(dynamic orgId) {
    if (orgId == null) return 'Global';
    final idInt = orgId is int ? orgId : int.tryParse(orgId.toString());
    for (final o in _organisations) {
      if (o['id'] == idInt) {
        return o['name']?.toString() ?? 'Org #$idInt';
      }
    }
    return 'Org #$orgId';
  }

  String _getCompanyName(dynamic compId) {
    if (compId == null) return 'Global';
    final idInt = compId is int ? compId : int.tryParse(compId.toString());
    for (final c in _companies) {
      if (c['id'] == idInt) {
        return c['name']?.toString() ?? 'Company #$idInt';
      }
    }
    return 'Company #$compId';
  }

  String? _getAccountName(dynamic accountId) {
    if (accountId == null) return null;
    final idInt = accountId is int ? accountId : int.tryParse(accountId.toString());
    if (idInt == null) return null;
    for (final a in _accounts) {
      if (a['id'] == idInt) {
        return a['name']?.toString();
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _getFilteredUsers() {
    return _users.where((u) {
      final userMap = u is Map ? Map<String, dynamic>.from(u) : <String, dynamic>{};

      // Search filter
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final name = (userMap['name'] ?? '').toString().toLowerCase();
        final uname = (userMap['username'] ?? '').toString().toLowerCase();
        final email = (userMap['email'] ?? '').toString().toLowerCase();
        final desig = (userMap['designation'] ?? '').toString().toLowerCase();
        final phone = (userMap['phone'] ?? '').toString().toLowerCase();
        final role = (userMap['role'] ?? '').toString().toLowerCase();
        if (!name.contains(q) &&
            !uname.contains(q) &&
            !email.contains(q) &&
            !desig.contains(q) &&
            !phone.contains(q) &&
            !role.contains(q)) {
          return false;
        }
      }

      // Organisation filter
      if (_selectedOrgFilter != null) {
        int? uOrgId = userMap['organization_id'] is int
            ? userMap['organization_id'] as int
            : int.tryParse(userMap['organization_id']?.toString() ?? '');
        if (uOrgId == null && userMap['company_id'] != null) {
          final compId = userMap['company_id'] is int
              ? userMap['company_id'] as int
              : int.tryParse(userMap['company_id']?.toString() ?? '');
          if (compId != null) {
            final comp = _companies.firstWhere(
              (c) => (c['id'] is int ? c['id'] : int.tryParse(c['id']?.toString() ?? '')) == compId,
              orElse: () => <String, dynamic>{},
            );
            final rawCOrg = comp['organization_id'] ?? comp['organisation_id'];
            if (rawCOrg != null) {
              uOrgId = rawCOrg is int ? rawCOrg : int.tryParse(rawCOrg.toString());
            }
          }
        }
        if (uOrgId != _selectedOrgFilter) {
          return false;
        }
      }

      // Company filter
      if (_selectedCompanyFilter != null) {
        final uCompId = userMap['company_id'] is int
            ? userMap['company_id'] as int
            : int.tryParse(userMap['company_id']?.toString() ?? '');
        if (uCompId != _selectedCompanyFilter) {
          return false;
        }
      }

      // Status filter
      if (_selectedStatusFilter != 'All') {
        final status = (userMap['status'] ?? 'Active').toString().toLowerCase();
        if (status != _selectedStatusFilter.toLowerCase()) {
          return false;
        }
      }

      return true;
    }).map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{}).toList();
  }

  List<DropdownMenuItem<String>> _buildRoleDropdownItems({
    required int? selectedCompanyId,
    required String currentVal,
  }) {
    final items = <DropdownMenuItem<String>>[];
    final seen = <String>{};
    final cp = Provider.of<CompanyProvider>(context, listen: false);

    // Filter roles: SuperAdmin, OrgAdmin, or roles belonging to the selected company
    for (final r in _roles) {
      final name = r['name']?.toString() ?? '';
      if (name.isEmpty) continue;

      // Enforce delegation boundaries: Only SuperAdmin can assign System or Org Level roles
      if (!cp.isSuperAdmin && (name == 'SuperAdmin' || r['code'] == 'super_admin' || r['is_system_role'] == true || r['scope'] == 'system')) {
        continue;
      }
      if (!cp.isSuperAdmin && (name == 'OrgAdmin' || r['scope'] == 'organisation' || r['scope'] == 'organization')) {
        continue;
      }

      final scope = r['scope']?.toString() ?? '';
      final roleCompanyId = r['company_id'] is int
          ? r['company_id'] as int
          : int.tryParse(r['company_id']?.toString() ?? '');

      // Scope match check
      final isGlobal = scope.toLowerCase() == 'global' || name == 'SuperAdmin';
      final isOrg = scope.toLowerCase() == 'organization' || name == 'OrgAdmin';
      final isCompanyRole = (roleCompanyId == null || roleCompanyId == selectedCompanyId);

      if (isGlobal || isOrg || isCompanyRole) {
        if (seen.add(name)) {
          String badgeSuffix = '';
          if (name == 'SuperAdmin' || isGlobal) {
            badgeSuffix = ' (Global)';
          } else if (name == 'OrgAdmin' || isOrg) {
            badgeSuffix = ' (Org Level)';
          } else if (scope.isNotEmpty) {
            badgeSuffix = ' (${scope[0].toUpperCase()}${scope.substring(1)})';
          }
          items.add(
            DropdownMenuItem<String>(
              value: name,
              child: Text(
                '$name$badgeSuffix',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        }
      }
    }

    // Standard fallback roles if list is empty
    if (items.isEmpty) {
      for (final defRole in ['SuperAdmin', 'OrgAdmin']) {
        if (seen.add(defRole)) {
          items.add(
            DropdownMenuItem<String>(
              value: defRole,
              child: Text(defRole, overflow: TextOverflow.ellipsis),
            ),
          );
        }
      }
    }

    if (currentVal.isNotEmpty && seen.add(currentVal)) {
      items.add(
        DropdownMenuItem<String>(
          value: currentVal,
          child: Text(currentVal, overflow: TextOverflow.ellipsis),
        ),
      );
    }

    return items;
  }

  Future<Map<String, dynamic>?> _pickUserPhoto({required bool fromCamera}) async {
    try {
      if (fromCamera) {
        final picker = ImagePicker();
        final xfile = await picker.pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
          maxWidth: 1024,
          maxHeight: 1024,
        );
        if (xfile == null) return null;
        final bytes = await xfile.readAsBytes();
        return {'bytes': bytes, 'path': xfile.path, 'name': xfile.name};
      }

      try {
        final result = await FilePicker.pickFiles(
          type: FileType.image,
        );
        if (result.isNotEmpty) {
          final f = result.first;
          Uint8List? bytes;
          try {
            bytes = await f.readAsBytes();
          } catch (_) {
            if (!kIsWeb && f.path != null) {
              bytes = await XFile(f.path!).readAsBytes();
            }
          }
          if (bytes != null && bytes.isNotEmpty) {
            return {'bytes': bytes, 'path': f.path ?? '', 'name': f.name};
          }
        }
      } catch (_) {}

      final picker = ImagePicker();
      final xfile = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (xfile == null) return null;
      final bytes = await xfile.readAsBytes();
      return {'bytes': bytes, 'path': xfile.path, 'name': xfile.name};
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              fromCamera
                  ? 'Camera is unavailable or permission was denied on this device.'
                  : 'Unable to open image picker: $e',
            ),
            backgroundColor: Colors.orange.shade800,
          ),
        );
      }
      return null;
    }
  }

  Widget _buildUserPhotoPickerSection({
    required Uint8List? pickedBytes,
    required String? existingPicUrl,
    required bool photoRemoved,
    required String fallbackInitial,
    required VoidCallback onPickFile,
    required VoidCallback onTakePhoto,
    required VoidCallback onRemove,
  }) {
    ImageProvider? bgImage;
    if (pickedBytes != null && pickedBytes.isNotEmpty) {
      bgImage = MemoryImage(pickedBytes);
    } else if (!photoRemoved && existingPicUrl != null && existingPicUrl.isNotEmpty) {
      bgImage = NetworkImage(_api.resolveMediaUrl(existingPicUrl));
    }
    final hasPhoto = bgImage != null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.teal.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.teal.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: Colors.teal.shade100,
            backgroundImage: bgImage,
            onBackgroundImageError: hasPhoto ? (_, __) {} : null,
            child: hasPhoto
                ? null
                : Text(
                    fallbackInitial.isNotEmpty ? fallbackInitial[0].toUpperCase() : 'U',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Profile Photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.photo_library_outlined, size: 15),
                      label: Text(hasPhoto ? 'Change Photo' : 'Choose Photo', style: const TextStyle(fontSize: 12)),
                      onPressed: onPickFile,
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      icon: const Icon(Icons.camera_alt_outlined, size: 15),
                      label: const Text('Take Photo', style: TextStyle(fontSize: 12)),
                      onPressed: onTakePhoto,
                    ),
                    if (hasPhoto)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          foregroundColor: Colors.red,
                        ),
                        icon: const Icon(Icons.delete_outline, size: 15),
                        label: const Text('Remove', style: TextStyle(fontSize: 12)),
                        onPressed: onRemove,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showAddUserDialog() {
    final fullNameCtrl = TextEditingController();
    final unameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final desigCtrl = TextEditingController();
    bool obscurePassword = true;
    Uint8List? pickedPhotoBytes;
    String? pickedPhotoPath;
    String? pickedPhotoName;

    int selectedOrg = 1;
    if (_organisations.isNotEmpty) {
      final match = _organisations.firstWhere(
        (o) {
          final oid = o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '');
          return oid == _selectedOrgFilter;
        },
        orElse: () => _organisations.first,
      );
      selectedOrg = match['id'] is int ? match['id'] : (int.tryParse(match['id']?.toString() ?? '1') ?? 1);
    }

    final coordinator = FormValidationCoordinator();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final screenWidth = MediaQuery.of(ctx).size.width;
          final dialogWidth = math.min(540.0, math.max(280.0, screenWidth - 48.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 8.0),
            titlePadding: const EdgeInsets.fromLTRB(20.0, 18.0, 20.0, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
            actionsOverflowButtonSpacing: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.person_add, color: Colors.teal, size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Add User Profile',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Select Organization and User Profile Details',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
                child: Form(
                  key: coordinator.formKey,
                  autovalidateMode: coordinator.autovalidateMode,
                  onChanged: coordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AppRequiredLegend(),
                      const SizedBox(height: 8),
                      ValidationSummaryBanner(coordinator: coordinator),
                      _buildUserPhotoPickerSection(
                      pickedBytes: pickedPhotoBytes,
                      existingPicUrl: null,
                      photoRemoved: false,
                      fallbackInitial: fullNameCtrl.text.trim().isNotEmpty
                          ? fullNameCtrl.text.trim()
                          : (unameCtrl.text.trim().isNotEmpty ? unameCtrl.text.trim() : 'U'),
                      onPickFile: () async {
                        final res = await _pickUserPhoto(fromCamera: false);
                        if (res != null) {
                          setDialogState(() {
                            pickedPhotoBytes = res['bytes'] as Uint8List?;
                            pickedPhotoPath = res['path']?.toString();
                            pickedPhotoName = res['name']?.toString();
                          });
                        }
                      },
                      onTakePhoto: () async {
                        final res = await _pickUserPhoto(fromCamera: true);
                        if (res != null) {
                          setDialogState(() {
                            pickedPhotoBytes = res['bytes'] as Uint8List?;
                            pickedPhotoPath = res['path']?.toString();
                            pickedPhotoName = res['name']?.toString();
                          });
                        }
                      },
                      onRemove: () {
                        setDialogState(() {
                          pickedPhotoBytes = null;
                          pickedPhotoPath = null;
                          pickedPhotoName = null;
                        });
                      },
                    ),
                    const SizedBox(height: 10),

                    // Organization Dropdown (only visible if user has org manage permissions)
                    if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                        Provider.of<CompanyProvider>(context, listen: false).hasPermission('organisation', 'manage'))
                    Builder(
                      builder: (context) {
                        final seen = <int>{};
                        final orgItems = <DropdownMenuItem<int>>[];
                        for (final o in _organisations) {
                          final oid = o['id'] is int ? o['id'] as int : (int.tryParse(o['id']?.toString() ?? '1') ?? 1);
                          if (!seen.contains(oid)) {
                            seen.add(oid);
                            final oname = o['name']?.toString() ?? 'Organization $oid';
                            orgItems.add(DropdownMenuItem<int>(
                              value: oid,
                              child: Text(oname, overflow: TextOverflow.ellipsis),
                            ));
                          }
                        }
                        if (orgItems.isEmpty) {
                          orgItems.add(const DropdownMenuItem<int>(
                            value: 1,
                            child: Text('Default Organization', overflow: TextOverflow.ellipsis),
                          ));
                          seen.add(1);
                        }
                        final effectiveValue = seen.contains(selectedOrg) ? selectedOrg : seen.first;

                        return DropdownButtonFormField<int>(
                          value: effectiveValue,
                          isExpanded: true,
                          decoration: appInputDecoration(
                            label: 'Organization',
                            required: true,
                            prefixIcon: const Icon(Icons.corporate_fare, color: Colors.teal),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          ),
                          items: orgItems,
                          validator: (v) => AppValidators.requiredDropdown(v, 'Organization'),
                          onChanged: (newOrg) {
                            if (newOrg != null) {
                              setDialogState(() {
                                selectedOrg = newOrg;
                              });
                              coordinator.onFormChanged();
                            }
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // Person Full Name
                    TextFormField(
                      controller: fullNameCtrl,
                      decoration: appInputDecoration(
                        label: 'Name',
                        required: true,
                        hintText: 'e.g. Saravanan Ganesan',
                        prefixIcon: const Icon(Icons.person_outline),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Name'),
                    ),
                    const SizedBox(height: 12),

                    // Username & Email Responsive Row
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: unameCtrl,
                                decoration: appInputDecoration(
                                  label: 'Login Username',
                                  required: true,
                                  hintText: 'e.g. saravanan',
                                  prefixIcon: const Icon(Icons.account_circle_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Login Username'),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: appInputDecoration(
                                  label: 'Email Address',
                                  hintText: 'e.g. user@domain.com',
                                  prefixIcon: const Icon(Icons.email_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: unameCtrl,
                                decoration: appInputDecoration(
                                  label: 'Login Username',
                                  required: true,
                                  hintText: 'e.g. saravanan',
                                  prefixIcon: const Icon(Icons.account_circle_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Login Username'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: appInputDecoration(
                                  label: 'Email Address',
                                  hintText: 'user@domain.com',
                                  prefixIcon: const Icon(Icons.email_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // Password with visibility toggle
                    TextFormField(
                      controller: passCtrl,
                      obscureText: obscurePassword,
                      decoration: appInputDecoration(
                        label: 'Password',
                        required: true,
                        hintText: 'Enter password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 20,
                          ),
                          onPressed: () => setDialogState(() => obscurePassword = !obscurePassword),
                        ),
                      ),
                      validator: (v) => (v == null || v.isEmpty) ? 'Password is required' : null,
                    ),
                    const SizedBox(height: 12),

                    // Phone & Designation Row
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                  prefixIcon: const Icon(Icons.phone_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: desigCtrl,
                                decoration: appInputDecoration(
                                  label: 'Designation',
                                  hintText: 'Enter designation',
                                  prefixIcon: const Icon(Icons.badge_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                  prefixIcon: const Icon(Icons.phone_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: desigCtrl,
                                decoration: appInputDecoration(
                                  label: 'Designation',
                                  hintText: 'Enter designation',
                                  prefixIcon: const Icon(Icons.badge_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.check, size: 18),
                label: const Text('Create Profile'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final fullName = fullNameCtrl.text.trim();
                  final uname = unameCtrl.text.trim();
                  final pass = passCtrl.text;
                  final email = emailCtrl.text.trim();

                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  try {
                    ApiService.lastCreatedUserId = null;
                    await _api.addUser({
                      'username': uname,
                      'name': fullName.isNotEmpty ? fullName : uname,
                      'email': email.isNotEmpty ? email : null,
                      'organization_id': selectedOrg,
                      'password': pass,
                      'hashed_password': pass,
                      'role': 'User',
                      'phone': phoneCtrl.text.trim(),
                      'designation': desigCtrl.text.trim(),
                    });
                    final createdId = ApiService.lastCreatedUserId;
                    if (createdId != null && pickedPhotoBytes != null && pickedPhotoBytes!.isNotEmpty) {
                      await _api.uploadUserProfilePicture(
                        createdId,
                        localFilePath: pickedPhotoPath,
                        bytes: pickedPhotoBytes,
                        filename: pickedPhotoName ?? 'profile.jpg',
                      );
                    }

                    if (mounted) {
                      setState(() {
                        _selectedOrgFilter = selectedOrg;
                        _selectedCompanyFilter = null;
                      });
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('User profile created successfully'),
                          backgroundColor: Colors.teal,
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('Failed to add user profile: $msg'),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  } finally {
                    if (mounted) {
                      await _loadData();
                    }
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditUserDialog(Map<String, dynamic> user) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final currentUname = cp.currentUsername?.toLowerCase() ?? '';
    final targetUname = (user['username'] ?? '').toString().toLowerCase();
    final isTargetSelf = (user['id'] != null && cp.currentUserId != null && user['id'] == cp.currentUserId) ||
        (targetUname.isNotEmpty && targetUname == currentUname);

    final isTargetSystem = user['is_global_admin'] == true ||
        user['role'] == 'SuperAdmin' ||
        user['id'] == 1 ||
        targetUname == 'admin';

    if (!cp.isSuperAdmin && isTargetSystem) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Access Denied: Only System SuperAdmin can modify System-level users.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final fullNameCtrl = TextEditingController(
      text: user['name']?.toString() ?? user['username']?.toString() ?? '',
    );
    final unameCtrl = TextEditingController(text: user['username']?.toString() ?? '');
    final emailCtrl = TextEditingController(text: user['email']?.toString() ?? '');
    final passCtrl = TextEditingController();
    final phoneCtrl = TextEditingController(text: user['phone']?.toString() ?? '');
    final desigCtrl = TextEditingController(text: user['designation']?.toString() ?? '');
    bool obscurePassword = true;

    int selectedOrg = user['organization_id'] is int
        ? user['organization_id'] as int
        : (int.tryParse(user['organization_id']?.toString() ?? '') ??
            (_organisations.isNotEmpty ? (_organisations.first['id'] as int) : 1));

    int? selectedCompany = user['company_id'] is int
        ? user['company_id'] as int
        : int.tryParse(user['company_id']?.toString() ?? '');

    int? selectedAccountId = user['relevant_account_id'] != null
        ? int.tryParse(user['relevant_account_id'].toString())
        : null;

    String roleValue = user['role']?.toString() ?? 'OrgAdmin';
    Uint8List? pickedPhotoBytes;
    String? pickedPhotoPath;
    String? pickedPhotoName;
    String? existingPicUrl = user['profile_pic']?.toString();
    bool photoRemoved = false;
    final coordinator = FormValidationCoordinator();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final screenWidth = MediaQuery.of(ctx).size.width;
          final dialogWidth = math.min(540.0, math.max(280.0, screenWidth - 48.0));

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
            contentPadding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 8.0),
            titlePadding: const EdgeInsets.fromLTRB(20.0, 18.0, 20.0, 0),
            actionsPadding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
            actionsOverflowButtonSpacing: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.edit, color: Colors.blue, size: 24),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Edit User Profile',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Update Organization, Company, and Profile Info',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: dialogWidth,
              child: SingleChildScrollView(
                child: Form(
                  key: coordinator.formKey,
                  autovalidateMode: coordinator.autovalidateMode,
                  onChanged: coordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    _buildUserPhotoPickerSection(
                      pickedBytes: pickedPhotoBytes,
                      existingPicUrl: existingPicUrl,
                      photoRemoved: photoRemoved,
                      fallbackInitial: fullNameCtrl.text.trim().isNotEmpty
                          ? fullNameCtrl.text.trim()
                          : (unameCtrl.text.trim().isNotEmpty ? unameCtrl.text.trim() : 'U'),
                      onPickFile: () async {
                        final res = await _pickUserPhoto(fromCamera: false);
                        if (res != null) {
                          setDialogState(() {
                            pickedPhotoBytes = res['bytes'] as Uint8List?;
                            pickedPhotoPath = res['path']?.toString();
                            pickedPhotoName = res['name']?.toString();
                            photoRemoved = false;
                          });
                        }
                      },
                      onTakePhoto: () async {
                        final res = await _pickUserPhoto(fromCamera: true);
                        if (res != null) {
                          setDialogState(() {
                            pickedPhotoBytes = res['bytes'] as Uint8List?;
                            pickedPhotoPath = res['path']?.toString();
                            pickedPhotoName = res['name']?.toString();
                            photoRemoved = false;
                          });
                        }
                      },
                      onRemove: () {
                        setDialogState(() {
                          pickedPhotoBytes = null;
                          pickedPhotoPath = null;
                          pickedPhotoName = null;
                          existingPicUrl = null;
                          photoRemoved = true;
                        });
                      },
                    ),
                    const SizedBox(height: 10),

                    if (isTargetSelf)
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock_outline, size: 16, color: Colors.amber.shade900),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Self-Modification Restricted: Organization, company scope, and role assignments cannot be modified on your own account.',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.amber.shade900),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Organization Dropdown (only visible if user has org manage permissions and not editing self)
                    if (!isTargetSelf && (cp.isSuperAdmin || cp.hasPermission('organisation', 'manage')))
                    DropdownButtonFormField<int>(
                      value: selectedOrg,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Organization *',
                        prefixIcon: Icon(Icons.corporate_fare, color: Colors.blue),
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      items: _organisations.map((o) {
                        final oid = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
                        final oname = o['name']?.toString() ?? 'Organization $oid';
                        return DropdownMenuItem<int>(
                          value: oid,
                          child: Text(oname, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (newOrg) {
                        if (newOrg != null) {
                          setDialogState(() {
                            selectedOrg = newOrg;
                            final newAvail = _companies.where((c) {
                              final rawOrg = c['organization_id'] ?? c['organisation_id'];
                              final orgId = rawOrg is int
                                  ? rawOrg
                                  : int.tryParse(rawOrg?.toString() ?? '');
                              return orgId == newOrg;
                            }).toList();
                            selectedCompany = newAvail.isNotEmpty
                                ? (newAvail.first['id'] is int
                                    ? newAvail.first['id'] as int
                                    : int.tryParse(newAvail.first['id'].toString()))
                                : null;
                          });
                        }
                      },
                    ),
                    if (!isTargetSelf) ...[
                      const SizedBox(height: 12),

                      // Company Dropdown (populated based on selected organization)
                      Builder(builder: (context) {
                      final availableCompanies = _companies.where((c) {
                        final rawOrg = c['organization_id'] ?? c['organisation_id'];
                        final orgId = rawOrg is int
                            ? rawOrg
                            : int.tryParse(rawOrg?.toString() ?? '');
                        return orgId == selectedOrg;
                      }).toList();

                      final validCompanyId = selectedCompany != null && availableCompanies.any((c) =>
                          (c['id'] is int ? c['id'] as int : int.tryParse(c['id'].toString())) == selectedCompany)
                          ? selectedCompany
                          : (availableCompanies.isNotEmpty
                              ? (availableCompanies.first['id'] is int
                                  ? availableCompanies.first['id'] as int
                                  : int.tryParse(availableCompanies.first['id'].toString()))
                              : null);

                      return DropdownButtonFormField<int>(
                        value: validCompanyId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Company *',
                          prefixIcon: Icon(Icons.domain, color: Colors.blue),
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        hint: Text(
                          availableCompanies.isEmpty
                              ? 'No companies for this organization'
                              : 'Select Company',
                          style: const TextStyle(color: Colors.grey),
                        ),
                        items: availableCompanies.map((c) {
                          final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                          final cname = c['name']?.toString() ?? 'Company $cid';
                          return DropdownMenuItem<int>(
                            value: cid,
                            child: Text(cname, overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: availableCompanies.isEmpty
                            ? null
                            : (newComp) {
                                if (newComp != null) {
                                  setDialogState(() {
                                    selectedCompany = newComp;
                                  });
                                }
                              },
                      );
                    }),
                    ],
                    const SizedBox(height: 12),

                    // Full Name
                    AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    TextFormField(
                      controller: fullNameCtrl,
                      decoration: appInputDecoration(
                        label: 'Name',
                        required: true,
                        hintText: 'Enter full name',
                        prefixIcon: const Icon(Icons.person_outline),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Name'),
                    ),
                    const SizedBox(height: 12),

                    // Username & Email Row
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: unameCtrl,
                                decoration: appInputDecoration(
                                  label: 'Username',
                                  required: true,
                                  hintText: 'Enter login username',
                                  prefixIcon: const Icon(Icons.account_circle_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Username'),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: appInputDecoration(
                                  label: 'Email Address',
                                  hintText: 'user@domain.com',
                                  prefixIcon: const Icon(Icons.email_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: unameCtrl,
                                decoration: appInputDecoration(
                                  label: 'Username',
                                  required: true,
                                  hintText: 'Enter login username',
                                  prefixIcon: const Icon(Icons.account_circle_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.requiredText(v, 'Username'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: appInputDecoration(
                                  label: 'Email Address',
                                  hintText: 'user@domain.com',
                                  prefixIcon: const Icon(Icons.email_outlined),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // Password (Optional on edit)
                    TextFormField(
                      controller: passCtrl,
                      obscureText: obscurePassword,
                      decoration: appInputDecoration(
                        label: 'Password (leave blank to keep unchanged)',
                        hintText: 'Optional new password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 20,
                          ),
                          onPressed: () => setDialogState(() => obscurePassword = !obscurePassword),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Phone & Designation Row
                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                  prefixIcon: Icon(Icons.phone_outlined),
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: desigCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Designation',
                                  prefixIcon: Icon(Icons.badge_outlined),
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: phoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                  prefixIcon: Icon(Icons.phone_outlined),
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: desigCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Designation',
                                  prefixIcon: Icon(Icons.badge_outlined),
                                  border: OutlineInputBorder(),
                                  contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.save, size: 18),
                label: const Text('Save Changes'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final uname = unameCtrl.text.trim();

                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(ctx);
                  setState(() => _isLoading = true);

                  try {
                    final updateData = <String, dynamic>{
                      'username': uname,
                      'name': fullNameCtrl.text.trim(),
                      'email': emailCtrl.text.trim().isNotEmpty ? emailCtrl.text.trim() : null,
                      'phone': phoneCtrl.text.trim(),
                      'designation': desigCtrl.text.trim(),
                    };
                    if (!isTargetSelf) {
                      updateData['organization_id'] = selectedOrg;
                      updateData['company_id'] = selectedCompany;
                    }

                    if (passCtrl.text.isNotEmpty) {
                      updateData['password'] = passCtrl.text;
                      updateData['hashed_password'] = passCtrl.text;
                    }

                    final userId = user['id'] is int ? user['id'] as int : int.parse(user['id'].toString());
                    await _api.updateUser(userId, updateData);
                    if (photoRemoved) {
                      final removed = await _api.deleteUserProfilePicture(userId);
                      if (removed && isTargetSelf && mounted) {
                        cp.updateProfilePic(null);
                      }
                    } else if (pickedPhotoBytes != null && pickedPhotoBytes!.isNotEmpty) {
                      final uploadedUrl = await _api.uploadUserProfilePicture(
                        userId,
                        localFilePath: pickedPhotoPath,
                        bytes: pickedPhotoBytes,
                        filename: pickedPhotoName ?? 'profile.jpg',
                      );
                      if (uploadedUrl != null && isTargetSelf && mounted) {
                        cp.updateProfilePic(uploadedUrl);
                      }
                    }

                    if (mounted) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('User profile updated successfully'),
                          backgroundColor: Colors.teal,
                        ),
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('Failed to update user profile: $e'),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  } finally {
                    if (mounted) {
                      await _loadData();
                    }
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _toggleUserStatus(Map<String, dynamic> user) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final userId = user['id'] is int ? user['id'] as int : int.parse(user['id'].toString());
    final currentUname = cp.currentUsername?.toLowerCase() ?? '';
    final targetUname = (user['username'] ?? '').toString().toLowerCase();
    final isTargetSelf = (user['id'] != null && cp.currentUserId != null && user['id'] == cp.currentUserId) ||
        (targetUname.isNotEmpty && targetUname == currentUname);

    if (isTargetSelf) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Self-Modification Prohibited: You cannot deactivate your own account.'), backgroundColor: Colors.red),
      );
      return;
    }

    final isTargetSystem = user['is_global_admin'] == true ||
        user['role'] == 'SuperAdmin' ||
        user['id'] == 1 ||
        targetUname == 'admin';

    if (!cp.isSuperAdmin && isTargetSystem) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: Only System SuperAdmin can change System-level user status.'), backgroundColor: Colors.red),
      );
      return;
    }

    final currentStatus = user['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} User Profile?'),
        content: Text('Are you sure you want to change the status of "${user['username']}" to $newStatus?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: newStatus == 'Active' ? Colors.green : Colors.orange,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await _api.updateUserStatus(userId, newStatus);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('User status updated to $newStatus'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to update status: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadData();
        }
      }
    }
  }

  Future<void> _deleteUser(dynamic rawId) async {
    final messenger = ScaffoldMessenger.of(context);
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final userId = rawId is int ? rawId : int.parse(rawId.toString());

    if (userId == cp.currentUserId) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Self-Modification Prohibited: You cannot delete your own account.'), backgroundColor: Colors.red),
      );
      return;
    }

    final targetUser = _users.firstWhere((u) => u['id'] == userId, orElse: () => null);
    if (targetUser != null && !cp.isSuperAdmin) {
      final isTargetSys = targetUser['is_global_admin'] == true ||
          targetUser['role'] == 'SuperAdmin' ||
          targetUser['id'] == 1 ||
          (targetUser['username']?.toString().toLowerCase() == 'admin');
      if (isTargetSys) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Access Denied: Only System SuperAdmin can delete System-level users.'), backgroundColor: Colors.red),
        );
        return;
      }
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete User Profile'),
        content: const Text(
          'Are you sure you want to delete this user profile? This action will remove all role assignments for this user.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await _api.deleteUser(userId);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('User deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete user: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadData();
        }
      }
    }
  }

  Widget _buildRoleBadge(String? roleName) {
    final r = roleName ?? 'User';
    Color bgColor;
    Color textColor;
    IconData icon;

    if (r == 'SuperAdmin') {
      bgColor = Colors.deepPurple.shade50;
      textColor = Colors.deepPurple.shade800;
      icon = Icons.shield;
    } else if (r == 'OrgAdmin') {
      bgColor = Colors.indigo.shade50;
      textColor = Colors.indigo.shade800;
      icon = Icons.admin_panel_settings;
    } else if (r == 'ReadOnly' || r.toLowerCase().contains('read')) {
      bgColor = Colors.orange.shade50;
      textColor = Colors.orange.shade800;
      icon = Icons.visibility;
    } else {
      bgColor = Colors.teal.shade50;
      textColor = Colors.teal.shade800;
      icon = Icons.badge;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: textColor.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: textColor),
          const SizedBox(width: 4),
          Text(
            r,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: textColor),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final filteredUsers = _getFilteredUsers();

    Widget contentWidget;
    if (_isLoading) {
      contentWidget = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      contentWidget = Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 16),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red, fontSize: 14),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh),
                label: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    } else if (filteredUsers.isEmpty) {
      contentWidget = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person_search, size: 54, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            Text(
              _searchQuery.isNotEmpty || _selectedOrgFilter != null || _selectedCompanyFilter != null
                  ? 'No users match the selected filters.'
                  : 'No user profiles found. Click "Add User Profile" to create one.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
            ),
          ],
        ),
      );
    } else {
      contentWidget = ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        itemCount: filteredUsers.length,
        itemBuilder: (context, idx) {
          final user = filteredUsers[idx];
          final rawUname = user['username']?.toString() ?? 'User';
          final fullName = user['name']?.toString();
          final displayName = (fullName != null && fullName.isNotEmpty) ? fullName : rawUname;
          final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U';
          final status = user['status']?.toString() ?? 'Active';
          final isActive = status.toLowerCase() == 'active';
          final email = user['email']?.toString();
          final phone = user['phone']?.toString();
          final desig = user['designation']?.toString() ?? 'Staff';
          final orgName = _getOrgName(user['organization_id']);
          final compName = _getCompanyName(user['company_id']);
          final accountName = _getAccountName(user['relevant_account_id']);
          final role = user['role']?.toString() ?? 'User';
          final picUrl = user['profile_pic']?.toString();

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 5),
            elevation: 1.5,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: Colors.grey.shade200),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: Colors.teal.shade50,
                    backgroundImage: (picUrl != null && picUrl.isNotEmpty)
                        ? NetworkImage(Provider.of<ApiService>(context, listen: false).resolveMediaUrl(picUrl))
                        : null,
                    onBackgroundImageError: (picUrl != null && picUrl.isNotEmpty) ? (_, __) {} : null,
                    child: (picUrl == null || picUrl.isEmpty)
                        ? Text(
                            initial,
                            style: TextStyle(
                              color: Colors.teal.shade800,
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),

                  // Main Details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Name and Username
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              displayName,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                            ),
                            if (displayName != rawUname)
                              Text(
                                '(@$rawUname)',
                                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),

                        // Organization Badge
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.blueGrey.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.blueGrey.shade200),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.corporate_fare, size: 13, color: Colors.blueGrey),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Organization: $orgName',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.blueGrey.shade800,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),

                        // Contact Details Row (Designation, Email, Phone)
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // Designation
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.badge_outlined, size: 13, color: Colors.grey.shade600),
                                const SizedBox(width: 4),
                                Text(desig, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                              ],
                            ),

                            // Email
                            if (email != null && email.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.email_outlined, size: 13, color: Colors.grey.shade600),
                                  const SizedBox(width: 4),
                                  Text(email, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                ],
                              ),

                            // Phone
                            if (phone != null && phone.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.phone_outlined, size: 13, color: Colors.grey.shade600),
                                  const SizedBox(width: 4),
                                  Text(phone, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Actions Popup Menu
                  Builder(
                    builder: (context) {
                      final cp = Provider.of<CompanyProvider>(context, listen: false);
                      final currentUname = cp.currentUsername?.toLowerCase() ?? '';
                      final targetUname = (user['username'] ?? '').toString().toLowerCase();
                      final isTargetSelf = (user['id'] != null && cp.currentUserId != null && user['id'] == cp.currentUserId) ||
                          (targetUname.isNotEmpty && targetUname == currentUname);

                      final isTargetSystemAdmin = user['is_global_admin'] == true ||
                          user['role'] == 'SuperAdmin' ||
                          user['id'] == 1 ||
                          targetUname == 'admin';

                      if (!cp.isSuperAdmin && isTargetSystemAdmin) {
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.purple.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.purple.shade200),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.shield, size: 14, color: Colors.purple.shade800),
                              const SizedBox(width: 4),
                              Text(
                                'System Admin',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.purple.shade800),
                              ),
                            ],
                          ),
                        );
                      }

                      final canEditUser = cp.isSuperAdmin ||
                          cp.hasPermission('settings.users', 'edit') ||
                          cp.hasPermission('settings.users', 'manage') ||
                          cp.hasPermission('users', 'edit') ||
                          cp.hasPermission('users', 'manage');
                      final canDeleteUser = cp.isSuperAdmin ||
                          cp.hasPermission('settings.users', 'delete') ||
                          cp.hasPermission('users', 'delete');

                      final showActions = canEditUser || (canDeleteUser && !isTargetSelf);
                      if (!showActions) {
                        return const SizedBox.shrink();
                      }

                      return PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: Colors.grey),
                        tooltip: 'Actions',
                        onSelected: (val) {
                          if (val == 'edit') _showEditUserDialog(user);
                          if (val == 'status') _toggleUserStatus(user);
                          if (val == 'delete') _deleteUser(user['id']);
                        },
                        itemBuilder: (ctx) => [
                          if (canEditUser)
                            const PopupMenuItem(
                              value: 'edit',
                              child: Row(
                                children: [
                                  Icon(Icons.edit, color: Colors.blue, size: 18),
                                  SizedBox(width: 10),
                                  Text('Edit Profile'),
                                ],
                              ),
                            ),
                          if (canDeleteUser && !isTargetSelf)
                            const PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(Icons.delete, color: Colors.red, size: 18),
                                  SizedBox(width: 10),
                                  Text('Delete Profile'),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    return Column(
      children: [
        // Top Filter Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Column(
            children: [
              // Search & Add Button Row (responsive so narrow widths never overflow)
              LayoutBuilder(
                builder: (context, topBox) {
                  final cp = Provider.of<CompanyProvider>(context, listen: false);
                  final canCreateUser = cp.isSuperAdmin ||
                      cp.hasPermission('settings.users', 'create') ||
                      cp.hasPermission('settings.users', 'manage') ||
                      cp.hasPermission('users', 'create') ||
                      cp.hasPermission('users', 'manage');
                  final searchInput = TextField(
                    decoration: InputDecoration(
                      hintText: 'Search by name, username, email, designation...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () => setState(() => _searchQuery = ''),
                            )
                          : null,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      isDense: true,
                    ),
                    onChanged: (val) => setState(() => _searchQuery = val),
                  );
                  final addUserBtn = ElevatedButton.icon(
                    onPressed: _showAddUserDialog,
                    icon: const Icon(Icons.person_add, size: 18),
                    label: const Text('Add User Profile'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  );
                  if (topBox.maxWidth < 540) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: searchInput),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: const Icon(Icons.refresh),
                              tooltip: 'Refresh Data',
                              onPressed: _loadData,
                            ),
                          ],
                        ),
                        if (canCreateUser) ...[
                          const SizedBox(height: 8),
                          addUserBtn,
                        ],
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: searchInput),
                      if (canCreateUser)
                        Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: addUserBtn,
                        ),
                      const SizedBox(width: 6),
                      IconButton(
                        icon: const Icon(Icons.refresh),
                        tooltip: 'Refresh Data',
                        onPressed: _loadData,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),

              // Filter Dropdowns Row
              LayoutBuilder(
                builder: (context, constraints) {
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // Organization Filter (only for users with org read/manage permissions)
                      if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('organisation', 'read') ||
                          Provider.of<CompanyProvider>(context, listen: false).hasPermission('organisation', 'manage'))
                      Builder(builder: (context) {
                        final cp = Provider.of<CompanyProvider>(context, listen: false);
                        final visibleOrgs = _organisations.where((o) {
                          if (cp.isSuperAdmin || cp.currentOrgId == null) return true;
                          final oid = o['id'] is int ? o['id'] as int : int.tryParse(o['id']?.toString() ?? '');
                          return oid == cp.currentOrgId;
                        }).toList();

                        final validOrgValue = visibleOrgs.any((o) {
                          final oid = o['id'] is int ? o['id'] as int : int.tryParse(o['id']?.toString() ?? '');
                          return oid == _selectedOrgFilter;
                        }) ? _selectedOrgFilter : null;

                        return SizedBox(
                          width: 190,
                          child: DropdownButtonFormField<int?>(
                            value: validOrgValue,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Organization',
                              prefixIcon: const Icon(Icons.corporate_fare, size: 16),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              isDense: true,
                            ),
                            items: [
                              if (cp.isSuperAdmin)
                                const DropdownMenuItem<int?>(
                                  value: null,
                                  child: Text('All Organizations', overflow: TextOverflow.ellipsis),
                                ),
                              ...visibleOrgs.map((o) {
                                final oid = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
                                return DropdownMenuItem<int?>(
                                  value: oid,
                                  child: Text(o['name']?.toString() ?? 'Org $oid', overflow: TextOverflow.ellipsis),
                                );
                              }),
                            ],
                            onChanged: (val) {
                              setState(() {
                                _selectedOrgFilter = val;
                                _selectedCompanyFilter = null; // reset company filter
                              });
                              _loadData();
                            },
                          ),
                        );
                      }),

                      // Company Filter
                      Builder(builder: (context) {
                        final visibleComps = _companies.where((c) {
                          if (_selectedOrgFilter == null) return true;
                          final rawOrg = c['organization_id'] ?? c['organisation_id'];
                          final oId = rawOrg is int
                              ? rawOrg
                              : int.tryParse(rawOrg?.toString() ?? '');
                          return oId == _selectedOrgFilter;
                        }).toList();

                        final validCompanyValue = visibleComps.any((c) {
                          final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '');
                          return cid == _selectedCompanyFilter;
                        }) ? _selectedCompanyFilter : null;

                        return SizedBox(
                          width: 190,
                          child: DropdownButtonFormField<int?>(
                            value: validCompanyValue,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Company',
                              prefixIcon: const Icon(Icons.domain, size: 16),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              isDense: true,
                            ),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('All Companies', overflow: TextOverflow.ellipsis),
                              ),
                              ...visibleComps.map((c) {
                                final cid = c['id'] is int ? c['id'] as int : int.parse(c['id'].toString());
                                return DropdownMenuItem<int?>(
                                  value: cid,
                                  child: Text(c['name']?.toString() ?? 'Company $cid', overflow: TextOverflow.ellipsis),
                                );
                              }),
                            ],
                            onChanged: (val) {
                              setState(() => _selectedCompanyFilter = val);
                              _loadData();
                            },
                          ),
                        );
                      }),

                      // Status Filter
                      SizedBox(
                        width: 130,
                        child: DropdownButtonFormField<String>(
                          value: _selectedStatusFilter,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Status',
                            prefixIcon: const Icon(Icons.filter_alt, size: 16),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(value: 'All', child: Text('All Status')),
                            DropdownMenuItem(value: 'Active', child: Text('Active')),
                            DropdownMenuItem(value: 'Inactive', child: Text('Inactive')),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _selectedStatusFilter = val);
                          },
                        ),
                      ),

                      // Result Counter Badge
                      Chip(
                        label: Text(
                          '${filteredUsers.length} Users',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        backgroundColor: Colors.teal.shade50,
                        side: BorderSide(color: Colors.teal.shade200),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),

        // User Profiles List / Loader
        Expanded(
          child: contentWidget,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isEmbedded) {
      return Material(child: _buildBody());
    }

    return CustomScaffold(
      title: 'User Profile Management',
      onRefresh: _loadData,
      body: _buildBody(),
    );
  }
}
