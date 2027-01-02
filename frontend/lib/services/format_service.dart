import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

class FormatAwareMaterialLocalizations extends DefaultMaterialLocalizations {
  final String configuredDateFormat;

  const FormatAwareMaterialLocalizations(this.configuredDateFormat);

  @override
  String get dateHelpText => FormatService.hintForPattern(configuredDateFormat);

  @override
  String get invalidDateFormatLabel => 'Invalid format. Use $dateHelpText';

  @override
  String formatCompactDate(DateTime date) {
    return FormatService.formatDateWithPattern(date, configuredDateFormat);
  }

  @override
  DateTime? parseCompactDate(String? inputString) {
    if (inputString == null) return null;
    final trimmed = inputString.trim();
    if (trimmed.isEmpty) return null;
    return FormatService.parseStrictDateWithPattern(trimmed, configuredDateFormat);
  }
}

class FormatAwareMaterialLocalizationsDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  final String activeDateFormat;

  const FormatAwareMaterialLocalizationsDelegate(this.activeDateFormat);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) async {
    return FormatAwareMaterialLocalizations(activeDateFormat);
  }

  @override
  bool shouldReload(covariant FormatAwareMaterialLocalizationsDelegate old) {
    return old.activeDateFormat != activeDateFormat;
  }
}

/// Centralized application-wide formatter and appearance service driven by
/// Global Admin priority settings or per-Organization configuration.
class FormatService extends ChangeNotifier {
  static final FormatService instance = FormatService._internal();
  FormatService._internal();

  static const String _prefPrefix = 'ssms_org_format_v2_';
  static const String _legacyPrefPrefix = 'ssms_org_format_';
  static const String _globalPrefKey = 'ssms_global_format_v2';

  static const String defaultDateFormat = 'dd/MM/yyyy';
  static const String defaultCurrencySymbol = '₹';
  static const String defaultCurrencyCode = 'INR';

  static const Map<String, String> supportedDateFormats = {
    'dd/MM/yyyy': 'DD/MM/YYYY (14/12/2026)',
    'MM/dd/yyyy': 'MM/DD/YYYY (12/14/2026)',
    'yyyy-MM-dd': 'YYYY-MM-DD (2026-12-14)',
    'yyyy/MM/dd': 'YYYY/MM/DD (2026/12/14)',
    'dd-MM-yyyy': 'DD-MM-YYYY (14-12-2026)',
    'dd MMM yyyy': 'DD MMM YYYY (14 Dec 2026)',
  };

  static const List<Map<String, String>> supportedCurrencies = [
    {'code': 'INR', 'symbol': '₹', 'label': 'Indian Rupee (₹ / INR)'},
    {'code': 'USD', 'symbol': r'$', 'label': r'US Dollar ($ / USD)'},
    {'code': 'EUR', 'symbol': '€', 'label': 'Euro (€ / EUR)'},
    {'code': 'GBP', 'symbol': '£', 'label': 'British Pound (£ / GBP)'},
    {'code': 'AED', 'symbol': 'د.إ', 'label': 'UAE Dirham (د.إ / AED)'},
    {'code': 'SAR', 'symbol': '﷼', 'label': 'Saudi Riyal (﷼ / SAR)'},
    {'code': 'SGD', 'symbol': r'S$', 'label': r'Singapore Dollar (S$ / SGD)'},
    {'code': 'AUD', 'symbol': r'A$', 'label': r'Australian Dollar (A$ / AUD)'},
    {'code': 'CAD', 'symbol': r'C$', 'label': r'Canadian Dollar (C$ / CAD)'},
    {'code': 'JPY', 'symbol': '¥', 'label': 'Japanese Yen (¥ / JPY)'},
    {'code': 'MYR', 'symbol': 'RM', 'label': 'Malaysian Ringgit (RM / MYR)'},
  ];

  static const List<String> supportedTimeFormats = ['12h', '24h'];
  static const List<String> supportedCurrencyPositions = ['before', 'after'];
  static const List<String> supportedNumberFormats = ['indian', 'international'];
  static const List<String> supportedThousandSeparators = ['', ',', '.', ' '];
  static const List<String> supportedNegativeFormats = ['-1,000', '(1,000)', '1,000-'];
  static const List<String> supportedWeightUnits = ['kg', 'g', 'ton', 'lb', 'quintal'];
  static const List<String> supportedQuantityUnits = ['Nos', 'Pcs', 'Bags', 'Bales', 'Bundles', 'Box'];

  static const List<String> supportedFontFamilies = [
    'Roboto',
    'Arial',
    'Poppins',
    'Inter',
    'Open Sans',
    'Lato',
    'System Default',
  ];
  static const List<String> supportedFontSizes = ['Extra Small', 'Small', 'Medium', 'Large', 'Extra Large'];
  static const List<String> supportedFontWeights = ['Light', 'Regular', 'Medium', 'Semi-Bold', 'Bold'];
  static const List<String> supportedFontStyles = ['Normal', 'Italic'];
  static const List<String> supportedTableDensities = ['Compact', 'Comfortable', 'Spacious'];
  static const List<String> supportedSizes = ['Small', 'Medium', 'Large'];
  static const List<String> supportedThemeModes = ['Light Mode', 'Dark Mode', 'System Default'];

  static const List<Map<String, String>> supportedRoundOffBehaviors = [
    {'value': 'none', 'label': 'None – No rounding'},
    {'value': 'round_off', 'label': 'Round Off – Automatically round'},
    {'value': 'editable', 'label': 'Editable – Manual editing only'},
    {'value': 'round_off_editable', 'label': 'Round Off + Editable – Round, then allow edit'},
  ];

  static const List<Map<String, String>> supportedRoundOffPrecisions = [
    {'value': '1', 'label': '1s – Nearest ₹1'},
    {'value': '5', 'label': '5s – Nearest ₹5'},
    {'value': '10', 'label': '10s – Nearest ₹10'},
    {'value': '5_10', 'label': 'Both 5s & 10s'},
  ];

  static const List<Map<String, String>> supportedRoundOffMethods = [
    {'value': 'up', 'label': 'Always Round Up'},
    {'value': 'down', 'label': 'Always Round Down'},
    {'value': 'normal', 'label': 'Normal Round Off'},
  ];

  static const List<Map<String, String>> supportedRoundOffModes = [
    {'value': 'none', 'label': 'None (Exact 2 Decimals)'},
    {'value': 'round_off', 'label': 'Round Off'},
    {'value': 'editable', 'label': 'Editable (Manual Adjustment)'},
    {'value': 'round_off_editable', 'label': 'Round Off + Editable'},
    {'value': 'nearest_5', 'label': 'Nearest ₹5'},
    {'value': 'nearest_10', 'label': 'Nearest ₹10'},
    {'value': 'nearest_5_then_10', 'label': 'Both 5s & 10s'},
    {'value': 'ceiling', 'label': 'Ceiling (Round Up to ₹1)'},
    {'value': 'floor', 'label': 'Floor (Round Down to ₹1)'},
    {'value': 'normal', 'label': 'Normal Rounding (Nearest ₹1)'},
  ];
  static const Set<String> allowedRoundOffModes = {
    'none',
    'round_off',
    'editable',
    'round_off_editable',
    'nearest_5',
    'nearest_10',
    'nearest_5_then_10',
    '5_10_normal',
    '5_10_up',
    '5_10_down',
    '1_up',
    '1_down',
    '5_up',
    '5_down',
    '10_up',
    '10_down',
    'ceiling',
    'floor',
    'normal',
  };

  static Map<String, Map<String, String>> defaultRoundOffRules() => {
        'round_off_conversion_rate': {'mode': 'round_off', 'precision': '1', 'method': 'normal'},
        'round_off_permission_deduction': {'mode': 'none', 'precision': '5_10', 'method': 'down'},
        'round_off_final_net_salary': {'mode': 'editable', 'precision': '10', 'method': 'up'},
        'round_off_purchase_total': {'mode': 'round_off', 'precision': '1', 'method': 'normal'},
        'round_off_sales_total': {'mode': 'round_off', 'precision': '1', 'method': 'normal'},
      };

  static Map<String, dynamic> defaultPreferencesMap() => {
        'date_format': 'dd/MM/yyyy',
        'time_format': '12h',
        'currency_symbol': '₹',
        'currency_code': 'INR',
        'currency_position': 'before',
        'number_format': 'indian',
        'decimal_precision': 2,
        'thousand_separator': '',
        'negative_number_format': '-1,000',
        'weight_unit': 'kg',
        'quantity_unit': 'Nos',
        'quantity_decimal_precision': 2,
        'use_default_theme': true,
        'font_family': 'Roboto',
        'font_size': 'Medium',
        'font_weight': 'Regular',
        'font_style': 'Normal',
        'font_color': '#111827',
        'background_color': '#FEF7FF',
        'primary_color': '#009688',
        'secondary_color': '#26A69A',
        'accent_color': '#009688',
        'button_color': '#009688',
        'border_color': '#D1D5DB',
        'input_field_background': '#FFFFFF',
        'table_header_background': '#E0F2F1',
        'table_row_background': '#FFFFFF',
        'selected_row_color': '#B2DFDB',
        'hover_color': '#F1F5F9',
        'sidebar_width': 260,
        'table_density': 'Comfortable',
        'table_row_height': 48,
        'button_size': 'Medium',
        'input_field_size': 'Medium',
        'border_radius': 10,
        'content_spacing': 16,
        'table_alternating_rows': true,
        'sticky_table_headers': true,
        'theme_mode': 'Light Mode',
        'high_contrast_mode': false,
        'tooltip_enabled': true,
        'reduced_motion': false,
        'larger_text_mode': false,
        'round_off_conversion_rate': 'normal',
        'round_off_permission_deduction': 'none',
        'round_off_final_net_salary': 'editable',
        'round_off_purchase_total': 'normal',
        'round_off_sales_total': 'normal',
        'monthly_salary_days_basis': '30_31_days',
        'round_off_rules': defaultRoundOffRules(),
      };

  int? _activeOrgId;
  bool _globalEnforced = false;
  bool _isPreviewing = false;
  Map<String, dynamic>? _prePreviewSnapshot;
  Map<String, dynamic> _prefs = defaultPreferencesMap();

  int? get activeOrgId => _activeOrgId;
  bool get globalEnforced => _globalEnforced;
  bool get isPreviewing => _isPreviewing;

  // Core static & instance getters (preserving backwards compatibility)
  static String get dateFormat => instance._prefs['date_format'] as String? ?? 'dd/MM/yyyy';
  static String get currencySymbol => instance._prefs['currency_symbol'] as String? ?? '₹';
  static String get currencyCode => instance._prefs['currency_code'] as String? ?? 'INR';

  // Data & Currency getters
  String get activeDateFormat => _prefs['date_format'] as String? ?? 'dd/MM/yyyy';
  String get timeFormat => _prefs['time_format'] as String? ?? '12h';
  String get activeCurrencySymbol => _prefs['currency_symbol'] as String? ?? '₹';
  String get activeCurrencyCode => _prefs['currency_code'] as String? ?? 'INR';
  String get currencyPosition => _prefs['currency_position'] as String? ?? 'before';
  String get numberFormat => _prefs['number_format'] as String? ?? 'indian';
  int get decimalPrecision => _toInt(_prefs['decimal_precision'], 2, 0, 6);
  String get thousandSeparator => _prefs['thousand_separator'] as String? ?? '';
  String get negativeNumberFormat => _prefs['negative_number_format'] as String? ?? '-1,000';
  String get weightUnit => _prefs['weight_unit'] as String? ?? 'kg';
  String get quantityUnit => _prefs['quantity_unit'] as String? ?? 'Nos';
  int get quantityDecimalPrecision => _toInt(_prefs['quantity_decimal_precision'], 2, 0, 4);

  // Font getters
  bool get useDefaultTheme => _toBool(_prefs['use_default_theme'], true);
  String get fontFamily => _prefs['font_family'] as String? ?? 'Roboto';
  String get fontSize => _prefs['font_size'] as String? ?? 'Medium';
  String get fontWeight => _prefs['font_weight'] as String? ?? 'Regular';
  String get fontStyle => _prefs['font_style'] as String? ?? 'Normal';

  // Colour getters (12 tokens)
  String get fontColor => _prefs['font_color'] as String? ?? '#111827';
  String get backgroundColor => _prefs['background_color'] as String? ?? '#F4F7FA';
  String get primaryColor => _prefs['primary_color'] as String? ?? '#1A237E';
  String get secondaryColor => _prefs['secondary_color'] as String? ?? '#4F46E5';
  String get accentColor => _prefs['accent_color'] as String? ?? '#0D9488';
  String get buttonColor => _prefs['button_color'] as String? ?? '#1A237E';
  String get borderColor => _prefs['border_color'] as String? ?? '#D1D5DB';
  String get inputFieldBackground => _prefs['input_field_background'] as String? ?? '#FFFFFF';
  String get tableHeaderBackground => _prefs['table_header_background'] as String? ?? '#EEF2FF';
  String get tableRowBackground => _prefs['table_row_background'] as String? ?? '#FFFFFF';
  String get selectedRowColor => _prefs['selected_row_color'] as String? ?? '#DBEAFE';
  String get hoverColor => _prefs['hover_color'] as String? ?? '#F1F5F9';

  // Layout & Display getters
  double get sidebarWidth => _toInt(_prefs['sidebar_width'], 260, 180, 400).toDouble();
  String get tableDensity => _prefs['table_density'] as String? ?? 'Comfortable';
  double get tableRowHeight => _toInt(_prefs['table_row_height'], 48, 32, 72).toDouble();
  String get buttonSize => _prefs['button_size'] as String? ?? 'Medium';
  String get inputFieldSize => _prefs['input_field_size'] as String? ?? 'Medium';
  double get borderRadius => _toInt(_prefs['border_radius'], 10, 0, 24).toDouble();
  double get contentSpacing => _toInt(_prefs['content_spacing'], 16, 4, 32).toDouble();
  bool get tableAlternatingRows => _toBool(_prefs['table_alternating_rows'], true);
  bool get stickyTableHeaders => _toBool(_prefs['sticky_table_headers'], true);

  // Theme & Additional Preferences
  String get themeModeLabel => _prefs['theme_mode'] as String? ?? 'Light Mode';
  bool get highContrastMode => _toBool(_prefs['high_contrast_mode'], false);
  bool get tooltipEnabled => _toBool(_prefs['tooltip_enabled'], true);
  bool get reducedMotion => _toBool(_prefs['reduced_motion'], false);
  bool get largerTextMode => _toBool(_prefs['larger_text_mode'], false);

  // Global Round-Off getters (3-part structured rule + backward-compatible token)
  static Map<String, String> normalizeRoundOffRule(dynamic raw, {String? key, Map<String, String>? fallback}) {
    final defaults = defaultRoundOffRules();
    final Map<String, String> base = Map<String, String>.from(
      fallback ?? defaults[key] ?? {'mode': 'none', 'precision': '1', 'method': 'normal'},
    );
    if (raw is Map) {
      final m = (raw['mode'] ?? base['mode'] ?? 'none').toString().trim().toLowerCase();
      final pRaw = (raw['precision'] ?? base['precision'] ?? '1').toString().trim().toLowerCase();
      final p = const {'1s': '1', '5s': '5', '10s': '10', 'both_5_10': '5_10', '5s_10s': '5_10'}[pRaw] ?? pRaw;
      final metRaw = (raw['method'] ?? base['method'] ?? 'normal').toString().trim().toLowerCase();
      final met = const {'ceiling': 'up', 'ceil': 'up', 'floor': 'down'}[metRaw] ?? metRaw;
      return {
        'mode': const {'none', 'round_off', 'editable', 'round_off_editable'}.contains(m) ? m : base['mode']!,
        'precision': const {'1', '5', '10', '5_10'}.contains(p) ? p : base['precision']!,
        'method': const {'up', 'down', 'normal'}.contains(met) ? met : base['method']!,
      };
    }
    final s = (raw ?? '').toString().trim().toLowerCase();
    if (s.isEmpty) return base;
    if (s.startsWith('{')) {
      try {
        final dec = jsonDecode(s);
        if (dec is Map) return normalizeRoundOffRule(dec, key: key, fallback: base);
      } catch (_) {}
    }
    const map = <String, Map<String, String>>{
      'round_off': {},
      'round_off_editable': {},
      'normal': {'mode': 'round_off', 'precision': '1', 'method': 'normal'},
      'ceiling': {'mode': 'round_off', 'precision': '1', 'method': 'up'},
      'floor': {'mode': 'round_off', 'precision': '1', 'method': 'down'},
      'nearest_5': {'mode': 'round_off', 'precision': '5', 'method': 'normal'},
      'nearest_10': {'mode': 'round_off', 'precision': '10', 'method': 'normal'},
      'nearest_5_then_10': {'mode': 'round_off', 'precision': '5_10', 'method': 'normal'},
      '5_10_normal': {'mode': 'round_off', 'precision': '5_10', 'method': 'normal'},
      '5_10_up': {'mode': 'round_off', 'precision': '5_10', 'method': 'up'},
      '5_10_down': {'mode': 'round_off', 'precision': '5_10', 'method': 'down'},
      '1_up': {'mode': 'round_off', 'precision': '1', 'method': 'up'},
      '1_down': {'mode': 'round_off', 'precision': '1', 'method': 'down'},
      '5_up': {'mode': 'round_off', 'precision': '5', 'method': 'up'},
      '5_down': {'mode': 'round_off', 'precision': '5', 'method': 'down'},
      '10_up': {'mode': 'round_off', 'precision': '10', 'method': 'up'},
      '10_down': {'mode': 'round_off', 'precision': '10', 'method': 'down'},
    };
    if (s == 'none') return {'mode': 'none', 'precision': base['precision']!, 'method': base['method']!};
    if (s == 'editable') return {'mode': 'editable', 'precision': base['precision']!, 'method': base['method']!};
    if (s == 'round_off') return {'mode': 'round_off', 'precision': base['precision']!, 'method': base['method']!};
    if (s == 'round_off_editable') return {'mode': 'round_off_editable', 'precision': base['precision']!, 'method': base['method']!};
    if (map.containsKey(s) && map[s]!.isNotEmpty) return Map<String, String>.from(map[s]!);
    return base;
  }

  static String ruleToLegacyMode(Map<String, String> rule) {
    final mode = rule['mode'] ?? 'none';
    final prec = rule['precision'] ?? '1';
    final meth = rule['method'] ?? 'normal';
    if (mode == 'none' || mode == 'editable' || mode == 'round_off_editable') return mode;
    if (prec == '1') {
      if (meth == 'up') return 'ceiling';
      if (meth == 'down') return 'floor';
      return 'normal';
    }
    if (prec == '5') {
      if (meth == 'up') return '5_up';
      if (meth == 'down') return '5_down';
      return 'nearest_5';
    }
    if (prec == '10') {
      if (meth == 'up') return '10_up';
      if (meth == 'down') return '10_down';
      return 'nearest_10';
    }
    if (meth == 'up') return '5_10_up';
    if (meth == 'down') return '5_10_down';
    return '5_10_normal';
  }

  static bool isRoundOffEditableRule(dynamic raw, {String? key}) {
    final rule = normalizeRoundOffRule(raw, key: key);
    final m = rule['mode'];
    return m == 'editable' || m == 'round_off_editable';
  }

  static bool isRoundOffEnabledRule(dynamic raw, {String? key}) {
    final rule = normalizeRoundOffRule(raw, key: key);
    final m = rule['mode'];
    return m == 'round_off' || m == 'round_off_editable';
  }

  Map<String, String> roundOffRule(String key) {
    final rawRules = _prefs['round_off_rules'];
    if (rawRules is Map && rawRules[key] is Map) {
      return normalizeRoundOffRule(rawRules[key], key: key);
    }
    return normalizeRoundOffRule(_prefs[key], key: key);
  }

  Map<String, String> get roundOffConversionRateRule => roundOffRule('round_off_conversion_rate');
  Map<String, String> get roundOffPermissionDeductionRule => roundOffRule('round_off_permission_deduction');
  Map<String, String> get roundOffFinalNetSalaryRule => roundOffRule('round_off_final_net_salary');
  Map<String, String> get roundOffPurchaseTotalRule => roundOffRule('round_off_purchase_total');
  Map<String, String> get roundOffSalesTotalRule => roundOffRule('round_off_sales_total');

  static Map<String, String> get conversionRateRoundOffRule => instance.roundOffConversionRateRule;
  static Map<String, String> get permissionDeductionRoundOffRule => instance.roundOffPermissionDeductionRule;
  static Map<String, String> get finalNetSalaryRoundOffRule => instance.roundOffFinalNetSalaryRule;
  static Map<String, String> get purchaseTotalRoundOffRule => instance.roundOffPurchaseTotalRule;
  static Map<String, String> get salesTotalRoundOffRule => instance.roundOffSalesTotalRule;

  String get roundOffConversionRate => _normRoundOff(_prefs['round_off_conversion_rate'], 'normal');
  String get roundOffPermissionDeduction => _normRoundOff(_prefs['round_off_permission_deduction'], 'none');
  String get roundOffFinalNetSalary => _normRoundOff(_prefs['round_off_final_net_salary'], 'editable');
  String get roundOffPurchaseTotal => _normRoundOff(_prefs['round_off_purchase_total'], 'normal');
  String get roundOffSalesTotal => _normRoundOff(_prefs['round_off_sales_total'], 'normal');

  static String get conversionRateRoundOff => instance.roundOffConversionRate;
  static String get permissionDeductionRoundOff => instance.roundOffPermissionDeduction;
  static String get finalNetSalaryRoundOff => instance.roundOffFinalNetSalary;
  static String get purchaseTotalRoundOff => instance.roundOffPurchaseTotal;
  static String get salesTotalRoundOff => instance.roundOffSalesTotal;

  static const List<Map<String, String>> monthlySalaryDaysBasisOptions = [
    {'value': '30_31_days', 'label': '30 & 31 Days Salary (Actual; Feb = 30)'},
    {'value': '30_days', 'label': '30 Days Salary (Fixed)'},
    {'value': '31_days', 'label': '31 Days Salary (Fixed)'},
    {'value': '29_days', 'label': '29 Days Salary (Fixed)'},
    {'value': '28_days', 'label': '28 Days Salary (Fixed)'},
    {'value': 'calendar_days', 'label': '28 / 29 / 30 / 31 Days (Calendar Days)'},
  ];

  static String normalizeMonthlySalaryDaysBasis(dynamic raw) {
    final v = (raw ?? '').toString().trim().toLowerCase();
    for (final opt in monthlySalaryDaysBasisOptions) {
      if (opt['value'] == v) return v;
    }
    return '30_31_days';
  }

  String get monthlySalaryDaysBasis =>
      normalizeMonthlySalaryDaysBasis(_prefs['monthly_salary_days_basis']);

  static String get monthlyDaysBasis => instance.monthlySalaryDaysBasis;

  static bool get isConversionRateEditable => isRoundOffEditableRule(conversionRateRoundOffRule);
  static bool get isPermissionDeductionEditable => isRoundOffEditableRule(permissionDeductionRoundOffRule);
  static bool get isFinalNetSalaryEditable => isRoundOffEditableRule(finalNetSalaryRoundOffRule);
  static bool get isPurchaseTotalEditable => isRoundOffEditableRule(purchaseTotalRoundOffRule);
  static bool get isSalesTotalEditable => isRoundOffEditableRule(salesTotalRoundOffRule);

  static String _normRoundOff(dynamic raw, String fallback) {
    if (raw is Map) return ruleToLegacyMode(normalizeRoundOffRule(raw));
    final s = (raw ?? '').toString().trim().toLowerCase();
    if (allowedRoundOffModes.contains(s)) return s;
    return fallback;
  }

  ThemeMode get themeMode {
    switch (themeModeLabel) {
      case 'Dark Mode':
        return ThemeMode.dark;
      case 'System Default':
        return ThemeMode.system;
      default:
        return ThemeMode.light;
    }
  }

  static String get datePlaceholder => hintForPattern(dateFormat).toUpperCase();

  String get dateHintText => hintForPattern(activeDateFormat);

  static String hintForPattern(String pattern) {
    switch (pattern) {
      case 'MM/dd/yyyy':
        return 'mm/dd/yyyy';
      case 'yyyy-MM-dd':
        return 'yyyy-mm-dd';
      case 'yyyy/MM/dd':
        return 'yyyy/mm/dd';
      case 'dd-MM-yyyy':
        return 'dd-mm-yyyy';
      case 'dd MMM yyyy':
        return 'dd mmm yyyy';
      case 'dd/MM/yyyy':
      default:
        return 'dd/mm/yyyy';
    }
  }

  List<LocalizationsDelegate<dynamic>> get localizationsDelegates => [
        FormatAwareMaterialLocalizationsDelegate(activeDateFormat),
      ];

  Map<String, dynamic> toPreferencesMap() => Map<String, dynamic>.from(_prefs);

  static int _toInt(dynamic v, int def, int min, int max) {
    if (v == null) return def;
    final parsed = v is num ? v.round() : int.tryParse(v.toString());
    if (parsed == null) return def;
    return parsed.clamp(min, max);
  }

  static bool _toBool(dynamic v, bool def) {
    if (v == null) return def;
    if (v is bool) return v;
    final s = v.toString().trim().toLowerCase();
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no') return false;
    return def;
  }

  Map<String, dynamic> _normalizeMap(
    Map<String, dynamic>? raw, {
    String? dateFormatOverride,
    String? currencySymbolOverride,
    String? currencyCodeOverride,
  }) {
    final out = defaultPreferencesMap();
    if (raw != null) {
      for (final entry in raw.entries) {
        if (out.containsKey(entry.key) && entry.value != null) {
          out[entry.key] = entry.value;
        }
      }
    }

    final fmt = (dateFormatOverride ?? out['date_format']?.toString() ?? '').trim();
    out['date_format'] = supportedDateFormats.containsKey(fmt) ? fmt : 'dd/MM/yyyy';

    final sym = (currencySymbolOverride ?? out['currency_symbol']?.toString() ?? '').trim();
    out['currency_symbol'] = sym.isNotEmpty ? sym : '₹';

    final code = (currencyCodeOverride ?? out['currency_code']?.toString() ?? '').trim().toUpperCase();
    out['currency_code'] = code.isNotEmpty ? code : 'INR';

    if (!supportedTimeFormats.contains(out['time_format'])) out['time_format'] = '12h';
    if (!supportedCurrencyPositions.contains(out['currency_position'])) out['currency_position'] = 'before';
    if (!supportedNumberFormats.contains(out['number_format'])) out['number_format'] = 'indian';

    out['decimal_precision'] = _toInt(out['decimal_precision'], 2, 0, 6);
    out['quantity_decimal_precision'] = _toInt(out['quantity_decimal_precision'], 2, 0, 4);
    out['sidebar_width'] = _toInt(out['sidebar_width'], 260, 180, 400);
    out['table_row_height'] = _toInt(out['table_row_height'], 48, 32, 72);
    out['border_radius'] = _toInt(out['border_radius'], 10, 0, 24);
    out['content_spacing'] = _toInt(out['content_spacing'], 16, 4, 32);

    out['table_alternating_rows'] = _toBool(out['table_alternating_rows'], true);
    out['sticky_table_headers'] = _toBool(out['sticky_table_headers'], true);
    out['use_default_theme'] = _toBool(out['use_default_theme'], true);
    out['high_contrast_mode'] = _toBool(out['high_contrast_mode'], false);
    out['tooltip_enabled'] = _toBool(out['tooltip_enabled'], true);
    out['reduced_motion'] = _toBool(out['reduced_motion'], false);
    out['larger_text_mode'] = _toBool(out['larger_text_mode'], false);
    final rawRules = (raw != null && raw['round_off_rules'] is Map)
        ? Map<String, dynamic>.from(raw['round_off_rules'] as Map)
        : <String, dynamic>{};
    final normalizedRules = <String, Map<String, String>>{};
    final ruleDefaults = defaultRoundOffRules();
    for (final rk in ruleDefaults.keys) {
      Map<String, String> rule;
      final bool hasFlat = raw != null && raw.containsKey(rk) && raw[rk] != null;
      final String flatStr = hasFlat ? raw[rk].toString().trim().toLowerCase() : '';
      final String defFlat = ruleToLegacyMode(ruleDefaults[rk]!);
      if (rawRules[rk] is Map) {
        final fromMap = normalizeRoundOffRule(rawRules[rk], key: rk, fallback: ruleDefaults[rk]);
        final String mapFlat = ruleToLegacyMode(fromMap);
        if (hasFlat && flatStr != defFlat && mapFlat == defFlat) {
          rule = normalizeRoundOffRule(raw[rk], key: rk, fallback: ruleDefaults[rk]);
        } else {
          rule = fromMap;
        }
      } else if (hasFlat) {
        rule = normalizeRoundOffRule(raw[rk], key: rk, fallback: ruleDefaults[rk]);
      } else {
        rule = Map<String, String>.from(ruleDefaults[rk]!);
      }
      normalizedRules[rk] = rule;
      out[rk] = ruleToLegacyMode(rule);
    }
    out['round_off_rules'] = normalizedRules;
    return out;
  }

  /// Preview appearance/format temporarily without writing to persistent storage.
  void startPreview(Map<String, dynamic> draftPrefs) {
    _prePreviewSnapshot ??= Map<String, dynamic>.from(_prefs);
    _isPreviewing = true;
    _prefs = _normalizeMap(draftPrefs);
    notifyListeners();
  }

  void cancelPreview() {
    if (_isPreviewing && _prePreviewSnapshot != null) {
      _prefs = Map<String, dynamic>.from(_prePreviewSnapshot!);
    }
    _prePreviewSnapshot = null;
    _isPreviewing = false;
    notifyListeners();
  }

  /// Load cached or server-provided settings for an organisation.
  Future<void> loadForOrg(
    int? orgId, {
    String? dateFormat,
    String? currencySymbol,
    String? currencyCode,
    Map<String, dynamic>? preferences,
    bool? globalEnforced,
  }) async {
    _isPreviewing = false;
    _prePreviewSnapshot = null;
    _activeOrgId = orgId;
    if (globalEnforced != null) {
      _globalEnforced = globalEnforced;
    }

    final prefs = await SharedPreferences.getInstance();
    if (_globalEnforced && (preferences != null || dateFormat != null)) {
      await applyGlobalSettings(
        {
          if (dateFormat != null) 'date_format': dateFormat,
          if (currencySymbol != null) 'currency_symbol': currencySymbol,
          if (currencyCode != null) 'currency_code': currencyCode,
          if (preferences != null) 'preferences': preferences,
          'global_enforced': true,
        },
        orgId: orgId,
        persist: true,
      );
      return;
    }

    if (dateFormat != null || currencySymbol != null || currencyCode != null || preferences != null) {
      await applySettings(
        orgId: orgId,
        dateFormat: dateFormat ?? activeDateFormat,
        currencySymbol: currencySymbol ?? activeCurrencySymbol,
        currencyCode: currencyCode ?? activeCurrencyCode,
        preferences: preferences,
        globalEnforced: _globalEnforced,
        persist: true,
      );
      return;
    }

    // Try cached global first if saved as enforced
    final globalRaw = prefs.getString(_globalPrefKey);
    if (globalRaw != null) {
      try {
        final decoded = jsonDecode(globalRaw);
        if (decoded is Map<String, dynamic> && decoded['global_enforced'] == true) {
          _globalEnforced = true;
          _prefs = _normalizeMap(decoded);
          notifyListeners();
          return;
        }
      } catch (_) {}
    }

    // Else load cached org preferences
    if (orgId != null) {
      final rawV2 = prefs.getString('$_prefPrefix$orgId');
      if (rawV2 != null) {
        try {
          final decoded = jsonDecode(rawV2);
          if (decoded is Map<String, dynamic>) {
            _prefs = _normalizeMap(decoded);
            notifyListeners();
            return;
          }
        } catch (_) {}
      }

      // Fallback migrate legacy v1 keys if present
      final savedFmt = prefs.getString('$_legacyPrefPrefix${orgId}_date');
      final savedSym = prefs.getString('$_legacyPrefPrefix${orgId}_sym');
      final savedCode = prefs.getString('$_legacyPrefPrefix${orgId}_code');
      _prefs = _normalizeMap(
        null,
        dateFormatOverride: savedFmt,
        currencySymbolOverride: savedSym,
        currencyCodeOverride: savedCode,
      );
    } else {
      _prefs = defaultPreferencesMap();
    }
    notifyListeners();
  }

  Future<void> applyGlobalSettings(
    Map<String, dynamic> payload, {
    int? orgId,
    bool persist = true,
  }) async {
    _isPreviewing = false;
    _prePreviewSnapshot = null;
    if (orgId != null) _activeOrgId = orgId;
    final enforced = _toBool(payload['global_enforced'], true);
    _globalEnforced = enforced;

    final inner = payload['preferences'] is Map
        ? Map<String, dynamic>.from(payload['preferences'] as Map)
        : Map<String, dynamic>.from(payload);

    _prefs = _normalizeMap(
      inner,
      dateFormatOverride: payload['date_format']?.toString(),
      currencySymbolOverride: payload['currency_symbol']?.toString(),
      currencyCodeOverride: payload['currency_code']?.toString(),
    );

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      final saveMap = Map<String, dynamic>.from(_prefs)..['global_enforced'] = _globalEnforced;
      await prefs.setString(_globalPrefKey, jsonEncode(saveMap));
      if (_activeOrgId != null) {
        await prefs.setString('$_prefPrefix$_activeOrgId', jsonEncode(_prefs));
      }
    }
    notifyListeners();
  }

  Future<void> applySettings({
    required String dateFormat,
    required String currencySymbol,
    required String currencyCode,
    int? orgId,
    Map<String, dynamic>? preferences,
    bool? globalEnforced,
    bool persist = true,
  }) async {
    _isPreviewing = false;
    _prePreviewSnapshot = null;
    if (orgId != null) _activeOrgId = orgId;
    if (globalEnforced != null) _globalEnforced = globalEnforced;

    final mergedRaw = Map<String, dynamic>.from(preferences ?? _prefs);
    _prefs = _normalizeMap(
      mergedRaw,
      dateFormatOverride: dateFormat,
      currencySymbolOverride: currencySymbol,
      currencyCodeOverride: currencyCode,
    );

    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      if (_activeOrgId != null) {
        await prefs.setString('$_prefPrefix$_activeOrgId', jsonEncode(_prefs));
        await prefs.setString('$_legacyPrefPrefix${_activeOrgId}_date', activeDateFormat);
        await prefs.setString('$_legacyPrefPrefix${_activeOrgId}_sym', activeCurrencySymbol);
        await prefs.setString('$_legacyPrefPrefix${_activeOrgId}_code', activeCurrencyCode);
      }
      if (_globalEnforced) {
        final saveMap = Map<String, dynamic>.from(_prefs)..['global_enforced'] = true;
        await prefs.setString(_globalPrefKey, jsonEncode(saveMap));
      }
    }
    notifyListeners();
  }

  Future<void> resetToDefaults({int? orgId, bool clearGlobal = false}) async {
    _isPreviewing = false;
    _prePreviewSnapshot = null;
    if (orgId != null) _activeOrgId = orgId;
    if (clearGlobal) {
      _globalEnforced = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_globalPrefKey);
    }
    _prefs = defaultPreferencesMap();
    if (_activeOrgId != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefPrefix$_activeOrgId', jsonEncode(_prefs));
    }
    notifyListeners();
  }

  /// Strictly parse a user-entered string using a specific format pattern.
  static DateTime? parseStrictDateWithPattern(String raw, String pattern) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    try {
      String normalized = s;
      if (pattern == 'dd MMM yyyy') {
        final parts = s.split(RegExp(r'\s+'));
        if (parts.length == 3 && parts[1].length >= 3) {
          final m = parts[1].toLowerCase();
          parts[1] = '${m[0].toUpperCase()}${m.substring(1)}';
          normalized = parts.join(' ');
        }
      }
      final parsed = DateFormat(pattern).parseStrict(normalized);
      if (parsed.year < 1900 || parsed.year > 2199) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  /// Format [date] using an explicit pattern string.
  static String formatDateWithPattern(DateTime date, String pattern) {
    try {
      return DateFormat(pattern).format(date);
    } catch (_) {
      return DateFormat('dd/MM/yyyy').format(date);
    }
  }

  /// Parse any DateTime, ISO yyyy-MM-dd, or formatted date string cleanly.
  static DateTime? tryParseDate(dynamic value, {String? preferredFormat}) {
    if (value == null) return null;
    if (value is DateTime) return value;
    final raw = value.toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') return null;

    // 1. Check strict ISO date first if it starts with YYYY-MM-DD
    if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(raw)) {
      final isoParsed = DateTime.tryParse(raw);
      if (isoParsed != null) return isoParsed;
    }

    // 2. Try active or preferred organization date format strictly first
    final primaryFmt = preferredFormat ?? dateFormat;
    final strictPrimary = parseStrictDateWithPattern(raw, primaryFmt);
    if (strictPrimary != null) return strictPrimary;

    // 3. Fallback through remaining supported patterns
    for (final fmt in supportedDateFormats.keys) {
      if (fmt == primaryFmt) continue;
      final parsed = parseStrictDateWithPattern(raw, fmt);
      if (parsed != null) return parsed;
    }

    return DateTime.tryParse(raw);
  }

  /// Convert any date input (DateTime, formatted UI string, ISO string) to ISO YYYY-MM-DD for backend/database.
  static String toIsoDate(dynamic value) {
    final dt = tryParseDate(value);
    if (dt == null) return '';
    return DateFormat('yyyy-MM-dd').format(dt);
  }

  /// Format any DateTime or date string into the active dateFormat.
  static String formatDate(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final dt = tryParseDate(value);
    if (dt == null) {
      final raw = value.toString().trim();
      return raw.isEmpty ? fallback : raw;
    }
    return formatDateWithPattern(dt, dateFormat);
  }

  /// Format time according to configured 12h / 24h setting.
  static String formatTime(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final dt = tryParseDate(value);
    if (dt == null) return fallback;
    final is24h = instance.timeFormat == '24h';
    return DateFormat(is24h ? 'HH:mm' : 'hh:mm a').format(dt);
  }

  /// Format a DateTime or timestamp string using configured date + 12/24h time format.
  static String formatDateTime(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final dt = tryParseDate(value);
    if (dt == null) {
      final raw = value.toString().trim();
      return raw.isEmpty ? fallback : raw;
    }
    final is24h = instance.timeFormat == '24h';
    return '${formatDateWithPattern(dt, dateFormat)} ${DateFormat(is24h ? 'HH:mm' : 'hh:mm a').format(dt)}';
  }

  static String _groupDigits(String intPart, String numberSystem, String sep) {
    if (sep.isEmpty || intPart.length <= 3) return intPart;
    if (numberSystem == 'indian') {
      final last3 = intPart.substring(intPart.length - 3);
      var rest = intPart.substring(0, intPart.length - 3);
      final chunks = <String>[];
      while (rest.length > 2) {
        chunks.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) chunks.insert(0, rest);
      chunks.add(last3);
      return chunks.join(sep);
    } else {
      final chunks = <String>[];
      var i = intPart.length;
      while (i > 0) {
        final start = (i - 3) < 0 ? 0 : i - 3;
        chunks.insert(0, intPart.substring(start, i));
        i = start;
      }
      return chunks.join(sep);
    }
  }

  static String _applyNegativeFormat(String formattedUnsigned, bool isNeg, String negFmt) {
    if (!isNeg) return formattedUnsigned;
    switch (negFmt) {
      case '(1,000)':
        return '($formattedUnsigned)';
      case '1,000-':
        return '$formattedUnsigned-';
      default:
        return '-$formattedUnsigned';
    }
  }

  /// Format a generic numeric value with configured number format, separator, precision and negative sign.
  static String formatNumber(
    dynamic value, {
    int? decimals,
    bool? useSeparator,
    String? numberFormatOverride,
  }) {
    final numVal = (value is num) ? value.toDouble() : double.tryParse('${value ?? 0}') ?? 0.0;
    final dp = decimals ?? instance.decimalPrecision;
    final isNeg = numVal < 0;
    final absVal = numVal.abs();
    final fixed = absVal.toStringAsFixed(dp);
    final parts = fixed.split('.');
    final sep = (useSeparator == false) ? '' : instance.thousandSeparator;
    final grouped = _groupDigits(parts[0], numberFormatOverride ?? instance.numberFormat, sep);
    final unsigned = parts.length > 1 ? '$grouped.${parts[1]}' : grouped;
    return _applyNegativeFormat(unsigned, isNeg, instance.negativeNumberFormat);
  }

  /// Format monetary amount using the active currency, position, separator, precision & negative format.
  static String formatCurrency(
    dynamic amount, {
    int? decimals,
    bool includeSymbol = true,
    bool compact = false,
  }) {
    final numVal = (amount is num) ? amount.toDouble() : double.tryParse('${amount ?? 0}') ?? 0.0;
    final sym = includeSymbol ? currencySymbol : '';
    final isNeg = numVal < 0;
    final absVal = numVal.abs();
    final dp = decimals ?? instance.decimalPrecision;

    if (compact) {
      final raw = absVal == absVal.roundToDouble() ? absVal.toInt().toString() : absVal.toStringAsFixed(dp);
      final withSym = !includeSymbol
          ? raw
          : (instance.currencyPosition == 'after' ? '$raw$sym' : '$sym$raw');
      return _applyNegativeFormat(withSym, isNeg, instance.negativeNumberFormat);
    }

    final fixed = absVal.toStringAsFixed(dp);
    final parts = fixed.split('.');
    final grouped = _groupDigits(parts[0], instance.numberFormat, instance.thousandSeparator);
    final unsignedNumber = parts.length > 1 ? '$grouped.${parts[1]}' : grouped;
    final withSym = !includeSymbol
        ? unsignedNumber
        : (instance.currencyPosition == 'after' ? '$unsignedNumber $sym' : '$sym$unsignedNumber');
    return _applyNegativeFormat(withSym, isNeg, instance.negativeNumberFormat);
  }

  /// Format a stock or item quantity with configured quantity decimal precision & unit.
  static String formatQuantity(dynamic qty, {String? unit, bool isWeight = false, bool includeUnit = true}) {
    final numVal = (qty is num) ? qty.toDouble() : double.tryParse('${qty ?? 0}') ?? 0.0;
    final formatted = formatNumber(numVal, decimals: instance.quantityDecimalPrecision);
    if (!includeUnit) return formatted;
    final u = (unit != null && unit.trim().isNotEmpty)
        ? unit.trim()
        : (isWeight ? instance.weightUnit : instance.quantityUnit);
    return '$formatted $u';
  }

  /// Safe symbol string for built-in PDF Helvetica font (which lacks '₹' Unicode glyph).
  static String get pdfCurrencySymbol {
    final sym = currencySymbol;
    if (sym == '₹') return 'Rs.';
    if (sym == r'$' || sym == r'S$' || sym == r'A$' || sym == r'C$' || sym == '£' || sym == '¥' || sym == 'RM') {
      return sym;
    }
    return '$currencyCode ';
  }

  /// Matching icon for currency UI chips where Icons.currency_rupee was previously hardcoded.
  static IconData get currencyIcon {
    switch (currencyCode) {
      case 'USD':
      case 'SGD':
      case 'AUD':
      case 'CAD':
        return Icons.attach_money;
      case 'EUR':
        return Icons.euro;
      case 'GBP':
        return Icons.currency_pound;
      case 'JPY':
        return Icons.currency_yen;
      case 'INR':
        return Icons.currency_rupee;
      default:
        return Icons.payments_outlined;
    }
  }

  // ==================== APPEARANCE HELPERS ====================

  static Color parseHexColor(String? hex, Color fallback) {
    if (hex == null || hex.trim().isEmpty) return fallback;
    var cleaned = hex.trim().replaceAll('#', '');
    if (cleaned.length == 6) cleaned = 'FF$cleaned';
    if (cleaned.length != 8) return fallback;
    final val = int.tryParse(cleaned, radix: 16);
    if (val == null) return fallback;
    return Color(val);
  }

  static String colorToHex(Color color) {
    final argb = color.toARGB32();
    return '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  Color get parsedPrimaryColor => parseHexColor(primaryColor, const Color(0xFF1A237E));
  Color get parsedSecondaryColor => parseHexColor(secondaryColor, const Color(0xFF4F46E5));
  Color get parsedAccentColor => parseHexColor(accentColor, const Color(0xFF0D9488));
  Color get parsedButtonColor => parseHexColor(buttonColor, parsedPrimaryColor);
  Color get parsedBackgroundColor => parseHexColor(backgroundColor, const Color(0xFFF4F7FA));
  Color get parsedFontColor => parseHexColor(fontColor, const Color(0xFF111827));
  Color get parsedBorderColor => parseHexColor(borderColor, const Color(0xFFD1D5DB));
  Color get parsedInputBgColor => parseHexColor(inputFieldBackground, Colors.white);
  Color get parsedTableHeaderBgColor => parseHexColor(tableHeaderBackground, const Color(0xFFEEF2FF));
  Color get parsedTableRowBgColor => parseHexColor(tableRowBackground, Colors.white);
  Color get parsedSelectedRowColor => parseHexColor(selectedRowColor, const Color(0xFFDBEAFE));
  Color get parsedHoverColor => parseHexColor(hoverColor, const Color(0xFFF1F5F9));

  String? get resolvedFontFamily => fontFamily == 'System Default' ? null : fontFamily;

  List<String> get resolvedFontFallback => const ['Roboto', 'Arial', 'sans-serif'];

  double get resolvedFontScale {
    double base;
    switch (fontSize) {
      case 'Extra Small':
        base = 0.88;
        break;
      case 'Small':
        base = 0.94;
        break;
      case 'Large':
        base = 1.08;
        break;
      case 'Extra Large':
        base = 1.16;
        break;
      default:
        base = 1.0;
    }
    if (largerTextMode) base *= 1.08;
    return base.clamp(0.85, 1.25);
  }

  FontWeight get resolvedFontWeight {
    switch (fontWeight) {
      case 'Light':
        return FontWeight.w300;
      case 'Medium':
        return FontWeight.w500;
      case 'Semi-Bold':
        return FontWeight.w600;
      case 'Bold':
        return FontWeight.w700;
      default:
        return FontWeight.w400;
    }
  }

  FontStyle get resolvedFontStyle => fontStyle == 'Italic' ? FontStyle.italic : FontStyle.normal;

  VisualDensity get resolvedTableDensity {
    switch (tableDensity) {
      case 'Compact':
        return VisualDensity.compact;
      case 'Spacious':
        return const VisualDensity(horizontal: 2.0, vertical: 2.0);
      default:
        return VisualDensity.standard;
    }
  }

  double get _buttonMinHeight {
    switch (buttonSize) {
      case 'Small':
        return 36;
      case 'Large':
        return 50;
      default:
        return 42;
    }
  }

  EdgeInsets get _inputPadding {
    switch (inputFieldSize) {
      case 'Small':
        return const EdgeInsets.symmetric(horizontal: 10, vertical: 8);
      case 'Large':
        return const EdgeInsets.symmetric(horizontal: 14, vertical: 16);
      default:
        return const EdgeInsets.symmetric(horizontal: 12, vertical: 12);
    }
  }

  Color _ensureReadableText(Color candidate, Color bg, {required bool isDark}) {
    final bgLum = bg.computeLuminance();
    final candLum = candidate.computeLuminance();
    final ratio = (bgLum > candLum)
        ? (bgLum + 0.05) / (candLum + 0.05)
        : (candLum + 0.05) / (bgLum + 0.05);
    if (highContrastMode) {
      return bgLum > 0.5 ? Colors.black : Colors.white;
    }
    if (ratio < 4.0) {
      return isDark ? const Color(0xFFF8FAFC) : const Color(0xFF111827);
    }
    return candidate;
  }

  static Color _brightenForDark(Color c, {double minLightness = 0.66}) {
    final hsl = HSLColor.fromColor(c);
    if (hsl.lightness >= minLightness) return c;
    return hsl.withLightness(minLightness).withSaturation((hsl.saturation + 0.1).clamp(0.0, 1.0)).toColor();
  }

  ThemeData buildTheme({bool isDark = false}) {
    if (useDefaultTheme &&
        !isDark &&
        themeModeLabel == 'Light Mode' &&
        !highContrastMode &&
        !largerTextMode) {
      return ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
        visualDensity: resolvedTableDensity,
        fontFamily: resolvedFontFamily,
        fontFamilyFallback: resolvedFontFallback,
        pageTransitionsTheme: reducedMotion
            ? const PageTransitionsTheme(
                builders: {
                  TargetPlatform.android: _NoPageTransitionsBuilder(),
                  TargetPlatform.iOS: _NoPageTransitionsBuilder(),
                  TargetPlatform.windows: _NoPageTransitionsBuilder(),
                  TargetPlatform.linux: _NoPageTransitionsBuilder(),
                  TargetPlatform.macOS: _NoPageTransitionsBuilder(),
                },
              )
            : const PageTransitionsTheme(),
      );
    }

    final brightness = isDark ? Brightness.dark : Brightness.light;
    final primary = parsedPrimaryColor;
    final secondary = parsedSecondaryColor;
    final tertiary = parsedAccentColor;
    final buttonBg = parsedButtonColor;

    final effectivePrimary = isDark ? _brightenForDark(primary) : primary;
    final effectiveSecondary = isDark ? _brightenForDark(secondary) : secondary;
    final effectiveTertiary = isDark ? _brightenForDark(tertiary) : tertiary;
    final effectiveButtonBg = isDark && buttonBg.computeLuminance() < 0.14 ? effectivePrimary : buttonBg;

    final rawBg = parsedBackgroundColor;
    final scaffoldBg = isDark
        ? (rawBg.computeLuminance() > 0.35 ? const Color(0xFF0F172A) : rawBg)
        : (rawBg.computeLuminance() < 0.20 ? const Color(0xFFF4F7FA) : rawBg);

    final surfaceBg = isDark
        ? const Color(0xFF1E293B)
        : (highContrastMode ? Colors.white : parsedTableRowBgColor);

    final textColor = _ensureReadableText(parsedFontColor, scaffoldBg, isDark: isDark);
    final mutedTextColor = isDark ? const Color(0xFFCBD5E1) : const Color(0xFF4B5563);
    final inputBg = isDark ? const Color(0xFF1E293B) : parsedInputBgColor;
    final borderCol = highContrastMode
        ? (isDark ? Colors.white : Colors.black)
        : (isDark ? const Color(0xFF475569) : parsedBorderColor);
    final borderWidth = highContrastMode ? 1.5 : 1.0;

    final headerBg = isDark ? const Color(0xFF334155) : parsedTableHeaderBgColor;
    final selectedBg = isDark ? effectivePrimary.withValues(alpha: 0.30) : parsedSelectedRowColor;
    final hoverBg = isDark ? const Color(0xFF334155).withValues(alpha: 0.5) : parsedHoverColor;

    final colorScheme = ColorScheme.fromSeed(
      seedColor: primary,
      brightness: brightness,
      primary: effectivePrimary,
      secondary: effectiveSecondary,
      tertiary: effectiveTertiary,
      surface: surfaceBg,
    ).copyWith(
      onSurface: textColor,
      onSurfaceVariant: mutedTextColor,
      outline: borderCol,
    );

    final weight = resolvedFontWeight;
    final style = resolvedFontStyle;
    final family = resolvedFontFamily;
    final fallbackFonts = resolvedFontFallback;

    TextStyle scaledText(double baseSize, {FontWeight? fw, Color? color}) => TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallbackFonts,
          fontSize: baseSize,
          fontWeight: fw ?? weight,
          fontStyle: style,
          color: color ?? textColor,
        );

    final baseTextTheme = (isDark ? ThemeData.dark() : ThemeData.light()).textTheme;
    final customTextTheme = baseTextTheme.copyWith(
      displaySmall: scaledText(26, fw: FontWeight.bold),
      headlineMedium: scaledText(22, fw: FontWeight.bold),
      headlineSmall: scaledText(20, fw: FontWeight.bold),
      titleLarge: scaledText(18, fw: FontWeight.w600),
      titleMedium: scaledText(15, fw: FontWeight.w600),
      titleSmall: scaledText(14, fw: FontWeight.w600),
      bodyLarge: scaledText(15),
      bodyMedium: scaledText(14),
      bodySmall: scaledText(12, color: mutedTextColor),
      labelLarge: scaledText(14, fw: FontWeight.w600),
      labelMedium: scaledText(12, fw: FontWeight.w500, color: mutedTextColor),
      labelSmall: scaledText(11, color: mutedTextColor),
    );

    final rad = BorderRadius.circular(borderRadius);
    final onBtn = effectiveButtonBg.computeLuminance() > 0.5 ? Colors.black : Colors.white;
    final onPrim = primary.computeLuminance() > 0.5 ? Colors.black : Colors.white;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      primaryColor: isDark ? const Color(0xFF0F172A) : primary,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBg,
      canvasColor: surfaceBg,
      cardColor: surfaceBg,
      dividerColor: borderCol,
      fontFamily: family,
      fontFamilyFallback: fallbackFonts,
      visualDensity: resolvedTableDensity,
      textTheme: customTextTheme,
      hoverColor: hoverBg,
      iconTheme: IconThemeData(color: textColor),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark ? const Color(0xFF0F172A) : primary,
        foregroundColor: isDark ? Colors.white : onPrim,
        elevation: 0,
        iconTheme: IconThemeData(color: isDark ? Colors.white : onPrim),
        titleTextStyle: scaledText(
          18,
          fw: FontWeight.w600,
          color: isDark ? Colors.white : onPrim,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: effectivePrimary,
        unselectedLabelColor: mutedTextColor,
        labelPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        indicator: UnderlineTabIndicator(
          borderSide: BorderSide(color: effectivePrimary, width: 3),
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: surfaceBg,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceBg,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: scaledText(18, fw: FontWeight.w600),
        contentTextStyle: scaledText(14),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaceBg,
        surfaceTintColor: Colors.transparent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceBg,
        surfaceTintColor: Colors.transparent,
        textStyle: scaledText(14),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(surfaceBg),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      listTileTheme: ListTileThemeData(
        textColor: textColor,
        iconColor: isDark ? mutedTextColor : Colors.blueGrey,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        textColor: textColor,
        collapsedTextColor: textColor,
        iconColor: isDark ? textColor : null,
        collapsedIconColor: isDark ? mutedTextColor : null,
      ),
      cardTheme: CardThemeData(
        color: surfaceBg,
        surfaceTintColor: Colors.transparent,
        elevation: highContrastMode ? 0 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: rad,
          side: BorderSide(color: borderCol.withValues(alpha: highContrastMode ? 1.0 : 0.45), width: borderWidth),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: effectiveButtonBg,
          foregroundColor: onBtn,
          minimumSize: Size(0, _buttonMinHeight),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: rad),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: isDark ? textColor : null,
          minimumSize: Size(0, _buttonMinHeight),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          side: BorderSide(color: borderCol, width: borderWidth),
          shape: RoundedRectangleBorder(borderRadius: rad),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: effectivePrimary,
          minimumSize: Size(0, _buttonMinHeight - 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: rad),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputBg,
        isDense: inputFieldSize == 'Small',
        contentPadding: _inputPadding,
        labelStyle: TextStyle(color: mutedTextColor),
        hintStyle: TextStyle(color: mutedTextColor.withValues(alpha: 0.75)),
        errorMaxLines: 3,
        helperMaxLines: 2,
        errorStyle: const TextStyle(
          color: Color(0xFFC62828),
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        border: OutlineInputBorder(
          borderRadius: rad,
          borderSide: BorderSide(color: borderCol, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: rad,
          borderSide: BorderSide(color: borderCol, width: borderWidth),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: rad,
          borderSide: BorderSide(color: effectivePrimary, width: borderWidth + 0.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: rad,
          borderSide: BorderSide(color: const Color(0xFFC62828), width: borderWidth + 0.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: rad,
          borderSide: BorderSide(color: const Color(0xFFC62828), width: borderWidth + 0.9),
        ),
      ),
      dataTableTheme: DataTableThemeData(
        headingRowColor: WidgetStatePropertyAll(headerBg),
        dataRowMinHeight: tableRowHeight,
        dataRowMaxHeight: (tableRowHeight + 20).clamp(40, 96),
        dataRowColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return selectedBg;
          if (states.contains(WidgetState.hovered)) return hoverBg;
          return surfaceBg;
        }),
      ),
      pageTransitionsTheme: reducedMotion
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: _NoPageTransitionsBuilder(),
                TargetPlatform.iOS: _NoPageTransitionsBuilder(),
                TargetPlatform.windows: _NoPageTransitionsBuilder(),
                TargetPlatform.linux: _NoPageTransitionsBuilder(),
                TargetPlatform.macOS: _NoPageTransitionsBuilder(),
              },
            )
          : const PageTransitionsTheme(),
    );
  }
}
