import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'services/api_service.dart';
import 'services/sync_service.dart';
import 'services/database_helper.dart';
import 'providers/company_provider.dart';
import 'screens/login_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/company_select_screen.dart';
import 'screens/admin/super_admin_landing_screen.dart';

void main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // 1. Intercept Flutter framework errors
    FlutterError.onError = (FlutterErrorDetails details) {
      if (DatabaseHelper.isConnectionOrSocketError(details.exception)) {
        DatabaseHelper.resetPool();
        return;
      }
      FlutterError.presentError(details);
    };

    // 2. Intercept uncaught asynchronous errors in Dart VM (e.g. idle socket resets, errno 104)
    PlatformDispatcher.instance.onError = (error, stack) {
      if (DatabaseHelper.isConnectionOrSocketError(error)) {
        DatabaseHelper.resetPool();
        return true; // Return true to mark handled and prevent runtime crash
      }
      return false;
    };

    final apiService = ApiService();
    await apiService.initBaseUrl();
    await apiService.loadToken();

    final companyProvider = CompanyProvider();
    await companyProvider.initFromPrefs(apiService);

    // Initialize auto background sync whenever internet is available
    SyncService.initAutoSync();

    runApp(
      MultiProvider(
        providers: [
          Provider<ApiService>.value(value: apiService),
          ChangeNotifierProvider<CompanyProvider>.value(value: companyProvider),
        ],
        child: const MyApp(),
      ),
    );
  }, (error, stack) {
    if (DatabaseHelper.isConnectionOrSocketError(error)) {
      DatabaseHelper.resetPool();
    } else {
      debugPrint('[ZoneError] Uncaught zone error: $error\n$stack');
    }
  });
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // When the app resumes from background or sleep, verify cloud database connectivity
    if (state == AppLifecycleState.resumed) {
      debugPrint(
        '[AppLifecycle] App resumed. Verifying Cloud Database connection...',
      );
      DatabaseHelper().pingCloudDatabase().catchError((e) {
        debugPrint('[AppLifecycle] Ping error on resume: $e');
        return false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context, listen: false);

    return Consumer<CompanyProvider>(
      builder: (context, company, _) {
        return MaterialApp(
          title: (company.currentCompanyId != null && company.companyName != 'Account Manager')
              ? company.companyName
              : ((company.currentOrgName != null && company.currentOrgName!.trim().isNotEmpty)
                  ? company.currentOrgName!
                  : 'Account Manager'),
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
            useMaterial3: true,
          ),
          home: apiService.token == null
              ? const LoginScreen()
              : (company.isSuperAdmin
                  ? const SuperAdminLandingScreen()
                  : (company.currentCompanyId != null
                      ? const DashboardScreen()
                      : const CompanySelectScreen(isFirstLogin: true))),
        );
      },
    );
  }
}
