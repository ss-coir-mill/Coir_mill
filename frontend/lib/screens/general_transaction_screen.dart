import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../services/transaction_service.dart';
import '../widgets/contextual_lookup_dropdown.dart';
import '../widgets/custom_scaffold.dart';
import 'access_denied_screen.dart';
import 'payment_account_screen.dart';

class GeneralTransactionScreen extends StatefulWidget {
  final TransactionService? txnService;
  final ApiService? apiService;
  const GeneralTransactionScreen({super.key, this.txnService, this.apiService});

  @override
  State<GeneralTransactionScreen> createState() => _GeneralTransactionScreenState();
}

class _GeneralTransactionScreenState extends State<GeneralTransactionScreen> {
  final _formKey = GlobalKey<FormState>();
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

  bool _isLoading = true;
  bool _isSaving = false;
  List<Map<String, dynamic>> _accounts = [];
  List<String> _paymentModes = [];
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

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _particularsCtrl.dispose();
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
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
          if (subcat.contains('income')) {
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
          if (subcat.contains('income')) {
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
          if (subcat.contains('income')) {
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
              // Default to Petty Cash or first account
              final petty = _accounts.firstWhere(
                (a) => (a['name']?.toString().toLowerCase().contains('petty') ?? false),
                orElse: () => _accounts.first,
              );
              _selectedAccountId = petty['id'] as int?;
              _selectedAccountName = petty['name']?.toString();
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

  Future<void> _saveTransaction() async {
    if (!_formKey.currentState!.validate()) return;

    if (_selectedAccountId == null || _selectedAccountName == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a payment account')),
      );
      return;
    }

    if (_selectedPaymentMode == null || _selectedPaymentMode!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a payment mode')),
      );
      return;
    }

    final amount = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter an amount greater than 0')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_txnDate);
      final debitOrCredit = _txnType == 'Income' ? 'Credit' : 'Debit';
      final refText = _refCtrl.text.trim();
      final notesText = _notesCtrl.text.trim();
      final particulars = _particularsCtrl.text.trim();

      String reference = _selectedPaymentMode!;
      if (refText.isNotEmpty) {
        reference = '$_selectedPaymentMode - $refText';
      }

      String description = 'General $_txnType: $particulars';
      if (notesText.isNotEmpty) {
        description = '$description ($notesText)';
      }

      // Keep generated record ID within 32-bit signed INT range for MySQL `source_record_id`
      final generatedRecordId = DateTime.now().millisecondsSinceEpoch % 2000000000;

      await _txnService.saveTransaction(
        accountId: _selectedAccountId,
        txnDate: dateStr,
        txnType: debitOrCredit,
        module: 'General',
        category: _selectedCategory ?? 'General',
        detail: particulars,
        amount: amount,
        paymentAccount: _selectedAccountName!,
        reference: reference,
        description: description,
        sourceModule: 'GENERAL',
        sourceSection: 'GENERAL_TRANSACTION',
        sourceRecordId: generatedRecordId,
        sourceTransactionType: _txnType,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('General $_txnType of ₹${amount.toStringAsFixed(2)} saved to Daily Ledger'),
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
                        key: _formKey,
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

                            // Transaction Type Segmented Toggle
                            const Text(
                              'Transaction Type *',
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
                              decoration: const InputDecoration(
                                labelText: 'Particulars / Description *',
                                hintText: 'e.g. Electricity bill for main unit, Office tea & refreshments',
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.description_outlined),
                              ),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) {
                                  return 'Particulars / Description is required';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 16),

                            // Amount & Payment Mode Row
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final isWide = constraints.maxWidth > 550;
                                return isWide
                                    ? Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: _buildAmountField()),
                                          const SizedBox(width: 16),
                                          Expanded(child: _buildPaymentModeDropdown()),
                                        ],
                                      )
                                    : Column(
                                        children: [
                                          _buildAmountField(),
                                          const SizedBox(height: 16),
                                          _buildPaymentModeDropdown(),
                                        ],
                                      );
                              },
                            ),
                            const SizedBox(height: 16),

                            // Payment Account Dropdown
                            _buildPaymentAccountDropdown(),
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
        decoration: const InputDecoration(
          labelText: 'Transaction Date *',
          border: OutlineInputBorder(),
          prefixIcon: Icon(Icons.calendar_today_outlined),
        ),
        child: Text(
          DateFormat('dd MMMM yyyy').format(_txnDate),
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
      decoration: const InputDecoration(
        labelText: 'Category *',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.category_outlined),
      ),
      isDense: false,
      onChanged: (val) {
        setState(() => _selectedCategory = val);
      },
      onRefreshRequested: _loadInitialData,
      validator: (val) {
        if (val == null || val.isEmpty) {
          return 'Please select a category';
        }
        return null;
      },
    );
  }

  Widget _buildAmountField() {
    return TextFormField(
      controller: _amountCtrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(
        labelText: 'Amount (₹) *',
        hintText: '0.00',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.currency_rupee),
      ),
      validator: (val) {
        if (val == null || val.trim().isEmpty) {
          return 'Amount is required';
        }
        final parsed = double.tryParse(val.trim());
        if (parsed == null || parsed <= 0) {
          return 'Enter an amount greater than 0';
        }
        return null;
      },
    );
  }

  Widget _buildPaymentModeDropdown() {
    final uniqueModes = _paymentModes.toSet().toList();
    return ContextualLookupDropdown(
      value: uniqueModes.contains(_selectedPaymentMode) ? _selectedPaymentMode : null,
      items: uniqueModes,
      lookupCategory: 'Payment Mode',
      decoration: const InputDecoration(
        labelText: 'Payment Mode *',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.payment_outlined),
      ),
      isDense: false,
      onChanged: (val) {
        setState(() => _selectedPaymentMode = val);
      },
      onRefreshRequested: _loadInitialData,
      validator: (val) {
        if (val == null || val.isEmpty) {
          return 'Please select a payment mode';
        }
        return null;
      },
    );
  }

  Widget _buildPaymentAccountDropdown() {
    final company = Provider.of<CompanyProvider>(context);
    final canAddAccount = !company.isReadOnly &&
        (company.isSuperAdmin ||
            company.hasPermission('ledger.accounts', 'manage') ||
            company.hasLookupPermission('Payment Account', 'create'));
    final validIds = _accounts.map((a) => a['id']).whereType<int>().toSet();
    final dropdown = DropdownButtonFormField<int>(
      initialValue: validIds.contains(_selectedAccountId) ? _selectedAccountId : null,
      decoration: const InputDecoration(
        labelText: 'Payment Account (Cash / Bank) *',
        border: OutlineInputBorder(),
        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
      ),
      isExpanded: true,
      items: _accounts.map((acc) {
        final accId = acc['id'] as int;
        final name = acc['name']?.toString() ?? 'Account #$accId';
        final type = acc['type']?.toString() ?? 'Cash';
        final bal = (acc['current_balance'] as num?)?.toDouble() ??
            (acc['balance'] as num?)?.toDouble() ??
            0.0;
        return DropdownMenuItem<int>(
          value: accId,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '$name • $type',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              Text(
                '₹${bal.toStringAsFixed(2)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: bal >= 0 ? Colors.green.shade700 : Colors.red.shade700,
                ),
              ),
            ],
          ),
        );
      }).toList(),
      onChanged: (id) {
        if (id != null) {
          final found = _accounts.firstWhere((a) => a['id'] == id, orElse: () => {});
          setState(() {
            _selectedAccountId = id;
            _selectedAccountName = found['name']?.toString();
          });
        }
      },
      validator: (val) {
        if (val == null) {
          return 'Please select a payment account';
        }
        return null;
      },
    );

    if (!canAddAccount) return dropdown;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: dropdown),
        const SizedBox(width: 8),
        Tooltip(
          message: 'Add / Manage Payment Account in Settings & Config',
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                side: BorderSide(color: Colors.teal.shade300),
                foregroundColor: Colors.teal.shade700,
              ),
              onPressed: () async {
                final created = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PaymentAccountScreen(autoOpenAdd: true),
                  ),
                );
                await _loadInitialData();
                if (created != null && created.trim().isNotEmpty && mounted) {
                  final match = _accounts.where(
                    (a) => (a['name'] ?? '').toString().trim().toLowerCase() == created.trim().toLowerCase(),
                  );
                  if (match.isNotEmpty) {
                    setState(() {
                      _selectedAccountId = match.first['id'] as int?;
                      _selectedAccountName = match.first['name']?.toString();
                    });
                  }
                }
              },
              child: const Icon(Icons.add_circle_outline),
            ),
          ),
        ),
      ],
    );
  }
}

