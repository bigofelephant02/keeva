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
  bool saving = false, canUseVaultActions = false;
  bool? quickUnlockAvailable;
  bool highContrast = false;
  Color accent = KeepluneTheme.fallbackAccent;
  String? loadError, saveError, actionError;
  int revision = 0, snapshotEvents = 0;
  Future<void>? pendingSave;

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
        return;
      }
      if (call.method == 'stateChanged' && mounted && accept(call.arguments))
        snapshotEvents++;
    });
    load();
  }

  bool accept(Object? raw, {bool updatePreferences = true}) {
    if (raw is! Map ||
        raw['canUseVaultActions'] is! bool ||
        raw['quickUnlockAvailable'] is! bool ||
        raw['accent'] is! int)
      return false;
    final preferences = _preferences(raw['preferences']);
    if (preferences == null) return false;
    setState(() {
      canUseVaultActions = raw['canUseVaultActions'] as bool;
      quickUnlockAvailable = raw['quickUnlockAvailable'] as bool;
      accent = Color(raw['accent'] as int);
      if (updatePreferences && !saving && saveError == null)
        value = preferences;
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

  Future<void> persist(AppPreferences next) async {
    final started = ++revision;
    setState(() {
      value = next;
      saving = true;
      saveError = null;
      actionError = null;
    });
    try {
      final raw = await settingsWindowChannel.invokeMapMethod<String, dynamic>(
        'savePreferences',
        next.toMap(),
      );
      final saved = _preferences(raw);
      if (saved == null)
        throw const FormatException('invalid preferences acknowledgment');
      if (mounted && started == revision) setState(() => value = saved);
    } catch (_) {
      if (mounted && started == revision)
        setState(() => saveError = '无法保存设置，更改尚未保存。请重试。');
    } finally {
      if (mounted && started == revision) setState(() => saving = false);
    }
  }

  Future<void> vaultAction(String action) async {
    if (!canUseVaultActions || saving) return;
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
    settingsWindowChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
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
                          TextButton(onPressed: load, child: const Text('重试')),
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
                        enabled: !saving,
                        onChanged: save,
                        quickUnlockAvailable: quickUnlockAvailable,
                        canUseVaultActions: canUseVaultActions,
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
                      child: saveError == null && actionError == null
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Text(saving ? '正在保存…' : '更改会自动保存'),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  saveError ?? actionError!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: saving
                                        ? null
                                        : saveError != null
                                        ? () => save(value!)
                                        : () => setState(
                                            () => actionError = null,
                                          ),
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
