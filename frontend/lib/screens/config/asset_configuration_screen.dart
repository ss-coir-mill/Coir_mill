import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';
import 'asset_category_create_screen.dart';

class AssetConfigurationScreen extends StatefulWidget {
  final int initialTabIndex;
  const AssetConfigurationScreen({super.key, this.initialTabIndex = 0});

  @override
  State<AssetConfigurationScreen> createState() => _AssetConfigurationScreenState();
}

class _AssetConfigurationScreenState extends State<AssetConfigurationScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AssetConfigService _configService = AssetConfigService();

  bool _isLoading = false;
  List<Map<String, dynamic>> _assetTypes = [];
  Map<String, dynamic>? _selectedType;

  List<Map<String, dynamic>> _sections = [];
  List<Map<String, dynamic>> _fields = [];
  List<Map<String, dynamic>> _docRequirements = [];

  // Lookup Library state
  List<Map<String, dynamic>> _lookupFields = [];
  bool _isLoadingLookup = false;
  String _selectedLookupCategory = 'All';
  String _lookupSearchQuery = '';

  @override
  void initState() {
    super.initState();
    final initialIdx = (widget.initialTabIndex >= 0 && widget.initialTabIndex < 5)
        ? widget.initialTabIndex
        : 0;
    _tabController = TabController(length: 5, vsync: this, initialIndex: initialIdx);
    _loadAssetTypes();
    _loadLookupLibrary();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  List<String> _parseOptions(dynamic raw) {
    if (raw == null) return [];
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return [];
    if (str.startsWith('[') && str.endsWith(']')) {
      try {
        final parsed = jsonDecode(str);
        if (parsed is List) {
          return parsed.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
        }
      } catch (_) {
        final inner = str.substring(1, str.length - 1);
        return inner
            .split(',')
            .map((e) => e.replaceAll('"', '').replaceAll("'", '').trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }
    return str
        .split(RegExp(r'[,;\n]'))
        .map((e) => e.replaceAll('"', '').replaceAll("'", '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _loadAssetTypes() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes(includeInactive: true);
    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _isLoading = false;
      if (_assetTypes.isNotEmpty) {
        if (_selectedType == null || !_assetTypes.any((t) => t['id'] == _selectedType!['id'])) {
          _selectedType = _assetTypes.first;
        } else {
          _selectedType = _assetTypes.firstWhere((t) => t['id'] == _selectedType!['id']);
        }
        _loadSectionsAndFields();
      } else {
        _selectedType = null;
        _sections = [];
        _fields = [];
      }
    });
  }

  Future<void> _loadSectionsAndFields() async {
    if (_selectedType == null) return;
    final typeId = _selectedType!['id'] as int;
    final sections = await _configService.getSections(typeId, includeInactive: true);
    final fields = await _configService.getFields(typeId, includeInactive: true);
    final docReqs = await _configService.getDocumentRequirements(typeId, includeInactive: true);
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _fields = fields;
      _docRequirements = docReqs;
    });
  }

  Future<void> _loadLookupLibrary() async {
    setState(() => _isLoadingLookup = true);
    final categoryFilter = _selectedLookupCategory == 'All' ? null : _selectedLookupCategory;
    final res = await _configService.getLookupLibrary(
      category: categoryFilter,
      search: _lookupSearchQuery.isNotEmpty ? _lookupSearchQuery : null,
    );
    if (!mounted) return;
    setState(() {
      _lookupFields = res;
      _isLoadingLookup = false;
    });
  }

  Future<void> _handleSeedTemplates({bool force = false}) async {
    setState(() => _isLoading = true);
    final res = await _configService.seedTemplates(forceReseed: force);
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (res != null && res['status'] == 'success') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message'] ?? 'Templates seeded successfully!'),
          backgroundColor: Colors.green,
        ),
      );
      _loadAssetTypes();
      _loadLookupLibrary();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to seed templates. Check permissions.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _handleRestoreDefaults() async {
    if (_selectedType == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Restore Defaults for ${_selectedType!['name']}?'),
        content: const Text(
          'This will re-synchronize standard industry sections and fields for this category. Existing custom fields and historical values will remain completely safe.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore Defaults')),
        ],
      ),
    );

    if (confirmed == true) {
      setState(() => _isLoading = true);
      final res = await _configService.restoreTypeDefaults(_selectedType!['id']);
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (res != null && res['status'] == 'success') {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['message'] ?? 'Defaults restored!'), backgroundColor: Colors.green),
        );
        _loadSectionsAndFields();
      }
    }
  }

  // ── Field Operations ───────────────────────────────────────────────────────
  Future<void> _toggleFieldVisibility(Map<String, dynamic> f) async {
    final res = await _configService.toggleFieldVisibility(f['id']);
    if (res != null) {
      _loadSectionsAndFields();
    }
  }

  Future<void> _moveField(Map<String, dynamic> f, bool up) async {
    final int currentSort = f['sort_order'] ?? 0;
    final int targetSort = up ? (currentSort - 1) : (currentSort + 1);

    await _configService.reorderFields([
      {'field_id': f['id'], 'sort_order': targetSort, 'section_id': f['section_id']}
    ]);
    _loadSectionsAndFields();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Universal Asset Field Configuration & Builder'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: () {
              _loadAssetTypes();
              _loadLookupLibrary();
            },
          ),
          IconButton(
            icon: const Icon(Icons.auto_fix_high),
            tooltip: 'Seed All 12 Industry Templates',
            onPressed: () => _showSeedConfirmDialog(),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.category), text: 'Asset Categories (12)'),
            Tab(icon: Icon(Icons.tune), text: 'Form Builder & Fields'),
            Tab(icon: Icon(Icons.description), text: 'Document Rules'),
            Tab(icon: Icon(Icons.library_books), text: 'Field Lookup Library'),
            Tab(icon: Icon(Icons.inventory_2), text: 'Templates Overview'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildAssetTypesTab(),
                _buildFormBuilderTab(),
                _buildDocumentRequirementsTab(),
                _buildLookupLibraryTab(),
                _buildTemplatesOverviewTab(),
              ],
            ),
    );
  }

  Future<void> _openUnifiedCategoryCreate() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AssetCategoryCreateScreen()),
    );
    if (created == true) {
      _loadAssetTypes();
    }
  }

  // ── TAB 1: Asset Types & Categories ────────────────────────────────────────
  Widget _buildAssetTypesTab() {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openUnifiedCategoryCreate(),
        icon: const Icon(Icons.add),
        label: const Text('Add Asset Category'),
      ),
      body: _assetTypes.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.category_outlined, size: 64, color: Colors.grey),
                  const SizedBox(height: 16),
                  const Text('No asset categories configured yet.', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => _handleSeedTemplates(),
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('Seed All 12 Industry Templates'),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _assetTypes.length,
              itemBuilder: (context, index) {
                final type = _assetTypes[index];
                final isSelected = _selectedType != null && _selectedType!['id'] == type['id'];
                final isActive = type['is_active'] == true;

                return Card(
                  elevation: isSelected ? 3 : 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: isSelected
                        ? BorderSide(color: Theme.of(context).primaryColor, width: 2)
                        : BorderSide.none,
                  ),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      setState(() => _selectedType = type);
                      _loadSectionsAndFields();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isCompact = constraints.maxWidth < 680;

                          final headerInfo = Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                backgroundColor: isActive ? Colors.blue.shade100 : Colors.grey.shade200,
                                child: Icon(_getIconData(type['icon']), color: isActive ? Colors.blue.shade800 : Colors.grey),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          type['name'] ?? '',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                        ),
                                        Chip(
                                          label: Text(type['code'] ?? '', style: const TextStyle(fontSize: 10)),
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        Chip(
                                          label: Text(
                                            type['scope'] == 'organization'
                                                ? 'Org Standard'
                                                : (type['scope'] == 'company' ? 'Company Custom' : 'System Template'),
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: type['scope'] == 'organization'
                                                  ? Colors.blue.shade900
                                                  : (type['scope'] == 'company' ? Colors.teal.shade900 : Colors.indigo),
                                            ),
                                          ),
                                          backgroundColor: type['scope'] == 'organization'
                                              ? Colors.blue.shade50
                                              : (type['scope'] == 'company' ? Colors.teal.shade50 : Colors.indigo.shade50),
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        Chip(
                                          label: Text('V${type['current_version'] ?? 1}', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.purple)),
                                          backgroundColor: Colors.purple.shade50,
                                          padding: EdgeInsets.zero,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${type['category']} • ${type['description'] ?? 'No description'}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );

                          final actions = Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.end,
                            children: [
                              FilledButton.tonalIcon(
                                icon: const Icon(Icons.build, size: 16),
                                label: const Text('Form Builder'),
                                onPressed: () {
                                  setState(() => _selectedType = type);
                                  _loadSectionsAndFields();
                                  _tabController.animateTo(1);
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: 'Edit Category',
                                onPressed: () => _showAddEditTypeDialog(type: type),
                              ),
                            ],
                          );

                          if (isCompact) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                headerInfo,
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: actions,
                                ),
                              ],
                            );
                          }

                          return Row(
                            children: [
                              Expanded(child: headerInfo),
                              const SizedBox(width: 12),
                              actions,
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  // ── TAB 2: Dynamic Asset Form Builder ──────────────────────────────────────
  Widget _buildFormBuilderTab() {
    if (_selectedType == null) {
      return const Center(child: Text('Select an Asset Category from Tab 1 to configure fields.'));
    }

    return Scaffold(
      body: Column(
        children: [
          _buildCategoryHeaderBar(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Quick actions toolbar
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _showAddFromLookupDialog(),
                      icon: const Icon(Icons.library_add),
                      label: const Text('Add Field from Library'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showAddEditFieldDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text('Create Custom Field'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showAddEditSectionDialog(),
                      icon: const Icon(Icons.view_agenda),
                      label: const Text('Add Section'),
                    ),
                    TextButton.icon(
                      onPressed: () => _handleRestoreDefaults(),
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore Defaults'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Group fields by sections
                if (_sections.isEmpty && _fields.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(40),
                      child: Column(
                        children: [
                          const Icon(Icons.dynamic_form_outlined, size: 56, color: Colors.grey),
                          const SizedBox(height: 16),
                          Text('No fields configured yet for ${_selectedType!['name']}.'),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () => _handleRestoreDefaults(),
                            icon: const Icon(Icons.auto_fix_high),
                            label: const Text('Apply Predefined Category Fields'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  ..._sections.map((sec) {
                    final secFields = _fields.where((f) => f['section_id'] == sec['id']).toList()
                      ..sort((a, b) => (a['sort_order'] ?? 0).compareTo(b['sort_order'] ?? 0));

                    return _buildSectionBuilderCard(sec, secFields);
                  }),

                  // Unsectioned fields
                  if (_fields.any((f) => f['section_id'] == null)) ...[
                    _buildSectionBuilderCard(
                      {'name': 'Additional / Unsectioned Specifications', 'section_code': 'UNSECTIONED'},
                      _fields.where((f) => f['section_id'] == null).toList(),
                      isUnsectioned: true,
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryHeaderBar() {
    final activeCount = _fields.where((f) => f['is_active'] == true).length;
    final totalCount = _fields.length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.blue.shade50,
        border: Border(bottom: BorderSide(color: Colors.blue.shade100)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 640;

          final categoryInfo = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                backgroundColor: Colors.blue.shade100,
                child: Icon(_getIconData(_selectedType!['icon']), color: Colors.blue.shade900),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _selectedType!['name'] ?? '',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        Chip(
                          label: Text(_selectedType!['code'] ?? '', style: const TextStyle(fontSize: 10)),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Form layout: ${_sections.length} sections • $activeCount visible fields ($totalCount configured)',
                      style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          );

          final dropdown = DropdownButton<Map<String, dynamic>>(
            value: _selectedType,
            underline: const SizedBox(),
            isDense: true,
            items: _assetTypes.map((t) {
              return DropdownMenuItem(value: t, child: Text(t['name'] ?? ''));
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                setState(() => _selectedType = val);
                _loadSectionsAndFields();
              }
            },
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                categoryInfo,
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text('Category: ', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                    Expanded(child: dropdown),
                  ],
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: categoryInfo),
              const SizedBox(width: 16),
              dropdown,
            ],
          );
        },
      ),
    );
  }

  Widget _buildSectionBuilderCard(Map<String, dynamic> sec, List<Map<String, dynamic>> secFields,
      {bool isUnsectioned = false}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 460;
                final titleWidget = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(isUnsectioned ? Icons.dashboard_customize : Icons.view_agenda,
                        color: Colors.blue.shade700, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        sec['name'] ?? '',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Chip(
                      label: Text('${secFields.length} fields', style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                    ),
                  ],
                );

                if (isUnsectioned) {
                  return titleWidget;
                }

                final sectionActions = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      tooltip: 'Edit Section',
                      onPressed: () => _showAddEditSectionDialog(section: sec),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                      tooltip: 'Delete Section',
                      onPressed: () => _confirmDeleteSection(sec),
                    ),
                  ],
                );

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleWidget,
                      const SizedBox(height: 4),
                      Align(alignment: Alignment.centerRight, child: sectionActions),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleWidget),
                    sectionActions,
                  ],
                );
              },
            ),
            const Divider(height: 16),

            if (secFields.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('No fields in this section.', style: TextStyle(color: Colors.grey.shade600, fontSize: 13)),
              )
            else
              ...secFields.map((f) => _buildFieldRow(f)),
          ],
        ),
      ),
    );
  }

  Widget _buildFieldRow(Map<String, dynamic> f) {
    final bool isRequired = f['is_required'] == true;
    final bool isActive = f['is_active'] == true;
    final String? unit = f['unit']?.toString();
    final String fieldType = f['field_type'] ?? 'text';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isActive ? Colors.white : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isActive ? Colors.grey.shade300 : Colors.grey.shade200),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 680;

          final fieldDetails = Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Up / Down order buttons
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: () => _moveField(f, true),
                    child: const Icon(Icons.arrow_drop_up, size: 18),
                  ),
                  InkWell(
                    onTap: () => _moveField(f, false),
                    child: const Icon(Icons.arrow_drop_down, size: 18),
                  ),
                ],
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                radius: 14,
                backgroundColor: _getFieldColor(fieldType).withValues(alpha: 0.15),
                child: Icon(_getFieldIcon(fieldType), size: 16, color: _getFieldColor(fieldType)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          f['field_name'] ?? '',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: isActive ? Colors.black87 : Colors.grey.shade600,
                            decoration: isActive ? null : TextDecoration.lineThrough,
                          ),
                        ),
                        if (isRequired)
                          const Text('*', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                        if (unit != null && unit.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.blueGrey.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.blueGrey.shade200),
                            ),
                            child: Text(unit, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600)),
                          ),
                      ],
                    ),
                    Text(
                      'Key: ${f['field_code']} • Type: $fieldType${f['help_text'] != null ? " • ${f['help_text']}" : ""}',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Builder(builder: (context) {
                      final formFieldOptions = _parseOptions(f['options_json'] ?? f['options']);
                      if (formFieldOptions.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text('Values: ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                            ...formFieldOptions.take(5).map((opt) => Container(
                              constraints: const BoxConstraints(maxWidth: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: Colors.blue.shade200),
                              ),
                              child: Text(
                                opt,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 9.5, color: Colors.blue.shade900),
                              ),
                            )),
                            if (formFieldOptions.length > 5)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade100,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text('+${formFieldOptions.length - 5} more', style: TextStyle(fontSize: 9.5, color: Colors.grey.shade700, fontStyle: FontStyle.italic)),
                              ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.end,
            children: [
              Text(
                isActive ? 'Visible' : 'Hidden',
                style: TextStyle(fontSize: 11, color: isActive ? Colors.green.shade700 : Colors.grey),
              ),
              Switch(
                value: isActive,
                onChanged: (val) => _toggleFieldVisibility(f),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: 'Edit Field Properties',
                onPressed: () => _showAddEditFieldDialog(field: f),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                tooltip: 'Remove from Form (Deactivate)',
                onPressed: () => _confirmDeactivateField(f),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                fieldDetails,
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: actions,
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: fieldDetails),
              const SizedBox(width: 8),
              actions,
            ],
          );
        },
      ),
    );
  }

  // ── TAB: Document Requirements & Compliance ─────────────────────────────
  Widget _buildDocumentRequirementsTab() {
    if (_selectedType == null) {
      return const Center(child: Text('Select an Asset Category to configure document rules.'));
    }

    final type = _selectedType!;
    final typeName = type['name'] ?? '';
    final curVer = type['current_version'] ?? 1;

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddEditDocRequirementDialog(),
        icon: const Icon(Icons.add),
        label: const Text('Add Document Rule'),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.indigo.shade50,
              border: Border(bottom: BorderSide(color: Colors.indigo.shade100)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.indigo.shade100,
                  child: Icon(Icons.description, color: Colors.indigo.shade900),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          Text(
                            typeName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          Chip(
                            label: Text('Version V$curVer', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo)),
                            backgroundColor: Colors.indigo.shade100,
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Statutory document specifications & multi-stage expiry monitoring (${_docRequirements.length} rules)',
                        style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _showPublishVersionDialog(),
                  icon: const Icon(Icons.publish, size: 16),
                  label: Text('Publish V${curVer + 1}'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _docRequirements.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.file_copy_outlined, size: 56, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text(
                          'No document requirements configured for $typeName.',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Configure required statutory documents (e.g. RC, FC, Insurance Policy, Pollution Certificate).',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () => _showAddEditDocRequirementDialog(),
                          icon: const Icon(Icons.add),
                          label: const Text('Add Document Rule'),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _docRequirements.length,
                    itemBuilder: (context, index) {
                      final req = _docRequirements[index];
                      final isRequired = req['is_required'] == true;
                      final allowMultiple = req['allow_multiple'] == true;
                      final trackExpiry = req['track_expiry'] == true;
                      final isOrg = req['scope'] == 'organization';

                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 18,
                                    backgroundColor: isRequired ? Colors.red.shade100 : Colors.blue.shade100,
                                    child: Icon(
                                      trackExpiry ? Icons.security_update_good : Icons.description,
                                      size: 20,
                                      color: isRequired ? Colors.red.shade900 : Colors.blue.shade900,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          req['document_name'] ?? '',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                        ),
                                        Text(
                                          'Code: ${req['document_code']} ${req['description'] != null ? '• ${req['description']}' : ''}',
                                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.edit, size: 18),
                                    onPressed: () => _showAddEditDocRequirementDialog(req: req),
                                    tooltip: 'Edit Rule',
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                    onPressed: () => _confirmDeleteDocRequirement(req),
                                    tooltip: 'Delete Rule',
                                  ),
                                ],
                              ),
                              const Divider(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  Chip(
                                    label: Text(
                                      isOrg ? 'Org Standard' : 'Company Custom',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: isOrg ? Colors.blue.shade900 : Colors.teal.shade900,
                                      ),
                                    ),
                                    backgroundColor: isOrg ? Colors.blue.shade50 : Colors.teal.shade50,
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                  Chip(
                                    label: Text(
                                      isRequired ? 'Mandatory Requirement' : 'Optional Upload',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: isRequired ? Colors.red.shade900 : Colors.grey.shade800,
                                      ),
                                    ),
                                    backgroundColor: isRequired ? Colors.red.shade50 : Colors.grey.shade100,
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                  Chip(
                                    label: Text(
                                      allowMultiple ? 'Multi-File Uploads Allowed' : 'Single Document (Versioning)',
                                      style: const TextStyle(fontSize: 10, color: Colors.indigo),
                                    ),
                                    backgroundColor: Colors.indigo.shade50,
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                  if (trackExpiry)
                                    Chip(
                                      avatar: const Icon(Icons.notifications_active, size: 14, color: Colors.orange),
                                      label: Text(
                                        'Expiry Alerts: Critical <= ${req['lead_days_critical']}d, Warning <= ${req['lead_days_warning']}d, Upcoming <= ${req['lead_days_upcoming']}d',
                                        style: const TextStyle(fontSize: 10, color: Colors.orange),
                                      ),
                                      backgroundColor: Colors.orange.shade50,
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                    ),
                                ],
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
    );
  }

  void _showAddEditDocRequirementDialog({Map<String, dynamic>? req}) {
    final isEdit = req != null;
    final nameCtrl = TextEditingController(text: req?['document_name'] ?? '');
    final codeCtrl = TextEditingController(text: req?['document_code'] ?? '');
    final descCtrl = TextEditingController(text: req?['description'] ?? '');
    bool isRequired = req?['is_required'] ?? false;
    bool allowMultiple = req?['allow_multiple'] ?? false;
    bool trackExpiry = req?['track_expiry'] ?? true;
    int leadCritical = req?['lead_days_critical'] ?? 7;
    int leadWarning = req?['lead_days_warning'] ?? 30;
    int leadUpcoming = req?['lead_days_upcoming'] ?? 60;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Document Rule' : 'Add Document Rule'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Document Name * (e.g. Registration Certificate (RC))'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Document Code * (e.g. VEH_RC)'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Description / Instructions'),
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  title: const Text('Mandatory Document'),
                  subtitle: const Text('Asset registration warns if this document is missing'),
                  value: isRequired,
                  onChanged: (val) => setDialogState(() => isRequired = val),
                  contentPadding: EdgeInsets.zero,
                ),
                SwitchListTile(
                  title: const Text('Allow Multiple Files'),
                  subtitle: const Text('Off = Replaces older versions automatically'),
                  value: allowMultiple,
                  onChanged: (val) => setDialogState(() => allowMultiple = val),
                  contentPadding: EdgeInsets.zero,
                ),
                SwitchListTile(
                  title: const Text('Track Expiry Date'),
                  subtitle: const Text('Enables automated renewal warning alerts'),
                  value: trackExpiry,
                  onChanged: (val) => setDialogState(() => trackExpiry = val),
                  contentPadding: EdgeInsets.zero,
                ),
                if (trackExpiry) ...[
                  const SizedBox(height: 8),
                  const Text('Expiry Lead Times (Days Ahead):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: leadCritical.toString(),
                          decoration: const InputDecoration(labelText: 'Critical (d)', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                          onChanged: (v) => leadCritical = int.tryParse(v) ?? 7,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          initialValue: leadWarning.toString(),
                          decoration: const InputDecoration(labelText: 'Warning (d)', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                          onChanged: (v) => leadWarning = int.tryParse(v) ?? 30,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          initialValue: leadUpcoming.toString(),
                          decoration: const InputDecoration(labelText: 'Upcoming (d)', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                          onChanged: (v) => leadUpcoming = int.tryParse(v) ?? 60,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                if (_selectedType == null) return;
                final typeId = _selectedType!['id'] as int;

                if (isEdit) {
                  await _configService.updateDocumentRequirement(req['id'], {
                    'document_name': nameCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'is_required': isRequired,
                    'allow_multiple': allowMultiple,
                    'track_expiry': trackExpiry,
                    'lead_days_critical': leadCritical,
                    'lead_days_warning': leadWarning,
                    'lead_days_upcoming': leadUpcoming,
                  });
                } else {
                  await _configService.createDocumentRequirement(typeId, {
                    'document_name': nameCtrl.text.trim(),
                    'document_code': codeCtrl.text.trim().toUpperCase(),
                    'description': descCtrl.text.trim(),
                    'is_required': isRequired,
                    'allow_multiple': allowMultiple,
                    'track_expiry': trackExpiry,
                    'lead_days_critical': leadCritical,
                    'lead_days_warning': leadWarning,
                    'lead_days_upcoming': leadUpcoming,
                  });
                }
                _loadSectionsAndFields();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Rule'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteDocRequirement(Map<String, dynamic> req) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Document Rule?'),
        content: Text('Are you sure you want to remove rule "${req['document_name']}"? Existing document instances are safely preserved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await _configService.deleteDocumentRequirement(req['id']);
              _loadSectionsAndFields();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _showPublishVersionDialog() {
    if (_selectedType == null) return;
    final typeId = _selectedType!['id'] as int;
    final curVer = _selectedType!['current_version'] ?? 1;
    final nextVer = curVer + 1;
    final summaryCtrl = TextEditingController(text: 'Updated category specifications and statutory document rules');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Publish Version V$nextVer Snapshot'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Publishing creates an immutable snapshot of all sections, fields, and document requirements for "${_selectedType!['name']}". Assets created from now on will bind to Version $nextVer, while historical assets retain their original versions.',
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: summaryCtrl,
              decoration: const InputDecoration(
                labelText: 'Change Summary *',
                hintText: 'e.g. Added GPS tracking section and PUC document rule',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              final res = await _configService.publishCategoryVersion(typeId, changeSummary: summaryCtrl.text.trim());
              if (res != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Successfully published Version V$nextVer snapshot!'),
                    backgroundColor: Colors.green,
                  ),
                );
                await _loadAssetTypes();
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Failed to publish version. Check permissions.'),
                    backgroundColor: Colors.red,
                  ),
                );
              }
            },
            icon: const Icon(Icons.publish),
            label: Text('Publish V$nextVer'),
          ),
        ],
      ),
    );
  }

  // ── TAB 3: Central Lookup Field Library ────────────────────────────────────
  Widget _buildLookupLibraryTab() {
    return Column(
      children: [
        // Filter bar
        Padding(
          padding: const EdgeInsets.all(16),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 600;
              final searchField = TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search fields by name, code, description...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (val) {
                  _lookupSearchQuery = val.trim();
                  _loadLookupLibrary();
                },
              );

              final categoryFilter = DropdownButtonFormField<String>(
                value: _selectedLookupCategory,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category Filter', border: OutlineInputBorder(), isDense: true),
                items: const [
                  DropdownMenuItem(value: 'All', child: Text('All Categories')),
                  DropdownMenuItem(value: 'Common Asset Fields', child: Text('Common Universal Fields')),
                  DropdownMenuItem(value: 'Electronics, IT & Surveillance', child: Text('Electronics & IT')),
                  DropdownMenuItem(value: 'Pipelines, Pumps & Utility Networks', child: Text('Pipelines & Pumps')),
                  DropdownMenuItem(value: 'Logistics & Transport Vehicles', child: Text('Logistics Vehicles')),
                  DropdownMenuItem(value: 'Factory & Manufacturing Machinery', child: Text('Manufacturing Machinery')),
                  DropdownMenuItem(value: 'Real Estate, Land & Facilities', child: Text('Real Estate & Land')),
                  DropdownMenuItem(value: 'Agriculture & Coconut Plantation', child: Text('Agriculture & Coconut')),
                  DropdownMenuItem(value: 'Electrical & Power Equipment', child: Text('Electrical & Power')),
                  DropdownMenuItem(value: 'Furniture, Tools & Yard Equipment', child: Text('Furniture & Tools')),
                  DropdownMenuItem(value: 'Safety, Fire & Security Equipment', child: Text('Safety & Fire')),
                  DropdownMenuItem(value: 'Material Handling & Storage Equipment', child: Text('Material Handling')),
                  DropdownMenuItem(value: 'Laboratory & Quality Control Equipment', child: Text('Laboratory & QC')),
                  DropdownMenuItem(value: 'Water, Waste & Environmental Equipment', child: Text('Environmental & Waste')),
                ],
                onChanged: (val) {
                  setState(() => _selectedLookupCategory = val ?? 'All');
                  _loadLookupLibrary();
                },
              );

              if (isCompact) {
                return Column(
                  children: [
                    searchField,
                    const SizedBox(height: 10),
                    categoryFilter,
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(flex: 2, child: searchField),
                  const SizedBox(width: 12),
                  Expanded(flex: 1, child: categoryFilter),
                ],
              );
            },
          ),
        ),

        // Library list
        Expanded(
          child: _isLoadingLookup
              ? const Center(child: CircularProgressIndicator())
              : _lookupFields.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.library_books_outlined, size: 56, color: Colors.grey),
                          const SizedBox(height: 12),
                          const Text('No lookup fields match your search filter.'),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: () {
                              setState(() {
                                _selectedLookupCategory = 'All';
                                _lookupSearchQuery = '';
                              });
                              _loadLookupLibrary();
                            },
                            icon: const Icon(Icons.refresh),
                            label: const Text('Reset Filters'),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _lookupFields.length,
                      itemBuilder: (context, index) {
                        final item = _lookupFields[index];
                        final String category = item['category'] ?? '';
                        final String? unit = item['unit']?.toString();
                        final String dataType = item['data_type'] ?? 'short_text';

                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final isCompact = constraints.maxWidth < 680;

                                final itemInfo = Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: Colors.blue.shade50,
                                      child: Icon(_getFieldIcon(dataType), color: Colors.blue.shade800),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              Text(item['display_label'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                                              Chip(
                                                label: Text(item['field_code'] ?? '', style: const TextStyle(fontSize: 10)),
                                                padding: EdgeInsets.zero,
                                                visualDensity: VisualDensity.compact,
                                              ),
                                              if (unit != null && unit.isNotEmpty)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: Colors.teal.shade50,
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(unit, style: TextStyle(fontSize: 10, color: Colors.teal.shade800, fontWeight: FontWeight.bold)),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '$category • Type: $dataType${item['description'] != null ? " • ${item['description']}" : ""}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
                                          ),
                                          Builder(builder: (context) {
                                            final lookupOptions = _parseOptions(item['options_json'] ?? item['options']);
                                            if (lookupOptions.isEmpty) return const SizedBox.shrink();
                                            return Padding(
                                              padding: const EdgeInsets.only(top: 6),
                                              child: Wrap(
                                                spacing: 4,
                                                runSpacing: 4,
                                                crossAxisAlignment: WrapCrossAlignment.center,
                                                children: [
                                                  const Text('Default Values: ', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                                                  ...lookupOptions.take(6).map((opt) => Container(
                                                    constraints: const BoxConstraints(maxWidth: 150),
                                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                    decoration: BoxDecoration(
                                                      color: Colors.blue.shade50,
                                                      borderRadius: BorderRadius.circular(4),
                                                      border: Border.all(color: Colors.blue.shade200),
                                                    ),
                                                    child: Text(
                                                      opt,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: TextStyle(fontSize: 9.5, color: Colors.blue.shade900),
                                                    ),
                                                  )),
                                                  if (lookupOptions.length > 6)
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                                      decoration: BoxDecoration(
                                                        color: Colors.grey.shade100,
                                                        borderRadius: BorderRadius.circular(4),
                                                      ),
                                                      child: Text('+${lookupOptions.length - 6} more', style: TextStyle(fontSize: 9.5, color: Colors.grey.shade700, fontStyle: FontStyle.italic)),
                                                    ),
                                                ],
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ],
                                );

                                final addButton = FilledButton.tonalIcon(
                                  icon: const Icon(Icons.add, size: 16),
                                  label: const Text('Add to Form'),
                                  onPressed: () => _addLookupFieldToSelectedType(item),
                                );

                                if (isCompact) {
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      itemInfo,
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: addButton,
                                      ),
                                    ],
                                  );
                                }

                                return Row(
                                  children: [
                                    Expanded(child: itemInfo),
                                    const SizedBox(width: 12),
                                    addButton,
                                  ],
                                );
                              },
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  // ── TAB 4: Templates Overview ──────────────────────────────────────────────
  Widget _buildTemplatesOverviewTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.blue.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 620;

                final info = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline, color: Colors.blue, size: 30),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Predefined industry templates configure all 12 asset categories with complete layout sections, statutory compliance attributes, and technical specifications for SS Coir Mill.',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                );

                final seedBtn = FilledButton.icon(
                  onPressed: () => _showSeedConfirmDialog(),
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Seed All 12 Templates'),
                );

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      info,
                      const SizedBox(height: 12),
                      SizedBox(width: double.infinity, child: seedBtn),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: info),
                    const SizedBox(width: 16),
                    seedBtn,
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildTemplatePreviewCard('1. Electronics, IT & Surveillance', 'ELECTRONIC', 'Weighbridge indicators, CCTV surveillance, biometric terminals, inverters/UPS, and workstations.', Icons.computer, Colors.indigo, ['Device Identity & Hardware', 'Network & Power Parameters', 'Warranty, License & AMC']),
        _buildTemplatePreviewCard('2. Pipelines, Pumps & Utility Networks', 'PIPELINE', 'Deep borewell lines, raw water supply, slurry/washing pipes, ETP discharge, and compressed air networks.', Icons.plumbing, Colors.cyan.shade700, ['Pipeline Profile & Sizing', 'Pumping Equipment & Head Specs', 'Route Layout & Pressure Testing']),
        _buildTemplatePreviewCard('3. Logistics & Transport Vehicles', 'VEHICLE', 'Commercial trucks, lorries, tractors, trailers, pickups, forklifts, and delivery vehicles.', Icons.local_shipping, Colors.orange, ['General & Registration', 'Operational & Assignment', 'Statutory Compliance (FC, Insurance, PUC)']),
        _buildTemplatePreviewCard('4. Factory & Manufacturing Machinery', 'MACHINERY', 'De-fibering units, hydraulic bale presses, decorticators, screening tumblers, and block machines.', Icons.precision_manufacturing, Colors.teal, ['Machine Identity & Profile', 'Drive & Electrical Specs (HP, Phase)', 'Location & Maintenance Limits']),
        _buildTemplatePreviewCard('5. Real Estate, Land & Facilities', 'REAL_ESTATE', 'Industrial land parcels, concrete drying yards, production sheds, godowns, warehouses, and compound fencing.', Icons.apartment, Colors.deepPurple, ['Property Classification & Title', 'Structural & Civil Engineering', 'Statutory Compliance (DTCP, Fire NOC, PCB)']),
        _buildTemplatePreviewCard('6. Agriculture & Coconut Plantation', 'AGRICULTURE', 'Coconut palm groves, agricultural farmland, compost yards, seedling nurseries, and drip irrigation.', Icons.agriculture, Colors.green.shade700, ['Plantation & Farm Profile', 'Plantation Health, Water & Yield', 'Agronomic Practices & Soil Testing']),
        _buildTemplatePreviewCard('7. Electrical & Power Equipment', 'ELECTRICAL', 'Transformers, diesel generators (DG sets), power factor capacitor panels, and switchgear.', Icons.bolt, Colors.amber.shade800, ['Power Equipment Details (KVA, Voltage)', 'Operational & Efficiency Metrics', 'Statutory & Safety Checks (CEIG, Earth Pit)']),
        _buildTemplatePreviewCard('8. Furniture, Tools & Yard Equipment', 'FURNITURE_FIXTURES', '50-100 Ton electronic weighbridge platform, workshop lathe machines, welding stations, and heavy tools.', Icons.handyman, Colors.brown, ['Equipment / Fixture Details', 'Location & Calibration Compliance']),
        _buildTemplatePreviewCard('9. Safety, Fire & Security Equipment', 'SAFETY', 'Fire extinguishers, fire hydrant network, smoke detectors, alarms, and security gates.', Icons.security, Colors.red.shade700, ['Safety Device Identification', 'Compliance & Maintenance Schedule']),
        _buildTemplatePreviewCard('10. Material Handling & Storage Equipment', 'MATERIAL_HANDLING', 'Forklifts, pallet trucks, stackers, overhead hoists, conveyors, storage bins, and silos.', Icons.conveyor_belt, Colors.blueGrey, ['Handling Equipment Profile (SWL, Lift Height)', 'Safety & Load Testing']),
        _buildTemplatePreviewCard('11. Laboratory & Quality Control Equipment', 'LAB_QC', 'Moisture meters, precision digital balances, pH & conductivity meters, and testing ovens.', Icons.science, Colors.purple, ['Instrument Identity & Specs (Moisture Range)', 'Calibration & Traceability']),
        _buildTemplatePreviewCard('12. Water, Waste & Environmental Equipment', 'ENVIRONMENTAL', 'Effluent treatment plants (ETP), sewage treatment (STP), reverse osmosis (RO), and dust collectors.', Icons.water_drop, Colors.lightBlue.shade700, ['Plant & Effluent Parameters (KLD Capacity)', 'PCB Compliance & Discharge Limits']),
      ],
    );
  }

  Widget _buildTemplatePreviewCard(String title, String code, String desc, IconData icon, Color color, List<String> sections) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      Text(desc, style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                    ],
                  ),
                ),
                Chip(label: Text(code, style: const TextStyle(fontSize: 11))),
              ],
            ),
            const Divider(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: sections.map((s) => Chip(
                label: Text(s, style: const TextStyle(fontSize: 11)),
                backgroundColor: Colors.grey.shade100,
                visualDensity: VisualDensity.compact,
              )).toList(),
            ),
          ],
        ),
      ),
    );
  }

  // ── Dialogs & Interactions ─────────────────────────────────────────────────
  void _addLookupFieldToSelectedType(Map<String, dynamic> item) {
    if (_selectedType == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an Asset Category first.')),
      );
      return;
    }

    final labelCtrl = TextEditingController(text: item['display_label'] ?? '');
    int? targetSectionId = _sections.isNotEmpty ? _sections.first['id'] as int : null;
    bool isRequired = item['is_required_by_default'] == true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Add "${item['display_label']}" to ${_selectedType!['name']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(labelText: 'Display Label in Form'),
                ),
                Builder(builder: (context) {
                  final opts = _parseOptions(item['options_json'] ?? item['options']);
                  if (opts.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Default Lookup Values Attached:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueGrey)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: opts.map((o) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.blue.shade200)),
                            child: Text(o, style: TextStyle(fontSize: 10, color: Colors.blue.shade900)),
                          )).toList(),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  value: targetSectionId,
                  decoration: const InputDecoration(labelText: 'Target Form Section'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('(Unsectioned Pool)')),
                    ..._sections.map((s) => DropdownMenuItem(value: s['id'] as int, child: Text(s['name']))),
                  ],
                  onChanged: (val) => setDialogState(() => targetSectionId = val),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Mandatory / Required Field'),
                  value: isRequired,
                  onChanged: (val) => setDialogState(() => isRequired = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await _configService.addFromLookup(
                  _selectedType!['id'],
                  lookupFieldId: item['id'],
                  sectionId: targetSectionId,
                  isRequired: isRequired,
                  customLabel: labelCtrl.text.trim(),
                );
                if (res != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Added "${item['display_label']}" to form!'), backgroundColor: Colors.green),
                  );
                  _loadSectionsAndFields();
                  _tabController.animateTo(1);
                }
              },
              child: const Text('Add to Form'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddFromLookupDialog() {
    _tabController.animateTo(2);
  }

  void _showAddEditFieldDialog({Map<String, dynamic>? field}) {
    if (_selectedType == null) return;
    final isEdit = field != null;
    final nameCtrl = TextEditingController(text: field?['field_name'] ?? '');
    final codeCtrl = TextEditingController(text: field?['field_code'] ?? '');
    final unitCtrl = TextEditingController(text: field?['unit'] ?? '');
    final sortCtrl = TextEditingController(text: '${field?['sort_order'] ?? (_fields.length + 1)}');
    final optionsCtrl = TextEditingController(text: field?['options_json'] ?? '');
    final helpCtrl = TextEditingController(text: field?['help_text'] ?? '');
    String fieldType = field?['field_type'] ?? 'text';
    int? sectionId = field?['section_id'];
    bool isRequired = field?['is_required'] ?? false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Field Definition' : 'Create Custom Dynamic Field'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Field Display Name *')),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Field Key / Code (e.g. pressure_rating) *'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: fieldType,
                  decoration: const InputDecoration(labelText: 'Data Type (23 Supported Types)'),
                  items: const [
                    DropdownMenuItem(value: 'text', child: Text('Short Text')),
                    DropdownMenuItem(value: 'multiline', child: Text('Long Text / Notes')),
                    DropdownMenuItem(value: 'number', child: Text('Integer Number')),
                    DropdownMenuItem(value: 'decimal', child: Text('Decimal Number')),
                    DropdownMenuItem(value: 'currency', child: Text('Currency (₹ INR)')),
                    DropdownMenuItem(value: 'percentage', child: Text('Percentage (%)')),
                    DropdownMenuItem(value: 'measurement', child: Text('Measurement with Unit')),
                    DropdownMenuItem(value: 'date', child: Text('Date Picker')),
                    DropdownMenuItem(value: 'datetime', child: Text('Date & Time Picker')),
                    DropdownMenuItem(value: 'time', child: Text('Time Picker')),
                    DropdownMenuItem(value: 'dropdown', child: Text('Dropdown Selection')),
                    DropdownMenuItem(value: 'multi_select', child: Text('Multi-Select Chips')),
                    DropdownMenuItem(value: 'checkbox', child: Text('Checkbox (Boolean)')),
                    DropdownMenuItem(value: 'yes_no', child: Text('Yes / No Toggle')),
                    DropdownMenuItem(value: 'email', child: Text('Email Address')),
                    DropdownMenuItem(value: 'phone', child: Text('Phone Number')),
                    DropdownMenuItem(value: 'url', child: Text('URL / Web Link')),
                    DropdownMenuItem(value: 'gps', child: Text('GPS Coordinates')),
                    DropdownMenuItem(value: 'duration', child: Text('Duration')),
                  ],
                  onChanged: (val) => setDialogState(() => fieldType = val ?? 'text'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: unitCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Unit of Measurement (Optional)',
                    hintText: 'e.g. Tons, HP, Bar, Litres, Sq.Ft, KM, %',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  value: sectionId,
                  decoration: const InputDecoration(labelText: 'Assign to Section'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('(Unsectioned Pool)')),
                    ..._sections.map((s) => DropdownMenuItem(value: s['id'] as int, child: Text(s['name']))),
                  ],
                  onChanged: (val) => setDialogState(() => sectionId = val),
                ),
                if (fieldType == 'dropdown' || fieldType == 'multi_select') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: optionsCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Options JSON (e.g. ["Option 1", "Option 2"])',
                      hintText: '["Option 1", "Option 2"]',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(controller: helpCtrl, decoration: const InputDecoration(labelText: 'Help Text / Description')),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Mandatory / Required Field'),
                  value: isRequired,
                  onChanged: (val) => setDialogState(() => isRequired = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                final sortOrder = int.tryParse(sortCtrl.text.trim()) ?? 0;
                String? optJson = optionsCtrl.text.trim().isNotEmpty ? optionsCtrl.text.trim() : null;
                String? unit = unitCtrl.text.trim().isNotEmpty ? unitCtrl.text.trim() : null;

                if (isEdit) {
                  await _configService.updateField(field['id'], {
                    'field_name': nameCtrl.text.trim(),
                    'field_type': fieldType,
                    'unit': unit,
                    'section_id': sectionId,
                    'is_required': isRequired,
                    'sort_order': sortOrder,
                    'options_json': optJson,
                    'help_text': helpCtrl.text.trim(),
                  });
                } else {
                  await _configService.createField(_selectedType!['id'], {
                    'section_id': sectionId,
                    'field_name': nameCtrl.text.trim(),
                    'field_code': codeCtrl.text.trim().toLowerCase(),
                    'field_type': fieldType,
                    'unit': unit,
                    'is_required': isRequired,
                    'sort_order': sortOrder,
                    'options_json': optJson,
                    'help_text': helpCtrl.text.trim(),
                  });
                }
                _loadSectionsAndFields();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Field'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddEditSectionDialog({Map<String, dynamic>? section}) {
    if (_selectedType == null) return;
    final isEdit = section != null;
    final nameCtrl = TextEditingController(text: section?['name'] ?? '');
    final codeCtrl = TextEditingController(text: section?['section_code'] ?? '');
    final sortCtrl = TextEditingController(text: '${section?['sort_order'] ?? (_sections.length + 1) * 10}');
    bool isCollapsible = section?['is_collapsible'] ?? true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Layout Section' : 'Add Layout Section'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Section Title *')),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Section Code (e.g. TECH_SPECS) *'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: sortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Sort Order (e.g. 10, 20)'),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  title: const Text('Collapsible Accordion'),
                  subtitle: const Text('Users can expand or collapse this group in form'),
                  value: isCollapsible,
                  onChanged: (val) => setDialogState(() => isCollapsible = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                final sortOrder = int.tryParse(sortCtrl.text.trim()) ?? 0;
                if (isEdit) {
                  await _configService.updateSection(section['id'], {
                    'name': nameCtrl.text.trim(),
                    'sort_order': sortOrder,
                    'is_collapsible': isCollapsible,
                  });
                } else {
                  await _configService.createSection(_selectedType!['id'], {
                    'name': nameCtrl.text.trim(),
                    'section_code': codeCtrl.text.trim().toUpperCase(),
                    'sort_order': sortOrder,
                    'is_collapsible': isCollapsible,
                  });
                }
                _loadSectionsAndFields();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Section'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddEditTypeDialog({Map<String, dynamic>? type}) {
    final isEdit = type != null;
    final nameCtrl = TextEditingController(text: type?['name'] ?? '');
    final codeCtrl = TextEditingController(text: type?['code'] ?? '');
    final descCtrl = TextEditingController(text: type?['description'] ?? '');
    String category = type?['category'] ?? 'General';
    String icon = type?['icon'] ?? 'category';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Asset Category' : 'Add New Asset Category'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Category Name *')),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Category Code (e.g. SOLAR_PLANT) *'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Category Group'),
                  items: const [
                    DropdownMenuItem(value: 'Vehicle', child: Text('Logistics & Fleet')),
                    DropdownMenuItem(value: 'Machinery', child: Text('Factory & Manufacturing')),
                    DropdownMenuItem(value: 'Electronic', child: Text('Electronics & IT')),
                    DropdownMenuItem(value: 'Pipeline', child: Text('Pipelines & Utility Networks')),
                    DropdownMenuItem(value: 'Real Estate', child: Text('Real Estate & Facilities')),
                    DropdownMenuItem(value: 'Agriculture', child: Text('Agriculture & Coconut')),
                    DropdownMenuItem(value: 'Electrical', child: Text('Electrical & Power')),
                    DropdownMenuItem(value: 'Furniture & Tools', child: Text('Furniture & Tools')),
                    DropdownMenuItem(value: 'Safety & Security', child: Text('Safety, Fire & Security')),
                    DropdownMenuItem(value: 'Material Handling', child: Text('Material Handling & Storage')),
                    DropdownMenuItem(value: 'Laboratory & QC', child: Text('Laboratory & Quality Control')),
                    DropdownMenuItem(value: 'Environmental & Waste', child: Text('Water & Environmental')),
                    DropdownMenuItem(value: 'General', child: Text('General Physical Asset')),
                  ],
                  onChanged: (val) => setDialogState(() => category = val ?? 'General'),
                ),
                const SizedBox(height: 12),
                TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                if (isEdit) {
                  await _configService.updateAssetType(type['id'], {
                    'name': nameCtrl.text.trim(),
                    'category': category,
                    'description': descCtrl.text.trim(),
                  });
                } else {
                  await _configService.createAssetType({
                    'name': nameCtrl.text.trim(),
                    'code': codeCtrl.text.trim().toUpperCase(),
                    'category': category,
                    'icon': icon,
                    'description': descCtrl.text.trim(),
                  });
                }
                _loadAssetTypes();
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Category'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteSection(Map<String, dynamic> section) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Section?'),
        content: Text('Are you sure you want to delete "${section['name']}"? Child fields will be moved to the unsectioned pool.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await _configService.deleteSection(section['id']);
              _loadSectionsAndFields();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmDeactivateField(Map<String, dynamic> field) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Field from Form?'),
        content: Text(
          'Field "${field['field_name']}" will be removed from future asset entry forms. All existing values recorded against historical assets remain completely safe.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              await _configService.deleteField(field['id']);
              _loadSectionsAndFields();
            },
            child: const Text('Remove Field'),
          ),
        ],
      ),
    );
  }

  void _showSeedConfirmDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Seed All 12 Industry Templates?'),
        content: const Text(
          'This will configure standard templates for all 12 asset categories including Logistics Vehicles, Factory Machinery, Electronics & IT, Pipelines, Real Estate, Agriculture, Electrical Power, Workshop Tools, Safety & Fire, Material Handling, Laboratory & QC, and Environmental Equipment. Existing custom fields will not be affected.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _handleSeedTemplates();
            },
            icon: const Icon(Icons.auto_fix_high),
            label: const Text('Seed Templates'),
          ),
        ],
      ),
    );
  }

  // ── UI Helpers ─────────────────────────────────────────────────────────────
  IconData _getIconData(String? icon) {
    switch (icon) {
      case 'local_shipping':
        return Icons.local_shipping;
      case 'precision_manufacturing':
        return Icons.precision_manufacturing;
      case 'bolt':
        return Icons.bolt;
      case 'computer':
        return Icons.computer;
      case 'plumbing':
        return Icons.plumbing;
      case 'apartment':
        return Icons.apartment;
      case 'agriculture':
        return Icons.agriculture;
      case 'handyman':
        return Icons.handyman;
      case 'security':
        return Icons.security;
      case 'conveyor_belt':
        return Icons.conveyor_belt;
      case 'science':
        return Icons.science;
      case 'water_drop':
        return Icons.water_drop;
      default:
        return Icons.category;
    }
  }

  IconData _getFieldIcon(String? type) {
    switch (type) {
      case 'number':
      case 'integer':
      case 'decimal':
      case 'currency':
      case 'percentage':
      case 'measurement':
        return Icons.pin;
      case 'date':
      case 'datetime':
        return Icons.calendar_today;
      case 'time':
        return Icons.schedule;
      case 'dropdown':
      case 'multi_select':
      case 'radio':
        return Icons.list;
      case 'employee_lookup':
        return Icons.badge;
      case 'account_lookup':
        return Icons.account_balance;
      case 'checkbox':
      case 'yes_no':
        return Icons.check_circle_outline;
      case 'email':
        return Icons.email_outlined;
      case 'phone':
        return Icons.phone_outlined;
      case 'url':
        return Icons.link;
      case 'gps':
        return Icons.my_location;
      default:
        return Icons.text_fields;
    }
  }

  Color _getFieldColor(String? type) {
    switch (type) {
      case 'currency':
        return Colors.green;
      case 'percentage':
        return Colors.amber.shade900;
      case 'date':
      case 'datetime':
      case 'time':
        return Colors.blue;
      case 'employee_lookup':
      case 'account_lookup':
        return Colors.purple;
      case 'dropdown':
      case 'multi_select':
      case 'radio':
        return Colors.orange;
      case 'gps':
        return Colors.teal;
      default:
        return Colors.blueGrey;
    }
  }
}
