import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'company_select_screen.dart';
import 'admin/super_admin_landing_screen.dart';
import '../widgets/form_validation_helper.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({Key? key}) : super(key: key);

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _coordinator = FormValidationCoordinator();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<ApiService>(context, listen: false).initBaseUrl().then((_) {
        if (mounted) setState(() {});
      });
    });
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!await _coordinator.validateAndFocus()) {
      if (mounted) setState(() {});
      return;
    }
    if (!mounted) return;
    setState(() => _isLoading = true);
    final apiService = Provider.of<ApiService>(context, listen: false);
    final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
    companyProvider.clear();
    final error = await apiService.login(
      _usernameController.text.trim(),
      _passwordController.text,
    );
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (error == null) {
      final enteredUsername = _usernameController.text.trim();
      final unameLower = enteredUsername.toLowerCase();
      final isSuperUser = (unameLower == 'admin');
      final prefs = await SharedPreferences.getInstance();
      if (isSuperUser) {
        companyProvider.currentUsername = enteredUsername;
        companyProvider.isGlobalAdmin = true;
        companyProvider.userGlobalRole = 'SuperAdmin';
        await prefs.setBool('is_global_admin', true);
        await prefs.setString('user_global_role', 'SuperAdmin');
      } else {
        companyProvider.currentUsername = enteredUsername;
        companyProvider.isGlobalAdmin = false;
        companyProvider.userGlobalRole = null;
        await prefs.remove('is_global_admin');
        await prefs.remove('user_global_role');
      }

      try {
        final profile = await apiService.fetchUserProfile();
        if (!mounted) return;
        if (profile != null) {
          final orgs = (profile['organisations'] as List<dynamic>?) ?? [];
          final companies = (profile['companies'] as List<dynamic>?) ?? [];
          companyProvider.setAvailableEntities(
            orgs: orgs,
            companies: companies,
            userRole: profile['role']?.toString() ?? (isSuperUser ? 'SuperAdmin' : null),
            isGlobalAdmin: profile['is_global_admin'] == true || isSuperUser,
            username: enteredUsername,
            profilePic: profile['profile_pic']?.toString(),
            permissions: profile['permissions'] as List<dynamic>?,
            userId: profile['id'] is int ? profile['id'] as int : int.tryParse(profile['id']?.toString() ?? ''),
          );

          companyProvider.globalFormatSettings = profile['global_format_settings'] is Map
              ? Map<String, dynamic>.from(profile['global_format_settings'] as Map)
              : null;

          if (companyProvider.isSystemLevelScope && companyProvider.hasSuperAdminAuthority) {
            // For System-Level SuperAdmin, ensure context starts in clean Global state
            await companyProvider.clearActiveContext(apiService);
          } else {
            // Organization-Level and Company-Level users always land on Select Company first
            await companyProvider.clearActiveCompany(apiService);
          }
          await companyProvider.syncActiveFormatSettings(apiService);
        } else if (!isSuperUser) {
          await companyProvider.clearActiveCompany(apiService);
        }
      } catch (e) {
        debugPrint("[LoginScreen] Error resolving company profile: $e");
        if (!isSuperUser) {
          await companyProvider.clearActiveCompany(apiService);
        }
      }

      if (mounted) {
        SyncService.triggerAutoSync(debounceSeconds: 1);
        if (companyProvider.isSystemLevelScope && companyProvider.hasSuperAdminAuthority) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (context) => const SuperAdminLandingScreen(),
            ),
            (route) => false,
          );
        } else {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (context) => const CompanySelectScreen(isFirstLogin: true),
            ),
            (route) => false,
          );
        }
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _showServerSettingsDialog() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final urlController = TextEditingController(text: apiService.baseUrl);
    final dlgCoordinator = FormValidationCoordinator();
    String? testStatus;
    bool isTesting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.dns, color: Colors.teal),
              SizedBox(width: 8),
              Expanded(child: Text("Server & Database Settings")),
            ],
          ),
          content: SingleChildScrollView(
            child: Form(
              key: dlgCoordinator.formKey,
              autovalidateMode: dlgCoordinator.autovalidateMode,
              onChanged: dlgCoordinator.onFormChanged,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Configure the cloud backend server connected to the Hostinger MySQL database:",
                    style: TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  const AppRequiredLegend(),
                  const SizedBox(height: 8),
                  ValidationSummaryBanner(coordinator: dlgCoordinator),
                  TextFormField(
                    controller: urlController,
                    decoration: appInputDecoration(
                      label: "Server URL",
                      required: true,
                      hintText: "https://api.am.veininfotech.com",
                      prefixIcon: const Icon(Icons.link),
                    ),
                    validator: (v) {
                      final req = AppValidators.requiredText(v, 'Server URL');
                      if (req != null) return req;
                      final uri = Uri.tryParse(v!.trim());
                      if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
                        return 'Enter a valid http:// or https:// server URL';
                      }
                      return null;
                    },
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.cloud_done, size: 16, color: Colors.teal),
                      label: const Text("Production VPS (Hostinger)"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "https://api.am.veininfotech.com";
                          testStatus = null;
                        });
                      },
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.computer, size: 16, color: Colors.blueGrey),
                      label: const Text("Local Dev (127.0.0.1:8000)"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "http://127.0.0.1:8000";
                          testStatus = null;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: isTesting
                      ? null
                      : () async {
                          setDialogState(() {
                            isTesting = true;
                            testStatus = "Waking/testing server (may take up to ~45s if idle)...";
                          });
                          final testUrl = urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
                          final stopwatch = Stopwatch()..start();
                          try {
                            final uri = Uri.parse('$testUrl/health');
                            final res = await http.get(uri).timeout(const Duration(seconds: 65));
                            stopwatch.stop();
                            if (res.statusCode == 200) {
                              try {
                                final data = jsonDecode(res.body);
                                final dbStatus = data['database']?.toString() ?? 'connected';
                                if (dbStatus == 'connected') {
                                  setDialogState(() {
                                    isTesting = false;
                                    testStatus = "Success! Web server & Hostinger MySQL connected (${stopwatch.elapsedMilliseconds}ms)";
                                  });
                                } else {
                                  setDialogState(() {
                                    isTesting = false;
                                    testStatus = "Warning: Web server reachable, but MySQL timed out ($dbStatus)";
                                  });
                                }
                              } catch (_) {
                                setDialogState(() {
                                  isTesting = false;
                                  testStatus = "Success! Server reachable (${stopwatch.elapsedMilliseconds}ms)";
                                });
                              }
                            } else {
                              setDialogState(() {
                                isTesting = false;
                                testStatus = "Server responded with HTTP ${res.statusCode}";
                              });
                            }
                          } catch (e) {
                            stopwatch.stop();
                            setDialogState(() {
                              isTesting = false;
                              testStatus = "Connection failed: $e";
                            });
                          }
                        },
                  icon: isTesting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check, size: 18),
                  label: Text(isTesting ? "Checking..." : "Test Connection"),
                ),
                if (testStatus != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: testStatus!.startsWith("Success")
                          ? Colors.green.shade50
                          : Colors.red.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: testStatus!.startsWith("Success")
                            ? Colors.green.shade300
                            : Colors.red.shade300,
                      ),
                    ),
                    child: Text(
                      testStatus!,
                      style: TextStyle(
                        fontSize: 12,
                        color: testStatus!.startsWith("Success")
                            ? Colors.green.shade900
                            : Colors.red.shade900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!await dlgCoordinator.validateAndFocus()) {
                  setDialogState(() {});
                  return;
                }
                final newUrl = urlController.text.trim();
                await apiService.setBaseUrl(newUrl);
                if (mounted) {
                  setState(() {});
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text("Server URL updated: $newUrl")),
                  );
                }
              },
              child: const Text("Save"),
            ),
            ],
        ),
      ),
    ).whenComplete(() {
      dlgCoordinator.dispose();
      urlController.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text("Account Manager - Login"),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: "Server Settings",
            onPressed: _showServerSettingsDialog,
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32.0),
          child: Form(
            key: _coordinator.formKey,
            autovalidateMode: _coordinator.autovalidateMode,
            onChanged: _coordinator.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.account_balance, size: 64, color: Colors.teal),
                const SizedBox(height: 12),
                const AppRequiredLegend(),
                const SizedBox(height: 12),
                ValidationSummaryBanner(coordinator: _coordinator),
                TextFormField(
                  controller: _usernameController,
                  decoration: appInputDecoration(
                    label: "Username",
                    required: true,
                    hintText: "Enter username",
                    prefixIcon: const Icon(Icons.person),
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Username'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _passwordController,
                  decoration: appInputDecoration(
                    label: "Password",
                    required: true,
                    hintText: "Enter password",
                    prefixIcon: const Icon(Icons.lock),
                  ),
                  obscureText: true,
                  validator: (v) => AppValidators.requiredText(v, 'Password'),
                ),
              const SizedBox(height: 12),
              InkWell(
                onTap: _showServerSettingsDialog,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.cloud_outlined, size: 16, color: Colors.grey),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          "Server: ${apiService.baseUrl}",
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.edit, size: 12, color: Colors.grey),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _isLoading
                  ? const CircularProgressIndicator()
                  : SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _login,
                        child: const Text("Login", style: TextStyle(fontSize: 16)),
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
