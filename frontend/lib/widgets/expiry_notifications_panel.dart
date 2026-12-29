import 'package:flutter/material.dart';
import '../screens/assets/asset_detail_screen.dart';
import '../services/format_service.dart';
import 'asset_picture_widget.dart';

class ExpiryMilestoneMeta {
  final String key;
  final String shortLabel;
  final String filterLabel;
  final Color color;

  const ExpiryMilestoneMeta({
    required this.key,
    required this.shortLabel,
    required this.filterLabel,
    required this.color,
  });
}

const List<ExpiryMilestoneMeta> kExpiryMilestones = [
  ExpiryMilestoneMeta(
    key: 'expired',
    shortLabel: 'Expired',
    filterLabel: 'Expired',
    color: Color(0xFFB71C1C),
  ),
  ExpiryMilestoneMeta(
    key: 'expiry_day',
    shortLabel: 'Today',
    filterLabel: 'Expiry Day',
    color: Color(0xFFD32F2F),
  ),
  ExpiryMilestoneMeta(
    key: '1_day',
    shortLabel: '1d',
    filterLabel: '1 Day Before',
    color: Color(0xFFE64A19),
  ),
  ExpiryMilestoneMeta(
    key: '2_days',
    shortLabel: '2d',
    filterLabel: '2 Days Before',
    color: Color(0xFFEF6C00),
  ),
  ExpiryMilestoneMeta(
    key: '3_days',
    shortLabel: '3d',
    filterLabel: '3 Days Before',
    color: Color(0xFFF57C00),
  ),
  ExpiryMilestoneMeta(
    key: '7_days',
    shortLabel: '7d',
    filterLabel: '7 Days Before',
    color: Color(0xFFF9A825),
  ),
  ExpiryMilestoneMeta(
    key: '15_days',
    shortLabel: '15d',
    filterLabel: '15 Days Before',
    color: Color(0xFF0277BD),
  ),
  ExpiryMilestoneMeta(
    key: '1_month',
    shortLabel: '1M',
    filterLabel: '1 Month Before',
    color: Color(0xFF00796B),
  ),
];

ExpiryMilestoneMeta milestoneMetaFor(String key) {
  for (final m in kExpiryMilestones) {
    if (m.key == key) return m;
  }
  return kExpiryMilestones.last;
}

class ExpiryNotificationsPanel extends StatefulWidget {
  final Map<String, dynamic>? expiryData;
  final bool isLoading;
  final VoidCallback? onRefresh;
  final VoidCallback? onAssetUpdated;
  final int maxInlineItems;

  const ExpiryNotificationsPanel({
    super.key,
    required this.expiryData,
    this.isLoading = false,
    this.onRefresh,
    this.onAssetUpdated,
    this.maxInlineItems = 5,
  });

  static Future<void> showFullDialog(
    BuildContext context, {
    required Map<String, dynamic>? expiryData,
    VoidCallback? onRefresh,
    VoidCallback? onAssetUpdated,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ExpiryNotificationsDialog(
        expiryData: expiryData,
        onRefresh: onRefresh,
        onAssetUpdated: onAssetUpdated,
      ),
    );
  }

  @override
  State<ExpiryNotificationsPanel> createState() => _ExpiryNotificationsPanelState();
}

class _ExpiryNotificationsPanelState extends State<ExpiryNotificationsPanel> {
  String _selectedMilestone = 'all';
  bool _showAllInline = false;

  @override
  Widget build(BuildContext context) {
    final data = widget.expiryData;
    final rawItems = (data?['items'] as List?) ?? [];
    final items = rawItems.map((e) => Map<String, dynamic>.from(e as Map)).toList();

    if (widget.isLoading && items.isEmpty) {
      return const SizedBox.shrink();
    }
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    final counts = Map<String, dynamic>.from((data?['milestone_counts'] as Map?) ?? {});
    final totalAlerts = (data?['total_alerts'] as num?)?.toInt() ?? items.length;
    final filtered = _selectedMilestone == 'all'
        ? items
        : items.where((it) => it['milestone_key'] == _selectedMilestone).toList();

    final urgentCount = ((counts['expired'] as num?)?.toInt() ?? 0) +
        ((counts['expiry_day'] as num?)?.toInt() ?? 0) +
        ((counts['1_day'] as num?)?.toInt() ?? 0) +
        ((counts['2_days'] as num?)?.toInt() ?? 0) +
        ((counts['3_days'] as num?)?.toInt() ?? 0);

    final visibleItems = _showAllInline || filtered.length <= widget.maxInlineItems
        ? filtered
        : filtered.take(widget.maxInlineItems).toList();

    return Card(
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: urgentCount > 0 ? Colors.deepOrange.shade200 : Colors.amber.shade300,
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: urgentCount > 0 ? Colors.deepOrange.shade50 : Colors.amber.shade50,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                Icon(
                  urgentCount > 0 ? Icons.notifications_active : Icons.event_note,
                  color: urgentCount > 0 ? Colors.deepOrange.shade800 : Colors.amber.shade900,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Expiry Date Notifications ($totalAlerts)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: urgentCount > 0 ? Colors.deepOrange.shade900 : Colors.amber.shade900,
                        ),
                      ),
                      Text(
                        'Reminders: 1 month, 15 days, 7 days, 3/2/1 days before & expiry day',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                if (widget.onRefresh != null)
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 18),
                    tooltip: 'Refresh Notifications',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onRefresh,
                  ),
                TextButton(
                  onPressed: () => ExpiryNotificationsPanel.showFullDialog(
                    context,
                    expiryData: widget.expiryData,
                    onRefresh: widget.onRefresh,
                    onAssetUpdated: widget.onAssetUpdated,
                  ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('View All', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

          // Milestone Filter Pills
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text('All ($totalAlerts)', style: const TextStyle(fontSize: 11.5)),
                  selected: _selectedMilestone == 'all',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _selectedMilestone = 'all'),
                ),
                ...kExpiryMilestones.map((m) {
                  final cnt = (counts[m.key] as num?)?.toInt() ?? 0;
                  if (cnt == 0 && _selectedMilestone != m.key) {
                    return const SizedBox.shrink();
                  }
                  final isSelected = _selectedMilestone == m.key;
                  return ChoiceChip(
                    label: Text(
                      '${m.filterLabel} ($cnt)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                        color: isSelected ? Colors.white : m.color,
                      ),
                    ),
                    selected: isSelected,
                    selectedColor: m.color,
                    backgroundColor: m.color.withValues(alpha: 0.08),
                    side: BorderSide(color: m.color.withValues(alpha: 0.35)),
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _selectedMilestone = m.key),
                  );
                }),
              ],
            ),
          ),

          // Alert Items
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
            child: Column(
              children: [
                if (visibleItems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No alerts in this reminder period.',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                    ),
                  )
                else
                  ...visibleItems.map(
                    (item) => _ExpiryNotificationTile(
                      item: item,
                      onTap: () => _openAssetDetail(item),
                    ),
                  ),
                if (filtered.length > widget.maxInlineItems)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _showAllInline = !_showAllInline),
                      icon: Icon(_showAllInline ? Icons.expand_less : Icons.expand_more, size: 18),
                      label: Text(
                        _showAllInline
                            ? 'Show fewer'
                            : 'Show all ${filtered.length} alerts',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openAssetDetail(Map<String, dynamic> item) async {
    final assetId = (item['asset_id'] as num?)?.toInt();
    if (assetId == null) return;
    final res = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AssetDetailScreen(assetId: assetId)),
    );
    if (res == true) {
      widget.onAssetUpdated?.call();
      widget.onRefresh?.call();
    }
  }
}

class _ExpiryNotificationTile extends StatelessWidget {
  final Map<String, dynamic> item;
  final VoidCallback onTap;

  const _ExpiryNotificationTile({
    required this.item,
    required this.onTap,
  });

  String _sourceLabel(String src) {
    switch (src) {
      case 'document':
        return 'Document';
      case 'core_date_field':
        return 'Default Date Field';
      case 'maintenance_date_field':
        return 'Maintenance Date';
      case 'date_field':
      default:
        return 'Date Field';
    }
  }

  IconData _sourceIcon(String src) {
    if (src == 'document') return Icons.description_outlined;
    if (src == 'maintenance_date_field') return Icons.build_circle_outlined;
    return Icons.event_available;
  }

  @override
  Widget build(BuildContext context) {
    final milestoneKey = item['milestone_key']?.toString() ?? '1_month';
    final meta = milestoneMetaFor(milestoneKey);
    final src = item['source_type']?.toString() ?? 'document';
    final title = item['title']?.toString() ?? 'Expiry Item';
    final assetName = item['asset_name']?.toString() ?? '';
    final assetCode = item['asset_code']?.toString() ?? '';
    final expDateStr = item['expiry_date']?.toString() ?? '';
    final milestoneLabel = item['milestone_label']?.toString() ?? meta.filterLabel;

    final String formattedExp = expDateStr.trim().isEmpty
        ? expDateStr
        : FormatService.formatDate(expDateStr);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: isDark ? Theme.of(context).colorScheme.surface : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: meta.color.withValues(alpha: 0.25)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              if (item['asset_id'] != null)
                AssetPictureThumbnail(
                  assetId: item['asset_id'] is int
                      ? item['asset_id'] as int
                      : int.tryParse('${item['asset_id']}') ?? 0,
                  primaryImageId: item['primary_image_id'] is int
                      ? item['primary_image_id'] as int
                      : int.tryParse('${item['primary_image_id'] ?? ''}'),
                  categoryIcon: item['category_icon']?.toString(),
                  size: 36,
                  borderRadius: 8,
                )
              else
                CircleAvatar(
                  radius: 16,
                  backgroundColor: meta.color.withValues(alpha: 0.12),
                  child: Icon(_sourceIcon(src), size: 17, color: meta.color),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 2,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade100,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Text(
                            _sourceLabel(src),
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: Colors.grey.shade800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$assetName ($assetCode) • Exp: $formattedExp',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: meta.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: meta.color.withValues(alpha: 0.4)),
                ),
                child: Text(
                  milestoneLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    color: meta.color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpiryNotificationsDialog extends StatefulWidget {
  final Map<String, dynamic>? expiryData;
  final VoidCallback? onRefresh;
  final VoidCallback? onAssetUpdated;

  const _ExpiryNotificationsDialog({
    required this.expiryData,
    this.onRefresh,
    this.onAssetUpdated,
  });

  @override
  State<_ExpiryNotificationsDialog> createState() => _ExpiryNotificationsDialogState();
}

class _ExpiryNotificationsDialogState extends State<_ExpiryNotificationsDialog> {
  String _selectedMilestone = 'all';

  @override
  Widget build(BuildContext context) {
    final data = widget.expiryData;
    final rawItems = (data?['items'] as List?) ?? [];
    final items = rawItems.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final counts = Map<String, dynamic>.from((data?['milestone_counts'] as Map?) ?? {});
    final filtered = _selectedMilestone == 'all'
        ? items
        : items.where((it) => it['milestone_key'] == _selectedMilestone).toList();

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
      title: Row(
        children: [
          Icon(Icons.notifications_active, color: Colors.deepOrange.shade700),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Expiry Date Notifications', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: Text('All (${items.length})', style: const TextStyle(fontSize: 11.5)),
                    selected: _selectedMilestone == 'all',
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _selectedMilestone = 'all'),
                  ),
                  ...kExpiryMilestones.map((m) {
                    final cnt = (counts[m.key] as num?)?.toInt() ?? 0;
                    final isSelected = _selectedMilestone == m.key;
                    return Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ChoiceChip(
                        label: Text(
                          '${m.filterLabel} ($cnt)',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                            color: isSelected ? Colors.white : m.color,
                          ),
                        ),
                        selected: isSelected,
                        selectedColor: m.color,
                        backgroundColor: m.color.withValues(alpha: 0.08),
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _selectedMilestone = m.key),
                      ),
                    );
                  }),
                ],
              ),
            ),
            const Divider(height: 16),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_outlined, size: 48, color: Colors.teal.shade300),
                          const SizedBox(height: 8),
                          Text(
                            items.isEmpty
                                ? 'No expiry notifications in the next 1 month.'
                                : 'No expiry items in this reminder window.',
                            style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) {
                        final it = filtered[i];
                        return _ExpiryNotificationTile(
                          item: it,
                          onTap: () async {
                            final assetId = (it['asset_id'] as num?)?.toInt();
                            if (assetId == null) return;
                            Navigator.pop(context);
                            final res = await Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => AssetDetailScreen(assetId: assetId)),
                            );
                            if (res == true) {
                              widget.onAssetUpdated?.call();
                              widget.onRefresh?.call();
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
        ),
      ),
      actions: [
        if (widget.onRefresh != null)
          TextButton.icon(
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Refresh'),
            onPressed: () {
              widget.onRefresh!();
              Navigator.pop(context);
            },
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
