import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:material_ui/material_ui.dart' show EditableText, Key, UniqueKey;

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session_views.dart';
import 'access_feedback.dart';
import 'native_menu.dart';
import 'remote_sources_controller.dart' show RemoteFolderPick;
import 'shared/workspace_menu_port.dart';

/// Coordinates UI/modal shell state and native menu/close queries without
/// accessing private workspace internals or duplicating Core business state.
class AppShellCoordinator extends ChangeNotifier {
  AppShellCoordinator({
    AccessView Function()? readAccess,
    List<ConnectionSummaryView> Function()? readConnections,
  }) : _readAccess = readAccess ?? accessView,
       _readConnections = readConnections ?? listConnections,
       _access = (readAccess ?? accessView)(),
       _connections = (readConnections ?? listConnections)();

  final AccessView Function() _readAccess;
  final List<ConnectionSummaryView> Function() _readConnections;

  AccessView _access;
  List<ConnectionSummaryView> _connections;
  Key _unlockFormKey = UniqueKey();
  bool _creating = false;
  bool _creatingBusy = false;
  String? _createError;
  RemoteFolderPick? _createInitialDestination;
  bool _generatorOpen = false;
  bool _remoteTaskOpen = false;
  bool _settingsOpen = false;
  bool _disposed = false;

  AccessView get access => _access;
  List<ConnectionSummaryView> get connections => _connections;
  bool get isUnlocked => _access.phase == AccessPhase.unlocked;
  Key get unlockFormKey => _unlockFormKey;
  bool get creating => _creating;
  bool get creatingBusy => _creatingBusy;
  String? get createError => _createError;
  RemoteFolderPick? get createInitialDestination => _createInitialDestination;
  bool get generatorOpen => _generatorOpen;
  bool get remoteTaskOpen => _remoteTaskOpen;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _resetForms() {
    _creating = false;
    _creatingBusy = false;
    _createError = null;
    _createInitialDestination = null;
    _generatorOpen = false;
    _unlockFormKey = UniqueKey();
  }

  /// Refreshes Core access and connection projections. Returns true if the shell
  /// transitioned from unlocked to non-unlocked and reset foreground forms.
  bool refreshAccess() {
    final wasUnlocked = isUnlocked;
    _access = _readAccess();
    _connections = _readConnections();
    final lockedFromUnlocked = wasUnlocked && !isUnlocked;
    if (lockedFromUnlocked) _resetForms();
    _notify();
    return lockedFromUnlocked;
  }

  void openCreate({RemoteFolderPick? initialDestination}) {
    _creating = true;
    _createError = null;
    _createInitialDestination = initialDestination;
    _unlockFormKey = UniqueKey();
    _notify();
  }

  void cancelCreate() {
    _creating = false;
    _createError = null;
    _createInitialDestination = null;
    _notify();
  }

  void prepareOpenVault() {
    _creating = false;
    _createError = null;
    _createInitialDestination = null;
    _unlockFormKey = UniqueKey();
    _notify();
  }

  void openGenerator() {
    if (_generatorOpen) return;
    _generatorOpen = true;
    _notify();
  }

  void closeGenerator() {
    if (!_generatorOpen) return;
    _generatorOpen = false;
    _notify();
  }

  void setRemoteTaskOpen(bool open) {
    if (_remoteTaskOpen == open) return;
    _remoteTaskOpen = open;
    _notify();
  }

  void finishRemoteTask({RemoteFolderPick? createAt}) {
    _remoteTaskOpen = false;
    _connections = _readConnections();
    if (createAt != null) {
      _creating = true;
      _createError = null;
      _createInitialDestination = createAt;
      _unlockFormKey = UniqueKey();
    }
    _notify();
  }

  void setSettingsOpen(bool open) {
    if (_settingsOpen == open) return;
    _settingsOpen = open;
    _notify();
  }

  void beginCreating() {
    _creatingBusy = true;
    _createError = null;
    _notify();
  }

  void finishCreatingIfBusy() {
    if (!_creatingBusy) return;
    _creatingBusy = false;
    _notify();
  }

  void handleCreatedEvent() {
    _creating = false;
    _creatingBusy = false;
    _createError = null;
    _createInitialDestination = null;
    _access = _readAccess();
    _connections = _readConnections();
    _notify();
  }

  void handleCreateFailedEvent(
    OpenErrorView error,
    CreatedKeyFileStateView? keyFile,
  ) {
    _creatingBusy = false;
    if (_creating) {
      _createError = createFailureText(error, keyFile);
    }
    _notify();
  }

  void handleLockedEvent() {
    _access = _readAccess();
    _connections = _readConnections();
    _resetForms();
    _notify();
  }

  bool isComposing(WorkspaceMenuPort? workspace, EditableText? focusedField) =>
      (workspace?.hasUnsubmittedInput ?? false) &&
      focusedField?.controller.value.composing.isCollapsed == false;

  bool shouldShowCopyToast(WorkspaceMenuPort? workspace) =>
      !_generatorOpen && workspace?.suppressesCopyToast != true;

  NativeMenuContext buildMenuContext(
    WorkspaceMenuPort? workspace, {
    required bool isComposing,
  }) => NativeMenuContext(
    window: 'main',
    modal:
        _generatorOpen ||
        _settingsOpen ||
        _remoteTaskOpen ||
        workspace?.isMenuModal == true,
    busy: _creatingBusy || workspace?.isMenuBusy == true || isComposing,
    unsubmitted: workspace?.hasUnsubmittedInput ?? false,
    session: workspace?.activeSession,
    entry: workspace?.selectedEntryId,
    group: workspace?.activeGroupId,
    inRecycle: workspace?.isInRecycle ?? false,
  );

  bool canRequestCloseFor({
    required bool mounted,
    required bool isCurrentRoute,
    required WorkspaceMenuPort? workspace,
    required bool isComposing,
  }) =>
      mounted &&
      isCurrentRoute &&
      !buildMenuContext(workspace, isComposing: isComposing).modal &&
      !_creatingBusy &&
      !isComposing;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
