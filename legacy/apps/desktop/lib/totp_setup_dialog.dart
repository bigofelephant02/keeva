import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge/totp.dart' show prepareTotpSetup;
import 'secure_input.dart';

class TotpSetupDialog extends StatefulWidget {
  const TotpSetupDialog({
    super.key,
    this.prepare = prepareTotpSetup,
    this.replacing = false,
  });

  final bool replacing;
  final Future<String?> Function(String) prepare;

  @override
  State<TotpSetupDialog> createState() => _TotpSetupDialogState();
}

class _TotpSetupDialogState extends State<TotpSetupDialog> {
  final input = TextEditingController();
  final inputFocus = FocusNode();
  bool checking = false, visible = false;
  String? error;

  @override
  void dispose() {
    input.clear();
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  void toggleVisibility() {
    final restoreFocus = inputFocus.hasFocus;
    setState(() => visible = !visible);
    if (restoreFocus)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !checking) inputFocus.requestFocus();
      });
  }

  Future<void> add() async {
    if (checking || input.text.trim().isEmpty) return;
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final uri = await widget.prepare(input.text);
      if (!mounted) return;
      if (uri != null) {
        Navigator.pop(context, uri);
      } else {
        setState(() => error = '无法识别此密钥或地址，请检查后重试。');
      }
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (mounted) setState(() => error = '暂时无法检查验证码设置，请重试。');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: Text(widget.replacing ? '更换验证码' : '添加验证码'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('粘贴网站提供的设置密钥或 otpauth:// 地址。'),
            const SizedBox(height: 12),
            protectedTextField(
              KTextInput(
                key: const Key('totp-setup-input'),
                focusNode: inputFocus,
                controller: input,
                autofocus: true,
                enabled: !checking,
                obscureText: !visible,
                autofillHints: null,
                enableIMEPersonalizedLearning: false,
                enableSuggestions: false,
                autocorrect: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                spellCheckConfiguration:
                    const SpellCheckConfiguration.disabled(),
                decoration: InputDecoration(
                  labelText: '设置密钥或地址',
                  errorText: error,
                  errorMaxLines: 3,
                  suffixIcon: const SizedBox(width: 48),
                ),
                onChanged: (_) => setState(() => error = null),
                onSubmitted: (_) => add(),
              ),
              semanticLabel: '设置密钥或地址',
              visibilityControl: KIconButton(
                tooltip: visible ? '隐藏密钥' : '显示密钥',
                onPressed: checking ? null : toggleVisibility,
                icon: Icon(
                  visible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text('密码与验证码保存在同一密码库，会降低两者的存储独立性。'),
            if (checking) const LinearProgressIndicator(),
          ],
        ),
      ),
    ),
    actions: [
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      KPrimaryAction(
        onPressed: checking || input.text.trim().isEmpty ? null : add,
        child: Text(
          checking
              ? '正在检查…'
              : widget.replacing
              ? '更换'
              : '添加',
        ),
      ),
    ],
  );
}
