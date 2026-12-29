import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../services/api_service.dart';
import '../services/app_update_service.dart';

/// Shows a clean dialog allowing Web users (or anyone needing the mobile installer)
/// to download the latest published Trakly Android APK from Hostinger.
class DownloadAppDialog extends StatefulWidget {
  final http.Client? httpClient;

  const DownloadAppDialog({super.key, this.httpClient});

  static Future<void> show(BuildContext context, {http.Client? httpClient}) {
    return showDialog<void>(
      context: context,
      builder: (_) => DownloadAppDialog(httpClient: httpClient),
    );
  }

  @override
  State<DownloadAppDialog> createState() => _DownloadAppDialogState();
}

class _DownloadAppDialogState extends State<DownloadAppDialog> {
  bool _loading = true;
  bool _downloading = false;
  String? _error;
  String _version = AppUpdateService.fallbackVersionName;
  int _buildNumber = AppUpdateService.fallbackBuildNumber;
  String _apkUrl = '';
  int? _apkSizeBytes;
  String _releaseNotes = '';

  @override
  void initState() {
    super.initState();
    _fetchApkMetadata();
  }

  Future<void> _fetchApkMetadata() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final client = widget.httpClient ?? http.Client();
    final shouldClose = widget.httpClient == null;
    try {
      final api = ApiService();
      await api.initBaseUrl();
      final uri = Uri.parse('${api.baseUrl}/app/version');
      final res = await client.get(uri).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Could not load Android release details (HTTP ${res.statusCode}).';
        });
        return;
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Invalid server response while checking Android download.';
        });
        return;
      }
      final info = AppUpdateInfo.fromJson(decoded);
      final androidVer = (info.androidVersion != null && info.androidVersion!.isNotEmpty)
          ? info.androidVersion!
          : info.latestVersion;
      var resolvedUrl = info.preferredDownloadUrl;
      if (resolvedUrl.startsWith('/')) {
        resolvedUrl = '${api.baseUrl}$resolvedUrl';
      }
      if (resolvedUrl.isEmpty) {
        resolvedUrl = '${api.baseUrl}/app/download-apk';
      }

      if (!mounted) return;
      setState(() {
        _loading = false;
        _version = androidVer;
        _buildNumber = info.buildNumber;
        _apkUrl = resolvedUrl;
        _apkSizeBytes = info.apkSizeBytes;
        _releaseNotes = info.releaseNotes;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to reach download server. Please check your internet connection.';
      });
    } finally {
      if (shouldClose) {
        client.close();
      }
    }
  }

  Future<void> _startDownload() async {
    if (_apkUrl.isEmpty) {
      setState(() => _error = 'Android APK download link is currently unavailable.');
      return;
    }
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      final uri = Uri.parse(_apkUrl);
      final launched = await launchUrl(
        uri,
        mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
      );
      if (!launched && mounted) {
        setState(() {
          _error = 'Your browser blocked the APK download. Please allow popups/downloads and try again.';
        });
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Trakly Android APK download started.'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Failed to start APK download: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _downloading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sizeLabel = AppUpdateService.formatBytes(_apkSizeBytes);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      title: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset(
              'assets/images/trakly_icon.webp',
              width: 44,
              height: 44,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Image.asset(
                'assets/images/trakly_icon.png',
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.teal.shade700,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.android, color: Colors.white),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Download Trakly for Android',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                Text(
                  'Official Android APK Installer',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 12),
                      Text('Checking latest Android package...'),
                    ],
                  ),
                )
              else if (_error != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.red.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline, color: Colors.red, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark ? Colors.red.shade200 : Colors.red.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _fetchApkMetadata,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Retry'),
                  ),
                ),
              ] else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.teal.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.teal.withValues(alpha: 0.30)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.android, color: Colors.teal, size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Version v$_version (Build $_buildNumber)',
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                            ),
                            if (sizeLabel.isNotEmpty)
                              Text(
                                'APK Size: $sizeLabel',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Release Highlights',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _releaseNotes,
                    style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark ? Colors.amber.withValues(alpha: 0.35) : Colors.amber.shade300,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.info_outline, size: 17, color: Colors.amber.shade800),
                          const SizedBox(width: 6),
                          Text(
                            'Android Installation Steps',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                              color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '1. Tap Download Android APK below on your phone or transfer the file.\n'
                        '2. Open the downloaded .apk file from Notifications or Downloads.\n'
                        '3. If prompted, enable "Allow from this source" (Install unknown apps) in Android Settings and tap Install.',
                        style: TextStyle(fontSize: 12, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (!_loading && _error == null)
          FilledButton.icon(
            key: const Key('download_app_confirm_btn'),
            style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
            onPressed: _downloading ? null : _startDownload,
            icon: _downloading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.download, size: 18),
            label: Text(_downloading ? 'Starting...' : 'Download Android APK'),
          ),
      ],
    );
  }
}
