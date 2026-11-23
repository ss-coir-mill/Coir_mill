import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/governance_service.dart';

Future<void> showRequestEditDeleteDialog({
  required BuildContext context,
  required String targetTable,
  required int targetRecordId,
  required String requestType, // 'EDIT' or 'DELETE'
  VoidCallback? onSubmitted,
}) async {
  final reasonController = TextEditingController();
  bool isSubmitting = false;

  await showDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setState) {
        final isEdit = requestType.toUpperCase() == 'EDIT';

        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(
                isEdit ? Icons.edit_note : Icons.delete_forever,
                color: isEdit ? Colors.orange.shade800 : Colors.red.shade800,
                size: 28,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isEdit ? 'Request Record Edit' : 'Request Record Deletion',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isEdit ? Colors.orange.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isEdit ? Colors.orange.shade200 : Colors.red.shade200,
                    ),
                  ),
                  child: Text(
                    isEdit
                        ? 'This record is verified and sealed. Submitting this request notifies the authorized verifier to unlock the record for correction.'
                        : 'This record is verified and sealed. Deletion requires authorized verifier review and approval to preserve audit integrity.',
                    style: TextStyle(
                      fontSize: 13,
                      color: isEdit ? Colors.orange.shade900 : Colors.red.shade900,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Record: ${targetTable.toUpperCase()} #$targetRecordId',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonController,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Reason for ${isEdit ? "Edit" : "Deletion"} (Optional)',
                    hintText: isEdit
                        ? 'e.g. Rate correction, incorrect hours entered...'
                        : 'e.g. Duplicate entry, cancelled transaction...',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      setState(() => isSubmitting = true);
                      try {
                        final govService = GovernanceService(ApiService());
                        await govService.submitEditDeleteRequest(
                          targetTable: targetTable,
                          targetRecordId: targetRecordId,
                          requestType: requestType.toUpperCase(),
                          reason: reasonController.text.trim().isEmpty
                              ? null
                              : reasonController.text.trim(),
                        );
                        if (context.mounted) {
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                '$requestType request submitted successfully! Awaiting verifier approval.',
                              ),
                              backgroundColor: Colors.green.shade700,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                          onSubmitted?.call();
                        }
                      } catch (e) {
                        setState(() => isSubmitting = false);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Failed to submit request: $e'),
                              backgroundColor: Colors.red.shade700,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: isEdit ? Colors.orange.shade800 : Colors.red.shade800,
                foregroundColor: Colors.white,
              ),
              child: isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text('Submit ${isEdit ? "Edit" : "Delete"} Request'),
            ),
          ],
        );
      },
    ),
  );
}
