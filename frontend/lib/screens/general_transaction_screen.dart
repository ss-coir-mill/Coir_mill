import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import '../services/app_update_service.dart';
import '../widgets/app_standard_dropdown.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/document_capture_helper.dart';
import '../widgets/form_validation_helper.dart';
import '../widgets/payment_splits_editor.dart';
import '../utils/employee_type_helper.dart';
import 'access_denied_screen.dart';
import 'payment_account_screen.dart';

class GeneralTransactionScreen extends StatefulWidget {
  final TransactionService? txnService;
  final ApiService? apiService;
  final Map<String, dynamic>? initialTransaction;
  const GeneralTransactionScreen({
    super.key,
    this.txnService,
    this.apiService,
    this.initialTransaction,
  });

  @override
  State<GeneralTransactionScreen> createState() => _GeneralTransactionScreenState();
}

class _GeneralTransactionScreenState extends State<GeneralTransactionScreen> {
  final _coordinator = FormValidationCoordinator();
  late final ApiService _apiService = widget.apiService ?? ApiService();
  late final TransactionService _txnService = widget.txnService ?? TransactionService();

  DateTime _txnDate = DateTime.now();
  String _txnType = 'Expense'; // 'Expense' (Debit) or 'Income' (Credit)
  String? _selectedCategory;
  final TextEditingController _particularsCtrl = TextEditingController();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  int? _selectedAccountId;
  String? _selectedAccountName;
  String? _selectedPaymentMode;
  final List<PaymentSplitEntry> _splitEntries = [];

  PickedDocumentAttachment? _pendingAttachment;
  String? _existingAttachmentPath;
  bool _removeExistingAttachment = false;

  bool _isLoading = true;
  bool _isSaving = false;
  List<Map<String, dynamic>> _accounts = [];
  List<String> _paymentModes = [];

  // Optional Party Linking (None | Employee | Purchases (Vendor) | Sales (Client) | Other Parties)
  String _selectedPartyType = 'none';
  int? _selectedPartyId;
  String? _selectedPartyName;
  bool _isLoadingParties = false;
  List<dynamic> _partyEmployees = [];
  List<dynamic> _partyVendors = [];
  List<dynamic> _partyClients = [];
  List<Map<String, dynamic>> _partyOthers = [];
  static const List<String> _defaultExpenseCategories = [
    'Office Supplies & Stationery',
    'Rent & Utilities',
    'Electricity & Water',
    'Worker Food / Tea / Snacks',
    'Travel & Conveyance',
    'Repairs & Upkeep',
    'Printing & Courier',
    'Bank Charges & Fees',
    'Legal & Professional Fees',
    'Taxes & Licenses',
    'Audit & Compliance',
    'Miscellaneous Expense',
  ];
  static const List<String> _defaultIncomeCategories = [
    'Scrap & Waste Sale',
    'Bank Interest Received',
    'Rental Income',
    'Commission & Rebates',
    'Consulting / Service Income',
    'Asset Disposal Gain',
    'Miscellaneous Income',
  ];

  final List<String> _expenseCategories = List<String>.from(_defaultExpenseCategories);
  final List<String> _incomeCategories = List<String>.from(_defaultIncomeCategories);

  void _syncUnsavedFlag() {
    if (_particularsCtrl.text.trim().isNotEmpty || _amountCtrl.text.trim().isNotEmpty) {
      AppUpdateService.registerUnsavedWork('General Transaction');
    } else {
      AppUpdateService.unregisterUnsavedWork('General Transaction');
    }
  }

  @override
  void initState() {
    super.initState();
    final init = widget.initialTransaction;
    if (init != null) {
      final rawType = (init['txn_type'] ?? '').toString().toLowerCase();
      _txnType = rawType == 'credit' ? 'Income' : 'Expense';
      final parsedDate = DateTime.tryParse((init['txn_date'] ?? '').toString().split(' ').first);
      if (parsedDate != null) _txnDate = parsedDate;
      _selectedCategory = init['category']?.toString();
      _particularsCtrl.text = (init['detail'] ?? '').toString();
      final amt = (init['amount'] as num?)?.toDouble() ?? 0.0;
      if (amt > 0) _amountCtrl.text = amt.toStringAsFixed(2);
      _refCtrl.text = (init['reference'] ?? '').toString();
      _notesCtrl.text = (init['remarks'] ?? '').toString();
      final existingPath = (init['attachment_path'] ?? '').toString().trim();
      if (existingPath.isNotEmpty) {
        _existingAttachmentPath = existingPath;
      }
    }
    _particularsCtrl.addListener(_syncUnsavedFlag);
    _amountCtrl.addListener(_syncUnsavedFlag);
    _loadInitialData();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    AppUpdateService.unregisterUnsavedWork('General Transaction');
    _particularsCtrl.removeListener(_syncUnsavedFlag);
    _amountCtrl.removeListener(_syncUnsavedFlag);
    for (final s in _splitEntries) {
      s.dispose();
    }
    _particularsCtrl.dispose();
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData({bool showLoader = true}) async {
    if (showLoader) {
      setState(() => _isLoading = true);
    }
    try {
      // 1. Fetch Accounts with balances
      final accounts = await _txnService.getAccountsWithBalances();
      
      // 2. Fetch Payment Modes from centralized lookup
      final modes = await _apiService.getActivePaymentModes();

      // 3. Fetch dynamic Expense / Income transaction categories from Settings & Config
      final List<String> expFromConfig = [];
      final List<String> incFromConfig = [];
      final List<String> legacyExp = [];
      final List<String> legacyInc = [];

      void addUnique(List<String> target, String name) {
        final trimmed = name.trim();
        if (trimmed.isEmpty) return;
        if (!target.any((e) => e.toLowerCase() == trimmed.toLowerCase())) {
          target.add(trimmed);
        }
      }

      Future<List<Map<String, dynamic>>> safeGetConfig(String category) async {
        try {
          return await _apiService.getAppConfigurations(
            category: category,
            status: 'Active',
          );
        } catch (_) {
          return const [];
        }
      }

      final expConfigs = await safeGetConfig('General Expense Category');
      for (final c in expConfigs) {
        final rowCat = (c['category'] ?? '').toString().trim().toLowerCase();
        final name = (c['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        if (rowCat == 'general expense category' || rowCat.isEmpty) {
          addUnique(expFromConfig, name);
        } else if (rowCat == 'transaction category') {
          final subcat = (c['subcategory'] ?? '').toString().toLowerCase();
          if (subcat.contains('income') || subcat.contains('credit')) {
            addUnique(legacyInc, name);
          } else {
            addUnique(legacyExp, name);
          }
        }
      }

      final incConfigs = await safeGetConfig('General Income Category');
      for (final c in incConfigs) {
        final rowCat = (c['category'] ?? '').toString().trim().toLowerCase();
        final name = (c['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        if (rowCat == 'general income category' || rowCat.isEmpty) {
          addUnique(incFromConfig, name);
        } else if (rowCat == 'transaction category') {
          final subcat = (c['subcategory'] ?? '').toString().toLowerCase();
          if (subcat.contains('income') || subcat.contains('credit')) {
            addUnique(legacyInc, name);
          } else {
            addUnique(legacyExp, name);
          }
        }
      }

      final legacyConfigs = await safeGetConfig('Transaction Category');
      for (final c in legacyConfigs) {
        final rowCat = (c['category'] ?? '').toString().trim().toLowerCase();
        final name = (c['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        if (rowCat == 'transaction category') {
          final subcat = (c['subcategory'] ?? '').toString().toLowerCase();
          if (subcat.contains('income') || subcat.contains('credit')) {
            addUnique(legacyInc, name);
          } else {
            addUnique(legacyExp, name);
          }
        }
      }

      final mergedExp = <String>[];
      if (expFromConfig.isNotEmpty) {
        for (final name in expFromConfig) {
          addUnique(mergedExp, name);
        }
      } else {
        for (final name in _defaultExpenseCategories) {
          addUnique(mergedExp, name);
        }
      }
      for (final name in legacyExp) {
        addUnique(mergedExp, name);
      }

      final mergedInc = <String>[];
      if (incFromConfig.isNotEmpty) {
        for (final name in incFromConfig) {
          addUnique(mergedInc, name);
        }
      } else {
        for (final name in _defaultIncomeCategories) {
          addUnique(mergedInc, name);
        }
      }
      for (final name in legacyInc) {
        addUnique(mergedInc, name);
      }

      if (mounted) {
        final seenAccIds = <int>{};
        final cleanAccounts = <Map<String, dynamic>>[];
        for (final a in accounts) {
          final parsedId = a['id'] is int ? a['id'] as int : int.tryParse(a['id']?.toString() ?? '');
          if (parsedId != null && seenAccIds.add(parsedId)) {
            final copy = Map<String, dynamic>.from(a);
            copy['id'] = parsedId;
            cleanAccounts.add(copy);
          }
        }
        if (cleanAccounts.isEmpty) {
          cleanAccounts.add({'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 0.0});
        }

        final seenModes = <String>{};
        final cleanModes = <String>[];
        for (final m in modes) {
          final t = m.trim();
          if (t.isNotEmpty && seenModes.add(t.toLowerCase())) {
            cleanModes.add(t);
          }
        }
        if (cleanModes.isEmpty) {
          cleanModes.addAll(['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'Cheque', 'Debit Card', 'Credit Card']);
        }

        setState(() {
          _accounts = cleanAccounts;
          _paymentModes = cleanModes;
          _expenseCategories
            ..clear()
            ..addAll(mergedExp);
          _incomeCategories
            ..clear()
            ..addAll(mergedInc);

          if (_accounts.isNotEmpty) {
            final existingAcc = _accounts.where((a) => a['id'] == _selectedAccountId).toList();
            if (existingAcc.isNotEmpty) {
              _selectedAccountName = existingAcc.first['name']?.toString();
            } else {
              final preferred = TransactionService.pickDefaultAccount(_accounts) ?? _accounts.first;
              _selectedAccountId = preferred['id'] as int?;
              _selectedAccountName = preferred['name']?.toString();
            }
          }

          if (_paymentModes.isNotEmpty) {
            if (_selectedPaymentMode == null || !_paymentModes.contains(_selectedPaymentMode)) {
              _selectedPaymentMode = _paymentModes.contains('Cash') ? 'Cash' : _paymentModes.first;
            }
          }

          final activeCats = _txnType == 'Expense' ? _expenseCategories : _incomeCategories;
          if (_selectedCategory == null || !activeCats.contains(_selectedCategory)) {
            _selectedCategory = activeCats.isNotEmpty ? activeCats.first : null;
          }

          if (_splitEntries.isEmpty) {
            _splitEntries.add(
              PaymentSplitEntry(
                paymentAccountId: _selectedAccountId,
                paymentAccountName: _selectedAccountName,
                paymentMode: _selectedPaymentMode,
              ),
            );
          }

          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_accounts.isEmpty) {
            _accounts = [
              {'id': 1, 'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 0.0},
            ];
            _selectedAccountId = 1;
            _selectedAccountName = 'Petty Cash';
          }
          if (_paymentModes.isEmpty) {
            _paymentModes = ['Cash', 'UPI', 'Bank Transfer', 'NEFT', 'RTGS', 'Cheque', 'Debit Card', 'Credit Card'];
            _selectedPaymentMode = 'Cash';
          }
          _selectedCategory ??= _txnType == 'Expense' ? _expenseCategories.first : _incomeCategories.first;
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Notice: loaded default accounting channels ($e)')),
        );
      }
    }
  }

  void _onTypeChanged(String newType) {
    if (_txnType == newType) return;
    setState(() {
      _txnType = newType;
      final currentList = _txnType == 'Expense' ? _expenseCategories : _incomeCategories;
      if (!currentList.contains(_selectedCategory)) {
        _selectedCategory = currentList.isNotEmpty ? currentList.first : null;
      }
    });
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

  Future<void> _onPartyTypeChanged(String newType) async {
    setState(() {
      _selectedPartyType = newType;
      _selectedPartyId = null;
      _selectedPartyName = null;
    });
    if (newType == 'none') return;
    setState(() => _isLoadingParties = true);
    try {
      if (newType == 'employee' && _partyEmployees.isEmpty) {
        _partyEmployees = await _apiService.getEmployees();
      } else if (newType == 'vendor' && _partyVendors.isEmpty) {
        _partyVendors = await _apiService.getVendors();
      } else if (newType == 'client' && _partyClients.isEmpty) {
        _partyClients = await _apiService.getClients();
      } else if (newType == 'other_party' && _partyOthers.isEmpty) {
        _partyOthers = await _apiService.getOtherParties();
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _isLoadingParties = false);
    }
  }

  List<Map<String, dynamic>> _activePartyItems() {
    switch (_selectedPartyType) {
      case 'employee':
        return _partyEmployees
            .whereType<Map>()
            .where((e) {
              final id = int.tryParse(e['id']?.toString() ?? '');
              if (id != null && id == _selectedPartyId) return true;
              final rawAct = e['is_active'];
              return rawAct == null || rawAct == true || rawAct == 1 || rawAct.toString().toLowerCase() == 'true';
            })
            .map((e) {
              final et = EmployeeTypeHelper.normalize(e['employee_type']);
              final name = (e['name'] ?? 'Employee #${e['id']}').toString();
              return {
                'id': int.tryParse(e['id']?.toString() ?? ''),
                'label': '$name ($et)',
              };
            })
            .where((e) => e['id'] != null)
            .toList();
      case 'vendor':
        return _partyVendors
            .whereType<Map>()
            .map((v) => {'id': int.tryParse(v['id']?.toString() ?? ''), 'label': (v['name'] ?? 'Vendor #${v['id']}').toString()})
            .where((v) => v['id'] != null)
            .toList();
      case 'client':
        return _partyClients
            .whereType<Map>()
            .map((c) => {'id': int.tryParse(c['id']?.toString() ?? ''), 'label': (c['company_name'] ?? c['name'] ?? 'Client #${c['id']}').toString()})
            .where((c) => c['id'] != null)
            .toList();
      case 'other_party':
        return _partyOthers
            .where((o) {
              final id = int.tryParse(o['id']?.toString() ?? '');
              if (id != null && id == _selectedPartyId) return true;
              final rawAct = o['is_active'];
              return rawAct == null || rawAct == true || rawAct == 1 || rawAct.toString().toLowerCase() == 'true';
            })
            .map((o) => {'id': int.tryParse(o['id']?.toString() ?? ''), 'label': (o['name'] ?? 'Other Party #${o['id']}').toString()})
            .where((o) => o['id'] != null)
            .toList();
      default:
        return [];
    }
  }

  String _partyAccountingHint() {
    final isIncome = _txnType == 'Income';
    switch (_selectedPartyType) {
      case 'employee':
        return isIncome
            ? 'Income from Employee reduces their recoverable advance balance (non-Payroll).'
            : 'Outgo to Employee increases their recoverable advance balance (non-Payroll).';
      case 'vendor':
        return isIncome
            ? 'Income from Vendor adjusts / increases vendor credit balance (no Purchase Invoice created).'
            : 'Outgo to Vendor reduces vendor payable / adds vendor advance (no Purchase Invoice created).';
      case 'client':
        return isIncome
            ? 'Income from Client reduces client receivable / records advance receipt (no Sales Invoice created).'
            : 'Outgo to Client increases client receivable / settles client credit (no Sales Invoice created).';
      case 'other_party':
        return isIncome
            ? 'Income from Other Party decreases party receivable / increases payable balance.'
            : 'Outgo to Other Party increases party receivable balance.';
      default:
        return '';
    }
  }

  Future<void> _saveTransaction() async {
    if (!await _coordinator.validateAndFocus()) return;
    if (!mounted) return;
    if (_selectedPartyType != 'none' && _selectedPartyId == null) return;

    final double enteredAmt = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final double splitTot = PaymentSplitsHelper.totalAmount(_splitEntries);
    final double amount = _splitEntries.length > 1 ? splitTot : (enteredAmt > 0 ? enteredAmt : splitTot);
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter an amount greater than 0')),
      );
      return;
    }

    if (_splitEntries.length == 1 && _splitEntries.first.amount <= 0 && enteredAmt > 0) {
      _splitEntries.first.amountCtrl.text = enteredAmt.toStringAsFixed(2);
    }

    final splitErr = PaymentSplitsHelper.validate(_splitEntries, expectedTotal: amount);
    if (splitErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(splitErr)));
      return;
    }

    final splitsPayload = PaymentSplitsHelper.toPayloadList(_splitEntries);
    final primarySplit = splitsPayload.first;

    setState(() => _isSaving = true);

    try {
      String? attachmentPath = _removeExistingAttachment ? null : _existingAttachmentPath;
      if (_pendingAttachment != null) {
        final uploaded = await _apiService.uploadLedgerAttachmentBytes(
          _pendingAttachment!.bytes,
          _pendingAttachment!.fileName,
        );
        attachmentPath = uploaded['attachment_path']?.toString();
      }

      final dateStr = DateFormat('yyyy-MM-dd').format(_txnDate);
      final debitOrCredit = _txnType == 'Income' ? 'Credit' : 'Debit';
      final refText = _refCtrl.text.trim();
      final notesText = _notesCtrl.text.trim();
      final particulars = _particularsCtrl.text.trim();
      final modeLabel = (primarySplit['payment_mode'] ?? _selectedPaymentMode ?? 'Cash').toString();

      String reference = modeLabel;
      if (refText.isNotEmpty) {
        reference = '$modeLabel - $refText';
      }

      String description = 'General $_txnType: $particulars';
      if (notesText.isNotEmpty) {
        description = '$description ($notesText)';
      }

      // Keep generated record ID within 32-bit signed INT range for MySQL `source_record_id`
      final existingRecId = widget.initialTransaction?['source_record_id'];
      final generatedRecordId = existingRecId is int
          ? existingRecId
          : (int.tryParse('${existingRecId ?? ''}') ??
              (DateTime.now().millisecondsSinceEpoch % 2000000000));

      if (splitsPayload.length > 1 || _selectedPartyType != 'none') {
        final multiPayload = <String, dynamic>{
          'txn_date': dateStr,
          'txn_type': debitOrCredit,
          'module': 'General',
          'category': _selectedCategory ?? 'General',
          'detail': particulars,
          'amount': amount,
          'reference': refText.isNotEmpty ? refText : reference,
          'description': description,
          'remarks': notesText,
          if (attachmentPath != null || _removeExistingAttachment)
            'attachment_path': attachmentPath ?? '',
          'source_module': 'GENERAL',
          'source_section': 'GENERAL_TRANSACTION',
          'source_record_id': generatedRecordId,
          'source_transaction_type': _txnType,
          if (_selectedPartyType != 'none' && _selectedPartyId != null) ...{
            'party_type': _selectedPartyType,
            'party_id': _selectedPartyId,
            'party_name': _selectedPartyName,
          },
          'payment_splits': splitsPayload,
        };
        if (widget.initialTransaction != null &&
            widget.initialTransaction!['source_record_id'] != null) {
          await _apiService.updateMultiSplitLedgerTransaction(
            generatedRecordId,
            multiPayload,
          );
        } else {
          await _apiService.createMultiSplitLedgerTransaction(multiPayload);
        }
      } else {
        await _txnService.saveTransaction(
          id: widget.initialTransaction?['id'] as int?,
          accountId: (primarySplit['payment_account_id'] as int?) ?? _selectedAccountId,
          txnDate: dateStr,
          txnType: debitOrCredit,
          module: 'General',
          category: _selectedCategory ?? 'General',
          detail: particulars,
          amount: amount,
          paymentAccount: (primarySplit['payment_account'] ?? _selectedAccountName ?? '').toString(),
          reference: reference,
          description: description,
          remarks: notesText.isEmpty ? null : notesText,
          attachmentPath: _removeExistingAttachment ? '' : attachmentPath,
          sourceModule: 'GENERAL',
          sourceSection: 'GENERAL_TRANSACTION',
          sourceRecordId: generatedRecordId,
          sourceTransactionType: _txnType,
        );
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('General $_txnType of ${FormatService.currencySymbol}${amount.toStringAsFixed(2)} saved to Daily Ledger'),
            backgroundColor: Colors.green.shade800,
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving general transaction: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);

    final canAccess = company.isSuperAdmin ||
        company.hasPermission('ledger', 'create') ||
        company.hasPermission('ledger', 'manage') ||
        company.hasModuleAccess('ledger');

    if (!canAccess) {
      return const AccessDeniedScreen(
        module: 'ledger',
        message: 'You do not have permission to record ledger transactions.',
      );
    }

    final currentCategories = _txnType == 'Expense' ? _expenseCategories : _incomeCategories;

    return CustomScaffold(
      title: 'New General Transaction',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20.0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: Card(
                    elevation: 3,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Form(
                        key: _coordinator.formKey,
                        autovalidateMode: _coordinator.autovalidateMode,
                        onChanged: _coordinator.onFormChanged,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Header Banner
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: _txnType == 'Expense'
                                        ? Colors.red.shade50
                                        : Colors.green.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    _txnType == 'Expense'
                                        ? Icons.arrow_outward
                                        : Icons.arrow_downward,
                                    color: _txnType == 'Expense'
                                        ? Colors.red.shade700
                                        : Colors.green.shade700,
                                    size: 28,
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'General Transaction Entry',
                                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Record standalone overheads, utility bills, or miscellaneous ledger entries.',
                                        style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 32),
                            const Padding(
                              padding: EdgeInsets.only(bottom: 10),
                              child: AppRequiredLegend(),
                            ),
                            ValidationSummaryBanner(coordinator: _coordinator),

                            // Transaction Type Segmented Toggle
                            const AppRequiredLabel(
                              'Transaction Type',
                              isRequired: true,
                              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<String>(
                                segments: const [
                                  ButtonSegment<String>(
                                    value: 'Expense',
                                    label: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Expense (Debit / Outflow)'),
                                    ),
                                    icon: Icon(Icons.remove_circle_outline, color: Colors.red),
                                  ),
                                  ButtonSegment<String>(
                                    value: 'Income',
                                    label: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Income (Credit / Inflow)'),
                                    ),
                                    icon: Icon(Icons.add_circle_outline, color: Colors.green),
                                  ),
                                ],
                                selected: {_txnType},
                                onSelectionChanged: (Set<String> newSelection) {
                                  _onTypeChanged(newSelection.first);
                                },
                              ),
                            ),
                            const SizedBox(height: 20),

                            // Date & Category Row
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final isWide = constraints.maxWidth > 550;
                                return isWide
                                    ? Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: _buildDatePickerField()),
                                          const SizedBox(width: 16),
                                          Expanded(child: _buildCategoryDropdown(currentCategories)),
                                        ],
                                      )
                                    : Column(
                                        children: [
                                          _buildDatePickerField(),
                                          const SizedBox(height: 16),
                                          _buildCategoryDropdown(currentCategories),
                                        ],
                                      );
                              },
                            ),
                            const SizedBox(height: 16),

                            // Particulars / Description
                            TextFormField(
                              controller: _particularsCtrl,
                              decoration: appInputDecoration(
                                label: 'Particulars / Description',
                                required: true,
                                hintText: 'e.g. Electricity bill for main unit, Office tea & refreshments',
                                prefixIcon: const Icon(Icons.description_outlined),
                              ),
                              validator: (val) => AppValidators.requiredText(val, 'Particulars / Description'),
                            ),
                            const SizedBox(height: 16),

                            // Optional Party Selector (None | Employee | Purchases | Sales | Other Parties)
                            AppStandardDropdown<String>(
                              key: const Key('gen_party_type_dropdown'),
                              value: _selectedPartyType,
                              items: const ['none', 'employee', 'vendor', 'client', 'other_party'],
                              labelText: 'Party Link (Optional)',
                              hintText: 'Select Party Link',
                              prefixIcon: Icons.groups_2_outlined,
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
                                    return 'None (Standalone General Transaction)';
                                }
                              },
                              onChanged: (v) {
                                if (v != null) _onPartyTypeChanged(v);
                              },
                            ),
                            if (_selectedPartyType != 'none') ...[
                              const SizedBox(height: 12),
                              if (_isLoadingParties)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 8),
                                  child: LinearProgressIndicator(),
                                )
                              else
                                AppStandardDropdown<int?>(
                                  key: const Key('gen_party_entity_dropdown'),
                                  value: _activePartyItems().any((it) => it['id'] == _selectedPartyId)
                                      ? _selectedPartyId
                                      : null,
                                  items: _activePartyItems()
                                      .map((it) => it['id'] as int?)
                                      .toList(),
                                  labelText: _selectedPartyType == 'employee'
                                      ? 'Select Employee'
                                      : (_selectedPartyType == 'vendor'
                                          ? 'Select Vendor'
                                          : (_selectedPartyType == 'client'
                                              ? 'Select Client'
                                              : 'Select Other Party')),
                                  hintText: 'Choose party',
                                  isRequired: true,
                                  prefixIcon: Icons.person_search_outlined,
                                  itemLabel: (id) {
                                    final hit = _activePartyItems().firstWhere(
                                      (it) => it['id'] == id,
                                      orElse: () => <String, dynamic>{},
                                    );
                                    return (hit['label'] ?? '').toString();
                                  },
                                  validator: (val) => (_selectedPartyType != 'none' && val == null)
                                      ? 'Please select a party'
                                      : null,
                                  onChanged: (val) {
                                    final hit = _activePartyItems().firstWhere(
                                      (it) => it['id'] == val,
                                      orElse: () => <String, dynamic>{},
                                    );
                                    setState(() {
                                      _selectedPartyId = val;
                                      _selectedPartyName = hit['label']?.toString();
                                    });
                                  },
                                ),
                              const SizedBox(height: 6),
                              Text(
                                _partyAccountingHint(),
                                style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade700, fontStyle: FontStyle.italic),
                              ),
                            ],
                            const SizedBox(height: 16),

                            // Amount & Multi-Account Payment Splits
                            _buildAmountField(),
                            const SizedBox(height: 16),

                            PaymentSplitsEditor(
                              keyPrefix: 'gen_txn_splits',
                              entries: _splitEntries,
                              accounts: _accounts,
                              paymentModes: _paymentModes,
                              expectedTotal: (double.tryParse(_amountCtrl.text.trim()) ?? 0.0) > 0
                                  ? double.tryParse(_amountCtrl.text.trim())
                                  : null,
                              showReference: true,
                              title: 'Payment Account(s) & Split Amounts',
                              onChanged: () {
                                final tot = PaymentSplitsHelper.totalAmount(_splitEntries);
                                if (_splitEntries.length > 1 || (tot > 0 && _amountCtrl.text.trim().isEmpty)) {
                                  _amountCtrl.text = tot.toStringAsFixed(2);
                                }
                                if (_splitEntries.isNotEmpty) {
                                  _selectedAccountId = _splitEntries.first.paymentAccountId;
                                  _selectedAccountName = _splitEntries.first.paymentAccountName;
                                  _selectedPaymentMode = _splitEntries.first.paymentMode ?? _selectedPaymentMode;
                                }
                                setState(() {});
                              },
                              onAddRow: () {
                                setState(() {
                                  final def = TransactionService.pickDefaultAccount(_accounts) ??
                                      (_accounts.isNotEmpty ? _accounts.first : <String, dynamic>{});
                                  _splitEntries.add(
                                    PaymentSplitEntry(
                                      paymentAccountId: (def['id'] as num?)?.toInt(),
                                      paymentAccountName: def['name']?.toString(),
                                      paymentMode: _selectedPaymentMode,
                                    ),
                                  );
                                });
                              },
                              onRemoveRow: (idx) {
                                setState(() {
                                  _splitEntries.removeAt(idx).dispose();
                                  if (_splitEntries.length > 1) {
                                    _amountCtrl.text = PaymentSplitsHelper.totalAmount(_splitEntries).toStringAsFixed(2);
                                  }
                                });
                              },
                            ),
                            const SizedBox(height: 16),

                            // Reference Number (Optional)
                            TextFormField(
                              controller: _refCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Reference Number (Optional)',
                                hintText: 'e.g. UTR-982342, Cheque #10293, Receipt #45',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.tag),
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Notes / Remarks (Optional)
                            TextFormField(
                              controller: _notesCtrl,
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: 'Notes / Remarks (Optional)',
                                hintText: 'Additional details or internal bookkeeping notes...',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.notes),
                              ),
                            ),
                            const SizedBox(height: 16),

                            _buildSupportingDocumentCard(),
                            const SizedBox(height: 28),

                            // Action Buttons
                            SizedBox(
                              width: double.infinity,
                              child: Wrap(
                                alignment: WrapAlignment.end,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    icon: const Icon(Icons.close),
                                    label: const Text('Cancel'),
                                    onPressed: _isSaving ? null : () => Navigator.pop(context, false),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                    ),
                                  ),
                                  ElevatedButton.icon(
                                    icon: _isSaving
                                        ? const SizedBox(
                                            width: 18,
                                            height: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(Icons.check),
                                    label: Text(_isSaving ? 'Saving...' : 'Save Transaction'),
                                    onPressed: _isSaving ? null : _saveTransaction,
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                      backgroundColor: _txnType == 'Expense'
                                          ? Colors.red.shade700
                                          : Colors.green.shade700,
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildDatePickerField() {
    return InkWell(
      onTap: _selectDate,
      child: InputDecorator(
        decoration: appInputDecoration(
          label: 'Transaction Date',
          required: true,
          prefixIcon: const Icon(Icons.calendar_today_outlined),
        ),
        child: Text(
          FormatService.formatDate(_txnDate),
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
      ),
    );
  }

  Widget _buildCategoryDropdown(List<String> categories) {
    final uniqueCats = categories.toSet().toList();
    final lookupCat = _txnType == 'Expense'
        ? 'General Expense Category'
        : 'General Income Category';
    return ContextualLookupDropdown(
      value: uniqueCats.contains(_selectedCategory) ? _selectedCategory : null,
      items: uniqueCats,
      lookupCategory: lookupCat,
      labelText: 'Category',
      isRequired: true,
      decoration: appInputDecoration(
        label: 'Category',
        required: true,
        hintText: 'Select category',
        prefixIcon: const Icon(Icons.category_outlined),
      ),
      isDense: false,
      onChanged: (val) {
        setState(() => _selectedCategory = val);
      },
      onRefreshRequested: () => _loadInitialData(showLoader: false),
      validator: (val) => AppValidators.requiredDropdown(val, 'Category'),
    );
  }

  Widget _buildAmountField() {
    return TextFormField(
      controller: _amountCtrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: appInputDecoration(
        label: 'Total Amount (${FormatService.currencySymbol})',
        required: true,
        hintText: 'Enter amount',
        prefixIcon: Icon(FormatService.currencyIcon),
      ),
      onChanged: (val) {
        final parsed = double.tryParse(val.trim()) ?? 0.0;
        if (_splitEntries.length == 1) {
          _splitEntries.first.amountCtrl.text = parsed > 0 ? parsed.toStringAsFixed(2) : '';
        }
        setState(() {});
      },
      validator: (val) => AppValidators.numberField(
        val,
        'Total Amount',
        required: true,
        allowZero: false,
      ),
    );
  }

  Future<void> _pickSupportingFile() async {
    const allowedExts = {'.pdf', '.jpg', '.jpeg', '.png', '.webp', '.gif'};
    final picked = await DocumentCaptureHelper.pickFile(context);
    if (picked == null) return;
    final ext = p.extension(picked.fileName).toLowerCase();
    if (!allowedExts.contains(ext) &&
        !picked.mimeType.startsWith('image/') &&
        picked.mimeType != 'application/pdf') {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select a PDF, JPG, PNG, or WEBP file.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }
    setState(() {
      _pendingAttachment = picked;
      _removeExistingAttachment = false;
    });
  }

  Widget _buildSupportingDocumentCard() {
    final bool hasNew = _pendingAttachment != null;
    final bool hasExisting = !hasNew &&
        !_removeExistingAttachment &&
        (_existingAttachmentPath != null && _existingAttachmentPath!.trim().isNotEmpty);
    final String existingName = hasExisting ? p.basename(_existingAttachmentPath!) : '';
    final bool existingIsImage = hasExisting && DocumentCaptureHelper.isImageFile(existingName);

    return Container(
      key: const Key('gen_txn_attachment_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: (hasNew || hasExisting) ? Colors.teal.withValues(alpha: 0.06) : Colors.grey.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: (hasNew || hasExisting) ? Colors.teal.shade300 : Colors.grey.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.attach_file,
                size: 18,
                color: (hasNew || hasExisting) ? Colors.teal.shade700 : Colors.grey.shade700,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Supporting Document (Optional — Bill / Receipt PDF or Image)',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (hasNew) ...[
            if (_pendingAttachment!.isImage) ...[
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    _pendingAttachment!.bytes,
                    height: 130,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Icon(
                  _pendingAttachment!.isImage ? Icons.image_outlined : Icons.picture_as_pdf,
                  size: 20,
                  color: Colors.teal.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_pendingAttachment!.fileName} (${DocumentCaptureHelper.formatFileSize(_pendingAttachment!.sizeBytes)})',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Preview',
                  icon: const Icon(Icons.visibility_outlined, size: 19, color: Colors.teal),
                  onPressed: () => DocumentCaptureHelper.viewDocumentBytes(
                    context,
                    bytes: _pendingAttachment!.bytes,
                    fileName: _pendingAttachment!.fileName,
                    mimeType: _pendingAttachment!.mimeType,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close, size: 19, color: Colors.red),
                  onPressed: () => setState(() {
                    _pendingAttachment = null;
                    _removeExistingAttachment = true;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ] else if (hasExisting) ...[
            Row(
              children: [
                Icon(
                  existingIsImage ? Icons.image_outlined : Icons.picture_as_pdf,
                  size: 20,
                  color: Colors.teal.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Attached: $existingName',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'View',
                  icon: const Icon(Icons.visibility_outlined, size: 19, color: Colors.teal),
                  onPressed: () async {
                    try {
                      final bytes = await _apiService.downloadMediaBytes(_existingAttachmentPath!);
                      if (mounted) {
                        await DocumentCaptureHelper.viewDocumentBytes(
                          context,
                          bytes: bytes,
                          fileName: existingName,
                          mimeType: DocumentCaptureHelper.inferMimeType(existingName),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to open document: $e'), backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.close, size: 19, color: Colors.red),
                  onPressed: () => setState(() => _removeExistingAttachment = true),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('gen_txn_choose_file_btn'),
                onPressed: _isSaving ? null : _pickSupportingFile,
                icon: const Icon(Icons.upload_file, size: 16),
                label: Text((hasNew || hasExisting) ? 'Replace File' : 'Choose File'),
              ),
              OutlinedButton.icon(
                key: const Key('gen_txn_take_photo_btn'),
                onPressed: _isSaving
                    ? null
                    : () async {
                        final res = await DocumentCaptureHelper.takePhotoWithPreview(context);
                        if (res != null && mounted) {
                          setState(() {
                            _pendingAttachment = res;
                            _removeExistingAttachment = false;
                          });
                        }
                      },
                icon: const Icon(Icons.camera_alt_outlined, size: 16),
                label: const Text('Take Photo'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

