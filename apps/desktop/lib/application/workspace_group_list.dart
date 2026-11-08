import '../bridge/group_queries.dart';
import '../src/rust/api.dart';

/// Session-scoped group projection shared by the sidebar and destination pickers.
class WorkspaceGroupList {
  List<BridgeGroupSummary> groups = const [];
  Map<String, BridgeGroupSummary> index = const {};
  int total = 0;
  BigInt? _revision;
  int _request = 0;

  Future<void> load({
    required Future<BridgeGroupPage> Function(int) read,
    required bool Function() sessionIsCurrent,
    required void Function(void Function()) update,
    required void Function(Object) onFailure,
    bool more = false,
  }) async {
    if (!sessionIsCurrent()) return;
    final request = ++_request;
    bool current() => request == _request && sessionIsCurrent();
    final count = more || groups.length < workspaceGroupPageSize
        ? workspaceGroupPageSize
        : groups.length;
    try {
      final page = await readWorkspaceGroups(
        read: read,
        isCurrent: current,
        count: count,
        previousIDs: more ? index.keys.toSet() : const {},
        previousRevision: more ? _revision : null,
        previousTotal: more ? total : null,
      );
      if (page == null || !current()) return;
      update(() {
        groups = page.append ? [...groups, ...page.groups] : page.groups;
        index = {for (final group in groups) group.id: group};
        total = page.total;
        _revision = page.revision;
      });
    } catch (failure) {
      if (current()) update(() => onFailure(failure));
    }
  }

  void reset() {
    _request++;
    groups = const [];
    index = const {};
    total = 0;
    _revision = null;
  }
}
