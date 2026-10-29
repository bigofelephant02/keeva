enum MutationSaveResult { saved, revoked, editUnconfirmed, saveUnconfirmed }

typedef MutationTransport = Future<Map<String, dynamic>?> Function(
  String method,
  Map<String, dynamic> arguments,
);

/// Acknowledges a candidate before saving it; retries never repeat a mutation.
class MutationSaveCoordinator {
  const MutationSaveCoordinator();

  Future<MutationSaveResult> run({
    required bool staged,
    required String method,
    required Map<String, dynamic> arguments,
    required bool Function() isCurrent,
    required MutationTransport invoke,
    required void Function(bool dirty) onStaged,
  }) async {
    if (!isCurrent()) return MutationSaveResult.revoked;
    if (!staged) {
      final result = await invoke(method, arguments);
      if (!isCurrent()) return MutationSaveResult.revoked;
      if (result == null) return MutationSaveResult.editUnconfirmed;
      onStaged(result['dirty'] == true);
    }
    if (!isCurrent()) return MutationSaveResult.revoked;
    final saved = await invoke('save', const {});
    if (!isCurrent()) return MutationSaveResult.revoked;
    return saved?['dirty'] == false
        ? MutationSaveResult.saved
        : MutationSaveResult.saveUnconfirmed;
  }
}
