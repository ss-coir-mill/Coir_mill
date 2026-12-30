import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import '../screens/config_screen.dart';
import '../screens/payment_account_screen.dart';
import 'app_standard_dropdown.dart';
import 'form_validation_helper.dart';

/// A robust, reusable searchable dropdown form field for lookups that provides
/// a role-governed "+ Add Value" action in its picker dialog footer.
///
/// Features:
/// 1. Uses the application-wide Designation dropdown design (rounded border,
///    always-floating label, clean placeholder, searchable picker modal).
/// 2. Only displays "+ Add Value" if the authenticated user has explicit permission
///    (or is SuperAdmin/System Level). Strictly hidden for Read Only/unauthorized users.
/// 3. Navigates cleanly to the exact Settings & Config lookup screen while preserving
///    parent form inputs via Flutter's route stack, then refreshes and selects the new value.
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
  State<ContextualLookupDropdown> createState() =>
      _ContextualLookupDropdownState();
}

class _ContextualLookupDropdownState extends State<ContextualLookupDropdown> {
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
    if (company.isSuperAdmin || company.hasSuperAdminAuthority) return true;
    return company.hasLookupPermission(widget.lookupCategory, 'create');
  }

  Future<void> _handleNavigateAndAdd(
    BuildContext context,
    FormFieldState<String> fieldState,
  ) async {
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
        fieldState.didChange(trimmed);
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
          builder: (_) => const PaymentAccountScreen(autoOpenAdd: true, showAppBar: true),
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

  Future<void> _openPicker(
    BuildContext context,
    FormFieldState<String> fieldState,
    List<String> uniqueItems,
    bool canAdd,
  ) async {
    if (!widget.enabled) return;
    final label = (widget.labelText != null && widget.labelText!.trim().isNotEmpty)
        ? widget.labelText!.trim()
        : widget.lookupCategory;
    final current =
        (_selectedValue != null && uniqueItems.contains(_selectedValue))
            ? _selectedValue
            : null;
    final catSlug = widget.lookupCategory.toLowerCase().replaceAll(' ', '_');

    final result = await showAppStandardPickerDialog<String>(
      context: context,
      labelText: label,
      options: uniqueItems,
      itemLabel: (v) => v,
      currentSelection: current,
      allowClear: false,
      enableSearch: true,
      canAdd: canAdd,
      addButtonLabel: '+ Add Value',
      searchFieldKey: Key('contextual_lookup_search_$catSlug'),
      addButtonKey: Key('contextual_lookup_add_$catSlug'),
    );

    if (!mounted || result == null) return;
    if (result.triggeredAdd) {
      await _handleNavigateAndAdd(context, fieldState);
      return;
    }
    if (result.hasValue) {
      final selectedVal = result.value;
      setState(() {
        _selectedValue = selectedVal;
      });
      fieldState.didChange(selectedVal);
      widget.onChanged?.call(selectedVal);
    }
  }

  @override
  Widget build(BuildContext context) {
    final company = Provider.of<CompanyProvider>(context);
    final canAdd = widget.enabled && _canAddValue(company);

    final uniqueItems = <String>[];
    for (final item in _localItems) {
      final clean = item.trim();
      if (clean.isNotEmpty && !uniqueItems.contains(clean)) {
        uniqueItems.add(clean);
      }
    }

    if (_selectedValue != null &&
        _selectedValue!.isNotEmpty &&
        !uniqueItems.contains(_selectedValue!)) {
      uniqueItems.insert(0, _selectedValue!);
    }

    final borderRadius = BorderRadius.circular(10);
    final effectiveLabel = widget.labelText ?? widget.decoration?.labelText;
    final baseDecoration = widget.decoration != null
        ? InputDecoration(
            label: widget.decoration!.label,
            labelText: widget.decoration!.label == null
                ? effectiveLabel
                : null,
            helperText: widget.decoration!.helperText,
            prefixIcon: widget.decoration!.prefixIcon,
            suffixIcon: widget.decoration!.suffixIcon,
            isDense: widget.isDense,
            contentPadding: widget.decoration!.contentPadding,
            filled: widget.decoration!.filled,
            fillColor: widget.decoration!.fillColor,
            border: widget.decoration!.border ??
                OutlineInputBorder(borderRadius: borderRadius),
            floatingLabelBehavior: FloatingLabelBehavior.always,
          )
        : InputDecoration(
            labelText: effectiveLabel,
            border: OutlineInputBorder(borderRadius: borderRadius),
            isDense: widget.isDense,
            floatingLabelBehavior: FloatingLabelBehavior.always,
          );

    final effectiveDecoration = widget.isRequired
        ? withRequiredDecoration(
            baseDecoration,
            label: effectiveLabel,
            required: true,
          )
        : baseDecoration;

    final current =
        (_selectedValue != null && uniqueItems.contains(_selectedValue))
            ? _selectedValue
            : null;
    final bool hasSelection = current != null && current.isNotEmpty;
    final String placeholder = widget.hintText ??
        (effectiveLabel != null && effectiveLabel.trim().isNotEmpty
            ? 'Select $effectiveLabel'
            : 'Select ${widget.lookupCategory}');

    return FormField<String>(
      key: ValueKey('ctx_lookup_${widget.lookupCategory}_$current'),
      initialValue: current,
      validator: widget.validator != null
          ? (_) => widget.validator!(
                (_selectedValue != null && uniqueItems.contains(_selectedValue))
                    ? _selectedValue
                    : null,
              )
          : null,
      builder: (fieldState) {
        final theme = Theme.of(context);
        final decorated = effectiveDecoration.copyWith(
          errorText: fieldState.errorText,
          enabled: widget.enabled,
          suffixIcon: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Icon(
              Icons.arrow_drop_down,
              color: widget.enabled
                  ? theme.iconTheme.color
                  : theme.disabledColor,
            ),
          ),
        );

        return InkWell(
          onTap: widget.enabled
              ? () => _openPicker(context, fieldState, uniqueItems, canAdd)
              : null,
          borderRadius: borderRadius,
          child: InputDecorator(
            isEmpty: !hasSelection,
            decoration: decorated,
            child: Text(
              hasSelection ? current : placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                color: !widget.enabled
                    ? theme.disabledColor
                    : (hasSelection
                        ? theme.colorScheme.onSurface
                        : Colors.grey.shade600),
              ),
            ),
          ),
        );
      },
    );
  }
}
