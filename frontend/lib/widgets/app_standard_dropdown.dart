import 'package:flutter/material.dart';
import 'form_validation_helper.dart';

/// Standard application-wide dropdown widget matching the Designation picker design.
///
/// Provides uniform field chrome (rounded outline border, always-floating label,
/// clean unselected placeholder `'Select <label>'`, optional clear & loading states,
/// single-line ellipsis display) and opens a responsive searchable modal picker
/// dialog supporting search, long wrapping labels, empty/disabled states, and an
/// optional permission-gated Add button.
class AppStandardDropdown<T> extends StatefulWidget {
  final T? value;
  final List<T> items;
  final String Function(T item)? itemLabel;
  final String? Function(T item)? itemSubtitle;
  final bool Function(T a, T b)? itemEquals;
  final String labelText;
  final String? hintText;
  final String? helperText;
  final bool isRequired;
  final bool isDense;
  final bool enabled;
  final bool allowClear;
  final bool isLoading;
  final bool enableSearch;
  final String? emptyMessage;
  final IconData? prefixIcon;
  final ValueChanged<T?>? onChanged;
  final FormFieldValidator<T>? validator;
  final bool canAdd;
  final String? addButtonLabel;
  final Future<void> Function(BuildContext context)? onAddPressed;
  final Key? searchFieldKey;
  final Key? addButtonKey;
  final String? legacyBadgeText;
  final bool showLegacyBadgeIfMissing;

  const AppStandardDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.labelText,
    this.itemLabel,
    this.itemSubtitle,
    this.itemEquals,
    this.hintText,
    this.helperText,
    this.isRequired = false,
    this.isDense = true,
    this.enabled = true,
    this.allowClear = false,
    this.isLoading = false,
    this.enableSearch = true,
    this.emptyMessage,
    this.prefixIcon,
    this.onChanged,
    this.validator,
    this.canAdd = false,
    this.addButtonLabel,
    this.onAddPressed,
    this.searchFieldKey,
    this.addButtonKey,
    this.legacyBadgeText,
    this.showLegacyBadgeIfMissing = false,
  });

  @override
  State<AppStandardDropdown<T>> createState() => _AppStandardDropdownState<T>();
}

class _AppStandardDropdownState<T> extends State<AppStandardDropdown<T>> {
  String _labelOf(T item) =>
      widget.itemLabel != null ? widget.itemLabel!(item) : '$item';

  bool _equals(T a, T b) {
    if (widget.itemEquals != null) return widget.itemEquals!(a, b);
    return a == b;
  }

  T? _resolvedSelection(List<T> allOptions) {
    final val = widget.value;
    if (val == null) return null;
    if (val is String && val.trim().isEmpty) return null;
    for (final item in allOptions) {
      if (_equals(item, val)) return item;
    }
    return val;
  }

  Future<void> _openPicker(
    BuildContext context,
    FormFieldState<T> fieldState,
  ) async {
    if (!widget.enabled || widget.isLoading) return;

    final options = List<T>.from(widget.items);
    final current = _resolvedSelection(options);
    final bool hasMissingCurrent = current != null &&
        !options.any((element) => _equals(element, current));
    if (hasMissingCurrent) {
      options.insert(0, current);
    }

    final result = await showAppStandardPickerDialog<T>(
      context: context,
      labelText: widget.labelText,
      options: options,
      itemLabel: _labelOf,
      itemSubtitle: widget.itemSubtitle,
      itemEquals: _equals,
      currentSelection: current,
      hasLegacyCurrent: hasMissingCurrent && widget.showLegacyBadgeIfMissing,
      legacyBadgeText: widget.legacyBadgeText ?? 'Existing saved value',
      allowClear: widget.allowClear && !widget.isRequired,
      enableSearch: widget.enableSearch,
      emptyMessage: widget.emptyMessage,
      canAdd: widget.canAdd && widget.onAddPressed != null,
      addButtonLabel: widget.addButtonLabel ?? '+ Add ${widget.labelText}',
      searchFieldKey: widget.searchFieldKey,
      addButtonKey: widget.addButtonKey,
    );

    if (!mounted || result == null) return;
    if (result.cleared) {
      fieldState.didChange(null);
      widget.onChanged?.call(null);
      return;
    }
    if (result.triggeredAdd && widget.onAddPressed != null) {
      await widget.onAddPressed!(context);
      return;
    }
    if (result.hasValue) {
      fieldState.didChange(result.value);
      widget.onChanged?.call(result.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _resolvedSelection(widget.items);
    final bool hasSelection = current != null &&
        !(current is String && current.trim().isEmpty);
    final String displayLabel = hasSelection
        ? _labelOf(current)
        : (widget.hintText ?? 'Select ${widget.labelText}');

    final borderRadius = BorderRadius.circular(10);
    final theme = Theme.of(context);
    final baseDecoration = appInputDecoration(
      label: widget.labelText,
      required: widget.isRequired,
      helperText: widget.helperText,
      prefixIcon: widget.prefixIcon != null
          ? Icon(widget.prefixIcon, size: 19)
          : null,
      isDense: widget.isDense,
      border: OutlineInputBorder(borderRadius: borderRadius),
      floatingLabelBehavior: FloatingLabelBehavior.always,
    );

    return FormField<T>(
      key: ValueKey('app_dd_${widget.labelText}_$current'),
      initialValue: current,
      validator: widget.validator != null
          ? (_) => widget.validator!(widget.value)
          : null,
      builder: (fieldState) {
        final effectiveDecoration = baseDecoration.copyWith(
          errorText: fieldState.errorText,
          enabled: widget.enabled,
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.isLoading)
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              if (widget.enabled &&
                  !widget.isLoading &&
                  widget.allowClear &&
                  !widget.isRequired &&
                  hasSelection)
                IconButton(
                  icon: const Icon(Icons.clear, size: 18),
                  tooltip: 'Clear ${widget.labelText}',
                  onPressed: () {
                    fieldState.didChange(null);
                    widget.onChanged?.call(null);
                  },
                ),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  Icons.arrow_drop_down,
                  color: widget.enabled
                      ? theme.iconTheme.color
                      : theme.disabledColor,
                ),
              ),
            ],
          ),
        );

        return InkWell(
          onTap: (widget.enabled && !widget.isLoading)
              ? () => _openPicker(context, fieldState)
              : null,
          borderRadius: borderRadius,
          child: InputDecorator(
            isEmpty: !hasSelection,
            decoration: effectiveDecoration,
            child: Text(
              displayLabel,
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

/// Outcome returned from [showAppStandardPickerDialog].
class AppPickerResult<T> {
  final T? value;
  final bool hasValue;
  final bool cleared;
  final bool triggeredAdd;

  const AppPickerResult.selected(this.value)
      : hasValue = true,
        cleared = false,
        triggeredAdd = false;

  const AppPickerResult.clear()
      : value = null,
        hasValue = false,
        cleared = true,
        triggeredAdd = false;

  const AppPickerResult.add()
      : value = null,
        hasValue = false,
        cleared = false,
        triggeredAdd = true;
}

/// Opens the standardized searchable modal picker dialog shared across dropdowns.
Future<AppPickerResult<T>?> showAppStandardPickerDialog<T>({
  required BuildContext context,
  required String labelText,
  required List<T> options,
  required String Function(T item) itemLabel,
  String? Function(T item)? itemSubtitle,
  bool Function(T a, T b)? itemEquals,
  T? currentSelection,
  bool hasLegacyCurrent = false,
  String legacyBadgeText = 'Existing saved value',
  bool allowClear = false,
  bool enableSearch = true,
  String? emptyMessage,
  bool canAdd = false,
  String? addButtonLabel,
  Key? searchFieldKey,
  Key? addButtonKey,
}) {
  return showDialog<AppPickerResult<T>>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _AppStandardPickerDialog<T>(
      labelText: labelText,
      options: options,
      itemLabel: itemLabel,
      itemSubtitle: itemSubtitle,
      itemEquals: itemEquals ?? (a, b) => a == b,
      currentSelection: currentSelection,
      hasLegacyCurrent: hasLegacyCurrent,
      legacyBadgeText: legacyBadgeText,
      allowClear: allowClear,
      enableSearch: enableSearch,
      emptyMessage: emptyMessage,
      canAdd: canAdd,
      addButtonLabel: addButtonLabel ?? '+ Add $labelText',
      searchFieldKey: searchFieldKey,
      addButtonKey: addButtonKey,
    ),
  );
}

class _AppStandardPickerDialog<T> extends StatefulWidget {
  final String labelText;
  final List<T> options;
  final String Function(T item) itemLabel;
  final String? Function(T item)? itemSubtitle;
  final bool Function(T a, T b) itemEquals;
  final T? currentSelection;
  final bool hasLegacyCurrent;
  final String legacyBadgeText;
  final bool allowClear;
  final bool enableSearch;
  final String? emptyMessage;
  final bool canAdd;
  final String addButtonLabel;
  final Key? searchFieldKey;
  final Key? addButtonKey;

  const _AppStandardPickerDialog({
    required this.labelText,
    required this.options,
    required this.itemLabel,
    required this.itemEquals,
    this.itemSubtitle,
    this.currentSelection,
    this.hasLegacyCurrent = false,
    this.legacyBadgeText = 'Existing saved value',
    this.allowClear = false,
    this.enableSearch = true,
    this.emptyMessage,
    this.canAdd = false,
    required this.addButtonLabel,
    this.searchFieldKey,
    this.addButtonKey,
  });

  @override
  State<_AppStandardPickerDialog<T>> createState() =>
      _AppStandardPickerDialogState<T>();
}

class _AppStandardPickerDialogState<T>
    extends State<_AppStandardPickerDialog<T>> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = widget.options.where((item) {
      if (q.isEmpty) return true;
      final labelMatch = widget.itemLabel(item).toLowerCase().contains(q);
      final sub = widget.itemSubtitle?.call(item)?.toLowerCase() ?? '';
      return labelMatch || sub.contains(q);
    }).toList();

    final current = widget.currentSelection;
    final hasCurrent =
        current != null && !(current is String && current.trim().isEmpty);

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
                    widget.enableSearch
                        ? Icons.search_rounded
                        : Icons.list_alt_rounded,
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
            if (widget.enableSearch)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: TextField(
                  key: widget.searchFieldKey,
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
                  ? SingleChildScrollView(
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
                                ? (widget.emptyMessage ??
                                    'No ${widget.labelText.toLowerCase()} options available.')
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
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (itemCtx, idx) {
                        final option = filtered[idx];
                        final bool isSelected = hasCurrent &&
                            widget.itemEquals(option, current as T);
                        final bool isLegacy =
                            widget.hasLegacyCurrent && isSelected;
                        final String? customSub =
                            widget.itemSubtitle?.call(option);
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          selectedTileColor: Colors.teal.withValues(alpha: 0.08),
                          title: Text(
                            widget.itemLabel(option),
                            softWrap: true,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          subtitle: isLegacy
                              ? Text(
                                  widget.legacyBadgeText,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.orange,
                                  ),
                                )
                              : (customSub != null && customSub.isNotEmpty
                                  ? Text(
                                      customSub,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.grey.shade600,
                                      ),
                                    )
                                  : null),
                          trailing: isSelected
                              ? Icon(
                                  Icons.check_circle,
                                  size: 18,
                                  color: Theme.of(itemCtx).primaryColor,
                                )
                              : null,
                          onTap: () => Navigator.pop(
                            context,
                            AppPickerResult<T>.selected(option),
                          ),
                        );
                      },
                    ),
            ),
            if ((widget.allowClear && hasCurrent) || widget.canAdd) ...[
              const Divider(height: 1),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    if (widget.allowClear && hasCurrent)
                      TextButton(
                        onPressed: () => Navigator.pop(
                          context,
                          AppPickerResult<T>.clear(),
                        ),
                        child: const Text(
                          'Clear',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    const SizedBox(width: 8),
                    if (widget.canAdd)
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: ElevatedButton(
                            key: widget.addButtonKey,
                            onPressed: () => Navigator.pop(
                              context,
                              AppPickerResult<T>.add(),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.teal.shade700,
                              foregroundColor: Colors.white,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.add_circle_outline, size: 18),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    widget.addButtonLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
