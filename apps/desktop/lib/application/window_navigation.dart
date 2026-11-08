import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vault_navigation_location.dart';

enum NavigationPane { groups, entries, detail }

enum WorkspacePaneMode { narrow, medium, wide }

/// Presentation state only. No vault data, credentials or Rust session tokens.
class WindowNavigation {
  const WindowNavigation({
    this.sidebarVisible = true,
    this.mediumSidebarRequested = false,
    this.pane = NavigationPane.entries,
    this.location = const VaultNavigationLocation(VaultNavigationSection.all),
  });
  final bool sidebarVisible;
  final bool mediumSidebarRequested;
  final NavigationPane pane;
  final VaultNavigationLocation location;
}

final windowNavigationProvider =
    NotifierProvider<WindowNavigationController, WindowNavigation>(
      WindowNavigationController.new,
    );

class WindowNavigationController extends Notifier<WindowNavigation> {
  bool _sidebarManuallyHidden = false;
  int _locationRevision = 0;
  int get locationRevision => _locationRevision;

  Future<void> _locationWrite = Future.value();

  Future<void> restoreLocation({
    required Future<VaultNavigationLocation?> Function() read,
    required bool Function() isCurrent,
    required bool Function(String) hasGroup,
    Future<bool> Function()? loadMoreGroups,
    bool Function()? enabled,
  }) async {
    final revision = _locationRevision;
    bool current() => isCurrent() &&
        revision == _locationRevision && (enabled?.call() ?? true);
    if (!current()) return;
    try {
      final location = await restoreVaultNavigation(
        read: read,
        isCurrent: current,
        hasGroup: hasGroup,
        loadMoreGroups: loadMoreGroups,
      );
      if (current() && location != null) setLocation(location);
    } catch (_) {
      // Optional navigation state cannot prevent entering the vault.
    }
  }

  Future<void> rememberLocation({
    required Future<void> Function(VaultNavigationLocation) write,
    required bool Function() isCurrent,
    bool Function()? enabled,
  }) {
    final location = state.location;
    final revision = _locationRevision;
    return _locationWrite = _locationWrite.then((_) async {
      if (isCurrent() && revision == _locationRevision && (enabled?.call() ?? true)) {
        await write(location);
      }
    }).catchError((Object _) {
      // Browsing remains available when local navigation storage fails.
    });
  }

  @override
  WindowNavigation build() => const WindowNavigation();

  void showPane(NavigationPane pane) {
    state = WindowNavigation(
      sidebarVisible: state.sidebarVisible,
      mediumSidebarRequested: state.mediumSidebarRequested,
      pane: pane,
      location: state.location,
    );
  }

  void showContent(NavigationPane pane) {
    state = WindowNavigation(
      sidebarVisible: !_sidebarManuallyHidden,
      pane: pane,
      location: state.location,
    );
  }

  void setLocation(VaultNavigationLocation location) {
    _locationRevision++;
    state = WindowNavigation(
      sidebarVisible: state.sidebarVisible,
      mediumSidebarRequested: state.mediumSidebarRequested,
      pane: state.pane,
      location: location,
    );
  }

  void chooseLocation(
    VaultNavigationLocation location, {
    required bool showContent,
  }) {
    _locationRevision++;
    state = WindowNavigation(
      sidebarVisible: showContent
          ? !_sidebarManuallyHidden
          : state.sidebarVisible,
      mediumSidebarRequested: !showContent && state.mediumSidebarRequested,
      location: location,
    );
  }

  void clearGroup() {
    if (state.location.group != null) {
      setLocation(const VaultNavigationLocation(VaultNavigationSection.all));
    }
  }

  void toggleSidebar(WorkspacePaneMode mode, {required bool hasSelection}) {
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
        location: state.location,
      );
    } else {
      _sidebarManuallyHidden = state.sidebarVisible;
      state = WindowNavigation(
        sidebarVisible: !state.sidebarVisible,
        mediumSidebarRequested: state.mediumSidebarRequested,
        pane: state.pane,
        location: state.location,
      );
    }
  }

  void resetSession() {
    _locationRevision++;
    // Preserve the user's wide-window sidebar preference, clear session routing.
    state = WindowNavigation(sidebarVisible: state.sidebarVisible);
  }
}
