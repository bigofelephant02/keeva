import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'keelune_theme.dart';
import 'preferences_dialog.dart';

const settingsWindowChannel = MethodChannel('dev.keeplune/settings-window');

AppPreferences? _preferences(Object? raw) {
  if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
  final values = Map<String, dynamic>.from(raw);
  final result = AppPreferences.fromMap(values);
  return mapEquals(result.toMap(), values) ? result : null;
}

// Decode without mutating presentation. A failed/foreign reconciliation must
// never invalidate the current window or replace its pending form input.
Map<String, dynamic>? _settingsSnapshot(Object? raw) {
  if (raw is! Map || raw.keys.any((key) => key is! String)) return null;
  final snapshot = Map<String, dynamic>.from(raw);
  if (snapshot['canManualBackup'] is! bool ||
      snapshot['canBrowseBackups'] is! bool ||
      snapshot['quickUnlockAvailable'] is! bool ||
      snapshot['presentation'] is! String ||
      (snapshot['presentation'] as String).isEmpty ||
      (snapshot['presentation'] as String).length > 128 ||
      snapshot['accent'] is! int ||
      _preferences(snapshot['preferences']) == null ||
      BackupLocationSnapshot.parse(snapshot['backupLocation']) == null)
    return null;
  return snapshot;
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
  const SettingsWindowApp({super.key});
  @override
  State<SettingsWindowApp> createState() => _SettingsWindowAppState();
}

class _SettingsWindowAppState extends State<SettingsWindowApp>
    with WidgetsBindingObserver {
  AppPreferences? value;
  BackupLocationSnapshot? backupLocation;
  bool changingLocation = false;
  Future<void>? pendingLocation;
  String? locationError;
  int locationRevision = 0;
  BackupLocationSnapshot? deferredLocation;
  bool saving = false, canManualBackup = false, canBrowseBackups = false;
  bool? quickUnlockAvailable;
  QuickUnlockPresentation? quickUnlock;
  String? presentation;
  bool highContrast = false;
  Color accent = KeepluneTheme.fallbackAccent;
  String? loadError, saveError, actionError;
  int revision = 0, snapshotEvents = 0;
  Map<String, dynamic>? latestSnapshot;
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
    WidgetsBinding.instance.addObserver(this);
    highContrast = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .highContrast;
    settingsWindowChannel.setMethodCallHandler((call) async {
      if (call.method == 'flush') {
        await pendingSave;
        await pendingLocation;
        return;
      }
      if (call.method == 'stateChanged' && mounted) {
        if (accept(call.arguments)) {
          snapshotEvents++;
          if (changingLocation)
            deferredLocation = BackupLocationSnapshot.parse(
              (call.arguments as Map)['backupLocation'],
            );
        } else {
          setState(() => locationError = '无法读取备份位置状态，请重新打开设置核对。');
        }
      }
    });
    load();
  }

  bool accept(
    Object? raw, {
    bool updatePreferences = true,
    bool locationAcknowledgment = false,
  }) {
    bool reject() {
      setState(() {
        canManualBackup = false;
        canBrowseBackups = false;
        quickUnlock = null;
      });
      return false;
    }

    final snapshot = _settingsSnapshot(raw);
    if (snapshot == null) return reject();
    final preferences = _preferences(snapshot['preferences'])!;
    final location = BackupLocationSnapshot.parse(snapshot['backupLocation'])!;
    final newPresentation = snapshot['presentation'] as String;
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
      canManualBackup = snapshot['canManualBackup'] as bool;
      canBrowseBackups = snapshot['canBrowseBackups'] as bool;
      quickUnlockAvailable = snapshot['quickUnlockAvailable'] as bool;
      quickUnlock = QuickUnlockPresentation.parse(snapshot['quickUnlock']);
      presentation = snapshot['presentation'] as String;
      accent = Color(snapshot['accent'] as int);
      if (reopened ||
          (updatePreferences &&
              !saving &&
              (!changingLocation || locationAcknowledgment) &&
              saveError == null))
        value = preferences;
      if (!changingLocation || locationAcknowledgment) {
        backupLocation = location;
        locationError = null;
      }
      loadError = null;
    });
    return true;
  }

  Future<void> load() async {
    final started = revision, events = snapshotEvents;
    try {
      final raw = await settingsWindowChannel.invokeMapMethod<String, dynamic>(
        'snapshot',
      );
      if (!mounted) return;
      if (events == snapshotEvents)
        accept(raw, updatePreferences: started == revision);
      if (value == null) setState(() => loadError = '无法读取设置，请重试');
    } catch (_) {
      if (mounted && value == null) setState(() => loadError = '无法读取设置，请重试');
    }
  }

  Future<void> save(AppPreferences next) {
    if (changingLocation) return Future<void>.value();
    if (saving) return pendingSave ?? Future<void>.value();
    final work = persist(next);
    pendingSave = work;
    unawaited(
      work.whenComplete(() {
        if (pendingSave == work) pendingSave = null;
      }),
    );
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
      final raw = await settingsWindowChannel.invokeMapMethod<String, dynamic>(
        'savePreferences',
        {
          'preferences': next.toMap(),
          'presentation': origin,
          'operation': operation,
        },
      );
      if (!current()) return;
      final saved = _preferences(raw?['preferences']);
      if (saved == null ||
          !_preferenceReceipt(raw, origin, operation) ||
          !mapEquals(saved.toMap(), next.toMap()))
        throw const FormatException('invalid preferences acknowledgment');
      setState(() => value = saved);
    } catch (_) {
      if (!current()) return;
      var confirmed = false;
      try {
        final events = snapshotEvents;
        final raw = await settingsWindowChannel
            .invokeMapMethod<String, dynamic>('snapshot');
        if (!current()) return;
        final read = _settingsSnapshot(raw);
        final snapshot = events == snapshotEvents ? read : latestSnapshot;
        if (snapshot != null && snapshot['presentation'] == origin) {
          final actual = _preferences(snapshot['preferences'])!;
          confirmed =
              _preferenceReceipt(
                snapshot['preferenceWrite'],
                origin,
                operation,
              ) &&
              mapEquals(actual.toMap(), next.toMap());
          accept(snapshot, updatePreferences: false);
          if (confirmed && current()) setState(() => value = actual);
        }
      } catch (_) {
        // Exactly one read, never a second write or an automatic overwrite.
      }
      if (current() && !confirmed)
        setState(() => saveError = '无法确认设置是否已保存，更改已保留，请重试。');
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
    final work = performLocationChange(useDefault);
    pendingLocation = work;
    unawaited(
      work.whenComplete(() {
        if (identical(pendingLocation, work)) pendingLocation = null;
      }),
    );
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
      final raw = await settingsWindowChannel.invokeMapMethod<String, dynamic>(
        useDefault ? 'useDefaultBackupLocation' : 'chooseBackupLocation',
        {'presentation': origin, 'operation': operation},
      );
      if (!current()) return;
      if (raw == null && !useDefault) {
        await refreshCancelledLocation(original, started, origin);
        return;
      }
      final snapshot = _settingsSnapshot(raw);
      if (snapshot == null ||
          snapshot['presentation'] != origin ||
          !_locationReceipt(
            snapshot['backupLocationWrite'],
            origin,
            operation,
            BackupLocationSnapshot.parse(snapshot['backupLocation'])!,
          ))
        throw const FormatException('invalid backup location acknowledgment');
      accept(snapshot, locationAcknowledgment: true);
    } catch (_) {
      if (!current()) return;
      try {
        final events = snapshotEvents;
        final raw = await settingsWindowChannel
            .invokeMapMethod<String, dynamic>('snapshot');
        if (!current()) return;
        final read = _settingsSnapshot(raw);
        final snapshot = events == snapshotEvents ? read : latestSnapshot;
        if (snapshot == null || snapshot['presentation'] != origin)
          throw const FormatException('invalid location reconciliation');
        final location = BackupLocationSnapshot.parse(
          snapshot['backupLocation'],
        )!;
        final confirmed = _locationReceipt(
          snapshot['backupLocationWrite'],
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
      } catch (_) {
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
      final raw = await settingsWindowChannel.invokeMapMethod<String, dynamic>(
        'snapshot',
      );
      if (!current()) return;
      if (raw == null ||
          raw['presentation'] != origin ||
          raw['canManualBackup'] is! bool ||
          raw['canBrowseBackups'] is! bool ||
          raw['quickUnlockAvailable'] is! bool ||
          raw['accent'] is! int ||
          _preferences(raw['preferences']) == null)
        throw const FormatException('invalid settings snapshot');
      final response = BackupLocationSnapshot.parse(raw['backupLocation']);
      if (response == null)
        throw const FormatException('invalid location snapshot');
      final latest = events == snapshotEvents ? response : deferredLocation;
      if (latest == null ||
          latest.isDefault != original.isDefault ||
          latest.path != original.path) {
        throw const FormatException('cancel cannot change location identity');
      }
      // Only availability/capabilities for the same location are refreshed.
      // Neither the path nor preferences are adopted from a cancel response.
      setState(() {
        backupLocation = latest;
        locationError = null;
      });
    } catch (_) {
      if (current())
        setState(() {
          backupLocation = BackupLocationSnapshot(
            isDefault: original.isDefault,
            path: original.path,
            available: original.available,
            canChange: false,
          );
          locationError = '已取消选择，但无法刷新备份位置状态。请重新打开设置核对后再更改位置。';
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
    setState(() {
      actionError = null;
      quickUnlock = QuickUnlockPresentation(
        configured: state.configured,
        canEnable: false,
        canDisable: false,
        working: true,
      );
    });
    try {
      final accepted = await settingsWindowChannel.invokeMethod<bool>(
        'quickUnlockAction',
        {'action': enabled ? 'enable' : 'disable', 'presentation': origin},
      );
      if (!mounted || presentation != origin) return;
      if (accepted != true) {
        await load();
        if (mounted &&
            presentation == origin &&
            quickUnlock?.working != true &&
            quickUnlock?.configured != enabled)
          setState(() => actionError = '暂时无法更改快速解锁，请稍后重试。');
      }
    } catch (_) {
      if (mounted && presentation == origin) {
        await load();
        if (mounted &&
            presentation == origin &&
            quickUnlock?.working != true &&
            quickUnlock?.configured != enabled)
          setState(() => actionError = '暂时无法更改快速解锁，请稍后重试。');
      }
    }
  }

  Future<void> vaultAction(String action) async {
    final available = switch (action) {
      'manualBackup' => canManualBackup,
      'browseBackups' => canBrowseBackups,
      _ => false,
    };
    if (!available || saving || changingLocation) return;
    try {
      final accepted = await settingsWindowChannel.invokeMethod<bool>(
        'vaultAction',
        action,
      );
      if (mounted && accepted != true)
        setState(() => actionError = '当前无法打开该操作，请先解锁密码库并完成正在进行的操作。');
    } catch (_) {
      if (mounted) setState(() => actionError = '无法打开该操作，请重试');
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    setState(
      () => highContrast = WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .highContrast,
    );
  }

  @override
  void dispose() {
    locationRevision++;
    settingsWindowChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    for (final node in formFocus.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '设置',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    themeMode: value?.themeMode ?? ThemeMode.system,
    theme: KeepluneTheme.create(
      Brightness.light,
      accent: accent,
      highContrast: highContrast,
    ),
    darkTheme: KeepluneTheme.create(
      Brightness.dark,
      accent: accent,
      highContrast: highContrast,
    ),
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
                        canManualBackup: canManualBackup,
                        canBrowseBackups: canBrowseBackups,
                        onManualBackup: () => vaultAction('manualBackup'),
                        onBrowseBackups: () => vaultAction('browseBackups'),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child:
                          saveError == null &&
                              actionError == null &&
                              locationError == null
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                changingLocation
                                    ? '正在更改备份位置…'
                                    : saving
                                    ? '正在保存…'
                                    : '更改会自动保存',
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  saveError ?? locationError ?? actionError!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: KTextAction(
                                    onPressed: saving || changingLocation
                                        ? null
                                        : saveError != null
                                        ? () => save(value!)
                                        : () => setState(() {
                                            actionError = null;
                                            locationError = null;
                                          }),
                                    child: Text(
                                      saveError != null ? '重试保存' : '关闭',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
}
