import 'package:flutter/material.dart';
import '../providers/company_provider.dart';
import 'asset_maintenance_service.dart';
import '../screens/assets/maintenance_form_screen.dart';
import '../screens/assets/universal_asset_home_screen.dart';
import '../screens/billing_screen.dart';
import '../screens/hr_screen.dart';
import '../screens/hr_payroll_workflow_selection_screen.dart';
import '../screens/vehicle_management_screen.dart';
import '../screens/general_transaction_screen.dart';
import '../screens/intercompany_transfer_screen.dart';

/// Defines an originating business module capable of posting transactions into the
/// Central Transaction Engine and Daily Ledger, and supporting reverse navigation.
class TransactionSourceDefinition {
  final String moduleKey;
  final String displayName;
  final List<String> supportedTransactionTypes;
  final String sourceRecordType;
  final String sourceRecordIdentifierKey;
  final IconData icon;
  final MaterialColor color;
  final String description;
  final String transactionType;
  final bool isActive;
  final bool isAvailableForDirectEntry;
  final bool Function(CompanyProvider company) isAuthorized;
  final Widget Function(BuildContext context) transactionEntryBuilder;
  final Future<void> Function(BuildContext context, Map<String, dynamic> txn, {VoidCallback? onRefresh}) openSourceRecord;

  const TransactionSourceDefinition({
    required this.moduleKey,
    required this.displayName,
    required this.supportedTransactionTypes,
    required this.sourceRecordType,
    required this.sourceRecordIdentifierKey,
    required this.icon,
    required this.color,
    required this.description,
    required this.transactionType,
    this.isActive = true,
    this.isAvailableForDirectEntry = true,
    required this.isAuthorized,
    required this.transactionEntryBuilder,
    required this.openSourceRecord,
  });
}

/// Centralized registry of all business modules integrated with the Daily Ledger
/// and Central Transaction Engine. Enables dynamic module discovery, deep-linking,
/// bidirectional navigation, and RBAC authorization without hardcoded conditionals.
class TransactionSourceRegistry {
  static final AssetMaintenanceService _assetMaintService = AssetMaintenanceService();

  static final List<TransactionSourceDefinition> _registry = [
    // 1. Purchase Module
    TransactionSourceDefinition(
      moduleKey: 'PURCHASE',
      displayName: 'Purchase',
      supportedTransactionTypes: ['Debit'],
      sourceRecordType: 'raw_material_purchases',
      sourceRecordIdentifierKey: 'source_record_id',
      icon: Icons.shopping_cart,
      color: Colors.amber,
      transactionType: 'Vendor Raw Material Bills & Payments',
      description:
          'Procurement of raw materials (coconut husks, fiber), vendor purchase invoices, and outgoing supplier payments.',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasPermission('purchases.payments', 'disburse') ||
            company.hasPermission('purchases.orders', 'create')
          ),
      transactionEntryBuilder: (context) =>
          const BillingScreen(initialTabIndex: 0, initialTabName: 'Purchases'),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const BillingScreen(initialTabIndex: 0, initialTabName: 'Purchases'),
          ),
        );
        onRefresh?.call();
      },
    ),

    // 2. Sales & Billing Module
    TransactionSourceDefinition(
      moduleKey: 'SALES',
      displayName: 'Sales & Billing',
      supportedTransactionTypes: ['Credit'],
      sourceRecordType: 'gst_invoices',
      sourceRecordIdentifierKey: 'source_record_id',
      icon: Icons.point_of_sale,
      color: Colors.teal,
      transactionType: 'Customer Sales Invoices & Collections',
      description:
          'Finished goods dispatch billing, coir product buyer invoices, and incoming customer payment vouchers.',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasPermission('sales.receipts', 'collect') ||
            company.hasPermission('sales.invoices', 'create')
          ),
      transactionEntryBuilder: (context) =>
          const BillingScreen(initialTabIndex: 2, initialTabName: 'Sales'),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const BillingScreen(initialTabIndex: 2, initialTabName: 'Sales'),
          ),
        );
        onRefresh?.call();
      },
    ),

    // 3. HR & Payroll Module
    TransactionSourceDefinition(
      moduleKey: 'HR_PAYROLL',
      displayName: 'HR & Payroll',
      supportedTransactionTypes: ['Debit'],
      sourceRecordType: 'payrolls',
      sourceRecordIdentifierKey: 'source_record_id',
      icon: Icons.people_alt,
      color: Colors.indigo,
      transactionType: 'Salary Disbursements & Wage Advances',
      description:
          'Worker daily wages, piece-rate payments, monthly staff salaries, and employee advance payment vouchers.',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasPermission('hr.advances', 'disburse') ||
            company.hasPermission('hr.payroll', 'disburse') ||
            company.hasPermission('hr.payroll', 'calculate') ||
            company.hasPermission('hr.job_work', 'create')
          ),
      transactionEntryBuilder: (context) =>
          const HrPayrollWorkflowSelectionScreen(),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const HrEmployeesScreen(initialTabIndex: 3),
          ),
        );
        onRefresh?.call();
      },
    ),

    // 4. Asset Management Module
    TransactionSourceDefinition(
      moduleKey: 'ASSET_MAINTENANCE',
      displayName: 'Asset Management',
      supportedTransactionTypes: ['Debit'],
      sourceRecordType: 'asset_maintenance',
      sourceRecordIdentifierKey: 'source_record_id',
      icon: Icons.precision_manufacturing,
      color: Colors.blue,
      transactionType: 'Machinery Maintenance & Repair Vouchers',
      description:
          'Factory machinery servicing, breakdown repairs, spare part replacements, technician service payments, and asset maintenance vouchers.',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasPermission('assets.maintenance', 'pay') ||
            company.hasPermission('assets.maintenance', 'create')
          ),
      transactionEntryBuilder: (context) =>
          const UniversalAssetHomeScreen(initialTabIndex: 1),
      openSourceRecord: (context, txn, {onRefresh}) async {
        final int? maintId = txn['source_record_id'] as int? ??
            txn['related_record_id'] as int?;
        if (maintId != null) {
          try {
            final detail = await _assetMaintService.getMaintenanceDetail(maintId);
            if (detail != null && context.mounted) {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MaintenanceFormScreen(
                    existingRecord: detail,
                    onSaved: () => onRefresh?.call(),
                  ),
                ),
              );
              return;
            }
          } catch (_) {}
        }
        if (context.mounted) {
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const UniversalAssetHomeScreen(initialTabIndex: 1),
            ),
          );
          onRefresh?.call();
        }
      },
    ),

    // 5. Vehicle Management Module
    TransactionSourceDefinition(
      moduleKey: 'VEHICLE',
      displayName: 'Vehicle Management',
      supportedTransactionTypes: ['Debit'],
      sourceRecordType: 'vehicle_maintenance_records',
      sourceRecordIdentifierKey: 'source_record_id',
      icon: Icons.local_shipping,
      color: Colors.cyan,
      transactionType: 'Fuel, Maintenance & Trip Expenses',
      description:
          'Transport fleet diesel/petrol expenses, driver trip incidentals, tolls, fitness permits, and vehicle servicing payments.',
      isAvailableForDirectEntry: false, // Hidden from direct Add Transaction selection; entered via Vehicle module
      isAuthorized: (company) =>
          company.isSuperAdmin ||
          company.hasPermission('vehicles', 'read') ||
          company.hasPermission('assets', 'read') ||
          company.hasModuleAccess('vehicles') ||
          company.hasModuleAccess('assets'),
      transactionEntryBuilder: (context) =>
          const VehicleManagementScreen(initialTabIndex: 1),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const VehicleManagementScreen(initialTabIndex: 1),
          ),
        );
        onRefresh?.call();
      },
    ),

    // 6. General Transaction Module
    TransactionSourceDefinition(
      moduleKey: 'GENERAL',
      displayName: 'General Transaction',
      supportedTransactionTypes: ['Debit', 'Credit'],
      sourceRecordType: 'transactions',
      sourceRecordIdentifierKey: 'id',
      icon: Icons.account_balance_wallet,
      color: Colors.purple,
      transactionType: 'Overheads, Utilities & Misc Entries',
      description:
          'Standalone ledger entries not belonging to a business module (e.g. electricity bills, rent, office supplies, scrap sales, bank charges).',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasPermission('ledger.vouchers', 'create')
          ),
      transactionEntryBuilder: (context) => const GeneralTransactionScreen(),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const GeneralTransactionScreen(),
          ),
        );
        onRefresh?.call();
      },
    ),

    // 7. Transaction Between Companies (Same Organization)
    TransactionSourceDefinition(
      moduleKey: 'INTERCOMPANY_TRANSFER',
      displayName: 'Transaction Between Companies',
      supportedTransactionTypes: ['Debit', 'Credit'],
      sourceRecordType: 'transactions',
      sourceRecordIdentifierKey: 'id',
      icon: Icons.compare_arrows_rounded,
      color: Colors.indigo,
      transactionType: 'Inter-Company Fund Transfer',
      description:
          'Transfer funds from a Payment Account in this company to another company within the same Organization and update both Daily Ledgers.',
      isAuthorized: (company) =>
          !company.isReadOnly && (
            company.isSuperAdmin ||
            company.hasSuperAdminAuthority ||
            company.hasPermission('ledger.intercompany', 'transfer')
          ),
      transactionEntryBuilder: (context) => const IntercompanyTransferScreen(),
      openSourceRecord: (context, txn, {onRefresh}) async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const IntercompanyTransferScreen(),
          ),
        );
        onRefresh?.call();
      },
    ),
  ];

  /// Returns all registered transaction sources.
  static List<TransactionSourceDefinition> getSources() {
    return List.unmodifiable(_registry);
  }

  /// Returns only transaction sources the authenticated company user is authorized to access.
  static List<TransactionSourceDefinition> getAuthorizedSources(CompanyProvider company) {
    return _registry.where((s) => s.isActive && s.isAuthorized(company)).toList();
  }

  /// Returns transaction sources authorized for direct transaction creation via Daily Ledger.
  /// Filters out modules whose transaction workflows do not support direct entry (e.g. Vehicle Management).
  static List<TransactionSourceDefinition> getAuthorizedSourcesForCreation(CompanyProvider company) {
    return _registry
        .where((s) => s.isActive && s.isAvailableForDirectEntry && s.isAuthorized(company))
        .toList();
  }

  /// Finds a registered source definition by moduleKey (case-insensitive).
  static TransactionSourceDefinition? getSource(String? key) {
    if (key == null || key.trim().isEmpty) return null;
    final normalized = key.trim().toUpperCase();
    for (final src in _registry) {
      if (src.moduleKey == normalized) return src;
    }
    return null;
  }

  /// Resolves the originating module definition from a raw transaction map.
  static TransactionSourceDefinition resolveFromTransaction(Map<String, dynamic> txn) {
    final rawSourceModule = (txn['source_module'] ?? '').toString().toUpperCase().trim();
    final rawModule = (txn['module'] ?? '').toString().toUpperCase().trim();
    final rawCategory = (txn['category'] ?? '').toString().toUpperCase().trim();
    final rawSubcat = (txn['subcategory'] ?? '').toString().toUpperCase().trim();
    final rawDesc = (txn['description'] ?? '').toString().toUpperCase();

    // 1. Asset Maintenance resolution
    if (rawSourceModule == 'ASSET_MAINTENANCE' ||
        rawSourceModule == 'ASSETS' ||
        rawModule == 'ASSET' ||
        rawModule == 'ASSETS' ||
        rawModule == 'FACTORY MACHINE' ||
        rawCategory.contains('ASSET MAINTENANCE') ||
        rawSubcat.contains('ASSET MAINTENANCE') ||
        rawDesc.contains('ASSET MAINTENANCE')) {
      return getSource('ASSET_MAINTENANCE')!;
    }

    // 2. Purchase resolution
    if (rawSourceModule == 'PURCHASE' ||
        rawSourceModule == 'PURCHASE_INVOICE' ||
        rawModule == 'PURCHASE' ||
        rawCategory.contains('PURCHASE')) {
      return getSource('PURCHASE')!;
    }

    // 3. Sales resolution
    if (rawSourceModule == 'SALES' || rawModule == 'SALES' || rawCategory.contains('SALES')) {
      return getSource('SALES')!;
    }

    // 4. HR & Payroll resolution
    if (rawSourceModule == 'HR' ||
        rawSourceModule == 'PAYROLL' ||
        rawSourceModule == 'HR_PAYROLL' ||
        rawModule.contains('HR') ||
        rawModule.contains('PAYROLL') ||
        rawCategory.contains('SALARY') ||
        rawCategory.contains('WAGE')) {
      return getSource('HR_PAYROLL')!;
    }

    // 5. Vehicle resolution
    if (rawSourceModule == 'VEHICLE' || rawModule == 'VEHICLE' || rawCategory.contains('VEHICLE')) {
      return getSource('VEHICLE')!;
    }

    // 6. Inter-Company Transfer resolution
    if (rawSourceModule == 'INTERCOMPANY_TRANSFER' ||
        rawModule == 'INTER-COMPANY TRANSFER' ||
        rawModule == 'TRANSACTION BETWEEN COMPANIES' ||
        rawCategory == 'TRANSFER OUT' ||
        rawCategory == 'TRANSFER IN') {
      return getSource('INTERCOMPANY_TRANSFER')!;
    }

    // 7. Default to General Transaction
    return getSource('GENERAL')!;
  }

  /// Safely resolves and opens the source record in its originating module workflow.
  static Future<void> navigateToSourceRecord(
    BuildContext context,
    Map<String, dynamic> txn, {
    VoidCallback? onRefresh,
  }) async {
    final sourceDef = resolveFromTransaction(txn);
    await sourceDef.openSourceRecord(context, txn, onRefresh: onRefresh);
  }
}

