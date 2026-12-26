import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import 'dashboard_screen.dart';

class AccessDeniedScreen extends StatelessWidget {
  final String? module;
  final String? action;
  final String? message;

  const AccessDeniedScreen({
    super.key,
    this.module,
    this.action,
    this.message,
  });

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context, listen: false);
    final theme = Theme.of(context);

    String detailText;
    if (message != null && message!.isNotEmpty) {
      detailText = message!;
    } else if (module != null && action != null) {
      detailText =
          "Your current role '${company.currentRole ?? "User"}' does not have '$action' permission for the '$module' module in ${company.companyName}.";
    } else if (module != null) {
      detailText =
          "Your current role '${company.currentRole ?? "User"}' does not have access to the '$module' module in ${company.companyName}.";
    } else {
      detailText =
          "You do not have sufficient permissions to view this screen with your current role '${company.currentRole ?? "User"}' in ${company.companyName}.";
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Access Denied'),
        backgroundColor: Colors.red.shade700,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const DashboardScreen()),
              );
            }
          },
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32.0, vertical: 24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: theme.brightness == Brightness.dark
                        ? Colors.red.withValues(alpha: 0.18)
                        : Colors.red.shade50,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.shield_outlined,
                    size: 64,
                    color: theme.brightness == Brightness.dark
                        ? Colors.red.shade300
                        : Colors.red.shade700,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  "Access Restricted",
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurface,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  detailText,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pushAndRemoveUntil(
                      context,
                      MaterialPageRoute(builder: (_) => const DashboardScreen()),
                      (route) => false,
                    );
                  },
                  icon: const Icon(Icons.dashboard),
                  label: const Text("Return to Dashboard"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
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
