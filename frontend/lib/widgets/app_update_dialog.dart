import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';

/// Checks for updates silently once per session and shows [AppUpdateDialog] if a newer
/// build is available. Safe to call inside `addPostFrameCallback`.
Future<void> checkAndPromptForAppUpdate(
  BuildContext context, {
  bool forceCheck = false,
  bool showUpToDateToast = false,
}) async {
  final info = await AppUpdateService.checkForUpdate(force: forceCheck);
  if (!context.mounted) return;

  if (info == null) {
    if (showUpToDateToast) {
      final installed = await AppUpdateService.getInstalledVersion();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You are already on the latest version (v${installed.versionName}+${installed.versionCode}).',
          ),
          backgroundColor: Colors.teal.shade700,
        ),
      );
    }
    return;
  }

  if (!forceCheck && AppUpdateService.hasPromptedThisSession) {
    return;
  }
  AppUpdateService.markPromptedThisSession();
  await AppUpdateDialog.show(context, info);
}

/// Top dashboard/screen notification card that remains visible whenever an update
/// is available so the user can update with one tap even if they clicked "Later".
class AppUpdateBanner extends StatelessWidget {
  const AppUpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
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

  const AppUpdateDialog({super.key, required this.update});

  static Future<void> show(BuildContext context, AppUpdateInfo update) {
    return showDialog<void>(
      context: context,
      barrierDismissible: !update.mandatory,
      builder: (_) => AppUpdateDialog(update: update),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _isDownloading = false;
  double? _progress;
  String _statusText = '';
  String? _errorText;
  String? _downloadedFilePath;
  AppVersionInfo? _installed;

  @override
  void initState() {
    super.initState();
    AppUpdateService.getInstalledVersion().then((v) {
      if (mounted) {
        setState(() => _installed = v);
      }
    });
  }

  Future<void> _startInAppUpdate() async {
    if (_downloadedFilePath != null) {
      setState(() {
        _isDownloading = true;
        _errorText = null;
        _statusText = 'Opening Android installer...';
      });
      final retryRes = await AppUpdateService.installDownloadedApk(_downloadedFilePath!);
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
      widget.update,
      onProgress: (progress, status) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _statusText = status;
        });
      },
    );
    if (!mounted) return;
    _handleInstallResult(res);
  }

  void _handleInstallResult(ApkInstallResult res) {
    setState(() {
      _isDownloading = false;
      if (res.status == 'LAUNCHED') {
        _errorText = null;
        _statusText = 'Installer launched. Confirm Install to finish updating.';
      } else if (res.status == 'PERMISSION_REQUIRED') {
        _downloadedFilePath = res.filePath;
        _errorText = res.message;
        _statusText = '';
      } else {
        _errorText = res.message ?? 'Could not complete in-app update.';
        _statusText = '';
      }
    });
  }

  Future<void> _openReleasesFallback() async {
    final fallbackUrl = widget.update.repoReleasesUrl.isNotEmpty
        ? widget.update.repoReleasesUrl
        : widget.update.preferredDownloadUrl;
    if (fallbackUrl.isEmpty) return;
    final uri = Uri.tryParse(fallbackUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final update = widget.update;

    return PopScope(
      canPop: !update.mandatory && !_isDownloading,
      child: AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.teal.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.system_update, color: Colors.teal.shade700, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'App Update Available',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _installed == null
                        ? 'Latest: v${update.latestVersion} (Build ${update.buildNumber})'
                        : 'v${_installed!.versionName}  ->  v${update.latestVersion}',
                    style: TextStyle(fontSize: 12.5, color: Colors.teal.shade700, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Text(
                    update.releaseNotes,
                    style: const TextStyle(fontSize: 12.5, height: 1.4),
                  ),
                ),
                const SizedBox(height: 12),
              ] else
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'A newer build of SSMS Account Manager is ready. Tap Update Now to download and install directly without leaving the app.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              if (_isDownloading) ...[
                LinearProgressIndicator(
                  value: _progress,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(6),
                  color: Colors.teal.shade600,
                  backgroundColor: Colors.teal.shade100,
                ),
                const SizedBox(height: 8),
                Text(
                  _statusText,
                  style: TextStyle(fontSize: 12, color: Colors.teal.shade800, fontWeight: FontWeight.w500),
                ),
              ] else if (_statusText.isNotEmpty) ...[
                Row(
                  children: [
                    Icon(Icons.check_circle_outline, size: 18, color: Colors.teal.shade700),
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
            ],
          ),
        ),
        actions: [
          if (!update.mandatory && !_isDownloading)
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Later'),
            ),
          if (_errorText != null && widget.update.repoReleasesUrl.isNotEmpty)
            TextButton(
              onPressed: _isDownloading ? null : _openReleasesFallback,
              child: const Text('Open Release Page'),
            ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: _isDownloading
                ? null
                : (isAndroid ? _startInAppUpdate : _openReleasesFallback),
            icon: _isDownloading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : Icon(_downloadedFilePath != null ? Icons.install_mobile : Icons.download),
            label: Text(
              _isDownloading
                  ? 'Downloading...'
                  : _downloadedFilePath != null
                      ? 'Install APK'
                      : (isAndroid ? 'Update Now' : 'Download Update'),
            ),
          ),
        ],
      ),
    );
  }
}
