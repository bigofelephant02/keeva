import 'dart:async';
import 'dart:convert';

import 'src/rust/api.dart' as core;

import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show mapEquals;

import 'platform/backup_location_access.dart';
import 'application/settings_pending_work.dart';

export 'platform/backup_location_access.dart' show BackupLocationSnapshot;

const backupLocationCancelRefreshError = '已取消选择，但无法刷新备份位置状态。请重新打开设置核对。';

class PreferencesBackupLocationState {
  BackupLocationSnapshot? location;
  bool changing = false;
  String? error;

  void reset() {
    changing = false;
    error = null;
  }

  Future<void> run({
    required Future<core.BridgeBackupLocationReply> Function() action,
    required Future<core.BridgeBackupLocationReply> Function() readBack,
    required bool Function() isCurrent,
    required void Function(VoidCallback) update,
  }) async {
    update(() {
      changing = true;
      error = null;
    });
    Future<core.BridgeBackupLocationReply> invoke(
      Future<core.BridgeBackupLocationReply> Function() call,
    ) async {
      try {
        return await call();
      } on Exception {
        return const core.BridgeBackupLocationReply(
          confirmed: false,
          cancelled: false,
        );
      }
    }

    try {
      final result = await core.changeBackupLocation(
        original: location?.toCore(),
        action: () => invoke(action),
        readBack: () => invoke(readBack),
        isCurrent: () async => isCurrent(),
      );
      if (result == null || !isCurrent()) return;
      update(() {
        location = result.value == null
            ? null
            : BackupLocationSnapshot.fromCore(result.value!);
        error = switch (result.warning) {
          core.BridgeBackupLocationWarning.none => null,
          core.BridgeBackupLocationWarning.cancellationUnconfirmed =>
            backupLocationCancelRefreshError,
          core.BridgeBackupLocationWarning.changeUnconfirmed =>
            '已显示当前备份位置，但无法确认本次更改是否完成。',
          core.BridgeBackupLocationWarning.unavailable =>
            '暂时无法读取当前备份位置；上方保留的是上次确认的位置，本次更改结果未确认。',
        };
      });
    } finally {
      if (isCurrent()) update(() => changing = false);
    }
  }
}

class AppPreferences {
  final String appearance, listDensity;
  final int idleMinutes, clipboardSeconds, backupLimit;
  final bool backupEnabled, restoreRecentVault, restoreNavigation;
  const AppPreferences({
    this.restoreRecentVault = true,
    this.restoreNavigation = false,
    this.appearance = 'system',
    this.listDensity = 'standard',
    this.idleMinutes = 5,
    this.clipboardSeconds = 30,
    this.backupEnabled = true,
    this.backupLimit = 12,
  });
  static List<int> get idleChoices => core.preferenceOptions().idle;
  static List<int> get clipboardChoices => core.preferenceOptions().clipboard;
  static List<int> get backupChoices => core.preferenceOptions().backups;

  /// Older stores may omit keys. A present value must still satisfy the
  /// current contract, especially for backup and clipboard policy.
  static AppPreferences decodeStored(Map<String, dynamic> stored) {
    try {
      return _fromCore(core.decodePreferences(raw: jsonEncode(stored)));
    } on core.BridgeReadError {
      throw PlatformException(
        code: 'preferences',
        message: '无法读取应用设置，请重新打开应用。',
      );
    }
  }

  static AppPreferences _fromCore(core.BridgeAppPreferences value) =>
      AppPreferences(
        appearance: value.appearance,
        listDensity: value.listDensity,
        idleMinutes: value.idleMinutes,
        clipboardSeconds: value.clipboardSeconds,
        restoreRecentVault: value.restoreRecentVault,
        restoreNavigation: value.restoreNavigation,
        backupEnabled: value.backupEnabled,
        backupLimit: value.backupLimit,
      );

  static AppPreferences? parseSnapshot(
    Object? raw, {
    AppPreferences? expected,
  }) {
    if (raw is Map && raw.keys.every((key) => key is String)) {
      final AppPreferences parsed;
      try {
        parsed = _fromCore(core.decodePreferences(raw: jsonEncode(raw)));
      } on core.BridgeReadError {
        return null;
      }
      final normalized = parsed.toMap();
      if (!mapEquals(normalized, raw) ||
          (expected != null && !mapEquals(normalized, expected.toMap()))) {
        return null;
      }
      return parsed;
    }
    return null;
  }

  static const saveUnconfirmedMessage = '无法确认设置是否已保存，更改已保留，请重试。';

  static AppPreferences requireSaveReceipt(
    Object? raw,
    AppPreferences expected,
  ) {
    final saved = parseSnapshot(raw, expected: expected);
    if (saved == null) {
      throw PlatformException(
        code: 'preferences',
        message: saveUnconfirmedMessage,
      );
    }
    return saved;
  }

  /// A lost save reply permits one readback for the same active request.
  static Future<AppPreferences> confirmSave(
    AppPreferences expected, {
    required String presentation,
    required String operation,
    required bool Function() isCurrent,
    required Future<core.BridgePreferenceSaveReply> Function() write,
    required Future<core.BridgePreferenceSaveReply> Function() readBack,
  }) async {
    Object? unavailable;
    Future<core.BridgePreferenceSaveReply?> call(
      Future<core.BridgePreferenceSaveReply> Function() invoke,
    ) async {
      try {
        return await invoke();
      } on UnimplementedError catch (error) {
        unavailable = error;
        return null;
      } catch (_) {
        return null;
      }
    }

    try {
      final value = await core.confirmPreferencesSave(
        expected: jsonEncode(expected.toMap()),
        presentation: presentation,
        operation: operation,
        write: () => call(write),
        readBack: () => call(readBack),
        isCurrent: isCurrent,
      );
      if (unavailable != null) throw unavailable!;
      return _fromCore(value);
    } on core.BridgeReadError {
      if (unavailable != null) throw unavailable!;
      throw PlatformException(
        code: 'preferences',
        message: saveUnconfirmedMessage,
      );
    }
  }

  ThemeMode get themeMode => switch (appearance) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
  Map<String, dynamic> toMap() => {
    'appearance': appearance,
    'listDensity': listDensity,
    'idleMinutes': idleMinutes,
    'clipboardSeconds': clipboardSeconds,
    'restoreRecentVault': restoreRecentVault,
    'restoreNavigation': restoreNavigation,
    'backupEnabled': backupEnabled,
    'backupLimit': backupLimit,
  };
  AppPreferences copyWith({
    String? appearance,
    String? listDensity,
    int? idleMinutes,
    int? clipboardSeconds,
    bool? restoreRecentVault,
    bool? restoreNavigation,
    bool? backupEnabled,
    int? backupLimit,
  }) => AppPreferences(
    appearance: appearance ?? this.appearance,
    listDensity: listDensity ?? this.listDensity,
    idleMinutes: idleMinutes ?? this.idleMinutes,
    clipboardSeconds: clipboardSeconds ?? this.clipboardSeconds,
    restoreRecentVault: restoreRecentVault ?? this.restoreRecentVault,
    restoreNavigation: restoreNavigation ?? this.restoreNavigation,
    backupEnabled: backupEnabled ?? this.backupEnabled,
    backupLimit: backupLimit ?? this.backupLimit,
  );
}

/// Non-sensitive display projection supplied by the main Flutter host after a
/// typed Rust query. It is never persisted as an application preference.
class QuickUnlockPresentation {
  const QuickUnlockPresentation({
    this.configured = false,
    this.canEnable = false,
    this.canDisable = false,
    this.working = false,
    this.error,
  });
  final bool configured, canEnable, canDisable, working;
  final String? error;

  bool allowsChange(bool enabled, {required bool available}) =>
      !working && (enabled ? available && canEnable : canDisable);

  QuickUnlockPresentation pendingChange() => QuickUnlockPresentation(
    configured: configured,
    canEnable: false,
    canDisable: false,
    working: true,
  );

  static QuickUnlockPresentation? parse(Object? raw) {
    if (raw is! Map ||
        raw['configured'] is! bool ||
        raw['canEnable'] is! bool ||
        raw['canDisable'] is! bool ||
        raw['working'] is! bool ||
        (raw['error'] != null && raw['error'] is! String))
      return null;
    return QuickUnlockPresentation(
      configured: raw['configured'] as bool,
      canEnable: raw['canEnable'] as bool,
      canDisable: raw['canDisable'] as bool,
      working: raw['working'] as bool,
      error: raw['error'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
    'configured': configured,
    'canEnable': canEnable,
    'canDisable': canDisable,
    'working': working,
    'error': error,
  };
}

/// Shared Flutter content for the independent settings window and dialog host.
class PreferencesForm extends StatelessWidget {
  const PreferencesForm({
    super.key,
    required this.value,
    required this.enabled,
    required this.onChanged,
    this.quickUnlockAvailable,
    this.quickUnlock,
    this.onQuickUnlockChanged,
    this.focusNodes,
    this.onPreferenceEdited,
    this.backupLocation,
    this.onChooseBackupLocation,
    this.onUseDefaultBackupLocation,
  });
  final Map<String, FocusNode>? focusNodes;
  final ValueChanged<FocusNode>? onPreferenceEdited;
  void change(AppPreferences next, String key) {
    final focus = focusNodes?[key];
    if (focus != null) onPreferenceEdited?.call(focus);
    onChanged(next);
  }

  final BackupLocationSnapshot? backupLocation;
  final VoidCallback? onChooseBackupLocation, onUseDefaultBackupLocation;
  final AppPreferences value;
  final bool enabled;
  final bool? quickUnlockAvailable;
  final QuickUnlockPresentation? quickUnlock;
  final ValueChanged<bool>? onQuickUnlockChanged;
  final ValueChanged<AppPreferences> onChanged;
  Widget choice<T>({
    required String key,
    required String label,
    required T selected,
    required Map<T, String> options,
    required AppPreferences Function(T) update,
  }) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      enabled: enabled,
      floatingLabelBehavior: FloatingLabelBehavior.always,
    ),
    child: Semantics(
      label: label,
      child: KChoice<T>(
        key: Key(key),
        focusNode: focusNodes?[key],
        value: selected,
        isDense: true,
        isExpanded: true,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(value: option.key, child: Text(option.value)),
        ],
        onChanged: enabled
            ? (value) {
                if (value != null) change(update(value), key);
              }
            : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('通用', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      KSwitchRow(
        key: const Key('restore-recent-preference'),
        focusNode: focusNodes?['restore-recent-preference'],
        contentPadding: EdgeInsets.zero,
        title: const Text('启动时打开最近的密码库'),
        subtitle: const Text('仍需解锁，不保存主密码。'),
        value: value.restoreRecentVault,
        onChanged: !enabled
            ? null
            : (enabled) => change(
                value.copyWith(restoreRecentVault: enabled),
                'restore-recent-preference',
              ),
      ),
      KSwitchRow(
        key: const Key('restore-navigation-preference'),
        focusNode: focusNodes?['restore-navigation-preference'],
        contentPadding: EdgeInsets.zero,
        title: const Text('恢复上次浏览位置'),
        subtitle: const Text('解锁后恢复分组或栏目，不恢复搜索和条目详情。'),
        value: value.restoreNavigation,
        onChanged: !enabled
            ? null
            : (enabled) => change(
                value.copyWith(restoreNavigation: enabled),
                'restore-navigation-preference',
              ),
      ),
      const Divider(height: 32),
      Text('外观', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 12),
      choice<String>(
        key: 'appearance-preference',
        label: '外观',
        selected: value.appearance,
        options: const {'system': '跟随系统', 'light': '浅色', 'dark': '深色'},
        update: (choice) => value.copyWith(appearance: choice),
      ),
      const SizedBox(height: 20),
      choice<String>(
        key: 'density-preference',
        label: '列表密度',
        selected: value.listDensity,
        options: const {'standard': '标准', 'compact': '紧凑'},
        update: (choice) => value.copyWith(listDensity: choice),
      ),
      const SizedBox(height: 20),
      const Divider(height: 32),
      Text('安全', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 12),
      choice<int>(
        key: 'idle-preference',
        label: '空闲后锁定',
        selected: value.idleMinutes,
        options: {
          for (final minutes in AppPreferences.idleChoices)
            minutes: '$minutes 分钟',
        },
        update: (choice) => value.copyWith(idleMinutes: choice),
      ),
      const SizedBox(height: 12),
      const Text('锁屏或睡眠时立即锁定密码库。'),
      const SizedBox(height: 20),
      choice<int>(
        key: 'clipboard-preference',
        label: '复制内容保留时间',
        selected: value.clipboardSeconds,
        options: {
          for (final seconds in AppPreferences.clipboardChoices)
            seconds: '$seconds 秒',
        },
        update: (choice) => value.copyWith(clipboardSeconds: choice),
      ),
      const SizedBox(height: 12),
      const Text('只清理由 Keelune 复制且未被替换的内容。修改此选项会立即清除仍属于 Keelune 的复制内容。'),
      const Divider(height: KSpace.sectionGap),
      Text('备份', style: Theme.of(context).textTheme.titleSmall),
      if (backupLocation case final location?) ...[
        const SizedBox(height: 12),
        Text(location.isDefault ? '备份位置：默认位置' : '备份位置：所选文件夹'),
        const SizedBox(height: 4),
        if (location.isDefault)
          const Text('保存在本机，由 Keelune 管理。')
        else
          SelectableText(
            location.path.isEmpty ? '无法读取已选位置' : location.path,
            key: const Key('backup-location-path'),
          ),
        const SizedBox(height: 8),
        const Text('更改位置不会移动或删除原位置的备份。'),
        if (!location.available)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                location.isDefault
                    ? '暂时无法创建备份，请检查存储空间或选择其他备份位置。'
                    : '备份文件夹暂时不可用，请连接对应磁盘或重新选择文件夹。',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            KTextAction(
              key: const Key('choose-backup-location'),
              onPressed: enabled && location.canChange
                  ? onChooseBackupLocation
                  : null,
              child: const Text('更改…'),
            ),
            if (!location.isDefault)
              KTextAction(
                key: const Key('default-backup-location'),
                onPressed: enabled && location.canChange
                    ? onUseDefaultBackupLocation
                    : null,
                child: const Text('使用默认位置'),
              ),
          ],
        ),
      ],
      KSwitchRow(
        key: const Key('backup-enabled'),
        focusNode: focusNodes?['backup-enabled'],
        contentPadding: EdgeInsets.zero,
        title: const Text('自动备份'),
        subtitle: const Text('开启后每日首次保存时备份；高风险操作前始终备份。'),
        value: value.backupEnabled,
        onChanged: !enabled
            ? null
            : (enabled) => change(
                value.copyWith(backupEnabled: enabled),
                'backup-enabled',
              ),
      ),
      if (value.backupEnabled)
        choice<int>(
          key: 'backup-limit',
          label: '自动备份份数',
          selected: value.backupLimit,
          options: {
            for (final count in AppPreferences.backupChoices) count: '$count 份',
          },
          update: (choice) => value.copyWith(backupLimit: choice),
        ),
      if (quickUnlockAvailable != null) ...[
        const Divider(height: 32),
        Text('快速解锁', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        KSwitchRow(
          key: const Key('quick-unlock-preference'),
          contentPadding: EdgeInsets.zero,
          title: const Text('使用生物识别解锁当前密码库'),
          subtitle: Text(
            quickUnlock?.working == true
                ? '正在处理…'
                : quickUnlock?.configured == true
                ? (quickUnlockAvailable!
                      ? '已开启，仍可使用主密码解锁。'
                      : '已开启，生物识别当前不可用，请使用主密码。')
                : !quickUnlockAvailable!
                ? '生物识别当前不可用，请使用主密码。'
                : quickUnlock?.canEnable == true
                ? '开启后可使用生物识别，主密码始终可用。'
                : '请先用主密码解锁密码库。',
          ),
          value: quickUnlock?.configured == true,
          onChanged:
              enabled &&
                  onQuickUnlockChanged != null &&
                  quickUnlock?.allowsChange(
                        quickUnlock?.configured != true,
                        available: quickUnlockAvailable!,
                      ) ==
                      true
              ? onQuickUnlockChanged
              : null,
        ),
        if (quickUnlock?.error case final message?)
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ],
  );
}

class PreferencesSaveStatus extends StatelessWidget {
  const PreferencesSaveStatus({
    super.key,
    required this.saving,
    required this.changingLocation,
    this.error,
    this.errorAction,
    this.errorActionLabel = '重试保存',
  });

  final bool saving, changingLocation;
  final String? error;
  final VoidCallback? errorAction;
  final String errorActionLabel;

  String get status {
    if (changingLocation) return '正在更改备份位置…';
    if (saving) return '正在保存…';
    return '更改会自动保存';
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: error == null
        ? Align(alignment: Alignment.centerLeft, child: Text(status))
        : KNotice(
            error!,
            kind: KNoticeKind.error,
            action: KTextAction(
              onPressed: saving || changingLocation ? null : errorAction,
              child: Text(errorActionLabel),
            ),
          ),
  );
}

Future<void> showPreferencesAutosaveDialog({
  required BuildContext context,
  required AppPreferences initial,
  required Future<AppPreferences> Function(AppPreferences) save,
  BackupLocationAccess? backupLocationAccess,
  bool useRootNavigator = true,
  ValueChanged<BuildContext>? onDialogOpened,
}) => showDialog<void>(
  context: context,
  useRootNavigator: useRootNavigator,
  barrierDismissible: false,
  builder: (dialog) {
    onDialogOpened?.call(dialog);
    return PreferencesAutosaveDialog(
      initial: initial,
      save: save,
      backupLocationAccess: backupLocationAccess,
    );
  },
);

class PreferencesAutosaveDialog extends StatefulWidget {
  const PreferencesAutosaveDialog({
    super.key,
    required this.initial,
    required this.save,
    this.backupLocationAccess,
  });

  final AppPreferences initial;
  final BackupLocationAccess? backupLocationAccess;
  final Future<AppPreferences> Function(AppPreferences) save;

  @override
  State<PreferencesAutosaveDialog> createState() =>
      _PreferencesAutosaveDialogState();
}

class PreferencesSaveState {
  PreferencesSaveState([this.value]);

  AppPreferences? value;
  bool saving = false;
  String? error;

  void reset() {
    saving = false;
    error = null;
  }

  Future<void> run(
    AppPreferences next, {
    required Future<AppPreferences> Function(AppPreferences) save,
    required bool Function() isCurrent,
    required void Function(VoidCallback) update,
    VoidCallback? onStarted,
    VoidCallback? onFinished,
  }) async {
    update(() {
      value = next;
      saving = true;
      error = null;
      onStarted?.call();
    });
    try {
      final saved = await save(next);
      if (isCurrent()) update(() => value = saved);
    } on PlatformException catch (failure) {
      if (isCurrent()) {
        update(
          () =>
              error = failure.message ?? AppPreferences.saveUnconfirmedMessage,
        );
      }
    } on Exception {
      if (isCurrent())
        update(() => error = AppPreferences.saveUnconfirmedMessage);
    } finally {
      if (isCurrent()) {
        update(() => saving = false);
        onFinished?.call();
      }
    }
  }
}

class _PreferencesAutosaveDialogState extends State<PreferencesAutosaveDialog> {
  final pendingWork = SettingsPendingWork();
  late final saveState = PreferencesSaveState(widget.initial);
  AppPreferences get value => saveState.value!;
  bool get saving => saveState.saving;
  final locationState = PreferencesBackupLocationState();
  bool get changingLocation => locationState.changing;
  String? get locationError => locationState.error;
  BackupLocationSnapshot? get backupLocation => locationState.location;

  @override
  void initState() {
    super.initState();
    if (widget.backupLocationAccess != null) refreshLocation();
  }

  Future<void> refreshLocation() => pendingWork.run(() async {
    final access = widget.backupLocationAccess;
    if (access == null || !mounted) return;
    setState(() {
      locationState.changing = true;
      locationState.error = null;
    });
    try {
      final location = await access.read();
      if (mounted) setState(() => locationState.location = location);
    } on Exception {
      if (mounted) {
        setState(() => locationState.error = '暂时无法读取备份位置，请重试。');
      }
    } finally {
      if (mounted) setState(() => locationState.changing = false);
    }
  });

  Future<void> updateLocation(
    Future<BackupLocationSnapshot?> Function() action,
  ) => pendingWork.run(
    () => locationState.run(
      action: () async {
        final value = await action();
        return core.BridgeBackupLocationReply(
          value: value?.toCore(),
          confirmed: value != null,
          cancelled: value == null,
        );
      },
      readBack: () async => core.BridgeBackupLocationReply(
        value: (await widget.backupLocationAccess!.read()).toCore(),
        confirmed: false,
        cancelled: false,
      ),
      isCurrent: () => mounted,
      update: setState,
    ),
  );

  Future<void> save(AppPreferences next) => pendingWork.run(
    () => saveState.run(
      next,
      save: widget.save,
      isCurrent: () => mounted,
      update: setState,
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving && !changingLocation,
    child: KAlertDialog(
      title: const Text('设置'),
      content: SizedBox(
        width: KLayout.dialogMax,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PreferencesForm(
                value: value,
                enabled: !saving && !changingLocation,
                backupLocation: backupLocation,
                onChooseBackupLocation:
                    locationError != null || widget.backupLocationAccess == null
                    ? null
                    : () => updateLocation(widget.backupLocationAccess!.choose),
                onUseDefaultBackupLocation:
                    locationError != null || widget.backupLocationAccess == null
                    ? null
                    : () => updateLocation(
                        widget.backupLocationAccess!.useDefault,
                      ),
                onChanged: save,
              ),
              if (locationError case final message?)
                KNotice(
                  message,
                  kind: KNoticeKind.error,
                  action: KTextAction(
                    onPressed: saving || changingLocation
                        ? null
                        : refreshLocation,
                    child: const Text('重新读取'),
                  ),
                ),
              const SizedBox(height: KSpace.fieldGap),
              PreferencesSaveStatus(
                saving: saving,
                changingLocation: changingLocation,
                error: saveState.error,
                errorAction: () => save(value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        KTextAction(
          onPressed: saving || changingLocation
              ? null
              : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
