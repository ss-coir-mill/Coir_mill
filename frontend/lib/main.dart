import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'services/api_service.dart';
import 'services/sync_service.dart';
import 'services/format_service.dart';
import 'services/local_notification_service.dart';
import 'providers/company_provider.dart';
import 'screens/login_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/organization_home_screen.dart';
import 'screens/company_select_screen.dart';
import 'screens/notifications_center_screen.dart';
import 'screens/admin/super_admin_landing_screen.dart';

void main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // 1. Intercept Flutter framework errors
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
    };

    // 2. Intercept uncaught asynchronous errors in Dart VM
    PlatformDispatcher.instance.onError = (error, stack) {
      debugPrint('[PlatformDispatcher] Uncaught platform error: $error\n$stack');
      return true;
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
          ChangeNotifierProvider<FormatService>.value(value: FormatService.instance),
        ],
        child: const MyApp(),
      ),
    );
  }, (error, stack) {
    debugPrint('[ZoneError] Uncaught zone error: $error\n$stack');
  });
}

class MyApp extends StatefulWidget {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  StreamSubscription<Map<String, dynamic>>? _notifTapSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LocalNotificationService.instance.initialize();
    _notifTapSub = LocalNotificationService.instance.onNotificationTap.listen((payload) {
      final navCtx = MyApp.navigatorKey.currentContext;
      if (navCtx != null && navCtx.mounted) {
        NotificationsCenterScreen.openNotificationPayload(navCtx, payload);
      }
    });
  }

  @override
  void dispose() {
    _notifTapSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      debugPrint('[AppLifecycle] App resumed. Cloud-first architecture active.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final apiService = Provider.of<ApiService>(context, listen: false);

    return Consumer2<CompanyProvider, FormatService>(
      builder: (context, company, format, _) {
        return MaterialApp(
          navigatorKey: MyApp.navigatorKey,
          title: (company.currentCompanyId != null && company.companyName != 'Account Manager' && company.companyName != 'Trakly')
              ? company.companyName
              : ((company.currentOrgName != null && company.currentOrgName!.trim().isNotEmpty)
                  ? company.currentOrgName!
                  : 'Trakly'),
          theme: format.buildTheme(isDark: false),
          darkTheme: format.buildTheme(isDark: true),
          themeMode: format.themeMode,
          localizationsDelegates: format.localizationsDelegates,
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            final media = MediaQuery.of(context);
            final currentScale = media.textScaler.scale(1.0);
            final effectiveScale = (currentScale * format.resolvedFontScale).clamp(0.85, 1.45);
            return MediaQuery(
              data: media.copyWith(textScaler: TextScaler.linear(effectiveScale)),
              child: TooltipVisibility(
                visible: format.tooltipEnabled,
                child: child,
              ),
            );
          },
          home: apiService.token == null
              ? const LoginScreen()
              : ((company.isSystemLevelScope && company.hasSuperAdminAuthority)
                  ? const SuperAdminLandingScreen()
                  : (company.currentCompanyId != null
                      ? const DashboardScreen()
                      : ((company.isOrgAdmin && company.availableOrganisations.isNotEmpty)
                          ? OrganizationHomeScreen(initialOrganisationId: company.currentOrgId)
                          : const CompanySelectScreen(isFirstLogin: true)))),
        );
      },
    );
  }
}
