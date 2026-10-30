/// Only a pending receipt is held in Flutter; Rust owns inverse commands, stack
/// cursors and their commit lifecycle. Retry always writes the same candidate.
class StructuralUndoSaveCoordinator {
  int? _pendingRevision;
  int? get pendingRevision => _pendingRevision;
  Future<bool> run({
    required bool Function() isCurrent,
    required Future<int> Function() execute,
    required Future<void> Function(int) save,
  }) async {
    if (!isCurrent()) return false;
    if (_pendingRevision == null) {
      final accepted = await execute();
      if (!isCurrent()) return false;
      _pendingRevision = accepted;
    }
    if (!isCurrent()) return false;
    await save(_pendingRevision!);
    return isCurrent();
  }
}
