import 'package:flutter/material.dart';

/// Splits a multi-line or structured remark string into distinct bullet points.
List<String> splitRemarks(dynamic raw) {
  if (raw == null) return const [];
  final text = raw.toString().trim();
  if (text.isEmpty || text.toLowerCase() == 'null') return const [];
  final lines = <String>[];
  final seen = <String>{};
  for (final part in text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n')) {
    var cleaned = part.trim();
    while (cleaned.startsWith('• ') || cleaned.startsWith('- ')) {
      cleaned = cleaned.substring(2).trim();
    }
    if (cleaned.isNotEmpty && seen.add(cleaned.toLowerCase())) {
      lines.add(cleaned);
    }
  }
  return lines;
}

/// Appends new distinct remark lines onto an existing remark string safely.
String? appendRemarkText(dynamic existing, dynamic addition) {
  final merged = <String>[...splitRemarks(existing)];
  final seen = merged.map((e) => e.toLowerCase()).toSet();
  for (final line in splitRemarks(addition)) {
    if (seen.add(line.toLowerCase())) {
      merged.add(line);
    }
  }
  return merged.isEmpty ? null : merged.join('\n');
}

/// Renders single remark cleanly or multiple remarks point-wise (`• ...`).
class RemarkDisplayWidget extends StatelessWidget {
  final dynamic remarks;
  final String label;
  final TextStyle? textStyle;
  final Color? color;
  final bool dense;

  const RemarkDisplayWidget({
    super.key,
    required this.remarks,
    this.label = 'Remark',
    this.textStyle,
    this.color,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final lines = splitRemarks(remarks);
    if (lines.isEmpty) return const SizedBox.shrink();

    final effectiveColor = color ?? Colors.grey.shade800;
    final baseStyle = textStyle ??
        TextStyle(
          fontSize: dense ? 11.5 : 12.5,
          color: effectiveColor,
          height: 1.35,
        );

    if (lines.length == 1) {
      return Padding(
        padding: EdgeInsets.only(top: dense ? 2 : 4),
        child: Text(
          '$label: ${lines.first}',
          style: baseStyle,
          softWrap: true,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: dense ? 3 : 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${label}s:',
            style: baseStyle.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          ...lines.map(
            (line) => Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('• ', style: baseStyle.copyWith(fontWeight: FontWeight.bold)),
                  Expanded(
                    child: Text(
                      line,
                      style: baseStyle,
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
