import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'secure_input.dart';

class CredentialsDialog extends StatefulWidget {
  const CredentialsDialog({
    super.key,
    required this.password,
    required this.confirmation,
    required this.selectKeyfile,
    required this.clearKeyfile,
    required this.apply,
  });
  final TextEditingController password, confirmation;
  final Future<String?> Function() selectKeyfile;
  final Future<void> Function() clearKeyfile;
  final Future<bool> Function(String?, bool) apply;
  @override
  State<CredentialsDialog> createState() => _CredentialsDialogState();
}

class _CredentialsDialogState extends State<CredentialsDialog> {
  bool withPassword = true, hidden = true, working = false;
  String? keyfile, error;
  bool get current => mounted && (ModalRoute.of(context)?.isCurrent ?? false);
  Future<void> chooseKeyfile() async {
    setState(() {
      working = true;
      error = null;
    });
    try {
      final name = await widget.selectKeyfile();
      if (current && name != null) setState(() => keyfile = name);
    } on PlatformException catch (e) {
      if (current) setState(() => error = e.message ?? '无法选择密钥文件，请重试');
    } finally {
      if (current) setState(() => working = false);
    }
  }

  Future<void> apply() async {
    if (withPassword && utf8.encode(widget.password.text).length > 4096) {
      setState(() => error = '主密码过长，请缩短后重试');
      return;
    }
    if (!withPassword && keyfile == null) {
      setState(() => error = '请设置主密码或选择密钥文件');
      return;
    }
    if (withPassword && widget.password.text.isEmpty && keyfile == null) {
      setState(() => error = '请输入新的主密码');
      return;
    }
    if (withPassword && widget.password.text != widget.confirmation.text) {
      setState(() => error = '两次输入的密码不一致');
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      final accepted = await widget.apply(
        withPassword ? widget.password.text : null,
        keyfile != null,
      );
      if (current && accepted) {
        widget.password.clear();
        widget.confirmation.clear();
        Navigator.pop(context, true);
      }
    } on PlatformException catch (e) {
      if (current)
        setState(
          () => error = e.code == 'core_10'
              ? '密码库已改变，请关闭后重新打开凭据设置'
              : e.message ?? '无法修改解锁凭据，请重试',
        );
    } finally {
      if (current) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('修改解锁凭据'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('新凭据在保存后用于原文件。恢复未保存修改时，也需要使用新凭据。旧备份仍使用旧凭据，请保留对应密钥文件。'),
            const SizedBox(height: 12),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: withPassword,
              title: const Text('使用新的主密码'),
              onChanged: working
                  ? null
                  : (value) => setState(() {
                      withPassword = value ?? true;
                      if (!withPassword) {
                        widget.password.clear();
                        widget.confirmation.clear();
                      }
                    }),
            ),
            if (withPassword) ...[
              Semantics(
                label: '新的主密码',
                child: protectedTextField(
                  TextField(
                    autofillHints: null,
                    enableIMEPersonalizedLearning: false,
                    enableSuggestions: false,
                    autocorrect: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    spellCheckConfiguration:
                        const SpellCheckConfiguration.disabled(),
                    key: const Key('new-master-password'),
                    controller: widget.password,
                    enabled: !working,
                    obscureText: hidden,
                    autofocus: true,
                    decoration: InputDecoration(
                      label: ExcludeSemantics(child: Text('新的主密码')),
                      suffixIcon: const SizedBox(width: 48),
                    ),
                  ),
                  visibilityControl: IconButton(
                    tooltip: hidden ? '显示主密码' : '隐藏主密码',
                    onPressed: working
                        ? null
                        : () => setState(() => hidden = !hidden),
                    icon: Icon(
                      hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      semanticLabel: hidden ? '显示主密码' : '隐藏主密码',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: '再次输入新的主密码',
                child: protectedTextField(
                  TextField(
                    autofillHints: null,
                    enableIMEPersonalizedLearning: false,
                    enableSuggestions: false,
                    autocorrect: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    spellCheckConfiguration:
                        const SpellCheckConfiguration.disabled(),
                    key: const Key('confirm-master-password'),
                    controller: widget.confirmation,
                    enabled: !working,
                    obscureText: true,
                    decoration: const InputDecoration(
                      label: ExcludeSemantics(child: Text('再次输入新的主密码')),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    keyfile ?? '不使用密钥文件',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: working ? null : chooseKeyfile,
                  child: Text(keyfile == null ? '选择密钥文件…' : '更换…'),
                ),
                if (keyfile != null)
                  IconButton(
                    tooltip: '移除新的密钥文件',
                    onPressed: working
                        ? null
                        : () async {
                            setState(() => working = true);
                            try {
                              await widget.clearKeyfile();
                              if (current) setState(() => keyfile = null);
                            } on PlatformException catch (e) {
                              if (current)
                                setState(
                                  () => error = e.message ?? '无法移除选择，请重试',
                                );
                            } finally {
                              if (current) setState(() => working = false);
                            }
                          },
                    icon: const Icon(Icons.close, semanticLabel: '移除新的密钥文件'),
                  ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                withPassword
                    ? (keyfile == null ? '修改后仅使用主密码' : '修改后使用主密码与密钥文件')
                    : (keyfile == null ? '请设置至少一种解锁凭据' : '修改后仅使用密钥文件'),
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (working) const LinearProgressIndicator(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: working ? null : () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const Key('apply-credentials'),
        onPressed: working ? null : apply,
        child: const Text('应用新凭据'),
      ),
    ],
  );
}
