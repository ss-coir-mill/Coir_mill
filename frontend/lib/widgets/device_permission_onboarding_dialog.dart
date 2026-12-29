import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/device_permission_service.dart';

class DevicePermissionOnboardingDialog extends StatefulWidget {
  final String? username;
  final bool isFirstLoginFlow;

  const DevicePermissionOnboardingDialog({
    super.key,
    this.username,
    this.isFirstLoginFlow = true,
  });

  static Future<void> maybeShowOnFirstLogin(BuildContext context, {String? username}) async {
    final shouldShow = await DevicePermissionService.instance.shouldShowFirstLoginOnboarding(username);
    if (!shouldShow || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DevicePermissionOnboardingDialog(
        username: username,
        isFirstLoginFlow: true,
      ),
    );
  }

  @override
  State<DevicePermissionOnboardingDialog> createState() => _DevicePermissionOnboardingDialogState();
}

class _DevicePermissionOnboardingDialogState extends State<DevicePermissionOnboardingDialog>
    with WidgetsBindingObserver {
  final _service = DevicePermissionService.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.refreshStatuses();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _service.refreshStatuses();
    }
  }

  Future<void> _grantAllPending() async {
    setState(() => _busy = true);
    try {
      if (_service.photos == AppDevicePermStatus.notDetermined || _service.photos == AppDevicePermStatus.denied) {
        await _service.requestPermission('photos');
      }
      if (_service.camera == AppDevicePermStatus.notDetermined || _service.camera == AppDevicePermStatus.denied) {
        await _service.requestPermission('camera');
      }
      if (_service.notifications == AppDevicePermStatus.notDetermined || _service.notifications == AppDevicePermStatus.denied) {
        await _service.requestPermission('notifications');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final items = <_PermCardSpec>[
          _PermCardSpec(
            keyName: 'photos',
            icon: Icons.photo_library_outlined,
            color: Colors.teal,
            title: 'Photos & Gallery',
            explanation: 'Required to upload company logos, employee photos, and asset pictures from your device.',
            status: _service.photos,
          ),
          _PermCardSpec(
            keyName: 'camera',
            icon: Icons.camera_alt_outlined,
            color: Colors.indigo,
            title: 'Camera',
            explanation: 'Lets you capture clear asset pictures, documents, and employee profile photos directly.',
            status: _service.camera,
          ),
          _PermCardSpec(
            keyName: 'notifications',
            icon: Icons.notifications_active_outlined,
            color: Colors.orange.shade800,
            title: 'Notifications',
            explanation: 'Sends timely business alerts, asset expiry reminders, and Trakly application updates.',
            status: _service.notifications,
          ),
        ];

        final bool hasPermanentBlock = items.any(
          (i) => i.status == AppDevicePermStatus.permanentlyDenied,
        );

        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.verified_user_outlined, color: Colors.teal),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Device Permissions Setup',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Trakly asks only for permissions needed by your features. You can grant or skip any permission — the app remains usable either way.',
                    style: TextStyle(fontSize: 12.5, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  ...items.map((item) => _buildPermissionRow(context, item)),
                  if (hasPermanentBlock) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade400),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 18, color: Colors.amber.shade900),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              kIsWeb
                                  ? 'One or more permissions are blocked in browser site settings. Click the lock/site-info icon in your browser address bar to allow them.'
                                  : 'Some permissions were previously blocked. Open App Settings to enable them manually.',
                              style: TextStyle(fontSize: 11.5, color: Colors.amber.shade900),
                            ),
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
            if (hasPermanentBlock && DevicePermissionService.isAndroidRuntime())
              TextButton.icon(
                onPressed: () => _service.openDeviceAppSettings(),
                icon: const Icon(Icons.settings_outlined, size: 17),
                label: const Text('Open App Settings'),
              ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      if (widget.isFirstLoginFlow) {
                        await _service.markOnboardingCompleted(widget.username);
                      }
                      if (context.mounted) Navigator.pop(context);
                    },
              child: Text(widget.isFirstLoginFlow ? 'Continue' : 'Close'),
            ),
            if (items.any((i) =>
                i.status == AppDevicePermStatus.notDetermined ||
                i.status == AppDevicePermStatus.denied))
              FilledButton(
                key: const Key('perm_onboarding_allow_all_btn'),
                onPressed: _busy ? null : _grantAllPending,
                child: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Allow Permissions'),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPermissionRow(BuildContext context, _PermCardSpec item) {
    final isGranted = item.status == AppDevicePermStatus.granted ||
        item.status == AppDevicePermStatus.notRequired;
    final isBlocked = item.status == AppDevicePermStatus.permanentlyDenied;
    final badgeColor = isGranted
        ? Colors.green
        : (isBlocked ? Colors.red : Colors.orange);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: item.color.withValues(alpha: 0.12),
              child: Icon(item.icon, size: 20, color: item.color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          DevicePermissionService.statusLabel(item.status),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: badgeColor.shade800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.explanation,
                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                  ),
                  if (!isGranted && !isBlocked) ...[
                    const SizedBox(height: 6),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      ),
                      onPressed: _busy ? null : () => _service.requestPermission(item.keyName),
                      child: const Text('Grant Access', style: TextStyle(fontSize: 11.5)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermCardSpec {
  final String keyName;
  final IconData icon;
  final Color color;
  final String title;
  final String explanation;
  final AppDevicePermStatus status;

  const _PermCardSpec({
    required this.keyName,
    required this.icon,
    required this.color,
    required this.title,
    required this.explanation,
    required this.status,
  });
}
