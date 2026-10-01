import 'package:flutter/material.dart';
import '../widgets/custom_scaffold.dart';
import 'purchase_screen.dart';
import 'sales_screen.dart';
import 'gst_invoice_screen.dart';
import 'production_tab.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  static TabController? mainTabController;

  static void switchToTab(int index) {
    if (mainTabController != null &&
        index >= 0 &&
        index < mainTabController!.length) {
      mainTabController!.animateTo(index);
    }
  }

  static BillingScreenState? of(BuildContext context) =>
      context.findAncestorStateOfType<BillingScreenState>();

  @override
  State<BillingScreen> createState() => BillingScreenState();
}

class BillingScreenState extends State<BillingScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    BillingScreen.mainTabController = _tabController;
  }

  @override
  void dispose() {
    if (BillingScreen.mainTabController == _tabController) {
      BillingScreen.mainTabController = null;
    }
    _tabController.dispose();
    super.dispose();
  }

  void switchTab(int index) {
    if (index >= 0 && index < 4) {
      _tabController.animateTo(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomScaffold(
      title: 'Billing & Operations',
      bottom: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabs: const [
          Tab(text: 'Purchases', icon: Icon(Icons.shopping_cart)),
          Tab(text: 'Production', icon: Icon(Icons.factory)),
          Tab(text: 'Sales', icon: Icon(Icons.point_of_sale)),
          Tab(text: 'GST Invoices', icon: Icon(Icons.receipt)),
        ],
      ),
      body: TabBarView(
        controller: _tabController,
        children: const [
          PurchaseTab(),
          ProductionTab(),
          SalesTab(),
          InvoicesTab(),
        ],
      ),
    );
  }
}
