import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/inapp_notification_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_update_dialog.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/device_permission_onboarding_dialog.dart';
import 'admin/company_management_screen.dart';
import 'admin/role_management_screen.dart';
import 'admin/user_management_screen.dart';
import 'config_screen.dart';
import 'dashboard_screen.dart';
import 'notifications_center_screen.dart';

/// Clean Organization-level Home landing page (navigation & company switcher only;
/// analytics/KPIs live strictly inside [OrganizationDashboardScreen]).
class OrganizationHomeScreen extends StatefulWidget {
  final int? initialOrganisationId;

  const OrganizationHomeScreen({
    super.key,
    this.initialOrganisationId,
  });

  @override
  State<OrganizationHomeScreen> createState() => _OrganizationHomeScreenState();
}

class _OrganizationHomeScreenState extends State<OrganizationHomeScreen> {
  bool _checkedOnboarding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      checkAndPromptForAppUpdate(context);
      final cp = Provider.of<CompanyProvider>(context, listen: false);
      if (!_checkedOnboarding) {
        _checkedOnboarding = true;
        DevicePermissionOnboardingDialog.maybeShowOnFirstLogin(
          context,
          username: cp.currentUsername,
        );
      }
    });
  }

  Future<void> _enterCompanyHome(Map<String, dynamic> company) async {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final api = Provider.of<ApiService>(context, listen: false);
    await cp.setActiveCompany(api, company);
    final cid = cp.currentCompanyId;
    if (cid != null) {
      InAppNotificationFeed.instance.retainPolling(companyId: cid);
    }
    SyncService.triggerAutoSync(debounceSeconds: 1);
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const DashboardScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final orgId = widget.initialOrganisationId ?? cp.currentOrgId;
    final orgName = (cp.currentOrgName != null && cp.currentOrgName!.trim().isNotEmpty)
        ? cp.currentOrgName!.trim()
        : (cp.availableOrganisations.isNotEmpty
            ? (cp.availableOrganisations.first['name'] ?? 'Organization').toString()
            : 'Organization');
    final companies = cp.availableCompanies
        .where((c) => orgId == null ||
            (c['organization_id'] ?? c['organisation_id']) == orgId ||
            cp.availableOrganisations.length <= 1)
        .toList();

    return CustomScaffold(
      title: 'Organization Home',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const AppUpdateBanner(),
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            color: Colors.indigo.shade50,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.indigo.shade700,
                    child: const Icon(Icons.corporate_fare, color: Colors.white, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          orgName,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                            color: Colors.indigo.shade900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Organization Home • Select a company workspace or open Dashboard from the side menu',
                          style: TextStyle(fontSize: 12.5, color: Colors.indigo.shade700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Authorized Companies',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (companies.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(18),
                child: Text('No companies assigned under this organization.'),
              ),
            )
          else
            ...companies.map((c) {
              final status = (c['status'] ?? 'Active').toString();
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: Colors.teal.shade50,
                    child: Icon(Icons.business, color: Colors.teal.shade700),
                  ),
                  title: Text(
                    (c['name'] ?? 'Company').toString(),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    'Code: ${c['code'] ?? '—'} • Status: $status',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: FilledButton.tonalIcon(
                    icon: const Icon(Icons.login, size: 16),
                    label: const Text('Open Home'),
                    onPressed: status == 'Active' ? () => _enterCompanyHome(c) : null,
                  ),
                ),
              );
            }),
          const SizedBox(height: 18),
          const Text(
            'Organization Navigation',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              if (cp.isOrgAdmin || cp.hasPermission('company', 'read') || cp.hasPermission('company', 'manage'))
                _navTile(
                  context,
                  'Manage Companies',
                  Icons.domain,
                  Colors.teal,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CompanyManagementScreen())),
                ),
              if (cp.isOrgAdmin || cp.hasPermission('users', 'read') || cp.hasPermission('users', 'manage'))
                _navTile(
                  context,
                  'Users & Access',
                  Icons.group_outlined,
                  Colors.indigo,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UserManagementScreen())),
                ),
              if (cp.isOrgAdmin || cp.hasPermission('roles', 'read') || cp.hasPermission('settings.roles', 'view'))
                _navTile(
                  context,
                  'Roles & Permissions',
                  Icons.security_outlined,
                  Colors.blueGrey,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RoleManagementScreen())),
                ),
              _navTile(
                context,
                'Notifications',
                Icons.notifications_outlined,
                Colors.orange.shade800,
                () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsCenterScreen())),
              ),
              if (cp.canAccessSettings)
                _navTile(
                  context,
                  'Settings & Config',
                  Icons.settings_outlined,
                  Colors.purple,
                  () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ConfigScreen())),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _navTile(
    BuildContext context,
    String label,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    return SizedBox(
      width: 195,
      child: Card(
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: color.withValues(alpha: 0.12),
                  child: Icon(icon, size: 19, color: color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
