import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../services/transaction_service.dart';
import '../services/api_service.dart';
import '../providers/company_provider.dart';
import 'access_denied_screen.dart';

class DailyLedgerScreen extends StatefulWidget {
  const DailyLedgerScreen({super.key});

  @override
  State<DailyLedgerScreen> createState() => _DailyLedgerScreenState();
}

class _DailyLedgerScreenState extends State<DailyLedgerScreen> {
  final TransactionService _txnService = TransactionService();
  List<Map<String, dynamic>> _transactions = [];
  Map<String, dynamic> _reportData = {};
  List<Map<String, dynamic>> _paymentAccounts = [];
  List<Map<String, dynamic>> _accountsWithBalances = [];
  Map<String, String> _employeeNames = {};
  bool _isLoading = true;

  // Filters
  DateTime? _fromDate;
  DateTime? _toDate;
  String? _selectedAccount;
  String? _selectedTxnType;
  String? _selectedModule;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      _paymentAccounts = await api.getAppConfigurations(category: 'Payment Account');
      _accountsWithBalances = await _txnService.getAccountsWithBalances();
      
      final emps = await api.getEmployees();
      final newEmpNames = <String, String>{};
      for (var emp in emps) {
        newEmpNames[emp['id'].toString()] = emp['name'].toString();
      }
      
      final fromStr = _fromDate != null ? DateFormat('yyyy-MM-dd').format(_fromDate!) : null;
      final toStr = _toDate != null ? DateFormat('yyyy-MM-dd').format(_toDate!) : null;
      
      final txns = await _txnService.getTransactions(
        fromDate: fromStr,
        toDate: toStr,
        paymentAccount: _selectedAccount,
        txnType: _selectedTxnType,
        module: _selectedModule,
      );
      
      final rData = await _txnService.getFinancialReportData(
        fromDate: fromStr,
        toDate: toStr,
      );
      
      if (mounted) {
        setState(() {
          _transactions = txns;
          _reportData = rData;
          _employeeNames = newEmpNames;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading ledger: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showAddTransactionDialog() {
    showDialog(
      context: context,
      builder: (context) => TransactionDialog(
        paymentAccounts: _paymentAccounts.map((e) => e['name'].toString()).toList(),
        accountsList: _accountsWithBalances,
      ),
    ).then((value) {
      if (value == true) _loadData();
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

    double totalDebit = 0;
    double totalCredit = 0;
    
    for (var txn in _transactions) {
      final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
      if (txn['txn_type'] == 'Debit') totalDebit += amount;
      if (txn['txn_type'] == 'Credit') totalCredit += amount;
    }
    double balance = totalCredit - totalDebit;

    double pettyCashBal = 0.0;
    try {
      final pc = _paymentAccounts.firstWhere((e) => e['name'] == 'Petty Cash', orElse: () => <String, dynamic>{});
      if (pc.isNotEmpty) pettyCashBal = (pc['current_balance'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {}

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Daily Ledger & Reports'),
          actions: [
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: pettyCashBal >= 0 ? Colors.green.shade100 : Colors.red.shade100,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: pettyCashBal >= 0 ? Colors.green : Colors.red, width: 1.5),
                  ),
                  child: Text(
                    'Petty Cash: ₹${pettyCashBal.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: pettyCashBal >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(icon: const Icon(Icons.refresh), onPressed: _loadData),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.account_balance_wallet), text: 'Ledger Transactions'),
              Tab(icon: Icon(Icons.analytics), text: 'Financial Reports'),
            ],
          ),
        ),
        body: Column(
          children: [
            // TabBarView
            Expanded(
              child: TabBarView(
                children: [
                  // Tab 1: Ledger
                  Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.search),
                                  label: const Text('Search'),
                                  onPressed: _showSearchDialog,
                                ),
                                if (_fromDate != null || _toDate != null || _selectedAccount != null || _selectedTxnType != null || _selectedModule != null)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8.0),
                                    child: TextButton.icon(
                                      icon: const Icon(Icons.clear, color: Colors.red),
                                      label: const Text('Clear', style: TextStyle(color: Colors.red)),
                                      onPressed: () {
                                        setState(() {
                                          _fromDate = null; _toDate = null; _selectedAccount = null; _selectedTxnType = null; _selectedModule = null;
                                        });
                                        _loadData();
                                      },
                                    ),
                                  ),
                              ],
                            ),
                            if (companyProvider.hasPermission('ledger', 'create') ||
                                companyProvider.hasPermission('ledger', 'manage'))
                              ElevatedButton.icon(
                                icon: const Icon(Icons.add),
                                label: const Text('Add Transaction'),
                                onPressed: _showAddTransactionDialog,
                              ),
                          ],
                        ),
                      ),
                      // Table Body
                      Expanded(
                        child: _isLoading 
                          ? const Center(child: CircularProgressIndicator())
                          : ListView.builder(
                              itemCount: _transactions.length,
                              itemBuilder: (context, index) {
                                final txn = _transactions.reversed.toList()[index]; 
                                return _buildTransactionRow(txn, index);
                              },
                            ),
                      ),
                      // Footer Totals
                      Container(
                        padding: const EdgeInsets.all(16),
                        color: Colors.white,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _buildTotalBox('Total Debit', totalDebit, Colors.red),
                            _buildTotalBox('Total Credit', totalCredit, Colors.green),
                          ],
                        ),
                      )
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


  void _showEditTransactionDialog(Map<String, dynamic> txn) {
    showDialog(
      context: context,
      builder: (context) => TransactionDialog(
        paymentAccounts: _paymentAccounts.map((e) => e['name'].toString()).toList(),
        accountsList: _accountsWithBalances,
        editTxn: txn,
      ),
    ).then((value) {
      if (value == true) {
        _loadData();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Transaction and Source Record updated successfully')));
      }
    });
  }

  void _showSearchDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Search Transactions'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildDatePicker('From', _fromDate, (d) => setDialogState(() => _fromDate = d)),
                    const SizedBox(height: 12),
                    _buildDatePicker('To', _toDate, (d) => setDialogState(() => _toDate = d)),
                    const SizedBox(height: 12),
                    _buildDropdown('Account', _selectedAccount, _paymentAccounts.map((e) => e['name'].toString()).toList(), (v) => setDialogState(() => _selectedAccount = v)),
                    const SizedBox(height: 12),
                    _buildDropdown('Type', _selectedTxnType, ['Debit', 'Credit'], (v) => setDialogState(() => _selectedTxnType = v)),
                    const SizedBox(height: 12),
                    _buildDropdown('Module', _selectedModule, ['General', 'HR & Payroll', 'Vehicle', 'Factory Machine', 'Purchase', 'Sales', 'Expense'], (v) => setDialogState(() => _selectedModule = v)),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() {
                      _fromDate = null; _toDate = null; _selectedAccount = null; _selectedTxnType = null; _selectedModule = null;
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
                  child: const Text('Search'),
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
    
    // Attempt to extract cleaner counterparty from description
    String counterparty = txn['module'] != null ? '${txn['module']} Account' : 'Other Entity';
    if (purpose.contains('Supplier:')) {
      counterparty = purpose.split('Supplier:').last.trim();
    } else if (purpose.contains('Client ID:')) {
      counterparty = 'Client ${purpose.split('Client ID:').last.trim()}';
    } else if (purpose.contains('Vehicle Maintenance -')) {
      counterparty = 'Vehicle ${purpose.split('Vehicle Maintenance -').last.trim()}';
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
    
    final amount = (txn['amount'] as num?)?.toDouble() ?? 0.0;
    final isDebit = txn['txn_type'] == 'Debit';
    final account = txn['payment_account'] ?? 'Cash';
    
    // Find account type from _paymentAccounts
    String accType = 'Cash';
    for (var acc in _paymentAccounts) {
      if (acc['name'].toString() == account) {
        accType = acc['type']?.toString() ?? 'Cash';
        break;
      }
    }
    
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text('Date: $date | Purpose: $purpose', style: const TextStyle(fontWeight: FontWeight.bold))),
                const SizedBox(width: 8),
                Text(
                  isDebit ? "DEBIT" : "CREDIT",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isDebit ? Colors.red : Colors.green,
                  ),
                ),
                if (Provider.of<CompanyProvider>(context, listen: false).hasPermission('ledger', 'update') ||
                    Provider.of<CompanyProvider>(context, listen: false).hasPermission('ledger', 'manage')) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.edit, size: 20, color: Colors.grey),
                    onPressed: () => _showEditTransactionDialog(txn),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ],
            ),
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    isDebit 
                      ? 'From $account to $counterparty'
                      : 'From $counterparty to $account',
                    style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w500),
                  ),
                ),
                const Text(' | ', style: TextStyle(color: Colors.grey)),
                Text(
                  isDebit ? '- ${amount.toStringAsFixed(2)}' : '+ ${amount.toStringAsFixed(2)}', 
                  style: TextStyle(color: isDebit ? Colors.red : Colors.green, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ],
        ),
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
            Text(selectedDate == null ? label : selectedDate.toIso8601String().split('T')[0]),
            const SizedBox(width: 8),
            const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Widget _buildDropdown(String label, String? value, List<String> items, Function(String?) onChanged) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          hint: Text(label),
          value: value,
          items: items.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildTotalBox(String label, double amount, Color color) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
        const SizedBox(height: 4),
        Text('₹${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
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
          // KPI Summary
          Row(
            children: [
              Expanded(child: _buildReportCard('Total Income', totalIncome, Colors.green)),
              const SizedBox(width: 16),
              Expanded(child: _buildReportCard('Total Expense', totalExpense, Colors.red)),
            ],
          ),
          const SizedBox(height: 24),
          
          // Details Row
          Row(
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
            Text('₹${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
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
                  Text(e.key, style: const TextStyle(fontSize: 16)),
                  Text('₹${e.value.toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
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
  const TransactionDialog({super.key, required this.paymentAccounts, this.accountsList, this.editTxn});

  @override
  State<TransactionDialog> createState() => _TransactionDialogState();
}

class _TransactionDialogState extends State<TransactionDialog> {
  final _formKey = GlobalKey<FormState>();
  DateTime _date = DateTime.now();
  String _type = 'Debit';
  String _module = 'General';
  String? _account;
  int? _selectedAccountId;
  double _selectedAccountBalance = 0.0;
  String _selectedAccountType = 'Cash';
  double _projectedBalance = 0.0;
  String? _category;
  
  final _amountCtrl = TextEditingController();
  final _paidAmountCtrl = TextEditingController();
  final _foodHeadcountCtrl = TextEditingController(text: '1');
  final _foodRateCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  
  // Dynamic relation lists
  List<dynamic> _employees = [];
  List<dynamic> _vendors = [];
  List<dynamic> _clients = [];
  List<dynamic> _vehicles = [];
  List<dynamic> _assets = [];
  List<dynamic> _products = [];
  List<Map<String, dynamic>> _accounts = [];
  
  // Selected relational IDs
  int? _selectedEmployeeId;
  int? _selectedVendorId;
  int? _selectedClientId;
  int? _selectedVehicleId;
  int? _selectedAssetId;
  int? _selectedProductId;
  
  final _qtyCtrl = TextEditingController();

  final _apiService = ApiService();
  final _txnService = TransactionService();

  bool get _isWorkerFood => _category == 'Worker Food / Tea / Snacks';

  void _updateFoodTotal() {
    if (_isWorkerFood) {
      final headcount = int.tryParse(_foodHeadcountCtrl.text.trim()) ?? 0;
      final rate = double.tryParse(_foodRateCtrl.text.trim()) ?? 0.0;
      final total = headcount > 0 && rate >= 0 ? (headcount * rate) : 0.0;
      if (total > 0 || headcount > 0) {
        _amountCtrl.text = total.toStringAsFixed(2);
        _paidAmountCtrl.text = total.toStringAsFixed(2);
      }
    }
  }

  void _onAmountChanged() {
    if (!_isWorkerFood && _paidAmountCtrl.text.isEmpty) {
      _paidAmountCtrl.text = _amountCtrl.text;
    }
    _updateProjectedBalance();
  }

  @override
  void initState() {
    super.initState();
    _amountCtrl.addListener(_onAmountChanged);
    _paidAmountCtrl.addListener(_updateProjectedBalance);
    _foodHeadcountCtrl.addListener(_updateFoodTotal);
    _foodRateCtrl.addListener(_updateFoodTotal);
    _loadRelations();
    _initAccounts();

    if (widget.editTxn != null) {
      final txn = widget.editTxn!;
      if (txn['txn_date'] != null) {
        try {
          _date = DateTime.parse(txn['txn_date']);
        } catch (_) {}
      }
      _type = txn['txn_type'] ?? 'Debit';
      if (_type != 'Debit' && _type != 'Credit') _type = 'Debit';
      _module = txn['module'] ?? 'General';
      if (!_moduleCategories.containsKey(_module)) _module = 'General';
      _category = txn['category'] ?? _moduleCategories[_module]?.first ?? 'Other';
      _amountCtrl.text = txn['amount']?.toString() ?? '';
      _paidAmountCtrl.text = txn['paid_amount']?.toString() ?? txn['amount']?.toString() ?? '';
      _descCtrl.text = txn['description'] ?? '';
    }
  }

  @override
  void dispose() {
    _amountCtrl.removeListener(_onAmountChanged);
    _paidAmountCtrl.removeListener(_updateProjectedBalance);
    _foodHeadcountCtrl.removeListener(_updateFoodTotal);
    _foodRateCtrl.removeListener(_updateFoodTotal);
    _amountCtrl.dispose();
    _paidAmountCtrl.dispose();
    _foodHeadcountCtrl.dispose();
    _foodRateCtrl.dispose();
    _descCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAccounts() async {
    List<Map<String, dynamic>> list = [];
    if (widget.accountsList != null && widget.accountsList!.isNotEmpty) {
      list = List<Map<String, dynamic>>.from(widget.accountsList!);
    } else {
      list = await _txnService.getAccountsWithBalances();
    }
    if (!mounted) return;
    setState(() {
      _accounts = list;
    });

    if (widget.editTxn != null) {
      final txn = widget.editTxn!;
      final editAccId = txn['account_id'] as int?;
      final editAccName = txn['payment_account']?.toString();
      Map<String, dynamic>? matched;
      if (editAccId != null) {
        for (var a in _accounts) {
          if (a['id'] == editAccId) {
            matched = a;
            break;
          }
        }
      }
      if (matched == null && editAccName != null) {
        for (var a in _accounts) {
          if (a['name']?.toString() == editAccName) {
            matched = a;
            break;
          }
        }
      }
      if (matched != null) {
        _selectedAccountId = matched['id'] as int;
        _account = matched['name']?.toString();
        _selectedAccountBalance = (matched['current_balance'] as num?)?.toDouble() ?? 0.0;
        _selectedAccountType = matched['type']?.toString() ?? 'Cash';
      } else if (_accounts.isNotEmpty) {
        _selectedAccountId = _accounts.first['id'] as int;
        _account = _accounts.first['name']?.toString();
        _selectedAccountBalance = (_accounts.first['current_balance'] as num?)?.toDouble() ?? 0.0;
        _selectedAccountType = _accounts.first['type']?.toString() ?? 'Cash';
      }
    } else {
      if (_accounts.isNotEmpty) {
        _selectedAccountId = _accounts.first['id'] as int;
        _account = _accounts.first['name']?.toString();
        _selectedAccountBalance = (_accounts.first['current_balance'] as num?)?.toDouble() ?? 0.0;
        _selectedAccountType = _accounts.first['type']?.toString() ?? 'Cash';
      }
    }
    _updateProjectedBalance();
  }

  void _updateProjectedBalance() {
    final enteredTotal = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
    final enteredPaid = double.tryParse(_paidAmountCtrl.text.trim()) ?? enteredTotal;
    double baseBal = _selectedAccountBalance;

    // In edit mode: if this is the original account, back out the original transaction first
    if (widget.editTxn != null) {
      final oldAccId = widget.editTxn!['account_id'] as int?;
      final oldAccName = widget.editTxn!['payment_account']?.toString();
      final isOriginalAccount = (oldAccId != null && oldAccId == _selectedAccountId) ||
                                (oldAccName != null && oldAccName == _account);
      if (isOriginalAccount) {
        final oldAmount = (widget.editTxn!['amount'] as num?)?.toDouble() ?? 0.0;
        final oldType = widget.editTxn!['txn_type']?.toString() ?? 'Debit';
        if (oldType == 'Debit') {
          baseBal += oldAmount;
        } else {
          baseBal -= oldAmount;
        }
      }
    }

    if (_type == 'Debit') {
      _projectedBalance = baseBal - enteredPaid;
    } else {
      _projectedBalance = baseBal + enteredPaid;
    }

    if (mounted) setState(() {});
  }

  Future<void> _loadRelations() async {
    try {
      final emps = await _apiService.getEmployees();
      final vends = await _apiService.getVendors();
      final clnts = await _apiService.getClients();
      final vehs = await _apiService.getVehicles();
      final asts = await _apiService.getFactoryAssets();
      final prods = await _apiService.getProducts();
      if (mounted) {
        setState(() {
          _employees = emps;
          _vendors = vends;
          _clients = clnts;
          _vehicles = vehs;
          _assets = asts;
          _products = prods;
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
    'Asset': ['Maintenance', 'Repair', 'Worker Food / Tea / Snacks', 'Other'],
    'Universal Asset': ['Asset Maintenance', 'Asset Purchase', 'Repair', 'Periodic Service', 'Advance Payment', 'Final Settlement', 'Refund', 'Other']
  };

  void _save() async {
    if (!_formKey.currentState!.validate()) return;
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
    
    try {
      if (widget.editTxn != null) {
        await _txnService.saveTransaction(
          id: widget.editTxn!['id'] as int?,
          accountId: _selectedAccountId,
          txnDate: dateStr,
          txnType: _type,
          module: _module,
          category: _category ?? 'General',
          amount: paidAmount,
          paymentAccount: _account ?? '',
          description: _descCtrl.text.trim(),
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
              : 'Worker Food / Refreshments ($headcount persons @ ₹$rate)',
          'amount': amount,
          'total_amount': amount,
          'paid_amount': paidAmount,
          'pending_amount': pending,
          'payment_status': paidAmount >= amount && amount > 0
              ? 'Paid'
              : (paidAmount > 0 ? 'Partially Paid' : 'Unpaid'),
          'payment_account': _account,
          'payment_method': _selectedAccountType,
          'quantity': headcount,
          'unit_price': rate,
        });
        if (mounted) Navigator.pop(context, true);
        return;
      }
      
      if (_module == 'HR & Payroll' && _category == 'Advance' && _selectedEmployeeId != null) {
        await _apiService.addEmployeeAdvance(_selectedEmployeeId!, paidAmount, "${dateStr}T00:00:00.000", paymentAccount: _account ?? 'Cash', paymentAccountType: _type);
        if (mounted) Navigator.pop(context, true);
        return;
      }
      
      if (_module == 'Purchase' && _selectedVendorId != null && _selectedProductId != null) {
        final qty = double.tryParse(_qtyCtrl.text) ?? 1.0;
        await _apiService.addRawMaterial({
          'vendor_id': _selectedVendorId,
          'product_id': _selectedProductId,
          'quantity_primary': qty,
          'price_per_unit': amount / qty,
          'amount': amount,
          'paid_amount': paidAmount,
          'payment_account': _account,
          'date': dateStr,
        });
        if (mounted) Navigator.pop(context, true);
        return;
      }
      
      if (_module == 'Sales' && _selectedClientId != null && _selectedProductId != null) {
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

      // Default generic save: deducts only actual paid amount!
      await _txnService.saveTransaction(
        accountId: _selectedAccountId,
        txnDate: dateStr,
        txnType: _type,
        module: _module,
        category: _category ?? 'General',
        amount: paidAmount,
        paymentAccount: _account ?? 'Cash',
        description: _descCtrl.text.trim(),
      );
      
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _moduleCategories[_module] ?? ['Other'];
    if (!categories.contains(_category)) _category = categories.first;

    return AlertDialog(
      title: Text(widget.editTxn != null ? 'Edit Transaction' : 'Add Transaction'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('Date: ${DateFormat('dd/MM/yyyy').format(_date)}'),
                trailing: const Icon(Icons.calendar_today),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime(2100));
                  if (d != null) setState(() => _date = d);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _type,
                decoration: const InputDecoration(labelText: 'Transaction Type', border: OutlineInputBorder()),
                items: ['Debit', 'Credit'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                onChanged: widget.editTxn != null ? null : (v) {
                  setState(() => _type = v!);
                  _updateProjectedBalance();
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _module,
                decoration: const InputDecoration(labelText: 'Module', border: OutlineInputBorder()),
                items: _moduleCategories.keys.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                onChanged: widget.editTxn != null ? null : (v) => setState(() {
                  _module = v!;
                  _category = _moduleCategories[_module]?.first;
                }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                items: categories.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                onChanged: widget.editTxn != null ? null : (v) => setState(() => _category = v),
              ),
              const SizedBox(height: 12),
              
              if (widget.editTxn == null && _module == 'HR & Payroll')
                DropdownButtonFormField<int>(
                  value: _selectedEmployeeId,
                  decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
                  items: _employees.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['name'].toString()))).toList(),
                  onChanged: (v) => setState(() => _selectedEmployeeId = v),
                ),
                
              if (widget.editTxn == null && _module == 'Purchase')
                Column(
                  children: [
                    DropdownButtonFormField<int>(
                      value: _selectedVendorId,
                      decoration: const InputDecoration(labelText: 'Vendor', border: OutlineInputBorder()),
                      items: _vendors.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['name'].toString()))).toList(),
                      onChanged: (v) => setState(() => _selectedVendorId = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: _selectedProductId,
                      decoration: const InputDecoration(labelText: 'Product/Material', border: OutlineInputBorder()),
                      items: _products.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['name'].toString()))).toList(),
                      onChanged: (v) => setState(() => _selectedProductId = v),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _qtyCtrl,
                      decoration: const InputDecoration(labelText: 'Quantity', border: OutlineInputBorder()),
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
                
              if (widget.editTxn == null && _module == 'Sales')
                Column(
                  children: [
                    DropdownButtonFormField<int>(
                      value: _selectedClientId,
                      decoration: const InputDecoration(labelText: 'Client', border: OutlineInputBorder()),
                      items: _clients.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['company_name']?.toString() ?? e['name']?.toString() ?? 'Unknown'))).toList(),
                      onChanged: (v) => setState(() => _selectedClientId = v),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: _selectedProductId,
                      decoration: const InputDecoration(labelText: 'Product', border: OutlineInputBorder()),
                      items: _products.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['name'].toString()))).toList(),
                      onChanged: (v) => setState(() => _selectedProductId = v),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _qtyCtrl,
                      decoration: const InputDecoration(labelText: 'Quantity', border: OutlineInputBorder()),
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              
              if (widget.editTxn == null && _module == 'Vehicle')
                DropdownButtonFormField<int>(
                  value: _selectedVehicleId,
                  decoration: const InputDecoration(labelText: 'Vehicle', border: OutlineInputBorder()),
                  items: _vehicles.map((e) => DropdownMenuItem<int>(value: e['id'] as int, child: Text(e['name']?.toString() ?? e['reg_no']?.toString() ?? ''))).toList(),
                  onChanged: (v) => setState(() => _selectedVehicleId = v),
                ),
              
              if (widget.editTxn == null && (_module == 'Factory Machine' || _module == 'Asset'))
                DropdownButtonFormField<int>(
                  value: _selectedAssetId,
                  decoration: const InputDecoration(labelText: 'Factory Machine / Asset', border: OutlineInputBorder()),
                  items: _assets.map((e) {
                    final label = e['factory_asset_name']?.toString() ?? e['name']?.toString() ?? e['asset_name']?.toString() ?? 'Machine #${e['id']}';
                    return DropdownMenuItem<int>(value: e['id'] as int, child: Text(label));
                  }).toList(),
                  onChanged: (v) => setState(() => _selectedAssetId = v),
                ),

              const SizedBox(height: 12),
              // Account Dropdown displaying Account Name, Type, and Available Balance
              DropdownButtonFormField<int>(
                value: _selectedAccountId,
                decoration: const InputDecoration(
                  labelText: 'Payment Account',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                ),
                isExpanded: true,
                items: _accounts.map((acc) {
                  final accId = acc['id'] as int;
                  final name = acc['name']?.toString() ?? 'Account #$accId';
                  final type = acc['type']?.toString() ?? 'Cash';
                  final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
                  return DropdownMenuItem<int>(
                    value: accId,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '$name ($type)',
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
                        _selectedAccountBalance = (selected['current_balance'] as num?)?.toDouble() ?? 0.0;
                        _selectedAccountType = selected['type']?.toString() ?? 'Cash';
                        _updateProjectedBalance();
                      });
                    }
                  }
                },
                validator: (v) => v == null ? 'Please select a payment account' : null,
              ),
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
                              decoration: const InputDecoration(
                                labelText: 'Headcount *',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextFormField(
                              controller: _foodRateCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'Rate / Person (₹) *',
                                prefixText: '₹ ',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
              TextFormField(
                controller: _amountCtrl,
                readOnly: _isWorkerFood,
                decoration: InputDecoration(
                  labelText: _isWorkerFood ? 'Total Amount (₹) [Auto calculated]' : 'Amount (₹) *',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.currency_rupee),
                  fillColor: _isWorkerFood ? Colors.grey.shade100 : null,
                  filled: _isWorkerFood,
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'Amount is required';
                  final val = double.tryParse(v.trim());
                  if (val == null || val <= 0) return 'Enter a valid amount > 0';
                  return null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _paidAmountCtrl,
                decoration: const InputDecoration(
                  labelText: 'Paid Amount (₹) *',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: (v) {
                  final p = double.tryParse(v?.trim() ?? '');
                  if (p == null || p < 0) return 'Paid amount must be >= 0';
                  final total = double.tryParse(_amountCtrl.text.trim()) ?? 0.0;
                  if (p > total) return 'Cannot exceed Total Amount';
                  return null;
                },
              ),
              const SizedBox(height: 8),

              // Projected Balance Card displaying Current Balance, Transaction Amount, and Projected Balance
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
                        const Text('Current Balance:', style: TextStyle(fontSize: 13, color: Colors.black54)),
                        Text(
                          '₹${_selectedAccountBalance.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _selectedAccountBalance >= 0 ? Colors.black87 : Colors.red.shade700,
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
                          '${_type == 'Debit' ? '-' : '+'} ₹${(double.tryParse(_amountCtrl.text.trim()) ?? 0.0).toStringAsFixed(2)}',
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
                          '₹${_projectedBalance.toStringAsFixed(2)}',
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
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
