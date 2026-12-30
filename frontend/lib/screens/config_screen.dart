import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/appearance_format_settings_sections.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/device_permission_onboarding_dialog.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/remark_display.dart';
import '../widgets/styled_tab_bar.dart';
import 'package:image_picker/image_picker.dart';
import '../providers/company_provider.dart';
import '../services/database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'payment_account_screen.dart';
import 'financial_period_ledger_screen.dart';
import 'notification_configuration_screen.dart';
import 'party_management_screen.dart';
import 'product_screen.dart';
import 'company_select_screen.dart';
import 'admin/organization_management_screen.dart';
import 'admin/company_management_screen.dart';
import 'admin/user_management_screen.dart';
import 'admin/role_management_screen.dart';
import 'admin/permission_management_screen.dart';
import 'admin/user_role_assignment_screen.dart';
import 'admin/role_permission_screen.dart';
import 'admin/audit_log_screen.dart';
import 'admin/notification_provider_dashboard_screen.dart';
import 'config/asset_configuration_screen.dart';

class ConfigScreen extends StatelessWidget {
  const ConfigScreen({super.key});

  void _push(BuildContext context, String title, Widget child) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: child,
        ),
      ),
    );
  }

  void _pushAppConfig(BuildContext context, String title, String category) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: AppConfigList(category: category),
        ),
      ),
    );
  }

  Widget _buildCategoryCard(
    BuildContext context,
    String title,
    String subtitle,
    IconData icon,
    List<Widget> children, {
    bool initiallyExpanded = false,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      elevation: 2,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primary.withValues(alpha: isDark ? 0.2 : 0.1),
          child: Icon(icon, color: theme.colorScheme.primary),
        ),
        title: Text(
          title,
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: theme.colorScheme.onSurface),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: isDark ? Colors.grey.shade300 : Colors.grey.shade600, fontSize: 12),
        ),
        childrenPadding: EdgeInsets.zero,
        children: children,
      ),
    );
  }

  Widget _buildConfigItem(String title, IconData icon, VoidCallback onTap) {
    return Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        return ListTile(
          leading: Icon(icon, color: isDark ? theme.colorScheme.primary : Colors.blueGrey),
          title: Text(title, style: TextStyle(fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface)),
          trailing: Icon(Icons.chevron_right, color: isDark ? Colors.grey.shade400 : Colors.grey),
          onTap: onTap,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final isSys = company.isSuperAdmin;

    final canAccessWageBasedPay = isSys ||
        company.hasPermission('hr.wage_based_pay', 'configure') ||
        company.hasPermission('hr.wages', 'configure') ||
        company.hasLookupPermission('Wage Type', 'view') ||
        company.hasLookupPermission('Wage Type', 'manage');

    final systemItems = <Widget>[
      if (isSys || company.hasPermission('settings.organisation', 'view') || company.hasPermission('settings.organisation', 'manage') || company.hasPermission('organisation', 'read') || company.hasPermission('organisation', 'manage'))
        _buildConfigItem(
          'Organization',
          Icons.corporate_fare,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const OrganizationManagementScreen()),
          ),
        ),
      if (isSys || company.hasPermission('settings.companies', 'view') || company.hasPermission('settings.companies', 'manage') || company.hasPermission('settings.companies', 'create') || company.hasPermission('company', 'read') || company.hasPermission('company', 'manage'))
        _buildConfigItem(
          'Companies',
          Icons.domain,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CompanyManagementScreen()),
          ),
        ),
      if (isSys || company.hasPermission('settings.users', 'view') || company.hasPermission('settings.users', 'create') || company.hasPermission('settings.users', 'edit') || company.hasPermission('settings.users', 'manage') || company.hasPermission('settings.users', 'assign_role') || company.hasPermission('settings.users', 'delete') || company.hasPermission('users', 'read') || company.hasPermission('users', 'manage'))
        _buildConfigItem(
          'Users',
          Icons.people,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const UserManagementScreen()),
          ),
        ),
      if (isSys || company.hasPermission('settings.roles', 'view') || company.hasPermission('settings.roles', 'manage') || company.hasPermission('roles', 'read') || company.hasPermission('roles', 'manage'))
        _buildConfigItem(
          'Roles',
          Icons.admin_panel_settings,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const RoleManagementScreen()),
          ),
        ),
      if (isSys)
        _buildConfigItem(
          'Permissions',
          Icons.key,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PermissionManagementScreen()),
          ),
        ),
      if (isSys || company.hasPermission('settings.roles', 'view') || company.hasPermission('settings.roles', 'manage') || company.hasPermission('roles.permissions', 'view') || company.hasPermission('roles', 'manage'))
        _buildConfigItem(
          'Role Permissions',
          Icons.lock_person,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const RolePermissionScreen()),
          ),
        ),
      if (isSys || company.hasPermission('settings.users', 'assign_role') || company.hasPermission('settings.users', 'manage') || company.hasPermission('users', 'manage') || company.hasPermission('settings.roles', 'manage'))
        _buildConfigItem(
          'User Roles',
          Icons.badge,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const UserRoleAssignmentScreen()),
          ),
        ),
      if (isSys ||
          company.hasPermission('system.audit', 'view') ||
          company.hasPermission('system.audit', 'export') ||
          company.hasPermission('system.recycle_bin', 'view') ||
          company.hasPermission('system.recycle_bin', 'restore') ||
          company.hasPermission('audit', 'read') ||
          company.hasPermission('audit', 'view'))
        _buildConfigItem(
          'Activity History & Recycle Bin',
          Icons.history_edu,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AuditLogScreen()),
          ),
        ),
      if (isSys ||
          company.hasPermission('system.recycle_bin', 'view') ||
          company.hasPermission('system.recycle_bin', 'restore'))
        _buildConfigItem(
          'Safe Recycle Bin',
          Icons.restore_from_trash_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AuditLogScreen(initialTabIndex: 1)),
          ),
        ),

      if (isSys || company.canSwitchCompany)
        _buildConfigItem(
          'Switch Company',
          Icons.swap_horiz,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CompanySelectScreen(isFirstLogin: false)),
          ),
        ),
      if (isSys || company.hasPermission('config.display_prefs', 'manage') || company.hasPermission('config.items', 'view') || company.hasPermission('settings.lookups', 'view'))
        _buildConfigItem(
          'Display Prefs',
          Icons.settings_display,
          () => _push(context, 'Display Prefs', const DisplayPrefsTab()),
        ),
      if (isSys ||
          company.hasSuperAdminAuthority ||
          company.hasPermission('settings.preferences', 'view') ||
          company.hasPermission('settings.preferences', 'manage') ||
          company.hasPermission('settings.round_off', 'view') ||
          company.hasPermission('settings.round_off', 'manage') ||
          company.hasPermission('settings.global_preferences', 'manage'))
        _buildConfigItem(
          'Format & Appearance',
          Icons.palette_outlined,
          () => _push(context, 'Format & Appearance', const FormatSettingsTab()),
        ),
      if (isSys ||
          company.hasSuperAdminAuthority ||
          company.hasPermission('settings.notification_config', 'view') ||
          company.hasPermission('settings.notification_config', 'manage') ||
          company.hasPermission('settings.global_preferences', 'manage') ||
          (!company.hasPermission('settings.notification_config', 'view') &&
              (company.hasPermission('settings.preferences', 'view') ||
                  company.hasPermission('settings.preferences', 'manage'))))
        _buildConfigItem(
          'Notification Configuration',
          Icons.notifications_paused_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const NotificationConfigurationScreen()),
          ),
        ),
      if (isSys)
        _buildConfigItem(
          'Notification Providers',
          Icons.notifications_active_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const NotificationProviderDashboardScreen()),
          ),
        ),
      _buildConfigItem(
        'Device Permissions',
        Icons.security_update_good_outlined,
        () => showDialog(
          context: context,
          builder: (_) => DevicePermissionOnboardingDialog(
            username: company.currentUsername,
            isFirstLoginFlow: false,
          ),
        ),
      ),
      if (isSys)
        _buildConfigItem(
          'Cloud Database & Sync',
          Icons.cloud_sync,
          () => _push(
            context,
            'Cloud Database & Sync',
            const CloudSyncTab(),
          ),
        ),
    ];

    final assetItems = <Widget>[
      if (isSys || company.hasPermission('assets.config', 'manage') || company.hasPermission('assets', 'manage'))
        _buildConfigItem(
          'Asset Category Configuration',
          Icons.category,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AssetConfigurationScreen(initialTabIndex: 0)),
          ),
        ),
      if (isSys || company.hasPermission('assets.config', 'manage') || company.hasPermission('assets', 'manage') || company.hasPermission('assets.categories', 'view'))
        _buildConfigItem(
          'Field Lookup',
          Icons.tune,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AssetConfigurationScreen(initialTabIndex: 1)),
          ),
        ),
    ];

    final productItems = <Widget>[
      if (isSys || company.hasPermission('inventory.categories', 'manage') || company.hasPermission('inventory.categories', 'view') || company.hasLookupPermission('Product Type', 'view') || company.hasLookupPermission('Product Type', 'manage'))
        _buildConfigItem(
          'Product Types',
          Icons.category,
          () => _push(context, 'Product Types', const ProductTypesTab()),
        ),
      if (isSys || company.hasPermission('inventory.products', 'view') || company.hasPermission('inventory.products', 'create') || company.hasPermission('inventory.products', 'edit') || company.hasPermission('inventory.products', 'manage') || company.hasPermission('inventory.items', 'manage'))
        _buildConfigItem(
          'Products',
          Icons.history,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ProductScreen()),
          ),
        ),
      if (isSys || company.hasPermission('inventory.ratios', 'configure') || company.hasPermission('production.ratios', 'view') || company.hasPermission('production.batches', 'manage'))
        _buildConfigItem(
          'Production Ratios',
          Icons.calculate,
          () => _push(
            context,
            'Production Ratios',
            const ProductionRatiosTab(),
          ),
        ),
      if (isSys || company.hasPermission('inventory.units', 'configure') || company.hasPermission('inventory.units', 'manage') || company.hasLookupPermission('Unit of Measurement', 'view') || company.hasLookupPermission('Unit of Measurement', 'manage'))
        _buildConfigItem(
          'Units of Measurement',
          Icons.straighten,
          () => _pushAppConfig(
            context,
            'Units of Measurement',
            'Unit of Measurement',
          ),
        ),
    ];

    final contactItems = <Widget>[
      if (isSys ||
          company.hasPermission('hr.employees', 'view') ||
          company.hasPermission('purchases.vendors', 'view') ||
          company.hasPermission('sales.customers', 'view') ||
          company.hasPermission('parties.other', 'view') ||
          company.hasPermission('parties.other', 'create') ||
          company.hasPermission('parties.other', 'edit') ||
          company.hasPermission('settings.lookups', 'manage') ||
          company.hasPermission('ledger.periods', 'view'))
        _buildConfigItem(
          'Party Management (Employees, Vendors, Clients, Other Parties)',
          Icons.groups_2_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const PartyManagementScreen()),
          ),
        ),
      if (isSys || company.hasPermission('sales.customers', 'view') || company.hasPermission('sales.customers', 'manage') || company.hasLookupPermission('Customer Group', 'view') || company.hasLookupPermission('Customer Group', 'manage'))
        _buildConfigItem(
          'Customer Groups',
          Icons.groups,
          () => _pushAppConfig(
            context,
            'Customer Groups',
            'Customer Group',
          ),
        ),
      if (isSys || company.hasPermission('purchases.vendors', 'view') || company.hasPermission('purchases.vendors', 'manage') || company.hasLookupPermission('Vendor Group', 'view') || company.hasLookupPermission('Vendor Group', 'manage'))
        _buildConfigItem(
          'Vendor Groups',
          Icons.business_center,
          () => _pushAppConfig(
            context,
            'Vendor Groups',
            'Vendor Group',
          ),
        ),
    ];

    final financeItems = <Widget>[
      if (isSys ||
          company.hasPermission('ledger.periods', 'view') ||
          company.hasPermission('ledger.periods', 'manage') ||
          company.hasPermission('ledger.periods', 'close') ||
          company.hasPermission('ledger.periods', 'reopen') ||
          company.hasPermission('ledger', 'manage'))
        _buildConfigItem(
          'Financial Periods & Balances',
          Icons.calendar_month_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const FinancialPeriodLedgerScreen(
                initialEntityType: 'payment_account',
              ),
            ),
          ),
        ),
      if (isSys || company.hasPermission('ledger.accounts', 'view') || company.hasPermission('ledger.accounts', 'manage') || company.hasPermission('ledger', 'manage'))
        _buildConfigItem(
          'Payment Accounts',
          Icons.account_balance_wallet,
          () => _push(
            context,
            'Payment Accounts',
            const PaymentAccountScreen(),
          ),
        ),
      if (isSys || company.hasPermission('ledger.accounts', 'view') || company.hasPermission('ledger.accounts', 'manage') || company.hasLookupPermission('Payment Account Type', 'view') || company.hasLookupPermission('Payment Account Type', 'manage'))
        _buildConfigItem(
          'Payment Account Types',
          Icons.credit_card,
          () => _pushAppConfig(
            context,
            'Payment Account Types',
            'Payment Account Type',
          ),
        ),
      if (isSys || company.hasPermission('ledger.daily', 'view') || company.hasPermission('ledger.daily', 'manage') || company.hasLookupPermission('Payment Mode', 'view') || company.hasLookupPermission('Payment Mode', 'manage'))
        _buildConfigItem(
          'Payment Mode',
          Icons.payments_outlined,
          () => _pushAppConfig(
            context,
            'Payment Mode',
            'Payment Mode',
          ),
        ),
    ];

    final canViewGeneralExpenseLookup = isSys ||
        company.hasPermission('ledger.daily', 'view') ||
        company.hasPermission('ledger.daily', 'manage') ||
        company.hasPermission('ledger', 'manage') ||
        company.hasLookupPermission('General Expense Category', 'view') ||
        company.hasLookupPermission('General Expense Category', 'manage');
    final canViewGeneralIncomeLookup = isSys ||
        company.hasPermission('ledger.daily', 'view') ||
        company.hasPermission('ledger.daily', 'manage') ||
        company.hasPermission('ledger', 'manage') ||
        company.hasLookupPermission('General Income Category', 'view') ||
        company.hasLookupPermission('General Income Category', 'manage');

    final dailyLedgerItems = <Widget>[
      if (canViewGeneralExpenseLookup || canViewGeneralIncomeLookup)
        _buildConfigItem(
          'General Transactions',
          Icons.account_balance_wallet_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => GeneralTransactionsLookupScreen(
                showExpenseCategories: canViewGeneralExpenseLookup,
                showIncomeCategories: canViewGeneralIncomeLookup,
              ),
            ),
          ),
        ),
    ];

    final hrItems = <Widget>[
      if (isSys ||
          company.hasSuperAdminAuthority ||
          company.hasPermission('hr', 'manage') ||
          company.hasPermission('hr.employees', 'view') ||
          company.hasPermission('hr.employees', 'manage') ||
          company.hasLookupPermission('Designation', 'view') ||
          company.hasLookupPermission('Designation', 'manage'))
        _buildConfigItem(
          'Designation Configuration',
          Icons.work_outline,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const HrLookupConfigScreen(
                category: 'Designation',
                title: 'Designation Configuration',
                subtitle: 'Settings & Config → HR & Payroll → Designation Configuration',
                descriptionText:
                    'Manage standardized employee designations (e.g. Operator, Helper, Supervisor). '
                    'Active designations appear in Add Employee and Employee Info dropdowns.',
              ),
            ),
          ),
        ),
      if (isSys ||
          company.hasSuperAdminAuthority ||
          company.hasPermission('hr', 'manage') ||
          company.hasPermission('hr.employees', 'view') ||
          company.hasPermission('hr.employees', 'manage') ||
          company.hasLookupPermission('Employee Type', 'view') ||
          company.hasLookupPermission('Employee Type', 'manage'))
        _buildConfigItem(
          'Employee Type Configuration',
          Icons.groups_outlined,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const HrLookupConfigScreen(
                category: 'Employee Type',
                title: 'Employee Type Configuration',
                subtitle: 'Settings & Config → HR & Payroll → Employee Type Configuration',
                descriptionText:
                    'Configure Employee Types (Company Employee, External Employee, Intern / Trainee, '
                    'Temporary / Seasonal, Consultant, or custom types). New types appear in filters and collapsible groups across Employees and Attendance.',
              ),
            ),
          ),
        ),
      if (canAccessWageBasedPay)
        _buildConfigItem(
          'Wage-Based Pay',
          Icons.price_change,
          () => _push(
            context,
            'Wage-Based Pay',
            const WageBasedPayTab(),
          ),
        ),
      if (isSys ||
          company.hasSuperAdminAuthority ||
          company.hasPermission('hr', 'manage') ||
          company.hasLookupPermission('Job Work Type', 'view') ||
          company.hasLookupPermission('Job Work Type', 'manage') ||
          company.hasLookupPermission('Job Type', 'view') ||
          company.hasLookupPermission('Job Type', 'manage'))
        _buildConfigItem(
          'Job Work Types',
          Icons.work_history,
          () => _push(context, 'Job Work Types', const JobTypesTab()),
        ),
    ];

    final hasAnyVisibleSection = systemItems.isNotEmpty ||
        assetItems.isNotEmpty ||
        productItems.isNotEmpty ||
        contactItems.isNotEmpty ||
        financeItems.isNotEmpty ||
        dailyLedgerItems.isNotEmpty ||
        hrItems.isNotEmpty;

    return CustomScaffold(
      title: 'Settings & Configuration',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (systemItems.isNotEmpty) ...[
            Builder(builder: (context) {
              final hasOrgAccess = isSys || company.hasPermission('organisation', 'read') || company.hasPermission('organisation', 'manage') || company.hasPermission('settings.organisation', 'view') || company.hasPermission('settings.organisation', 'manage');
              return _buildCategoryCard(
                context,
                'System',
                hasOrgAccess ? 'Organization, Companies, Users, Roles, and Access Control' : 'Companies, Users, Roles, and Access Control',
                Icons.settings_system_daydream,
                systemItems,
              );
            }),
          ],
          if (assetItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'Asset Configuration',
              'Unified organization categories, dynamic fields, document compliance, and maintenance rules',
              Icons.precision_manufacturing_outlined,
              assetItems,
            ),
          ],
          if (productItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'Product',
              'Product and manufacturing configuration',
              Icons.category,
              productItems,
            ),
          ],
          if (contactItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'Party Management',
              'Employees, Vendors, Clients, Other Parties & party groups',
              Icons.people,
              contactItems,
            ),
          ],
          if (financeItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'Finance',
              'Finance-related configuration',
              Icons.attach_money,
              financeItems,
            ),
          ],
          if (dailyLedgerItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'Daily Ledger',
              'General Transactions & Daily Ledger lookups',
              Icons.menu_book_outlined,
              dailyLedgerItems,
            ),
          ],
          if (hrItems.isNotEmpty) ...[
            _buildCategoryCard(
              context,
              'HR & Payroll',
              'Designations, employee types, wage types, and job work types',
              Icons.badge_outlined,
              hrItems,
            ),
          ],
          if (!hasAnyVisibleSection) ...[
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.shield_outlined, size: 54, color: Colors.grey.shade400),
                      const SizedBox(height: 14),
                      Text(
                        'No Permitted Configuration Subsections',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.grey.shade800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your assigned role (${company.currentRole ?? "User"}) has no active permissions for configuration subsections. Please contact an administrator.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// --- Daily Ledger -> General Transactions Lookups ---
class GeneralTransactionsLookupScreen extends StatelessWidget {
  final bool showExpenseCategories;
  final bool showIncomeCategories;

  const GeneralTransactionsLookupScreen({
    super.key,
    this.showExpenseCategories = true,
    this.showIncomeCategories = true,
  });

  @override
  Widget build(BuildContext context) {
    final tabs = <Tab>[];
    final views = <Widget>[];

    if (showExpenseCategories) {
      tabs.add(const Tab(text: 'Expense Categories'));
      views.add(const AppConfigList(category: 'General Expense Category'));
    }
    if (showIncomeCategories) {
      tabs.add(const Tab(text: 'Income Categories'));
      views.add(const AppConfigList(category: 'General Income Category'));
    }

    if (tabs.length <= 1) {
      return Scaffold(
        appBar: AppBar(title: const Text('General Transactions')),
        body: views.isNotEmpty
            ? views.first
            : const Center(child: Text('No lookup categories permitted.')),
      );
    }

    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('General Transactions'),
          bottom: AppStyledTabBar(tabs: tabs),
        ),
        body: TabBarView(children: views),
      ),
    );
  }
}

// --- Wage-Based Pay Configuration Tab ---
class WageBasedPayTab extends StatelessWidget {
  const WageBasedPayTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Theme.of(context).primaryColor.withValues(alpha: 0.06),
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.price_change, color: Theme.of(context).primaryColor, size: 22),
                  const SizedBox(width: 8),
                  const Text(
                    'Wage Types / Wage-Based Pay',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Configure the wage types and master pay scales available for employees (e.g. Hourly, Daily, Monthly, Per Unit). '
                'These lookup definitions drive employee wage assignments and automatic payroll calculations.',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
        const Expanded(
          child: AppConfigList(category: 'Wage Type'),
        ),
      ],
    );
  }
}

class _DialogCleanupScope extends StatefulWidget {
  final VoidCallback onDispose;
  final Widget child;
  const _DialogCleanupScope({required this.onDispose, required this.child});

  @override
  State<_DialogCleanupScope> createState() => _DialogCleanupScopeState();
}

class _DialogCleanupScopeState extends State<_DialogCleanupScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class HrLookupConfigScreen extends StatelessWidget {
  final String category;
  final String title;
  final String subtitle;
  final String descriptionText;
  final bool autoOpenAdd;

  const HrLookupConfigScreen({
    super.key,
    required this.category,
    required this.title,
    required this.subtitle,
    this.descriptionText = '',
    this.autoOpenAdd = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            color: isDark
                ? Colors.teal.shade900.withValues(alpha: 0.28)
                : Colors.teal.shade50,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.teal.shade200 : Colors.teal.shade800,
                  ),
                ),
                if (descriptionText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    descriptionText,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: AppConfigList(
              category: category,
              autoOpenAdd: autoOpenAdd,
            ),
          ),
        ],
      ),
    );
  }
}

// --- Dynamic App Configuration Component ---
class AppConfigList extends StatefulWidget {
  final String category;
  final bool autoOpenAdd;
  const AppConfigList({super.key, required this.category, this.autoOpenAdd = false});

  @override
  State<AppConfigList> createState() => _AppConfigListState();
}

class _AppConfigListState extends State<AppConfigList> {
  List<Map<String, dynamic>> _configs = [];
  bool _isLoading = true;
  String _search = '';
  String _statusFilter = 'All';

  @override
  void initState() {
    super.initState();
    _loadData().then((_) {
      if (widget.autoOpenAdd && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final createdName = await _showAddEditDialog();
          if (createdName != null && createdName.isNotEmpty && mounted) {
            Navigator.pop(context, createdName);
          }
        });
      }
    });
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final data = await api.getAppConfigurations(category: widget.category);
    if (mounted) {
      setState(() {
        _configs = data;
        _isLoading = false;
      });
    }
  }

  static const List<String> _paymentModeCategories = [
    'Cash',
    'UPI',
    'Bank Transfer',
    'Cheque',
    'Card',
    'Other',
  ];

  static String _inferPaymentModeCategory(String? modeName) {
    final clean = (modeName ?? '').trim().toLowerCase();
    if (clean.contains('cash') || clean.contains('petty')) return 'Cash';
    if (clean.contains('upi') || clean.contains('gpay') || clean.contains('phonepe') || clean.contains('paytm')) {
      return 'UPI';
    }
    if (clean.contains('cheque') || clean.contains('demand draft') || clean == 'dd') return 'Cheque';
    if (clean.contains('bank') || clean.contains('neft') || clean.contains('rtgs') || clean.contains('imps')) {
      return 'Bank Transfer';
    }
    if (clean.contains('card') || clean.contains('debit') || clean.contains('credit') || clean.contains('pos')) {
      return 'Card';
    }
    if (clean.isEmpty) return 'Cash';
    return 'Other';
  }

  static Map<String, dynamic> _parseConfigExtraData(dynamic raw) {
    if (raw == null) return {};
    if (raw is Map) return Map<String, dynamic>.from(raw);
    final str = raw.toString().trim();
    if (str.isEmpty || str == 'null') return {};
    try {
      final decoded = jsonDecode(str);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return {};
  }

  Future<String?> _showAddEditDialog([Map<String, dynamic>? item]) async {
    final coordinator = FormValidationCoordinator();
    final nameCtrl = TextEditingController(text: item?['name']);
    final descCtrl = TextEditingController(text: item?['description']?.toString() ?? '');
    final sortOrderCtrl = TextEditingController(
      text: item != null && item['sort_order'] != null ? item['sort_order'].toString() : '',
    );
    bool isActive = (item?['status'] ?? 'Active') == 'Active';
    final bool isPaymentMode = widget.category == 'Payment Mode';
    final existingExtra = _parseConfigExtraData(item?['extra_data']);

    String selectedModeType = (existingExtra['mode_type'] ?? '').toString().trim();
    if (!_paymentModeCategories.contains(selectedModeType)) {
      selectedModeType = _inferPaymentModeCategory(item?['name']?.toString());
    }
    bool modeTypeManuallyChosen = item != null || (existingExtra['mode_type'] != null);

    final upiIdCtrl = TextEditingController(text: existingExtra['upi_id']?.toString() ?? '');
    final upiProviderCtrl = TextEditingController(text: existingExtra['provider']?.toString() ?? '');
    final transferRailCtrl = TextEditingController(text: existingExtra['rail']?.toString() ?? '');
    final bankNoteCtrl = TextEditingController(text: existingExtra['bank_note']?.toString() ?? '');
    final chequeTypeCtrl = TextEditingController(text: existingExtra['cheque_type']?.toString() ?? '');
    final clearingDaysCtrl = TextEditingController(text: existingExtra['clearing_days']?.toString() ?? '');
    final cardNetworkCtrl = TextEditingController(text: existingExtra['card_network']?.toString() ?? '');
    final otherNoteCtrl = TextEditingController(text: existingExtra['note']?.toString() ?? '');
    bool requiresRef = existingExtra['req_ref'] == true;

    String? dialogError;
    bool isSaving = false;

    void disposeControllers() {
      coordinator.dispose();
      nameCtrl.dispose();
      descCtrl.dispose();
      sortOrderCtrl.dispose();
      upiIdCtrl.dispose();
      upiProviderCtrl.dispose();
      transferRailCtrl.dispose();
      bankNoteCtrl.dispose();
      chequeTypeCtrl.dispose();
      clearingDaysCtrl.dispose();
      cardNetworkCtrl.dispose();
      otherNoteCtrl.dispose();
    }

    final String? res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DialogCleanupScope(
        onDispose: disposeControllers,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(item == null ? 'Add ${widget.category}' : 'Edit ${widget.category}'),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (dialogError != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          border: Border.all(color: Colors.red.shade300),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                dialogError!,
                                style: const TextStyle(color: Colors.red, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextFormField(
                      key: const Key('config_name_field'),
                      controller: nameCtrl,
                      autofocus: true,
                      enabled: !isSaving,
                      onChanged: isPaymentMode
                          ? (v) {
                              if (!modeTypeManuallyChosen) {
                                setDialogState(() {
                                  selectedModeType = _inferPaymentModeCategory(v);
                                });
                              }
                            }
                          : null,
                      decoration: appInputDecoration(
                        label: widget.category == 'Payment Mode'
                            ? 'Payment Mode Name'
                            : widget.category == 'General Expense Category'
                                ? 'Expense Category Name'
                                : widget.category == 'General Income Category'
                                    ? 'Income Category Name'
                                    : 'Name',
                        required: true,
                        hintText: widget.category == 'Payment Mode'
                            ? 'e.g. UPI, Bank Transfer, RTGS'
                            : widget.category == 'General Expense Category'
                                ? 'e.g. Office Supplies, Electricity, Travel'
                                : widget.category == 'General Income Category'
                                    ? 'e.g. Scrap Sale, Bank Interest, Rental'
                                    : 'Enter ${widget.category.toLowerCase()} name',
                      ),
                      validator: (v) => AppValidators.requiredText(v, widget.category),
                    ),
                    if (isPaymentMode) ...[
                      const SizedBox(height: 12),
                      AppStandardDropdown<String>(
                        key: const Key('pm_mode_type_dropdown'),
                        value: selectedModeType,
                        items: _paymentModeCategories,
                        labelText: 'Mode Category',
                        hintText: 'Select Mode Category',
                        isRequired: true,
                        enabled: !isSaving,
                        validator: (v) => AppValidators.requiredDropdown(v, 'Mode Category'),
                        onChanged: isSaving
                            ? null
                            : (val) {
                                if (val != null) {
                                  setDialogState(() {
                                    modeTypeManuallyChosen = true;
                                    selectedModeType = val;
                                    dialogError = null;
                                  });
                                  coordinator.onFormChanged();
                                }
                              },
                      ),
                      if (selectedModeType == 'UPI') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_upi_id_field'),
                          controller: upiIdCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Default UPI ID / VPA (Optional)',
                            hintText: 'e.g. coirmill@upi',
                          ),
                          validator: (v) {
                            final upiVal = (v ?? '').trim();
                            if (upiVal.isNotEmpty && (!upiVal.contains('@') || upiVal.contains(' '))) {
                              return 'Enter a valid UPI ID (e.g. business@upi)';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_upi_provider_field'),
                          controller: upiProviderCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'UPI App / Handle (Optional)',
                            hintText: 'e.g. GPay / PhonePe / Paytm',
                          ),
                        ),
                      ] else if (selectedModeType == 'Bank Transfer') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_transfer_rail_field'),
                          controller: transferRailCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Transfer Method / Rail (Optional)',
                            hintText: 'e.g. NEFT / RTGS / IMPS / Direct',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_bank_note_field'),
                          controller: bankNoteCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Clearing / Bank Instructions (Optional)',
                            hintText: 'Optional clearing or settlement instructions',
                          ),
                        ),
                      ] else if (selectedModeType == 'Cheque') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_cheque_type_field'),
                          controller: chequeTypeCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Cheque / DD Type (Optional)',
                            hintText: 'e.g. Account Payee / PDC / Demand Draft',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_clearing_days_field'),
                          controller: clearingDaysCtrl,
                          enabled: !isSaving,
                          keyboardType: TextInputType.number,
                          decoration: appInputDecoration(
                            label: 'Clearing Days (Optional)',
                            hintText: 'e.g. 2',
                          ),
                          validator: (v) {
                            final clearVal = (v ?? '').trim();
                            if (clearVal.isEmpty) return null;
                            final parsedDays = int.tryParse(clearVal);
                            if (parsedDays == null || parsedDays < 0) {
                              return 'Clearing Days must be a valid non-negative integer';
                            }
                            return null;
                          },
                        ),
                      ] else if (selectedModeType == 'Card') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_card_network_field'),
                          controller: cardNetworkCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Card Network / POS (Optional)',
                            hintText: 'e.g. Visa / Mastercard / RuPay',
                          ),
                        ),
                      ] else if (selectedModeType == 'Other') ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          key: const Key('pm_other_note_field'),
                          controller: otherNoteCtrl,
                          enabled: !isSaving,
                          decoration: appInputDecoration(
                            label: 'Mode Details / Instructions (Optional)',
                            hintText: 'Enter mode notes or instructions',
                          ),
                        ),
                      ],
                      if (selectedModeType != 'Cash') ...[
                        const SizedBox(height: 6),
                        SwitchListTile(
                          key: const Key('pm_requires_ref_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            selectedModeType == 'Cheque'
                                ? 'Require Cheque Number / Ref'
                                : 'Require Transaction Ref / UTR',
                            style: const TextStyle(fontSize: 13),
                          ),
                          value: requiresRef,
                          onChanged: isSaving ? null : (val) => setDialogState(() => requiresRef = val),
                        ),
                      ],
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: descCtrl,
                      enabled: !isSaving,
                      decoration: appInputDecoration(
                        label: 'Description',
                        hintText: 'Brief description of this lookup option',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: sortOrderCtrl,
                      enabled: !isSaving,
                      keyboardType: TextInputType.number,
                      decoration: appInputDecoration(
                        label: 'Display Order',
                        hintText: 'Numeric display order (e.g. 1, 2, 3)',
                      ),
                      validator: (v) {
                        final raw = (v ?? '').trim();
                        if (raw.isEmpty) return null;
                        if (int.tryParse(raw) == null) return 'Enter a whole number';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      title: const Text('Status (Active / Inactive)'),
                      value: isActive,
                      onChanged: isSaving ? null : (val) => setDialogState(() => isActive = val),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx, null),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: isSaving ? null : () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final trimmed = nameCtrl.text.trim();
                  final hasDup = _configs.any((c) {
                    if (item != null && c['id'] == item['id']) return false;
                    return (c['name'] ?? '').toString().trim().toLowerCase() ==
                        trimmed.toLowerCase();
                  });
                  if (hasDup) {
                    setDialogState(() {
                      dialogError =
                          '"$trimmed" already exists in ${widget.category}. Duplicate entries are not allowed.';
                    });
                    return;
                  }
                  String? extraDataJson;
                  if (isPaymentMode) {
                    final upiVal = upiIdCtrl.text.trim();
                    final clearVal = clearingDaysCtrl.text.trim();
                    final extraMap = <String, dynamic>{
                      'mode_type': selectedModeType,
                      if (upiVal.isNotEmpty) 'upi_id': upiVal,
                      if (upiProviderCtrl.text.trim().isNotEmpty) 'provider': upiProviderCtrl.text.trim(),
                      if (transferRailCtrl.text.trim().isNotEmpty) 'rail': transferRailCtrl.text.trim(),
                      if (bankNoteCtrl.text.trim().isNotEmpty) 'bank_note': bankNoteCtrl.text.trim(),
                      if (chequeTypeCtrl.text.trim().isNotEmpty) 'cheque_type': chequeTypeCtrl.text.trim(),
                      if (clearVal.isNotEmpty) 'clearing_days': int.parse(clearVal),
                      if (cardNetworkCtrl.text.trim().isNotEmpty) 'card_network': cardNetworkCtrl.text.trim(),
                      if (otherNoteCtrl.text.trim().isNotEmpty) 'note': otherNoteCtrl.text.trim(),
                      if (selectedModeType != 'Cash' && requiresRef) 'req_ref': true,
                    };
                    extraDataJson = jsonEncode(extraMap);
                    if (extraDataJson.length > 255) {
                      setDialogState(() => dialogError = 'Mode configuration details exceed 255 characters. Shorten optional notes.');
                      return;
                    }
                  }
                  setDialogState(() {
                    isSaving = true;
                    dialogError = null;
                  });
                  final api = Provider.of<ApiService>(context, listen: false);
                  final data = <String, dynamic>{
                    'category': widget.category,
                    'name': trimmed,
                    'description': descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                    'sort_order': int.tryParse(sortOrderCtrl.text.trim()) ?? 0,
                    'status': isActive ? 'Active' : 'Inactive',
                    if (extraDataJson != null) 'extra_data': extraDataJson,
                  };
                  try {
                    if (item == null) {
                      await api.addAppConfiguration(data);
                    } else {
                      await api.updateAppConfiguration(item['id'], data);
                    }
                    if (ctx.mounted) Navigator.pop(ctx, trimmed);
                  } catch (e) {
                    String err = e.toString();
                    if (err.startsWith('Exception: ')) {
                      err = err.substring(11);
                    }
                    setDialogState(() {
                      isSaving = false;
                      dialogError = err;
                    });
                  }
                },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );

    if (res != null) {
      _loadData();
      return res;
    }
    return null;
  }

  Future<void> _toggleStatus(Map<String, dynamic> item) async {
    final bool currentlyActive =
        (item['status'] ?? 'Active').toString().trim().toLowerCase() == 'active';
    final String nextStatus = currentlyActive ? 'Inactive' : 'Active';
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      await api.updateAppConfiguration(item['id'], {
        'category': widget.category,
        'name': item['name'],
        'description': item['description'],
        'sort_order': item['sort_order'] ?? 0,
        'status': nextStatus,
        if (item['extra_data'] != null) 'extra_data': item['extra_data'],
      });
      await _loadData();
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '"${item['name']}" marked as $nextStatus.',
            ),
            backgroundColor: currentlyActive ? Colors.orange.shade700 : Colors.teal,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Failed to update status: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _deleteConfig(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Option'),
        content: Text('Are you sure you want to delete "${item['name']}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteAppConfiguration(item['id']);
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final canManage = !company.isReadOnly &&
        (company.isSuperAdmin ||
            company.hasSuperAdminAuthority ||
            company.hasLookupPermission(widget.category, 'manage') ||
            company.hasLookupPermission(widget.category, 'create') ||
            company.hasPermission('settings.lookups', 'manage'));

    final filtered = _configs.where((c) {
      final matchesSearch = (c['name'] ?? '').toString().toLowerCase().contains(
            _search.toLowerCase(),
          ) ||
          (c['description'] ?? '').toString().toLowerCase().contains(
            _search.toLowerCase(),
          );
      if (!matchesSearch) return false;
      if (_statusFilter == 'All') return true;
      final stat = (c['status'] ?? 'Active').toString().trim().toLowerCase();
      return stat == _statusFilter.toLowerCase();
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: Key('app_config_search_${widget.category.toLowerCase().replaceAll(' ', '_')}'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search...',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              if (canManage) ...[
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  key: Key('app_config_add_${widget.category.toLowerCase().replaceAll(' ', '_')}'),
                  onPressed: () => _showAddEditDialog(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add'),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: ['All', 'Active', 'Inactive'].map((f) {
                final selected = _statusFilter == f;
                return ChoiceChip(
                  label: Text(f, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  onSelected: (_) => setState(() => _statusFilter = f),
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
          ),
        ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (ctx, i) {
                    final item = filtered[i];
                    final isActive = item['status'] == 'Active';
                    final desc = item['description']?.toString() ?? '';
                    final sortOrder = item['sort_order'];
                    final pmExtra = widget.category == 'Payment Mode'
                        ? _parseConfigExtraData(item['extra_data'])
                        : const <String, dynamic>{};
                    final pmModeType = widget.category == 'Payment Mode'
                        ? ((pmExtra['mode_type'] ?? '').toString().trim().isNotEmpty
                            ? pmExtra['mode_type'].toString().trim()
                            : _inferPaymentModeCategory(item['name']?.toString()))
                        : '';
                    final pmSummaryParts = <String>[
                      if ((pmExtra['upi_id'] ?? '').toString().trim().isNotEmpty)
                        'UPI: ${pmExtra['upi_id']}',
                      if ((pmExtra['provider'] ?? '').toString().trim().isNotEmpty)
                        '${pmExtra['provider']}',
                      if ((pmExtra['rail'] ?? '').toString().trim().isNotEmpty)
                        'Rail: ${pmExtra['rail']}',
                      if ((pmExtra['cheque_type'] ?? '').toString().trim().isNotEmpty)
                        '${pmExtra['cheque_type']}',
                      if (pmExtra['clearing_days'] != null)
                        'Clearing: ${pmExtra['clearing_days']}d',
                      if ((pmExtra['card_network'] ?? '').toString().trim().isNotEmpty)
                        '${pmExtra['card_network']}',
                      if (pmExtra['req_ref'] == true) 'Ref Required',
                    ];
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isActive ? Colors.teal.shade50 : Colors.grey.shade200,
                          child: Icon(
                            widget.category == 'Payment Mode'
                                ? Icons.payments_outlined
                                : (widget.category == 'Payment Account Type' ? Icons.credit_card : Icons.label_outline),
                            color: isActive ? Colors.teal.shade700 : Colors.grey.shade600,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          item['name'] ?? '',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isActive ? null : Colors.grey.shade600,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (desc.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(desc, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                            ],
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(color: isActive ? Colors.green.shade200 : Colors.red.shade200),
                                  ),
                                  child: Text(
                                    item['status'] ?? 'Active',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                    ),
                                  ),
                                ),
                                if (pmModeType.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.indigo.shade50,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: Colors.indigo.shade200),
                                    ),
                                    child: Text(
                                      pmModeType,
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.indigo.shade800),
                                    ),
                                  ),
                                if (sortOrder != null)
                                  Text(
                                    'Order: $sortOrder',
                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  ),
                              ],
                            ),
                            if (pmSummaryParts.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                pmSummaryParts.join(' • '),
                                style: TextStyle(fontSize: 11, color: Colors.teal.shade800),
                              ),
                            ],
                          ],
                        ),
                        trailing: canManage
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    key: Key('app_config_toggle_${item['id']}'),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      isActive ? Icons.toggle_on : Icons.toggle_off,
                                      color: isActive ? Colors.green.shade700 : Colors.grey.shade600,
                                      size: 26,
                                    ),
                                    onPressed: () => _toggleStatus(item),
                                    tooltip: isActive ? 'Deactivate' : 'Activate',
                                  ),
                                  IconButton(
                                    key: Key('app_config_edit_${item['id']}'),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.edit, color: Colors.blue, size: 20),
                                    onPressed: () => _showAddEditDialog(item),
                                    tooltip: 'Edit',
                                  ),
                                  IconButton(
                                    key: Key('app_config_delete_${item['id']}'),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                    onPressed: () => _deleteConfig(item),
                                    tooltip: 'Delete',
                                  ),
                                ],
                              )
                            : null,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// --- Company Profile ---
class CompanyProfileTab extends StatefulWidget {
  const CompanyProfileTab({super.key});

  @override
  State<CompanyProfileTab> createState() => _CompanyProfileTabState();
}

class _CompanyProfileTabState extends State<CompanyProfileTab> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _mdCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final profile = await api.getCompanyProfile();
    if (profile != null) {
      _nameCtrl.text = profile['company_name'] ?? profile['name'] ?? '';
      _mdCtrl.text = profile['managing_director_name'] ?? profile['owner'] ?? '';
      _phoneCtrl.text = profile['phone'] ?? '';
      _emailCtrl.text = profile['email'] ?? '';
      _addressCtrl.text = profile['address'] ?? '';
      _descCtrl.text = profile['description'] ?? '';
    }
    setState(() => _isLoading = false);
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    bool ok = await api.updateCompanyProfile({
      'company_name': _nameCtrl.text.trim(),
      'name': _nameCtrl.text.trim(),
      'managing_director_name': _mdCtrl.text.trim(),
      'owner': _mdCtrl.text.trim(),
      'phone': _phoneCtrl.text.trim(),
      'email': _emailCtrl.text.trim(),
      'address': _addressCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
    });
    if (ok) {
      // refresh global state
      await Provider.of<CompanyProvider>(
        context,
        listen: false,
      ).fetchCompanyInfo(api);
    }
    setState(() => _isLoading = false);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ok ? 'Profile Updated' : 'Error updating')),
      );
    }
  }

  Future<void> _pickAndUploadLogo() async {
    final ImagePicker picker = ImagePicker();
    final XFile? image = await picker.pickImage(source: ImageSource.gallery);
    if (image != null) {
      setState(() => _isLoading = true);
      final api = Provider.of<ApiService>(context, listen: false);
      final bytes = await image.readAsBytes();
      final fname = image.name.trim().isNotEmpty ? image.name : 'company_logo.png';
      final uploadedUrl = await api.uploadLogoBytes(bytes, fname);
      final ok = uploadedUrl != null;
      if (ok) {
        final cp = Provider.of<CompanyProvider>(context, listen: false);
        await cp.fetchCompanyInfo(api);
        await cp.refreshProfile(api);
      }
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'Company logo uploaded and updated.' : 'Logo upload failed.'),
          backgroundColor: ok ? Colors.green : Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final logoPath = company.getLogoUrl();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            Card(
              color: Colors.teal.shade50,
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.teal.shade200),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.apartment, color: Colors.teal, size: 28),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              "Active Company Details",
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Text(
                              "Active Company: ${company.companyName} (${company.currentCompanyCode ?? ''})",
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade800),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (company.canAddCompany) ...[
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text("Add Company", style: TextStyle(fontSize: 11)),
                            onPressed: () {
                              CompanySelectScreen.showAddCompanyDialog(context);
                            },
                          ),
                          const SizedBox(width: 8),
                        ],
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.teal.shade800,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          ),
                          icon: const Icon(Icons.swap_horiz, size: 16),
                          label: const Text("Switch", style: TextStyle(fontSize: 11)),
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const CompanySelectScreen(isFirstLogin: false),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              onTap: _pickAndUploadLogo,
              child: CircleAvatar(
                radius: 40,
                backgroundImage: Provider.of<ApiService>(context, listen: false)
                    .buildMediaImageProvider(logoPath),
                child: Provider.of<ApiService>(context, listen: false)
                            .buildMediaImageProvider(logoPath) ==
                        null
                    ? const Icon(Icons.add_a_photo, size: 40)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "Tap to upload logo",
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Company Name'),
            ),
            TextFormField(
              controller: _mdCtrl,
              decoration: const InputDecoration(labelText: 'Managing Director Name'),
            ),
            TextFormField(
              controller: _phoneCtrl,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
            TextFormField(
              controller: _emailCtrl,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            TextFormField(
              controller: _addressCtrl,
              decoration: const InputDecoration(labelText: 'Address'),
            ),
            TextFormField(
              controller: _descCtrl,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 20),
            if (!company.isReadOnly &&
                (company.hasSuperAdminAuthority ||
                    company.isCompanyAdmin ||
                    company.hasPermission('settings.companies', 'manage') ||
                    company.hasPermission('settings', 'manage')))
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  backgroundColor: Colors.teal,
                  foregroundColor: Colors.white,
                ),
                onPressed: _saveProfile,
                child: const Text('Save Profile'),
              ),
            if (company.canAddCompany || company.hasSuperAdminAuthority || company.hasPermission('settings.companies', 'manage')) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  foregroundColor: Colors.teal,
                ),
                icon: const Icon(Icons.add_business),
                label: const Text("Manage Companies & Add New Company"),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const CompanySelectScreen(isFirstLogin: false),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// --- Credentials (User Profile & Management) ---
typedef SystemUsersTab = CredentialsTab;

class CredentialsTab extends StatelessWidget {
  const CredentialsTab({super.key});

  @override
  Widget build(BuildContext context) {
    return const UserManagementScreen(isEmbedded: true);
  }
}

// --- Production Ratios ---
class ProductionRatiosTab extends StatefulWidget {
  const ProductionRatiosTab({super.key});

  @override
  State<ProductionRatiosTab> createState() => _ProductionRatiosTabState();
}

class _ProductionRatiosTabState extends State<ProductionRatiosTab> {
  List<dynamic> _ratios = [];
  List<dynamic> _products = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final ratios = await api.getRatios();
    final prods = await api.getProducts();

    // Products are now the source for both manufactured items and raw materials
    setState(() {
      _ratios = ratios;
      _products = prods;
      _isLoading = false;
    });
  }

  void _showAddEditDialog([dynamic ratio]) {
    final isEdit = ratio != null;
    final coordinator = FormValidationCoordinator();
    final fgQtyCtrl = TextEditingController(
      text: isEdit && ratio['fg_qty'] != null ? ratio['fg_qty'].toString() : '1.0',
    );
    final rmQtyCtrl = TextEditingController(
      text: isEdit && ratio['rm_qty'] != null ? ratio['rm_qty'].toString() : '1.0',
    );

    var finishedGoods = _products.where((p) {
      final name = p['product_type']?['name']?.toString().toLowerCase() ?? '';
      return name.contains('finished') ||
          name.contains('good') ||
          name.contains('fg');
    }).toList();
    if (finishedGoods.isEmpty)
      finishedGoods = _products; // Fallback if no specific type found

    var rawMaterials = _products.where((p) {
      final name = p['product_type']?['name']?.toString().toLowerCase() ?? '';
      return name.contains('raw') ||
          name.contains('material') ||
          name.contains('rm');
    }).toList();
    if (rawMaterials.isEmpty) rawMaterials = _products; // Fallback

    int? selectedProduct = (isEdit)
        ? ratio['product_id']
        : (finishedGoods.isNotEmpty ? finishedGoods.first['id'] : null);
    int? selectedMaterial = (isEdit)
        ? ratio['raw_material_product_id']
        : (rawMaterials.isNotEmpty ? rawMaterials.first['id'] : null);

    String fgUnit = isEdit ? (ratio['fg_unit_type'] ?? 'Primary') : 'Primary';
    String rmUnit = isEdit ? (ratio['rm_unit_type'] ?? 'Primary') : 'Primary';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final fg = selectedProduct != null
              ? _products.cast<Map<String, dynamic>?>().firstWhere(
                  (p) => p?['id'] == selectedProduct,
                  orElse: () => null,
                )
              : null;
          final rm = selectedMaterial != null
              ? _products.cast<Map<String, dynamic>?>().firstWhere(
                  (p) => p?['id'] == selectedMaterial,
                  orElse: () => null,
                )
              : null;

          List<String> fgUnits = ['Primary'];
          if (fg != null &&
              fg['secondary_unit'] != null &&
              fg['secondary_unit'].toString().isNotEmpty)
            fgUnits.add('Secondary');
          if (!fgUnits.contains(fgUnit)) fgUnit = fgUnits.first;

          List<String> rmUnits = ['Primary'];
          if (rm != null &&
              rm['secondary_unit'] != null &&
              rm['secondary_unit'].toString().isNotEmpty)
            rmUnits.add('Secondary');
          if (!rmUnits.contains(rmUnit)) rmUnit = rmUnits.first;

          return AlertDialog(
            title: Text(isEdit ? "Edit Ratio" : "Add Production Ratio"),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    const Text(
                      "Finished Good",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    AppStandardDropdown<int>(
                      value: selectedProduct,
                      items: finishedGoods.map((p) => p['id'] as int).toList(),
                      labelText: 'Finished Good',
                      hintText: 'Select Finished Good',
                      isRequired: true,
                      itemLabel: (pid) {
                        final p = finishedGoods.firstWhere((item) => item['id'] == pid, orElse: () => null);
                        return p != null ? p['name'].toString() : 'Product #$pid';
                      },
                      validator: (v) => AppValidators.requiredDropdown(v, 'Finished Good'),
                      onChanged: (v) {
                        setDialogState(() => selectedProduct = v);
                        coordinator.onFormChanged();
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: fgQtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: appInputDecoration(
                              label: "Quantity",
                              required: true,
                              hintText: 'Enter qty',
                            ),
                            validator: (v) => AppValidators.numberField(v, 'Finished Good Quantity'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AppStandardDropdown<String>(
                            value: fgUnit,
                            items: fgUnits,
                            labelText: 'Unit',
                            hintText: 'Select Unit',
                            isRequired: true,
                            enableSearch: false,
                            itemLabel: (u) {
                              if (u == 'Primary') return (fg?['primary_unit'] ?? 'Primary').toString();
                              if (u == 'Secondary') return (fg?['secondary_unit'] ?? 'Secondary').toString();
                              return u;
                            },
                            onChanged: (v) => setDialogState(() => fgUnit = v ?? fgUnit),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const Text(
                      "Requires Raw Material",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    AppStandardDropdown<int>(
                      value: selectedMaterial,
                      items: rawMaterials.map((p) => p['id'] as int).toList(),
                      labelText: 'Raw Material',
                      hintText: 'Select Raw Material',
                      isRequired: true,
                      itemLabel: (pid) {
                        final p = rawMaterials.firstWhere((item) => item['id'] == pid, orElse: () => null);
                        return p != null ? p['name'].toString() : 'Material #$pid';
                      },
                      validator: (v) => AppValidators.requiredDropdown(v, 'Raw Material'),
                      onChanged: (v) {
                        setDialogState(() => selectedMaterial = v);
                        coordinator.onFormChanged();
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: rmQtyCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: appInputDecoration(
                              label: "Quantity",
                              required: true,
                              hintText: 'Enter qty',
                            ),
                            validator: (v) => AppValidators.numberField(v, 'Raw Material Quantity'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AppStandardDropdown<String>(
                            value: rmUnit,
                            items: rmUnits,
                            labelText: 'Unit',
                            hintText: 'Select Unit',
                            isRequired: true,
                            enableSearch: false,
                            itemLabel: (u) {
                              if (u == 'Primary') return (rm?['primary_unit'] ?? 'Primary').toString();
                              if (u == 'Secondary') return (rm?['secondary_unit'] ?? 'Secondary').toString();
                              return u;
                            },
                            onChanged: (v) => setDialogState(() => rmUnit = v ?? rmUnit),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final api = Provider.of<ApiService>(context, listen: false);
                  final data = {
                    'product_id': selectedProduct,
                    'raw_material_product_id': selectedMaterial,
                    'fg_qty': double.tryParse(fgQtyCtrl.text.trim()) ?? 1.0,
                    'fg_unit_type': fgUnit,
                    'rm_qty': double.tryParse(rmQtyCtrl.text.trim()) ?? 1.0,
                    'rm_unit_type': rmUnit,
                  };
                  if (context.mounted) Navigator.pop(context);
                  setState(() => _isLoading = true);
                  if (isEdit) {
                    await api.updateRatio(ratio['id'], data);
                  } else {
                    await api.addRatio(data);
                  }
                  _loadData();
                },
                child: Text(isEdit ? "Update" : "Add"),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      coordinator.dispose();
      fgQtyCtrl.dispose();
      rmQtyCtrl.dispose();
    });
  }

  Future<void> _deleteRatio(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Ratio?"),
        content: const Text(
          "Are you sure? This will stop automatic raw material deduction for this product.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Delete", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await api.deleteRatio(id);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Production ratio deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete ratio: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadData();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final canManage = company.isSuperAdmin ||
        company.hasPermission('inventory.ratios', 'configure') ||
        company.hasPermission('production.batches', 'manage') ||
        company.hasPermission('settings.lookups', 'manage');

    return Column(
      children: [
        if (canManage)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton.icon(
              onPressed: () => _showAddEditDialog(),
              icon: const Icon(Icons.add),
              label: const Text("Define New Ratio"),
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: _ratios.length,
            itemBuilder: (context, index) {
              final r = _ratios[index];
              final fg = r['product'] ?? {};
              final rm = r['raw_material'] ?? {};

              String fgUnitLabel = r['fg_unit_type'] == 'Secondary'
                  ? (fg['secondary_unit'] ?? 'Secondary')
                  : (fg['primary_unit'] ?? 'Primary');
              String rmUnitLabel = r['rm_unit_type'] == 'Secondary'
                  ? (rm['secondary_unit'] ?? 'Secondary')
                  : (rm['primary_unit'] ?? 'Primary');

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.compare_arrows),
                  ),
                  title: Text(fg['name'] ?? 'Unknown Product'),
                  subtitle: Text(
                    "${r['rm_qty']} $rmUnitLabel of ${rm['name'] ?? 'Unknown Material'} per ${r['fg_qty']} $fgUnitLabel",
                  ),
                  trailing: canManage
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () => _showAddEditDialog(r),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: () => _deleteRatio(r['id']),
                            ),
                          ],
                        )
                      : null,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// --- Product Types ---
class ProductTypesTab extends StatefulWidget {
  final bool autoOpenAdd;
  const ProductTypesTab({super.key, this.autoOpenAdd = false});

  @override
  State<ProductTypesTab> createState() => _ProductTypesTabState();
}

class _ProductTypesTabState extends State<ProductTypesTab> {
  List<dynamic> _types = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadTypes().then((_) {
      if (widget.autoOpenAdd && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final createdName = await _showAddEditDialog();
          if (createdName != null && createdName.isNotEmpty && mounted) {
            Navigator.pop(context, createdName);
          }
        });
      }
    });
  }

  Future<void> _loadTypes() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final types = await api.getProductTypes();
      if (mounted) {
        setState(() {
          _types = types;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<String?> _showAddEditDialog([dynamic type]) async {
    final isEdit = type != null;
    final coordinator = FormValidationCoordinator();
    final nameCtrl = TextEditingController(text: isEdit ? type['name'] : '');
    String? dialogError;
    bool isSaving = false;

    void disposeControllers() {
      coordinator.dispose();
      nameCtrl.dispose();
    }

    final String? res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DialogCleanupScope(
        onDispose: disposeControllers,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(isEdit ? "Edit Product Type" : "Add Product Type"),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (dialogError != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          border: Border.all(color: Colors.red.shade300),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                dialogError!,
                                style: const TextStyle(color: Colors.red, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextFormField(
                      controller: nameCtrl,
                      autofocus: true,
                      enabled: !isSaving,
                      decoration: appInputDecoration(
                        label: "Type Name",
                        required: true,
                        hintText: "e.g. Raw Material",
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Type Name'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx, null),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: isSaving ? null : () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final trimmed = nameCtrl.text.trim();
                  setDialogState(() {
                    isSaving = true;
                    dialogError = null;
                  });
                  final api = Provider.of<ApiService>(context, listen: false);
                  try {
                    if (isEdit) {
                      await api.updateProductType(type['id'], {'name': trimmed});
                    } else {
                      await api.addProductType({'name': trimmed});
                    }
                    if (ctx.mounted) Navigator.pop(ctx, trimmed);
                  } catch (e) {
                    String err = e.toString();
                    if (err.startsWith('Exception: ')) {
                      err = err.substring(11);
                    }
                    setDialogState(() {
                      isSaving = false;
                      dialogError = err;
                    });
                  }
                },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(isEdit ? "Update" : "Add"),
              ),
            ],
          ),
        ),
      ),
    );

    if (res != null) {
      _loadTypes();
      return res;
    }
    return null;
  }

  Future<void> _showManageSubTypesDialog(Map<String, dynamic> type) async {
    final int? typeId = int.tryParse(type['id']?.toString() ?? '');
    if (typeId == null) return;
    final String typeName = (type['name'] ?? '').toString();
    final api = Provider.of<ApiService>(context, listen: false);
    List<Map<String, dynamic>> subTypes = [];
    if (type['sub_types'] is List) {
      subTypes = (type['sub_types'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    bool loading = subTypes.isEmpty;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          if (loading) {
            loading = false;
            api.getProductSubTypes(typeId: typeId).then((fetched) {
              if (ctx.mounted) {
                setDlgState(() => subTypes = fetched);
              }
            }).catchError((e) {
              if (ctx.mounted) {
                setDlgState(() => errorMsg = e.toString().replaceFirst('Exception: ', ''));
              }
            });
          } else {
            api.getProductSubTypes(typeId: typeId).then((fetched) {
              if (ctx.mounted && fetched.length != subTypes.length) {
                setDlgState(() => subTypes = fetched);
              }
            }).catchError((_) {});
          }

          Future<void> openSubForm([Map<String, dynamic>? existing]) async {
            final isEdit = existing != null;
            final coordinator = FormValidationCoordinator();
            final nameCtrl = TextEditingController(text: isEdit ? (existing['name']?.toString() ?? '') : '');
            final descCtrl = TextEditingController(text: isEdit ? (existing['description']?.toString() ?? '') : '');
            String? formErr;
            bool saving = false;
            try {
              await showDialog<void>(
                context: ctx,
                barrierDismissible: false,
                builder: (fCtx) => StatefulBuilder(
                  builder: (fCtx, setFormState) => AlertDialog(
                    title: Text(isEdit ? 'Edit Sub-Type ($typeName)' : 'Add Sub-Type ($typeName)'),
                    content: SingleChildScrollView(
                      child: Form(
                        key: coordinator.formKey,
                        autovalidateMode: coordinator.autovalidateMode,
                        onChanged: coordinator.onFormChanged,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppRequiredLegend(),
                            const SizedBox(height: 8),
                            ValidationSummaryBanner(coordinator: coordinator),
                            if (formErr != null)
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(8),
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: Colors.red.shade50,
                                  border: Border.all(color: Colors.red.shade300),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(formErr!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                              ),
                            TextFormField(
                              controller: nameCtrl,
                              autofocus: true,
                              enabled: !saving,
                              decoration: appInputDecoration(
                                label: 'Sub-Type Name',
                                required: true,
                                hintText: 'e.g. Grade A / Export Quality',
                              ),
                              validator: (v) => AppValidators.requiredText(v, 'Sub-Type Name'),
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: descCtrl,
                              enabled: !saving,
                              decoration: appInputDecoration(
                                label: 'Description (Optional)',
                                hintText: 'Optional sub-type notes',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: saving ? null : () => Navigator.pop(fCtx),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        onPressed: saving
                            ? null
                            : () async {
                                if (!await coordinator.validateAndFocus()) {
                                  setFormState(() {});
                                  return;
                                }
                                final cleanName = nameCtrl.text.trim();
                                setFormState(() {
                                  saving = true;
                                  formErr = null;
                                });
                                try {
                                  if (isEdit) {
                                    await api.updateProductSubType(
                                      int.parse(existing['id'].toString()),
                                      {'name': cleanName, 'description': descCtrl.text.trim()},
                                    );
                                  } else {
                                    await api.addProductSubType(typeId, {
                                      'name': cleanName,
                                      'description': descCtrl.text.trim(),
                                    });
                                  }
                                  final refreshed = await api.getProductSubTypes(typeId: typeId);
                                  if (ctx.mounted) setDlgState(() => subTypes = refreshed);
                                  if (fCtx.mounted) Navigator.pop(fCtx);
                                } catch (e) {
                                  setFormState(() {
                                    saving = false;
                                    formErr = e.toString().replaceFirst('Exception: ', '');
                                  });
                                }
                              },
                        child: Text(isEdit ? 'Update' : 'Add'),
                      ),
                    ],
                  ),
                ),
              );
            } finally {
              coordinator.dispose();
              nameCtrl.dispose();
              descCtrl.dispose();
            }
          }

          final cpSub = Provider.of<CompanyProvider>(ctx);
          final bool canManageSub = !cpSub.isReadOnly && (
              cpSub.hasSuperAdminAuthority ||
              cpSub.isCompanyAdmin ||
              cpSub.hasPermission('settings.lookups', 'manage') ||
              cpSub.hasPermission('settings', 'manage'));
          return AlertDialog(
            title: Row(
              children: [
                Expanded(child: Text('Sub-Types — $typeName')),
                if (canManageSub)
                  ElevatedButton.icon(
                    onPressed: () => openSubForm(),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add'),
                  ),
              ],
            ),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 460,
                maxHeight: MediaQuery.sizeOf(context).height * 0.72,
              ),
              child: SingleChildScrollView(
                child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (errorMsg != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(errorMsg!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                  if (subTypes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'No sub-types configured for this product type.\nAdd sub-types only if needed.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: subTypes.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final st = subTypes[idx];
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.subdirectory_arrow_right, size: 18, color: Colors.teal),
                            title: Text((st['name'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: (st['description'] ?? '').toString().isNotEmpty
                                ? Text(st['description'].toString(), style: const TextStyle(fontSize: 12))
                                : null,
                            trailing: canManageSub
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.edit, size: 18, color: Colors.blue),
                                        onPressed: () => openSubForm(st),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                                        onPressed: () async {
                                          try {
                                            await api.deleteProductSubType(int.parse(st['id'].toString()));
                                            final refreshed = await api.getProductSubTypes(typeId: typeId);
                                            if (ctx.mounted) setDlgState(() => subTypes = refreshed);
                                          } catch (e) {
                                            if (ctx.mounted) {
                                              setDlgState(() => errorMsg = e.toString().replaceFirst('Exception: ', ''));
                                            }
                                          }
                                        },
                                      ),
                                    ],
                                  )
                                : null,
                          );
                        },
                      ),
                    ),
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
          );
        },
      ),
    );
    _loadTypes();
  }

  Future<void> _deleteType(int id) async {
    final api = Provider.of<ApiService>(context, listen: false);
    setState(() => _isLoading = true);
    bool ok = await api.deleteProductType(id);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Cannot delete type linked to products")),
      );
    }
    _loadTypes();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final isSys = company.isSuperAdmin;
    final canManage = isSys ||
        company.hasPermission('inventory.categories', 'manage') ||
        company.hasPermission('inventory.items', 'manage') ||
        company.hasPermission('inventory', 'manage') ||
        company.hasPermission('settings.lookups', 'manage') ||
        company.hasLookupPermission('Product Type', 'manage') ||
        company.hasLookupPermission('Product Type', 'create') ||
        company.hasLookupPermission('Product Type', 'edit');

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 12),
              Text(
                'Failed to load product types',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.grey.shade800),
              ),
              const SizedBox(height: 6),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Colors.red),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadTypes,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        if (canManage)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton.icon(
              onPressed: () => _showAddEditDialog(),
              icon: const Icon(Icons.add),
              label: const Text("Add New Product Type"),
            ),
          ),
        if (_types.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.category_outlined, size: 48, color: Colors.grey.shade400),
                  const SizedBox(height: 12),
                  Text(
                    'No Product Types Found',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
            itemCount: _types.length,
            itemBuilder: (context, index) {
              final t = Map<String, dynamic>.from(_types[index] as Map);
              final isDefault = ['raw material', 'finished good', 'finished goods', 'by-product', 'byproduct', 'waste']
                  .contains((t['name'] ?? '').toString().trim().toLowerCase());
              final subCount = (t['sub_types'] is List) ? (t['sub_types'] as List).length : 0;
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.label, color: Colors.blueGrey),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t['name'] ?? '',
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isDefault
                                      ? 'Default System Type${subCount > 0 ? ' • $subCount Sub-Type(s)' : ''}'
                                      : (subCount > 0 ? '$subCount Sub-Type(s)' : 'Custom Product Type'),
                                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                          if (canManage) ...[
                            IconButton(
                              tooltip: 'Edit Product Type',
                              icon: const Icon(Icons.edit, color: Colors.blue),
                              onPressed: () => _showAddEditDialog(t),
                            ),
                            if (!isDefault)
                              IconButton(
                                tooltip: 'Delete Product Type',
                                icon: const Icon(Icons.delete, color: Colors.red),
                                onPressed: () => _deleteType(t['id']),
                              ),
                          ],
                        ],
                      ),
                      if (canManage) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _showManageSubTypesDialog(t),
                              icon: const Icon(Icons.account_tree_outlined, size: 16),
                              label: Text(subCount > 0 ? 'Manage Sub-Types ($subCount)' : 'Add / Manage Sub-Types'),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// --- Display Preferences ---
class DisplayPrefsTab extends StatefulWidget {
  const DisplayPrefsTab({super.key});

  @override
  State<DisplayPrefsTab> createState() => _DisplayPrefsTabState();
}

class _DisplayPrefsTabState extends State<DisplayPrefsTab> {
  String _selectedUnit = 'Primary';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _selectedUnit = prefs.getString('default_inventory_unit') ?? 'Primary';
      _isLoading = false;
    });
  }

  Future<void> _savePreference(String? value) async {
    if (value == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('default_inventory_unit', value);
    setState(() {
      _selectedUnit = value;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Preference saved: $value unit will be primary'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final cp = Provider.of<CompanyProvider>(context);
    final bool canEditDisplay = !cp.isReadOnly && (
        cp.hasSuperAdminAuthority ||
        cp.isCompanyAdmin ||
        cp.hasPermission('settings.preferences', 'manage') ||
        cp.hasPermission('settings', 'manage') ||
        cp.canAccessSettings);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const ListTile(
          title: Text(
            "Inventory Display Settings",
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          subtitle: Text(
            "Configure how units are displayed across Stock and Production screens.",
          ),
        ),
        const Divider(),
        const Padding(
          padding: EdgeInsets.all(16.0),
          child: Text(
            "Default Display Unit",
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        RadioListTile<String>(
          title: const Text("Primary Unit"),
          subtitle: const Text(
            "Show the main product unit (e.g., KG, Numbers) as the primary value.",
          ),
          value: 'Primary',
          groupValue: _selectedUnit,
          onChanged: canEditDisplay ? _savePreference : null,
        ),
        RadioListTile<String>(
          title: const Text("Secondary Unit"),
          subtitle: const Text(
            "Show the secondary unit (e.g., Load, Bundle) as the primary value where applicable.",
          ),
          value: 'Secondary',
          groupValue: _selectedUnit,
          onChanged: canEditDisplay ? _savePreference : null,
        ),
        const SizedBox(height: 20),
        const Card(
          color: Colors.blueGrey,
          child: Padding(
            padding: EdgeInsets.all(16.0),
            child: Text(
              "Note: This setting will swap the display order. The selected unit will appear in bold at the top, and the alternative unit will appear below it in a smaller font.",
              style: TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ),
      ],
    );
  }
}

// --- Job Types ---
class JobTypesTab extends StatefulWidget {
  final bool autoOpenAdd;
  const JobTypesTab({super.key, this.autoOpenAdd = false});

  @override
  State<JobTypesTab> createState() => _JobTypesTabState();
}

class _JobTypesTabState extends State<JobTypesTab> {
  List<dynamic> _types = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTypes().then((_) {
      if (widget.autoOpenAdd && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final createdName = await _showAddEditDialog();
          if (createdName != null && createdName.isNotEmpty && mounted) {
            Navigator.pop(context, createdName);
          }
        });
      }
    });
  }

  Future<void> _loadTypes() async {
    final api = Provider.of<ApiService>(context, listen: false);
    final list = await api.getJobTypes();
    setState(() {
      _types = list;
      _isLoading = false;
    });
  }

  Future<String?> _showAddEditDialog([Map<String, dynamic>? type]) async {
    final isEdit = type != null;
    final nameCtrl = TextEditingController(text: isEdit ? type['name'] : '');
    final remarksCtrl = TextEditingController(
      text: isEdit ? (type['remarks'] ?? '').toString() : '',
    );
    final coordinator = FormValidationCoordinator();
    String? dialogError;
    bool isSaving = false;

    void disposeControllers() {
      coordinator.dispose();
      nameCtrl.dispose();
      remarksCtrl.dispose();
    }

    final String? res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DialogCleanupScope(
        onDispose: disposeControllers,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(isEdit ? "Edit Job Work Type" : "Add Job Work Type"),
            content: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: coordinator),
                    if (dialogError != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          border: Border.all(color: Colors.red.shade300),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: Colors.red, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                dialogError!,
                                style: const TextStyle(color: Colors.red, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    TextFormField(
                      controller: nameCtrl,
                      autofocus: true,
                      enabled: !isSaving,
                      decoration: appInputDecoration(
                        label: "Job Work Type Name",
                        required: true,
                        hintText: "e.g. Defibering, Yarn Spinning",
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Job Work Type Name'),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('job_type_remarks_field'),
                      controller: remarksCtrl,
                      enabled: !isSaving,
                      maxLines: 2,
                      decoration: appInputDecoration(
                        label: "Remark (Optional)",
                        hintText: "Add remark(s) — one per line for multiple remarks",
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx, null),
                child: const Text("Cancel"),
              ),
              ElevatedButton(
                onPressed: isSaving ? null : () async {
                  if (!await coordinator.validateAndFocus()) {
                    setDialogState(() {});
                    return;
                  }
                  final name = nameCtrl.text.trim();
                  final remarks = remarksCtrl.text.trim();
                  setDialogState(() {
                    isSaving = true;
                    dialogError = null;
                  });
                  final api = Provider.of<ApiService>(context, listen: false);
                  try {
                    if (isEdit) {
                      await api.updateJobType(type['id'], {'name': name, 'remarks': remarks});
                    } else {
                      await api.addJobType({'name': name, 'remarks': remarks});
                    }
                    if (ctx.mounted) Navigator.pop(ctx, name);
                  } catch (e) {
                    String err = e.toString();
                    if (err.startsWith('Exception: ')) {
                      err = err.substring(11);
                    }
                    setDialogState(() {
                      isSaving = false;
                      dialogError = err;
                    });
                  }
                },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(isEdit ? "Update" : "Add"),
              ),
            ],
          ),
        ),
      ),
    );

    if (res != null) {
      await _loadTypes();
      return res;
    }
    return null;
  }

  Future<void> _deleteType(int id) async {
    final messenger = ScaffoldMessenger.of(context);
    final api = Provider.of<ApiService>(context, listen: false);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Delete Job Work Type?"),
        content: const Text("Are you sure you want to delete this job work type?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text("Delete"),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() => _isLoading = true);
      try {
        await api.deleteJobType(id);
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Job work type deleted successfully'), backgroundColor: Colors.teal),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Failed to delete job work type: $e'), backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) {
          await _loadTypes();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final company = Provider.of<CompanyProvider>(context);
    final canManage = company.isSuperAdmin ||
        company.hasPermission('hr.job_work', 'manage') ||
        company.hasLookupPermission('Job Work Type', 'manage') ||
        company.hasLookupPermission('Job Type', 'manage') ||
        company.hasPermission('settings.lookups', 'manage') ||
        company.hasPermission('settings', 'manage') ||
        company.hasPermission('config', 'manage');

    return Column(
      children: [
        if (canManage)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: ElevatedButton.icon(
              onPressed: () => _showAddEditDialog(),
              icon: const Icon(Icons.add),
              label: const Text("Add New Job Work Type"),
            ),
          ),
        Expanded(
          child: _types.isEmpty
              ? const Center(
                  child: Text(
                    "No Job Work Types configured. Add one to get started.",
                  ),
                )
              : ListView.builder(
                  itemCount: _types.length,
                  itemBuilder: (context, index) {
                    final t = _types[index];
                    return ListTile(
                      leading: const Icon(Icons.work),
                      title: Text(t['name']),
                      subtitle: (t['remarks'] ?? '').toString().trim().isNotEmpty
                          ? RemarkDisplayWidget(remarks: t['remarks'], dense: true)
                          : null,
                      trailing: canManage
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit, color: Colors.blue),
                                  onPressed: () => _showAddEditDialog(t),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.red),
                                  onPressed: () => _deleteType(t['id']),
                                ),
                              ],
                            )
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// --- Cloud Database & Sync Tab ---
class CloudSyncTab extends StatefulWidget {
  const CloudSyncTab({super.key});

  @override
  State<CloudSyncTab> createState() => _CloudSyncTabState();
}

class _CloudSyncTabState extends State<CloudSyncTab> {
  bool _isTesting = false;
  String? _testMessage;
  bool _testSuccess = false;
  Map<String, dynamic> _cloudStats = {};
  bool _loadingStats = false;
  String _activeDbName = CloudDatabaseConfig.defaultDatabase;
  String _activeHost = CloudDatabaseConfig.defaultHost;
  int _activePort = CloudDatabaseConfig.defaultPort;

  @override
  void initState() {
    super.initState();
    _loadDbConfig();
    _fetchCloudStats();
  }

  Future<void> _loadDbConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _activeDbName = prefs.getString('cloud_mysql_db') ?? CloudDatabaseConfig.defaultDatabase;
          _activeHost = prefs.getString('cloud_mysql_host') ?? CloudDatabaseConfig.defaultHost;
          _activePort = prefs.getInt('cloud_mysql_port') ?? CloudDatabaseConfig.defaultPort;
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchCloudStats() async {
    setState(() => _loadingStats = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    final compId = companyProvider.currentCompanyId ?? 1;
    try {
      final token = await api.loadToken().then((_) => api.token);
      final uri = Uri.parse('${api.baseUrl}/sync/stats');
      final res = await http.get(uri, headers: {
        'Authorization': 'Bearer $token',
        'X-Company-ID': compId.toString(),
      }).timeout(const Duration(seconds: 15));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          setState(() {
            _cloudStats = decoded;
            _loadingStats = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingStats = false);
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testMessage = "Testing connection to cloud backend & database...";
    });
    final api = Provider.of<ApiService>(context, listen: false);
    final stopwatch = Stopwatch()..start();
    try {
      final uri = Uri.parse('${api.baseUrl}/sync/tables');
      final res = await http.get(uri).timeout(const Duration(seconds: 35));
      stopwatch.stop();
      if (res.statusCode == 200) {
        setState(() {
          _isTesting = false;
          _testSuccess = true;
          _testMessage = "Connected successfully! Hostinger MySQL backend reachable via ${api.baseUrl} in ${stopwatch.elapsedMilliseconds}ms.";
        });
        _fetchCloudStats();
      } else {
        setState(() {
          _isTesting = false;
          _testSuccess = false;
          _testMessage = "Server responded with HTTP ${res.statusCode} (${res.reasonPhrase}).";
        });
      }
    } catch (e) {
      stopwatch.stop();
      setState(() {
        _isTesting = false;
        _testSuccess = false;
        _testMessage = "Connection failed: $e";
      });
    }
  }

  void _showChangeServerDialog() {
    final api = Provider.of<ApiService>(context, listen: false);
    final coordinator = FormValidationCoordinator();
    final urlCtrl = TextEditingController(text: api.baseUrl);

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text("Change Cloud Server URL"),
          content: SingleChildScrollView(
            child: Form(
              key: coordinator.formKey,
              autovalidateMode: coordinator.autovalidateMode,
              onChanged: coordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppRequiredLegend(),
                  const SizedBox(height: 8),
                  ValidationSummaryBanner(coordinator: coordinator),
                  TextFormField(
                    controller: urlCtrl,
                    decoration: appInputDecoration(
                      label: "Server Base URL",
                      required: true,
                      hintText: "https://api.am.veininfotech.com",
                    ),
                    validator: (v) {
                      final req = AppValidators.requiredText(v, 'Server Base URL');
                      if (req != null) return req;
                      final uri = Uri.tryParse(v!.trim());
                      if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
                        return 'Enter a valid http:// or https:// URL';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    children: [
                      ActionChip(
                        label: const Text("Production VPS (Hostinger)"),
                        onPressed: () {
                          urlCtrl.text = "https://api.am.veininfotech.com";
                          coordinator.onFormChanged();
                        },
                      ),
                      ActionChip(
                        label: const Text("Local Dev (127.0.0.1:8000)"),
                        onPressed: () {
                          urlCtrl.text = "http://127.0.0.1:8000";
                          coordinator.onFormChanged();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("Cancel")),
            ElevatedButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) {
                  setDlgState(() {});
                  return;
                }
                final newUrl = urlCtrl.text.trim();
                await api.setBaseUrl(newUrl);
                if (mounted) {
                  setState(() {});
                  if (ctx.mounted) Navigator.pop(ctx);
                  _testConnection();
                }
              },
              child: const Text("Save & Connect"),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      coordinator.dispose();
      urlCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = Provider.of<ApiService>(context);
    final companyProvider = Provider.of<CompanyProvider>(context);
    if (!companyProvider.isSuperAdmin) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24.0),
          child: Text(
            'Access Denied: Cloud Database & Sync configuration is restricted to System Level Administrators.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ),
      );
    }
    final compName = companyProvider.companyName;
    final compId = companyProvider.currentCompanyId ?? 1;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Card 1: Cloud Server & DB Information
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.cloud, color: Colors.teal, size: 28),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        "Cloud Database Configuration",
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit, color: Colors.blue),
                      tooltip: "Edit Server URL",
                      onPressed: _showChangeServerDialog,
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 6),
                _buildInfoRow("Active Company", "$compName (ID: $compId)"),
                const SizedBox(height: 6),
                _buildInfoRow("Backend Gateway", api.baseUrl),
                const SizedBox(height: 6),
                _buildInfoRow("Target Database", _activeDbName),
                const SizedBox(height: 6),
                _buildInfoRow("Database Host", "$_activeHost:$_activePort"),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isTesting ? null : _testConnection,
                        icon: _isTesting
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.network_check),
                        label: Text(_isTesting ? "Testing..." : "Test Cloud Connection"),
                      ),
                    ),
                  ],
                ),
                if (_testMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _testSuccess ? Colors.green.shade50 : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _testSuccess ? Colors.green.shade300 : Colors.red.shade300),
                    ),
                    child: Text(
                      _testMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: _testSuccess ? Colors.green.shade900 : Colors.red.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Card 2: Manual Sync Control
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.sync, color: Colors.teal, size: 28),
                    SizedBox(width: 10),
                    Text(
                      "Data Synchronization",
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 6),
                ValueListenableBuilder<SyncStatus>(
                  valueListenable: SyncService.syncStatus,
                  builder: (context, status, _) {
                    return ValueListenableBuilder<DateTime?>(
                      valueListenable: SyncService.lastSyncTime,
                      builder: (context, lastSync, _) {
                        final timeStr = lastSync != null
                            ? DateFormat('hh:mm:ss a, dd MMM yyyy').format(lastSync)
                            : 'Not yet synchronized in this session';
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildInfoRow("Sync Status", status.name.toUpperCase()),
                            const SizedBox(height: 6),
                            _buildInfoRow("Last Sync Time", timeStr),
                          ],
                        );
                      },
                    );
                  },
                ),
                const SizedBox(height: 14),
                ValueListenableBuilder<SyncStatus>(
                  valueListenable: SyncService.syncStatus,
                  builder: (context, status, _) {
                    final isSyncing = status == SyncStatus.syncing;
                    return SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: isSyncing
                            ? null
                            : () async {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text("Connecting directly to Hostinger cloud database...")),
                                );
                                final res = await SyncService().syncAllDetailed();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(res.message),
                                      backgroundColor: res.success ? Colors.teal : Colors.red,
                                      duration: const Duration(seconds: 4),
                                    ),
                                  );
                                  _fetchCloudStats();
                                }
                              },
                        icon: isSyncing
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.cloud_done),
                        label: Text(isSyncing ? "Connecting..." : "Test Cloud Database Connection"),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Card 3: Cloud Database Row Counts
        Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.table_chart, color: Colors.teal, size: 24),
                        SizedBox(width: 10),
                        Text(
                          "Hostinger Cloud Row Counts",
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: "Refresh Cloud Table Counts",
                      onPressed: _loadingStats ? null : _fetchCloudStats,
                    ),
                  ],
                ),
                const Divider(),
                if (_loadingStats)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16.0),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_cloudStats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8.0),
                    child: Text(
                      "Could not load cloud statistics. Ensure server is online and you are logged in.",
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _cloudStats.entries
                        .where((e) => (e.value as int? ?? 0) > 0)
                        .map((e) => Chip(
                              label: Text("${e.key}: ${e.value}"),
                              backgroundColor: Colors.teal.shade50,
                              labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                            ))
                        .toList(),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 2,
          fit: FlexFit.tight,
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          fit: FlexFit.tight,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

// --- Organization Date & Currency Format Settings ---
class FormatSettingsTab extends StatelessWidget {
  const FormatSettingsTab({super.key});

  @override
  Widget build(BuildContext context) => const FormatSettingsPanel();
}
