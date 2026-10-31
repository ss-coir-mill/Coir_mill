import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import 'asset_form_screen.dart';

class AssetDetailScreen extends StatefulWidget {
  final int assetId;

  const AssetDetailScreen({super.key, required this.assetId});

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  final AssetService _assetService = AssetService();
  final NumberFormat _currencyFormat = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool _isLoading = true;
  Map<String, dynamic>? _asset;

  @override
  void initState() {
    super.initState();
    _loadAsset();
  }

  Future<void> _loadAsset() async {
    setState(() => _isLoading = true);
    final data = await _assetService.getAssetDetail(widget.assetId);
    if (!mounted) return;
    setState(() {
      _asset = data;
      _isLoading = false;
    });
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
              if (res != null && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(res['message'] ?? 'Asset decommissioned.')),
                );
                Navigator.pop(context, true);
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
                      Chip(
                        label: Text(_asset!['asset_type_name'] ?? 'General Asset',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        backgroundColor: Colors.blue.shade50,
                      ),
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

          // ── Core Specifications ───────────────────────────────────────────
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Core Specifications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const Divider(height: 16),
                  _buildDetailRow('Model / Make', _asset!['model'] ?? '—'),
                  _buildDetailRow('Serial / Engine No', _asset!['serial_number'] ?? '—'),
                  _buildDetailRow('Location', _asset!['location'] ?? '—'),
                  _buildDetailRow(
                    'Purchase Date',
                    _asset!['purchase_date'] != null
                        ? _dateFormat.format(DateTime.parse(_asset!['purchase_date']))
                        : '—',
                  ),
                  _buildDetailRow('Assigned Custodian', _asset!['assigned_to_name'] ?? '—'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Dynamic Category Attributes (Decision 05: Option C) ───────────
          if (fieldValues.isNotEmpty) ...[
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Category Specifications & Attributes',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const Divider(height: 16),
                    ...fieldValues.map((fv) {
                      return _buildDetailRow(
                        fv['field_name'] ?? fv['field_code'],
                        fv['display_value'] != null && fv['display_value'].toString().isNotEmpty
                            ? fv['display_value'].toString()
                            : '—',
                      );
                    }),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],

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

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

