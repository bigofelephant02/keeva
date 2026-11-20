import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/window_navigation.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/vault_workspace_layout.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/workspace_group_list.dart';
import 'package:keeplune/src/rust/api.dart';

void main() {
  test('the first entry query uses a remembered group from a later page', () async {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    final groups = WorkspaceGroupList();
    final calls = <String>[];
    final remembered = BridgeGroupSummary(
      id: 'remembered',
      name: 'Remembered',
      path: 'Remembered',
      depth: 1,
      hasChildren: false,
      entries: BigInt.one,
      recycleBin: false,
      recycled: false,
    );

    await controller.initializeWorkspace(
      access: _RememberedWorkspace(),
      groups: groups,
      isCurrent: () => true,
      prepare: () async {
        calls.add('prepare');
      },
      loadGroups: ({bool more = false}) async {
        calls.add(more ? 'more groups' : 'groups');
        groups.total = 1;
        if (more) {
          groups.groups = [remembered];
          groups.index = {remembered.id: remembered};
        }
      },
      loadEntries: () async {
        calls.add('entries: ${controller.current.location.group}');
      },
    );

    expect(calls, ['prepare', 'groups', 'more groups', 'entries: remembered']);
  });

  test('sidebar destination and return to entries are published together', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    controller.showContent(NavigationPane.detail);
    final updates = <WindowNavigation>[];
    container.listen(windowNavigationProvider, (_, value) => updates.add(value));
    final previous = controller.locationRevision;

    controller.chooseLocation(
      VaultNavigationLocation.forGroup('synthetic-group'),
      showContent: true,
    );
    expect(updates.single.pane, NavigationPane.entries);
    expect(updates.single.location.group, 'synthetic-group');
    expect(controller.locationRevision, previous + 1);
    controller.showContent(NavigationPane.detail);
    controller.toggleSidebar(WorkspacePaneMode.narrow, hasSelection: true);
    expect(container.read(windowNavigationProvider).location.group, 'synthetic-group');
    controller.resetSession();
    expect(container.read(windowNavigationProvider).location.section, VaultNavigationSection.all);
  });

  test('collapsed groups survive navigation and clear when the session ends', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    Set<String> collapsed() => container.read(windowNavigationProvider).collapsedGroups;

    controller.toggleGroup('parent');
    controller.toggleGroup('other');
    controller.showContent(NavigationPane.detail);
    controller.chooseLocation(VaultNavigationLocation.forGroup('child'), showContent: true);
    expect(collapsed(), {'parent', 'other'});

    controller.expandGroups({'parent', 'child'});
    expect(collapsed(), {'other'});
    controller.resetSession();
    expect(collapsed(), isEmpty);
  });

  test('window sorting keeps its direction after retiring a vault', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    EntryListSort sort() => container.read(windowNavigationProvider).entrySort;

    controller.sortEntries(EntryOrder.modified);
    expect(sort().order, EntryOrder.modified);
    expect(sort().descending, isTrue);
    controller.sortEntries(EntryOrder.modified);
    controller.resetSession();

    expect(sort().order, EntryOrder.modified);
    expect(sort().descending, isFalse);
  });

  test('navigation sends each new destination while an earlier write is pending', () async {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    final writes = <String?>[];
    final entered = Completer<void>();
    final finish = Completer<void>();
    Future<void> remember(String group) {
      controller.setLocation(VaultNavigationLocation.forGroup(group));
      return controller.rememberLocation(
        isCurrent: () => true,
        write: (location) async {
          writes.add(location.group);
          if (location.group == 'first') {
            entered.complete();
            await finish.future;
          }
        },
      );
    }

    final first = remember('first');
    await entered.future;
    final second = remember('obsolete');
    final third = remember('current');
    expect(writes, ['first', 'obsolete', 'current']);
    finish.complete();
    await Future.wait([first, second, third]);
  });

  test('a location rejected at confirmation is never displayed', () async {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    final location = Completer<VaultNavigationLocation>();
    var preparedGroup = '';
    final restoration = controller.restoreLocation(
      restore: (prepare) async {
        final candidate = await location.future;
        preparedGroup = candidate.group!;
        await prepare(candidate);
        return null;
      },
      isCurrent: () => true,
      hasGroup: (_) => true,
    );
    location.complete(VaultNavigationLocation.forGroup('obsolete'));
    await restoration;

    expect(container.read(windowNavigationProvider).location.group, isNull);
    expect(preparedGroup, 'obsolete');
  });

  test('window routing does not leak between provider scopes', () {
    final first = ProviderContainer.test();
    final second = ProviderContainer.test();
    first.read(windowNavigationProvider.notifier)
      ..showContent(NavigationPane.detail)
      ..toggleSidebar(VaultWorkspaceLayout(700).mode, hasSelection: true);
    expect(first.read(windowNavigationProvider).pane, NavigationPane.groups);
    expect(first.read(windowNavigationProvider).sidebarVisible, isTrue);
    expect(second.read(windowNavigationProvider).pane, NavigationPane.entries);
    expect(second.read(windowNavigationProvider).sidebarVisible, isTrue);
  });

  test(
    'sidebar adapts across three widths and content exits temporary groups',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(windowNavigationProvider.notifier);
      controller.toggleSidebar(
        VaultWorkspaceLayout(1120).mode,
        hasSelection: true,
      );
      expect(container.read(windowNavigationProvider).sidebarVisible, isFalse);
      controller.toggleSidebar(
        VaultWorkspaceLayout(824).mode,
        hasSelection: true,
      );
      expect(
        container.read(windowNavigationProvider).mediumSidebarRequested,
        isTrue,
      );
      controller.showContent(NavigationPane.detail);
      expect(
        container.read(windowNavigationProvider).mediumSidebarRequested,
        isFalse,
      );
      controller.toggleSidebar(
        VaultWorkspaceLayout(819).mode,
        hasSelection: true,
      );
      expect(
        container.read(windowNavigationProvider).pane,
        NavigationPane.groups,
      );
      controller.toggleSidebar(
        VaultWorkspaceLayout(819).mode,
        hasSelection: true,
      );
      expect(
        container.read(windowNavigationProvider).pane,
        NavigationPane.entries,
      );
    },
  );

  test('a resized sidebar changes both the panes and sidebar command', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowNavigationProvider.notifier);
    const layout = VaultWorkspaceLayout(850, sidebarWidth: 300);
    expect(layout.medium, isTrue);
    controller.showContent(NavigationPane.detail);
    controller.toggleSidebar(layout.mode, hasSelection: true);
    final state = container.read(windowNavigationProvider);
    expect(layout.visiblePanes(state, hasSelection: true).sidebar, isTrue);
    expect(layout.visiblePanes(state, hasSelection: true).detail, isFalse);
    expect(state.sidebarVisible, isTrue);
  });

  test(
    'session reset clears detail routing and retains wide sidebar preference',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(windowNavigationProvider.notifier);
      controller.toggleSidebar(
        VaultWorkspaceLayout(1200).mode,
        hasSelection: false,
      );
      controller.showContent(NavigationPane.detail);
      controller.toggleSidebar(
        VaultWorkspaceLayout(824).mode,
        hasSelection: true,
      );
      controller.resetSession();
      final state = container.read(windowNavigationProvider);
      expect(state.pane, NavigationPane.entries);
      expect(state.mediumSidebarRequested, isFalse);
      expect(state.sidebarVisible, isFalse);
    },
  );
}

class _RememberedWorkspace implements VaultWorkspaceAccess {
  @override
  bool get active => true;

  @override
  Future<VaultNavigationLocation?> restoreNavigationLocation(
    Future<bool> Function(VaultNavigationLocation) prepare,
  ) async {
    final candidate = VaultNavigationLocation.forGroup('remembered');
    return await prepare(candidate) ? candidate : null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
