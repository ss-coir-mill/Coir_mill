import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/custom_scaffold.dart';
import '../providers/company_provider.dart';
import 'access_denied_screen.dart';
import 'purchase_screen.dart';
import 'sales_screen.dart';
import 'production_tab.dart';

class BillingScreen extends StatelessWidget {
  final int initialTabIndex;
  final String? initialTabName;

  const BillingScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialTabName,
  });

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);

    final canPurchases = company.isSuperAdmin ||
        company.hasPermission('purchases', 'read') ||
        company.hasModuleAccess('purchases');
    final canProduction = company.isSuperAdmin ||
        company.hasPermission('inventory', 'read') ||
        company.hasModuleAccess('inventory');
    final canSales = company.isSuperAdmin ||
        company.hasPermission('sales', 'read') ||
        company.hasModuleAccess('sales') ||
        company.hasPermission('billing', 'read');

    final tabs = <Tab>[];
    final views = <Widget>[];

    if (canPurchases) {
      tabs.add(const Tab(text: 'Purchases', icon: Icon(Icons.shopping_cart)));
      views.add(const PurchaseTab());
    }
    if (canProduction) {
      tabs.add(const Tab(text: 'Production', icon: Icon(Icons.factory)));
      views.add(const ProductionTab());
    }
    if (canSales) {
      tabs.add(const Tab(text: 'Sales', icon: Icon(Icons.point_of_sale)));
      views.add(const SalesTab());
    }

    if (tabs.isEmpty) {
      return const AccessDeniedScreen(
        module: 'sales',
        message: 'You do not have permission to view Sales, Purchases, or Production.',
      );
    }

    int initialIndex = 0;
    if (initialTabName != null) {
      final found = tabs.indexWhere(
        (t) => (t.text ?? '').toLowerCase() == initialTabName!.toLowerCase(),
      );
      if (found >= 0) initialIndex = found;
    } else if (initialTabIndex > 0) {
      if (initialTabIndex == 2) {
        // Requested Sales tab index
        final salesIdx = tabs.indexWhere((t) => t.text == 'Sales');
        initialIndex = salesIdx >= 0 ? salesIdx : initialTabIndex.clamp(0, tabs.length - 1);
      } else {
        initialIndex = initialTabIndex.clamp(0, tabs.length - 1);
      }
    }

    return DefaultTabController(
      length: tabs.length,
      initialIndex: initialIndex,
      child: CustomScaffold(
        title: 'Billing & Operations',
        bottom: TabBar(
          isScrollable: true,
          tabs: tabs,
        ),
        body: TabBarView(
          children: views,
        ),
      ),
    );
  }
}
