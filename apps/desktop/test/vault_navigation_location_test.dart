import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_navigation_location.dart';

void main() {
  test('restores a saved group from a later page', () async {
    final groups = {'root'};
    final restored = await restoreVaultNavigation(
      read: () async => VaultNavigationLocation.forGroup('saved'),
      isCurrent: () => true,
      hasGroup: groups.contains,
      loadMoreGroups: () async => groups.add('saved'),
    );

    expect(restored?.group, 'saved');
  });

  test('uses the fallback location already resolved by Rust', () async {
    final restored = await restoreVaultNavigation(
      read: () async => const VaultNavigationLocation(VaultNavigationSection.all),
      isCurrent: () => true,
      hasGroup: (_) => false,
    );

    expect(restored?.section, VaultNavigationSection.all);
  });

  test('a session change during paging discards the restoration', () async {
    var current = true;
    final groups = {'root'};
    final restored = await restoreVaultNavigation(
      read: () async => VaultNavigationLocation.forGroup('saved'),
      isCurrent: () => current,
      hasGroup: groups.contains,
      loadMoreGroups: () async {
        current = false;
        return groups.add('saved');
      },
    );

    expect(restored, isNull);
  });
}
