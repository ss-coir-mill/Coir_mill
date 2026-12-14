import 'dart:io';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import '../../widgets/maintenance_form_dialog.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/format_service.dart';
import 'asset_form_screen.dart';

class AssetDetailScreen extends StatefulWidget {
  final int assetId;

  const AssetDetailScreen({super.key, required this.assetId});

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  final AssetService _assetService = AssetService();
  final AssetConfigService _configService = AssetConfigService();
  NumberFormat get _currencyFormat => NumberFormat.currency(
        locale: 'en_IN',
        symbol: FormatService.currencySymbol,
        decimalDigits: 2,
      );
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool _isLoading = true;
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
    _loadDocuments();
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
    try {
      final docs = await _assetService.listAssetDocuments(widget.assetId);
      if (mounted) setState(() => _documents = docs);
    } catch (e) {
      debugPrint('[AssetDetailScreen] Error loading documents: $e');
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
    final res = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MaintenanceFormDialog(
        preselectedAssetId: widget.assetId,
        onSaved: () {
          _loadAsset();
        },
      ),
    );
    if (res == true) {
      _loadAsset();
    }
  }

  Future<void> _viewDocument(Map<String, dynamic> doc) async {
    final docId = doc['id'] as int;
    final fileName = doc['file_name'] ?? 'document.pdf';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Downloading $fileName...'), duration: const Duration(seconds: 1)),
    );
    final bytes = await _assetService.downloadAssetDocument(widget.assetId, docId);
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to download document or file is empty.')),
        );
      }
      return;
    }

    try {
      final tempDir = await getTemporaryDirectory();
      final filePath = '${tempDir.path}/$fileName';
      final file = File(filePath);
      await file.writeAsBytes(bytes);
      final result = await OpenFile.open(filePath);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File saved to $filePath: ${result.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error opening file: $e')),
        );
      }
    }
  }

  Future<void> _confirmDeleteDocument(Map<String, dynamic> doc) async {
    final docId = doc['id'] as int;
    final title = doc['title'] ?? doc['file_name'] ?? 'Document';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document?'),
        content: Text('Are you sure you want to delete "$title"? This action cannot be undone.'),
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
        content: const Text(
          'Under Decision 08 Safeguards, historical assets with maintenance or financial records are safely transitioned to "Decommissioned" status to preserve accounting integrity. No historical transactions will be lost.',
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
                    const SizedBox(height: 8),
                    Text(_asset!['description'], style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
                  ],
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
                  Icons.currency_rupee,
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
                        ? _dateFormat.format(DateTime.parse(_asset!['purchase_date']))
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
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.assignment_turned_in, color: Colors.teal.shade700, size: 20),
                const SizedBox(width: 8),
                Text('Statutory & Compliance Documents (${_documents.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ],
            ),
            const Divider(height: 16),
            if (_documents.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No compliance documents attached yet.', style: TextStyle(color: Colors.grey, fontSize: 13)),
              )
            else
              ..._documents.map((doc) {
                final isExpired = doc['is_expired'] == true;
                final expiry = doc['expiry_date'] != null ? _dateFormat.format(DateTime.parse(doc['expiry_date'])) : 'No Expiry';
                final docNumber = doc['document_number'] != null ? 'Ref: ${doc['document_number']}' : '';
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: isExpired ? Colors.red.shade300 : Colors.teal.shade200),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: isExpired ? Colors.red.shade50 : Colors.teal.shade50,
                        child: Icon(Icons.picture_as_pdf, size: 18, color: isExpired ? Colors.red.shade700 : Colors.teal.shade700),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(doc['title'] ?? doc['file_name'] ?? 'Document',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            const SizedBox(height: 2),
                            Wrap(
                              spacing: 6,
                              children: [
                                if (docNumber.isNotEmpty)
                                  Text(docNumber, style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                Text('Valid until: $expiry',
                                    style: TextStyle(fontSize: 11, color: isExpired ? Colors.red.shade800 : Colors.grey.shade700, fontWeight: isExpired ? FontWeight.bold : FontWeight.normal)),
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
                        icon: const Icon(Icons.visibility, size: 20, color: Colors.teal),
                        tooltip: 'View Document',
                        onPressed: () => _viewDocument(doc),
                      ),
                      IconButton(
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

