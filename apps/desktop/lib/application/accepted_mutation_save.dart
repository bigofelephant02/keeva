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
