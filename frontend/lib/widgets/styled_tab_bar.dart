import 'package:flutter/material.dart';

/// Shared responsive, high-contrast TabBar strip used for both top-level AppBar
/// tabs and secondary nested module tab bars across SSMS.
///
/// Guarantees:
/// - Clearly visible background strip color (distinct from both the AppBar title
///   row above and page content below).
/// - High-contrast active tab pill highlight.
/// - Consistent left alignment (`TabAlignment.start`, 12 px outer padding) across
///   primary and secondary tab bars so stacked bars align cleanly on Web, Windows,
///   and Android without clipping or StartOffset drift.
class AppStyledTabBar extends StatelessWidget implements PreferredSizeWidget {
  final TabController? controller;
  final List<Widget> tabs;
  final bool isSecondary;
  final double? height;
  final Color? backgroundColor;
  final Color? accentColor;
  final ValueChanged<int>? onTap;

  const AppStyledTabBar({
    super.key,
    this.controller,
    required this.tabs,
    this.isSecondary = false,
    this.height,
    this.backgroundColor,
    this.accentColor,
    this.onTap,
  });

  bool get _hasStackedIconAndText => tabs.any((w) {
        if (w is Tab) {
          return w.icon != null && w.text != null && w.child == null;
        }
        return false;
      });

  double get _resolvedHeight =>
      height ?? (_hasStackedIconAndText ? 74.0 : 52.0);

  @override
  Size get preferredSize => Size.fromHeight(_resolvedHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final headerBase = theme.appBarTheme.backgroundColor ?? theme.primaryColor;
    final accent = accentColor ?? theme.colorScheme.primary;

    final Color stripBg;
    final Color borderColor;
    final BoxDecoration indicatorDeco;
    final Color labelCol;
    final Color unselectedCol;

    if (!isSecondary) {
      stripBg = backgroundColor ??
          Color.alphaBlend(
            Colors.black.withValues(alpha: isDark ? 0.34 : 0.18),
            headerBase,
          );
      borderColor = Colors.white.withValues(alpha: 0.18);
      indicatorDeco = BoxDecoration(
        color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.22),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Colors.amberAccent.withValues(alpha: 0.85),
          width: 1.2,
        ),
      );
      labelCol = Colors.white;
      unselectedCol = Colors.white.withValues(alpha: 0.82);
    } else {
      stripBg = backgroundColor ??
          Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.18 : 0.09),
            theme.colorScheme.surface,
          );
      borderColor = theme.dividerColor.withValues(alpha: 0.6);
      final onAccent =
          accent.computeLuminance() > 0.5 ? Colors.black : Colors.white;
      indicatorDeco = BoxDecoration(
        color: accent,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.22),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      );
      labelCol = onAccent;
      unselectedCol = theme.colorScheme.onSurface.withValues(alpha: 0.78);
    }

    return Material(
      color: stripBg,
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(minHeight: _resolvedHeight),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: borderColor, width: 0.8),
            bottom: BorderSide(color: borderColor, width: 1.0),
          ),
        ),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: TabBar(
          controller: controller,
          onTap: onTap,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.tab,
          indicatorPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          indicator: indicatorDeco,
          labelColor: labelCol,
          unselectedLabelColor: unselectedCol,
          labelPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
          tabs: tabs,
        ),
      ),
    );
  }
}
