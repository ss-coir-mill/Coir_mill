import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../widgets/custom_scaffold.dart';

class RolePermissionScreen extends StatefulWidget {
  final int? initialRoleId;

  const RolePermissionScreen({Key? key, this.initialRoleId}) : super(key: key);

  @override
  State<RolePermissionScreen> createState() => _RolePermissionScreenState();
}

class _RolePermissionScreenState extends State<RolePermissionScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _allPermissions = [];
  int? _selectedRoleId;
  Map<String, dynamic>? _selectedRole;

  final Set<int> _selectedPermissionIds = {};
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final roles = await _api.fetchRoles();
      final rawPermissions = await _api.fetchSystemPermissions();
      final permissions = rawPermissions.where((p) {
        final act = p['action']?.toString().toLowerCase() ?? '';
        final code = p['permission_code']?.toString().toLowerCase() ?? p['code']?.toString().toLowerCase() ?? '';
        return act != 'export' && !code.contains('.export');
      }).toList();

      int? targetRoleId = widget.initialRoleId;
      if (targetRoleId == null && roles.isNotEmpty) {
        // Default to OrgAdmin or the first non-superadmin role, or the first role
        final nonSuper = roles.firstWhere(
          (r) => r['name'] != 'SuperAdmin',
          orElse: () => roles.first,
        );
        targetRoleId = nonSuper['id'] is int ? nonSuper['id'] as int : int.parse(nonSuper['id'].toString());
      }

      setState(() {
        _roles = roles;
        _allPermissions = permissions;
        _selectedRoleId = targetRoleId;
        _selectedRole = roles.firstWhere(
          (r) => (r['id'] is int ? r['id'] : int.parse(r['id'].toString())) == targetRoleId,
          orElse: () => roles.isNotEmpty ? roles.first : <String, dynamic>{},
        );
      });

      if (targetRoleId != null) {
        await _loadPermissionsForRole(targetRoleId);
      } else {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      setState(() {
        _error = 'Failed to load permissions: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadPermissionsForRole(int roleId) async {
    setState(() => _isLoading = true);
    try {
      final grantedIds = await _api.fetchRolePermissions(roleId);
      setState(() {
        _selectedPermissionIds.clear();
        _selectedPermissionIds.addAll(grantedIds);
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load role permissions: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _savePermissions() async {
    if (_selectedRoleId == null) return;
    setState(() => _isSaving = true);
    try {
      final ok = await _api.updateRolePermissions(_selectedRoleId!, _selectedPermissionIds.toList());
      if (ok) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Permissions saved successfully for ${_selectedRole?['name'] ?? 'Role'}.'),
            backgroundColor: Colors.teal,
          ),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to save permissions. Please check connection.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error saving permissions: $e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSuperAdmin = _selectedRole?['name'] == 'SuperAdmin';

    // Group permissions by module
    final moduleMap = <String, List<Map<String, dynamic>>>{};
    for (final p in _allPermissions) {
      final mod = p['module']?.toString() ?? 'other';
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.trim().toLowerCase();
        final code = p['code']?.toString().toLowerCase() ?? '';
        final desc = p['description']?.toString().toLowerCase() ?? '';
        final action = p['action']?.toString().toLowerCase() ?? '';
        if (!mod.toLowerCase().contains(q) &&
            !code.contains(q) &&
            !desc.contains(q) &&
            !action.contains(q)) {
          continue;
        }
      }
      moduleMap.putIfAbsent(mod, () => []).add(p);
    }

    return CustomScaffold(
      title: 'Role Permissions Matrix',
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _loadInitialData,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // --- Role Selector Header ---
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.04),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.shield, color: Colors.teal, size: 24),
                              const SizedBox(width: 8),
                              const Text(
                                'Select Role:',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.teal.shade50,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.teal.shade300),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: DropdownButton<int>(
                                      value: _selectedRoleId,
                                      isExpanded: true,
                                      hint: const Text('Choose a role'),
                                      items: _roles.map((r) {
                                        final rid = r['id'] is int ? r['id'] as int : int.parse(r['id'].toString());
                                        final rname = r['name']?.toString() ?? 'Role #$rid';
                                        final rscope = r['scope']?.toString() ?? 'company';
                                        return DropdownMenuItem<int>(
                                          value: rid,
                                          child: Text(
                                            '$rname ($rscope)',
                                            style: const TextStyle(fontWeight: FontWeight.w600),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: (newId) {
                                        if (newId != null && newId != _selectedRoleId) {
                                          setState(() {
                                            _selectedRoleId = newId;
                                            _selectedRole = _roles.firstWhere(
                                              (r) => (r['id'] is int ? r['id'] : int.parse(r['id'].toString())) == newId,
                                              orElse: () => <String, dynamic>{},
                                            );
                                          });
                                          _loadPermissionsForRole(newId);
                                        }
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_selectedRole != null) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Chip(
                                  label: Text(
                                    'Scope: ${_selectedRole!['scope']?.toString().toUpperCase() ?? 'COMPANY'}',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                  ),
                                  backgroundColor: Colors.blueGrey.shade50,
                                  side: BorderSide(color: Colors.blueGrey.shade200),
                                ),
                                if (_selectedRole!['description'] != null &&
                                    _selectedRole!['description'].toString().isNotEmpty)
                                  Text(
                                    _selectedRole!['description'].toString(),
                                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontStyle: FontStyle.italic),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.teal.shade50,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: Colors.teal.shade300),
                                  ),
                                  child: Text(
                                    '${_selectedPermissionIds.length} granted',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.teal.shade800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    // --- Search and Quick Actions Bar (Responsive) ---
                    if (!isSuperAdmin)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        color: Colors.grey.shade100,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isCompact = constraints.maxWidth < 440;
                            final searchField = SizedBox(
                              height: 38,
                              child: TextField(
                                decoration: InputDecoration(
                                  hintText: 'Search modules or permissions...',
                                  prefixIcon: const Icon(Icons.search, size: 20),
                                  contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 8),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: BorderSide(color: Colors.grey.shade300),
                                  ),
                                  filled: true,
                                  fillColor: Colors.white,
                                ),
                                onChanged: (val) => setState(() => _searchQuery = val),
                              ),
                            );

                            if (isCompact) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  searchField,
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(vertical: 6),
                                          ),
                                          onPressed: () {
                                            setState(() {
                                              for (final p in _allPermissions) {
                                                final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                                _selectedPermissionIds.add(pid);
                                              }
                                            });
                                          },
                                          child: const Text('Grant All', style: TextStyle(fontSize: 12)),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(vertical: 6),
                                            foregroundColor: Colors.red.shade700,
                                          ),
                                          onPressed: () {
                                            setState(() {
                                              _selectedPermissionIds.clear();
                                            });
                                          },
                                          child: const Text('Revoke All', style: TextStyle(fontSize: 12)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            }

                            return Row(
                              children: [
                                Expanded(child: searchField),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      for (final p in _allPermissions) {
                                        final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                        _selectedPermissionIds.add(pid);
                                      }
                                    });
                                  },
                                  child: const Text('Grant All', style: TextStyle(fontSize: 12)),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    foregroundColor: Colors.red.shade700,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _selectedPermissionIds.clear();
                                    });
                                  },
                                  child: const Text('Revoke All', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            );
                          },
                        ),
                      ),

                    // --- Permission Matrix List ---
                    Expanded(
                       child: isSuperAdmin
                           ? Center(
                               child: Padding(
                                 padding: const EdgeInsets.all(24.0),
                                 child: Card(
                                   elevation: 2,
                                   shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                   color: Colors.indigo.shade50,
                                   child: Padding(
                                     padding: const EdgeInsets.all(24.0),
                                     child: Column(
                                       mainAxisSize: MainAxisSize.min,
                                       children: [
                                         const Icon(Icons.verified_user, size: 48, color: Colors.indigo),
                                         const SizedBox(height: 16),
                                         const Text(
                                           'SuperAdmin Role Unrestricted',
                                           style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.indigo),
                                         ),
                                         const SizedBox(height: 8),
                                         Text(
                                           'SuperAdmin automatically possesses wildcard (*) permissions across all system modules and resources. Granular permission overrides are not applicable.',
                                           textAlign: TextAlign.center,
                                           style: TextStyle(color: Colors.indigo.shade800, fontSize: 13),
                                         ),
                                       ],
                                     ),
                                   ),
                                 ),
                               ),
                             )
                           : moduleMap.isEmpty
                               ? const Center(
                                   child: Text('No permissions found matching search filter.', style: TextStyle(color: Colors.grey)),
                                 )
                               : ListView(
                                   padding: const EdgeInsets.all(16),
                                   children: moduleMap.entries.map((entry) {
                                     final moduleName = entry.key;
                                     final perms = entry.value;

                                     return Card(
                                       margin: const EdgeInsets.only(bottom: 12),
                                       elevation: 1.5,
                                       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                       child: Padding(
                                         padding: const EdgeInsets.all(12),
                                         child: Column(
                                           crossAxisAlignment: CrossAxisAlignment.start,
                                           children: [
                                             Row(
                                               mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                               children: [
                                                 Expanded(
                                                   child: Row(
                                                     children: [
                                                       Icon(Icons.folder_special, size: 18, color: Theme.of(context).primaryColor),
                                                       const SizedBox(width: 8),
                                                       Expanded(
                                                         child: Text(
                                                           moduleName.toUpperCase(),
                                                           style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                                           overflow: TextOverflow.ellipsis,
                                                         ),
                                                       ),
                                                     ],
                                                   ),
                                                 ),
                                                 Row(
                                                   mainAxisSize: MainAxisSize.min,
                                                   children: [
                                                     TextButton(
                                                       onPressed: () {
                                                         setState(() {
                                                           for (final p in perms) {
                                                             final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                                             _selectedPermissionIds.add(pid);
                                                           }
                                                         });
                                                       },
                                                       child: const Text('All', style: TextStyle(fontSize: 12)),
                                                     ),
                                                     TextButton(
                                                       onPressed: () {
                                                         setState(() {
                                                           for (final p in perms) {
                                                             final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                                             _selectedPermissionIds.remove(pid);
                                                           }
                                                         });
                                                       },
                                                       child: const Text('None', style: TextStyle(fontSize: 12, color: Colors.grey)),
                                                     ),
                                                   ],
                                                 ),
                                               ],
                                             ),
                                             const Divider(height: 12),
                                             Wrap(
                                               spacing: 8,
                                               runSpacing: 6,
                                               children: perms.map((p) {
                                                 final pid = p['id'] is int ? p['id'] as int : int.parse(p['id'].toString());
                                                 final code = p['code']?.toString() ?? 'perm';
                                                 final desc = p['description']?.toString() ?? code;
                                                 final action = p['action']?.toString() ?? 'action';
                                                 final isChecked = _selectedPermissionIds.contains(pid);

                                                 return FilterChip(
                                                   label: Text(
                                                     '$action ($code)',
                                                     style: TextStyle(
                                                       fontSize: 12,
                                                       fontWeight: isChecked ? FontWeight.bold : FontWeight.normal,
                                                       color: isChecked ? Colors.teal.shade900 : Colors.blueGrey.shade800,
                                                     ),
                                                   ),
                                                   tooltip: desc,
                                                   selected: isChecked,
                                                   selectedColor: Colors.teal.shade100,
                                                   backgroundColor: Colors.grey.shade100,
                                                   checkmarkColor: Colors.teal.shade800,
                                                   onSelected: (selected) {
                                                     setState(() {
                                                       if (selected) {
                                                         _selectedPermissionIds.add(pid);
                                                       } else {
                                                         _selectedPermissionIds.remove(pid);
                                                       }
                                                     });
                                                   },
                                                 );
                                               }).toList(),
                                             ),
                                           ],
                                         ),
                                       ),
                                     );
                                   }).toList(),
                                 ),
                     ),

                    // --- Sticky Save Action Bar (Responsive) ---
                    if (!isSuperAdmin)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border(top: BorderSide(color: Colors.grey.shade200)),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.05),
                              blurRadius: 4,
                              offset: const Offset(0, -2),
                            ),
                          ],
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isNarrow = constraints.maxWidth < 440;
                            return Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    isNarrow
                                        ? '${_selectedPermissionIds.length} granted'
                                        : '${_selectedPermissionIds.length} permissions configured',
                                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700, fontWeight: FontWeight.w500),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.teal,
                                    foregroundColor: Colors.white,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isNarrow ? 12 : 20,
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: _isSaving ? null : _savePermissions,
                                  icon: _isSaving
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                        )
                                      : const Icon(Icons.save, size: 18),
                                  label: Text(
                                    _isSaving
                                        ? 'Saving...'
                                        : isNarrow
                                            ? 'Save'
                                            : 'Save Permissions',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                  ],
                ),
    );
  }
}
