import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/asset_maintenance_service.dart';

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
  final _formKey = GlobalKey<FormState>();
  final _maintService = AssetMaintenanceService();

  bool _isLoading = true;
  bool _isSubmitting = false;
  Map<String, dynamic>? _maintenanceDetail;

  String _paymentType = 'Part Payment';
  String _paymentMode = 'Bank Transfer';
  final _accountController = TextEditingController(text: 'Current Bank Account');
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

  final List<String> _paymentModes = [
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
    _accountController.dispose();
    _amountController.dispose();
    _referenceController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _fetchDetails() async {
    setState(() => _isLoading = true);
    final detail = await _maintService.getMaintenanceDetail(widget.maintenanceId);
    setState(() {
      _maintenanceDetail = detail;
      _isLoading = false;
    });
  }

  Future<void> _submitVoucher() async {
    if (!_formKey.currentState!.validate()) return;

    final amt = double.tryParse(_amountController.text.trim()) ?? 0.0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter an amount greater than zero.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    final payload = {
      'payment_type': _paymentType,
      'payment_mode': _paymentMode,
      'payment_account': _accountController.text.trim(),
      'amount': amt,
      'reference_number': _referenceController.text.trim().isEmpty ? null : _referenceController.text.trim(),
      'notes': _notesController.text.trim().isEmpty ? null : _notesController.text.trim(),
    };

    final result = await _maintService.recordPayment(widget.maintenanceId, payload);
    setState(() => _isSubmitting = false);

    if (result['success'] == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Voucher recorded: $_paymentType of ₹${amt.toStringAsFixed(2)}'),
            backgroundColor: Colors.green,
          ),
        );
        _amountController.clear();
        _referenceController.clear();
        _notesController.clear();
        widget.onPaymentRecorded();
        _fetchDetails();
      }
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: ${result['error']}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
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
                    const SizedBox(height: 12),
                    Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: _paymentType,
                                  decoration: const InputDecoration(labelText: 'Voucher Type', border: OutlineInputBorder()),
                                  items: _paymentTypes.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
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
                                  value: _paymentMode,
                                  decoration: const InputDecoration(labelText: 'Payment Mode', border: OutlineInputBorder()),
                                  items: _paymentModes.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                                  onChanged: (val) => setState(() => _paymentMode = val ?? _paymentMode),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _accountController,
                                  decoration: const InputDecoration(
                                    labelText: 'Paid From Account *',
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.account_balance),
                                  ),
                                  validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _amountController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Amount (₹) *',
                                    border: OutlineInputBorder(),
                                    prefixText: '₹ ',
                                  ),
                                  validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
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
                                child: TextFormField(
                                  controller: _notesController,
                                  decoration: const InputDecoration(
                                    labelText: 'Notes',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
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
                          final dateStr = pv['payment_date'] != null
                              ? DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.parse(pv['payment_date']))
                              : 'Unknown Date';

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
                                  '${isRefund ? "-" : "+"}₹${amt.toStringAsFixed(2)}',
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
                color: Colors.grey.shade100,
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
          '₹${amount.toStringAsFixed(2)}',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color),
        ),
      ],
    );
  }
}

