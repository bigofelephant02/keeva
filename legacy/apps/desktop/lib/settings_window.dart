import 'package:keeplune_ui/keeplune_ui.dart';

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'keelune_theme.dart';
import 'application/settings_pending_work.dart';
import 'preferences_dialog.dart';
import 'src/rust/api.dart' as core;

import 'platform/settings_window_access.dart';

typedef _BackupLocationAction = Future<Map<String, dynamic>?> Function({
  required String presentation,
  required String operation,
});

// Decode without mutating presentation. A failed/foreign reconciliation must
// never invalidate the current window or replace its pending form input.
typedef _SettingsSnapshot = ({
  String presentation,
  AppPreferences preferences,
  Map<String, dynamic> storedPreferences,
  bool quickUnlockAvailable,
  QuickUnlockPresentation quickUnlock,
  BackupLocationSnapshot backupLocation,
  Object? preferenceWrite,
  Object? backupLocationWrite,
});

_SettingsSnapshot? _settingsSnapshot(Object? raw) {
  if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
  final available = raw['quickUnlockAvailable'];
  final presentation = raw['presentation'];
  final stored = raw['preferences'];
  if (stored is! Map || stored.keys.any((key) => key is! String)) return null;
  final storedPreferences = Map<String, dynamic>.from(stored);
  final AppPreferences preferences;
  try {
    preferences = AppPreferences.decodeStored(storedPreferences);
  } on PlatformException {
    return null;
  }
  final quickUnlock = QuickUnlockPresentation.parse(raw['quickUnlock']);
  final location = BackupLocationSnapshot.parse(raw['backupLocation']);
  if (available is! bool ||
      presentation is! String ||
      presentation.isEmpty ||
      presentation.length > 128 ||
      quickUnlock == null ||
      location == null) {
    return null;
  }
  return (
    presentation: presentation,
    preferences: preferences,
    storedPreferences: storedPreferences,
    quickUnlockAvailable: available,
    quickUnlock: quickUnlock,
    backupLocation: location,
    preferenceWrite: raw['preferenceWrite'],
    backupLocationWrite: raw['backupLocationWrite'],
  );
}

core.BridgePreferenceSaveObservation? _preferenceObservation(
  Object? presentation,
  Object? receipt,
  Object? preferences,
) {
  if (presentation is! String || preferences is! Map) return null;
  final fields = receipt is Map ? receipt : const {};
  final receiptPresentation = fields['presentation'];
  final receiptOperation = fields['operation'];
  return core.BridgePreferenceSaveObservation(
    presentation: presentation,
    receiptPresentation: receiptPresentation is String
        ? receiptPresentation
        : null,
    receiptOperation: receiptOperation is String ? receiptOperation : null,
    preferences: jsonEncode(preferences),
  );
}

core.BridgeBackupLocationObservation? _locationObservation(
  _SettingsSnapshot? snapshot,
) {
  if (snapshot == null) return null;
  final raw = snapshot.backupLocationWrite;
  core.BridgeBackupLocationWrite? write;
  if (raw case {
    'presentation': final String presentation,
    'operation': final String operation,
    'path': final String path,
    'isDefault': final bool isDefault,
  }) {
    write = core.BridgeBackupLocationWrite(
      presentation: presentation,
      operation: operation,
      path: path,
      isDefault: isDefault,
    );
  }
  return core.BridgeBackupLocationObservation(
    presentation: snapshot.presentation,
    value: snapshot.backupLocation.toCore(),
    write: write,
  );
}

/// This engine initializes its Rust bridge for shared rules, but never creates
/// a vault Host. Vault actions use the existing main-window capability wiring.
class SettingsWindowApp extends StatefulWidget {
  const SettingsWindowApp({
    super.key,
    required this.access,
    this.initializeRuntime,
  });

  final SettingsWindowAccess access;
  final Future<void> Function()? initializeRuntime;
  @override
  State<SettingsWindowApp> createState() => _SettingsWindowAppState();
}

class _SettingsWindowAppState extends State<SettingsWindowApp> {
  final saveState = PreferencesSaveState();
  AppPreferences? get value => saveState.value;
  bool get saving => saveState.saving;
  String? get saveError => saveState.error;
  final locationState = PreferencesBackupLocationState();
  BackupLocationSnapshot? get backupLocation => locationState.location;
  bool get changingLocation => locationState.changing;
  String? get locationError => locationState.error;
  int locationRevision = 0;
  bool? quickUnlockAvailable;
  QuickUnlockPresentation? quickUnlock;
  Object? quickUnlockRequest;
  String? presentation;
  String? loadError, actionError;
  int revision = 0, snapshotEvents = 0;
  _SettingsSnapshot? latestSnapshot;
  final pendingWork = SettingsPendingWork();
  FocusNode? lastFormFocus;
  final formFocus = {
    for (final key in const [
      'restore-recent-preference',
      'restore-navigation-preference',
      'appearance-preference',
      'density-preference',
      'idle-preference',
      'clipboard-preference',
      'backup-enabled',
      'backup-limit',
    ])
      key: FocusNode(debugLabel: key),
  };

  bool runtimeReady = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> prepareRuntime() async {
    if (runtimeReady) return;
    await widget.initializeRuntime?.call();
    if (!mounted) return;
    runtimeReady = true;
    widget.access.listen(
      flush: pendingWork.flush,
      changed: (raw) {
        if (!mounted) return;
        final snapshot = _settingsSnapshot(raw);
        if (snapshot != null) {
          accept(snapshot);
          snapshotEvents++;
        } else {
          setState(() => locationState.error = '无法读取最新设置状态，请重新打开设置核对。');
        }
      },
    );
  }

  void accept(_SettingsSnapshot snapshot, {bool updatePreferences = true}) {
    final newPresentation = snapshot.presentation;
    final reopened = presentation != null && presentation != newPresentation;
    setState(() {
      if (reopened) {
        revision++;
        locationRevision++;
        saveState.reset();
        locationState.reset();
        pendingWork.reset();
        quickUnlockRequest = null;
        actionError = null;
      }
      latestSnapshot = snapshot;
      quickUnlockAvailable = snapshot.quickUnlockAvailable;
      quickUnlock = snapshot.quickUnlock;
      presentation = newPresentation;
      if (reopened ||
          (updatePreferences &&
              !saving &&
              !changingLocation &&
              saveError == null))
        saveState.value = snapshot.preferences;
      if (!changingLocation) {
        locationState.location = snapshot.backupLocation;
        locationState.error = null;
      }
      loadError = null;
    });
  }

  Future<void> load({bool Function()? isCurrent}) async {
    final started = revision, events = snapshotEvents;
    bool current() => mounted && (isCurrent?.call() ?? true);
    try {
      await prepareRuntime();
      if (!current()) return;
      final raw = await widget.access.read();
      if (!current()) return;
      final snapshot = _settingsSnapshot(raw);
      if (events == snapshotEvents && snapshot != null) {
        accept(snapshot, updatePreferences: started == revision);
      }
      if (value == null) setState(() => loadError = '无法读取设置，请重试');
    } on Exception {
      if (current() && value == null) setState(() => loadError = '无法读取设置，请重试');
    }
  }

  Future<void> save(AppPreferences next) {
    if (changingLocation) return Future<void>.value();
    return pendingWork.run(() => persist(next));
  }

  void restoreSavedFocus(
    FocusNode? previous,
    int savedRevision,
    FocusNode? beforeEnable,
  ) {
    // Controls disabled during IO can trigger automatic traversal when enabled
    // again. A different still-enabled form target was an explicit focus move.
    final moved =
        beforeEnable != null &&
        beforeEnable is! FocusScopeNode &&
        !identical(beforeEnable, previous) &&
        beforeEnable.canRequestFocus &&
        beforeEnable.context
                ?.findAncestorWidgetOfExactType<PreferencesForm>() !=
            null;
    if (moved) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || savedRevision != revision || previous?.context == null)
        return;
      if (previous!.canRequestFocus) previous.requestFocus();
    });
  }

  Future<void> persist(AppPreferences next) async {
    final origin = presentation;
    if (origin == null) return;
    final started = ++revision, operation = 'preferences-$revision';
    final previousFocus = lastFormFocus;
    bool current() => mounted && started == revision && presentation == origin;
    core.BridgePreferenceSaveReply report(
      core.BridgePreferenceSaveObservation? direct,
      int events,
    ) {
      final pushed = latestSnapshot;
      return core.BridgePreferenceSaveReply(
        direct: direct,
        pushed: _preferenceObservation(
          pushed?.presentation,
          pushed?.preferenceWrite,
          pushed?.storedPreferences,
        ),
        eventsAtRequest: events,
        eventsAtReply: snapshotEvents,
      );
    }

    await saveState.run(
      next,
      isCurrent: current,
      update: setState,
      onStarted: () => actionError = null,
      onFinished: () => restoreSavedFocus(
        previousFocus,
        started,
        FocusManager.instance.primaryFocus,
      ),
      save: (expected) => AppPreferences.confirmSave(
        expected,
        presentation: origin,
        operation: operation,
        isCurrent: current,
        write: () async {
          final events = snapshotEvents;
          final raw = await widget.access.save(
            expected.toMap(),
            presentation: origin,
            operation: operation,
          );
          return report(
            _preferenceObservation(
              raw['presentation'],
              raw,
              raw['preferences'],
            ),
            events,
          );
        },
        readBack: () async {
          final events = snapshotEvents;
          final raw = await widget.access.read();
          final direct = _settingsSnapshot(raw);
          return report(
            _preferenceObservation(
              direct?.presentation,
              direct?.preferenceWrite,
              direct?.storedPreferences,
            ),
            events,
          );
        },
      ),
    );
  }

  Future<_SettingsSnapshot?> readConfirmationSnapshot(
    String origin,
    bool Function() current,
  ) async {
    final events = snapshotEvents;
    final raw = await widget.access.read();
    if (!current()) return null;
    final snapshot = events == snapshotEvents
        ? _settingsSnapshot(raw)
        : latestSnapshot;
    return snapshot?.presentation == origin ? snapshot : null;
  }

  Future<void> changeBackupLocation(_BackupLocationAction action) {
    if (saving || changingLocation || backupLocation?.canChange != true)
      return Future<void>.value();
    return pendingWork.run(() => performLocationChange(action));
  }

  Future<void> performLocationChange(_BackupLocationAction action) async {
    final origin = presentation;
    if (origin == null) return;
    final started = ++locationRevision,
        operation = 'backup-location-$locationRevision';
    bool current() =>
        mounted && started == locationRevision && presentation == origin;
    core.BridgeBackupLocationReply describe(
      Object? raw,
      int events, {
      required bool readback,
    }) => core.reconcileBackupLocationObservation(
      presentation: origin,
      operation: operation,
      direct: _locationObservation(_settingsSnapshot(raw)),
      pushed: _locationObservation(latestSnapshot),
      eventsAtRequest: events,
      eventsAtReply: snapshotEvents,
      readback: readback,
    );
    await locationState.run(
      action: () async {
        final events = snapshotEvents;
        final raw = await action(presentation: origin, operation: operation);
        if (raw == null)
          return const core.BridgeBackupLocationReply(
            confirmed: false,
            cancelled: true,
          );
        return describe(raw, events, readback: false);
      },
      readBack: () async {
        final events = snapshotEvents;
        final raw = await widget.access.read();
        return describe(raw, events, readback: true);
      },
      isCurrent: current,
      update: setState,
    );
  }

  Future<void> changeQuickUnlock(bool enabled) async {
    final state = quickUnlock, origin = presentation;
    if (origin == null ||
        saving ||
        changingLocation ||
        state == null ||
        !state.allowsChange(enabled, available: quickUnlockAvailable == true))
      return;
    final waiting = state.pendingChange();
    final request = Object();
    quickUnlockRequest = request;
    setState(() {
      actionError = null;
      quickUnlock = waiting;
    });
    bool current() =>
        mounted &&
        presentation == origin &&
        identical(quickUnlockRequest, request);
    ({_SettingsSnapshot snapshot, int events})? observed;
    try {
      final result = await core.confirmQuickUnlockChange(
        enabled: enabled,
        change: () async {
          try {
            return await widget.access.changeQuickUnlock(
              enabled,
              presentation: origin,
            );
          } on Exception {
            return false;
          }
        },
        readBack: () async {
          try {
            final snapshot = await readConfirmationSnapshot(origin, current);
            if (!current() || snapshot == null) return null;
            observed = (snapshot: snapshot, events: snapshotEvents);
            return core.BridgeQuickUnlockObservation(
              configured: snapshot.quickUnlock.configured,
              working: snapshot.quickUnlock.working,
            );
          } on Exception {
            return null;
          }
        },
        isCurrent: () async => current(),
      );
      if (!current()) return;
      final readBack = observed;
      if (readBack != null &&
          readBack.events == snapshotEvents &&
          result != core.BridgeQuickUnlockConfirmation.revoked &&
          result != core.BridgeQuickUnlockConfirmation.unconfirmed) {
        accept(readBack.snapshot);
      }
      switch (result) {
        case core.BridgeQuickUnlockConfirmation.confirmed:
        case core.BridgeQuickUnlockConfirmation.pending:
        case core.BridgeQuickUnlockConfirmation.revoked:
          break;
        case core.BridgeQuickUnlockConfirmation.unconfirmed:
          setState(() {
            quickUnlock = null;
            actionError = '无法确认快速解锁状态，请重新打开设置。';
          });
        case core.BridgeQuickUnlockConfirmation.failed:
          setState(() => actionError = '暂时无法更改快速解锁，请稍后重试。');
      }
    } finally {
      if (identical(quickUnlockRequest, request)) quickUnlockRequest = null;
    }
  }

  @override
  void dispose() {
    locationRevision++;
    widget.access.stopListening();
    for (final node in formFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeeluneAppShell(
    title: '设置',
    themeMode: value?.themeMode ?? ThemeMode.system,
    home: Builder(
      builder: (context) => Scaffold(
        body: value == null
            ? Center(
                child: loadError == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(loadError!),
                          const SizedBox(height: 12),
                          KTextAction(onPressed: load, child: const Text('重试')),
                        ],
                      ),
              )
            : Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: PreferencesForm(
                        value: value!,
                        focusNodes: formFocus,
                        onPreferenceEdited: (focus) => lastFormFocus = focus,
                        enabled:
                            presentation != null &&
                            !saving &&
                            !changingLocation &&
                            quickUnlock?.working != true,
                        backupLocation: backupLocation,
                        onChooseBackupLocation: () => unawaited(
                          changeBackupLocation(
                            widget.access.chooseBackupLocation,
                          ),
                        ),
                        onUseDefaultBackupLocation: () => unawaited(
                          changeBackupLocation(
                            widget.access.useDefaultBackupLocation,
                          ),
                        ),
                        onChanged: save,
                        quickUnlockAvailable: quickUnlockAvailable,
                        quickUnlock: quickUnlock,
                        onQuickUnlockChanged: (enabled) =>
                            unawaited(changeQuickUnlock(enabled)),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: PreferencesSaveStatus(
                      saving: saving,
                      changingLocation: changingLocation,
                      error: saveError ?? locationError ?? actionError,
                      errorActionLabel: saveError != null ? '重试保存' : '关闭',
                      errorAction: saveError != null
                          ? () => save(value!)
                          : () => setState(() {
                              actionError = null;
                              locationState.error = null;
                            }),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
}
