import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../widgets/app_standard_dropdown.dart';
import 'access_denied_screen.dart';

/// Dedicated standalone page for Notification Action Configuration
/// (Settings & Configuration -> System -> Notification Configuration).
class NotificationConfigurationScreen extends StatelessWidget {
  const NotificationConfigurationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notification Configuration'),
      ),
      body: const SafeArea(
        child: NotificationConfigurationPanel(),
      ),
    );
  }
}

class NotificationConfigurationPanel extends StatefulWidget {
  const NotificationConfigurationPanel({super.key});

  @override
  State<NotificationConfigurationPanel> createState() => _NotificationConfigurationPanelState();
}

class _NotificationConfigurationPanelState extends State<NotificationConfigurationPanel> {
  List<Map<String, dynamic>> _orgs = [];
  int? _selectedOrgId;
  String _selectedScope = 'company';

  List<Map<String, dynamic>> _notifConfigs = [];
  List<Map<String, dynamic>> _notifMandatorySecurity = [];
  bool _notifLoading = true;
  bool _notifSaving = false;
  bool _notifDirty = false;
  String? _notifError;
  String _activeScopeFromServer = 'company';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  int? _extractOrgId(Map<String, dynamic> org) {
    final raw = org['id'] ?? org['organization_id'] ?? org['organisation_id'];
    return raw is int ? raw : int.tryParse(raw?.toString() ?? '');
  }

  String _orgDisplayName(Map<String, dynamic> org) {
    return org['org_name']?.toString() ??
        org['name']?.toString() ??
        'Organisation #${_extractOrgId(org) ?? ''}';
  }

  String _defaultScopeForUser(CompanyProvider company, int? orgId) {
    if (company.hasSuperAdminAuthority &&
        (company.isSystemLevelScope || company.currentCompanyId == null)) {
      return 'system';
    }
    if ((company.isOrgAdmin || company.hasSuperAdminAuthority) &&
        orgId != null &&
        orgId > 0 &&
        (company.currentCompanyId == null || company.isSystemLevelScope || company.isOrgAdmin)) {
      return 'organisation';
    }
    if (company.currentCompanyId != null && company.currentCompanyId! > 0) {
      return 'company';
    }
    if (orgId != null && orgId > 0) return 'organisation';
    return company.hasSuperAdminAuthority ? 'system' : 'company';
  }

  Future<void> _init() async {
    if (!mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);

    List<Map<String, dynamic>> orgs = List<Map<String, dynamic>>.from(company.availableOrganisations);
    if (orgs.isEmpty || company.hasSuperAdminAuthority) {
      try {
        final fetched = await api.fetchOrganisations();
        if (fetched.isNotEmpty) orgs = fetched;
      } catch (_) {}
    }

    int? activeOrg = company.currentOrgId;
    if ((activeOrg == null || activeOrg <= 0) && orgs.isNotEmpty) {
      activeOrg = _extractOrgId(orgs.first);
    }

    final initialScope = _defaultScopeForUser(company, activeOrg);
    if (!mounted) return;
    setState(() {
      _orgs = orgs;
      _selectedOrgId = activeOrg;
      _selectedScope = initialScope;
      _activeScopeFromServer = initialScope;
    });
    await _loadNotificationConfigs();
  }

  Future<void> _loadNotificationConfigs() async {
    if (!mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() {
      _notifLoading = true;
      _notifError = null;
    });
    try {
      final res = await api.getNotificationActionConfigs(
        scope: _selectedScope,
        organisationId: _selectedOrgId,
        companyId: company.currentCompanyId,
      );
      if (!mounted) return;
      final rawItems = (res?['items'] as List?) ?? [];
      final rawSec = (res?['mandatory_security'] as List?) ?? [];
      setState(() {
        _activeScopeFromServer = (res?['scope'] ?? _selectedScope).toString();
        _notifConfigs = rawItems
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _notifMandatorySecurity = rawSec
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _notifDirty = false;
        _notifLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _notifLoading = false;
        _notifError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _saveNotificationConfigs() async {
    if (!mounted || _notifConfigs.isEmpty) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() {
      _notifSaving = true;
      _notifError = null;
    });
    try {
      final payload = _notifConfigs
          .map((it) => {
                'action_key': it['action_key'],
                'enabled': it['enabled'] == true,
              })
          .toList();
      final res = await api.saveNotificationActionConfigs(
        scope: _activeScopeFromServer,
        organisationId: _selectedOrgId,
        companyId: company.currentCompanyId,
        items: payload,
      );
      if (!mounted) return;
      final rawItems = (res?['items'] as List?) ?? [];
      setState(() {
        if (rawItems.isNotEmpty) {
          _notifConfigs = rawItems
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
        _notifDirty = false;
        _notifSaving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Notification settings saved and active immediately.'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _notifSaving = false;
        _notifError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  bool _canView(CompanyProvider company) {
    return company.isSuperAdmin ||
        company.hasSuperAdminAuthority ||
        company.hasPermission('settings.notification_config', 'view') ||
        company.hasPermission('settings.notification_config', 'manage') ||
        company.hasPermission('settings.global_preferences', 'manage') ||
        company.hasPermission('settings.preferences', 'view') ||
        company.hasPermission('settings.preferences', 'manage');
  }

  bool _canManage(CompanyProvider company) {
    if (company.isReadOnly) return false;
    return company.isSuperAdmin ||
        company.hasSuperAdminAuthority ||
        company.hasPermission('settings.notification_config', 'manage') ||
        company.hasPermission('settings.global_preferences', 'manage') ||
        (!company.hasPermission('settings.notification_config', 'view') &&
            company.hasPermission('settings.preferences', 'manage'));
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final isSysAdmin = company.hasSuperAdminAuthority || company.isSuperAdmin;

    if (!_canView(company)) {
      return const AccessDeniedScreen(module: 'Notification Configuration');
    }

    final canManageNotifCfg = _canManage(company);
    final hasOrgScope = (isSysAdmin || company.isOrgAdmin) && (_selectedOrgId != null && _selectedOrgId! > 0 || _orgs.isNotEmpty);
    final hasCompanyScope = company.currentCompanyId != null && company.currentCompanyId! > 0;

    final availableScopes = <String>[
      if (isSysAdmin) 'system',
      if (hasOrgScope) 'organisation',
      if (hasCompanyScope) 'company',
    ];
    if (availableScopes.isEmpty) {
      availableScopes.add(_selectedScope);
    }
    final effSelectedScope = availableScopes.contains(_selectedScope) ? _selectedScope : availableScopes.first;

    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final it in _notifConfigs) {
      final mod = (it['module'] ?? 'General').toString();
      grouped.putIfAbsent(mod, () => []).add(it);
    }
    final allEnabled = _notifConfigs.isNotEmpty &&
        _notifConfigs.every((it) => it['enabled'] == true);
    final scopeLabel = _activeScopeFromServer == 'system'
        ? 'System Defaults'
        : (_activeScopeFromServer == 'organisation' ? 'Organization Scope' : 'Company Scope');
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SingleChildScrollView(
      key: const Key('notification_configuration_page'),
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Card(
                elevation: 0,
                color: isDark ? Theme.of(context).cardColor : Colors.teal.shade50,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: isDark ? Colors.teal.shade800 : Colors.teal.shade200,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.notifications_active_outlined,
                            color: isDark ? Colors.teal.shade200 : Colors.teal.shade800,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Notification Configuration',
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh Notification Configuration',
                            onPressed: _notifLoading ? null : _loadNotificationConfigs,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Control which business actions across Trakly generate in-app and external push notifications. Changes apply immediately on save.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Scope & Organisation selection (when multi-scope applies)
              if (availableScopes.length > 1 || (effSelectedScope == 'organisation' && _orgs.length > 1))
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (availableScopes.length > 1)
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: availableScopes.map((sc) {
                              final label = sc == 'system'
                                  ? 'System Defaults'
                                  : (sc == 'organisation' ? 'Organization' : 'Company (${company.companyName ?? 'Selected'})');
                              return ChoiceChip(
                                key: Key('notif_scope_chip_$sc'),
                                label: Text(label),
                                selected: effSelectedScope == sc,
                                onSelected: _notifLoading || _notifSaving
                                    ? null
                                    : (sel) {
                                        if (sel && _selectedScope != sc) {
                                          setState(() => _selectedScope = sc);
                                          _loadNotificationConfigs();
                                        }
                                      },
                              );
                            }).toList(),
                          ),
                        if (effSelectedScope == 'organisation' && _orgs.isNotEmpty)
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
                            child: AppStandardDropdown<int>(
                              value: _orgs.any((o) => _extractOrgId(o) == _selectedOrgId)
                                  ? _selectedOrgId
                                  : null,
                              items: _orgs
                                  .map((o) => _extractOrgId(o))
                                  .whereType<int>()
                                  .toList(),
                              itemLabel: (id) {
                                final match = _orgs.firstWhere(
                                  (o) => _extractOrgId(o) == id,
                                  orElse: () => <String, dynamic>{},
                                );
                                return _orgDisplayName(match);
                              },
                              labelText: 'Target Organization',
                              onChanged: (_notifLoading || _notifSaving)
                                  ? null
                                  : (orgId) {
                                      if (orgId != null) {
                                        setState(() => _selectedOrgId = orgId);
                                        _loadNotificationConfigs();
                                      }
                                    },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // Main Controls Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Chip(
                            avatar: const Icon(Icons.layers_outlined, size: 15),
                            label: Text(
                              scopeLabel,
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          if (canManageNotifCfg)
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  key: const Key('notif_cfg_select_all_btn'),
                                  onPressed: _notifConfigs.isEmpty || _notifSaving
                                      ? null
                                      : () {
                                          setState(() {
                                            for (final it in _notifConfigs) {
                                              it['enabled'] = !allEnabled;
                                            }
                                            _notifDirty = true;
                                          });
                                        },
                                  icon: Icon(allEnabled ? Icons.deselect : Icons.select_all, size: 16),
                                  label: Text(allEnabled ? 'Deselect All' : 'Select All'),
                                ),
                                FilledButton.icon(
                                  key: const Key('notif_cfg_save_btn'),
                                  style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
                                  onPressed: (!_notifDirty || _notifSaving) ? null : _saveNotificationConfigs,
                                  icon: _notifSaving
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Icon(Icons.save_outlined, size: 16),
                                  label: Text(_notifSaving ? 'Saving...' : 'Save Notifications'),
                                ),
                              ],
                            ),
                        ],
                      ),
                      if (!canManageNotifCfg) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: const Text(
                            'Read-only access: your role allows viewing Notification Configuration without editing it.',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                      if (_notifError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline, size: 16, color: Colors.red),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _notifError!,
                                  style: TextStyle(fontSize: 12, color: Colors.red.shade800),
                                ),
                              ),
                              TextButton(
                                onPressed: _loadNotificationConfigs,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (_notifLoading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else ...[
                        const SizedBox(height: 12),
                        if (grouped.isEmpty && _notifError == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(child: Text('No configurable notification actions found.')),
                          ),
                        ...grouped.entries.map((entry) {
                          final modName = entry.key;
                          final actions = entry.value;
                          final modAllEnabled = actions.every((a) => a['enabled'] == true);
                          final modEnabledCount = actions.where((a) => a['enabled'] == true).length;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.teal.withValues(alpha: 0.08),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '$modName ($modEnabledCount/${actions.length})',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                        ),
                                      ),
                                      Switch(
                                        key: Key(
                                          'notif_mod_toggle_${modName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}',
                                        ),
                                        value: modAllEnabled,
                                        onChanged: canManageNotifCfg && !_notifSaving
                                            ? (val) {
                                                setState(() {
                                                  for (final a in actions) {
                                                    a['enabled'] = val;
                                                  }
                                                  _notifDirty = true;
                                                });
                                              }
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                                const Divider(height: 1),
                                ...actions.map((act) {
                                  final key = (act['action_key'] ?? '').toString();
                                  final enabled = act['enabled'] == true;
                                  return SwitchListTile(
                                    key: Key('notif_action_toggle_$key'),
                                    dense: true,
                                    value: enabled,
                                    onChanged: canManageNotifCfg && !_notifSaving
                                        ? (val) {
                                            setState(() {
                                              act['enabled'] = val;
                                              _notifDirty = true;
                                            });
                                          }
                                        : null,
                                    title: Text(
                                      '${act['section'] ?? ''} → ${act['label'] ?? ''}',
                                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                    subtitle: (act['description']?.toString().isNotEmpty == true)
                                        ? Text(
                                            act['description'].toString(),
                                            style: const TextStyle(fontSize: 11.5),
                                          )
                                        : null,
                                  );
                                }),
                              ],
                            ),
                          );
                        }),
                        if (_notifMandatorySecurity.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.blueGrey.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.blueGrey.shade200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.security, size: 17, color: Colors.blueGrey),
                                    SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Mandatory Security & Governance Notifications (Always Enabled)',
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                ..._notifMandatorySecurity.map(
                                  (s) => Padding(
                                    padding: const EdgeInsets.only(bottom: 3),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.lock_outline, size: 13, color: Colors.blueGrey),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '${s['label'] ?? ''}: ${s['description'] ?? ''}',
                                            style: const TextStyle(fontSize: 11.5),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
