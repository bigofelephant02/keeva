/// Only persistent navigation destinations, without search or entry details.
enum VaultNavigationSection { all, favorites, recent, group }

class VaultNavigationLocation {
  const VaultNavigationLocation(this.section, {this.group});
  final VaultNavigationSection section;
  final String? group;

  factory VaultNavigationLocation.fromView({
    String? group,
    required bool favorites,
    required bool recent,
  }) => VaultNavigationLocation(
    group != null ? VaultNavigationSection.group
        : favorites ? VaultNavigationSection.favorites
        : recent ? VaultNavigationSection.recent
        : VaultNavigationSection.all,
    group: group,
  );

  bool get favorites => section == VaultNavigationSection.favorites;
  bool get recent => section == VaultNavigationSection.recent;

  VaultNavigationLocation selectSection(VaultNavigationSection next) =>
      VaultNavigationLocation(
        section == next ? VaultNavigationSection.all : next,
      );

  factory VaultNavigationLocation.forGroup(String? id) =>
      VaultNavigationLocation(
        id == null ? VaultNavigationSection.all : VaultNavigationSection.group,
        group: id,
      );

  static VaultNavigationLocation? parse(Object? raw) {
    if (raw is! Map) return null;
    final section = VaultNavigationSection.values
        .where((section) => section.name == raw['section'])
        .firstOrNull;
    if (section == null) return null;
    final group = raw['group'];
    if (section == VaultNavigationSection.group &&
        (group is! String || group.isEmpty || group.length > 128)) return null;
    return VaultNavigationLocation(
      section,
      group: section == VaultNavigationSection.group ? group as String : null,
    );
  }

  Map<String, dynamic> toMap() => {
    'section': section.name,
    if (group != null) 'group': group,
  };
}


/// Resolve optional stored navigation against the current Rust group projection.
Future<VaultNavigationLocation?> restoreVaultNavigation({
  required Future<VaultNavigationLocation?> Function() read,
  required bool Function() isCurrent,
  required bool Function(String) hasGroup,
  Future<bool> Function()? loadMoreGroups,
}) async {
  if (!isCurrent()) return null;
  final location = await read();
  if (!isCurrent() || location == null) return null;
  final group = location.group;
  if (group == null) return location;
  while (!hasGroup(group) && loadMoreGroups != null) {
    final loaded = await loadMoreGroups();
    if (!isCurrent()) return null;
    if (!loaded) break;
  }
  return VaultNavigationLocation.forGroup(hasGroup(group) ? group : null);
}
