import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../providers/company_provider.dart';
import '../services/app_update_service.dart';

/// Checks for updates silently once per session and shows [AppUpdateDialog] if a newer
/// build is available, or opens the Update Management view directly when [forceCheck] is true.
Future<void> checkAndPromptForAppUpdate(
  BuildContext context, {
  bool forceCheck = false,
  bool showUpToDateToast = false,
}) async {
  if (kIsWeb) {
    final isSuperAdmin = _safeCompanyProvider(context)?.hasSuperAdminAuthority == true;
    await AppUpdateService.checkAndApplyWebAutoUpdateIfNeeded();
    if (!forceCheck || !isSuperAdmin) {
      return;
    }
  }
  if (!forceCheck && AppUpdateService.hasUnsavedWork) {
    return;
  }
  final info = await AppUpdateService.checkForUpdate(force: forceCheck);
  if (!context.mounted) return;

  if (info == null) {
    if (showUpToDateToast) {
      final installed = await AppUpdateService.getInstalledVersion();
      if (!context.mounted) return;
      final remote = AppUpdateService.lastServerVersion;
      await AppUpdateDialog.show(
        context,
        remote ??
            AppUpdateInfo(
              latestVersion: installed.versionName,
              buildNumber: installed.versionCode,
              tag: 'v${installed.versionName}',
              releaseNotes: '',
              mandatory: false,
              apkUrl: '',
              directApkUrl: '',
              repoReleasesUrl: '',
            ),
        initialError: AppUpdateService.lastCheckError,
      );
    }
    return;
  }

  if (!forceCheck && (AppUpdateService.hasPromptedThisSession || AppUpdateService.hasUnsavedWork)) {
    return;
  }
  AppUpdateService.markPromptedThisSession();
  await AppUpdateDialog.show(context, info);
}

CompanyProvider? _safeCompanyProvider(BuildContext context) {
  try {
    return Provider.of<CompanyProvider>(context, listen: false);
  } catch (_) {
    return null;
  }
}

/// Top dashboard/screen notification card that remains visible whenever an update
/// is available so the user can update with one tap even if they clicked "Later".
class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<AppUpdateInfo?>(
      valueListenable: AppUpdateService.availableUpdate,
      builder: (context, update, _) {
        if (update == null) {
          return const SizedBox.shrink();
        }
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.indigo.shade700, Colors.teal.shade700],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.65), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.indigo.withValues(alpha: 0.18),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.system_update, color: Colors.amberAccent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'App Update Available: v${update.latestVersion}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      update.releaseNotes.isNotEmpty
                          ? update.releaseNotes
                          : 'Tap Update Now to download and install automatically.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amberAccent,
                  foregroundColor: Colors.black87,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                ),
                onPressed: () => AppUpdateDialog.show(context, update),
                child: const Text('Update Now'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo update;
  final http.Client? httpClient;
  final bool? isGlobalSuperAdminOverride;
  final String? initialError;
  final bool? isWebOverride;
  final TargetPlatform? platformOverride;
  final AppVersionInfo? installedVersionOverride;
  final Directory? cacheDirOverride;
  final Future<ApkInstallResult> Function(String filePath)? apkInstallerOverride;
  final WindowsProcessStarter? windowsProcessStarterOverride;
  final VoidCallback? windowsExitOverride;

  const AppUpdateDialog({
    super.key,
    required this.update,
    this.httpClient,
    this.isGlobalSuperAdminOverride,
    this.initialError,
    this.isWebOverride,
    this.platformOverride,
    this.installedVersionOverride,
    this.cacheDirOverride,
    this.apkInstallerOverride,
    this.windowsProcessStarterOverride,
    this.windowsExitOverride,
  });

  static Future<void> show(
    BuildContext context,
    AppUpdateInfo update, {
    http.Client? httpClient,
    bool? isGlobalSuperAdminOverride,
    String? initialError,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: !update.mandatory,
      builder: (_) => AppUpdateDialog(
        update: update,
        httpClient: httpClient,
        isGlobalSuperAdminOverride: isGlobalSuperAdminOverride,
        initialError: initialError,
      ),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> with WidgetsBindingObserver {
  bool _isDownloading = false;
  bool _isVpsLoading = false;
  bool _isVpsRunning = false;
  bool _showHistory = false;
  bool _awaitingPermissionResume = false;
  double? _progress;
  String _statusText = '';
  String? _errorText;
  String? _downloadedFilePath;
  AppVersionInfo? _installed;
  late AppUpdateInfo _currentUpdate;
  VpsUpdateStatus? _vpsStatus;
  List<VpsHistoryEntry> _history = const [];
  Timer? _pollTimer;

  bool get _isGlobalSuperAdmin {
    if (widget.isGlobalSuperAdminOverride != null) {
      return widget.isGlobalSuperAdminOverride!;
    }
    return _safeCompanyProvider(context)?.hasSuperAdminAuthority == true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentUpdate = widget.update;
    _errorText = widget.initialError;
    _installed = widget.installedVersionOverride ??
        AppUpdateService.lastInstalledVersion ??
        const AppVersionInfo(
          versionName: AppUpdateService.fallbackVersionName,
          versionCode: AppUpdateService.fallbackBuildNumber,
        );
    if (widget.installedVersionOverride == null) {
      AppUpdateService.getInstalledVersion().then((v) {
        if (mounted) {
          setState(() => _installed = v);
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isGlobalSuperAdmin) {
        _refreshVpsStatus();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingPermissionResume &&
        _downloadedFilePath != null &&
        !_isDownloading) {
      _resumeApkInstallAfterPermission();
    }
  }

  Future<void> _resumeApkInstallAfterPermission() async {
    final allowed = await AppUpdateService.canInstallPackages();
    if (!mounted || !allowed || _downloadedFilePath == null) return;
    _awaitingPermissionResume = false;
    setState(() {
      _isDownloading = true;
      _errorText = null;
      _statusText = 'Launching Android installer...';
    });
    final res = await (widget.apkInstallerOverride?.call(_downloadedFilePath!) ??
        AppUpdateService.installDownloadedApk(_downloadedFilePath!));
    if (!mounted) return;
    _handleInstallResult(res);
  }

  Future<void> _checkForUpdatesNow() async {
    setState(() {
      _isVpsLoading = true;
      _errorText = null;
    });
    final latest = await AppUpdateService.checkForUpdate(
      force: true,
      client: widget.httpClient,
      isWebOverride: widget.isWebOverride,
      platformOverride: widget.platformOverride,
    );
    final refreshedInstalled = widget.installedVersionOverride ?? await AppUpdateService.getInstalledVersion();
    if (!mounted) return;
    _installed = refreshedInstalled;
    if (latest != null) {
      _currentUpdate = latest;
    } else if (AppUpdateService.lastServerVersion != null) {
      _currentUpdate = AppUpdateService.lastServerVersion!;
    }
    if (_isGlobalSuperAdmin) {
      await _refreshVpsStatus();
      if (mounted && AppUpdateService.lastCheckError != null && _errorText == null) {
        setState(() => _errorText = AppUpdateService.lastCheckError);
      }
    } else if (mounted) {
      setState(() {
        _isVpsLoading = false;
        _errorText = AppUpdateService.lastCheckError;
        if (_errorText == null) {
          _statusText = latest == null
              ? 'You are using the latest version.'
              : 'Update available: v${latest.latestVersion} (Build ${latest.buildNumber})';
        } else {
          _statusText = '';
        }
      });
    }
  }

  Future<void> _refreshVpsStatus() async {
    if (!_isGlobalSuperAdmin) return;
    setState(() => _isVpsLoading = true);
    final status = await AppUpdateService.fetchVpsStatus(client: widget.httpClient);
    if (!mounted) return;
    setState(() {
      _isVpsLoading = false;
      _vpsStatus = status;
      if (status != null) {
        _isVpsRunning = status.isDeploying;
        if (!status.isDeploying) {
          _pollTimer?.cancel();
          _pollTimer = null;
        }
        if (status.lastMessage.isNotEmpty) {
          _statusText = status.lastMessage;
        }
      }
    });
  }

  Future<void> _toggleHistory() async {
    if (!_isGlobalSuperAdmin) return;
    if (_showHistory) {
      setState(() => _showHistory = false);
      return;
    }
    setState(() {
      _showHistory = true;
      _isVpsLoading = true;
    });
    final items = await AppUpdateService.fetchVpsHistory(client: widget.httpClient);
    if (!mounted) return;
    setState(() {
      _history = items;
      _isVpsLoading = false;
    });
  }

  void _startStatusPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted && _isVpsRunning) {
        _refreshVpsStatus();
      } else {
        _pollTimer?.cancel();
      }
    });
  }

  Future<void> _confirmAndRunVpsUpdate() async {
    if (!_isGlobalSuperAdmin) return;
    final targetRef = (_vpsStatus?.stagedReleases.isNotEmpty == true)
        ? _vpsStatus!.stagedReleases.first
        : 'local';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Hostinger VPS Update'),
        content: SingleChildScrollView(
          child: Text(
            'Deploy Hostinger release ($targetRef / ${_vpsStatus?.tag ?? _currentUpdate.tag}) on this VPS?\n\n'
            '• Creates pre-deployment backup snapshot\n'
            '• Preserves /etc/ssms/ssms.env, database records & uploads\n'
            '• Rebuilds Flutter Web with https://api.am.veininfotech.com\n'
            '• Runs offline from GitHub/Render and automatically rolls back on failure',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Update'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isVpsRunning = true;
      _errorText = null;
      _statusText = 'Starting Hostinger-local VPS deployment ($targetRef)...';
    });

    final res = await AppUpdateService.triggerVpsUpdate(
      targetRef: targetRef,
      client: widget.httpClient,
    );
    if (!mounted) return;
    if (res.success) {
      setState(() {
        _isVpsRunning = res.started;
        _statusText = res.message;
      });
      if (res.started) {
        _startStatusPolling();
      } else {
        await _refreshVpsStatus();
      }
    } else {
      setState(() {
        _isVpsRunning = false;
        _errorText = res.message;
      });
    }
  }

  Future<void> _confirmAndRunVpsRollback() async {
    if (!_isGlobalSuperAdmin) return;
    final snapLabel = _vpsStatus?.latestSnapshotId ?? 'latest';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Roll Back to Previous Version?'),
        content: SingleChildScrollView(
          child: Text(
            'Restore the previous verified backend & Flutter Web snapshot ($snapLabel)?\n\n'
            'Existing database records, /etc/ssms/ssms.env, and uploads remain preserved.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Rollback'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _isVpsRunning = true;
      _errorText = null;
      _statusText = 'Starting rollback to $snapLabel...';
    });

    final res = await AppUpdateService.triggerVpsRollback(
      snapshotId: snapLabel,
      client: widget.httpClient,
    );
    if (!mounted) return;
    if (res.success) {
      setState(() {
        _isVpsRunning = res.started;
        _statusText = res.message;
      });
      if (res.started) {
        _startStatusPolling();
      } else {
        await _refreshVpsStatus();
      }
    } else {
      setState(() {
        _isVpsRunning = false;
        _errorText = res.message;
      });
    }
  }

  Future<bool> _guardUnsavedWorkBeforeClientUpdate() async {
    if (!AppUpdateService.hasUnsavedWork) return true;
    final scopes = AppUpdateService.activeUnsavedScopes.join(', ');
    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unsaved Work Detected'),
        content: SingleChildScrollView(
          child: Text(
            'You currently have unsaved changes ($scopes).\n\n'
            'Save or submit your open form before updating so no entered data is lost or duplicated.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay & Save Work'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard & Update'),
          ),
        ],
      ),
    );
    return proceed == true;
  }

  Future<void> _startWebReloadUpdate() async {
    final canProceed = await _guardUnsavedWorkBeforeClientUpdate();
    if (!canProceed || !mounted) return;
    setState(() {
      _isDownloading = true;
      _errorText = null;
      _statusText = 'Reloading to activate the latest Hostinger Web build...';
    });
    final ok = await AppUpdateService.applyWebReloadUpdate();
    if (!ok && mounted) {
      setState(() {
        _isDownloading = false;
        _statusText = 'Please refresh this browser tab (Ctrl+F5) to load the latest build.';
      });
    }
  }

  Future<void> _startWindowsUpdate() async {
    final canProceed = await _guardUnsavedWorkBeforeClientUpdate();
    if (!canProceed || !mounted) return;
    setState(() {
      _isDownloading = true;
      _progress = null;
      _errorText = null;
      _statusText = 'Downloading Windows update...';
    });
    final res = await AppUpdateService.downloadAndInstallWindowsUpdate(
      _currentUpdate,
      onProgress: (progress, status) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _statusText = status;
        });
      },
      client: widget.httpClient,
      cacheDirOverride: widget.cacheDirOverride,
      processStarterOverride: widget.windowsProcessStarterOverride,
      onBeforeExit: widget.windowsExitOverride,
    );
    if (!mounted) return;
    setState(() {
      _isDownloading = false;
      if (res.status == 'LAUNCHED') {
        _errorText = null;
        _statusText = 'Windows update launched. Application is restarting...';
      } else {
        _errorText = res.message ?? 'Windows update failed.';
        _statusText = '';
      }
    });
  }

  Future<void> _startInAppUpdate() async {
    final canProceed = await _guardUnsavedWorkBeforeClientUpdate();
    if (!canProceed || !mounted) return;
    if (_downloadedFilePath != null) {
      setState(() {
        _isDownloading = true;
        _errorText = null;
        _statusText = 'Launching Android installer...';
      });
      final retryRes = await (widget.apkInstallerOverride?.call(_downloadedFilePath!) ??
          AppUpdateService.installDownloadedApk(_downloadedFilePath!));
      if (!mounted) return;
      _handleInstallResult(retryRes);
      return;
    }

    setState(() {
      _isDownloading = true;
      _progress = null;
      _errorText = null;
      _statusText = 'Preparing update...';
    });

    final res = await AppUpdateService.downloadAndInstallApk(
      _currentUpdate,
      onProgress: (progress, status) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _statusText = status;
        });
      },
      client: widget.httpClient,
      cacheDirOverride: widget.cacheDirOverride,
      installerOverride: widget.apkInstallerOverride,
    );
    if (!mounted) return;
    _handleInstallResult(res);
  }

  void _handleInstallResult(ApkInstallResult res) {
    setState(() {
      _isDownloading = false;
      if (res.status == 'LAUNCHED') {
        _awaitingPermissionResume = false;
        _errorText = null;
        _statusText = 'Installer launched. Follow Android prompt to complete update.';
      } else if (res.status == 'PERMISSION_REQUIRED') {
        _downloadedFilePath = res.filePath;
        _awaitingPermissionResume = true;
        _errorText = res.message;
        _statusText = '';
      } else {
        _awaitingPermissionResume = false;
        _downloadedFilePath = null;
        _errorText = res.message ?? 'Could not complete in-app update.';
        _statusText = '';
      }
    });
  }

  Widget _buildMetaRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 126,
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: valueColor ?? Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWeb = widget.isWebOverride ?? kIsWeb;
    final platform = widget.platformOverride ?? defaultTargetPlatform;
    final isAndroid = !isWeb && platform == TargetPlatform.android;
    final isWindows = !isWeb && platform == TargetPlatform.windows;
    final isSuperAdmin = _isGlobalSuperAdmin;
    final update = _currentUpdate;
    final vps = _vpsStatus;
    final backendVer = vps?.backendVersion ?? update.backendVersion ?? update.latestVersion;
    final webVer = vps?.webVersion ?? update.webVersion ?? update.latestVersion;
    final androidVer = vps?.androidVersion ?? update.androidVersion ?? update.latestVersion;
    final busy = _isDownloading || _isVpsRunning;
    final bool hasNewerClientVersion = _installed != null &&
        AppUpdateService.hasClientUpdate(
          update,
          _installed!,
          isWebOverride: isWeb,
          platformOverride: platform,
        );
    final bool hasVpsUpdate = isSuperAdmin && (vps?.updateAvailable == true);
    final bool hasActionableUpdate = hasNewerClientVersion || hasVpsUpdate;
    final bool isUpToDate = _installed != null && !hasActionableUpdate && _errorText == null;
    final String downloadSizeLabel = isAndroid
        ? AppUpdateService.formatBytes(update.apkSizeBytes)
        : (isWindows ? AppUpdateService.formatBytes(update.windowsSizeBytes) : '');

    final String clientStatusLabel = AppUpdateService.hasUnsavedWork
        ? 'Paused (unsaved work open)'
        : (_errorText != null
            ? 'Check/Download failed'
            : (hasNewerClientVersion
                ? 'Update available (v${update.latestVersion}+${update.buildNumber})'
                : (_installed != null
                    ? 'You are using the latest version.'
                    : 'Checking...')));

    return PopScope(
      canPop: !update.mandatory && !busy,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isUpToDate ? Colors.green.shade50 : Colors.teal.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                isUpToDate ? Icons.verified_rounded : Icons.system_update,
                color: isUpToDate ? Colors.green.shade700 : Colors.teal.shade700,
                size: 26,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isSuperAdmin && !isAndroid
                        ? 'System & App Update Manager'
                        : (hasNewerClientVersion ? 'App Update Available' : 'App Is Up to Date'),
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _installed == null
                        ? 'Latest: v${update.latestVersion} (Build ${update.buildNumber})'
                        : (hasNewerClientVersion
                            ? 'v${_installed!.versionName}+${_installed!.versionCode}  ->  v${update.latestVersion}+${update.buildNumber}'
                            : 'v${_installed!.versionName} (Build ${_installed!.versionCode})'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isUpToDate ? Colors.green.shade700 : Colors.teal.shade700,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isUpToDate && !busy) ...[
                  Container(
                    key: const Key('app_up_to_date_banner'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.green.shade300),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_outline, size: 18, color: Colors.green.shade800),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'You are using the latest version.',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.green.shade900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blueGrey.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blueGrey.shade100),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildMetaRow(
                        'Installed App:',
                        _installed != null
                            ? 'v${_installed!.versionName} (Build ${_installed!.versionCode})'
                            : 'Checking...',
                      ),
                      _buildMetaRow(
                        'Latest Version:',
                        'v${update.latestVersion} (Build ${update.buildNumber})',
                      ),
                      if (downloadSizeLabel.isNotEmpty)
                        _buildMetaRow('Download Size:', downloadSizeLabel),
                      _buildMetaRow(
                        'Update Status:',
                        clientStatusLabel,
                        valueColor: _errorText != null
                            ? Colors.red.shade700
                            : (hasNewerClientVersion
                                ? Colors.indigo.shade700
                                : (AppUpdateService.hasUnsavedWork ? Colors.orange.shade800 : Colors.teal.shade800)),
                      ),
                      _buildMetaRow('Backend Version:', 'v$backendVer'),
                      _buildMetaRow('Flutter Web:', 'v$webVer'),
                      _buildMetaRow('Android Version:', 'v$androidVer'),
                      if (isSuperAdmin) ...[
                        const Divider(height: 12),
                        _buildMetaRow(
                          'Update Source:',
                          'Hostinger Local (${vps?.updateSource ?? 'hostinger_local'})',
                        ),
                        _buildMetaRow(
                          'Deployment Status:',
                          vps?.deploymentStatus ?? 'idle',
                          valueColor: (vps?.deploymentStatus == 'failed')
                              ? Colors.red.shade700
                              : Colors.teal.shade800,
                        ),
                        _buildMetaRow(
                          'Last Update:',
                          vps?.lastUpdatedAt ?? update.lastUpdatedAt ?? 'Not recorded',
                        ),
                        _buildMetaRow(
                          'Backup Status:',
                          vps == null
                              ? (_isVpsLoading ? 'Checking...' : 'Unavailable')
                              : (vps.backupAvailable ? 'Available (${vps.latestSnapshotId ?? 'ready'})' : 'None'),
                        ),
                        _buildMetaRow(
                          'Rollback:',
                          vps == null
                              ? '—'
                              : (vps.rollbackAvailable ? 'Ready' : 'Not yet created'),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                if (update.releaseNotes.isNotEmpty) ...[
                  const Text(
                    "What's New:",
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white.withValues(alpha: 0.06)
                          : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Colors.grey.shade700
                            : Colors.grey.shade300,
                      ),
                    ),
                    child: Text(
                      update.releaseNotes,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else if (hasNewerClientVersion && !isSuperAdmin) ...[
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      'A newer build of Trakly is available.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                ],
                if (busy) ...[
                  LinearProgressIndicator(
                    value: _isDownloading ? _progress : null,
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(6),
                    color: Colors.teal.shade600,
                    backgroundColor: Colors.teal.shade100,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _statusText.isNotEmpty ? _statusText : 'Processing update...',
                    style: TextStyle(fontSize: 12, color: Colors.teal.shade800, fontWeight: FontWeight.w500),
                  ),
                ] else if (_statusText.isNotEmpty && !isUpToDate) ...[
                  Row(
                    children: [
                      Icon(Icons.info_outline, size: 18, color: Colors.teal.shade700),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _statusText,
                          style: TextStyle(fontSize: 12.5, color: Colors.teal.shade800),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_errorText != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.orange.shade300),
                    ),
                    child: Text(
                      _errorText!,
                      style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
                    ),
                  ),
                ],
                if (isSuperAdmin && _showHistory) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Update History:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.white.withValues(alpha: 0.05)
                          : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: _history.isEmpty
                        ? const Text('No deployment history recorded yet.', style: TextStyle(fontSize: 11.5))
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: _history
                                .take(5)
                                .map(
                                  (h) => Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      '• ${h.action}: ${h.details}',
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (!update.mandatory && !busy)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(hasActionableUpdate ? 'Later' : 'Close'),
            ),
          TextButton(
            onPressed: busy ? null : _checkForUpdatesNow,
            child: Text(_errorText != null && !hasNewerClientVersion ? 'Retry' : 'Check for Updates'),
          ),
          if (isSuperAdmin)
            TextButton(
              onPressed: busy ? null : _toggleHistory,
              child: Text(_showHistory ? 'Hide History' : 'View Update History'),
            ),
          if (isSuperAdmin && (vps?.rollbackAvailable ?? false))
            OutlinedButton.icon(
              key: const Key('vps_rollback_btn'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.deepOrange),
              onPressed: busy ? null : _confirmAndRunVpsRollback,
              icon: const Icon(Icons.restore, size: 16),
              label: const Text('Roll Back to Previous Version'),
            ),
          if (isWindows && hasNewerClientVersion && update.windowsUrl.isNotEmpty)
            ElevatedButton.icon(
              key: const Key('windows_client_update_now_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: busy ? null : _startWindowsUpdate,
              icon: Icon(_errorText != null ? Icons.refresh : Icons.download, size: 18),
              label: Text(
                _isDownloading
                    ? 'Updating...'
                    : (_errorText != null
                        ? 'Retry Update'
                        : (isSuperAdmin ? 'Download Client Update' : 'Update Now')),
              ),
            ),
          if (isWeb && hasNewerClientVersion)
            ElevatedButton.icon(
              key: const Key('web_client_update_now_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: busy ? null : _startWebReloadUpdate,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Update Now'),
            ),
          if (isAndroid && hasNewerClientVersion)
            ElevatedButton.icon(
              key: const Key('android_update_now_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: busy ? null : _startInAppUpdate,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(_downloadedFilePath != null
                      ? Icons.install_mobile
                      : (_errorText != null ? Icons.refresh : Icons.download)),
              label: Text(
                _isDownloading
                    ? 'Downloading...'
                    : _downloadedFilePath != null
                        ? 'Install APK'
                        : (_errorText != null ? 'Retry Update' : 'Update Now'),
              ),
            )
          else if (!isAndroid && isSuperAdmin && hasVpsUpdate)
            ElevatedButton.icon(
              key: const Key('vps_update_now_btn'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.teal.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: busy ? null : _confirmAndRunVpsUpdate,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.system_update_alt),
              label: Text(_isVpsRunning ? 'Updating VPS...' : 'Update Now'),
            ),
        ],
      ),
    );
  }
}
