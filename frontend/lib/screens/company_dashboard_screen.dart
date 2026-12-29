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
import 'dashboard_screen.dart';
import 'organization_dashboard_screen.dart';

class CompanyDashboardScreen extends StatefulWidget {
  final int? companyId;
  final bool cameFromOrgDashboard;

  const CompanyDashboardScreen({
    super.key,
    this.companyId,
    this.cameFromOrgDashboard = false,
  });

  @override
  State<CompanyDashboardScreen> createState() => _CompanyDashboardScreenState();
}

class _CompanyDashboardScreenState extends State<CompanyDashboardScreen> {
  Map<String, dynamic>? _summary;
  bool _isLoading = true;
  String? _error;
  bool _isUnauthorized = false;
  int? _activeCompanyId;
  String _rangePreset = 'ALL'; // ALL, THIS_MONTH, LAST_30, THIS_YEAR, CUSTOM
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _checkedOnboarding = false;
  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _syncListener = () {
      if (mounted) _loadSummary(showSpinner: false);
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      _activeCompanyId = widget.companyId ?? cp.currentCompanyId;
      _loadSummary(showSpinner: true);
      if (!_checkedOnboarding) {
        _checkedOnboarding = true;
        DevicePermissionOnboardingDialog.maybeShowOnFirstLogin(
          context,
          username: cp.currentUsername,
        );
      }
    });
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  void _applyPreset(String preset) async {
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
    _loadSummary(showSpinner: true);
  }

  Future<void> _loadSummary({bool showSpinner = true}) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final cid = _activeCompanyId ?? cp.currentCompanyId;
    if (cid == null || cid <= 0) {
      setState(() {
        _isLoading = false;
        _summary = null;
        _error = 'Please select a company to view its dashboard.';
      });
      return;
    }

    if (showSpinner) {
      setState(() {
        _isLoading = true;
        _error = null;
        _isUnauthorized = false;
      });
    }
    try {
      final fmt = DateFormat('yyyy-MM-dd');
      final data = await api.getCompanyDashboardSummary(
        companyId: cid,
        fromDate: _fromDate != null ? fmt.format(_fromDate!) : null,
        toDate: _toDate != null ? fmt.format(_toDate!) : null,
      );
      if (!mounted) return;
      if (data == null) {
        setState(() {
          _summary = null;
          _isLoading = false;
          _error = 'Unable to load dashboard analytics for this company.';
        });
        return;
      }
      setState(() {
        _summary = data;
        _isLoading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      setState(() {
        _summary = null;
        _isLoading = false;
        _isUnauthorized = msg.toLowerCase().contains('403') || msg.toLowerCase().contains('denied');
        _error = msg;
      });
    }
  }

  Future<void> _switchCompanyOnDashboard(Map<String, dynamic> comp) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    final newCid = comp['id'] is int ? comp['id'] as int : int.tryParse('${comp['id'] ?? ''}');
    if (newCid == null || newCid == _activeCompanyId) return;

    // Immediately clear stale previous company stats before loading the new company
    setState(() {
      _activeCompanyId = newCid;
      _summary = null;
      _isLoading = true;
      _error = null;
    });
    await cp.setActiveCompany(api, comp);
    InAppNotificationFeed.instance.retainPolling(companyId: newCid);
    SyncService.triggerAutoSync(debounceSeconds: 1);
    if (mounted) {
      await _loadSummary(showSpinner: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final activeComps = cp.availableCompanies
        .where((c) => (c['status'] ?? 'Active').toString() == 'Active')
        .toList();
    final showBackToOrg = widget.cameFromOrgDashboard || cp.isOrgAdmin || cp.hasSuperAdminAuthority;

    final fin = _summary?['finance'] is Map ? Map<String, dynamic>.from(_summary!['finance'] as Map) : null;
    final hr = _summary?['hr'] is Map ? Map<String, dynamic>.from(_summary!['hr'] as Map) : null;
    final inv = _summary?['inventory'] is Map ? Map<String, dynamic>.from(_summary!['inventory'] as Map) : null;
    final ast = _summary?['assets'] is Map ? Map<String, dynamic>.from(_summary!['assets'] as Map) : null;
    final charts = _summary?['charts'] is Map ? Map<String, dynamic>.from(_summary!['charts'] as Map) : <String, dynamic>{};

    return CustomScaffold(
      title: 'Company Dashboard',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh, color: Colors.white),
          tooltip: 'Refresh Dashboard',
          onPressed: () => _loadSummary(showSpinner: true),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: () => _loadSummary(showSpinner: true),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Controls Bar: Back to Org / Company Switcher / Go to Home / Date Filter
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.analytics_outlined, color: Colors.teal.shade700, size: 22),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (_summary?['company_name'] ?? cp.displayCompanyName).toString(),
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  _fromDate != null && _toDate != null
                                      ? 'Period: ${FormatService.formatDate(_fromDate)} - ${FormatService.formatDate(_toDate)}'
                                      : 'All Recorded Activity + 6-Month Trends',
                                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                                ),
                              ],
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (showBackToOrg)
                              OutlinedButton.icon(
                                key: const Key('back_to_org_dashboard_btn'),
                                icon: const Icon(Icons.corporate_fare, size: 16),
                                label: const Text('Back to Organization Dashboard'),
                                onPressed: () {
                                  if (widget.cameFromOrgDashboard && Navigator.canPop(context)) {
                                    Navigator.pop(context);
                                  } else {
                                    Navigator.pushReplacement(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => OrganizationDashboardScreen(
                                          initialOrganisationId: cp.currentOrgId,
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                            FilledButton.tonalIcon(
                              icon: const Icon(Icons.home_outlined, size: 16),
                              label: const Text('Company Home'),
                              onPressed: () {
                                Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(builder: (_) => const DashboardScreen()),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (activeComps.length > 1) ...[
                      const SizedBox(height: 12),
                      AppStandardDropdown<int>(
                        value: activeComps.any((c) => (c['id'] as num?)?.toInt() == (_activeCompanyId ?? cp.currentCompanyId))
                            ? (_activeCompanyId ?? cp.currentCompanyId)
                            : null,
                        items: activeComps
                            .map((c) => (c['id'] as num?)?.toInt())
                            .whereType<int>()
                            .toList(),
                        labelText: 'Switch Company Dashboard',
                        hintText: 'Select Company',
                        prefixIcon: Icons.business_outlined,
                        itemLabel: (cid) {
                          final found = activeComps.firstWhere(
                            (c) => (c['id'] as num?)?.toInt() == cid,
                            orElse: () => {},
                          );
                          return (found['name'] ?? 'Company $cid').toString();
                        },
                        onChanged: (cid) {
                          if (cid == null) return;
                          final found = activeComps.where((c) => (c['id'] as num?)?.toInt() == cid).toList();
                          if (found.isNotEmpty) {
                            _switchCompanyOnDashboard(found.first);
                          }
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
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
                padding: EdgeInsets.all(42),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Icon(
                        _isUnauthorized ? Icons.lock_outline : Icons.error_outline,
                        size: 40,
                        color: _isUnauthorized ? Colors.orange : Colors.red,
                      ),
                      const SizedBox(height: 10),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => _loadSummary(showSpinner: true),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              // ── Summary Cards ──────────────────────────────────────────────
              _buildSummaryGrid(fin: fin, hr: hr, inv: inv, ast: ast),
              const SizedBox(height: 16),

              // ── Charts Grid ────────────────────────────────────────────────
              _buildChartsSection(fin: fin, hr: hr, inv: inv, ast: ast, charts: charts),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryGrid({
    required Map<String, dynamic>? fin,
    required Map<String, dynamic>? hr,
    required Map<String, dynamic>? inv,
    required Map<String, dynamic>? ast,
  }) {
    final tiles = <Widget>[
      if (fin != null) ...[
        _summaryCard(
          'Sales Total',
          FormatService.formatCurrency(fin['sales_total'] ?? 0),
          'Receivable: ${FormatService.formatCurrency(fin['sales_outstanding'] ?? 0)} (${fin['sales_count'] ?? 0} invoices)',
          Icons.trending_up,
          Colors.green.shade700,
        ),
        _summaryCard(
          'Purchases Total',
          FormatService.formatCurrency(fin['purchases_total'] ?? 0),
          'Payable: ${FormatService.formatCurrency(fin['purchases_payable'] ?? 0)} (${fin['purchases_count'] ?? 0} bills)',
          Icons.shopping_bag_outlined,
          Colors.orange.shade800,
        ),
        _summaryCard(
          'Income vs Expenses',
          '${FormatService.formatCurrency(fin['income_total'] ?? 0)} In',
          'Expenses Out: ${FormatService.formatCurrency(fin['expenses_total'] ?? 0)}',
          Icons.swap_vert_circle_outlined,
          Colors.indigo.shade700,
        ),
        _summaryCard(
          'Cash & Bank Balance',
          FormatService.formatCurrency(fin['cash_bank_balance'] ?? 0),
          'Active payment accounts total',
          Icons.account_balance,
          Colors.teal.shade700,
        ),
      ],
      if (hr != null) ...[
        _summaryCard(
          'Workforce & Attendance',
          '${hr['active_employees'] ?? 0} Active',
          'Latest: ${hr['present_today'] ?? 0} Present • ${hr['half_day_today'] ?? 0} Half • ${hr['absent_today'] ?? 0} Absent',
          Icons.people_outline,
          Colors.blue.shade700,
        ),
        _summaryCard(
          'Payroll Summary',
          '${FormatService.formatCurrency(hr['payroll_paid_total'] ?? 0)} Paid',
          'Net: ${FormatService.formatCurrency(hr['payroll_net_total'] ?? 0)} • Due: ${FormatService.formatCurrency(hr['payroll_balance_due'] ?? 0)}',
          Icons.payments_outlined,
          Colors.deepPurple.shade700,
        ),
      ],
      if (inv != null)
        _summaryCard(
          'Inventory & Production',
          '${inv['products_count'] ?? 0} Products',
          'Stock: ${FormatService.formatNumber(inv['total_primary_stock'] ?? 0)} • Prod entries: ${inv['production_entries_this_month'] ?? 0}',
          Icons.inventory_2_outlined,
          Colors.blueGrey.shade700,
        ),
      if (ast != null)
        _summaryCard(
          'Assets & Maintenance',
          '${ast['total_assets'] ?? 0} Assets',
          'Maintenance: ${ast['under_maintenance'] ?? 0} • Expiring docs: ${ast['expiring_or_expired_docs'] ?? 0}',
          Icons.precision_manufacturing_outlined,
          Colors.brown.shade700,
        ),
    ];

    if (tiles.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(18),
          child: Text('No dashboard modules are permitted for your current role.'),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1100 ? 4 : (w >= 720 ? 3 : (w >= 460 ? 2 : 1));
        final spacing = 12.0;
        final cardW = (w - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: tiles.map((t) => SizedBox(width: cardW, child: t)).toList(),
        );
      },
    );
  }

  Widget _summaryCard(
    String title,
    String value,
    String subtitle,
    IconData icon,
    Color color,
  ) {
    return Card(
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: color.withValues(alpha: 0.12),
              child: Icon(icon, size: 22, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: color),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChartsSection({
    required Map<String, dynamic>? fin,
    required Map<String, dynamic>? hr,
    required Map<String, dynamic>? inv,
    required Map<String, dynamic>? ast,
    required Map<String, dynamic> charts,
  }) {
    final chartCards = <Widget>[];

    // 1. Income vs Expenses + Sales vs Purchases Grouped Bar
    if (fin != null) {
      final monthly = (charts['monthly_financial_trend'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final labels = monthly.map((m) => (m['label'] ?? '').toString()).toList();
      final incVals = monthly.map((m) => ((m['income'] as num?) ?? 0).toDouble()).toList();
      final expVals = monthly.map((m) => ((m['expenses'] as num?) ?? 0).toDouble()).toList();
      final salesVals = monthly.map((m) => ((m['sales'] as num?) ?? 0).toDouble()).toList();
      final purVals = monthly.map((m) => ((m['purchases'] as num?) ?? 0).toDouble()).toList();

      final hasIncExpMonthly = incVals.any((v) => v > 0) || expVals.any((v) => v > 0);
      final totalInc = ((fin['income_total'] as num?) ?? 0).toDouble();
      final totalExp = ((fin['expenses_total'] as num?) ?? 0).toDouble();
      final incExpGroups = hasIncExpMonthly
          ? [
              for (int i = 0; i < labels.length; i++)
                ChartSeriesBarGroup(label: labels[i], values: [incVals[i], expVals[i]]),
            ]
          : (totalInc > 0 || totalExp > 0)
              ? [ChartSeriesBarGroup(label: 'Period Total', values: [totalInc, totalExp])]
              : <ChartSeriesBarGroup>[];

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

      chartCards.add(
        DashboardChartCard(
          title: 'Income vs Expenses',
          subtitle: 'Ledger inflow vs outflow (${FormatService.currencyCode})',
          legend: [
            ChartSeriesMeta('Income', Colors.green.shade600),
            ChartSeriesMeta('Expenses', Colors.red.shade600),
          ],
          child: DashboardGroupedBarChart(
            groups: incExpGroups,
            series: [
              ChartSeriesMeta('Income', Colors.green.shade600),
              ChartSeriesMeta('Expenses', Colors.red.shade600),
            ],
            valueFormatter: (v) => FormatService.formatCurrency(v),
          ),
        ),
      );

      chartCards.add(
        DashboardChartCard(
          title: 'Sales vs Purchases',
          subtitle: 'Monthly billing & procurement comparison',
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

      chartCards.add(
        DashboardChartCard(
          title: 'Monthly Financial Trends',
          subtitle: '6-month revenue, expense & sales trajectory (tap point for values)',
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
    }

    // 2. Attendance Breakdown & Payroll Paid vs Outstanding
    if (hr != null) {
      final att = charts['attendance_breakdown'] is Map
          ? Map<String, dynamic>.from(charts['attendance_breakdown'])
          : <String, dynamic>{};
      final pres = ((att['present'] as num?) ?? 0).toDouble();
      final half = ((att['half_day'] as num?) ?? 0).toDouble();
      final abs = ((att['absent'] as num?) ?? 0).toDouble();
      final oth = ((att['other'] as num?) ?? 0).toDouble();
      final attTotal = (pres + half + abs + oth).toInt();

      chartCards.add(
        DashboardChartCard(
          title: 'Attendance Breakdown',
          subtitle: 'Present, Half-Day, Permission/Leave & Absent distribution',
          child: DashboardDonutChart(
            centerLabel: 'Entries',
            centerValue: '$attTotal',
            segments: [
              DonutSegmentItem(label: 'Present', value: pres, color: Colors.green.shade600),
              DonutSegmentItem(label: 'Half Day', value: half, color: Colors.amber.shade700),
              DonutSegmentItem(label: 'Absent', value: abs, color: Colors.red.shade600),
              DonutSegmentItem(label: 'Other / Leave', value: oth, color: Colors.blue.shade600),
            ],
          ),
        ),
      );

      final pay = charts['payroll_summary'] is Map
          ? Map<String, dynamic>.from(charts['payroll_summary'])
          : <String, dynamic>{};
      final paid = ((pay['paid_amount'] as num?) ?? 0).toDouble();
      final due = ((pay['balance_due'] as num?) ?? 0).toDouble();

      chartCards.add(
        DashboardChartCard(
          title: 'Payroll Status',
          subtitle: 'Salary Paid vs Outstanding Balance (${FormatService.currencyCode})',
          child: DashboardDonutChart(
            centerLabel: 'Total',
            centerValue: FormatService.formatCurrency(paid + due),
            segments: [
              DonutSegmentItem(label: 'Paid', value: paid, color: Colors.teal.shade600),
              DonutSegmentItem(label: 'Outstanding Due', value: due, color: Colors.deepOrange.shade600),
            ],
          ),
        ),
      );
    }

    // 3. Inventory Top Stock & Production Trends
    if (inv != null) {
      final topProds = (charts['inventory_top_products'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      chartCards.add(
        DashboardChartCard(
          title: 'Inventory Stock Summary',
          subtitle: 'Current primary stock levels by top products',
          child: DashboardHorizontalBarList(
            emptyMessage: 'No products configured yet.',
            items: topProds.map((p) {
              final q = ((p['stock_primary'] as num?) ?? 0).toDouble();
              final unit = (p['unit'] ?? '').toString();
              return HorizontalBarItem(
                label: (p['name'] ?? 'Product').toString(),
                value: q,
                formattedValue: '${FormatService.formatNumber(q)} $unit'.trim(),
                color: Colors.blueGrey.shade700,
              );
            }).toList(),
          ),
        ),
      );

      final prodTrend = (charts['production_trend'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      chartCards.add(
        DashboardChartCard(
          title: 'Production Trend',
          subtitle: 'Primary quantity produced over recent months',
          legend: [ChartSeriesMeta('Produced Qty', Colors.indigo.shade600)],
          child: DashboardTrendLineChart(
            labels: prodTrend.map((m) => (m['label'] ?? '').toString()).toList(),
            seriesValues: [
              prodTrend.map((m) => ((m['qty_primary'] as num?) ?? 0).toDouble()).toList(),
            ],
            series: [ChartSeriesMeta('Produced Qty', Colors.indigo.shade600)],
            valueFormatter: (v) => FormatService.formatNumber(v),
          ),
        ),
      );
    }

    // 4. Asset Status & Category Breakdown
    if (ast != null) {
      final astMap = charts['asset_breakdown'] is Map
          ? Map<String, dynamic>.from(charts['asset_breakdown'])
          : <String, dynamic>{};
      final byStatus = (astMap['by_status'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final byCat = (astMap['by_category'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      Color _statusColor(String s) {
        switch (s.toLowerCase()) {
          case 'active':
            return Colors.green.shade600;
          case 'under maintenance':
            return Colors.orange.shade700;
          case 'breakdown':
            return Colors.red.shade600;
          default:
            return Colors.blueGrey.shade600;
        }
      }

      chartCards.add(
        DashboardChartCard(
          title: 'Asset Status & Categories',
          subtitle: 'Operational condition & category count',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DashboardDonutChart(
                centerLabel: 'Assets',
                centerValue: '${ast['total_assets'] ?? 0}',
                segments: byStatus
                    .map(
                      (s) => DonutSegmentItem(
                        label: (s['status'] ?? 'Active').toString(),
                        value: ((s['count'] as num?) ?? 0).toDouble(),
                        color: _statusColor((s['status'] ?? '').toString()),
                      ),
                    )
                    .toList(),
              ),
              if (byCat.isNotEmpty) ...[
                const Divider(height: 20),
                DashboardHorizontalBarList(
                  items: byCat
                      .map(
                        (c) => HorizontalBarItem(
                          label: (c['category'] ?? 'Category').toString(),
                          value: ((c['count'] as num?) ?? 0).toDouble(),
                          formattedValue: '${c['count'] ?? 0}',
                          color: Colors.teal.shade700,
                        ),
                      )
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (chartCards.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 920 ? 2 : 1;
        final spacing = 14.0;
        final itemW = (w - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: chartCards.map((c) => SizedBox(width: itemW, child: c)).toList(),
        );
      },
    );
  }
}
