import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class DynamicFormRenderer extends StatefulWidget {
  final Map<String, dynamic> schema;
  final Map<int, dynamic> initialValues;
  final ValueChanged<List<Map<String, dynamic>>>? onValuesChanged;

  const DynamicFormRenderer({
    super.key,
    required this.schema,
    this.initialValues = const {},
    this.onValuesChanged,
  });

  @override
  State<DynamicFormRenderer> createState() => DynamicFormRendererState();
}

class DynamicFormRendererState extends State<DynamicFormRenderer> {
  final Map<int, dynamic> _values = {};
  final DateFormat _dateFormat = DateFormat('yyyy-MM-dd');

  @override
  void initState() {
    super.initState();
    _values.addAll(widget.initialValues);
  }

  @override
  void didUpdateWidget(covariant DynamicFormRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValues != oldWidget.initialValues) {
      _values.addAll(widget.initialValues);
    }
  }

  /// Exports field values in the format required by the backend API.
  List<Map<String, dynamic>> getFormattedValues() {
    final List<Map<String, dynamic>> results = [];
    final sections = (widget.schema['sections'] as List<dynamic>?) ?? [];
    final unsectioned = (widget.schema['unsectioned_fields'] as List<dynamic>?) ?? [];

    final List<dynamic> allFields = [];
    for (final s in sections) {
      final fields = (s['fields'] as List<dynamic>?) ?? [];
      allFields.addAll(fields);
    }
    allFields.addAll(unsectioned);

    for (final f in allFields) {
      final int fieldId = f['id'];
      final String fieldType = f['field_type'] ?? 'text';
      final dynamic rawVal = _values[fieldId];

      if (rawVal == null) continue;

      final Map<String, dynamic> item = {'field_def_id': fieldId};

      if (fieldType == 'number' || fieldType == 'decimal' || fieldType == 'currency') {
        if (rawVal is num) {
          item['value_number'] = rawVal.toDouble();
        } else if (rawVal is String) {
          item['value_number'] = double.tryParse(rawVal);
        }
      } else if (fieldType == 'date') {
        if (rawVal is DateTime) {
          item['value_date'] = rawVal.toIso8601String();
        } else if (rawVal is String && rawVal.isNotEmpty) {
          item['value_date'] = rawVal;
        }
      } else if (fieldType == 'checkbox' || fieldType == 'yes_no') {
        item['value_boolean'] = rawVal == true;
      } else {
        item['value_text'] = rawVal.toString();
      }

      results.add(item);
    }

    return results;
  }

  void _updateValue(int fieldDefId, dynamic val) {
    setState(() {
      _values[fieldDefId] = val;
    });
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
        // ── Render Configurable Sections (Decision 05: Option C) ─────────────
        ...sections.map((s) {
          final sec = s['section'] as Map<String, dynamic>;
          final fields = (s['fields'] as List<dynamic>?) ?? [];
          final bool isCollapsible = sec['is_collapsible'] == true;
          final bool initiallyExpanded = !(sec['is_collapsed_by_default'] == true);

          if (fields.isEmpty) return const SizedBox.shrink();

          if (isCollapsible) {
            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                initiallyExpanded: initiallyExpanded,
                title: Text(
                  sec['name'] ?? 'Section',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                childrenPadding: const EdgeInsets.all(16),
                children: fields.map((f) => _buildFieldWidget(f)).toList(),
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
                    Text(
                      sec['name'] ?? 'Section',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const Divider(height: 16),
                    ...fields.map((f) => _buildFieldWidget(f)),
                  ],
                ),
              ),
            );
          }
        }),

        // ── Render Unsectioned Fields Pool ───────────────────────────────────
        if (unsectioned.isNotEmpty) ...[
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Additional Specifications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const Divider(height: 16),
                  ...unsectioned.map((f) => _buildFieldWidget(f)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFieldWidget(Map<String, dynamic> f) {
    final int fieldId = f['id'];
    final String name = f['field_name'] ?? '';
    final String type = f['field_type'] ?? 'text';
    final bool isRequired = f['is_required'] == true;
    final String? help = f['help_text'];
    final dynamic currentVal = _values[fieldId];

    switch (type) {
      case 'number':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: '$name${isRequired ? " *" : ""}',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, int.tryParse(v.trim())),
          ),
        );

      case 'decimal':
      case 'currency':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '$name${isRequired ? " *" : ""}',
              prefixText: type == 'currency' ? '₹ ' : null,
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim())),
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
          child: InkWell(
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: parsedDate ?? DateTime.now(),
                firstDate: DateTime(1990),
                lastDate: DateTime(2040),
              );
              if (picked != null) {
                _updateValue(fieldId, picked);
              }
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: '$name${isRequired ? " *" : ""}',
                helperText: help,
                border: const OutlineInputBorder(),
                suffixIcon: const Icon(Icons.calendar_today),
              ),
              child: Text(
                parsedDate != null ? _dateFormat.format(parsedDate) : 'Select Date',
                style: TextStyle(color: parsedDate != null ? Colors.black87 : Colors.grey.shade600),
              ),
            ),
          ),
        );

      case 'dropdown':
        List<String> options = [];
        if (f['options_json'] != null && f['options_json'].toString().isNotEmpty) {
          try {
            final parsed = jsonDecode(f['options_json']);
            if (parsed is List) {
              options = parsed.map((e) => e.toString()).toList();
            }
          } catch (_) {}
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DropdownButtonFormField<String>(
            value: options.contains(currentVal?.toString()) ? currentVal?.toString() : null,
            decoration: InputDecoration(
              labelText: '$name${isRequired ? " *" : ""}',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            items: options.map((opt) => DropdownMenuItem(value: opt, child: Text(opt))).toList(),
            onChanged: (val) => _updateValue(fieldId, val),
            validator: isRequired ? (v) => (v == null || v.isEmpty) ? 'Required' : null : null,
          ),
        );

      case 'checkbox':
        final bool isChecked = currentVal == true;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: CheckboxListTile(
            title: Text('$name${isRequired ? " *" : ""}'),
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
              Expanded(child: Text('$name${isRequired ? " *" : ""}', style: const TextStyle(fontSize: 15))),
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

      case 'multiline':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            initialValue: currentVal != null ? currentVal.toString() : '',
            maxLines: 3,
            decoration: InputDecoration(
              labelText: '$name${isRequired ? " *" : ""}',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'text':
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            initialValue: currentVal != null ? currentVal.toString() : '',
            decoration: InputDecoration(
              labelText: '$name${isRequired ? " *" : ""}',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );
    }
  }
}

