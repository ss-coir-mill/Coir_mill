import 'package:flutter/material.dart';

enum RecordLockState {
  unverified,
  verified,
  unlocked,
  reconciled,
  rejected,
}

class GovernanceStatusBadge extends StatelessWidget {
  final RecordLockState state;
  final VoidCallback? onVerifyPressed;
  final VoidCallback? onUnlockPressed;
  final bool showActions;

  const GovernanceStatusBadge({
    Key? key,
    required this.state,
    this.onVerifyPressed,
    this.onUnlockPressed,
    this.showActions = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color fg;
    IconData icon;
    String label;

    switch (state) {
      case RecordLockState.unverified:
        bg = Colors.grey.shade200;
        fg = Colors.grey.shade800;
        icon = Icons.edit_note;
        label = 'UNVERIFIED';
        break;
      case RecordLockState.verified:
        bg = Colors.green.shade50;
        fg = Colors.green.shade800;
        icon = Icons.verified_user;
        label = 'VERIFIED & SEALED';
        break;
      case RecordLockState.unlocked:
        bg = Colors.orange.shade50;
        fg = Colors.orange.shade900;
        icon = Icons.lock_open;
        label = 'UNLOCKED (TEMPORARY)';
        break;
      case RecordLockState.reconciled:
        bg = Colors.purple.shade50;
        fg = Colors.purple.shade800;
        icon = Icons.shield;
        label = 'RECONCILED (IMMUTABLE)';
        break;
      case RecordLockState.rejected:
        bg = Colors.red.shade50;
        fg = Colors.red.shade800;
        icon = Icons.cancel_outlined;
        label = 'REJECTED';
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: fg.withOpacity(0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: fg,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
        if (showActions && state == RecordLockState.unverified && onVerifyPressed != null) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.check_circle_outline, color: Colors.green, size: 20),
            tooltip: 'Verify & Seal Record',
            onPressed: onVerifyPressed,
          ),
        ],
        if (showActions && state == RecordLockState.verified && onUnlockPressed != null) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.lock_open, color: Colors.orange, size: 20),
            tooltip: 'Request Unlock',
            onPressed: onUnlockPressed,
          ),
        ],
      ],
    );
  }
}

/// Confirmation and reason modal for rejecting a pending record
Future<String?> showGovernanceRejectDialog({
  required BuildContext context,
  required String entityType,
  required int entityId,
  String? recordTitle,
}) async {
  final controller = TextEditingController();
  final formKey = GlobalKey<FormState>();

  final result = await showDialog<String>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.cancel_outlined, color: Colors.red.shade700, size: 22),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Reject Record',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Are you sure you want to reject ${recordTitle ?? '$entityType #$entityId'}?',
                  style: const TextStyle(fontSize: 14, color: Colors.black87),
                ),
                const SizedBox(height: 8),
                Text(
                  'Please provide a mandatory reason for rejecting this record. The rejection will be persisted in the audit ledger.',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: controller,
                  maxLines: 3,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Rejection Reason *',
                    hintText: 'e.g. Inaccurate quantity, calculation mismatch...',
                    border: OutlineInputBorder(),
                    contentPadding: EdgeInsets.all(12),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Rejection reason is required';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
            ),
            onPressed: () {
              if (formKey.currentState?.validate() == true) {
                Navigator.pop(ctx, controller.text.trim());
              }
            },
            icon: const Icon(Icons.cancel, size: 16),
            label: const Text('Reject Record'),
          ),
        ],
      );
    },
  );
  return result;
}
