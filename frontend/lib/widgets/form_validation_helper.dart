import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Shared required-field label widget rendering a crisp red asterisk (`*`)
/// before and during input without overflowing narrow viewports.
class AppRequiredLabel extends StatelessWidget {
  final String text;
  final bool isRequired;
  final TextStyle? style;

  const AppRequiredLabel(
    this.text, {
    super.key,
    this.isRequired = true,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    if (!isRequired) {
      return Text(
        text,
        style: style,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      );
    }
    return Text.rich(
      TextSpan(
        text: text,
        style: style,
        children: const [
          TextSpan(
            text: ' *',
            style: TextStyle(
              color: Color(0xFFC62828),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Compact legend shown at the top of forms/dialogs to explain the red `*`.
class AppRequiredLegend extends StatelessWidget {
  final String text;

  const AppRequiredLegend({
    super.key,
    this.text = 'Indicates required field',
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          '*',
          style: TextStyle(
            color: Color(0xFFC62828),
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).hintColor,
            ),
          ),
        ),
      ],
    );
  }
}

/// Helper to construct an [InputDecoration] with consistent required `*` label,
/// placeholder hint, multi-line error display, and optional borders/icons.
InputDecoration appInputDecoration({
  required String label,
  bool required = false,
  String? hintText,
  String? helperText,
  String? errorText,
  String? prefixText,
  String? suffixText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  bool isDense = true,
  EdgeInsetsGeometry? contentPadding,
  bool alignLabelWithHint = false,
  bool filled = true,
  Color? fillColor,
  InputBorder? border,
  FloatingLabelBehavior? floatingLabelBehavior,
}) {
  return InputDecoration(
    label: AppRequiredLabel(label, isRequired: required),
    hintText: hintText,
    helperText: helperText,
    errorText: errorText,
    prefixText: prefixText,
    suffixText: suffixText,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    isDense: isDense,
    contentPadding: contentPadding,
    alignLabelWithHint: alignLabelWithHint,
    filled: filled,
    fillColor: fillColor,
    floatingLabelBehavior: floatingLabelBehavior,
    errorMaxLines: 3,
    helperMaxLines: 2,
    border: border ?? OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  );
}

/// Converts an existing [InputDecoration] into a required-marked decoration
/// cleanly, stripping `labelText` to avoid Flutter's mutual-exclusion assertion.
InputDecoration withRequiredDecoration(
  InputDecoration base, {
  String? label,
  bool required = true,
  String? hintText,
}) {
  final effectiveLabel = label ?? base.labelText;
  return InputDecoration(
    icon: base.icon,
    iconColor: base.iconColor,
    label: effectiveLabel != null
        ? AppRequiredLabel(effectiveLabel, isRequired: required, style: base.labelStyle)
        : base.label,
    floatingLabelStyle: base.floatingLabelStyle,
    helperText: base.helperText,
    helperStyle: base.helperStyle,
    helperMaxLines: base.helperMaxLines ?? 2,
    hintText: hintText ?? base.hintText,
    hintStyle: base.hintStyle,
    hintMaxLines: base.hintMaxLines,
    errorText: base.errorText,
    errorStyle: base.errorStyle,
    errorMaxLines: base.errorMaxLines ?? 3,
    floatingLabelBehavior: base.floatingLabelBehavior,
    isCollapsed: base.isCollapsed,
    isDense: base.isDense,
    contentPadding: base.contentPadding,
    prefixIcon: base.prefixIcon,
    prefixIconConstraints: base.prefixIconConstraints,
    prefix: base.prefix,
    prefixText: base.prefixText,
    prefixStyle: base.prefixStyle,
    suffixIcon: base.suffixIcon,
    suffixIconConstraints: base.suffixIconConstraints,
    suffix: base.suffix,
    suffixText: base.suffixText,
    suffixStyle: base.suffixStyle,
    counter: base.counter,
    counterText: base.counterText,
    filled: base.filled,
    fillColor: base.fillColor,
    focusColor: base.focusColor,
    hoverColor: base.hoverColor,
    errorBorder: base.errorBorder,
    focusedBorder: base.focusedBorder,
    focusedErrorBorder: base.focusedErrorBorder,
    disabledBorder: base.disabledBorder,
    enabledBorder: base.enabledBorder,
    border: base.border ?? OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    enabled: base.enabled,
    semanticCounterText: base.semanticCounterText,
    alignLabelWithHint: base.alignLabelWithHint,
    constraints: base.constraints,
  );
}

/// Reusable field validators across SSMS forms and dialogs.
class AppValidators {
  static String? requiredText(String? value, String fieldName) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    return null;
  }

  static String? requiredDropdown<T>(T? value, String fieldName) {
    if (value == null) return 'Please select $fieldName';
    if (value is String && value.trim().isEmpty) {
      return 'Please select $fieldName';
    }
    return null;
  }

  static String? requiredDate(DateTime? value, String fieldName) {
    if (value == null) return 'Please select $fieldName';
    return null;
  }

  static String? numberField(
    String? value,
    String fieldName, {
    bool required = true,
    bool allowZero = false,
    bool allowNegative = false,
    double? max,
  }) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? '$fieldName is required' : null;
    }
    final parsed = double.tryParse(trimmed);
    if (parsed == null) {
      return 'Enter a valid $fieldName';
    }
    if (!allowNegative && parsed < 0) {
      return '$fieldName cannot be negative';
    }
    if (!allowZero && !allowNegative && parsed <= 0) {
      return '$fieldName must be greater than zero';
    }
    if (max != null && parsed > max) {
      return '$fieldName cannot exceed ${max.toStringAsFixed(2)}';
    }
    return null;
  }

  static String? gstin(String? value, {bool required = false}) {
    final trimmed = (value ?? '').trim().toUpperCase();
    if (trimmed.isEmpty) {
      return required ? 'GSTIN is required' : null;
    }
    final regex = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$');
    if (!regex.hasMatch(trimmed)) {
      return 'Enter a valid 15-character GSTIN';
    }
    return null;
  }

  static String? phone(String? value, {bool required = false}) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return required ? 'Phone number is required' : null;
    }
    final digitsOnly = trimmed.replaceAll(RegExp(r'[\s\-\(\)+]'), '');
    if (digitsOnly.length < 7 || digitsOnly.length > 15 || !RegExp(r'^\d+$').hasMatch(digitsOnly)) {
      return 'Enter a valid phone number';
    }
    return null;
  }

  static String? email(String? value, {bool required = false}) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return required ? 'Email is required' : null;
    }
    final regex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
    if (!regex.hasMatch(trimmed)) {
      return 'Enter a valid email address';
    }
    return null;
  }
}

/// Optional custom validator registration for non-[FormField] controls
/// (such as custom chip selectors or composite sections) so they participate
/// in counting, summary text, focusing, and scrolling to first invalid input.
class CustomValidationEntry {
  final GlobalKey key;
  final FocusNode? focusNode;
  final String? Function() validator;

  CustomValidationEntry({
    required this.key,
    this.focusNode,
    required this.validator,
  });
}

class _InvalidFieldHit {
  final Element element;
  final FocusNode? focusNode;
  final String errorText;
  final double top;
  final double left;

  _InvalidFieldHit({
    required this.element,
    required this.focusNode,
    required this.errorText,
    required this.top,
    required this.left,
  });
}

/// Coordinates form submission validation, invalid field counting,
/// real-time error count updates, and auto-focus + smooth scrolling to
/// the topmost invalid input inside both pages and scrollable dialogs.
class FormValidationCoordinator extends ChangeNotifier {
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  final List<CustomValidationEntry> _customEntries = [];
  final Map<CustomValidationEntry, String?> _customErrors = {};

  bool _hasAttemptedSubmit = false;
  int _errorCount = 0;
  bool _pendingRefresh = false;
  bool _disposed = false;

  bool get hasAttemptedSubmit => _hasAttemptedSubmit;
  int get errorCount => _errorCount;

  AutovalidateMode get autovalidateMode =>
      _hasAttemptedSubmit ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled;

  String get summaryMessage {
    if (!_hasAttemptedSubmit || _errorCount <= 0) return '';
    return 'Please complete the $_errorCount required ${_errorCount == 1 ? 'field' : 'fields'}.';
  }

  void registerCustomEntry(CustomValidationEntry entry) {
    if (!_customEntries.contains(entry)) {
      _customEntries.add(entry);
    }
  }

  void unregisterCustomEntry(CustomValidationEntry entry) {
    _customEntries.remove(entry);
    _customErrors.remove(entry);
  }

  String? customErrorFor(CustomValidationEntry entry) => _customErrors[entry];

  void clearCustomError(CustomValidationEntry entry) {
    if (_customErrors.remove(entry) != null) {
      recountNow();
    }
  }

  void reset() {
    _hasAttemptedSubmit = false;
    _errorCount = 0;
    _customErrors.clear();
    if (!_disposed) notifyListeners();
  }

  /// Validates the entire form and all registered custom entries.
  /// If invalid, sets error states, updates summary count, scrolls to and
  /// focuses the topmost invalid field, and returns `false`.
  Future<bool> validateAndFocus() async {
    _hasAttemptedSubmit = true;
    // Trigger validation on all FormFields inside Form
    formKey.currentState?.validate();

    // Validate custom entries
    for (final entry in _customEntries) {
      _customErrors[entry] = entry.validator();
    }

    final hits = _collectInvalidHits();
    _errorCount = hits.length;
    if (!_disposed) notifyListeners();

    if (hits.isEmpty) return true;

    // Sort top-to-bottom, then left-to-right for predictable focus order
    hits.sort((a, b) {
      final dy = a.top.compareTo(b.top);
      if (dy.abs() > 0 && (a.top - b.top).abs() > 4.0) return dy;
      return a.left.compareTo(b.left);
    });

    final first = hits.first;
    await _focusAndScrollToHit(first);
    return false;
  }

  /// Call inside `Form.onChanged` or custom control changes so the summary count
  /// and banner clear immediately as users fill valid values.
  void onFormChanged() {
    if (!_hasAttemptedSubmit || _disposed) return;
    if (_pendingRefresh) return;
    _pendingRefresh = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingRefresh = false;
      if (_disposed || !_hasAttemptedSubmit) return;
      recountNow();
    });
  }

  void recountNow() {
    if (_disposed || !_hasAttemptedSubmit) return;
    for (final entry in _customEntries) {
      _customErrors[entry] = entry.validator();
    }
    final hits = _collectInvalidHits();
    final nextCount = hits.length;
    if (nextCount != _errorCount) {
      _errorCount = nextCount;
      notifyListeners();
    }
  }

  List<_InvalidFieldHit> _collectInvalidHits() {
    final hits = <_InvalidFieldHit>[];
    final seenStates = <FormFieldState<dynamic>>{};
    final rootCtx = formKey.currentContext;

    if (rootCtx != null) {
      void visit(Element element) {
        if (element is StatefulElement && element.state is FormFieldState<dynamic>) {
          final fieldState = element.state as FormFieldState<dynamic>;
          if (fieldState.hasError && !seenStates.contains(fieldState)) {
            seenStates.add(fieldState);
            final pos = _globalPositionOf(element);
            hits.add(
              _InvalidFieldHit(
                element: element,
                focusNode: _findFirstFocusableNode(element),
                errorText: fieldState.errorText ?? 'Required',
                top: pos.dy,
                left: pos.dx,
              ),
            );
          }
        }
        element.visitChildren(visit);
      }

      rootCtx.visitChildElements(visit);
    }

    for (final entry in _customEntries) {
      final err = _customErrors[entry];
      final ctx = entry.key.currentContext;
      if (err != null && err.isNotEmpty && ctx is Element) {
        final pos = _globalPositionOf(ctx);
        hits.add(
          _InvalidFieldHit(
            element: ctx,
            focusNode: entry.focusNode ?? _findFirstFocusableNode(ctx),
            errorText: err,
            top: pos.dy,
            left: pos.dx,
          ),
        );
      }
    }

    return hits;
  }

  Offset _globalPositionOf(Element element) {
    final render = element.renderObject;
    if (render is RenderBox && render.hasSize && render.attached) {
      try {
        return render.localToGlobal(Offset.zero);
      } catch (_) {}
    }
    return const Offset(double.maxFinite / 2, double.maxFinite / 2);
  }

  FocusNode? _findFirstFocusableNode(Element root) {
    FocusNode? found;
    void visit(Element el) {
      if (found != null) return;
      FocusNode? candidate;
      if (el is StatefulElement && el.state is EditableTextState) {
        candidate = (el.state as EditableTextState).widget.focusNode;
      } else if (el.widget is Focus && el.widget is! FocusScope) {
        candidate = (el.widget as Focus).focusNode;
      } else if (el.widget is InkWell) {
        candidate = (el.widget as InkWell).focusNode;
      }
      if (candidate != null &&
          candidate.canRequestFocus &&
          !candidate.skipTraversal) {
        found = candidate;
        return;
      }
      el.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  Future<void> _focusAndScrollToHit(_InvalidFieldHit hit) async {
    try {
      if (hit.element.mounted) {
        await Scrollable.ensureVisible(
          hit.element,
          duration: const Duration(milliseconds: 240),
          alignment: 0.15,
          curve: Curves.easeOutCubic,
        );
      }
    } catch (_) {}
    if (hit.focusNode != null && hit.focusNode!.canRequestFocus) {
      hit.focusNode!.requestFocus();
    }
  }

  /// Convenience action to focus the first remaining invalid field (e.g. from banner).
  Future<void> focusFirstInvalid() async {
    final hits = _collectInvalidHits();
    if (hits.isEmpty) return;
    hits.sort((a, b) => a.top.compareTo(b.top));
    await _focusAndScrollToHit(hits.first);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Summary banner displayed when form submission fails validation.
/// Automatically updates or disappears as fields become valid.
class ValidationSummaryBanner extends StatelessWidget {
  final FormValidationCoordinator coordinator;
  final EdgeInsetsGeometry margin;

  const ValidationSummaryBanner({
    super.key,
    required this.coordinator,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: coordinator,
      builder: (context, _) {
        if (!coordinator.hasAttemptedSubmit || coordinator.errorCount <= 0) {
          return const SizedBox.shrink();
        }
        return Container(
          width: double.infinity,
          margin: margin,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFFEBEE),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFEF9A9A)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, color: Color(0xFFC62828), size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  coordinator.summaryMessage,
                  style: const TextStyle(
                    color: Color(0xFFB71C1C),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: coordinator.focusFirstInvalid,
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB71C1C),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Fix first', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Reusable FormField-backed Date Picker with required red `*` indicator,
/// placeholder hint, inline validation error below field, and auto-clearing on pick.
class AppDateFormField extends FormField<DateTime> {
  AppDateFormField({
    super.key,
    required String label,
    required DateTime? value,
    required ValueChanged<DateTime> onChanged,
    bool required = true,
    String hintText = 'Select date',
    DateTime? firstDate,
    DateTime? lastDate,
    String dateFormatPattern = 'dd-MM-yyyy',
    FormFieldValidator<DateTime>? validator,
    super.enabled = true,
    bool isDense = true,
  }) : super(
          initialValue: value,
          validator: validator ??
              (required ? (v) => AppValidators.requiredDate(v, label) : null),
          builder: (state) {
            final effectiveValue = value ?? state.value;
            final formatted = effectiveValue != null
                ? DateFormat(dateFormatPattern).format(effectiveValue)
                : '';

            return Focus(
              child: InkWell(
                onTap: !enabled
                    ? null
                    : () async {
                        final now = DateTime.now();
                        final picked = await showDatePicker(
                          context: state.context,
                          initialDate: effectiveValue ?? now,
                          firstDate: firstDate ?? DateTime(2000),
                          lastDate: lastDate ?? DateTime(2100),
                        );
                        if (picked != null) {
                          state.didChange(picked);
                          onChanged(picked);
                        }
                      },
                child: InputDecorator(
                  decoration: appInputDecoration(
                    label: label,
                    required: required,
                    hintText: hintText,
                    errorText: state.errorText,
                    isDense: isDense,
                    suffixIcon: const Icon(Icons.calendar_today, size: 18),
                  ),
                  isEmpty: formatted.isEmpty,
                  child: Text(
                    formatted.isEmpty ? hintText : formatted,
                    style: formatted.isEmpty
                        ? TextStyle(
                            color: Theme.of(state.context).hintColor,
                            fontSize: 14,
                          )
                        : const TextStyle(fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
          },
        );

  @override
  FormFieldState<DateTime> createState() => _AppDateFormFieldState();
}

class _AppDateFormFieldState extends FormFieldState<DateTime> {
  @override
  void didUpdateWidget(covariant AppDateFormField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != value) {
      setValue(widget.initialValue);
    }
  }
}

/// Drop-in `FormField<String>` wrapper around `TextField` that keeps
/// `FormFieldState` synchronized with programmatic `controller.text` updates
/// while attaching [fieldKey] directly to the underlying [TextField].
class AppSyncedTextFormField extends FormField<String> {
  final TextEditingController controller;

  AppSyncedTextFormField({
    super.key,
    Key? fieldKey,
    required this.controller,
    bool enabled = true,
    bool readOnly = false,
    TextInputType? keyboardType,
    InputDecoration decoration = const InputDecoration(),
    ValueChanged<String>? onChanged,
    super.validator,
    super.autovalidateMode,
  }) : super(
          initialValue: controller.text,
          enabled: enabled,
          builder: (state) {
            return TextField(
              key: fieldKey,
              enabled: enabled,
              readOnly: readOnly,
              controller: controller,
              keyboardType: keyboardType,
              decoration: decoration.copyWith(errorText: state.errorText),
              onChanged: enabled && !readOnly
                  ? (v) {
                      state.didChange(v);
                      onChanged?.call(v);
                    }
                  : null,
            );
          },
        );

  @override
  FormFieldState<String> createState() => _AppSyncedTextFormFieldState();
}

class _AppSyncedTextFormFieldState extends FormFieldState<String> {
  AppSyncedTextFormField get _typedWidget => widget as AppSyncedTextFormField;

  @override
  void initState() {
    super.initState();
    _typedWidget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant AppSyncedTextFormField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _typedWidget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      _typedWidget.controller.addListener(_handleControllerChanged);
      if (_typedWidget.controller.text != value) {
        setValue(_typedWidget.controller.text);
      }
    }
  }

  void _handleControllerChanged() {
    final text = _typedWidget.controller.text;
    if (text != value) {
      didChange(text);
    }
  }

  @override
  void dispose() {
    _typedWidget.controller.removeListener(_handleControllerChanged);
    super.dispose();
  }
}
