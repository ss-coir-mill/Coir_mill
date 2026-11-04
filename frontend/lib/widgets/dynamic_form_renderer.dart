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
  final DateFormat _dateTimeFormat = DateFormat('yyyy-MM-dd HH:mm');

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
  }

  @override
  void didUpdateWidget(covariant DynamicFormRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValues.isNotEmpty && (widget.initialValues != oldWidget.initialValues || _values.isEmpty)) {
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
        // ── Render Form Sections ─────────────────────────────────────────────
        ...sections.map((secData) {
          final sec = secData['section'] as Map<String, dynamic>;
          final fields = (secData['fields'] as List<dynamic>?) ?? [];
          final activeFields = fields.where((f) => f['is_active'] != false).toList();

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
        if (unsectioned.any((f) => f['is_active'] != false)) ...[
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
                  ...unsectioned.where((f) => f['is_active'] != false).map((f) => _buildFieldWidget(f)),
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
    final String type = (f['field_type'] ?? 'text').toString().toLowerCase();
    final String? unit = f['unit']?.toString();
    final bool isRequired = f['is_required'] == true;
    final String? help = f['help_text'];
    final dynamic currentVal = _values[fieldId];

    final label = '$name${unit != null && unit.isNotEmpty ? " ($unit)" : ""}${isRequired ? " *" : ""}';

    switch (type) {
      case 'number':
      case 'integer':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixText: unit,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, int.tryParse(v.trim())),
          ),
        );

      case 'decimal':
      case 'duration':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              suffixText: unit,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim())),
          ),
        );

      case 'currency':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              prefixText: '₹ ',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim())),
          ),
        );

      case 'percentage':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: label,
              suffixText: '%',
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, double.tryParse(v.trim())),
          ),
        );

      case 'measurement':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            decoration: InputDecoration(
              labelText: label,
              suffixText: unit,
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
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
                lastDate: DateTime(2045),
              );
              if (picked != null) {
                _updateValue(fieldId, picked);
              }
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: label,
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

      case 'datetime':
        DateTime? parsedDt;
        if (currentVal is DateTime) {
          parsedDt = currentVal;
        } else if (currentVal is String && currentVal.isNotEmpty) {
          parsedDt = DateTime.tryParse(currentVal);
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InkWell(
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
                _updateValue(fieldId, combined);
              }
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: label,
                helperText: help,
                border: const OutlineInputBorder(),
                suffixIcon: const Icon(Icons.access_time),
              ),
              child: Text(
                parsedDt != null ? _dateTimeFormat.format(parsedDt) : 'Select Date & Time',
                style: TextStyle(color: parsedDt != null ? Colors.black87 : Colors.grey.shade600),
              ),
            ),
          ),
        );

      case 'time':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InkWell(
            onTap: () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.now(),
              );
              if (picked != null) {
                _updateValue(fieldId, '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
              }
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: label,
                helperText: help,
                border: const OutlineInputBorder(),
                suffixIcon: const Icon(Icons.schedule),
              ),
              child: Text(
                currentVal?.toString() ?? 'Select Time',
                style: TextStyle(color: currentVal != null ? Colors.black87 : Colors.grey.shade600),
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
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            items: options.map((opt) => DropdownMenuItem(value: opt, child: Text(opt))).toList(),
            onChanged: (val) => _updateValue(fieldId, val),
            validator: isRequired ? (v) => (v == null || v.isEmpty) ? 'Required' : null : null,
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
          child: Column(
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
                      _updateValue(fieldId, updated);
                    },
                  );
                }).toList(),
              ),
              if (help != null) ...[
                const SizedBox(height: 4),
                Text(help, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
              ],
            ],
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
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.email_outlined),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'phone':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.phone_outlined),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'url':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: label,
              prefixIcon: const Icon(Icons.link),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'gps':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            decoration: InputDecoration(
              labelText: label,
              hintText: 'e.g. 11.0168° N, 76.9558° E',
              prefixIcon: const Icon(Icons.my_location),
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'multiline':
      case 'long_text':
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            maxLines: 3,
            decoration: InputDecoration(
              labelText: label,
              helperText: help,
              border: const OutlineInputBorder(),
            ),
            validator: isRequired ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null : null,
            onChanged: (v) => _updateValue(fieldId, v.trim()),
          ),
        );

      case 'text':
      case 'short_text':
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            key: ValueKey('field_${fieldId}_$currentVal'),
            initialValue: currentVal != null ? currentVal.toString() : '',
            decoration: InputDecoration(
              labelText: label,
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
