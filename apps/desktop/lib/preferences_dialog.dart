import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AppPreferences {
  final String appearance, listDensity;
  final int idleMinutes, clipboardSeconds;
  const AppPreferences({
    this.appearance = 'system',
    this.listDensity = 'standard',
    this.idleMinutes = 5,
    this.clipboardSeconds = 30,
  });
  static const idleChoices = [1, 2, 5, 10, 15, 30];
  static const clipboardChoices = [15, 30, 60];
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
  };
  AppPreferences copyWith({
    String? appearance,
    String? listDensity,
    int? idleMinutes,
    int? clipboardSeconds,
  }) => AppPreferences(
    appearance: appearance ?? this.appearance,
    listDensity: listDensity ?? this.listDensity,
    idleMinutes: idleMinutes ?? this.idleMinutes,
    clipboardSeconds: clipboardSeconds ?? this.clipboardSeconds,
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
