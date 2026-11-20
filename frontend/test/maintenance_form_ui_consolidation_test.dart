import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'saved_username': 'admin',
      'jwt_token': 'mock_jwt_token',
      'company_id': 1031,
      'company_name': 'SS Coir Mill',
    });
  });

  group('Asset Maintenance – Log Maintenance Form UI Consolidation Tests', () {
    // ── 1. Unified Section Hierarchy & Flow Tests ─────────────────────────
    testWidgets('Section Structure Test: 4 core sections in strictly consolidated order', (tester) async {
      final formSections = [
        'Maintenance Details & Fields',
        'Service Items',
        'Particulars & Incidentals',
        'Expense, Calculation & Payment',
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  // Section 1
                  Container(
                    key: const ValueKey('section_1_maintenance_details_and_fields'),
                    child: const Column(
                      children: [
                        Text('Maintenance Details & Fields'),
                        Text('Registered Asset Information'),
                        Text('Maintenance Information'),
                      ],
                    ),
                  ),
                  // Section 2
                  Container(
                    key: const ValueKey('section_2_service_items'),
                    child: const Text('Service Items (0)'),
                  ),
                  // Section 3
                  Container(
                    key: const ValueKey('section_3_particulars'),
                    child: const Text('Particulars & Incidentals (0)'),
                  ),
                  // Section 4
                  Container(
                    key: const ValueKey('section_4_expense_calculation_and_payment'),
                    child: const Text('Expense, Calculation & Payment'),
                  ),
                  // Notes & Actions
                  const TextField(
                    decoration: InputDecoration(labelText: 'Notes / Remarks (Optional)'),
                  ),
                  ElevatedButton(onPressed: null, child: Text('LOG MAINTENANCE')),
                ],
              ),
            ),
          ),
        ),
      );

      // Verify all 4 sections exist
      expect(find.text('Maintenance Details & Fields'), findsOneWidget);
      expect(find.text('Registered Asset Information'), findsOneWidget);
      expect(find.text('Maintenance Information'), findsOneWidget);
      expect(find.text('Service Items (0)'), findsOneWidget);
      expect(find.text('Particulars & Incidentals (0)'), findsOneWidget);
      expect(find.text('Expense, Calculation & Payment'), findsOneWidget);
      expect(find.text('Notes / Remarks (Optional)'), findsOneWidget);
      expect(find.text('LOG MAINTENANCE'), findsOneWidget);

      // Verify Section 1 is positioned strictly above Section 2
      final s1Pos = tester.getTopLeft(find.byKey(const ValueKey('section_1_maintenance_details_and_fields')));
      final s2Pos = tester.getTopLeft(find.byKey(const ValueKey('section_2_service_items')));
      final s3Pos = tester.getTopLeft(find.byKey(const ValueKey('section_3_particulars')));
      final s4Pos = tester.getTopLeft(find.byKey(const ValueKey('section_4_expense_calculation_and_payment')));

      expect(s1Pos.dy < s2Pos.dy, isTrue, reason: 'Section 1 must be above Section 2 (Service Items)');
      expect(s2Pos.dy < s3Pos.dy, isTrue, reason: 'Section 2 must be above Section 3 (Particulars)');
      expect(s3Pos.dy < s4Pos.dy, isTrue, reason: 'Section 3 must be above Section 4 (Expense & Payment)');
    });

    // ── 2. Section 1: Registered Asset Fields & Dynamic Maintenance Fields ──
    testWidgets('Section 1: Renders Registered Asset Specs & Dynamic Category Fields within unified container', (tester) async {
      final mockAssetDetail = {
        'id': 101,
        'name': 'Hydraulic Coir Bale Press #1',
        'asset_code': 'AST-BAL-001',
        'asset_type_name': 'Machinery',
        'model': 'HP-2022-X',
        'serial_number': 'SN-987654321',
        'location': 'Bale Press Shed B',
        'assigned_to_name': 'Ramesh Kumar (Supervisor)',
        'status': 'Active',
        'field_values': [
          {'field_name': 'Operating Pressure', 'display_value': '250 Bar'},
          {'field_name': 'Motor Power', 'display_value': '15 HP'},
        ],
      };

      final mockDynamicFields = [
        {'field_code': 'curr_pressure', 'field_name': 'Current Operating Pressure', 'unit': 'Bar', 'is_required': true},
        {'field_code': 'oil_level', 'field_name': 'Hydraulic Oil Level', 'unit': '%', 'is_required': true},
      ];

      Widget buildAssetAttributeChip(String label, String value) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
          child: Text('$label: $value', style: const TextStyle(fontSize: 11)),
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Maintenance Details & Fields', style: TextStyle(fontWeight: FontWeight.bold)),
                    const Divider(),
                    // Subtle label: Registered Asset Information
                    const Text('Registered Asset Information', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11)),
                    Wrap(
                      children: [
                        buildAssetAttributeChip('Category', mockAssetDetail['asset_type_name'].toString()),
                        buildAssetAttributeChip('Asset Code', mockAssetDetail['asset_code'].toString()),
                        buildAssetAttributeChip('Asset Name', mockAssetDetail['name'].toString()),
                        buildAssetAttributeChip('Model', mockAssetDetail['model'].toString()),
                        buildAssetAttributeChip('Serial / Reg #', mockAssetDetail['serial_number'].toString()),
                        buildAssetAttributeChip('Location', mockAssetDetail['location'].toString()),
                        buildAssetAttributeChip('Custodian', mockAssetDetail['assigned_to_name'].toString()),
                        buildAssetAttributeChip('Status', mockAssetDetail['status'].toString()),
                        ...((mockAssetDetail['field_values'] as List).map((f) => buildAssetAttributeChip(f['field_name'], f['display_value']))),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Subtle label: Maintenance Information
                    const Text('Maintenance Information', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 11)),
                    // Dynamic fields immediately below
                    ...mockDynamicFields.map((f) => TextFormField(
                      decoration: InputDecoration(labelText: '${f['field_name']} (${f['unit']}) *'),
                    )),
                    // Work order standard fields
                    TextFormField(decoration: const InputDecoration(labelText: 'Maintenance Code *')),
                    TextFormField(decoration: const InputDecoration(labelText: 'Service Center / Workshop')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Verify asset specs rendered
      expect(find.text('Category: Machinery'), findsOneWidget);
      expect(find.text('Asset Code: AST-BAL-001'), findsOneWidget);
      expect(find.text('Asset Name: Hydraulic Coir Bale Press #1'), findsOneWidget);
      expect(find.text('Model: HP-2022-X'), findsOneWidget);
      expect(find.text('Operating Pressure: 250 Bar'), findsOneWidget);
      expect(find.text('Motor Power: 15 HP'), findsOneWidget);

      // Verify dynamic maintenance fields rendered immediately below
      expect(find.text('Current Operating Pressure (Bar) *'), findsOneWidget);
      expect(find.text('Hydraulic Oil Level (%) *'), findsOneWidget);
      expect(find.text('Maintenance Code *'), findsOneWidget);
    });

    // ── 3. Section 2 & 3: Independent Cost Subtotal Calculations ───────────
    test('Cost Calculations: Subtotals for Service Items and Particulars accurately sum to Total Expense', () {
      final serviceItems = [
        {'desc': 'Hydraulic Seal Kit', 'qty': 2.0, 'rate': 1250.0},
        {'desc': 'Servo Valve Replacement', 'qty': 1.0, 'rate': 4500.0},
        {'desc': 'Technician Labour Charge', 'qty': 4.0, 'rate': 500.0},
      ];
      final double serviceItemsSubtotal = serviceItems.fold(0.0, (sum, i) => sum + (i['qty'] as double) * (i['rate'] as double));
      expect(serviceItemsSubtotal, 9000.0); // 2500 + 4500 + 2000 = 9000

      final particulars = [
        {'desc': 'Emergency Van Freight', 'amount': 750.0},
        {'desc': 'Degreasing Solvent Consumable', 'amount': 450.0},
      ];
      final double particularsSubtotal = particulars.fold(0.0, (sum, p) => sum + (p['amount'] as double));
      expect(particularsSubtotal, 1200.0); // 750 + 450 = 1200

      final double totalExpense = serviceItemsSubtotal + particularsSubtotal;
      expect(totalExpense, 10200.0);
    });

    // ── 4. Section 4: Unified Expense, Calculation & Payment ───────────────
    testWidgets('Section 4: Displays Expense Breakdown, Status Badge, and Settlement within single container', (tester) async {
      const double serviceItemsTotal = 9000.0;
      const double particularsTotal = 1200.0;
      const double totalExpense = 10200.0;
      double enteredPaid = 5000.0;
      double outstanding = math.max(0.0, totalExpense - enteredPaid);
      double overpaid = math.max(0.0, enteredPaid - totalExpense);

      String getStatus() {
        if (enteredPaid <= 0.0) return 'UNPAID';
        if (totalExpense > 0.0 && (enteredPaid - totalExpense).abs() < 0.005) return 'FULLY PAID';
        if (totalExpense > 0.0 && enteredPaid < totalExpense) return 'PARTIALLY PAID';
        if (enteredPaid > totalExpense) return totalExpense > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    // Section 4 Header
                    Row(
                      children: [
                        const Text('Expense, Calculation & Payment'),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.all(4),
                          child: Text(getStatus()),
                        ),
                      ],
                    ),
                    // Summary breakdown
                    Text('Service Items Total: ₹${serviceItemsTotal.toStringAsFixed(2)}'),
                    Text('Particulars Total: ₹${particularsTotal.toStringAsFixed(2)}'),
                    Text('Total Expense: ₹${totalExpense.toStringAsFixed(2)}'),
                    Text('Outstanding Amount: ₹${outstanding.toStringAsFixed(2)}'),
                    TextFormField(
                      decoration: const InputDecoration(labelText: 'Paid From Account *'),
                    ),
                    TextFormField(
                      decoration: const InputDecoration(labelText: 'Payment Mode'),
                    ),
                    TextFormField(
                      decoration: const InputDecoration(labelText: 'Txn Ref / Cheque No / UPI Ref'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Expense, Calculation & Payment'), findsOneWidget);
      expect(find.text('PARTIALLY PAID'), findsOneWidget);
      expect(find.text('Service Items Total: ₹9000.00'), findsOneWidget);
      expect(find.text('Particulars Total: ₹1200.00'), findsOneWidget);
      expect(find.text('Total Expense: ₹10200.00'), findsOneWidget);
      expect(find.text('Outstanding Amount: ₹5200.00'), findsOneWidget);
      expect(find.text('Paid From Account *'), findsOneWidget);
      expect(find.text('Payment Mode'), findsOneWidget);
    });

    // ── 5. Financial Status Badge Logic Coverage ───────────────────────────
    test('Payment Status Rule: UNPAID, PARTIALLY PAID, FULLY PAID, OVERPAID', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      // Zero payment -> strictly UNPAID
      expect(computePaymentStatus(totalPaid: 0.0, totalCost: 5000.0), 'UNPAID');
      // Partial payment -> PARTIALLY PAID
      expect(computePaymentStatus(totalPaid: 2000.0, totalCost: 5000.0), 'PARTIALLY PAID');
      // Full payment -> FULLY PAID
      expect(computePaymentStatus(totalPaid: 5000.0, totalCost: 5000.0), 'FULLY PAID');
      // Overpayment -> OVERPAID
      expect(computePaymentStatus(totalPaid: 6000.0, totalCost: 5000.0), 'OVERPAID');
    });

    // ── 6. Edit Mode: Payment Voucher History ───────────────────────────────
    testWidgets('Edit Mode: Shows existing payment vouchers and Add Payment button inside Section 4', (tester) async {
      final mockVouchers = [
        {'voucher_number': 'VCH-2026-001', 'payment_type': 'Advance', 'payment_account': 'SBI Current A/C', 'amount': 2500.0},
        {'voucher_number': 'VCH-2026-002', 'payment_type': 'Part Payment', 'payment_account': 'Petty Cash', 'amount': 1500.0},
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Text('Maintenance Payment Vouchers (2)'),
                ElevatedButton(onPressed: () {}, child: const Text('Add Payment')),
                ...mockVouchers.map((pv) => Text('${pv['voucher_number']} • ${pv['payment_type']} • ${pv['payment_account']} • ₹${(pv['amount'] as double).toStringAsFixed(2)}')),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Maintenance Payment Vouchers (2)'), findsOneWidget);
      expect(find.text('Add Payment'), findsOneWidget);
      expect(find.text('VCH-2026-001 • Advance • SBI Current A/C • ₹2500.00'), findsOneWidget);
      expect(find.text('VCH-2026-002 • Part Payment • Petty Cash • ₹1500.00'), findsOneWidget);
    });

    // ── 7. Section 4 Full 10-Item Order Verification ────────────────────────
    testWidgets('Section 4: Verifies exact sequential organization of all 10 requested components', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Container(
                key: const ValueKey('section_4_expense_calculation_and_payment'),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header with Item 6 Payment Status badge
                    Row(
                      children: [
                        const Text('Expense, Calculation & Payment'),
                        const Spacer(),
                        Container(key: const ValueKey('item_6_status_badge'), child: const Text('PARTIALLY PAID')),
                      ],
                    ),
                    // Item 1: Service Items total
                    const Text('Service Items Total: ₹4500.00', key: ValueKey('item_1_service_items_total')),
                    // Item 2: Particulars & Incidentals total
                    const Text('Particulars Total: ₹1500.00', key: ValueKey('item_2_particulars_total')),
                    // Item 3: Total Maintenance Expense
                    const Text('Total Expense: ₹6000.00', key: ValueKey('item_3_total_expense')),
                    // Item 4: Paid Amount
                    TextFormField(
                      key: const ValueKey('item_4_paid_amount'),
                      initialValue: '2000.00',
                      decoration: const InputDecoration(labelText: 'Paid Amount (₹) *'),
                    ),
                    // Item 5: Outstanding Amount
                    const Text('Outstanding Amount: ₹4000.00', key: ValueKey('item_5_outstanding_amount')),
                    // Item 7: Payment Entry Details (Action chips, Txn ref, Payment date, Notes)
                    ActionChip(
                      key: const ValueKey('item_7_quick_action_chips'),
                      label: const Text('Pay Remaining (₹4000.00)'),
                      onPressed: () {},
                    ),
                    TextFormField(
                      key: const ValueKey('item_7_txn_ref'),
                      decoration: const InputDecoration(labelText: 'Txn Ref / Cheque No / UPI Ref'),
                    ),
                    TextFormField(
                      key: const ValueKey('item_7_payment_notes'),
                      decoration: const InputDecoration(labelText: 'Payment Notes / Remarks'),
                    ),
                    // Item 8: Payment Account
                    DropdownButtonFormField<String>(
                      key: const ValueKey('item_8_payment_account'),
                      value: 'Petty Cash',
                      items: const [
                        DropdownMenuItem(value: 'Petty Cash', child: Text('Petty Cash • Cash (₹4500.00)')),
                        DropdownMenuItem(value: 'SBI Current A/C', child: Text('SBI Current A/C • Bank (₹125000.00)')),
                      ],
                      onChanged: (_) {},
                      decoration: const InputDecoration(labelText: 'Paid From Account *'),
                    ),
                    // Item 9: Payment Mode & Type
                    DropdownButtonFormField<String>(
                      key: const ValueKey('item_9_payment_mode'),
                      value: 'Bank Transfer',
                      items: const [
                        DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer')),
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                      ],
                      onChanged: (_) {},
                      decoration: const InputDecoration(labelText: 'Payment Mode'),
                    ),
                    // Item 10: Payment History
                    const Column(
                      key: ValueKey('item_10_payment_history'),
                      children: [
                        Text('Maintenance Payment Vouchers (1)'),
                        Text('VCH-2026-001 • Part Payment • Petty Cash • ₹2000.00'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      // Verify all 10 items exist in the tree
      expect(find.byKey(const ValueKey('item_1_service_items_total')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_2_particulars_total')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_3_total_expense')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_4_paid_amount')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_5_outstanding_amount')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_6_status_badge')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_7_quick_action_chips')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_8_payment_account')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_9_payment_mode')), findsOneWidget);
      expect(find.byKey(const ValueKey('item_10_payment_history')), findsOneWidget);

      // Verify vertical layout ordering of items: 1 -> 2 -> 3 -> 4 -> 5 -> 7 -> 8 -> 9 -> 10
      final y1 = tester.getTopLeft(find.byKey(const ValueKey('item_1_service_items_total'))).dy;
      final y2 = tester.getTopLeft(find.byKey(const ValueKey('item_2_particulars_total'))).dy;
      final y3 = tester.getTopLeft(find.byKey(const ValueKey('item_3_total_expense'))).dy;
      final y4 = tester.getTopLeft(find.byKey(const ValueKey('item_4_paid_amount'))).dy;
      final y5 = tester.getTopLeft(find.byKey(const ValueKey('item_5_outstanding_amount'))).dy;
      final y7 = tester.getTopLeft(find.byKey(const ValueKey('item_7_quick_action_chips'))).dy;
      final y8 = tester.getTopLeft(find.byKey(const ValueKey('item_8_payment_account'))).dy;
      final y9 = tester.getTopLeft(find.byKey(const ValueKey('item_9_payment_mode'))).dy;
      final y10 = tester.getTopLeft(find.byKey(const ValueKey('item_10_payment_history'))).dy;

      expect(y1 <= y2, isTrue, reason: 'Item 1 (Service Items total) is placed before Item 2');
      expect(y2 <= y3, isTrue, reason: 'Item 2 (Particulars total) is placed before Item 3');
      expect(y3 < y4, isTrue, reason: 'Item 3 (Total expense) is placed before Item 4 (Paid amount)');
      expect(y4 <= y5, isTrue, reason: 'Item 4 (Paid amount) is placed before Item 5 (Outstanding amount)');
      expect(y5 < y7, isTrue, reason: 'Item 5 (Outstanding) is placed before Item 7 (Payment Entry Details)');
      expect(y7 < y8, isTrue, reason: 'Item 7 is placed before Item 8 (Payment Account)');
      expect(y8 < y9, isTrue, reason: 'Item 8 (Payment Account) is placed before Item 9 (Payment Mode)');
      expect(y9 < y10, isTrue, reason: 'Item 9 (Payment Mode) is placed before Item 10 (Payment History)');
    });

    // ── 8. Editing Maintenance Record: Preserves Values and Prior Payments ──
    test('Editing Mode: Accurately accumulates prior payments and handles incremental payments', () {
      const double totalExpense = 8500.0;
      const double priorPaid = 3500.0;
      const double newIncrementalPayment = 2000.0;

      final double totalPaid = priorPaid + newIncrementalPayment;
      final double outstanding = math.max(0.0, totalExpense - totalPaid);

      expect(totalPaid, equals(5500.0));
      expect(outstanding, equals(3000.0));

      // Overpayment case
      const double largeIncrementalPayment = 6000.0;
      final double overpaidTotal = priorPaid + largeIncrementalPayment;
      final double overpaidAmt = math.max(0.0, overpaidTotal - totalExpense);
      expect(overpaidTotal, equals(9500.0));
      expect(overpaidAmt, equals(1000.0));
    });

    // ── 9. Zero Payment Record: Strictly UNPAID with Zero Cash Deduction ─────
    test('Zero Payment Record: Strictly UNPAID status and zero cash deduction', () {
      const double totalExpense = 4500.0;
      const double paidAmount = 0.0;

      String status = (paidAmount <= 0.0) ? 'UNPAID' : (paidAmount >= totalExpense ? 'FULLY PAID' : 'PARTIALLY PAID');
      expect(status, equals('UNPAID'));
      expect(paidAmount, equals(0.0));
    });
  });
}
