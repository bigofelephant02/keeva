import '../src/rust/api.dart' show BridgeMutationRetryAction, mutationRetryAction;

/// UI keeps only the accepted revision. Rust owns the candidate and business
/// state. Once accepted, every retry persists that exact receipt without
/// invoking the mutation again or querying a newer candidate.
class AcceptedMutationSaveCoordinator {
  int? _pendingRevision;
  int? get pendingRevision => _pendingRevision;
  BridgeMutationRetryAction nextAction({bool staged = false}) =>
      mutationRetryAction(revision: _pendingRevision == null ? null : BigInt.from(_pendingRevision!), staged: staged);

  void recordAccepted(int revision, {void Function(int)? onAccepted}) {
    if (_pendingRevision != null) return;
    _pendingRevision = revision;
    onAccepted?.call(revision);
  }

  Future<bool> run({
    required bool Function() isCurrent,
    required Future<int> Function() execute,
    required Future<void> Function(int) save,
    void Function(int)? onAccepted,
  }) async {
    if (!isCurrent()) return false;
    if (nextAction() == BridgeMutationRetryAction.submit) {
      final accepted = await execute();
      if (!isCurrent()) return false;
      recordAccepted(accepted, onAccepted: onAccepted);
    }
    final revision = _pendingRevision;
    if (!isCurrent() || revision == null ||
        nextAction(staged: true) != BridgeMutationRetryAction.persistAccepted) return false;
    await save(revision);
    return isCurrent();
  }
}
