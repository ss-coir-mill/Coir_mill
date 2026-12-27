import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/format_service.dart';
import '../../widgets/custom_scaffold.dart';

class AuditLogScreen extends StatefulWidget {
  final int initialTabIndex;
  final ApiService? apiService;

  const AuditLogScreen({
    super.key,
    this.initialTabIndex = 0,
    this.apiService,
  });

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> with SingleTickerProviderStateMixin {
  late final ApiService _api;
  late final TabController _tabController;

  // ── Activity History State ────────────────────────────────────────────────
  bool _isLoadingLogs = true;
  String? _logsError;
  List<Map<String, dynamic>> _logs = [];
  int _logsTotal = 0;
  int _logsPage = 0;
  static const int _pageSize = 50;

  bool _showLogFilters = false;
  String _selectedAction = 'ALL';
  String _selectedModule = 'ALL';
  String _selectedEntityType = 'ALL';
  int? _selectedActorId;
  DateTime? _logFromDate;
  DateTime? _logToDate;
  final TextEditingController _logSearchCtrl = TextEditingController();
  final TextEditingController _logRecordIdCtrl = TextEditingController();

  List<String> _actionOptions = ['ALL', 'CREATE', 'UPDATE', 'DELETE', 'RESTORE', 'COMPENSATING_REVERSAL', 'VERIFY'];
  List<String> _moduleOptions = ['ALL'];
  List<String> _entityTypeOptions = ['ALL'];
  List<Map<String, dynamic>> _actorOptions = [];
  bool _isExportingCsv = false;

  // ── Safe Recycle Bin State ────────────────────────────────────────────────
  bool _isLoadingBin = true;
  String? _binError;
  List<Map<String, dynamic>> _binItems = [];
  int _binTotal = 0;
  int _binPage = 0;
  bool _showBinFilters = false;
  String _binStatus = 'BINNED';
  String _binModule = 'ALL';
  final TextEditingController _binSearchCtrl = TextEditingController();
  final Set<int> _selectedBinIds = {};
  bool _isProcessingBinAction = false;

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadAuditLogs();
    _loadRecycleBin();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _logSearchCtrl.dispose();
    _logRecordIdCtrl.dispose();
    _binSearchCtrl.dispose();
    super.dispose();
  }

  String _formatDateTime(dynamic raw) {
    if (raw == null) return '-';
    final s = raw.toString().trim();
    if (s.isEmpty) return '-';
    try {
      final dt = DateTime.parse(s).toLocal();
      return '${FormatService.formatDate(dt)} ${DateFormat('hh:mm a').format(dt)}';
    } catch (_) {
      return s;
    }
  }

  Future<void> _loadAuditLogs({int? page}) async {
    if (page != null) _logsPage = page;
    setState(() {
      _isLoadingLogs = true;
      _logsError = null;
    });

    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final resp = await _api.fetchPaginatedAuditLogs(
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
        userId: _selectedActorId,
        action: _selectedAction == 'ALL' ? null : _selectedAction,
        module: _selectedModule == 'ALL' ? null : _selectedModule,
        entityType: _selectedEntityType == 'ALL' ? null : _selectedEntityType,
        entityId: _logRecordIdCtrl.text.trim().isNotEmpty ? _logRecordIdCtrl.text.trim() : null,
        dateFrom: _logFromDate != null ? DateFormat('yyyy-MM-dd').format(_logFromDate!) : null,
        dateTo: _logToDate != null ? DateFormat('yyyy-MM-dd').format(_logToDate!) : null,
        search: _logSearchCtrl.text.trim().isNotEmpty ? _logSearchCtrl.text.trim() : null,
        limit: _pageSize,
        offset: _logsPage * _pageSize,
      );

      final rawItems = (resp['items'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
      final opts = resp['filter_options'] is Map ? Map<String, dynamic>.from(resp['filter_options'] as Map) : {};
      final actions = ((opts['actions'] as List?) ?? []).map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      final modules = ((opts['modules'] as List?) ?? []).map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      final entTypes = ((opts['entity_types'] as List?) ?? []).map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      final actors = ((opts['actors'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

      if (!mounted) return;
      setState(() {
        _logs = rawItems;
        _logsTotal = (resp['total'] as num?)?.toInt() ?? rawItems.length;
        if (actions.isNotEmpty) _actionOptions = ['ALL', ...actions.where((a) => a != 'ALL')];
        if (modules.isNotEmpty) _moduleOptions = ['ALL', ...modules.where((m) => m != 'ALL')];
        if (entTypes.isNotEmpty) _entityTypeOptions = ['ALL', ...entTypes.where((t) => t != 'ALL')];
        if (actors.isNotEmpty) _actorOptions = actors;
        _isLoadingLogs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logsError = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _isLoadingLogs = false;
      });
    }
  }

  Future<void> _loadRecycleBin({int? page}) async {
    if (page != null) _binPage = page;
    setState(() {
      _isLoadingBin = true;
      _binError = null;
    });

    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final resp = await _api.fetchRecycleBinItems(
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
        status: _binStatus,
        module: _binModule == 'ALL' ? null : _binModule,
        search: _binSearchCtrl.text.trim().isNotEmpty ? _binSearchCtrl.text.trim() : null,
        limit: _pageSize,
        offset: _binPage * _pageSize,
      );
      final rawItems = (resp['items'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
      if (!mounted) return;
      setState(() {
        _binItems = rawItems;
        _binTotal = (resp['total'] as num?)?.toInt() ?? rawItems.length;
        _selectedBinIds.removeWhere((id) => !_binItems.any((b) => b['id'] == id));
        _isLoadingBin = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _binError = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _isLoadingBin = false;
      });
    }
  }

  Color _actionColor(String action) {
    final a = action.toUpperCase();
    if (a.contains('CREATE') || a.contains('ADD') || a.contains('RESTORE')) return Colors.green.shade700;
    if (a.contains('DELETE') || a.contains('REMOVE') || a.contains('PURGE')) return Colors.red.shade700;
    if (a.contains('REVERS')) return Colors.deepOrange.shade700;
    if (a.contains('VERIFY') || a.contains('APPROV')) return Colors.teal.shade700;
    if (a.contains('UPDATE') || a.contains('EDIT')) return Colors.blue.shade700;
    if (a.contains('ROLE') || a.contains('PERMISSION')) return Colors.purple.shade700;
    return Colors.blueGrey.shade700;
  }

  Widget _buildUserAvatar(String? picPath, String actorName, {double radius = 19}) {
    final cleanName = actorName.trim();
    final initial = cleanName.isNotEmpty ? cleanName[0].toUpperCase() : 'S';
    final hasPic = picPath != null && picPath.trim().isNotEmpty;
    return CircleAvatar(
      radius: radius,
      backgroundColor: Colors.teal.shade50,
      backgroundImage: hasPic ? NetworkImage(_api.resolveMediaUrl(picPath)) : null,
      onBackgroundImageError: hasPic ? (_, _) {} : null,
      child: hasPic
          ? null
          : Text(
              initial,
              style: TextStyle(
                color: Colors.teal.shade800,
                fontWeight: FontWeight.bold,
                fontSize: radius * 0.78,
              ),
            ),
    );
  }

  Future<void> _handleExportCsv() async {
    setState(() => _isExportingCsv = true);
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final csv = await _api.exportAuditLogsCsv(
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
        userId: _selectedActorId,
        action: _selectedAction == 'ALL' ? null : _selectedAction,
        module: _selectedModule == 'ALL' ? null : _selectedModule,
        entityType: _selectedEntityType == 'ALL' ? null : _selectedEntityType,
        dateFrom: _logFromDate != null ? DateFormat('yyyy-MM-dd').format(_logFromDate!) : null,
        dateTo: _logToDate != null ? DateFormat('yyyy-MM-dd').format(_logToDate!) : null,
        search: _logSearchCtrl.text.trim().isNotEmpty ? _logSearchCtrl.text.trim() : null,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      await Clipboard.setData(ClipboardData(text: csv));
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Activity History CSV (${csv.split('\n').length - 1} rows) copied to clipboard.'),
          backgroundColor: Colors.teal,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingCsv = false);
    }
  }

  Future<void> _confirmReverseActivity(Map<String, dynamic> log) async {
    final reasonCtrl = TextEditingController(text: 'Correction via Activity History');
    final entityType = (log['entity_type'] ?? '').toString();
    final rawEid = int.tryParse(log['entity_id']?.toString() ?? '');
    if (rawEid == null) return;
    final label = (log['entity_label'] ?? '${log['entity_name']} #$rawEid').toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Compensating Reversal?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A compensating reversal entry will be created for "$label" while preserving original accounting & stock history.',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reversal Reason *',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                maxLines: 2,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
            icon: const Icon(Icons.undo, size: 17),
            label: const Text('Create Reversal'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      await _api.reverseAuditRecords(
        [
          {
            'entity_type': entityType,
            'entity_id': rawEid,
            'reason': reasonCtrl.text.trim().isEmpty ? 'Authorized reversal' : reasonCtrl.text.trim(),
          }
        ],
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Compensating reversal created cleanly!'),
          backgroundColor: Colors.teal,
        ),
      );
      _loadAuditLogs();
      _loadRecycleBin();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reversal failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showActivityDetailDialog(Map<String, dynamic> log) {
    final actorName = (log['actor_name'] ?? log['username'] ?? 'System').toString();
    final actorUsername = (log['username'] ?? '').toString();
    final actionLabel = (log['action_label'] ?? log['action'] ?? 'Updated').toString();
    final actionCode = (log['action'] ?? '').toString();
    final module = (log['module'] ?? 'General').toString();
    final entityName = (log['entity_name'] ?? log['entity_type'] ?? 'Record').toString();
    final entityLabel = (log['entity_label'] ?? entityName).toString();
    final entityId = (log['entity_id'] ?? '').toString();
    final companyName = (log['company_name'] ?? '').toString();
    final summary = (log['summary'] ?? '$actionLabel $entityLabel').toString();
    final changes = (log['changes'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
    final beforeMap = log['before_data'] is Map ? Map<String, dynamic>.from(log['before_data'] as Map) : null;
    final afterMap = log['after_data'] is Map ? Map<String, dynamic>.from(log['after_data'] as Map) : null;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            _buildUserAvatar(log['actor_profile_pic']?.toString(), actorName, radius: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$actionLabel • $entityName',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'By $actorName${actorUsername.isNotEmpty && actorUsername != actorName ? ' (@$actorUsername)' : ''}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 600,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _actionColor(actionCode).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _actionColor(actionCode).withValues(alpha: 0.25)),
                  ),
                  child: Text(
                    summary,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    Text('Module: $module', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                    Text('Record: $entityLabel', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                    if (entityId.isNotEmpty)
                      Text('Record ID: #$entityId', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                    if (companyName.isNotEmpty)
                      Text('Company: $companyName', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                    Text('When: ${_formatDateTime(log['created_at'])}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
                  ],
                ),
                const SizedBox(height: 14),
                if (changes.isNotEmpty) ...[
                  const Text('What Changed:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  const SizedBox(height: 8),
                  ...changes.map((c) {
                    final field = (c['field'] ?? c['field_key'] ?? '').toString();
                    final beforeVal = c['before']?.toString();
                    final afterVal = c['after']?.toString();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(field, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              if (beforeVal != null && beforeVal.isNotEmpty)
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.red.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Before: $beforeVal',
                                      style: TextStyle(fontSize: 12, color: Colors.red.shade900),
                                    ),
                                  ),
                                ),
                              if (beforeVal != null && beforeVal.isNotEmpty && afterVal != null && afterVal.isNotEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 6),
                                  child: Icon(Icons.arrow_forward, size: 15, color: Colors.grey),
                                ),
                              if (afterVal != null && afterVal.isNotEmpty)
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'After: $afterVal',
                                      style: TextStyle(fontSize: 12, color: Colors.green.shade900),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                ] else ...[
                  if (beforeMap != null && beforeMap.isNotEmpty) ...[
                    const Text('Previous Values:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    _buildKeyValueWrap(beforeMap),
                    const SizedBox(height: 10),
                  ],
                  if (afterMap != null && afterMap.isNotEmpty) ...[
                    const Text('Recorded Values:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    _buildKeyValueWrap(afterMap),
                  ],
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildKeyValueWrap(Map<String, dynamic> map) {
    final entries = map.entries
        .where((e) => e.value != null && e.value.toString().trim().isNotEmpty)
        .take(18)
        .toList();
    if (entries.isEmpty) {
      return const Text('No additional details recorded.', style: TextStyle(fontSize: 12, color: Colors.grey));
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: entries.map((e) {
        final keyLabel = e.key
            .replaceAll('_', ' ')
            .split(' ')
            .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.blueGrey.shade50,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.blueGrey.shade200),
          ),
          child: Text(
            '$keyLabel: ${e.value}',
            style: const TextStyle(fontSize: 11.5),
          ),
        );
      }).toList(),
    );
  }

  Future<void> _restoreSingleBinItem(Map<String, dynamic> item) async {
    final id = item['id'];
    if (id is! int) return;
    final label = (item['entity_label'] ?? item['entity_name'] ?? 'Record').toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Record?'),
        content: Text('Restore "$label" with its original ID and relationships?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.restore, size: 17),
            label: const Text('Restore'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _isProcessingBinAction = true);
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      await _api.restoreRecycleBinItem(id, companyId: cp.isSuperAdmin ? null : cp.currentCompanyId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"$label" restored successfully.'), backgroundColor: Colors.teal),
      );
      _selectedBinIds.remove(id);
      await Future.wait([_loadRecycleBin(), _loadAuditLogs()]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessingBinAction = false);
    }
  }

  Future<void> _bulkRestoreSelected() async {
    if (_selectedBinIds.isEmpty) return;
    if (_selectedBinIds.length > 50) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select up to 50 records at a time.'), backgroundColor: Colors.orange),
      );
      return;
    }
    final ids = _selectedBinIds.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Restore ${ids.length} Selected Record(s)?'),
        content: Text(
          'This will safely restore the ${ids.length} selected item(s) with their original relationships and create audit log entries.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            icon: const Icon(Icons.restore_from_trash, size: 17),
            label: Text('Restore ${ids.length}'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _isProcessingBinAction = true);
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final res = await _api.bulkRestoreRecycleBinItems(
        ids,
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
      );
      if (!mounted) return;
      final cnt = res['restored_count'] ?? ids.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restored $cnt record(s) cleanly.'), backgroundColor: Colors.teal),
      );
      _selectedBinIds.clear();
      await Future.wait([_loadRecycleBin(), _loadAuditLogs()]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk restore failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessingBinAction = false);
    }
  }

  Future<void> _purgeSelectedSnapshots() async {
    if (_selectedBinIds.isEmpty) return;
    final ids = _selectedBinIds.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Permanently Purge Selected Snapshots?'),
        content: Text(
          'Remove ${ids.length} selected snapshot(s) from Recycle Bin permanently? '
          'Original accounting history and audit logs will remain preserved.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Purge Snapshots'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _isProcessingBinAction = true);
    try {
      await _api.purgeRecycleBinItems(ids);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Purged ${ids.length} snapshot(s).'), backgroundColor: Colors.blueGrey),
      );
      _selectedBinIds.clear();
      await Future.wait([_loadRecycleBin(), _loadAuditLogs()]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Purge failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessingBinAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final canExport = cp.isSuperAdmin || cp.hasPermission('system.audit', 'export');

    return CustomScaffold(
      title: 'Activity History & Recycle Bin',
      actions: [
        if (_tabController.index == 0 && canExport)
          IconButton(
            icon: _isExportingCsv
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.download_outlined),
            tooltip: 'Export Activity History CSV',
            onPressed: _isExportingCsv ? null : _handleExportCsv,
          ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh',
          onPressed: _tabController.index == 0 ? () => _loadAuditLogs() : () => _loadRecycleBin(),
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(44),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.amberAccent,
            indicatorWeight: 3,
            tabs: [
              const Tab(
                height: 42,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.history_edu, size: 17),
                    SizedBox(width: 6),
                    Text('Activity History'),
                  ],
                ),
              ),
              Tab(
                height: 42,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.restore_from_trash_outlined, size: 17),
                    const SizedBox(width: 6),
                    Text('Safe Recycle Bin${_binTotal > 0 ? ' ($_binTotal)' : ''}'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildActivityHistoryTab(cp),
          _buildRecycleBinTab(cp),
        ],
      ),
    );
  }

  Widget _buildActivityHistoryTab(CompanyProvider cp) {
    final canReverse = cp.isSuperAdmin ||
        cp.hasPermission('system.recycle_bin', 'reverse') ||
        cp.hasPermission('system.recycle_bin', 'restore');
    final hasActiveFilters = _selectedAction != 'ALL' ||
        _selectedModule != 'ALL' ||
        _selectedEntityType != 'ALL' ||
        _selectedActorId != null ||
        _logFromDate != null ||
        _logToDate != null ||
        _logRecordIdCtrl.text.trim().isNotEmpty ||
        _logSearchCtrl.text.trim().isNotEmpty;

    final totalPages = (_logsTotal / _pageSize).ceil().clamp(1, 9999);

    return Column(
      children: [
        // Compact Search & Collapsible Filters Bar
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            border: Border(bottom: BorderSide(color: Colors.grey.shade300, width: 0.6)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('audit_search_field'),
                      controller: _logSearchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search user, record, action or summary...',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: _logSearchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _logSearchCtrl.clear();
                                  _loadAuditLogs(page: 0);
                                },
                              )
                            : null,
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      ),
                      onSubmitted: (_) => _loadAuditLogs(page: 0),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('audit_toggle_filters_btn'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: _showLogFilters || hasActiveFilters ? Colors.teal.shade50 : null,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    icon: Icon(_showLogFilters ? Icons.filter_list_off : Icons.filter_list, size: 17),
                    label: Text(_showLogFilters ? 'Hide' : 'Filters', style: const TextStyle(fontSize: 12)),
                    onPressed: () => setState(() => _showLogFilters = !_showLogFilters),
                  ),
                  if (hasActiveFilters) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.clear_all, color: Colors.red),
                      tooltip: 'Reset Filters',
                      onPressed: () {
                        _logSearchCtrl.clear();
                        _logRecordIdCtrl.clear();
                        setState(() {
                          _selectedAction = 'ALL';
                          _selectedModule = 'ALL';
                          _selectedEntityType = 'ALL';
                          _selectedActorId = null;
                          _logFromDate = null;
                          _logToDate = null;
                        });
                        _loadAuditLogs(page: 0);
                      },
                    ),
                  ],
                ],
              ),
              if (_showLogFilters) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 175,
                      child: DropdownButtonFormField<String>(
                        value: _moduleOptions.contains(_selectedModule) ? _selectedModule : 'ALL',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Module', isDense: true, border: OutlineInputBorder()),
                        items: _moduleOptions
                            .map((m) => DropdownMenuItem(value: m, child: Text(m == 'ALL' ? 'All Modules' : m, overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _selectedModule = v);
                            _loadAuditLogs(page: 0);
                          }
                        },
                      ),
                    ),
                    SizedBox(
                      width: 165,
                      child: DropdownButtonFormField<String>(
                        value: _actionOptions.contains(_selectedAction) ? _selectedAction : 'ALL',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Action', isDense: true, border: OutlineInputBorder()),
                        items: _actionOptions
                            .map((a) => DropdownMenuItem(
                                  value: a,
                                  child: Text(a == 'ALL' ? 'All Actions' : a.replaceAll('_', ' '), overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _selectedAction = v);
                            _loadAuditLogs(page: 0);
                          }
                        },
                      ),
                    ),
                    SizedBox(
                      width: 175,
                      child: DropdownButtonFormField<String>(
                        value: _entityTypeOptions.contains(_selectedEntityType) ? _selectedEntityType : 'ALL',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Record Type', isDense: true, border: OutlineInputBorder()),
                        items: _entityTypeOptions
                            .map((e) => DropdownMenuItem(
                                  value: e,
                                  child: Text(e == 'ALL' ? 'All Types' : e.replaceAll('_', ' '), overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _selectedEntityType = v);
                            _loadAuditLogs(page: 0);
                          }
                        },
                      ),
                    ),
                    if (_actorOptions.isNotEmpty)
                      SizedBox(
                        width: 175,
                        child: DropdownButtonFormField<int?>(
                          value: _actorOptions.any((a) => a['user_id'] == _selectedActorId) ? _selectedActorId : null,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'User', isDense: true, border: OutlineInputBorder()),
                          items: [
                            const DropdownMenuItem<int?>(value: null, child: Text('All Users')),
                            ..._actorOptions.map((a) => DropdownMenuItem<int?>(
                                  value: a['user_id'] as int?,
                                  child: Text((a['name'] ?? a['username'] ?? 'User').toString(), overflow: TextOverflow.ellipsis),
                                )),
                          ],
                          onChanged: (v) {
                            setState(() => _selectedActorId = v);
                            _loadAuditLogs(page: 0);
                          },
                        ),
                      ),
                    SizedBox(
                      width: 120,
                      child: TextField(
                        controller: _logRecordIdCtrl,
                        decoration: const InputDecoration(labelText: 'Record ID', isDense: true, border: OutlineInputBorder()),
                        onSubmitted: (_) => _loadAuditLogs(page: 0),
                      ),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.date_range, size: 16),
                      label: Text(
                        _logFromDate != null || _logToDate != null
                            ? '${_logFromDate != null ? FormatService.formatDate(_logFromDate!) : 'Start'} - ${_logToDate != null ? FormatService.formatDate(_logToDate!) : 'End'}'
                            : 'Date Range',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () async {
                        final range = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (range != null && mounted) {
                          setState(() {
                            _logFromDate = range.start;
                            _logToDate = range.end;
                          });
                          _loadAuditLogs(page: 0);
                        }
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        // Body
        Expanded(
          child: _isLoadingLogs
              ? const Center(child: CircularProgressIndicator())
              : _logsError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 42),
                            const SizedBox(height: 8),
                            Text(_logsError!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: () => _loadAuditLogs(), child: const Text('Retry')),
                          ],
                        ),
                      ),
                    )
                  : _logs.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No matching activity history found.', style: TextStyle(color: Colors.grey)),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: () => _loadAuditLogs(),
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                            itemCount: _logs.length,
                            itemBuilder: (ctx, idx) {
                              final log = _logs[idx];
                              final actorName = (log['actor_name'] ?? log['username'] ?? 'System').toString();
                              final actionLabel = (log['action_label'] ?? log['action'] ?? 'Updated').toString();
                              final actionCode = (log['action'] ?? '').toString();
                              final badgeColor = _actionColor(actionCode);
                              final module = (log['module'] ?? 'General').toString();
                              final entityName = (log['entity_name'] ?? log['entity_type'] ?? 'Record').toString();
                              final entityLabel = (log['entity_label'] ?? entityName).toString();
                              final entityId = (log['entity_id'] ?? '').toString();
                              final summary = (log['summary'] ?? '$actionLabel $entityLabel').toString();
                              final companyName = (log['company_name'] ?? '').toString();
                              final changes = (log['changes'] as List?)?.whereType<Map>().toList() ?? [];
                              final isReversible = log['is_reversible'] == true;

                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                elevation: 1,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => _showActivityDetailDialog(log),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        _buildUserAvatar(log['actor_profile_pic']?.toString(), actorName),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Wrap(
                                                      spacing: 6,
                                                      runSpacing: 4,
                                                      crossAxisAlignment: WrapCrossAlignment.center,
                                                      children: [
                                                        Text(
                                                          actorName,
                                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                                        ),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: badgeColor.withValues(alpha: 0.12),
                                                            borderRadius: BorderRadius.circular(6),
                                                            border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
                                                          ),
                                                          child: Text(
                                                            actionLabel,
                                                            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: badgeColor),
                                                          ),
                                                        ),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                          decoration: BoxDecoration(
                                                            color: Colors.blueGrey.shade50,
                                                            borderRadius: BorderRadius.circular(6),
                                                          ),
                                                          child: Text(
                                                            '$module • $entityName',
                                                            style: TextStyle(fontSize: 10.5, color: Colors.blueGrey.shade800, fontWeight: FontWeight.w500),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Text(
                                                    _formatDateTime(log['created_at']),
                                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 5),
                                              Text(
                                                summary,
                                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                                              ),
                                              const SizedBox(height: 4),
                                              Wrap(
                                                spacing: 10,
                                                runSpacing: 4,
                                                crossAxisAlignment: WrapCrossAlignment.center,
                                                children: [
                                                  Text(
                                                    'Record: $entityLabel${entityId.isNotEmpty ? ' (#$entityId)' : ''}',
                                                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                                  ),
                                                  if (companyName.isNotEmpty)
                                                    Text(
                                                      '• $companyName',
                                                      style: TextStyle(fontSize: 11.5, color: Colors.teal.shade700, fontWeight: FontWeight.w500),
                                                    ),
                                                ],
                                              ),
                                              if (changes.isNotEmpty) ...[
                                                const SizedBox(height: 6),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: changes.take(3).map((c) {
                                                    final f = (c['field'] ?? c['field_key'] ?? '').toString();
                                                    final b = c['before']?.toString();
                                                    final a = c['after']?.toString();
                                                    final text = (b != null && b.isNotEmpty && a != null && a.isNotEmpty)
                                                        ? '$f: $b -> $a'
                                                        : (a != null && a.isNotEmpty ? '$f: $a' : '$f removed ($b)');
                                                    return Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                                      decoration: BoxDecoration(
                                                        color: Colors.amber.shade50,
                                                        borderRadius: BorderRadius.circular(6),
                                                        border: Border.all(color: Colors.amber.shade200),
                                                      ),
                                                      child: Text(text, style: TextStyle(fontSize: 11, color: Colors.amber.shade900)),
                                                    );
                                                  }).toList(),
                                                ),
                                              ],
                                              if (isReversible && canReverse) ...[
                                                const SizedBox(height: 6),
                                                Align(
                                                  alignment: Alignment.centerRight,
                                                  child: OutlinedButton.icon(
                                                    style: OutlinedButton.styleFrom(
                                                      visualDensity: VisualDensity.compact,
                                                      foregroundColor: Colors.deepOrange,
                                                      side: BorderSide(color: Colors.deepOrange.shade300),
                                                    ),
                                                    icon: const Icon(Icons.undo, size: 15),
                                                    label: const Text('Compensating Reversal', style: TextStyle(fontSize: 11.5)),
                                                    onPressed: () => _confirmReverseActivity(log),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
        ),

        // Pagination footer
        if (_logsTotal > _pageSize)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              border: Border(top: BorderSide(color: Colors.grey.shade300, width: 0.5)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total: $_logsTotal entries', style: const TextStyle(fontSize: 12)),
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: _logsPage > 0 ? () => _loadAuditLogs(page: _logsPage - 1) : null,
                    ),
                    Text('Page ${_logsPage + 1} / $totalPages', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: (_logsPage + 1) < totalPages ? () => _loadAuditLogs(page: _logsPage + 1) : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildRecycleBinTab(CompanyProvider cp) {
    final canRestore = cp.isSuperAdmin || cp.hasPermission('system.recycle_bin', 'restore');
    final canPurge = cp.isSuperAdmin;
    final restorablePageIds = _binItems
        .where((b) => b['status'] == 'BINNED' && b['restore_strategy'] == 'restore_record' && b['id'] is int)
        .map((b) => b['id'] as int)
        .take(50)
        .toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            border: Border(bottom: BorderSide(color: Colors.grey.shade300, width: 0.6)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('recycle_bin_search_field'),
                      controller: _binSearchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Search deleted items, user, summary...',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: _binSearchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _binSearchCtrl.clear();
                                  _loadRecycleBin(page: 0);
                                },
                              )
                            : null,
                        isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      ),
                      onSubmitted: (_) => _loadRecycleBin(page: 0),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: _showBinFilters ? Colors.teal.shade50 : null,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    icon: Icon(_showBinFilters ? Icons.filter_list_off : Icons.filter_list, size: 17),
                    label: Text(_showBinFilters ? 'Hide' : 'Filters', style: const TextStyle(fontSize: 12)),
                    onPressed: () => setState(() => _showBinFilters = !_showBinFilters),
                  ),
                ],
              ),
              if (_showBinFilters) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 165,
                      child: DropdownButtonFormField<String>(
                        value: _binStatus,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Bin Status', isDense: true, border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(value: 'BINNED', child: Text('Deleted (Restorable)')),
                          DropdownMenuItem(value: 'RESTORED', child: Text('Restored')),
                          DropdownMenuItem(value: 'REVERSED', child: Text('Compensating Reversals')),
                          DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _binStatus = v;
                              _selectedBinIds.clear();
                            });
                            _loadRecycleBin(page: 0);
                          }
                        },
                      ),
                    ),
                    SizedBox(
                      width: 175,
                      child: DropdownButtonFormField<String>(
                        value: _moduleOptions.contains(_binModule) ? _binModule : 'ALL',
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Module', isDense: true, border: OutlineInputBorder()),
                        items: _moduleOptions
                            .map((m) => DropdownMenuItem(value: m, child: Text(m == 'ALL' ? 'All Modules' : m, overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _binModule = v);
                            _loadRecycleBin(page: 0);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        // Multi-Select Bulk Action Bar (capped at explicit selected IDs; never restore-all)
        if (_binItems.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: _selectedBinIds.isNotEmpty ? Colors.teal.shade50 : Colors.grey.shade50,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: restorablePageIds.isNotEmpty && restorablePageIds.every(_selectedBinIds.contains),
                      onChanged: restorablePageIds.isEmpty
                          ? null
                          : (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedBinIds.addAll(restorablePageIds);
                                } else {
                                  _selectedBinIds.removeAll(restorablePageIds);
                                }
                              });
                            },
                    ),
                    Text(
                      _selectedBinIds.isEmpty
                          ? 'Select items for bulk restore (max 50)'
                          : '${_selectedBinIds.length} selected',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                if (_selectedBinIds.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      if (canRestore)
                        ElevatedButton.icon(
                          key: const Key('recycle_bin_bulk_restore_btn'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.restore_from_trash, size: 16),
                          label: Text('Restore Selected (${_selectedBinIds.length})'),
                          onPressed: _isProcessingBinAction ? null : _bulkRestoreSelected,
                        ),
                      if (canPurge)
                        OutlinedButton.icon(
                          key: const Key('recycle_bin_purge_btn'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.red,
                            side: const BorderSide(color: Colors.red),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.delete_forever, size: 16),
                          label: const Text('Purge Snapshots'),
                          onPressed: _isProcessingBinAction ? null : _purgeSelectedSnapshots,
                        ),
                    ],
                  ),
              ],
            ),
          ),

        Expanded(
          child: _isLoadingBin
              ? const Center(child: CircularProgressIndicator())
              : _binError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 42),
                            const SizedBox(height: 8),
                            Text(_binError!, style: const TextStyle(color: Colors.red), textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: () => _loadRecycleBin(), child: const Text('Retry')),
                          ],
                        ),
                      ),
                    )
                  : _binItems.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('Recycle Bin is empty for the current filter.', style: TextStyle(color: Colors.grey)),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: () => _loadRecycleBin(),
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                            itemCount: _binItems.length,
                            itemBuilder: (ctx, idx) {
                              final item = _binItems[idx];
                              final id = item['id'] as int?;
                              final status = (item['status'] ?? 'BINNED').toString();
                              final isRestorable = status == 'BINNED' && item['restore_strategy'] == 'restore_record';
                              final isChecked = id != null && _selectedBinIds.contains(id);
                              final actorName = (item['deleted_by_name'] ?? item['deleted_by_username'] ?? 'System').toString();
                              final entityName = (item['entity_name'] ?? item['entity_type'] ?? 'Record').toString();
                              final entityLabel = (item['entity_label'] ?? entityName).toString();
                              final module = (item['module'] ?? 'General').toString();
                              final summary = (item['summary'] ?? entityLabel).toString();
                              final reversalRef = item['reversal_ref']?.toString();
                              final preview = item['snapshot_preview'] is Map
                                  ? Map<String, dynamic>.from(item['snapshot_preview'] as Map)
                                  : null;

                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                elevation: 1,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          if (id != null && (isRestorable || canPurge))
                                            Checkbox(
                                              value: isChecked,
                                              onChanged: (v) {
                                                setState(() {
                                                  if (v == true) {
                                                    if (_selectedBinIds.length < 50) _selectedBinIds.add(id);
                                                  } else {
                                                    _selectedBinIds.remove(id);
                                                  }
                                                });
                                              },
                                            ),
                                          _buildUserAvatar(item['deleted_by_profile_pic']?.toString(), actorName),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  crossAxisAlignment: WrapCrossAlignment.center,
                                                  children: [
                                                    Text(entityLabel, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: status == 'BINNED'
                                                            ? Colors.orange.shade50
                                                            : (status == 'RESTORED' ? Colors.green.shade50 : Colors.blue.shade50),
                                                        borderRadius: BorderRadius.circular(6),
                                                      ),
                                                      child: Text(
                                                        status,
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight: FontWeight.bold,
                                                          color: status == 'BINNED'
                                                              ? Colors.orange.shade900
                                                              : (status == 'RESTORED' ? Colors.green.shade900 : Colors.blue.shade900),
                                                        ),
                                                      ),
                                                    ),
                                                    Chip(
                                                      visualDensity: VisualDensity.compact,
                                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                      label: Text('$module • $entityName', style: const TextStyle(fontSize: 10.5)),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                Text(summary, style: const TextStyle(fontSize: 12.5)),
                                                const SizedBox(height: 4),
                                                Text(
                                                  'By $actorName on ${_formatDateTime(item['deleted_at'])}',
                                                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                                                ),
                                                if (reversalRef != null && reversalRef.isNotEmpty) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    'Compensating Entry: $reversalRef (Accounting History Preserved)',
                                                    style: TextStyle(fontSize: 11.5, color: Colors.deepOrange.shade800, fontWeight: FontWeight.w600),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          if (isRestorable && canRestore)
                                            ElevatedButton.icon(
                                              key: Key('recycle_restore_btn_$id'),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: Colors.teal.shade700,
                                                foregroundColor: Colors.white,
                                                visualDensity: VisualDensity.compact,
                                              ),
                                              icon: const Icon(Icons.restore, size: 16),
                                              label: const Text('Restore', style: TextStyle(fontSize: 12)),
                                              onPressed: _isProcessingBinAction ? null : () => _restoreSingleBinItem(item),
                                            ),
                                        ],
                                      ),
                                      if (preview != null && preview.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        _buildKeyValueWrap(preview),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
        ),
      ],
    );
  }
}
