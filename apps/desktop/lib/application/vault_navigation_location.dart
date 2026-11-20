/// Only persistent navigation destinations, without search or entry details.
enum VaultNavigationSection { all, favorites, group }

class VaultNavigationLocation {
  const VaultNavigationLocation(this.section, {this.group});
  final VaultNavigationSection section;
  final String? group;

  bool get favorites => section == VaultNavigationSection.favorites;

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
        (group is! String || group.isEmpty || group.length > 128))
      return null;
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

/// Load sidebar rows needed to display the candidate supplied by Rust.
Future<bool> prepareVaultNavigation(
  VaultNavigationLocation candidate, {
  required bool Function() isCurrent,
  required bool Function(String) hasGroup,
  Future<bool> Function()? loadMoreGroups,
}) async {
  final group = candidate.group;
  if (group != null && loadMoreGroups != null) {
    while (isCurrent() && !hasGroup(group)) {
      if (!await loadMoreGroups()) break;
    }
  }
  return isCurrent();
}
