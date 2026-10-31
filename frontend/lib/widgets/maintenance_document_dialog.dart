import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/asset_maintenance_service.dart';

class MaintenanceDocumentDialog extends StatefulWidget {
  final int maintenanceId;
  final String maintenanceCode;
  final VoidCallback onDocumentUploaded;

  const MaintenanceDocumentDialog({
    super.key,
    required this.maintenanceId,
    required this.maintenanceCode,
    required this.onDocumentUploaded,
  });

  @override
  State<MaintenanceDocumentDialog> createState() => _MaintenanceDocumentDialogState();
}

class _MaintenanceDocumentDialogState extends State<MaintenanceDocumentDialog> {
  final _formKey = GlobalKey<FormState>();
  final _maintService = AssetMaintenanceService();

  bool _isLoading = true;
  bool _isUploading = false;
  Map<String, dynamic>? _maintenanceDetail;

  final _titleController = TextEditingController();
  String _category = 'Invoice';

  String? _pickedFileName;
  Uint8List? _pickedFileBytes;
  int? _pickedFileSize;

  final List<String> _categories = [
    'Invoice',
    'Workshop Bill',
    'Job Card',
    'Replaced Parts Photo',
    'Warranty Certificate',
    'Inspection Report',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _fetchDetails();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _fetchDetails() async {
    setState(() => _isLoading = true);
    final detail = await _maintService.getMaintenanceDetail(widget.maintenanceId);
    setState(() {
      _maintenanceDetail = detail;
      _isLoading = false;
    });
  }

  Future<void> _pickFile() async {
    try {
      final files = await FilePicker.pickFiles();
      if (files.isNotEmpty) {
        final fileItem = files.first;
        // file_picker 13.x: PlatformFile has no .bytes; use readAsBytes()
        Uint8List bytes;
        try {
          bytes = await fileItem.readAsBytes();
        } catch (_) {
          if (fileItem.path != null) {
            bytes = await File(fileItem.path!).readAsBytes();
          } else {
            rethrow;
          }
        }

        if (bytes.length > 10 * 1024 * 1024) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('File exceeds 10 MB limit (Decision 34 Safety Rule).'),
                backgroundColor: Colors.red,
              ),
            );
          }
          return;
        }

        setState(() {
          _pickedFileName = fileItem.name;
          _pickedFileBytes = bytes;
          _pickedFileSize = bytes.length;
          if (_titleController.text.trim().isEmpty) {
            _titleController.text = fileItem.name;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File picking error: $e')),
        );
      }
    }
  }

  Future<void> _upload() async {
    if (!_formKey.currentState!.validate()) return;
    if (_pickedFileBytes == null || _pickedFileName == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please choose a file to upload.')),
      );
      return;
    }

    setState(() => _isUploading = true);

    final res = await _maintService.uploadDocument(
      maintenanceId: widget.maintenanceId,
      title: _titleController.text.trim(),
      documentCategory: _category,
      fileBytes: _pickedFileBytes!,
      fileName: _pickedFileName!,
    );

    setState(() => _isUploading = false);

    if (res['success'] == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Document uploaded securely to MySQL LONGBLOB (Decision 34).'),
            backgroundColor: Colors.green,
          ),
        );
        _titleController.clear();
        setState(() {
          _pickedFileName = null;
          _pickedFileBytes = null;
          _pickedFileSize = null;
        });
        widget.onDocumentUploaded();
        _fetchDetails();
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: ${res['error']}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _openDownloadUrl(int docId) async {
    final url = await _maintService.getDocumentDownloadUrl(docId);
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not launch URL: $url')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(Icons.attachment, color: theme.colorScheme.onPrimaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Maintenance Documents & Bills (Decision 34)',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                        Text(
                          'Record: ${widget.maintenanceCode}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer.withOpacity(0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Form
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attach New Workshop Document / Invoice',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextFormField(
                                  controller: _titleController,
                                  decoration: const InputDecoration(
                                    labelText: 'Document Title *',
                                    hintText: 'e.g. Workshop Final Tax Invoice',
                                    border: OutlineInputBorder(),
                                  ),
                                  validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: DropdownButtonFormField<String>(
                                  value: _category,
                                  decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                                  items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                                  onChanged: (val) => setState(() => _category = val ?? _category),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // File picker button / dropzone
                          InkWell(
                            onTap: _pickFile,
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50.withOpacity(0.5),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _pickedFileName != null ? Colors.green : Colors.blue.shade200,
                                  width: _pickedFileName != null ? 1.5 : 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    _pickedFileName != null ? Icons.check_circle : Icons.cloud_upload_outlined,
                                    size: 36,
                                    color: _pickedFileName != null ? Colors.green : Colors.blue,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _pickedFileName != null
                                        ? 'Selected: $_pickedFileName (${(_pickedFileSize! / 1024).toStringAsFixed(1)} KB)'
                                        : 'Click to select Invoice PDF or Replaced Parts Photo (Max 10 MB)',
                                    style: TextStyle(
                                      fontWeight: _pickedFileName != null ? FontWeight.bold : FontWeight.normal,
                                      color: _pickedFileName != null ? Colors.green.shade900 : Colors.blue.shade900,
                                      fontSize: 13,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          Align(
                            alignment: Alignment.centerRight,
                            child: ElevatedButton.icon(
                              onPressed: _isUploading ? null : _upload,
                              icon: _isUploading
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.upload_file),
                              label: const Text('Store in MySQL LONGBLOB'),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 12),

                    // Information Note on Decision 34
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.shield, color: Colors.amber.shade800, size: 20),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Decision 34: Files are stored in MySQL LONGBLOB in the decoupled asset_document_blobs table. Preserves audit integrity across cloud container restarts.',
                              style: TextStyle(fontSize: 11, color: Colors.amber.shade900),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

