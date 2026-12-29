import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/company_provider.dart';
import '../services/api_service.dart';
import 'form_validation_helper.dart';

/// A reusable searchable lookup dropdown backed by centralized AppConfiguration lookups.
///
/// Features:
/// - Searchable modal selector working consistently across Web, Windows, and Android.
/// - Preserves any existing legacy or inactive [value] during edit without data loss.
/// - Permission-gated "+ Add ..." action that navigates directly to the dedicated
///   Settings & Config lookup screen, refreshes the centralized lookup list on return,
///   and auto-selects newly created values without resetting parent form fields.
class SearchableLookupDropdown extends StatefulWidget {
  final String? value;
  final List<String> items;
  final String lookupCategory;
  final String labelText;
  final String? hintText;
  final String? helperText;
  final String? addButtonLabel;
  final Future<String?> Function(BuildContext context)? onAddPressed;
  final Future<List<String>> Function()? onRefreshRequested;
  final ValueChanged<String?>? onChanged;
  final FormFieldValidator<String>? validator;
  final bool isRequired;
  final bool isDense;
  final bool enabled;
  final bool allowClear;

  const SearchableLookupDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.lookupCategory,
    required this.labelText,
    this.hintText,
    this.helperText,
    this.addButtonLabel,
    this.onAddPressed,
    this.onRefreshRequested,
    this.onChanged,
    this.validator,
    this.isRequired = false,
    this.isDense = true,
    this.enabled = true,
    this.allowClear = true,
  });

  @override
  State<SearchableLookupDropdown> createState() =>
      _SearchableLookupDropdownState();
}

class _SearchableLookupDropdownState extends State<SearchableLookupDropdown> {
  late List<String> _items;
  String? _selected;

  @override
  void initState() {
    super.initState();
    _syncFromWidget();
  }

  @override
  void didUpdateWidget(covariant SearchableLookupDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFromWidget();
  }

  void _syncFromWidget() {
    final seen = <String>{};
    _items = [];
    for (final raw in widget.items) {
      final clean = raw.trim();
      if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
        _items.add(clean);
      }
    }
    final cur = widget.value?.trim();
    _selected = (cur != null && cur.isNotEmpty) ? cur : null;
  }

  bool _canAddValue(CompanyProvider cp) {
    if (cp.isReadOnly) return false;
    if (cp.isSuperAdmin || cp.hasSuperAdminAuthority) return true;
    return cp.hasLookupPermission(widget.lookupCategory, 'create');
  }

  Future<void> _openPicker(
    BuildContext context,
    FormFieldState<String> fieldState,
  ) async {
    if (!widget.enabled) return;
    final cp = Provider.of<CompanyProvider>(context, listen: false);
    final canAdd = _canAddValue(cp);

    // Build merged options list (active master list + any legacy selected value)
    final allOptions = List<String>.from(_items);
    final current = _selected;
    final bool hasLegacyCurrent = current != null &&
        current.isNotEmpty &&
        !allOptions.any((e) => e.toLowerCase() == current.toLowerCase());
    if (hasLegacyCurrent) {
      allOptions.insert(0, current);
    }

    const String addSentinel = '__TRIGGER_ADD_LOOKUP__';
    const String clearSentinel = '__TRIGGER_CLEAR_LOOKUP__';

    final String? result = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => _SearchableLookupPickerDialog(
        labelText: widget.labelText,
        lookupCategory: widget.lookupCategory,
        options: allOptions,
        currentSelection: current,
        hasLegacyCurrent: hasLegacyCurrent,
        allowClear: widget.allowClear && !widget.isRequired,
        canAdd: canAdd && widget.onAddPressed != null,
        addButtonLabel: widget.addButtonLabel ?? '+ Add ${widget.labelText}',
        addSentinel: addSentinel,
        clearSentinel: clearSentinel,
      ),
    );

    if (!mounted || result == null) return;

    if (result == clearSentinel) {
      setState(() => _selected = null);
      fieldState.didChange('');
      widget.onChanged?.call('');
      return;
    }

    if (result == addSentinel && widget.onAddPressed != null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final api = Provider.of<ApiService>(context, listen: false);
      final createdName = await widget.onAddPressed!(context);
      if (!mounted) return;
      try {
        await api.loadAppConfigurationsCache();
      } catch (_) {}
      if (widget.onRefreshRequested != null) {
        try {
          final refreshed = await widget.onRefreshRequested!();
          if (mounted && refreshed.isNotEmpty) {
            final seen = <String>{};
            _items = [];
            for (final raw in refreshed) {
              final clean = raw.trim();
              if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
                _items.add(clean);
              }
            }
          }
        } catch (_) {}
      }
      if (createdName != null && createdName.trim().isNotEmpty) {
        final trimmed = createdName.trim();
        if (!_items.any((e) => e.toLowerCase() == trimmed.toLowerCase())) {
          _items.add(trimmed);
        }
        setState(() => _selected = trimmed);
        fieldState.didChange(trimmed);
        widget.onChanged?.call(trimmed);
        if (messenger != null) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Selected ${widget.labelText}: "$trimmed"'),
              backgroundColor: Colors.teal,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } else {
        setState(() {});
      }
      return;
    }

    setState(() => _selected = result);
    fieldState.didChange(result);
    widget.onChanged?.call(result);
  }

  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(10);
    final baseDecoration = appInputDecoration(
      label: widget.labelText,
      required: widget.isRequired,
      helperText: widget.helperText,
      border: OutlineInputBorder(borderRadius: borderRadius),
      floatingLabelBehavior: FloatingLabelBehavior.always,
    ).copyWith(
      isDense: widget.isDense,
    );

    return FormField<String>(
      key: ValueKey('formfield_${widget.lookupCategory}_$_selected'),
      initialValue: _selected ?? '',
      validator: widget.validator,
      builder: (fieldState) {
        final hasSelection = (_selected ?? '').isNotEmpty;
        final placeholder = (widget.hintText != null && widget.hintText!.trim().isNotEmpty)
            ? widget.hintText!
            : 'Select ${widget.labelText}';
        final decorated = baseDecoration.copyWith(
          errorText: fieldState.errorText,
          enabled: widget.enabled,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.enabled &&
                  widget.allowClear &&
                  !widget.isRequired &&
                  hasSelection)
                IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  tooltip: 'Clear ${widget.labelText}',
                  onPressed: () {
                    setState(() => _selected = null);
                    fieldState.didChange('');
                    widget.onChanged?.call('');
                  },
                ),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  Icons.arrow_drop_down,
                  color: widget.enabled
                      ? Theme.of(context).iconTheme.color
                      : Theme.of(context).disabledColor,
                ),
              ),
            ],
          ),
        );
        return InkWell(
          onTap: widget.enabled ? () => _openPicker(context, fieldState) : null,
          borderRadius: borderRadius,
          child: InputDecorator(
            isEmpty: !hasSelection,
            decoration: decorated,
            child: Text(
              hasSelection ? _selected! : placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                color: !widget.enabled
                    ? Theme.of(context).disabledColor
                    : (hasSelection
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.grey.shade600),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SearchableLookupPickerDialog extends StatefulWidget {
  final String labelText;
  final String lookupCategory;
  final List<String> options;
  final String? currentSelection;
  final bool hasLegacyCurrent;
  final bool allowClear;
  final bool canAdd;
  final String addButtonLabel;
  final String addSentinel;
  final String clearSentinel;

  const _SearchableLookupPickerDialog({
    required this.labelText,
    required this.lookupCategory,
    required this.options,
    required this.currentSelection,
    required this.hasLegacyCurrent,
    required this.allowClear,
    required this.canAdd,
    required this.addButtonLabel,
    required this.addSentinel,
    required this.clearSentinel,
  });

  @override
  State<_SearchableLookupPickerDialog> createState() =>
      _SearchableLookupPickerDialogState();
}

class _SearchableLookupPickerDialogState
    extends State<_SearchableLookupPickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = widget.options
        .where((item) => q.isEmpty || item.toLowerCase().contains(q))
        .toList();
    final current = widget.currentSelection;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: Theme.of(context).primaryColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Select ${widget.labelText}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.pop(context, null),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: TextField(
                key: Key(
                  'searchable_lookup_search_${widget.lookupCategory.toLowerCase().replaceAll(' ', '_')}',
                ),
                controller: _searchCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 19),
                  hintText: 'Search ${widget.labelText}...',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        )
                      : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 28,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.inbox_outlined,
                            size: 36,
                            color: Colors.grey.shade400,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            widget.options.isEmpty
                                ? 'No ${widget.labelText.toLowerCase()}s configured yet.'
                                : 'No matching ${widget.labelText.toLowerCase()} found.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: filtered.length,
                      separatorBuilder: (context, index) => const Divider(height: 1),
                      itemBuilder: (itemCtx, idx) {
                        final option = filtered[idx];
                        final bool isSelected = current != null &&
                            option.toLowerCase() == current.toLowerCase();
                        final bool isLegacy = widget.hasLegacyCurrent &&
                            option.toLowerCase() == current!.toLowerCase();
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          selectedTileColor: Colors.teal.withValues(
                            alpha: 0.08,
                          ),
                          title: Text(
                            option,
                            softWrap: true,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          subtitle: isLegacy
                              ? const Text(
                                  'Existing saved value',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.orange,
                                  ),
                                )
                              : null,
                          trailing: isSelected
                              ? Icon(
                                  Icons.check_circle,
                                  size: 18,
                                  color: Theme.of(itemCtx).primaryColor,
                                )
                              : null,
                          onTap: () => Navigator.pop(context, option),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  if (widget.allowClear &&
                      current != null &&
                      current.isNotEmpty)
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(context, widget.clearSentinel),
                      child: const Text(
                        'Clear',
                        style: TextStyle(color: Colors.red),
                      ),
                    ),
                  const Spacer(),
                  if (widget.canAdd)
                    ElevatedButton.icon(
                      key: Key(
                        'searchable_lookup_add_${widget.lookupCategory.toLowerCase().replaceAll(' ', '_')}',
                      ),
                      onPressed: () =>
                          Navigator.pop(context, widget.addSentinel),
                      icon: const Icon(Icons.add_circle_outline, size: 18),
                      label: Text(widget.addButtonLabel),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
