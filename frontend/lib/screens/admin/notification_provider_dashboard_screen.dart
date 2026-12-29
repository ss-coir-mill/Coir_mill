import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/company_provider.dart';
import '../../services/notification_service.dart';
import '../../widgets/app_standard_dropdown.dart';
import '../../widgets/styled_tab_bar.dart';

class NotificationProviderDashboardScreen extends StatefulWidget {
  const NotificationProviderDashboardScreen({super.key});

  @override
  State<NotificationProviderDashboardScreen> createState() =>
      _NotificationProviderDashboardScreenState();
}

class _NotificationProviderDashboardScreenState
    extends State<NotificationProviderDashboardScreen>
    with SingleTickerProviderStateMixin {
  final NotificationService _service = NotificationService();
  late TabController _tabController;

  bool _isLoading = true;
  String? _errorMessage;

  // Dashboard & Providers Data
  Map<String, dynamic>? _dashboardData;
  List<Map<String, dynamic>> _providers = [];

  // Failed Notifications Data
  List<Map<String, dynamic>> _failedNotifications = [];
  int _failedTotal = 0;
  int _currentPage = 1;
  final int _pageSize = 20;

  // Filter States
  String? _selectedChannelFilter;
  String? _selectedStatusFilter;
  final TextEditingController _recipientSearchCtrl = TextEditingController();
  final TextEditingController _reasonSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _recipientSearchCtrl.dispose();
    _reasonSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final dash = await _service.getDashboard();
      final provs = await _service.getProviders();
      await _loadFailedNotificationsInternal();

      if (mounted) {
        setState(() {
          _dashboardData = dash;
          _providers = provs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadFailedNotificationsInternal() async {
    final res = await _service.getFailedNotifications(
      channel: _selectedChannelFilter,
      failureStatus: _selectedStatusFilter,
      recipient: _recipientSearchCtrl.text.trim().isEmpty ? null : _recipientSearchCtrl.text.trim(),
      failureReason: _reasonSearchCtrl.text.trim().isEmpty ? null : _reasonSearchCtrl.text.trim(),
      page: _currentPage,
      pageSize: _pageSize,
    );
    if (res != null && res['items'] is List) {
      _failedNotifications = List<Map<String, dynamic>>.from(res['items']);
      _failedTotal = res['total'] ?? 0;
    }
  }

  // ── Manual Health Check ─────────────────────────────────────────────────────
  Future<void> _triggerManualHealthCheck() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Probing provider health...'), duration: Duration(seconds: 1)),
    );
    await _service.manualHealthCheck();
    await _loadAllData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Provider health check completed.')),
      );
    }
  }

  // ── Provider Lifecycle Actions ──────────────────────────────────────────────
  Future<void> _activateProvider(Map<String, dynamic> provider) async {
    try {
      final res = await _service.activateProvider(provider['id']);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['message'] ?? 'Provider activated successfully.')),
        );
      }
      _loadAllData();
    } catch (e) {
      if (mounted) {
        _showErrorDialog('Activation Conflict', e.toString().replaceAll('Exception: ', ''));
      }
    }
  }

  Future<void> _deactivateProvider(Map<String, dynamic> provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Deactivate ${provider['provider_name']}?'),
        content: const Text(
          'Deactivating this provider will stop new notifications from being sent through this channel until another provider is activated.\n\n'
          'Historical notifications and delivery logs will be preserved.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade800),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Deactivation', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        final res = await _service.deactivateProvider(provider['id']);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(res['message'] ?? 'Provider deactivated.')),
          );
        }
        _loadAllData();
      } catch (e) {
        if (mounted) _showErrorDialog('Error', e.toString());
      }
    }
  }

  Future<void> _reactivateProvider(Map<String, dynamic> provider) async {
    try {
      final res = await _service.reactivateProvider(provider['id']);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['message'] ?? 'Provider reactivated.')),
        );
      }
      _loadAllData();
    } catch (e) {
      if (mounted) _showErrorDialog('Reactivation Failed', e.toString().replaceAll('Exception: ', ''));
    }
  }

  Future<void> _deleteProvider(Map<String, dynamic> provider) async {
    final codeCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${provider['provider_name']}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Permanent deletion requires authorized confirmation.\n'
              'Historical notification records and audit logs will be permanently preserved.\n\n'
              'To proceed, please type CONFIRM_DELETE below:',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'CONFIRM_DELETE',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade800),
            onPressed: () => Navigator.pop(ctx, codeCtrl.text.trim() == 'CONFIRM_DELETE'),
            child: const Text('Delete Permanently', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        final res = await _service.deleteProvider(provider['id'], 'CONFIRM_DELETE');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(res['message'] ?? 'Provider deleted successfully.')),
          );
        }
        _loadAllData();
      } catch (e) {
        if (mounted) _showErrorDialog('Deletion Blocked', e.toString().replaceAll('Exception: ', ''));
      }
    }
  }

  // ── Create or Edit Provider Dialog ──────────────────────────────────────────
  void _showProviderDialog({Map<String, dynamic>? initial}) {
    final isEdit = initial != null;
    final nameCtrl = TextEditingController(text: initial?['provider_name'] ?? '');
    String channel = initial?['channel'] ?? 'Email';
    String type = initial?['provider_type'] ?? 'SMTP';
    final urlCtrl = TextEditingController(text: initial?['endpoint_url'] ?? '');
    final keyCtrl = TextEditingController(text: initial != null && initial['has_credential'] == true ? '••••••••••••' : '');
    final extraCtrl = TextEditingController(
      text: initial?['extra_config'] != null ? jsonEncode(initial!['extra_config']) : '',
    );

    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: Text(isEdit ? 'Edit Provider' : 'Add Notification Provider'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Provider Name *', isDense: true, border: OutlineInputBorder()),
                    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                  ),
                  const SizedBox(height: 12),
                  AppStandardDropdown<String>(
                    value: const ['Email', 'SMS', 'Push'].contains(channel) ? channel : 'Email',
                    items: const ['Email', 'SMS', 'Push'],
                    labelText: 'Channel',
                    hintText: 'Select Channel',
                    isRequired: true,
                    enabled: !isEdit,
                    itemLabel: (c) => c == 'Push' ? 'Push Notifications' : c,
                    onChanged: isEdit
                        ? null
                        : (v) {
                            if (v != null) {
                              setDlgState(() {
                                channel = v;
                                if (channel == 'Email') type = 'SMTP';
                                else if (channel == 'SMS') type = 'TWILIO';
                                else type = 'FCM';
                              });
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  Builder(
                    builder: (_) {
                      final opts = _getTypeOptionsForChannel(channel);
                      final vals = opts.map((d) => d.value!).toList();
                      return AppStandardDropdown<String>(
                        value: vals.contains(type) ? type : (vals.isNotEmpty ? vals.first : null),
                        items: vals,
                        labelText: 'Provider Type',
                        hintText: 'Select Provider Type',
                        isRequired: true,
                        itemLabel: (v) {
                          if (v == 'SMTP') return 'SMTP (Standard)';
                          if (v == 'SENDGRID') return 'SendGrid API';
                          if (v == 'AWS_SES') return 'Amazon SES';
                          if (v == 'TWILIO') return 'Twilio SMS';
                          if (v == 'MSG91') return 'MSG91 (India)';
                          if (v == 'WEBHOOK') return channel == 'SMS' ? 'Custom HTTP Webhook' : 'Generic Push Webhook';
                          if (v == 'FCM') return 'Firebase Cloud Messaging (FCM)';
                          return v;
                        },
                        onChanged: (v) {
                          if (v != null) setDlgState(() => type = v);
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(labelText: 'Endpoint URL / SMTP Host', isDense: true, border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: keyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'API Key / Password (Encrypted at rest)',
                      isDense: true,
                      border: OutlineInputBorder(),
                      helperText: 'Never logged or exposed in audit trails',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: extraCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Extra Config (JSON: port, sender_id, from_email)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Note: New providers are saved as Draft/Inactive. Activation requires an explicit separate step.',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                try {
                  dynamic extraParsed;
                  if (extraCtrl.text.trim().isNotEmpty) {
                    try {
                      extraParsed = jsonDecode(extraCtrl.text.trim());
                    } catch (_) {
                      extraParsed = extraCtrl.text.trim();
                    }
                  }

                  final payload = {
                    'provider_name': nameCtrl.text.trim(),
                    'channel': channel,
                    'provider_type': type,
                    'endpoint_url': urlCtrl.text.trim().isEmpty ? null : urlCtrl.text.trim(),
                    'api_key': keyCtrl.text.trim().isEmpty ? null : keyCtrl.text.trim(),
                    'extra_config': extraParsed,
                  };

                  if (initial != null) {
                    await _service.updateProvider(initial['id'], payload);
                  } else {
                    await _service.createProvider(payload);
                  }
                  if (mounted) Navigator.pop(ctx);
                  _loadAllData();
                } catch (e) {
                  _showErrorDialog('Save Failed', e.toString().replaceAll('Exception: ', ''));
                }
              },
              child: const Text('Save Provider'),
            ),
          ],
        ),
      ),
    );
  }

  List<DropdownMenuItem<String>> _getTypeOptionsForChannel(String channel) {
    if (channel == 'Email') {
      return const [
        DropdownMenuItem(value: 'SMTP', child: Text('SMTP (Standard)')),
        DropdownMenuItem(value: 'SENDGRID', child: Text('SendGrid API')),
        DropdownMenuItem(value: 'AWS_SES', child: Text('Amazon SES')),
      ];
    } else if (channel == 'SMS') {
      return const [
        DropdownMenuItem(value: 'TWILIO', child: Text('Twilio SMS')),
        DropdownMenuItem(value: 'MSG91', child: Text('MSG91 (India)')),
        DropdownMenuItem(value: 'WEBHOOK', child: Text('Custom HTTP Webhook')),
      ];
    } else {
      return const [
        DropdownMenuItem(value: 'FCM', child: Text('Firebase Cloud Messaging (FCM)')),
        DropdownMenuItem(value: 'WEBHOOK', child: Text('Generic Push Webhook')),
      ];
    }
  }

  // ── Notification Details & Timeline Dialog ──────────────────────────────────
  Future<void> _showNotificationDetailsDialog(int notifId) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    final details = await _service.getNotificationDetails(notifId);
    if (mounted) Navigator.pop(context); // Pop loading

    if (details == null) {
      if (mounted) _showErrorDialog('Error', 'Could not load notification details.');
      return;
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final canResend = details['can_resend'] == true;
          final attempts = (details['attempts_timeline'] as List<dynamic>?) ?? [];
          final isPermFailed = details['status'] == 'Permanently Failed';

          return AlertDialog(
            title: Row(
              children: [
                Icon(
                  details['channel'] == 'Email'
                      ? Icons.email
                      : details['channel'] == 'SMS'
                          ? Icons.sms
                          : Icons.notifications_active,
                  color: Colors.teal,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Notification #${details['id']} Details', overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                _buildStatusChip(details['status']),
              ],
            ),
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 580,
                maxHeight: MediaQuery.sizeOf(context).height * 0.72,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildDetailRow('Recipient', details['recipient'] ?? '-'),
                    _buildDetailRow('Category', details['category'] ?? '-'),
                    if (details['subject'] != null) _buildDetailRow('Subject', details['subject']),
                    _buildDetailRow('Created', details['created_at'] ?? '-'),
                    _buildDetailRow('Failure Reason', details['failure_reason'] ?? '-', isError: true),
                    const SizedBox(height: 12),
                    const Text('Message Body:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 4, bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Theme.of(context).dividerColor),
                      ),
                      child: SelectableText(details['body'] ?? '', style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                    ),
                    const Divider(),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        const Text('Delivery Attempt Timeline', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        Text(
                          'Manual Resends: ${details['manual_resend_count']} / ${details['max_manual_resends']}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: isPermFailed ? Colors.red : Colors.blueGrey,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (attempts.isEmpty)
                      const Text('No attempts recorded.', style: TextStyle(fontSize: 12, color: Colors.grey))
                    else
                      ...attempts.map((a) => _buildTimelineTile(a)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              if (canResend)
                ElevatedButton.icon(
                  icon: const Icon(Icons.refresh, size: 16),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700),
                  label: Text('Manual Resend (${3 - (details['manual_resend_count'] as int)} remaining)', style: const TextStyle(color: Colors.white)),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Confirm Manual Resend'),
                        content: Text(
                          'Initiate manual delivery recovery for notification #${details['id']}?\n\n'
                          'Note: A maximum of 3 manual resend attempts are permitted before the notification is permanently marked as Permanently Failed.',
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                          ElevatedButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Confirm Resend'),
                          ),
                        ],
                      ),
                    );

                    if (confirm == true) {
                      try {
                        final res = await _service.manualResendNotification(details['id']);
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res['message'] ?? 'Resend completed.')),
                          );
                        }
                        _loadAllData();
                      } catch (e) {
                        _showErrorDialog('Resend Failed', e.toString().replaceAll('Exception: ', ''));
                      }
                    }
                  },
                )
              else if (isPermFailed)
                const Chip(
                  label: Text('Permanently Failed', style: TextStyle(color: Colors.white, fontSize: 11)),
                  backgroundColor: Colors.red,
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTimelineTile(Map<String, dynamic> attempt) {
    final isSuccess = attempt['status'] == 'Sent' || attempt['status'] == 'Delivered';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isSuccess ? Colors.green.shade50 : Colors.red.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: isSuccess ? Colors.green.shade200 : Colors.red.shade200),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isSuccess ? Icons.check_circle : Icons.error_outline,
            size: 16,
            color: isSuccess ? Colors.green.shade700 : Colors.red.shade700,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${attempt['attempt_type']} Attempt #${attempt['attempt_number']} (${attempt['provider_name']})',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    Text(attempt['attempted_at'] ?? '', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  ],
                ),
                if (attempt['error_message'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Error: ${attempt['error_message']}',
                      style: TextStyle(fontSize: 11, color: Colors.red.shade800),
                    ),
                  ),
                if (attempt['provider_response'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      'Provider Response: ${attempt['provider_response']}',
                      style: const TextStyle(fontSize: 10, color: Colors.black54),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {bool isError = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: isError ? Colors.red.shade600 : Theme.of(context).colorScheme.onSurface,
                fontWeight: isError ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Provider Audit History Dialog ───────────────────────────────────────────
  Future<void> _showAuditHistoryDialog() async {
    final audits = await _service.getProviderAudits(limit: 50);
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Provider Configuration Audit Trail'),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 550,
            maxHeight: MediaQuery.sizeOf(context).height * 0.65,
          ),
          child: audits.isEmpty
              ? const Center(child: Text('No configuration audit logs found.'))
              : ListView.separated(
                  itemCount: audits.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final a = audits[i];
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 14,
                        backgroundColor: _getActionColor(a['action']),
                        child: Text(
                          (a['action'] ?? 'A')[0],
                          style: const TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                      title: Text(
                        '${a['action']} - ${a['provider_name']} (${a['channel']})',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      subtitle: Text(
                        'By: ${a['username']} at ${a['created_at']}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Color _getActionColor(String? action) {
    switch (action) {
      case 'CREATE':
        return Colors.blue;
      case 'ACTIVATE':
      case 'REACTIVATE':
        return Colors.green;
      case 'DEACTIVATE':
        return Colors.orange;
      case 'DELETE_EXECUTION':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  void _showErrorDialog(String title, String msg) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: const TextStyle(color: Colors.red)),
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  // ===========================================================================
  // BUILD SCREEN
  // ===========================================================================

  @override
  Widget build(BuildContext context) {
    final companyProvider = Provider.of<CompanyProvider>(context);

    // Strict System-Level Access Control (Section 3)
    if (!companyProvider.isSuperAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Notification Provider Management')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.gpp_bad, size: 64, color: Colors.red),
                const SizedBox(height: 16),
                const Text(
                  'Access Denied: System SuperAdmin Only',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Only authenticated System-level SuperAdmin users can configure notification providers, view health diagnostics, or initiate failed notification recovery.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Go Back'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notification Provider Management & Health'),
        actions: [
          IconButton(
            tooltip: 'Run Health Checks',
            icon: const Icon(Icons.network_check),
            onPressed: _triggerManualHealthCheck,
          ),
          IconButton(
            tooltip: 'Audit History',
            icon: const Icon(Icons.history),
            onPressed: _showAuditHistoryDialog,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loadAllData,
          ),
        ],
        bottom: AppStyledTabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.hub), text: 'Providers & Health'),
            Tab(icon: Icon(Icons.error_outline), text: 'Failed Notifications'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Error: $_errorMessage', style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      ElevatedButton(onPressed: _loadAllData, child: const Text('Retry')),
                    ],
                  ),
                )
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildProvidersTab(),
                    _buildFailedNotificationsTab(),
                  ],
                ),
    );
  }

  // ===========================================================================
  // TAB 1: PROVIDERS & HEALTH MONITORING
  // ===========================================================================

  Widget _buildProvidersTab() {
    final metrics = _dashboardData?['metrics'] as Map<String, dynamic>?;
    final channels = _dashboardData?['active_channels'] as Map<String, dynamic>?;

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Metrics Row
          LayoutBuilder(
            builder: (ctx, box) {
              final metricsCards = [
                _buildMetricCard('Total Providers', '${metrics?['total_providers'] ?? _providers.length}', Colors.blueGrey, expand: box.maxWidth >= 560),
                _buildMetricCard('Active Providers', '${metrics?['active_providers'] ?? 0}', Colors.teal, expand: box.maxWidth >= 560),
                _buildMetricCard('Active Outages', '${metrics?['current_outages'] ?? 0}', metrics?['current_outages'] != 0 ? Colors.red : Colors.green, expand: box.maxWidth >= 560),
                _buildMetricCard('Awaiting Recovery', '${metrics?['failed_awaiting_recovery'] ?? 0}', Colors.orange, expand: box.maxWidth >= 560),
              ];
              if (box.maxWidth < 560) {
                return GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.3,
                  children: metricsCards,
                );
              }
              return Row(
                children: [
                  metricsCards[0],
                  const SizedBox(width: 8),
                  metricsCards[1],
                  const SizedBox(width: 8),
                  metricsCards[2],
                  const SizedBox(width: 8),
                  metricsCards[3],
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Active Channels Overview
          const Text('Active Channel Health Status', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (ctx, box) {
              if (box.maxWidth < 560) {
                return Column(
                  children: [
                    _buildChannelHealthCard('Email', channels?['Email'], expand: false),
                    const SizedBox(height: 8),
                    _buildChannelHealthCard('SMS', channels?['SMS'], expand: false),
                    const SizedBox(height: 8),
                    _buildChannelHealthCard('Push', channels?['Push'], expand: false),
                  ],
                );
              }
              return Row(
                children: [
                  _buildChannelHealthCard('Email', channels?['Email']),
                  const SizedBox(width: 12),
                  _buildChannelHealthCard('SMS', channels?['SMS']),
                  const SizedBox(width: 12),
                  _buildChannelHealthCard('Push', channels?['Push']),
                ],
              );
            },
          ),
          const SizedBox(height: 24),

          // All Configured Providers
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              const Text('Configured Providers', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              ElevatedButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Provider'),
                onPressed: () => _showProviderDialog(),
              ),
            ],
          ),
          const SizedBox(height: 8),

          if (_providers.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(32.0),
                child: Text('No notification providers configured. Click "Add Provider" to create one.'),
              ),
            )
          else
            ..._providers.map((p) => _buildProviderCard(p)),
        ],
      ),
    );
  }

  Widget _buildMetricCard(String title, String count, Color color, {bool expand = true}) {
    final card = Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(count, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 2),
          Text(title, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant), textAlign: TextAlign.center, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
    return expand ? Expanded(child: card) : card;
  }

  Widget _buildChannelHealthCard(String channelName, dynamic channelData, {bool expand = true}) {
    final bool hasActive = channelData != null;
    final String status = hasActive ? (channelData['status'] ?? 'UNKNOWN') : 'UNCONFIGURED';
    final bool inOutage = hasActive && channelData['is_in_outage'] == true;

    Color badgeColor;
    if (!hasActive) badgeColor = Colors.grey;
    else if (inOutage) badgeColor = Colors.red;
    else if (status == 'HEALTHY') badgeColor = Colors.green;
    else badgeColor = Colors.orange;

    final card = Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(channelName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14), overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                Chip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: badgeColor,
                  label: Text(
                    hasActive ? status : 'NO ACTIVE PROVIDER',
                    style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (hasActive) ...[
              Text('Active: ${channelData['name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              Text('Type: ${channelData['type']}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
              if (inOutage)
                Text('Outage Duration: ${channelData['outage_duration_seconds']}s', style: const TextStyle(fontSize: 11, color: Colors.red)),
            ] else ...[
              const Text(
                'No provider active. Outbound notifications will fail with explicit error.',
                style: TextStyle(fontSize: 11, color: Colors.redAccent),
              ),
            ],
          ],
        ),
      ),
    );
    return expand ? Expanded(child: card) : SizedBox(width: double.infinity, child: card);
  }

  Widget _buildProviderCard(Map<String, dynamic> p) {
    final isActive = p['is_active'] == true;
    final health = p['health'] as Map<String, dynamic>?;
    final healthStatus = health?['status'] ?? 'UNKNOWN';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: isActive ? Colors.teal : Colors.grey.shade300, width: isActive ? 1.5 : 1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  p['channel'] == 'Email' ? Icons.email : p['channel'] == 'SMS' ? Icons.sms : Icons.notifications_active,
                  color: Colors.teal,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(p['provider_name'] ?? '', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 8),
                _buildStatusChip(p['status']),
                if (isActive) ...[
                  const SizedBox(width: 6),
                  Chip(
                    avatar: Icon(
                      healthStatus == 'HEALTHY' ? Icons.check_circle : Icons.error,
                      size: 14,
                      color: Colors.white,
                    ),
                    backgroundColor: healthStatus == 'HEALTHY' ? Colors.green : Colors.red,
                    label: Text(healthStatus, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Text('Channel: ${p['channel']} | Type: ${p['provider_type']} | Status: ${p['status']}', style: const TextStyle(fontSize: 12)),
            if (p['endpoint_url'] != null) Text('Endpoint: ${p['endpoint_url']}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
            Text('API Key: ${p['api_key_masked'] ?? 'None'}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
            const Divider(),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!isActive)
                  ElevatedButton.icon(
                    icon: const Icon(Icons.check, size: 16),
                    label: Text(p['status'] == 'Inactive' ? 'Reactivate' : 'Activate'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.teal.shade700),
                    onPressed: () => p['status'] == 'Inactive' ? _reactivateProvider(p) : _activateProvider(p),
                  )
                else
                  OutlinedButton.icon(
                    icon: const Icon(Icons.power_settings_new, size: 16, color: Colors.orange),
                    label: const Text('Deactivate', style: TextStyle(color: Colors.orange)),
                    onPressed: () => _deactivateProvider(p),
                  ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Edit Configuration',
                  icon: const Icon(Icons.edit, size: 20),
                  onPressed: () => _showProviderDialog(initial: p),
                ),
                IconButton(
                  tooltip: 'Delete Configuration',
                  icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                  onPressed: isActive ? null : () => _deleteProvider(p),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 2: FAILED NOTIFICATIONS & RECOVERY (Section 14 & 15)
  // ===========================================================================

  Widget _buildFailedNotificationsTab() {
    return Column(
      children: [
        // Filter Header
        Container(
          padding: const EdgeInsets.all(12),
          color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: AppStandardDropdown<String?>(
                      value: _selectedChannelFilter,
                      items: const [null, 'Email', 'SMS', 'Push'],
                      labelText: 'Channel',
                      hintText: 'All Channels',
                      itemLabel: (c) => c ?? 'All Channels',
                      onChanged: (v) {
                        setState(() => _selectedChannelFilter = v);
                        _loadFailedNotificationsInternal().then((_) => setState(() {}));
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AppStandardDropdown<String?>(
                      value: _selectedStatusFilter,
                      items: const [null, 'Failed', 'Permanently Failed'],
                      labelText: 'Status',
                      hintText: 'All Failed Statuses',
                      itemLabel: (s) {
                        if (s == null) return 'All Failed Statuses';
                        if (s == 'Failed') return 'Failed (Awaiting Recovery)';
                        return s;
                      },
                      onChanged: (v) {
                        setState(() => _selectedStatusFilter = v);
                        _loadFailedNotificationsInternal().then((_) => setState(() {}));
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _recipientSearchCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Search Recipient',
                        isDense: true,
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.search, size: 18),
                      ),
                      onSubmitted: (_) => _loadFailedNotificationsInternal().then((_) => setState(() {})),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Apply Filters',
                    icon: const Icon(Icons.filter_alt),
                    onPressed: () => _loadFailedNotificationsInternal().then((_) => setState(() {})),
                  ),
                  IconButton(
                    tooltip: 'Reset Filters',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _selectedChannelFilter = null;
                      _selectedStatusFilter = null;
                      _recipientSearchCtrl.clear();
                      _reasonSearchCtrl.clear();
                      _loadFailedNotificationsInternal().then((_) => setState(() {}));
                    },
                  ),
                ],
              ),
            ],
          ),
        ),

        // Total Counter
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text('Total Failed Records: $_failedTotal', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const Text('Click any row to inspect timeline and initiate manual resend', style: TextStyle(fontSize: 11, color: Colors.grey)),
            ],
          ),
        ),

        // List
        Expanded(
          child: _failedNotifications.isEmpty
              ? const Center(child: Text('No failed notifications matching filter criteria.'))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: _failedNotifications.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final n = _failedNotifications[i];
                    final isPermFailed = n['status'] == 'Permanently Failed';

                    return Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        side: BorderSide(color: isPermFailed ? Colors.red.shade300 : Colors.orange.shade300),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isPermFailed ? Colors.red.shade100 : Colors.orange.shade100,
                          child: Icon(
                            n['channel'] == 'Email' ? Icons.email : n['channel'] == 'SMS' ? Icons.sms : Icons.notifications_active,
                            color: isPermFailed ? Colors.red : Colors.orange.shade800,
                            size: 18,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'ID #${n['id']} • ${n['channel']}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            _buildStatusChip(n['status']),
                            const SizedBox(width: 6),
                            Text(
                              '${n['manual_resend_count']}/3',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isPermFailed ? Colors.red : Colors.blueGrey,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 2),
                            Text('Recipient: ${n['recipient_masked']}', style: const TextStyle(fontSize: 12)),
                            Text('Reason: ${n['failure_reason']}', style: TextStyle(fontSize: 11, color: Colors.red.shade800)),
                            Text('Date: ${n['created_at']}', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          ],
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _showNotificationDetailsDialog(n['id']),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildStatusChip(String? status) {
    Color bg;
    switch (status) {
      case 'Active':
      case 'Sent':
      case 'Delivered':
        bg = Colors.green;
        break;
      case 'Draft':
      case 'Pending':
        bg = Colors.blueGrey;
        break;
      case 'Inactive':
        bg = Colors.orange;
        break;
      case 'Permanently Failed':
        bg = Colors.red.shade900;
        break;
      case 'Failed':
      default:
        bg = Colors.red;
        break;
    }
    return Chip(
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: bg,
      label: Text(
        status ?? 'Unknown',
        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }
}
