import 'draft_submission.dart';
import 'mutation_save.dart';

enum DraftSaveResult {
  saved,
  revoked,
  invalidTotp,
  editUnconfirmed,
  saveUnconfirmed,
}

typedef DraftTransport = MutationTransport;

/// Coordinates one submission; the window supplies its current session fence.
/// A staged retry only writes the already accepted candidate to disk.
class DraftSaveCoordinator {
  const DraftSaveCoordinator();

  Future<DraftSaveResult> run({
    required DraftSubmission submission,
    required bool staged,
    required bool Function() isCurrent,
    required Future<bool> Function(String) validateTotp,
    required DraftTransport invoke,
    required void Function(bool dirty) onStaged,
  }) async {
    if (!isCurrent()) return DraftSaveResult.revoked;
    if (!staged) {
      final otp = submission.draft.fields
          .where((field) => field.name == 'otp' && !field.removed)
          .firstOrNull;
      if (otp != null && otp.value.trim().isNotEmpty) {
        final valid = await validateTotp(otp.value.trim());
        if (!isCurrent()) return DraftSaveResult.revoked;
        if (!valid) return DraftSaveResult.invalidTotp;
      }
    }
    final mutation = submission.mutation;
    final result = await const MutationSaveCoordinator().run(
      staged: staged,
      method: mutation.method,
      arguments: mutation.arguments,
      isCurrent: isCurrent,
      invoke: invoke,
      onStaged: onStaged,
    );
    if (!isCurrent()) return DraftSaveResult.revoked;
    return switch (result) {
      MutationSaveResult.saved => DraftSaveResult.saved,
      MutationSaveResult.revoked => DraftSaveResult.revoked,
      MutationSaveResult.editUnconfirmed => DraftSaveResult.editUnconfirmed,
      MutationSaveResult.saveUnconfirmed => DraftSaveResult.saveUnconfirmed,
    };
  }
}
