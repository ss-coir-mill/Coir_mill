import re

with open('lib/widgets/asset_dialogs.dart', 'r', encoding='utf-8') as f:
    text = f.read()

# Fix the initState bug in AddEditAssetMaintenanceDialogState
text = text.replace(
    '''    _maintenanceTypes = api.getConfigList(widget.preselectedAssetType == 'VEHICLE' ? 'Vehicle Maintenance Type' : 'Machine Maintenance Type', ['Preventive', 'Corrective', 'Breakdown', 'Inspection']);
    _statusOptions = api.getConfigList('Maintenance Status', ['Scheduled', 'Due Soon', 'Overdue', 'Completed']);
    if (!_maintenanceTypes.contains(_typeCtrl.text)) _typeCtrl.text = _maintenanceTypes.first;
    if (!_statusOptions.contains(_status)) _status = _statusOptions.first;
    final d = widget.initialData ?? {};
    _selectedAssetId = widget.preselectedAssetId ?? d['asset_id'];
    _selectedAssetType = widget.preselectedAssetType ?? d['asset_type'];

    final initialType = d['maintenance_type'] ?? 'Scheduled Service';
    _typeCtrl = TextEditingController(text: initialType);''',
    '''    _maintenanceTypes = api.getConfigList(widget.preselectedAssetType == 'VEHICLE' ? 'Vehicle Maintenance Type' : 'Machine Maintenance Type', ['Preventive', 'Corrective', 'Breakdown', 'Inspection']);
    _statusOptions = api.getConfigList('Maintenance Status', ['Scheduled', 'Due Soon', 'Overdue', 'Completed']);
    
    final d = widget.initialData ?? {};
    _selectedAssetId = widget.preselectedAssetId ?? d['asset_id'];
    _selectedAssetType = widget.preselectedAssetType ?? d['asset_type'];

    final initialType = d['maintenance_type'] ?? 'Scheduled Service';
    _typeCtrl = TextEditingController(text: initialType);
    if (!_maintenanceTypes.contains(_typeCtrl.text)) _typeCtrl.text = _maintenanceTypes.first;
    if (!_statusOptions.contains(_status)) _status = _statusOptions.first;'''
)

# And now we need to add Unit support to the Spare Part row.
# We already added `String unit;` to `_MaintenanceSparePartRow`.
# Let's find where the UI for `_MaintenanceSparePartRow` is rendered.
# It's in `AddEditAssetMaintenanceDialogState` inside the `ListView.builder`.
# We need to insert a Unit dropdown. Let's find the rendering code:

rendering_code_old = '''                                      Expanded(
                                        child: TextFormField(
                                          controller: row.qtyCtrl,'''

rendering_code_new = '''                                      Expanded(
                                        flex: 2,
                                        child: DropdownButtonFormField<String>(
                                          value: row.unit,
                                          items: api.getConfigList('Spare Part Unit', ['Piece', 'Set', 'Pair', 'Nos', 'Litre', 'Kg', 'Meter', 'Box', 'Pack', 'Bottle', 'Roll', 'Other'])
                                              .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                                              .toList(),
                                          onChanged: _partsRows.isNotEmpty ? (v) => setState(() => row.unit = v ?? 'Piece') : null,
                                          decoration: const InputDecoration(labelText: 'Unit *'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 2,
                                        child: TextFormField(
                                          controller: row.qtyCtrl,'''

text = text.replace(rendering_code_old, rendering_code_new)

with open('lib/widgets/asset_dialogs.dart', 'w', encoding='utf-8') as f:
    f.write(text)

print('Done')
