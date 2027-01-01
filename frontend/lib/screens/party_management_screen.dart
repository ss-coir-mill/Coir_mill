import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/sync_service.dart';
import 'employees_screen.dart';
import 'financial_period_ledger_screen.dart';
import 'purchase_screen.dart';
import 'sales_screen.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/styled_tab_bar.dart';

class PartyManagementScreen extends StatelessWidget {
  final int initialTabIndex;
  final String? initialTabKey; // 'employees' | 'vendors' | 'clients' | 'other_parties'
  const PartyManagementScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialTabKey,
  });

  @override
  Widget build(BuildContext context) {
    final cp = Provider.of<CompanyProvider>(context);
    final isSys = cp.isSuperAdmin;

    final tabKeys = <String>[];
    final tabs = <Tab>[];
    final views = <Widget>[];

    if (isSys ||
        cp.hasPermission('hr.employees', 'view') ||
        cp.hasPermission('hr', 'read') ||
        cp.hasPermission('hr', 'manage')) {
      tabKeys.add('employees');
      tabs.add(const Tab(text: 'Employees', icon: Icon(Icons.badge_outlined)));
      views.add(const EmployeesTab());
    }
    if (isSys ||
        cp.hasPermission('purchases.vendors', 'view') ||
        cp.hasPermission('purchases', 'read') ||
        cp.hasPermission('purchases', 'manage')) {
      tabKeys.add('vendors');
      tabs.add(const Tab(text: 'Vendors', icon: Icon(Icons.business_outlined)));
      views.add(const VendorsTab());
    }
    if (isSys ||
        cp.hasPermission('sales.customers', 'view') ||
        cp.hasPermission('sales', 'read') ||
        cp.hasPermission('sales', 'manage')) {
      tabKeys.add('clients');
      tabs.add(const Tab(text: 'Clients', icon: Icon(Icons.people_alt_outlined)));
      views.add(const ClientsTab());
    }
    if (isSys ||
        cp.hasPermission('parties.other', 'view') ||
        cp.hasPermission('parties.other', 'create') ||
        cp.hasPermission('parties.other', 'edit') ||
        cp.hasPermission('settings.lookups', 'manage') ||
        cp.hasPermission('ledger.daily', 'view') ||
        cp.hasPermission('ledger.periods', 'view')) {
      tabKeys.add('other_parties');
      tabs.add(const Tab(text: 'Other Parties', icon: Icon(Icons.handshake_outlined)));
      views.add(const OtherPartiesTab());
    }

    if (tabs.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Party Management')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'You do not have permission to view any Party Management tabs.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final keyIdx = initialTabKey != null ? tabKeys.indexOf(initialTabKey!) : -1;
    final safeIdx = (keyIdx >= 0 ? keyIdx : initialTabIndex).clamp(0, tabs.length - 1);

    return DefaultTabController(
      length: tabs.length,
      initialIndex: safeIdx,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Party Management'),
          bottom: AppStyledTabBar(tabs: tabs),
        ),
        body: TabBarView(children: views),
      ),
    );
  }
}

class OtherPartiesTab extends StatefulWidget {
  const OtherPartiesTab({super.key});

  @override
  State<OtherPartiesTab> createState() => _OtherPartiesTabState();
}

class _OtherPartiesTabState extends State<OtherPartiesTab> {
  List<Map<String, dynamic>> _parties = [];
  Map<int, Map<String, dynamic>> _periodBalances = {};
  String? _activePeriodName;
  String _searchQuery = '';
  bool _isLoading = true;
  VoidCallback? _syncListener;

  @override
  void initState() {
    super.initState();
    _loadData();
    _syncListener = () {
      if (mounted) _loadData();
    };
    SyncService.dataChangeNotifier.addListener(_syncListener!);
  }

  @override
  void dispose() {
    if (_syncListener != null) {
      SyncService.dataChangeNotifier.removeListener(_syncListener!);
    }
    super.dispose();
  }

  bool _can(String action) {
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    if (cp.isReadOnly) return action == 'view';
    if (cp.isSuperAdmin) return true;
    return cp.hasPermission('parties.other', action) ||
        (action != 'view' && cp.hasPermission('settings.lookups', 'manage'));
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final list = await api.getOtherParties(includeInactive: true);
      final Map<int, Map<String, dynamic>> balMap = {};
      String? pName;
      try {
        final pResp = await api.getEntityPeriodBalances('other_party');
        if (pResp != null) {
          if (pResp['period'] is Map) {
            pName = (pResp['period'] as Map)['name']?.toString();
          }
          for (final row in (pResp['items'] as List?) ?? []) {
            if (row is Map) {
              final pid = int.tryParse(row['entity_id']?.toString() ?? '');
              if (pid != null) balMap[pid] = Map<String, dynamic>.from(row);
            }
          }
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _parties = list;
        _periodBalances = balMap;
        _activePeriodName = pName;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load Other Parties: $e')),
      );
    }
  }

  Future<void> _showAddEditDialog([Map<String, dynamic>? party]) async {
    final isEdit = party != null;
    final nameCtrl = TextEditingController(text: isEdit ? (party['name'] ?? '').toString() : '');
    final phoneCtrl = TextEditingController(text: isEdit ? (party['phone'] ?? '').toString() : '');
    final addressCtrl = TextEditingController(text: isEdit ? (party['address'] ?? '').toString() : '');
    final remarksCtrl = TextEditingController(text: isEdit ? (party['remarks'] ?? '').toString() : '');

    final List<Map<String, String>> banks = [];
    final List<Map<String, String>> upis = [];
    if (isEdit) {
      try {
        final rawB = party['bank_accounts'];
        if (rawB != null && rawB.toString().trim().startsWith('[')) {
          for (final item in jsonDecode(rawB.toString()) as List) {
            if (item is Map) {
              banks.add(item.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())));
            }
          }
        } else if (rawB != null && rawB.toString().trim().isNotEmpty) {
          banks.add({
            'bank_name': rawB.toString().trim(),
            'ac_no': '',
            'ifsc': '',
            'ac_type': 'Current',
          });
        }
      } catch (_) {}
      try {
        final rawU = party['upi_ids'];
        if (rawU != null && rawU.toString().trim().startsWith('[')) {
          for (final item in jsonDecode(rawU.toString()) as List) {
            if (item is Map) {
              upis.add(item.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())));
            }
          }
        } else if (rawU != null && rawU.toString().trim().isNotEmpty) {
          upis.add({'label': 'Primary', 'upi_id': rawU.toString().trim()});
        }
      } catch (_) {}
    }

    final coordinator = FormValidationCoordinator();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(isEdit ? 'Edit Other Party' : 'Add Other Party'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Form(
                key: coordinator.formKey,
                autovalidateMode: coordinator.autovalidateMode,
                onChanged: coordinator.onFormChanged,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: AppRequiredLegend(),
                    ),
                    ValidationSummaryBanner(coordinator: coordinator),
                    TextFormField(
                      key: const Key('other_party_name_field'),
                      controller: nameCtrl,
                      decoration: appInputDecoration(
                        label: 'Party Name',
                        required: true,
                        hintText: 'Enter party / person name',
                      ),
                      validator: (v) => AppValidators.requiredText(v, 'Party Name'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('other_party_phone_field'),
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: appInputDecoration(
                        label: 'Phone Number',
                        hintText: 'Enter phone number',
                      ),
                      validator: (v) => AppValidators.phone(v, required: false),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('other_party_address_field'),
                      controller: addressCtrl,
                      maxLines: 2,
                      decoration: appInputDecoration(
                        label: 'Address',
                        hintText: 'Enter address',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('other_party_remarks_field'),
                      controller: remarksCtrl,
                      maxLines: 2,
                      decoration: appInputDecoration(
                        label: 'Notes / Remarks (Optional)',
                        hintText: 'Enter optional notes',
                      ),
                    ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Bank Details', style: TextStyle(fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        onPressed: () {
                          setDlgState(() {
                            banks.add({
                              'bank_name': '',
                              'ac_no': '',
                              'ifsc': '',
                              'ac_type': 'Savings',
                            });
                          });
                        },
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add Bank'),
                      ),
                    ],
                  ),
                  ...banks.asMap().entries.map((entry) {
                    final i = entry.key;
                    final b = entry.value;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('Bank Account #${i + 1}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                                IconButton(
                                  icon: const Icon(Icons.remove_circle, color: Colors.red, size: 18),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  onPressed: () => setDlgState(() => banks.removeAt(i)),
                                ),
                              ],
                            ),
                            TextFormField(
                              initialValue: b['bank_name'] ?? '',
                              decoration: const InputDecoration(labelText: 'Bank Name / Holder', isDense: true),
                              onChanged: (v) => b['bank_name'] = v,
                            ),
                            TextFormField(
                              initialValue: b['ac_no'] ?? '',
                              decoration: const InputDecoration(labelText: 'Account Number', isDense: true),
                              onChanged: (v) => b['ac_no'] = v,
                            ),
                            TextFormField(
                              initialValue: b['ifsc'] ?? '',
                              decoration: const InputDecoration(labelText: 'IFSC Code', isDense: true),
                              onChanged: (v) => b['ifsc'] = v,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const Divider(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('UPI Details', style: TextStyle(fontWeight: FontWeight.bold)),
                      TextButton.icon(
                        onPressed: () => setDlgState(() => upis.add({'label': '', 'upi_id': ''})),
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Add UPI'),
                      ),
                    ],
                  ),
                  ...upis.asMap().entries.map((entry) {
                    final i = entry.key;
                    final u = entry.value;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: u['label'] ?? '',
                              decoration: const InputDecoration(labelText: 'Label', isDense: true),
                              onChanged: (v) => u['label'] = v,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              initialValue: u['upi_id'] ?? '',
                              decoration: const InputDecoration(labelText: 'UPI ID', isDense: true),
                              onChanged: (v) => u['upi_id'] = v,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.remove_circle, color: Colors.red, size: 18),
                            onPressed: () => setDlgState(() => upis.removeAt(i)),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (!await coordinator.validateAndFocus()) return;
                if (!ctx.mounted) return;
                final cleanName = nameCtrl.text.trim();
                final api = Provider.of<ApiService>(ctx, listen: false);
                final payload = {
                  'name': cleanName,
                  'phone': phoneCtrl.text.trim(),
                  'address': addressCtrl.text.trim(),
                  'remarks': remarksCtrl.text.trim(),
                  'bank_accounts': banks.isEmpty ? null : jsonEncode(banks),
                  'upi_ids': upis.isEmpty ? null : jsonEncode(upis),
                };
                try {
                  if (isEdit) {
                    await api.updateOtherParty((party['id'] as num).toInt(), payload);
                  } else {
                    await api.createOtherParty(payload);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(e.toString().replaceFirst('Exception: ', '')),
                        backgroundColor: Colors.red.shade700,
                      ),
                    );
                  }
                }
              },
              child: Text(isEdit ? 'Update' : 'Add'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    phoneCtrl.dispose();
    addressCtrl.dispose();
    remarksCtrl.dispose();
    if (saved == true) {
      await _loadData();
    }
  }

  Future<void> _deleteParty(Map<String, dynamic> party) async {
    final pid = (party['id'] as num?)?.toInt();
    if (pid == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Other Party?'),
        content: SingleChildScrollView(
          child: Text('Delete "${party['name']}"? Parties with existing ledger transactions cannot be deleted.'),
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
      final api = Provider.of<ApiService>(context, listen: false);
      await api.deleteOtherParty(pid);
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Other Party deleted'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    }
  }

  Future<void> _showDetails(Map<String, dynamic> party) async {
    final pid = (party['id'] as num?)?.toInt();
    if (pid == null) return;
    final api = Provider.of<ApiService>(context, listen: false);
    List<Map<String, dynamic>> txns = [];
    try {
      txns = await api.getPartyGeneralTransactions('other_party', pid);
    } catch (_) {}
    if (!mounted) return;

    final pBal = _periodBalances[pid];
    List<dynamic> banks = [];
    List<dynamic> upis = [];
    try {
      if ((party['bank_accounts'] ?? '').toString().trim().startsWith('[')) {
        banks = jsonDecode(party['bank_accounts'].toString()) as List;
      }
      if ((party['upi_ids'] ?? '').toString().trim().startsWith('[')) {
        upis = jsonDecode(party['upi_ids'].toString()) as List;
      }
    } catch (_) {}

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(party['name']?.toString() ?? 'Other Party'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _kv('Phone', (party['phone'] ?? '-').toString()),
                _kv('Address', (party['address'] ?? '-').toString()),
                if ((party['remarks'] ?? '').toString().trim().isNotEmpty)
                  _kv('Remarks', party['remarks'].toString()),
                if (pBal != null) ...[
                  const Divider(),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.teal.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Account Balance${_activePeriodName != null ? ' ($_activePeriodName)' : ''}',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade900),
                        ),
                        const SizedBox(height: 4),
                        _kv(
                          'Opening',
                          '${FormatService.formatCurrency((pBal['opening_balance'] as num? ?? 0).toDouble())} (${pBal['opening_direction'] == 'credit' ? 'Cr' : 'Dr'})',
                        ),
                        _kv('Debits / Outgo', FormatService.formatCurrency((pBal['total_increases'] as num? ?? 0).toDouble())),
                        _kv('Credits / Income', FormatService.formatCurrency((pBal['total_decreases'] as num? ?? 0).toDouble())),
                        _kv(
                          'Closing Balance',
                          '${FormatService.formatCurrency((pBal['closing_balance'] as num? ?? 0).toDouble())} (${pBal['closing_direction'] == 'credit' ? 'Cr' : 'Dr'})',
                        ),
                      ],
                    ),
                  ),
                ],
                if (banks.isNotEmpty) ...[
                  const Divider(),
                  const Text('Bank Accounts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ...banks.whereType<Map>().map(
                        (b) => Text(
                          '• ${b['bank_name'] ?? ''} | A/C: ${b['ac_no'] ?? ''} | IFSC: ${b['ifsc'] ?? ''}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                ],
                if (upis.isNotEmpty) ...[
                  const Divider(),
                  const Text('UPI IDs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ...upis.whereType<Map>().map(
                        (u) => Text('• ${u['label'] ?? 'UPI'}: ${u['upi_id'] ?? ''}', style: const TextStyle(fontSize: 12)),
                      ),
                ],
                const Divider(),
                Text('General Transactions (${txns.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 4),
                if (txns.isEmpty)
                  Text('No transactions recorded yet.', style: TextStyle(fontSize: 12, color: Colors.grey.shade600))
                else
                  ...txns.take(20).map((t) {
                    final isCredit = (t['txn_type'] ?? '').toString().toLowerCase() == 'credit';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${FormatService.formatDate(t['txn_date'])} • ${t['description'] ?? t['category'] ?? ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          Text(
                            '${isCredit ? 'Income +' : 'Outgo -'} ${FormatService.formatCurrency((t['total_amount'] as num? ?? 0).toDouble())}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isCredit ? Colors.green.shade700 : Colors.red.shade700,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
        actions: [
          if (Provider.of<CompanyProvider>(ctx, listen: false).hasSuperAdminAuthority ||
              Provider.of<CompanyProvider>(ctx, listen: false).hasPermission('ledger.periods', 'view') ||
              Provider.of<CompanyProvider>(ctx, listen: false).hasPermission('ledger', 'read'))
            TextButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FinancialPeriodLedgerScreen(
                      initialEntityType: 'other_party',
                      initialEntityId: pid,
                      screenTitle: '${party['name']} - Period Ledger',
                    ),
                  ),
                ).then((_) => _loadData());
              },
              icon: const Icon(Icons.account_balance_outlined, size: 16),
              label: const Text('Period Ledger'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _kv(String label, String val) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 115, child: Text('$label:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
            Expanded(child: Text(val, style: const TextStyle(fontSize: 12))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final filtered = _parties.where((p) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.trim().toLowerCase();
      return (p['name'] ?? '').toString().toLowerCase().contains(q) ||
          (p['phone'] ?? '').toString().toLowerCase().contains(q) ||
          (p['address'] ?? '').toString().toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Search Other Parties by name, phone, address...',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
              ),
              if (Provider.of<CompanyProvider>(context, listen: false).hasSuperAdminAuthority ||
                  Provider.of<CompanyProvider>(context, listen: false).hasPermission('ledger.periods', 'view') ||
                  Provider.of<CompanyProvider>(context, listen: false).hasPermission('ledger', 'read')) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FinancialPeriodLedgerScreen(
                        initialEntityType: 'other_party',
                        screenTitle: 'Other Parties Period Balances & Ledgers',
                      ),
                    ),
                  ).then((_) => _loadData()),
                  icon: const Icon(Icons.account_balance_outlined, size: 18),
                  label: const Text('Period Ledger'),
                ),
              ],
              if (_can('create')) ...[
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  key: const Key('add_other_party_btn'),
                  onPressed: () => _showAddEditDialog(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add Party'),
                ),
              ],
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
                  ? const Center(child: Text('No Other Parties found.'))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, idx) {
                        final p = filtered[idx];
                        final pid = (p['id'] as num?)?.toInt();
                        final pBal = pid != null ? _periodBalances[pid] : null;
                        final balVal = (pBal?['closing_balance'] as num?)?.toDouble() ?? 0.0;
                        final balDir = pBal?['closing_direction'] == 'credit' ? 'Cr' : 'Dr';
                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          child: ListTile(
                            onTap: () => _showDetails(p),
                            leading: CircleAvatar(
                              child: Text((p['name'] ?? 'O').toString().substring(0, 1).toUpperCase()),
                            ),
                            title: Text(p['name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              [
                                if ((p['phone'] ?? '').toString().trim().isNotEmpty) 'Ph: ${p['phone']}',
                                if ((p['address'] ?? '').toString().trim().isNotEmpty) p['address'].toString(),
                                if (pBal != null) 'Balance: ${FormatService.formatCurrency(balVal)} ($balDir)',
                              ].join(' • '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.visibility_outlined, size: 20),
                                  tooltip: 'View Details & Balance',
                                  onPressed: () => _showDetails(p),
                                ),
                                if (_can('edit'))
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                    tooltip: 'Edit Party',
                                    onPressed: () => _showAddEditDialog(p),
                                  ),
                                if (_can('delete'))
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                    tooltip: 'Delete Party',
                                    onPressed: () => _deleteParty(p),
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
  }
}
