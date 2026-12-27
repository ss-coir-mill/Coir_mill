import 'package:flutter/material.dart';
import '../screens/assets/maintenance_form_screen.dart';

export '../screens/assets/maintenance_form_screen.dart';

/// Backwards-compatible alias for [MaintenanceFormScreen].
/// Log/Edit Maintenance now opens as a dedicated full-page screen via [MaintenanceFormScreen].
class MaintenanceFormDialog extends StatelessWidget {
  final int? preselectedAssetId;
  final Map<String, dynamic>? existingRecord;
  final VoidCallback? onSaved;

  const MaintenanceFormDialog({
    super.key,
    this.preselectedAssetId,
    this.existingRecord,
    this.onSaved,
  });

  @override
  Widget build(BuildContext context) {
    return MaintenanceFormScreen(
      preselectedAssetId: preselectedAssetId,
      existingRecord: existingRecord,
      onSaved: onSaved,
    );
  }
}
