import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/employee_advance_dialog.dart';
import 'hr_screen.dart';

/// Screen presenting the three distinct transaction workflows for HR & Payroll:
/// 1. Employee Advance: Direct advance payment via Central Transaction Engine.
/// 2. Job Work Entry: Operational piece-rate production log (no immediate ledger debit).
/// 3. Create Payroll: Direct payroll calculation settling attendance, job work & advances.
class HrPayrollWorkflowSelectionScreen extends StatelessWidget {
  const HrPayrollWorkflowSelectionScreen({super.key});

  void _openAdvanceDialog(BuildContext context) async {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    if (company.isReadOnly || (!company.isSuperAdmin && !company.hasPermission('hr.advances', 'disburse'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: Missing hr.advances.disburse permission.')),
      );
      return;
    }

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const EmployeeAdvanceDialog(),
    );

    if (result == true && context.mounted) {
      // Pop back to DailyLedgerScreen indicating a new transaction was posted
      Navigator.pop(context, true);
    }
  }

  void _navigateToJobWork(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    if (company.isReadOnly || (!company.isSuperAdmin && !company.hasPermission('hr.job_work', 'create'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: Missing hr.job_work.create permission.')),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const HrEmployeesScreen(
          initialTabIndex: 2,
          autoOpenAddJobWork: true,
        ),
      ),
    );
  }

  void _navigateToCreatePayroll(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    if (company.isReadOnly || (!company.isSuperAdmin && !company.hasPermission('hr.payroll', 'calculate'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Access Denied: Missing hr.payroll.calculate permission.')),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const HrEmployeesScreen(
          initialTabIndex: 3,
          autoOpenCreatePayroll: true,
        ),
      ),
    ).then((result) {
      if (result == true && context.mounted) {
        Navigator.pop(context, true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);

    // Canonical permission ownership check (eliminate cross-module ledger duplication)
    final canAdvance = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.advances', 'disburse')
    );

    final canJobWork = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.job_work', 'create')
    );

    final canPayroll = !company.isReadOnly && (
        company.isSuperAdmin ||
        company.hasPermission('hr.payroll', 'calculate')
    );

    return CustomScaffold(
      title: 'HR & Payroll Workflows',
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Info Card
                Card(
                  elevation: 0,
                  color: Colors.indigo.shade50,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.indigo.shade200),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.people_alt, color: Colors.indigo.shade800, size: 28),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'HR & Payroll Transaction Workflows',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: Colors.indigo.shade900,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Select the appropriate HR workflow below. Record an employee advance to disburse funds immediately, log piece-rate job work for production tracking, or execute direct payroll calculation with advance adjustments.',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.indigo.shade900.withValues(alpha: 0.85),
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                Text(
                  'Select Workflow',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade800,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose how you want to record HR activity or financial transactions',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 16),

                // Workflow Cards Grid / List
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth > 700;
                    return Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        // 1. Employee Advance Card
                        SizedBox(
                          width: isWide ? (constraints.maxWidth - 32) / 3 : constraints.maxWidth,
                          child: _buildWorkflowCard(
                            context: context,
                            title: 'Employee Advance',
                            badge: 'Financial Payment',
                            badgeColor: Colors.amber.shade900,
                            badgeBgColor: Colors.amber.shade100,
                            icon: Icons.price_change,
                            accentColor: Colors.amber.shade800,
                            description:
                                'Record a cash or bank advance issued to an employee before regular payroll settlement. Debits account & posts to Daily Ledger.',
                            features: const [
                              'Immediate ledger debit voucher',
                              'Updates Payment Account balance',
                              'Tracks outstanding advance balance',
                              'Adjustable during monthly payroll',
                            ],
                            actionLabel: 'Record Advance',
                            isEnabled: canAdvance,
                            onTap: () => _openAdvanceDialog(context),
                          ),
                        ),

                        // 2. Job Work Entry Card
                        SizedBox(
                          width: isWide ? (constraints.maxWidth - 32) / 3 : constraints.maxWidth,
                          child: _buildWorkflowCard(
                            context: context,
                            title: 'Job Work Entry',
                            badge: 'Operational Record',
                            badgeColor: Colors.indigo.shade900,
                            badgeBgColor: Colors.indigo.shade100,
                            icon: Icons.handyman_outlined,
                            accentColor: Colors.indigo.shade700,
                            description:
                                'Log piece-rate production work, unit quantities, and employee earnings. Operational tracking with no immediate cash outflow.',
                            features: const [
                              'Logs finished unit quantities & rates',
                              'Calculates employee earnings',
                              'No immediate cash or ledger deduction',
                              'Automatically included in payroll run',
                            ],
                            actionLabel: 'Log Job Work',
                            isEnabled: canJobWork,
                            onTap: () => _navigateToJobWork(context),
                          ),
                        ),

                        // 3. Create Payroll Card
                        SizedBox(
                          width: isWide ? (constraints.maxWidth - 32) / 3 : constraints.maxWidth,
                          child: _buildWorkflowCard(
                            context: context,
                            title: 'Create Payroll',
                            badge: 'Direct Payroll Run',
                            badgeColor: Colors.teal.shade900,
                            badgeBgColor: Colors.teal.shade100,
                            icon: Icons.payments_outlined,
                            accentColor: Colors.teal.shade700,
                            description:
                                'Generate payroll directly across selected wage types and date ranges. Combines attendance wages, job work, and advance deductions.',
                            features: const [
                              'Combines attendance & job work',
                              'Deducts advances without double-counting',
                              'Supports Daily, Hourly & Monthly staff',
                              'Generates net payable settlement batches',
                            ],
                            actionLabel: 'Create Payroll',
                            isEnabled: canPayroll,
                            onTap: () => _navigateToCreatePayroll(context),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWorkflowCard({
    required BuildContext context,
    required String title,
    required String badge,
    required Color badgeColor,
    required Color badgeBgColor,
    required IconData icon,
    required Color accentColor,
    required String description,
    required List<String> features,
    required String actionLabel,
    required bool isEnabled,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isEnabled ? accentColor.withValues(alpha: 0.25) : Colors.grey.shade300,
          width: 1.5,
        ),
      ),
      child: InkWell(
        onTap: isEnabled ? onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: accentColor, size: 28),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: badgeBgColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Title
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),

              // Description
              Text(
                description,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),

              // Feature bullets
              ...features.map(
                (f) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_outline, size: 15, color: accentColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          f,
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Action Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: isEnabled ? onTap : null,
                  icon: Icon(Icons.arrow_forward, size: 16),
                  label: Text(isEnabled ? actionLabel : 'Access Restricted'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey.shade200,
                    disabledForegroundColor: Colors.grey.shade500,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    elevation: 0,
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
