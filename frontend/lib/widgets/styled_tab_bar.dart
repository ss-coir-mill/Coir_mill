import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Shared responsive, high-contrast TabBar strip used for both top-level AppBar
/// tabs and secondary nested module tab bars across SSMS.
///
/// Guarantees:
/// - Clearly visible background strip color (distinct from both the AppBar title
///   row above and page content below).
/// - High-contrast active tab pill highlight.
/// - Fills 100% of available bar width evenly (`TabAlignment.fill`) whenever all
///   tabs comfortably fit, eliminating dead empty space on the right and keeping
///   stacked top & secondary tab bars flush on both left and right edges.
/// - Automatically falls back to smooth horizontal scrolling (`TabAlignment.start`)
///   on narrow viewports so labels never clip or wrap onto extra lines.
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
      height ?? (_hasStackedIconAndText ? 72.0 : 50.0);

  @override
  Size get preferredSize => Size.fromHeight(_resolvedHeight);

  static void _collectTextAndIcons(
    Widget? widget,
    List<String> texts,
    List<bool> hasIcon,
  ) {
    if (widget == null) return;
    if (widget is Text) {
      if (widget.data != null && widget.data!.isNotEmpty) {
        texts.add(widget.data!);
      }
      return;
    }
    if (widget is Icon) {
      hasIcon.add(true);
      return;
    }
    if (widget is Padding) {
      _collectTextAndIcons(widget.child, texts, hasIcon);
    } else if (widget is Flexible) {
      _collectTextAndIcons(widget.child, texts, hasIcon);
    } else if (widget is Center) {
      _collectTextAndIcons(widget.child, texts, hasIcon);
    } else if (widget is Align) {
      _collectTextAndIcons(widget.child, texts, hasIcon);
    } else if (widget is Row) {
      for (final c in widget.children) {
        _collectTextAndIcons(c, texts, hasIcon);
      }
    } else if (widget is Column) {
      for (final c in widget.children) {
        _collectTextAndIcons(c, texts, hasIcon);
      }
    }
  }

  List<double> _measureTabContentWidths(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    const labelStyle = TextStyle(fontWeight: FontWeight.w600, fontSize: 13);
    final widths = <double>[];
    for (final w in tabs) {
      String label = '';
      bool inlineIcon = false;
      bool stacked = false;
      if (w is Tab) {
        if (w.text != null && w.text!.isNotEmpty) {
          label = w.text!;
          stacked = w.icon != null;
        } else if (w.child != null) {
          final texts = <String>[];
          final icons = <bool>[];
          _collectTextAndIcons(w.child, texts, icons);
          label = texts.join(' ');
          inlineIcon = icons.isNotEmpty;
        }
      }
      double textWidth = 64.0;
      if (label.isNotEmpty) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: labelStyle),
          maxLines: 1,
          textScaler: TextScaler.linear(textScale),
          textDirection: TextDirection.ltr,
        )..layout();
        textWidth = painter.width;
      }
      if (stacked) {
        widths.add(math.max(textWidth, 24.0));
      } else {
        final double iconExtra = inlineIcon ? 24.0 : 0.0;
        widths.add(textWidth + iconExtra);
      }
    }
    return widths;
  }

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
            Colors.black.withValues(alpha: isDark ? 0.36 : 0.20),
            headerBase,
          );
      borderColor = Colors.white.withValues(alpha: 0.18);
      indicatorDeco = BoxDecoration(
        color: Colors.white.withValues(alpha: isDark ? 0.18 : 0.24),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Colors.amberAccent.withValues(alpha: 0.9),
          width: 1.3,
        ),
      );
      labelCol = Colors.white;
      unselectedCol = Colors.white.withValues(alpha: 0.84);
    } else {
      stripBg = backgroundColor ??
          Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.18 : 0.10),
            theme.colorScheme.surface,
          );
      borderColor = theme.dividerColor.withValues(alpha: 0.65);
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
      unselectedCol = theme.colorScheme.onSurface.withValues(alpha: 0.80);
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: LayoutBuilder(
          builder: (ctx, constraints) {
            if (tabs.isEmpty) {
              return const SizedBox.shrink();
            }
            final contentWidths = _measureTabContentWidths(ctx);
            final maxContentWidth = contentWidths.reduce(math.max);
            final maxWidth = constraints.maxWidth;
            final double slotWidth = maxWidth.isFinite ? (maxWidth / tabs.length) : 0.0;
            final double fillPadH = slotWidth >= (maxContentWidth + 18.0) ? 8.0 : 4.0;

            final bool canFill = tabs.length <= 6 &&
                maxWidth.isFinite &&
                slotWidth >= (maxContentWidth + fillPadH * 2 + 2.0);

            double scrollPadH = 12.0;
            if (!canFill && maxWidth.isFinite) {
              final sumIntrinsic = contentWidths.fold<double>(0.0, (s, w) => s + w);
              final naturalTotal = sumIntrinsic + tabs.length * (scrollPadH * 2);
              if (naturalTotal < maxWidth) {
                scrollPadH = ((maxWidth - sumIntrinsic - 2.0) / (tabs.length * 2))
                    .floorToDouble()
                    .clamp(12.0, 64.0);
              }
            }

            return Align(
              alignment: canFill ? Alignment.center : Alignment.centerLeft,
              child: TabBar(
                controller: controller,
                onTap: onTap,
                isScrollable: !canFill,
                tabAlignment: canFill ? TabAlignment.fill : TabAlignment.start,
                dividerColor: Colors.transparent,
                indicatorSize: TabBarIndicatorSize.tab,
                indicatorPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                indicator: indicatorDeco,
                labelColor: labelCol,
                unselectedLabelColor: unselectedCol,
                labelPadding: EdgeInsets.symmetric(
                  horizontal: canFill ? fillPadH : scrollPadH,
                  vertical: 2,
                ),
                labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                tabs: tabs,
              ),
            );
          },
        ),
      ),
    );
  }
}
