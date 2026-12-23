import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, ValueChanged, VoidCallback;

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/diagnostics.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_save.dart';
import 'access_feedback.dart';

class AppSettingsSnapshot {
  const AppSettingsSnapshot({
    required this.projection,
    required this.diagnostics,
    required this.access,
    required this.session,
    required this.library,
    required this.writable,
    required this.saveBlock,
  });

  final SettingsProjectionView projection;
  final DiagnosticStatusView diagnostics;
  final AccessView access;
  final String? session;
  final LibrarySettingsView? library;
  final bool writable;
  final SaveBlockKindView? saveBlock;
}

class AppSettingsCoordinator extends ChangeNotifier {
  AppSettingsCoordinator({
    required this.host,
    this.onSessionChanged,
    this.onQuickUnlockNotice,
  }) {
    _snapshot = _readSnapshot(notifySessionChange: false);
    _events = host.events.listen(_onEvent);
    _changes = host.changes.listen((_) => refresh());
  }

  final EffectHost host;
  final VoidCallback? onSessionChanged;
  final ValueChanged<String>? onQuickUnlockNotice;

  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<void> _changes;
  late AppSettingsSnapshot _snapshot;
  bool _savingPreference = false;
  bool _updatingQuickUnlock = false;
  bool _disposed = false;

  AppSettingsSnapshot get snapshot => _snapshot;
  bool get isSavingPreference => _savingPreference;
  bool get isUpdatingQuickUnlock => _updatingQuickUnlock;
  bool get isBusy => _savingPreference || _updatingQuickUnlock;

  AppSettingsSnapshot _readSnapshot({
    String? previousSession,
    required bool notifySessionChange,
  }) {
    final projection = settingsProjection();
    final diagnostics = diagnosticStatus();
    final access = accessView();
    String? session;
    LibrarySettingsView? library;
    var writable = false;
    SaveBlockKindView? saveBlock;
    if (access.phase == AccessPhase.unlocked && access.target != null) {
      try {
        final start = workspaceStart(navigationDepth: 0);
        library = workspaceLibrarySettings(session: start.session);
        session = start.session;
        writable = start.writeRestriction == null;
        saveBlock = saveBlockKind();
      } on OpenErrorView {
        // The workspace was closed before its projection could be read.
      } on DraftSaveIssueView {
        // The session changed before the settings projection could be read.
      }
    }
    if (notifySessionChange &&
        previousSession != null &&
        session != previousSession) {
      onSessionChanged?.call();
    }
    return AppSettingsSnapshot(
      projection: projection,
      diagnostics: diagnostics,
      access: access,
      session: session,
      library: library,
      writable: writable,
      saveBlock: saveBlock,
    );
  }

  void refresh() {
    if (_disposed) return;
    _snapshot = _readSnapshot(
      previousSession: _snapshot.session,
      notifySessionChange: true,
    );
    notifyListeners();
  }

  void _onEvent(EventView event) {
    if (_disposed) return;
    switch (event) {
      case EventView_QuickUnlockEnabled() || EventView_QuickUnlockDisabled():
        _updatingQuickUnlock = false;
      case EventView_QuickUnlockEnableFailed(:final error):
        _updatingQuickUnlock = false;
        final notice = quickUnlockEnableNotice(
          error,
          _snapshot.access.biometric,
        );
        if (notice != null) onQuickUnlockNotice?.call(notice);
      case EventView_Unlocked() || EventView_Locked() || EventView_Created():
        break;
      default:
        return;
    }
    refresh();
  }

  Future<void> _savePreference(
    Future<bool> Function() write, {
    required VoidCallback onFailure,
  }) async {
    if (_disposed || _savingPreference) return;
    _savingPreference = true;
    notifyListeners();
    var persisted = false;
    var failed = false;
    try {
      persisted = await write();
      if (_disposed) return;
      _snapshot = _readSnapshot(
        previousSession: _snapshot.session,
        notifySessionChange: true,
      );
      if (!persisted) failed = true;
    } on Object {
      if (_disposed) return;
      _snapshot = _readSnapshot(
        previousSession: _snapshot.session,
        notifySessionChange: true,
      );
      failed = true;
    } finally {
      if (!_disposed) {
        _savingPreference = false;
        notifyListeners();
      }
    }
    if (_disposed) return;
    if (persisted) {
      await host.notifyChanged();
    } else if (failed) {
      onFailure();
    }
  }

  Future<void> changeColorStyle(
    ColorStyleView style, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.colorStyle == style) return;
    await _savePreference(
      () => setColorStyle(style: style),
      onFailure: onFailure,
    );
  }

  Future<void> changeAppearanceMode(
    AppearanceModeView mode, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.appearanceMode == mode) return;
    await _savePreference(
      () => setAppearanceMode(mode: mode),
      onFailure: onFailure,
    );
  }

  Future<void> changeSurfaceMaterial(
    SurfaceMaterialView material, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.surfaceMaterial == material) return;
    await _savePreference(
      () => setSurfaceMaterial(material: material),
      onFailure: onFailure,
    );
  }

  Future<void> changeIconPack(
    IconPackView pack, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.iconPack == pack) return;
    await _savePreference(() => setIconPack(pack: pack), onFailure: onFailure);
  }

  Future<void> changeUnlockLanding(
    UnlockLandingView landing, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.unlockLanding == landing) return;
    await _savePreference(
      () => setUnlockLanding(landing: landing),
      onFailure: onFailure,
    );
  }

  Future<void> changeIdleTimeout(
    IdleTimeoutView timeout, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.idleTimeout == timeout) return;
    await _savePreference(
      () => setIdleTimeout(timeout: timeout),
      onFailure: onFailure,
    );
  }

  Future<void> changeLockOnScreenSleep(
    bool enabled, {
    required VoidCallback onFailure,
  }) => _savePreference(
    () => setLockOnScreenSleep(enabled: enabled),
    onFailure: onFailure,
  );

  Future<void> changeClipboardTimeout(
    ClipboardTimeoutView timeout, {
    required VoidCallback onFailure,
  }) async {
    if (_snapshot.projection.clipboardTimeout == timeout) return;
    await _savePreference(
      () => setClipboardTimeout(timeout: timeout),
      onFailure: onFailure,
    );
  }

  Future<void> toggleQuickUnlock(bool enabled) async {
    final target = _snapshot.access.target;
    if (_disposed ||
        target == null ||
        _updatingQuickUnlock ||
        !_snapshot.projection.canToggleQuickUnlock) {
      return;
    }
    _updatingQuickUnlock = true;
    notifyListeners();
    try {
      await host.run(
        setQuickUnlock(
          id: target.id,
          enabled: enabled,
          nowMs: BigInt.from(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    } on Object {
      if (!_disposed) {
        onQuickUnlockNotice?.call(
          enabled ? '开启快速解锁失败，请稍后重试' : '关闭快速解锁失败，请稍后重试',
        );
      }
    } finally {
      if (!_disposed) {
        _updatingQuickUnlock = false;
        refresh();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_events.cancel());
    unawaited(_changes.cancel());
    super.dispose();
  }
}
