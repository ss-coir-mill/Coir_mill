import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../services/api_service.dart';
import '../../providers/company_provider.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/form_validation_helper.dart';
import 'organization_management_screen.dart';

class CompanyManagementScreen extends StatefulWidget {
  final int? filterOrgId;
  final bool openAddDialog;

  const CompanyManagementScreen({
    Key? key,
    this.filterOrgId,
    this.openAddDialog = false,
  }) : super(key: key);

  static Future<void> showAddCompanyDialog(
    BuildContext context, {
    int? defaultOrgId,
    VoidCallback? onCompanyAdded,
    List<Map<String, dynamic>>? initialOrgs,
  }) async {
    final api = ApiService();
    final cp = Provider.of<CompanyProvider>(context, listen: false);

    List<Map<String, dynamic>> orgs = initialOrgs != null && initialOrgs.isNotEmpty
        ? initialOrgs
        : cp.availableOrganisations;

    if (orgs.isEmpty) {
      try {
        final fetched = await api.fetchOrganisations();
        if (fetched.isNotEmpty) {
          orgs = fetched;
        }
      } catch (_) {}
    }

    int selectedOrg = defaultOrgId ??
        cp.currentOrgId ??
        (orgs.isNotEmpty ? (orgs.first['id'] is int ? orgs.first['id'] as int : int.parse(orgs.first['id'].toString())) : 1);

    if (orgs.isNotEmpty && !orgs.any((o) => (o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '')) == selectedOrg)) {
      final firstId = orgs.first['id'];
      selectedOrg = firstId is int ? firstId : int.parse(firstId.toString());
    }

    if (!cp.isSuperAdmin && cp.currentOrgId != null) {
      selectedOrg = cp.currentOrgId!;
    }

    final nameCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final ownerCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    bool isSubmitting = false;
    Uint8List? pickedLogoBytes;
    String? pickedLogoName;
    final coordinator = FormValidationCoordinator();

    if (!context.mounted) {
      coordinator.dispose();
      nameCtrl.dispose();
      phoneCtrl.dispose();
      emailCtrl.dispose();
      addressCtrl.dispose();
      ownerCtrl.dispose();
      descCtrl.dispose();
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.add_business, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              const Expanded(child: Text('Create New Company')),
            ],
          ),
          content: SingleChildScrollView(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 500),
              width: MediaQuery.of(ctx).size.width,
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (orgs.isNotEmpty && cp.isSuperAdmin && orgs.length > 1) ...[
                      AppStandardDropdown<int>(
                        value: selectedOrg,
                        items: orgs
                            .map((o) => o['id'] is int ? o['id'] as int : int.parse(o['id'].toString()))
                            .toList(),
                        labelText: 'Organization',
                        hintText: 'Select Organization',
                        isRequired: true,
                        enabled: !isSubmitting,
                        itemLabel: (oid) {
                          final o = orgs.firstWhere(
                            (item) => (item['id'] is int ? item['id'] as int : int.parse(item['id'].toString())) == oid,
                            orElse: () => {},
                          );
                          return o['name']?.toString() ?? 'Organization $oid';
                        },
                        validator: (v) => AppValidators.requiredDropdown(v, 'Organization'),
                        onChanged: isSubmitting
                            ? null
                            : (val) {
                                if (val != null) setDialogState(() => selectedOrg = val);
                                coordinator.onFormChanged();
                              },
                      ),
                      const SizedBox(height: 12),
                    ] else if (orgs.isNotEmpty) ...[
                      Builder(
                        builder: (_) {
                          final matched = orgs.firstWhere(
                            (o) => (o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '')) == selectedOrg,
                            orElse: () => orgs.first,
                          );
                          final oname = matched['name']?.toString() ?? 'Organization #$selectedOrg';
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.teal.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.teal.shade200),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.apartment, size: 18, color: Colors.teal),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Organization: $oname',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],

                    TextFormField(
                      controller: nameCtrl,
                      enabled: !isSubmitting,
                      decoration: appInputDecoration(
                        label: 'Company Name',
                        required: true,
                        hintText: 'e.g. SS Enterprises',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Company Name'),
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        CircleAvatar(
                          radius: 24,
                          backgroundColor: Colors.teal.shade50,
                          backgroundImage: pickedLogoBytes != null
                              ? MemoryImage(pickedLogoBytes!)
                              : null,
                          child: pickedLogoBytes == null
                              ? Icon(Icons.business, color: Colors.teal.shade700)
                              : null,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.upload_file, size: 16),
                                label: Text(pickedLogoBytes == null ? 'Upload Company Logo' : 'Change Logo'),
                                onPressed: isSubmitting
                                    ? null
                                    : () async {
                                        final XFile? img = await ImagePicker().pickImage(source: ImageSource.gallery);
                                        if (img != null) {
                                          final bytes = await img.readAsBytes();
                                          setDialogState(() {
                                            pickedLogoBytes = bytes;
                                            pickedLogoName = img.name.isNotEmpty ? img.name : 'company_logo.png';
                                          });
                                        }
                                      },
                              ),
                              if (pickedLogoBytes != null)
                                TextButton(
                                  onPressed: isSubmitting
                                      ? null
                                      : () => setDialogState(() {
                                            pickedLogoBytes = null;
                                            pickedLogoName = null;
                                          }),
                                  child: const Text('Remove'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: ownerCtrl,
                      enabled: !isSubmitting,
                      decoration: appInputDecoration(
                        label: 'Managing Director Name',
                        hintText: 'Enter managing director name',
                      ),
                    ),
                    const SizedBox(height: 12),

                    LayoutBuilder(
                      builder: (context, fConstraints) {
                        if (fConstraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: phoneCtrl,
                                enabled: !isSubmitting,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: emailCtrl,
                                enabled: !isSubmitting,
                                decoration: appInputDecoration(
                                  label: 'Email',
                                  hintText: 'Enter email address',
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
                                controller: phoneCtrl,
                                enabled: !isSubmitting,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: emailCtrl,
                                enabled: !isSubmitting,
                                decoration: appInputDecoration(
                                  label: 'Email',
                                  hintText: 'Enter email address',
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: addressCtrl,
                      enabled: !isSubmitting,
                      decoration: appInputDecoration(
                        label: 'Address',
                        hintText: 'Enter company address',
                      ),
                      maxLines: 2,
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: descCtrl,
                      enabled: !isSubmitting,
                      decoration: appInputDecoration(
                        label: 'Description',
                        hintText: 'Enter company description (optional)',
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (!await coordinator.validateAndFocus()) {
                        setDialogState(() {});
                        return;
                      }
                      final name = nameCtrl.text.trim();
                      setDialogState(() => isSubmitting = true);
                      final code = name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toUpperCase();

                      final res = await api.createCompany(
                        orgId: selectedOrg,
                        name: name,
                        code: code,
                        address: addressCtrl.text.trim(),
                        phone: phoneCtrl.text.trim(),
                        email: emailCtrl.text.trim(),
                        owner: ownerCtrl.text.trim(),
                        managingDirectorName: ownerCtrl.text.trim(),
                        description: descCtrl.text.trim(),
                      );

                      final createdCid = res?['id'] is int
                          ? res!['id'] as int
                          : int.tryParse(res?['id']?.toString() ?? '');
                      if (pickedLogoBytes != null &&
                          pickedLogoName != null &&
                          createdCid != null &&
                          !(res?.containsKey('error') ?? true)) {
                        await api.uploadLogoBytes(
                          pickedLogoBytes!,
                          pickedLogoName!,
                          companyId: createdCid,
                        );
                      }

                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                      }

                      if (context.mounted) {
                        if (res != null && res.containsKey('error')) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res['error'].toString()), backgroundColor: Colors.red),
                          );
                        } else if (res != null && res['status'] == 'Provisioning-Failed') {
                          final compId = res['id'] is int ? res['id'] as int : int.tryParse(res['id']?.toString() ?? '');
                          if (compId != null) {
                            final retryRes = await api.retryProvisionCompany(compId);
                            if (retryRes != null && retryRes['status'] == 'Active') {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Company "$name" created and activated successfully!'), backgroundColor: Colors.teal),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Company created. Provisioning notice: ${retryRes?['provisioning_error'] ?? res['provisioning_error'] ?? 'Please retry'}'),
                                  backgroundColor: Colors.orange,
                                ),
                              );
                            }
                          }
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Company "$name" created successfully!'), backgroundColor: Colors.teal),
                          );
                        }
                      }

                      if (onCompanyAdded != null) {
                        onCompanyAdded();
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Create Company'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  State<CompanyManagementScreen> createState() => _CompanyManagementScreenState();
}

class _CompanyManagementScreenState extends State<CompanyManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _organisations = [];
  List<Map<String, dynamic>> _companies = [];
  int? _selectedOrgId;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _selectedOrgId = widget.filterOrgId;
    _loadData().then((_) {
      if (widget.openAddDialog && mounted) {
        _showAddCompanyDialog();
      }
    });
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final orgs = await _api.fetchOrganisations();
      _organisations = orgs;

      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (!cp.isSuperAdmin) {
        // Organization-level user is strictly scoped to their own organization
        if (cp.currentOrgId != null) {
          _selectedOrgId = cp.currentOrgId;
        } else if (_organisations.isNotEmpty) {
          final firstOid = _organisations.first['id'] is int ? _organisations.first['id'] as int : int.tryParse(_organisations.first['id']?.toString() ?? '');
          if (firstOid != null) _selectedOrgId = firstOid;
        }
      }

      if (_selectedOrgId != null) {
        _companies = await _api.fetchCompaniesForOrg(_selectedOrgId!);
      } else {
        // Fetch all companies across all orgs
        List<Map<String, dynamic>> allComps = [];
        for (final o in orgs) {
          final orgId = o['id'] is int ? o['id'] as int : int.parse(o['id'].toString());
          final comps = await _api.fetchCompaniesForOrg(orgId);
          allComps.addAll(comps);
        }
        // Deduplicate by company ID
        final seen = <int>{};
        final uniqueComps = <Map<String, dynamic>>[];
        for (final c in allComps) {
          final cid = c['id'] is int ? c['id'] as int : int.tryParse(c['id']?.toString() ?? '0') ?? 0;
          if (!seen.contains(cid)) {
            seen.add(cid);
            uniqueComps.add(c);
          }
        }
        _companies = uniqueComps;
      }

      setState(() => _isLoading = false);
    } catch (e) {
      setState(() {
        _error = 'Failed to load company data: $e';
        _isLoading = false;
      });
    }
  }

  void _showAddCompanyDialog() {
    CompanyManagementScreen.showAddCompanyDialog(
      context,
      defaultOrgId: _selectedOrgId,
      initialOrgs: _organisations,
      onCompanyAdded: _loadData,
    );
  }

  void _showEditCompanyDialog(Map<String, dynamic> comp) {
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
    final nameCtrl = TextEditingController(text: comp['name']?.toString() ?? '');
    final addressCtrl = TextEditingController(text: comp['address']?.toString() ?? '');
    final phoneCtrl = TextEditingController(text: comp['phone']?.toString() ?? '');
    final emailCtrl = TextEditingController(text: comp['email']?.toString() ?? '');
    final ownerCtrl = TextEditingController(text: comp['managing_director_name']?.toString() ?? comp['owner']?.toString() ?? '');
    final descCtrl = TextEditingController(text: comp['description']?.toString() ?? '');
    int? currentOrg = comp['organisation_id'] is int
        ? comp['organisation_id'] as int
        : int.tryParse(comp['organisation_id']?.toString() ?? '');

    Uint8List? pickedLogoBytes;
    String? pickedLogoName;
    String? existingLogoUrl = comp['logo_filename']?.toString();
    final coordinator = FormValidationCoordinator();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.edit_note, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              const Expanded(child: Text('Edit Company')),
            ],
          ),
          content: SingleChildScrollView(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 500),
              width: MediaQuery.of(ctx).size.width,
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin) ...[
                      AppStandardDropdown<int>(
                        value: currentOrg,
                        items: _organisations
                            .map((o) => o['id'] is int ? o['id'] as int : int.parse(o['id'].toString()))
                            .toList(),
                        labelText: 'Organization',
                        hintText: 'Select Organization',
                        isRequired: true,
                        itemLabel: (oid) {
                          final o = _organisations.firstWhere(
                            (item) => (item['id'] is int ? item['id'] as int : int.parse(item['id'].toString())) == oid,
                            orElse: () => {},
                          );
                          return o['name']?.toString() ?? 'Organization $oid';
                        },
                        validator: (v) => AppValidators.requiredDropdown(v, 'Organization'),
                        onChanged: (val) {
                          setDialogState(() => currentOrg = val);
                          coordinator.onFormChanged();
                        },
                      ),
                      const SizedBox(height: 12),
                    ] else ...[
                      Builder(builder: (_) {
                        final matched = _organisations.firstWhere(
                          (o) => (o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '')) == currentOrg,
                          orElse: () => _organisations.isNotEmpty ? _organisations.first : {},
                        );
                        final oname = matched['name']?.toString() ?? 'Organization #$currentOrg';
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.blueGrey.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.blueGrey.shade200),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.corporate_fare, size: 16, color: Colors.blueGrey),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Organization: $oname',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],

                    TextFormField(
                      controller: nameCtrl,
                      decoration: appInputDecoration(
                        label: 'Company Name',
                        required: true,
                        hintText: 'Enter company name',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Company Name'),
                    ),
                    const SizedBox(height: 12),

                    Builder(builder: (_) {
                      final ImageProvider? existingImg = pickedLogoBytes != null
                          ? MemoryImage(pickedLogoBytes!)
                          : _api.buildMediaImageProvider(existingLogoUrl);
                      return Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor: Colors.teal.shade50,
                            backgroundImage: existingImg,
                            child: existingImg == null
                                ? Icon(Icons.business, color: Colors.teal.shade700)
                                : null,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.upload_file, size: 16),
                                  label: Text(existingImg == null ? 'Upload Company Logo' : 'Change Logo'),
                                  onPressed: () async {
                                    final XFile? img = await ImagePicker().pickImage(source: ImageSource.gallery);
                                    if (img != null) {
                                      final bytes = await img.readAsBytes();
                                      setDialogState(() {
                                        pickedLogoBytes = bytes;
                                        pickedLogoName = img.name.isNotEmpty ? img.name : 'company_logo.png';
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: ownerCtrl,
                      decoration: appInputDecoration(
                        label: 'Managing Director Name',
                        hintText: 'Enter managing director name',
                      ),
                    ),
                    const SizedBox(height: 12),

                    LayoutBuilder(
                      builder: (context, constraints) {
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              TextFormField(
                                controller: phoneCtrl,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: emailCtrl,
                                decoration: appInputDecoration(
                                  label: 'Email',
                                  hintText: 'Enter email address',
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
                                controller: phoneCtrl,
                                decoration: appInputDecoration(
                                  label: 'Phone',
                                  hintText: 'Enter phone number',
                                ),
                                validator: (v) => AppValidators.phone(v, required: false),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: emailCtrl,
                                decoration: appInputDecoration(
                                  label: 'Email',
                                  hintText: 'Enter email address',
                                ),
                                validator: (v) => AppValidators.email(v, required: false),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: addressCtrl,
                      decoration: appInputDecoration(
                        label: 'Address',
                        hintText: 'Enter company address',
                      ),
                      maxLines: 2,
                    ),
                    const SizedBox(height: 12),

                    TextFormField(
                      controller: descCtrl,
                      decoration: appInputDecoration(
                        label: 'Description',
                        hintText: 'Enter description (optional)',
                      ),
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDialogState(() {});
                  return;
                }
                final name = nameCtrl.text.trim();
                final code = (comp['code'] != null && comp['code'].toString().isNotEmpty)
                    ? comp['code'].toString()
                    : name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toUpperCase();
                Navigator.pop(ctx);
                setState(() => _isLoading = true);

                await _api.updateCompany(
                  compId,
                  name: name,
                  code: code,
                  organisationId: currentOrg,
                  address: addressCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                  email: emailCtrl.text.trim(),
                  owner: ownerCtrl.text.trim(),
                  managingDirectorName: ownerCtrl.text.trim(),
                  description: descCtrl.text.trim(),
                );
                if (pickedLogoBytes != null && pickedLogoName != null) {
                  await _api.uploadLogoBytes(
                    pickedLogoBytes!,
                    pickedLogoName!,
                    companyId: compId,
                  );
                }
                if (mounted) {
                  final cp = Provider.of<CompanyProvider>(context, listen: false);
                  if (cp.currentCompanyId == compId) {
                    await cp.fetchCompanyInfo(_api);
                    await cp.refreshProfile(_api);
                  }
                }
                await _loadData();
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      coordinator.dispose();
      nameCtrl.dispose();
      phoneCtrl.dispose();
      emailCtrl.dispose();
      addressCtrl.dispose();
      ownerCtrl.dispose();
      descCtrl.dispose();
    });
  }

  Future<void> _deleteCompany(Map<String, dynamic> comp) async {
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
    final compName = comp['name']?.toString() ?? 'Company';
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuperAdmin = cp.isSuperAdmin || cp.isOrgAdmin || cp.canAddCompany;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red),
            SizedBox(width: 8),
            Expanded(child: Text('Delete Company?')),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete "$compName"?\n\n'
            'This will permanently delete "$compName" and automatically remove all associated records (employees, transactions, invoices, inventory, vehicles, and assets).\n\n'
            'This action cannot be undone.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      final res = await _api.deleteCompany(compId);
      if (!mounted) return;
      if (res['success'] == true) {
        if (cp.currentCompanyId == compId) {
          await cp.clearActiveCompany(_api);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Company deleted successfully.'),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 44),
            title: const Text('Cannot Delete Company'),
            content: Text(
              res['message']?.toString() ?? 'Failed to delete company.',
              style: const TextStyle(fontSize: 14, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Understood'),
              ),
              if ((comp['status'] ?? 'Active') == 'Active')
                ElevatedButton.icon(
                  icon: const Icon(Icons.toggle_off, size: 18),
                  label: const Text('Deactivate Instead'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.amber.shade800),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _toggleCompanyStatus(comp);
                  },
                ),
              if (isSuperAdmin)
                ElevatedButton.icon(
                  icon: const Icon(Icons.delete_forever, size: 18, color: Colors.white),
                  label: const Text('Delete Company', style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _forceDeleteCompany(comp);
                  },
                ),
            ],
          ),
        );
      }
      await _loadData();
    }
  }

  Future<void> _forceDeleteCompany(Map<String, dynamic> comp) async {
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
    final compName = comp['name']?.toString() ?? 'Company';
    final cp = Provider.of<CompanyProvider>(context, listen: false);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.dangerous, color: Colors.red, size: 28),
            SizedBox(width: 8),
            Expanded(child: Text('Confirm Company Deletion')),
          ],
        ),
        content: Text(
          'WARNING: You are about to permanently delete "$compName" along with all associated historical records, transactions, invoices, and product data.\n\n'
          'This action is irreversible and restricted strictly to system-level Super Admins.\n\n'
          'Are you sure you want to permanently delete this company?',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade900),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Permanently Delete', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isLoading = true);
      final res = await _api.deleteCompany(compId, force: true);
      if (!mounted) return;
      if (res['success'] == true) {
        if (cp.currentCompanyId == compId) {
          await cp.clearActiveCompany(_api);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Company and all associated records deleted.'),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Failed to force delete company.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      await _loadData();
    }
  }

  Future<void> _toggleCompanyStatus(Map<String, dynamic> comp) async {
    final currentStatus = comp['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';
    final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} Company?'),
        content: Text(
          'Are you sure you want to change status of "${comp['name']}" to $newStatus?\n'
          '${newStatus == 'Inactive' ? 'Users belonging to this company will not be able to log in or post transactions.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: newStatus == 'Active' ? Colors.green : Colors.red,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      await _api.setCompanyStatus(compId, newStatus);
      await _loadData();
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return Colors.green;
      case 'provisioning':
        return Colors.orange;
      case 'provisioning-failed':
        return Colors.red;
      case 'suspended':
      case 'inactive':
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _companies.where((c) {
      final q = _searchQuery.toLowerCase();
      final n = (c['name']?.toString() ?? '').toLowerCase();
      final cd = (c['code']?.toString() ?? '').toLowerCase();
      return n.contains(q) || cd.contains(q);
    }).toList();

    final company = Provider.of<CompanyProvider>(context, listen: false);

    return CustomScaffold(
      title: 'Company Management',
      actions: [
        if (company.isSuperAdmin ||
            company.hasPermission('organisation', 'read') ||
            company.hasPermission('organisation', 'manage'))
          IconButton(
            icon: const Icon(Icons.corporate_fare),
            tooltip: 'Manage Organisations',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const OrganizationManagementScreen(),
                ),
              ).then((_) => _loadData());
            },
          ),
      ],
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Responsive Filter Bar (Prevents Overflow)
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isCompact = constraints.maxWidth < 768;

                    final visibleOrgs = _organisations.where((o) {
                      final cp = Provider.of<CompanyProvider>(context, listen: false);
                      if (cp.isSuperAdmin || cp.currentOrgId == null) return true;
                      final oid = o['id'] is int ? o['id'] as int : int.tryParse(o['id']?.toString() ?? '');
                      return oid == cp.currentOrgId;
                    }).toList();
                    final bool showAllOrgs = Provider.of<CompanyProvider>(context, listen: false).isSuperAdmin;
                    final orgSelector = AppStandardDropdown<int?>(
                      value: _selectedOrgId,
                      items: <int?>[
                        if (showAllOrgs) null,
                        ...visibleOrgs.map((o) => o['id'] is int ? o['id'] as int : int.parse(o['id'].toString())),
                      ],
                      labelText: 'Organization',
                      hintText: 'All Organisations',
                      itemLabel: (oid) {
                        if (oid == null) return 'All Organisations';
                        final o = visibleOrgs.firstWhere(
                          (item) => (item['id'] is int ? item['id'] as int : int.parse(item['id'].toString())) == oid,
                          orElse: () => {},
                        );
                        return o['name']?.toString() ?? 'Org #$oid';
                      },
                      onChanged: (val) {
                        setState(() => _selectedOrgId = val);
                        _loadData();
                      },
                    );

                    final canCreateCompany = company.isSuperAdmin ||
                        company.hasPermission('settings.companies', 'create') ||
                        company.hasPermission('company', 'create') ||
                        company.hasPermission('settings.companies', 'manage') ||
                        company.hasPermission('company', 'manage');

                    if (isCompact) {
                      return Column(
                        children: [
                          if (company.isSuperAdmin ||
                              company.isOrgAdmin ||
                              company.isOrganisationLevelUser ||
                              company.hasPermission('organisation', 'read') ||
                              company.hasPermission('organisation', 'manage'))
                          Row(
                            children: [
                              Icon(Icons.apartment, size: 20, color: Theme.of(context).primaryColor),
                              const SizedBox(width: 8),
                              Expanded(child: orgSelector),
                            ],
                          ),
                          const Divider(),
                          TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search companies...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                          const Divider(),
                          Row(
                            children: [
                              if (canCreateCompany)
                                Expanded(
                                  child: ElevatedButton.icon(
                                    icon: const Icon(Icons.add_business),
                                    label: const Text('Add Company'),
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    onPressed: _showAddCompanyDialog,
                                  ),
                                )
                              else
                                const Spacer(),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(Icons.refresh),
                                tooltip: 'Refresh',
                                onPressed: _loadData,
                              ),
                            ],
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        if (company.isSuperAdmin ||
                            company.isOrgAdmin ||
                            company.isOrganisationLevelUser ||
                            company.hasPermission('organisation', 'read') ||
                            company.hasPermission('organisation', 'manage')) ...[
                          Flexible(
                            flex: 2,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 240),
                              child: orgSelector,
                            ),
                          ),
                          const SizedBox(width: 16),
                        ],
                        Expanded(
                          flex: 3,
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search companies by name or code...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                        ),
                        if (canCreateCompany) ...[
                          ElevatedButton.icon(
                            icon: const Icon(Icons.add_business),
                            label: const Text('Add Company'),
                            onPressed: _showAddCompanyDialog,
                          ),
                          const SizedBox(width: 8),
                        ],
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Refresh',
                          onPressed: _loadData,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Company Cards List
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: const TextStyle(color: Colors.red)),
                              const SizedBox(height: 12),
                              ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.domain_disabled, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No companies found.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final comp = filtered[idx];
                                final status = comp['status']?.toString() ?? 'Active';
                                final isActive = status.toLowerCase() == 'active';
                                final isFailed = status.toLowerCase() == 'provisioning-failed';
                                final compId = comp['id'] is int ? comp['id'] as int : int.parse(comp['id'].toString());
                                final statusColor = _getStatusColor(status);

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: LayoutBuilder(
                                      builder: (context, cardConstraints) {
                                        final isNarrow = cardConstraints.maxWidth < 700;

                                        final cardHeader = Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            CircleAvatar(
                                              radius: 24,
                                              backgroundColor: statusColor.withOpacity(0.12),
                                              child: Icon(Icons.domain, color: statusColor, size: 26),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Wrap(
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    children: [
                                                      Text(
                                                        comp['name']?.toString() ?? 'Unnamed Company',
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 17,
                                                        ),
                                                      ),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: statusColor.withOpacity(0.1),
                                                          borderRadius: BorderRadius.circular(12),
                                                          border: Border.all(color: statusColor.withOpacity(0.4)),
                                                        ),
                                                        child: Text(
                                                          status.toUpperCase(),
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            fontWeight: FontWeight.bold,
                                                            color: statusColor,
                                                          ),
                                                        ),
                                                      ),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: Colors.blueGrey.shade50,
                                                          borderRadius: BorderRadius.circular(6),
                                                        ),
                                                        child: Text(
                                                          'ID: $compId',
                                                          style: TextStyle(fontSize: 10, color: Colors.blueGrey.shade700),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 4),

                                                  Wrap(
                                                    spacing: 16,
                                                    runSpacing: 2,
                                                    children: [
                                                      Text(
                                                        'Code: ${comp['code'] ?? 'N/A'}',
                                                        style: TextStyle(
                                                          fontFamily: 'monospace',
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 12,
                                                          color: Colors.grey.shade700,
                                                        ),
                                                      ),
                                                      if (comp['organisation_id'] != null)
                                                        Text(
                                                          'Org ID: ${comp['organisation_id']}',
                                                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                                        ),
                                                      if ((comp['managing_director_name'] ?? comp['owner']) != null && (comp['managing_director_name'] ?? comp['owner']).toString().isNotEmpty)
                                                        Text(
                                                          'MD: ${comp['managing_director_name'] ?? comp['owner']}',
                                                          style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700),
                                                        ),
                                                    ],
                                                  ),

                                                  if (comp['phone'] != null || comp['email'] != null || comp['description'] != null) ...[
                                                    const SizedBox(height: 6),
                                                    Wrap(
                                                      spacing: 12,
                                                      runSpacing: 4,
                                                      children: [
                                                        if (comp['phone'] != null && comp['phone'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.phone, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              Text(comp['phone'].toString(), style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                                            ],
                                                          ),
                                                        if (comp['email'] != null && comp['email'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.email, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              Text(comp['email'].toString(), style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                                            ],
                                                          ),
                                                        if (comp['description'] != null && comp['description'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.info_outline, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              ConstrainedBox(
                                                                constraints: BoxConstraints(
                                                                  maxWidth: cardConstraints.maxWidth > 160 ? cardConstraints.maxWidth - 140 : 160,
                                                                ),
                                                                child: Text(
                                                                  comp['description'].toString(),
                                                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                                                  overflow: TextOverflow.ellipsis,
                                                                  maxLines: 1,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),

                                            if (!isNarrow) ...[
                                              const SizedBox(width: 8),
                                              _buildCompanyActions(comp, isActive, compId),
                                            ],
                                          ],
                                        );

                                        return Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            cardHeader,
                                            if (isNarrow) ...[
                                              const SizedBox(height: 12),
                                              const Divider(height: 1),
                                              const SizedBox(height: 8),
                                              Align(
                                                alignment: Alignment.centerRight,
                                                child: _buildCompanyActions(comp, isActive, compId),
                                              ),
                                            ],
                                            if (isFailed && comp['provisioning_error'] != null) ...[
                                              const SizedBox(height: 10),
                                              Container(
                                                padding: const EdgeInsets.all(8),
                                                decoration: BoxDecoration(
                                                  color: Colors.red.shade50,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(color: Colors.red.shade200),
                                                ),
                                                child: Row(
                                                  children: [
                                                    const Icon(Icons.warning, color: Colors.red, size: 18),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        'Provisioning Error: ${comp['provisioning_error']}',
                                                        style: TextStyle(color: Colors.red.shade900, fontSize: 12),
                                                      ),
                                                    ),
                                                    ElevatedButton.icon(
                                                      style: ElevatedButton.styleFrom(
                                                        backgroundColor: Colors.red,
                                                        foregroundColor: Colors.white,
                                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                      ),
                                                      icon: const Icon(Icons.refresh, size: 14),
                                                      label: const Text('Retry', style: TextStyle(fontSize: 12)),
                                                      onPressed: () async {
                                                        setState(() => _isLoading = true);
                                                        await _api.retryProvisionCompany(compId);
                                                        await _loadData();
                                                      },
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompanyActions(Map<String, dynamic> comp, bool isActive, int compId) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuperAdmin = cp.isSuperAdmin;
    final canManageCompany = isSuperAdmin ||
        cp.hasPermission('settings.companies', 'manage') ||
        cp.hasPermission('company', 'manage');

    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (canManageCompany) ...[
          IconButton(
            icon: const Icon(Icons.edit, size: 20, color: Colors.blue),
            tooltip: 'Edit details',
            onPressed: () => _showEditCompanyDialog(comp),
          ),
          IconButton(
            icon: Icon(
              isActive ? Icons.toggle_on : Icons.toggle_off,
              size: 30,
              color: isActive ? Colors.green : Colors.grey,
            ),
            tooltip: isActive ? 'Deactivate Company' : 'Activate Company',
            onPressed: () => _toggleCompanyStatus(comp),
          ),
        ],
        if (isSuperAdmin)
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
            tooltip: 'Delete Company',
            onPressed: () => _deleteCompany(comp),
          ),
      ],
    );
  }
}
