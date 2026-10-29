import 'draft_submission.dart';

enum DraftSaveResult {
  saved,
  revoked,
  invalidTotp,
  editUnconfirmed,
  saveUnconfirmed,
}

typedef DraftTransport = Future<Map<String, dynamic>?> Function(
  String method,
  Map<String, dynamic> arguments,
);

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
      final mutation = submission.mutation;
      final result = await invoke(mutation.method, mutation.arguments);
      if (!isCurrent()) return DraftSaveResult.revoked;
      if (result == null) return DraftSaveResult.editUnconfirmed;
      onStaged(result['dirty'] == true);
    }
    if (!isCurrent()) return DraftSaveResult.revoked;
    final saved = await invoke('save', const {});
    if (!isCurrent()) return DraftSaveResult.revoked;
    return saved?['dirty'] == false
        ? DraftSaveResult.saved
        : DraftSaveResult.saveUnconfirmed;
  }
}
