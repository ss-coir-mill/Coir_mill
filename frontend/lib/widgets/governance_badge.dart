import 'package:flutter/material.dart';

enum RecordLockState {
  unverified,
  verified,
  unlocked,
  reconciled,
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
