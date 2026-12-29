import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/calculation_service.dart';
import '../services/format_service.dart';
import '../widgets/app_standard_dropdown.dart';

/// Expanded settings panel covering Data & Currency Format, Appearance (A–E),
/// Live Preview, Reset to Default, and Global Admin / Organisation sync.
class FormatSettingsPanel extends StatefulWidget {
  final bool focusNotifications;

  const FormatSettingsPanel({super.key, this.focusNotifications = false});

  @override
  State<FormatSettingsPanel> createState() => _FormatSettingsPanelState();
}

class _FormatSettingsPanelState extends State<FormatSettingsPanel> {
  static const List<Color> _swatchPalette = [
    Color(0xFF1A237E),
    Color(0xFF4F46E5),
    Color(0xFF0F766E),
    Color(0xFF0D9488),
    Color(0xFF0284C7),
    Color(0xFF2563EB),
    Color(0xFF7C3AED),
    Color(0xFFB91C1C),
    Color(0xFFC2410C),
    Color(0xFF15803D),
    Color(0xFF111827),
    Color(0xFF334155),
    Color(0xFF64748B),
    Color(0xFFD1D5DB),
    Color(0xFFE2E8F0),
    Color(0xFFEEF2FF),
    Color(0xFFDBEAFE),
    Color(0xFFF1F5F9),
    Color(0xFFF4F7FA),
    Color(0xFFFFFBEB),
    Color(0xFFFFFFFF),
    Color(0xFF0F172A),
    Color(0xFF1E293B),
  ];

  List<Map<String, dynamic>> _orgs = [];
  int? _selectedOrgId;
  bool _applyGlobally = false;
  bool _globalEnforcedOnServer = false;
  bool _livePreviewEnabled = false;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  late Map<String, dynamic> _draft;
  DateTime _samplePickedDate = DateTime(2026, 12, 14, 14, 30);

  // Notification Action Configuration state
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _notifSectionKey = GlobalKey();
  List<Map<String, dynamic>> _notifConfigs = [];
  List<Map<String, dynamic>> _notifMandatorySecurity = [];
  bool _notifLoading = false;
  bool _notifSaving = false;
  bool _notifDirty = false;
  String? _notifError;
  String _notifScope = 'company';

  @override
  void initState() {
    super.initState();
    _draft = FormatService.defaultPreferencesMap();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    if (_livePreviewEnabled) {
      FormatService.instance.cancelPreview();
    }
    super.dispose();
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

  void _loadMapIntoDraft(Map<String, dynamic>? src) {
    final next = FormatService.defaultPreferencesMap();
    if (src != null) {
      for (final e in src.entries) {
        if (next.containsKey(e.key) && e.value != null) {
          next[e.key] = e.value;
        }
      }
    }
    final rawRules = (src != null && src['round_off_rules'] is Map)
        ? Map<String, dynamic>.from(src['round_off_rules'] as Map)
        : <String, dynamic>{};
    final defaults = FormatService.defaultRoundOffRules();
    final normRules = <String, Map<String, String>>{};
    for (final rk in defaults.keys) {
      final rule = (rawRules[rk] is Map)
          ? FormatService.normalizeRoundOffRule(rawRules[rk], key: rk, fallback: defaults[rk])
          : FormatService.normalizeRoundOffRule(src?[rk], key: rk, fallback: defaults[rk]);
      normRules[rk] = rule;
      next[rk] = FormatService.ruleToLegacyMode(rule);
    }
    next['round_off_rules'] = normRules;
    _draft = next;
  }

  Future<void> _init() async {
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

    bool globalEnf = (company.globalFormatSettings?['global_enforced'] == true) ||
        FormatService.instance.globalEnforced;
    Map<String, dynamic>? loadedPrefs;

    // Check global config from API when available
    try {
      final g = await api.getGlobalFormatSettings();
      if (g['global_enforced'] == true) {
        globalEnf = true;
        final gp = g['preferences'] is Map ? Map<String, dynamic>.from(g['preferences'] as Map) : null;
        loadedPrefs = {
          ...?gp,
          if (g['date_format'] != null) 'date_format': g['date_format'],
          if (g['currency_symbol'] != null) 'currency_symbol': g['currency_symbol'],
          if (g['currency_code'] != null) 'currency_code': g['currency_code'],
        };
      }
    } catch (_) {}

    if (loadedPrefs == null && activeOrg != null && activeOrg > 0) {
      try {
        final remote = await api.getOrganizationFormatSettings(activeOrg);
        if (remote['global_enforced'] == true) globalEnf = true;
        final rp = remote['preferences'] is Map ? Map<String, dynamic>.from(remote['preferences'] as Map) : null;
        loadedPrefs = {
          ...?rp,
          if (remote['date_format'] != null) 'date_format': remote['date_format'],
          if (remote['currency_symbol'] != null) 'currency_symbol': remote['currency_symbol'],
          if (remote['currency_code'] != null) 'currency_code': remote['currency_code'],
        };
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _orgs = orgs;
      _selectedOrgId = activeOrg;
      _globalEnforcedOnServer = globalEnf;
      _applyGlobally = company.hasSuperAdminAuthority && (company.isSystemLevelScope || globalEnf);
      if (loadedPrefs != null) {
        _loadMapIntoDraft(loadedPrefs);
      } else {
        _loadMapIntoDraft(FormatService.instance.toPreferencesMap());
      }
      _isLoading = false;
    });
    await _loadNotificationConfigs();
    if (widget.focusNotifications && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNotificationConfig());
    }
  }

  void _scrollToNotificationConfig() {
    final ctx = _notifSectionKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  String _resolveNotificationScope(CompanyProvider company) {
    if (company.hasSuperAdminAuthority && _applyGlobally) return 'system';
    if ((company.isOrgAdmin || company.hasSuperAdminAuthority) &&
        (_selectedOrgId != null && _selectedOrgId! > 0) &&
        (company.currentCompanyId == null || company.isSystemLevelScope || company.isOrgAdmin)) {
      return 'organisation';
    }
    if (company.currentCompanyId != null && company.currentCompanyId! > 0) {
      return 'company';
    }
    if (_selectedOrgId != null && _selectedOrgId! > 0) return 'organisation';
    return company.hasSuperAdminAuthority ? 'system' : 'company';
  }

  Future<void> _loadNotificationConfigs() async {
    if (!mounted) return;
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final scope = _resolveNotificationScope(company);
    setState(() {
      _notifLoading = true;
      _notifError = null;
      _notifScope = scope;
    });
    try {
      final res = await api.getNotificationActionConfigs(
        scope: scope,
        organisationId: _selectedOrgId,
        companyId: company.currentCompanyId,
      );
      if (!mounted) return;
      final rawItems = (res?['items'] as List?) ?? [];
      final rawSec = (res?['mandatory_security'] as List?) ?? [];
      setState(() {
        _notifScope = (res?['scope'] ?? scope).toString();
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
        scope: _notifScope,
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

  Future<void> _onOrgChanged(int orgId) async {
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() {
      _selectedOrgId = orgId;
      _isLoading = true;
      _error = null;
    });
    try {
      final remote = await api.getOrganizationFormatSettings(orgId);
      final rp = remote['preferences'] is Map ? Map<String, dynamic>.from(remote['preferences'] as Map) : null;
      if (!mounted) return;
      setState(() {
        _globalEnforcedOnServer = remote['global_enforced'] == true;
        _loadMapIntoDraft({
          ...?rp,
          if (remote['date_format'] != null) 'date_format': remote['date_format'],
          if (remote['currency_symbol'] != null) 'currency_symbol': remote['currency_symbol'],
          if (remote['currency_code'] != null) 'currency_code': remote['currency_code'],
        });
        _isLoading = false;
      });
      if (_livePreviewEnabled) {
        FormatService.instance.startPreview(_draft);
      }
      _loadNotificationConfigs();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  static const Set<String> _appearanceKeys = {
    'font_family',
    'font_size',
    'font_weight',
    'font_style',
    'font_color',
    'background_color',
    'primary_color',
    'secondary_color',
    'accent_color',
    'button_color',
    'border_color',
    'input_field_background',
    'table_header_background',
    'table_row_background',
    'selected_row_color',
    'hover_color',
    'sidebar_width',
    'table_density',
    'table_row_height',
    'button_size',
    'input_field_size',
    'border_radius',
    'content_spacing',
    'table_alternating_rows',
    'sticky_table_headers',
    'theme_mode',
    'high_contrast_mode',
    'tooltip_enabled',
    'reduced_motion',
    'larger_text_mode',
  };

  void _updateRoundOffRule(
    String prefKey, {
    String? mode,
    String? precision,
    String? method,
  }) {
    final rawRules = _draft['round_off_rules'] is Map
        ? Map<String, dynamic>.from(_draft['round_off_rules'] as Map)
        : <String, dynamic>{};
    final current = FormatService.normalizeRoundOffRule(
      rawRules[prefKey] ?? _draft[prefKey],
      key: prefKey,
    );
    final updated = FormatService.normalizeRoundOffRule({
      'mode': mode ?? current['mode'],
      'precision': precision ?? current['precision'],
      'method': method ?? current['method'],
    }, key: prefKey);
    rawRules[prefKey] = updated;
    setState(() {
      _draft['round_off_rules'] = rawRules;
      _draft[prefKey] = FormatService.ruleToLegacyMode(updated);
      _error = null;
    });
    if (_livePreviewEnabled) {
      FormatService.instance.startPreview(_draft);
    }
  }

  void _updateDraft(String key, dynamic value) {
    final bool isThemeChange = key == 'theme_mode';
    setState(() {
      _draft[key] = value;
      if (_appearanceKeys.contains(key)) {
        _draft['use_default_theme'] = false;
      }
      if (isThemeChange) {
        _livePreviewEnabled = true;
      }
      _error = null;
    });
    if (_livePreviewEnabled) {
      FormatService.instance.startPreview(_draft);
    }
  }

  void _toggleLivePreview(bool enabled) {
    setState(() => _livePreviewEnabled = enabled);
    if (enabled) {
      FormatService.instance.startPreview(_draft);
    } else {
      FormatService.instance.cancelPreview();
    }
  }

  Future<void> _resetToDefault() async {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final isSysAdmin = company.hasSuperAdminAuthority;

    final defaults = FormatService.defaultPreferencesMap();
    setState(() {
      _draft = defaults;
      _livePreviewEnabled = false;
      _isSaving = true;
      _error = null;
    });

    await FormatService.instance.resetToDefaults(
      orgId: _selectedOrgId ?? company.currentOrgId,
      clearGlobal: isSysAdmin || _applyGlobally,
    );

    // Best-effort persist default old format back to backend
    try {
      if ((_applyGlobally || isSysAdmin) && isSysAdmin) {
        await company.updateGlobalFormatSettings(
          api,
          dateFormat: FormatService.defaultDateFormat,
          currencySymbol: FormatService.defaultCurrencySymbol,
          currencyCode: FormatService.defaultCurrencyCode,
          preferences: defaults,
          resetToDefault: true,
          fallbackOrgs: _orgs,
        );
      } else if (_selectedOrgId != null) {
        await company.updateOrgFormatSettings(
          api,
          orgId: _selectedOrgId!,
          dateFormat: FormatService.defaultDateFormat,
          currencySymbol: FormatService.defaultCurrencySymbol,
          currencyCode: FormatService.defaultCurrencyCode,
          preferences: defaults,
        );
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() => _isSaving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Reset to original default format (DD/MM/YYYY, ₹, Teal theme) and applied!'),
        backgroundColor: Colors.teal.shade700,
      ),
    );
  }

  Future<void> _save() async {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final isSysAdmin = company.hasSuperAdminAuthority;

    if (!_applyGlobally && _selectedOrgId == null) {
      setState(() => _error = 'Please select an organisation or enable Global Application.');
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    final fmt = _draft['date_format']?.toString() ?? FormatService.defaultDateFormat;
    final sym = _draft['currency_symbol']?.toString() ?? FormatService.defaultCurrencySymbol;
    final code = _draft['currency_code']?.toString() ?? FormatService.defaultCurrencyCode;

    try {
      if (_applyGlobally && isSysAdmin) {
        await company.updateGlobalFormatSettings(
          api,
          dateFormat: fmt,
          currencySymbol: sym,
          currencyCode: code,
          preferences: _draft,
          fallbackOrgs: _orgs,
        );
        _globalEnforcedOnServer = true;
      } else {
        await company.updateOrgFormatSettings(
          api,
          orgId: _selectedOrgId!,
          dateFormat: fmt,
          currencySymbol: sym,
          currencyCode: code,
          preferences: _draft,
          applyGlobally: _applyGlobally && isSysAdmin,
        );
      }

      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _livePreviewEnabled = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (_applyGlobally && isSysAdmin)
                ? 'Global Format & Appearance applied to ALL organisations!'
                : 'Saved: $fmt • $sym ($code) & Appearance settings',
          ),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _isSaving = false;
        _error = msg;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save format settings: $msg'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _pickColor(String key, String label) async {
    final current = FormatService.parseHexColor(_draft[key]?.toString(), Colors.teal);
    final resolvedColor = await showDialog<Color>(
      context: context,
      builder: (_) => _ColorPickerDialog(
        label: label,
        initialColor: current,
        palette: _swatchPalette,
      ),
    );
    if (resolvedColor == null || !mounted) return;
    setState(() {
      _draft['use_default_theme'] = false;
      _draft[key] = FormatService.colorToHex(resolvedColor);
      _livePreviewEnabled = true;
      _error = null;
    });
    FormatService.instance.startPreview(_draft);
  }

  Future<void> _testDatePicker() async {
    // Temporarily preview the selected dateFormat if not already live-previewing
    final wasPreviewing = _livePreviewEnabled;
    if (!wasPreviewing) {
      FormatService.instance.startPreview(_draft);
    }
    final picked = await showDatePicker(
      context: context,
      initialDate: _samplePickedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (!wasPreviewing) {
      FormatService.instance.cancelPreview();
    }
    if (picked != null && mounted) {
      setState(() => _samplePickedDate = picked);
    }
  }

  Widget _responsiveGrid(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 900 ? 3 : (constraints.maxWidth >= 640 ? 2 : 1);
        if (cols == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                children[i],
                if (i < children.length - 1) const SizedBox(height: 10),
              ],
            ],
          );
        }
        final itemWidth = (constraints.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 10,
          children: children.map((w) => SizedBox(width: itemWidth, child: w)).toList(),
        );
      },
    );
  }

  Widget _buildColorTile(String key, String label) {
    final hex = _draft[key]?.toString() ?? '#FFFFFF';
    final color = FormatService.parseHexColor(hex, Colors.white);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return InkWell(
      onTap: () => _pickColor(key, label),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: isDark ? theme.colorScheme.outline : Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
          color: theme.cardColor,
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: isDark ? Colors.white54 : Colors.grey.shade400),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface), overflow: TextOverflow.ellipsis),
                  Text(hex, style: TextStyle(fontSize: 11, color: isDark ? Colors.grey.shade300 : Colors.grey.shade600)),
                ],
              ),
            ),
            Icon(Icons.colorize, size: 16, color: isDark ? Colors.grey.shade300 : Colors.grey),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final isSysAdmin = company.hasSuperAdminAuthority;
    final lockedByGlobal = _globalEnforcedOnServer && !isSysAdmin;

    if (_isLoading) {
      return const Center(
        child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()),
      );
    }

    final currentFmt = _draft['date_format']?.toString() ?? FormatService.defaultDateFormat;
    final currentCode = _draft['currency_code']?.toString() ?? FormatService.defaultCurrencyCode;
    final matchedCurrency = FormatService.supportedCurrencies.firstWhere(
      (c) => c['code'] == currentCode,
      orElse: () => FormatService.supportedCurrencies.first,
    );

    final sampleFormattedDate = FormatService.formatDateWithPattern(_samplePickedDate, currentFmt);
    final previewTime = (_draft['time_format'] == '24h')
        ? DateFormat('HH:mm').format(_samplePickedDate)
        : DateFormat('hh:mm a').format(_samplePickedDate);

    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final canSeeNotifShortcut = isSysAdmin ||
            company.hasPermission('settings.notification_config', 'view') ||
            company.hasPermission('settings.notification_config', 'manage') ||
            company.hasPermission('settings.preferences', 'view') ||
            company.hasPermission('settings.preferences', 'manage') ||
            company.hasPermission('settings.global_preferences', 'manage');
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
        if (canSeeNotifShortcut)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              elevation: 0,
              color: Colors.teal.withValues(alpha: 0.08),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.teal.shade200),
              ),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.notifications_active_outlined, color: Colors.teal.shade700),
                title: const Text(
                  'Notification Rules & Action Alerts',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
                subtitle: const Text(
                  'Configure which business actions in each module trigger notifications.',
                  style: TextStyle(fontSize: 11.5),
                ),
                trailing: OutlinedButton(
                  key: const Key('jump_to_notif_cfg_btn'),
                  onPressed: _scrollToNotificationConfig,
                  child: const Text('Configure'),
                ),
                onTap: _scrollToNotificationConfig,
              ),
            ),
          ),
        Card(
          elevation: 0,
          color: Theme.of(context).brightness == Brightness.dark
              ? Theme.of(context).cardColor
              : Colors.indigo.shade50,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.tune,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Theme.of(context).colorScheme.primary
                          : Colors.indigo.shade800,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Format & Appearance',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Configure Data, Currency, Fonts, Colours, Layout, Theme & Accessibility across Trakly.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.grey.shade300
                        : Colors.grey.shade700,
                  ),
                ),
                if (!lockedByGlobal) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isSaving ? null : _resetToDefault,
                        icon: const Icon(Icons.restart_alt, size: 18),
                        label: const Text('Reset to Default'),
                      ),
                      ElevatedButton.icon(
                        onPressed: _isSaving ? null : _save,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.save, size: 18),
                        label: Text(_isSaving ? 'Saving...' : 'Save Format Settings'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (isSysAdmin) ...[
          Card(
            child: SwitchListTile(
              title: const Text('Apply Globally to All Organizations & Companies', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              subtitle: const Text(
                'Global Admin priority: pushes settings to every existing organization and auto-applies to newly created ones.',
                style: TextStyle(fontSize: 12),
              ),
              secondary: Icon(Icons.public, color: _applyGlobally ? Colors.indigo : Colors.grey),
              value: _applyGlobally,
              onChanged: (val) => setState(() => _applyGlobally = val),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (lockedByGlobal) ...[
          Builder(
            builder: (ctx) {
              final dark = Theme.of(ctx).brightness == Brightness.dark;
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: dark ? Colors.amber.shade900.withValues(alpha: 0.3) : Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: dark ? Colors.amber.shade600 : Colors.amber.shade300),
                ),
                child: Row(
                  children: [
                    Icon(Icons.admin_panel_settings, color: dark ? Colors.amber.shade300 : Colors.amber.shade800),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Managed Globally by System Administrator. Global settings currently take priority across all organizations.',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: dark ? Colors.amber.shade100 : Colors.black87,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 10),
        ],

        if (_error != null) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.red.shade200),
            ),
            child: Text(_error!, style: TextStyle(color: Colors.red.shade800, fontSize: 12.5)),
          ),
          const SizedBox(height: 10),
        ],

        if (_orgs.isNotEmpty && !_applyGlobally) ...[
          AppStandardDropdown<int>(
            value: _orgs.any((o) => _extractOrgId(o) == _selectedOrgId) ? _selectedOrgId : null,
            items: _orgs.map((org) => _extractOrgId(org)).whereType<int>().toList(),
            labelText: 'Organisation',
            hintText: 'Select Organisation',
            prefixIcon: Icons.corporate_fare,
            itemLabel: (oid) {
              final org = _orgs.firstWhere(
                (o) => _extractOrgId(o) == oid,
                orElse: () => {},
              );
              return _orgDisplayName(org);
            },
            onChanged: (val) {
              if (val != null) _onOrgChanged(val);
            },
          ),
          const SizedBox(height: 12),
        ],

        // --- SECTION 1: DATA & CURRENCY ---
        _SettingsSectionCard(
          title: 'Data & Currency Format',
          icon: Icons.currency_exchange,
          initiallyExpanded: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _responsiveGrid([
                AppStandardDropdown<String>(
                  value: FormatService.supportedDateFormats.containsKey(currentFmt)
                      ? currentFmt
                      : FormatService.defaultDateFormat,
                  items: FormatService.supportedDateFormats.keys.toList(),
                  labelText: 'Date Format',
                  hintText: 'Select Date Format',
                  prefixIcon: Icons.calendar_month,
                  enabled: !lockedByGlobal,
                  itemLabel: (k) => FormatService.supportedDateFormats[k] ?? k,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('date_format', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedTimeFormats.contains(_draft['time_format'])
                      ? _draft['time_format']?.toString()
                      : '12h',
                  items: FormatService.supportedTimeFormats,
                  labelText: 'Time Format',
                  hintText: 'Select Time Format',
                  prefixIcon: Icons.schedule,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (v) => v == '24h' ? '24-Hour (14:30)' : '12-Hour (02:30 PM)',
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('time_format', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: matchedCurrency['code'],
                  items: FormatService.supportedCurrencies.map((c) => c['code']!).toList(),
                  labelText: 'Currency Symbol & Code',
                  hintText: 'Select Currency',
                  prefixIcon: Icons.payments,
                  enabled: !lockedByGlobal,
                  itemLabel: (code) {
                    final sel = FormatService.supportedCurrencies.firstWhere(
                      (c) => c['code'] == code,
                      orElse: () => {'label': code},
                    );
                    return sel['label']!;
                  },
                  onChanged: lockedByGlobal
                      ? null
                      : (val) {
                          if (val == null) return;
                          final sel = FormatService.supportedCurrencies.firstWhere(
                            (c) => c['code'] == val,
                            orElse: () => FormatService.supportedCurrencies.first,
                          );
                          setState(() {
                            _draft['currency_code'] = sel['code']!;
                            _draft['currency_symbol'] = sel['symbol']!;
                          });
                          if (_livePreviewEnabled) FormatService.instance.startPreview(_draft);
                        },
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedCurrencyPositions.contains(_draft['currency_position'])
                      ? _draft['currency_position']?.toString()
                      : 'before',
                  items: FormatService.supportedCurrencyPositions,
                  labelText: 'Currency Position',
                  hintText: 'Select Currency Position',
                  prefixIcon: Icons.swap_horiz,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (v) => v == 'after' ? 'After Amount (100.00 ₹)' : 'Before Amount (₹100.00)',
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('currency_position', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedNumberFormats.contains(_draft['number_format'])
                      ? _draft['number_format']?.toString()
                      : 'indian',
                  items: FormatService.supportedNumberFormats,
                  labelText: 'Number Format',
                  hintText: 'Select Number Format',
                  prefixIcon: Icons.format_list_numbered,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (v) => v == 'international' ? 'International (125,000.00)' : 'Indian (1,25,000.00)',
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('number_format', val) : null,
                ),
                AppStandardDropdown<int>(
                  value: (_draft['decimal_precision'] is num)
                      ? (_draft['decimal_precision'] as num).toInt().clamp(0, 6)
                      : 2,
                  items: const [0, 1, 2, 3, 4],
                  labelText: 'Decimal Precision',
                  hintText: 'Select Decimal Precision',
                  prefixIcon: Icons.exposure_plus_2,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (d) => '$d decimal places',
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('decimal_precision', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedThousandSeparators.contains(_draft['thousand_separator'])
                      ? _draft['thousand_separator']?.toString()
                      : '',
                  items: FormatService.supportedThousandSeparators,
                  labelText: 'Thousand Separator',
                  hintText: 'Select Separator',
                  prefixIcon: Icons.space_bar,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (s) {
                    if (s == ',') return 'Comma (1,250.00)';
                    if (s == '.') return 'Dot (1.250.00)';
                    if (s == ' ') return 'Space (1 250.00)';
                    return 'None (1250.00)';
                  },
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('thousand_separator', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedNegativeFormats.contains(_draft['negative_number_format'])
                      ? _draft['negative_number_format']?.toString()
                      : '-1,000',
                  items: FormatService.supportedNegativeFormats,
                  labelText: 'Negative Number Format',
                  hintText: 'Select Negative Format',
                  prefixIcon: Icons.remove_circle_outline,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('negative_number_format', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedWeightUnits.contains(_draft['weight_unit'])
                      ? _draft['weight_unit']?.toString()
                      : 'kg',
                  items: FormatService.supportedWeightUnits,
                  labelText: 'Default Weight Unit',
                  hintText: 'Select Weight Unit',
                  prefixIcon: Icons.scale,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('weight_unit', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedQuantityUnits.contains(_draft['quantity_unit'])
                      ? _draft['quantity_unit']?.toString()
                      : 'Nos',
                  items: FormatService.supportedQuantityUnits,
                  labelText: 'Default Quantity Unit',
                  hintText: 'Select Quantity Unit',
                  prefixIcon: Icons.inventory_2_outlined,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('quantity_unit', val) : null,
                ),
                AppStandardDropdown<int>(
                  value: (_draft['quantity_decimal_precision'] is num)
                      ? (_draft['quantity_decimal_precision'] as num).toInt().clamp(0, 4)
                      : 2,
                  items: const [0, 1, 2, 3, 4],
                  labelText: 'Quantity Decimal Precision',
                  hintText: 'Select Precision',
                  prefixIcon: Icons.numbers,
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  itemLabel: (d) => '$d decimal places',
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('quantity_decimal_precision', val) : null,
                ),
              ]),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _testDatePicker,
                    icon: const Icon(Icons.edit_calendar, size: 18),
                    label: Text('Test Calendar Entry ($sampleFormattedDate • $previewTime)'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // --- SECTION 1B: GLOBAL ROUND-OFF SETTINGS ---
        if (isSysAdmin ||
            company.hasPermission('settings.round_off', 'view') ||
            company.hasPermission('settings.round_off', 'manage'))
          Builder(
            builder: (context) {
              final roundOffLocked = lockedByGlobal ||
                  !(isSysAdmin || company.hasPermission('settings.round_off', 'manage'));
              return _SettingsSectionCard(
                title: 'Round-Off Settings',
                icon: Icons.calculate_outlined,
                initiallyExpanded: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (roundOffLocked && !lockedByGlobal)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'View-only access: Role lacks Configure Round-Off Settings permission.',
                          style: TextStyle(fontSize: 12, color: Colors.orange.shade800, fontWeight: FontWeight.w500),
                        ),
                      ),
                    _buildRoundOffSectionEditor(
                      label: '1. HR & Payroll → Conversion Rate',
                      prefKey: 'round_off_conversion_rate',
                      sampleAmount: 124.38,
                      locked: roundOffLocked,
                    ),
                    const SizedBox(height: 10),
                    _buildRoundOffSectionEditor(
                      label: '2. HR & Payroll → Payroll → Permission Deduction',
                      prefKey: 'round_off_permission_deduction',
                      sampleAmount: 123.70,
                      locked: roundOffLocked,
                    ),
                    const SizedBox(height: 10),
                    _buildRoundOffSectionEditor(
                      label: '3. HR & Payroll → Payroll → Final Net Salary',
                      prefKey: 'round_off_final_net_salary',
                      sampleAmount: 12341.40,
                      locked: roundOffLocked,
                    ),
                    const SizedBox(height: 10),
                    _buildRoundOffSectionEditor(
                      label: '4. Billing & Operation → Purchases → Purchase Total',
                      prefKey: 'round_off_purchase_total',
                      sampleAmount: 1247.50,
                      locked: roundOffLocked,
                    ),
                    const SizedBox(height: 10),
                    _buildRoundOffSectionEditor(
                      label: '5. Billing & Operation → Sales → Sales Total',
                      prefKey: 'round_off_sales_total',
                      sampleAmount: 1247.50,
                      locked: roundOffLocked,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Modes: None (exact 2 decimals) • Round Off (auto) • Editable (manual override) • Round Off + Editable (auto round, then allow edit). '
                      'Both 5s & 10s snaps to ₹5/₹10 milestones (0, 5, 10, 15, ...) in one pass without sequential double rounding.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).brightness == Brightness.dark ? Colors.grey.shade300 : Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        const SizedBox(height: 12),

        // --- A. FONT STYLE ---
        _SettingsSectionCard(
          title: 'A. Font Style',
          icon: Icons.text_fields,
          child: _responsiveGrid([
            AppStandardDropdown<String>(
              value: FormatService.supportedFontFamilies.contains(_draft['font_family'])
                  ? _draft['font_family']?.toString()
                  : 'Roboto',
              items: FormatService.supportedFontFamilies,
              labelText: 'Font Family',
              hintText: 'Select Font Family',
              enabled: !lockedByGlobal,
              onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('font_family', val) : null,
            ),
            AppStandardDropdown<String>(
              value: FormatService.supportedFontSizes.contains(_draft['font_size'])
                  ? _draft['font_size']?.toString()
                  : 'Medium',
              items: FormatService.supportedFontSizes,
              labelText: 'Font Size',
              hintText: 'Select Font Size',
              enableSearch: false,
              enabled: !lockedByGlobal,
              onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('font_size', val) : null,
            ),
            AppStandardDropdown<String>(
              value: FormatService.supportedFontWeights.contains(_draft['font_weight'])
                  ? _draft['font_weight']?.toString()
                  : 'Regular',
              items: FormatService.supportedFontWeights,
              labelText: 'Font Weight',
              hintText: 'Select Font Weight',
              enableSearch: false,
              enabled: !lockedByGlobal,
              onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('font_weight', val) : null,
            ),
            AppStandardDropdown<String>(
              value: FormatService.supportedFontStyles.contains(_draft['font_style'])
                  ? _draft['font_style']?.toString()
                  : 'Normal',
              items: FormatService.supportedFontStyles,
              labelText: 'Font Style',
              hintText: 'Select Font Style',
              enableSearch: false,
              enabled: !lockedByGlobal,
              onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('font_style', val) : null,
            ),
          ]),
        ),
        const SizedBox(height: 12),

        // --- B. COLOURS ---
        _SettingsSectionCard(
          title: 'B. Colours',
          icon: Icons.palette_outlined,
          child: AbsorbPointer(
            absorbing: lockedByGlobal,
            child: Opacity(
              opacity: lockedByGlobal ? 0.65 : 1.0,
              child: _responsiveGrid([
                _buildColorTile('font_color', 'Font Colour'),
                _buildColorTile('background_color', 'Background Colour'),
                _buildColorTile('primary_color', 'Primary Colour'),
                _buildColorTile('secondary_color', 'Secondary Colour'),
                _buildColorTile('accent_color', 'Accent Colour'),
                _buildColorTile('button_color', 'Button Colour'),
                _buildColorTile('border_color', 'Border Colour'),
                _buildColorTile('input_field_background', 'Input Field Background'),
                _buildColorTile('table_header_background', 'Table Header Background'),
                _buildColorTile('table_row_background', 'Table Row Background'),
                _buildColorTile('selected_row_color', 'Selected Row Colour'),
                _buildColorTile('hover_color', 'Hover Colour'),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // --- C. LAYOUT & DISPLAY ---
        _SettingsSectionCard(
          title: 'C. Layout & Display',
          icon: Icons.view_quilt_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _responsiveGrid([
                AppStandardDropdown<String>(
                  value: FormatService.supportedTableDensities.contains(_draft['table_density'])
                      ? _draft['table_density']?.toString()
                      : 'Comfortable',
                  items: FormatService.supportedTableDensities,
                  labelText: 'Table Density',
                  hintText: 'Select Table Density',
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('table_density', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedSizes.contains(_draft['button_size'])
                      ? _draft['button_size']?.toString()
                      : 'Medium',
                  items: FormatService.supportedSizes,
                  labelText: 'Button Size',
                  hintText: 'Select Button Size',
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('button_size', val) : null,
                ),
                AppStandardDropdown<String>(
                  value: FormatService.supportedSizes.contains(_draft['input_field_size'])
                      ? _draft['input_field_size']?.toString()
                      : 'Medium',
                  items: FormatService.supportedSizes,
                  labelText: 'Input Field Size',
                  hintText: 'Select Input Field Size',
                  enableSearch: false,
                  enabled: !lockedByGlobal,
                  onChanged: lockedByGlobal ? null : (val) => val != null ? _updateDraft('input_field_size', val) : null,
                ),
              ]),
              const SizedBox(height: 12),
              Text('Sidebar Width: ${(_draft['sidebar_width'] as num?)?.round() ?? 260} px', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              Slider(
                min: 180,
                max: 360,
                divisions: 18,
                value: ((_draft['sidebar_width'] as num?)?.toDouble() ?? 260.0).clamp(180, 360),
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('sidebar_width', v.round()),
              ),
              Text('Table Row Height: ${(_draft['table_row_height'] as num?)?.round() ?? 48} px', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              Slider(
                min: 36,
                max: 68,
                divisions: 16,
                value: ((_draft['table_row_height'] as num?)?.toDouble() ?? 48.0).clamp(36, 68),
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('table_row_height', v.round()),
              ),
              Text('Border Radius: ${(_draft['border_radius'] as num?)?.round() ?? 10} px', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              Slider(
                min: 0,
                max: 20,
                divisions: 20,
                value: ((_draft['border_radius'] as num?)?.toDouble() ?? 10.0).clamp(0, 20),
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('border_radius', v.round()),
              ),
              Text('Content Spacing: ${(_draft['content_spacing'] as num?)?.round() ?? 16} px', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
              Slider(
                min: 8,
                max: 28,
                divisions: 10,
                value: ((_draft['content_spacing'] as num?)?.toDouble() ?? 16.0).clamp(8, 28),
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('content_spacing', v.round()),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Table Alternating Rows', style: TextStyle(fontSize: 13)),
                value: _draft['table_alternating_rows'] == true,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('table_alternating_rows', v),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Sticky Table Headers', style: TextStyle(fontSize: 13)),
                value: _draft['sticky_table_headers'] == true,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('sticky_table_headers', v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // --- D. THEME ---
        _SettingsSectionCard(
          title: 'D. Theme',
          icon: Icons.brightness_6_outlined,
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: FormatService.supportedThemeModes.map((mode) {
              final selected = _draft['theme_mode'] == mode;
              return ChoiceChip(
                label: Text(mode),
                selected: selected,
                onSelected: lockedByGlobal ? null : (sel) => sel ? _updateDraft('theme_mode', mode) : null,
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),

        // --- E. ADDITIONAL PREFERENCES ---
        _SettingsSectionCard(
          title: 'E. Additional Preferences',
          icon: Icons.accessibility_new,
          child: Column(
            children: [
              SwitchListTile(
                dense: true,
                title: const Text('High Contrast Mode', style: TextStyle(fontSize: 13)),
                value: _draft['high_contrast_mode'] == true,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('high_contrast_mode', v),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Tooltip On/Off', style: TextStyle(fontSize: 13)),
                value: _draft['tooltip_enabled'] != false,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('tooltip_enabled', v),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Reduced Motion', style: TextStyle(fontSize: 13)),
                value: _draft['reduced_motion'] == true,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('reduced_motion', v),
              ),
              SwitchListTile(
                dense: true,
                title: const Text('Larger Text Mode', style: TextStyle(fontSize: 13)),
                value: _draft['larger_text_mode'] == true,
                onChanged: lockedByGlobal ? null : (v) => _updateDraft('larger_text_mode', v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // --- LIVE PREVIEW ---
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.visibility_outlined, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Live Preview', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ),
                    Switch(
                      key: const ValueKey('live_preview_switch'),
                      value: _livePreviewEnabled,
                      onChanged: _toggleLivePreview,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Toggle switch above to preview appearance live across the entire Trakly app before saving.',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                ),
                const Divider(height: 18),
                _buildPreviewSampleCard(sampleFormattedDate, previewTime),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildNotificationConfigSection(context, company, isSysAdmin),
          ],
        );
        return viewportConstraints.hasBoundedHeight
            ? SingleChildScrollView(controller: _scrollController, child: content)
            : content;
      },
    );
  }

  Widget _buildNotificationConfigSection(
    BuildContext context,
    CompanyProvider company,
    bool isSysAdmin,
  ) {
    final canViewNotifCfg = isSysAdmin ||
        company.hasPermission('settings.notification_config', 'view') ||
        company.hasPermission('settings.notification_config', 'manage') ||
        company.hasPermission('settings.preferences', 'view') ||
        company.hasPermission('settings.preferences', 'manage') ||
        company.hasPermission('settings.global_preferences', 'manage');
    if (!canViewNotifCfg) {
      return const SizedBox.shrink();
    }

    final canManageNotifCfg = isSysAdmin ||
        company.hasPermission('settings.notification_config', 'manage') ||
        company.hasPermission('settings.global_preferences', 'manage') ||
        (!company.hasPermission('settings.notification_config', 'view') &&
            company.hasPermission('settings.preferences', 'manage'));

    // Group items by module
    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final it in _notifConfigs) {
      final mod = (it['module'] ?? 'General').toString();
      grouped.putIfAbsent(mod, () => []).add(it);
    }
    final allEnabled = _notifConfigs.isNotEmpty &&
        _notifConfigs.every((it) => it['enabled'] == true);
    final scopeLabel = _notifScope == 'system'
        ? 'System Defaults'
        : (_notifScope == 'organisation' ? 'Organization Scope' : 'Company Scope');

    return KeyedSubtree(
      key: const Key('format_notification_config_section'),
      child: Container(
        key: _notifSectionKey,
        child: _SettingsSectionCard(
        title: 'Notification Configuration',
        icon: Icons.notifications_active_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  avatar: const Icon(Icons.layers_outlined, size: 15),
                  label: Text(scopeLabel, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  visualDensity: VisualDensity.compact,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (canManageNotifCfg) ...[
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
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose which business actions trigger in-app & external push notifications. Changes apply immediately on save.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
            ),
            if (!canManageNotifCfg) ...[
              const SizedBox(height: 8),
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
              const SizedBox(height: 8),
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
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              const SizedBox(height: 10),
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
                              key: Key('notif_mod_toggle_${modName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}'),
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
    );
  }

  Map<String, String> _draftRoundRule(String prefKey) {
    final rawRules = _draft['round_off_rules'];
    if (rawRules is Map && rawRules[prefKey] is Map) {
      return FormatService.normalizeRoundOffRule(rawRules[prefKey], key: prefKey);
    }
    return FormatService.normalizeRoundOffRule(_draft[prefKey], key: prefKey);
  }

  Widget _buildRoundOffSectionEditor({
    required String label,
    required String prefKey,
    required double sampleAmount,
    required bool locked,
  }) {
    final rule = _draftRoundRule(prefKey);
    final mode = rule['mode'] ?? 'none';
    final prec = rule['precision'] ?? '1';
    final meth = rule['method'] ?? 'normal';
    final showRoundingOpts = mode == 'round_off' || mode == 'round_off_editable';
    final editableAllowed = mode == 'editable' || mode == 'round_off_editable';
    final roundedSample = CalculationService.applyRoundOff(sampleAmount, rule);
    final sym = _draft['currency_symbol']?.toString() ?? '₹';
    final origStr = sampleAmount.toStringAsFixed(2);
    final resStr = roundedSample == roundedSample.roundToDouble()
        ? roundedSample.toStringAsFixed(0)
        : roundedSample.toStringAsFixed(2);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      key: ValueKey('round_off_section_$prefKey'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isDark ? Colors.grey.shade700 : Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              Container(
                key: ValueKey('round_off_preview_$prefKey'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: showRoundingOpts ? Colors.teal.withValues(alpha: 0.12) : Colors.blueGrey.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: showRoundingOpts ? Colors.teal.shade400 : Colors.blueGrey.shade300,
                  ),
                ),
                child: Text(
                  'Preview: $sym$origStr → $sym$resStr${editableAllowed ? ' • Editable' : ''}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: showRoundingOpts
                        ? (isDark ? Colors.tealAccent.shade200 : Colors.teal.shade900)
                        : (isDark ? Colors.grey.shade200 : Colors.blueGrey.shade800),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _responsiveGrid([
            AppStandardDropdown<String>(
              key: ValueKey('round_off_mode_$prefKey'),
              value: mode,
              items: FormatService.supportedRoundOffBehaviors.map((m) => m['value']!).toList(),
              labelText: 'A. Round-Off Mode',
              hintText: 'Select Round-Off Mode',
              prefixIcon: Icons.tune,
              enableSearch: false,
              enabled: !locked,
              itemLabel: (val) => FormatService.supportedRoundOffBehaviors
                  .firstWhere((m) => m['value'] == val, orElse: () => {'label': val})['label']!,
              onChanged: locked
                  ? null
                  : (val) => val != null ? _updateRoundOffRule(prefKey, mode: val) : null,
            ),
            if (showRoundingOpts) ...[
              AppStandardDropdown<String>(
                key: ValueKey('round_off_precision_$prefKey'),
                value: prec,
                items: FormatService.supportedRoundOffPrecisions.map((p) => p['value']!).toList(),
                labelText: 'B. Precision',
                hintText: 'Select Precision',
                prefixIcon: Icons.straighten,
                enableSearch: false,
                enabled: !locked,
                itemLabel: (val) => FormatService.supportedRoundOffPrecisions
                    .firstWhere((p) => p['value'] == val, orElse: () => {'label': val})['label']!,
                onChanged: locked
                    ? null
                    : (val) => val != null ? _updateRoundOffRule(prefKey, precision: val) : null,
              ),
              AppStandardDropdown<String>(
                key: ValueKey('round_off_method_$prefKey'),
                value: meth,
                items: FormatService.supportedRoundOffMethods.map((mt) => mt['value']!).toList(),
                labelText: 'C. Rounding Method',
                hintText: 'Select Rounding Method',
                prefixIcon: Icons.swap_vert,
                enableSearch: false,
                enabled: !locked,
                itemLabel: (val) => FormatService.supportedRoundOffMethods
                    .firstWhere((mt) => mt['value'] == val, orElse: () => {'label': val})['label']!,
                onChanged: locked
                    ? null
                    : (val) => val != null ? _updateRoundOffRule(prefKey, method: val) : null,
              ),
            ],
          ]),
        ],
      ),
    );
  }

  Widget _buildPreviewSampleCard(String formattedDate, String previewTime) {
    final isDarkMode = _draft['theme_mode'] == 'Dark Mode' ||
        (_draft['theme_mode'] == 'System Default' && Theme.of(context).brightness == Brightness.dark);
    final rawBg = FormatService.parseHexColor(_draft['background_color']?.toString(), const Color(0xFFF4F7FA));
    final bg = isDarkMode && rawBg.computeLuminance() > 0.35 ? const Color(0xFF0F172A) : rawBg;
    final rawTxt = FormatService.parseHexColor(_draft['font_color']?.toString(), const Color(0xFF111827));
    final txt = isDarkMode && rawTxt.computeLuminance() < 0.35 ? const Color(0xFFF8FAFC) : rawTxt;
    final btn = FormatService.parseHexColor(_draft['button_color']?.toString(), const Color(0xFF009688));
    final rawHdrBg = FormatService.parseHexColor(_draft['table_header_background']?.toString(), const Color(0xFFE0F2F1));
    final hdrBg = isDarkMode && rawHdrBg.computeLuminance() > 0.35 ? const Color(0xFF1E293B) : rawHdrBg;
    final rad = (_draft['border_radius'] as num?)?.toDouble() ?? 10.0;
    final sym = _draft['currency_symbol']?.toString() ?? '₹';
    final posAfter = _draft['currency_position'] == 'after';
    final sep = _draft['thousand_separator']?.toString() ?? '';
    final dp = (_draft['decimal_precision'] as num?)?.toInt() ?? 2;
    final sampleNum = _draft['number_format'] == 'indian'
        ? '1${sep}25${sep}000${dp > 0 ? '.${'0' * dp}' : ''}'
        : '125${sep}000${dp > 0 ? '.${'0' * dp}' : ''}';
    final sampleMoney = posAfter ? '$sampleNum $sym' : '$sym$sampleNum';
    final negMoney = _draft['negative_number_format'] == '(1,000)'
        ? '($sampleMoney)'
        : (_draft['negative_number_format'] == '1,000-' ? '$sampleMoney-' : '-$sampleMoney');
    final wUnit = _draft['weight_unit']?.toString() ?? 'kg';
    final qUnit = _draft['quantity_unit']?.toString() ?? 'Nos';
    final qdp = (_draft['quantity_decimal_precision'] as num?)?.toInt() ?? 2;
    final sampleQty = '250${qdp > 0 ? '.${'0' * qdp}' : ''} $qUnit (15 $wUnit)';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(rad),
        border: Border.all(
          color: FormatService.parseHexColor(_draft['border_color']?.toString(), Colors.grey.shade300),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              Text('Date: $formattedDate $previewTime', style: TextStyle(color: txt, fontWeight: FontWeight.w600, fontSize: 12.5)),
              Text('Amount: $sampleMoney', style: TextStyle(color: txt, fontWeight: FontWeight.w600, fontSize: 12.5)),
              Text('Balance: $negMoney', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600, fontSize: 12.5)),
              Text('Qty: $sampleQty', style: TextStyle(color: txt, fontSize: 12.5)),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: hdrBg,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Sample Invoice #INV-101', style: TextStyle(color: txt, fontWeight: FontWeight.bold, fontSize: 12)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: btn,
                    borderRadius: BorderRadius.circular(rad / 2),
                  ),
                  child: Text(
                    'Sample Action',
                    style: TextStyle(
                      color: btn.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  final bool initiallyExpanded;

  const _SettingsSectionCard({
    required this.title,
    required this.icon,
    required this.child,
    this.initiallyExpanded = false,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: Icon(icon, size: 19),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        children: [child],
      ),
    );
  }
}

class _ColorPickerDialog extends StatefulWidget {
  final String label;
  final Color initialColor;
  final List<Color> palette;

  const _ColorPickerDialog({
    required this.label,
    required this.initialColor,
    required this.palette,
  });

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late TextEditingController _hexCtrl;
  late Color _picked;

  @override
  void initState() {
    super.initState();
    _picked = widget.initialColor;
    _hexCtrl = TextEditingController(text: FormatService.colorToHex(_picked));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.palette.map((c) {
                final selected = c.toARGB32() == _picked.toARGB32();
                return InkWell(
                  onTap: () {
                    setState(() {
                      _picked = c;
                      _hexCtrl.text = FormatService.colorToHex(c);
                    });
                  },
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? Colors.black : Colors.grey.shade400,
                        width: selected ? 2.5 : 1,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check,
                            size: 16,
                            color: c.computeLuminance() > 0.5 ? Colors.black : Colors.white,
                          )
                        : null,
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _hexCtrl,
              decoration: const InputDecoration(
                labelText: 'Custom Hex (#RRGGBB)',
                hintText: '#009688',
                isDense: true,
              ),
              onChanged: (v) {
                final parsed = FormatService.parseHexColor(v, _picked);
                setState(() => _picked = parsed);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            final resolved = FormatService.parseHexColor(_hexCtrl.text, _picked);
            Navigator.pop(context, resolved);
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
