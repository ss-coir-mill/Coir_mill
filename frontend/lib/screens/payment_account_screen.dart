import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/form_validation_helper.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import '../services/sync_service.dart';
import 'access_denied_screen.dart';
import 'financial_period_ledger_screen.dart';

class PaymentAccountScreen extends StatefulWidget {
  final bool autoOpenAdd;
  final bool showAppBar;
  const PaymentAccountScreen({
    super.key,
    this.autoOpenAdd = false,
    this.showAppBar = false,
  });

  @override
  State<PaymentAccountScreen> createState() => _PaymentAccountScreenState();
}

class _PaymentAccountScreenState extends State<PaymentAccountScreen> {
  List<Map<String, dynamic>> _accounts = [];
  Map<int, Map<String, dynamic>> _periodBalById = {};
  Map<String, Map<String, dynamic>> _periodBalByName = {};
  Map<String, dynamic>? _activePeriodInfo;
  bool _isLoading = true;
  bool _isManualSyncing = false;
  String _search = '';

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
    SyncService.dataChangeNotifier.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    SyncService.dataChangeNotifier.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final data = await api.getAppConfigurations(category: 'Payment Account');
    final txnService = TransactionService();
    final dbAccounts = await txnService.getAccountsWithBalances();

    final balanceMap = <String, double>{};
    final openingMap = <String, double>{};
    final accountIdMap = <String, dynamic>{};
    final defaultMap = <String, bool>{};
    for (var acc in dbAccounts) {
      final name = (acc['name'] ?? '').toString().trim().toLowerCase();
      if (name.isNotEmpty) {
        balanceMap[name] = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
        openingMap[name] = (acc['opening_balance'] as num?)?.toDouble() ?? 0.0;
        defaultMap[name] = TransactionService.isAccountDefault(acc);
        if (acc['id'] != null) {
          accountIdMap[name] = acc['id'];
        }
      }
    }

    final merged = <Map<String, dynamic>>[];
    for (var ca in data) {
      final item = Map<String, dynamic>.from(ca);
      final nameKey = (item['name'] ?? '').toString().trim().toLowerCase();
      if (accountIdMap.containsKey(nameKey) && item['account_id'] == null) {
        item['account_id'] = accountIdMap[nameKey];
      }
      if (balanceMap.containsKey(nameKey)) {
        item['current_balance'] = balanceMap[nameKey];
      }
      if (openingMap.containsKey(nameKey) && item['opening_balance'] == null) {
        item['opening_balance'] = openingMap[nameKey];
      }
      if (defaultMap.containsKey(nameKey)) {
        item['is_default'] = defaultMap[nameKey] == true || TransactionService.isAccountDefault(item);
      } else {
        item['is_default'] = TransactionService.isAccountDefault(item);
      }
      merged.add(item);
    }

    // Also include any accounts that exist in `accounts` table but not yet in `app_configurations`
    final configNames = data.map((c) => (c['name'] ?? '').toString().trim().toLowerCase()).toSet();
    for (var da in dbAccounts) {
      final nameKey = (da['name'] ?? '').toString().trim().toLowerCase();
      if (!configNames.contains(nameKey) && nameKey.isNotEmpty) {
        merged.add({
          'id': da['id'],
          'account_id': da['id'],
          'source_table': 'accounts',
          'name': da['name'],
          'status': (da['active'] == 1 || da['active'] == null) ? 'Active' : 'Inactive',
          'opening_balance': da['opening_balance'],
          'current_balance': da['current_balance'],
          'is_default': TransactionService.isAccountDefault(da),
          'extra_data': da['extra_data'] ??
              jsonEncode({
                'account_type': da['type'] ?? 'Cash',
                'opening_balance': (da['opening_balance'] as num?)?.toDouble() ?? 0.0,
                'is_default': TransactionService.isAccountDefault(da),
              }),
        });
      }
    }

    Map<int, Map<String, dynamic>> pById = {};
    Map<String, Map<String, dynamic>> pByName = {};
    Map<String, dynamic>? pInfo;
    try {
      final pResp = await api.getEntityPeriodBalances('payment_account');
      if (pResp != null) {
        if (pResp['period'] is Map) {
          pInfo = Map<String, dynamic>.from(pResp['period'] as Map);
        }
        final items = (pResp['items'] as List?) ?? [];
        for (final raw in items) {
          if (raw is! Map) continue;
          final row = Map<String, dynamic>.from(raw);
          final eid = (row['entity_id'] is num)
              ? (row['entity_id'] as num).toInt()
              : int.tryParse(row['entity_id']?.toString() ?? '');
          if (eid != null) pById[eid] = row;
          final ename = (row['entity_name'] ?? '').toString().trim().toLowerCase();
          if (ename.isNotEmpty) pByName[ename] = row;
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _accounts = merged;
        _periodBalById = pById;
        _periodBalByName = pByName;
        _activePeriodInfo = pInfo;
        _isLoading = false;
      });
    }
  }

  Future<String?> _showAddEditDialog([Map<String, dynamic>? item]) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final activeAccountTypes = await api.getActivePaymentAccountTypes();
    if (!mounted) return null;

    final res = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PaymentAccountAddEditDialog(
        item: item,
        activeAccountTypes: activeAccountTypes,
      ),
    );

    if (res != null && mounted) {
      await _loadData();
      return res;
    }
    return null;
  }

  Future<void> _setDefaultAccount(Map<String, dynamic> item) async {
    final isActive = (item['status'] ?? 'Active') == 'Active';
    if (!isActive) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Only an Active Payment Account can be set as Default.')),
        );
      }
      return;
    }
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.setDefaultPaymentAccount(item);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('"${item['name']}" is now the Default Payment Account.'),
            backgroundColor: Colors.teal.shade700,
          ),
        );
      }
      await _loadData();
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _deleteAccount(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Payment Account'),
        content: SingleChildScrollView(
          child: Text(
            'Are you sure you want to delete "${item['name']}"?\n\n'
            'Existing transactions, invoices, payrolls, and ledger history for this account will NOT be deleted.',
          ),
        ),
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

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        final api = Provider.of<ApiService>(context, listen: false);
        await api.deletePaymentAccount(item);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Payment Account "${item['name']}" deleted. Existing data preserved.'),
              backgroundColor: Colors.green.shade700,
            ),
          );
        }
        await _loadData();
      } catch (e) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', '')),
              backgroundColor: Colors.red.shade700,
            ),
          );
        }
      }
    }
  }

  Future<void> _manualSync() async {
    setState(() => _isManualSyncing = true);
    try {
      final res = await SyncService().syncAllDetailed();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.success ? 'Sync completed successfully' : 'Sync error: ${res.message}'),
            backgroundColor: res.success ? Colors.green : Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sync failed: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isManualSyncing = false);
        _loadData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canView = canViewPaymentAccounts(context);
    final canCreate = canCreatePaymentAccount(context);
    final canEdit = canEditPaymentAccount(context);
    final canDelete = canDeletePaymentAccount(context);

    if (!canView) {
      const denied = AccessDeniedScreen(module: 'Payment Accounts');
      if (widget.showAppBar) {
        return Scaffold(
          appBar: AppBar(title: const Text('Payment Accounts')),
          body: denied,
        );
      }
      return denied;
    }

    final filtered = _accounts
        .where((c) => (c['name'] ?? '').toString().toLowerCase().contains(_search.toLowerCase()))
        .toList();

    final bodyContent = Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search Payment Accounts...',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FinancialPeriodLedgerScreen(
                        initialEntityType: 'payment_account',
                        screenTitle: 'Payment Account Period Balances',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.date_range_outlined),
                label: const Text('Period Balances'),
              ),
              OutlinedButton.icon(
                onPressed: _isManualSyncing ? null : _manualSync,
                icon: _isManualSyncing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync),
                label: const Text('Sync Now'),
              ),
              if (canCreate)
                ElevatedButton.icon(
                  onPressed: () => _showAddEditDialog(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Account'),
                ),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
                  ? const Center(child: Text('No payment accounts found'))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) {
                        final item = filtered[i];
                        final isActive = item['status'] == 'Active';
                        final currentBal = double.parse(((item['current_balance'] is num ? (item['current_balance'] as num).toDouble() : double.tryParse(item['current_balance']?.toString() ?? '')) ?? 0.0).toStringAsFixed(2));

                        Map<String, dynamic> extraData = {};
                        if (item['extra_data'] != null) {
                          try {
                            extraData = item['extra_data'] is Map
                                ? Map<String, dynamic>.from(item['extra_data'])
                                : jsonDecode(item['extra_data'].toString());
                          } catch (_) {}
                        }

                        final rawOpen = item['opening_balance'] ?? extraData['opening_balance'];
                        final int? resolvedAccId = (item['account_id'] is num)
                            ? (item['account_id'] as num).toInt()
                            : int.tryParse(item['account_id']?.toString() ?? '');
                        final String accNameKey = (item['name'] ?? '').toString().trim().toLowerCase();
                        final Map<String, dynamic>? periodRow = (resolvedAccId != null ? _periodBalById[resolvedAccId] : null) ??
                            _periodBalByName[accNameKey];
                        final openBal = periodRow != null && _activePeriodInfo != null
                            ? ((periodRow['opening_signed'] as num?)?.toDouble() ??
                                double.parse(((rawOpen is num ? rawOpen.toDouble() : double.tryParse(rawOpen?.toString() ?? '')) ?? 0.0).toStringAsFixed(2)))
                            : double.parse(((rawOpen is num ? rawOpen.toDouble() : double.tryParse(rawOpen?.toString() ?? '')) ?? 0.0).toStringAsFixed(2));
                        final effectiveCurrentBal = periodRow != null && _activePeriodInfo != null
                            ? ((periodRow['closing_signed'] as num?)?.toDouble() ?? currentBal)
                            : currentBal;

                        final accType = (extraData['account_type'] ??
                                (item['name'].toString().toLowerCase().contains('cash') ? 'Petty Cash' : 'Bank Account'))
                            .toString();
                        final accKind = classifyPaymentAccountType(accType);
                        final isBankOrDigital = accKind != PaymentAccountKind.cash;
                        final isBank = accKind == PaymentAccountKind.bank;
                        final isUpi = accKind == PaymentAccountKind.upi;
                        final isDefault = TransactionService.isAccountDefault(item);
                        final isCommonOrg = TransactionService.isCommonOrgAccount(item);
                        final bankStr = extraData['bank_name']?.toString().trim() ?? '';
                        final accNumStr = extraData['account_number']?.toString().trim() ?? '';
                        final holderStr = extraData['holder_name']?.toString().trim() ?? '';
                        final ifscStr = extraData['ifsc']?.toString().trim() ?? '';
                        final branchStr = extraData['branch']?.toString().trim() ?? '';
                        final upiStr = extraData['upi_id']?.toString().trim() ?? '';

                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          elevation: 1.5,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: isBank
                                          ? Colors.indigo.shade100
                                          : (isUpi ? Colors.purple.shade100 : Colors.teal.shade100),
                                      child: Icon(
                                        isBank
                                            ? Icons.account_balance
                                            : (isUpi ? Icons.qr_code_2 : Icons.payments),
                                        size: 20,
                                        color: isBank
                                            ? Colors.indigo.shade800
                                            : (isUpi ? Colors.purple.shade800 : Colors.teal.shade800),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            item['name'] ?? '',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.blueGrey.shade50,
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: Colors.blueGrey.shade200),
                                            ),
                                            child: Text(
                                              accType,
                                              style: TextStyle(fontSize: 11, color: Colors.blueGrey.shade800, fontWeight: FontWeight.w600),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isActive ? Colors.green.shade50 : Colors.red.shade50,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              isActive ? 'Active' : 'Inactive',
                                              style: TextStyle(fontSize: 11, color: isActive ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                          if (isDefault)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.amber.shade100,
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: Colors.amber.shade400),
                                              ),
                                              child: Text(
                                                'Default',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.amber.shade900,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          if (isCommonOrg)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: Colors.deepPurple.shade50,
                                                borderRadius: BorderRadius.circular(4),
                                                border: Border.all(color: Colors.deepPurple.shade300),
                                              ),
                                              child: Text(
                                                'Common (Org)',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.deepPurple.shade800,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (canSetDefaultAccount(context))
                                      IconButton(
                                        icon: Icon(
                                          isDefault ? Icons.star : Icons.star_border,
                                          color: isDefault ? Colors.amber.shade700 : Colors.grey.shade600,
                                        ),
                                        tooltip: isDefault ? 'Default Payment Account' : 'Set as Default Account',
                                        onPressed: isDefault ? null : () => _setDefaultAccount(item),
                                      ),
                                    IconButton(
                                      icon: const Icon(Icons.account_balance, color: Colors.teal),
                                      tooltip: 'Period Opening / Closing Ledger',
                                      onPressed: () {
                                        final aid = item['account_id'] ?? item['id'];
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => FinancialPeriodLedgerScreen(
                                              initialEntityType: 'payment_account',
                                              initialEntityId: aid is int ? aid : int.tryParse(aid?.toString() ?? ''),
                                              screenTitle: 'Payment Account Period Ledger',
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    if (canEdit)
                                      IconButton(
                                        icon: const Icon(Icons.edit, color: Colors.blue),
                                        tooltip: 'Edit Account',
                                        onPressed: () => _showAddEditDialog(item),
                                      ),
                                    if (canDelete)
                                      IconButton(
                                        icon: const Icon(Icons.delete, color: Colors.red),
                                        tooltip: 'Delete Account',
                                        onPressed: () => _deleteAccount(item),
                                      ),
                                  ],
                                ),
                                const Divider(height: 16),
                                if (isBankOrDigital) ...[
                                  if (bankStr.isNotEmpty || accNumStr.isNotEmpty || upiStr.isNotEmpty) ...[
                                    Row(
                                      children: [
                                        if (bankStr.isNotEmpty)
                                          Expanded(
                                            child: Text('Bank: $bankStr', style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                          ),
                                        if (accNumStr.isNotEmpty && isBank)
                                          Expanded(
                                            child: Text('A/C No: $accNumStr', style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                          )
                                        else if (upiStr.isNotEmpty)
                                          Expanded(
                                            child: Text('UPI ID: $upiStr', style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                  ],
                                  if (holderStr.isNotEmpty ||
                                      (isBank && (ifscStr.isNotEmpty || branchStr.isNotEmpty)) ||
                                      (isBank && upiStr.isNotEmpty && accNumStr.isNotEmpty)) ...[
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 4,
                                      children: [
                                        if (holderStr.isNotEmpty)
                                          Text('Holder: $holderStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                        if (isBank && ifscStr.isNotEmpty)
                                          Text('IFSC: $ifscStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                        if (isBank && branchStr.isNotEmpty)
                                          Text('Branch: $branchStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                        if (isBank && upiStr.isNotEmpty && accNumStr.isNotEmpty)
                                          Text('UPI: $upiStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                  ],
                                  if ((isBank && bankStr.isEmpty && accNumStr.isEmpty) ||
                                      (isUpi && upiStr.isEmpty))
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Text(
                                        isUpi
                                            ? 'UPI ID not configured yet - tap edit icon to add.'
                                            : 'Bank details not configured yet - tap edit icon to add.',
                                        style: TextStyle(fontStyle: FontStyle.italic, color: Colors.orange.shade800, fontSize: 12),
                                      ),
                                    ),
                                ],
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _activePeriodInfo != null && periodRow != null
                                                ? 'Opening Balance (${_activePeriodInfo!['name'] ?? 'Period'}):'
                                                : 'Opening Balance:',
                                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${FormatService.currencySymbol}${openBal.toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 14,
                                              color: Colors.blueGrey.shade800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            _activePeriodInfo != null && periodRow != null
                                                ? 'Period Closing Balance:'
                                                : 'Current Balance:',
                                            textAlign: TextAlign.end,
                                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${FormatService.currencySymbol}${effectiveCurrentBal.toStringAsFixed(2)}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                              color: effectiveCurrentBal >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );

    if (widget.showAppBar) {
      return Scaffold(
        appBar: AppBar(title: const Text('Payment Accounts')),
        body: bodyContent,
      );
    }
    return bodyContent;
  }
}

enum PaymentAccountKind { cash, upi, bank }

PaymentAccountKind classifyPaymentAccountType(String? accountType) {
  final t = (accountType ?? '').trim().toLowerCase();
  if (t.contains('cash') || t.contains('petty')) {
    return PaymentAccountKind.cash;
  }
  if (t.contains('upi') ||
      t.contains('wallet') ||
      t.contains('gpay') ||
      t.contains('phonepe') ||
      t.contains('paytm')) {
    return PaymentAccountKind.upi;
  }
  return PaymentAccountKind.bank;
}

bool canViewPaymentAccounts(BuildContext context) {
  try {
    final cp = Provider.of<CompanyProvider?>(context, listen: false);
    if (cp == null) return true;
    return cp.isSuperAdmin ||
        cp.hasSuperAdminAuthority ||
        cp.isOrgAdmin ||
        cp.hasPermission('ledger.accounts', 'view') ||
        cp.hasPermission('ledger.accounts', 'read') ||
        cp.hasPermission('ledger.accounts', 'create') ||
        cp.hasPermission('ledger.accounts', 'manage') ||
        cp.hasPermission('ledger.accounts', 'set_default') ||
        cp.hasPermission('ledger.accounts', 'delete') ||
        cp.hasPermission('ledger', 'manage') ||
        cp.hasLookupPermission('Payment Account', 'view');
  } catch (_) {
    return true;
  }
}

bool canCreatePaymentAccount(BuildContext context) {
  try {
    final cp = Provider.of<CompanyProvider?>(context, listen: false);
    if (cp == null) return true;
    if (cp.isReadOnly) return false;
    return cp.isSuperAdmin ||
        cp.hasSuperAdminAuthority ||
        cp.isOrgAdmin ||
        cp.hasPermission('ledger.accounts', 'create') ||
        cp.hasPermission('ledger.accounts', 'manage') ||
        cp.hasPermission('ledger', 'manage') ||
        cp.hasLookupPermission('Payment Account', 'create');
  } catch (_) {
    return true;
  }
}

bool canEditPaymentAccount(BuildContext context) {
  try {
    final cp = Provider.of<CompanyProvider?>(context, listen: false);
    if (cp == null) return true;
    if (cp.isReadOnly) return false;
    return cp.isSuperAdmin ||
        cp.hasSuperAdminAuthority ||
        cp.isOrgAdmin ||
        cp.hasPermission('ledger.accounts', 'manage') ||
        cp.hasPermission('ledger.accounts', 'edit') ||
        cp.hasPermission('ledger', 'manage') ||
        cp.hasLookupPermission('Payment Account', 'edit');
  } catch (_) {
    return true;
  }
}

bool canDeletePaymentAccount(BuildContext context) {
  try {
    final cp = Provider.of<CompanyProvider?>(context, listen: false);
    if (cp == null) return true;
    if (cp.isReadOnly) return false;
    return cp.isSuperAdmin ||
        cp.hasSuperAdminAuthority ||
        cp.isOrgAdmin ||
        cp.hasPermission('ledger.accounts', 'delete') ||
        cp.hasPermission('ledger.accounts', 'manage') ||
        cp.hasPermission('ledger', 'manage') ||
        cp.hasLookupPermission('Payment Account', 'delete');
  } catch (_) {
    return true;
  }
}

bool canSetDefaultAccount(BuildContext context) {
  try {
    final cp = Provider.of<CompanyProvider?>(context, listen: false);
    if (cp == null) return true;
    if (cp.isReadOnly) return false;
    return cp.isSuperAdmin ||
        cp.hasSuperAdminAuthority ||
        cp.isOrgAdmin ||
        cp.hasPermission('ledger.accounts', 'set_default') ||
        cp.hasPermission('ledger.accounts', 'manage') ||
        cp.hasPermission('ledger', 'manage');
  } catch (_) {
    return true;
  }
}

class _PaymentAccountAddEditDialog extends StatefulWidget {
  final Map<String, dynamic>? item;
  final List<String> activeAccountTypes;

  const _PaymentAccountAddEditDialog({
    required this.item,
    required this.activeAccountTypes,
  });

  @override
  State<_PaymentAccountAddEditDialog> createState() => _PaymentAccountAddEditDialogState();
}

class _PaymentAccountAddEditDialogState extends State<_PaymentAccountAddEditDialog> {
  late TextEditingController _nameCtrl;
  late TextEditingController _holderNameCtrl;
  late TextEditingController _bankNameCtrl;
  late TextEditingController _accNumberCtrl;
  late TextEditingController _ifscCtrl;
  late TextEditingController _branchCtrl;
  late TextEditingController _upiIdCtrl;
  late TextEditingController _openingBalanceCtrl;
  late bool _isActive;
  late bool _isDefault;
  late bool _isCommonOrg;
  late String _commonAccountKey;
  late String _accType;
  late List<String> _availableTypes;
  final FormValidationCoordinator _coordinator = FormValidationCoordinator();
  bool _isSaving = false;
  String? _dialogError;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _nameCtrl = TextEditingController(text: item?['name']?.toString() ?? '');
    _isActive = (item?['status'] ?? 'Active') == 'Active';
    _isDefault = item != null && TransactionService.isAccountDefault(item);
    _isCommonOrg = item != null && TransactionService.isCommonOrgAccount(item);
    _commonAccountKey = item != null ? TransactionService.getCommonAccountKey(item) : '';

    Map<String, dynamic> extraData = {};
    if (item != null && item['extra_data'] != null) {
      try {
        extraData = item['extra_data'] is Map
            ? Map<String, dynamic>.from(item['extra_data'])
            : jsonDecode(item['extra_data'].toString());
      } catch (_) {}
    }

    _holderNameCtrl = TextEditingController(text: extraData['holder_name']?.toString() ?? '');
    _bankNameCtrl = TextEditingController(text: extraData['bank_name']?.toString() ?? '');
    _accNumberCtrl = TextEditingController(text: extraData['account_number']?.toString() ?? '');
    _ifscCtrl = TextEditingController(text: extraData['ifsc']?.toString() ?? '');
    _branchCtrl = TextEditingController(text: extraData['branch']?.toString() ?? '');
    _upiIdCtrl = TextEditingController(text: extraData['upi_id']?.toString() ?? '');
    final rawOpen = item?['opening_balance'] ?? extraData['opening_balance'];
    final initialOpeningBal = (rawOpen is num ? rawOpen.toDouble() : double.tryParse(rawOpen?.toString() ?? ''));
    _openingBalanceCtrl = TextEditingController(
      text: (item != null && initialOpeningBal != null) ? initialOpeningBal.toStringAsFixed(2) : '',
    );

    _accType = extraData['account_type']?.toString() ??
        (item?['name']?.toString().toLowerCase().contains('cash') == true
            ? 'Petty Cash'
            : (widget.activeAccountTypes.isNotEmpty ? widget.activeAccountTypes.first : 'Cash'));
    _availableTypes = {
      ...widget.activeAccountTypes,
      if (_accType.isNotEmpty) _accType,
    }.toList();
    if (!_availableTypes.contains(_accType) && _availableTypes.isNotEmpty) {
      _accType = _availableTypes.first;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _holderNameCtrl.dispose();
    _bankNameCtrl.dispose();
    _accNumberCtrl.dispose();
    _ifscCtrl.dispose();
    _branchCtrl.dispose();
    _upiIdCtrl.dispose();
    _openingBalanceCtrl.dispose();
    _coordinator.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) {
      setState(() {});
      return;
    }
    final trimmedName = _nameCtrl.text.trim();
    final openText = _openingBalanceCtrl.text.trim().replaceAll(',', '').replaceAll(' ', '');
    final parsedOpen = openText.isEmpty ? 0.0 : double.tryParse(openText);
    if (parsedOpen == null) {
      setState(() => _dialogError = 'Please enter a valid numeric Opening Balance.');
      return;
    }
    final exactOpenBal = double.parse(parsedOpen.toStringAsFixed(2));
    final upiText = _upiIdCtrl.text.trim();

    setState(() {
      _isSaving = true;
      _dialogError = null;
    });

    final api = Provider.of<ApiService>(context, listen: false);
    int? currentOrgId;
    try {
      currentOrgId = Provider.of<CompanyProvider?>(context, listen: false)?.currentOrgId;
    } catch (_) {}
    final newExtraData = {
      // Preserve controller values even when temporarily hidden so type switching is non-destructive
      'holder_name': _holderNameCtrl.text.trim(),
      'bank_name': _bankNameCtrl.text.trim(),
      'account_number': _accNumberCtrl.text.trim(),
      'ifsc': _ifscCtrl.text.trim().toUpperCase(),
      'branch': _branchCtrl.text.trim(),
      'upi_id': upiText,
      'account_type': _accType,
      'opening_balance': exactOpenBal,
      'is_default': _isActive ? _isDefault : false,
      'is_common_org': _isCommonOrg,
      if (_isCommonOrg && _commonAccountKey.isNotEmpty) 'common_account_key': _commonAccountKey,
      if (_isCommonOrg && currentOrgId != null) 'organization_id': currentOrgId,
    };

    final data = {
      'category': 'Payment Account',
      'name': trimmedName,
      'status': _isActive ? 'Active' : 'Inactive',
      'extra_data': jsonEncode(newExtraData),
    };

    try {
      if (widget.item == null) {
        await api.addAppConfiguration(data);
      } else {
        final itemId = int.tryParse(widget.item!['id'].toString()) ?? widget.item!['id'] as int;
        await api.updateAppConfiguration(itemId, data);
      }
      if (mounted) {
        Navigator.of(context).pop(trimmedName);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _dialogError = 'Error saving: ${e.toString().replaceFirst("Exception: ", "")}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountKind = classifyPaymentAccountType(_accType);
    return AlertDialog(
      title: Text(widget.item == null ? 'Add Payment Account' : 'Edit Payment Account'),
      content: SingleChildScrollView(
        child: Form(
          key: _coordinator.formKey,
          autovalidateMode: _coordinator.autovalidateMode,
          onChanged: _coordinator.onFormChanged,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppRequiredLegend(),
              const SizedBox(height: 8),
              ValidationSummaryBanner(coordinator: _coordinator),
              TextFormField(
                key: const Key('pa_name_field'),
                controller: _nameCtrl,
                decoration: appInputDecoration(
                  label: 'Account Alias (Name)',
                  required: true,
                  hintText: 'e.g. SBI Main Account',
                ),
                validator: (v) => AppValidators.requiredText(v, 'Account Alias (Name)'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('pa_opening_balance_field'),
                controller: _openingBalanceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: appInputDecoration(
                  label: 'Opening Balance (${FormatService.currencySymbol})',
                  hintText: 'Enter opening balance',
                ),
                validator: (v) => AppValidators.numberField(
                  v,
                  'Opening Balance',
                  required: false,
                  allowZero: true,
                  allowNegative: true,
                ),
              ),
              const SizedBox(height: 12),
              AppStandardDropdown<String>(
                key: const Key('pa_type_dropdown'),
                value: _accType,
                items: _availableTypes,
                labelText: 'Account Type',
                hintText: 'Select Account Type',
                isRequired: true,
                onChanged: (val) {
                  setState(() {
                    _accType = val ?? _accType;
                    _dialogError = null;
                  });
                  _coordinator.onFormChanged();
                },
                validator: (v) => AppValidators.requiredDropdown(v, 'Account Type'),
              ),
              const SizedBox(height: 12),
              if (accountKind == PaymentAccountKind.bank) ...[
                TextFormField(
                  key: const Key('pa_bank_name_field'),
                  controller: _bankNameCtrl,
                  decoration: appInputDecoration(
                    label: 'Bank Name',
                    required: true,
                    hintText: 'e.g. State Bank of India',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Bank Name'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_account_number_field'),
                  controller: _accNumberCtrl,
                  decoration: appInputDecoration(
                    label: 'Account Number',
                    required: true,
                    hintText: 'Enter bank account number',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Account Number'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_holder_name_field'),
                  controller: _holderNameCtrl,
                  decoration: appInputDecoration(
                    label: 'Account Holder Name',
                    hintText: 'Enter account holder name',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_ifsc_field'),
                  controller: _ifscCtrl,
                  textCapitalization: TextCapitalization.characters,
                  decoration: appInputDecoration(
                    label: 'IFSC Code',
                    hintText: 'e.g. SBIN0001234',
                  ),
                  validator: (v) {
                    final clean = (v ?? '').trim().toUpperCase();
                    if (clean.isEmpty) return null;
                    if (!RegExp(r'^[A-Z0-9]{4,15}$').hasMatch(clean)) {
                      return 'Enter a valid alphanumeric IFSC code without spaces';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_branch_field'),
                  controller: _branchCtrl,
                  decoration: appInputDecoration(
                    label: 'Branch Name',
                    hintText: 'Enter branch name',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_upi_id_field'),
                  controller: _upiIdCtrl,
                  decoration: appInputDecoration(
                    label: 'Linked UPI ID (Optional)',
                    hintText: 'e.g. business@sbi',
                  ),
                  validator: (v) {
                    final upi = (v ?? '').trim();
                    if (upi.isEmpty) return null;
                    if (!upi.contains('@') || upi.contains(' ')) {
                      return 'Enter a valid UPI ID (e.g. business@upi)';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
              ] else if (accountKind == PaymentAccountKind.upi) ...[
                TextFormField(
                  key: const Key('pa_upi_id_field'),
                  controller: _upiIdCtrl,
                  decoration: appInputDecoration(
                    label: 'UPI ID',
                    required: true,
                    hintText: 'e.g. business@upi',
                  ),
                  validator: (v) {
                    final upi = (v ?? '').trim();
                    if (upi.isEmpty) return 'UPI ID is required';
                    if (!upi.contains('@') || upi.contains(' ')) {
                      return 'Enter a valid UPI ID (e.g. business@upi)';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_holder_name_field'),
                  controller: _holderNameCtrl,
                  decoration: appInputDecoration(
                    label: 'Account Holder Name',
                    hintText: 'Enter account holder name',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('pa_bank_name_field'),
                  controller: _bankNameCtrl,
                  decoration: appInputDecoration(
                    label: 'Linked Bank Name (Optional)',
                    hintText: 'Enter linked bank name',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              const SizedBox(height: 12),
              SwitchListTile(
                title: const Text('Status (Active / Inactive)'),
                value: _isActive,
                onChanged: (val) => setState(() {
                  _isActive = val;
                  if (!val) _isDefault = false;
                }),
              ),
              if (canSetDefaultAccount(context))
                SwitchListTile(
                  title: const Text('Default Payment Account'),
                  subtitle: const Text(
                    'Automatically pre-selects this account across transactions & Daily Ledger balance view',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: _isDefault,
                  onChanged: (val) => setState(() {
                    _isDefault = val;
                    if (val) _isActive = true;
                  }),
                ),
              SwitchListTile(
                title: const Text('Common for All Companies in Organization'),
                subtitle: const Text(
                  'Visible across all companies in this Organization; adding or deducting updates balance in all companies',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: _isCommonOrg,
                onChanged: (val) => setState(() => _isCommonOrg = val),
              ),
              if (_dialogError != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.red.shade300),
                  ),
                  child: Text(
                    _dialogError!,
                    style: TextStyle(color: Colors.red.shade800, fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _save,
          child: _isSaving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save'),
        ),
      ],
    );
  }
}
