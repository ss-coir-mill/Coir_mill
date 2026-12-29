import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/inapp_notification_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/dashboard_charts.dart';
import '../widgets/device_permission_onboarding_dialog.dart';
import 'company_dashboard_screen.dart';
import 'notifications_center_screen.dart';
import 'organization_home_screen.dart';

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
  bool _isUnauthorized = false;
  int? _selectedOrgId;
  String _rangePreset = 'ALL'; // ALL, THIS_MONTH, LAST_30, THIS_YEAR, CUSTOM
  DateTime? _fromDate;
  DateTime? _toDate;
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

  Future<void> _applyPreset(String preset) async {
    final now = DateTime.now();
    DateTime? f;
    DateTime? t;
    if (preset == 'THIS_MONTH') {
      f = DateTime(now.year, now.month, 1);
      t = now;
    } else if (preset == 'LAST_30') {
      f = now.subtract(const Duration(days: 30));
      t = now;
    } else if (preset == 'THIS_YEAR') {
      f = DateTime(now.year, 1, 1);
      t = now;
    } else if (preset == 'CUSTOM') {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2020),
        lastDate: now.add(const Duration(days: 1)),
        initialDateRange: _fromDate != null && _toDate != null
            ? DateTimeRange(start: _fromDate!, end: _toDate!)
            : DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now),
      );
      if (picked == null) return;
      f = picked.start;
      t = picked.end;
    }
    setState(() {
      _rangePreset = preset;
      _fromDate = f;
      _toDate = t;
    });
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _error = null;
      _isUnauthorized = false;
    });
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final fmt = DateFormat('yyyy-MM-dd');
      final data = await api.getOrganizationDashboardSummary(
        organisationId: _selectedOrgId,
        fromDate: _fromDate != null ? fmt.format(_fromDate!) : null,
        toDate: _toDate != null ? fmt.format(_toDate!) : null,
      );
      if (!mounted) return;
      setState(() {
        _summary = data;
        _isLoading = false;
        if (data == null) {
          _error = 'Unable to load organization dashboard analytics.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _isUnauthorized = msg.contains('403') || msg.toLowerCase().contains('denied');
        _error = msg;
        _isLoading = false;
      });
    }
  }

  Future<void> _openCompanyDashboard(Map<String, dynamic> companyRow) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final dynamic rawId = companyRow['company_id'] ?? companyRow['id'];
    final cid = rawId is int ? rawId : int.tryParse('${rawId ?? ''}');
    if (cid == null || cid <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid company selected.')),
      );
      return;
    }

    final matched = cp.availableCompanies.firstWhere(
      (c) => (c['id'] as num?)?.toInt() == cid,
      orElse: () => {
        'id': cid,
        'name': companyRow['company_name'] ?? companyRow['name'] ?? 'Company',
        'code': companyRow['company_code'] ?? companyRow['code'] ?? '',
        'logo_filename': companyRow['logo_filename'],
        'organization_id': _selectedOrgId ?? cp.currentOrgId,
        'organisation_id': _selectedOrgId ?? cp.currentOrgId,
        'role': cp.currentRole ?? 'OrgAdmin',
      },
    );
    await cp.setActiveCompany(api, matched);
    InAppNotificationFeed.instance.retainPolling(companyId: cid);
    SyncService.triggerAutoSync(debounceSeconds: 1);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CompanyDashboardScreen(
          companyId: cid,
          cameFromOrgDashboard: true,
        ),
      ),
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
    final charts = _summary?['charts'] is Map
        ? Map<String, dynamic>.from(_summary!['charts'] as Map)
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
          icon: const Icon(Icons.refresh, color: Colors.white),
          tooltip: 'Refresh Summary',
          onPressed: _loadSummary,
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _loadSummary,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              color: Colors.indigo.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: Colors.indigo.shade700,
                              child: const Icon(Icons.corporate_fare, color: Colors.white),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (orgInfo['name'] ?? cp.currentOrgName ?? 'Organization Dashboard')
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
                          ],
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.home_outlined, size: 16),
                          label: const Text('Organization Home'),
                          onPressed: () {
                            Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                builder: (_) => OrganizationHomeScreen(
                                  initialOrganisationId: _selectedOrgId,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    if (orgs.length > 1) ...[
                      const SizedBox(height: 12),
                      AppStandardDropdown<int>(
                        value: orgs.any((o) => (o['id'] as num?)?.toInt() == _selectedOrgId)
                            ? _selectedOrgId
                            : null,
                        items: orgs
                            .map((o) => (o['id'] as num?)?.toInt())
                            .whereType<int>()
                            .toList(),
                        labelText: 'Select Organization',
                        hintText: 'Select Organization',
                        prefixIcon: Icons.corporate_fare_outlined,
                        itemLabel: (oid) {
                          final found = orgs.firstWhere(
                            (o) => (o['id'] as num?)?.toInt() == oid,
                            orElse: () => {},
                          );
                          return (found['name'] ?? 'Organization $oid').toString();
                        },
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
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final spec in const [
                          ('ALL', 'All Time'),
                          ('THIS_MONTH', 'This Month'),
                          ('LAST_30', 'Last 30 Days'),
                          ('THIS_YEAR', 'This Year'),
                          ('CUSTOM', 'Custom Range'),
                        ])
                          ChoiceChip(
                            label: Text(spec.$2),
                            selected: _rangePreset == spec.$1,
                            onSelected: (_) => _applyPreset(spec.$1),
                          ),
                      ],
                    ),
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
                      Icon(
                        _isUnauthorized ? Icons.lock_outline : Icons.info_outline,
                        size: 36,
                        color: _isUnauthorized ? Colors.red : Colors.orange,
                      ),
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
              const Text(
                'Organization KPIs (Authorized Total)',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              _buildTotalsWrap(totals),
              const SizedBox(height: 18),

              _buildOrganizationCharts(
                totals: totals,
                charts: charts,
                companies: companies,
                comparisonPermitted: comparisonPermitted,
              ),
              const SizedBox(height: 18),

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
          'Income vs Expenses',
          '${FormatService.formatCurrency(fin['income_total'] ?? 0)} In',
          'Expenses: ${FormatService.formatCurrency(fin['expenses_total'] ?? 0)}',
          Icons.swap_vert_circle_outlined,
          Colors.indigo.shade700,
        ),
        _kpiTile(
          'Cash & Bank Balance',
          FormatService.formatCurrency(fin['cash_bank_balance'] ?? 0),
          'Across authorized accounts',
          Icons.account_balance,
          Colors.teal.shade700,
        ),
      ],
      if (hr != null)
        _kpiTile(
          'Employees & Payroll',
          '${hr['active_employees'] ?? 0} Active',
          'Latest Present: ${hr['present_today'] ?? 0} • Payroll Due: ${FormatService.formatCurrency(hr['payroll_balance_due'] ?? 0)}',
          Icons.people_outline,
          Colors.blue.shade700,
        ),
      if (inv != null)
        _kpiTile(
          'Inventory & Production',
          '${inv['products_count'] ?? 0} Products',
          'Stock: ${FormatService.formatNumber(inv['total_primary_stock'] ?? 0)} • Prod: ${inv['production_entries_this_month'] ?? 0}',
          Icons.inventory_2_outlined,
          Colors.blueGrey.shade700,
        ),
      if (ast != null)
        _kpiTile(
          'Assets & Compliance',
          '${ast['total_assets'] ?? 0} Assets',
          'Maint: ${ast['under_maintenance'] ?? 0} • Expiring: ${ast['expiring_or_expired_docs'] ?? 0}',
          Icons.precision_manufacturing_outlined,
          Colors.deepPurple.shade700,
        ),
    ];

    if (cards.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text('No module KPIs enabled for your current role.'),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1000 ? 3 : (w >= 560 ? 2 : 1);
        final spacing = 12.0;
        final itemW = (w - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards.map((k) => SizedBox(width: itemW, child: k)).toList(),
        );
      },
    );
  }

  Widget _buildOrganizationCharts({
    required Map<String, dynamic> totals,
    required Map<String, dynamic> charts,
    required List<Map<String, dynamic>> companies,
    required bool comparisonPermitted,
  }) {
    final fin = totals['finance'] is Map ? Map<String, dynamic>.from(totals['finance']) : null;
    final trend = (charts['monthly_financial_trend'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final compList = (charts['company_comparison'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final panels = <Widget>[];
    if (fin != null && trend.isNotEmpty) {
      final labels = trend.map((m) => (m['label'] ?? '').toString()).toList();
      final salesVals = trend.map((m) => ((m['sales'] as num?) ?? 0).toDouble()).toList();
      final purVals = trend.map((m) => ((m['purchases'] as num?) ?? 0).toDouble()).toList();
      final incVals = trend.map((m) => ((m['income'] as num?) ?? 0).toDouble()).toList();
      final expVals = trend.map((m) => ((m['expenses'] as num?) ?? 0).toDouble()).toList();
      final hasSalesPurMonthly = salesVals.any((v) => v > 0) || purVals.any((v) => v > 0);
      final totalSales = ((fin['sales_total'] as num?) ?? 0).toDouble();
      final totalPur = ((fin['purchases_total'] as num?) ?? 0).toDouble();
      final salesPurGroups = hasSalesPurMonthly
          ? [
              for (int i = 0; i < labels.length; i++)
                ChartSeriesBarGroup(label: labels[i], values: [salesVals[i], purVals[i]]),
            ]
          : (totalSales > 0 || totalPur > 0)
              ? [ChartSeriesBarGroup(label: 'Period Total', values: [totalSales, totalPur])]
              : <ChartSeriesBarGroup>[];

      panels.add(
        DashboardChartCard(
          title: 'Organization Financial Trends',
          subtitle: 'Combined Sales, Income & Expenses over recent months',
          legend: [
            ChartSeriesMeta('Sales', Colors.teal.shade700),
            ChartSeriesMeta('Income', Colors.green.shade600),
            ChartSeriesMeta('Expenses', Colors.red.shade600),
          ],
          child: DashboardTrendLineChart(
            labels: labels,
            seriesValues: [salesVals, incVals, expVals],
            series: [
              ChartSeriesMeta('Sales', Colors.teal.shade700),
              ChartSeriesMeta('Income', Colors.green.shade600),
              ChartSeriesMeta('Expenses', Colors.red.shade600),
            ],
            valueFormatter: (v) => FormatService.formatCurrency(v),
          ),
        ),
      );

      panels.add(
        DashboardChartCard(
          title: 'Organization Sales vs Purchases',
          subtitle: '6-month billing vs procurement across authorized companies',
          legend: [
            ChartSeriesMeta('Sales', Colors.teal.shade600),
            ChartSeriesMeta('Purchases', Colors.orange.shade700),
          ],
          child: DashboardGroupedBarChart(
            groups: salesPurGroups,
            series: [
              ChartSeriesMeta('Sales', Colors.teal.shade600),
              ChartSeriesMeta('Purchases', Colors.orange.shade700),
            ],
            valueFormatter: (v) => FormatService.formatCurrency(v),
          ),
        ),
      );
    }

    if (comparisonPermitted && compList.length > 1) {
      final hasFinCmp = compList.any((c) => c['sales_total'] != null);
      if (hasFinCmp) {
        panels.add(
          DashboardChartCard(
            title: 'Company-Wise Sales vs Purchases',
            subtitle: 'Tap a bar group to inspect exact values per company',
            legend: [
              ChartSeriesMeta('Sales', Colors.teal.shade600),
              ChartSeriesMeta('Purchases', Colors.orange.shade700),
            ],
            child: DashboardGroupedBarChart(
              groups: compList.map((c) {
                return ChartSeriesBarGroup(
                  label: (c['company_code'] ?? c['company_name'] ?? '').toString(),
                  values: [
                    ((c['sales_total'] as num?) ?? 0).toDouble(),
                    ((c['purchases_total'] as num?) ?? 0).toDouble(),
                  ],
                );
              }).toList(),
              series: [
                ChartSeriesMeta('Sales', Colors.teal.shade600),
                ChartSeriesMeta('Purchases', Colors.orange.shade700),
              ],
              valueFormatter: (v) => FormatService.formatCurrency(v),
            ),
          ),
        );
      }
      final hasHrCmp = compList.any((c) => c['active_employees'] != null);
      if (hasHrCmp) {
        panels.add(
          DashboardChartCard(
            title: 'Company-Wise Workforce & Assets',
            subtitle: 'Active employees and physical assets per company',
            legend: [
              ChartSeriesMeta('Employees', Colors.indigo.shade600),
              ChartSeriesMeta('Assets', Colors.deepPurple.shade500),
            ],
            child: DashboardGroupedBarChart(
              groups: compList.map((c) {
                return ChartSeriesBarGroup(
                  label: (c['company_code'] ?? c['company_name'] ?? '').toString(),
                  values: [
                    ((c['active_employees'] as num?) ?? 0).toDouble(),
                    ((c['total_assets'] as num?) ?? 0).toDouble(),
                  ],
                );
              }).toList(),
              series: [
                ChartSeriesMeta('Employees', Colors.indigo.shade600),
                ChartSeriesMeta('Assets', Colors.deepPurple.shade500),
              ],
              valueFormatter: (v) => v.toInt().toString(),
            ),
          ),
        );
      }
    }

    if (panels.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 920 ? 2 : 1;
        final spacing = 14.0;
        final itemW = (w - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: panels.map((p) => SizedBox(width: itemW, child: p)).toList(),
        );
      },
    );
  }

  Widget _kpiTile(
    String title,
    String value,
    String subtitle,
    IconData icon,
    Color color,
  ) {
    return Card(
      elevation: 1.5,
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
    );
  }

  Widget _buildCompanyCard(Map<String, dynamic> c, bool showComparison) {
    final fin = c['finance'] is Map ? Map<String, dynamic>.from(c['finance']) : null;
    final hr = c['hr'] is Map ? Map<String, dynamic>.from(c['hr']) : null;
    final ast = c['assets'] is Map ? Map<String, dynamic>.from(c['assets']) : null;
    final cname = (c['company_name'] ?? c['name'] ?? 'Company').toString();
    final ccode = (c['company_code'] ?? c['code'] ?? '').toString();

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
                        cname,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      if (ccode.isNotEmpty)
                        Text(
                          'Code: $ccode',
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
