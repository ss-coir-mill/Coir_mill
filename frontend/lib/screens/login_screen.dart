import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'company_select_screen.dart';
import 'dashboard_screen.dart';
import 'organization_home_screen.dart';
import 'admin/super_admin_landing_screen.dart';
import '../widgets/download_app_dialog.dart';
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
  bool _obscurePassword = true;
  bool _rememberMe = true;
  String? _loginError;

  @override
  void initState() {
    super.initState();
    _loadSavedLoginPreferences();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<ApiService>(context, listen: false).initBaseUrl().then((_) {
        if (mounted) setState(() {});
      });
    });
  }

  Future<void> _loadSavedLoginPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rem = prefs.getBool('remember_me') ?? true;
      final savedUser = (prefs.getString('saved_username') ?? '').trim();
      if (!mounted) return;
      setState(() {
        _rememberMe = rem;
        if (rem && savedUser.isNotEmpty && _usernameController.text.isEmpty) {
          _usernameController.text = savedUser;
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_isLoading) return;
    setState(() => _loginError = null);
    if (!await _coordinator.validateAndFocus()) {
      if (mounted) setState(() {});
      return;
    }
    if (!mounted) return;
    setState(() => _isLoading = true);
    bool didNavigate = false;
    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final companyProvider = Provider.of<CompanyProvider>(context, listen: false);
      companyProvider.clear();
      final error = await apiService.login(
        _usernameController.text.trim(),
        _passwordController.text,
        rememberMe: _rememberMe,
      );
      if (!mounted) return;

      if (error == null) {
        final enteredUsername = _usernameController.text.trim();
        final unameLower = enteredUsername.toLowerCase();
        final isSuperUser = (unameLower == 'admin');
        final prefs = await SharedPreferences.getInstance();
        if (isSuperUser) {
          companyProvider.currentUsername = enteredUsername;
          companyProvider.isGlobalAdmin = true;
          companyProvider.userGlobalRole = 'SuperAdmin';
          await Future.wait([
            prefs.setBool('is_global_admin', true),
            prefs.setString('user_global_role', 'SuperAdmin'),
          ]);
        } else {
          companyProvider.currentUsername = enteredUsername;
          companyProvider.isGlobalAdmin = false;
          companyProvider.userGlobalRole = null;
          await Future.wait([
            prefs.remove('is_global_admin'),
            prefs.remove('user_global_role'),
          ]);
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
              await companyProvider.clearActiveContext(apiService);
            } else {
              await companyProvider.clearActiveCompany(apiService);
            }
            await companyProvider.syncActiveFormatSettings(apiService, forceRefresh: false);
          } else if (!isSuperUser) {
            await companyProvider.clearActiveCompany(apiService);
          }
        } catch (e) {
          debugPrint("[LoginScreen] Error resolving company profile: $e");
          if (!isSuperUser) {
            await companyProvider.clearActiveCompany(apiService);
          }
        }

        Widget nextScreen = const CompanySelectScreen(isFirstLogin: true);
        if (companyProvider.isSystemLevelScope && companyProvider.hasSuperAdminAuthority) {
          nextScreen = const SuperAdminLandingScreen();
        } else {
          final lastCtx = await apiService.getLastContextForUser(enteredUsername);
          final savedCid = lastCtx['company_id'];
          final savedOid = lastCtx['organisation_id'];
          final activeComps = companyProvider.availableCompanies
              .where((c) => (c['status'] ?? 'Active').toString() == 'Active')
              .toList();

          Map<String, dynamic>? targetCompany;
          if (savedCid != null) {
            final found = activeComps.where((c) {
              final cid = c['id'] is int ? c['id'] as int : int.tryParse('${c['id']}');
              return cid == savedCid;
            }).toList();
            if (found.isNotEmpty) targetCompany = found.first;
          }
          if (targetCompany == null && activeComps.length == 1) {
            targetCompany = activeComps.first;
          }

          if (targetCompany != null) {
            await companyProvider.setActiveCompany(apiService, targetCompany);
            nextScreen = const DashboardScreen();
          } else if (companyProvider.isOrgAdmin && companyProvider.availableOrganisations.isNotEmpty) {
            final orgs = companyProvider.availableOrganisations;
            final matchedOrg = savedOid != null
                ? orgs.firstWhere(
                    (o) => (o['id'] is int ? o['id'] as int : int.tryParse('${o['id']}')) == savedOid,
                    orElse: () => orgs.first,
                  )
                : orgs.first;
            final oid = matchedOrg['id'] is int ? matchedOrg['id'] as int : int.tryParse('${matchedOrg['id']}');
            if (oid != null) {
              await companyProvider.setActiveOrganisation(
                apiService,
                oid,
                (matchedOrg['name'] ?? 'Organization').toString(),
              );
            }
            nextScreen = OrganizationHomeScreen(initialOrganisationId: oid);
          } else {
            nextScreen = const CompanySelectScreen(isFirstLogin: true);
          }
        }

        if (mounted) {
          didNavigate = true;
          SyncService.triggerAutoSync(debounceSeconds: 1);
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(builder: (context) => nextScreen),
            (route) => false,
          );
        }
      } else if (mounted) {
        setState(() => _loginError = error);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: () => _login(),
            ),
          ),
        );
      }
    } finally {
      if (mounted && !didNavigate) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showForgotPasswordDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.lock_reset, color: Colors.teal),
            SizedBox(width: 8),
            Expanded(child: Text('Password Reset Assistance')),
          ],
        ),
        content: const SingleChildScrollView(
          child: Text(
            'Self-service email password reset is not enabled on this server for multi-tenant account security.\n\n'
            '• To reset your password, contact your Organization Admin or SuperAdmin to update your credentials under Settings & Config → Organization → Users.\n'
            '• Once logged in, you can also update your password anytime from Account Settings.',
            style: TextStyle(fontSize: 13.5, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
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

  Widget _buildBrandLogo({double size = 76}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.24),
        child: Image.asset(
          'assets/images/trakly_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: const Color(0xFF0D6E5B),
            alignment: Alignment.center,
            child: Icon(Icons.factory_outlined, size: size * 0.56, color: Colors.white),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [const Color(0xFF0B1F1D), const Color(0xFF102A2E), const Color(0xFF0F191C)]
                : [const Color(0xFFF1F8F6), const Color(0xFFE3F2EE), const Color(0xFFF7FAFC)],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final bool isWide = constraints.maxWidth >= 860;
              final Widget formCard = Card(
                elevation: isDark ? 4 : 6,
                shadowColor: Colors.black.withValues(alpha: 0.12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(
                    color: isDark ? Colors.teal.shade900 : Colors.teal.shade100,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 32 : 24,
                    vertical: isWide ? 32 : 24,
                  ),
                  child: Form(
                    key: _coordinator.formKey,
                    autovalidateMode: _coordinator.autovalidateMode,
                    onChanged: _coordinator.onFormChanged,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!isWide) ...[
                          Center(child: _buildBrandLogo(size: 76)),
                          const SizedBox(height: 14),
                          const Text(
                            'Trakly',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Factory Accounts & Operations, Simplified.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: theme.colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 20),
                        ] else ...[
                          Text(
                            'Sign in to Trakly',
                            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Enter your workspace credentials to continue.',
                            style: TextStyle(
                              fontSize: 13,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 18),
                        ],
                        const AppRequiredLegend(),
                        const SizedBox(height: 10),
                        ValidationSummaryBanner(coordinator: _coordinator),
                        if (_loginError != null) ...[
                          Container(
                            key: const Key('login_error_banner'),
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.red.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.red.shade300),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.error_outline, size: 18, color: Colors.red.shade800),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _loginError!,
                                    style: TextStyle(fontSize: 12.5, color: Colors.red.shade900),
                                  ),
                                ),
                                TextButton(
                                  key: const Key('login_retry_btn'),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: Colors.red.shade900,
                                  ),
                                  onPressed: _isLoading ? null : _login,
                                  child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        TextFormField(
                          key: const Key('login_username_field'),
                          controller: _usernameController,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          decoration: appInputDecoration(
                            label: "Username",
                            required: true,
                            hintText: "Enter username or email",
                            prefixIcon: const Icon(Icons.person_outline),
                          ),
                          validator: (v) => AppValidators.requiredText(v, 'Username'),
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          key: const Key('login_password_field'),
                          controller: _passwordController,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          onFieldSubmitted: (_) {
                            if (!_isLoading) _login();
                          },
                          decoration: appInputDecoration(
                            label: "Password",
                            required: true,
                            hintText: "Enter password",
                            prefixIcon: const Icon(Icons.lock_outline),
                          ).copyWith(
                            suffixIcon: IconButton(
                              key: const Key('login_toggle_password_btn'),
                              icon: Icon(
                                _obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              ),
                              tooltip: _obscurePassword ? 'Show Password' : 'Hide Password',
                              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                            ),
                          ),
                          obscureText: _obscurePassword,
                          validator: (v) => AppValidators.requiredText(v, 'Password'),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 4,
                          children: [
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => setState(() => _rememberMe = !_rememberMe),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Checkbox(
                                    key: const Key('login_remember_me_checkbox'),
                                    value: _rememberMe,
                                    visualDensity: VisualDensity.compact,
                                    onChanged: (val) => setState(() => _rememberMe = val == true),
                                  ),
                                  const Text('Remember me', style: TextStyle(fontSize: 13)),
                                  const SizedBox(width: 6),
                                ],
                              ),
                            ),
                            TextButton(
                              key: const Key('login_forgot_password_btn'),
                              onPressed: _showForgotPasswordDialog,
                              child: const Text('Forgot Password?', style: TextStyle(fontSize: 13)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 48,
                          child: FilledButton(
                            key: const Key('login_submit_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF0D6E5B),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: _isLoading ? null : _login,
                            child: _isLoading
                                ? const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                      ),
                                      SizedBox(width: 10),
                                      Text('Signing in...', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                                    ],
                                  )
                                : const Text('Sign In', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        InkWell(
                          key: const Key('login_server_settings_btn'),
                          borderRadius: BorderRadius.circular(8),
                          onTap: _showServerSettingsDialog,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.cloud_outlined, size: 15, color: theme.colorScheme.onSurfaceVariant),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    "Server: ${apiService.baseUrl}",
                                    style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(Icons.settings_outlined, size: 13, color: theme.colorScheme.onSurfaceVariant),
                              ],
                            ),
                          ),
                        ),
                        if (kIsWeb) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            key: const Key('login_download_app_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0D6E5B),
                              side: const BorderSide(color: Color(0xFF0D6E5B)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: () => DownloadAppDialog.show(context),
                            icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                            label: const Text(
                              'Download Application (Android APK)',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );

              return Center(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 40 : 20,
                    vertical: 24,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isWide ? 940 : 440),
                    child: isWide
                        ? IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: Container(
                                    padding: const EdgeInsets.all(32),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [Color(0xFF0D6E5B), Color(0xFF13413B)],
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        _buildBrandLogo(size: 84),
                                        const SizedBox(height: 20),
                                        const Text(
                                          'Trakly',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 34,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        const Text(
                                          'Factory Accounts & Operations, Simplified.',
                                          style: TextStyle(
                                            color: Colors.white70,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 24),
                                        ...[
                                          'Multi-company ledgers & financial periods',
                                          'Purchases, GST sales & production stock control',
                                          'Attendance, job work & advance-aware payroll',
                                          'Asset maintenance, documents & role permissions',
                                        ].map(
                                          (item) => Padding(
                                            padding: const EdgeInsets.only(bottom: 10),
                                            child: Row(
                                              children: [
                                                const Icon(Icons.check_circle_outline, color: Color(0xFF8EF0D6), size: 18),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    item,
                                                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 24),
                                Expanded(flex: 5, child: formCard),
                              ],
                            ),
                          )
                        : formCard,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
