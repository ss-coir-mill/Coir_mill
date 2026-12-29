import 'maintenance_form_screen.dart';
import '../../widgets/maintenance_payment_dialog.dart';
import '../../widgets/maintenance_document_dialog.dart';
import '../../widgets/document_capture_helper.dart';
import '../../widgets/asset_picture_widget.dart';
import '../../widgets/expiry_notifications_panel.dart';
import '../../widgets/remark_display.dart';
import '../../widgets/styled_tab_bar.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../services/asset_maintenance_service.dart';
import '../../services/asset_report_service.dart';
import '../../services/format_service.dart';
import '../../services/sync_service.dart';
import '../../providers/company_provider.dart';
import 'package:provider/provider.dart';
import '../config/asset_configuration_screen.dart';
import 'asset_form_screen.dart';
import 'asset_detail_screen.dart';

/// Universal Asset Management
/// Consolidated 3-Section Dashboard Entry:
/// 1. Asset List (Physical Asset Core Registry)
/// 2. Asset Maintenance (Category-Driven Dynamic Maintenance & Payment Vouchers)
/// 3. Overview (Executive Asset & Maintenance KPIs)
class UniversalAssetHomeScreen extends StatefulWidget {
  final int initialTabIndex;
  const UniversalAssetHomeScreen({super.key, this.initialTabIndex = 0});

  @override
  State<UniversalAssetHomeScreen> createState() => _UniversalAssetHomeScreenState();
}

class _UniversalAssetHomeScreenState extends State<UniversalAssetHomeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AssetService _assetService = AssetService();
  final AssetConfigService _configService = AssetConfigService();
  final AssetReportService _reportService = AssetReportService();
  final NumberFormat _currencyFormat =
      NumberFormat.currency(locale: 'en_IN', symbol: '\u20B9', decimalDigits: 0);

  bool _isLoading = true;
  bool _isSystemAdmin = false;
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _assetTypes = [];
  List<Map<String, dynamic>> _maintenanceRecords = [];
  List<Map<String, dynamic>> _reminders = [];
  Map<String, dynamic>? _expiryData;
  Map<String, dynamic>? _registerReport;

  // Filter States - Tab 1 (Asset List)
  int? _selectedTypeId;
  String _selectedStatus = 'All';
  bool _showAssetFilters = false;
  final TextEditingController _searchCtrl = TextEditingController();

  // Filter States - Tab 2 (Maintenance)
  int? _maintSelectedAssetId;
  int? _maintSelectedTypeId;
  String _maintStatusFilter = 'All';
  String _maintPaymentStatusFilter = 'All';
  DateTime? _maintFromDate;
  DateTime? _maintToDate;
  bool _showMaintFilters = false;
  final TextEditingController _maintSearchCtrl = TextEditingController();
  VoidCallback? _dataChangeListener;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: (widget.initialTabIndex >= 0 && widget.initialTabIndex < 3)
          ? widget.initialTabIndex
          : 0,
    );
    _loadAllData();
    _dataChangeListener = () {
      if (mounted) _loadAllData();
    };
    SyncService.dataChangeNotifier.addListener(_dataChangeListener!);
  }

  @override
  void dispose() {
    if (_dataChangeListener != null) {
      SyncService.dataChangeNotifier.removeListener(_dataChangeListener!);
    }
    _tabController.dispose();
    _searchCtrl.dispose();
    _maintSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    _isSystemAdmin = _configService.checkIsSystemAdminSync(context);
    try {
      final includeInactive = _selectedStatus == 'All' ||
          _selectedStatus == 'Disposed' ||
          _selectedStatus == 'Decommissioned';
      final results = await Future.wait<dynamic>([
        _configService.getAssetTypes(),
        _assetService.getAssets(
          assetTypeId: _selectedTypeId,
          statusFilter: (_selectedStatus == 'All' || _selectedStatus == 'All Active') ? null : _selectedStatus,
          search: _searchCtrl.text.trim().isNotEmpty ? _searchCtrl.text.trim() : null,
          includeInactive: includeInactive,
        ),
        _assetService.listMaintenanceRecords(
          assetId: _maintSelectedAssetId,
          assetTypeId: _maintSelectedTypeId,
          statusFilter: _maintStatusFilter == 'All' ? null : _maintStatusFilter,
          paymentStatus: _maintPaymentStatusFilter == 'All' ? null : _maintPaymentStatusFilter,
          fromDate: _maintFromDate,
          toDate: _maintToDate,
          search: _maintSearchCtrl.text.trim().isNotEmpty ? _maintSearchCtrl.text.trim() : null,
        ),
        _reportService.getReminders(daysAhead: 90).catchError((_) => <Map<String, dynamic>>[]),
        _reportService
            .getExpiryNotifications(
              maxDaysAhead: 31,
              referenceDate: DateFormat('yyyy-MM-dd').format(DateTime.now()),
            )
            .catchError((_) => <String, dynamic>{}),
        _reportService.getAssetRegisterReport().catchError((_) => <String, dynamic>{}),
      ]);

      final types = List<Map<String, dynamic>>.from(results[0] as List);
      var assets = List<Map<String, dynamic>>.from(results[1] as List);
      if (_selectedStatus == 'All Active') {
        assets = assets
            .where((a) {
              final s = (a['status'] ?? '').toString();
              return s != 'Decommissioned' && s != 'Disposed';
            })
            .toList();
      }
      final maintRecords = List<Map<String, dynamic>>.from(results[2] as List);
      final reminders = List<Map<String, dynamic>>.from(results[3] as List);
      final expiryNotifs = results[4] is Map ? Map<String, dynamic>.from(results[4] as Map) : null;
      final regReport = results[5] is Map ? Map<String, dynamic>.from(results[5] as Map) : null;

      if (!mounted) return;
      try {
        final isSys = await _configService.checkIsSystemAdmin(context);
        if (mounted) _isSystemAdmin = isSys;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _assetTypes = types;
        _assets = assets;
        _maintenanceRecords = maintRecords;
        _reminders = reminders;
        _expiryData = expiryNotifs;
        _registerReport = regReport;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('[UniversalAssetHomeScreen] _loadAllData error: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }


  Widget _buildPaymentStatusBadge(String? status) {
    final s = (status ?? 'UNPAID').toUpperCase();
    Color bg;
    Color fg;
    IconData icon;
    switch (s) {
      case 'FULLY PAID':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        icon = Icons.check_circle_outline;
        break;
      case 'PARTIALLY PAID':
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade800;
        icon = Icons.timelapse;
        break;
      case 'OVERPAID':
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        icon = Icons.arrow_upward;
        break;
      case 'ADVANCE PAID':
        bg = Colors.blue.shade50;
        fg = Colors.blue.shade800;
        icon = Icons.savings_outlined;
        break;
      case 'UNPAID':
      default:
        bg = Colors.red.shade50;
        fg = Colors.red.shade700;
        icon = Icons.cancel_outlined;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            s,
            style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 10),
          ),
        ],
      ),
    );
  }

  IconData _getCategoryIcon(String? iconName) {
    switch (iconName?.toLowerCase()) {
      case 'directions_car':
      case 'car':
        return Icons.directions_car;
      case 'factory':
        return Icons.factory;
      case 'devices':
      case 'computer':
        return Icons.devices;
      case 'precision_manufacturing':
        return Icons.precision_manufacturing;
      case 'local_shipping':
      case 'truck':
        return Icons.local_shipping;
      case 'agriculture':
      case 'tractor':
        return Icons.agriculture;
      case 'domain':
      case 'real_estate':
        return Icons.domain;
      case 'electrical_services':
        return Icons.electrical_services;
      case 'chair':
      case 'furniture':
        return Icons.chair;
      case 'water_drop':
      case 'pipeline':
        return Icons.water_drop;
      default:
        return Icons.category;
    }
  }

  // ---------------------------------------------------------------------------
  // Category-Driven Dynamic Maintenance Creation Dialog
  // ---------------------------------------------------------------------------
  Future<void> _showCreateMaintenanceDialog({int? preselectedAssetId}) async {
    List<Map<String, dynamic>> availableAssets = _assets;
    if (availableAssets.isEmpty) {
      try {
        availableAssets = await _assetService.getAssets();
      } catch (_) {}
    }

    if (availableAssets.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No assets available. Register an asset first.')),
      );
      return;
    }

    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MaintenanceFormScreen(
          preselectedAssetId: preselectedAssetId,
          onSaved: () {
            _loadAllData();
          },
        ),
      ),
    );
    if (saved == true) {
      _loadAllData();
    }
  }

  Future<void> _showEditMaintenanceDialog(Map<String, dynamic> maint) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MaintenanceFormScreen(
          existingRecord: maint,
          onSaved: () {
            _loadAllData();
          },
        ),
      ),
    );
    if (saved == true) {
      _loadAllData();
    }
  }

  void _showPaymentDialog(Map<String, dynamic> maint) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => MaintenancePaymentDialog(
        maintenanceId: maint['id'],
        maintenanceCode: maint['maintenance_code'] ?? 'MNT',
        totalCost: (maint['total_cost'] as num?)?.toDouble() ?? 0.0,
        totalPaid: (maint['total_paid'] as num?)?.toDouble() ?? 0.0,
        totalOutstanding: (maint['total_outstanding'] as num?)?.toDouble() ?? 0.0,
        onPaymentRecorded: () {
          _loadAllData();
        },
      ),
    );
  }

  void _confirmDeleteAsset(Map<String, dynamic> asset) {
    final assetId = asset['id'] as int;
    final assetName = asset['name'] ?? asset['asset_code'] ?? 'Asset #$assetId';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $assetName?'),
        content: const SingleChildScrollView(
          child: Text(
            'Under Decision 08 Safeguards, if this asset has maintenance records or statutory documents, it will be safely transitioned to "Decommissioned" status to preserve accounting and statutory history.\n\nAre you sure you want to proceed?',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await _assetService.deleteAsset(assetId);
              if (mounted) {
                if (res['success'] == true) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res['message'] ?? 'Asset removed or decommissioned.'),
                      backgroundColor: Colors.green,
                    ),
                  );
                  _loadAllData();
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
            child: const Text('Delete / Decommission'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteMaintenance(Map<String, dynamic> maint) {
    final maintId = int.tryParse(maint['id']?.toString() ?? '');
    if (maintId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid maintenance record ID.'), backgroundColor: Colors.red),
        );
      }
      return;
    }
    final code = maint['maintenance_code'] ?? 'MNT #$maintId';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $code?'),
        content: const SingleChildScrollView(
          child: Text(
            'Are you sure you want to permanently delete this maintenance record?\n\n'
            'Any itemized particulars, attached documents, linked payment vouchers, and Daily Ledger entries for this record will also be removed and payment account balances will be updated.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await _assetService.deleteMaintenanceRecord(maintId);
              if (mounted) {
                if (res['success'] == true) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res['message'] ?? 'Maintenance record deleted successfully.'),
                      backgroundColor: Colors.green,
                    ),
                  );
                  _loadAllData();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(res['error'] ?? 'Failed to delete maintenance record.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Maintenance Details Dialog
  // ---------------------------------------------------------------------------
  Future<void> _showMaintenanceDetailDialog(Map<String, dynamic> maint) async {
    final maintId = maint['id'] as int;
    final detail = await _assetService.getMaintenanceDetail(maintId);
    if (detail == null) return;

    final particulars = (detail['particulars'] as List?) ?? [];
    final payments = (detail['payments'] as List?) ?? [];
    final customFields = (detail['custom_fields'] as Map?) ?? {};
    final attachedDocs = (detail['documents'] as List?) ?? [];

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            CircleAvatar(backgroundColor: Colors.teal.shade50, child: Icon(Icons.build, color: Colors.teal.shade700)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(detail['maintenance_code'] ?? 'MNT', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16), overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 8),
                      _buildPaymentStatusBadge(detail['payment_status']),
                    ],
                  ),
                  Text('${detail['asset_name']} (${detail['asset_code']})', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 600,
            maxHeight: MediaQuery.of(context).size.height * 0.75,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              // Summary Row
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Total Cost', style: TextStyle(fontSize: 11, color: Colors.grey)),
                          Text(_currencyFormat.format(detail['total_cost'] ?? 0), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(8)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Total Paid', style: TextStyle(fontSize: 11, color: Colors.green)),
                          Text(_currencyFormat.format(detail['total_paid'] ?? 0), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.green.shade900)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(8)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Outstanding', style: TextStyle(fontSize: 11, color: Colors.red)),
                          Text(_currencyFormat.format(detail['total_outstanding'] ?? 0), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.red.shade900)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Asset Fields
              if (customFields.isNotEmpty) ...[
                const Text('Asset Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: Column(
                    children: customFields.entries.map((e) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(e.key.toString().replaceAll('_', ' ').toUpperCase(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                            Text(e.value.toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),
              ],

              // Attached Maintenance Documents (Phase 2 FIX)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Attached Maintenance Documents:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  Builder(builder: (btnCtx) {
                    final cp = Provider.of<CompanyProvider>(btnCtx, listen: false);
                    final canUpload = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.documents', 'upload') || cp.hasPermission('assets', 'manage'));
                    if (!canUpload) return const SizedBox.shrink();
                    return TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        showDialog(
                          context: context,
                          builder: (_) => MaintenanceDocumentDialog(
                            maintenanceId: maintId,
                            maintenanceCode: (detail['maintenance_code'] ?? 'MNT').toString(),
                            onDocumentUploaded: _loadAllData,
                          ),
                        );
                      },
                      icon: const Icon(Icons.upload_file, size: 16),
                      label: const Text('Attach / Photo'),
                    );
                  }),
                ],
              ),
              const SizedBox(height: 6),
              if (attachedDocs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('No compliance documents attached.', style: TextStyle(color: Colors.grey, fontSize: 12)),
                )
              else
                ...attachedDocs.map((doc) => Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        leading: Icon(
                          DocumentCaptureHelper.isImageFile((doc['file_name'] ?? '').toString())
                              ? Icons.image_outlined
                              : Icons.attach_file,
                          color: Colors.teal,
                        ),
                        title: Text(doc['title'] ?? 'Document', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                        subtitle: Text(
                          '${doc['document_category']} • ${doc['file_name'] ?? ""}${doc['document_number'] != null ? " • #${doc['document_number']}" : ""}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.visibility, size: 18, color: Colors.teal),
                              tooltip: 'View',
                              onPressed: () async {
                                final docId = int.tryParse(doc['id']?.toString() ?? '');
                                if (docId == null) return;
                                final bytes = await AssetMaintenanceService().downloadDocumentBytes(docId);
                                if (!ctx.mounted) return;
                                if (bytes == null || bytes.isEmpty) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(content: Text('Failed to load document.')),
                                  );
                                  return;
                                }
                                await DocumentCaptureHelper.viewDocumentBytes(
                                  ctx,
                                  bytes: bytes,
                                  fileName: (doc['file_name'] ?? 'document').toString(),
                                );
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.download, size: 18, color: Colors.indigo),
                              tooltip: 'Download',
                              onPressed: () async {
                                final docId = int.tryParse(doc['id']?.toString() ?? '');
                                if (docId == null) return;
                                final bytes = await AssetMaintenanceService().downloadDocumentBytes(docId, asAttachment: true);
                                if (!ctx.mounted) return;
                                if (bytes == null || bytes.isEmpty) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(content: Text('Failed to download document.')),
                                  );
                                  return;
                                }
                                await DocumentCaptureHelper.saveDocumentBytes(
                                  ctx,
                                  bytes: bytes,
                                  fileName: (doc['file_name'] ?? 'document').toString(),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    )),
              const SizedBox(height: 12),

              // Line Particulars
              const Text('Line Particulars:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 6),
              if (particulars.isEmpty)
                const Text('No itemized particulars logged.', style: TextStyle(color: Colors.grey, fontSize: 12))
              else
                ...particulars.map((p) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.circle, size: 8, color: Colors.teal),
                      title: Text(p['item_description'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      subtitle: Text('${p['quantity']} ${p['unit'] ?? "Nos"} @ \u20B9${p['unit_price']}'),
                      trailing: Text(_currencyFormat.format(p['amount'] ?? 0), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    )),
              const SizedBox(height: 12),

              // Payment Vouchers
              const Text('Payment Vouchers (Central Ledger):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 6),
              if (payments.isEmpty)
                const Text('No payment vouchers recorded.', style: TextStyle(color: Colors.grey, fontSize: 12))
              else
                ...payments.map((pv) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.receipt, size: 16, color: Colors.blue),
                      title: Text(pv['voucher_number'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      subtitle: Text('${pv['payment_type']} • ${pv['payment_mode']} • ${pv['payment_account']}'),
                      trailing: Text(_currencyFormat.format(pv['amount'] ?? 0), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.green)),
                    )),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          Builder(builder: (btnCtx) {
            final cp = Provider.of<CompanyProvider>(btnCtx, listen: false);
            final canPay = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'pay') || cp.hasPermission('assets', 'manage'));
            final canEdit = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'edit') || cp.hasPermission('assets', 'manage'));
            final canDel = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'delete') || cp.hasPermission('assets', 'manage'));
            return Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (canPay)
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(foregroundColor: Colors.teal),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showPaymentDialog(detail);
                    },
                    child: const Text('Add Payment'),
                  ),
                if (canEdit)
                  FilledButton.tonal(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showEditMaintenanceDialog(detail);
                    },
                    child: const Text('Edit Record'),
                  ),
                if (canDel)
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(foregroundColor: Colors.red),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _confirmDeleteMaintenance(maint);
                    },
                    child: const Text('Delete Record'),
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Main Screen Build
  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final bool canAssetConfig = cp.hasSuperAdminAuthority ||
        cp.isCompanyAdmin ||
        cp.hasPermission('assets.config', 'view') ||
        cp.hasPermission('assets.config', 'manage') ||
        cp.hasPermission('assets.lookup', 'view') ||
        cp.hasPermission('assets', 'manage');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Asset Management'),
        actions: [
          if (canAssetConfig)
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Asset Configuration',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AssetConfigurationScreen()),
                );
                _loadAllData();
              },
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh All',
            onPressed: _loadAllData,
          ),
        ],
        bottom: AppStyledTabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.inventory_2), text: 'Asset List'),
            Tab(icon: Icon(Icons.build), text: 'Asset Maintenance'),
            Tab(icon: Icon(Icons.dashboard), text: 'Overview'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildAssetListTab(),
                _buildAssetMaintenanceTab(),
                _buildOverviewTab(),
              ],
            ),
    );
  }

  // ---------------------------------------------------------------------------
  // 1. ASSET LIST TAB
  // ---------------------------------------------------------------------------
  Widget _buildAssetListTab() {
    final bool hasActiveFilters = _selectedTypeId != null || _selectedStatus != 'All' || _searchCtrl.text.trim().isNotEmpty;
    return Scaffold(
      body: Column(
        children: [
          // Compact Search & Collapsible Filter Header (keeps Asset List & Add Asset prominently visible)
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, barBox) {
                    final searchBox = TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search by asset name, code, serial or model...',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  _loadAllData();
                                },
                              )
                            : null,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onSubmitted: (_) => _loadAllData(),
                    );
                    final filterBtn = OutlinedButton.icon(
                      key: const Key('asset_toggle_filters_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: _showAssetFilters || _selectedTypeId != null || _selectedStatus != 'All'
                            ? Colors.teal.shade50
                            : null,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      ),
                      icon: Icon(_showAssetFilters ? Icons.filter_list_off : Icons.filter_list, size: 17),
                      label: Text(_showAssetFilters ? 'Hide Filters' : 'Filters', style: const TextStyle(fontSize: 12)),
                      onPressed: () => setState(() => _showAssetFilters = !_showAssetFilters),
                    );
                    final cp = Provider.of<CompanyProvider>(context, listen: false);
                    final canCreateAsset = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.registry', 'create') || cp.hasPermission('assets', 'create') || cp.hasPermission('assets', 'manage'));
                    final addBtn = canCreateAsset
                        ? ElevatedButton.icon(
                            key: const Key('asset_top_add_btn'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Add Asset', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            onPressed: () async {
                              final res = await Navigator.push(context, MaterialPageRoute(builder: (_) => const AssetFormScreen()));
                              if (res == true) _loadAllData();
                            },
                          )
                        : const SizedBox.shrink();
                    if (barBox.maxWidth < 540) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          searchBox,
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              filterBtn,
                              if (hasActiveFilters) ...[
                                const SizedBox(width: 6),
                                TextButton(
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {
                                      _selectedTypeId = null;
                                      _selectedStatus = 'All';
                                    });
                                    _loadAllData();
                                  },
                                  child: const Text('Reset', style: TextStyle(color: Colors.red, fontSize: 12)),
                                ),
                              ],
                              const Spacer(),
                              addBtn,
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: searchBox),
                        const SizedBox(width: 8),
                        filterBtn,
                        if (hasActiveFilters) ...[
                          const SizedBox(width: 4),
                          TextButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {
                                _selectedTypeId = null;
                                _selectedStatus = 'All';
                              });
                              _loadAllData();
                            },
                            child: const Text('Reset', style: TextStyle(color: Colors.red, fontSize: 12)),
                          ),
                        ],
                        const SizedBox(width: 8),
                        addBtn,
                      ],
                    );
                  },
                ),
                if (_showAssetFilters) ...[
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isNarrow = constraints.maxWidth < 500;
                      const statusOptions = [
                        'All',
                        'All Active',
                        'Active',
                        'Under Maintenance',
                        'Breakdown',
                        'Decommissioned',
                        'Disposed',
                      ];
                      final safeStatus = statusOptions.contains(_selectedStatus) ? _selectedStatus : 'All';
                      final catDrop = DropdownButtonFormField<int?>(
                        initialValue: _selectedTypeId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Category', isDense: true, border: OutlineInputBorder()),
                        items: [
                          const DropdownMenuItem<int?>(value: null, child: Text('All Categories')),
                          ..._assetTypes.map((t) => DropdownMenuItem<int?>(value: t['id'] as int, child: Text(t['name'] ?? '', overflow: TextOverflow.ellipsis))),
                        ],
                        onChanged: (v) {
                          setState(() => _selectedTypeId = v);
                          _loadAllData();
                        },
                      );
                      final statDrop = DropdownButtonFormField<String>(
                        value: safeStatus,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Status', isDense: true, border: OutlineInputBorder()),
                        items: statusOptions.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
                        onChanged: (v) {
                          setState(() => _selectedStatus = v ?? 'All');
                          _loadAllData();
                        },
                      );
                      if (isNarrow) {
                        return Column(
                          children: [
                            catDrop,
                            const SizedBox(height: 8),
                            statDrop,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: catDrop),
                          const SizedBox(width: 8),
                          Expanded(child: statDrop),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),

          // Asset Records List
          Expanded(
            child: _assets.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.inventory_2_outlined, size: 64, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          const Text(
                            'No assets found matching filters',
                            style: TextStyle(fontSize: 16, color: Colors.grey),
                            textAlign: TextAlign.center,
                          ),
                          if (hasActiveFilters) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.filter_alt_off, size: 16),
                              label: const Text('Show All Assets'),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _selectedTypeId = null;
                                  _selectedStatus = 'All';
                                });
                                _loadAllData();
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadAllData,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                      itemCount: _assets.length,
                      itemBuilder: (ctx, idx) {
                        final asset = _assets[idx];
                        final status = asset['status'] ?? 'Active';
                        Color statusColor = Colors.green;
                        if (status == 'Under Maintenance') statusColor = Colors.orange;
                        if (status == 'Breakdown') statusColor = Colors.red;
                        if (status == 'Disposed') statusColor = Colors.grey;

                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          elevation: 1,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    AssetPictureThumbnail(
                                      assetId: asset['id'] is int
                                          ? asset['id'] as int
                                          : int.tryParse('${asset['id']}') ?? 0,
                                      primaryImageId: asset['primary_image_id'] is int
                                          ? asset['primary_image_id'] as int
                                          : int.tryParse('${asset['primary_image_id'] ?? ''}'),
                                      categoryIcon: asset['category_icon']?.toString(),
                                      size: 42,
                                      borderRadius: 10,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              if (_isSystemAdmin) ...[
                                                const Tooltip(
                                                  message: 'Admin Protected Core Fields Enforced',
                                                  child: Padding(
                                                    padding: EdgeInsets.only(right: 4),
                                                    child: Icon(Icons.lock, size: 13, color: Colors.amber),
                                                  ),
                                                ),
                                              ],
                                              Expanded(
                                                child: Text(
                                                  asset['name'] ?? 'Unnamed Asset',
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                          Text(
                                            'Code: ${asset['asset_code'] ?? "-"} • Category: ${asset['asset_type_name'] ?? "General"}',
                                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
                                      child: Text(status, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 11)),
                                    ),
                                  ],
                                ),
                                const Divider(height: 16),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  children: [
                                    if (asset['serial_number'] != null)
                                      Text('SN: ${asset['serial_number']}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                    if (asset['model_number'] != null)
                                      Text('Model: ${asset['model_number']}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                    if (asset['purchase_cost'] != null)
                                      Text('Cost: ${_currencyFormat.format(asset['purchase_cost'])}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Builder(builder: (cardCtx) {
                                    final cp = Provider.of<CompanyProvider>(cardCtx, listen: false);
                                    final canViewDetails = cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.registry', 'view_details') || cp.hasPermission('assets.registry', 'view') || cp.hasPermission('assets', 'read');
                                    final canLogMaint = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'create') || cp.hasPermission('assets', 'manage'));
                                    final canEditAsset = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.registry', 'edit') || cp.hasPermission('assets', 'edit') || cp.hasPermission('assets', 'manage'));
                                    final canDeleteAsset = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.registry', 'delete') || cp.hasPermission('assets', 'delete') || cp.hasPermission('assets', 'manage'));
                                    return FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (canViewDetails)
                                            OutlinedButton.icon(
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(Icons.visibility, size: 14),
                                              label: const Text('Details', style: TextStyle(fontSize: 11)),
                                              onPressed: () {
                                                Navigator.push(
                                                  context,
                                                  MaterialPageRoute(builder: (_) => AssetDetailScreen(assetId: asset['id'] as int)),
                                                ).then((_) => _loadAllData());
                                              },
                                            ),
                                          if (canLogMaint) ...[
                                            const SizedBox(width: 6),
                                            OutlinedButton.icon(
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(Icons.build, size: 14),
                                              label: const Text('Log Maint', style: TextStyle(fontSize: 11)),
                                              onPressed: () => _showCreateMaintenanceDialog(preselectedAssetId: asset['id'] as int),
                                            ),
                                          ],
                                          if (canEditAsset) ...[
                                            const SizedBox(width: 6),
                                            FilledButton.tonalIcon(
                                              style: FilledButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(Icons.edit, size: 14),
                                              label: const Text('Edit', style: TextStyle(fontSize: 11)),
                                              onPressed: () async {
                                                final res = await Navigator.push(
                                                  context,
                                                  MaterialPageRoute(builder: (_) => AssetFormScreen(asset: asset)),
                                                );
                                                if (res == true) _loadAllData();
                                              },
                                            ),
                                          ],
                                          if (canDeleteAsset) ...[
                                            const SizedBox(width: 4),
                                            IconButton(
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                              icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                                              tooltip: 'Delete Asset',
                                              onPressed: () => _confirmDeleteAsset(asset),
                                            ),
                                          ],
                                        ],
                                      ),
                                    );
                                  }),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      floatingActionButton: Builder(builder: (fabCtx) {
        final cp = Provider.of<CompanyProvider>(fabCtx);
        final canCreateAsset = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.registry', 'create') || cp.hasPermission('assets', 'create') || cp.hasPermission('assets', 'manage'));
        if (!canCreateAsset) return const SizedBox.shrink();
        return FloatingActionButton.extended(
          backgroundColor: Colors.teal.shade700,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: const Text('Add Asset'),
          onPressed: () async {
            final res = await Navigator.push(context, MaterialPageRoute(builder: (_) => const AssetFormScreen()));
            if (res == true) _loadAllData();
          },
        );
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. ASSET MAINTENANCE TAB
  // ---------------------------------------------------------------------------
  Widget _buildAssetMaintenanceTab() {
    final bool hasMaintFilters = _maintSelectedAssetId != null ||
        _maintSelectedTypeId != null ||
        _maintStatusFilter != 'All' ||
        _maintPaymentStatusFilter != 'All' ||
        _maintFromDate != null ||
        _maintToDate != null ||
        _maintSearchCtrl.text.trim().isNotEmpty;
    return Scaffold(
      body: Column(
        children: [
          // Compact Search & Collapsible Maintenance Filter Header
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, barBox) {
                    final searchBox = TextField(
                      controller: _maintSearchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search work order, technician, center...',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: _maintSearchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _maintSearchCtrl.clear();
                                  _loadAllData();
                                },
                              )
                            : null,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onSubmitted: (_) => _loadAllData(),
                    );
                    final filterBtn = OutlinedButton.icon(
                      key: const Key('maint_toggle_filters_btn'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: _showMaintFilters || hasMaintFilters ? Colors.teal.shade50 : null,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      ),
                      icon: Icon(_showMaintFilters ? Icons.filter_list_off : Icons.filter_list, size: 17),
                      label: Text(_showMaintFilters ? 'Hide Filters' : 'Filters', style: const TextStyle(fontSize: 12)),
                      onPressed: () => setState(() => _showMaintFilters = !_showMaintFilters),
                    );
                    final cp = Provider.of<CompanyProvider>(context, listen: false);
                    final canCreateMaint = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'create') || cp.hasPermission('assets', 'manage'));
                    final logMaintBtn = canCreateMaint
                        ? ElevatedButton.icon(
                            key: const Key('maint_top_add_btn'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('Log Maintenance', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            onPressed: () => _showCreateMaintenanceDialog(preselectedAssetId: _maintSelectedAssetId),
                          )
                        : const SizedBox.shrink();
                    if (barBox.maxWidth < 560) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          searchBox,
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              filterBtn,
                              if (hasMaintFilters) ...[
                                const SizedBox(width: 6),
                                TextButton(
                                  onPressed: () {
                                    _maintSearchCtrl.clear();
                                    setState(() {
                                      _maintSelectedAssetId = null;
                                      _maintSelectedTypeId = null;
                                      _maintStatusFilter = 'All';
                                      _maintPaymentStatusFilter = 'All';
                                      _maintFromDate = null;
                                      _maintToDate = null;
                                    });
                                    _loadAllData();
                                  },
                                  child: const Text('Reset', style: TextStyle(color: Colors.red, fontSize: 12)),
                                ),
                              ],
                              const Spacer(),
                              logMaintBtn,
                            ],
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: searchBox),
                        const SizedBox(width: 8),
                        filterBtn,
                        if (hasMaintFilters) ...[
                          const SizedBox(width: 4),
                          TextButton(
                            onPressed: () {
                              _maintSearchCtrl.clear();
                              setState(() {
                                _maintSelectedAssetId = null;
                                _maintSelectedTypeId = null;
                                _maintStatusFilter = 'All';
                                _maintPaymentStatusFilter = 'All';
                                _maintFromDate = null;
                                _maintToDate = null;
                              });
                              _loadAllData();
                            },
                            child: const Text('Reset', style: TextStyle(color: Colors.red, fontSize: 12)),
                          ),
                        ],
                        const SizedBox(width: 8),
                        logMaintBtn,
                      ],
                    );
                  },
                ),
                if (_showMaintFilters) ...[
                  const SizedBox(height: 8),
                  LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 600;
                    final categoryDropdown = DropdownButtonFormField<int?>(
                      key: const Key('maint_category_filter'),
                      initialValue: _maintSelectedTypeId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Category', isDense: true, border: OutlineInputBorder()),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('All Categories')),
                        ..._assetTypes.map((t) => DropdownMenuItem<int?>(
                              value: t['id'] as int,
                              child: Text((t['name'] ?? '').toString(), overflow: TextOverflow.ellipsis),
                            )),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _maintSelectedTypeId = v;
                          _maintSelectedAssetId = null;
                        });
                        _loadAllData();
                      },
                    );
                    final filteredAssetsForMaint = _maintSelectedTypeId == null
                        ? _assets
                        : _assets.where((a) => a['asset_type_id'] == _maintSelectedTypeId).toList();
                    final assetDropdown = DropdownButtonFormField<int?>(
                      key: const Key('maint_asset_filter'),
                      initialValue: filteredAssetsForMaint.any((a) => a['id'] == _maintSelectedAssetId) ? _maintSelectedAssetId : null,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Filter Asset', isDense: true, border: OutlineInputBorder()),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('All Assets')),
                        ...filteredAssetsForMaint.map((a) => DropdownMenuItem<int?>(
                              value: a['id'] as int,
                              child: Text('${a['name']} (${a['asset_code']})', overflow: TextOverflow.ellipsis),
                            )),
                      ],
                      onChanged: (v) {
                        setState(() => _maintSelectedAssetId = v);
                        _loadAllData();
                      },
                    );
                    final statusDropdown = DropdownButtonFormField<String>(
                      key: const Key('maint_status_filter'),
                      initialValue: _maintStatusFilter,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Status', isDense: true, border: OutlineInputBorder()),
                      items: ['All', 'Scheduled', 'In Progress', 'Completed', 'Cancelled']
                          .map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (v) {
                        setState(() => _maintStatusFilter = v ?? 'All');
                        _loadAllData();
                      },
                    );
                    final fromDatePicker = InkWell(
                      key: const Key('maint_from_date_filter'),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _maintFromDate ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: _maintToDate ?? DateTime(2100),
                        );
                        if (picked != null && mounted) {
                          setState(() => _maintFromDate = picked);
                          _loadAllData();
                        }
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'From Date',
                          isDense: true,
                          border: const OutlineInputBorder(),
                          suffixIcon: _maintFromDate != null
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 16),
                                  onPressed: () {
                                    setState(() => _maintFromDate = null);
                                    _loadAllData();
                                  },
                                )
                              : const Icon(Icons.calendar_today, size: 16),
                        ),
                        child: Text(
                          _maintFromDate != null ? FormatService.formatDate(_maintFromDate!) : 'Any',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: _maintFromDate != null
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );
                    final toDatePicker = InkWell(
                      key: const Key('maint_to_date_filter'),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _maintToDate ?? (_maintFromDate ?? DateTime.now()),
                          firstDate: _maintFromDate ?? DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && mounted) {
                          setState(() => _maintToDate = picked);
                          _loadAllData();
                        }
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'To Date',
                          isDense: true,
                          border: const OutlineInputBorder(),
                          suffixIcon: _maintToDate != null
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 16),
                                  onPressed: () {
                                    setState(() => _maintToDate = null);
                                    _loadAllData();
                                  },
                                )
                              : const Icon(Icons.calendar_today, size: 16),
                        ),
                        child: Text(
                          _maintToDate != null ? FormatService.formatDate(_maintToDate!) : 'Any',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: _maintToDate != null
                                ? Theme.of(context).colorScheme.onSurface
                                : Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    );

                    if (isNarrow) {
                      return Column(
                        children: [
                          categoryDropdown,
                          const SizedBox(height: 8),
                          assetDropdown,
                          const SizedBox(height: 8),
                          statusDropdown,
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: fromDatePicker),
                              const SizedBox(width: 8),
                              Expanded(child: toDatePicker),
                            ],
                          ),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: categoryDropdown),
                            const SizedBox(width: 8),
                            Expanded(child: assetDropdown),
                            const SizedBox(width: 8),
                            Expanded(child: statusDropdown),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: fromDatePicker),
                            const SizedBox(width: 8),
                            Expanded(child: toDatePicker),
                          ],
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text('Payment: ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black54)),
                      const SizedBox(width: 4),
                      ...['All', 'UNPAID', 'PARTIALLY PAID', 'FULLY PAID'].map((pStatus) {
                        final isSelected = _maintPaymentStatusFilter == pStatus;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            label: Text(pStatus, style: TextStyle(fontSize: 11, fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
                            selected: isSelected,
                            onSelected: (sel) {
                              setState(() => _maintPaymentStatusFilter = pStatus);
                              _loadAllData();
                            },
                            visualDensity: VisualDensity.compact,
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                ],
              ],
            ),
          ),

          // Maintenance Work Orders List
          Expanded(
            child: _maintenanceRecords.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.build_circle_outlined, size: 64, color: Colors.grey.shade400),
                          const SizedBox(height: 12),
                          const Text(
                            'No maintenance records found',
                            style: TextStyle(fontSize: 16, color: Colors.grey),
                            textAlign: TextAlign.center,
                          ),
                          if (hasMaintFilters) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.filter_alt_off, size: 16),
                              label: const Text('Clear Maintenance Filters'),
                              onPressed: () {
                                _maintSearchCtrl.clear();
                                setState(() {
                                  _maintSelectedAssetId = null;
                                  _maintSelectedTypeId = null;
                                  _maintStatusFilter = 'All';
                                  _maintPaymentStatusFilter = 'All';
                                  _maintFromDate = null;
                                  _maintToDate = null;
                                });
                                _loadAllData();
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadAllData,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                      itemCount: _maintenanceRecords.length,
                      itemBuilder: (ctx, idx) {
                        final maint = _maintenanceRecords[idx];
                        final status = maint['status'] ?? 'Scheduled';
                        Color statusColor = Colors.purple;
                        if (status == 'In Progress') statusColor = Colors.orange;
                        if (status == 'Completed') statusColor = Colors.green;
                        if (status == 'Cancelled') statusColor = Colors.red;

                        final docCount = (maint['documents_count'] as num?)?.toInt() ?? 0;

                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          elevation: 1,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _showMaintenanceDetailDialog(maint),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: Colors.teal.shade50,
                                        child: Icon(Icons.build, color: Colors.teal.shade700, size: 20),
                                      ),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(minWidth: 140, maxWidth: 280),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(maint['maintenance_code'] ?? 'MNT', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                            Text(
                                              '${maint['asset_name']} (${maint['asset_code']})'
                                              '${(maint['asset_category_name'] ?? '').toString().isNotEmpty ? ' • ${maint['asset_category_name']}' : ''}',
                                              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
                                        child: Text(status, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 11)),
                                      ),
                                      _buildPaymentStatusBadge(maint['payment_status']),
                                      Builder(builder: (actCtx) {
                                        final cp = Provider.of<CompanyProvider>(actCtx, listen: false);
                                        final canPay = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'pay') || cp.hasPermission('assets', 'manage'));
                                        final canEdit = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'edit') || cp.hasPermission('assets', 'manage'));
                                        final canDel = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'delete') || cp.hasPermission('assets', 'manage'));
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (canPay)
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                                icon: const Icon(Icons.payments_outlined, color: Colors.indigo, size: 18),
                                                tooltip: 'Record Payment Voucher',
                                                onPressed: () => _showPaymentDialog(maint),
                                              ),
                                            if (canEdit)
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                                icon: const Icon(Icons.edit_outlined, color: Colors.teal, size: 18),
                                                tooltip: 'Edit Maintenance',
                                                onPressed: () => _showEditMaintenanceDialog(maint),
                                              ),
                                            if (canDel)
                                              IconButton(
                                                key: Key('maint_delete_${maint['id']}'),
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                                                tooltip: 'Delete Maintenance Record',
                                                onPressed: () => _confirmDeleteMaintenance(maint),
                                              ),
                                          ],
                                        );
                                      }),
                                    ],
                                  ),
                                  const Divider(height: 16),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    children: [
                                      if (maint['maintenance_date'] != null)
                                        Text(
                                          'Date: ${FormatService.formatDate(maint['maintenance_date'])}',
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                                        ),
                                      if (maint['service_center'] != null)
                                        Text('Workshop: ${maint['service_center']}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                                      if (maint['total_cost'] != null)
                                        Text('Cost: ${_currencyFormat.format(maint['total_cost'])}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                                      if (maint['total_paid'] != null)
                                        Text('Paid: ${_currencyFormat.format(maint['total_paid'])}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.green.shade800)),
                                      if (maint['total_outstanding'] != null)
                                        Text('Due: ${_currencyFormat.format(maint['total_outstanding'])}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: ((maint['total_outstanding'] as num?)?.toDouble() ?? 0.0) > 0 ? Colors.red.shade800 : Colors.grey.shade600)),
                                      if (docCount > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                          decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(4)),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.attach_file, size: 12, color: Colors.blue),
                                              const SizedBox(width: 2),
                                              Text('$docCount docs', style: TextStyle(fontSize: 10, color: Colors.blue.shade900, fontWeight: FontWeight.bold)),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                  RemarkDisplayWidget(remarks: maint['notes'], dense: true),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
      floatingActionButton: Builder(builder: (fabCtx) {
        final cp = Provider.of<CompanyProvider>(fabCtx);
        final canCreateMaint = !cp.isReadOnly && (cp.hasSuperAdminAuthority || cp.isCompanyAdmin || cp.hasPermission('assets.maintenance', 'create') || cp.hasPermission('assets', 'manage'));
        if (!canCreateMaint) return const SizedBox.shrink();
        return FloatingActionButton.extended(
          backgroundColor: Colors.teal.shade700,
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add),
          label: const Text('Log Maintenance'),
          onPressed: () => _showCreateMaintenanceDialog(preselectedAssetId: _maintSelectedAssetId),
        );
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. OVERVIEW TAB
  // ---------------------------------------------------------------------------
  Widget _buildOverviewTab() {
    final activeCount = _assets.where((a) => a['status'] == 'Active').length;
    final inMaintCount = _assets.where((a) => a['status'] == 'Under Maintenance' || a['status'] == 'Breakdown').length;
    final totalValuation = _assets.fold<double>(0.0, (sum, a) => sum + ((a['purchase_cost'] as num?)?.toDouble() ?? 0.0));

    final upcomingMaint = _maintenanceRecords.where((m) => m['status'] == 'Scheduled').length;
    final inProgressMaint = _maintenanceRecords.where((m) => m['status'] == 'In Progress').length;
    final completedMaint = _maintenanceRecords.where((m) => m['status'] == 'Completed').length;
    final totalMaintSpend = _maintenanceRecords.fold<double>(0.0, (sum, m) => sum + ((m['total_cost'] as num?)?.toDouble() ?? 0.0));

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Row 1: Asset Core KPIs (Responsive 2x2 grid)
          LayoutBuilder(
            builder: (context, constraints) {
              final isSmall = constraints.maxWidth < 450;
              if (isSmall) {
                return Column(
                  children: [
                    _buildMetricCard('Total Assets', _assets.length.toString(), Icons.inventory_2, Colors.blue),
                    const SizedBox(height: 8),
                    _buildMetricCard('Active In-Service', activeCount.toString(), Icons.check_circle, Colors.green),
                    const SizedBox(height: 8),
                    _buildMetricCard('In Maintenance', inMaintCount.toString(), Icons.build, Colors.orange),
                    const SizedBox(height: 8),
                    _buildMetricCard('Total Valuation', _currencyFormat.format(totalValuation), Icons.account_balance_wallet, Colors.teal),
                  ],
                );
              }
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: _buildMetricCard('Total Assets', _assets.length.toString(), Icons.inventory_2, Colors.blue)),
                      const SizedBox(width: 12),
                      Expanded(child: _buildMetricCard('Active In-Service', activeCount.toString(), Icons.check_circle, Colors.green)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: _buildMetricCard('In Maintenance', inMaintCount.toString(), Icons.build, Colors.orange)),
                      const SizedBox(width: 12),
                      Expanded(child: _buildMetricCard('Total Valuation', _currencyFormat.format(totalValuation), Icons.account_balance_wallet, Colors.teal)),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),

          // Row 2: Maintenance Work Order KPIs
          const Text('Maintenance Activities & Performance', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 500;
              if (isNarrow) {
                return Column(
                  children: [
                    _buildMetricCard('Scheduled', upcomingMaint.toString(), Icons.schedule, Colors.purple),
                    const SizedBox(height: 8),
                    _buildMetricCard('In Progress', inProgressMaint.toString(), Icons.handyman, Colors.amber.shade800),
                    const SizedBox(height: 8),
                    _buildMetricCard('Completed', completedMaint.toString(), Icons.verified, Colors.green),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: _buildMetricCard('Scheduled', upcomingMaint.toString(), Icons.schedule, Colors.purple)),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMetricCard('In Progress', inProgressMaint.toString(), Icons.handyman, Colors.amber.shade800)),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMetricCard('Completed', completedMaint.toString(), Icons.verified, Colors.green)),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _buildMetricCard('Total Maintenance Spend', _currencyFormat.format(totalMaintSpend), Icons.payments, Colors.indigo),
          if (((_expiryData?['items'] as List?) ?? []).isNotEmpty) ...[
            const SizedBox(height: 20),
            ExpiryNotificationsPanel(
              expiryData: _expiryData,
              isLoading: _isLoading,
              onRefresh: _loadAllData,
              onAssetUpdated: _loadAllData,
            ),
          ],
          const SizedBox(height: 24),

          // Row 3: Category Distribution
          const Text('Registered Category Distribution', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 12),
          if (_assetTypes.isEmpty)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No categories configured. Define categories under Settings & Config.', style: TextStyle(color: Colors.grey))),
              ),
            )
          else
            ..._assetTypes.map((type) {
              final typeId = type['id'] as int;
              final count = _assets.where((a) => a['asset_type_id'] == typeId).length;
              final isMaintEnabled = type['is_maintenance_enabled'] == true || type['is_maintenance_enabled'] == 1;

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(_getCategoryIcon(type['icon']), color: Colors.teal.shade700),
                  ),
                  title: Text(type['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    'Group: ${type['category']} • V${type['current_version'] ?? 1} • ${isMaintEnabled ? "Maintenance Enabled" : "Maintenance Disabled"}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.teal.shade50, borderRadius: BorderRadius.circular(12)),
                    child: Text('$count Assets', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                  ),
                ),
              );
            }),
          const SizedBox(height: 24),

          // Row 4: Upcoming Service & Statutory Reminders
          const Text('Upcoming Service & Statutory Reminders', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 12),
          if (_reminders.isEmpty)
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              child: const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('All maintenance & statutory compliance up to date!', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold))),
              ),
            )
          else
            ..._reminders.map((rem) {
              final days = (rem['days_remaining'] as num?)?.toInt() ?? 0;
              final isOverdue = days < 0;
              final dateStr = rem['due_date'] != null ? FormatService.formatDate(rem['due_date']) : '';

              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isOverdue ? Colors.red.shade50 : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isOverdue ? Colors.red.shade200 : Colors.grey.shade300),
                ),
                child: Row(
                  children: [
                    Icon(
                      isOverdue ? Icons.warning_amber_rounded : Icons.alarm,
                      color: isOverdue ? Colors.red : Colors.green,
                      size: 28,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${rem['asset_code']} - ${rem['asset_name']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text('Due Date: $dateStr • ${rem['service_center'] ?? "In-house"}', style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: isOverdue ? Colors.red : Colors.green,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isOverdue ? '${-days}d Overdue' : 'in ${days}d',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildMetricCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey.shade700)),
              Icon(icon, color: color, size: 22),
            ],
          ),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}
