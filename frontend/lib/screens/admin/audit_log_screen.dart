import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';

class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({Key? key}) : super(key: key);

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;

  List<Map<String, dynamic>> _logs = [];
  String _selectedAction = 'ALL';
  String _selectedEntityType = 'ALL';
  String _searchUser = '';

  final List<String> _actions = [
    'ALL',
    'CREATE',
    'UPDATE',
    'DELETE',
    'STATUS_CHANGE',
    'ASSIGN_ROLE',
    'REVOKE_ROLE',
    'PERMISSION_OVERRIDE',
    'CONFIG_UPDATE',
  ];

  final List<String> _entityTypes = [
    'ALL',
    'organisation',
    'company',
    'role',
    'role_permissions',
    'user',
    'company_users',
    'user_company_permissions',
    'app_configurations',
  ];

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  Future<void> _loadLogs() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final logs = await _api.fetchAuditLogs(
        action: _selectedAction == 'ALL' ? null : _selectedAction,
        entityType: _selectedEntityType == 'ALL' ? null : _selectedEntityType,
        limit: 100,
      );
      setState(() {
        _logs = logs;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load audit logs: $e';
        _isLoading = false;
      });
    }
  }

  void _showEventDetail(Map<String, dynamic> log) {
    String formattedDetails = log['details']?.toString() ?? '{}';
    try {
      final parsed = jsonDecode(formattedDetails);
      formattedDetails = const JsonEncoder.withIndent('  ').convert(parsed);
    } catch (_) {}

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.history_edu, color: Colors.blueGrey),
            const SizedBox(width: 8),
            Expanded(child: Text('Audit Event #${log['id']}')),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 540,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _buildActionBadge(log['action']?.toString() ?? ''),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Entity: ${log['entity_type']} (ID: ${log['entity_id'] ?? 'N/A'})',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Performed by: ${log['username'] ?? 'System'} | ${log['created_at'] ?? ''}',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: 12),
                const Text('Event Details (Secrets Scrubbed):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade900,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    formattedDetails,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Colors.greenAccent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildActionBadge(String action) {
    Color bg;
    Color fg;
    switch (action.toUpperCase()) {
      case 'CREATE':
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        break;
      case 'UPDATE':
      case 'CONFIG_UPDATE':
        bg = Colors.blue.shade50;
        fg = Colors.blue.shade800;
        break;
      case 'DELETE':
      case 'REVOKE_ROLE':
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        break;
      case 'STATUS_CHANGE':
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade800;
        break;
      case 'ASSIGN_ROLE':
      case 'PERMISSION_OVERRIDE':
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        break;
      default:
        bg = Colors.grey.shade100;
        fg = Colors.grey.shade800;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withOpacity(0.3)),
      ),
      child: Text(
        action.toUpperCase(),
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _logs.where((l) {
      if (_searchUser.isEmpty) return true;
      final u = (l['username']?.toString() ?? '').toLowerCase();
      final ent = (l['entity_type']?.toString() ?? '').toLowerCase();
      final eid = (l['entity_id']?.toString() ?? '').toLowerCase();
      final q = _searchUser.toLowerCase();
      return u.contains(q) || ent.contains(q) || eid.contains(q);
    }).toList();

    return CustomScaffold(
      title: 'Audit Log & Activity Trail',
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            // Filters Bar
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: 'Search by user or entity ID...',
                              prefixIcon: Icon(Icons.search),
                              border: InputBorder.none,
                              isDense: true,
                            ),
                            onChanged: (val) => setState(() => _searchUser = val),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Refresh',
                          onPressed: _loadLogs,
                        ),
                      ],
                    ),
                    const Divider(height: 8),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        DropdownButton<String>(
                          value: _selectedAction,
                          underline: const SizedBox(),
                          isDense: true,
                          items: _actions.map((a) => DropdownMenuItem(value: a, child: Text('Action: $a', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _selectedAction = val);
                              _loadLogs();
                            }
                          },
                        ),
                        DropdownButton<String>(
                          value: _selectedEntityType,
                          underline: const SizedBox(),
                          isDense: true,
                          items: _entityTypes.map((e) => DropdownMenuItem(value: e, child: Text('Entity: $e', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _selectedEntityType = val);
                              _loadLogs();
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Logs list
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: const TextStyle(color: Colors.red)),
                              const SizedBox(height: 12),
                              ElevatedButton(onPressed: _loadLogs, child: const Text('Retry')),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.rule_folder, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('No audit events found for selected filters.', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final log = filtered[idx];
                                final action = log['action']?.toString() ?? '';
                                final entityType = log['entity_type']?.toString() ?? '';
                                final entityId = log['entity_id']?.toString() ?? '';
                                final username = log['username']?.toString() ?? 'System';
                                final createdAt = log['created_at']?.toString() ?? '';

                                return Card(
                                  elevation: 1,
                                  margin: const EdgeInsets.only(bottom: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                                    leading: CircleAvatar(
                                      radius: 20,
                                      backgroundColor: Colors.blueGrey.shade50,
                                      child: const Icon(Icons.history, color: Colors.blueGrey, size: 22),
                                    ),
                                    title: Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        _buildActionBadge(action),
                                        Text(
                                          '$entityType ${entityId.isNotEmpty ? '#$entityId' : ''}',
                                          style: const TextStyle(fontWeight: FontWeight.bold),
                                        ),
                                        Text(
                                          createdAt,
                                          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 4.0),
                                      child: Wrap(
                                        spacing: 12,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.person, size: 14, color: Colors.grey.shade600),
                                              const SizedBox(width: 4),
                                              Text(username, style: TextStyle(fontWeight: FontWeight.w600, color: Colors.grey.shade800)),
                                            ],
                                          ),
                                          if (log['company_id'] != null)
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.domain, size: 14, color: Colors.grey.shade600),
                                                const SizedBox(width: 4),
                                                Text('Company #${log['company_id']}', style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                              ],
                                            ),
                                          if (log['organisation_id'] != null)
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(Icons.apartment, size: 14, color: Colors.grey.shade600),
                                                const SizedBox(width: 4),
                                                Text('Org #${log['organisation_id']}', style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                    trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                                    onTap: () => _showEventDetail(log),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
