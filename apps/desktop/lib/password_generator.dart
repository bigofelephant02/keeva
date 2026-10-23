import 'package:flutter/material.dart';

/// Presentation settings only. Entropy, policy validation and generation live in Core.
class PasswordGenerator extends StatefulWidget {
  const PasswordGenerator({
    super.key,
    required this.generate,
    required this.onGenerated,
    required this.onBusyChanged,
    this.enabled = true,
  });
  final Future<String?> Function(Map<String, dynamic>) generate;
  final ValueChanged<String> onGenerated;
  final ValueChanged<bool> onBusyChanged;
  final bool enabled;
  @override
  State<PasswordGenerator> createState() => _PasswordGeneratorState();
}

class _PasswordGeneratorState extends State<PasswordGenerator> {
  int length = 24, classes = 15;
  bool excludeSimilar = true, busy = false;
  String? error;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    leading: const Icon(Icons.casino_outlined),
    title: const Text('生成密码'),
    children: [
      Row(
        children: [
          const Text('长度'),
          const SizedBox(width: 16),
          DropdownButton<int>(
            key: const Key('generator-length'),
            value: length,
            items: [
              for (var n = 8; n <= 128; n++)
                DropdownMenuItem(value: n, child: Text('$n 个字符')),
            ],
            onChanged: busy || !widget.enabled
                ? null
                : (value) => setState(() => length = value!),
          ),
        ],
      ),
      Wrap(
        spacing: 12,
        children: [
          for (final option in {1: '大写字母', 2: '小写字母', 4: '数字', 8: '符号'}.entries)
            FilterChip(
              label: Text(option.value),
              selected: classes & option.key != 0,
              onSelected: busy || !widget.enabled
                  ? null
                  : (selected) => setState(() {
                      classes = selected
                          ? classes | option.key
                          : classes & ~option.key;
                      error = null;
                    }),
            ),
        ],
      ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('排除易混淆字符'),
        value: excludeSimilar,
        onChanged: busy || !widget.enabled
            ? null
            : (value) => setState(() => excludeSimilar = value!),
      ),
      if (classes == 0) const Text('请至少选择一种字符类型'),
      if (error != null)
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('generate-password'),
          icon: const Icon(Icons.refresh),
          label: Text(busy ? '正在生成…' : '生成并填入'),
          onPressed: busy || !widget.enabled || classes == 0
              ? null
              : () async {
                  setState(() {
                    busy = true;
                    error = null;
                  });
                  widget.onBusyChanged(true);
                  try {
                    final value = await widget.generate({
                      'length': length,
                      'classes': classes,
                      'excludeSimilar': excludeSimilar,
                    });
                    if (!mounted ||
                        !(ModalRoute.of(context)?.isCurrent ?? false))
                      return;
                    if (value != null) widget.onGenerated(value);
                  } catch (_) {
                    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false))
                      setState(() => error = '暂时无法生成密码，请重试');
                  } finally {
                    if (mounted) {
                      setState(() => busy = false);
                      if (ModalRoute.of(context)?.isCurrent ?? false)
                        widget.onBusyChanged(false);
                    }
                  }
                },
        ),
      ),
    ],
  );
}
