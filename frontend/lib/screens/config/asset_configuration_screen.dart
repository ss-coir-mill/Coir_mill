import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';
import 'asset_category_create_screen.dart';

/// Unified Asset Configuration Screen
/// Under Settings & Config -> Asset Configuration.
/// Provides a unified, single-destination category management experience.
class AssetConfigurationScreen extends StatefulWidget {
  final int initialTabIndex; // Kept for backward compatibility
  const AssetConfigurationScreen({super.key, this.initialTabIndex = 0});

  @override
  State<AssetConfigurationScreen> createState() => _AssetConfigurationScreenState();
}

class _AssetConfigurationScreenState extends State<AssetConfigurationScreen> {
  final AssetConfigService _configService = AssetConfigService();
  bool _isLoading = true;
  int? _isDeletingId;
  String _statusFilter = 'active'; // 'active' or 'archived'
  List<Map<String, dynamic>> _assetTypes = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes(includeInactive: true);
    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _isLoading = false;
    });
  }

  Future<void> _handleDeleteCategory(Map<String, dynamic> type) async {
    if (_isDeletingId != null) return;
    final catId = type['id'] as int;
    final catName = type['name'] ?? 'Category';
    final isActive = type['is_active'] != false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red.shade700, size: 24),
            const SizedBox(width: 8),
            Expanded(child: Text(isActive ? 'Delete / Archive "$catName"?' : 'Permanently Delete "$catName"?')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to remove "$catName"?',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      '• Operational Safeguard:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.brown),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'If this category has registered assets, documents, field values, or operational history, '
                      'it will be safely archived (deactivated) to protect all statutory compliance records and version snapshots.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'If it has zero dependent records, it will be permanently deleted from the database.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Shared Central Field Library definitions are always protected and never deleted.',
                style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isDeletingId = catId);
    final res = await _configService.deleteAssetType(catId);
    if (!mounted) return;
    setState(() => _isDeletingId = null);

    if (res['success'] == true) {
      final action = res['action']?.toString().toLowerCase() ?? 'deleted';
      final isArchived = action == 'archived' || action == 'deactivated';
      final msg = res['message'] ?? (isArchived ? 'Category archived successfully.' : 'Category permanently deleted.');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isArchived ? Colors.orange.shade800 : Colors.green.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
      await _loadCategories();
    } else {
      final errMsg = res['error'] ?? 'Failed to delete category.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errMsg),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  Future<void> _handleReactivateCategory(Map<String, dynamic> type) async {
    if (_isDeletingId != null) return;
    final catId = type['id'] as int;
    final catName = type['name'] ?? 'Category';

    setState(() => _isDeletingId = catId);
    final res = await _configService.reactivateAssetType(catId);
    if (!mounted) return;
    setState(() => _isDeletingId = null);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Category "$catName" reactivated successfully.'),
          backgroundColor: Colors.green.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
      await _loadCategories();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['error'] ?? 'Failed to reactivate category.'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  Future<void> _showCategoryDetailsDialog(Map<String, dynamic> type) async {
    final typeId = type['id'] as int;

    showDialog(
      context: context,
      builder: (ctx) => FutureBuilder<Map<String, dynamic>?>(
        future: _configService.getCategoryFullConfig(typeId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const AlertDialog(
              content: SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              ),
            );
          }

          final fullConfig = snapshot.data;
          final cat = fullConfig?['category'] ?? type;
          final assetFields = (fullConfig?['asset_fields'] as List?) ?? [];
          final assetDocs = (fullConfig?['asset_document_requirements'] as List?) ?? [];
          final maintFields = (fullConfig?['maintenance_fields'] as List?) ?? [];
          final maintDocs = (fullConfig?['maintenance_document_requirements'] as List?) ?? [];
          final versions = (fullConfig?['versions'] as List?) ?? [];
          final isMaintEnabled = cat['is_maintenance_enabled'] == true || cat['is_maintenance_enabled'] == 1;

          return AlertDialog(
            title: Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.teal.shade50,
                  child: Icon(_getIconData(cat['icon']), color: Colors.teal.shade700),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(cat['name'] ?? 'Category', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(
                        'Code: ${cat['code'] ?? '-'} • Group: ${cat['category'] ?? 'General'} • Scope: ${cat['scope'] ?? 'organization'}',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.purple.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.purple.shade200),
                  ),
                  child: Text('V${cat['current_version'] ?? 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.purple.shade800)),
                ),
              ],
            ),
            content: SizedBox(
              width: 650,
              height: 520,
              child: DefaultTabController(
                length: 4,
                child: Column(
                  children: [
                    const TabBar(
                      isScrollable: true,
                      labelColor: Colors.teal,
                      unselectedLabelColor: Colors.black54,
                      indicatorColor: Colors.teal,
                      tabs: [
                        Tab(text: 'Asset Fields'),
                        Tab(text: 'Document Rules'),
                        Tab(text: 'Maintenance Config'),
                        Tab(text: 'Version History'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: TabBarView(
                        children: [
                          // 1. Asset Fields
                          assetFields.isEmpty
                              ? const Center(child: Text('No asset fields configured.'))
                              : ListView.builder(
                                  itemCount: assetFields.length,
                                  itemBuilder: (ctx, i) {
                                    final f = assetFields[i];
                                    return ListTile(
                                      dense: true,
                                      leading: CircleAvatar(
                                        radius: 14,
                                        backgroundColor: Colors.blue.shade50,
                                        child: Text('${i + 1}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                                      ),
                                      title: Text(f['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                      subtitle: Text('Code: ${f['field_code']} • Type: ${f['field_type']}${f['unit'] != null ? ' (${f['unit']})' : ''}'),
                                      trailing: f['is_required'] == true
                                          ? const Chip(label: Text('Required', style: TextStyle(fontSize: 9, color: Colors.red)), visualDensity: VisualDensity.compact)
                                          : null,
                                    );
                                  },
                                ),

                          // 2. Asset Document Rules
                          assetDocs.isEmpty
                              ? const Center(child: Text('No document rules configured.'))
                              : ListView.builder(
                                  itemCount: assetDocs.length,
                                  itemBuilder: (ctx, i) {
                                    final d = assetDocs[i];
                                    return ListTile(
                                      dense: true,
                                      leading: const Icon(Icons.description_outlined, color: Colors.blue, size: 20),
                                      title: Text(d['document_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                      subtitle: Text('Code: ${d['document_code']} • Expiry tracked: ${d['track_expiry'] == true ? 'Yes' : 'No'}'),
                                      trailing: d['is_required'] == true
                                          ? const Chip(label: Text('Mandatory', style: TextStyle(fontSize: 9, color: Colors.red)), visualDensity: VisualDensity.compact)
                                          : null,
                                    );
                                  },
                                ),

                          // 3. Maintenance Configuration
                          !isMaintEnabled
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.build_circle_outlined, size: 48, color: Colors.grey.shade400),
                                      const SizedBox(height: 12),
                                      const Text('Maintenance Configuration is disabled for this category.', style: TextStyle(color: Colors.grey)),
                                    ],
                                  ),
                                )
                              : ListView(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(6)),
                                      child: Row(
                                        children: [
                                          Icon(Icons.check_circle, size: 16, color: Colors.green.shade700),
                                          const SizedBox(width: 8),
                                          Text('Maintenance Enabled: ${maintFields.length} fields, ${maintDocs.length} document requirements',
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.green.shade900)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    const Text('Maintenance Fields:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    const SizedBox(height: 4),
                                    ...maintFields.map((mf) => ListTile(
                                          dense: true,
                                          visualDensity: VisualDensity.compact,
                                          leading: const Icon(Icons.handyman, size: 18, color: Colors.orange),
                                          title: Text(mf['field_name'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          subtitle: Text('Type: ${mf['field_type']}${mf['unit'] != null ? ' (${mf['unit']})' : ''}'),
                                          trailing: mf['is_required'] == true
                                              ? const Text('Required', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold))
                                              : null,
                                        )),
                                    const Divider(),
                                    const Text('Maintenance Document Requirements:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    const SizedBox(height: 4),
                                    ...maintDocs.map((md) => ListTile(
                                          dense: true,
                                          visualDensity: VisualDensity.compact,
                                          leading: const Icon(Icons.receipt_long, size: 18, color: Colors.teal),
                                          title: Text(md['document_name'] ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          subtitle: Text(md['description'] ?? 'Work order document'),
                                          trailing: md['is_required'] == true
                                              ? const Text('Mandatory', style: TextStyle(fontSize: 10, color: Colors.red, fontWeight: FontWeight.bold))
                                              : null,
                                        )),
                                  ],
                                ),

                          // 4. Version History
                          versions.isEmpty
                              ? const Center(child: Text('No version snapshots recorded.'))
                              : ListView.builder(
                                  itemCount: versions.length,
                                  itemBuilder: (ctx, i) {
                                    final v = versions[i];
                                    final isLatest = v['version_number'] == cat['current_version'];
                                    return Card(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      child: ListTile(
                                        leading: CircleAvatar(
                                          radius: 16,
                                          backgroundColor: isLatest ? Colors.green.shade50 : Colors.purple.shade50,
                                          child: Text('V${v['version_number']}',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: isLatest ? Colors.green.shade800 : Colors.purple.shade800)),
                                        ),
                                        title: Text('Version V${v['version_number']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                        subtitle: Text(v['change_summary'] ?? 'Version snapshot', style: const TextStyle(fontSize: 11)),
                                        trailing: IconButton(
                                          icon: const Icon(Icons.code, size: 18),
                                          tooltip: 'Inspect JSON Snapshot',
                                          onPressed: () {
                                            showDialog(
                                              context: context,
                                              builder: (snapCtx) => AlertDialog(
                                                title: Text('Snapshot V${v['version_number']} JSON'),
                                                content: SizedBox(
                                                  width: double.maxFinite,
                                                  child: SingleChildScrollView(
                                                    child: SelectableText(
                                                      v['schema_snapshot_json'] ?? '{}',
                                                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                                                    ),
                                                  ),
                                                ),
                                                actions: [
                                                  TextButton(onPressed: () => Navigator.pop(snapCtx), child: const Text('Close')),
                                                ],
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              FilledButton.icon(
                icon: const Icon(Icons.edit, size: 16),
                label: const Text('Edit Category'),
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => AssetCategoryCreateScreen(categoryToEdit: cat)),
                  ).then((_) => _loadCategories());
                },
              ),
            ],
          );
        },
      ),
    );
  }

  IconData _getIconData(String? icon) {
    switch (icon) {
      case 'precision_manufacturing':
        return Icons.precision_manufacturing;
      case 'directions_car':
      case 'local_shipping':
        return Icons.local_shipping;
      case 'bolt':
        return Icons.bolt;
      case 'computer':
      case 'devices':
        return Icons.computer;
      case 'agriculture':
        return Icons.agriculture;
      case 'warehouse':
      case 'apartment':
        return Icons.apartment;
      case 'construction':
      case 'handyman':
        return Icons.construction;
      default:
        return Icons.category;
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _assetTypes.where((t) => t['is_active'] != false).length;
    final archivedCount = _assetTypes.where((t) => t['is_active'] == false).length;

    final filteredCategories = _assetTypes.where((t) {
      final isActive = t['is_active'] != false;
      if (_statusFilter == 'active' && !isActive) return false;
      if (_statusFilter == 'archived' && isActive) return false;

      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (t['name'] ?? '').toString().toLowerCase();
      final code = (t['code'] ?? '').toString().toLowerCase();
      final cat = (t['category'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q) || cat.contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Asset Configuration'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Categories',
            onPressed: _loadCategories,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
                ).then((_) => _loadCategories());
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Create Category'),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Top Info & Search Header
                Container(
                  color: Colors.grey.shade50,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: 'Search categories by name, code, group...',
                                prefixIcon: const Icon(Icons.search),
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              ),
                              onChanged: (val) => setState(() => _searchQuery = val.trim()),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          ChoiceChip(
                            label: Text('Active Categories ($activeCount)'),
                            selected: _statusFilter == 'active',
                            selectedColor: Colors.teal.shade100,
                            labelStyle: TextStyle(
                              color: _statusFilter == 'active' ? Colors.teal.shade900 : Colors.black87,
                              fontWeight: _statusFilter == 'active' ? FontWeight.bold : FontWeight.normal,
                              fontSize: 12,
                            ),
                            onSelected: (val) {
                              if (val) setState(() => _statusFilter = 'active');
                            },
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: Text('Archived ($archivedCount)'),
                            selected: _statusFilter == 'archived',
                            selectedColor: Colors.amber.shade100,
                            labelStyle: TextStyle(
                              color: _statusFilter == 'archived' ? Colors.brown.shade900 : Colors.black87,
                              fontWeight: _statusFilter == 'archived' ? FontWeight.bold : FontWeight.normal,
                              fontSize: 12,
                            ),
                            onSelected: (val) {
                              if (val) setState(() => _statusFilter = 'archived');
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Category List
                Expanded(
                  child: filteredCategories.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircleAvatar(
                                  radius: 36,
                                  backgroundColor: Colors.teal.shade50,
                                  child: Icon(Icons.category_outlined, size: 40, color: Colors.teal.shade700),
                                ),
                                const SizedBox(height: 16),
                                const Text(
                                  'No Asset Categories Configured',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                                ),
                                const SizedBox(height: 8),
                                const Text(
                                  'Create organization-scoped asset categories with dynamic fields,\n'
                                  'statutory document requirements, and integrated maintenance workflows.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.grey),
                                ),
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
                                    ).then((_) => _loadCategories());
                                  },
                                  icon: const Icon(Icons.add),
                                  label: const Text('Create First Asset Category'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: filteredCategories.length,
                          itemBuilder: (context, index) {
                            final type = filteredCategories[index];
                            final isOrg = (type['scope'] ?? 'organization').toString().toLowerCase() == 'organization';
                            final currentV = type['current_version'] ?? 1;

                            return Card(
                              margin: const EdgeInsets.only(bottom: 12),
                              elevation: 1,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        CircleAvatar(
                                          backgroundColor: Colors.teal.shade50,
                                          child: Icon(_getIconData(type['icon']), color: Colors.teal.shade700),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                type['name'] ?? 'Category',
                                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Code: ${type['code'] ?? '-'} • Group: ${type['category'] ?? 'General'}',
                                                style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: isOrg ? Colors.indigo.shade50 : Colors.teal.shade50,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: isOrg ? Colors.indigo.shade200 : Colors.teal.shade200),
                                          ),
                                          child: Text(
                                            isOrg ? 'Organization Scope' : 'Company Custom',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: isOrg ? Colors.indigo.shade800 : Colors.teal.shade800,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: Colors.purple.shade50,
                                            borderRadius: BorderRadius.circular(6),
                                            border: Border.all(color: Colors.purple.shade300),
                                          ),
                                          child: Text(
                                            'V$currentV',
                                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.purple.shade900),
                                          ),
                                        ),
                                        if (type['is_active'] == false) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: Colors.amber.shade50,
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: Colors.amber.shade400),
                                            ),
                                            child: Text(
                                              'Archived',
                                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (type['description'] != null && (type['description'] as String).isNotEmpty) ...[
                                      const SizedBox(height: 10),
                                      Text(
                                        type['description'] as String,
                                        style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                                      ),
                                    ],
                                    const Divider(height: 20),

                                    // Action Buttons Single Line (Responsive)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            OutlinedButton.icon(
                                              style: OutlinedButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                minimumSize: Size.zero,
                                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(Icons.visibility_outlined, size: 14),
                                              label: const Text('View Details', style: TextStyle(fontSize: 11)),
                                              onPressed: () => _showCategoryDetailsDialog(type),
                                            ),
                                            const SizedBox(width: 6),
                                            if (type['is_active'] != false) ...[
                                              FilledButton.icon(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: Colors.teal.shade700,
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                ),
                                                icon: const Icon(Icons.edit_outlined, size: 14),
                                                label: const Text('Edit Category', style: TextStyle(fontSize: 11)),
                                                onPressed: () {
                                                  Navigator.push(
                                                    context,
                                                    MaterialPageRoute(builder: (_) => AssetCategoryCreateScreen(categoryToEdit: type)),
                                                  ).then((_) => _loadCategories());
                                                },
                                              ),
                                            ] else ...[
                                              FilledButton.icon(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor: Colors.teal.shade600,
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                ),
                                                icon: const Icon(Icons.restore, size: 14),
                                                label: const Text('Restore Category', style: TextStyle(fontSize: 11)),
                                                onPressed: _isDeletingId != null ? null : () => _handleReactivateCategory(type),
                                              ),
                                            ],
                                            const SizedBox(width: 4),
                                            if (_isDeletingId == type['id'])
                                              const Padding(
                                                padding: EdgeInsets.symmetric(horizontal: 8),
                                                child: SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red),
                                                ),
                                              )
                                            else
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                                tooltip: type['is_active'] != false ? 'Delete Category' : 'Permanently Delete Category',
                                                onPressed: _isDeletingId != null ? null : () => _handleDeleteCategory(type),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.teal.shade700,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('Add Category'),
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
          ).then((_) => _loadCategories());
        },
      ),
    );
  }
}
