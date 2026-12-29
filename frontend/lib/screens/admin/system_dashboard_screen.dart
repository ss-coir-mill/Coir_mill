import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/company_provider.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';
import '../../widgets/dashboard_charts.dart';
import '../organization_dashboard_screen.dart';
import 'super_admin_landing_screen.dart';

class SystemDashboardScreen extends StatefulWidget {
  const SystemDashboardScreen({super.key});

  @override
  State<SystemDashboardScreen> createState() => _SystemDashboardScreenState();
}

class _SystemDashboardScreenState extends State<SystemDashboardScreen> {
  final ApiService _api = ApiService();
  Map<String, dynamic>? _summary;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (!cp.hasSuperAdminAuthority) {
        Navigator.pop(context);
        return;
      }
      _loadSystemSummary();
    });
  }

  Future<void> _loadSystemSummary() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final data = await _api.getSystemDashboardSummary();
      if (!mounted) return;
      setState(() {
        _summary = data;
        _isLoading = false;
        if (data == null) _error = 'Failed to load system dashboard metrics.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final orgRows = (_summary?['organisations_summary'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final compStatus = (_summary?['companies_status'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final assetStatus = (_summary?['asset_status'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return CustomScaffold(
      title: 'System Dashboard',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh, color: Colors.white),
          tooltip: 'Refresh System Dashboard',
          onPressed: _loadSystemSummary,
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _loadSystemSummary,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              color: Colors.indigo.shade900,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.insights, color: Colors.tealAccent, size: 26),
                        ),
                        const SizedBox(width: 12),
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Trakly System Dashboard',
                              style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              'System-wide authorized metrics, organizations & infrastructure overview',
                              style: TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      icon: const Icon(Icons.home_outlined, size: 17),
                      label: const Text('System Home'),
                      onPressed: () {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(builder: (_) => const SuperAdminLandingScreen()),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(42),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const Icon(Icons.error_outline, size: 38, color: Colors.red),
                      const SizedBox(height: 8),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _loadSystemSummary,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              LayoutBuilder(
                builder: (ctx, c) {
                  final w = c.maxWidth;
                  final cols = w >= 980 ? 3 : (w >= 540 ? 2 : 1);
                  final spacing = 12.0;
                  final itemW = (w - spacing * (cols - 1)) / cols;
                  final cards = [
                    _kpiCard('Total Organizations', '${_summary?['total_organisations'] ?? 0}', 'Registered tenants', Icons.corporate_fare, Colors.indigo),
                    _kpiCard('Companies', '${_summary?['total_companies'] ?? 0}', '${_summary?['active_companies'] ?? 0} Active', Icons.business, Colors.teal),
                    _kpiCard('Active Users', '${_summary?['active_users'] ?? 0}', 'Across all organizations', Icons.group, Colors.blue),
                    _kpiCard('Total Employees', '${_summary?['total_employees'] ?? 0}', 'System-wide workforce', Icons.badge_outlined, Colors.deepPurple),
                    _kpiCard('Physical Assets', '${_summary?['total_assets'] ?? 0}', 'Active tracked assets', Icons.precision_manufacturing_outlined, Colors.orange.shade800),
                  ];
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: cards.map((k) => SizedBox(width: itemW, child: k)).toList(),
                  );
                },
              ),
              const SizedBox(height: 18),

              LayoutBuilder(
                builder: (ctx, c) {
                  final w = c.maxWidth;
                  final cols = w >= 900 ? 2 : 1;
                  final spacing = 14.0;
                  final itemW = (w - spacing * (cols - 1)) / cols;
                  final panels = <Widget>[
                    DashboardChartCard(
                      title: 'Companies per Organization',
                      subtitle: 'Total vs Active companies across organizations',
                      legend: [
                        ChartSeriesMeta('Total', Colors.indigo.shade600),
                        ChartSeriesMeta('Active', Colors.teal.shade600),
                      ],
                      child: DashboardGroupedBarChart(
                        groups: orgRows.take(8).map((o) {
                          return ChartSeriesBarGroup(
                            label: (o['code'] ?? o['name'] ?? 'Org').toString(),
                            values: [
                              ((o['company_count'] as num?) ?? 0).toDouble(),
                              ((o['active_company_count'] as num?) ?? 0).toDouble(),
                            ],
                          );
                        }).toList(),
                        series: [
                          ChartSeriesMeta('Total', Colors.indigo.shade600),
                          ChartSeriesMeta('Active', Colors.teal.shade600),
                        ],
                        valueFormatter: (v) => v.toInt().toString(),
                      ),
                    ),
                    DashboardChartCard(
                      title: 'Asset Lifecycle Status (System)',
                      subtitle: 'Operational condition distribution',
                      child: DashboardDonutChart(
                        centerLabel: 'Assets',
                        centerValue: '${_summary?['total_assets'] ?? 0}',
                        segments: assetStatus.map((s) {
                          final st = (s['status'] ?? 'Active').toString();
                          Color col = Colors.blueGrey.shade600;
                          if (st.toLowerCase() == 'active') col = Colors.green.shade600;
                          if (st.toLowerCase().contains('maint')) col = Colors.orange.shade700;
                          if (st.toLowerCase() == 'breakdown') col = Colors.red.shade600;
                          return DonutSegmentItem(
                            label: st,
                            value: ((s['count'] as num?) ?? 0).toDouble(),
                            color: col,
                          );
                        }).toList(),
                      ),
                    ),
                    if (compStatus.isNotEmpty)
                      DashboardChartCard(
                        title: 'Company Provisioning Status',
                        subtitle: 'Registry status breakdown',
                        child: DashboardDonutChart(
                          centerLabel: 'Companies',
                          centerValue: '${_summary?['total_companies'] ?? 0}',
                          segments: compStatus.map((s) {
                            final st = (s['status'] ?? 'Active').toString();
                            return DonutSegmentItem(
                              label: st,
                              value: ((s['count'] as num?) ?? 0).toDouble(),
                              color: st == 'Active' ? Colors.teal.shade600 : Colors.amber.shade700,
                            );
                          }).toList(),
                        ),
                      ),
                  ];
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: panels.map((p) => SizedBox(width: itemW, child: p)).toList(),
                  );
                },
              ),
              const SizedBox(height: 18),

              const Text(
                'Organizations Overview',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...orgRows.map((o) {
                final oid = (o['id'] as num?)?.toInt();
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Colors.indigo.shade50,
                      child: Icon(Icons.corporate_fare, color: Colors.indigo.shade700),
                    ),
                    title: Text(
                      (o['name'] ?? 'Organization').toString(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      'Companies: ${o['company_count'] ?? 0} (${o['active_company_count'] ?? 0} active)',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: FilledButton.tonalIcon(
                      icon: const Icon(Icons.analytics_outlined, size: 16),
                      label: const Text('Org Dashboard'),
                      onPressed: oid == null
                          ? null
                          : () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => OrganizationDashboardScreen(initialOrganisationId: oid),
                                ),
                              );
                            },
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kpiCard(String title, String value, String subtitle, IconData icon, Color color) {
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
                  Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
                  Text(subtitle, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
