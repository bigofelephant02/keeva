/// UI keeps only the accepted revision. Rust owns the candidate and business
/// state. Once accepted, every retry persists that exact receipt without
/// invoking the mutation again or querying a newer candidate.
class AcceptedMutationSaveCoordinator {
  int? _pendingRevision;
  int? get pendingRevision => _pendingRevision;
  Future<bool> run({
    required bool Function() isCurrent,
    required Future<int> Function() execute,
    required Future<void> Function(int) save,
    void Function(int)? onAccepted,
  }) async {
    if (!isCurrent()) return false;
    if (_pendingRevision == null) {
      final accepted = await execute();
      if (!isCurrent()) return false;
      _pendingRevision = accepted;
      onAccepted?.call(accepted);
    }
    if (!isCurrent()) return false;
    await save(_pendingRevision!);
    return isCurrent();
  }
}

/// A file-changing command can leave only after an already submitted revision
/// is clean. Input that has not been submitted never reaches this flow.
Future<bool> finishSubmittedVaultChanges({
  required bool Function() isCurrent,
  required Future<bool> Function() hasSubmittedChanges,
  required Future<bool> Function() save,
}) async {
  if (!isCurrent()) return false;
  final dirty = await hasSubmittedChanges();
  if (!isCurrent()) return false;
  return (!dirty || await save()) && isCurrent();
}
