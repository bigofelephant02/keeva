import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TotpSetupDialog extends StatefulWidget {
  const TotpSetupDialog({super.key, required this.validate});
  final Future<bool> Function(String) validate;

  @override
  State<TotpSetupDialog> createState() => _TotpSetupDialogState();
}

class _TotpSetupDialogState extends State<TotpSetupDialog> {
  final input = TextEditingController();
  bool checking = false, visible = false;
  String? error;

  @override
  void dispose() {
    input.clear();
    input.dispose();
    super.dispose();
  }

  Future<void> add() async {
    if (checking || input.text.trim().isEmpty) return;
    final raw = input.text.trim();
    // Adapt a setup-key input to the standard URI representation. Rust owns
    // secret decoding, parameter validation and TOTP semantics.
    final uri = raw.toLowerCase().startsWith('otpauth://')
        ? raw
        : Uri(
            scheme: 'otpauth', host: 'totp', path: '/Keeplune',
            queryParameters: {'secret': raw.replaceAll(RegExp(r'\s+'), '').toUpperCase()},
          ).toString();
    setState(() { checking = true; error = null; });
    try {
      final valid = await widget.validate(uri);
      if (!mounted) return;
      if (valid) {
        Navigator.pop(context, uri);
      } else {
        setState(() => error = '无法识别此密钥或地址，请检查后重试。');
      }
    } catch (_) {
      if (mounted) setState(() => error = '暂时无法检查验证码设置，请重试。');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加验证码'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('粘贴网站提供的设置密钥或 otpauth:// 地址。'),
          const SizedBox(height: 12),
          TextField(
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
            spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
            decoration: InputDecoration(
              labelText: '设置密钥或地址',
              errorText: error,
              errorMaxLines: 3,
              suffixIcon: IconButton(
                tooltip: visible ? '隐藏密钥' : '显示密钥',
                onPressed: checking ? null : () => setState(() => visible = !visible),
                icon: Icon(visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              ),
            ),
            onChanged: (_) => setState(() => error = null),
            onSubmitted: (_) => add(),
          ),
          const SizedBox(height: 12),
          const Text('密码与验证码保存在同一密码库，会降低两者的存储独立性。'),
          if (checking) const LinearProgressIndicator(),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(
        onPressed: checking || input.text.trim().isEmpty ? null : add,
        child: Text(checking ? '正在检查…' : '添加'),
      ),
    ],
  );
}
