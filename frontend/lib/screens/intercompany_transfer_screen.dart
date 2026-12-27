import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/payment_splits_editor.dart';
import 'access_denied_screen.dart';

class IntercompanyTransferScreen extends StatefulWidget {
  final ApiService? apiService;
  final TransactionService? txnService;

  const IntercompanyTransferScreen({
    super.key,
    this.apiService,
    this.txnService,
  });

  @override
  State<IntercompanyTransferScreen> createState() =>
      _IntercompanyTransferScreenState();
}

class _IntercompanyTransferScreenState
    extends State<IntercompanyTransferScreen> {
  final _coordinator = FormValidationCoordinator();
  late final ApiService _apiService = widget.apiService ?? ApiService();
  late final TransactionService _txnService =
      widget.txnService ?? TransactionService();

  DateTime _txnDate = DateTime.now();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  bool _isLoading = true;
  bool _isSaving = false;
  String? _loadError;

  String _sourceCompanyName = '';
  List<Map<String, dynamic>> _sourceAccounts = [];
  int? _selectedSourceAccountId;
  String? _selectedSourceAccountName;
  final List<PaymentSplitEntry> _sourceSplits = [];

  List<Map<String, dynamic>> _targetCompanies = [];
  int? _selectedTargetCompanyId;
  List<Map<String, dynamic>> _targetCompanyAccounts = [];
  int? _selectedTargetAccountId;
  String? _selectedTargetAccountName;
  final List<PaymentSplitEntry> _targetSplits = [];

  List<String> _paymentModes = [];
  String? _selectedPaymentMode;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    for (final s in _sourceSplits) {
      s.dispose();
    }
    for (final t in _targetSplits) {
      t.dispose();
    }
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final results = await Future.wait([
        _txnService.getAccountsWithBalances(),
        _apiService.getIntercompanyTransferTargets(),
        _apiService.getActivePaymentModes().catchError((_) => <String>[]),
      ]);

      final accounts = (results[0] as List<Map<String, dynamic>>)
          .where((a) => (a['active'] ?? 1) != 0 && (a['active'] ?? 1) != -1)
          .toList();
      final targetPayload = results[1] as Map<String, dynamic>;
      final rawCompanies =
          (targetPayload['companies'] as List?)?.cast<dynamic>() ?? const [];
      final targetCompanies = rawCompanies
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final modes = List<String>.from(results[2] as List);

      if (!mounted) return;
      setState(() {
        _sourceCompanyName =
            (targetPayload['source_company_name'] ?? '').toString().trim();
        _sourceAccounts = accounts;
        if (accounts.isNotEmpty) {
          final preferred = TransactionService.pickDefaultAccount(accounts) ?? accounts.first;
          _selectedSourceAccountId = (preferred['id'] as num?)?.toInt();
          _selectedSourceAccountName = preferred['name']?.toString();
        } else {
          _selectedSourceAccountId = null;
          _selectedSourceAccountName = null;
        }

        _targetCompanies = targetCompanies;
        _selectedTargetCompanyId = targetCompanies.isNotEmpty
            ? (targetCompanies.first['id'] as num?)?.toInt()
            : null;

        final rawModes = modes.isNotEmpty
            ? modes
            : [
                'Bank Transfer',
                'NEFT',
                'RTGS',
                'IMPS',
                'UPI',
                'Cash',
                'Cheque',
              ];
        final uniqueModes = <String>[];
        for (final m in rawModes) {
          final clean = m.trim();
          if (clean.isNotEmpty && !uniqueModes.contains(clean)) {
            uniqueModes.add(clean);
          }
        }
        _paymentModes = uniqueModes.isNotEmpty
            ? uniqueModes
            : [
                'Bank Transfer',
                'NEFT',
                'RTGS',
                'IMPS',
                'UPI',
                'Cash',
                'Cheque',
              ];
        _selectedPaymentMode = _paymentModes.first;
        if (_sourceSplits.isEmpty && _sourceAccounts.isNotEmpty) {
          _sourceSplits.add(
            PaymentSplitEntry(
              paymentAccountId: _selectedSourceAccountId,
              paymentAccountName: _selectedSourceAccountName,
              paymentMode: _selectedPaymentMode,
            ),
          );
        }
        _syncTargetCompanyAccounts(_selectedTargetCompanyId);
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _syncTargetCompanyAccounts(
    int? targetCompanyId, {
    bool resetTargetSplits = true,
  }) {
    if (targetCompanyId == null) {
      _targetCompanyAccounts = [];
      _selectedTargetAccountId = null;
      _selectedTargetAccountName = null;
      for (final t in _targetSplits) {
        t.dispose();
      }
      _targetSplits.clear();
      return;
    }
    final company = _targetCompanies.firstWhere(
      (c) => (c['id'] as num?)?.toInt() == targetCompanyId,
      orElse: () => <String, dynamic>{},
    );
    final isSameCompany = company['is_current_company'] == true;
    final srcAccIds = _sourceSplits
        .map((s) => s.paymentAccountId)
        .whereType<int>()
        .toSet();
    if (srcAccIds.isEmpty && _selectedSourceAccountId != null) {
      srcAccIds.add(_selectedSourceAccountId!);
    }
    final srcCommonKeys = _sourceAccounts
        .where((a) => srcAccIds.contains((a['id'] as num?)?.toInt()))
        .map(TransactionService.getCommonAccountKey)
        .where((k) => k.isNotEmpty)
        .toSet();

    final rawAccs =
        (company['payment_accounts'] as List?)?.cast<dynamic>() ?? const [];
    final parsedAccs = rawAccs
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((a) {
          if ((a['name'] ?? '').toString().trim().isEmpty) return false;
          final tid = (a['id'] as num?)?.toInt();
          if (isSameCompany && tid != null && srcAccIds.contains(tid)) {
            return false;
          }
          final tKey = TransactionService.getCommonAccountKey(a);
          if (tKey.isNotEmpty && srcCommonKeys.contains(tKey)) {
            return false;
          }
          return true;
        })
        .toList();
    _targetCompanyAccounts = parsedAccs;
    if (parsedAccs.isEmpty) {
      _selectedTargetAccountId = null;
      _selectedTargetAccountName = null;
      for (final t in _targetSplits) {
        t.dispose();
      }
      _targetSplits.clear();
    } else {
      final preferred =
          TransactionService.pickDefaultAccount(parsedAccs) ?? parsedAccs.first;
      final validIds = parsedAccs
          .map((a) => (a['id'] as num?)?.toInt())
          .whereType<int>()
          .toSet();

      if (resetTargetSplits || _targetSplits.isEmpty) {
        _selectedTargetAccountId = (preferred['id'] as num?)?.toInt();
        _selectedTargetAccountName = preferred['name']?.toString();
        for (final t in _targetSplits) {
          t.dispose();
        }
        _targetSplits.clear();
        final amtText = (double.tryParse(_amountCtrl.text.trim()) ?? 0.0) > 0
            ? (double.parse(_amountCtrl.text.trim())).toStringAsFixed(2)
            : '';
        _targetSplits.add(
          PaymentSplitEntry(
            paymentAccountId: _selectedTargetAccountId,
            paymentAccountName: _selectedTargetAccountName,
            initialAmount: amtText,
            paymentMode: _selectedPaymentMode,
          ),
        );
      } else {
        for (final t in _targetSplits) {
          if (t.paymentAccountId == null || !validIds.contains(t.paymentAccountId)) {
            t.paymentAccountId = (preferred['id'] as num?)?.toInt();
            t.paymentAccountName = preferred['name']?.toString();
          }
        }
        _selectedTargetAccountId = _targetSplits.first.paymentAccountId;
        _selectedTargetAccountName = _targetSplits.first.paymentAccountName;
      }
    }
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _txnDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && picked != _txnDate) {
      setState(() => _txnDate = picked);
    }
  }

  Future<void> _submitTransfer() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;

    final double enteredAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final double splitTot = PaymentSplitsHelper.totalAmount(_sourceSplits);
    final double amount = _sourceSplits.length > 1 ? splitTot : (enteredAmt > 0 ? enteredAmt : splitTot);
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter an amount greater than 0')),
      );
      return;
    }

    if (_sourceSplits.length == 1 && _sourceSplits.first.amount <= 0 && enteredAmt > 0) {
      _sourceSplits.first.amountCtrl.text = enteredAmt.toStringAsFixed(2);
    }

    final splitErr = PaymentSplitsHelper.validate(_sourceSplits, expectedTotal: amount);
    if (splitErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(splitErr)));
      return;
    }

    if (_selectedTargetCompanyId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a destination company in the same organization'),
        ),
      );
      return;
    }

    if (_targetSplits.length == 1 && _targetSplits.first.amount <= 0 && amount > 0) {
      _targetSplits.first.amountCtrl.text = amount.toStringAsFixed(2);
    }

    final tgtSplitErr = PaymentSplitsHelper.validate(_targetSplits, expectedTotal: amount);
    if (tgtSplitErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Receiver Payment Details: $tgtSplitErr')));
      return;
    }

    final splitsPayload = PaymentSplitsHelper.toPayloadList(_sourceSplits);
    final firstSplit = splitsPayload.first;
    final targetSplitsPayload = PaymentSplitsHelper.toPayloadList(_targetSplits);
    final firstTargetSplit = targetSplitsPayload.first;
    final effectiveSrcMode = (firstSplit['payment_mode'] ?? _selectedPaymentMode)?.toString();
    final effectiveTgtMode = (firstTargetSplit['payment_mode'] ?? effectiveSrcMode)?.toString();

    setState(() => _isSaving = true);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_txnDate);
      final res = await _apiService.createIntercompanyTransfer(
        targetCompanyId: _selectedTargetCompanyId!,
        sourceAccountId: (firstSplit['payment_account_id'] as int?) ?? _selectedSourceAccountId,
        sourceAccountName: (firstSplit['payment_account'] ?? _selectedSourceAccountName)?.toString(),
        sourceSplits: splitsPayload,
        targetAccountId: (firstTargetSplit['payment_account_id'] as int?) ?? _selectedTargetAccountId,
        targetAccountName: (firstTargetSplit['payment_account'] ?? _selectedTargetAccountName)?.toString(),
        targetPaymentMode: effectiveTgtMode,
        targetSplits: targetSplitsPayload,
        amount: amount,
        txnDate: dateStr,
        paymentMode: effectiveSrcMode,
        reference: _refCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
      );

      if (!mounted) return;
      final targetName =
          (res['target_company_name'] ?? 'Destination Company').toString();
      final targetAccName =
          (res['target_account_name'] ?? _selectedTargetAccountName ?? '')
              .toString();
      final ref = (res['transfer_ref'] ?? '').toString();
      final newBal = (res['source_new_balance'] as num?)?.toDouble();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['is_same_company'] == true
                ? 'Transferred ${FormatService.currencySymbol}${amount.toStringAsFixed(2)} to ${targetAccName.isNotEmpty ? targetAccName : targetName}'
                    '${ref.isNotEmpty ? ' (Ref: $ref)' : ''}'
                    '${newBal != null ? ' • Source Balance: ${FormatService.currencySymbol}${newBal.toStringAsFixed(2)}' : ''}'
                : 'Transferred ${FormatService.currencySymbol}${amount.toStringAsFixed(2)} to $targetName'
                    '${targetAccName.isNotEmpty ? ' ($targetAccName)' : ''}'
                    '${ref.isNotEmpty ? ' (Ref: $ref)' : ''}'
                    '${newBal != null ? ' • New Balance: ${FormatService.currencySymbol}${newBal.toStringAsFixed(2)}' : ''}',
          ),
          backgroundColor: Colors.green.shade700,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final allowed = !company.isReadOnly &&
        (company.isSuperAdmin ||
            company.hasPermission('ledger.intercompany', 'transfer'));
    if (!allowed) {
      return const AccessDeniedScreen(
        module: 'Transaction Between Companies',
        action: 'transfer',
      );
    }

    final activeCompanyLabel = _sourceCompanyName.isNotEmpty
        ? _sourceCompanyName
        : company.displayCompanyName;
    final selectedTargetObj = _targetCompanies.firstWhere(
      (c) => (c['id'] as num?)?.toInt() == _selectedTargetCompanyId,
      orElse: () => <String, dynamic>{},
    );
    final selectedTargetName = (selectedTargetObj['name'] ?? '').toString().trim();
    final targetCompanyHeaderLabel = selectedTargetName.isNotEmpty
        ? (selectedTargetObj['is_current_company'] == true
            ? '$selectedTargetName (This Company)'
            : selectedTargetName)
        : 'Select Company';

    return CustomScaffold(
      title: 'Transaction Between Companies',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.error_outline,
                            size: 48, color: Colors.red.shade400),
                        const SizedBox(height: 12),
                        Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 14),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _loadInitialData,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : Form(
                  key: _coordinator.formKey,
                  autovalidateMode: _coordinator.autovalidateMode,
                  onChanged: _coordinator.onFormChanged,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: AppRequiredLegend(),
                        ),
                        ValidationSummaryBanner(coordinator: _coordinator),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.indigo.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.indigo.shade200),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.privacy_tip_outlined,
                                  color: Colors.indigo.shade700, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Send funds from a Payment Account in $activeCompanyLabel to a selected bank Payment Account of another active company within the same Organization. Both Daily Ledgers are updated automatically, while destination company balances and bank details remain hidden.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: Colors.indigo.shade900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 1. Transfer Date & 2. Total Transfer Amount
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                InkWell(
                                  key: const Key('ict_transfer_date_field'),
                                  onTap: _selectDate,
                                  child: InputDecorator(
                                    decoration: appInputDecoration(
                                      label: 'Transfer Date',
                                      required: true,
                                      prefixIcon: const Icon(Icons.calendar_today),
                                    ),
                                    child: Text(
                                      FormatService.formatDate(_txnDate),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextFormField(
                                  key: const Key('ict_total_amount_field'),
                                  controller: _amountCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                        RegExp(r'^\d*\.?\d{0,2}')),
                                  ],
                                  decoration: appInputDecoration(
                                    label: 'Total Transfer Amount (${FormatService.currencySymbol})',
                                    required: true,
                                    hintText: 'Enter total amount to transfer',
                                    prefixIcon: Icon(FormatService.currencyIcon),
                                  ),
                                  onChanged: (val) {
                                    final parsed =
                                        double.tryParse(val.trim()) ?? 0.0;
                                    final formatted = parsed > 0
                                        ? parsed.toStringAsFixed(2)
                                        : '';
                                    if (_sourceSplits.length == 1) {
                                      _sourceSplits.first.amountCtrl.text =
                                          formatted;
                                    }
                                    if (_targetSplits.length == 1) {
                                      _targetSplits.first.amountCtrl.text =
                                          formatted;
                                    }
                                    setState(() {});
                                  },
                                  validator: (v) {
                                    final parsed =
                                        double.tryParse((v ?? '').trim());
                                    if (parsed == null || parsed <= 0) {
                                      return 'Enter a valid amount greater than 0';
                                    }
                                    return null;
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 3. From : Company Name -> Payment details
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.outbound_outlined,
                                        color: Colors.red.shade700, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'From : $activeCompanyLabel',
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (_sourceAccounts.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.orange.shade50,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: Colors.orange.shade200),
                                    ),
                                    child: const Text(
                                      'No active payment accounts found for this company.',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  )
                                else
                                  PaymentSplitsEditor(
                                    keyPrefix: 'ict_src_splits',
                                    entries: _sourceSplits,
                                    accounts: _sourceAccounts,
                                    paymentModes: _paymentModes,
                                    expectedTotal: (double.tryParse(
                                                    _amountCtrl.text.trim()) ??
                                                0.0) >
                                            0
                                        ? double.tryParse(
                                            _amountCtrl.text.trim())
                                        : null,
                                    showPaymentMode: true,
                                    showReference: true,
                                    title: 'Payment details',
                                    onChanged: () {
                                      final tot =
                                          PaymentSplitsHelper.totalAmount(
                                              _sourceSplits);
                                      if (_sourceSplits.length > 1 ||
                                          (tot > 0 &&
                                              _amountCtrl.text
                                                  .trim()
                                                  .isEmpty)) {
                                        _amountCtrl.text =
                                            tot.toStringAsFixed(2);
                                        if (_targetSplits.length == 1 &&
                                            tot > 0) {
                                          _targetSplits.first.amountCtrl.text =
                                              tot.toStringAsFixed(2);
                                        }
                                      }
                                      if (_sourceSplits.isNotEmpty) {
                                        _selectedSourceAccountId =
                                            _sourceSplits
                                                .first.paymentAccountId;
                                        _selectedSourceAccountName =
                                            _sourceSplits
                                                .first.paymentAccountName;
                                        _selectedPaymentMode =
                                            _sourceSplits.first.paymentMode ??
                                                _selectedPaymentMode;
                                      }
                                      _syncTargetCompanyAccounts(
                                        _selectedTargetCompanyId,
                                        resetTargetSplits: false,
                                      );
                                      setState(() {});
                                    },
                                    onAddRow: () {
                                      setState(() {
                                        final def = TransactionService
                                                .pickDefaultAccount(
                                                    _sourceAccounts) ??
                                            (_sourceAccounts.isNotEmpty
                                                ? _sourceAccounts.first
                                                : <String, dynamic>{});
                                        _sourceSplits.add(
                                          PaymentSplitEntry(
                                            paymentAccountId:
                                                (def['id'] as num?)?.toInt(),
                                            paymentAccountName:
                                                def['name']?.toString(),
                                            paymentMode: _selectedPaymentMode,
                                          ),
                                        );
                                      });
                                    },
                                    onRemoveRow: (idx) {
                                      setState(() {
                                        _sourceSplits.removeAt(idx).dispose();
                                        if (_sourceSplits.length > 1) {
                                          _amountCtrl.text =
                                              PaymentSplitsHelper.totalAmount(
                                                      _sourceSplits)
                                                  .toStringAsFixed(2);
                                        }
                                        _syncTargetCompanyAccounts(
                                          _selectedTargetCompanyId,
                                          resetTargetSplits: false,
                                        );
                                      });
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 4. To : Company Name -> Payment Details
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.move_to_inbox_outlined,
                                        color: Colors.teal.shade700, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'To : $targetCompanyHeaderLabel',
                                        style: const TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (_targetCompanies.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.shade50,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: Colors.amber.shade300),
                                    ),
                                    child: const Text(
                                      'No other active companies available in this Organization.',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  )
                                else
                                  DropdownButtonFormField<int>(
                                    key: const Key('ict_target_company_dropdown'),
                                    initialValue: _selectedTargetCompanyId,
                                    isExpanded: true,
                                    decoration: appInputDecoration(
                                      label: 'To Company (Same Organization)',
                                      required: true,
                                      hintText: 'Select destination company',
                                      prefixIcon: const Icon(Icons.business),
                                    ),
                                    items: _targetCompanies.map((c) {
                                      final id = (c['id'] as num?)?.toInt();
                                      final name =
                                          (c['name'] ?? 'Company').toString();
                                      final code = (c['code'] ?? '').toString();
                                      final isSelf =
                                          c['is_current_company'] == true;
                                      final baseName = code.isNotEmpty
                                          ? '$name ($code)'
                                          : name;
                                      return DropdownMenuItem<int>(
                                        value: id,
                                        child: Text(
                                          isSelf
                                              ? '$baseName (This Company)'
                                              : baseName,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: (val) => setState(() {
                                      _selectedTargetCompanyId = val;
                                      _syncTargetCompanyAccounts(val);
                                    }),
                                    validator: (v) => v == null
                                        ? 'Select a destination company'
                                        : null,
                                  ),
                                if (_selectedTargetCompanyId != null) ...[
                                  const SizedBox(height: 14),
                                  if (_targetCompanyAccounts.isEmpty)
                                    Container(
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.shade50,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                            color: Colors.orange.shade200),
                                      ),
                                      child: const Text(
                                        'No active bank payment accounts found for the selected receiver company.',
                                        style: TextStyle(fontSize: 13),
                                      ),
                                    )
                                  else
                                    PaymentSplitsEditor(
                                      key: ValueKey(
                                          'target_acc_${_selectedTargetCompanyId ?? 'none'}'),
                                      keyPrefix: 'ict_tgt_splits',
                                      entries: _targetSplits,
                                      accounts: _targetCompanyAccounts,
                                      paymentModes: _paymentModes,
                                      expectedTotal: (double.tryParse(
                                                      _amountCtrl.text.trim()) ??
                                                  0.0) >
                                              0
                                          ? double.tryParse(
                                              _amountCtrl.text.trim())
                                          : null,
                                      showPaymentMode: true,
                                      showReference: true,
                                      title: 'Payment Details',
                                      onChanged: () {
                                        if (_targetSplits.isNotEmpty) {
                                          _selectedTargetAccountId =
                                              _targetSplits
                                                  .first.paymentAccountId;
                                          _selectedTargetAccountName =
                                              _targetSplits
                                                  .first.paymentAccountName;
                                        }
                                        setState(() {});
                                      },
                                      onAddRow: () {
                                        setState(() {
                                          final def = TransactionService
                                                  .pickDefaultAccount(
                                                      _targetCompanyAccounts) ??
                                              (_targetCompanyAccounts.isNotEmpty
                                                  ? _targetCompanyAccounts.first
                                                  : <String, dynamic>{});
                                          _targetSplits.add(
                                            PaymentSplitEntry(
                                              paymentAccountId:
                                                  (def['id'] as num?)?.toInt(),
                                              paymentAccountName:
                                                  def['name']?.toString(),
                                              paymentMode:
                                                  _selectedPaymentMode,
                                            ),
                                          );
                                        });
                                      },
                                      onRemoveRow: (idx) {
                                        setState(() {
                                          _targetSplits.removeAt(idx).dispose();
                                          if (_targetSplits.isNotEmpty) {
                                            _selectedTargetAccountId =
                                                _targetSplits
                                                    .first.paymentAccountId;
                                            _selectedTargetAccountName =
                                                _targetSplits
                                                    .first.paymentAccountName;
                                          }
                                        });
                                      },
                                    ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),

                        // 5. Additional Transfer Notes / Reference
                        Card(
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TextFormField(
                                  controller: _refCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Reference No. (Optional)',
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.tag),
                                    hintText: 'Auto-generated if left blank',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextFormField(
                                  controller: _notesCtrl,
                                  maxLines: 2,
                                  decoration: const InputDecoration(
                                    labelText: 'Notes / Narration (Optional)',
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.notes),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),

                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: ElevatedButton.icon(
                            onPressed: (_isSaving ||
                                    _sourceAccounts.isEmpty ||
                                    _targetCompanies.isEmpty ||
                                    _targetCompanyAccounts.isEmpty)
                                ? null
                                : _submitTransfer,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.send_rounded),
                            label: Text(
                              _isSaving
                                  ? 'Processing Transfer...'
                                  : 'Send Amount & Update Both Ledgers',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.indigo.shade700,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
