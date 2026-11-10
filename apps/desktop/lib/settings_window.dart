import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'keelune_theme.dart';
import 'application/settings_pending_work.dart';
import 'preferences_dialog.dart';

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
      presentation is! String || presentation.isEmpty || presentation.length > 128 ||
      quickUnlock == null || location == null) {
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

bool _matchesWriteReceipt(Object? raw, String origin, String operation) =>
    raw is Map &&
    raw['presentation'] == origin &&
    raw['operation'] == operation;

bool _locationReceipt(_SettingsSnapshot snapshot, String origin, String operation) {
  final raw = snapshot.backupLocationWrite;
  return snapshot.presentation == origin &&
      raw is Map &&
      _matchesWriteReceipt(raw, origin, operation) &&
      raw['path'] == snapshot.backupLocation.path &&
      raw['isDefault'] == snapshot.backupLocation.isDefault;
}

/// This engine owns settings presentation only. It never initializes FRB or a
/// vault Host; vault actions route through the existing main-window registry.
class SettingsWindowApp extends StatefulWidget {
  const SettingsWindowApp({super.key, required this.access});

  final SettingsWindowAccess access;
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
  BackupLocationSnapshot? deferredLocation;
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

  @override
  void initState() {
    super.initState();
    widget.access.listen(
      flush: pendingWork.flush,
      changed: (raw) {
        if (!mounted) return;
        final snapshot = _settingsSnapshot(raw);
        if (snapshot != null) {
          accept(snapshot);
          snapshotEvents++;
          if (changingLocation) deferredLocation = snapshot.backupLocation;
        } else {
          setState(() => locationState.error = '无法读取最新设置状态，请重新打开设置核对。');
        }
      },
    );
    load();
  }

  void accept(
    _SettingsSnapshot snapshot, {
    bool updatePreferences = true,
    ({String? warning})? locationAcknowledgment,
  }) {
    final newPresentation = snapshot.presentation;
    final reopened = presentation != null && presentation != newPresentation;
    setState(() {
      if (reopened) {
        revision++;
        locationRevision++;
        saveState.reset();
        locationState.reset();
        pendingWork.reset();
        deferredLocation = null;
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
              (!changingLocation || locationAcknowledgment != null) &&
              saveError == null))
        saveState.value = snapshot.preferences;
      if (!changingLocation || locationAcknowledgment != null) {
        locationState.location = snapshot.backupLocation;
        locationState.error = locationAcknowledgment?.warning;
      }
      loadError = null;
    });
  }

  Future<void> load({bool Function()? isCurrent}) async {
    final started = revision, events = snapshotEvents;
    bool current() => mounted && (isCurrent?.call() ?? true);
    try {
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
        isCurrent: current,
        write: () async {
          final raw = await widget.access.save(
            expected.toMap(),
            presentation: origin,
            operation: operation,
            clearNavigation: expected.clearSavedNavigation,
          );
          if (!_matchesWriteReceipt(raw, origin, operation)) return null;
          return raw['preferences'];
        },
        readBack: () async {
          final snapshot = await readConfirmationSnapshot(origin, current);
          if (snapshot == null || !current()) return null;
          accept(snapshot, updatePreferences: false);
          return _matchesWriteReceipt(snapshot.preferenceWrite, origin, operation)
              ? snapshot.storedPreferences
              : null;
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
    final snapshot = events == snapshotEvents ? _settingsSnapshot(raw) : latestSnapshot;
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
        operation = 'backup-location-$locationRevision',
        original = backupLocation!;
    bool current() =>
        mounted && started == locationRevision && presentation == origin;
    deferredLocation = null;
    await locationState.run(
      action: () => action(presentation: origin, operation: operation),
      readAfterCancellation: () => readCancelledLocation(origin, current),
      isCurrent: current,
      update: setState,
      accept: (raw) {
        final snapshot = _settingsSnapshot(raw);
        if (snapshot == null || !_locationReceipt(snapshot, origin, operation)) {
          throw const FormatException('invalid backup location acknowledgment');
        }
        accept(snapshot, locationAcknowledgment: (warning: null));
      },
      reconcileFailure: () => reconcileLocationChange(original, origin, operation, current),
    );
  }

  Future<BackupLocationSnapshot?> readCancelledLocation(
    String origin,
    bool Function() current,
  ) async {
    final events = snapshotEvents;
    final raw = await widget.access.read();
    if (!current()) return null;
    final snapshot = _settingsSnapshot(raw);
    if (snapshot == null || snapshot.presentation != origin) return null;
    return events == snapshotEvents ? snapshot.backupLocation : deferredLocation;
  }

  Future<void> reconcileLocationChange(
    BackupLocationSnapshot original,
    String origin,
    String operation,
    bool Function() current,
  ) async {
    try {
      final snapshot = await readConfirmationSnapshot(origin, current);
      if (!current()) return;
      if (snapshot == null) {
        throw const FormatException('invalid location reconciliation');
      }
      final confirmed = _locationReceipt(snapshot, origin, operation);
      accept(
        snapshot,
        updatePreferences: false,
        locationAcknowledgment: (
          warning: confirmed ? null : '已显示当前备份位置，但无法确认本次更改是否完成。',
        ),
      );
    } on Exception {
      if (current()) {
        setState(() {
          locationState.location = suspendBackupLocationChanges(original);
          locationState.error = '暂时无法读取当前备份位置；上方保留的是上次确认的位置，本次更改结果未确认。';
        });
      }
    }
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
    bool current() => mounted && presentation == origin &&
        identical(quickUnlockRequest, request);
    try {
      try {
        final accepted = await widget.access.changeQuickUnlock(enabled, presentation: origin);
        if (accepted) return;
      } on Exception {
        // The reply may be lost after the main window has begun the operation.
      }
      if (!current()) return;
      await load(isCurrent: current);
      if (!current()) return;
      if (identical(quickUnlock, waiting)) {
        setState(() {
          quickUnlock = null;
          actionError = '无法确认快速解锁状态，请重新打开设置。';
        });
      } else if (quickUnlock?.working != true && quickUnlock?.configured != enabled) {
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
                        onChooseBackupLocation: () =>
                            unawaited(changeBackupLocation(widget.access.chooseBackupLocation)),
                        onUseDefaultBackupLocation: () =>
                            unawaited(changeBackupLocation(widget.access.useDefaultBackupLocation)),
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
