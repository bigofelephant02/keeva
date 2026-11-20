import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_navigation_location.dart';

void main() {
  test('loads the sidebar row for a saved group from a later page', () async {
    final groups = {'root'};
    final ready = await prepareVaultNavigation(
      VaultNavigationLocation.forGroup('saved'),
      isCurrent: () => true,
      hasGroup: groups.contains,
      loadMoreGroups: () async => groups.add('saved'),
    );

    expect(ready, isTrue);
    expect(groups, contains('saved'));
  });

  test('uses the fallback location already resolved by Rust', () async {
    final ready = await prepareVaultNavigation(
      const VaultNavigationLocation(VaultNavigationSection.all),
      isCurrent: () => true,
      hasGroup: (_) => false,
      loadMoreGroups: () async => throw StateError('All entries needs no group rows'),
    );

    expect(ready, isTrue);
  });

  test('a session change during paging discards the restoration', () async {
    var current = true;
    final groups = {'root'};
    final ready = await prepareVaultNavigation(
      VaultNavigationLocation.forGroup('saved'),
      isCurrent: () => current,
      hasGroup: groups.contains,
      loadMoreGroups: () async {
        current = false;
        return groups.add('saved');
      },
    );

    expect(ready, isFalse);
  });
}
