import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/styled_tab_bar.dart';
import '../providers/company_provider.dart';
import 'access_denied_screen.dart';
import 'purchase_screen.dart';
import 'sales_screen.dart';
import 'production_tab.dart';

class _BillingTabSpec {
  final String key;
  final Tab tab;
  final Widget view;
  const _BillingTabSpec({required this.key, required this.tab, required this.view});
}

class BillingScreen extends StatefulWidget {
  final int initialTabIndex;
  final String? initialTabName;

  const BillingScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialTabName,
  });

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> with TickerProviderStateMixin {
  final ValueNotifier<int> _purchasesRefresh = ValueNotifier<int>(0);
  final ValueNotifier<int> _productionRefresh = ValueNotifier<int>(0);
  final ValueNotifier<int> _salesRefresh = ValueNotifier<int>(0);

  TabController? _tabController;
  List<String> _tabKeys = const [];

  @override
  void dispose() {
    _tabController?.dispose();
    _purchasesRefresh.dispose();
    _productionRefresh.dispose();
    _salesRefresh.dispose();
    super.dispose();
  }

  List<_BillingTabSpec> _buildSpecs(CompanyProvider company) {
    final canPurchases = company.hasSuperAdminAuthority ||
        company.hasPermission('purchases', 'read') ||
        company.hasModuleAccess('purchases');
    final canProduction = company.hasSuperAdminAuthority ||
        company.hasPermission('production', 'read') ||
        company.hasModuleAccess('production') ||
        company.hasPermission('inventory', 'read') ||
        company.hasModuleAccess('inventory');
    final canSales = company.hasSuperAdminAuthority ||
        company.hasPermission('sales', 'read') ||
        company.hasModuleAccess('sales') ||
        company.hasPermission('billing', 'read');

    final specs = <_BillingTabSpec>[];
    if (canPurchases) {
      specs.add(
        _BillingTabSpec(
          key: 'purchases',
          tab: const Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shopping_cart, size: 18),
                SizedBox(width: 6),
                Text('Purchases'),
              ],
            ),
          ),
          view: PurchaseTab(refreshTrigger: _purchasesRefresh),
        ),
      );
    }
    if (canProduction) {
      specs.add(
        _BillingTabSpec(
          key: 'production',
          tab: const Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.factory, size: 18),
                SizedBox(width: 6),
                Text('Production'),
              ],
            ),
          ),
          view: ProductionTab(refreshTrigger: _productionRefresh),
        ),
      );
    }
    if (canSales) {
      specs.add(
        _BillingTabSpec(
          key: 'sales',
          tab: const Tab(
            height: 44,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.point_of_sale, size: 18),
                SizedBox(width: 6),
                Text('Sales'),
              ],
            ),
          ),
          view: SalesTab(refreshTrigger: _salesRefresh),
        ),
      );
    }
    return specs;
  }

  void _syncController(List<_BillingTabSpec> specs) {
    final newKeys = specs.map((s) => s.key).toList();
    if (_tabController != null &&
        _tabKeys.length == newKeys.length &&
        List.generate(newKeys.length, (i) => _tabKeys[i] == newKeys[i]).every((b) => b)) {
      return;
    }

    int targetIdx = 0;
    if (_tabController != null && _tabKeys.isNotEmpty) {
      final oldIdx = _tabController!.index.clamp(0, _tabKeys.length - 1);
      final activeKey = _tabKeys[oldIdx];
      final preservedIdx = newKeys.indexOf(activeKey);
      targetIdx = preservedIdx >= 0 ? preservedIdx : oldIdx.clamp(0, newKeys.length - 1);
    } else if (widget.initialTabName != null && widget.initialTabName!.trim().isNotEmpty) {
      final q = widget.initialTabName!.trim().toLowerCase();
      final found = newKeys.indexWhere((k) => k == q || q.contains(k));
      if (found >= 0) targetIdx = found;
    } else if (widget.initialTabIndex > 0) {
      if (widget.initialTabIndex == 2) {
        targetIdx = (newKeys.length - 1).clamp(0, newKeys.length - 1);
      } else {
        targetIdx = widget.initialTabIndex.clamp(0, newKeys.length - 1);
      }
    }

    _tabController?.dispose();
    _tabKeys = newKeys;
    _tabController = TabController(
      length: specs.length,
      vsync: this,
      initialIndex: targetIdx,
    );
  }

  void _refreshActiveSection() {
    if (_tabController == null || _tabKeys.isEmpty) return;
    final idx = _tabController!.index.clamp(0, _tabKeys.length - 1);
    switch (_tabKeys[idx]) {
      case 'purchases':
        _purchasesRefresh.value++;
        break;
      case 'production':
        _productionRefresh.value++;
        break;
      case 'sales':
        _salesRefresh.value++;
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final specs = _buildSpecs(company);

    if (specs.isEmpty) {
      return const AccessDeniedScreen(
        module: 'sales',
        message: 'You do not have permission to view Sales, Purchases, or Production.',
      );
    }

    _syncController(specs);

    return CustomScaffold(
      title: 'Billing & Operations',
      onRefresh: _refreshActiveSection,
      bottom: AppStyledTabBar(
        controller: _tabController,
        tabs: specs.map((s) => s.tab).toList(),
      ),
      body: TabBarView(
        controller: _tabController,
        children: specs.map((s) => s.view).toList(),
      ),
    );
  }
}
