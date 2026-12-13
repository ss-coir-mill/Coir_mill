import 'package:flutter/material.dart';

/// Displays a read-only field cleanly as a labeled display container rather
/// than an editable input box (Module 8.1 standardization).
class ReadOnlyFieldDisplay extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;
  final TextStyle? valueStyle;
  final EdgeInsetsGeometry? margin;

  const ReadOnlyFieldDisplay({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.valueStyle,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final displayText = value.trim().isEmpty ? '-' : value.trim();
    return Container(
      width: double.infinity,
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Icon(icon, size: 16, color: Colors.grey.shade600),
            ),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: Colors.grey.shade700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  displayText,
                  style: valueStyle ??
                      TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: displayText == '-' ? Colors.grey.shade500 : Colors.black87,
                      ),
                  softWrap: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
