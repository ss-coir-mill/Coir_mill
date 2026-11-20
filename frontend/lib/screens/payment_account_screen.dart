import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/transaction_service.dart';
import '../services/sync_service.dart';
import '../services/database_helper.dart';

class PaymentAccountScreen extends StatefulWidget {
  final bool autoOpenAdd;
  const PaymentAccountScreen({super.key, this.autoOpenAdd = false});

  @override
  State<PaymentAccountScreen> createState() => _PaymentAccountScreenState();
}

class _PaymentAccountScreenState extends State<PaymentAccountScreen> {
  List<Map<String, dynamic>> _accounts = [];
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
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    final data = await api.getAppConfigurations(category: 'Payment Account');
    final txnService = TransactionService();
    final dbAccounts = await txnService.getAccountsWithBalances();

    final balanceMap = <String, double>{};
    final openingMap = <String, double>{};
    for (var acc in dbAccounts) {
      final name = (acc['name'] ?? '').toString().trim().toLowerCase();
      if (name.isNotEmpty) {
        balanceMap[name] = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
        openingMap[name] = (acc['opening_balance'] as num?)?.toDouble() ?? 0.0;
      }
    }

    final merged = <Map<String, dynamic>>[];
    for (var ca in data) {
      final item = Map<String, dynamic>.from(ca);
      final nameKey = (item['name'] ?? '').toString().trim().toLowerCase();
      if (balanceMap.containsKey(nameKey)) {
        item['current_balance'] = balanceMap[nameKey];
      }
      if (openingMap.containsKey(nameKey) && item['opening_balance'] == null) {
        item['opening_balance'] = openingMap[nameKey];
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
          'name': da['name'],
          'status': (da['active'] == 1 || da['active'] == null) ? 'Active' : 'Inactive',
          'opening_balance': da['opening_balance'],
          'current_balance': da['current_balance'],
          'extra_data': jsonEncode({
            'account_type': da['type'] ?? 'Cash',
            'opening_balance': (da['opening_balance'] as num?)?.toDouble() ?? 0.0,
          }),
        });
      }
    }

    if (mounted) {
      setState(() {
        _accounts = merged;
        _isLoading = false;
      });
    }
  }

  Future<String?> _showAddEditDialog([Map<String, dynamic>? item]) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final activeAccountTypes = await api.getActivePaymentAccountTypes();

    final nameCtrl = TextEditingController(text: item?['name']);
    bool isActive = (item?['status'] ?? 'Active') == 'Active';

    Map<String, dynamic> extraData = {};
    if (item != null && item['extra_data'] != null) {
      try {
        extraData = jsonDecode(item['extra_data']);
      } catch (e) {
        // Handle json error
      }
    }

    final holderNameCtrl = TextEditingController(text: extraData['holder_name']);
    final bankNameCtrl = TextEditingController(text: extraData['bank_name']);
    final accNumberCtrl = TextEditingController(text: extraData['account_number']);
    final ifscCtrl = TextEditingController(text: extraData['ifsc']);
    final branchCtrl = TextEditingController(text: extraData['branch']);
    final double initialOpeningBal = (extraData['opening_balance'] as num?)?.toDouble() ??
        (item?['opening_balance'] as num?)?.toDouble() ??
        0.0;
    final openingBalanceCtrl = TextEditingController(text: initialOpeningBal.toStringAsFixed(2));
    
    String accType = extraData['account_type'] ??
        (item?['name']?.toString().toLowerCase().contains('cash') == true
            ? 'Petty Cash'
            : (activeAccountTypes.isNotEmpty ? activeAccountTypes.first : 'Cash'));

    // Preserve historical account type if not in active types, preventing crashes
    final availableTypes = {
      ...activeAccountTypes,
      if (accType.isNotEmpty) accType,
    }.toList();
    if (!availableTypes.contains(accType) && availableTypes.isNotEmpty) {
      accType = availableTypes.first;
    }

    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(item == null ? 'Add Payment Account' : 'Edit Payment Account'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Account Alias (Name)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: openingBalanceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Opening Balance (₹)', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: accType,
                  items: availableTypes.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                  onChanged: (val) => setDialogState(() => accType = val ?? accType),
                  decoration: const InputDecoration(labelText: 'Account Type', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                if (accType != 'Petty Cash' && accType != 'Cash') ...[
                  TextField(
                    controller: holderNameCtrl,
                    decoration: const InputDecoration(labelText: 'Account Holder Name', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bankNameCtrl,
                    decoration: const InputDecoration(labelText: 'Bank Name', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: accNumberCtrl,
                    decoration: const InputDecoration(labelText: 'Account Number', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ifscCtrl,
                    decoration: const InputDecoration(labelText: 'IFSC Code', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: branchCtrl,
                    decoration: const InputDecoration(labelText: 'Branch Name', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                ],
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Status (Active / Inactive)'),
                  value: isActive,
                  onChanged: (val) => setDialogState(() => isActive = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                final api = Provider.of<ApiService>(context, listen: false);

                final newExtraData = {
                  'holder_name': holderNameCtrl.text.trim(),
                  'bank_name': bankNameCtrl.text.trim(),
                  'account_number': accNumberCtrl.text.trim(),
                  'ifsc': ifscCtrl.text.trim(),
                  'branch': branchCtrl.text.trim(),
                  'account_type': accType,
                  'opening_balance': double.tryParse(openingBalanceCtrl.text.trim()) ?? 0.0,
                };

                final data = {
                  'category': 'Payment Account',
                  'name': nameCtrl.text.trim(),
                  'status': isActive ? 'Active' : 'Inactive',
                  'extra_data': jsonEncode(newExtraData),
                };

                try {
                  if (item == null) {
                    await api.addAppConfiguration(data);
                  } else {
                    await api.updateAppConfiguration(item['id'], data);
                  }

                  final newOpening = double.tryParse(openingBalanceCtrl.text.trim()) ?? 0.0;
                  final dbHelper = DatabaseHelper();
                  final db = await dbHelper.database;
                  final compId = db.companyId;
                  final existingAcc = await db.query(
                    'accounts',
                    where: compId != null ? 'name = ? AND (company_id = ? OR company_id IS NULL)' : 'name = ?',
                    whereArgs: compId != null ? [nameCtrl.text.trim(), compId] : [nameCtrl.text.trim()],
                    limit: 1,
                  );
                  if (existingAcc.isNotEmpty) {
                    await db.update(
                      'accounts',
                      {
                        'type': accType,
                        'opening_balance': newOpening,
                        'updated_at': DateTime.now().toIso8601String(),
                        'is_dirty': 1,
                      },
                      where: 'id = ?',
                      whereArgs: [existingAcc.first['id']],
                    );
                  } else {
                    await db.insert('accounts', {
                      'company_id': compId,
                      'name': nameCtrl.text.trim(),
                      'type': accType,
                      'opening_balance': newOpening,
                      'current_balance': newOpening,
                      'active': isActive ? 1 : 0,
                      'created_at': DateTime.now().toIso8601String(),
                      'is_dirty': 1,
                    });
                  }
                  
                  final txnService = TransactionService();
                  await txnService.recalculatePaymentAccountBalance(nameCtrl.text.trim());
                  
                  if (context.mounted) Navigator.pop(ctx, nameCtrl.text.trim());
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Error saving: $e\n\nPlease try a full app restart!')),
                    );
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (res != null) {
      _loadData();
      return res;
    }
    return null;
  }

  Future<void> _deleteAccount(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Account'),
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
    final filtered = _accounts
        .where((c) => (c['name'] ?? '').toString().toLowerCase().contains(_search.toLowerCase()))
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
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
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _isManualSyncing ? null : _manualSync,
                icon: _isManualSyncing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sync),
                label: const Text('Sync Now'),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: () async { final res = await _showAddEditDialog(); if (res == true) _loadData(); },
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
                        final currentBal = (item['current_balance'] as num?)?.toDouble() ?? 0.0;

                        Map<String, dynamic> extraData = {};
                        if (item['extra_data'] != null) {
                          try {
                            extraData = jsonDecode(item['extra_data']);
                          } catch (e) {}
                        }

                        final openBal = (item['opening_balance'] as num?)?.toDouble() ??
                            (extraData['opening_balance'] as num?)?.toDouble() ??
                            0.0;

                        final accType = extraData['account_type'] ?? (item['name'].toString().toLowerCase().contains('cash') ? 'Petty Cash' : 'Bank');
                        final isBank = accType != 'Petty Cash' && accType != 'Cash';
                        final bankStr = extraData['bank_name']?.toString().trim() ?? '';
                        final accNumStr = extraData['account_number']?.toString().trim() ?? '';
                        final holderStr = extraData['holder_name']?.toString().trim() ?? '';
                        final ifscStr = extraData['ifsc']?.toString().trim() ?? '';
                        final branchStr = extraData['branch']?.toString().trim() ?? '';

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
                                      backgroundColor: isBank ? Colors.indigo.shade100 : Colors.teal.shade100,
                                      child: Icon(
                                        isBank ? Icons.account_balance : Icons.payments,
                                        size: 20,
                                        color: isBank ? Colors.indigo.shade800 : Colors.teal.shade800,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  item['name'] ?? '',
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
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
                                              const SizedBox(width: 6),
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
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit, color: Colors.blue),
                                      tooltip: 'Edit Account',
                                      onPressed: () async { final res = await _showAddEditDialog(item); if (res == true) _loadData(); },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete, color: Colors.red),
                                      tooltip: 'Delete Account',
                                      onPressed: () => _deleteAccount(item),
                                    ),
                                  ],
                                ),
                                const Divider(height: 16),
                                if (isBank) ...[
                                  if (bankStr.isNotEmpty || accNumStr.isNotEmpty) ...[
                                    Row(
                                      children: [
                                        if (bankStr.isNotEmpty)
                                          Expanded(
                                            child: Text('Bank: $bankStr', style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                          ),
                                        if (accNumStr.isNotEmpty)
                                          Expanded(
                                            child: Text('A/C No: $accNumStr', style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                  ],
                                  if (holderStr.isNotEmpty || ifscStr.isNotEmpty || branchStr.isNotEmpty) ...[
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 4,
                                      children: [
                                        if (holderStr.isNotEmpty)
                                          Text('Holder: $holderStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                        if (ifscStr.isNotEmpty)
                                          Text('IFSC: $ifscStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                        if (branchStr.isNotEmpty)
                                          Text('Branch: $branchStr', style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                  ],
                                  if (bankStr.isEmpty && accNumStr.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Text(
                                        'Bank details not configured yet - tap edit icon to add.',
                                        style: TextStyle(fontStyle: FontStyle.italic, color: Colors.orange.shade800, fontSize: 12),
                                      ),
                                    ),
                                ],
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Opening Balance:',
                                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '₹${openBal.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 14,
                                            color: Colors.blueGrey.shade800,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          'Current Balance:',
                                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '₹${currentBal.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                            color: currentBal >= 0 ? Colors.green.shade800 : Colors.red.shade800,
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
                      },
                    ),
        ),
      ],
    );
  }
}
