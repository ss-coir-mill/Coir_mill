import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../services/transaction_service.dart';
import '../services/api_service.dart';
import '../services/asset_maintenance_service.dart';
import '../services/sync_service.dart';
import '../services/daily_ledger_export_service.dart';
import '../services/format_service.dart';
import '../services/pdf_invoice_service.dart';
import '../providers/company_provider.dart';
import 'access_denied_screen.dart';
import 'general_transaction_screen.dart';
import 'transaction_module_selection_screen.dart';
import '../services/transaction_source_registry.dart';
import '../widgets/document_capture_helper.dart';
import '../widgets/governance_badge.dart';
import '../services/governance_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/payment_splits_editor.dart';
import '../widgets/request_edit_delete_dialog.dart';
import '../widgets/remark_display.dart';
import '../widgets/styled_tab_bar.dart';
import '../widgets/form_validation_helper.dart';
import '../utils/employee_type_helper.dart';
import 'financial_period_ledger_screen.dart';
import 'payment_account_screen.dart';

class DailyLedgerScreen extends StatefulWidget {
  final TransactionService? txnService;

  const DailyLedgerScreen({super.key, this.txnService});

  @override
  State<DailyLedgerScreen> createState() => _DailyLedgerScreenState();
}

class _DailyLedgerScreenState extends State<DailyLedgerScreen> {
  late final TransactionService _txnService;
  final AssetMaintenanceService _assetMaintService = AssetMaintenanceService();
  final GovernanceService _governanceService = GovernanceService(ApiService());
  bool _isVerificationEnabled = false;
  bool _canCurrentUserVerify = false;

  bool _showOverviewSummary = true;
  bool _isTrue(dynamic val) => val == true || val == 1 || val == '1' || val == 'true';

  double? _asDouble(dynamic val) {
    if (val == null) return null;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString().trim());
  }

  String _sortDateKey(Map<String, dynamic> txn) {
    final raw = (txn['txn_date'] ?? txn['created_at'] ?? '').toString().trim();
    if (raw.isEmpty) return '';
    if (raw.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(raw)) {
      return raw.substring(0, 10);
    }
    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})').firstMatch(raw);
    if (dmy != null) {
      final d = dmy.group(1)!.padLeft(2, '0');
      final m = dmy.group(2)!.padLeft(2, '0');
      final y = dmy.group(3)!;
      return '$y-$m-$d';
    }
    return raw;
  }

  String _sortTimestampKey(Map<String, dynamic> txn) {
    final raw = (txn['created_at'] ?? '').toString().trim();
    return raw;
  }

  int _sortIdVal(Map<String, dynamic> txn) {
    final id = txn['id'];
    if (id is int) return id;
    if (id is num) return id.toInt();
    return int.tryParse(id?.toString() ?? '') ?? 0;
  }
  List<Map<String, dynamic>> _transactions = [];
  Map<String, dynamic> _reportData = {};
  List<Map<String, dynamic>> _paymentAccounts = [];
  List<Map<String, dynamic>> _accountsWithBalances = [];
  Map<String, String> _employeeNames = {};
  bool _isLoading = true;

  Future<void> _verifySingleTransaction(dynamic txnId) async {
    final id = int.tryParse(txnId.toString());
    if (id == null) return;
    try {
      await _governanceService.verifyRecord('transaction', id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Transaction #$id verified & sealed successfully!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Verification failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _rejectSingleTransaction(dynamic txnId) async {
    final id = int.tryParse(txnId.toString());
    if (id == null) return;
    final reason = await showGovernanceRejectDialog(
      context: context,
      entityType: 'transaction',
      entityId: id,
      recordTitle: 'Transaction #$id',
    );
    if (reason == null || !mounted) return;
    try {
      await _governanceService.rejectRecord('transaction', id, reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Transaction #$id rejected successfully.'),
            backgroundColor: Colors.orange.shade700,
          ),
        );
      }
      _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Rejection failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _deleteTransaction(dynamic txnId, [Map<String, dynamic>? txnObj]) async {
    final id = int.tryParse(txnId.toString());
    if (id == null) return;
    final srcMod = (txnObj?['source_module'] ?? '').toString().toUpperCase();
    final srcId = int.tryParse(txnObj?['source_record_id']?.toString() ?? '');
    final parsedSplits = PaymentSplitsHelper.parseSplitsFromDetail(txnObj?['detail']?.toString());
    final bool isMultiGroup = srcMod == 'GENERAL' &&
        srcId != null &&
        (parsedSplits.length > 1 || (txnObj?['offline_id']?.toString().contains('_SPLIT_') ?? false));
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Transaction'),
        content: Text(
          isMultiGroup
              ? 'Delete this General Transaction and all its linked split account entries?'
              : 'Are you sure you want to delete transaction #$id?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      if (isMultiGroup) {
        await ApiService().deleteMultiSplitLedgerTransaction(srcId);
      } else {
        await _txnService.deleteTransaction(id);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Transaction #$id deleted successfully.'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Delete failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _verifyAllVisibleTransactions() async {
    final unverifiedIds = _transactions
        .where((t) => !_isTrue(t['is_verified']) && !_isTrue(t['is_locked']))
        .map((t) => int.tryParse(t['id'].toString()))
        .whereType<int>()
        .toList();

    if (unverifiedIds.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('All visible transactions are already verified & sealed!'),
          ),
        );
      }
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify All Visible Transactions'),
        content: Text(
          'Are you sure you want to verify and seal ${unverifiedIds.length} visible transactions? '
          'Once sealed, they will be locked for editing and deletion.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
            child: Text('Verify ${unverifiedIds.length} Records'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final res = await _governanceService.verifyBulk(
        entityType: 'transaction',
        entityIds: unverifiedIds,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk verification complete: ${res['verified_count'] ?? unverifiedIds.length} records sealed!'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
      _loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bulk verification failed: $e'),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  // Top-right balance viewer selection (does NOT filter transaction records)
  String? _balanceViewAccount;
  bool _userPickedBalanceView = false;

  // Financial period & opening balance integration
  List<Map<String, dynamic>> _periods = [];
  int? _selectedPeriodId;
  bool _userClearedPeriod = false;
  Map<String, dynamic>? _activePeriod;
  Map<String, dynamic>? _periodSummary;
  List<Map<String, dynamic>> _openingEntries = [];

  // Transaction list filters (separate from View Balance)
  DateTime? _fromDate;
  DateTime? _toDate;
  String? _filterAccount;
  String? _selectedTxnType;
  String? _selectedModule;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  bool _matchesSearchQuery(Map<String, dynamic> row) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    final empId = row['related_record_id']?.toString();
    final empName = empId != null ? (_employeeNames[empId] ?? '') : '';
    final fields = <dynamic>[
      row['id'],
      row['txn_date'],
      row['txn_type'],
      row['module'],
      row['category'],
      row['subcategory'],
      row['detail'],
      row['description'],
      row['payment_account'],
      row['party_name'],
      row['reference'],
      row['remarks'],
      row['amount'],
      empName,
    ];
    return fields.any((v) => v != null && v.toString().toLowerCase().contains(q));
  }

  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _txnService = widget.txnService ?? TransactionService();
    _loadData();
    _syncListener = () {
      if (mounted && !_isLoading) {
        _loadData();
      }
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
  }

  @override
  void dispose() {
    _searchController.dispose();
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final initResults = await Future.wait<dynamic>([
        api.getAppConfigurations(category: 'Payment Account'),
        _txnService.getAccountsWithBalances(),
        api.getEmployees(),
        api.getFinancialPeriods().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      _paymentAccounts = List<Map<String, dynamic>>.from(initResults[0] as List);
      _accountsWithBalances = List<Map<String, dynamic>>.from(initResults[1] as List);

      final emps = initResults[2] as List<dynamic>;
      final newEmpNames = <String, String>{};
      for (var emp in emps) {
        newEmpNames[emp['id'].toString()] = emp['name'].toString();
      }

      final rawPeriods = initResults[3] as List<dynamic>;
      final List<Map<String, dynamic>> periods =
          rawPeriods.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

      int? effPeriodId = _selectedPeriodId;
      if (effPeriodId == null && !_userClearedPeriod && periods.isNotEmpty) {
        final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
        final match = periods.firstWhere(
          (p) =>
              (p['status'] ?? 'Open') == 'Open' &&
              (p['start_date']?.toString() ?? '').compareTo(todayStr) <= 0 &&
              (p['end_date']?.toString() ?? '').compareTo(todayStr) >= 0,
          orElse: () => periods.firstWhere(
            (p) => (p['status'] ?? 'Open') == 'Open',
            orElse: () => periods.first,
          ),
        );
        effPeriodId = (match['id'] is num)
            ? (match['id'] as num).toInt()
            : int.tryParse(match['id']?.toString() ?? '');
      }

      Map<String, dynamic>? selectedPeriodObj;
      if (effPeriodId != null) {
        final matched = periods.where((p) {
          final pid = (p['id'] is num) ? (p['id'] as num).toInt() : int.tryParse(p['id']?.toString() ?? '');
          return pid == effPeriodId;
        });
        if (matched.isNotEmpty) selectedPeriodObj = matched.first;
      }

      final String? fromStr = _fromDate != null
          ? DateFormat('yyyy-MM-dd').format(_fromDate!)
          : selectedPeriodObj?['start_date']?.toString();
      final String? toStr = _toDate != null
          ? DateFormat('yyyy-MM-dd').format(_toDate!)
          : selectedPeriodObj?['end_date']?.toString();

      // Run ledger transactions, report aggregation, and period daily ledger in parallel
      final bool fetchPeriodLedger =
          effPeriodId != null || _accountsWithBalances.isNotEmpty || _paymentAccounts.isNotEmpty;
      final ledgerBatch = await Future.wait<dynamic>([
        _txnService
            .getTransactions(
              fromDate: fromStr,
              toDate: toStr,
              paymentAccount: _filterAccount,
              txnType: _selectedTxnType,
              module: _selectedModule == 'Opening Balance' ? null : _selectedModule,
            )
            .catchError((e) {
          debugPrint('[DailyLedger] getTransactions error: $e');
          return <Map<String, dynamic>>[];
        }),
        _txnService
            .getFinancialReportData(
              fromDate: fromStr,
              toDate: toStr,
            )
            .catchError((e) {
          debugPrint('[DailyLedger] getFinancialReportData error: $e');
          return <String, dynamic>{};
        }),
        if (fetchPeriodLedger)
          api
              .getPeriodDailyLedger(
                periodId: effPeriodId,
                fromDate: fromStr,
                toDate: toStr,
                paymentAccount: _filterAccount,
                txnType: _selectedTxnType,
                module: _selectedModule,
              )
              .catchError((_) => null)
        else
          Future<Map<String, dynamic>?>.value(null),
      ]);

      List<Map<String, dynamic>> txns = List<Map<String, dynamic>>.from(ledgerBatch[0] as List);
      final Map<String, dynamic> rData = Map<String, dynamic>.from(ledgerBatch[1] as Map);
      final Map<String, dynamic>? periodLedgerResp =
          ledgerBatch[2] is Map ? Map<String, dynamic>.from(ledgerBatch[2] as Map) : null;
      List<Map<String, dynamic>> resolvedOpenings = [];
      Map<String, dynamic>? pSummary;

      if (periodLedgerResp != null && periodLedgerResp['summary'] is Map) {
        pSummary = Map<String, dynamic>.from(periodLedgerResp['summary'] as Map);
        if (periodLedgerResp['period'] is Map) {
          selectedPeriodObj = Map<String, dynamic>.from(periodLedgerResp['period'] as Map);
        }
        final rawOpenList = (periodLedgerResp['opening_entries'] as List?) ?? [];
        for (final oe in rawOpenList) {
          if (oe is! Map) continue;
          final m = Map<String, dynamic>.from(oe);
          final amt = _asDouble(m['amount']) ?? 0.0;
          final src = (m['opening_source_type'] ?? '').toString();
          if (amt.abs() > 0.001 || (src.isNotEmpty && src != 'unconfigured' && src != 'account_opening')) {
            resolvedOpenings.add(m);
          }
        }
        final List<Map<String, dynamic>> periodTxns = ((periodLedgerResp['transactions'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

        // If raw SQL query returned fewer rows (e.g., timestamp/non-ISO txn_date or proxy failure),
        // use the normalized period-ledger transactions so all period records remain visible.
        if (_selectedModule != 'Opening Balance' && periodTxns.length > txns.length) {
          txns = periodTxns;
        } else {
          final Map<dynamic, double> balAfterMap = {};
          final Map<dynamic, double> balBeforeMap = {};
          for (final pt in periodTxns) {
            final balVal = _asDouble(pt['balance_after']);
            final balBeforeVal = _asDouble(pt['balance_before']);
            if (pt['id'] != null) {
              if (balVal != null) balAfterMap[pt['id']] = balVal;
              if (balBeforeVal != null) balBeforeMap[pt['id']] = balBeforeVal;
            }
          }
          txns = txns.map((raw) {
            final tx = Map<String, dynamic>.from(raw);
            if (tx['id'] != null) {
              if (balAfterMap.containsKey(tx['id'])) {
                tx['balance_after'] = balAfterMap[tx['id']];
              }
              if (balBeforeMap.containsKey(tx['id'])) {
                tx['balance_before'] = balBeforeMap[tx['id']];
              }
            }
            return tx;
          }).toList();
        }
      } else {
        // Offline / local fallback: synthesize non-zero account opening balances
        for (final acc in _resolvedBalanceAccounts()) {
          final openVal = (acc['opening_balance'] is num)
              ? (acc['opening_balance'] as num).toDouble()
              : (double.tryParse(acc['opening_balance']?.toString() ?? '') ?? 0.0);
          if (openVal.abs() > 0.001) {
            final accName = (acc['name'] ?? 'Cash').toString().trim();
            resolvedOpenings.add({
              'id': -(acc['id'] is int ? acc['id'] as int : accName.hashCode.abs()),
              'is_opening_entry': true,
              'txn_date': fromStr ?? '',
              'txn_type': openVal >= 0 ? 'Credit' : 'Debit',
              'module': 'Opening Balance',
              'payment_account': accName,
              'amount': openVal.abs(),
              'signed_amount': openVal,
              'balance_direction': openVal >= 0 ? 'credit' : 'debit',
              'direction_label': openVal >= 0 ? 'Dr (Balance)' : 'Cr (Overdraft)',
              'opening_source_type': 'account_opening',
              'balance_after': openVal,
              'description': 'Opening Balance • $accName',
            });
          }
        }
      }

      bool verifReq = false;
      bool canVerify = false;
      try {
        final pol = await _governanceService.resolveEffectivePolicy('transactions', processCode: 'ledger.daily_ledger.create');
        verifReq = pol['verification_required'] == true;
        canVerify = pol['can_current_user_verify'] == true;
      } catch (_) {}

      if (mounted) {
        setState(() {
          _periods = periods;
          _selectedPeriodId = effPeriodId;
          _activePeriod = selectedPeriodObj;
          _periodSummary = pSummary;
          _openingEntries = resolvedOpenings;
          final sortedTxns = _selectedModule == 'Opening Balance'
              ? <Map<String, dynamic>>[]
              : txns.map((e) => Map<String, dynamic>.from(e)).toList()
            ..sort((a, b) {
              final cmpDate = _sortDateKey(b).compareTo(_sortDateKey(a));
              if (cmpDate != 0) return cmpDate;
              final cmpTs = _sortTimestampKey(b).compareTo(_sortTimestampKey(a));
              if (cmpTs != 0) return cmpTs;
              return _sortIdVal(b).compareTo(_sortIdVal(a));
            });
          _transactions = sortedTxns;
          _reportData = rData;
          _employeeNames = newEmpNames;
          _isVerificationEnabled = verifReq;
          _canCurrentUserVerify = canVerify;
          if (!_userPickedBalanceView) {
            final explicitDefault = TransactionService.findExplicitDefaultAccount(_resolvedBalanceAccounts());
            _balanceViewAccount = explicitDefault?['name']?.toString().trim();
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading ledger: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showAddTransactionDialog() {
    Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => const TransactionModuleSelectionScreen(),
      ),
    ).then((value) {
      if (value == true) {
        _loadData();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);
    if (!companyProvider.isSuperAdmin && !companyProvider.hasModuleAccess('ledger')) {
      return Scaffold(
        appBar: AppBar(title: const Text('Daily Ledger & Reports')),
        body: const AccessDeniedScreen(module: 'Daily Ledger'),
      );
    }

    final List<Map<String, dynamic>> visibleTransactions =
        _transactions.where(_matchesSearchQuery).toList();

    double totalDebit = 0;
    double totalCredit = 0;

    for (var txn in visibleTransactions) {
      final amount = _asDouble(txn['amount']) ?? 0.0;
      if (txn['txn_type'] == 'Debit') totalDebit += amount;
      if (txn['txn_type'] == 'Credit') totalCredit += amount;
    }
    double balance = totalCredit - totalDebit;

    final bool canCreateTransaction = companyProvider.isSuperAdmin ||
        companyProvider.hasPermission('ledger', 'create') ||
        companyProvider.hasPermission('ledger', 'manage') ||
        TransactionSourceRegistry.getAuthorizedSourcesForCreation(companyProvider).isNotEmpty;

    double pettyCashBal = 0.0;
    try {
      final pc = _accountsWithBalances.firstWhere(
        (e) => (e['name'] ?? '').toString().trim().toLowerCase() == 'petty cash',
        orElse: () => _paymentAccounts.firstWhere(
          (e) => (e['name'] ?? '').toString().trim().toLowerCase() == 'petty cash',
          orElse: () => <String, dynamic>{},
        ),
      );
      if (pc.isNotEmpty) pettyCashBal = (pc['current_balance'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    final List<Map<String, dynamic>> visibleOpeningEntries = _openingEntries.where((oe) {
      if (_selectedModule != null && _selectedModule!.isNotEmpty && _selectedModule != 'Opening Balance') {
        return false;
      }
      if (_filterAccount != null && _filterAccount!.isNotEmpty) {
        if ((oe['payment_account'] ?? '').toString().trim().toLowerCase() != _filterAccount!.trim().toLowerCase()) {
          return false;
        }
      }
      if (_selectedTxnType != null && _selectedTxnType!.isNotEmpty) {
        if ((oe['txn_type'] ?? '').toString().trim().toLowerCase() != _selectedTxnType!.trim().toLowerCase()) {
          return false;
        }
      }
      return _matchesSearchQuery(oe);
    }).toList();

    final double visibleOpeningSigned = _periodSummary != null
        ? ((_periodSummary!['opening_signed'] as num?)?.toDouble() ?? 0.0)
        : visibleOpeningEntries.fold<double>(0.0, (s, e) => s + ((e['signed_amount'] as num?)?.toDouble() ?? 0.0));

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Daily Ledger & Reports', overflow: TextOverflow.ellipsis),
          actions: [
            if (_isVerificationEnabled && _canCurrentUserVerify)
              IconButton(
                icon: const Icon(Icons.verified_user),
                tooltip: 'Verify & Seal All Visible Records',
                onPressed: _verifyAllVisibleTransactions,
              ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh Ledger & Balances',
              onPressed: _loadData,
            ),
          ],
          bottom: const AppStyledTabBar(
            tabs: [
              Tab(icon: Icon(Icons.account_balance_wallet), text: 'Ledger Transactions'),
              Tab(icon: Icon(Icons.analytics), text: 'Financial Reports'),
            ],
          ),
        ),
        body: Column(
          children: [
            _buildPinnedPaymentAccountBalanceBar(companyProvider),
            // TabBarView
            Expanded(
              child: TabBarView(
                children: [
                  // Tab 1: Ledger
                  CustomScrollView(
                    key: const Key('daily_ledger_scroll_view'),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Persistent Search & Prominent Add Transaction Bar
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final searchBox = TextField(
                                    key: const Key('daily_ledger_inline_search'),
                                    controller: _searchController,
                                    decoration: InputDecoration(
                                      hintText: 'Search party, account, description, ref, amount...',
                                      prefixIcon: const Icon(Icons.search, size: 19),
                                      suffixIcon: _searchQuery.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.clear, size: 18),
                                              onPressed: () {
                                                _searchController.clear();
                                                setState(() => _searchQuery = '');
                                              },
                                            )
                                          : null,
                                      isDense: true,
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                    ),
                                    onChanged: (val) => setState(() => _searchQuery = val),
                                  );
                                  final addBtn = canCreateTransaction
                                      ? ElevatedButton.icon(
                                          key: const Key('daily_ledger_add_txn_btn'),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Theme.of(context).colorScheme.primary,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                          ),
                                          icon: const Icon(Icons.add_circle_outline, size: 18),
                                          label: const Text(
                                            'Add Transaction',
                                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                          ),
                                          onPressed: _showAddTransactionDialog,
                                        )
                                      : const SizedBox.shrink();

                                  if (constraints.maxWidth < 520) {
                                    return Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        searchBox,
                                        if (canCreateTransaction) ...[
                                          const SizedBox(height: 6),
                                          addBtn,
                                        ],
                                      ],
                                    );
                                  }
                                  return Row(
                                    children: [
                                      Expanded(child: searchBox),
                                      if (canCreateTransaction) ...[
                                        const SizedBox(width: 8),
                                        addBtn,
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
                              child: SizedBox(
                                width: double.infinity,
                                child: Builder(builder: (dlBtnCtx) {
                                  final cp = Provider.of<CompanyProvider>(dlBtnCtx);
                                  final canExport = cp.hasSuperAdminAuthority ||
                                      cp.hasPermission('ledger.reports', 'export') ||
                                      cp.hasPermission('system.reports', 'export') ||
                                      cp.hasPermission('ledger', 'manage');
                                  final canPeriods = cp.hasSuperAdminAuthority ||
                                      cp.hasPermission('ledger.periods', 'view') ||
                                      cp.hasPermission('ledger', 'manage');
                                  return Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        ),
                                        icon: const Icon(Icons.filter_list, size: 16),
                                        label: const Text('Filter', style: TextStyle(fontSize: 12)),
                                        onPressed: _showSearchDialog,
                                      ),
                                      if (canExport)
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          ),
                                          icon: const Icon(Icons.download_rounded, size: 16),
                                          label: const Text('Download', style: TextStyle(fontSize: 12)),
                                          onPressed: _showDownloadReportDialog,
                                        ),
                                      if (canPeriods)
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          ),
                                          icon: const Icon(Icons.date_range_outlined, size: 16),
                                          label: const Text('Periods', style: TextStyle(fontSize: 12)),
                                          onPressed: () {
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) => const FinancialPeriodLedgerScreen(
                                                  initialEntityType: 'payment_account',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      if (_periods.isNotEmpty)
                                        PopupMenuButton<int>(
                                          key: const Key('daily_ledger_period_selector'),
                                          tooltip: 'Filter Daily Ledger by Financial Period',
                                          onSelected: (pid) {
                                            setState(() {
                                              if (pid == -1) {
                                                _selectedPeriodId = null;
                                                _userClearedPeriod = true;
                                                _activePeriod = null;
                                              } else {
                                                _selectedPeriodId = pid;
                                                _userClearedPeriod = false;
                                              }
                                            });
                                            _loadData();
                                          },
                                          itemBuilder: (_) => [
                                            const PopupMenuItem<int>(
                                              value: -1,
                                              child: Text('All Dates / All Periods'),
                                            ),
                                            ..._periods.map((p) {
                                              final pid = (p['id'] is num)
                                                  ? (p['id'] as num).toInt()
                                                  : (int.tryParse(p['id']?.toString() ?? '') ?? 0);
                                              return PopupMenuItem<int>(
                                                value: pid,
                                                child: Text(
                                                  '${p['name'] ?? 'Period'} (${p['status'] ?? 'Open'})',
                                                  style: TextStyle(
                                                    fontWeight: pid == _selectedPeriodId ? FontWeight.bold : FontWeight.normal,
                                                  ),
                                                ),
                                              );
                                            }),
                                          ],
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                            decoration: BoxDecoration(
                                              color: Colors.indigo.shade50,
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(color: Colors.indigo.shade300),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.calendar_view_month, size: 14, color: Colors.indigo.shade800),
                                                const SizedBox(width: 4),
                                                Text(
                                                  _activePeriod != null
                                                      ? 'Period: ${_activePeriod!['name'] ?? ''}'
                                                      : 'Period: All',
                                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.indigo.shade900),
                                                ),
                                                const Icon(Icons.arrow_drop_down, size: 15),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (_filterAccount != null && _filterAccount!.isNotEmpty)
                                        Chip(
                                          avatar: const Icon(Icons.filter_alt, size: 14, color: Colors.teal),
                                          label: Text('Account: $_filterAccount', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                          deleteIcon: const Icon(Icons.close, size: 14),
                                          onDeleted: () {
                                            setState(() => _filterAccount = null);
                                            _loadData();
                                          },
                                          backgroundColor: Colors.teal.shade50,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      if (_fromDate != null || _toDate != null || _filterAccount != null || _selectedTxnType != null || _selectedModule != null || _searchQuery.isNotEmpty)
                                        TextButton.icon(
                                          style: TextButton.styleFrom(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                          ),
                                          icon: const Icon(Icons.clear, color: Colors.red, size: 16),
                                          label: const Text('Clear', style: TextStyle(color: Colors.red, fontSize: 12)),
                                          onPressed: () {
                                            _searchController.clear();
                                            setState(() {
                                              _fromDate = null; _toDate = null; _filterAccount = null; _selectedTxnType = null; _selectedModule = null; _searchQuery = '';
                                            });
                                            _loadData();
                                          },
                                        ),
                                    ],
                                  );
                                }),
                              ),
                            ),
                            // Collapsible Executive Overview Banner
                            if (_showOverviewSummary)
                              _buildOverviewBanner(
                                totalDebit,
                                totalCredit,
                                balance,
                                openingBalance: visibleOpeningSigned,
                                periodLabel: _activePeriod?['name']?.toString(),
                              ),
                            if (!_isLoading)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Records: ${visibleTransactions.length} transaction(s)'
                                        '${visibleOpeningEntries.isNotEmpty ? ' • ${visibleOpeningEntries.length} opening' : ''}',
                                        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    InkWell(
                                      key: const Key('daily_ledger_toggle_summary_btn'),
                                      onTap: () => setState(() => _showOverviewSummary = !_showOverviewSummary),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        child: Text(
                                          _showOverviewSummary ? 'Hide Summary' : 'Show Summary',
                                          style: TextStyle(fontSize: 11, color: Colors.indigo.shade700, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_isLoading)
                        const SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              if (index < visibleTransactions.length) {
                                final txn = visibleTransactions[index];
                                return _buildTransactionRow(txn, index);
                              }
                              final openIdx = index - visibleTransactions.length;
                              return _buildOpeningBalanceRow(visibleOpeningEntries[openIdx]);
                            },
                            childCount: visibleTransactions.length + visibleOpeningEntries.length,
                          ),
                        ),
                      if (!_isLoading)
                        SliverToBoxAdapter(
                          child: Container(
                            margin: const EdgeInsets.only(top: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            color: Colors.white,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                Expanded(child: _buildTotalBox('Total Debit', totalDebit, Colors.red)),
                                Expanded(child: _buildTotalBox('Total Credit', totalCredit, Colors.green)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  
                  // Tab 2: Financial Reports
                  _buildFinancialReportsTab(),
                ],
              ),
            ),
          ],
        ),

      ),
    );
  }




  List<Map<String, dynamic>> _resolvedBalanceAccounts() {
    if (_accountsWithBalances.isNotEmpty) {
      // Ensure any active payment accounts not yet returned by raw query fall back to configured default balances
      final knownNames = _accountsWithBalances
          .map((a) => (a['name'] ?? '').toString().trim().toLowerCase())
          .toSet();
      final combined = List<Map<String, dynamic>>.from(_accountsWithBalances);
      for (final pa in _paymentAccounts) {
        final name = (pa['name'] ?? '').toString().trim();
        if (name.isNotEmpty && !knownNames.contains(name.toLowerCase()) && (pa['status'] ?? 'Active') == 'Active') {
          combined.add(Map<String, dynamic>.from(pa));
        }
      }
      return combined;
    }
    return _paymentAccounts
        .where((pa) => (pa['status'] ?? 'Active') == 'Active')
        .map((pa) => Map<String, dynamic>.from(pa))
        .toList();
  }

  double _accountBalanceValue(Map<String, dynamic> acc) {
    final curr = acc['current_balance'];
    if (curr is num) return curr.toDouble();
    final parsedCurr = double.tryParse(curr?.toString() ?? '');
    if (parsedCurr != null) return parsedCurr;
    final open = acc['opening_balance'];
    if (open is num) return open.toDouble();
    return double.tryParse(open?.toString() ?? '') ?? 0.0;
  }

  static const String _openPaymentAccountsMenuToken = '__OPEN_PAYMENT_ACCOUNTS__';

  bool _canViewPaymentAccounts(CompanyProvider cp) {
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
  }

  void _openPaymentAccountsScreen() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const PaymentAccountScreen(showAppBar: true),
      ),
    ).then((_) {
      if (mounted) _loadData();
    });
  }

  Widget _buildPinnedPaymentAccountBalanceBar(CompanyProvider cp) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canOpenAccounts = _canViewPaymentAccounts(cp);

    return Container(
      key: const Key('daily_ledger_payment_account_balance_bar'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.teal.shade900.withValues(alpha: 0.25) : Colors.teal.shade50,
        border: Border(
          bottom: BorderSide(
            color: isDark ? Colors.teal.shade700 : Colors.teal.shade200,
          ),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                    color: isDark ? Colors.teal.shade200 : Colors.teal.shade800,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Payment Account Balance:',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.teal.shade100 : Colors.teal.shade900,
                    ),
                  ),
                ],
              ),
              _buildTopRightPaymentAccountSelector(),
            ],
          ),
          if (canOpenAccounts)
            OutlinedButton.icon(
              key: const Key('daily_ledger_view_payment_account_btn'),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                side: BorderSide(color: isDark ? Colors.teal.shade400 : Colors.teal.shade400),
              ),
              icon: Icon(
                Icons.open_in_new,
                size: 15,
                color: isDark ? Colors.teal.shade200 : Colors.teal.shade800,
              ),
              label: Text(
                'View Payment Account',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.teal.shade100 : Colors.teal.shade900,
                ),
              ),
              onPressed: _openPaymentAccountsScreen,
            ),
        ],
      ),
    );
  }

  Widget _buildTopRightPaymentAccountSelector() {
    final balanceAccounts = _resolvedBalanceAccounts();
    final hasSelection = _balanceViewAccount != null && _balanceViewAccount!.isNotEmpty;
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final canOpenAccounts = _canViewPaymentAccounts(cp);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // View Balance only (does NOT filter Daily Ledger transaction records)
    double currentBal = 0.0;
    if (hasSelection) {
      final acc = balanceAccounts.firstWhere(
        (e) => (e['name'] ?? '').toString().trim().toLowerCase() == _balanceViewAccount!.trim().toLowerCase(),
        orElse: () => <String, dynamic>{},
      );
      if (acc.isNotEmpty) {
        currentBal = _accountBalanceValue(acc);
      }
    } else {
      currentBal = balanceAccounts.fold<double>(
        0.0,
        (sum, a) => sum + _accountBalanceValue(a),
      );
    }

    final isPositive = currentBal >= 0;

    return PopupMenuButton<String?>(
      key: const Key('daily_ledger_payment_account_balance_selector'),
      tooltip: 'View Payment Account Balance (Does not filter records)',
      initialValue: _balanceViewAccount,
      offset: const Offset(0, 40),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: (val) {
        if (val == _openPaymentAccountsMenuToken) {
          _openPaymentAccountsScreen();
          return;
        }
        setState(() {
          _userPickedBalanceView = true;
          _balanceViewAccount = val;
        });
      },
      itemBuilder: (context) {
        final totalAll = balanceAccounts.fold<double>(
          0.0,
          (sum, a) => sum + _accountBalanceValue(a),
        );

        return [
          PopupMenuItem<String?>(
            value: null,
            child: Row(
              children: [
                const Icon(Icons.all_inbox, size: 18, color: Colors.blueGrey),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'All Payment Accounts',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: totalAll >= 0 ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${FormatService.currencySymbol}${totalAll.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: totalAll >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const PopupMenuDivider(),
          ...balanceAccounts.map((acc) {
            final name = acc['name']?.toString() ?? '';
            final bal = _accountBalanceValue(acc);
            final openBal = (acc['opening_balance'] as num?)?.toDouble() ??
                double.tryParse(acc['opening_balance']?.toString() ?? '') ??
                0.0;
            final isBank = (acc['type']?.toString().toLowerCase().contains('bank') ?? false) ||
                name.toLowerCase().contains('bank');
            final isSelected = hasSelection &&
                _balanceViewAccount!.trim().toLowerCase() == name.trim().toLowerCase();
            final isDefault = TransactionService.isAccountDefault(acc);

            return PopupMenuItem<String?>(
              value: name,
              child: Row(
                children: [
                  Icon(
                    isBank ? Icons.account_balance : Icons.payments,
                    size: 18,
                    color: isBank ? Colors.indigo : Colors.teal,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              name,
                              style: TextStyle(
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                color: isSelected
                                    ? (isDark ? Colors.teal.shade200 : Colors.teal.shade900)
                                    : Theme.of(context).colorScheme.onSurface,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (isDefault)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: Colors.amber.shade100,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'Default',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.amber.shade900,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Text(
                          'Default Opening: ${FormatService.currencySymbol}${openBal.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: bal >= 0 ? Colors.green.shade50 : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${FormatService.currencySymbol}${bal.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: bal >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                      ),
                    ),
                  ),
                  if (isSelected) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.check, size: 16, color: Colors.teal.shade700),
                  ],
                ],
              ),
            );
          }),
          if (canOpenAccounts) ...[
            const PopupMenuDivider(),
            const PopupMenuItem<String?>(
              value: _openPaymentAccountsMenuToken,
              child: Row(
                children: [
                  Icon(Icons.open_in_new, size: 17, color: Colors.teal),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'View Payment Account',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Colors.teal,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ];
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: hasSelection
                ? (isDark ? Colors.teal.shade400 : Colors.teal.shade600)
                : (isDark ? Colors.teal.shade700 : Colors.teal.shade300),
            width: hasSelection ? 1.5 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasSelection
                  ? ((_balanceViewAccount?.toLowerCase().contains('bank') ?? false)
                      ? Icons.account_balance
                      : Icons.payments)
                  : Icons.account_balance_wallet,
              size: 16,
              color: isDark ? Colors.teal.shade300 : Colors.teal.shade700,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                hasSelection ? _balanceViewAccount! : 'All Accounts',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                  color: hasSelection
                      ? (isDark ? Colors.teal.shade100 : Colors.teal.shade900)
                      : (isDark ? Colors.white : Colors.black87),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isPositive
                    ? (isDark ? Colors.green.shade900.withValues(alpha: 0.5) : Colors.green.shade50)
                    : (isDark ? Colors.red.shade900.withValues(alpha: 0.5) : Colors.red.shade50),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isPositive ? Colors.green.shade400 : Colors.red.shade400,
                  width: 0.9,
                ),
              ),
              child: Text(
                '${FormatService.currencySymbol}${currentBal.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: isPositive
                      ? (isDark ? Colors.green.shade200 : Colors.green.shade900)
                      : (isDark ? Colors.red.shade200 : Colors.red.shade900),
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(
              Icons.arrow_drop_down,
              size: 18,
              color: isDark ? Colors.grey.shade300 : Colors.black54,
            ),
          ],
        ),
      ),
    );
  }

  void _showEditTransactionDialog(Map<String, dynamic> txn) {
    final api = Provider.of<ApiService>(context, listen: false);
    showDialog(
      context: context,
      builder: (context) => TransactionDialog(
        paymentAccounts: _paymentAccounts.map((e) => e['name'].toString()).toList(),
        accountsList: _accountsWithBalances,
        editTxn: txn,
        allTransactions: _transactions,
        periodId: _selectedPeriodId,
        txnService: _txnService,
        apiService: api,
      ),
    ).then((value) {
      if (value == true) {
        _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Transaction and Source Record updated successfully')),
          );
        }
      }
    });
  }

  void _promptReversal(Map<String, dynamic> txn) {
    final reasonCtrl = TextEditingController();
    final coordinator = FormValidationCoordinator();
    showDialog(
      context: context,
      builder: (dCtx) {
        return AlertDialog(
          title: const Text('Reverse Financial Transaction'),
          content: Form(
            key: coordinator.formKey,
            autovalidateMode: coordinator.autovalidateMode,
            onChanged: coordinator.onFormChanged,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Are you sure you want to reverse Transaction #${txn['id']} of ${FormatService.currencySymbol}${((txn['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}?',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'This will create an offsetting balancing transaction in the Daily Ledger and update the Payment Account balance while permanently preserving financial audit history.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 10),
                  const AppRequiredLegend(),
                  const SizedBox(height: 8),
                  ValidationSummaryBanner(coordinator: coordinator),
                  TextFormField(
                    controller: reasonCtrl,
                    decoration: appInputDecoration(
                      label: 'Reason for Reversal',
                      required: true,
                      hintText: 'e.g. Inadvertent duplicate entry, calculation adjustment',
                    ),
                    validator: (v) => AppValidators.requiredText(v, 'Reason for Reversal'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) return;
                if (!dCtx.mounted) return;
                final reason = reasonCtrl.text.trim();
                Navigator.pop(dCtx);
                try {
                  await _txnService.reverseTransaction(
                    transactionId: txn['id'] as int,
                    reason: reason,
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Transaction reversed successfully and balancing record posted.')),
                    );
                    _loadData();
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reversal error: $e')));
                  }
                }
              },
              child: const Text('Confirm Reversal'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildOverviewBanner(
    double totalDebit,
    double totalCredit,
    double balance, {
    double openingBalance = 0.0,
    String? periodLabel,
  }) {
    final bool showOpening = openingBalance.abs() > 0.001 || (periodLabel != null && periodLabel.isNotEmpty);
    final double closingBalance = openingBalance + balance;
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final tiles = <Widget>[
      if (showOpening)
        _buildMetricCardTile(
          label: periodLabel != null ? 'Opening ($periodLabel)' : 'Opening Balance',
          value: FormatService.formatCurrency(openingBalance),
          color: isDark ? Colors.indigo.shade200 : Colors.indigo.shade800,
          bgColor: isDark ? Colors.indigo.shade900.withValues(alpha: 0.25) : Colors.indigo.shade50,
          borderColor: isDark ? Colors.indigo.shade700 : Colors.indigo.shade200,
          icon: Icons.account_balance_outlined,
        ),
      _buildMetricCardTile(
        label: 'Total Income (Credit)',
        value: FormatService.formatCurrency(totalCredit),
        color: isDark ? Colors.green.shade300 : Colors.green.shade800,
        bgColor: isDark ? Colors.green.shade900.withValues(alpha: 0.22) : Colors.green.shade50,
        borderColor: isDark ? Colors.green.shade700 : Colors.green.shade200,
        icon: Icons.arrow_downward,
      ),
      _buildMetricCardTile(
        label: 'Total Expense (Debit)',
        value: FormatService.formatCurrency(totalDebit),
        color: isDark ? Colors.red.shade300 : Colors.red.shade800,
        bgColor: isDark ? Colors.red.shade900.withValues(alpha: 0.22) : Colors.red.shade50,
        borderColor: isDark ? Colors.red.shade700 : Colors.red.shade200,
        icon: Icons.arrow_outward,
      ),
      _buildMetricCardTile(
        label: showOpening ? 'Closing Balance' : 'Net Balance',
        value: showOpening
            ? FormatService.formatCurrency(closingBalance)
            : '${balance >= 0 ? "+" : ""}${FormatService.formatCurrency(balance)}',
        color: (showOpening ? closingBalance : balance) >= 0
            ? (isDark ? Colors.teal.shade200 : Colors.teal.shade900)
            : (isDark ? Colors.deepOrange.shade200 : Colors.deepOrange.shade900),
        bgColor: (showOpening ? closingBalance : balance) >= 0
            ? (isDark ? Colors.teal.shade900.withValues(alpha: 0.25) : Colors.teal.shade50)
            : (isDark ? Colors.deepOrange.shade900.withValues(alpha: 0.25) : Colors.deepOrange.shade50),
        borderColor: (showOpening ? closingBalance : balance) >= 0
            ? (isDark ? Colors.teal.shade700 : Colors.teal.shade200)
            : (isDark ? Colors.deepOrange.shade700 : Colors.deepOrange.shade200),
        icon: showOpening ? Icons.account_balance_wallet_outlined : Icons.swap_vert,
      ),
    ];

    return Padding(
      key: const Key('daily_ledger_overview_banner'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 700;
          if (isWide) {
            return Row(
              children: [
                for (int i = 0; i < tiles.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: tiles[i]),
                ],
              ],
            );
          }
          final halfWidth = ((constraints.maxWidth - 8) / 2).clamp(130.0, 420.0);
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: tiles.map((t) => SizedBox(width: halfWidth, child: t)).toList(),
          );
        },
      ),
    );
  }

  Widget _buildMetricCardTile({
    required String label,
    required String value,
    required Color color,
    required Color bgColor,
    required Color borderColor,
    required IconData icon,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.grey.shade200 : Colors.grey.shade800,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOpeningBalanceRow(Map<String, dynamic> entry) {
    final accName = (entry['payment_account'] ?? 'Account').toString();
    final periodLabel = _activePeriod?['name']?.toString() ?? '';
    final amt = (entry['amount'] as num?)?.toDouble() ?? 0.0;
    final signedAmt = (entry['signed_amount'] as num?)?.toDouble() ?? amt;
    final balAfter = (entry['balance_after'] as num?)?.toDouble() ?? signedAmt;
    final isDebit = (entry['txn_type'] ?? 'Credit').toString().toLowerCase() == 'debit';
    final txnDate = (entry['txn_date'] ?? '').toString();
    final dirLabel = (entry['direction_label'] ?? (isDebit ? 'Cr (Overdraft)' : 'Dr (Balance)')).toString();
    final srcType = (entry['opening_source_type'] ?? '').toString();

    return Card(
      key: Key('daily_ledger_opening_card_${accName.toLowerCase().replaceAll(' ', '_')}'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      elevation: 1.5,
      color: Colors.indigo.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.indigo.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.indigo.shade700,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.flag_outlined, size: 13, color: Colors.white),
                      SizedBox(width: 4),
                      Text(
                        'Opening Balance',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isDebit ? Colors.red.shade50 : Colors.green.shade50,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: isDebit ? Colors.red.shade200 : Colors.green.shade200),
                  ),
                  child: Text(
                    dirLabel,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: isDebit ? Colors.red.shade800 : Colors.green.shade800,
                    ),
                  ),
                ),
                if (srcType == 'carry_forward')
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.teal.shade200),
                    ),
                    child: Text(
                      'Carried Forward',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Colors.teal.shade800),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              periodLabel.isNotEmpty
                  ? 'Opening Balance • $accName ($periodLabel)'
                  : 'Opening Balance • $accName',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.indigo.shade900),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    txnDate.isNotEmpty
                        ? 'As of ${FormatService.formatDate(txnDate, fallback: txnDate)} | Opening A/C: $accName'
                        : 'Opening A/C: $accName',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Bal: ${FormatService.currencySymbol}${balAfter.toStringAsFixed(2)}',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontStyle: FontStyle.italic),
                    ),
                    const Text(' | ', style: TextStyle(color: Colors.grey)),
                    Text(
                      '${isDebit ? "- " : ""}${FormatService.currencySymbol}${amt.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: isDebit ? Colors.red.shade700 : Colors.indigo.shade900,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }


  Widget _buildMetricDivider() {
    return Container(height: 36, width: 1, color: Colors.grey.shade300);
  }

  Widget _buildMetricItem(String label, String value, Color color, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
          ),
        ],
      ),
    );
  }

  void _showSearchDialog() {
    final registeredModules = <String>[
      'Opening Balance',
      ...TransactionSourceRegistry.getSources().map((s) => s.displayName),
    ];
    final availableAccountNames = (_accountsWithBalances.isNotEmpty
            ? _accountsWithBalances.map((e) => e['name'].toString())
            : _paymentAccounts.map((e) => e['name'].toString()))
        .toSet()
        .toList();

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Filter & Search Transactions'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildDatePicker('From', _fromDate, (d) => setDialogState(() => _fromDate = d)),
                    const SizedBox(height: 12),
                    _buildDatePicker('To', _toDate, (d) => setDialogState(() => _toDate = d)),
                    const SizedBox(height: 12),
                    _buildDropdown('Payment Account', _filterAccount, availableAccountNames, (v) => setDialogState(() => _filterAccount = v)),
                    const SizedBox(height: 12),
                    _buildDropdown('Type', _selectedTxnType, ['Debit', 'Credit'], (v) => setDialogState(() => _selectedTxnType = v)),
                    const SizedBox(height: 12),
                    _buildDropdown('Module', _selectedModule, registeredModules, (v) => setDialogState(() => _selectedModule = v)),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      _fromDate = null; _toDate = null; _filterAccount = null; _selectedTxnType = null; _selectedModule = null;
                    });
                    Navigator.pop(context);
                    _loadData();
                  },
                  child: const Text('Clear', style: TextStyle(color: Colors.red)),
                ),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _loadData();
                  },
                  child: const Text('Apply Filter'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showDownloadReportDialog() async {
    final now = DateTime.now();
    LedgerExportPeriod selectedPeriod = LedgerExportPeriod.specificDay;
    LedgerExportFormat selectedFormat = LedgerExportFormat.pdf;
    DateTime specificDay = _fromDate ?? now;
    DateTime rangeFrom = _fromDate ?? DateTime(now.year, now.month, 1);
    DateTime rangeTo = _toDate ?? now;
    int selectedYear = now.year;
    int selectedMonth = now.month;
    int selectedQuarter = ((now.month - 1) ~/ 3) + 1;

    String? exportAccount = _filterAccount;
    String? exportTxnType = _selectedTxnType;
    String? exportModule = _selectedModule;
    bool isExporting = false;
    String? dialogError;

    const allAccountsLabel = 'All Payment Accounts';
    const allTypesLabel = 'All Types';
    const allModulesLabel = 'All Modules';

    final registeredModules = TransactionSourceRegistry.getSources().map((s) => s.displayName).toList();
    final availableAccountNames = (_accountsWithBalances.isNotEmpty
            ? _accountsWithBalances.map((e) => e['name'].toString())
            : _paymentAccounts.map((e) => e['name'].toString()))
        .where((n) => n.trim().isNotEmpty)
        .toSet()
        .toList();
    final accountOptions = <String>[allAccountsLabel, ...availableAccountNames];
    final typeOptions = <String>[allTypesLabel, 'Debit', 'Credit'];
    final moduleOptions = <String>[allModulesLabel, ...registeredModules];

    final years = List<int>.generate(8, (i) => now.year - 6 + i).reversed.toList();

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            final resolvedRange = DailyLedgerExportService.resolveExportDateRange(
              period: selectedPeriod,
              specificDay: specificDay,
              fromDate: rangeFrom,
              toDate: rangeTo,
              year: selectedYear,
              month: selectedMonth,
              quarter: selectedQuarter,
            );

            Widget periodChip(LedgerExportPeriod period, String label, IconData icon) {
              final selected = selectedPeriod == period;
              return ChoiceChip(
                avatar: Icon(icon, size: 15, color: selected ? Colors.white : Colors.teal.shade700),
                label: Text(label, style: TextStyle(fontSize: 12, color: selected ? Colors.white : Colors.black87)),
                selected: selected,
                selectedColor: Colors.teal.shade700,
                backgroundColor: Colors.grey.shade100,
                onSelected: isExporting ? null : (_) => setDialogState(() => selectedPeriod = period),
              );
            }

            return AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.download_rounded, color: Colors.teal),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Download Daily Ledger & Report',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select Report Period',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          periodChip(LedgerExportPeriod.specificDay, 'Specific Day', Icons.today),
                          periodChip(LedgerExportPeriod.dateRange, 'From / To', Icons.date_range),
                          periodChip(LedgerExportPeriod.monthly, 'Monthly', Icons.calendar_view_month),
                          periodChip(LedgerExportPeriod.quarterly, 'Quarterly', Icons.view_quilt),
                          periodChip(LedgerExportPeriod.yearly, 'Yearly', Icons.calendar_today),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Dynamic Period Inputs
                      if (selectedPeriod == LedgerExportPeriod.specificDay) ...[
                        _buildDatePicker('Day', specificDay, (d) {
                          if (d != null) setDialogState(() => specificDay = d);
                        }),
                      ] else if (selectedPeriod == LedgerExportPeriod.dateRange) ...[
                        _buildDatePicker('From Date', rangeFrom, (d) {
                          if (d != null) setDialogState(() => rangeFrom = d);
                        }),
                        const SizedBox(height: 10),
                        _buildDatePicker('To Date', rangeTo, (d) {
                          if (d != null) setDialogState(() => rangeTo = d);
                        }),
                      ] else if (selectedPeriod == LedgerExportPeriod.monthly) ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: AppStandardDropdown<int>(
                                value: selectedMonth,
                                items: List.generate(12, (i) => i + 1),
                                labelText: 'Month',
                                hintText: 'Select Month',
                                enabled: !isExporting,
                                itemLabel: (m) => DailyLedgerExportService.monthNames[m - 1],
                                onChanged: isExporting
                                    ? null
                                    : (v) {
                                        if (v != null) setDialogState(() => selectedMonth = v);
                                      },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: AppStandardDropdown<int>(
                                value: selectedYear,
                                items: years,
                                labelText: 'Year',
                                hintText: 'Select Year',
                                enabled: !isExporting,
                                enableSearch: false,
                                itemLabel: (y) => '$y',
                                onChanged: isExporting
                                    ? null
                                    : (v) {
                                        if (v != null) setDialogState(() => selectedYear = v);
                                      },
                              ),
                            ),
                          ],
                        ),
                      ] else if (selectedPeriod == LedgerExportPeriod.quarterly) ...[
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: AppStandardDropdown<int>(
                                value: selectedQuarter,
                                items: List.generate(4, (i) => i + 1),
                                labelText: 'Quarter',
                                hintText: 'Select Quarter',
                                enabled: !isExporting,
                                enableSearch: false,
                                itemLabel: (q) => DailyLedgerExportService.quarterLabels[q - 1],
                                onChanged: isExporting
                                    ? null
                                    : (v) {
                                        if (v != null) setDialogState(() => selectedQuarter = v);
                                      },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: AppStandardDropdown<int>(
                                value: selectedYear,
                                items: years,
                                labelText: 'Year',
                                hintText: 'Select Year',
                                enabled: !isExporting,
                                enableSearch: false,
                                itemLabel: (y) => '$y',
                                onChanged: isExporting
                                    ? null
                                    : (v) {
                                        if (v != null) setDialogState(() => selectedYear = v);
                                      },
                              ),
                            ),
                          ],
                        ),
                      ] else if (selectedPeriod == LedgerExportPeriod.yearly) ...[
                        AppStandardDropdown<int>(
                          value: selectedYear,
                          items: years,
                          labelText: 'Year',
                          hintText: 'Select Year',
                          enabled: !isExporting,
                          enableSearch: false,
                          itemLabel: (y) => '$y',
                          onChanged: isExporting
                              ? null
                              : (v) {
                                  if (v != null) setDialogState(() => selectedYear = v);
                                },
                        ),
                      ],

                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: Text(
                          'Range: ${resolvedRange.displayLabel}',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.teal.shade900),
                        ),
                      ),

                      const SizedBox(height: 14),
                      const Text(
                        'Optional Filters',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                      ),
                      const SizedBox(height: 8),
                      _buildDropdown(
                        'Payment Account',
                        exportAccount ?? allAccountsLabel,
                        accountOptions,
                        (v) => setDialogState(
                          () => exportAccount = (v == null || v == allAccountsLabel) ? null : v,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildDropdown(
                        'Type',
                        exportTxnType ?? allTypesLabel,
                        typeOptions,
                        (v) => setDialogState(
                          () => exportTxnType = (v == null || v == allTypesLabel) ? null : v,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildDropdown(
                        'Module',
                        exportModule ?? allModulesLabel,
                        moduleOptions,
                        (v) => setDialogState(
                          () => exportModule = (v == null || v == allModulesLabel) ? null : v,
                        ),
                      ),

                      const SizedBox(height: 14),
                      const Text(
                        'Download Format',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.black87),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            avatar: Icon(
                              Icons.picture_as_pdf,
                              size: 16,
                              color: selectedFormat == LedgerExportFormat.pdf ? Colors.white : Colors.red.shade700,
                            ),
                            label: Text(
                              'PDF Report',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: selectedFormat == LedgerExportFormat.pdf ? Colors.white : Colors.black87,
                              ),
                            ),
                            selected: selectedFormat == LedgerExportFormat.pdf,
                            selectedColor: Colors.teal.shade700,
                            backgroundColor: Colors.grey.shade100,
                            onSelected: isExporting
                                ? null
                                : (_) => setDialogState(() => selectedFormat = LedgerExportFormat.pdf),
                          ),
                          ChoiceChip(
                            avatar: Icon(
                              Icons.table_chart_outlined,
                              size: 16,
                              color: selectedFormat == LedgerExportFormat.csv ? Colors.white : Colors.green.shade700,
                            ),
                            label: Text(
                              'CSV (Excel)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: selectedFormat == LedgerExportFormat.csv ? Colors.white : Colors.black87,
                              ),
                            ),
                            selected: selectedFormat == LedgerExportFormat.csv,
                            selectedColor: Colors.teal.shade700,
                            backgroundColor: Colors.grey.shade100,
                            onSelected: isExporting
                                ? null
                                : (_) => setDialogState(() => selectedFormat = LedgerExportFormat.csv),
                          ),
                        ],
                      ),

                      if (dialogError != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Text(dialogError!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isExporting ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  icon: isExporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(isExporting ? 'Generating...' : 'Download Report'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isExporting
                      ? null
                      : () async {
                          final api = Provider.of<ApiService>(context, listen: false);
                          setDialogState(() {
                            isExporting = true;
                            dialogError = null;
                          });
                          try {
                            final txns = await _txnService.getTransactions(
                              fromDate: resolvedRange.fromDate,
                              toDate: resolvedRange.toDate,
                              paymentAccount: exportAccount,
                              txnType: exportTxnType,
                              module: exportModule,
                            );

                            Map<String, dynamic> company = {};
                            try {
                              company = await api.getCompanyProfile() ?? {};
                            } catch (_) {}

                            final result = await DailyLedgerExportService().exportDailyLedger(
                              transactions: txns,
                              range: resolvedRange,
                              format: selectedFormat,
                              company: company,
                              filterAccount: exportAccount,
                              filterTxnType: exportTxnType,
                              filterModule: exportModule,
                            );

                            if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    kIsWeb
                                        ? 'Downloaded ${result.filename} (${result.recordCount} records)'
                                        : 'Saved ${result.filename} (${result.recordCount} records)',
                                  ),
                                  backgroundColor: Colors.teal.shade700,
                                  action: (!kIsWeb && result.path.isNotEmpty)
                                      ? SnackBarAction(
                                          label: 'Open',
                                          textColor: Colors.white,
                                          onPressed: () {
                                            PdfInvoiceService.openFile(result.path);
                                          },
                                        )
                                      : null,
                                ),
                              );
                            }
                          } catch (e) {
                            if (dialogCtx.mounted) {
                              setDialogState(() {
                                isExporting = false;
                                dialogError = 'Export failed: $e';
                              });
                            }
                          }
                        },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTransactionRow(Map<String, dynamic> txn, int index) {
    final date = txn['txn_date'] ?? '';
    String purpose = txn['description'] ?? '${txn['module']} - ${txn['category']}';
    
    Map<String, dynamic>? detailMap;
    final rawDetail = txn['detail']?.toString().trim() ?? '';
    if (rawDetail.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawDetail);
        if (decoded is Map) {
          detailMap = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    // Attempt to extract cleaner counterparty from party_name / description / detail
    String counterparty = txn['module'] != null ? '${txn['module']} Account' : 'Other Entity';
    final explicitPartyName = (txn['party_name'] ?? detailMap?['party_name'] ?? '').toString().trim();
    final detailEmpName = detailMap?['employee_name']?.toString().trim() ?? '';
    if (explicitPartyName.isNotEmpty) {
      counterparty = explicitPartyName;
    } else if (detailEmpName.isNotEmpty) {
      counterparty = detailEmpName;
    } else if (purpose.startsWith('Salary Payment - ')) {
      counterparty = purpose.replaceFirst('Salary Payment - ', '').split(' (').first.trim();
    } else if (purpose.startsWith('Payment & Advance - ')) {
      counterparty = purpose.replaceFirst('Payment & Advance - ', '').split(' (').first.trim();
    } else if (purpose.contains('Supplier:')) {
      counterparty = purpose.split('Supplier:').last.trim();
    } else if (purpose.contains('Client ID:')) {
      counterparty = 'Client ${purpose.split('Client ID:').last.trim()}';
    } else if (purpose.contains('Vehicle Maintenance -')) {
      counterparty = 'Vehicle ${purpose.split('Vehicle Maintenance -').last.trim()}';
    } else if (purpose.contains('Asset Maintenance -')) {
      counterparty = 'Asset ${purpose.split('Asset Maintenance -').last.trim()}';
    } else if (purpose.contains('Factory Machine Maintenance -')) {
      counterparty = 'Factory Machine ${purpose.split('Factory Machine Maintenance -').last.trim()}';
    } else if (purpose.contains('Asset Expense -')) {
      counterparty = 'Asset ${purpose.split('Asset Expense -').last.trim()}';
    } else {
      final empMatch = RegExp(r'Emp ID:\s*(\d+)').firstMatch(purpose);
      if (empMatch != null) {
        final empId = empMatch.group(1);
        if (_employeeNames.containsKey(empId)) {
          counterparty = _employeeNames[empId]!;
          purpose = purpose.replaceAll('Emp ID: $empId', counterparty);
        }
      }
    }

    final advDedAmt = _asDouble(detailMap?['advance_deduction']) ?? 0.0;
    final payBreakAmt = _asDouble(detailMap?['payment_amount']);
    final hasAdvanceBreakdown = advDedAmt > 0;
    
    final amount = _asDouble(txn['amount']) ?? 0.0;
    final isDebit = txn['txn_type'] == 'Debit';
    final account = txn['payment_account']?.toString() ?? 'Cash';
    final balanceAfter = _asDouble(txn['balance_after']);

    final sourceDef = TransactionSourceRegistry.resolveFromTransaction(txn);
    final isReversed = (txn['description']?.toString().contains('[REVERSED]') ?? false) || txn['source_section'] == 'REVERSAL';
    final status = isReversed ? 'REVERSED' : 'POSTED';
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: isReversed ? BorderSide(color: Colors.red.shade300, width: 1.5) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _showTransactionDetailsModal(txn),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row: Module Tag, Status Badge, Governance Badge, Type & Actions
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Module Chip
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: sourceDef.color.shade50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: sourceDef.color.shade200),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(sourceDef.icon, size: 14, color: sourceDef.color.shade800),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  sourceDef.displayName,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: sourceDef.color.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Status Badge
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isReversed ? Colors.red.shade100 : Colors.green.shade50,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            status,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isReversed ? Colors.red.shade900 : Colors.green.shade800,
                            ),
                          ),
                        ),
                        if (_isVerificationEnabled)
                          GovernanceStatusBadge(
                            state: _isTrue(txn['is_unlocked'])
                                ? RecordLockState.unlocked
                                : (_isTrue(txn['is_rejected'])
                                    ? RecordLockState.rejected
                                    : (_isTrue(txn['is_verified']) || _isTrue(txn['is_locked'])
                                        ? RecordLockState.verified
                                        : RecordLockState.unverified)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Debit/Credit Indicator
                      Text(
                        isDebit ? "DEBIT" : "CREDIT",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: isDebit ? Colors.red : Colors.green,
                        ),
                      ),
                      if ((txn['attachment_path'] ?? '').toString().trim().isNotEmpty)
                        IconButton(
                          icon: Icon(Icons.attach_file, size: 17, color: Colors.teal.shade700),
                          tooltip: 'Supporting Document Attached',
                          padding: const EdgeInsets.only(left: 4),
                          constraints: const BoxConstraints(),
                          onPressed: () => _showTransactionDetailsModal(txn),
                        ),
                      // Open Source Icon Button
                      IconButton(
                        icon: Icon(Icons.open_in_new, size: 18, color: sourceDef.color.shade700),
                        tooltip: 'View in ${sourceDef.displayName}',
                        padding: const EdgeInsets.only(left: 6),
                        constraints: const BoxConstraints(),
                        onPressed: () => TransactionSourceRegistry.navigateToSourceRecord(context, txn, onRefresh: _loadData),
                      ),
                      // One-by-one Verify & Reject Actions for Verifiers
                      if (_isVerificationEnabled &&
                          _canCurrentUserVerify &&
                          !_isTrue(txn['is_verified']) &&
                          !_isTrue(txn['is_locked']) &&
                          !_isTrue(txn['is_rejected'])) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.check_circle_outline, size: 18, color: Colors.indigo),
                          tooltip: 'Verify & Seal Transaction #${txn['id']}',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => _verifySingleTransaction(txn['id']),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.cancel_outlined, size: 18, color: Colors.red),
                          tooltip: 'Reject Transaction #${txn['id']}',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => _rejectSingleTransaction(txn['id']),
                        ),
                      ],
                      // Status-based Edit & Delete Action Handling (Rule A & Rule B)
                      if (_isTrue(txn['is_verified']) || _isTrue(txn['is_locked'])) ...[
                        if (companyProvider.hasPermission('ledger.vouchers', 'edit') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'update') ||
                            companyProvider.hasPermission('ledger', 'manage') ||
                            companyProvider.hasPermission('ledger.vouchers', 'reverse') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'delete') ||
                            companyProvider.hasPermission('ledger', 'delete')) ...[
                          const SizedBox(width: 4),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 18, color: Colors.blueGrey),
                            tooltip: 'Request Actions',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onSelected: (val) {
                              final recId = int.tryParse(txn['id']?.toString() ?? '') ?? 0;
                              if (val == 'request_edit') {
                                showRequestEditDeleteDialog(
                                  context: context,
                                  targetTable: 'transactions',
                                  targetRecordId: recId,
                                  requestType: 'EDIT',
                                  onSubmitted: _loadData,
                                );
                              } else if (val == 'request_delete') {
                                showRequestEditDeleteDialog(
                                  context: context,
                                  targetTable: 'transactions',
                                  targetRecordId: recId,
                                  requestType: 'DELETE',
                                  onSubmitted: _loadData,
                                );
                              }
                            },
                            itemBuilder: (ctx) {
                              final canEdit = companyProvider.hasPermission('ledger.vouchers', 'edit') ||
                                  companyProvider.hasPermission('ledger.daily_ledger', 'edit') ||
                                  companyProvider.hasPermission('ledger', 'edit') ||
                                  companyProvider.hasPermission('ledger', 'update') ||
                                  companyProvider.hasPermission('ledger', 'manage');
                              final canDelete = companyProvider.hasPermission('ledger.vouchers', 'reverse') ||
                                  companyProvider.hasPermission('ledger.daily_ledger', 'delete') ||
                                  companyProvider.hasPermission('ledger', 'delete') ||
                                  companyProvider.hasPermission('ledger', 'manage');
                              return [
                                if (canEdit)
                                  const PopupMenuItem(
                                    value: 'request_edit',
                                    child: Row(
                                      children: [
                                        Icon(Icons.edit_note, color: Colors.orange, size: 18),
                                        SizedBox(width: 8),
                                        Text('Request Edit'),
                                      ],
                                    ),
                                  ),
                                if (canDelete)
                                  const PopupMenuItem(
                                    value: 'request_delete',
                                    child: Row(
                                      children: [
                                        Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                        SizedBox(width: 8),
                                        Text('Request Delete'),
                                      ],
                                    ),
                                  ),
                              ];
                            },
                          ),
                        ],
                      ] else if (_isTrue(txn['is_rejected'])) ...[
                        // Rule B: Direct Edit and Direct Delete on rejected records without unlock request
                        if (companyProvider.hasPermission('ledger.vouchers', 'edit') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'update') ||
                            companyProvider.hasPermission('ledger', 'manage')) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.edit, size: 18, color: Colors.orange),
                            tooltip: 'Edit Rejected Transaction #${txn['id']}',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => _showEditTransactionDialog(txn),
                          ),
                        ],
                        if (companyProvider.hasPermission('ledger.vouchers', 'reverse') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'delete') ||
                            companyProvider.hasPermission('ledger', 'delete') ||
                            companyProvider.hasPermission('ledger', 'manage')) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                            tooltip: 'Delete Rejected Transaction #${txn['id']}',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => _deleteTransaction(txn['id']),
                          ),
                        ],
                      ] else ...[
                        // Draft / Pending Unverified: Direct Edit & Delete
                        if (companyProvider.hasPermission('ledger.vouchers', 'edit') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'edit') ||
                            companyProvider.hasPermission('ledger', 'update') ||
                            companyProvider.hasPermission('ledger', 'manage')) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.edit, size: 18, color: Colors.grey),
                            tooltip: sourceDef.moduleKey != 'GENERAL'
                                ? 'Edit in ${sourceDef.displayName}'
                                : 'Edit General Transaction',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => _showEditTransactionDialog(txn),
                          ),
                        ],
                        if (companyProvider.hasPermission('ledger.vouchers', 'reverse') ||
                            companyProvider.hasPermission('ledger.daily_ledger', 'delete') ||
                            companyProvider.hasPermission('ledger', 'delete') ||
                            companyProvider.hasPermission('ledger', 'manage')) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: Colors.grey),
                            tooltip: 'Delete Transaction',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => _deleteTransaction(txn['id'], txn),
                          ),
                        ],
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                hasAdvanceBreakdown
                    ? 'Date: ${FormatService.formatDate(date)} | Purpose: Payment & Advance'
                    : 'Date: ${FormatService.formatDate(date)} | $purpose',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const Divider(height: 16),
              // Sub Row: Account flow and Amount
              if (hasAdvanceBreakdown) ...[
                Builder(
                  builder: (context) {
                    final paidAmt = payBreakAmt ?? amount;
                    final totalAmt = paidAmt + advDedAmt;
                    final finalAmt = (totalAmt - advDedAmt).clamp(0.0, double.infinity);
                    final sym = FormatService.currencySymbol;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    account.toString(),
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    'Payment Account',
                                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6),
                              child: Text('|', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                            ),
                            Expanded(
                              flex: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    counterparty,
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontWeight: FontWeight.w500,
                                      fontSize: 13,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    'Employee Name',
                                    style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6),
                              child: Text('|', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                            ),
                            Expanded(
                              flex: 4,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: '$sym${totalAmt.toStringAsFixed(2)}',
                                          style: const TextStyle(
                                            color: Colors.black87,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const TextSpan(
                                          text: ' - ',
                                          style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold, fontSize: 13),
                                        ),
                                        TextSpan(
                                          text: '$sym${advDedAmt.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            color: Colors.orange.shade800,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const TextSpan(
                                          text: ' = ',
                                          style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold, fontSize: 13),
                                        ),
                                        TextSpan(
                                          text: '$sym${finalAmt.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            color: Colors.red.shade700,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                    textAlign: TextAlign.right,
                                  ),
                                  const SizedBox(height: 2),
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 6,
                                    children: [
                                      Text(
                                        'Total Amount - Advance = Amount',
                                        style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                                      ),
                                      if (balanceAfter != null)
                                        Text(
                                          'Bal: $sym${balanceAfter.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: Colors.grey.shade700,
                                            fontStyle: FontStyle.italic,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isDebit 
                          ? 'From $account to $counterparty'
                          : 'From $counterparty to $account',
                        style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w500, fontSize: 13),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (balanceAfter != null) ...[
                            Text(
                              'Bal: ${FormatService.currencySymbol}${balanceAfter.toStringAsFixed(2)}',
                              style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                            ),
                            const Text(' | ', style: TextStyle(color: Colors.grey)),
                          ],
                          Text(
                            isDebit ? '- ${FormatService.currencySymbol}${amount.toStringAsFixed(2)}' : '+ ${FormatService.currencySymbol}${amount.toStringAsFixed(2)}', 
                            style: TextStyle(
                              color: isDebit ? Colors.red.shade700 : Colors.green.shade700,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              RemarkDisplayWidget(remarks: txn['remarks'], dense: true),
              Builder(
                builder: (_) {
                  final splitSummary = PaymentSplitsHelper.formatSplitSummaryFromDetail(txn['detail']) ?? '';
                  if (splitSummary.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Splits: $splitSummary',
                      style: TextStyle(fontSize: 11, color: Colors.indigo.shade700, fontWeight: FontWeight.w500),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }


  void _showTransactionDetailsModal(Map<String, dynamic> txn) {
    final sourceDef = TransactionSourceRegistry.resolveFromTransaction(txn);
    final bool isAssetMaint = sourceDef.moduleKey == 'ASSET_MAINTENANCE';
    final int? maintId = txn['related_record_id'] as int? ?? (isAssetMaint ? txn['source_record_id'] as int? : null);
    final isDebit = txn['txn_type'] == 'Debit';
    final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
    final account = txn['payment_account']?.toString() ?? 'Cash';
    final balanceAfter = (txn['balance_after'] as num?)?.toDouble();
    final isReversed = (txn['description']?.toString().contains('[REVERSED]') ?? false) || txn['source_section'] == 'REVERSAL';
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: isAssetMaint ? 0.78 : 0.62,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollCtrl) {
            return SingleChildScrollView(
              controller: scrollCtrl,
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Header with Status & Type
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(sourceDef.icon, color: sourceDef.color.shade800, size: 22),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${sourceDef.displayName} Transaction',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: isReversed ? Colors.red.shade100 : Colors.green.shade50,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                isReversed ? 'REVERSED' : 'POSTED',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isReversed ? Colors.red.shade900 : Colors.green.shade800,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: isDebit ? Colors.red.shade50 : Colors.green.shade50,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: isDebit ? Colors.red.shade200 : Colors.green.shade200),
                              ),
                              child: Text(
                                isDebit ? 'DEBIT (-${FormatService.currencySymbol}${amount.toStringAsFixed(2)})' : 'CREDIT (+${FormatService.currencySymbol}${amount.toStringAsFixed(2)})',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isDebit ? Colors.red.shade700 : Colors.green.shade700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Divider(),
                  // Transaction Details List
                  _buildDetailRow('Transaction ID', '#${txn['id'] ?? '-'}'),
                  _buildDetailRow('Date', FormatService.formatDate(txn['txn_date'] ?? '-')),
                  _buildDetailRow('Payment Account', account),
                  if (balanceAfter != null)
                    _buildDetailRow('Balance After', '${FormatService.currencySymbol}${balanceAfter.toStringAsFixed(2)}'),
                  if (txn['payment_mode'] != null && txn['payment_mode'].toString().isNotEmpty)
                    _buildDetailRow('Payment Mode', txn['payment_mode'].toString())
                  else if (() {
                    try {
                      final rawDet = txn['detail']?.toString().trim() ?? '';
                      if (rawDet.startsWith('{')) {
                        final parsed = jsonDecode(rawDet);
                        if (parsed is Map && (parsed['payment_mode']?.toString().trim() ?? '').isNotEmpty) {
                          return true;
                        }
                      }
                    } catch (_) {}
                    return false;
                  }())
                    _buildDetailRow(
                      'Payment Mode',
                      (jsonDecode(txn['detail'].toString()) as Map)['payment_mode'].toString(),
                    )
                  else if (txn['reference'] != null && txn['reference'].toString().isNotEmpty)
                    _buildDetailRow('Payment Mode / Ref', txn['reference'].toString()),
                  _buildDetailRow('Module & Category', '${sourceDef.displayName} • ${txn['category'] ?? ''}'),
                  if (txn['source_record_id'] != null)
                    _buildDetailRow('Source Record ID', '#${txn['source_record_id']}'),
                  if (txn['source_section'] != null && txn['source_section'].toString().isNotEmpty)
                    _buildDetailRow('Source Section', txn['source_section'].toString()),
                  if (txn['detail'] != null && txn['detail'].toString().isNotEmpty) ...[
                    Builder(
                      builder: (_) {
                        final raw = txn['detail'].toString().trim();
                        final splitList = PaymentSplitsHelper.parseSplitsFromDetail(raw);
                        if (raw.startsWith('{')) {
                          try {
                            final d = jsonDecode(raw);
                            if (d is Map) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (d.containsKey('advance_deduction')) ...[
                                    if ((d['employee_name']?.toString() ?? '').isNotEmpty)
                                      _buildDetailRow('Employee Name', d['employee_name'].toString()),
                                    Builder(
                                      builder: (_) {
                                        final pAmt = _asDouble(d['payment_amount']) ?? 0.0;
                                        final aAmt = _asDouble(d['advance_deduction']) ?? 0.0;
                                        final totAmt = pAmt + aAmt;
                                        final netAmt = (totAmt - aAmt).clamp(0.0, double.infinity);
                                        if (aAmt > 0) {
                                          return Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              _buildDetailRow('Total Amount', '${FormatService.currencySymbol}${totAmt.toStringAsFixed(2)}'),
                                              _buildDetailRow('Advance', '${FormatService.currencySymbol}${aAmt.toStringAsFixed(2)}'),
                                              _buildDetailRow('Amount (Total - Advance)', '${FormatService.currencySymbol}${netAmt.toStringAsFixed(2)}'),
                                            ],
                                          );
                                        }
                                        return _buildDetailRow('Payment Amount', '${FormatService.currencySymbol}${pAmt.toStringAsFixed(2)}');
                                      },
                                    ),
                                  ],
                                  if (splitList.isNotEmpty) ...[
                                    _buildDetailRow('Payment Splits', '${splitList.length} account(s)'),
                                    for (final sp in splitList)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 8, bottom: 4),
                                        child: Text(
                                          '• ${sp['payment_account'] ?? 'Account'}${(sp['payment_mode']?.toString() ?? '').isNotEmpty ? ' (${sp['payment_mode']})' : ''}: ${FormatService.currencySymbol}${((sp['amount'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}${(sp['reference_no']?.toString() ?? '').isNotEmpty ? ' [Ref: ${sp['reference_no']}]' : ''}',
                                          style: TextStyle(fontSize: 12, color: Colors.indigo.shade800, fontWeight: FontWeight.w500),
                                        ),
                                      ),
                                  ],
                                ],
                              );
                            }
                          } catch (_) {}
                        }
                        if (splitList.isNotEmpty) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildDetailRow('Payment Splits', PaymentSplitsHelper.formatSplitSummaryFromDetail(raw) ?? ''),
                            ],
                          );
                        }
                        return _buildDetailRow('Detail', raw);
                      },
                    ),
                  ],
                  if (txn['description'] != null && txn['description'].toString().isNotEmpty)
                    _buildDetailRow('Description', txn['description'].toString()),
                  if ((txn['remarks'] ?? '').toString().trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: RemarkDisplayWidget(remarks: txn['remarks'], label: 'Remark'),
                    ),

                  const SizedBox(height: 16),

                  // Originating Module Context & Source Navigation Card
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: sourceDef.color.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: sourceDef.color.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(sourceDef.icon, color: sourceDef.color.shade800, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Originating Source: ${sourceDef.displayName}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: sourceDef.color.shade900,
                                ),
                              ),
                            ),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: const Icon(Icons.open_in_new, size: 14),
                              label: const Text('Open Source Record', style: TextStyle(fontSize: 11)),
                              onPressed: () {
                                Navigator.pop(ctx);
                                TransactionSourceRegistry.navigateToSourceRecord(
                                  context,
                                  txn,
                                  onRefresh: _loadData,
                                );
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          sourceDef.description,
                          style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                        ),
                        // Asset Maintenance specific live summary
                        if (isAssetMaint && maintId != null) ...[
                          const Divider(height: 16),
                          FutureBuilder<Map<String, dynamic>?>(
                            future: _assetMaintService.getMaintenanceDetail(maintId),
                            builder: (context, snapshot) {
                              if (snapshot.connectionState == ConnectionState.waiting) {
                                return const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()));
                              }
                              final detail = snapshot.data;
                              if (detail == null) {
                                return const Text('Linked maintenance record not found on server.', style: TextStyle(color: Colors.black54, fontSize: 12));
                              }
                              final totalCost = (detail['total_cost'] as num?)?.toDouble() ?? 0.0;
                              final totalPaid = (detail['total_paid'] as num?)?.toDouble() ?? 0.0;
                              final totalOutstanding = (detail['total_outstanding'] as num?)?.toDouble() ?? 0.0;
                              final particulars = (detail['particulars'] as List<dynamic>?) ?? [];

                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Asset: ${detail['asset_name'] ?? 'Asset'} (${detail['asset_code'] ?? ''})',
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  Text(
                                    'Type: ${detail['maintenance_type'] ?? 'Periodic'} • Priority: ${detail['priority'] ?? 'Medium'} • Status: ${detail['status'] ?? 'Scheduled'}',
                                    style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text('Total Cost: ${FormatService.currencySymbol}${totalCost.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                      Text('Paid: ${FormatService.currencySymbol}${totalPaid.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.green.shade700)),
                                      Text('Outstanding: ${FormatService.currencySymbol}${totalOutstanding.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: totalOutstanding > 0 ? Colors.red.shade700 : Colors.teal.shade700)),
                                    ],
                                  ),
                                  if (particulars.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text('Items & Particulars (${particulars.length}):', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                    const SizedBox(height: 4),
                                    ...particulars.map((p) {
                                      final pDesc = p['item_description'] ?? '';
                                      final pAmt = (p['amount'] as num?)?.toDouble() ?? 0.0;
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 2),
                                        child: Row(
                                          children: [
                                            const Icon(Icons.fiber_manual_record, size: 8, color: Colors.teal),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                pDesc,
                                                style: const TextStyle(fontSize: 12),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            Text('${FormatService.currencySymbol}${pAmt.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  if ((txn['attachment_path'] ?? '').toString().trim().isNotEmpty) ...[
                    Builder(
                      builder: (attCtx) {
                        final rawAttPath = txn['attachment_path'].toString().trim();
                        final attName = p.basename(rawAttPath.split('?').first);
                        final isImg = DocumentCaptureHelper.isImageFile(attName);
                        return Container(
                          key: const Key('ledger_detail_attachment_box'),
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.teal.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isImg ? Icons.image_outlined : Icons.picture_as_pdf,
                                    size: 20,
                                    color: Colors.teal.shade700,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Supporting Document',
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                                        ),
                                        Text(
                                          attName,
                                          style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    key: const Key('ledger_detail_view_attachment_btn'),
                                    icon: const Icon(Icons.visibility_outlined, size: 16),
                                    label: const Text('View Document'),
                                    onPressed: () async {
                                      try {
                                        final bytes = await ApiService().downloadMediaBytes(rawAttPath);
                                        if (attCtx.mounted) {
                                          await DocumentCaptureHelper.viewDocumentBytes(
                                            attCtx,
                                            bytes: bytes,
                                            fileName: attName,
                                            mimeType: DocumentCaptureHelper.inferMimeType(attName),
                                          );
                                        }
                                      } catch (e) {
                                        if (attCtx.mounted) {
                                          ScaffoldMessenger.of(attCtx).showSnackBar(
                                            SnackBar(content: Text('Unable to view document: $e'), backgroundColor: Colors.red),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                  FilledButton.tonalIcon(
                                    key: const Key('ledger_detail_download_attachment_btn'),
                                    icon: const Icon(Icons.download_outlined, size: 16),
                                    label: const Text('Download'),
                                    onPressed: () async {
                                      try {
                                        final bytes = await ApiService().downloadMediaBytes(rawAttPath);
                                        if (attCtx.mounted) {
                                          await DocumentCaptureHelper.saveDocumentBytes(
                                            attCtx,
                                            bytes: bytes,
                                            fileName: attName,
                                            mimeType: DocumentCaptureHelper.inferMimeType(attName),
                                          );
                                        }
                                      } catch (e) {
                                        if (attCtx.mounted) {
                                          ScaffoldMessenger.of(attCtx).showSnackBar(
                                            SnackBar(content: Text('Unable to download document: $e'), backgroundColor: Colors.red),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],

                  // Bidirectional Accounts & Reversal Actions Row
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      // Direction D: Daily Ledger -> Accounts
                      OutlinedButton.icon(
                        icon: const Icon(Icons.filter_alt, size: 16),
                        label: Text('Filter by $account'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() => _filterAccount = account);
                          _loadData();
                        },
                      ),
                      if (sourceDef.moduleKey == 'GENERAL' &&
                          !isReversed &&
                          !_isTrue(txn['is_verified']) &&
                          !_isTrue(txn['is_locked']) &&
                          (companyProvider.isSuperAdmin ||
                              companyProvider.hasPermission('ledger.vouchers', 'edit') ||
                              companyProvider.hasPermission('ledger.daily_ledger', 'edit') ||
                              companyProvider.hasPermission('ledger', 'edit') ||
                              companyProvider.hasPermission('ledger', 'update') ||
                              companyProvider.hasPermission('ledger', 'manage')))
                        OutlinedButton.icon(
                          key: const Key('ledger_detail_edit_general_btn'),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Edit Entry & Document'),
                          onPressed: () async {
                            Navigator.pop(ctx);
                            final changed = await Navigator.push<bool>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => GeneralTransactionScreen(initialTransaction: txn),
                              ),
                            );
                            if (changed == true) _loadData();
                          },
                        ),
                      // Reversal workflow for ledger administrators
                      if (!isReversed &&
                          (companyProvider.hasPermission('ledger', 'manage') ||
                           companyProvider.hasPermission('ledger', 'update') ||
                           companyProvider.isSuperAdmin))
                        TextButton.icon(
                          icon: const Icon(Icons.undo, size: 16, color: Colors.red),
                          label: const Text('Reverse Transaction', style: TextStyle(color: Colors.red)),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _promptReversal(txn);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(color: Colors.black54, fontSize: 13, fontWeight: FontWeight.w500)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Colors.black87)),
          ),
        ],
      ),
    );
  }


  Widget _buildDatePicker(String label, DateTime? selectedDate, Function(DateTime) onSelect) {
    return InkWell(
      onTap: () async {
        final d = await showDatePicker(
          context: context,
          initialDate: selectedDate ?? DateTime.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
        );
        if (d != null) onSelect(d);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        margin: const EdgeInsets.only(right: 8),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(selectedDate == null ? label : FormatService.formatDate(selectedDate)),
            const SizedBox(width: 8),
            const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
          ],
        ),
      ),
    );
  }


  Widget _buildDropdown(String label, String? value, List<String> items, Function(String?) onChanged) {
    final validValue = (value != null && items.contains(value)) ? value : null;
    return AppStandardDropdown<String>(
      value: validValue,
      items: items,
      labelText: label,
      hintText: 'Select $label',
      onChanged: (v) => onChanged(v),
    );
  }


  Widget _buildTotalBox(String label, double amount, Color color) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
        const SizedBox(height: 4),
        Text('${FormatService.currencySymbol}${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _buildFinancialReportsTab() {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    
    final totalIncome = _reportData['total_income'] ?? 0.0;
    final totalExpense = _reportData['total_expense'] ?? 0.0;
    final netBalance = _reportData['net_balance'] ?? 0.0;
    
    final incomeByModule = (_reportData['income_by_module'] as Map<String, double>?) ?? {};
    final expenseByModule = (_reportData['expense_by_module'] as Map<String, double>?) ?? {};

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Financial Summary & Module Breakdown',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download Report'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal.shade700,
                  foregroundColor: Colors.white,
                ),
                onPressed: _showDownloadReportDialog,
              ),
            ],
          ),
          const SizedBox(height: 12),
          // KPI Summary
          Row(
            children: [
              Expanded(child: _buildReportCard('Total Income', totalIncome, Colors.green)),
              const SizedBox(width: 16),
              Expanded(child: _buildReportCard('Total Expense', totalExpense, Colors.red)),
            ],
          ),
          const SizedBox(height: 24),
          
          // Details Row (responsive stacking prevents narrow-screen overflow)
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 560) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildModuleBreakdownCard('Income by Module', incomeByModule, Colors.green.shade50),
                    const SizedBox(height: 16),
                    _buildModuleBreakdownCard('Expense by Module', expenseByModule, Colors.red.shade50),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _buildModuleBreakdownCard('Income by Module', incomeByModule, Colors.green.shade50),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildModuleBreakdownCard('Expense by Module', expenseByModule, Colors.red.shade50),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }


  Widget _buildReportCard(String title, double amount, Color color) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.grey)),
            const SizedBox(height: 12),
            Text('${FormatService.currencySymbol}${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }


  Widget _buildModuleBreakdownCard(String title, Map<String, double> data, Color bgColor) {
    if (data.isEmpty) {
      return Card(
        color: bgColor,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              const Text('No data for selected period.', style: TextStyle(color: Colors.grey)),
            ],
          ),
        ),
      );
    }
    
    return Card(
      color: bgColor,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ...data.entries.map((e) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(e.key, style: const TextStyle(fontSize: 15), overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  Text('${FormatService.currencySymbol}${e.value.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                ],
              ),
            )),
          ],
        ),
      ),
    );
  }

}

// Minimal Transaction Dialog for direct Ledger entries
class TransactionDialog extends StatefulWidget {
  final List<String> paymentAccounts;
  final List<Map<String, dynamic>>? accountsList;
  final Map<String, dynamic>? editTxn;
  final List<Map<String, dynamic>>? allTransactions;
  final int? periodId;
  final TransactionService? txnService;
  final ApiService? apiService;
  const TransactionDialog({
    super.key,
    required this.paymentAccounts,
    this.accountsList,
    this.editTxn,
    this.allTransactions,
    this.periodId,
    this.txnService,
    this.apiService,
  });

  @override
  State<TransactionDialog> createState() => _TransactionDialogState();
}

class _TransactionDialogState extends State<TransactionDialog> {
  final _coordinator = FormValidationCoordinator();
  bool _isSaving = false;
  DateTime _date = DateTime.now();
  String _type = 'Debit';
  String _module = 'General';
  String? _account;
  int? _selectedAccountId;
  double _balanceBeforeTransaction = 0.0;
  String _selectedAccountType = 'Cash';
  double _projectedBalance = 0.0;
  bool _paidEditedManually = false;
  bool _isProgrammaticPaidSync = false;
  int _balanceLookupGen = 0;
  String? _category;
  String _selectedPaymentMode = 'Cash';
  List<String> _paymentModes = [
    'Cash',
    'UPI',
    'Bank Transfer',
    'NEFT',
    'RTGS',
    'IMPS',
    'Cheque',
    'Debit Card',
    'Credit Card',
    'Other'
  ];
  
  final _amountCtrl = TextEditingController();
  final _paidAmountCtrl = TextEditingController();
  final _foodHeadcountCtrl = TextEditingController(text: '1');
  final _foodRateCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();
  
  // Dynamic relation lists
  List<dynamic> _employees = [];
  List<dynamic> _vendors = [];
  List<dynamic> _clients = [];
  List<dynamic> _otherParties = [];
  List<dynamic> _vehicles = [];
  List<dynamic> _assets = [];
  List<dynamic> _products = [];
  List<Map<String, dynamic>> _accounts = [];
  List<String> _generalExpenseCategories = [];
  List<String> _generalIncomeCategories = [];

  // Optional party link for General Transactions
  String _partyType = 'none'; // none | employee | vendor | client | other_party
  int? _partyId;
  String? _partyName;
  
  // Selected relational IDs
  int? _selectedEmployeeId;
  int? _selectedVendorId;
  int? _selectedClientId;
  int? _selectedVehicleId;
  int? _selectedAssetId;
  int? _selectedProductId;
  
  final _qtyCtrl = TextEditingController();

  bool _isMultiSplitGroup = false;
  int? _multiSplitSourceRecordId;
  final List<PaymentSplitEntry> _multiSplitEntries = [];

  late final ApiService _apiService = widget.apiService ?? ApiService();
  late final TransactionService _txnService = widget.txnService ?? TransactionService();

  bool get _isWorkerFood => _category == 'Worker Food / Tea / Snacks';

  void _updateFoodTotal() {
    if (_isWorkerFood) {
      final headcount = int.tryParse(_foodHeadcountCtrl.text.trim()) ?? 0;
      final rate = double.tryParse(_foodRateCtrl.text.trim()) ?? 0.0;
      final total = headcount > 0 && rate >= 0 ? (headcount * rate) : 0.0;
      if (total > 0 || headcount > 0) {
        _isProgrammaticPaidSync = true;
        _amountCtrl.text = total.toStringAsFixed(2);
        _paidAmountCtrl.text = total.toStringAsFixed(2);
        _isProgrammaticPaidSync = false;
      }
    }
  }

  void _onAmountChanged() {
    if (!_isWorkerFood && !_paidEditedManually) {
      _isProgrammaticPaidSync = true;
      _paidAmountCtrl.text = _amountCtrl.text;
      _isProgrammaticPaidSync = false;
    }
    _updateProjectedBalance();
  }

  void _onPaidAmountChanged() {
    if (!_isProgrammaticPaidSync) {
      final amtTxt = _amountCtrl.text.trim();
      final paidTxt = _paidAmountCtrl.text.trim();
      _paidEditedManually = paidTxt.isNotEmpty && paidTxt != amtTxt;
    }
    _updateProjectedBalance();
  }

  @override
  void initState() {
    super.initState();
    _amountCtrl.addListener(_onAmountChanged);
    _paidAmountCtrl.addListener(_onPaidAmountChanged);
    _foodHeadcountCtrl.addListener(_updateFoodTotal);
    _foodRateCtrl.addListener(_updateFoodTotal);

    if (widget.editTxn != null) {
      final txn = widget.editTxn!;
      if (txn['txn_date'] != null) {
        try {
          _date = DateTime.parse(txn['txn_date']);
        } catch (_) {}
      }
      _type = txn['txn_type'] ?? 'Debit';
      if (_type != 'Debit' && _type != 'Credit') _type = 'Debit';
      _module = txn['module']?.toString().trim().isNotEmpty == true ? txn['module'].toString().trim() : 'General';
      _category = txn['category']?.toString().trim().isNotEmpty == true ? txn['category'].toString().trim() : (_moduleCategories[_module]?.first ?? 'Other');
      _isProgrammaticPaidSync = true;
      _amountCtrl.text = txn['amount']?.toString() ?? '';
      _paidAmountCtrl.text = txn['paid_amount']?.toString() ?? txn['amount']?.toString() ?? '';
      _isProgrammaticPaidSync = false;
      _paidEditedManually = _paidAmountCtrl.text.trim() != _amountCtrl.text.trim();
      _descCtrl.text = txn['description'] ?? '';
      _remarksCtrl.text = txn['remarks']?.toString() ?? '';

      // Preserve payment mode from transaction or reference
      final mode = txn['payment_mode']?.toString() ?? txn['payment_method']?.toString();
      if (mode != null && mode.isNotEmpty) {
        _selectedPaymentMode = mode;
      } else if (txn['reference'] != null && txn['reference'].toString().isNotEmpty) {
        final refStr = txn['reference'].toString();
        for (final m in _paymentModes) {
          if (refStr.toLowerCase().contains(m.toLowerCase())) {
            _selectedPaymentMode = m;
            break;
          }
        }
      }
      if (!_paymentModes.contains(_selectedPaymentMode)) {
        _paymentModes.insert(0, _selectedPaymentMode);
      }
      final srcMod = (txn['source_module'] ?? '').toString().toUpperCase();
      final srcId = int.tryParse(txn['source_record_id']?.toString() ?? '');
      String? initPartyType = txn['party_type']?.toString().trim();
      int? initPartyId = int.tryParse(txn['party_id']?.toString() ?? '');
      String? initPartyName = txn['party_name']?.toString().trim();
      if ((initPartyType == null || initPartyType.isEmpty) && txn['detail'] != null) {
        try {
          final parsed = jsonDecode(txn['detail'].toString());
          if (parsed is Map) {
            initPartyType = parsed['party_type']?.toString().trim();
            initPartyId ??= int.tryParse(parsed['party_id']?.toString() ?? '');
            initPartyName ??= parsed['party_name']?.toString().trim();
          }
        } catch (_) {}
      }
      if (initPartyType != null && initPartyType.isNotEmpty && initPartyType != 'none') {
        _partyType = initPartyType;
        _partyId = initPartyId;
        _partyName = initPartyName;
      }
      final parsedSplits = PaymentSplitsHelper.parseSplitsFromDetail(txn['detail']?.toString());
      if (srcMod == 'GENERAL' && srcId != null) {
        _multiSplitSourceRecordId = srcId;
        if (parsedSplits.length > 1 || (txn['offline_id']?.toString().contains('_SPLIT_') ?? false)) {
          _isMultiSplitGroup = true;
          _loadMultiSplitGroup(srcId);
        }
      }
    }

    _loadRelations();
    _initAccounts();
    _loadPaymentModes();
  }

  Future<void> _loadMultiSplitGroup(int sourceRecordId) async {
    try {
      final grp = await _apiService.getMultiSplitLedgerTransaction(sourceRecordId, sourceModule: 'GENERAL');
      if (grp == null || !mounted) return;
      final splitsRaw = (grp['payment_splits'] as List?) ?? [];
      if (splitsRaw.isEmpty) return;
      setState(() {
        _multiSplitEntries.clear();
        for (final sp in splitsRaw) {
          if (sp is! Map) continue;
          final spAmt = (sp['amount'] as num?)?.toDouble() ?? 0.0;
          _multiSplitEntries.add(
            PaymentSplitEntry(
              paymentAccountId: int.tryParse(sp['payment_account_id']?.toString() ?? sp['account_id']?.toString() ?? ''),
              paymentAccountName: (sp['payment_account'] ?? sp['account_name'])?.toString(),
              initialAmount: spAmt > 0 ? spAmt.toStringAsFixed(2) : '',
              paymentMode: (sp['payment_mode'] ?? 'Cash').toString(),
              initialReference: (sp['reference_no'] ?? '').toString(),
            ),
          );
        }
        final totalAmt = (grp['total_amount'] as num?)?.toDouble() ?? PaymentSplitsHelper.totalAmount(_multiSplitEntries);
        _amountCtrl.text = totalAmt.toStringAsFixed(2);
        _paidAmountCtrl.text = totalAmt.toStringAsFixed(2);
        final gpType = grp['party_type']?.toString().trim();
        final gpId = int.tryParse(grp['party_id']?.toString() ?? '');
        if (gpType != null && gpType.isNotEmpty && gpType != 'none') {
          _partyType = gpType;
          _partyId = gpId;
          _partyName = grp['party_name']?.toString();
        }
      });
    } catch (e) {
      debugPrint('Error loading multi-split transaction group #$sourceRecordId: $e');
    }
  }

  void _toggleMultiSplitMode() {
    setState(() {
      if (_isMultiSplitGroup) {
        _isMultiSplitGroup = false;
        return;
      }
      _isMultiSplitGroup = true;
      if (_multiSplitEntries.isEmpty) {
        final curAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
        _multiSplitEntries.add(
          PaymentSplitEntry(
            paymentAccountId: _selectedAccountId,
            paymentAccountName: _account,
            initialAmount: curAmt > 0 ? curAmt.toStringAsFixed(2) : '',
            paymentMode: _selectedPaymentMode,
          ),
        );
      }
    });
  }

  Future<void> _handleSaveOrMultiSplit() async {
    if (!_isMultiSplitGroup) {
      _save();
      return;
    }
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;
    final enteredTotal = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final splitErr = PaymentSplitsHelper.validate(
      _multiSplitEntries,
      expectedTotal: enteredTotal > 0 ? enteredTotal : null,
      requireAtLeastOnePositive: true,
    );
    if (splitErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(splitErr), backgroundColor: Colors.red),
      );
      return;
    }
    final company = Provider.of<CompanyProvider>(context, listen: false);
    if (widget.editTxn != null) {
      if (company.isReadOnly || (!company.isSuperAdmin &&
          !company.hasPermission('ledger.vouchers', 'edit') &&
          !company.hasPermission('ledger.daily_ledger', 'edit'))) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Access Denied: Missing ledger edit permission.')),
        );
        return;
      }
    } else if (company.isReadOnly || (!company.isSuperAdmin && !company.hasPermission('ledger.vouchers', 'create'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: Missing ledger.vouchers.create permission.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_date);
      final payload = <String, dynamic>{
        'txn_date': dateStr,
        'txn_type': _type,
        'module': _module,
        'category': _category ?? 'General',
        'description': _descCtrl.text.trim(),
        'remarks': _remarksCtrl.text.trim(),
        'party_type': _partyType,
        if (_partyType != 'none' && _partyId != null) ...{
          'party_id': _partyId,
          'party_name': _partyName,
        },
        'payment_splits': PaymentSplitsHelper.toPayloadList(_multiSplitEntries),
      };
      if (widget.editTxn != null && _multiSplitSourceRecordId != null) {
        await _apiService.updateMultiSplitLedgerTransaction(_multiSplitSourceRecordId!, payload);
      } else {
        await _apiService.createMultiSplitLedgerTransaction(payload);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving split transaction: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _amountCtrl.removeListener(_onAmountChanged);
    _paidAmountCtrl.removeListener(_onPaidAmountChanged);
    _foodHeadcountCtrl.removeListener(_updateFoodTotal);
    _foodRateCtrl.removeListener(_updateFoodTotal);
    _amountCtrl.dispose();
    _paidAmountCtrl.dispose();
    _foodHeadcountCtrl.dispose();
    _foodRateCtrl.dispose();
    _descCtrl.dispose();
    _remarksCtrl.dispose();
    _qtyCtrl.dispose();
    for (final s in _multiSplitEntries) {
      s.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPaymentModes() async {
    try {
      final modes = await _apiService.getActivePaymentModes();
      if (modes.isNotEmpty && mounted) {
        final seen = <String>{};
        final deduped = <String>[];
        for (final m in modes) {
          final clean = m.trim();
          if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
            deduped.add(clean);
          }
        }
        if (deduped.isNotEmpty) {
          setState(() {
            _paymentModes = deduped;
            if (!_paymentModes.any((m) => m.toLowerCase() == _selectedPaymentMode.toLowerCase())) {
              _paymentModes.insert(0, _selectedPaymentMode);
            }
          });
        }
      }
    } catch (e) {
      debugPrint('Error loading payment modes: $e');
    }
  }

  double _seedInitialBalanceBefore(Map<String, dynamic>? acc) {
    final currentBal = (acc?['current_balance'] as num?)?.toDouble() ?? 0.0;
    if (widget.editTxn == null) return currentBal;
    final txn = widget.editTxn!;
    final oldBalBefore = (txn['balance_before'] as num?)?.toDouble() ??
        double.tryParse('${txn['balance_before'] ?? ''}');
    final oldAccId = txn['account_id'] is num
        ? (txn['account_id'] as num).toInt()
        : int.tryParse('${txn['account_id'] ?? ''}');
    final oldAccName = txn['payment_account']?.toString().trim().toLowerCase();
    final isOriginalAccount =
        (oldAccId != null && oldAccId == _selectedAccountId) ||
        (oldAccName != null && oldAccName == (_account ?? '').trim().toLowerCase());
    if (oldBalBefore != null && isOriginalAccount) {
      return oldBalBefore;
    }
    final oldBalAfter = (txn['balance_after'] as num?)?.toDouble() ??
        double.tryParse('${txn['balance_after'] ?? ''}');
    final oldAmount = (txn['amount'] as num?)?.toDouble() ??
        (double.tryParse('${txn['amount'] ?? 0}') ?? 0.0);
    final oldType = (txn['txn_type'] ?? 'Debit').toString().trim().toLowerCase();
    final oldSigned = oldType == 'credit' ? oldAmount : -oldAmount;
    if (oldBalAfter != null && isOriginalAccount) {
      return double.parse((oldBalAfter - oldSigned).toStringAsFixed(2));
    }
    final openingBal = (acc?['opening_balance'] as num?)?.toDouble() ??
        (double.tryParse('${acc?['opening_balance'] ?? ''}') ?? 0.0);
    return openingBal;
  }

  Future<void> _refreshBalanceBeforeTransaction() async {
    final accName = (_account ?? '').trim();
    if (accName.isEmpty) return;
    final gen = ++_balanceLookupGen;
    final dateStr = DateFormat('yyyy-MM-dd').format(_date);
    final editId = widget.editTxn?['id'] is num
        ? (widget.editTxn!['id'] as num).toInt()
        : int.tryParse('${widget.editTxn?['id'] ?? ''}');

    double? resolvedBefore;
    final apiResp = await _apiService.getLedgerBalanceBefore(
      accountId: _selectedAccountId,
      accountName: accName,
      txnDate: dateStr,
      excludeTxnId: editId,
      periodId: widget.periodId,
    );
    if (apiResp != null && apiResp['balance_before'] != null) {
      resolvedBefore = (apiResp['balance_before'] as num?)?.toDouble() ??
          double.tryParse('${apiResp['balance_before']}');
    }

    if (resolvedBefore == null) {
      try {
        resolvedBefore = await _txnService.calculateBalanceBeforeTransaction(
          accountId: _selectedAccountId,
          accountName: accName,
          txnDate: dateStr,
          excludeTxnId: editId,
          excludeCreatedAt: widget.editTxn?['created_at']?.toString(),
          cachedAccounts: _accounts,
          cachedTransactions: widget.allTransactions,
        );
      } catch (_) {}
    }

    if (!mounted || gen != _balanceLookupGen || resolvedBefore == null) return;
    _balanceBeforeTransaction = resolvedBefore;
    _updateProjectedBalance();
  }

  Future<void> _initAccounts() async {
    List<Map<String, dynamic>> rawList = [];
    if (widget.accountsList != null && widget.accountsList!.isNotEmpty) {
      rawList = List<Map<String, dynamic>>.from(widget.accountsList!);
    } else {
      rawList = await _txnService.getAccountsWithBalances();
    }
    final seenIds = <int>{};
    final list = <Map<String, dynamic>>[];
    for (final a in rawList) {
      final pid = a['id'] is int ? a['id'] as int : int.tryParse(a['id']?.toString() ?? '');
      if (pid != null && seenIds.add(pid)) {
        final copy = Map<String, dynamic>.from(a);
        copy['id'] = pid;
        list.add(copy);
      }
    }
    if (!mounted) return;
    setState(() {
      _accounts = list;
    });

    Map<String, dynamic>? selected;
    if (widget.editTxn != null) {
      final txn = widget.editTxn!;
      final editAccId = txn['account_id'] as int?;
      final editAccName = txn['payment_account']?.toString();
      if (editAccId != null) {
        for (var a in _accounts) {
          if (a['id'] == editAccId) {
            selected = a;
            break;
          }
        }
      }
      if (selected == null && editAccName != null) {
        for (var a in _accounts) {
          if ((a['name']?.toString() ?? '').trim().toLowerCase() == editAccName.trim().toLowerCase()) {
            selected = a;
            break;
          }
        }
      }
    }
    selected ??= _accounts.isNotEmpty ? _accounts.first : null;
    if (selected != null) {
      _selectedAccountId = selected['id'] as int;
      _account = selected['name']?.toString();
      _selectedAccountType = selected['type']?.toString() ?? 'Cash';
      _balanceBeforeTransaction = _seedInitialBalanceBefore(selected);
    }
    _updateProjectedBalance();
    await _refreshBalanceBeforeTransaction();
  }

  void _updateProjectedBalance() {
    final enteredTotal = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final enteredPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? enteredTotal;
    // `_balanceBeforeTransaction` already represents the account balance immediately
    // BEFORE the selected transaction (excluding any old effect of `widget.editTxn`),
    // so Projected Balance = Balance Before Transaction + Edited Transaction Effect.
    if (_type == 'Debit') {
      _projectedBalance = double.parse((_balanceBeforeTransaction - enteredPaid).toStringAsFixed(2));
    } else {
      _projectedBalance = double.parse((_balanceBeforeTransaction + enteredPaid).toStringAsFixed(2));
    }

    if (mounted) setState(() {});
  }

  Future<void> _loadRelations() async {
    try {
      final results = await Future.wait<dynamic>([
        _apiService.getEmployees().catchError((_) => <dynamic>[]),
        _apiService.getVendors().catchError((_) => <dynamic>[]),
        _apiService.getClients().catchError((_) => <dynamic>[]),
        _apiService.getOtherParties().catchError((_) => <Map<String, dynamic>>[]),
        _apiService.getVehicles().catchError((_) => <dynamic>[]),
        _apiService.getFactoryAssets().catchError((_) => <dynamic>[]),
        _apiService.getProducts().catchError((_) => <dynamic>[]),
        _apiService
            .getAppConfigurations(category: 'General Expense Category', status: 'Active')
            .catchError((_) => <Map<String, dynamic>>[]),
        _apiService
            .getAppConfigurations(category: 'General Income Category', status: 'Active')
            .catchError((_) => <Map<String, dynamic>>[]),
      ]);
      final emps = results[0] as List<dynamic>;
      final vends = results[1] as List<dynamic>;
      final clnts = results[2] as List<dynamic>;
      final others = results[3] as List<dynamic>;
      final vehs = results[4] as List<dynamic>;
      final asts = results[5] as List<dynamic>;
      final prods = results[6] as List<dynamic>;
      final expCfg = results[7] as List<dynamic>;
      final incCfg = results[8] as List<dynamic>;
      final genExp = expCfg
          .map((e) => (e['name'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toSet()
          .toList();
      final genInc = incCfg
          .map((e) => (e['name'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toSet()
          .toList();
      if (mounted) {
        setState(() {
          _employees = emps;
          _vendors = vends;
          _clients = clnts;
          _otherParties = others;
          _vehicles = vehs;
          _assets = asts;
          _products = prods;
          _generalExpenseCategories = genExp;
          _generalIncomeCategories = genInc;
        });
      }
    } catch (e) {
      debugPrint('Error loading relations: $e');
    }
  }

  final Map<String, List<String>> _moduleCategories = {
    'General': ['Office Expense', 'Travel', 'Worker Food / Tea / Snacks', 'Miscellaneous', 'Other'],
    'Purchase': ['Raw Material', 'Product', 'Spare', 'Other'],
    'Sales': ['Product Sales', 'Service Income', 'Other'],
    'HR & Payroll': ['Salary', 'Advance', 'Other'],
    'Vehicle': ['Maintenance', 'Fuel', 'Insurance', 'Tax', 'Other'],
    'Factory Machine': ['Maintenance', 'Repair', 'Service', 'Worker Food / Tea / Snacks', 'Other'],
    'Asset': ['Asset Maintenance', 'Maintenance', 'Repair', 'Periodic Service', 'Asset Purchase', 'Advance Payment', 'Final Settlement', 'Worker Food / Tea / Snacks', 'Refund', 'Other'],
  };

  void _save() async {
    if (_isSaving) return;
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;
    if (_selectedAccountId == null && (_account == null || _account!.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select a payment account')));
      return;
    }
    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a valid amount greater than 0')));
      return;
    }

    final paidAmount = double.tryParse(_paidAmountCtrl.text.trim()) ?? amount;
    if (paidAmount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Paid amount cannot be negative')));
      return;
    }
    if (paidAmount > amount) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Paid amount cannot exceed total amount')));
      return;
    }
    
    final dateStr = DateFormat('yyyy-MM-dd').format(_date);
    if (_module == 'General' && _partyType != 'none' && _partyId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select the target party for this General Transaction.')),
      );
      return;
    }
    setState(() => _isSaving = true);
    
    try {
      if (widget.editTxn != null) {
        final srcMod = (widget.editTxn!['source_module'] ?? '').toString().toUpperCase();
        if (_module == 'General' && srcMod == 'GENERAL' && _multiSplitSourceRecordId != null) {
          await _apiService.updateMultiSplitLedgerTransaction(_multiSplitSourceRecordId!, {
            'txn_date': dateStr,
            'txn_type': _type,
            'module': 'General',
            'category': _category ?? 'General',
            'description': _descCtrl.text.trim(),
            'remarks': _remarksCtrl.text.trim(),
            'party_type': _partyType,
            if (_partyType != 'none' && _partyId != null) ...{
              'party_id': _partyId,
              'party_name': _partyName,
            },
            'payment_splits': [
              {
                if (_selectedAccountId != null) 'payment_account_id': _selectedAccountId,
                'payment_account': _account ?? 'Cash',
                'amount': paidAmount,
                'payment_mode': _selectedPaymentMode,
              },
            ],
          });
          if (mounted) Navigator.pop(context, true);
          return;
        }
        String ref = widget.editTxn!['reference']?.toString() ?? '';
        if (ref.isEmpty || ref == 'Cash' || ref == 'UPI' || ref == 'Bank Transfer' || ref == 'Cheque') {
          ref = _selectedPaymentMode;
        }
        await _txnService.saveTransaction(
          id: widget.editTxn!['id'] as int?,
          accountId: _selectedAccountId,
          offlineId: widget.editTxn!['offline_id']?.toString(),
          txnDate: dateStr,
          txnType: _type,
          module: widget.editTxn!['module']?.toString() ?? _module,
          category: widget.editTxn!['category']?.toString() ?? _category ?? 'General',
          subcategory: widget.editTxn!['subcategory']?.toString(),
          detail: widget.editTxn!['detail']?.toString(),
          amount: paidAmount,
          paymentAccount: _account ?? '',
          relatedRecordId: widget.editTxn!['related_record_id'] is int
              ? widget.editTxn!['related_record_id'] as int
              : int.tryParse(widget.editTxn!['related_record_id']?.toString() ?? ''),
          reference: ref.isNotEmpty ? ref : _selectedPaymentMode,
          description: _descCtrl.text.trim(),
          remarks: _remarksCtrl.text.trim(),
          sourceModule: widget.editTxn!['source_module']?.toString(),
          sourceSection: widget.editTxn!['source_section']?.toString(),
          sourceRecordId: widget.editTxn!['source_record_id'] is int
              ? widget.editTxn!['source_record_id'] as int
              : int.tryParse(widget.editTxn!['source_record_id']?.toString() ?? ''),
          sourceTransactionType: widget.editTxn!['source_transaction_type']?.toString(),
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }

      // Shared Worker Food Record with Factory Asset / Expense Management
      if (_isWorkerFood) {
        final headcount = int.tryParse(_foodHeadcountCtrl.text.trim()) ?? 1;
        final rate = double.tryParse(_foodRateCtrl.text.trim()) ?? (headcount > 0 ? (amount / headcount) : amount);
        final pending = (amount - paidAmount) > 0 ? (amount - paidAmount) : 0.0;

        await _apiService.addAssetExpense({
          'asset_id': _selectedAssetId,
          'expense_date': dateStr,
          'expense_type': 'Worker Food / Tea / Snacks',
          'description': _descCtrl.text.trim().isNotEmpty
              ? _descCtrl.text.trim()
              : 'Worker Food / Refreshments ($headcount persons @ ${FormatService.currencySymbol}$rate)',
          'amount': amount,
          'total_amount': amount,
          'paid_amount': paidAmount,
          'pending_amount': pending,
          'payment_status': paidAmount >= amount && amount > 0
              ? 'Paid'
              : (paidAmount > 0 ? 'Partially Paid' : 'Unpaid'),
          'payment_account': _account,
          'payment_method': _selectedPaymentMode,
          'quantity': headcount,
          'unit_price': rate,
        });
        if (mounted) Navigator.pop(context, true);
        return;
      }
      
      final company = Provider.of<CompanyProvider>(context, listen: false);

      if (_module == 'HR & Payroll' && _category == 'Advance') {
        if (company.isReadOnly || (!company.isSuperAdmin && !company.hasPermission('hr.advances', 'disburse'))) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Access Denied: Missing hr.advances.disburse permission.')),
          );
          setState(() => _isSaving = false);
          return;
        }
        if (_selectedEmployeeId != null) {
          await _apiService.addEmployeeAdvance(
            _selectedEmployeeId!,
            paidAmount,
            "${dateStr}T00:00:00.000",
            paymentAccount: _account ?? 'Cash',
            paymentAccountType: _type,
            remarks: _remarksCtrl.text.trim(),
          );
          if (mounted) Navigator.pop(context, true);
          return;
        }
      }
      
      if (_module == 'Purchase') {
        if (company.isReadOnly || (!company.isSuperAdmin &&
            !company.hasPermission('purchases.payments', 'disburse') &&
            !company.hasPermission('purchases.orders', 'create'))) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Access Denied: Missing purchases.payments.disburse or purchases.orders.create permission.')),
          );
          setState(() => _isSaving = false);
          return;
        }
        if (_selectedVendorId != null && _selectedProductId != null) {
          final qty = double.tryParse(_qtyCtrl.text) ?? 1.0;
          final safeQty = qty > 0 ? qty : 1.0;
          final purPayStatus = paidAmount >= amount - 0.01 && amount > 0
              ? 'Paid'
              : (paidAmount > 0.01 ? 'Partial' : 'Unpaid');
          await _apiService.addRawMaterial({
            'vendor_id': _selectedVendorId,
            'product_id': _selectedProductId,
            'quantity_primary': safeQty,
            'unit_type': 'Primary',
            'price_per_unit': amount / safeQty,
            'cost': amount,
            'paid_amount': paidAmount,
            'payment_status': purPayStatus,
            'payment_account': _account,
            'date': dateStr,
          });
          if (mounted) Navigator.pop(context, true);
          return;
        }
      }
      
      if (_module == 'Sales') {
        if (company.isReadOnly || (!company.isSuperAdmin &&
            !company.hasPermission('sales.receipts', 'collect') &&
            !company.hasPermission('sales.invoices', 'create'))) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Access Denied: Missing sales.receipts.collect or sales.invoices.create permission.')),
          );
          setState(() => _isSaving = false);
          return;
        }
        if (_selectedClientId != null && _selectedProductId != null) {
          final qty = double.tryParse(_qtyCtrl.text) ?? 1.0;
          await _apiService.addInvoice({
            'client_id': _selectedClientId,
            'total_amount': amount,
            'paid_amount': paidAmount,
            'payment_account': _account,
            'date': dateStr,
            'items': [
              {
                'product_id': _selectedProductId,
                'quantity': qty,
                'price_per_unit': amount / qty,
                'amount': amount
              }
            ]
          });
          if (mounted) Navigator.pop(context, true);
          return;
        }
      }
      
      // TWO-WAY SYNC: Vehicle and Asset Maintenance Creation
      if (_module == 'Vehicle' && _selectedVehicleId != null) {
        await _apiService.saveVehicleMaintenance(
          {
            'vehicle_id': _selectedVehicleId,
            'maintenance_date': dateStr,
            'maintenance_type': _category,
            'total_amount': amount,
            'paid_amount': paidAmount,
            'payment_account': _account,
            'payment_account_type': _type,
          },
          [{'type': 'Other', 'particular': _descCtrl.text.isEmpty ? 'Daily Ledger Entry' : _descCtrl.text, 'amount': amount}],
          []
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }
      if ((_module == 'Factory Machine' || _module == 'Asset') && _selectedAssetId != null) {
        if (company.isReadOnly || (!company.isSuperAdmin &&
            !company.hasPermission('assets.maintenance', 'pay') &&
            !company.hasPermission('assets.maintenance', 'create'))) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Access Denied: Missing assets.maintenance.pay or assets.maintenance.create permission.')),
          );
          setState(() => _isSaving = false);
          return;
        }
        await _apiService.addFactoryAssetMaintenance(
          {
            'factory_asset_id': _selectedAssetId,
            'maintenance_date': dateStr,
            'maintenance_type': _category,
            'total_amount': amount,
            'paid_amount': paidAmount,
            'other_description': _descCtrl.text.isEmpty ? 'Daily Ledger Entry' : _descCtrl.text,
            'payment_account': _account,
            'payment_account_type': _type,
          },
          [{'particular': _descCtrl.text.isEmpty ? 'Daily Ledger Entry' : _descCtrl.text, 'amount': amount}]
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }

      // Default generic save: requires ledger voucher creation authorization
      if (company.isReadOnly || (!company.isSuperAdmin &&
          !company.hasPermission('ledger.vouchers', 'create'))) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Access Denied: Missing ledger.vouchers.create permission.')),
        );
        setState(() => _isSaving = false);
        return;
      }

      if (_module == 'General' && _partyType != 'none' && _partyId != null) {
        final genRecId = DateTime.now().millisecondsSinceEpoch % 2000000000;
        await _apiService.createMultiSplitLedgerTransaction({
          'txn_date': dateStr,
          'txn_type': _type,
          'module': 'General',
          'category': _category ?? 'General',
          'description': _descCtrl.text.trim(),
          'remarks': _remarksCtrl.text.trim(),
          'source_module': 'GENERAL',
          'source_section': 'GENERAL_TRANSACTION',
          'source_record_id': genRecId,
          'source_transaction_type': _type,
          'party_type': _partyType,
          'party_id': _partyId,
          'party_name': _partyName,
          'payment_splits': [
            {
              if (_selectedAccountId != null) 'payment_account_id': _selectedAccountId,
              'payment_account': _account ?? 'Cash',
              'amount': paidAmount,
              'payment_mode': _selectedPaymentMode,
            },
          ],
        });
        if (mounted) Navigator.pop(context, true);
        return;
      }

      // Default generic save: deducts only actual paid amount!
      await _txnService.saveTransaction(
        accountId: _selectedAccountId,
        txnDate: dateStr,
        txnType: _type,
        module: _module,
        category: _category ?? 'General',
        amount: paidAmount,
        paymentAccount: _account ?? 'Cash',
        reference: _selectedPaymentMode,
        description: _descCtrl.text.trim(),
        remarks: _remarksCtrl.text.trim(),
      );
      
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final canAdvance = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.advances', 'disburse')
    );

    final rawCats = _module == 'General'
        ? List<String>.from(
            _type == 'Credit'
                ? (_generalIncomeCategories.isNotEmpty
                    ? _generalIncomeCategories
                    : (_moduleCategories['General'] ?? ['Other']))
                : (_generalExpenseCategories.isNotEmpty
                    ? _generalExpenseCategories
                    : (_moduleCategories['General'] ?? ['Other'])),
          )
        : List<String>.from(_moduleCategories[_module] ?? ['Other']);
    if (_module == 'HR & Payroll' && !canAdvance && widget.editTxn == null) {
      rawCats.remove('Advance');
    }
    if (widget.editTxn != null && _category != null && !rawCats.contains(_category)) {
      rawCats.insert(0, _category!);
    }
    final categories = rawCats.isNotEmpty ? rawCats : ['Other'];
    if (!categories.contains(_category)) _category = categories.first;

    final moduleKeys = _moduleCategories.keys.toList();
    if (!moduleKeys.contains(_module)) {
      moduleKeys.insert(0, _module);
    }

    final editSourceDef = widget.editTxn != null
        ? TransactionSourceRegistry.resolveFromTransaction(widget.editTxn!)
        : null;

    return AlertDialog(
      title: Text(widget.editTxn != null ? 'Edit Transaction' : 'Add Transaction'),
      content: Form(
        key: _coordinator.formKey,
        autovalidateMode: _coordinator.autovalidateMode,
        onChanged: _coordinator.onFormChanged,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: AppRequiredLegend(),
              ),
              ValidationSummaryBanner(coordinator: _coordinator),
              if (editSourceDef != null && editSourceDef.moduleKey != 'GENERAL')
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.sync, size: 16, color: Colors.blue.shade700),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Edits also sync back to ${editSourceDef.displayName}.',
                          style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                        ),
                      ),
                    ],
                  ),
                ),
              ListTile(
                title: Text('Date: ${FormatService.formatDate(_date)}'),
                trailing: const Icon(Icons.calendar_today),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(2100));
                  if (d != null) {
                    setState(() => _date = d);
                    await _refreshBalanceBeforeTransaction();
                  }
                },
              ),
              const SizedBox(height: 12),
              AppStandardDropdown<String>(
                value: _type,
                items: const ['Debit', 'Credit'],
                labelText: 'Transaction Type',
                hintText: 'Select Transaction Type',
                isRequired: true,
                enableSearch: false,
                enabled: !(widget.editTxn != null && _module != 'General'),
                validator: (v) => AppValidators.requiredDropdown(v, 'Transaction Type'),
                onChanged: (widget.editTxn != null && _module != 'General')
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _type = v;
                          if (_module == 'General' && widget.editTxn == null) {
                            final nextList = _type == 'Credit'
                                ? _generalIncomeCategories
                                : _generalExpenseCategories;
                            if (nextList.isNotEmpty && !nextList.contains(_category)) {
                              _category = nextList.first;
                            }
                          }
                        });
                        _updateProjectedBalance();
                      },
              ),
              const SizedBox(height: 12),
              AppStandardDropdown<String>(
                value: _module,
                items: moduleKeys,
                labelText: 'Module',
                hintText: 'Select Module',
                enabled: widget.editTxn == null,
                onChanged: widget.editTxn != null
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _module = v;
                          _category = _moduleCategories[_module]?.first;
                        });
                      },
              ),
              const SizedBox(height: 12),
              AppStandardDropdown<String>(
                value: _category,
                items: categories,
                labelText: 'Category',
                hintText: 'Select Category',
                enabled: widget.editTxn == null,
                onChanged: widget.editTxn != null ? null : (v) => setState(() => _category = v),
              ),
              const SizedBox(height: 12),
              
              if (_module == 'General') ...[
                AppStandardDropdown<String>(
                  key: const Key('dl_gen_party_type_dropdown'),
                  value: _partyType,
                  items: const ['none', 'employee', 'vendor', 'client', 'other_party'],
                  labelText: 'Party Link (Optional)',
                  hintText: 'Select Party Link',
                  enableSearch: false,
                  itemLabel: (v) {
                    switch (v) {
                      case 'employee':
                        return 'Employee';
                      case 'vendor':
                        return 'Purchases (Vendor)';
                      case 'client':
                        return 'Sales (Client)';
                      case 'other_party':
                        return 'Other Parties';
                      default:
                        return 'None';
                    }
                  },
                  onChanged: (v) => setState(() {
                    _partyType = v ?? 'none';
                    _partyId = null;
                    _partyName = null;
                  }),
                ),
                if (_partyType != 'none') ...[
                  const SizedBox(height: 12),
                  Builder(builder: (_) {
                    final rawList = _partyType == 'employee'
                        ? _employees
                        : (_partyType == 'vendor'
                            ? _vendors
                            : (_partyType == 'client' ? _clients : _otherParties));
                    final items = rawList
                        .whereType<Map>()
                        .where((e) {
                          final id = int.tryParse(e['id']?.toString() ?? '');
                          if (id != null && id == _partyId) return true;
                          if (_partyType == 'employee' || _partyType == 'other_party') {
                            final act = e['is_active'];
                            return act == null || act == true || act == 1 || act.toString().toLowerCase() == 'true';
                          }
                          return true;
                        })
                        .map((e) {
                          final id = int.tryParse(e['id']?.toString() ?? '');
                          String lbl;
                          if (_partyType == 'client') {
                            lbl = (e['company_name'] ?? e['name'] ?? 'Client #${e['id']}').toString();
                          } else if (_partyType == 'employee') {
                            final et = EmployeeTypeHelper.normalize(e['employee_type']);
                            lbl = '${e['name'] ?? 'Employee #${e['id']}'} ($et)';
                          } else {
                            lbl = (e['name'] ?? 'Party #${e['id']}').toString();
                          }
                          return {'id': id, 'label': lbl};
                        })
                        .where((e) => e['id'] != null)
                        .toList();
                    final partyLabel = _partyType == 'employee'
                        ? 'Select Employee'
                        : (_partyType == 'vendor'
                            ? 'Select Vendor'
                            : (_partyType == 'client' ? 'Select Client' : 'Select Other Party'));
                    return AppStandardDropdown<int?>(
                      key: const Key('dl_gen_party_entity_dropdown'),
                      value: items.any((it) => it['id'] == _partyId) ? _partyId : null,
                      items: items.map((it) => it['id'] as int?).toList(),
                      labelText: partyLabel,
                      hintText: 'Choose party',
                      isRequired: true,
                      validator: (v) => AppValidators.requiredDropdown(v, partyLabel),
                      itemLabel: (id) {
                        final hit = items.firstWhere((it) => it['id'] == id, orElse: () => <String, dynamic>{});
                        return (hit['label'] ?? '').toString();
                      },
                      onChanged: (val) {
                        final hit = items.firstWhere((it) => it['id'] == val, orElse: () => <String, dynamic>{});
                        setState(() {
                          _partyId = val;
                          _partyName = hit['label']?.toString();
                        });
                      },
                    );
                  }),
                ],
                const SizedBox(height: 12),
              ],
              if (widget.editTxn == null && _module == 'HR & Payroll')
                AppStandardDropdown<int>(
                  value: _selectedEmployeeId,
                  items: _employees.map((e) => e['id'] as int).toList(),
                  labelText: 'Employee',
                  hintText: 'Select employee',
                  isRequired: true,
                  validator: (v) => AppValidators.requiredDropdown(v, 'Employee'),
                  itemLabel: (id) {
                    final e = _employees.firstWhere((item) => item['id'] == id, orElse: () => null);
                    return e != null ? e['name'].toString() : 'Employee #$id';
                  },
                  onChanged: (v) => setState(() => _selectedEmployeeId = v),
                ),
                
              if (widget.editTxn == null && _module == 'Purchase')
                Column(
                  children: [
                    AppStandardDropdown<int>(
                      value: _selectedVendorId,
                      items: _vendors.map((e) => e['id'] as int).toList(),
                      labelText: 'Vendor',
                      hintText: 'Select vendor',
                      isRequired: true,
                      validator: (v) => AppValidators.requiredDropdown(v, 'Vendor'),
                      itemLabel: (id) {
                        final e = _vendors.firstWhere((item) => item['id'] == id, orElse: () => null);
                        return e != null ? e['name'].toString() : 'Vendor #$id';
                      },
                      onChanged: (v) => setState(() => _selectedVendorId = v),
                    ),
                    const SizedBox(height: 12),
                    AppStandardDropdown<int>(
                      value: _selectedProductId,
                      items: _products.map((e) => e['id'] as int).toList(),
                      labelText: 'Product/Material',
                      hintText: 'Select product',
                      isRequired: true,
                      validator: (v) => AppValidators.requiredDropdown(v, 'Product/Material'),
                      itemLabel: (id) {
                        final e = _products.firstWhere((item) => item['id'] == id, orElse: () => null);
                        return e != null ? e['name'].toString() : 'Product #$id';
                      },
                      onChanged: (v) => setState(() => _selectedProductId = v),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _qtyCtrl,
                      decoration: appInputDecoration(
                        label: 'Quantity',
                        hintText: 'Enter quantity',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) => AppValidators.numberField(v, 'Quantity', required: false, allowZero: false),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
                
              if (widget.editTxn == null && _module == 'Sales')
                Column(
                  children: [
                    AppStandardDropdown<int>(
                      value: _selectedClientId,
                      items: _clients.map((e) => e['id'] as int).toList(),
                      labelText: 'Client',
                      hintText: 'Select client',
                      isRequired: true,
                      validator: (v) => AppValidators.requiredDropdown(v, 'Client'),
                      itemLabel: (id) {
                        final e = _clients.firstWhere((item) => item['id'] == id, orElse: () => null);
                        return e != null ? (e['company_name']?.toString() ?? e['name']?.toString() ?? 'Unknown') : 'Client #$id';
                      },
                      onChanged: (v) => setState(() => _selectedClientId = v),
                    ),
                    const SizedBox(height: 12),
                    AppStandardDropdown<int>(
                      value: _selectedProductId,
                      items: _products.map((e) => e['id'] as int).toList(),
                      labelText: 'Product',
                      hintText: 'Select product',
                      isRequired: true,
                      validator: (v) => AppValidators.requiredDropdown(v, 'Product'),
                      itemLabel: (id) {
                        final e = _products.firstWhere((item) => item['id'] == id, orElse: () => null);
                        return e != null ? e['name'].toString() : 'Product #$id';
                      },
                      onChanged: (v) => setState(() => _selectedProductId = v),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _qtyCtrl,
                      decoration: appInputDecoration(
                        label: 'Quantity',
                        hintText: 'Enter quantity',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) => AppValidators.numberField(v, 'Quantity', required: false, allowZero: false),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              
              if (widget.editTxn == null && _module == 'Vehicle')
                AppStandardDropdown<int>(
                  value: _selectedVehicleId,
                  items: _vehicles.map((e) => e['id'] as int).toList(),
                  labelText: 'Vehicle',
                  hintText: 'Select vehicle',
                  isRequired: true,
                  validator: (v) => AppValidators.requiredDropdown(v, 'Vehicle'),
                  itemLabel: (id) {
                    final e = _vehicles.firstWhere((item) => item['id'] == id, orElse: () => null);
                    return e != null ? (e['name']?.toString() ?? e['reg_no']?.toString() ?? '') : 'Vehicle #$id';
                  },
                  onChanged: (v) => setState(() => _selectedVehicleId = v),
                ),
              
              if (widget.editTxn == null && (_module == 'Factory Machine' || _module == 'Asset'))
                AppStandardDropdown<int>(
                  value: _selectedAssetId,
                  items: _assets.map((e) => e['id'] as int).toList(),
                  labelText: 'Factory Machine / Asset',
                  hintText: 'Select asset',
                  isRequired: true,
                  validator: (v) => AppValidators.requiredDropdown(v, 'Factory Machine / Asset'),
                  itemLabel: (id) {
                    final e = _assets.firstWhere((item) => item['id'] == id, orElse: () => null);
                    if (e == null) return 'Machine #$id';
                    return e['factory_asset_name']?.toString() ?? e['name']?.toString() ?? e['asset_name']?.toString() ?? 'Machine #$id';
                  },
                  onChanged: (v) => setState(() => _selectedAssetId = v),
                ),

              const SizedBox(height: 12),
              if (_module == 'General' && (widget.editTxn == null || _isMultiSplitGroup))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('dl_txn_enable_splits_btn'),
                        onPressed: widget.editTxn != null && _multiSplitSourceRecordId != null
                            ? null
                            : _toggleMultiSplitMode,
                        icon: Icon(
                          _isMultiSplitGroup ? Icons.looks_one_outlined : Icons.call_split,
                          size: 16,
                        ),
                        label: Text(
                          _isMultiSplitGroup
                              ? (widget.editTxn != null ? 'Multi-Account Split Transaction' : 'Use Single Account')
                              : 'Split Across Multiple Accounts',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_isMultiSplitGroup)
                PaymentSplitsEditor(
                  keyPrefix: 'dl_txn_splits',
                  entries: _multiSplitEntries,
                  accounts: _accounts,
                  paymentModes: _paymentModes,
                  expectedTotal: double.tryParse(_amountCtrl.text.trim()),
                  showPaymentMode: true,
                  showReference: true,
                  title: 'Multi-Account Payment Splits',
                  onAddRow: () {
                    setState(() {
                      _multiSplitEntries.add(
                        PaymentSplitEntry(
                          paymentMode: _paymentModes.isNotEmpty ? _paymentModes.first : 'Cash',
                        ),
                      );
                    });
                  },
                  onRemoveRow: (idx) {
                    if (_multiSplitEntries.length <= 1) return;
                    _multiSplitEntries.removeAt(idx).dispose();
                    final tot = PaymentSplitsHelper.totalAmount(_multiSplitEntries);
                    _amountCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                    _paidAmountCtrl.text = _amountCtrl.text;
                    setState(() {});
                  },
                  onChanged: () {
                    final tot = PaymentSplitsHelper.totalAmount(_multiSplitEntries);
                    _amountCtrl.text = tot > 0 ? tot.toStringAsFixed(2) : '';
                    _paidAmountCtrl.text = _amountCtrl.text;
                    setState(() {});
                  },
                )
              else ...[
              // Account Dropdown displaying Account Name, Type, and Available Balance
              AppStandardDropdown<int>(
                value: _selectedAccountId,
                items: _accounts.map((acc) => acc['id'] as int).toList(),
                labelText: 'Payment Account',
                hintText: 'Select payment account',
                isRequired: true,
                prefixIcon: Icons.account_balance_wallet_outlined,
                validator: (v) => (v == null && (_account == null || _account!.isEmpty))
                    ? 'Please select a Payment Account'
                    : null,
                itemLabel: (id) {
                  final acc = _accounts.cast<Map<String, dynamic>>().firstWhere(
                    (a) => a['id'] == id,
                    orElse: () => <String, dynamic>{},
                  );
                  if (acc.isEmpty) return 'Account #$id';
                  final name = acc['name']?.toString() ?? 'Account #$id';
                  final type = acc['type']?.toString() ?? 'Cash';
                  return '$name ($type)';
                },
                itemSubtitle: (id) {
                  final acc = _accounts.cast<Map<String, dynamic>>().firstWhere(
                    (a) => a['id'] == id,
                    orElse: () => <String, dynamic>{},
                  );
                  if (acc.isEmpty) return null;
                  final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
                  return 'Balance: ${FormatService.currencySymbol}${bal.toStringAsFixed(2)}';
                },
                onChanged: (id) {
                  if (id != null) {
                    Map<String, dynamic>? selected;
                    for (var a in _accounts) {
                      if (a['id'] == id) {
                        selected = a;
                        break;
                      }
                    }
                    if (selected != null) {
                      setState(() {
                        _selectedAccountId = id;
                        _account = selected!['name']?.toString();
                        _selectedAccountType = selected['type']?.toString() ?? 'Cash';
                        _balanceBeforeTransaction = _seedInitialBalanceBefore(selected);
                        _updateProjectedBalance();
                      });
                      _refreshBalanceBeforeTransaction();
                    }
                  }
                },
              ),
              const SizedBox(height: 12),
              ContextualLookupDropdown(
                value: _paymentModes.contains(_selectedPaymentMode) ? _selectedPaymentMode : null,
                items: _paymentModes,
                lookupCategory: 'Payment Mode',
                labelText: 'Payment Mode',
                decoration: const InputDecoration(
                  labelText: 'Payment Mode',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                onRefreshRequested: _loadPaymentModes,
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _selectedPaymentMode = v);
                  }
                },
              ),
              ],
              const SizedBox(height: 12),
              // Worker Food Headcount & Rate inputs when category is Worker Food
              if (_isWorkerFood) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.restaurant_menu, size: 16, color: Colors.amber.shade900),
                          const SizedBox(width: 6),
                          Text(
                            'Worker Food Calculation',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amber.shade900),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _foodHeadcountCtrl,
                              keyboardType: TextInputType.number,
                              decoration: appInputDecoration(
                                label: 'Headcount',
                                required: true,
                                hintText: 'Enter headcount',
                              ),
                              validator: (v) => AppValidators.numberField(v, 'Headcount', required: true, allowZero: false),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              controller: _foodRateCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: appInputDecoration(
                                label: 'Rate / Person (${FormatService.currencySymbol})',
                                required: true,
                                hintText: 'Enter rate',
                                prefixText: '${FormatService.currencySymbol} ',
                              ),
                              validator: (v) => AppValidators.numberField(v, 'Rate / Person', required: true, allowZero: true),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              TextFormField(
                key: const Key('dl_amount_field'),
                controller: _amountCtrl,
                readOnly: _isWorkerFood,
                decoration: appInputDecoration(
                  label: _isWorkerFood ? 'Total Amount (${FormatService.currencySymbol}) [Auto calculated]' : 'Amount (${FormatService.currencySymbol})',
                  required: true,
                  hintText: 'Enter amount',
                  prefixIcon: Icon(FormatService.currencyIcon),
                  fillColor: _isWorkerFood ? Colors.grey.shade100 : null,
                  filled: _isWorkerFood,
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) => AppValidators.numberField(v, 'Amount', required: true, allowZero: false),
              ),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('dl_paid_amount_field'),
                controller: _paidAmountCtrl,
                decoration: appInputDecoration(
                  label: 'Paid Amount (${FormatService.currencySymbol})',
                  required: true,
                  hintText: 'Enter paid amount',
                  prefixIcon: const Icon(Icons.payments_outlined),
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  final err = AppValidators.numberField(v, 'Paid Amount', required: true, allowZero: true);
                  if (err != null) return err;
                  final p = double.tryParse(v?.trim() ?? '') ?? 0.0;
                  final total = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
                  if (p > total) return 'Cannot exceed Total Amount';
                  return null;
                },
              ),
              const SizedBox(height: 8),

              // Projected Balance Card displaying Balance Before Transaction, Transaction Amount, and Projected Balance
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Balance Before Transaction:',
                          key: Key('dl_balance_before_label'),
                          style: TextStyle(fontSize: 13, color: Colors.black54),
                        ),
                        Text(
                          '${FormatService.currencySymbol}${_balanceBeforeTransaction.toStringAsFixed(2)}',
                          key: const Key('dl_balance_before_value'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _balanceBeforeTransaction >= 0 ? Colors.black87 : Colors.red.shade700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '$_type Amount:',
                          style: TextStyle(
                            fontSize: 13,
                            color: _type == 'Debit' ? Colors.red.shade700 : Colors.green.shade700,
                          ),
                        ),
                        Text(
                          '${_type == 'Debit' ? '-' : '+'} ${FormatService.currencySymbol}${(double.tryParse(_paidAmountCtrl.text.trim()) ?? (double.tryParse(_amountCtrl.text.trim()) ?? 0.0)).toStringAsFixed(2)}',
                          key: const Key('dl_effect_amount_value'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _type == 'Debit' ? Colors.red.shade700 : Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Projected Balance:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        Text(
                          '${FormatService.currencySymbol}${_projectedBalance.toStringAsFixed(2)}',
                          key: const Key('dl_projected_balance_value'),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: _projectedBalance >= 0 ? Colors.blue.shade800 : Colors.red.shade800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _descCtrl,
                decoration: const InputDecoration(labelText: 'Description / Particulars', border: OutlineInputBorder()),
                maxLines: 2,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _remarksCtrl,
                decoration: const InputDecoration(
                  labelText: 'Remark (Optional)',
                  hintText: 'Add remark(s) — one per line for multiple remarks',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _handleSaveOrMultiSplit,
          child: _isSaving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Save'),
        ),
      ],
    );
  }
}
