import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge/totp.dart' show TotpSetupInfo, inspectTotpUri;
import 'platform/contracts.dart' show TotpQrImages;
import 'secure_input.dart';

class TotpSetupDialog extends StatefulWidget {
  const TotpSetupDialog({
    super.key,
    required this.inspect,
    this.readQrImage,
    this.pasteQrImage,
    this.qrDropTarget,
  });
  factory TotpSetupDialog.forEditor(TotpQrImages? images) => TotpSetupDialog(
    inspect: inspectTotpUri,
    readQrImage: images?.select,
    pasteQrImage: images?.paste,
    qrDropTarget: images?.dropTarget,
  );

  final Future<TotpSetupInfo?> Function(String) inspect;
  final Future<String?> Function()? readQrImage;
  final Future<String?> Function()? pasteQrImage;
  final Widget Function(ValueChanged<int>)? qrDropTarget;

  @override
  State<TotpSetupDialog> createState() => _TotpSetupDialogState();
}

class _TotpSetupDialogState extends State<TotpSetupDialog> {
  final input = TextEditingController();
  final inputFocus = FocusNode();
  bool checking = false, visible = false;
  String? error;
  TotpSetupInfo? setup;
  MethodChannel? dropChannel;
  bool acceptingDrop = false;

  @override
  void dispose() {
    dropChannel?.setMethodCallHandler(null);
    input.clear();
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  void toggleVisibility() {
    final restoreFocus = inputFocus.hasFocus;
    setState(() => visible = !visible);
    if (restoreFocus) WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !checking) inputFocus.requestFocus();
    });
  }

  Future<void> readImage(Future<String?> Function()? read) async {
    if (checking || read == null) return;
    setState(() { checking = true; error = null; });
    try {
      final text = await read();
      if (!mounted || text == null) return;
      if (!text.toLowerCase().startsWith('otpauth://')) {
        setState(() => error = '图片中的二维码不是验证码设置地址。');
        return;
      }
      final details = await widget.inspect(text);
      if (details == null) {
        if (mounted) setState(() => error = '二维码中的验证码设置无效。');
        return;
      }
      if (mounted) setState(() {
        input.text = text;
        setup = details;
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取验证码二维码，请选择清晰且只含一个二维码的图片。');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  void attachDrop(int id) {
    final channel = MethodChannel('dev.keeplune/qr-drop/$id');
    dropChannel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted || !identical(channel, dropChannel)) return;
      if (call.method == 'reading') {
        acceptingDrop = !checking;
        if (acceptingDrop) setState(() { checking = true; error = null; });
      } else if (call.method == 'recognized') {
        if (!acceptingDrop || call.arguments is! String) return;
        acceptingDrop = false;
        setState(() => checking = false);
        await readImage(() async => call.arguments as String);
      } else if (call.method == 'failed') {
        if (!acceptingDrop) return;
        acceptingDrop = false;
        setState(() {
          checking = false;
          error = '无法读取二维码，请拖入一张清晰的二维码图片。';
        });
      }
    });
  }

  Future<void> add() async {
    if (checking || input.text.trim().isEmpty) return;
    final raw = input.text.trim();
    // Adapt a setup-key input to the standard URI representation. Rust owns
    // secret decoding, parameter validation and TOTP semantics.
    final uri = raw.toLowerCase().startsWith('otpauth://')
        ? raw
        : Uri(
            scheme: 'otpauth', host: 'totp', path: '/Keelune',
            queryParameters: {'secret': raw.replaceAll(RegExp(r'\s+'), '').toUpperCase()},
          ).toString();
    setState(() { checking = true; error = null; });
    try {
      final valid = await widget.inspect(uri);
      if (!mounted) return;
      if (valid != null) {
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
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('添加验证码'),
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
            spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
            decoration: InputDecoration(
              labelText: '设置密钥或地址',
              errorText: error,
              errorMaxLines: 3,
              suffixIcon: const SizedBox(width: 48),
            ),
            onChanged: (_) => setState(() { error = null; setup = null; }),
            onSubmitted: (_) => add(),
            ),
            semanticLabel: '设置密钥或地址',
            visibilityControl: KIconButton(
              tooltip: visible ? '隐藏密钥' : '显示密钥',
              onPressed: checking ? null : toggleVisibility,
              icon: Icon(visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            ),
          ),
          if (setup case final details?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('${details.digits} 位验证码 · 每 ${details.period} 秒更新 · ${details.algorithm}'),
            ),
          if (widget.qrDropTarget case final dropTarget?)
            SizedBox(
              height: 64,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  dropTarget(attachDrop),
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).dividerColor),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Center(child: Text('将二维码图片拖到这里')),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.readQrImage != null)
            KTextAction.icon(
              onPressed: checking ? null : () => readImage(widget.readQrImage),
              icon: const Icon(Icons.qr_code),
              label: const Text('从二维码图片读取…'),
            ),
          if (widget.pasteQrImage != null)
            KTextAction.icon(
              onPressed: checking ? null : () => readImage(widget.pasteQrImage),
              icon: const Icon(Icons.content_paste),
              label: const Text('粘贴二维码图片'),
            ),
          const SizedBox(height: 12),
          const Text('密码与验证码保存在同一密码库，会降低两者的存储独立性。'),
          if (checking) const LinearProgressIndicator(),
        ],
        ),
      ),
    ),
    actions: [
      KTextAction(onPressed: () => Navigator.pop(context), child: const Text('取消')),
      KPrimaryAction(
        onPressed: checking || input.text.trim().isEmpty ? null : add,
        child: Text(checking ? '正在检查…' : '添加'),
      ),
    ],
  );
}
