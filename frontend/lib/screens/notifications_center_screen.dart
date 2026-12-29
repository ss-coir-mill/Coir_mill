import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/device_permission_service.dart';
import '../services/format_service.dart';
import '../services/inapp_notification_service.dart';
import '../services/local_notification_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/asset_picture_widget.dart';
import 'admin/company_management_screen.dart';
import 'admin/organization_management_screen.dart';
import 'admin/role_management_screen.dart';
import 'admin/user_management_screen.dart';
import 'assets/asset_detail_screen.dart';
import 'assets/universal_asset_home_screen.dart';
import 'attendance_view_screen.dart';
import 'billing_screen.dart';
import 'daily_ledger_screen.dart';
import 'financial_period_ledger_screen.dart';
import 'hr_screen.dart';
import 'inventory_screen.dart';

class NotificationsCenterScreen extends StatefulWidget {
  const NotificationsCenterScreen({super.key});

  /// Shared RBAC-guarded navigation handler used both by in-app card taps
  /// and by external Android/Web/Windows notification taps.
  static Future<void> openNotificationPayload(
    BuildContext context,
    Map<String, dynamic> item,
  ) async {
    final id = (item['id'] as num?)?.toInt();
    if (id != null && item['is_read'] != true) {
      await InAppNotificationFeed.instance.markRead(id, read: true);
    }
    if (!context.mounted) return;

    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final nType = (item['notification_type'] ?? '').toString().toLowerCase();
    final route = (item['target_route'] ?? '').toString().toLowerCase();
    final reqPerm = item['required_permission']?.toString();
    final params = item['target_params'] is Map
        ? Map<String, dynamic>.from(item['target_params'] as Map)
        : <String, dynamic>{};

    if (nType == 'app_update' || route == 'app.update') {
      if (kIsWeb) return;
      await checkAndPromptForAppUpdate(
        context,
        forceCheck: true,
        showUpToDateToast: true,
      );
      return;
    }

    if (reqPerm != null &&
        reqPerm.trim().isNotEmpty &&
        !companyProvider.hasSuperAdminAuthority) {
      final parts = reqPerm.split('.');
      final mod = parts.first;
      final act = parts.length > 1 ? parts[1] : 'read';
      if (!companyProvider.hasPermission(mod, act) &&
          !companyProvider.hasModuleAccess(mod)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You do not have permission to open this record.'),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }
    }

    final targetCompanyId = (item['company_id'] as num?)?.toInt() ??
        (params['company_id'] as num?)?.toInt();
    if (targetCompanyId != null &&
        targetCompanyId > 0 &&
        companyProvider.currentCompanyId != targetCompanyId) {
      final match = companyProvider.availableCompanies.firstWhere(
        (c) => (c['id'] as num?)?.toInt() == targetCompanyId,
        orElse: () => {},
      );
      if (match.isNotEmpty) {
        final api = Provider.of<ApiService>(context, listen: false);
        await companyProvider.setActiveCompany(api, match);
      }
    }
    if (!context.mounted) return;

    final int? entityId = (item['entity_id'] as num?)?.toInt() ??
        (params['asset_id'] as num?)?.toInt();

    Widget? destination;
    if (route == 'assets.detail' && entityId != null) {
      destination = AssetDetailScreen(assetId: entityId);
    } else if (route.startsWith('assets.maintenance')) {
      destination = const UniversalAssetHomeScreen(initialTabIndex: 1);
    } else if (route.startsWith('assets.')) {
      destination = const UniversalAssetHomeScreen(initialTabIndex: 0);
    } else if (route == 'hr.attendance') {
      destination = const AttendanceViewScreen();
    } else if (route == 'hr.payroll') {
      destination = const HrEmployeesScreen(initialTabIndex: 2);
    } else if (route == 'hr.job_work') {
      destination = const HrEmployeesScreen(initialTabIndex: 1);
    } else if (route.startsWith('hr.')) {
      destination = const HrEmployeesScreen(initialTabIndex: 0);
    } else if (route.startsWith('sales.')) {
      destination = const BillingScreen(initialTabName: 'Sales');
    } else if (route.startsWith('purchases.')) {
      destination = const BillingScreen(initialTabName: 'Purchases');
    } else if (route.startsWith('inventory.')) {
      destination = const InventoryScreen();
    } else if (route == 'ledger.periods') {
      destination = const FinancialPeriodLedgerScreen();
    } else if (route.startsWith('ledger.')) {
      destination = const DailyLedgerScreen();
    } else if (route == 'org.management') {
      destination = const OrganizationManagementScreen();
    } else if (route == 'org.companies') {
      destination = const CompanyManagementScreen();
    } else if (route == 'org.users') {
      destination = const UserManagementScreen();
    } else if (route == 'org.roles') {
      destination = const RoleManagementScreen();
    }

    if (destination != null) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => destination!),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${item['module'] ?? 'Activity'}: ${item['title'] ?? ''}'),
        ),
      );
    }
  }

  @override
  State<NotificationsCenterScreen> createState() =>
      _NotificationsCenterScreenState();
}

class _NotificationsCenterScreenState extends State<NotificationsCenterScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final List<Map<String, dynamic>> _items = [];
  List<String> _availableModules = [];
  List<Map<String, dynamic>> _availableActors = [];

  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  int _page = 1;
  int _total = 0;
  String? _error;
  bool _outsideNotifEnabled = true;

  String _selectedReadFilter = 'ALL'; // ALL, UNREAD, READ
  String _selectedType = 'ALL'; // ALL, activity, asset_expiry
  String _selectedModule = 'ALL';
  int? _selectedCompanyId;
  int? _selectedActorId;
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _filtersExpanded = false;

  @override
  void initState() {
    super.initState();
    _initNotificationPrefs();
    _loadNotifications(reset: true, syncExpiries: true);
  }

  Future<void> _initNotificationPrefs() async {
    final enabled = await LocalNotificationService.instance.isOutsideNotificationsEnabled();
    await DevicePermissionService.instance.refreshStatuses();
    if (mounted) {
      setState(() => _outsideNotifEnabled = enabled);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadNotifications({
    bool reset = false,
    bool syncExpiries = false,
  }) async {
    if (reset) {
      setState(() {
        _page = 1;
        _isLoading = true;
        _error = null;
      });
    } else {
      if (_isLoadingMore || !_hasMore) return;
      setState(() => _isLoadingMore = true);
    }

    try {
      final bool? readParam = _selectedReadFilter == 'UNREAD'
          ? false
          : (_selectedReadFilter == 'READ' ? true : null);
      final fmt = DateFormat('yyyy-MM-dd');
      final res = await InAppNotificationFeed.instance.fetchNotifications(
        page: reset ? 1 : (_page + 1),
        pageSize: 25,
        companyId: _selectedCompanyId,
        module: _selectedModule,
        notificationType: _selectedType,
        actorUserId: _selectedActorId,
        fromDate: _fromDate != null ? fmt.format(_fromDate!) : null,
        toDate: _toDate != null ? fmt.format(_toDate!) : null,
        isRead: readParam,
        search: _searchCtrl.text.trim(),
        syncExpiries: syncExpiries,
      );

      final rawItems = (res['items'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => !kIsWeb || (e['notification_type'] ?? '').toString().toLowerCase() != 'app_update')
          .toList();

      final rawModules = (res['available_modules'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();

      final rawActors = (res['available_actors'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      if (!mounted) return;
      setState(() {
        if (reset) {
          _items
            ..clear()
            ..addAll(rawItems);
          _page = 1;
          _availableModules = rawModules;
          _availableActors = rawActors;
        } else {
          _items.addAll(rawItems);
          _page += 1;
        }
        _total = (res['total'] as num?)?.toInt() ?? _items.length;
        _hasMore = res['has_more'] == true;
        _isLoading = false;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
        _isLoadingMore = false;
      });
    }
  }

  Future<void> _markAllRead() async {
    final ok = await InAppNotificationFeed.instance.markAllRead();
    if (!mounted) return;
    if (ok) {
      setState(() {
        for (final it in _items) {
          it['is_read'] = true;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All notifications marked as read.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _toggleRead(Map<String, dynamic> item) async {
    final id = (item['id'] as num?)?.toInt();
    if (id == null) return;
    final nextRead = !(item['is_read'] == true);
    final ok = await InAppNotificationFeed.instance.markRead(id, read: nextRead);
    if (ok && mounted) {
      setState(() => item['is_read'] = nextRead);
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> item) async {
    final id = (item['id'] as num?)?.toInt();
    if (id == null) return;
    final ok = await InAppNotificationFeed.instance.deleteNotification(id);
    if (ok && mounted) {
      setState(() {
        _items.removeWhere((e) => e['id'] == id);
        if (_total > 0) _total -= 1;
      });
    }
  }

  Future<void> _handleTapNotification(Map<String, dynamic> item) async {
    if (item['is_read'] != true && mounted) {
      setState(() => item['is_read'] = true);
    }
    await NotificationsCenterScreen.openNotificationPayload(context, item);
  }

  ImageProvider? _resolveActorAvatarProvider(String? raw, ApiService api) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://') || trimmed.startsWith('/')) {
      return api.buildMediaImageProvider(trimmed);
    }
    return api.buildMediaImageProvider('/uploads/avatars/$trimmed');
  }

  Color _actionBadgeColor(String action, String nType) {
    if (nType == 'app_update') return Colors.indigo;
    if (nType == 'asset_expiry') {
      final a = action.toLowerCase();
      if (a.contains('expired') || a.contains('today')) return Colors.red.shade700;
      return Colors.deepOrange.shade700;
    }
    switch (action.toLowerCase()) {
      case 'created':
        return Colors.green.shade700;
      case 'paid':
      case 'approved':
        return Colors.teal.shade700;
      case 'deleted':
        return Colors.red.shade700;
      case 'updated':
      default:
        return Colors.blue.shade700;
    }
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return 'T';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  Widget _buildLeadingAvatar(Map<String, dynamic> item, String baseUrl) {
    final nType = (item['notification_type'] ?? '').toString().toLowerCase();
    final eType = (item['entity_type'] ?? '').toString().toLowerCase();
    final int? entityId = (item['entity_id'] as num?)?.toInt();
    final params = item['target_params'] is Map
        ? Map<String, dynamic>.from(item['target_params'] as Map)
        : <String, dynamic>{};

    if (nType == 'app_update') {
      return CircleAvatar(
        radius: 22,
        backgroundColor: Colors.indigo.shade50,
        child: Icon(Icons.system_update_alt, color: Colors.indigo.shade700),
      );
    }

    if ((nType == 'asset_expiry' || eType == 'universal_assets') &&
        entityId != null &&
        entityId > 0) {
      return AssetPictureThumbnail(
        assetId: entityId,
        primaryImageId: (params['primary_image_id'] as num?)?.toInt(),
        categoryIcon: item['fallback_icon']?.toString(),
        size: 46,
        borderRadius: 10,
      );
    }

    final actorName = (item['actor_name'] ?? 'System').toString();
    final api = Provider.of<ApiService>(context, listen: false);
    final rawPic = (item['actor_profile_pic'] ?? item['actor_profile_photo'])?.toString();
    final imgProvider = _resolveActorAvatarProvider(rawPic, api);
    return CircleAvatar(
      radius: 22,
      backgroundColor: Colors.teal.shade50,
      backgroundImage: imgProvider,
      onBackgroundImageError: imgProvider != null ? (_, __) {} : null,
      child: imgProvider == null
          ? (actorName.trim().isEmpty || actorName.trim().toLowerCase() == 'system'
              ? Icon(Icons.person_outline, color: Colors.teal.shade800, size: 22)
              : Text(
                  _initials(actorName),
                  style: TextStyle(
                    color: Colors.teal.shade800,
                    fontWeight: FontWeight.bold,
                  ),
                ))
          : null,
    );
  }

  void _resetFilters() {
    setState(() {
      _searchCtrl.clear();
      _selectedReadFilter = 'ALL';
      _selectedType = 'ALL';
      _selectedModule = 'ALL';
      _selectedCompanyId = null;
      _selectedActorId = null;
      _fromDate = null;
      _toDate = null;
    });
    _loadNotifications(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final baseUrl = api.baseUrl;
    final companies = companyProvider.availableCompanies;
    final showCompanyFilter =
        (companyProvider.isOrgAdmin || companyProvider.hasSuperAdminAuthority) &&
            companies.length > 1;
    final moduleOptions = <String>{
      'ALL',
      ..._availableModules.where((m) => m != 'System Updates'),
      'HR & Payroll',
      'Sales',
      'Purchases',
      'Inventory & Production',
      'Daily Ledger',
      'Asset Management',
    }.toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            icon: const Icon(Icons.sync_outlined),
            tooltip: 'Check Expiry Reminders & Refresh',
            onPressed: () => _loadNotifications(reset: true, syncExpiries: true),
          ),
          TextButton.icon(
            icon: const Icon(Icons.done_all, size: 18, color: Colors.white),
            label: const Text(
              'Mark All Read',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
            ),
            onPressed: _markAllRead,
          ),
        ],
      ),
      body: Column(
        children: [
          // Search & Filter Bar
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: InputDecoration(
                            hintText: 'Search by record, user, module, or company...',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      _loadNotifications(reset: true);
                                    },
                                  )
                                : null,
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                          onSubmitted: (_) => _loadNotifications(reset: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        avatar: Icon(
                          _filtersExpanded ? Icons.filter_alt_off : Icons.filter_alt_outlined,
                          size: 16,
                        ),
                        label: const Text('Filters'),
                        selected: _filtersExpanded,
                        onSelected: (v) => setState(() => _filtersExpanded = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('All'),
                        selected: _selectedReadFilter == 'ALL',
                        onSelected: (_) {
                          setState(() => _selectedReadFilter = 'ALL');
                          _loadNotifications(reset: true);
                        },
                      ),
                      ChoiceChip(
                        label: const Text('Unread'),
                        selected: _selectedReadFilter == 'UNREAD',
                        onSelected: (_) {
                          setState(() => _selectedReadFilter = 'UNREAD');
                          _loadNotifications(reset: true);
                        },
                      ),
                      ChoiceChip(
                        label: const Text('Activity'),
                        selected: _selectedType == 'activity',
                        onSelected: (v) {
                          setState(() => _selectedType = v ? 'activity' : 'ALL');
                          _loadNotifications(reset: true);
                        },
                      ),
                      ChoiceChip(
                        label: const Text('Asset Expiry'),
                        selected: _selectedType == 'asset_expiry',
                        onSelected: (v) {
                          setState(() => _selectedType = v ? 'asset_expiry' : 'ALL');
                          _loadNotifications(reset: true);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ListenableBuilder(
                    listenable: DevicePermissionService.instance,
                    builder: (permCtx, _) {
                      final permStatus = DevicePermissionService.instance.notifications;
                      final needsPerm = permStatus == AppDevicePermStatus.notDetermined ||
                          permStatus == AppDevicePermStatus.denied ||
                          permStatus == AppDevicePermStatus.permanentlyDenied;
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: needsPerm ? Colors.amber.shade50 : Colors.teal.shade50.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: needsPerm ? Colors.amber.shade300 : Colors.teal.shade200,
                          ),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _outsideNotifEnabled && !needsPerm
                                      ? Icons.notifications_active_outlined
                                      : Icons.notifications_paused_outlined,
                                  size: 17,
                                  color: needsPerm ? Colors.amber.shade900 : Colors.teal.shade800,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  needsPerm
                                      ? (permStatus == AppDevicePermStatus.permanentlyDenied
                                          ? 'System alerts blocked (${DevicePermissionService.statusLabel(permStatus)})'
                                          : 'Allow outside-app alerts')
                                      : 'Outside-app alerts: ${_outsideNotifEnabled ? "On" : "Paused"}',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (needsPerm)
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                    ),
                                    onPressed: () async {
                                      if (permStatus == AppDevicePermStatus.permanentlyDenied) {
                                        if (DevicePermissionService.isAndroidRuntime()) {
                                          await DevicePermissionService.instance.openDeviceAppSettings();
                                        }
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(LocalNotificationService.permissionGuidanceText()),
                                              duration: const Duration(seconds: 5),
                                            ),
                                          );
                                        }
                                      } else {
                                        final res = await DevicePermissionService.instance.requestPermission('notifications');
                                        if (mounted && (res == AppDevicePermStatus.denied || res == AppDevicePermStatus.permanentlyDenied)) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text(LocalNotificationService.permissionGuidanceText()),
                                              duration: const Duration(seconds: 5),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                    child: Text(
                                      permStatus == AppDevicePermStatus.permanentlyDenied
                                          ? (DevicePermissionService.isAndroidRuntime() ? 'Open Settings' : 'How to Enable')
                                          : 'Enable',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                Switch.adaptive(
                                  value: _outsideNotifEnabled,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  onChanged: (val) async {
                                    await LocalNotificationService.instance.setOutsideNotificationsEnabled(val);
                                    if (val && needsPerm && permStatus != AppDevicePermStatus.permanentlyDenied) {
                                      await DevicePermissionService.instance.requestPermission('notifications');
                                    }
                                    if (mounted) setState(() => _outsideNotifEnabled = val);
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (_filtersExpanded) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: 190,
                          child: AppStandardDropdown<String>(
                            value: moduleOptions.contains(_selectedModule)
                                ? _selectedModule
                                : 'ALL',
                            items: moduleOptions,
                            labelText: 'Module',
                            hintText: 'Select Module',
                            itemLabel: (m) => m == 'ALL' ? 'All Modules' : m,
                            onChanged: (v) {
                              setState(() => _selectedModule = v ?? 'ALL');
                              _loadNotifications(reset: true);
                            },
                          ),
                        ),
                        if (showCompanyFilter)
                          SizedBox(
                            width: 210,
                            child: AppStandardDropdown<int?>(
                              value: _selectedCompanyId,
                              items: <int?>[
                                null,
                                ...companies
                                    .map((c) => (c['id'] as num?)?.toInt())
                                    .whereType<int>(),
                              ],
                              labelText: 'Company',
                              hintText: 'All Authorized Companies',
                              itemLabel: (cid) {
                                if (cid == null) return 'All Authorized Companies';
                                final match = companies.firstWhere(
                                  (c) => (c['id'] as num?)?.toInt() == cid,
                                  orElse: () => {},
                                );
                                return match['name']?.toString() ?? 'Company $cid';
                              },
                              onChanged: (v) {
                                setState(() => _selectedCompanyId = v);
                                _loadNotifications(reset: true);
                              },
                            ),
                          ),
                        if (_availableActors.isNotEmpty)
                          SizedBox(
                            width: 185,
                            child: AppStandardDropdown<int?>(
                              value: _selectedActorId,
                              items: <int?>[
                                null,
                                ..._availableActors
                                    .map((a) => (a['id'] as num?)?.toInt())
                                    .whereType<int>(),
                              ],
                              labelText: 'Performed By',
                              hintText: 'Any User',
                              itemLabel: (aid) {
                                if (aid == null) return 'Any User';
                                final match = _availableActors.firstWhere(
                                  (a) => (a['id'] as num?)?.toInt() == aid,
                                  orElse: () => {},
                                );
                                return match['name']?.toString() ?? 'User $aid';
                              },
                              onChanged: (v) {
                                setState(() => _selectedActorId = v);
                                _loadNotifications(reset: true);
                              },
                            ),
                          ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.date_range, size: 16),
                          label: Text(
                            _fromDate != null && _toDate != null
                                ? '${FormatService.formatDate(_fromDate)} - ${FormatService.formatDate(_toDate)}'
                                : 'Date Range',
                          ),
                          onPressed: () async {
                            final picked = await showDateRangePicker(
                              context: context,
                              firstDate: DateTime(2022),
                              lastDate: DateTime.now().add(const Duration(days: 1)),
                              initialDateRange: _fromDate != null && _toDate != null
                                  ? DateTimeRange(start: _fromDate!, end: _toDate!)
                                  : null,
                            );
                            if (picked != null) {
                              setState(() {
                                _fromDate = picked.start;
                                _toDate = picked.end;
                              });
                              _loadNotifications(reset: true);
                            }
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.restart_alt, size: 16),
                          label: const Text('Reset'),
                          onPressed: _resetFilters,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Body
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.error_outline, size: 42, color: Colors.red),
                              const SizedBox(height: 10),
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: () => _loadNotifications(reset: true),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _items.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.notifications_none,
                                    size: 56,
                                    color: Colors.grey.shade400,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No notifications match the current filters.',
                                    style: TextStyle(
                                      color: Colors.grey.shade700,
                                      fontSize: 15,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: () => _loadNotifications(
                              reset: true,
                              syncExpiries: true,
                            ),
                            child: ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: _items.length + (_hasMore ? 1 : 0),
                              itemBuilder: (context, index) {
                                if (index >= _items.length) {
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    child: Center(
                                      child: _isLoadingMore
                                          ? const CircularProgressIndicator()
                                          : OutlinedButton.icon(
                                              icon: const Icon(Icons.expand_more),
                                              label: Text(
                                                'Load More (${_items.length} / $_total)',
                                              ),
                                              onPressed: () => _loadNotifications(reset: false),
                                            ),
                                    ),
                                  );
                                }

                                final item = _items[index];
                                final isRead = item['is_read'] == true;
                                final nType = (item['notification_type'] ?? '').toString();
                                final action = (item['action'] ?? '').toString();
                                final actionColor = _actionBadgeColor(action, nType);
                                final actorName = (item['actor_name'] ?? 'System').toString();
                                final module = (item['module'] ?? '').toString();
                                final section = (item['section'] ?? '').toString();
                                final entityName = (item['entity_name'] ?? '').toString();
                                final companyName = (item['company_name'] ?? '').toString();
                                final createdAt = item['created_at']?.toString() ?? '';
                                final changes = (item['changes'] as List<dynamic>? ?? [])
                                    .whereType<Map>()
                                    .map((e) => Map<String, dynamic>.from(e))
                                    .toList();

                                return Card(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  elevation: isRead ? 0.5 : 2,
                                  color: isRead
                                      ? null
                                      : Colors.teal.shade50.withValues(alpha: 0.45),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(
                                      color: isRead
                                          ? Theme.of(context).dividerColor
                                          : Colors.teal.shade300,
                                    ),
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => _handleTapNotification(item),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildLeadingAvatar(item, baseUrl),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  crossAxisAlignment: WrapCrossAlignment.center,
                                                  children: [
                                                    if (!isRead)
                                                      Container(
                                                        width: 8,
                                                        height: 8,
                                                        decoration: const BoxDecoration(
                                                          color: Colors.teal,
                                                          shape: BoxShape.circle,
                                                        ),
                                                      ),
                                                    Text(
                                                      actorName,
                                                      style: const TextStyle(
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 13.5,
                                                      ),
                                                    ),
                                                    if (action.isNotEmpty)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 2,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: actionColor.withValues(alpha: 0.12),
                                                          borderRadius: BorderRadius.circular(6),
                                                          border: Border.all(
                                                            color: actionColor.withValues(alpha: 0.35),
                                                          ),
                                                        ),
                                                        child: Text(
                                                          action,
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            fontWeight: FontWeight.bold,
                                                            color: actionColor,
                                                          ),
                                                        ),
                                                      ),
                                                    if (companyName.isNotEmpty)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: 7,
                                                          vertical: 2,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: Colors.indigo.shade50,
                                                          borderRadius: BorderRadius.circular(6),
                                                          border: Border.all(
                                                            color: Colors.indigo.shade200,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          companyName,
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: Colors.indigo.shade800,
                                                            fontWeight: FontWeight.w600,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  item['title']?.toString() ?? 'Notification',
                                                  style: TextStyle(
                                                    fontWeight: isRead ? FontWeight.w600 : FontWeight.bold,
                                                    fontSize: 14,
                                                  ),
                                                ),
                                                if ((item['message'] ?? '').toString().isNotEmpty) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    item['message'].toString(),
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      color: Colors.grey.shade800,
                                                    ),
                                                  ),
                                                ],
                                                if (changes.isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  Container(
                                                    padding: const EdgeInsets.all(8),
                                                    decoration: BoxDecoration(
                                                      color: Colors.grey.shade100,
                                                      borderRadius: BorderRadius.circular(8),
                                                    ),
                                                    child: Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: changes.take(5).map((ch) {
                                                        final f = ch['field']?.toString() ?? '';
                                                        final bef = ch['before']?.toString() ?? '—';
                                                        final aft = ch['after']?.toString() ?? '—';
                                                        return Padding(
                                                          padding: const EdgeInsets.only(bottom: 2),
                                                          child: Text(
                                                            '$f: $bef → $aft',
                                                            style: const TextStyle(fontSize: 11.5),
                                                          ),
                                                        );
                                                      }).toList(),
                                                    ),
                                                  ),
                                                ],
                                                const SizedBox(height: 6),
                                                Wrap(
                                                  spacing: 8,
                                                  runSpacing: 4,
                                                  crossAxisAlignment: WrapCrossAlignment.center,
                                                  children: [
                                                    if (module.isNotEmpty)
                                                      Text(
                                                        section.isNotEmpty && section != module
                                                            ? '$module • $section'
                                                            : module,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: Colors.teal.shade800,
                                                          fontWeight: FontWeight.w600,
                                                        ),
                                                      ),
                                                    if (entityName.isNotEmpty)
                                                      Text(
                                                        entityName,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: Colors.grey.shade700,
                                                        ),
                                                      ),
                                                    if (createdAt.isNotEmpty)
                                                      Text(
                                                        FormatService.formatDateTime(
                                                          createdAt,
                                                          fallback: createdAt,
                                                        ),
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          color: Colors.grey.shade600,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                if (!kIsWeb && nType == 'app_update') ...[
                                                  const SizedBox(height: 8),
                                                  FilledButton.icon(
                                                    icon: const Icon(Icons.system_update, size: 16),
                                                    label: const Text('Update Now'),
                                                    onPressed: () => checkAndPromptForAppUpdate(
                                                      context,
                                                      forceCheck: true,
                                                      showUpToDateToast: true,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                icon: Icon(
                                                  isRead
                                                      ? Icons.mark_email_unread_outlined
                                                      : Icons.mark_email_read_outlined,
                                                  size: 19,
                                                ),
                                                tooltip: isRead ? 'Mark Unread' : 'Mark Read',
                                                onPressed: () => _toggleRead(item),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.delete_outline, size: 19, color: Colors.red),
                                                tooltip: 'Dismiss Notification',
                                                onPressed: () => _deleteItem(item),
                                              ),
                                            ],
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
        ],
      ),
    );
  }
}
