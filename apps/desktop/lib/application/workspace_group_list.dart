import '../bridge/group_queries.dart' show workspaceGroupPageSize;
import '../group_labels.dart';
import '../src/rust/api.dart';
import 'vault_workspace_access.dart';

/// Session-scoped group projection shared by the sidebar and destination pickers.
class WorkspaceGroupList {
  List<BridgeGroupSummary> groups = const [];
  Map<String, BridgeGroupSummary> index = const {};
  int total = 0;
  BigInt? _revision;
  int _request = 0;

  Map<String, Map<String, dynamic>>? _pickerIndex;
  List<Map<String, dynamic>>? _pickerGroups;
  Map<String, Map<String, dynamic>> get pickerIndex => _pickerIndex ??= {
        for (final group in groups)
          group.id: Map.unmodifiable({
            'id': group.id,
            'parent': group.parent,
            'name': group.name,
            'path': group.path,
            'tags': group.tags,
            'depth': group.depth,
            'has_children': group.hasChildren,
            'entries': group.entries.toInt(),
            'recycle_bin': group.recycleBin,
            'canReceiveEntries': group.canReceiveEntries,
            'recycled': group.recycled,
          }),
      };

  List<Map<String, dynamic>> get pickerGroups =>
      _pickerGroups ??= List.unmodifiable(pickerIndex.values);

  GroupLocationNode? locationNode(String id) {
    final group = index[id];
    if (group == null) return null;
    return (
      parent: group.parent,
      name: group.name,
      path: group.path,
      depth: group.depth,
      recycleBin: group.recycleBin,
    );
  }

  bool get hasMore => groups.length < total;
  bool isAtRevision(int revision) => _revision == BigInt.from(revision);

  int? recycledEntryCountAt(int revision) {
    if (hasMore || _revision != BigInt.from(revision)) return null;
    return groups
        .where((group) => group.recycleBin || group.recycled)
        .fold<int>(0, (count, group) => count + group.entries.toInt());
  }

  Future<bool> loadMore(Future<void> Function() loadPage) async {
    if (!hasMore) return false;
    final previous = groups.length;
    await loadPage();
    return groups.length > previous;
  }

  Future<void> load({
    required RustVaultWorkspaceAccess access,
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
      final page = await access.workspaceGroups(
        count: count,
        previousIDs: more ? index.keys.toList(growable: false) : const [],
        previousRevision: more ? _revision : null,
        previousTotal: more ? total : null,
      );
      if (!current()) return;
      update(() {
        groups = page.append ? [...groups, ...page.groups] : page.groups;
        index = {for (final group in groups) group.id: group};
        _pickerIndex = null;
        _pickerGroups = null;
        total = page.total.toInt();
        _revision = page.revision;
      });
    } on UnimplementedError {
      rethrow;
    } catch (failure) {
      if (current()) update(() => onFailure(failure));
    }
  }

  void reset() {
    _request++;
    groups = const [];
    index = const {};
    _pickerIndex = null;
    _pickerGroups = null;
    total = 0;
    _revision = null;
  }
}
