import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../screens/config_screen.dart';
import '../screens/payment_account_screen.dart';
import 'form_validation_helper.dart';

/// A robust, reusable dropdown form field for lookups that provides a
/// role-governed "+ Add Value" option at the bottom.
///
/// Features:
/// 1. Only displays "+ Add Value" if the authenticated user has explicit permission
///    (or is SuperAdmin/System Level).
/// 2. Strictly hidden for unauthorized and Read Only users.
/// 3. Seamless contextual navigation to the exact lookup management section
///    in Settings & Config with the Add dialog automatically triggered.
/// 4. Completely preserves the parent form state and inputs via Flutter's route stack.
/// 5. Automatically refreshes lookup data and selects the newly created value on save.
/// 6. Restores the prior selection and state safely if cancelled or backed out.
class ContextualLookupDropdown extends StatefulWidget {
  final String? value;
  final List<String> items;
  final String lookupCategory;
  final String? labelText;
  final String? hintText;
  final ValueChanged<String?>? onChanged;
  final FormFieldValidator<String>? validator;
  final bool isDense;
  final InputDecoration? decoration;
  final bool isExpanded;
  final bool enabled;
  final bool isRequired;
  final Future<void> Function()? onRefreshRequested;

  const ContextualLookupDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.lookupCategory,
    this.labelText,
    this.hintText,
    this.onChanged,
    this.validator,
    this.isDense = true,
    this.decoration,
    this.isExpanded = true,
    this.enabled = true,
    this.isRequired = false,
    this.onRefreshRequested,
  });

  @override
  State<ContextualLookupDropdown> createState() => _ContextualLookupDropdownState();
}

class _ContextualLookupDropdownState extends State<ContextualLookupDropdown> {
  static const String _addValueSentinel = '__CONTEXTUAL_ADD_VALUE_SENTINEL__';

  late List<String> _localItems;
  String? _selectedValue;

  @override
  void initState() {
    super.initState();
    _syncItems();
  }

  @override
  void didUpdateWidget(covariant ContextualLookupDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncItems();
  }

  void _syncItems() {
    _localItems = List<String>.from(widget.items);
    _selectedValue = widget.value;

    if (_selectedValue != null &&
        _selectedValue!.isNotEmpty &&
        !_localItems.contains(_selectedValue!)) {
      _localItems.insert(0, _selectedValue!);
    }
  }

  bool _canAddValue(CompanyProvider company) {
    if (company.isReadOnly) return false;
    if (company.isSuperAdmin) return true;
    return company.hasLookupPermission(widget.lookupCategory, 'create');
  }

  Future<void> _handleNavigateAndAdd(BuildContext context) async {
    final route = _buildLookupRoute(widget.lookupCategory);
    final String? createdName = await Navigator.push<String>(context, route);

    if (createdName != null && createdName.trim().isNotEmpty) {
      final trimmed = createdName.trim();
      final api = Provider.of<ApiService>(context, listen: false);
      try {
        await api.loadAppConfigurationsCache();
      } catch (_) {}

      if (mounted) {
        setState(() {
          if (!_localItems.contains(trimmed)) {
            _localItems.add(trimmed);
          }
          _selectedValue = trimmed;
        });
      }

      widget.onChanged?.call(trimmed);

      if (widget.onRefreshRequested != null) {
        try {
          await widget.onRefreshRequested!();
        } catch (_) {}
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Added and selected "$trimmed"'),
            backgroundColor: Colors.teal,
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  MaterialPageRoute<String> _buildLookupRoute(String category) {
    switch (category) {
      case 'Product Type':
        return MaterialPageRoute<String>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Product Types')),
            body: const ProductTypesTab(autoOpenAdd: true),
          ),
        );
      case 'Job Work Type':
      case 'Job Type':
        return MaterialPageRoute<String>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Job Work Types')),
            body: const JobTypesTab(autoOpenAdd: true),
          ),
        );
      case 'Payment Account':
        return MaterialPageRoute<String>(
          builder: (_) => const PaymentAccountScreen(autoOpenAdd: true),
        );
      default:
        return MaterialPageRoute<String>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text(category)),
            body: AppConfigList(category: category, autoOpenAdd: true),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final canAdd = widget.enabled && _canAddValue(company);

    // Build unique list of items
    final uniqueItems = <String>[];
    for (final item in _localItems) {
      if (!uniqueItems.contains(item)) {
        uniqueItems.add(item);
      }
    }

    if (_selectedValue != null &&
        _selectedValue!.isNotEmpty &&
        !uniqueItems.contains(_selectedValue!)) {
      uniqueItems.insert(0, _selectedValue!);
    }

    final dropdownItems = <DropdownMenuItem<String>>[];

    for (final item in uniqueItems) {
      dropdownItems.add(
        DropdownMenuItem<String>(
          value: item,
          child: Text(item, overflow: TextOverflow.ellipsis),
        ),
      );
    }

    if (canAdd) {
      dropdownItems.add(
        DropdownMenuItem<String>(
          value: _addValueSentinel,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: Color(0xFFE0E0E0), width: 1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.add_circle_outline, size: 18, color: Colors.teal),
                SizedBox(width: 8),
                Text(
                  '+ Add Value',
                  style: TextStyle(
                    color: Colors.teal,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final baseDecoration = widget.decoration ??
        InputDecoration(
          labelText: widget.labelText,
          hintText: widget.hintText ??
              (widget.labelText != null ? 'Select ${widget.labelText}' : null),
          border: const OutlineInputBorder(),
          isDense: widget.isDense,
        );
    final effectiveDecoration = widget.isRequired
        ? withRequiredDecoration(
            baseDecoration,
            label: widget.labelText,
            required: true,
            hintText: widget.hintText ?? baseDecoration.hintText,
          )
        : baseDecoration;

    return DropdownButtonFormField<String>(
      value: (_selectedValue != null && uniqueItems.contains(_selectedValue))
          ? _selectedValue
          : null,
      items: dropdownItems,
      decoration: effectiveDecoration,
      isExpanded: widget.isExpanded,
      validator: widget.validator,
      onChanged: widget.enabled
          ? (selectedVal) {
              if (selectedVal == _addValueSentinel) {
                _handleNavigateAndAdd(context);
                return;
              }
              setState(() {
                _selectedValue = selectedVal;
              });
              widget.onChanged?.call(selectedVal);
            }
          : null,
    );
  }
}
