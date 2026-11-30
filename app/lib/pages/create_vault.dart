part of 'unlock_page.dart';

// 新建密码库（产品清单 §2.1）：库名、主密码与确认，界面静态提示无法找回，再用系统面板选位置。
// Flutter 只校验未提交输入是否齐全；创建、写盘、读回校验和最近列表由 Rust 负责。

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
  bool _revealMaster = false;
  bool _revealConfirm = false;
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
    // 提交后恢复隐藏，忙碌结束时密码不会重新以明文出现。
    setState(() {
      _mismatch = null;
      _revealMaster = false;
      _revealConfirm = false;
    });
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
    final error = _mismatch ?? widget.error;
    final ui = KUi.of(context);
    return _AccessCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AccessHeading(title: '新建密码库'),
          const SizedBox(height: KSpace.xl),
          KField(
            label: '库名',
            fieldKey: const Key('create-name'),
            controller: _name,
            autofocus: true,
            enabled: !widget.busy,
          ),
          KField(
            label: '主密码',
            fieldKey: const Key('create-password'),
            controller: _master,
            obscure: !_revealMaster || widget.busy,
            enabled: !widget.busy,
            trailing: KIconAction(
              key: const Key('toggle-create-password-visibility'),
              glyph: _revealMaster && !widget.busy ? Glyph.eyeOff : Glyph.eye,
              label: _revealMaster && !widget.busy ? '隐藏主密码' : '显示主密码',
              onPressed: widget.busy
                  ? null
                  : () => setState(() => _revealMaster = !_revealMaster),
            ),
          ),
          KField(
            label: '确认主密码',
            fieldKey: const Key('create-confirm'),
            controller: _confirm,
            obscure: !_revealConfirm || widget.busy,
            enabled: !widget.busy,
            trailing: KIconAction(
              key: const Key('toggle-create-confirm-visibility'),
              glyph: _revealConfirm && !widget.busy ? Glyph.eyeOff : Glyph.eye,
              label: _revealConfirm && !widget.busy ? '隐藏确认主密码' : '显示确认主密码',
              onPressed: widget.busy
                  ? null
                  : () => setState(() => _revealConfirm = !_revealConfirm),
            ),
            onSubmitted: (_) => _submit(),
            error: error,
          ),
          Text(
            '主密码无法找回，忘记后将无法打开这个密码库。',
            key: const Key('create-notice'),
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
          const SizedBox(height: KSpace.lg),
          KButton(
            widget.busy ? '正在创建…' : '选择位置并创建',
            key: const Key('create-submit'),
            kind: KButtonKind.primary,
            form: true,
            busy: widget.busy,
            onPressed: widget.busy ? null : _submit,
          ),
          const SizedBox(height: KSpace.sm),
          KButton(
            '取消',
            key: const Key('create-cancel'),
            kind: KButtonKind.quiet,
            onPressed: widget.busy ? null : widget.onCancel,
          ),
        ],
      ),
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
