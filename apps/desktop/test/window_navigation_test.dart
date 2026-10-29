import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/window_navigation.dart';

void main() {
  test('window routing does not leak between provider scopes', () {
    final first = ProviderContainer.test();
    final second = ProviderContainer.test();
    first.read(windowNavigationProvider.notifier)
      ..showContent(NavigationPane.detail, 700)
      ..toggleSidebar(700, hasSelection: true);
    expect(first.read(windowNavigationProvider).pane, NavigationPane.groups);
    expect(first.read(windowNavigationProvider).sidebarVisible, isFalse);
    expect(second.read(windowNavigationProvider).pane, NavigationPane.entries);
    expect(second.read(windowNavigationProvider).sidebarVisible, isTrue);
  });

  test(
    'sidebar adapts across three widths and content exits temporary groups',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(windowNavigationProvider.notifier);
      controller.toggleSidebar(1120, hasSelection: true);
      expect(container.read(windowNavigationProvider).sidebarVisible, isFalse);
      controller.toggleSidebar(900, hasSelection: true);
      expect(
        container.read(windowNavigationProvider).mediumSidebarRequested,
        isTrue,
      );
      controller.showContent(NavigationPane.detail, 900);
      expect(
        container.read(windowNavigationProvider).mediumSidebarRequested,
        isFalse,
      );
      controller.toggleSidebar(819, hasSelection: true);
      expect(
        container.read(windowNavigationProvider).pane,
        NavigationPane.groups,
      );
      controller.toggleSidebar(819, hasSelection: true);
      expect(
        container.read(windowNavigationProvider).pane,
        NavigationPane.entries,
      );
    },
  );

  test(
    'session reset clears detail routing and retains wide sidebar preference',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(windowNavigationProvider.notifier);
      controller.toggleSidebar(1200, hasSelection: false);
      controller.showContent(NavigationPane.detail, 1200);
      controller.toggleSidebar(900, hasSelection: true);
      controller.resetSession();
      final state = container.read(windowNavigationProvider);
      expect(state.pane, NavigationPane.entries);
      expect(state.mediumSidebarRequested, isFalse);
      expect(state.sidebarVisible, isFalse);
    },
  );
}
