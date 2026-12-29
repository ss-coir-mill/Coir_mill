import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/document_capture_helper.dart';
import '../../widgets/form_validation_helper.dart';

class OrganizationManagementScreen extends StatefulWidget {
  final bool openAddDialog;
  const OrganizationManagementScreen({super.key, this.openAddDialog = false});

  static Future<void> showCreateEditDialog(
    BuildContext context, {
    Map<String, dynamic>? org,
    VoidCallback? onSaved,
  }) async {
    final api = ApiService();
    final isEdit = org != null;
    final cp = Provider.of<CompanyProvider>(context, listen: false);

    // Only system Super Admin can create brand new organizations
    if (!isEdit && !cp.isSuperAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Access Denied: Only System Super Admin can provision new organisations.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final nameCtrl = TextEditingController(text: org?['name']?.toString() ?? '');
    final founderCtrl = TextEditingController(text: org?['founder_name']?.toString() ?? '');
    final phoneCtrl = TextEditingController(text: org?['phone']?.toString() ?? '');
    final emailCtrl = TextEditingController(text: org?['email']?.toString() ?? '');
    final addressCtrl = TextEditingController(text: org?['address']?.toString() ?? '');
    final descCtrl = TextEditingController(text: org?['description']?.toString() ?? '');
    String? selectedLogo = org?['logo_filename']?.toString();
    File? pickedImageFile;
    Uint8List? pickedImageBytes;
    String? pickedImageName;
    bool logoRemoved = false;

    Widget buildPlaceholderIcon() {
      return Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.grey.shade300, width: 1.5),
        ),
        child: Icon(
          Icons.add_photo_alternate_outlined,
          size: 34,
          color: Colors.grey.shade400,
        ),
      );
    }

    Widget buildAvatarPreview() {
      if (pickedImageBytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(36),
          child: Image.memory(
            pickedImageBytes!,
            width: 72,
            height: 72,
            fit: BoxFit.cover,
          ),
        );
      }
      if (pickedImageFile != null && pickedImageFile!.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(36),
          child: Image.file(
            pickedImageFile!,
            width: 72,
            height: 72,
            fit: BoxFit.cover,
          ),
        );
      }
      if (!logoRemoved && selectedLogo != null && selectedLogo!.trim().isNotEmpty) {
        final raw = selectedLogo!.trim();
        if (raw.startsWith('http://') || raw.startsWith('https://')) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(36),
            child: Image.network(
              raw,
              width: 72,
              height: 72,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => buildPlaceholderIcon(),
            ),
          );
        }
        if (raw.startsWith('/documents/') ||
        raw.startsWith('/uploads/') ||
        raw.startsWith('uploads/') ||
        raw.startsWith('/organisations/') ||
        raw.startsWith('/organizations/')) {
          final clean = raw.startsWith('/') ? raw : '/$raw';
          final fullUrl = '${api.baseUrl}$clean';
          return ClipRRect(
            borderRadius: BorderRadius.circular(36),
            child: Image.network(
              fullUrl,
              width: 72,
              height: 72,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => buildPlaceholderIcon(),
            ),
          );
        }
        try {
          final file = File(raw);
          if (file.existsSync()) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: Image.file(
                file,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => buildPlaceholderIcon(),
              ),
            );
          }
        } catch (_) {}
      }
      return buildPlaceholderIcon();
    }

    final coordinator = FormValidationCoordinator();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(isEdit ? Icons.edit_note : Icons.add_business, color: Theme.of(context).primaryColor),
              const SizedBox(width: 8),
              Expanded(child: Text(isEdit ? 'Edit Organisation' : 'Create New Organisation')),
            ],
          ),
          content: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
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
                    // Actual Profile Picture / Logo Picker & Preview
                  Center(
                    child: Column(
                      children: [
                        buildAvatarPreview(),
                        const SizedBox(height: 8),
                        Text(
                          'Organisation Logo / Profile Picture',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey.shade700),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              icon: const Icon(Icons.photo_library, size: 16),
                              label: Text(
                                (pickedImageBytes != null || pickedImageFile != null || (!logoRemoved && selectedLogo != null && selectedLogo!.isNotEmpty))
                                    ? 'Change Logo'
                                    : 'Select Logo',
                              ),
                              onPressed: () async {
                                bool picked = false;
                                try {
                                  final result = await FilePicker.pickFiles(
                                    type: FileType.custom,
                                    allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'svg'],
                                  );
                                  if (result.isNotEmpty) {
                                    final f = result.first;
                                    Uint8List? bytes;
                                    try {
                                      bytes = await f.readAsBytes();
                                    } catch (_) {
                                      if (f.path != null) {
                                        final localFile = File(f.path!);
                                        if (localFile.existsSync()) {
                                          bytes = await localFile.readAsBytes();
                                        }
                                      }
                                    }
                                    setDialogState(() {
                                      if (f.path != null) {
                                        pickedImageFile = File(f.path!);
                                      }
                                      pickedImageBytes = bytes;
                                      pickedImageName = f.name;
                                      logoRemoved = false;
                                    });
                                    picked = true;
                                  }
                                } catch (e) {
                                  debugPrint('[OrgManagement] FilePicker error: $e');
                                }

                                if (!picked) {
                                  try {
                                    final picker = ImagePicker();
                                    final XFile? xfile = await picker.pickImage(source: ImageSource.gallery);
                                    if (xfile != null) {
                                      final bytes = await xfile.readAsBytes();
                                      setDialogState(() {
                                        pickedImageFile = File(xfile.path);
                                        pickedImageBytes = bytes;
                                        pickedImageName = xfile.name;
                                        logoRemoved = false;
                                      });
                                    }
                                  } catch (err) {
                                    debugPrint('[OrgManagement] ImagePicker error: $err');
                                  }
                                }
                              },
                            ),
                            if (pickedImageBytes != null || pickedImageFile != null || (!logoRemoved && selectedLogo != null && selectedLogo!.isNotEmpty)) ...[
                              OutlinedButton.icon(
                                key: const Key('org_view_download_logo_btn'),
                                icon: const Icon(Icons.visibility_outlined, size: 16),
                                label: const Text('View / Download'),
                                onPressed: () => _OrganizationManagementScreenState._showOrgLogoViewer(
                                  ctx,
                                  title: nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim() : 'Organisation Logo',
                                  previewBytes: pickedImageBytes,
                                  logoPath: selectedLogo,
                                ),
                              ),
                              TextButton.icon(
                                icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                                label: const Text('Remove Logo', style: TextStyle(color: Colors.red)),
                                onPressed: () {
                                  setDialogState(() {
                                    pickedImageFile = null;
                                    pickedImageBytes = null;
                                    pickedImageName = null;
                                    selectedLogo = null;
                                    logoRemoved = true;
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  TextFormField(
                    controller: nameCtrl,
                    decoration: appInputDecoration(
                      label: 'Org Name',
                      required: true,
                      hintText: 'e.g. SS Group',
                    ),
                    validator: (v) => AppValidators.requiredText(v, 'Org Name'),
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: founderCtrl,
                    decoration: appInputDecoration(
                      label: 'Founder Name',
                      hintText: 'e.g. Saravanan Ganesan',
                      prefixIcon: const Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),

                  LayoutBuilder(
                    builder: (ctx, box) {
                      final phoneField = TextFormField(
                        controller: phoneCtrl,
                        decoration: appInputDecoration(
                          label: 'Phone',
                          hintText: 'Enter phone number',
                          prefixIcon: const Icon(Icons.phone_outlined),
                        ),
                        validator: (v) => AppValidators.phone(v, required: false),
                      );
                      final emailField = TextFormField(
                        controller: emailCtrl,
                        decoration: appInputDecoration(
                          label: 'Email',
                          hintText: 'Enter email address',
                          prefixIcon: const Icon(Icons.email_outlined),
                        ),
                        validator: (v) => AppValidators.email(v, required: false),
                      );
                      if (box.maxWidth < 340) {
                        return Column(
                          children: [
                            phoneField,
                            const SizedBox(height: 12),
                            emailField,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: phoneField),
                          const SizedBox(width: 8),
                          Expanded(child: emailField),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: addressCtrl,
                    decoration: appInputDecoration(
                      label: 'Address',
                      hintText: 'Enter organisation address',
                      prefixIcon: const Icon(Icons.location_on_outlined),
                    ),
                    maxLines: 2,
                  ),
                  const SizedBox(height: 12),

                  TextFormField(
                    controller: descCtrl,
                    decoration: appInputDecoration(
                      label: 'Description',
                      hintText: 'Brief summary of the organisation vision and operations',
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
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDialogState(() {});
                  return;
                }
                final name = nameCtrl.text.trim();
                final code = (isEdit && org['code'] != null && org['code'].toString().isNotEmpty)
                    ? org['code'].toString()
                    : name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toUpperCase();
                Navigator.pop(ctx);

                String? finalLogo;
                if (pickedImageFile != null || pickedImageBytes != null) {
                  final uploadedUrl = await api.uploadOrganisationLogo(
                    filePath: pickedImageFile?.path,
                    fileBytes: pickedImageBytes,
                    fileName: pickedImageName,
                  );
                  finalLogo = uploadedUrl ?? pickedImageFile?.path;
                } else if (logoRemoved) {
                  finalLogo = null;
                } else {
                  finalLogo = selectedLogo;
                }

                if (isEdit) {
                  final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());
                  final res = await api.updateOrganisation(
                    orgId,
                    name: name,
                    code: code,
                    founderName: founderCtrl.text.trim(),
                    logoFilename: finalLogo,
                    description: descCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    email: emailCtrl.text.trim(),
                    address: addressCtrl.text.trim(),
                  );
                  if (context.mounted) {
                    if (res != null && res['error'] != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res['error'].toString()),
                          backgroundColor: Colors.red,
                        ),
                      );
                    } else if (res != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text("Organisation '$name' updated successfully."),
                          backgroundColor: Colors.teal,
                        ),
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Failed to update organisation."),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  }
                } else {
                  final res = await api.createOrganisation(
                    name: name,
                    code: code,
                    founderName: founderCtrl.text.trim(),
                    logoFilename: finalLogo,
                    description: descCtrl.text.trim(),
                    phone: phoneCtrl.text.trim(),
                    email: emailCtrl.text.trim(),
                    address: addressCtrl.text.trim(),
                  );
                  if (context.mounted) {
                    if (res != null && res['error'] != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res['error'].toString()),
                          backgroundColor: Colors.red,
                        ),
                      );
                    } else if (res != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text("Organisation '$name' created successfully!"),
                          backgroundColor: Colors.teal,
                        ),
                      );
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Failed to create organisation. Please check database connection."),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                  }
                }
                onSaved?.call();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Organisation'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  State<OrganizationManagementScreen> createState() => _OrganizationManagementScreenState();
}

class _OrganizationManagementScreenState extends State<OrganizationManagementScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  List<Map<String, dynamic>> _organisations = [];
  String _searchQuery = '';
  bool _addDialogShown = false;

  @override
  void initState() {
    super.initState();
    _loadOrganisations();
  }

  Future<void> _loadOrganisations() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      var orgs = await _api.fetchOrganisations();

      // Scoping: Only System Super Admin can view all organizations.
      // Organization-level user can only view their own organization.
      if (!cp.isSuperAdmin) {
        if (cp.currentOrgId != null) {
          orgs = orgs.where((o) {
            final oid = o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '');
            return oid == cp.currentOrgId;
          }).toList();
        } else if (cp.availableOrganisations.isNotEmpty) {
          final allowedIds = cp.availableOrganisations
              .map((o) => o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? ''))
              .toSet();
          orgs = orgs.where((o) {
            final oid = o['id'] is int ? o['id'] : int.tryParse(o['id']?.toString() ?? '');
            return allowedIds.contains(oid);
          }).toList();
        }
      }

      cp.setAvailableEntities(orgs: orgs);
      setState(() {
        _organisations = orgs;
        _isLoading = false;
      });
      if (mounted) {
        cp.setAvailableEntities(orgs: orgs);
      }
      if (widget.openAddDialog && !_addDialogShown && mounted && cp.isSuperAdmin) {
        _addDialogShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showCreateEditDialog();
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load organisations: $e';
        _isLoading = false;
      });
    }
  }

  void _showCreateEditDialog({Map<String, dynamic>? org}) {
    OrganizationManagementScreen.showCreateEditDialog(
      context,
      org: org,
      onSaved: _loadOrganisations,
    );
  }

  Future<void> _deleteOrganisation(Map<String, dynamic> org) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.isSuperAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Access Denied: Only System Super Admin can delete organisations.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());
    final orgName = org['name']?.toString() ?? 'Organisation';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red),
            SizedBox(width: 8),
            Expanded(child: Text('Delete Organisation?')),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete "$orgName"?\n\n'
            'This will permanently delete this organisation, all associated companies, and all related records (employees, transactions, invoices, inventory, and history).\n\n'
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
      final res = await _api.deleteOrganisation(orgId);
      if (!mounted) return;
      if (res['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Organisation deleted successfully.'),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Failed to delete organisation.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      await _loadOrganisations();
    }
  }

  Future<void> _toggleOrgStatus(Map<String, dynamic> org) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (!cp.isSuperAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Access Denied: Only System Super Admin can change organisation status.'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final currentStatus = org['status']?.toString() ?? 'Active';
    final newStatus = currentStatus == 'Active' ? 'Inactive' : 'Active';
    final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${newStatus == 'Active' ? 'Activate' : 'Deactivate'} Organisation?'),
        content: Text(
          'Are you sure you want to change status of "${org['name']}" to $newStatus?\n'
          '${newStatus == 'Inactive' ? 'All affiliated companies will also become inaccessible to users.' : ''}',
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
      await _api.setOrganisationStatus(orgId, newStatus);
      await _loadOrganisations();
    }
  }

  static Future<void> _showOrgLogoViewer(
    BuildContext context, {
    required String title,
    Uint8List? previewBytes,
    String? logoPath,
  }) async {
    final api = ApiService();
    await api.initBaseUrl();
    final provider = previewBytes != null
        ? MemoryImage(previewBytes) as ImageProvider
        : api.buildMediaImageProvider(logoPath);
    if (provider == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    const Icon(Icons.corporate_fare, color: Colors.teal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16), overflow: TextOverflow.ellipsis),
                    ),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(dlgCtx)),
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
                    minScale: 0.5,
                    maxScale: 4.0,
                    child: Image(
                      image: provider,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(child: Text('Unable to display logo')),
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
                    TextButton(onPressed: () => Navigator.pop(dlgCtx), child: const Text('Close')),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: const Key('org_logo_download_btn'),
                      icon: const Icon(Icons.download, size: 18),
                      label: const Text('Download Logo'),
                      onPressed: () async {
                        try {
                          final bytes = previewBytes ?? await api.downloadMediaBytes(logoPath!);
                          final safeName = '${title.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')}_logo.png';
                          if (dlgCtx.mounted) {
                            await DocumentCaptureHelper.saveDocumentBytes(
                              dlgCtx,
                              bytes: bytes,
                              fileName: safeName,
                              mimeType: 'image/png',
                            );
                          }
                        } catch (e) {
                          if (dlgCtx.mounted) {
                            ScaffoldMessenger.of(dlgCtx).showSnackBar(
                              SnackBar(content: Text('Download failed: $e'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOrgLogoAvatar(String? logo, bool isActive) {
    Widget buildPlaceholder() {
      return CircleAvatar(
        radius: 26,
        backgroundColor: isActive ? Colors.blue.shade50 : Colors.grey.shade200,
        child: Icon(
          Icons.corporate_fare,
          size: 28,
          color: isActive ? Colors.blue.shade700 : Colors.grey,
        ),
      );
    }

    if (logo == null || logo.trim().isEmpty) {
      return buildPlaceholder();
    }

    final raw = logo.trim();
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Image.network(
          raw,
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => buildPlaceholder(),
        ),
      );
    }

    if (raw.startsWith('/documents/') ||
        raw.startsWith('/uploads/') ||
        raw.startsWith('uploads/') ||
        raw.startsWith('/organisations/') ||
        raw.startsWith('/organizations/')) {
      final clean = raw.startsWith('/') ? raw : '/$raw';
      final fullUrl = '${_api.baseUrl}$clean';
      return ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Image.network(
          fullUrl,
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => buildPlaceholder(),
        ),
      );
    }

    try {
      final file = File(raw);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: Image.file(
            file,
            width: 52,
            height: 52,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => buildPlaceholder(),
          ),
        );
      }
    } catch (_) {}

    return buildPlaceholder();
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuperAdmin = cp.isSuperAdmin;

    final filtered = _organisations.where((o) {
      final q = _searchQuery.toLowerCase();
      final n = (o['name']?.toString() ?? '').toLowerCase();
      final c = (o['code']?.toString() ?? '').toLowerCase();
      final f = (o['founder_name']?.toString() ?? '').toLowerCase();
      return n.contains(q) || c.contains(q) || f.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Organisation Management',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Responsive Top Action & Search Bar (Prevents Overflow)
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isCompact = constraints.maxWidth < 620;
                    if (isCompact) {
                      return Column(
                        children: [
                          TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search organisations...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                          const Divider(),
                          Row(
                            children: [
                              if (isSuperAdmin) ...[
                                Expanded(
                                  child: ElevatedButton.icon(
                                    icon: const Icon(Icons.add_business),
                                    label: const Text('Add Organisation'),
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                    onPressed: () => _showCreateEditDialog(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              IconButton(
                                icon: const Icon(Icons.refresh),
                                tooltip: 'Refresh',
                                onPressed: _loadOrganisations,
                              ),
                            ],
                          ),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        Expanded(
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search organisations by name, code, founder...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                            ),
                            onChanged: (val) => setState(() => _searchQuery = val),
                          ),
                        ),
                        if (isSuperAdmin) ...[
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            icon: const Icon(Icons.add_business),
                            label: const Text('Add Organisation'),
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => _showCreateEditDialog(),
                          ),
                        ],
                        const SizedBox(width: 8),
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Refresh',
                          onPressed: _loadOrganisations,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Content List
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
                              ElevatedButton(onPressed: _loadOrganisations, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.apartment, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No organisations found.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final org = filtered[idx];
                                final status = org['status']?.toString() ?? 'Active';
                                final isActive = status.toLowerCase() == 'active';
                                final orgId = org['id'] is int ? org['id'] as int : int.parse(org['id'].toString());
                                final logo = org['logo_filename']?.toString();

                                return Card(
                                  elevation: 2,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(16.0),
                                    child: LayoutBuilder(
                                      builder: (context, cardConstraints) {
                                        final isNarrow = cardConstraints.maxWidth < 650;

                                        final headerRow = Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            InkWell(
                                              borderRadius: BorderRadius.circular(26),
                                              onTap: (logo != null && logo.trim().isNotEmpty)
                                                  ? () => _showOrgLogoViewer(
                                                        context,
                                                        title: org['name']?.toString() ?? 'Organisation Logo',
                                                        logoPath: logo,
                                                      )
                                                  : null,
                                              child: _buildOrgLogoAvatar(logo, isActive),
                                            ),
                                            const SizedBox(width: 14),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  // Title and Badges with Flexible wrapping to prevent right overflow
                                                  Wrap(
                                                    crossAxisAlignment: WrapCrossAlignment.center,
                                                    spacing: 8,
                                                    runSpacing: 4,
                                                    children: [
                                                      Text(
                                                        org['name']?.toString() ?? 'Unnamed Organisation',
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.bold,
                                                          fontSize: 17,
                                                        ),
                                                      ),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                                          borderRadius: BorderRadius.circular(12),
                                                          border: Border.all(
                                                            color: isActive ? Colors.green.shade300 : Colors.red.shade300,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          status.toUpperCase(),
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            fontWeight: FontWeight.bold,
                                                            color: isActive ? Colors.green.shade800 : Colors.red.shade800,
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
                                                          'ID: $orgId',
                                                          style: TextStyle(fontSize: 10, color: Colors.blueGrey.shade700),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 4),

                                                  // Code and Founder
                                                  Wrap(
                                                    spacing: 16,
                                                    runSpacing: 2,
                                                    children: [
                                                      Text(
                                                        'Code: ${org['code'] ?? 'N/A'}',
                                                        style: TextStyle(
                                                          fontFamily: 'monospace',
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 12,
                                                          color: Colors.grey.shade700,
                                                        ),
                                                      ),
                                                      if (org['founder_name'] != null && org['founder_name'].toString().isNotEmpty)
                                                        Row(
                                                          mainAxisSize: MainAxisSize.min,
                                                          children: [
                                                            Icon(Icons.person, size: 14, color: Colors.blueGrey.shade600),
                                                            const SizedBox(width: 4),
                                                            Flexible(
                                                              child: Text(
                                                                'Founder: ${org['founder_name']}',
                                                                overflow: TextOverflow.ellipsis,
                                                                style: TextStyle(
                                                                  fontSize: 12,
                                                                  fontWeight: FontWeight.w500,
                                                                  color: Colors.blueGrey.shade800,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                    ],
                                                  ),

                                                  if (org['description'] != null && org['description'].toString().isNotEmpty) ...[
                                                    const SizedBox(height: 4),
                                                    Text(
                                                      org['description'].toString(),
                                                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                                                      maxLines: 2,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ],

                                                  if (org['phone'] != null || org['email'] != null || org['address'] != null) ...[
                                                    const SizedBox(height: 6),
                                                    Wrap(
                                                      spacing: 12,
                                                      runSpacing: 4,
                                                      children: [
                                                        if (org['phone'] != null && org['phone'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.phone, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              Flexible(child: Text(org['phone'].toString(), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Colors.grey.shade700))),
                                                            ],
                                                          ),
                                                        if (org['email'] != null && org['email'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.email, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              Flexible(child: Text(org['email'].toString(), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Colors.grey.shade700))),
                                                            ],
                                                          ),
                                                        if (org['address'] != null && org['address'].toString().isNotEmpty)
                                                          Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(Icons.location_on, size: 13, color: Colors.grey.shade600),
                                                              const SizedBox(width: 4),
                                                              Flexible(child: Text(org['address'].toString(), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Colors.grey.shade700))),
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
                                              _buildActionButtons(org, isActive, orgId),
                                            ],
                                          ],
                                        );

                                        if (isNarrow) {
                                          return Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              headerRow,
                                              const SizedBox(height: 12),
                                              const Divider(height: 1),
                                              const SizedBox(height: 8),
                                              Align(
                                                alignment: Alignment.centerRight,
                                                child: _buildActionButtons(org, isActive, orgId),
                                              ),
                                            ],
                                          );
                                        }

                                        return headerRow;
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

  Widget _buildActionButtons(Map<String, dynamic> org, bool isActive, int orgId) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final isSuperAdmin = cp.isSuperAdmin;
    final canManageOrg = isSuperAdmin ||
        cp.hasPermission('settings.organisation', 'manage') ||
        cp.hasPermission('organisation', 'manage');

    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (canManageOrg)
          IconButton(
            icon: const Icon(Icons.edit, size: 20, color: Colors.blue),
            tooltip: 'Edit details',
            onPressed: () => _showCreateEditDialog(org: org),
          ),
        if (isSuperAdmin) ...[
          IconButton(
            icon: Icon(
              isActive ? Icons.toggle_on : Icons.toggle_off,
              size: 30,
              color: isActive ? Colors.green : Colors.grey,
            ),
            tooltip: isActive ? 'Deactivate Organisation' : 'Activate Organisation',
            onPressed: () => _toggleOrgStatus(org),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
            tooltip: 'Delete Organisation',
            onPressed: () => _deleteOrganisation(org),
          ),
        ],
      ],
    );
  }
}
