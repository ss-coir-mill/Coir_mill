import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/inapp_notification_service.dart';
import '../services/sync_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/device_permission_onboarding_dialog.dart';
import 'dashboard_screen.dart';
import 'notifications_center_screen.dart';

class OrganizationDashboardScreen extends StatefulWidget {
  final int? initialOrganisationId;

  const OrganizationDashboardScreen({
    super.key,
    this.initialOrganisationId,
  });

  @override
  State<OrganizationDashboardScreen> createState() =>
      _OrganizationDashboardScreenState();
}

class _OrganizationDashboardScreenState
    extends State<OrganizationDashboardScreen> {
  Map<String, dynamic>? _summary;
  bool _isLoading = true;
  String? _error;
  int? _selectedOrgId;
  bool _checkedOnboarding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      _selectedOrgId = widget.initialOrganisationId ??
          cp.currentOrgId ??
          _firstOrgId(cp);
      _loadSummary();
      _maybePromptPermissions(cp);
    });
  }

  int? _firstOrgId(CompanyProvider cp) {
    if (cp.availableOrganisations.isEmpty) return null;
    final first = cp.availableOrganisations.first;
    final raw = first['id'] ?? first['organization_id'] ?? first['organisation_id'];
    return raw is int ? raw : int.tryParse('${raw ?? ''}');
  }

  Future<void> _maybePromptPermissions(CompanyProvider cp) async {
    if (_checkedOnboarding) return;
    _checkedOnboarding = true;
    await DevicePermissionOnboardingDialog.maybeShowOnFirstLogin(
      context,
      username: cp.currentUsername,
    );
  }

  Future<void> _loadSummary() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final data = await api.getOrganizationDashboardSummary(
        organisationId: _selectedOrgId,
      );
      if (!mounted) return;
      setState(() {
        _summary = data;
        _isLoading = false;
        if (data == null) {
          _error = 'Unable to load organization summary.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  Future<void> _openCompanyDashboard(Map<String, dynamic> companyRow) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final cid = (companyRow['id'] as num?)?.toInt();
    if (cid == null) return;

    final matched = cp.availableCompanies.firstWhere(
      (c) => (c['id'] as num?)?.toInt() == cid,
      orElse: () => {
        'id': cid,
        'name': companyRow['name'] ?? 'Company',
        'code': companyRow['code'] ?? '',
        'organization_id': _selectedOrgId ?? cp.currentOrgId,
        'organisation_id': _selectedOrgId ?? cp.currentOrgId,
        'role': cp.currentRole ?? 'OrgAdmin',
      },
    );
    await cp.setActiveCompany(api, matched);
    InAppNotificationFeed.instance.startPolling(companyId: cid);
    SyncService.triggerAutoSync(debounceSeconds: 1);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final orgs = cp.availableOrganisations;
    final orgInfo = _summary?['organisation'] is Map
        ? Map<String, dynamic>.from(_summary!['organisation'] as Map)
        : <String, dynamic>{};
    final totals = _summary?['totals'] is Map
        ? Map<String, dynamic>.from(_summary!['totals'] as Map)
        : <String, dynamic>{};
    final companies = (_summary?['companies'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final comparisonPermitted = _summary?['comparison_permitted'] == true;

    return CustomScaffold(
      title: 'Organization Dashboard',
      actions: [
        IconButton(
          icon: const Icon(Icons.notifications_active_outlined),
          tooltip: 'Open Notifications',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsCenterScreen()),
            );
          },
        ),
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh Summary',
          onPressed: _loadSummary,
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _loadSummary,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Organization Header + Switcher
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              color: Colors.indigo.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: Colors.indigo.shade700,
                          child: const Icon(Icons.corporate_fare, color: Colors.white),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (orgInfo['name'] ?? cp.currentOrgName ?? 'Organization Overview')
                                    .toString(),
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.indigo.shade900,
                                ),
                              ),
                              Text(
                                'Authorized Companies: ${_summary?['company_count'] ?? companies.length}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.indigo.shade700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (orgs.length > 1) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        value: orgs.any((o) => (o['id'] as num?)?.toInt() == _selectedOrgId)
                            ? _selectedOrgId
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Select Organization',
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(),
                        ),
                        items: orgs.map((o) {
                          final oid = (o['id'] as num?)?.toInt();
                          return DropdownMenuItem<int>(
                            value: oid,
                            child: Text(
                              (o['name'] ?? 'Organization $oid').toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (v) async {
                          if (v == null) return;
                          final matched = orgs.firstWhere(
                            (o) => (o['id'] as num?)?.toInt() == v,
                            orElse: () => {},
                          );
                          setState(() => _selectedOrgId = v);
                          if (matched.isNotEmpty) {
                            final api = Provider.of<ApiService>(context, listen: false);
                            await cp.setActiveOrganisation(
                              api,
                              v,
                              (matched['name'] ?? 'Organization').toString(),
                            );
                          }
                          _loadSummary();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const Icon(Icons.info_outline, size: 36, color: Colors.orange),
                      const SizedBox(height: 8),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _loadSummary,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              // Aggregated KPI Section
              const Text(
                'Organization KPIs (Authorized Total)',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              _buildTotalsWrap(totals),
              const SizedBox(height: 20),

              if (companies.isNotEmpty) ...[
                Text(
                  comparisonPermitted
                      ? 'Company-Wise Performance (${companies.length})'
                      : 'Authorized Companies (${companies.length})',
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                ...companies.map((c) => _buildCompanyCard(c, comparisonPermitted)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTotalsWrap(Map<String, dynamic> totals) {
    final fin = totals['finance'] is Map ? Map<String, dynamic>.from(totals['finance']) : null;
    final hr = totals['hr'] is Map ? Map<String, dynamic>.from(totals['hr']) : null;
    final inv = totals['inventory'] is Map ? Map<String, dynamic>.from(totals['inventory']) : null;
    final ast = totals['assets'] is Map ? Map<String, dynamic>.from(totals['assets']) : null;

    final cards = <Widget>[
      if (fin != null) ...[
        _kpiTile(
          'Total Sales',
          FormatService.formatCurrency(fin['sales_total'] ?? 0),
          'Receivable: ${FormatService.formatCurrency(fin['sales_outstanding'] ?? 0)}',
          Icons.trending_up,
          Colors.green.shade700,
        ),
        _kpiTile(
          'Total Purchases',
          FormatService.formatCurrency(fin['purchases_total'] ?? 0),
          'Payable: ${FormatService.formatCurrency(fin['purchases_payable'] ?? 0)}',
          Icons.shopping_cart_outlined,
          Colors.orange.shade800,
        ),
        _kpiTile(
          'Cash & Bank Balance',
          FormatService.formatCurrency(fin['cash_bank_balance'] ?? 0),
          'Active payment accounts',
          Icons.account_balance,
          Colors.teal.shade700,
        ),
      ],
      if (hr != null) ...[
        _kpiTile(
          'Employees & Attendance',
          '${hr['active_employees'] ?? 0} Active',
          'Present today: ${hr['present_today'] ?? 0} • Payroll Due: ${FormatService.formatCurrency(hr['payroll_balance_due'] ?? 0)}',
          Icons.people_outline,
          Colors.indigo.shade700,
        ),
      ],
      if (inv != null) ...[
        _kpiTile(
          'Inventory & Production',
          '${inv['products_count'] ?? 0} Products',
          'Stock: ${FormatService.formatNumber(inv['total_primary_stock'] ?? 0)} • Prod this month: ${inv['production_entries_this_month'] ?? 0}',
          Icons.inventory_2_outlined,
          Colors.blueGrey.shade700,
        ),
      ],
      if (ast != null) ...[
        _kpiTile(
          'Assets & Compliance',
          '${ast['total_assets'] ?? 0} Assets',
          'Maint: ${ast['under_maintenance'] ?? 0} • Expiring: ${ast['expiring_or_expired_docs'] ?? 0}',
          Icons.precision_manufacturing_outlined,
          Colors.deepPurple.shade700,
        ),
      ],
    ];

    if (cards.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text('No module KPIs enabled for your current role.'),
        ),
      );
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: cards,
    );
  }

  Widget _kpiTile(
    String title,
    String value,
    String subtitle,
    IconData icon,
    Color color,
  ) {
    return SizedBox(
      width: 260,
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: color.withValues(alpha: 0.12),
                    child: Icon(icon, size: 18, color: color),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompanyCard(Map<String, dynamic> c, bool showComparison) {
    final fin = c['finance'] is Map ? Map<String, dynamic>.from(c['finance']) : null;
    final hr = c['hr'] is Map ? Map<String, dynamic>.from(c['hr']) : null;
    final ast = c['assets'] is Map ? Map<String, dynamic>.from(c['assets']) : null;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.teal.shade50,
                  child: Icon(Icons.business, color: Colors.teal.shade800),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (c['name'] ?? c['company_name'] ?? 'Company').toString(),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      if ((c['code'] ?? '').toString().isNotEmpty)
                        Text(
                          'Code: ${c['code']}',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.dashboard_outlined, size: 16),
                  label: const Text('Open Dashboard'),
                  onPressed: () => _openCompanyDashboard(c),
                ),
              ],
            ),
            if (showComparison && (fin != null || hr != null || ast != null)) ...[
              const Divider(height: 18),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  if (fin != null) ...[
                    Text('Sales: ${FormatService.formatCurrency(fin['sales_total'] ?? 0)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                    Text('Purchases: ${FormatService.formatCurrency(fin['purchases_total'] ?? 0)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                    Text('Cash/Bank: ${FormatService.formatCurrency(fin['cash_bank_balance'] ?? 0)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                  ],
                  if (hr != null)
                    Text('Employees: ${hr['active_employees'] ?? 0} (Present: ${hr['present_today'] ?? 0})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                  if (ast != null)
                    Text('Assets: ${ast['total_assets'] ?? 0}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
