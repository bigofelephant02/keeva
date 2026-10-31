import 'draft_submission.dart';
import 'accepted_mutation_save.dart';

enum DraftSaveResult { saved, revoked, invalidTotp }

/// Presentation submission checks plus the same accepted-revision lifecycle
/// used by other mutations. This class never constructs a business command.
class DraftSaveCoordinator {
  const DraftSaveCoordinator();
  Future<DraftSaveResult> run({
    required DraftSubmission submission,
    required AcceptedMutationSaveCoordinator receipt,
    required bool Function() isCurrent,
    required Future<bool> Function(String) validateTotp,
    required Future<int> Function(DraftSubmission) accept,
    required Future<void> Function(int) save,
    required void Function(int) onAccepted,
  }) async {
    if (!isCurrent()) return DraftSaveResult.revoked;
    if (receipt.pendingRevision == null) {
      final otp = submission.draft.fields
          .where((field) => field.name == 'otp' && !field.removed)
          .firstOrNull;
      if (otp != null && otp.value.trim().isNotEmpty) {
        final valid = await validateTotp(otp.value.trim());
        if (!isCurrent()) return DraftSaveResult.revoked;
        if (!valid) return DraftSaveResult.invalidTotp;
      }
    }
    final saved = await receipt.run(
      isCurrent: isCurrent,
      execute: () => accept(submission),
      save: save,
      onAccepted: onAccepted,
    );
    return saved && isCurrent()
        ? DraftSaveResult.saved
        : DraftSaveResult.revoked;
  }
}
