import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/invoice_service.dart';
import '../widgets/invoice_payment_history_card.dart';
import '../widgets/styled_tab_bar.dart';
import 'financial_period_ledger_screen.dart';

/// Full-page Vendor / Client Details & Transactions screen,
/// structured to match [EmployeeDetailScreen].
class PartyDetailScreen extends StatefulWidget {
  final String partyType; // 'vendor' or 'client'
  final Map<String, dynamic> party;
  final VoidCallback? onUpdated;
  final VoidCallback? onEdit;
  final int initialTabIndex;

  const PartyDetailScreen({
    super.key,
    required this.partyType,
    required this.party,
    this.onUpdated,
    this.onEdit,
    this.initialTabIndex = 0,
  });

  bool get isVendor => partyType == 'vendor';

  @override
  State<PartyDetailScreen> createState() => _PartyDetailScreenState();
}

class _PartyDetailScreenState extends State<PartyDetailScreen> {
  final InvoiceService _invoiceService = InvoiceService();

  bool _isLoading = true;
  String? _error;
  String? _ledgerError;

  late Map<String, dynamic> _partyData;
  int? _activePeriodId;
  String? _activePeriodName;
  Map<String, dynamic>? _statement;
  List<Map<String, dynamic>> _ledgerEntries = [];
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _invoices = [];

  int? get _partyId {
    final raw = _partyData['id'];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '');
  }

  String get _displayName {
    if (widget.isVendor) {
      return (_partyData['name'] ?? _partyData['vendor_name'] ?? 'Vendor').toString();
    }
    return (_partyData['company_name'] ?? _partyData['name'] ?? 'Client').toString();
  }

  @override
  void initState() {
    super.initState();
    _partyData = Map<String, dynamic>.from(widget.party);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadData();
    });
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    final api = Provider.of<ApiService>(context, listen: false);
    final companyId = Provider.of<CompanyProvider>(context, listen: false).currentCompanyId;

    setState(() {
      _isLoading = true;
      _error = null;
      _ledgerError = null;
    });

    final pid = _partyId;
    try {
      // Refresh party record from backend if we have an ID
      if (pid != null) {
        try {
          if (widget.isVendor) {
            final list = await api.getVendors();
            final found = list.cast<dynamic>().firstWhere(
              (v) => _toInt(v['id']) == pid,
              orElse: () => null,
            );
            if (found is Map) _partyData = Map<String, dynamic>.from(found);
          } else {
            final list = await api.getClients();
            final found = list.cast<dynamic>().firstWhere(
              (c) => _toInt(c['id']) == pid,
              orElse: () => null,
            );
            if (found is Map) _partyData = Map<String, dynamic>.from(found);
          }
        } catch (_) {}
      }

      // Load active period balance & ledger statement (matches FinancialPeriodLedgerScreen)
      Map<String, dynamic>? statement;
      int? periodId;
      String? periodName;
      List<Map<String, dynamic>> ledgerRows = [];
      String? ledgerErr;

      if (pid != null) {
        try {
          final pResp = await api.getEntityPeriodBalances(
            widget.partyType,
            companyId: companyId,
          );
          if (pResp != null) {
            if (pResp['period'] is Map) {
              final pObj = pResp['period'] as Map;
              periodId = _toInt(pObj['id']);
              periodName = pObj['name']?.toString();
            }
            final items = pResp['items'];
            if (items is List) {
              for (final row in items) {
                if (row is Map && _toInt(row['entity_id']) == pid) {
                  statement = Map<String, dynamic>.from(row);
                  break;
                }
              }
            }
          }
        } catch (e) {
          ledgerErr = e.toString();
        }

        if (periodId != null) {
          try {
            final ledgerResp = await api.getEntityPeriodLedger(
              periodId: periodId,
              entityType: widget.partyType,
              entityId: pid,
              companyId: companyId,
            );
            if (ledgerResp['statement'] is Map) {
              final st = Map<String, dynamic>.from(ledgerResp['statement'] as Map);
              statement = st;
              final txns = st['transactions'];
              if (txns is List) {
                ledgerRows = txns
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList()
                    .reversed
                    .toList();
              }
            }
          } catch (e) {
            ledgerErr = e.toString();
          }
        }
      }

      // Load orders & invoices filtered to this party
      List<Map<String, dynamic>> orders = [];
      List<Map<String, dynamic>> invoices = [];
      final partyNameLower = _displayName.trim().toLowerCase();

      if (pid != null) {
        if (widget.isVendor) {
          final allPurchases = await api.getRawMaterials().catchError((_) => <dynamic>[]);
          final allPurInvs = await api.getPurchaseInvoices().catchError((_) => <Map<String, dynamic>>[]);

          orders = allPurchases
              .whereType<Map>()
              .where((p) {
                final vId = _toInt(p['vendor_id'] ?? p['vendor']?['id']);
                if (vId != null) return vId == pid;
                final sName = (p['vendor_name'] ?? p['supplier'] ?? p['vendor']?['name'] ?? '').toString().trim().toLowerCase();
                return partyNameLower.isNotEmpty && sName == partyNameLower;
              })
              .map((p) => Map<String, dynamic>.from(p))
              .toList()
            ..sort((a, b) => (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? ''));

          invoices = allPurInvs
              .whereType<Map>()
              .where((i) {
                final vId = _toInt(i['vendor_id'] ?? i['vendor']?['id']);
                if (vId != null) return vId == pid;
                final vName = (i['vendor_name'] ?? i['vendor']?['name'] ?? '').toString().trim().toLowerCase();
                return partyNameLower.isNotEmpty && vName == partyNameLower;
              })
              .map((i) => Map<String, dynamic>.from(i))
              .toList()
            ..sort((a, b) => (b['invoice_date']?.toString() ?? '').compareTo(a['invoice_date']?.toString() ?? ''));
        } else {
          final allSales = await api.getInvoices().catchError((_) => <dynamic>[]);
          final allGstInvs = await _invoiceService.getGstInvoices().catchError((_) => <Map<String, dynamic>>[]);

          orders = allSales
              .whereType<Map>()
              .where((s) {
                final cId = _toInt(s['client_id'] ?? s['client']?['id']);
                if (cId != null) return cId == pid;
                final cName = (s['client_name'] ?? s['client']?['company_name'] ?? '').toString().trim().toLowerCase();
                return partyNameLower.isNotEmpty && cName == partyNameLower;
              })
              .map((s) => Map<String, dynamic>.from(s))
              .toList()
            ..sort((a, b) => (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? ''));

          invoices = allGstInvs
              .whereType<Map>()
              .where((i) {
                final cId = _toInt(i['customer_id'] ?? i['client_id'] ?? i['customer']?['id']);
                if (cId != null) return cId == pid;
                final cName = (i['customer_name'] ?? i['customer']?['company_name'] ?? '').toString().trim().toLowerCase();
                return partyNameLower.isNotEmpty && cName == partyNameLower;
              })
              .map((i) => Map<String, dynamic>.from(i))
              .toList()
            ..sort((a, b) => (b['invoice_date']?.toString() ?? '').compareTo(a['invoice_date']?.toString() ?? ''));
        }
      }

      if (!mounted) return;
      setState(() {
        _activePeriodId = periodId;
        _activePeriodName = periodName;
        _statement = statement;
        _ledgerEntries = ledgerRows;
        _ledgerError = ledgerErr;
        _orders = orders;
        _invoices = invoices;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  int? _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '');
  }

  double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  List<dynamic> _decodeJsonList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) return raw;
    try {
      final decoded = jsonDecode(raw.toString());
      return decoded is List ? decoded : const [];
    } catch (_) {
      return const [];
    }
  }

  void _openFullPeriodLedger(BuildContext context) {
    final pid = _partyId;
    if (pid == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FinancialPeriodLedgerScreen(
          initialEntityType: widget.partyType,
          initialEntityId: pid,
          screenTitle: '$_displayName — Ledger',
        ),
      ),
    ).then((_) {
      if (mounted) _loadData();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final bool canLedger = cp.hasSuperAdminAuthority ||
        cp.hasPermission('ledger.periods', 'view') ||
        cp.hasPermission('ledger', 'read');
    final accentColor = widget.isVendor ? Colors.teal : Colors.indigo;
    final subtitle = widget.isVendor ? 'Vendor Details' : 'Client Details';

    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTabIndex.clamp(0, 2),
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _displayName,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                subtitle,
                style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
              onPressed: _loadData,
            ),
            if (widget.onEdit != null)
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: widget.isVendor ? 'Edit Vendor' : 'Edit Client',
                onPressed: widget.onEdit,
              ),
          ],
          bottom: AppStyledTabBar(
            tabs: [
              const Tab(text: 'Account Ledger'),
              Tab(text: widget.isVendor ? 'Purchases & Invoices' : 'Sales & Invoices'),
              Tab(text: widget.isVendor ? 'Vendor Info' : 'Client Info'),
            ],
          ),
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.error_outline, color: Colors.red.shade400, size: 40),
                          const SizedBox(height: 8),
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: _loadData,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : TabBarView(
                    children: [
                      _buildAccountLedgerTab(accentColor, canLedger),
                      _buildOrdersAndInvoicesTab(accentColor),
                      _buildInfoTab(accentColor, canLedger),
                    ],
                  ),
      ),
    );
  }

  Widget _buildAccountLedgerTab(MaterialColor accentColor, bool canLedger) {
    final st = _statement;
    final opBal = _toDouble(st?['opening_balance'] ?? st?['opening_amount']);
    final opDirLabel = (st?['opening_direction_label'] ??
            ((st?['opening_direction'] ?? (widget.isVendor ? 'credit' : 'debit')) == 'credit' ? 'Cr' : 'Dr'))
        .toString();
    final totalInc = _toDouble(st?['total_increases']);
    final totalDec = _toDouble(st?['total_decreases']);
    final clBal = _toDouble(st?['closing_balance'] ?? st?['closing_amount']);
    final clDirLabel = (st?['closing_direction_label'] ??
            ((st?['closing_direction'] ?? (widget.isVendor ? 'credit' : 'debit')) == 'credit' ? 'Cr' : 'Dr'))
        .toString();
    final incLabel = widget.isVendor ? 'Purchases (+)' : 'Sales (+)';
    final decLabel = widget.isVendor ? 'Payments (-)' : 'Receipts (-)';

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_activePeriodName != null && _activePeriodName!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Period: $_activePeriodName',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: accentColor.shade700),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _kpiCard(
                'Opening',
                '${FormatService.formatCurrency(opBal)} • $opDirLabel',
                Colors.blueGrey,
              ),
              _kpiCard(
                incLabel,
                FormatService.formatCurrency(totalInc),
                Colors.teal.shade700,
              ),
              _kpiCard(
                decLabel,
                FormatService.formatCurrency(totalDec),
                Colors.orange.shade800,
              ),
              _kpiCard(
                'Closing',
                '${FormatService.formatCurrency(clBal)} • $clDirLabel',
                accentColor.shade700,
              ),
            ],
          ),
          if (_ledgerError != null) ...[
            const SizedBox(height: 8),
            Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  'Could not load period ledger: $_ledgerError',
                  style: TextStyle(fontSize: 12, color: Colors.red.shade800),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Transaction History (${_ledgerEntries.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
              ),
              if (canLedger && _partyId != null)
                OutlinedButton.icon(
                  onPressed: () => _openFullPeriodLedger(context),
                  icon: const Icon(Icons.account_balance_outlined, size: 16),
                  label: const Text('Full Ledger'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_ledgerEntries.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(Icons.receipt_long_outlined, size: 36, color: Colors.grey.shade400),
                    const SizedBox(height: 8),
                    Text(
                      _activePeriodId == null
                          ? 'No active financial period found. Open Full Ledger to view historical transactions.'
                          : 'No posted transactions in the current period yet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                    ),
                  ],
                ),
              ),
            )
          else
            ..._ledgerEntries.map((t) {
              final dateStr = FormatService.formatDate(t['date']);
              final desc = (t['description'] ?? 'Transaction').toString();
              final refNo = (t['reference'] ?? '').toString();
              final src = (t['source_module'] ?? '').toString();
              final remarks = (t['remarks'] ?? '').toString();
              final inc = _toDouble(t['increase']);
              final dec = _toDouble(t['decrease']);
              final runBal = t['running_balance'];
              final runDir = (t['running_direction_label'] ?? '').toString();

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            dateStr,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: accentColor.shade700),
                          ),
                          if (refNo.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: accentColor.shade50,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(refNo, style: TextStyle(fontSize: 10, color: accentColor.shade800)),
                            ),
                          ],
                          const Spacer(),
                          if (inc > 0)
                            Text(
                              '+ ${FormatService.formatCurrency(inc)}',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade700),
                            ),
                          if (dec > 0) ...[
                            if (inc > 0) const SizedBox(width: 8),
                            Text(
                              '- ${FormatService.formatCurrency(dec)}',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.orange.shade800),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(desc, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      if (src.isNotEmpty || remarks.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          [if (src.isNotEmpty) 'Source: $src', if (remarks.isNotEmpty) remarks].join(' • '),
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                      ],
                      if (runBal != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Balance: ${FormatService.formatCurrency(_toDouble(runBal))}${runDir.isNotEmpty ? ' • $runDir' : ''}',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade700, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrdersAndInvoicesTab(MaterialColor accentColor) {
    final totalInvoicesAmount = _invoices.fold<double>(
      0.0,
      (sum, inv) => sum + _toDouble(inv['grand_total'] ?? inv['total_amount']),
    );
    final totalBalanceDue = _invoices.fold<double>(
      0.0,
      (sum, inv) => sum + _toDouble(inv['balance_amount']),
    );

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _kpiCard(
                widget.isVendor ? 'Purchases' : 'Sales Orders',
                '${_orders.length}',
                accentColor.shade700,
              ),
              _kpiCard(
                widget.isVendor ? 'Purchase Invoices' : 'Sales Invoices',
                '${_invoices.length}',
                Colors.blue.shade700,
              ),
              _kpiCard(
                'Invoiced Total',
                FormatService.formatCurrency(totalInvoicesAmount),
                Colors.green.shade700,
              ),
              _kpiCard(
                'Balance Due',
                FormatService.formatCurrency(totalBalanceDue),
                totalBalanceDue > 0.01 ? Colors.red.shade700 : Colors.blueGrey,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            widget.isVendor ? 'Purchase Invoices (${_invoices.length})' : 'Sales Invoices (${_invoices.length})',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 6),
          if (_invoices.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No invoices found for $_displayName.',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                ),
              ),
            )
          else
            ..._invoices.map((inv) {
              final invNo = (inv['invoice_no'] ?? '#${inv['id']}').toString();
              final dateStr = FormatService.formatDate(inv['invoice_date'] ?? inv['date']);
              final grand = _toDouble(inv['grand_total'] ?? inv['total_amount']);
              final paid = _toDouble(inv['previous_paid']) + _toDouble(inv['paid_amount']);
              final bal = _toDouble(inv['balance_amount']);
              final status = (inv['status'] ?? (bal <= 0.01 && grand > 0 ? 'Paid' : 'Unpaid')).toString();

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: accentColor.shade50,
                    child: Icon(Icons.receipt_long, size: 18, color: accentColor.shade700),
                  ),
                  title: Text(invNo, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text(
                    '$dateStr • $status\nPaid: ${FormatService.formatCurrency(paid)}${bal > 0.01 ? ' • Bal: ${FormatService.formatCurrency(bal)}' : ''}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Text(
                    FormatService.formatCurrency(grand),
                    style: TextStyle(fontWeight: FontWeight.bold, color: accentColor.shade800, fontSize: 13),
                  ),
                  onTap: () => _showInvoiceDetailDialog(inv),
                ),
              );
            }),
          const SizedBox(height: 14),
          Text(
            widget.isVendor ? 'Purchase Orders (${_orders.length})' : 'Sales Orders (${_orders.length})',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 6),
          if (_orders.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No orders found for $_displayName.',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                ),
              ),
            )
          else
            ..._orders.map((ord) {
              final ref = widget.isVendor
                  ? 'PUR-${ord['id']}'
                  : (ord['invoice_no']?.toString().isNotEmpty == true ? ord['invoice_no'].toString() : 'SO-${ord['id']}');
              final dateStr = FormatService.formatDate(ord['date']);
              final total = _toDouble(ord['total_cost'] ?? ord['total_amount'] ?? ord['grand_total']);
              final remarks = (ord['remarks'] ?? '').toString().trim();

              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.grey.shade100,
                    child: Icon(
                      widget.isVendor ? Icons.shopping_cart_outlined : Icons.sell_outlined,
                      size: 18,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  title: Text(ref, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text(
                    remarks.isNotEmpty ? '$dateStr • $remarks' : dateStr,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: Text(
                    FormatService.formatCurrency(total),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  onTap: () => _showOrderDetailDialog(ord),
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _showInvoiceDetailDialog(Map<String, dynamic> summaryInv) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final invId = _toInt(summaryInv['id']);
    Map<String, dynamic> inv = Map<String, dynamic>.from(summaryInv);
    if (invId != null && invId > 0) {
      try {
        final full = widget.isVendor
            ? await api.getPurchaseInvoiceById(invId)
            : await api.getGstInvoiceById(invId);
        if (full != null) inv = Map<String, dynamic>.from(full);
      } catch (_) {}
    }
    if (!mounted) return;
    final accent = widget.isVendor ? Colors.teal : Colors.indigo;
    final invNo = (inv['invoice_no'] ?? '#${inv['id']}').toString();
    final dateStr = FormatService.formatDate(inv['invoice_date'] ?? inv['date']);
    final grand = _toDouble(inv['grand_total'] ?? inv['total_amount']);
    final subtotal = _toDouble(inv['subtotal']);
    final cgst = _toDouble(inv['cgst_amount']);
    final sgst = _toDouble(inv['sgst_amount']);
    final igst = _toDouble(inv['igst_amount']);
    final bal = _toDouble(inv['balance_amount']);
    final status = (inv['status'] ?? (bal <= 0.01 && grand > 0 ? 'Paid' : 'Unpaid')).toString();
    final items = (inv['items'] as List?) ?? const [];

    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.receipt_long, color: accent.shade700, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${widget.isVendor ? 'Purchase' : 'Sales'} Invoice $invNo',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(),
                _infoRow('Date', dateStr),
                _infoRow(widget.isVendor ? 'Vendor' : 'Client', _displayName),
                _infoRow('Status', status),
                if ((inv['remarks'] ?? '').toString().trim().isNotEmpty)
                  _infoRow('Remarks', inv['remarks'].toString()),
                if (items.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Items', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  ...items.asMap().entries.map((entry) {
                    final it = entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : <String, dynamic>{};
                    final name = (it['description'] ?? it['product_name'] ?? 'Item ${entry.key + 1}').toString();
                    final qty = it['primary_qty'] ?? it['quantity'] ?? '';
                    final unit = (it['primary_unit'] ?? it['unit_type'] ?? it['unit'] ?? '').toString();
                    final rate = _toDouble(it['price_per_primary'] ?? it['price_per_unit'] ?? it['rate']);
                    final amt = _toDouble(it['amount']);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${entry.key + 1}. $name', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('$qty $unit × ${FormatService.formatCurrency(rate)}', style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey)),
                              Text(FormatService.formatCurrency(amt), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: accent.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      if (subtotal > 0) _infoRow('Sub Total', FormatService.formatCurrency(subtotal)),
                      if (igst > 0)
                        _infoRow('IGST', FormatService.formatCurrency(igst))
                      else ...[
                        if (cgst > 0) _infoRow('CGST', FormatService.formatCurrency(cgst)),
                        if (sgst > 0) _infoRow('SGST', FormatService.formatCurrency(sgst)),
                      ],
                      const Divider(height: 10),
                      _infoRow('Grand Total', FormatService.formatCurrency(grand)),
                    ],
                  ),
                ),
                if (invId != null && invId > 0)
                  InvoicePaymentHistoryCard(
                    invoiceId: invId,
                    isPurchase: widget.isVendor,
                    grandTotal: grand,
                    dense: true,
                  ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showOrderDetailDialog(Map<String, dynamic> ord) async {
    final accent = widget.isVendor ? Colors.teal : Colors.indigo;
    final ref = widget.isVendor
        ? 'PUR-${ord['id']}'
        : (ord['invoice_no']?.toString().isNotEmpty == true ? ord['invoice_no'].toString() : 'SO-${ord['id']}');
    final dateStr = FormatService.formatDate(ord['date']);
    final total = _toDouble(ord['total_cost'] ?? ord['total_amount'] ?? ord['grand_total']);
    final paid = _toDouble(ord['paid_amount']);
    final items = (ord['items'] as List?) ?? const [];

    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(widget.isVendor ? Icons.shopping_cart_outlined : Icons.sell_outlined, color: accent.shade700, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${widget.isVendor ? 'Purchase' : 'Sales Order'} $ref',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(),
                _infoRow('Date', dateStr),
                _infoRow(widget.isVendor ? 'Vendor' : 'Client', _displayName),
                _infoRow('Total Amount', FormatService.formatCurrency(total)),
                if (paid > 0) _infoRow('Paid Amount', FormatService.formatCurrency(paid)),
                if ((ord['payment_account'] ?? '').toString().trim().isNotEmpty)
                  _infoRow('Payment Account', ord['payment_account'].toString()),
                if ((ord['remarks'] ?? '').toString().trim().isNotEmpty)
                  _infoRow('Remarks', ord['remarks'].toString()),
                if (items.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Items', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 4),
                  ...items.asMap().entries.map((entry) {
                    final it = entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : <String, dynamic>{};
                    final name = (it['product_name'] ?? it['description'] ?? 'Item ${entry.key + 1}').toString();
                    final qty = it['quantity'] ?? it['primary_qty'] ?? '';
                    final rate = _toDouble(it['price_per_unit'] ?? it['price_per_primary'] ?? it['rate']);
                    final amt = _toDouble(it['amount'] ?? it['total_price']);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(child: Text('${entry.key + 1}. $name ($qty × ${FormatService.formatCurrency(rate)})', style: const TextStyle(fontSize: 12))),
                          Text(FormatService.formatCurrency(amt), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ],
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoTab(MaterialColor accentColor, bool canLedger) {
    final banks = _decodeJsonList(_partyData['bank_accounts']);
    final upis = _decodeJsonList(_partyData['upi_ids']);
    final group = (_partyData[widget.isVendor ? 'vendor_group' : 'customer_group'] ?? '').toString().trim();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: accentColor.shade100,
                      child: Icon(
                        widget.isVendor ? Icons.store_outlined : Icons.business_outlined,
                        color: accentColor.shade800,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _displayName,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                          if (group.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: accentColor.shade50,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                group,
                                style: TextStyle(fontSize: 11, color: accentColor.shade800, fontWeight: FontWeight.w600),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 24),
                _infoRow('Contact Person', _partyData['contact_person']?.toString()),
                _infoRow('Phone', _partyData['phone']?.toString()),
                _infoRow('Email', _partyData['email']?.toString()),
                _infoRow('Address', _partyData['address']?.toString()),
                _infoRow('GSTIN', _partyData['gstin']?.toString()),
                _infoRow('State', _partyData['state']?.toString()),
              ],
            ),
          ),
        ),
        if (banks.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Bank Accounts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const Divider(height: 16),
                  ...banks.whereType<Map>().map((b) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (b['bank_name'] ?? 'Bank').toString(),
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            Text(
                              'A/C: ${b['account_no'] ?? '-'} • IFSC: ${b['ifsc'] ?? '-'}',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                            ),
                            if ((b['holder_name'] ?? '').toString().isNotEmpty)
                              Text(
                                'Holder: ${b['holder_name']}',
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                              ),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ),
        ],
        if (upis.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('UPI IDs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const Divider(height: 16),
                  ...upis.whereType<Map>().map((u) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '${u['upi_id'] ?? '-'}${(u['label'] ?? '').toString().isNotEmpty ? ' (${u['label']})' : ''}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      )),
                ],
              ),
            ),
          ),
        ],
        if (canLedger && _partyId != null) ...[
          const SizedBox(height: 16),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor.shade700,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            onPressed: () => _openFullPeriodLedger(context),
            icon: const Icon(Icons.account_balance_outlined),
            label: const Text('Open Full Period Ledger'),
          ),
        ],
      ],
    );
  }

  Widget _kpiCard(String label, String value, Color color) {
    return Container(
      constraints: const BoxConstraints(minWidth: 145),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String? value) {
    final display = (value != null && value.trim().isNotEmpty) ? value.trim() : '-';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: Colors.grey.shade700),
            ),
          ),
          Expanded(
            child: Text(display, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }
}
