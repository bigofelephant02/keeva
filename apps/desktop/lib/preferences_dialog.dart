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

class PreferencesDialog extends StatefulWidget {
  final AppPreferences initial;
  final Future<AppPreferences> Function(AppPreferences) save;
  const PreferencesDialog({
    super.key,
    required this.initial,
    required this.save,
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
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('设置'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const Key('restore-recent-preference'),
              contentPadding: EdgeInsets.zero,
              title: const Text('启动时打开最近的密码库'),
              subtitle: const Text('仍需解锁，不保存主密码。'),
              value: value.restoreRecentVault,
              onChanged: saving
                  ? null
                  : (enabled) => setState(() {
                      value = value.copyWith(restoreRecentVault: enabled);
                    }),
            ),
            SwitchListTile(
              key: const Key('restore-navigation-preference'),
              contentPadding: EdgeInsets.zero,
              title: const Text('恢复上次浏览位置'),
              subtitle: const Text('解锁后恢复分组或栏目，不恢复搜索和条目详情。'),
              value: value.restoreNavigation,
              onChanged: saving
                  ? null
                  : (enabled) => setState(() {
                      value = value.copyWith(restoreNavigation: enabled);
                    }),
            ),
            DropdownButtonFormField<String>(
              key: const Key('appearance-preference'),
              initialValue: value.appearance,
              decoration: const InputDecoration(labelText: '外观'),
              items: const [
                DropdownMenuItem(value: 'system', child: Text('跟随系统')),
                DropdownMenuItem(value: 'light', child: Text('浅色')),
                DropdownMenuItem(value: 'dark', child: Text('深色')),
              ],
              onChanged: saving
                  ? null
                  : (choice) {
                      if (choice != null)
                        setState(() {
                          value = value.copyWith(appearance: choice);
                        });
                    },
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              key: const Key('density-preference'),
              initialValue: value.listDensity,
              decoration: const InputDecoration(labelText: '列表密度'),
              items: const [
                DropdownMenuItem(value: 'standard', child: Text('标准')),
                DropdownMenuItem(value: 'compact', child: Text('紧凑')),
              ],
              onChanged: saving
                  ? null
                  : (choice) {
                      if (choice != null)
                        setState(() {
                          value = value.copyWith(listDensity: choice);
                        });
                    },
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<int>(
              key: const Key('idle-preference'),
              initialValue: value.idleMinutes,
              decoration: const InputDecoration(labelText: '空闲后锁定'),
              items: [
                for (final minutes in AppPreferences.idleChoices)
                  DropdownMenuItem(value: minutes, child: Text('$minutes 分钟')),
              ],
              onChanged: saving
                  ? null
                  : (choice) {
                      if (choice != null)
                        setState(() {
                          value = value.copyWith(idleMinutes: choice);
                        });
                    },
            ),
            const SizedBox(height: 12),
            const Text('锁屏或睡眠时立即锁定。已应用但未保存的修改会安全保留，重新打开时可恢复。'),
            const SizedBox(height: 20),
            DropdownButtonFormField<int>(
              key: const Key('clipboard-preference'),
              initialValue: value.clipboardSeconds,
              decoration: const InputDecoration(labelText: '复制内容保留时间'),
              items: [
                for (final seconds in AppPreferences.clipboardChoices)
                  DropdownMenuItem(value: seconds, child: Text('$seconds 秒')),
              ],
              onChanged: saving
                  ? null
                  : (choice) {
                      if (choice != null)
                        setState(() {
                          value = value.copyWith(clipboardSeconds: choice);
                        });
                    },
            ),
            const SizedBox(height: 12),
            const Text(
              '只清理由 Keeplune 复制且未被替换的内容。修改此选项会立即清除仍属于 Keeplune 的复制内容。',
            ),
            const SizedBox(height: 24),
            SwitchListTile(
              key: const Key('backup-enabled'),
              contentPadding: EdgeInsets.zero,
              title: const Text('自动备份'),
              subtitle: const Text('每日首次保存及高风险操作前创建独立加密 KDBX'),
              value: value.backupEnabled,
              onChanged: saving
                  ? null
                  : (enabled) => setState(() {
                      value = value.copyWith(backupEnabled: enabled);
                    }),
            ),
            if (value.backupEnabled)
              DropdownButtonFormField<int>(
                key: const Key('backup-limit'),
                initialValue: value.backupLimit,
                decoration: const InputDecoration(labelText: '自动备份份数'),
                items: [
                  for (final count in AppPreferences.backupChoices)
                    DropdownMenuItem(value: count, child: Text('$count 份')),
                ],
                onChanged: saving
                    ? null
                    : (choice) {
                        if (choice != null)
                          setState(() {
                            value = value.copyWith(backupLimit: choice);
                          });
                      },
              ),
            if (error != null) ...[
              const SizedBox(height: 16),
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('save-preferences'),
        onPressed: saving ? null : apply,
        child: Text(saving ? '正在保存…' : '保存设置'),
      ),
    ],
  );
}
