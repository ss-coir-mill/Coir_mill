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
      tabs.add(
        const Tab(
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
      );
      views.add(const PurchaseTab());
    }
    if (canProduction) {
      tabs.add(
        const Tab(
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
      );
      views.add(const ProductionTab());
    }
    if (canSales) {
      tabs.add(
        const Tab(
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
      );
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
      final found = tabs.indexWhere((t) {
        final txt = t.text ?? '';
        if (txt.isNotEmpty) return txt.toLowerCase() == initialTabName!.toLowerCase();
        return t.toStringShort().toLowerCase().contains(initialTabName!.toLowerCase());
      });
      if (found >= 0) initialIndex = found;
    } else if (initialTabIndex > 0) {
      if (initialTabIndex == 2) {
        initialIndex = (views.length - 1).clamp(0, tabs.length - 1);
      } else {
        initialIndex = initialTabIndex.clamp(0, tabs.length - 1);
      }
    }

    return DefaultTabController(
      length: tabs.length,
      initialIndex: initialIndex,
      child: CustomScaffold(
        title: 'Billing & Operations',
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              indicatorColor: Colors.amberAccent,
              indicatorWeight: 3,
              tabs: tabs,
            ),
          ),
        ),
        body: TabBarView(
          children: views,
        ),
      ),
    );
  }
}
