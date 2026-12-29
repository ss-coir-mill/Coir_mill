import 'maintenance_form_screen.dart';
import '../../widgets/asset_picture_widget.dart';
import '../../widgets/document_capture_helper.dart';
import '../../providers/company_provider.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/format_service.dart';
import 'asset_form_screen.dart';

class AssetDetailScreen extends StatefulWidget {
  final int assetId;
  final AssetService? assetService;
  final AssetConfigService? configService;
  final Future<XFile?> Function()? cameraCaptureOverride;

  const AssetDetailScreen({
    super.key,
    required this.assetId,
    this.assetService,
    this.configService,
    this.cameraCaptureOverride,
  });

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  late final AssetService _assetService = widget.assetService ?? AssetService();
  late final AssetConfigService _configService = widget.configService ?? AssetConfigService();
  NumberFormat get _currencyFormat => NumberFormat.currency(
        locale: 'en_IN',
        symbol: FormatService.currencySymbol,
        decimalDigits: 2,
      );

  bool _isLoading = true;
  bool _isLoadingDocuments = false;
  String? _documentsError;
  bool _isSystemAdmin = false;
  Map<String, dynamic>? _asset;
  List<Map<String, dynamic>> _documents = [];

  @override
  void initState() {
    super.initState();
    _loadAsset();
  }

  Future<void> _loadAsset() async {
    setState(() => _isLoading = true);
    _isSystemAdmin = _configService.checkIsSystemAdminSync(context);
    final data = await _assetService.getAssetDetail(widget.assetId);
    await _loadDocuments();
    if (mounted) {
      try {
        final isSys = await _configService.checkIsSystemAdmin(context);
        if (mounted) setState(() => _isSystemAdmin = isSys);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _asset = data;
      _isLoading = false;
    });
  }

  Future<void> _loadDocuments() async {
    if (mounted) {
      setState(() {
        _isLoadingDocuments = true;
        _documentsError = null;
      });
    }
    try {
      final docs = await _assetService.listAssetDocuments(widget.assetId);
      if (mounted) {
        setState(() {
          _documents = docs;
          _documentsError = _assetService.lastDocumentError;
          _isLoadingDocuments = false;
        });
      }
    } catch (e) {
      debugPrint('[AssetDetailScreen] Error loading documents: $e');
      if (mounted) {
        setState(() {
          _documentsError = e.toString().replaceFirst('Exception: ', '');
          _isLoadingDocuments = false;
        });
      }
    }
  }

  Color _getStatusColor(String? status) {
    switch (status) {
      case 'Active':
        return Colors.green;
      case 'Under Maintenance':
        return Colors.orange;
      case 'Breakdown':
        return Colors.red;
      case 'Decommissioned':
      case 'Disposed':
        return Colors.grey;
      default:
        return Colors.blue;
    }
  }

  Future<void> _openMaintenanceDialog() async {
    final res = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MaintenanceFormScreen(
          preselectedAssetId: widget.assetId,
          onSaved: () {
            _loadAsset();
          },
        ),
      ),
    );
    if (res == true) {
      _loadAsset();
    }
  }

  Future<void> _viewDocument(Map<String, dynamic> doc) async {
    final docId = int.tryParse(doc['id']?.toString() ?? '');
    if (docId == null) return;
    final fileName = (doc['file_name'] ?? 'document.pdf').toString();
    final mimeType = doc['mime_type']?.toString();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Loading $fileName...'), duration: const Duration(seconds: 1)),
    );
    final bytes = await _assetService.downloadAssetDocument(widget.assetId, docId);
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to load document or file is empty.')),
        );
      }
      return;
    }
    if (!mounted) return;
    await DocumentCaptureHelper.viewDocumentBytes(
      context,
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );
  }

  Future<void> _showAssetPictureDialog() async {
    final picId = _asset?['primary_image_id'] is int
        ? _asset!['primary_image_id'] as int
        : int.tryParse('${_asset?['primary_image_id'] ?? ''}');
    if (picId == null) return;
    final bytes = await _assetService.getAssetPictureBytes(widget.assetId, imageVersionId: picId);
    if (!mounted || bytes == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load asset picture.')),
        );
      }
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 680,
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                automaticallyImplyLeading: false,
                title: Text('${_asset?['name'] ?? 'Asset'} Picture'),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.download),
                    tooltip: 'Download Picture',
                    onPressed: () async {
                      await DocumentCaptureHelper.saveDocumentBytes(
                        context,
                        bytes: bytes,
                        fileName: '${_asset?['asset_code'] ?? 'asset'}_picture.jpg',
                        mimeType: 'image/jpeg',
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              Flexible(
                child: InteractiveViewer(
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _uploadOrReplacePicture({required bool fromCamera}) async {
    final picked = await pickOrCaptureAssetPicture(context, fromCamera: fromCamera);
    if (picked == null || !mounted) return;
    try {
      await _assetService.uploadAssetPicture(
        assetId: widget.assetId,
        fileName: picked.fileName,
        fileBytes: picked.bytes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Asset picture updated.'), backgroundColor: Colors.green),
        );
        await _loadAsset();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _removeAssetPicture() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Asset Picture?'),
        content: const Text('Are you sure you want to remove this asset picture?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final deleted = await _assetService.deleteAssetPicture(widget.assetId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(deleted ? 'Asset picture removed.' : 'Failed to remove asset picture.'),
            backgroundColor: deleted ? Colors.green : Colors.red,
          ),
        );
        if (deleted) await _loadAsset();
      }
    }
  }

  Future<void> _downloadDocument(Map<String, dynamic> doc) async {
    final docId = int.tryParse(doc['id']?.toString() ?? '');
    if (docId == null) return;
    final fileName = (doc['file_name'] ?? 'document.pdf').toString();
    final mimeType = doc['mime_type']?.toString();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Downloading $fileName...'), duration: const Duration(seconds: 1)),
    );
    final bytes = await _assetService.downloadAssetDocument(
      widget.assetId,
      docId,
      asAttachment: true,
    );
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to download document or file is empty.')),
        );
      }
      return;
    }
    if (!mounted) return;
    await DocumentCaptureHelper.saveDocumentBytes(
      context,
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );
  }

  Future<void> _openUploadDocumentDialog() async {
    List<Map<String, dynamic>> assetRequirements = [];
    final assetTypeId = int.tryParse(_asset?['asset_type_id']?.toString() ?? '');
    if (assetTypeId != null) {
      try {
        final schema = await _configService.getFormSchema(
          assetTypeId,
          versionId: int.tryParse(_asset?['category_version_id']?.toString() ?? ''),
        );
        final rawReqs = (schema?['document_requirements'] as List?) ?? [];
        assetRequirements = rawReqs
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((dr) => (dr['target'] ?? 'asset').toString().trim().toLowerCase() == 'asset')
            .toList();
      } catch (_) {}
    }

    if (!mounted) return;

    final titleCtrl = TextEditingController();
    final docNumCtrl = TextEditingController();
    final commentsCtrl = TextEditingController();
    int? selectedReqId;
    String selectedCategory = 'General';
    DateTime? effDate = DateTime.now();
    DateTime? expDate;
    PickedDocumentAttachment? attachment;
    String? modalError;
    bool isUploading = false;

    const categoryOptions = [
      'General',
      'Purchase Invoice',
      'RC',
      'Insurance',
      'FC',
      'Pollution',
      'Warranty',
      'Contract',
      'Photo',
      'Other',
    ];

    final uploaded = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.upload_file, color: Colors.teal),
                SizedBox(width: 8),
                Expanded(child: Text('Upload Asset Document')),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (assetRequirements.isNotEmpty) ...[
                      DropdownButtonFormField<int?>(
                        key: const Key('asset_doc_requirement_dropdown'),
                        value: selectedReqId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Document Type / Requirement',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('General / Unlinked Document'),
                          ),
                          ...assetRequirements.map((dr) {
                            final id = dr['id'] as int?;
                            return DropdownMenuItem<int?>(
                              value: id,
                              child: Text(
                                (dr['document_name'] ?? 'Document').toString(),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }),
                        ],
                        onChanged: isUploading
                            ? null
                            : (val) {
                                setModalState(() {
                                  selectedReqId = val;
                                  if (val != null) {
                                    final hit = assetRequirements.firstWhere(
                                      (r) => r['id'] == val,
                                      orElse: () => {},
                                    );
                                    if (hit.isNotEmpty) {
                                      if (titleCtrl.text.trim().isEmpty) {
                                        titleCtrl.text = (hit['document_name'] ?? '').toString();
                                      }
                                      if (hit['track_expiry'] == true && expDate == null) {
                                        expDate = DateTime.now().add(const Duration(days: 365));
                                      }
                                    }
                                  }
                                });
                              },
                      ),
                      const SizedBox(height: 12),
                    ],
                    DropdownButtonFormField<String>(
                      key: const Key('asset_doc_category_dropdown'),
                      value: categoryOptions.contains(selectedCategory) ? selectedCategory : 'General',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: categoryOptions
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: isUploading
                          ? null
                          : (val) => setModalState(() => selectedCategory = val ?? 'General'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('asset_doc_title_field'),
                      controller: titleCtrl,
                      enabled: !isUploading,
                      decoration: const InputDecoration(
                        labelText: 'Document Title *',
                        hintText: 'e.g. Purchase Invoice, RC Book, Machine Photo',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('asset_doc_number_field'),
                      controller: docNumCtrl,
                      enabled: !isUploading,
                      decoration: const InputDecoration(
                        labelText: 'Document / Registration No (Optional)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: isUploading
                                ? null
                                : () async {
                                    final p = await showDatePicker(
                                      context: modalCtx,
                                      initialDate: effDate ?? DateTime.now(),
                                      firstDate: DateTime(1990),
                                      lastDate: DateTime(2100),
                                    );
                                    if (p != null) setModalState(() => effDate = p);
                                  },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Effective Date',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              child: Text(
                                effDate != null ? FormatService.formatDate(effDate!) : 'Select',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: isUploading
                                ? null
                                : () async {
                                    final p = await showDatePicker(
                                      context: modalCtx,
                                      initialDate: expDate ?? DateTime.now().add(const Duration(days: 365)),
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (p != null) setModalState(() => expDate = p);
                                  },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Expiry Date (Opt.)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              child: Text(
                                expDate != null ? FormatService.formatDate(expDate!) : 'None',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: attachment != null ? Colors.teal.shade50 : Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: attachment != null ? Colors.teal.shade300 : Colors.grey.shade300,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (attachment != null && attachment!.isImage) ...[
                            Center(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  attachment!.bytes,
                                  height: 140,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Row(
                            children: [
                              Icon(
                                attachment != null ? Icons.check_circle : Icons.attach_file,
                                color: attachment != null ? Colors.teal.shade700 : Colors.grey.shade700,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  attachment != null
                                      ? '${attachment!.fileName} (${DocumentCaptureHelper.formatFileSize(attachment!.sizeBytes)})'
                                      : 'Choose a file or capture a photo with camera (Max 10 MB)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: attachment != null ? FontWeight.bold : FontWeight.normal,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (attachment != null && !isUploading)
                                IconButton(
                                  icon: const Icon(Icons.close, color: Colors.red, size: 18),
                                  onPressed: () => setModalState(() => attachment = null),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                key: const Key('asset_doc_choose_file_btn'),
                                onPressed: isUploading
                                    ? null
                                    : () async {
                                        setModalState(() => modalError = null);
                                        final res = await DocumentCaptureHelper.pickFile(modalCtx);
                                        if (res != null) {
                                          setModalState(() {
                                            attachment = res;
                                            if (titleCtrl.text.trim().isEmpty) {
                                              titleCtrl.text = res.fileName;
                                            }
                                          });
                                        }
                                      },
                                icon: const Icon(Icons.file_open, size: 16),
                                label: const Text('Choose File'),
                              ),
                              FilledButton.tonalIcon(
                                key: const Key('asset_doc_take_photo_btn'),
                                onPressed: isUploading
                                    ? null
                                    : () async {
                                        setModalState(() => modalError = null);
                                        final res = await DocumentCaptureHelper.takePhotoWithPreview(
                                          modalCtx,
                                          cameraCaptureOverride: widget.cameraCaptureOverride,
                                        );
                                        if (res != null) {
                                          setModalState(() {
                                            attachment = res;
                                            if (titleCtrl.text.trim().isEmpty) {
                                              titleCtrl.text = 'Photo_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}';
                                            }
                                            if (selectedCategory == 'General') {
                                              selectedCategory = 'Photo';
                                            }
                                          });
                                        }
                                      },
                                icon: const Icon(Icons.camera_alt_outlined, size: 16),
                                label: const Text('Take Photo'),
                              ),
                            ],
                          ),
                          if (modalError != null) ...[
                            const SizedBox(height: 8),
                            Text(modalError!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: commentsCtrl,
                      enabled: !isUploading,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Comments / Remarks (Optional)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isUploading ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                key: const Key('asset_doc_submit_btn'),
                onPressed: isUploading
                    ? null
                    : () async {
                        if (titleCtrl.text.trim().isEmpty) {
                          setModalState(() => modalError = 'Please enter a Document Title.');
                          return;
                        }
                        if (attachment == null) {
                          setModalState(() => modalError = 'Please select a file or take a photo first.');
                          return;
                        }
                        setModalState(() {
                          isUploading = true;
                          modalError = null;
                        });
                        try {
                          final dateFmt = DateFormat('yyyy-MM-dd');
                          await _assetService.uploadAssetDocument(
                            assetId: widget.assetId,
                            fileBytes: attachment!.bytes,
                            fileName: attachment!.fileName,
                            title: titleCtrl.text.trim(),
                            requirementId: selectedReqId,
                            documentCategory: selectedCategory,
                            documentNumber: docNumCtrl.text.trim().isNotEmpty ? docNumCtrl.text.trim() : null,
                            effectiveDate: effDate != null ? dateFmt.format(effDate!) : null,
                            expiryDate: expDate != null ? dateFmt.format(expDate!) : null,
                            comments: commentsCtrl.text.trim().isNotEmpty ? commentsCtrl.text.trim() : null,
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          setModalState(() {
                            isUploading = false;
                            modalError = e.toString().replaceFirst('Exception: ', '');
                          });
                        }
                      },
                icon: isUploading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.cloud_upload, size: 18),
                label: Text(isUploading ? 'Uploading...' : 'Upload Document'),
              ),
            ],
          );
        },
      ),
    );

    if (uploaded == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Document uploaded successfully.'),
          backgroundColor: Colors.green,
        ),
      );
      await _loadDocuments();
    }
  }

  Future<void> _confirmDeleteDocument(Map<String, dynamic> doc) async {
    final docId = doc['id'] as int;
    final title = doc['title'] ?? doc['file_name'] ?? 'Document';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: SingleChildScrollView(
          child: Text('Are you sure you want to delete "$title"? This action cannot be undone.'),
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

    if (confirm == true) {
      final success = await _assetService.deleteAssetDocument(widget.assetId, docId);
      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted "$title".')),
        );
        _loadDocuments();
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to delete document.')),
        );
      }
    }
  }

  void _confirmDelete() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Decommission Asset?'),
        content: const SingleChildScrollView(
          child: Text(
            'Under Decision 08 Safeguards, historical assets with maintenance or financial records are safely transitioned to "Decommissioned" status to preserve accounting integrity. No historical transactions will be lost.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await _assetService.deleteAsset(widget.assetId);
              if (mounted) {
                if (res['success'] == true) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(res['message'] ?? 'Asset decommissioned.')),
                  );
                  Navigator.pop(context, true);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res['error'] ?? 'Failed to delete asset.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            child: const Text('Decommission'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Asset Profile')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_asset == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Asset Profile')),
        body: const Center(child: Text('Asset record not found.')),
      );
    }

    final String status = _asset!['status'] ?? 'Active';
    final double cost = (_asset!['purchase_cost'] as num?)?.toDouble() ?? 0.0;
    final List<dynamic> fieldValues = _asset!['field_values'] ?? [];

    return Scaffold(
      appBar: AppBar(
        title: Text(_asset!['asset_code'] ?? 'Asset Profile'),
        actions: [
          IconButton(
            icon: const Icon(Icons.build_circle_outlined, color: Colors.orange),
            tooltip: 'Log Maintenance',
            onPressed: _openMaintenanceDialog,
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit Asset',
            onPressed: () async {
              final updated = await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => AssetFormScreen(asset: _asset)),
              );
              if (updated == true) _loadAsset();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            tooltip: 'Decommission Asset',
            onPressed: _confirmDelete,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── Header Summary Card ──────────────────────────────────────────
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Chip(
                          label: Text(_asset!['asset_type_name'] ?? 'General Asset',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis),
                          backgroundColor: Colors.blue.shade50,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        label: Text(status, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        backgroundColor: _getStatusColor(status),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: (_asset!['primary_image_id'] != null)
                            ? _showAssetPictureDialog
                            : null,
                        child: AssetPictureThumbnail(
                          assetId: widget.assetId,
                          primaryImageId: _asset!['primary_image_id'] is int
                              ? _asset!['primary_image_id'] as int
                              : int.tryParse('${_asset!['primary_image_id'] ?? ''}'),
                          categoryIcon: _asset!['category_icon']?.toString(),
                          size: 84,
                          borderRadius: 12,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _asset!['name'] ?? '',
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Code: ${_asset!['asset_code']}',
                              style: TextStyle(fontSize: 14, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                            ),
                            if (_asset!['description'] != null && _asset!['description'].toString().isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(_asset!['description'], style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (_asset!['primary_image_id'] != null)
                                  ActionChip(
                                    avatar: const Icon(Icons.zoom_in, size: 15),
                                    label: const Text('View Photo', style: TextStyle(fontSize: 11.5)),
                                    onPressed: _showAssetPictureDialog,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ActionChip(
                                  avatar: const Icon(Icons.photo_library_outlined, size: 15),
                                  label: Text(
                                    _asset!['primary_image_id'] != null ? 'Replace Picture' : 'Choose Picture',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  onPressed: () => _uploadOrReplacePicture(fromCamera: false),
                                  visualDensity: VisualDensity.compact,
                                ),
                                ActionChip(
                                  avatar: const Icon(Icons.camera_alt_outlined, size: 15),
                                  label: const Text('Take Picture', style: TextStyle(fontSize: 11.5)),
                                  onPressed: () => _uploadOrReplacePicture(fromCamera: true),
                                  visualDensity: VisualDensity.compact,
                                ),
                                if (_asset!['primary_image_id'] != null)
                                  ActionChip(
                                    avatar: const Icon(Icons.delete_outline, size: 15, color: Colors.red),
                                    label: const Text('Remove', style: TextStyle(fontSize: 11.5, color: Colors.red)),
                                    onPressed: _removeAssetPicture,
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Quick Metrics Row ─────────────────────────────────────────────
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  'Acquisition Cost',
                  _currencyFormat.format(cost),
                  FormatService.currencyIcon,
                  Colors.green,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildMetricTile(
                  'Service Logs',
                  '${_asset!['maintenance_records_count']} Records',
                  Icons.build_circle_outlined,
                  Colors.orange,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Quick Action: Log Maintenance
          FilledButton.icon(
            onPressed: _openMaintenanceDialog,
            icon: const Icon(Icons.build, size: 16),
            label: const Text('Log Maintenance for this Asset'),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
          const SizedBox(height: 16),

          // ── Unified Asset Fields (Core Specifications + Category Attributes) ─────────────────
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tune, color: Colors.teal, size: 20),
                      const SizedBox(width: 8),
                      const Text('Asset Fields', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: Text(
                          '${5 + fieldValues.length} Fields',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.teal.shade800),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  _buildUnifiedDetailRow('Asset Code', _asset!['asset_code'] ?? '—', source: 'Core', isProtected: true),
                  _buildUnifiedDetailRow('Asset Name', _asset!['name'] ?? '—', source: 'Core', isProtected: true),
                  _buildUnifiedDetailRow('Model / Make', _asset!['model'] ?? '—', source: 'Core'),
                  _buildUnifiedDetailRow('Serial / Engine No', _asset!['serial_number'] ?? '—', source: 'Core'),
                  _buildUnifiedDetailRow('Physical Location', _asset!['location'] ?? '—', source: 'Core'),
                  _buildUnifiedDetailRow(
                    'Purchase Date',
                    _asset!['purchase_date'] != null
                        ? FormatService.formatDate(_asset!['purchase_date'])
                        : '—',
                    source: 'Core',
                  ),
                  if (_asset!['purchase_cost'] != null && (_asset!['purchase_cost'] as num) > 0)
                    _buildUnifiedDetailRow('Purchase Cost', _currencyFormat.format(_asset!['purchase_cost']), source: 'Core'),
                  _buildUnifiedDetailRow('Lifecycle Status', status, source: 'Core'),
                  _buildUnifiedDetailRow('Assigned Custodian', _asset!['assigned_to_name'] ?? '—', source: 'Core'),
                  if (fieldValues.isNotEmpty) ...[
                    const Divider(height: 20),
                    ...fieldValues.map((fv) {
                      final name = fv['field_name'] ?? fv['field_code'] ?? 'Field';
                      final val = (fv['display_value'] != null && fv['display_value'].toString().isNotEmpty)
                          ? fv['display_value'].toString()
                          : (fv['value_text'] ?? fv['value_number']?.toString() ?? '—');
                      final isProt = fv['is_locked'] == true || fv['is_admin_protected'] == true;
                      final src = fv['source'] ?? (fv['lookup_field_id'] != null ? 'Library' : 'Custom');
                      return _buildUnifiedDetailRow(name, val, source: src.toString(), isProtected: isProt);
                    }),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Statutory & Compliance Documents (Phase 1) ────────────────────
          _buildDocumentsCard(),
          const SizedBox(height: 16),

          // ── Remarks / Notes ───────────────────────────────────────────────
          if (_asset!['notes'] != null && _asset!['notes'].toString().isNotEmpty) ...[
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Notes & Remarks', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 8),
                    Text(_asset!['notes'], style: const TextStyle(fontSize: 14)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDocumentsCard() {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final canUpload = !company.isReadOnly &&
        (company.isSuperAdmin ||
            company.hasPermission('assets.documents', 'upload') ||
            company.hasPermission('universal_assets.document', 'upload') ||
            company.hasPermission('assets.registry', 'edit') ||
            company.hasPermission('assets', 'edit'));
    final canDelete = !company.isReadOnly &&
        (company.isSuperAdmin ||
            company.hasPermission('assets.documents', 'delete') ||
            company.hasPermission('universal_assets.document', 'delete') ||
            company.hasPermission('assets.registry', 'delete') ||
            company.hasPermission('assets', 'delete'));

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.assignment_turned_in, color: Colors.teal.shade700, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Documents (${_documents.length})',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                  ],
                ),
                if (canUpload)
                  FilledButton.icon(
                    key: const Key('asset_detail_upload_doc_btn'),
                    onPressed: _openUploadDocumentDialog,
                    icon: const Icon(Icons.upload_file, size: 16),
                    label: const Text('Upload Document'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.teal.shade700,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                  ),
              ],
            ),
            const Divider(height: 16),
            if (_isLoadingDocuments)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_documentsError != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.red, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _documentsError!,
                        style: TextStyle(color: Colors.red.shade900, fontSize: 12.5),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _loadDocuments,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (_documents.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No documents attached yet.', style: TextStyle(color: Colors.grey, fontSize: 13)),
              )
            else
              ..._documents.map((doc) {
                final isExpired = doc['is_expired'] == true;
                final expiry = doc['expiry_date'] != null ? FormatService.formatDate(doc['expiry_date']) : 'No Expiry';
                final docNumber = doc['document_number'] != null ? 'Ref: ${doc['document_number']}' : '';
                final fileName = (doc['file_name'] ?? 'document').toString();
                final mimeType = doc['mime_type']?.toString();
                final isImg = DocumentCaptureHelper.isImageFile(fileName, mimeType);
                final fileSize = int.tryParse(doc['file_size']?.toString() ?? '') ?? 0;
                final category = (doc['document_category'] ?? 'General').toString();

                final isDark = Theme.of(context).brightness == Brightness.dark;
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: isExpired ? Colors.red.shade300 : Colors.teal.shade200),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: isExpired ? Colors.red.shade50 : Colors.teal.shade50,
                        child: Icon(
                          isImg ? Icons.image_outlined : Icons.picture_as_pdf,
                          size: 18,
                          color: isExpired ? Colors.red.shade700 : Colors.teal.shade700,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              doc['title'] ?? fileName,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$category • $fileName${fileSize > 0 ? ' (${DocumentCaptureHelper.formatFileSize(fileSize)})' : ''}',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 6,
                              children: [
                                if (docNumber.isNotEmpty)
                                  Text(docNumber, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                Text(
                                  'Valid until: $expiry',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: isExpired ? Colors.red.shade800 : Colors.grey.shade700,
                                    fontWeight: isExpired ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isExpired ? Colors.red.shade100 : Colors.green.shade100,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          isExpired ? 'EXPIRED' : 'ACTIVE',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isExpired ? Colors.red.shade900 : Colors.green.shade900),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: Key('asset_doc_view_${doc['id']}'),
                        icon: const Icon(Icons.visibility, size: 20, color: Colors.teal),
                        tooltip: 'View Document',
                        onPressed: () => _viewDocument(doc),
                      ),
                      IconButton(
                        key: Key('asset_doc_download_${doc['id']}'),
                        icon: const Icon(Icons.download, size: 20, color: Colors.indigo),
                        tooltip: 'Download Document',
                        onPressed: () => _downloadDocument(doc),
                      ),
                      if (canDelete)
                        IconButton(
                          key: Key('asset_doc_delete_${doc['id']}'),
                          icon: const Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
                          tooltip: 'Delete Document',
                          onPressed: () => _confirmDeleteDocument(doc),
                        ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricTile(String title, String value, IconData icon, Color color) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.15),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: Colors.grey.shade600, fontSize: 11)),
                  const SizedBox(height: 2),
                  Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnifiedDetailRow(String label, String value, {String? source, bool isProtected = false}) {
    Color srcColor = Colors.grey.shade700;
    Color srcBg = Colors.grey.shade100;
    if (source != null) {
      final s = source.toLowerCase();
      if (s.contains('core')) {
        srcColor = Colors.indigo.shade800;
        srcBg = Colors.indigo.shade50;
      } else if (s.contains('library')) {
        srcColor = Colors.teal.shade800;
        srcBg = Colors.teal.shade50;
      } else if (s.contains('custom')) {
        srcColor = Colors.amber.shade900;
        srcBg = Colors.amber.shade100;
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 170,
            child: Row(
              children: [
                if (isProtected && _isSystemAdmin) ...[
                  const Tooltip(
                    message: 'Admin Protected Field',
                    child: Icon(Icons.lock, size: 13, color: Colors.amber),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
                ),
                if (source != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: srcBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(source, style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: srcColor)),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

