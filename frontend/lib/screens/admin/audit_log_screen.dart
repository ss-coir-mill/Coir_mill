import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../services/format_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/form_validation_helper.dart';
import '../../widgets/styled_tab_bar.dart';

class _FilterChoice {
  final String code;
  final String label;
  final String? subtitle;

  const _FilterChoice({
    required this.code,
    required this.label,
    this.subtitle,
  });
}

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
  bool _reversibleOnly = false;
  String _selectedAction = 'ALL';
  String _selectedModule = 'ALL';
  String _selectedEntityType = 'ALL';
  int? _selectedActorId;
  DateTime? _logFromDate;
  DateTime? _logToDate;
  final TextEditingController _logSearchCtrl = TextEditingController();
  final TextEditingController _logRecordIdCtrl = TextEditingController();

  List<_FilterChoice> _actionOptions = const [
    _FilterChoice(code: 'ALL', label: 'All Actions'),
    _FilterChoice(code: 'CREATE', label: 'Created'),
    _FilterChoice(code: 'UPDATE', label: 'Updated'),
    _FilterChoice(code: 'DELETE', label: 'Deleted'),
    _FilterChoice(code: 'COMPENSATING_REVERSAL', label: 'Compensating Reversal'),
  ];
  List<String> _moduleOptions = ['ALL'];
  List<_FilterChoice> _entityTypeOptions = const [
    _FilterChoice(code: 'ALL', label: 'All Record Types'),
  ];
  List<Map<String, dynamic>> _actorOptions = [];
  bool _isExportingCsv = false;

  // ── Safe Recycle Bin State ────────────────────────────────────────────────
  bool _isLoadingBin = true;
  bool _isSyncingBin = false;
  String? _binError;
  List<Map<String, dynamic>> _binItems = [];
  int _binTotal = 0;
  int _binRestorableCount = 0;
  int _binSnapshotOnlyCount = 0;
  int _binPage = 0;
  bool _showBinFilters = false;
  String _binStatus = 'BINNED';
  bool? _binRestorableFilter;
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

  String _humanizeCode(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    return clean
        .replaceAll('_', ' ')
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
  }

  List<_FilterChoice> _parseChoiceList(
    dynamic rawList, {
    required String allLabel,
    String subtitleKey = 'module',
  }) {
    final seen = <String>{'ALL'};
    final result = <_FilterChoice>[
      _FilterChoice(code: 'ALL', label: allLabel),
    ];
    if (rawList is! List) return result;
    for (final entry in rawList) {
      String code = '';
      String label = '';
      String? subtitle;
      if (entry is Map) {
        code = (entry['code'] ?? entry['value'] ?? '').toString().trim();
        label = (entry['label'] ?? entry['name'] ?? '').toString().trim();
        final sub = entry[subtitleKey]?.toString().trim();
        if (sub != null && sub.isNotEmpty) subtitle = sub;
      } else if (entry != null) {
        code = entry.toString().trim();
      }
      if (code.isEmpty || seen.contains(code)) continue;
      seen.add(code);
      result.add(_FilterChoice(
        code: code,
        label: label.isNotEmpty ? label : _humanizeCode(code),
        subtitle: subtitle,
      ));
    }
    return result;
  }

  List<Map<String, dynamic>> _parseActorList(dynamic rawList) {
    if (rawList is! List) return [];
    final seenIds = <int>{};
    final actors = <Map<String, dynamic>>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final rawId = item['id'] ?? item['user_id'];
      final int? uid = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
      if (uid == null || seenIds.contains(uid)) continue;
      seenIds.add(uid);
      final name = (item['name'] ?? item['username'] ?? 'User #$uid').toString().trim();
      final username = (item['username'] ?? '').toString().trim();
      actors.add({
        'id': uid,
        'name': name.isNotEmpty ? name : 'User #$uid',
        'username': username,
      });
    }
    actors.sort((a, b) => a['name'].toString().toLowerCase().compareTo(b['name'].toString().toLowerCase()));
    return actors;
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

  String _formatFriendlyValue(String key, dynamic val) {
    if (val == null) return '-';
    if (val is List) {
      if (val.isEmpty) return 'None';
      final splitStrings = <String>[];
      for (final item in val) {
        if (item is Map && (item.containsKey('payment_account') || item.containsKey('amount'))) {
          final acc = (item['payment_account'] ?? item['account_name'] ?? 'Account').toString();
          final mode = item['payment_mode']?.toString();
          final amt = double.tryParse(item['amount']?.toString() ?? '');
          final amtTxt = amt != null ? 'Rs.${amt.toStringAsFixed(2)}' : (item['amount'] ?? '0').toString();
          splitStrings.add(mode != null && mode.isNotEmpty ? '$acc ($mode): $amtTxt' : '$acc: $amtTxt');
        }
      }
      if (splitStrings.isNotEmpty) return splitStrings.join(' | ');
      return '${val.length} item(s)';
    }
    if (val is Map) {
      final parts = <String>[];
      val.forEach((k, v) {
        if (v != null && v.toString().trim().isNotEmpty) {
          parts.add('${_humanizeCode(k.toString())}: $v');
        }
      });
      return parts.isEmpty ? '-' : parts.take(4).join(', ');
    }
    if (val is bool) return val ? 'Yes' : 'No';
    final kLow = key.toLowerCase();
    final numVal = val is num ? val.toDouble() : double.tryParse(val.toString());
    if (numVal != null &&
        (kLow.contains('amount') ||
            kLow.contains('salary') ||
            kLow.contains('total') ||
            kLow.contains('cost') ||
            kLow.contains('balance') ||
            kLow.contains('deduction') ||
            kLow.contains('paid') ||
            kLow.contains('rate') ||
            kLow.contains('price'))) {
      return 'Rs.${NumberFormat('#,##0.##').format(numVal)}';
    }
    return val.toString();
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
        reversibleOnly: _reversibleOnly,
        limit: _pageSize,
        offset: _logsPage * _pageSize,
      );

      final rawItems = (resp['items'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
      final opts = resp['filter_options'] is Map ? Map<String, dynamic>.from(resp['filter_options'] as Map) : {};
      final actions = _parseChoiceList(opts['actions'], allLabel: 'All Actions');
      final entTypes = _parseChoiceList(opts['entity_types'], allLabel: 'All Record Types');
      final rawMods = ((opts['modules'] as List?) ?? []).map((e) => e.toString().trim()).where((e) => e.isNotEmpty && e != 'ALL').toSet().toList()..sort();
      final actors = _parseActorList(opts['actors']);

      if (!mounted) return;
      setState(() {
        _logs = rawItems;
        _logsTotal = (resp['total'] as num?)?.toInt() ?? rawItems.length;
        if (actions.length > 1) _actionOptions = actions;
        if (rawMods.isNotEmpty) _moduleOptions = ['ALL', ...rawMods];
        if (entTypes.length > 1) _entityTypeOptions = entTypes;
        if (actors.isNotEmpty) _actorOptions = actors;
        if (!_actionOptions.any((c) => c.code == _selectedAction)) _selectedAction = 'ALL';
        if (!_entityTypeOptions.any((c) => c.code == _selectedEntityType)) _selectedEntityType = 'ALL';
        if (!_moduleOptions.contains(_selectedModule)) _selectedModule = 'ALL';
        if (_selectedActorId != null && !_actorOptions.any((a) => a['id'] == _selectedActorId)) {
          _selectedActorId = null;
        }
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
        restorableOnly: _binStatus == 'BINNED' ? _binRestorableFilter : null,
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
        if (resp.containsKey('restorable_count')) {
          _binRestorableCount = (resp['restorable_count'] as num?)?.toInt() ?? 0;
        } else {
          _binRestorableCount = rawItems.where(_isItemRestorable).length;
        }
        if (resp.containsKey('snapshot_only_count')) {
          _binSnapshotOnlyCount = (resp['snapshot_only_count'] as num?)?.toInt() ?? 0;
        } else {
          _binSnapshotOnlyCount = rawItems.where((x) => x['status'] == 'BINNED' && !_isItemRestorable(x)).length;
        }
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

  Future<void> _scanHistoricalDeletions() async {
    if (_isSyncingBin) return;
    setState(() => _isSyncingBin = true);
    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      final res = await _api.syncHistoricalRecycleBin(
        companyId: cp.isSuperAdmin ? null : cp.currentCompanyId,
      );
      if (!mounted) return;
      final soft = (res['soft_deleted_assets_indexed'] as num?)?.toInt() ?? 0;
      final rest = (res['historical_restorable_indexed'] as num?)?.toInt() ?? 0;
      final snap = (res['historical_snapshot_only_indexed'] as num?)?.toInt() ?? 0;
      final totalNew = soft + rest + snap;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            totalNew > 0
                ? 'Indexed $totalNew previously deleted record(s) into Safe Recycle Bin.'
                : 'Recycle Bin is already up to date with all historical deletions.',
          ),
          backgroundColor: totalNew > 0 ? Colors.teal : Colors.blueGrey,
        ),
      );
      await _loadRecycleBin(page: 0);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scan failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncingBin = false);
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
    final coordinator = FormValidationCoordinator();
    final reasonCtrl = TextEditingController();
    final entityType = (log['entity_type'] ?? '').toString();
    final rawEid = int.tryParse(log['entity_id']?.toString() ?? '');
    if (rawEid == null) {
      coordinator.dispose();
      reasonCtrl.dispose();
      return;
    }
    final label = (log['entity_label'] ?? '${log['entity_name']} #$rawEid').toString();

    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('Create Compensating Reversal?'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'A compensating reversal entry will be created for "$label" while preserving original accounting & stock history.',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (log['reversibility_reason'] != null && log['reversibility_reason'].toString().trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.orange.shade200),
                        ),
                        child: Text(
                          log['reversibility_reason'].toString(),
                          style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: reasonCtrl,
                      decoration: appInputDecoration(
                        label: 'Reversal Reason',
                        required: true,
                        hintText: 'e.g. Correction via Activity History',
                      ),
                      maxLines: 2,
                      validator: (v) => AppValidators.requiredText(v, 'Reversal Reason'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
                icon: const Icon(Icons.undo, size: 17),
                label: const Text('Create Reversal'),
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDlg(() {});
                    return;
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      );
    } finally {
      coordinator.dispose();
    }
    if (confirmed != true || !mounted) {
      reasonCtrl.dispose();
      return;
    }
    final reasonText = reasonCtrl.text.trim();
    reasonCtrl.dispose();

    try {
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      await _api.reverseAuditRecords(
        [
          {
            'entity_type': entityType,
            'entity_id': rawEid,
            if (log['id'] != null) 'audit_log_id': log['id'],
            'reason': reasonText,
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

  List<MapEntry<String, String>> _extractKeyBusinessHighlights(
    Map<String, dynamic>? beforeMap,
    Map<String, dynamic>? afterMap,
  ) {
    final combined = <String, dynamic>{
      ...?beforeMap,
      ...?afterMap,
    };
    const priorityOrder = [
      'amount',
      'grand_total',
      'total_amount',
      'total_cost',
      'net_salary',
      'gross_salary',
      'paid_amount',
      'balance_amount',
      'balance',
      'advance_deduction',
      'permission_deduction',
      'quantity',
      'adjustment_primary',
      'adjustment_secondary',
      'payment_account',
      'payment_mode',
      'payment_splits',
      'party_name',
      'employee_name',
      'invoice_no',
      'date',
      'txn_date',
      'payment_date',
      'from_date',
      'to_date',
      'status',
      'reason',
      'remarks',
    ];
    final items = <MapEntry<String, String>>[];
    for (final k in priorityOrder) {
      final v = combined[k];
      if (v == null || v.toString().trim().isEmpty) continue;
      final formatted = _formatFriendlyValue(k, v);
      if (formatted != '-' && formatted.isNotEmpty) {
        items.add(MapEntry(_humanizeCode(k), formatted));
      }
    }
    return items.take(8).toList();
  }

  void _showActivityDetailDialog(Map<String, dynamic> log) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final canReverse = cp.isSuperAdmin ||
        cp.hasPermission('system.recycle_bin', 'reverse') ||
        cp.hasPermission('system.recycle_bin', 'restore');
    final actorName = (log['actor_name'] ?? log['username'] ?? 'System').toString();
    final actorUsername = (log['username'] ?? '').toString();
    final actionLabel = (log['action_label'] ?? _humanizeCode((log['action'] ?? 'Updated').toString())).toString();
    final actionCode = (log['action'] ?? '').toString();
    final module = (log['module'] ?? 'General').toString();
    final entityName = (log['entity_name'] ?? _humanizeCode((log['entity_type'] ?? 'Record').toString())).toString();
    final entityLabel = (log['entity_label'] ?? entityName).toString();
    final entityId = (log['entity_id'] ?? '').toString();
    final companyName = (log['company_name'] ?? '').toString();
    final summary = (log['summary'] ?? '$actionLabel $entityLabel').toString();
    final changes = (log['changes'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? [];
    final beforeMap = log['before_data'] is Map ? Map<String, dynamic>.from(log['before_data'] as Map) : null;
    final afterMap = log['after_data'] is Map ? Map<String, dynamic>.from(log['after_data'] as Map) : null;
    final isReversible = log['is_reversible'] == true;
    final revReason = (log['reversibility_reason'] ?? '').toString().trim();
    final recycleItemId = log['recycle_bin_item_id'];
    final highlights = _extractKeyBusinessHighlights(beforeMap, afterMap);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            _buildUserAvatar(log['actor_profile_pic']?.toString(), actorName, radius: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$actionLabel • $entityName',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Performed by $actorName${actorUsername.isNotEmpty && actorUsername != actorName ? ' (@$actorUsername)' : ''}',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 620,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.74),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. Plain-English Activity Summary
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _actionColor(actionCode).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _actionColor(actionCode).withValues(alpha: 0.28)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          summary,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Date & Time: ${_formatDateTime(log['created_at'])}',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 2. Record Identification Grid
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Wrap(
                      spacing: 18,
                      runSpacing: 8,
                      children: [
                        _detailChipItem('Module', module, Icons.category_outlined),
                        _detailChipItem('Record Type', entityName, Icons.description_outlined),
                        _detailChipItem('Record Name', entityLabel, Icons.label_outline),
                        if (entityId.isNotEmpty) _detailChipItem('Record ID', '#$entityId', Icons.tag),
                        if (companyName.isNotEmpty) _detailChipItem('Company', companyName, Icons.business_outlined),
                      ],
                    ),
                  ),

                  // 3. Key Amounts, Quantities & Business Highlights
                  if (highlights.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text('Business Details & Figures', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: highlights
                          .map((kv) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.teal.shade50,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.teal.shade200),
                                ),
                                child: Text(
                                  '${kv.key}: ${kv.value}',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.teal.shade900),
                                ),
                              ))
                          .toList(),
                    ),
                  ],

                  const SizedBox(height: 14),
                  // 4. Organized Before / After Comparisons
                  if (changes.isNotEmpty) ...[
                    const Text('Previous vs Updated Values', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                    const SizedBox(height: 8),
                    ...changes.map((c) {
                      final field = (c['field'] ?? _humanizeCode((c['field_key'] ?? '').toString())).toString();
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
                            const SizedBox(height: 6),
                            LayoutBuilder(
                              builder: (_, cons) {
                                final narrow = cons.maxWidth < 380;
                                final prevBox = (beforeVal != null && beforeVal.isNotEmpty)
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: Colors.red.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          'Previous: $beforeVal',
                                          style: TextStyle(fontSize: 12, color: Colors.red.shade900),
                                        ),
                                      )
                                    : null;
                                final nextBox = (afterVal != null && afterVal.isNotEmpty)
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: Colors.green.shade50,
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          'Updated: $afterVal',
                                          style: TextStyle(fontSize: 12, color: Colors.green.shade900),
                                        ),
                                      )
                                    : null;
                                if (narrow) {
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      if (prevBox != null) prevBox,
                                      if (prevBox != null && nextBox != null) const SizedBox(height: 4),
                                      if (nextBox != null) nextBox,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    if (prevBox != null) Expanded(child: prevBox),
                                    if (prevBox != null && nextBox != null)
                                      const Padding(
                                        padding: EdgeInsets.symmetric(horizontal: 6),
                                        child: Icon(Icons.arrow_forward, size: 15, color: Colors.grey),
                                      ),
                                    if (nextBox != null) Expanded(child: nextBox),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                  ] else ...[
                    if (beforeMap != null && beforeMap.isNotEmpty) ...[
                      const Text('Previous Record Details', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      _buildKeyValueWrap(beforeMap),
                      const SizedBox(height: 10),
                    ],
                    if (afterMap != null && afterMap.isNotEmpty) ...[
                      const Text('Recorded Details', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      _buildKeyValueWrap(afterMap),
                    ],
                  ],

                  // 5. Reversal / Recovery Status Card
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isReversible ? Colors.deepOrange.shade50 : Colors.blueGrey.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isReversible ? Colors.deepOrange.shade200 : Colors.blueGrey.shade200,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              isReversible ? Icons.undo : Icons.info_outline,
                              size: 18,
                              color: isReversible ? Colors.deepOrange.shade800 : Colors.blueGrey.shade800,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isReversible ? 'Compensating Reversal Available' : 'Reversal & Recovery Status',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: isReversible ? Colors.deepOrange.shade900 : Colors.blueGrey.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          revReason.isNotEmpty
                              ? revReason
                              : (isReversible
                                  ? 'Eligible to post a compensating reversal while keeping full accounting & audit history intact.'
                                  : 'Compensating reversal is not applicable to this action.'),
                          style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (recycleItemId != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.restore_from_trash, size: 17),
              label: const Text('View in Recycle Bin'),
              onPressed: () {
                Navigator.pop(ctx);
                _tabController.animateTo(1);
              },
            ),
          if (isReversible && canReverse)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
              icon: const Icon(Icons.undo, size: 17),
              label: const Text('Compensating Reversal'),
              onPressed: () {
                Navigator.pop(ctx);
                _confirmReverseActivity(log);
              },
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _detailChipItem(String label, String value, IconData icon) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Colors.teal.shade700),
        const SizedBox(width: 5),
        Text('$label: ', style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
        Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      ],
    );
  }

  void _showRecycleBinSnapshotDialog(Map<String, dynamic> item) {
    final actorName = (item['deleted_by_name'] ?? item['deleted_by_username'] ?? 'System').toString();
    final entityName = (item['entity_name'] ?? _humanizeCode((item['entity_type'] ?? 'Record').toString())).toString();
    final entityLabel = (item['entity_label'] ?? entityName).toString();
    final status = (item['status'] ?? 'BINNED').toString();
    final summary = (item['summary'] ?? entityLabel).toString();
    final nonReason = (item['non_restorable_reason'] ?? '').toString().trim();
    final preview = item['snapshot_preview'] is Map ? Map<String, dynamic>.from(item['snapshot_preview'] as Map) : null;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            _buildUserAvatar(item['deleted_by_profile_pic']?.toString(), actorName, radius: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(entityLabel, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                  Text('$entityName • $status • Deleted by $actorName', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(summary, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                const SizedBox(height: 6),
                Text('Deleted On: ${_formatDateTime(item['deleted_at'])}', style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                if (nonReason.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amber.shade300),
                    ),
                    child: Text(nonReason, style: TextStyle(fontSize: 12, color: Colors.amber.shade900)),
                  ),
                ],
                if (preview != null && preview.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Saved Record Fields', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  _buildKeyValueWrap(preview),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildKeyValueWrap(Map<String, dynamic> map) {
    final entries = map.entries
        .where((e) =>
            e.value != null &&
            e.value.toString().trim().isNotEmpty &&
            e.key != 'hashed_password' &&
            e.key != 'password_hash')
        .take(18)
        .toList();
    if (entries.isEmpty) {
      return const Text('No additional details recorded.', style: TextStyle(fontSize: 12, color: Colors.grey));
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: entries.map((e) {
        final keyLabel = _humanizeCode(e.key);
        final valLabel = _formatFriendlyValue(e.key, e.value);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: Colors.blueGrey.shade50,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.blueGrey.shade200),
          ),
          child: Text(
            '$keyLabel: $valLabel',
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

  Future<void> _showSearchableChoiceDialog({
    required String title,
    required List<_FilterChoice> options,
    required String currentCode,
    required ValueChanged<String> onSelected,
  }) async {
    String query = '';
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final qLow = query.trim().toLowerCase();
          final filtered = qLow.isEmpty
              ? options
              : options.where((o) {
                  return o.label.toLowerCase().contains(qLow) ||
                      o.code.toLowerCase().contains(qLow) ||
                      (o.subtitle?.toLowerCase().contains(qLow) ?? false);
                }).toList();
          return AlertDialog(
            title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            content: SizedBox(
              width: 440,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: 'Search options...',
                      prefixIcon: const Icon(Icons.search, size: 19),
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onChanged: (v) => setDlgState(() => query = v),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('No matching option', style: TextStyle(color: Colors.grey)))
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final o = filtered[idx];
                              final selected = o.code == currentCode;
                              return ListTile(
                                dense: true,
                                selected: selected,
                                selectedTileColor: Colors.teal.shade50,
                                title: Text(
                                  o.label,
                                  style: TextStyle(
                                    fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                                    fontSize: 13.5,
                                  ),
                                ),
                                subtitle: o.subtitle != null
                                    ? Text(o.subtitle!, style: const TextStyle(fontSize: 11.5))
                                    : null,
                                trailing: selected ? Icon(Icons.check_circle, color: Colors.teal.shade700, size: 18) : null,
                                onTap: () => Navigator.pop(ctx, o.code),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ],
          );
        },
      ),
    );
    if (chosen != null && mounted) onSelected(chosen);
  }

  Widget _buildChoiceFilterControl({
    required Key fieldKey,
    required String label,
    required List<_FilterChoice> options,
    required String selectedCode,
    required ValueChanged<String> onSelected,
  }) {
    final safeCode = options.any((o) => o.code == selectedCode) ? selectedCode : 'ALL';
    final selectedChoice = options.firstWhere(
      (o) => o.code == safeCode,
      orElse: () => options.first,
    );

    if (options.length > 8) {
      return InkWell(
        key: fieldKey,
        borderRadius: BorderRadius.circular(8),
        onTap: () => _showSearchableChoiceDialog(
          title: 'Select $label',
          options: options,
          currentCode: safeCode,
          onSelected: onSelected,
        ),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.arrow_drop_down),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          child: Text(
            selectedChoice.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      );
    }

    return DropdownButtonFormField<String>(
      key: fieldKey,
      value: safeCode,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      selectedItemBuilder: (_) => options
          .map((o) => Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  o.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ))
          .toList(),
      items: options
          .map((o) => DropdownMenuItem<String>(
                value: o.code,
                child: Text(
                  o.subtitle != null && o.code != 'ALL' ? '${o.label} (${o.subtitle})' : o.label,
                  style: const TextStyle(fontSize: 13),
                ),
              ))
          .toList(),
      onChanged: (v) {
        if (v != null) onSelected(v);
      },
    );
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
        if (_tabController.index == 1)
          IconButton(
            icon: _isSyncingBin
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.manage_search),
            tooltip: 'Scan Historical Deletions',
            onPressed: _isSyncingBin ? null : _scanHistoricalDeletions,
          ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh',
          onPressed: _tabController.index == 0 ? () => _loadAuditLogs() : () => _loadRecycleBin(),
        ),
      ],
      bottom: AppStyledTabBar(
        controller: _tabController,
        tabs: [
          const Tab(
            height: 40,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.history_edu, size: 17),
                SizedBox(width: 6),
                Flexible(child: Text('Activity History', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
          Tab(
            height: 40,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.restore_from_trash_outlined, size: 17),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Safe Recycle Bin${_binTotal > 0 ? ' ($_binTotal)' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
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
    int activeFilterCount = 0;
    if (_selectedAction != 'ALL') activeFilterCount++;
    if (_selectedModule != 'ALL') activeFilterCount++;
    if (_selectedEntityType != 'ALL') activeFilterCount++;
    if (_selectedActorId != null) activeFilterCount++;
    if (_logFromDate != null || _logToDate != null) activeFilterCount++;
    if (_logRecordIdCtrl.text.trim().isNotEmpty) activeFilterCount++;
    if (_reversibleOnly) activeFilterCount++;
    final hasAnyQuery = activeFilterCount > 0 || _logSearchCtrl.text.trim().isNotEmpty;

    final totalPages = (_logsTotal / _pageSize).ceil().clamp(1, 9999);
    final safeModule = _moduleOptions.contains(_selectedModule) ? _selectedModule : 'ALL';
    final safeActorId = _actorOptions.any((a) => a['id'] == _selectedActorId) ? _selectedActorId : null;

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
                  FilterChip(
                    key: const Key('audit_reversible_only_chip'),
                    selected: _reversibleOnly,
                    selectedColor: Colors.deepOrange.shade100,
                    checkmarkColor: Colors.deepOrange.shade900,
                    avatar: _reversibleOnly ? null : Icon(Icons.undo, size: 16, color: Colors.deepOrange.shade700),
                    label: Text(
                      'Reversible Only',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _reversibleOnly ? Colors.deepOrange.shade900 : Colors.black87,
                      ),
                    ),
                    onSelected: (val) {
                      setState(() => _reversibleOnly = val);
                      _loadAuditLogs(page: 0);
                    },
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('audit_toggle_filters_btn'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: _showLogFilters || activeFilterCount > 0 ? Colors.teal.shade50 : null,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    icon: Icon(_showLogFilters ? Icons.filter_list_off : Icons.filter_list, size: 17),
                    label: Text(
                      activeFilterCount > 0
                          ? '${_showLogFilters ? 'Hide' : 'Filters'} ($activeFilterCount)'
                          : (_showLogFilters ? 'Hide' : 'Filters'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () => setState(() => _showLogFilters = !_showLogFilters),
                  ),
                  if (hasAnyQuery) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('audit_reset_filters_btn'),
                      icon: const Icon(Icons.clear_all, color: Colors.red),
                      tooltip: 'Reset Filters',
                      onPressed: () {
                        _logSearchCtrl.clear();
                        _logRecordIdCtrl.clear();
                        setState(() {
                          _reversibleOnly = false;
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
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (_, constraints) {
                    final maxW = constraints.maxWidth;
                    final fieldW = maxW >= 900
                        ? ((maxW - 30) / 4).clamp(200.0, 290.0)
                        : (maxW >= 540 ? ((maxW - 10) / 2).clamp(210.0, 320.0) : maxW);

                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: fieldW,
                          child: DropdownButtonFormField<String>(
                            key: const Key('audit_module_filter'),
                            value: safeModule,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Module',
                              isDense: true,
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            items: _moduleOptions
                                .map((m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(m == 'ALL' ? 'All Modules' : m, overflow: TextOverflow.ellipsis),
                                    ))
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
                          width: fieldW,
                          child: _buildChoiceFilterControl(
                            fieldKey: const Key('audit_action_filter'),
                            label: 'Action',
                            options: _actionOptions,
                            selectedCode: _selectedAction,
                            onSelected: (code) {
                              setState(() => _selectedAction = code);
                              _loadAuditLogs(page: 0);
                            },
                          ),
                        ),
                        SizedBox(
                          width: fieldW,
                          child: _buildChoiceFilterControl(
                            fieldKey: const Key('audit_entity_filter'),
                            label: 'Record Type',
                            options: _entityTypeOptions,
                            selectedCode: _selectedEntityType,
                            onSelected: (code) {
                              setState(() => _selectedEntityType = code);
                              _loadAuditLogs(page: 0);
                            },
                          ),
                        ),
                        if (_actorOptions.isNotEmpty)
                          SizedBox(
                            width: fieldW,
                            child: DropdownButtonFormField<int?>(
                              key: const Key('audit_user_filter'),
                              value: safeActorId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'User',
                                isDense: true,
                                border: OutlineInputBorder(),
                                contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              ),
                              items: [
                                const DropdownMenuItem<int?>(value: null, child: Text('All Users')),
                                ..._actorOptions.map((a) => DropdownMenuItem<int?>(
                                      value: a['id'] as int,
                                      child: Text(
                                        (a['name'] ?? a['username'] ?? 'User').toString(),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    )),
                              ],
                              onChanged: (v) {
                                setState(() => _selectedActorId = v);
                                _loadAuditLogs(page: 0);
                              },
                            ),
                          ),
                        SizedBox(
                          width: maxW >= 540 ? 150.0 : fieldW,
                          child: TextField(
                            controller: _logRecordIdCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Record ID',
                              isDense: true,
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            onSubmitted: (_) => _loadAuditLogs(page: 0),
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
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
                                  initialDateRange: (_logFromDate != null && _logToDate != null)
                                      ? DateTimeRange(start: _logFromDate!, end: _logToDate!)
                                      : null,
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
                            if (_logFromDate != null || _logToDate != null)
                              IconButton(
                                icon: const Icon(Icons.close, size: 17, color: Colors.red),
                                tooltip: 'Clear Date Range',
                                onPressed: () {
                                  setState(() {
                                    _logFromDate = null;
                                    _logToDate = null;
                                  });
                                  _loadAuditLogs(page: 0);
                                },
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),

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
                              final revReason = (log['reversibility_reason'] ?? '').toString().trim();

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
                                                    final f = (c['field'] ?? _humanizeCode((c['field_key'] ?? '').toString())).toString();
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
                                              const SizedBox(height: 6),
                                              Row(
                                                children: [
                                                  if (!isReversible && revReason.isNotEmpty)
                                                    Expanded(
                                                      child: Text(
                                                        revReason,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                                      ),
                                                    )
                                                  else
                                                    const Spacer(),
                                                  if (isReversible && canReverse)
                                                    OutlinedButton.icon(
                                                      style: OutlinedButton.styleFrom(
                                                        visualDensity: VisualDensity.compact,
                                                        foregroundColor: Colors.deepOrange,
                                                        side: BorderSide(color: Colors.deepOrange.shade300),
                                                      ),
                                                      icon: const Icon(Icons.undo, size: 15),
                                                      label: const Text('Compensating Reversal', style: TextStyle(fontSize: 11.5)),
                                                      onPressed: () => _confirmReverseActivity(log),
                                                    ),
                                                ],
                                              ),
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

  bool _isItemRestorable(Map<String, dynamic> item) {
    final status = (item['status'] ?? 'BINNED').toString();
    if (status != 'BINNED') return false;
    if (item['can_restore'] is bool) return item['can_restore'] as bool;
    final strat = (item['restore_strategy'] ?? '').toString();
    return strat == 'restore_record' || strat == 'reactivate';
  }

  Widget _buildRecycleBinTab(CompanyProvider cp) {
    final canRestore = cp.isSuperAdmin || cp.hasPermission('system.recycle_bin', 'restore');
    final canPurge = cp.isSuperAdmin;
    final safeBinModule = _moduleOptions.contains(_binModule) ? _binModule : 'ALL';
    final restorablePageIds = _binItems
        .where((b) => _isItemRestorable(b) && b['id'] is int)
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
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      key: const Key('bin_chip_all_deleted'),
                      selected: _binStatus == 'BINNED' && _binRestorableFilter == null,
                      label: Text('All Deleted (${_binRestorableCount + _binSnapshotOnlyCount})'),
                      onSelected: (_) {
                        setState(() {
                          _binStatus = 'BINNED';
                          _binRestorableFilter = null;
                          _selectedBinIds.clear();
                        });
                        _loadRecycleBin(page: 0);
                      },
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      key: const Key('bin_chip_restorable'),
                      selected: _binStatus == 'BINNED' && _binRestorableFilter == true,
                      selectedColor: Colors.teal.shade100,
                      avatar: Icon(Icons.restore, size: 16, color: Colors.teal.shade800),
                      label: Text('Restorable ($_binRestorableCount)'),
                      onSelected: (_) {
                        setState(() {
                          _binStatus = 'BINNED';
                          _binRestorableFilter = true;
                          _selectedBinIds.clear();
                        });
                        _loadRecycleBin(page: 0);
                      },
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      key: const Key('bin_chip_snapshot_only'),
                      selected: _binStatus == 'BINNED' && _binRestorableFilter == false,
                      label: Text('Historical Snapshots ($_binSnapshotOnlyCount)'),
                      onSelected: (_) {
                        setState(() {
                          _binStatus = 'BINNED';
                          _binRestorableFilter = false;
                          _selectedBinIds.clear();
                        });
                        _loadRecycleBin(page: 0);
                      },
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      key: const Key('bin_chip_restored'),
                      selected: _binStatus == 'RESTORED',
                      label: const Text('Restored'),
                      onSelected: (_) {
                        setState(() {
                          _binStatus = 'RESTORED';
                          _binRestorableFilter = null;
                          _selectedBinIds.clear();
                        });
                        _loadRecycleBin(page: 0);
                      },
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      key: const Key('bin_chip_reversed'),
                      selected: _binStatus == 'REVERSED',
                      label: const Text('Compensating Reversals'),
                      onSelected: (_) {
                        setState(() {
                          _binStatus = 'REVERSED';
                          _binRestorableFilter = null;
                          _selectedBinIds.clear();
                        });
                        _loadRecycleBin(page: 0);
                      },
                    ),
                  ],
                ),
              ),
              if (_showBinFilters) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        key: const Key('recycle_bin_status_filter'),
                        value: _binStatus,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Bin Status',
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'BINNED', child: Text('Deleted & Archived')),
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
                      width: 220,
                      child: DropdownButtonFormField<String>(
                        key: const Key('recycle_bin_module_filter'),
                        value: safeBinModule,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Module',
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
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
                          ? 'Select restorable items for bulk restore (max 50)'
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
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.delete_sweep_outlined, size: 48, color: Colors.grey.shade400),
                                const SizedBox(height: 10),
                                const Text(
                                  'No deleted or archived records found for this filter.',
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.black54),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Deleted invoices, transactions, assets, employees, job work entries, and historical deletions appear here when eligible.',
                                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 14),
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.manage_search, size: 17),
                                  label: Text(_isSyncingBin ? 'Scanning...' : 'Scan Historical Deletions'),
                                  onPressed: _isSyncingBin ? null : _scanHistoricalDeletions,
                                ),
                              ],
                            ),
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
                              final strat = (item['restore_strategy'] ?? '').toString();
                              final isRestorable = _isItemRestorable(item);
                              final nonReason = (item['non_restorable_reason'] ?? '').toString().trim();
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

                              final statusBadgeText = strat == 'unsupported_partial_snapshot'
                                  ? 'SNAPSHOT ONLY'
                                  : (strat == 'reactivate' && status == 'BINNED' ? 'DECOMMISSIONED' : status);
                              final statusColor = strat == 'unsupported_partial_snapshot'
                                  ? Colors.blueGrey.shade800
                                  : (status == 'BINNED'
                                      ? Colors.orange.shade900
                                      : (status == 'RESTORED' ? Colors.green.shade900 : Colors.blue.shade900));
                              final statusBg = strat == 'unsupported_partial_snapshot'
                                  ? Colors.blueGrey.shade50
                                  : (status == 'BINNED'
                                      ? Colors.orange.shade50
                                      : (status == 'RESTORED' ? Colors.green.shade50 : Colors.blue.shade50));

                              return Card(
                                margin: const EdgeInsets.only(bottom: 8),
                                elevation: 1,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => _showRecycleBinSnapshotDialog(item),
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
                                                        decoration: BoxDecoration(color: statusBg, borderRadius: BorderRadius.circular(6)),
                                                        child: Text(
                                                          statusBadgeText,
                                                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: statusColor),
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
                                                  if (!isRestorable && nonReason.isNotEmpty) ...[
                                                    const SizedBox(height: 6),
                                                    Text(
                                                      nonReason,
                                                      style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade700, fontStyle: FontStyle.italic),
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
                                                label: Text(strat == 'reactivate' ? 'Reactivate' : 'Restore', style: const TextStyle(fontSize: 12)),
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
