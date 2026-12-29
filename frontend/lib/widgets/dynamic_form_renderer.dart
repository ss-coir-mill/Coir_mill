import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/format_service.dart';
import 'form_validation_helper.dart';

class DynamicFormRenderer extends StatefulWidget {
  final Map<String, dynamic> schema;
  final Map<int, dynamic> initialValues;
  final ValueChanged<List<Map<String, dynamic>>>? onValuesChanged;
  final bool embedInCard;
  final String? unsectionedTitle;
  final bool? isSystemAdmin;
  final Widget Function(Map<String, dynamic> field)? customFieldBuilder;

  const DynamicFormRenderer({
    super.key,
    required this.schema,
    this.initialValues = const {},
    this.onValuesChanged,
    this.embedInCard = true,
    this.unsectionedTitle,
    this.isSystemAdmin,
    this.customFieldBuilder,
  });

  @override
  State<DynamicFormRenderer> createState() => DynamicFormRendererState();
}

class DynamicFormRendererState extends State<DynamicFormRenderer> {
  final Map<int, dynamic> _values = {};
  final Map<int, TextEditingController> _controllers = {};
  final Map<int, FocusNode> _focusNodes = {};

  TextEditingController _getController(int fieldId, dynamic initialVal) {
    if (!_controllers.containsKey(fieldId)) {
      _controllers[fieldId] = TextEditingController(text: initialVal != null ? initialVal.toString() : '');
    }
    return _controllers[fieldId]!;
  }

  FocusNode _getFocusNode(int fieldId) {
    if (!_focusNodes.containsKey(fieldId)) {
      _focusNodes[fieldId] = FocusNode();
    }
    return _focusNodes[fieldId]!;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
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

  @override
  void initState() {
    super.initState();
    _values.addAll(widget.initialValues);
    _applySchemaDefaults();
  }

  void _applySchemaDefaults() {
    final sections = (widget.schema['sections'] as List<dynamic>?) ?? [];
    final unsectioned = (widget.schema['unsectioned_fields'] as List<dynamic>?) ?? [];
    final List<dynamic> allFields = [];
    for (final s in sections) {
      final sec = s['section'];
      if (sec is Map<String, dynamic> && !_isAssetOnlySection(sec)) continue;
      final fields = (s['fields'] as List<dynamic>?) ?? [];
      allFields.addAll(fields.where(_isAssetOnlyField));
    }
    allFields.addAll(unsectioned.where(_isAssetOnlyField));

    for (final f in allFields) {
      if (f is! Map) continue;
      final int fieldId = f['id'];
      if (_values.containsKey(fieldId) && _values[fieldId] != null && _values[fieldId].toString().trim().isNotEmpty) {
        continue;
      }
      final rawDef = f['default_value'];
      if (rawDef != null && rawDef.toString().trim().isNotEmpty) {
        final String defStr = rawDef.toString().trim();
        final String type = (f['field_type'] ?? 'text').toString().toLowerCase();
        if (type == 'number' || type == 'integer') {
          _values[fieldId] = int.tryParse(defStr) ?? double.tryParse(defStr);
        } else if (type == 'decimal' || type == 'duration' || type == 'currency' || type == 'percentage') {
          _values[fieldId] = double.tryParse(defStr);
        } else if (type == 'checkbox' || type == 'yes_no') {
          _values[fieldId] = (defStr.toLowerCase() == 'true' || defStr == '1' || defStr.toLowerCase() == 'yes');
        } else {
          _values[fieldId] = defStr;
        }
        if (_controllers.containsKey(fieldId) && _controllers[fieldId]!.text.isEmpty) {
          _controllers[fieldId]!.text = _values[fieldId]?.toString() ?? '';
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant DynamicFormRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final schemaChanged = widget.schema != oldWidget.schema;
    if (schemaChanged && widget.initialValues.isEmpty) {
      _values.clear();
      for (final c in _controllers.values) {
        c.clear();
      }
    }
    if (widget.initialValues.isNotEmpty && (widget.initialValues != oldWidget.initialValues || _values.isEmpty)) {
      _values.addAll(widget.initialValues);
      for (final entry in widget.initialValues.entries) {
        if (_controllers.containsKey(entry.key)) {
          final node = _focusNodes[entry.key];
          if (node == null || !node.hasFocus) {
            final str = entry.value?.toString() ?? '';
            if (_controllers[entry.key]!.text != str) {
              _controllers[entry.key]!.text = str;
            }
          }
        }
      }
    }
    if (schemaChanged || widget.initialValues != oldWidget.initialValues) {
      _applySchemaDefaults();
    }
  }

  bool _isAssetOnlySection(Map<String, dynamic> sec) {
    final code = (sec['section_code'] ?? '').toString().trim().toLowerCase();
    final name = (sec['name'] ?? '').toString().trim().toLowerCase();
    if (code == 'maintenance_specs' ||
        code == 'maintenance' ||
        code == 'core_specs') {
      return false;
    }
    if (name == 'maintenance specifications' ||
        name == 'core specifications') {
      return false;
    }
    return true;
  }

  bool _isAssetOnlyField(dynamic f) {
    if (f is! Map) return false;
    if (f['is_active'] == false) return false;
    final target = (f['target'] ?? 'asset').toString().trim().toLowerCase();
    return target.isEmpty || target == 'asset';
  }

  /// Exports field values in the format required by the backend API.
  List<Map<String, dynamic>> getFormattedValues() {
    final List<Map<String, dynamic>> results = [];
    final sections = (widget.schema['sections'] as List<dynamic>?) ?? [];
    final unsectioned = (widget.schema['unsectioned_fields'] as List<dynamic>?) ?? [];

    final List<dynamic> allFields = [];
    for (final s in sections) {
      final sec = s['section'];
      if (sec is Map<String, dynamic> && !_isAssetOnlySection(sec)) continue;
      final fields = (s['fields'] as List<dynamic>?) ?? [];
      allFields.addAll(fields.where(_isAssetOnlyField));
    }
    allFields.addAll(unsectioned.where(_isAssetOnlyField));

    for (final f in allFields) {
      final int fieldId = f['id'];
      final String fieldType = (f['field_type'] ?? 'text').toString().toLowerCase();
      final dynamic rawVal = _values[fieldId];

      final Map<String, dynamic> item = {'field_def_id': fieldId};

      if (rawVal == null || (rawVal is String && rawVal.trim().isEmpty)) {
        item['value_text'] = null;
        item['value_number'] = null;
        item['value_date'] = null;
        item['value_boolean'] = null;
      } else if (fieldType == 'number' ||
          fieldType == 'integer' ||
          fieldType == 'decimal' ||
          fieldType == 'currency' ||
          fieldType == 'percentage' ||
          fieldType == 'duration') {
        if (rawVal is num) {
          item['value_number'] = rawVal.toDouble();
        } else if (rawVal is String && rawVal.isNotEmpty) {
          item['value_number'] = double.tryParse(rawVal);
        }
      } else if (fieldType == 'date' || fieldType == 'datetime') {
        if (rawVal is DateTime) {
          item['value_date'] = rawVal.toIso8601String();
        } else if (rawVal is String && rawVal.isNotEmpty) {
          item['value_date'] = rawVal;
        }
      } else if (fieldType == 'checkbox' || fieldType == 'yes_no') {
        item['value_boolean'] = rawVal == true;
      } else if (fieldType == 'multi_select' && rawVal is List) {
        item['value_text'] = jsonEncode(rawVal);
      } else {
        item['value_text'] = rawVal.toString();
      }

      results.add(item);
    }

    return results;
  }

  void _updateValue(int fieldDefId, dynamic val, {bool triggerRebuild = true}) {
    _values[fieldDefId] = val;
    if (triggerRebuild) {
      setState(() {});
    }
    if (widget.onValuesChanged != null) {
      widget.onValuesChanged!(getFormattedValues());
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = (widget.schema['sections'] as List<dynamic>?) ?? [];
    final unsectioned = (widget.schema['unsectioned_fields'] as List<dynamic>?) ?? [];

    if (sections.isEmpty && unsectioned.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Render Form Sections ─────────────────────────────────────────────
        ...sections.map((secData) {
          final sec = secData['section'] as Map<String, dynamic>;
          if (!_isAssetOnlySection(sec)) return const SizedBox.shrink();
          final fields = (secData['fields'] as List<dynamic>?) ?? [];
          final activeFields = fields.where(_isAssetOnlyField).toList();

          if (activeFields.isEmpty) return const SizedBox.shrink();

          final bool isCollapsible = sec['is_collapsible'] == true;
          final String title = sec['name'] ?? 'Section';

          if (isCollapsible) {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                initiallyExpanded: sec['is_collapsed_by_default'] != true,
                title: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                childrenPadding: const EdgeInsets.all(16),
                children: activeFields.map((f) => _buildFieldWidget(f)).toList(),
              ),
            );
          } else {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const Divider(height: 16),
                    ...activeFields.map((f) => _buildFieldWidget(f)),
                  ],
                ),
              ),
            );
          }
        }),

        // ── Render Unsectioned Fields Pool ───────────────────────────────────
        if (unsectioned.any(_isAssetOnlyField)) ...[
          if (widget.embedInCard)
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.unsectionedTitle ?? 'Additional Specifications', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const Divider(height: 16),
                    ...unsectioned.where(_isAssetOnlyField).map((f) => _buildFieldWidget(f)),
                  ],
                ),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.unsectionedTitle != null) ...[
                  Text(widget.unsectionedTitle!, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const Divider(height: 16),
                ],
                ...unsectioned.where(_isAssetOnlyField).map((f) => _buildFieldWidget(f)),
              ],
            ),
        ],
      ],
    );
  }

  Widget _buildFieldWidget(Map<String, dynamic> f) {
    final int fieldId = f['id'];
    final String name = f['field_name'] ?? '';
    final String type = (f['field_type'] ?? 'text').toString().toLowerCase();
    final String? unit = f['unit']?.toString();
    final bool isRequired = f['is_required'] == true;
    final bool isProtected = f['is_locked'] == true || f['is_admin_protected'] == true;
    final bool mandatory = isRequired || isProtected;
    final String? src = f['source']?.toString();
    final srcBadge = src != null ? ' [${src[0].toUpperCase()}${src.substring(1)}]' : '';
    final String? help = f['help_text'];
    final dynamic currentVal = _values[fieldId];

    bool isFieldExpiry = f['is_expiry_date'] == true;
    if (!isFieldExpiry && f['validation_rules'] is String && (f['validation_rules'] as String).isNotEmpty) {
      try {
        final vr = jsonDecode(f['validation_rules'] as String);
        if (vr is Map && vr['is_expiry_date'] == true) {
          isFieldExpiry = true;
        }
      } catch (_) {}
    }

    final bool showProtectionUI = widget.isSystemAdmin ?? (
      (() {
        try {
          final cp = Provider.of<CompanyProvider>(context, listen: false);
          if (cp.isCompanyLevelUser || cp.isOrganisationLevelUser || cp.currentCompanyId != null || cp.currentOrgId != null) {
            return false;
          }
          return cp.isSystemLevelScope;
        } catch (_) {
          return false;
        }
      })()
    );

    final label = '$name${unit != null && unit.isNotEmpty ? " ($unit)" : ""}${mandatory ? " *" : ""}$srcBadge${(isProtected && showProtectionUI) ? " (Protected)" : ""}';
    final Widget? protectionSuffix = (isProtected && showProtectionUI)
        ? const Tooltip(
            message: 'Admin Protected Field',
            child: Icon(Icons.lock, size: 16, color: Colors.amber),
          )
        : null;

    switch (type) {
      case 'number':
      case 'integer':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixText: unit,
              suffixIcon: protectionSuffix,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, int.tryParse(v.trim()), triggerRebuild: false),
          ),
        );

      case 'decimal':
      case 'duration':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixText: unit,
              suffixIcon: protectionSuffix,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim()), triggerRebuild: false),
          ),
        );

      case 'currency':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              prefixText: '${FormatService.currencySymbol} ',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim()), triggerRebuild: false),
          ),
        );

      case 'percentage':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              suffixText: '%',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim()), triggerRebuild: false),
          ),
        );

      case 'measurement':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            decoration: InputDecoration(
              labelText: label,
              suffixText: unit,
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'date':
        DateTime? parsedDate;
        if (currentVal is DateTime) {
          parsedDate = currentVal;
        } else if (currentVal is String && currentVal.isNotEmpty) {
          parsedDate = DateTime.tryParse(currentVal);
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FormField<DateTime?>(
            key: ValueKey('date_field_${fieldId}_${parsedDate?.toIso8601String()}'),
            initialValue: parsedDate,
            validator: mandatory ? (v) => v == null ? '$name is required' : null : null,
            builder: (fieldState) => InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: parsedDate ?? DateTime.now(),
                  firstDate: DateTime(1990),
                  lastDate: DateTime(2045),
                );
                if (picked != null) {
                  fieldState.didChange(picked);
                  _updateValue(fieldId, picked);
                }
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: label,
                  helperText: help,
                  errorText: fieldState.errorText,
                  border: OutlineInputBorder(
                    borderSide: isFieldExpiry ? BorderSide(color: Colors.deepOrange.shade300) : const BorderSide(),
                  ),
                  suffixIcon: Icon(
                    isFieldExpiry ? Icons.event_available : Icons.calendar_today,
                    color: isFieldExpiry ? Colors.deepOrange.shade700 : null,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        parsedDate != null ? FormatService.formatDate(parsedDate) : 'Select Date',
                        style: TextStyle(
                          color: parsedDate != null
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (isFieldExpiry)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.deepOrange.shade50,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.deepOrange.shade300),
                        ),
                        child: Text(
                          'Expiry Date',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.deepOrange.shade800,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );

      case 'datetime':
        DateTime? parsedDt;
        if (currentVal is DateTime) {
          parsedDt = currentVal;
        } else if (currentVal is String && currentVal.isNotEmpty) {
          parsedDt = DateTime.tryParse(currentVal);
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FormField<DateTime?>(
            initialValue: parsedDt,
            validator: mandatory ? (v) => v == null ? '$name is required' : null : null,
            builder: (fieldState) => InkWell(
              onTap: () async {
                final datePicked = await showDatePicker(
                  context: context,
                  initialDate: parsedDt ?? DateTime.now(),
                  firstDate: DateTime(1990),
                  lastDate: DateTime(2045),
                );
                if (datePicked == null) return;
                if (!mounted) return;
                final timePicked = await showTimePicker(
                  // ignore: use_build_context_synchronously
                  context: context,
                  initialTime: parsedDt != null ? TimeOfDay.fromDateTime(parsedDt) : TimeOfDay.now(),
                );
                if (timePicked != null) {
                  final combined = DateTime(
                    datePicked.year,
                    datePicked.month,
                    datePicked.day,
                    timePicked.hour,
                    timePicked.minute,
                  );
                  fieldState.didChange(combined);
                  _updateValue(fieldId, combined);
                }
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  label: AppRequiredLabel(
                    '$name${unit != null && unit.isNotEmpty ? " ($unit)" : ""}$srcBadge${(isProtected && showProtectionUI) ? " (Protected)" : ""}',
                    isRequired: mandatory,
                  ),
                  helperText: help,
                  errorText: fieldState.errorText,
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.access_time),
                ),
                child: Text(
                  parsedDt != null ? FormatService.formatDateTime(parsedDt) : 'Select Date & Time',
                  style: TextStyle(
                    color: parsedDt != null
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );

      case 'time':
        final timeStr = currentVal?.toString();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FormField<String?>(
            initialValue: timeStr,
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            builder: (fieldState) => InkWell(
              onTap: () async {
                final picked = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.now(),
                );
                if (picked != null) {
                  final formatted = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                  fieldState.didChange(formatted);
                  _updateValue(fieldId, formatted);
                }
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  label: AppRequiredLabel(
                    '$name${unit != null && unit.isNotEmpty ? " ($unit)" : ""}$srcBadge${(isProtected && showProtectionUI) ? " (Protected)" : ""}',
                    isRequired: mandatory,
                  ),
                  helperText: help,
                  errorText: fieldState.errorText,
                  border: const OutlineInputBorder(),
                  suffixIcon: const Icon(Icons.schedule),
                ),
                child: Text(
                  (timeStr != null && timeStr.isNotEmpty) ? timeStr : 'Select Time',
                  style: TextStyle(
                    color: (timeStr != null && timeStr.isNotEmpty)
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );

      case 'dropdown':
      case 'select':
      case 'lookup':
      case 'choice':
        final List<String> options = _parseOptions(f['options_json'] ?? f['options']);

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DropdownButtonFormField<String>(
            value: options.contains(currentVal?.toString()) ? currentVal?.toString() : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixIcon: protectionSuffix,
              border: const OutlineInputBorder(),
            ),
            items: options
                .map((opt) => DropdownMenuItem(
                      value: opt,
                      child: Text(opt, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (val) => _updateValue(fieldId, val),
            validator: mandatory ? (v) => (v == null || v.isEmpty) ? '$name is required' : null : null,
          ),
        );

      case 'multi_select':
        final List<String> options = _parseOptions(f['options_json'] ?? f['options']);

        List<String> selectedList = [];
        if (currentVal is List) {
          selectedList = currentVal.map((e) => e.toString()).toList();
        } else if (currentVal is String && currentVal.isNotEmpty) {
          try {
            final parsed = jsonDecode(currentVal);
            if (parsed is List) selectedList = parsed.map((e) => e.toString()).toList();
          } catch (_) {
            selectedList = [currentVal];
          }
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FormField<List<String>>(
            key: ValueKey('ms_field_${fieldId}_${selectedList.join(",")}'),
            initialValue: selectedList,
            validator: mandatory ? (v) => (v == null || v.isEmpty) ? '$name is required' : null : null,
            builder: (fieldState) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: options.map((opt) {
                    final isSelected = selectedList.contains(opt);
                    return FilterChip(
                      label: Text(opt),
                      selected: isSelected,
                      onSelected: (selected) {
                        final updated = List<String>.from(selectedList);
                        if (selected) {
                          updated.add(opt);
                        } else {
                          updated.remove(opt);
                        }
                        fieldState.didChange(updated);
                        _updateValue(fieldId, updated);
                      },
                    );
                  }).toList(),
                ),
                if (fieldState.hasError) ...[
                  const SizedBox(height: 4),
                  Text(fieldState.errorText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
                if (help != null) ...[
                  const SizedBox(height: 4),
                  Text(help, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                ],
              ],
            ),
          ),
        );

      case 'checkbox':
        final bool isChecked = currentVal == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: CheckboxListTile(
            title: Text(label),
            subtitle: help != null ? Text(help) : null,
            value: isChecked,
            onChanged: (val) => _updateValue(fieldId, val ?? false),
          ),
        );

      case 'yes_no':
        final bool isYes = currentVal == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Yes')),
                  ButtonSegment(value: false, label: Text('No')),
                ],
                selected: {isYes},
                onSelectionChanged: (val) => _updateValue(fieldId, val.first),
              ),
            ],
          ),
        );

      case 'email':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.email_outlined),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'phone':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.phone_outlined),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'url':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.link),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'asset_picture':
        if (widget.customFieldBuilder != null) {
          return widget.customFieldBuilder!(f);
        }
        return const SizedBox.shrink();

      case 'gps':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            decoration: InputDecoration(
              labelText: label,
              hintText: 'e.g. 11.0168° N, 76.9558° E',
              prefixIcon: const Icon(Icons.my_location),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'multiline':
      case 'long_text':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            maxLines: 3,
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixIcon: protectionSuffix,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );

      case 'text':
      case 'short_text':
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_$fieldId'),
            controller: _getController(fieldId, currentVal),
            focusNode: _getFocusNode(fieldId),
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixIcon: protectionSuffix,
              border: const OutlineInputBorder(),
            ),
            validator: mandatory ? (v) => (v == null || v.trim().isEmpty) ? '$name is required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim(), triggerRebuild: false),
          ),
        );
    }
  }
}
