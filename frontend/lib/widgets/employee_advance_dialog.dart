import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import 'payment_splits_editor.dart';
import 'form_validation_helper.dart';
import '../providers/company_provider.dart';

/// Modal dialog for recording an employee advance payment.
/// Integrates with Central Transaction Engine, Payment Accounts, and Daily Ledger.
class EmployeeAdvanceDialog extends StatefulWidget {
  final int? initialEmployeeId;

  const EmployeeAdvanceDialog({
    super.key,
    this.initialEmployeeId,
  });

  @override
  State<EmployeeAdvanceDialog> createState() => _EmployeeAdvanceDialogState();
}

class _EmployeeAdvanceDialogState extends State<EmployeeAdvanceDialog> {
  final _coordinator = FormValidationCoordinator();
  final TransactionService _txnService = TransactionService();

  bool _isLoading = true;
  bool _isSaving = false;

  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _accounts = [];
  List<String> _paymentModes = [];

  int? _selectedEmployeeId;
  String? _selectedEmployeeName;
  double _currentAdvanceBalance = 0.0;
  bool _isLoadingBalance = false;

  DateTime _selectedDate = DateTime.now();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _referenceController = TextEditingController();
  final TextEditingController _remarksController = TextEditingController();

  int? _selectedAccountId;
  String _selectedAccountName = 'Cash';
  String _selectedPaymentMode = 'Cash';
  final List<PaymentSplitEntry> _splitEntries = [];

  NumberFormat get _currencyFormat => NumberFormat.currency(
        locale: 'en_IN',
        symbol: FormatService.currencySymbol,
        decimalDigits: 2,
      );

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    for (final s in _splitEntries) {
      s.dispose();
    }
    _amountController.dispose();
    _referenceController.dispose();
    _remarksController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);

      // 1. Load employees
      final emps = await api.getEmployees();
      _employees = emps.map((e) => Map<String, dynamic>.from(e)).toList();

      // 2. Load accounts with balances
      try {
        final accs = await _txnService.getAccountsWithBalances();
        _accounts = accs;
      } catch (_) {
        _accounts = [];
      }

      if (_accounts.isEmpty) {
        // Fallback to active configuration accounts
        try {
          final configAccs = await api.getAppConfigurations(
            category: 'Payment Account',
            status: 'Active',
          );
          _accounts = configAccs.map((c) => {
            'id': c['id'],
            'name': c['name']?.toString() ?? 'Cash',
            'balance': 0.0,
          }).toList();
        } catch (_) {}
      }

      if (_accounts.isEmpty) {
        _accounts = [
          {'id': 1, 'name': 'Petty Cash', 'balance': 0.0},
          {'id': 2, 'name': 'Bank Account', 'balance': 0.0},
        ];
      }

      // Default account selection: configured Default Account -> Petty Cash -> first active account
      final defaultAcc = TransactionService.pickDefaultAccount(_accounts) ?? _accounts.first;
      _selectedAccountId = defaultAcc['id'] as int?;
      _selectedAccountName = defaultAcc['name']?.toString() ?? 'Cash';

      // 3. Load payment modes
      final modes = await api.getActivePaymentModes();
      _paymentModes = modes.isNotEmpty ? modes : ['Cash', 'UPI', 'Bank Transfer', 'Cheque'];
      if (!_paymentModes.contains(_selectedPaymentMode)) {
        _selectedPaymentMode = _paymentModes.first;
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

      // 4. Handle initial employee selection
      if (widget.initialEmployeeId != null) {
        final match = _employees.firstWhere(
          (e) => e['id'] == widget.initialEmployeeId,
          orElse: () => <String, dynamic>{},
        );
        if (match.isNotEmpty) {
          _selectedEmployeeId = match['id'] as int;
          _selectedEmployeeName = match['name']?.toString();
          await _fetchEmployeeBalance(_selectedEmployeeId!);
        }
      }
    } catch (e) {
      debugPrint('[EmployeeAdvanceDialog] Error loading initial data: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _fetchEmployeeBalance(int empId) async {
    setState(() => _isLoadingBalance = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final bal = await api.getEmployeeAdvanceBalance(empId);
      if (mounted) {
        setState(() {
          _currentAdvanceBalance = bal;
          _isLoadingBalance = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingBalance = false);
      }
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && picked != _selectedDate) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _submitAdvance() async {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final canDisburse = !company.isReadOnly && (
      company.isSuperAdmin ||
      company.hasPermission('hr.advances', 'disburse')
    );
    if (!canDisburse) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: You do not have permission to disburse employee advances.')),
      );
      return;
    }

    if (!await _coordinator.validateAndFocus()) return;
    if (_selectedEmployeeId == null) return;

    final double splitTotal = PaymentSplitsHelper.totalAmount(_splitEntries);
    final double enteredAmt = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final double amount = _splitEntries.length > 1 ? splitTotal : (enteredAmt > 0 ? enteredAmt : splitTotal);
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid advance amount greater than zero.')),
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
    final primarySplit = splitsPayload.isNotEmpty ? splitsPayload.first : null;

    setState(() => _isSaving = true);
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final dateStr = _selectedDate.toIso8601String().split('T').first;

      final success = await api.addEmployeeAdvance(
        _selectedEmployeeId!,
        amount,
        dateStr,
        paymentAccount: (primarySplit?['payment_account'] ?? _selectedAccountName).toString(),
        paymentAccountType: (primarySplit?['payment_mode'] ?? _selectedPaymentMode).toString(),
        accountId: (primarySplit?['payment_account_id'] as int?) ?? _selectedAccountId,
        referenceNumber: _referenceController.text.trim().isEmpty ? null : _referenceController.text.trim(),
        remarks: _remarksController.text.trim().isEmpty ? null : _remarksController.text.trim(),
        paymentSplits: splitsPayload,
      );

      if (!mounted) return;

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade800,
            content: Text(
              'Employee advance of ${_currencyFormat.format(amount)} recorded for ${_selectedEmployeeName ?? 'Employee #$_selectedEmployeeId'}.',
            ),
          ),
        );
        Navigator.pop(context, true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.red,
            content: Text('Failed to record advance payment. Please try again.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red,
            content: Text('Error recording advance: $e'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: _isLoading
            ? const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Form(
                  key: _coordinator.formKey,
                  autovalidateMode: _coordinator.autovalidateMode,
                  onChanged: _coordinator.onFormChanged,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.price_change, color: Colors.amber.shade900, size: 28),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Record Employee Advance',
                                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                        fontWeight: FontWeight.bold,
                                        color: Theme.of(context).colorScheme.onSurface,
                                      ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Direct cash/bank advance prior to regular payroll settlement',
                                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.pop(context, false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Information Banner
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade200),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline, color: Colors.amber.shade900, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Recording this advance will debit the selected Payment Account and post a voucher to the Daily Ledger. This advance is linked to the employee and will be available for payroll adjustment.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.amber.shade900,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const AppRequiredLegend(),
                      const SizedBox(height: 10),
                      ValidationSummaryBanner(coordinator: _coordinator),

                      // Employee Selection Dropdown
                      DropdownButtonFormField<int>(
                        value: _selectedEmployeeId,
                        isExpanded: true,
                        decoration: appInputDecoration(
                          label: 'Employee',
                          required: true,
                          hintText: 'Select employee',
                          prefixIcon: const Icon(Icons.person_outline),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ).copyWith(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        items: _employees.map((emp) {
                          final empId = emp['id'] as int;
                          final name = emp['name']?.toString() ?? 'Emp #$empId';
                          final desig = emp['designation']?.toString() ?? '';
                          final wageType = emp['wage_type']?.toString() ?? '';
                          final subtitle = [desig, wageType].where((s) => s.isNotEmpty).join(' • ');

                          return DropdownMenuItem<int>(
                            value: empId,
                            child: Text(
                              subtitle.isNotEmpty ? '$name ($subtitle)' : name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            final match = _employees.firstWhere(
                              (e) => e['id'] == val,
                              orElse: () => <String, dynamic>{},
                            );
                            setState(() {
                              _selectedEmployeeId = val;
                              _selectedEmployeeName = match['name']?.toString();
                            });
                            _fetchEmployeeBalance(val);
                          }
                        },
                        validator: (val) => val == null ? 'Please select an employee' : null,
                      ),
                      const SizedBox(height: 12),

                      // Current Outstanding Advance Badge
                      if (_selectedEmployeeId != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: Theme.of(context).brightness == Brightness.dark
                                ? Colors.white.withValues(alpha: 0.06)
                                : Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Theme.of(context).brightness == Brightness.dark
                                  ? Colors.grey.shade700
                                  : Colors.grey.shade300,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.history,
                                size: 18,
                                color: _currentAdvanceBalance > 0 ? Colors.orange.shade800 : Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Current Outstanding Advance:',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (_isLoadingBalance)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              else
                                Text(
                                  _currencyFormat.format(_currentAdvanceBalance),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: _currentAdvanceBalance > 0 ? Colors.orange.shade800 : Colors.green.shade700,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),

                      // Date and Amount Row (stacks cleanly on narrow dialogs)
                      LayoutBuilder(
                        builder: (ctx, box) {
                          final dateField = InkWell(
                            onTap: _pickDate,
                            borderRadius: BorderRadius.circular(8),
                            child: InputDecorator(
                              decoration: appInputDecoration(
                                label: 'Advance Date',
                                required: true,
                                prefixIcon: const Icon(Icons.calendar_today, size: 20),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ).copyWith(
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              child: Text(
                                FormatService.formatDate(_selectedDate),
                                style: const TextStyle(fontSize: 14),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          );
                          final amtField = TextFormField(
                            controller: _amountController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: appInputDecoration(
                              label: 'Advance Amount',
                              required: true,
                              hintText: 'Enter advance amount',
                              prefixText: '${FormatService.currencySymbol} ',
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            ).copyWith(
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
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
                              'Advance Amount',
                              required: true,
                              allowZero: false,
                            ),
                          );
                          if (box.maxWidth < 340) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                dateField,
                                const SizedBox(height: 12),
                                amtField,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: dateField),
                              const SizedBox(width: 12),
                              Expanded(child: amtField),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),

                      // Multi-account Payment Splits Editor
                      PaymentSplitsEditor(
                        keyPrefix: 'emp_adv_splits',
                        entries: _splitEntries,
                        accounts: _accounts,
                        paymentModes: _paymentModes,
                        expectedTotal: (double.tryParse(_amountController.text.trim()) ?? 0.0) > 0
                            ? double.tryParse(_amountController.text.trim())
                            : null,
                        showReference: true,
                        title: 'Payment Account(s) & Split Amounts',
                        onChanged: () {
                          final tot = PaymentSplitsHelper.totalAmount(_splitEntries);
                          if (_splitEntries.length > 1 || (tot > 0 && _amountController.text.trim().isEmpty)) {
                            _amountController.text = tot.toStringAsFixed(2);
                          }
                          if (_splitEntries.isNotEmpty) {
                            _selectedAccountId = _splitEntries.first.paymentAccountId;
                            _selectedAccountName = _splitEntries.first.paymentAccountName ?? 'Cash';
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
                              _amountController.text = PaymentSplitsHelper.totalAmount(_splitEntries).toStringAsFixed(2);
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 16),

                      // Reference Number (Optional)
                      TextFormField(
                        controller: _referenceController,
                        decoration: InputDecoration(
                          labelText: 'Reference # / Voucher # (Optional)',
                          hintText: 'e.g. UTR-98231, Cheque #45210',
                          prefixIcon: const Icon(Icons.tag, size: 20),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Remarks (Optional)
                      TextFormField(
                        controller: _remarksController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: 'Remarks / Reason (Optional)',
                          hintText: 'e.g. Festival advance, Medical emergency, Travel advance',
                          prefixIcon: const Icon(Icons.notes, size: 20),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                      ),
                      const SizedBox(height: 24),

                      // Action Buttons
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _isSaving ? null : () => Navigator.pop(context, false),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                              ),
                              child: const Text('Cancel'),
                            ),
                            ElevatedButton.icon(
                              onPressed: _isSaving ? null : _submitAdvance,
                              icon: _isSaving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                    )
                                  : const Icon(Icons.check, size: 18),
                              label: Text(_isSaving ? 'Recording...' : 'Record Advance'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.amber.shade800,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                elevation: 0,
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
    );
  }
}
