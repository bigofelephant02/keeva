import 'package:flutter_riverpod/flutter_riverpod.dart';

enum NavigationPane { groups, entries, detail }

enum WorkspacePaneMode { narrow, medium, wide }

/// Presentation state only. No vault data, credentials or Rust session tokens.
class WindowNavigation {
  const WindowNavigation({
    this.sidebarVisible = true,
    this.mediumSidebarRequested = false,
    this.pane = NavigationPane.entries,
  });
  final bool sidebarVisible;
  final bool mediumSidebarRequested;
  final NavigationPane pane;
}

final windowNavigationProvider =
    NotifierProvider<WindowNavigationController, WindowNavigation>(
      WindowNavigationController.new,
    );

class WindowNavigationController extends Notifier<WindowNavigation> {
  bool _sidebarManuallyHidden = false;

  @override
  WindowNavigation build() => const WindowNavigation();

  void showPane(NavigationPane pane) {
    state = WindowNavigation(
      sidebarVisible: state.sidebarVisible,
      mediumSidebarRequested: state.mediumSidebarRequested,
      pane: pane,
    );
  }

  void showContent(NavigationPane pane) {
    state = WindowNavigation(
      sidebarVisible: !_sidebarManuallyHidden,
      pane: pane,
    );
  }

  void toggleSidebar(
    WorkspacePaneMode mode, {
    required bool hasSelection,
  }) {
    if (mode == WorkspacePaneMode.narrow) {
      showPane(
        state.pane == NavigationPane.groups
            ? NavigationPane.entries
            : NavigationPane.groups,
      );
    } else if (mode == WorkspacePaneMode.medium && hasSelection) {
      state = WindowNavigation(
        sidebarVisible: state.sidebarVisible,
        mediumSidebarRequested: !state.mediumSidebarRequested,
        pane: state.pane,
      );
    } else {
      _sidebarManuallyHidden = state.sidebarVisible;
      state = WindowNavigation(
        sidebarVisible: !state.sidebarVisible,
        mediumSidebarRequested: state.mediumSidebarRequested,
        pane: state.pane,
      );
    }
  }

  void resetSession() {
    // Preserve the user's wide-window sidebar preference, clear session routing.
    state = WindowNavigation(sidebarVisible: state.sidebarVisible);
  }
}
