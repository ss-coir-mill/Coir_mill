import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Supported Date & Currency format presets and global formatter for the active Organization.
class FormatService extends ChangeNotifier {
  FormatService._internal();
  static final FormatService instance = FormatService._internal();

  static const String defaultDateFormat = 'dd/MM/yyyy';
  static const String defaultCurrencySymbol = '₹';
  static const String defaultCurrencyCode = 'INR';

  static const List<Map<String, String>> supportedDateFormats = [
    {'pattern': 'dd/MM/yyyy', 'label': 'DD/MM/YYYY (14/12/2026)'},
    {'pattern': 'MM/dd/yyyy', 'label': 'MM/DD/YYYY (12/14/2026)'},
    {'pattern': 'yyyy-MM-dd', 'label': 'YYYY-MM-DD (2026-12-14)'},
    {'pattern': 'yyyy/MM/dd', 'label': 'YYYY/MM/DD (2026/12/14)'},
    {'pattern': 'dd-MM-yyyy', 'label': 'DD-MM-YYYY (14-12-2026)'},
    {'pattern': 'dd MMM yyyy', 'label': 'DD MMM YYYY (14 Dec 2026)'},
  ];

  static const List<Map<String, String>> supportedCurrencies = [
    {'symbol': '₹', 'code': 'INR', 'label': 'Indian Rupee (₹ / INR)'},
    {'symbol': r'$', 'code': 'USD', 'label': r'US Dollar ($ / USD)'},
    {'symbol': '€', 'code': 'EUR', 'label': 'Euro (€ / EUR)'},
    {'symbol': '£', 'code': 'GBP', 'label': 'British Pound (£ / GBP)'},
    {'symbol': 'AED', 'code': 'AED', 'label': 'UAE Dirham (AED)'},
    {'symbol': 'SAR', 'code': 'SAR', 'label': 'Saudi Riyal (SAR)'},
    {'symbol': r'S$', 'code': 'SGD', 'label': r'Singapore Dollar (S$ / SGD)'},
    {'symbol': 'RM', 'code': 'MYR', 'label': 'Malaysian Ringgit (RM / MYR)'},
    {'symbol': 'Rs.', 'code': 'LKR', 'label': 'Sri Lankan Rupee (Rs. / LKR)'},
  ];

  int? _orgId;
  String _dateFormat = defaultDateFormat;
  String _currencySymbol = defaultCurrencySymbol;
  String _currencyCode = defaultCurrencyCode;

  String get currentDateFormat => _dateFormat;
  String get currentCurrencySymbol => _currencySymbol;
  String get currentCurrencyCode => _currencyCode;
  int? get currentOrgId => _orgId;

  static String get dateFormat => instance._dateFormat;
  static String get datePlaceholder => instance._dateFormat.toUpperCase();
  static String get currencySymbol => instance._currencySymbol;
  static String get currencyCode => instance._currencyCode;

  static IconData get currencyIcon {
    final sym = instance._currencySymbol;
    if (sym == '₹' || sym == 'Rs.') return Icons.currency_rupee;
    if (sym == r'$' || sym == r'S$') return Icons.attach_money;
    if (sym == '€') return Icons.euro;
    if (sym == '£') return Icons.currency_pound;
    return Icons.payments_outlined;
  }

  /// PDF fonts like Helvetica lack the Unicode Rupee glyph (₹), so fallback to 'Rs.' when INR/₹ is selected.
  static String get pdfCurrencySymbol {
    final sym = instance._currencySymbol;
    if (sym == '₹') return 'Rs.';
    if (sym == '€') return 'EUR ';
    if (sym == '£') return 'GBP ';
    return sym;
  }

  static bool isValidDateFormat(String? pattern) {
    if (pattern == null || pattern.trim().isEmpty) return false;
    return supportedDateFormats.any((f) => f['pattern'] == pattern.trim());
  }

  Future<void> loadForOrg(int? orgId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keyPrefix = orgId != null && orgId > 0 ? 'org_${orgId}_' : 'global_';
      final df = prefs.getString('${keyPrefix}date_format') ?? defaultDateFormat;
      final cs = prefs.getString('${keyPrefix}currency_symbol') ?? defaultCurrencySymbol;
      final cc = prefs.getString('${keyPrefix}currency_code') ?? defaultCurrencyCode;
      applySettings(
        orgId: orgId,
        dateFormat: isValidDateFormat(df) ? df : defaultDateFormat,
        currencySymbol: cs.isNotEmpty ? cs : defaultCurrencySymbol,
        currencyCode: cc.isNotEmpty ? cc : defaultCurrencyCode,
        persist: false,
      );
    } catch (_) {}
  }

  Future<void> applySettings({
    int? orgId,
    String? dateFormat,
    String? currencySymbol,
    String? currencyCode,
    bool persist = true,
  }) async {
    final nextDf = isValidDateFormat(dateFormat) ? dateFormat!.trim() : _dateFormat;
    final nextCs = (currencySymbol != null && currencySymbol.trim().isNotEmpty)
        ? currencySymbol.trim()
        : _currencySymbol;
    final nextCc = (currencyCode != null && currencyCode.trim().isNotEmpty)
        ? currencyCode.trim().toUpperCase()
        : _currencyCode;

    final changed = _orgId != orgId ||
        _dateFormat != nextDf ||
        _currencySymbol != nextCs ||
        _currencyCode != nextCc;

    _orgId = orgId;
    _dateFormat = nextDf;
    _currencySymbol = nextCs;
    _currencyCode = nextCc;

    if (persist) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final keyPrefix = orgId != null && orgId > 0 ? 'org_${orgId}_' : 'global_';
        await prefs.setString('${keyPrefix}date_format', _dateFormat);
        await prefs.setString('${keyPrefix}currency_symbol', _currencySymbol);
        await prefs.setString('${keyPrefix}currency_code', _currencyCode);
      } catch (_) {}
    }

    if (changed) {
      notifyListeners();
    }
  }

  Future<void> resetToDefaults() async {
    final changed = _orgId != null ||
        _dateFormat != defaultDateFormat ||
        _currencySymbol != defaultCurrencySymbol ||
        _currencyCode != defaultCurrencyCode;
    _orgId = null;
    _dateFormat = defaultDateFormat;
    _currencySymbol = defaultCurrencySymbol;
    _currencyCode = defaultCurrencyCode;
    if (changed) notifyListeners();
  }

  static DateTime? tryParseDate(dynamic input) {
    if (input == null) return null;
    if (input is DateTime) return input;
    final raw = input.toString().trim();
    if (raw.isEmpty || raw == '-' || raw.toLowerCase() == 'null') return null;

    final isoParsed = DateTime.tryParse(raw);
    if (isoParsed != null) return isoParsed;

    // Prioritize ISO (unambiguous 4-digit year first) then active organization pattern
    final candidates = <String>{
      'yyyy-MM-dd',
      instance._dateFormat,
      'yyyy/MM/dd',
      'dd/MM/yyyy',
      'MM/dd/yyyy',
      'dd-MM-yyyy',
      'dd MMM yyyy',
    };
    final firstToken = raw.split(' ').first;
    for (final p in candidates) {
      try {
        if (p == 'dd MMM yyyy') {
          return DateFormat(p).parseStrict(raw);
        }
        return DateFormat(p).parseStrict(firstToken);
      } catch (_) {}
    }
    return null;
  }

  static String toIsoDate(dynamic input) {
    if (input == null) return '';
    final dt = tryParseDate(input);
    if (dt == null) return input.toString().trim();
    return DateFormat('yyyy-MM-dd').format(dt.toLocal());
  }

  static String formatDate(dynamic input, {String? overrideFormat}) {
    final fmt = isValidDateFormat(overrideFormat) ? overrideFormat!.trim() : instance._dateFormat;
    if (input == null) return '';
    final dt = tryParseDate(input);
    if (dt == null) return input.toString();
    try {
      return DateFormat(fmt).format(dt.toLocal());
    } catch (_) {
      return DateFormat(defaultDateFormat).format(dt.toLocal());
    }
  }

  static String formatDateTime(dynamic input, {String? overrideFormat}) {
    final dt = tryParseDate(input);
    if (dt == null) return input?.toString() ?? '';
    final d = formatDate(dt, overrideFormat: overrideFormat);
    final t = DateFormat('hh:mm a').format(dt.toLocal());
    return '$d $t';
  }

  static String formatCurrency(num? amount, {int decimals = 2, String? overrideSymbol}) {
    final sym = (overrideSymbol != null && overrideSymbol.isNotEmpty)
        ? overrideSymbol
        : instance._currencySymbol;
    final val = (amount ?? 0).toDouble();
    final isNeg = val < 0;
    final absStr = val.abs().toStringAsFixed(decimals);
    return isNeg ? '-$sym$absStr' : '$sym$absStr';
  }
}
