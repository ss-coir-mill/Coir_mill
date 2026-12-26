import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../services/asset_maintenance_service.dart';
import 'document_capture_helper.dart';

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
    final picked = await DocumentCaptureHelper.pickFile(context);
    if (picked != null && mounted) {
      setState(() {
        _pickedFileName = picked.fileName;
        _pickedFileBytes = picked.bytes;
        _pickedFileSize = picked.sizeBytes;
        if (_titleController.text.trim().isEmpty) {
          _titleController.text = picked.fileName;
        }
      });
    }
  }

  Future<void> _takePhoto() async {
    final captured = await DocumentCaptureHelper.takePhotoWithPreview(context);
    if (captured != null && mounted) {
      setState(() {
        _pickedFileName = captured.fileName;
        _pickedFileBytes = captured.bytes;
        _pickedFileSize = captured.sizeBytes;
        if (_titleController.text.trim().isEmpty) {
          _titleController.text = captured.fileName;
        }
      });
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

  Future<void> _viewExistingDoc(Map<String, dynamic> doc) async {
    final docId = int.tryParse(doc['id']?.toString() ?? '');
    if (docId == null) return;
    final fileName = (doc['file_name'] ?? 'document').toString();
    final bytes = await _maintService.downloadDocumentBytes(docId);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to load maintenance document.')),
      );
      return;
    }
    await DocumentCaptureHelper.viewDocumentBytes(
      context,
      bytes: bytes,
      fileName: fileName,
      mimeType: doc['mime_type']?.toString(),
    );
  }

  Future<void> _downloadExistingDoc(Map<String, dynamic> doc) async {
    final docId = int.tryParse(doc['id']?.toString() ?? '');
    if (docId == null) return;
    final fileName = (doc['file_name'] ?? 'document').toString();
    final bytes = await _maintService.downloadDocumentBytes(docId, asAttachment: true);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to download maintenance document.')),
      );
      return;
    }
    await DocumentCaptureHelper.saveDocumentBytes(
      context,
      bytes: bytes,
      fileName: fileName,
      mimeType: doc['mime_type']?.toString(),
    );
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
                                  isExpanded: true,
                                  decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                                  items: _categories.map((c) => DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis))).toList(),
                                  onChanged: (val) => setState(() => _category = val ?? _category),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // File picker & camera capture box
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                            decoration: BoxDecoration(
                              color: theme.brightness == Brightness.dark
                                  ? Colors.blue.withValues(alpha: 0.12)
                                  : Colors.blue.shade50.withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _pickedFileName != null ? Colors.green : Colors.blue.shade300,
                                width: _pickedFileName != null ? 1.5 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                if (_pickedFileName != null &&
                                    _pickedFileBytes != null &&
                                    DocumentCaptureHelper.isImageFile(_pickedFileName!)) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: Image.memory(_pickedFileBytes!, height: 120, fit: BoxFit.contain),
                                  ),
                                  const SizedBox(height: 8),
                                ] else ...[
                                  Icon(
                                    _pickedFileName != null ? Icons.check_circle : Icons.cloud_upload_outlined,
                                    size: 32,
                                    color: _pickedFileName != null ? Colors.green : Colors.blue,
                                  ),
                                  const SizedBox(height: 6),
                                ],
                                Text(
                                  _pickedFileName != null
                                      ? 'Selected: $_pickedFileName (${DocumentCaptureHelper.formatFileSize(_pickedFileSize ?? 0)})'
                                      : 'Choose a file or capture a photo with camera (Max 10 MB)',
                                  style: TextStyle(
                                    fontWeight: _pickedFileName != null ? FontWeight.bold : FontWeight.normal,
                                    color: _pickedFileName != null
                                        ? (theme.brightness == Brightness.dark ? Colors.greenAccent.shade100 : Colors.green.shade900)
                                        : (theme.brightness == Brightness.dark ? Colors.blue.shade200 : Colors.blue.shade900),
                                    fontSize: 13,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    FilledButton.tonalIcon(
                                      onPressed: _isUploading ? null : _pickFile,
                                      icon: const Icon(Icons.file_open, size: 16),
                                      label: const Text('Choose File'),
                                    ),
                                    FilledButton.tonalIcon(
                                      onPressed: _isUploading ? null : _takePhoto,
                                      icon: const Icon(Icons.camera_alt_outlined, size: 16),
                                      label: const Text('Take Photo'),
                                    ),
                                  ],
                                ),
                              ],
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
                              label: const Text('Upload Document'),
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (_isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (((_maintenanceDetail?['documents'] as List?) ?? []).isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 8),
                      Text(
                        'Uploaded Documents (${(_maintenanceDetail?['documents'] as List).length})',
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      ...((_maintenanceDetail?['documents'] as List).whereType<Map>().map((rawDoc) {
                        final doc = Map<String, dynamic>.from(rawDoc);
                        final fileName = (doc['file_name'] ?? 'document').toString();
                        final isImg = DocumentCaptureHelper.isImageFile(fileName);
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: ListTile(
                            dense: true,
                            leading: Icon(isImg ? Icons.image_outlined : Icons.attach_file, color: Colors.teal),
                            title: Text((doc['title'] ?? fileName).toString(), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            subtitle: Text('${doc['document_category'] ?? 'Invoice'} • $fileName', style: const TextStyle(fontSize: 11)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.visibility, size: 18, color: Colors.teal),
                                  tooltip: 'View',
                                  onPressed: () => _viewExistingDoc(doc),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.download, size: 18, color: Colors.indigo),
                                  tooltip: 'Download',
                                  onPressed: () => _downloadExistingDoc(doc),
                                ),
                              ],
                            ),
                          ),
                        );
                      })),
                    ],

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

