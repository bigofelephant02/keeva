import 'src/rust/api.dart' show BridgeRecycleOrigin;

/// Human-readable destination names from the current Rust group projection.
/// Missing paginated ancestors are indicated rather than inventing a full path.
String groupChoiceLabel(
  Map<String, dynamic> group,
  Iterable<Map<String, dynamic>> groups,
) {
  final path = group['path'];
  if (path is String && path.trim().isNotEmpty) return path.trim();
  final byID = {for (final item in groups) item['id']: item};
  final names = <String>[];
  final visited = <Object?>{};
  Map<String, dynamic>? current = group;
  while (current != null) {
    if (!visited.add(current['id'])) {
      names.insert(0, '…');
      break;
    }
    final name = (current['name'] as String?)?.trim() ?? '';
    names.insert(
      0,
      current['parent'] == null
          ? '密码库根目录'
          : name.isEmpty
          ? '未命名分组'
          : name,
    );
    final parent = current['parent'];
    if (parent == null) break;
    current = byID[parent];
    if (current == null) names.insert(0, '…');
  }
  return names.join(' › ');
}

typedef GroupLocationNode = ({
  String? parent,
  String? name,
  String? path,
  int? depth,
  bool recycleBin,
});

typedef GroupLocation = ({String? label, List<String> segments});

String groupDisplayName(String? name) {
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? '未命名分组' : trimmed;
}

/// Resolve a breadcrumb from group identities, without splitting display names.
GroupLocation entryGroupLocation(
  String? id,
  GroupLocationNode? Function(String id) lookup, {
  String? fallbackName,
  bool recycled = false,
}) {
  final group = id == null ? null : lookup(id);
  final path = group?.path?.trim();
  final name = (group?.name ?? fallbackName)?.trim();
  final label = path?.isNotEmpty == true
      ? path
      : name?.isNotEmpty == true
      ? name
      : id == null && fallbackName == null
      ? null
      : group?.depth == 0
      ? '密码库根目录'
      : '未命名分组';

  final names = <String>[];
  final seen = <String>{};
  var current = id;
  while (current != null && seen.add(current)) {
    final node = current == id ? group : lookup(current);
    if (node == null) break;
    if (recycled && node.recycleBin) {
      return (
        label: ['回收站', ...names.reversed].join(' › '),
        segments: ['回收站', if (names.isNotEmpty) names.first],
      );
    }
    final part = node.name?.trim() ?? '';
    if (!recycled && part.isEmpty) break;
    names.add(groupDisplayName(part));
    current = node.parent;
  }
  if (recycled) {
    return (
      label: label ?? '回收站',
      segments: ['回收站', if (group?.recycleBin == false) groupDisplayName(name)],
    );
  }
  return (
    label: label,
    segments: current == null
        ? names.reversed.toList(growable: false)
        : const [],
  );
}

String recycleOriginLabel(BridgeRecycleOrigin origin) {
  final path = origin.path;
  if (path == null || path.isEmpty) return '不可用';
  return origin.available ? path : '$path（不可用）';
}
