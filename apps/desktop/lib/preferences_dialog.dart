import 'package:flutter/foundation.dart' show mapEquals;
import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  static const idleChoices = [1, 2, 5, 10, 15, 30];
  static const clipboardChoices = [15, 30, 60];
  static const backupChoices = [1, 3, 6, 12];
  factory AppPreferences.fromMap(Map<String, dynamic>? map) => AppPreferences(
    appearance: ['system', 'light', 'dark'].contains(map?['appearance'])
        ? map!['appearance'] as String
        : 'system',
    listDensity: ['standard', 'compact'].contains(map?['listDensity'])
        ? map!['listDensity'] as String
        : 'standard',
    idleMinutes:
        map?['idleMinutes'] is int && idleChoices.contains(map?['idleMinutes'])
        ? map!['idleMinutes'] as int
        : 5,
    clipboardSeconds:
        map?['clipboardSeconds'] is int &&
            clipboardChoices.contains(map?['clipboardSeconds'])
        ? map!['clipboardSeconds'] as int
        : 30,
    restoreRecentVault: map?['restoreRecentVault'] is bool
        ? map!['restoreRecentVault'] as bool
        : true,
    restoreNavigation: map?['restoreNavigation'] == true,
    backupEnabled: map?['backupEnabled'] is bool
        ? map!['backupEnabled'] as bool
        : true,
    backupLimit:
        map?['backupLimit'] is int &&
            backupChoices.contains(map?['backupLimit'])
        ? map!['backupLimit'] as int
        : 12,
  );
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

/// Display-only location metadata. Bookmarks and write authority stay native.
class BackupLocationSnapshot {
  const BackupLocationSnapshot({
    required this.isDefault,
    required this.path,
    required this.available,
    required this.canChange,
  });
  final bool isDefault, available, canChange;
  final String path;
  static BackupLocationSnapshot? parse(Object? raw) {
    if (raw is! Map ||
        raw.length != 4 ||
        !raw.keys.toSet().containsAll({
          'isDefault',
          'path',
          'available',
          'canChange',
        }) ||
        raw['isDefault'] is! bool ||
        raw['available'] is! bool ||
        raw['canChange'] is! bool ||
        raw['path'] is! String)
      return null;
    final path = raw['path'] as String;
    final unavailableUnknownExternal =
        path.isEmpty && raw['isDefault'] == false && raw['available'] == false;
    if (!unavailableUnknownExternal &&
        (path.isEmpty ||
            path.codeUnits.any((value) => value < 32 || value == 127) ||
            !(path.startsWith('/') ||
                RegExp(r'^[A-Za-z]:[\/]').hasMatch(path) ||
                path.startsWith('\\'))))
      return null;
    return BackupLocationSnapshot(
      isDefault: raw['isDefault'] as bool,
      path: path,
      available: raw['available'] as bool,
      canChange: raw['canChange'] as bool,
    );
  }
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
    this.canUseVaultActions = false,
    this.showRestoreOptions = true,
    this.showRestoreNavigation = true,
    this.showBackupOptions = true,
    this.canManualBackup = false,
    this.canBrowseBackups = false,
    this.onManualBackup,
    this.onBrowseBackups,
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
  final bool enabled, canUseVaultActions, canManualBackup, canBrowseBackups;
  final bool showRestoreOptions, showRestoreNavigation, showBackupOptions;
  final bool? quickUnlockAvailable;
  final QuickUnlockPresentation? quickUnlock;
  final ValueChanged<bool>? onQuickUnlockChanged;
  final ValueChanged<AppPreferences> onChanged;
  final VoidCallback? onManualBackup, onBrowseBackups;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showRestoreOptions) ...[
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
        if (showRestoreNavigation)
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
      ],
      Text('外观', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: const Key('appearance-preference'),
        focusNode: focusNodes?['appearance-preference'],
        initialValue: value.appearance,
        decoration: const InputDecoration(labelText: '外观'),
        items: const [
          DropdownMenuItem(value: 'system', child: Text('跟随系统')),
          DropdownMenuItem(value: 'light', child: Text('浅色')),
          DropdownMenuItem(value: 'dark', child: Text('深色')),
        ],
        onChanged: !enabled
            ? null
            : (choice) {
                if (choice != null)
                  change(
                    value.copyWith(appearance: choice),
                    'appearance-preference',
                  );
              },
      ),
      const SizedBox(height: 20),
      DropdownButtonFormField<String>(
        key: const Key('density-preference'),
        focusNode: focusNodes?['density-preference'],
        initialValue: value.listDensity,
        decoration: const InputDecoration(labelText: '列表密度'),
        items: const [
          DropdownMenuItem(value: 'standard', child: Text('标准')),
          DropdownMenuItem(value: 'compact', child: Text('紧凑')),
        ],
        onChanged: !enabled
            ? null
            : (choice) {
                if (choice != null)
                  change(
                    value.copyWith(listDensity: choice),
                    'density-preference',
                  );
              },
      ),
      const SizedBox(height: 20),
      const Divider(height: 32),
      Text('安全', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(
        key: const Key('idle-preference'),
        focusNode: focusNodes?['idle-preference'],
        initialValue: value.idleMinutes,
        decoration: const InputDecoration(labelText: '空闲后锁定'),
        items: [
          for (final minutes in AppPreferences.idleChoices)
            DropdownMenuItem(value: minutes, child: Text('$minutes 分钟')),
        ],
        onChanged: !enabled
            ? null
            : (choice) {
                if (choice != null)
                  change(
                    value.copyWith(idleMinutes: choice),
                    'idle-preference',
                  );
              },
      ),
      const SizedBox(height: 12),
      const Text('锁屏或睡眠时立即锁定密码库。'),
      const SizedBox(height: 20),
      DropdownButtonFormField<int>(
        key: const Key('clipboard-preference'),
        focusNode: focusNodes?['clipboard-preference'],
        initialValue: value.clipboardSeconds,
        decoration: const InputDecoration(labelText: '复制内容保留时间'),
        items: [
          for (final seconds in AppPreferences.clipboardChoices)
            DropdownMenuItem(value: seconds, child: Text('$seconds 秒')),
        ],
        onChanged: !enabled
            ? null
            : (choice) {
                if (choice != null)
                  change(
                    value.copyWith(clipboardSeconds: choice),
                    'clipboard-preference',
                  );
              },
      ),
      const SizedBox(height: 12),
      const Text('只清理由 Keelune 复制且未被替换的内容。修改此选项会立即清除仍属于 Keelune 的复制内容。'),
      const SizedBox(height: 24),
      const Divider(height: 24),
      if (showBackupOptions || onManualBackup != null || onBrowseBackups != null) ...[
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
        if (showBackupOptions) ...[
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
            DropdownButtonFormField<int>(
              key: const Key('backup-limit'),
              focusNode: focusNodes?['backup-limit'],
              initialValue: value.backupLimit,
              decoration: const InputDecoration(labelText: '自动备份份数'),
              items: [
                for (final count in AppPreferences.backupChoices)
                  DropdownMenuItem(value: count, child: Text('$count 份')),
              ],
              onChanged: !enabled
                  ? null
                  : (choice) {
                      if (choice != null)
                        change(
                          value.copyWith(backupLimit: choice),
                          'backup-limit',
                        );
                    },
            ),
        ],
        if (onManualBackup != null || onBrowseBackups != null) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (onManualBackup != null)
                KTextAction(
                  key: const Key('settings-manual-backup'),
                  onPressed: enabled && canManualBackup ? onManualBackup : null,
                  child: const Text('手动备份…'),
                ),
              if (onBrowseBackups != null)
                KTextAction(
                  key: const Key('settings-browse-backups'),
                  onPressed: enabled && canBrowseBackups
                      ? onBrowseBackups
                      : null,
                  child: const Text('浏览备份…'),
                ),
            ],
          ),
        ],
      ],
      if (quickUnlockAvailable != null) ...[
        const Divider(height: 32),
        Text('快速解锁', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        KSwitchRow(
          key: const Key('quick-unlock-preference'),
          contentPadding: EdgeInsets.zero,
          title: const Text('使用 Touch ID 解锁当前密码库'),
          subtitle: Text(
            quickUnlock?.working == true
                ? '正在处理…'
                : quickUnlock?.configured == true
                ? (quickUnlockAvailable!
                      ? '已开启，仍可使用主密码解锁。'
                      : '已开启，Touch ID 当前不可用，请使用主密码。')
                : !quickUnlockAvailable!
                ? 'Touch ID 当前不可用，请使用主密码。'
                : quickUnlock?.canEnable == true
                ? '开启后可使用 Touch ID，主密码始终可用。'
                : '请先用主密码解锁密码库。',
          ),
          value: quickUnlock?.configured == true,
          onChanged:
              enabled &&
                  quickUnlock?.working != true &&
                  onQuickUnlockChanged != null &&
                  (quickUnlock?.configured == true
                      ? quickUnlock?.canDisable == true
                      : quickUnlockAvailable! && quickUnlock?.canEnable == true)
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
    required this.status,
    this.error,
    this.errorAction,
    this.errorActionLabel = '重试保存',
  });

  final String status;
  final String? error;
  final VoidCallback? errorAction;
  final String errorActionLabel;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: error == null
        ? Align(alignment: Alignment.centerLeft, child: Text(status))
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: KTextAction(
                  onPressed: errorAction,
                  child: Text(errorActionLabel),
                ),
              ),
            ],
          ),
  );
}

class PreferencesAutosaveDialog extends StatefulWidget {
  const PreferencesAutosaveDialog({
    super.key,
    required this.initial,
    required this.save,
    required this.showRestoreNavigation,
    this.onManualBackup,
    this.onBrowseBackups,
  });

  final AppPreferences initial;
  final Future<AppPreferences> Function(AppPreferences) save;
  final bool showRestoreNavigation;
  final VoidCallback? onManualBackup, onBrowseBackups;

  @override
  State<PreferencesAutosaveDialog> createState() =>
      _PreferencesAutosaveDialogState();
}

class _PreferencesAutosaveDialogState extends State<PreferencesAutosaveDialog> {
  late AppPreferences value = widget.initial;
  bool saving = false;
  String? error;

  Future<void> save(AppPreferences next) async {
    if (saving) return;
    setState(() {
      value = next;
      saving = true;
      error = null;
    });
    try {
      final saved = await widget.save(next);
      if (mounted) setState(() => value = saved);
    } catch (failure) {
      if (mounted) {
        setState(() => error =
            (failure is PlatformException ? failure.message : null) ??
            '无法保存设置，请重试');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: KAlertDialog(
      title: const Text('设置'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PreferencesForm(
                value: value,
                enabled: !saving,
                showRestoreNavigation: widget.showRestoreNavigation,
                showBackupOptions: false,
                canManualBackup: !saving && error == null,
                onManualBackup: widget.onManualBackup,
                onBrowseBackups: widget.onBrowseBackups,
                canBrowseBackups: !saving && error == null,
                onChanged: save,
              ),
              const SizedBox(height: 16),
              PreferencesSaveStatus(
                status: saving ? '正在保存…' : '更改会自动保存',
                error: error,
                errorAction: saving ? null : () => save(value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        KTextAction(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

class PreferencesDialog extends StatefulWidget {
  final AppPreferences initial;
  final Future<AppPreferences> Function(AppPreferences) save;
  final bool showRestoreOptions, showRestoreNavigation, showBackupOptions;
  final VoidCallback? onManualBackup;
  const PreferencesDialog({
    super.key,
    required this.initial,
    required this.save,
    this.showRestoreOptions = true,
    this.showRestoreNavigation = true,
    this.showBackupOptions = true,
    this.onManualBackup,
  });
  @override
  State<PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<PreferencesDialog> {
  late AppPreferences value = widget.initial;
  bool saving = false;
  String? error;
  Future<void> apply() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = await widget.save(value);
      if (mounted) Navigator.pop(context, saved);
    } on PlatformException catch (e) {
      if (mounted)
        setState(() {
          error = e.message ?? '无法保存设置，请重试';
        });
    } finally {
      if (mounted)
        setState(() {
          saving = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('设置'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PreferencesForm(
              value: value,
              enabled: !saving,
              showRestoreOptions: widget.showRestoreOptions,
              showRestoreNavigation: widget.showRestoreNavigation,
              showBackupOptions: widget.showBackupOptions,
              onManualBackup: widget.onManualBackup,
              canManualBackup: mapEquals(value.toMap(), widget.initial.toMap()),
              onChanged: (next) => setState(() => value = next),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      KTextAction(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      KPrimaryAction(
        key: const Key('save-preferences'),
        onPressed: saving ? null : apply,
        child: Text(saving ? '正在保存…' : '保存设置'),
      ),
    ],
  );
}
