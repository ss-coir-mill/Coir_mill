import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/api_service.dart';
import '../services/spare_parts_catalog.dart';
import '../widgets/custom_scaffold.dart';
import '../widgets/styled_tab_bar.dart';
import '../widgets/form_validation_helper.dart';

// ─────────────────────────────────────────────────────────────────────────────
// SPARE PARTS MANAGEMENT SCREEN
// ─────────────────────────────────────────────────────────────────────────────
class SparePartsManagementScreen extends StatefulWidget {
  final bool embedded;
  final int initialTabIndex;
  final String? filterAssetType; // 'VEHICLE' or 'MACHINE'
  const SparePartsManagementScreen({
    super.key,
    this.embedded = false,
    this.initialTabIndex = 0,
    this.filterAssetType,
  });

  @override
  State<SparePartsManagementScreen> createState() =>
      _SparePartsManagementScreenState();
}

class _SparePartsManagementScreenState extends State<SparePartsManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    final idx = (widget.filterAssetType == 'MACHINE' || widget.initialTabIndex == 1) ? 1 : 0;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: idx,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.filterAssetType == 'VEHICLE') {
      final tab = _SparePartsTab(assetType: 'VEHICLE');
      if (widget.embedded) return tab;
      return CustomScaffold(
        title: 'Vehicle Spare Parts Master',
        body: tab,
      );
    }

    if (widget.filterAssetType == 'MACHINE') {
      final tab = _SparePartsTab(assetType: 'MACHINE');
      if (widget.embedded) return tab;
      return CustomScaffold(
        title: 'Factory Machinery Spare Parts Master',
        body: tab,
      );
    }

    final content = Column(
      children: [
        AppStyledTabBar(
          controller: _tabController,
          isSecondary: true,
          tabs: const [
            Tab(
              icon: Icon(Icons.local_shipping),
              text: 'Vehicle Spare Parts',
            ),
            Tab(
              icon: Icon(Icons.precision_manufacturing),
              text: 'Machine Spare Parts',
            ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _SparePartsTab(assetType: 'VEHICLE'),
              _SparePartsTab(assetType: 'MACHINE'),
            ],
          ),
        ),
      ],
    );

    if (widget.embedded) {
      return content;
    }

    return CustomScaffold(
      title: 'Spare Parts Master',
      body: content,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SPARE PARTS TAB (for VEHICLE or MACHINE)
// ─────────────────────────────────────────────────────────────────────────────
class _SparePartsTab extends StatefulWidget {
  final String assetType; // 'VEHICLE' or 'MACHINE'
  const _SparePartsTab({required this.assetType});

  @override
  State<_SparePartsTab> createState() => _SparePartsTabState();
}

class _SparePartsTabState extends State<_SparePartsTab> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _categories = [];
  String _searchQuery = '';
  bool _showInactive = false;

  // Expanded category ID
  int? _expandedCategoryId;
  // Parts cache: category_id -> list of parts
  final Map<int, List<Map<String, dynamic>>> _partsCache = {};
  final Map<int, bool> _partsLoading = {};

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    setState(() => _isLoading = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final rows = await api.getSparePartCategories(
        assetType: widget.assetType,
      );
      if (mounted)
        setState(() {
          _categories = rows;
          _isLoading = false;
        });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadPartsForCategory(int categoryId) async {
    setState(() => _partsLoading[categoryId] = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final parts = await api.getSparePartsByCategoryId(
        categoryId,
        activeOnly: false,
      );
      if (mounted) {
        setState(() {
          _partsCache[categoryId] = parts;
          _partsLoading[categoryId] = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _partsLoading[categoryId] = false);
    }
  }

  List<Map<String, dynamic>> get _filteredCategories {
    return _categories.where((c) {
      final matchSearch =
          _searchQuery.isEmpty ||
          c['name'].toString().toLowerCase().contains(
            _searchQuery.toLowerCase(),
          );
      final matchStatus = _showInactive || c['status'] == 'Active';
      return matchSearch && matchStatus;
    }).toList();
  }

  void _showAddCategoryDialog([Map<String, dynamic>? existing]) {
    showDialog(
      context: context,
      builder: (_) => _AddEditCategoryDialog(
        assetType: widget.assetType,
        initialData: existing,
        onSaved: () {
          _loadCategories();
          if (existing != null && _expandedCategoryId == existing['id']) {
            _loadPartsForCategory(existing['id'] as int);
          }
        },
      ),
    );
  }

  void _showAddPartDialog(
    int categoryId,
    String categoryName, [
    Map<String, dynamic>? existing,
  ]) {
    showDialog(
      context: context,
      builder: (_) => _AddEditPartDialog(
        assetType: widget.assetType,
        categoryId: categoryId,
        categoryName: categoryName,
        initialData: existing,
        onSaved: () => _loadPartsForCategory(categoryId),
      ),
    );
  }

  Future<void> _toggleCategoryStatus(Map<String, dynamic> cat) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final isActive = cat['status'] == 'Active';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(isActive ? 'Deactivate Category?' : 'Reactivate Category?'),
        content: SingleChildScrollView(
          child: Text(
            isActive
                ? 'Deactivating "${cat['name']}" will also deactivate all spare parts in this category. Historical records will not be affected.'
                : 'Reactivate "${cat['name']}"? Parts inside will remain inactive and must be reactivated individually.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: isActive ? Colors.red : Colors.teal,
            ),
            child: Text(
              isActive ? 'Deactivate' : 'Reactivate',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      if (isActive) {
        await api.deactivateSparePartCategory(cat['id'] as int);
      } else {
        await api.reactivateSparePartCategory(cat['id'] as int);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isActive ? 'Category deactivated.' : 'Category reactivated.',
            ),
            backgroundColor: isActive ? Colors.orange : Colors.teal,
          ),
        );
        _loadCategories();
        if (_expandedCategoryId == cat['id']) {
          _loadPartsForCategory(cat['id'] as int);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _togglePartStatus(
    int categoryId,
    Map<String, dynamic> part,
  ) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final isActive = part['status'] == 'Active';
    try {
      if (isActive) {
        await api.deactivateSparePart(part['id'] as int);
      } else {
        await api.reactivateSparePart(part['id'] as int);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isActive
                  ? '"${part['name']}" deactivated.'
                  : '"${part['name']}" reactivated.',
            ),
            backgroundColor: isActive ? Colors.orange : Colors.teal,
          ),
        );
        _loadPartsForCategory(categoryId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVehicle = widget.assetType == 'VEHICLE';
    final color = isVehicle ? Colors.teal : Colors.blue.shade700;

    return Column(
      children: [
        // Toolbar
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Search categories...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilterChip(
                label: const Text('Show Inactive'),
                selected: _showInactive,
                onSelected: (v) => setState(() => _showInactive = v),
                selectedColor: color.withOpacity(0.15),
                checkmarkColor: color,
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _showAddCategoryDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Category'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Info Banner
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withOpacity(0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withOpacity(0.3)),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, color: color, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Manage ${isVehicle ? "vehicle" : "machine"} spare part categories and parts. '
                    'Deactivated items remain in historical records.',
                    style: TextStyle(fontSize: 12, color: color),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Category + Parts List
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _filteredCategories.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.category_outlined,
                        size: 56,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _searchQuery.isNotEmpty
                            ? 'No categories found for "$_searchQuery"'
                            : 'No categories yet. Add your first category!',
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 14,
                        ),
                      ),
                      if (_searchQuery.isEmpty) ...[
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: _showAddCategoryDialog,
                          icon: const Icon(Icons.add),
                          label: const Text('Add Category'),
                        ),
                      ],
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadCategories,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    itemCount: _filteredCategories.length,
                    itemBuilder: (ctx, i) {
                      final cat = _filteredCategories[i];
                      final catId = cat['id'] as int;
                      final isActive = cat['status'] == 'Active';
                      final isExpanded = _expandedCategoryId == catId;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: isActive ? 2 : 1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: isActive
                                ? color.withOpacity(0.25)
                                : Colors.grey.shade300,
                            width: 1,
                          ),
                        ),
                        child: Column(
                          children: [
                            // Category Header
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                setState(() {
                                  if (isExpanded) {
                                    _expandedCategoryId = null;
                                  } else {
                                    _expandedCategoryId = catId;
                                    if (!_partsCache.containsKey(catId)) {
                                      _loadPartsForCategory(catId);
                                    }
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: isActive
                                            ? color.withOpacity(0.12)
                                            : Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Icon(
                                        Icons.category,
                                        color: isActive ? color : Colors.grey,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            cat['name'],
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15,
                                              color: isActive
                                                  ? null
                                                  : Colors.grey,
                                              decoration: isActive
                                                  ? null
                                                  : TextDecoration.lineThrough,
                                            ),
                                          ),
                                          if (!isActive)
                                            const Text(
                                              'Inactive',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.grey,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    // Actions
                                    if (isActive)
                                      IconButton(
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        color: Colors.grey.shade700,
                                        tooltip: 'Edit Category',
                                        onPressed: () =>
                                            _showAddCategoryDialog(cat),
                                      ),
                                    IconButton(
                                      icon: Icon(
                                        isActive
                                            ? Icons.block_outlined
                                            : Icons.check_circle_outline,
                                        size: 18,
                                        color: isActive
                                            ? Colors.red.shade400
                                            : Colors.green,
                                      ),
                                      tooltip: isActive
                                          ? 'Deactivate'
                                          : 'Reactivate',
                                      onPressed: () =>
                                          _toggleCategoryStatus(cat),
                                    ),
                                    Icon(
                                      isExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      color: Colors.grey.shade600,
                                    ),
                                  ],
                                ),
                              ),
                            ),

                            // Expanded: Parts List
                            if (isExpanded) ...[
                              Divider(height: 1, color: color.withOpacity(0.2)),
                              _partsLoading[catId] == true
                                  ? const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    )
                                  : _buildPartsSection(
                                      catId,
                                      cat['name'].toString(),
                                      isActive,
                                      color,
                                    ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildPartsSection(
    int categoryId,
    String categoryName,
    bool categoryIsActive,
    Color color,
  ) {
    final parts = _partsCache[categoryId] ?? [];
    final visibleParts = _showInactive
        ? parts
        : parts.where((p) => p['status'] == 'Active').toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Spare Parts (${visibleParts.length})',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade700,
                  fontSize: 13,
                ),
              ),
              if (categoryIsActive)
                TextButton.icon(
                  onPressed: () => _showAddPartDialog(categoryId, categoryName),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add Part', style: TextStyle(fontSize: 13)),
                  style: TextButton.styleFrom(foregroundColor: color),
                ),
            ],
          ),
          if (visibleParts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No parts in this category yet.',
                style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: visibleParts.map((part) {
                final isActive = part['status'] == 'Active';
                return _PartChip(
                  label: part['name'].toString(),
                  isActive: isActive,
                  color: color,
                  onEdit: categoryIsActive && isActive
                      ? () => _showAddPartDialog(categoryId, categoryName, part)
                      : null,
                  onToggle: () => _togglePartStatus(categoryId, part),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PART CHIP WIDGET
// ─────────────────────────────────────────────────────────────────────────────
class _PartChip extends StatelessWidget {
  final String label;
  final bool isActive;
  final Color color;
  final VoidCallback? onEdit;
  final VoidCallback? onToggle;

  const _PartChip({
    required this.label,
    required this.isActive,
    required this.color,
    this.onEdit,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isActive
            ? color.withValues(alpha: 0.08)
            : (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.grey.shade100),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive ? color.withValues(alpha: 0.4) : Theme.of(context).dividerColor,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: isActive ? color : Colors.grey,
              decoration: isActive ? null : TextDecoration.lineThrough,
            ),
          ),
          if (onEdit != null) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: onEdit,
              child: Icon(
                Icons.edit_outlined,
                size: 14,
                color: color.withOpacity(0.7),
              ),
            ),
          ],
          const SizedBox(width: 4),
          GestureDetector(
            onTap: onToggle,
            child: Icon(
              isActive ? Icons.close : Icons.refresh,
              size: 14,
              color: isActive ? Colors.red.shade400 : Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ADD / EDIT CATEGORY DIALOG
// ─────────────────────────────────────────────────────────────────────────────
class _AddEditCategoryDialog extends StatefulWidget {
  final String assetType;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const _AddEditCategoryDialog({
    required this.assetType,
    this.initialData,
    this.onSaved,
  });

  @override
  State<_AddEditCategoryDialog> createState() => _AddEditCategoryDialogState();
}

class _AddEditCategoryDialogState extends State<_AddEditCategoryDialog> {
  final _coordinator = FormValidationCoordinator();
  late TextEditingController _nameCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialData?['name'] ?? '');
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) {
      setState(() {});
      return;
    }
    setState(() => _isSaving = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final data = {
        'name': _nameCtrl.text.trim(),
        'asset_type': widget.assetType,
        'status': 'Active',
      };
      if (widget.initialData != null) {
        await api.updateSparePartCategory(
          widget.initialData!['id'] as int,
          data,
        );
      } else {
        await api.addSparePartCategory(data);
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null
                  ? 'Category updated!'
                  : 'Category added!',
            ),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    final color = widget.assetType == 'VEHICLE'
        ? Colors.teal
        : Colors.blue.shade700;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _coordinator.formKey,
            autovalidateMode: _coordinator.autovalidateMode,
            onChanged: _coordinator.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.category, color: color),
                    const SizedBox(width: 8),
                    Text(
                      isEdit ? 'Edit Category' : 'Add Spare Part Category',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'For: ${widget.assetType == 'VEHICLE' ? 'Vehicle Management' : 'Machine Management'}',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
                const SizedBox(height: 8),
                const AppRequiredLegend(),
                const SizedBox(height: 8),
                ValidationSummaryBanner(coordinator: _coordinator),
                TextFormField(
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: appInputDecoration(
                    label: 'Category Name',
                    required: true,
                    hintText: 'e.g. Engine & Mechanical',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Category Name'),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: _isSaving ? null : _save,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check, size: 18),
                      label: Text(isEdit ? 'Update' : 'Add Category'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: color,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ADD / EDIT PART DIALOG
// ─────────────────────────────────────────────────────────────────────────────
class _AddEditPartDialog extends StatefulWidget {
  final String assetType;
  final int categoryId;
  final String categoryName;
  final Map<String, dynamic>? initialData;
  final VoidCallback? onSaved;

  const _AddEditPartDialog({
    required this.assetType,
    required this.categoryId,
    required this.categoryName,
    this.initialData,
    this.onSaved,
  });

  @override
  State<_AddEditPartDialog> createState() => _AddEditPartDialogState();
}

class _AddEditPartDialogState extends State<_AddEditPartDialog> {
  final _coordinator = FormValidationCoordinator();
  late TextEditingController _nameCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialData?['name'] ?? '');
  }

  @override
  void dispose() {
    _coordinator.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!await _coordinator.validateAndFocus()) {
      setState(() {});
      return;
    }
    setState(() => _isSaving = true);
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final data = {
        'name': _nameCtrl.text.trim(),
        'category_id': widget.categoryId,
        'asset_type': widget.assetType,
        'status': 'Active',
      };
      if (widget.initialData != null) {
        await api.updateSparePart(widget.initialData!['id'] as int, data);
      } else {
        await api.addSparePart(data);
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onSaved?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.initialData != null ? 'Part updated!' : 'Part added!',
            ),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Error: ${e.toString().replaceAll('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialData != null;
    final color = widget.assetType == 'VEHICLE'
        ? Colors.teal
        : Colors.blue.shade700;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _coordinator.formKey,
            autovalidateMode: _coordinator.autovalidateMode,
            onChanged: _coordinator.onFormChanged,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.build_circle_outlined, color: color),
                    const SizedBox(width: 8),
                    Text(
                      isEdit ? 'Edit Spare Part' : 'Add Spare Part',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Category: ${widget.categoryName}',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
                const SizedBox(height: 8),
                const AppRequiredLegend(),
                const SizedBox(height: 8),
                ValidationSummaryBanner(coordinator: _coordinator),
                TextFormField(
                  controller: _nameCtrl,
                  autofocus: true,
                  decoration: appInputDecoration(
                    label: 'Spare Part Name',
                    required: true,
                    hintText: 'e.g. Engine Oil Filter',
                  ),
                  validator: (v) => AppValidators.requiredText(v, 'Spare Part Name'),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: _isSaving ? null : _save,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check, size: 18),
                      label: Text(isEdit ? 'Update' : 'Add Part'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: color,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
