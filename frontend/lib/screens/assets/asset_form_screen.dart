import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../services/asset_service.dart';
import '../../services/asset_config_service.dart';
import '../../widgets/dynamic_form_renderer.dart';

class AssetFormScreen extends StatefulWidget {
  final Map<String, dynamic>? asset; // If null, mode is Create; else Edit

  const AssetFormScreen({super.key, this.asset});

  @override
  State<AssetFormScreen> createState() => _AssetFormScreenState();
}

class _AssetFormScreenState extends State<AssetFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final GlobalKey<DynamicFormRendererState> _dynamicFormKey = GlobalKey<DynamicFormRendererState>();

  final AssetService _assetService = AssetService();
  final AssetConfigService _configService = AssetConfigService();
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  bool _isLoading = false;
  List<Map<String, dynamic>> _assetTypes = [];
  Map<String, dynamic>? _selectedType;
  Map<String, dynamic>? _formSchema;

  // Core Controllers
  late TextEditingController _codeCtrl;
  late TextEditingController _nameCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _serialCtrl;
  late TextEditingController _locationCtrl;
  late TextEditingController _costCtrl;
  late TextEditingController _notesCtrl;

  DateTime? _purchaseDate;
  String _status = 'Active';
  final Map<int, dynamic> _initialDynamicValues = {};

  bool get _isEdit => widget.asset != null;

  @override
  void initState() {
    super.initState();
    _codeCtrl = TextEditingController(text: widget.asset?['asset_code'] ?? '');
    _nameCtrl = TextEditingController(text: widget.asset?['name'] ?? '');
    _modelCtrl = TextEditingController(text: widget.asset?['model'] ?? '');
    _serialCtrl = TextEditingController(text: widget.asset?['serial_number'] ?? '');
    _locationCtrl = TextEditingController(text: widget.asset?['location'] ?? '');
    _costCtrl = TextEditingController(
      text: widget.asset?['purchase_cost'] != null ? widget.asset!['purchase_cost'].toString() : '',
    );
    _notesCtrl = TextEditingController(text: widget.asset?['notes'] ?? '');

    if (widget.asset?['purchase_date'] != null) {
      _purchaseDate = DateTime.tryParse(widget.asset!['purchase_date']);
    }
    if (widget.asset?['status'] != null) {
      _status = widget.asset!['status'];
    }

    // Populate initial dynamic values if in edit mode
    if (_isEdit && widget.asset?['field_values'] != null) {
      final List<dynamic> fvals = widget.asset!['field_values'];
      for (final f in fvals) {
        final int defId = f['field_def_id'];
        if (f['value_number'] != null) {
          _initialDynamicValues[defId] = f['value_number'];
        } else if (f['value_date'] != null) {
          _initialDynamicValues[defId] = f['value_date'];
        } else if (f['value_boolean'] != null) {
          _initialDynamicValues[defId] = f['value_boolean'];
        } else {
          _initialDynamicValues[defId] = f['value_text'];
        }
      }
    }

    _loadTypesAndSchema();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    _modelCtrl.dispose();
    _serialCtrl.dispose();
    _locationCtrl.dispose();
    _costCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTypesAndSchema() async {
    setState(() => _isLoading = true);
    final types = await _configService.getAssetTypes();
    if (!mounted) return;

    Map<String, dynamic>? selected;
    if (_isEdit && widget.asset?['asset_type_id'] != null) {
      selected = types.firstWhere(
        (t) => t['id'] == widget.asset!['asset_type_id'],
        orElse: () => types.isNotEmpty ? types.first : {},
      );
    } else if (types.isNotEmpty) {
      selected = types.first;
    }

    Map<String, dynamic>? schema;
    if (selected != null && selected.isNotEmpty) {
      schema = await _configService.getFormSchema(selected['id']);
    }

    if (!mounted) return;
    setState(() {
      _assetTypes = types;
      _selectedType = selected;
      _formSchema = schema;
      _isLoading = false;
    });
  }

  Future<void> _onTypeChanged(Map<String, dynamic>? newType) async {
    if (newType == null || newType['id'] == _selectedType?['id']) return;
    setState(() {
      _selectedType = newType;
      _isLoading = true;
    });
    final schema = await _configService.getFormSchema(newType['id']);
    if (!mounted) return;
    setState(() {
      _formSchema = schema;
      _isLoading = false;
    });
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedType == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select an Asset Type.')));
      return;
    }

    setState(() => _isLoading = true);

    final dynamicValues = _dynamicFormKey.currentState?.getFormattedValues() ?? [];

    final payload = {
      'asset_type_id': _selectedType!['id'],
      'asset_code': _codeCtrl.text.trim(),
      'name': _nameCtrl.text.trim(),
      'model': _modelCtrl.text.trim().isNotEmpty ? _modelCtrl.text.trim() : null,
      'serial_number': _serialCtrl.text.trim().isNotEmpty ? _serialCtrl.text.trim() : null,
      'location': _locationCtrl.text.trim().isNotEmpty ? _locationCtrl.text.trim() : null,
      'purchase_cost': double.tryParse(_costCtrl.text.trim()) ?? 0.0,
      'purchase_date': _purchaseDate?.toIso8601String(),
      'status': _status,
      'notes': _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
      'field_values': dynamicValues,
    };

    Map<String, dynamic>? result;
    if (_isEdit) {
      result = await _assetService.updateAsset(widget.asset!['id'], payload);
    } else {
      result = await _assetService.createAsset(payload);
    }

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isEdit ? 'Asset updated successfully!' : 'Asset registered successfully!'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pop(context, true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to save asset. Check code uniqueness or required fields.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Asset: ${widget.asset?['asset_code']}' : 'Register New Asset'),
        actions: [
          TextButton.icon(
            onPressed: _isLoading ? null : _handleSave,
            icon: const Icon(Icons.check, color: Colors.white),
            label: const Text('SAVE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // ── Category / Type Selection ───────────────────────────────
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Asset Classification', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<Map<String, dynamic>>(
                            value: _selectedType,
                            decoration: const InputDecoration(
                              labelText: 'Asset Category / Type *',
                              border: OutlineInputBorder(),
                            ),
                            items: _assetTypes.map((t) {
                              return DropdownMenuItem(
                                value: t,
                                child: Text('${t['name']} (${t['category']})'),
                              );
                            }).toList(),
                            onChanged: _isEdit ? null : _onTypeChanged,
                            validator: (v) => v == null ? 'Asset Type is required' : null,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Core Specifications ─────────────────────────────────────
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Core Specifications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const Divider(height: 16),
                          TextFormField(
                            controller: _codeCtrl,
                            enabled: !_isEdit,
                            decoration: const InputDecoration(
                              labelText: 'Asset Code / Registration No *',
                              hintText: 'e.g. TN-38-BZ-4500 or MC-001',
                              border: OutlineInputBorder(),
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty) ? 'Asset code is required' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _nameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Asset Name / Description *',
                              hintText: 'e.g. Tata 1618 Tipper, Fiber Decorticator',
                              border: OutlineInputBorder(),
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty) ? 'Asset name is required' : null,
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _modelCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Model / Make',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _serialCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Serial / Engine No',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _locationCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Physical Location / Shed',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  value: _status,
                                  decoration: const InputDecoration(
                                    labelText: 'Lifecycle Status',
                                    border: OutlineInputBorder(),
                                  ),
                                  items: const [
                                    DropdownMenuItem(value: 'Active', child: Text('Active')),
                                    DropdownMenuItem(value: 'Under Maintenance', child: Text('Under Maintenance')),
                                    DropdownMenuItem(value: 'Breakdown', child: Text('Breakdown')),
                                    DropdownMenuItem(value: 'Decommissioned', child: Text('Decommissioned')),
                                    DropdownMenuItem(value: 'Disposed', child: Text('Disposed')),
                                  ],
                                  onChanged: (val) => setState(() => _status = val ?? 'Active'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: _purchaseDate ?? DateTime.now(),
                                      firstDate: DateTime(1990),
                                      lastDate: DateTime.now(),
                                    );
                                    if (picked != null) {
                                      setState(() => _purchaseDate = picked);
                                    }
                                  },
                                  child: InputDecorator(
                                    decoration: const InputDecoration(
                                      labelText: 'Purchase / Acquisition Date',
                                      border: OutlineInputBorder(),
                                      suffixIcon: Icon(Icons.calendar_today),
                                    ),
                                    child: Text(
                                      _purchaseDate != null ? _dateFormat.format(_purchaseDate!) : 'Select Date',
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: _costCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Purchase Cost (₹)',
                                    prefixText: '₹ ',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Dynamic Category Attributes (Decision 05 Option C) ──────
                  if (_formSchema != null) ...[
                    DynamicFormRenderer(
                      key: _dynamicFormKey,
                      schema: _formSchema!,
                      initialValues: _initialDynamicValues,
                    ),
                  ],

                  // ── General Notes ──────────────────────────────────────────
                  Card(
                    margin: const EdgeInsets.only(bottom: 24),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Additional Notes & Remarks', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _notesCtrl,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              hintText: 'Any special remarks or warranty conditions...',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Save Button ────────────────────────────────────────────
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: _isLoading ? null : _handleSave,
                    icon: const Icon(Icons.save),
                    label: Text(
                      _isEdit ? 'SAVE ASSET CHANGES' : 'REGISTER PHYSICAL ASSET',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
    );
  }
}

