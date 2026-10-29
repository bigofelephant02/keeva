import 'dart:convert';

/// Freeze the entire transaction before an authorization panel can yield.
class BatchMutation {
  BatchMutation(List<Map<String, dynamic>> operations)
    : ids = List.unmodifiable(operations.map((item) => item['id'])),
      encoded = jsonEncode({'kind': 'batch', 'operations': operations});

  final List<Object?> ids;
  final String encoded;

  bool matches({
    required bool selecting,
    required Iterable<String> selected,
    required Iterable<String> visible,
  }) {
    final selectedIDs = selected.toSet(), visibleIDs = visible.toSet();
    return selecting &&
        ids.isNotEmpty &&
        ids.every((id) => id is String) &&
        ids.toSet().length == ids.length &&
        selectedIDs.length == ids.length &&
        ids.every((id) => selectedIDs.contains(id) && visibleIDs.contains(id));
  }
}

class BatchMutationCoordinator {
  const BatchMutationCoordinator();

  Future<bool> run({
    required bool Function() isCurrent,
    required bool Function() matchesSelection,
    required bool Function() isAuthorized,
    required Future<void> Function() authorize,
    required void Function() onStart,
    required Future<Map<String, dynamic>?> Function() mutate,
  }) async {
    if (!isCurrent() || !matchesSelection()) return false;
    if (!isAuthorized()) {
      await authorize();
      if (!isCurrent() || !isAuthorized() || !matchesSelection()) return false;
    }
    onStart();
    if (!isCurrent() || !matchesSelection()) return false;
    final result = await mutate();
    return isCurrent() && matchesSelection() && result != null;
  }
}
