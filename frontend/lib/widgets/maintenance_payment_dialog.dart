import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/asset_maintenance_service.dart';
import '../services/format_service.dart';
import '../services/transaction_service.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import 'form_validation_helper.dart';

class MaintenancePaymentDialog extends StatefulWidget {
  final int maintenanceId;
  final String maintenanceCode;
  final double totalCost;
  final double totalPaid;
  final double totalOutstanding;
  final VoidCallback onPaymentRecorded;

  const MaintenancePaymentDialog({
    super.key,
    required this.maintenanceId,
    required this.maintenanceCode,
    required this.totalCost,
    required this.totalPaid,
    required this.totalOutstanding,
    required this.onPaymentRecorded,
  });

  @override
  State<MaintenancePaymentDialog> createState() => _MaintenancePaymentDialogState();
}

class _MaintenancePaymentDialogState extends State<MaintenancePaymentDialog> {
  final _coordinator = FormValidationCoordinator();
  final _maintService = AssetMaintenanceService();
  final _txnService = TransactionService();
  final _apiService = ApiService();

  bool _isLoading = true;
  bool _isSubmitting = false;
  String? _errorMessage;
  Map<String, dynamic>? _maintenanceDetail;

  String _paymentType = 'Part Payment';
  String _paymentMode = 'Bank Transfer';
  DateTime _paymentDate = DateTime.now();
  List<Map<String, dynamic>> _accountsList = [];
  String? _selectedPaymentAccount;
  final _amountController = TextEditingController();
  final _referenceController = TextEditingController();
  final _notesController = TextEditingController();

  final List<String> _paymentTypes = [
    'Advance',
    'Part Payment',
    'Final Settlement',
    'Refund',
    'Adjustment',
  ];

  List<String> _paymentModes = [
    'Bank Transfer',
    'UPI',
    'Cash',
    'Cheque',
  ];

  @override
  void initState() {
    super.initState();
    // Default amount to outstanding if greater than 0
    if (widget.totalOutstanding > 0) {
      _amountController.text = widget.totalOutstanding.toStringAsFixed(2);
    }
    _fetchDetails();
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _amountController.dispose();
    _referenceController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _fetchDetails() async {
    setState(() => _isLoading = true);
    final detail = await _maintService.getMaintenanceDetail(widget.maintenanceId);

    try {
      final accs = await _txnService.getAccountsWithBalances();
      if (accs.isNotEmpty) {
        _accountsList = accs;
        final defaultAcc = TransactionService.pickDefaultAccount(_accountsList) ?? _accountsList.first;
        _selectedPaymentAccount ??= defaultAcc['name']?.toString();
      } else {
        _accountsList = [
          {'name': 'Petty Cash', 'current_balance': 0.0},
          {'name': 'Cash', 'current_balance': 0.0},
          {'name': 'Bank Account', 'current_balance': 0.0},
        ];
        _selectedPaymentAccount ??= 'Cash';
      }
    } catch (e) {
      debugPrint('[MaintenancePaymentDialog] Accounts load error: $e');
      _accountsList = [
        {'name': 'Petty Cash', 'current_balance': 0.0},
        {'name': 'Cash', 'current_balance': 0.0},
        {'name': 'Bank Account', 'current_balance': 0.0},
      ];
      _selectedPaymentAccount ??= 'Cash';
    }

    // Load available payment modes from central Payment Mode lookup
    try {
      final activeModes = await _apiService.getActivePaymentModes();
      if (activeModes.isNotEmpty) {
        _paymentModes = List<String>.from(activeModes);
      }
    } catch (e) {
      debugPrint('[MaintenancePaymentDialog] Error loading payment modes: $e');
    }
    if (_paymentMode.isNotEmpty && !_paymentModes.contains(_paymentMode)) {
      _paymentModes.add(_paymentMode);
    }

    setState(() {
      _maintenanceDetail = detail;
      _isLoading = false;
    });
  }

  Future<void> _submitVoucher() async {
    if (!await _coordinator.validateAndFocus()) return;

    final amt = double.tryParse(_amountController.text.trim()) ?? 0.0;
    if (amt <= 0) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final payload = {
      'payment_date': _paymentDate.toIso8601String(),
      'payment_type': _paymentType,
      'payment_mode': _paymentMode,
      'payment_account': _selectedPaymentAccount ?? 'Cash',
      'amount': amt,
      'reference_number': _referenceController.text.trim().isEmpty ? null : _referenceController.text.trim(),
      'notes': _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
    };

    final result = await _maintService.recordPayment(widget.maintenanceId, payload);
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (result['success'] == true) {
      final ledgerWarn = result['ledgerWarning']?.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ledgerWarn != null
                ? 'Voucher recorded, but Daily Ledger sync failed: $ledgerWarn'
                : 'Voucher recorded: $_paymentType of ${FormatService.currencySymbol}${amt.toStringAsFixed(2)}',
          ),
          backgroundColor: ledgerWarn != null ? Colors.orange.shade800 : Colors.green,
        ),
      );
      if (ledgerWarn != null) {
        setState(() => _errorMessage = 'Voucher saved, but Daily Ledger sync failed: $ledgerWarn');
      }
      _amountController.clear();
      _referenceController.clear();
      _notesController.clear();
      SyncService.notifyDataChanged();
      widget.onPaymentRecorded();
      _fetchDetails();
    } else {
      final errMsg = (result['error'] ?? 'Failed to record payment voucher').toString().replaceAll('Exception:', '').trim();
      setState(() => _errorMessage = errMsg);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $errMsg'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }


  Widget _buildPaymentStatusBadge(String status) {
    Color bg;
    Color fg;
    IconData icon;
    switch (status.toUpperCase()) {
      case 'FULLY PAID':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        icon = Icons.check_circle_outline;
        break;
      case 'PARTIALLY PAID':
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade800;
        icon = Icons.timelapse;
        break;
      case 'OVERPAID':
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        icon = Icons.arrow_upward;
        break;
      case 'ADVANCE PAID':
        bg = Colors.blue.shade50;
        fg = Colors.blue.shade800;
        icon = Icons.savings_outlined;
        break;
      case 'UNPAID':
      default:
        bg = Colors.red.shade50;
        fg = Colors.red.shade700;
        icon = Icons.cancel_outlined;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            status.toUpperCase(),
            style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 10),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final payments = (_maintenanceDetail?['payments'] as List<dynamic>?) ?? [];
    final currentCost = (_maintenanceDetail?['total_cost'] as num?)?.toDouble() ?? widget.totalCost;
    final currentPaid = (_maintenanceDetail?['total_paid'] as num?)?.toDouble() ?? widget.totalPaid;
    final currentOutstanding = (_maintenanceDetail?['total_outstanding'] as num?)?.toDouble() ?? widget.totalOutstanding;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 750),
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(Icons.payments, color: theme.colorScheme.onPrimaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Payment Vouchers (Decision 20)',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                        Text(
                          'Record: ${widget.maintenanceCode}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer.withOpacity(0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Financial Summary Banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              color: Colors.grey.shade100,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _SummaryStat(label: 'Total Cost', amount: currentCost, color: Colors.blueGrey),
                  _SummaryStat(label: 'Total Paid', amount: currentPaid, color: Colors.green),
                  _SummaryStat(label: 'Outstanding', amount: currentOutstanding, color: currentOutstanding > 0 ? Colors.red : Colors.grey),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Text('Payment Status', style: TextStyle(fontSize: 11, color: Colors.black54)),
                      const SizedBox(height: 4),
                      _buildPaymentStatusBadge((_maintenanceDetail?['payment_status']?.toString() ?? 'UNPAID')),
                    ],
                  ),
                ],
              ),
            ),

            // Form + Existing Vouchers List
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // New Payment Voucher Form
                    Text(
                      'Record New Payment Voucher',
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline, size: 18, color: Colors.red.shade700),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: TextStyle(fontSize: 12, color: Colors.red.shade900),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    const AppRequiredLegend(),
                    const SizedBox(height: 8),
                    ValidationSummaryBanner(coordinator: _coordinator),
                    Form(
                      key: _coordinator.formKey,
                      autovalidateMode: _coordinator.autovalidateMode,
                      onChanged: _coordinator.onFormChanged,
                      child: Column(
                        children: [
                          Builder(
                            builder: (context) {
                              final uniqueTypes = _paymentTypes.toSet().toList();
                              final effectiveType = uniqueTypes.contains(_paymentType)
                                  ? _paymentType
                                  : uniqueTypes.first;
                              final uniqueModes = _paymentModes.map((m) => m.toString()).toSet().toList();
                              if (_paymentMode.isNotEmpty && !uniqueModes.contains(_paymentMode)) {
                                uniqueModes.add(_paymentMode);
                              }
                              final effectiveMode = uniqueModes.contains(_paymentMode)
                                  ? _paymentMode
                                  : (uniqueModes.isNotEmpty ? uniqueModes.first : 'Bank Transfer');

                              return Row(
                                children: [
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      initialValue: effectiveType,
                                      isExpanded: true,
                                      decoration: const InputDecoration(labelText: 'Voucher Type', border: OutlineInputBorder()),
                                      items: uniqueTypes.map((t) => DropdownMenuItem(value: t, child: Text(t, overflow: TextOverflow.ellipsis))).toList(),
                                      onChanged: (val) {
                                        setState(() {
                                          _paymentType = val ?? _paymentType;
                                          if (_paymentType == 'Final Settlement') {
                                            _amountController.text = currentOutstanding.toStringAsFixed(2);
                                          }
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      initialValue: effectiveMode,
                                      isExpanded: true,
                                      decoration: const InputDecoration(labelText: 'Payment Mode', border: OutlineInputBorder()),
                                      items: uniqueModes.map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))).toList(),
                                      onChanged: (val) => setState(() => _paymentMode = val ?? _paymentMode),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Builder(
                                  builder: (context) {
                                    final seenAccNames = <String>{};
                                    final uniqueAccounts = <Map<String, dynamic>>[];
                                    for (final acc in _accountsList) {
                                      final name = acc['name']?.toString() ?? '';
                                      if (name.isNotEmpty && seenAccNames.add(name)) {
                                        uniqueAccounts.add(acc);
                                      }
                                    }
                                    final selectedAccValue = seenAccNames.contains(_selectedPaymentAccount)
                                        ? _selectedPaymentAccount
                                        : (uniqueAccounts.isNotEmpty ? uniqueAccounts.first['name']?.toString() : null);

                                    return DropdownButtonFormField<String>(
                                      initialValue: selectedAccValue,
                                      isExpanded: true,
                                      decoration: appInputDecoration(
                                        label: 'Paid From Account',
                                        required: true,
                                        prefixIcon: const Icon(Icons.account_balance),
                                      ),
                                      items: uniqueAccounts.map((acc) {
                                        final name = acc['name']?.toString() ?? 'Account';
                                        return DropdownMenuItem<String>(
                                          value: name,
                                          child: Text(
                                            TransactionService.formatAccountLabel(acc),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: (v) => setState(() => _selectedPaymentAccount = v),
                                      validator: (v) => (v == null || v.isEmpty) ? 'Paid From Account is required' : null,
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _amountController,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: appInputDecoration(
                                    label: 'Amount (${FormatService.currencySymbol})',
                                    required: true,
                                    hintText: 'Enter payment amount',
                                    prefixText: '${FormatService.currencySymbol} ',
                                  ),
                                  validator: (v) => AppValidators.numberField(
                                    v,
                                    'Amount',
                                    required: true,
                                    allowZero: false,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _referenceController,
                                  decoration: const InputDecoration(
                                    labelText: 'Transaction Ref / Cheque #',
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.tag),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: _paymentDate,
                                      firstDate: DateTime(2000),
                                      lastDate: DateTime(2100),
                                    );
                                    if (picked != null) {
                                      setState(() => _paymentDate = picked);
                                    }
                                  },
                                  child: InputDecorator(
                                    decoration: const InputDecoration(
                                      labelText: 'Payment Date',
                                      border: OutlineInputBorder(),
                                      prefixIcon: Icon(Icons.calendar_today),
                                    ),
                                    child: Text(
                                      FormatService.formatDate(_paymentDate),
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _notesController,
                            decoration: const InputDecoration(
                              labelText: 'Notes / Remarks',
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.notes),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: ElevatedButton.icon(
                              onPressed: _isSubmitting ? null : _submitVoucher,
                              icon: _isSubmitting
                                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.add),
                              label: const Text('Add Voucher'),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 12),

                    // Existing Vouchers History
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Payment Vouchers History (${payments.length})',
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        if (_isLoading)
                          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      ],
                    ),
                    const SizedBox(height: 12),

                    if (payments.isEmpty && !_isLoading)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Text(
                          'No payment vouchers recorded yet.',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      )
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: payments.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (ctx, idx) {
                          final pv = payments[idx] as Map<String, dynamic>;
                          final isRefund = pv['payment_type'] == 'Refund';
                          final amt = (pv['amount'] as num?)?.toDouble() ?? 0.0;
                          final parsedPayDate = pv['payment_date'] != null
                              ? DateTime.tryParse(pv['payment_date'].toString())
                              : null;
                          final dateStr = parsedPayDate != null
                              ? FormatService.formatDateTime(parsedPayDate)
                              : (pv['payment_date']?.toString() ?? 'Unknown Date');

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isRefund ? Colors.orange.shade50 : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isRefund ? Colors.orange.shade200 : Colors.grey.shade300,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isRefund ? Icons.undo : Icons.receipt,
                                  color: isRefund ? Colors.orange.shade700 : Colors.blue.shade700,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            pv['voucher_number'] ?? 'V-UNKNOWN',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isRefund ? Colors.orange.shade100 : Colors.blue.shade50,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              pv['payment_type'] ?? 'Payment',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: isRefund ? Colors.orange.shade900 : Colors.blue.shade900,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${pv['payment_mode']} • ${pv['payment_account']} • $dateStr',
                                        style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                      ),
                                      if (pv['reference_number'] != null && pv['reference_number'].toString().isNotEmpty)
                                        Text(
                                          'Ref: ${pv['reference_number']}',
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                        ),
                                    ],
                                  ),
                                ),
                                Text(
                                  '${isRefund ? "-" : "+"}${FormatService.currencySymbol}${amt.toStringAsFixed(2)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: isRefund ? Colors.orange.shade800 : Colors.green.shade800,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryStat extends StatelessWidget {
  final String label;
  final double amount;
  final Color color;

  const _SummaryStat({required this.label, required this.amount, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 4),
        Text(
          '${FormatService.currencySymbol}${amount.toStringAsFixed(2)}',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color),
        ),
      ],
    );
  }
}

