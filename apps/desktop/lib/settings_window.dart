import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'keelune_theme.dart';
import 'preferences_dialog.dart';

import 'platform/settings_window_access.dart';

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

bool _preferenceReceipt(Object? raw, String origin, String operation) =>
    raw is Map &&
    raw['presentation'] == origin &&
    raw['operation'] == operation;

bool _locationReceipt(
  Object? raw,
  String origin,
  String operation,
  BackupLocationSnapshot location,
) =>
    _preferenceReceipt(raw, origin, operation) &&
    raw is Map &&
    raw['path'] == location.path &&
    raw['isDefault'] == location.isDefault;

/// This engine owns settings presentation only. It never initializes FRB or a
/// vault Host; vault actions route through the existing main-window registry.
class SettingsWindowApp extends StatefulWidget {
  const SettingsWindowApp({super.key, required this.access});

  final SettingsWindowAccess access;
  @override
  State<SettingsWindowApp> createState() => _SettingsWindowAppState();
}

class _SettingsWindowAppState extends State<SettingsWindowApp> {
  AppPreferences? value;
  BackupLocationSnapshot? backupLocation;
  bool changingLocation = false;
  Future<void>? pendingLocation;
  String? locationError;
  int locationRevision = 0;
  BackupLocationSnapshot? deferredLocation;
  bool saving = false;
  bool? quickUnlockAvailable;
  QuickUnlockPresentation? quickUnlock;
  String? presentation;
  String? loadError, saveError, actionError;
  int revision = 0, snapshotEvents = 0;
  _SettingsSnapshot? latestSnapshot;
  Future<void>? pendingSave;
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
      flush: () async {
        await pendingSave;
        await pendingLocation;
      },
      changed: (raw) {
        if (!mounted) return;
        final snapshot = _settingsSnapshot(raw);
        if (snapshot != null) {
          accept(snapshot);
          snapshotEvents++;
          if (changingLocation) deferredLocation = snapshot.backupLocation;
        } else {
          setState(() => locationError = '无法读取最新设置状态，请重新打开设置核对。');
        }
      },
    );
    load();
  }

  void accept(
    _SettingsSnapshot snapshot, {
    bool updatePreferences = true,
    bool locationAcknowledgment = false,
  }) {
    final newPresentation = snapshot.presentation;
    final reopened = presentation != null && presentation != newPresentation;
    setState(() {
      if (reopened) {
        revision++;
        locationRevision++;
        saving = false;
        changingLocation = false;
        pendingSave = null;
        pendingLocation = null;
        deferredLocation = null;
        saveError = null;
        locationError = null;
        actionError = null;
      }
      latestSnapshot = snapshot;
      quickUnlockAvailable = snapshot.quickUnlockAvailable;
      quickUnlock = snapshot.quickUnlock;
      presentation = newPresentation;
      if (reopened ||
          (updatePreferences &&
              !saving &&
              (!changingLocation || locationAcknowledgment) &&
              saveError == null))
        value = snapshot.preferences;
      if (!changingLocation || locationAcknowledgment) {
        backupLocation = snapshot.backupLocation;
        locationError = null;
      }
      loadError = null;
    });
  }

  Future<void> load() async {
    final started = revision, events = snapshotEvents;
    try {
      final raw = await widget.access.read();
      if (!mounted) return;
      final snapshot = _settingsSnapshot(raw);
      if (events == snapshotEvents && snapshot != null) {
        accept(snapshot, updatePreferences: started == revision);
      }
      if (value == null) setState(() => loadError = '无法读取设置，请重试');
    } on Exception {
      if (mounted && value == null) setState(() => loadError = '无法读取设置，请重试');
    }
  }

  Future<void> save(AppPreferences next) {
    if (changingLocation) return Future<void>.value();
    if (saving) return pendingSave ?? Future<void>.value();
    late final Future<void> work;
    work = persist(next).whenComplete(() {
      if (pendingSave == work) pendingSave = null;
    });
    pendingSave = work;
    return work;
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
    setState(() {
      value = next;
      saving = true;
      saveError = null;
      actionError = null;
    });
    try {
      final saved = await AppPreferences.confirmSave(
        next,
        write: () async {
          final raw = await widget.access.save(
            next.toMap(),
            presentation: origin,
            operation: operation,
          );
          if (!current() || !_preferenceReceipt(raw, origin, operation)) return null;
          return raw['preferences'];
        },
        readBack: () async {
          if (!current()) return null;
          final events = snapshotEvents;
          final raw = await widget.access.read();
          if (!current()) return null;
          final snapshot = events == snapshotEvents ? _settingsSnapshot(raw) : latestSnapshot;
          if (snapshot == null || snapshot.presentation != origin) return null;
          accept(snapshot, updatePreferences: false);
          return _preferenceReceipt(snapshot.preferenceWrite, origin, operation)
              ? snapshot.storedPreferences
              : null;
        },
      );
      if (current()) setState(() => value = saved);
    } on Exception {
      if (current()) setState(() => saveError = AppPreferences.saveUnconfirmedMessage);
    } finally {
      if (current()) {
        final beforeEnable = FocusManager.instance.primaryFocus;
        setState(() => saving = false);
        restoreSavedFocus(previousFocus, started, beforeEnable);
      }
    }
  }

  Future<void> changeBackupLocation({bool useDefault = false}) {
    if (saving || changingLocation || backupLocation?.canChange != true)
      return Future<void>.value();
    late final Future<void> work;
    work = performLocationChange(useDefault).whenComplete(() {
      if (identical(pendingLocation, work)) pendingLocation = null;
    });
    pendingLocation = work;
    return work;
  }

  Future<void> performLocationChange(bool useDefault) async {
    final origin = presentation;
    if (origin == null) return;
    final started = ++locationRevision,
        operation = 'backup-location-$locationRevision',
        original = backupLocation!;
    bool current() =>
        mounted && started == locationRevision && presentation == origin;
    deferredLocation = null;
    setState(() {
      changingLocation = true;
      locationError = null;
    });
    try {
      final raw = await widget.access.changeBackupLocation(
        useDefault: useDefault,
        presentation: origin,
        operation: operation,
      );
      if (!current()) return;
      if (raw == null) {
        await refreshCancelledLocation(original, started, origin);
        return;
      }
      final snapshot = _settingsSnapshot(raw);
      if (snapshot == null ||
          snapshot.presentation != origin ||
          !_locationReceipt(
            snapshot.backupLocationWrite,
            origin,
            operation,
            snapshot.backupLocation,
          ))
        throw const FormatException('invalid backup location acknowledgment');
      accept(snapshot, locationAcknowledgment: true);
    } on Exception {
      if (!current()) return;
      try {
        final events = snapshotEvents;
        final raw = await widget.access.read();
        if (!current()) return;
        final read = _settingsSnapshot(raw);
        final snapshot = events == snapshotEvents ? read : latestSnapshot;
        if (snapshot == null || snapshot.presentation != origin)
          throw const FormatException('invalid location reconciliation');
        final location = snapshot.backupLocation;
        final confirmed = _locationReceipt(
          snapshot.backupLocationWrite,
          origin,
          operation,
          location,
        );
        accept(
          snapshot,
          updatePreferences: false,
          locationAcknowledgment: true,
        );
        if (current())
          setState(
            () => locationError = confirmed ? null : '已显示当前备份位置，但无法确认本次更改是否完成。',
          );
      } on Exception {
        if (current())
          setState(() {
            backupLocation = BackupLocationSnapshot(
              isDefault: original.isDefault,
              path: original.path,
              available: original.available,
              canChange: false,
            );
            locationError = '暂时无法读取当前备份位置；上方保留的是上次确认的位置，本次更改结果未确认。';
          });
      }
    } finally {
      if (current()) setState(() => changingLocation = false);
    }
  }

  Future<void> refreshCancelledLocation(
    BackupLocationSnapshot original,
    int started,
    String origin,
  ) async {
    bool current() =>
        mounted && started == locationRevision && presentation == origin;
    try {
      final events = snapshotEvents;
      final raw = await widget.access.read();
      if (!current()) return;
      final snapshot = _settingsSnapshot(raw);
      if (snapshot == null || snapshot.presentation != origin)
        throw const FormatException('invalid settings snapshot');
      final response = snapshot.backupLocation;
      final latest = confirmCancelledBackupLocation(
        original,
        events == snapshotEvents ? response : deferredLocation,
      );
      // Only availability/capabilities for the same location are refreshed.
      // Neither the path nor preferences are adopted from a cancel response.
      setState(() {
        backupLocation = latest;
        locationError = null;
      });
    } on Exception {
      if (current())
        setState(() {
          backupLocation = BackupLocationSnapshot(
            isDefault: original.isDefault,
            path: original.path,
            available: original.available,
            canChange: false,
          );
          locationError = backupLocationCancelRefreshError;
        });
    }
  }

  Future<void> changeQuickUnlock(bool enabled) async {
    final state = quickUnlock, origin = presentation;
    if (origin == null ||
        saving ||
        changingLocation ||
        state == null ||
        state.working ||
        (enabled ? !state.canEnable : !state.canDisable))
      return;
    final waiting = QuickUnlockPresentation(
      configured: state.configured,
      canEnable: false,
      canDisable: false,
      working: true,
    );
    setState(() {
      actionError = null;
      quickUnlock = waiting;
    });
    bool current() => mounted && presentation == origin;
    try {
      final accepted = await widget.access.changeQuickUnlock(enabled, presentation: origin);
      if (accepted) return;
    } on Exception {
      // The reply may be lost after the main window has begun the operation.
    }
    if (!current()) return;
    await load();
    if (!current()) return;
    if (identical(quickUnlock, waiting)) {
      setState(() {
        quickUnlock = null;
        actionError = '无法确认快速解锁状态，请重新打开设置。';
      });
    } else if (quickUnlock?.working != true && quickUnlock?.configured != enabled) {
      setState(() => actionError = '暂时无法更改快速解锁，请稍后重试。');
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
                            unawaited(changeBackupLocation()),
                        onUseDefaultBackupLocation: () =>
                            unawaited(changeBackupLocation(useDefault: true)),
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
                      status: changingLocation
                          ? '正在更改备份位置…'
                          : saving
                          ? '正在保存…'
                          : '更改会自动保存',
                      error: saveError ?? locationError ?? actionError,
                      errorActionLabel: saveError != null ? '重试保存' : '关闭',
                      errorAction: saving || changingLocation
                          ? null
                          : saveError != null
                          ? () => save(value!)
                          : () => setState(() {
                              actionError = null;
                              locationError = null;
                            }),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
}
