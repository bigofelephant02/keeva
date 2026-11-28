// 新建密码库（产品清单 §2.1）：库名、主密码与确认、确认无法找回，再用系统面板选位置。
// Flutter 只校验未提交输入是否齐全；创建、写盘、读回校验和最近列表由 Rust 负责。

import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';

class CreateVaultForm extends StatefulWidget {
  const CreateVaultForm({
    super.key,
    required this.platform,
    required this.onSubmit,
    required this.onCancel,
    this.busy = false,
    this.error,
  });

  final PlatformChannel platform;

  /// 选好位置后调用：引用、显示路径、库名、主密码。
  final Future<void> Function(String, String, String, String) onSubmit;
  final VoidCallback onCancel;
  final bool busy;
  final String? error;

  @override
  State<CreateVaultForm> createState() => _CreateVaultFormState();
}

class _CreateVaultFormState extends State<CreateVaultForm> {
  final _name = TextEditingController();
  final _master = TextEditingController();
  final _confirm = TextEditingController();
  bool _ack = false;
  String? _mismatch;

  Future<void> _submit() async {
    if (widget.busy) return;
    if (_master.text.isEmpty) {
      setState(() => _mismatch = '请输入主密码。');
      return;
    }
    if (_master.text != _confirm.text) {
      setState(() => _mismatch = '两次输入的主密码不一致。');
      return;
    }
    if (!_ack) {
      setState(() => _mismatch = '请确认已了解主密码无法找回。');
      return;
    }
    setState(() => _mismatch = null);
    final name = _name.text.trim();
    final picked = await widget.platform.pickSaveFile(
      '${name.isEmpty ? '密码库' : name}.kdbx',
      const ['kdbx'],
    );
    if (picked == null || !mounted) return;
    await widget.onSubmit(picked.reference, picked.path, name, _master.text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _mismatch ?? widget.error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.asset(
              'assets/branding/keelune-mark.png',
              width: 58,
              height: 58,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '新建密码库',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 24),
        Text('库名', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        TextField(
          key: const Key('create-name'),
          controller: _name,
          autofocus: true,
          enabled: !widget.busy,
        ),
        const SizedBox(height: 16),
        Text('主密码', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        TextField(
          key: const Key('create-password'),
          controller: _master,
          obscureText: true,
          enabled: !widget.busy,
        ),
        const SizedBox(height: 16),
        Text('确认主密码', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        TextField(
          key: const Key('create-confirm'),
          controller: _confirm,
          obscureText: true,
          enabled: !widget.busy,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(errorText: error),
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          key: const Key('create-ack'),
          value: _ack,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          onChanged: widget.busy
              ? null
              : (v) => setState(() => _ack = v ?? false),
          title: Text('我已了解主密码无法找回', style: theme.textTheme.bodyMedium),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('create-submit'),
          onPressed: widget.busy ? null : _submit,
          child: Text(widget.busy ? '正在创建…' : '选择位置并创建'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: const Key('create-cancel'),
          onPressed: widget.busy ? null : widget.onCancel,
          child: const Text('取消'),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _master.dispose();
    _confirm.dispose();
    super.dispose();
  }
}
