import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dashboard_screen.dart';
import 'company_select_screen.dart';
import 'admin/super_admin_landing_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({Key? key}) : super(key: key);

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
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
      if (isSuperUser) {
        companyProvider.currentUsername = enteredUsername;
        companyProvider.isGlobalAdmin = true;
        companyProvider.userGlobalRole = 'SuperAdmin';
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('is_global_admin', true);
        await prefs.setString('user_global_role', 'SuperAdmin');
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
          );

          // Only auto-select single company for ordinary company-level users (never for SuperAdmin or OrgAdmin)
          if (!companyProvider.isSuperAdmin &&
              !isSuperUser &&
              !companyProvider.isOrgAdmin &&
              companies.length == 1 &&
              (companies.first['status'] == 'Active' || companies.first['status'] == null)) {
            await companyProvider.setActiveCompany(
              apiService,
              Map<String, dynamic>.from(companies.first as Map),
            );
            if (mounted) {
              SyncService.triggerAutoSync(debounceSeconds: 1);
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (context) => const DashboardScreen()),
              );
              return;
            }
          } else if (companyProvider.isSuperAdmin || isSuperUser) {
            // For SuperAdmin, ensure context starts in clean Global state
            await companyProvider.clearActiveContext(apiService);
          }
        }
      } catch (e) {
        debugPrint("[LoginScreen] Error resolving company profile: $e");
      }

      if (mounted) {
        SyncService.triggerAutoSync(debounceSeconds: 1);
        if (companyProvider.isSuperAdmin) {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (context) => const SuperAdminLandingScreen(),
            ),
            (route) => false,
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (context) => const CompanySelectScreen(isFirstLogin: true),
            ),
          );
        }
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error ?? 'Login failed. Please check credentials.'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  void _showServerSettingsDialog() {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final urlController = TextEditingController(text: apiService.baseUrl);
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
              Text("Server & Database Settings"),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  "Configure the cloud backend server connected to the Hostinger MySQL database:",
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: "Server URL",
                    hintText: "https://coir-mill.onrender.com",
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.cloud_done, size: 16, color: Colors.teal),
                      label: const Text("Cloud (Hostinger Database)"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "https://coir-mill.onrender.com";
                          testStatus = null;
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text("Android Emulator"),
                      onPressed: () {
                        setDialogState(() {
                          urlController.text = "http://127.0.0.1:8000";
                          testStatus = null;
                        });
                      },
                    ),
                    ActionChip(
                      label: const Text("Localhost"),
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
                            testStatus = "Testing connection to server...";
                          });
                          final testUrl = urlController.text.trim().replaceAll(RegExp(r'/+$'), '');
                          final stopwatch = Stopwatch()..start();
                          try {
                            final uri = Uri.parse('$testUrl/health');
                            final res = await http.get(uri).timeout(const Duration(seconds: 15));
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () async {
                final newUrl = urlController.text.trim();
                if (newUrl.isNotEmpty) {
                  await apiService.setBaseUrl(newUrl);
                  if (mounted) {
                    setState(() {});
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text("Server URL updated: $newUrl")),
                    );
                  }
                }
              },
              child: const Text("Save"),
            ),
          ],
        ),
      ),
    );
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.account_balance, size: 64, color: Colors.teal),
              const SizedBox(height: 16),
              TextField(
                controller: _usernameController,
                decoration: const InputDecoration(
                  labelText: "Username",
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _passwordController,
                decoration: const InputDecoration(
                  labelText: "Password",
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.lock),
                ),
                obscureText: true,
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
    );
  }
}
