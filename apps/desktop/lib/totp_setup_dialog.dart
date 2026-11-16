import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge/totp.dart' show TotpSetupInfo, inspectTotpUri;
import 'platform/contracts.dart' show TotpQrDropTarget, TotpQrImages;
import 'secure_input.dart';

class TotpSetupDialog extends StatefulWidget {
  const TotpSetupDialog({
    super.key,
    required this.inspect,
    required this.readQrImage,
    required this.pasteQrImage,
    this.dropTarget,
    this.replacing = false,
  });
  factory TotpSetupDialog.forEditor(
    TotpQrImages Function() requireImages, {
    TotpQrDropTarget? dropTarget,
    bool replacing = false,
  }) => TotpSetupDialog(
    replacing: replacing,
    inspect: inspectTotpUri,
    readQrImage: () async => requireImages().select(),
    pasteQrImage: () async => requireImages().paste(),
    dropTarget: dropTarget,
  );

  final bool replacing;
  final Future<TotpSetupInfo?> Function(String) inspect;
  final Future<String?> Function() readQrImage;
  final Future<String?> Function() pasteQrImage;
  final TotpQrDropTarget? dropTarget;

  @override
  State<TotpSetupDialog> createState() => _TotpSetupDialogState();
}

class _TotpSetupDialogState extends State<TotpSetupDialog> {
  final input = TextEditingController();
  final inputFocus = FocusNode();
  bool checking = false, visible = false;
  String? error;
  TotpSetupInfo? setup;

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

  Future<void> readImage(Future<String?> Function() read) async {
    if (checking) return;
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final text = await read();
      if (!mounted || text == null) return;
      final details = await widget.inspect(text);
      if (details == null) {
        if (mounted) setState(() => error = '二维码中的验证码设置无效。');
        return;
      }
      if (mounted)
        setState(() {
          input.text = text;
          setup = details;
        });
    } on UnimplementedError {
      rethrow;
    } on PlatformException catch (failure) {
      if (mounted && failure.code != 'core_4') {
        setState(
          () => error = failure.message ?? '无法读取验证码二维码，请选择清晰且只含一个二维码的图片。',
        );
      }
    } catch (_) {
      if (mounted) setState(() => error = '无法读取验证码二维码，请选择清晰且只含一个二维码的图片。');
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Widget qrDrop(TotpQrDropTarget target) {
    final design = KDesign.of(context);
    return SizedBox(
      width: double.infinity,
      height: 40,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: design.separator),
              borderRadius: BorderRadius.circular(KRadius.control),
            ),
            child: Center(child: Text('拖入二维码图片', style: design.typography.control)),
          ),
          target(readImage),
        ],
      ),
    );
  }

  Future<void> add() async {
    if (checking || input.text.trim().isEmpty) return;
    final raw = input.text.trim();
    // Adapt a setup-key input to the standard URI representation. Rust owns
    // secret decoding, parameter validation and TOTP semantics.
    final uri = raw.toLowerCase().startsWith('otpauth://')
        ? raw
        : Uri(
            scheme: 'otpauth',
            host: 'totp',
            path: '/Keelune',
            queryParameters: {
              'secret': raw.replaceAll(RegExp(r'\s+'), '').toUpperCase(),
            },
          ).toString();
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final valid = await widget.inspect(uri);
      if (!mounted) return;
      if (valid != null) {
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
                onChanged: (_) => setState(() {
                  error = null;
                  setup = null;
                }),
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
            if (setup case final details?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '${details.digits} 位验证码 · 每 ${details.period} 秒更新 · ${details.algorithm}',
                ),
              ),
            KTextAction.icon(
              onPressed: checking ? null : () => readImage(widget.readQrImage),
              icon: const Icon(Icons.qr_code),
              label: const Text('从二维码图片读取…'),
            ),
            KTextAction.icon(
              onPressed: checking ? null : () => readImage(widget.pasteQrImage),
              icon: const Icon(Icons.content_paste),
              label: const Text('粘贴二维码图片'),
            ),
            if (widget.dropTarget case final target?) qrDrop(target),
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
