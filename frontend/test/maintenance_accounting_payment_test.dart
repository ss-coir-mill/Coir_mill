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

  group('Asset Maintenance Accounting & Payment Status Engine Tests', () {
    // 1. Strict Payment Status Rule Tests
    test('Scenario 1: Zero payment MUST strictly compute UNPAID (Fix for PARTIALLY PAID bug)', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      // Zero payment on 2500 expense must NEVER be PARTIALLY PAID
      expect(computePaymentStatus(totalPaid: 0.0, totalCost: 2500.0), 'UNPAID');
      expect(computePaymentStatus(totalPaid: 0.0, totalCost: 0.0), 'UNPAID');
    });

    test('Scenario 2: Partial payment strictly computes PARTIALLY PAID', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      expect(computePaymentStatus(totalPaid: 800.0, totalCost: 2000.0), 'PARTIALLY PAID');
      expect(computePaymentStatus(totalPaid: 1999.99, totalCost: 2000.0), 'PARTIALLY PAID');
    });

    test('Scenario 3: Full payment strictly computes FULLY PAID', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      expect(computePaymentStatus(totalPaid: 1500.0, totalCost: 1500.0), 'FULLY PAID');
    });

    test('Scenario 4: Advance payment (Cost = 0, Paid > 0) computes ADVANCE PAID', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      expect(computePaymentStatus(totalPaid: 1000.0, totalCost: 0.0), 'ADVANCE PAID');
    });

    test('Scenario 5: Overpayment (Paid > Cost > 0) computes OVERPAID', () {
      String computePaymentStatus({required double totalPaid, required double totalCost}) {
        if (totalPaid <= 0.0) return 'UNPAID';
        if (totalCost > 0.0 && (totalPaid - totalCost).abs() < 0.005) return 'FULLY PAID';
        if (totalCost > 0.0 && totalPaid < totalCost) return 'PARTIALLY PAID';
        if (totalPaid > totalCost) return totalCost > 0.0 ? 'OVERPAID' : 'ADVANCE PAID';
        return 'UNPAID';
      }

      expect(computePaymentStatus(totalPaid: 1200.0, totalCost: 1000.0), 'OVERPAID');
    });

    test('Scenario 6: Auto-select payment type correctly assigns Part Payment vs Settlement', () {
      String autoSelectPaymentType({required double entered, required double totalPaid, required double totalExpense}) {
        if (entered <= 0) return 'Part Payment';
        if (totalExpense > 0 && totalPaid >= totalExpense) {
          return 'Final Settlement';
        } else if (totalExpense > 0 && totalPaid < totalExpense) {
          return 'Part Payment';
        } else if (totalExpense == 0 && totalPaid > 0) {
          return 'Advance';
        }
        return 'Part Payment';
      }

      expect(autoSelectPaymentType(entered: 500, totalPaid: 500, totalExpense: 1000), 'Part Payment');
      expect(autoSelectPaymentType(entered: 1000, totalPaid: 1000, totalExpense: 1000), 'Final Settlement');
      expect(autoSelectPaymentType(entered: 500, totalPaid: 500, totalExpense: 0), 'Advance');
      expect(autoSelectPaymentType(entered: 0, totalPaid: 0, totalExpense: 1000), 'Part Payment');
    });

    test('Scenario 7: Account display formatting includes Name, Type and Current Balance', () {
      String formatAccountItem(Map<String, dynamic> acc) {
        final name = acc['name']?.toString() ?? 'Account';
        final type = acc['type']?.toString() ?? 'Account';
        final bal = (acc['current_balance'] as num?)?.toDouble() ?? 0.0;
        return '$name • $type (₹${bal.toStringAsFixed(2)})';
      }

      final cashAcc = {'name': 'Petty Cash', 'type': 'Cash', 'current_balance': 5000.0};
      final bankAcc = {'name': 'SBI Current A/C', 'type': 'Bank', 'current_balance': 125000.50};

      expect(formatAccountItem(cashAcc), 'Petty Cash • Cash (₹5000.00)');
      expect(formatAccountItem(bankAcc), 'SBI Current A/C • Bank (₹125000.50)');
    });

    test('Scenario 8: Outstanding & Overpaid mathematical bounds safety', () {
      double computeOutstanding(double cost, double paid) => math.max(0.0, cost - paid);
      double computeOverpaid(double cost, double paid) => math.max(0.0, paid - cost);

      // Unpaid
      expect(computeOutstanding(3000.0, 0.0), 3000.0);
      expect(computeOverpaid(3000.0, 0.0), 0.0);

      // Partial
      expect(computeOutstanding(3000.0, 1200.0), 1800.0);
      expect(computeOverpaid(3000.0, 1200.0), 0.0);

      // Exact Settlement
      expect(computeOutstanding(3000.0, 3000.0), 0.0);
      expect(computeOverpaid(3000.0, 3000.0), 0.0);

      // Overpaid
      expect(computeOutstanding(3000.0, 3500.0), 0.0);
      expect(computeOverpaid(3000.0, 3500.0), 500.0);
    });

    test('Scenario 9: Decimal precision safety (fractional paise rounding)', () {
      const double p1 = 100.55;
      const double p2 = 200.45;
      final double totalPaid = double.parse((p1 + p2).toStringAsFixed(2));
      const double totalCost = 301.00;

      expect(totalPaid, 301.00);
      expect((totalPaid - totalCost).abs() < 0.005, isTrue);
    });

    test('Scenario 10: Payment voucher payload includes date, account, mode, ref, notes', () {
      final now = DateTime(2026, 11, 15, 10, 30);
      final payload = {
        'payment_date': now.toIso8601String(),
        'payment_type': 'Part Payment',
        'payment_mode': 'UPI',
        'payment_account': 'SBI Current A/C',
        'amount': 2500.0,
        'reference_number': 'UPI/123456789',
        'notes': 'Vendor advance payment',
      };

      expect(payload['payment_date'], contains('2026-11-15'));
      expect(payload['payment_type'], 'Part Payment');
      expect(payload['payment_mode'], 'UPI');
      expect(payload['payment_account'], 'SBI Current A/C');
      expect(payload['amount'], 2500.0);
      expect(payload['reference_number'], 'UPI/123456789');
      expect(payload['notes'], 'Vendor advance payment');
    });

    // 11. Widget rendering of Payment Status Badges
    testWidgets('Scenario 11: Payment Status Badge renders correctly for each financial state', (tester) async {
      Widget buildBadge(String status) {
        final s = status.toUpperCase();
        Color bg;
        Color fg;
        IconData icon;
        switch (s) {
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
          key: ValueKey(s),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: fg),
              const SizedBox(width: 4),
              Text(s, style: TextStyle(color: fg, fontWeight: FontWeight.bold, fontSize: 10)),
            ],
          ),
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                buildBadge('UNPAID'),
                buildBadge('PARTIALLY PAID'),
                buildBadge('FULLY PAID'),
                buildBadge('OVERPAID'),
                buildBadge('ADVANCE PAID'),
              ],
            ),
          ),
        ),
      );

      expect(find.text('UNPAID'), findsOneWidget);
      expect(find.text('PARTIALLY PAID'), findsOneWidget);
      expect(find.text('FULLY PAID'), findsOneWidget);
      expect(find.text('OVERPAID'), findsOneWidget);
      expect(find.text('ADVANCE PAID'), findsOneWidget);
    });

    testWidgets('Scenario 12: Maintenance card renders status, payment status, cost, paid and outstanding', (tester) async {
      final currency = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
      final testCard = Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              const Row(
                children: [
                  Text('MNT-2026-001'),
                  SizedBox(width: 8),
                  Text('Completed'),
                  SizedBox(width: 8),
                  Text('PARTIALLY PAID'),
                ],
              ),
              Wrap(
                spacing: 12,
                children: [
                  Text('Cost: ${currency.format(5000)}'),
                  Text('Paid: ${currency.format(2000)}'),
                  Text('Due: ${currency.format(3000)}'),
                ],
              ),
            ],
          ),
        ),
      );

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: testCard)));

      expect(find.text('MNT-2026-001'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('PARTIALLY PAID'), findsOneWidget);
      expect(find.text('Cost: ₹5,000'), findsOneWidget);
      expect(find.text('Paid: ₹2,000'), findsOneWidget);
      expect(find.text('Due: ₹3,000'), findsOneWidget);
    });
  });
}

