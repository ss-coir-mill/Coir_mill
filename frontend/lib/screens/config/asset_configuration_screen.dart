import 'package:flutter/material.dart';
import '../../services/asset_config_service.dart';

class AssetConfigurationScreen extends StatefulWidget {
  const AssetConfigurationScreen({super.key});

  @override
  State<AssetConfigurationScreen> createState() => _AssetConfigurationScreenState();
}

class _AssetConfigurationScreenState extends State<AssetConfigurationScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AssetConfigService _configService = AssetConfigService();

  bool _isLoading = false;
  List<Map<String, dynamic>> _assetTypes = [];
  Map<String, dynamic>? _selectedType;

  List<Map<String, dynamic>> _sections = [];
  List<Map<String, dynamic>> _fields = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadAssetTypes();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAssetTypes() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes(includeInactive: true);
    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _isLoading = false;
      if (_assetTypes.isNotEmpty) {
        // Keep selected type or pick first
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
    if (!mounted) return;
    setState(() {
      _sections = sections;
      _fields = fields;
    });
  }

  // ── Seed Templates Action ──────────────────────────────────────────────────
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
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to seed templates. Check permissions.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Asset Configuration & Metadata'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadAssetTypes,
          ),
          IconButton(
            icon: const Icon(Icons.auto_fix_high),
            tooltip: 'Seed Industry Templates',
            onPressed: () => _showSeedConfirmDialog(),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.category), text: 'Asset Types'),
            Tab(icon: Icon(Icons.view_agenda), text: 'Layout Sections'),
            Tab(icon: Icon(Icons.dynamic_form), text: 'Dynamic Fields'),
            Tab(icon: Icon(Icons.inventory_2), text: 'Predefined Templates'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildAssetTypesTab(),
                _buildSectionsTab(),
                _buildFieldsTab(),
                _buildPredefinedTemplatesTab(),
              ],
            ),
    );
  }

  // ── TAB 1: Asset Types ─────────────────────────────────────────────────────
  Widget _buildAssetTypesTab() {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddEditTypeDialog(),
        icon: const Icon(Icons.add),
        label: const Text('Add Asset Type'),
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
                    label: const Text('Seed Standard Industry Templates'),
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
                final isSystem = type['scope'] == 'system';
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
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isActive ? Colors.blue.shade100 : Colors.grey.shade200,
                      child: Icon(_getIconData(type['icon']), color: isActive ? Colors.blue.shade800 : Colors.grey),
                    ),
                    title: Row(
                      children: [
                        Text(type['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 8),
                        Chip(
                          label: Text(type['code'] ?? '', style: const TextStyle(fontSize: 11)),
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                        ),
                        if (isSystem) ...[
                          const SizedBox(width: 6),
                          Chip(
                            label: const Text('System Template', style: TextStyle(fontSize: 10, color: Colors.indigo)),
                            backgroundColor: Colors.indigo.shade50,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      '${type['category']} • ${type['description'] ?? 'No description'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.tune),
                          tooltip: 'Configure Layout & Fields',
                          onPressed: () {
                            setState(() => _selectedType = type);
                            _loadSectionsAndFields();
                            _tabController.animateTo(1);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Edit Type',
                          onPressed: () => _showAddEditTypeDialog(type: type),
                        ),
                      ],
                    ),
                    onTap: () {
                      setState(() => _selectedType = type);
                      _loadSectionsAndFields();
                    },
                  ),
                );
              },
            ),
    );
  }

  // ── TAB 2: Layout Sections (Decision 05: Option C) ──────────────────────────
  Widget _buildSectionsTab() {
    if (_selectedType == null) {
      return const Center(child: Text('Select an Asset Type from Tab 1 to configure layout sections.'));
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddEditSectionDialog(),
        icon: const Icon(Icons.add),
        label: const Text('Add Section'),
      ),
      body: Column(
        children: [
          _buildTypeSelectorHeader(),
          Expanded(
            child: _sections.isEmpty
                ? Center(
                    child: Text('No layout sections configured for ${_selectedType!['name']}.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _sections.length,
                    itemBuilder: (context, index) {
                      final sec = _sections[index];
                      final isCollapsible = sec['is_collapsible'] == true;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: Colors.purple.shade50,
                            child: Text('${sec['sort_order']}', style: TextStyle(color: Colors.purple.shade800, fontWeight: FontWeight.bold)),
                          ),
                          title: Text(sec['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('Code: ${sec['section_code']} • ${isCollapsible ? "Collapsible Accordion" : "Fixed Group"}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _showAddEditSectionDialog(section: sec),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.red),
                                onPressed: () => _confirmDeleteSection(sec),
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

  // ── TAB 3: Dynamic Fields ──────────────────────────────────────────────────
  Widget _buildFieldsTab() {
    if (_selectedType == null) {
      return const Center(child: Text('Select an Asset Type to configure custom fields.'));
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddEditFieldDialog(),
        icon: const Icon(Icons.add),
        label: const Text('Add Field'),
      ),
      body: Column(
        children: [
          _buildTypeSelectorHeader(),
          Expanded(
            child: _fields.isEmpty
                ? Center(
                    child: Text('No custom fields configured for ${_selectedType!['name']}.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _fields.length,
                    itemBuilder: (context, index) {
                      final f = _fields[index];
                      final isRequired = f['is_required'] == true;
                      final isActive = f['is_active'] == true;

                      // Find section name
                      String sectionName = 'Unsectioned';
                      if (f['section_id'] != null) {
                        final matched = _sections.firstWhere(
                          (s) => s['id'] == f['section_id'],
                          orElse: () => {'name': 'Unsectioned'},
                        );
                        sectionName = matched['name'] ?? 'Unsectioned';
                      }

                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: _getFieldColor(f['field_type']).withValues(alpha: 0.2),
                            child: Icon(_getFieldIcon(f['field_type']), color: _getFieldColor(f['field_type'])),
                          ),
                          title: Row(
                            children: [
                              Text(f['field_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                              if (isRequired) ...[
                                const SizedBox(width: 6),
                                const Text('*', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                              ],
                            ],
                          ),
                          subtitle: Text('Code: ${f['field_code']} • Type: ${f['field_type']} • Section: $sectionName'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _showAddEditFieldDialog(field: f),
                              ),
                              IconButton(
                                icon: Icon(isActive ? Icons.toggle_on : Icons.toggle_off,
                                    color: isActive ? Colors.green : Colors.grey, size: 28),
                                tooltip: isActive ? 'Deactivate Field' : 'Reactivate Field',
                                onPressed: () => _toggleFieldActive(f),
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

  // ── TAB 4: Predefined Industry Templates ───────────────────────────────────
  Widget _buildPredefinedTemplatesTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.blue.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Colors.blue, size: 32),
                const SizedBox(width: 16),
                const Expanded(
                  child: Text(
                    'Predefined industry templates instantly configure standardized asset types, collapsible sections, and statutory compliance fields tailored for coir manufacturing and transport fleets.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _handleSeedTemplates(),
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Apply Standard Templates'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _buildTemplatePreviewCard(
          'Logistics & Transport Vehicles',
          'VEHICLE',
          'Commercial trucks, lorries, tractors, trailers, pickups, forklifts, and delivery vehicles.',
          Icons.local_shipping,
          Colors.orange,
          ['General & Registration', 'Operational & Assignment', 'Statutory Compliance (FC, Insurance, PUC)'],
        ),
        _buildTemplatePreviewCard(
          'Factory & Manufacturing Machinery',
          'MACHINERY',
          'De-fibering units, hydraulic bale presses, decorticators, screening tumblers, and block machines.',
          Icons.precision_manufacturing,
          Colors.teal,
          ['Machine Identity & Profile', 'Drive & Electrical Specs (HP, Phase, VFD)', 'Location & Maintenance Limits'],
        ),
        _buildTemplatePreviewCard(
          'Electronics, IT & Surveillance',
          'ELECTRONIC',
          'Weighbridge indicators, CCTV surveillance NVR/cameras, biometric terminals, inverters/UPS, and workstations.',
          Icons.computer,
          Colors.indigo,
          ['Device Identity & Hardware', 'Network & Power Parameters (IP, MAC)', 'Warranty, License & AMC'],
        ),
        _buildTemplatePreviewCard(
          'Pipelines, Pumps & Utility Networks',
          'PIPELINE',
          'Deep borewell lines, raw water supply, slurry/washing pipes, ETP discharge, and compressed air networks.',
          Icons.plumbing,
          Colors.cyan.shade700,
          ['Pipeline Profile & Sizing (HDPE/GI/UPVC)', 'Pumping Equipment & Head Specs', 'Route Layout & Pressure Testing'],
        ),
        _buildTemplatePreviewCard(
          'Real Estate, Land & Facilities',
          'REAL_ESTATE',
          'Industrial land parcels, concrete drying yards, production sheds, godowns, warehouses, and compound fencing.',
          Icons.apartment,
          Colors.deepPurple,
          ['Property Classification & Title (Survey/Patta)', 'Structural & Civil Engineering (Sq.Ft, Height)', 'Statutory Compliance (DTCP, Fire NOC, PCB)'],
        ),
        _buildTemplatePreviewCard(
          'Agriculture & Coconut Plantation',
          'AGRICULTURE',
          'Coconut palm groves, agricultural farmland, compost yards, seedling nurseries, and drip irrigation systems.',
          Icons.agriculture,
          Colors.green.shade700,
          ['Plantation & Farm Profile (Acres, Variety)', 'Plantation Health, Water & Yield (Age, Harvest Cycle)', 'Agronomic Practices & Soil Testing'],
        ),
        _buildTemplatePreviewCard(
          'Electrical & Power Equipment',
          'ELECTRICAL',
          'Transformers, diesel generators (DG sets), power factor capacitor panels, and high-voltage switchgear.',
          Icons.bolt,
          Colors.amber.shade800,
          ['Power Equipment Details (KVA, Voltage)', 'Operational & Efficiency Metrics (Power Factor, BDV)', 'Statutory & Safety Checks (CEIG, Earth Pit)'],
        ),
        _buildTemplatePreviewCard(
          'Furniture, Tools & Yard Equipment',
          'FURNITURE_FIXTURES',
          '50-100 Ton electronic weighbridge platform, workshop lathe machines, welding stations, heavy tools, and racks.',
          Icons.handyman,
          Colors.brown,
          ['Equipment / Fixture Details (Dimensions, Material)', 'Location & Calibration Compliance (Legal Metrology, Stamping)'],
        ),
      ],
    );
  }

  Widget _buildTemplatePreviewCard(
      String title, String code, String desc, IconData icon, Color color, List<String> sections) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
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
                      Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(desc, style: TextStyle(color: Colors.grey.shade700, fontSize: 12)),
                    ],
                  ),
                ),
                Chip(label: Text(code, style: const TextStyle(fontSize: 11))),
              ],
            ),
            const Divider(height: 24),
            const Text('Preconfigured Layout Sections & Attribute Groups:',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: sections
                  .map((s) => Chip(
                        label: Text(s, style: const TextStyle(fontSize: 11)),
                        backgroundColor: Colors.grey.shade100,
                        visualDensity: VisualDensity.compact,
                      ))
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTypeSelectorHeader() {
    return Container(
      color: Colors.grey.shade100,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Text('Configuring Category: ', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(width: 8),
          DropdownButton<Map<String, dynamic>>(
            value: _selectedType,
            underline: const SizedBox(),
            items: _assetTypes.map((t) {
              return DropdownMenuItem(
                value: t,
                child: Text('${t['name']} (${t['code']})'),
              );
            }).toList(),
            onChanged: (val) {
              if (val != null) {
                setState(() => _selectedType = val);
                _loadSectionsAndFields();
              }
            },
          ),
        ],
      ),
    );
  }

  // ── Dialogs: Add/Edit Type ─────────────────────────────────────────────────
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
          title: Text(isEdit ? 'Edit Asset Type' : 'Add Asset Type'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Asset Type Name *')),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Type Code (e.g. VEHICLE) *'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Category Group'),
                  items: const [
                    DropdownMenuItem(value: 'Vehicle', child: Text('Vehicle / Fleet')),
                    DropdownMenuItem(value: 'Machinery', child: Text('Factory Machinery')),
                    DropdownMenuItem(value: 'Electrical', child: Text('Electrical Equipment')),
                    DropdownMenuItem(value: 'IT', child: Text('IT & Office Infrastructure')),
                    DropdownMenuItem(value: 'Land & Building', child: Text('Land & Buildings')),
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
              child: Text(isEdit ? 'Save Changes' : 'Create Type'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Dialogs: Add/Edit Section (Decision 05: Option C) ───────────────────────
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
          title: Text(isEdit ? 'Edit Section' : 'Add Layout Section'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Section Name *')),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                enabled: !isEdit,
                decoration: const InputDecoration(labelText: 'Section Code (e.g. GEN_INFO) *'),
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
                subtitle: const Text('Can be collapsed to save screen space'),
                value: isCollapsible,
                onChanged: (val) => setDialogState(() => isCollapsible = val),
              ),
            ],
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

  void _confirmDeleteSection(Map<String, dynamic> section) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Section?'),
        content: Text('Are you sure you want to delete section "${section['name']}"? Child fields will be moved to unsectioned.'),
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

  // ── Dialogs: Add/Edit Dynamic Field ────────────────────────────────────────
  void _showAddEditFieldDialog({Map<String, dynamic>? field}) {
    if (_selectedType == null) return;
    final isEdit = field != null;
    final nameCtrl = TextEditingController(text: field?['field_name'] ?? '');
    final codeCtrl = TextEditingController(text: field?['field_code'] ?? '');
    final sortCtrl = TextEditingController(text: '${field?['sort_order'] ?? (_fields.length + 1)}');
    final optionsCtrl = TextEditingController(text: field?['options_json'] ?? '');
    String fieldType = field?['field_type'] ?? 'text';
    int? sectionId = field?['section_id'];
    bool isRequired = field?['is_required'] ?? false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(isEdit ? 'Edit Dynamic Field' : 'Add Dynamic Field'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Field Display Name *')),
                const SizedBox(height: 12),
                TextField(
                  controller: codeCtrl,
                  enabled: !isEdit,
                  decoration: const InputDecoration(labelText: 'Field Code (e.g. odometer_km) *'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: fieldType,
                  decoration: const InputDecoration(labelText: 'Data Type'),
                  items: const [
                    DropdownMenuItem(value: 'text', child: Text('Single-line Text')),
                    DropdownMenuItem(value: 'number', child: Text('Integer Number')),
                    DropdownMenuItem(value: 'decimal', child: Text('Decimal Number')),
                    DropdownMenuItem(value: 'currency', child: Text('Currency (₹ INR)')),
                    DropdownMenuItem(value: 'date', child: Text('Date Picker')),
                    DropdownMenuItem(value: 'dropdown', child: Text('Dropdown Selection')),
                    DropdownMenuItem(value: 'multi_select', child: Text('Multi-Select Chips')),
                    DropdownMenuItem(value: 'checkbox', child: Text('Checkbox (Boolean)')),
                    DropdownMenuItem(value: 'yes_no', child: Text('Yes / No Toggle')),
                    DropdownMenuItem(value: 'multiline', child: Text('Multi-line Notes')),
                    DropdownMenuItem(value: 'employee_lookup', child: Text('Employee Lookup')),
                    DropdownMenuItem(value: 'account_lookup', child: Text('Financial Account Lookup')),
                  ],
                  onChanged: (val) => setDialogState(() => fieldType = val ?? 'text'),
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
                      labelText: 'Options JSON (e.g. ["Diesel", "Petrol"])',
                      hintText: '["Option 1", "Option 2"]',
                    ),
                  ),
                ],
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

                if (isEdit) {
                  await _configService.updateField(field['id'], {
                    'field_name': nameCtrl.text.trim(),
                    'field_type': fieldType,
                    'section_id': sectionId,
                    'is_required': isRequired,
                    'sort_order': sortOrder,
                    'options_json': optJson,
                  });
                } else {
                  await _configService.createField(_selectedType!['id'], {
                    'section_id': sectionId,
                    'field_name': nameCtrl.text.trim(),
                    'field_code': codeCtrl.text.trim().toLowerCase(),
                    'field_type': fieldType,
                    'is_required': isRequired,
                    'sort_order': sortOrder,
                    'options_json': optJson,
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

  Future<void> _toggleFieldActive(Map<String, dynamic> field) async {
    final bool current = field['is_active'] == true;
    if (current) {
      await _configService.deleteField(field['id']);
    } else {
      await _configService.updateField(field['id'], {'is_active': true});
    }
    _loadSectionsAndFields();
  }

  void _showSeedConfirmDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Seed Industry Templates?'),
        content: const Text(
          'This will configure standard templates for Logistics Vehicles, Factory Machinery, Electronics & IT, Pipelines & Utility Networks, Real Estate & Facilities, Agriculture & Coconut Plantation, Electrical Power Equipment, and Workshop Furniture & Tools. Existing custom fields will not be affected.',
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
      case 'landscape':
        return Icons.landscape;
      default:
        return Icons.category;
    }
  }

  IconData _getFieldIcon(String? type) {
    switch (type) {
      case 'number':
      case 'decimal':
      case 'currency':
        return Icons.pin;
      case 'date':
        return Icons.calendar_today;
      case 'dropdown':
      case 'multi_select':
        return Icons.list;
      case 'employee_lookup':
        return Icons.badge;
      case 'account_lookup':
        return Icons.account_balance;
      case 'checkbox':
      case 'yes_no':
        return Icons.check_circle_outline;
      default:
        return Icons.text_fields;
    }
  }

  Color _getFieldColor(String? type) {
    switch (type) {
      case 'currency':
        return Colors.green;
      case 'date':
        return Colors.blue;
      case 'employee_lookup':
      case 'account_lookup':
        return Colors.purple;
      case 'dropdown':
        return Colors.orange;
      default:
        return Colors.blueGrey;
    }
  }
}
