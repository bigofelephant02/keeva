import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'secure_input.dart';

class CredentialsSaveResult {
  const CredentialsSaveResult({
    required this.saved,
    required this.staged,
    this.error,
  });
  final bool saved, staged;
  final String? error;
}

/// Presentation-only error mapping. Never display raw platform diagnostics.
String credentialsErrorMessage(
  PlatformException error, {
  bool staged = false,
}) => switch (error.code) {
  'core_10' || 'conflict' =>
    staged ? '密码库文件已改变，无法覆盖。请关闭后使用“另存为”保留修改。' : '密码库已改变，请关闭后重新打开凭据设置',
  'authorization' => '请重新授权编辑后再修改解锁凭据',
  'dirty' => '请先保存或处理尚未写入的修改，再更改解锁凭据',
  'stale' ||
  'closed' ||
  'core_2' ||
  'core_3' ||
  'core_4' => '密码库已锁定或切换，请重新解锁后再试',
  'keyfile' => '请重新选择有效的密钥文件，不要选择当前密码库或其备份',
  'core_12' => '密钥文件无效，请重新选择',
  'backup' => '无法创建安全备份，凭据未更改。请检查磁盘空间和文件权限后重试',
  'core_13' || 'file_access' =>
    staged ? '新凭据已保留，尚未写入密码库。请检查空间与权限后重试保存' : '无法安全保留新凭据，请检查空间与权限后重试',
  'core_14' || 'core_15' => '保存结果需要检查，请关闭后重新打开密码库并按提示恢复',
  _ => staged ? '新凭据已保留，尚未写入密码库，请重试保存' : '无法修改解锁凭据，请重试',
};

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
  final Future<CredentialsSaveResult> Function(String?, bool) apply;
  @override
  State<CredentialsDialog> createState() => _CredentialsDialogState();
}

class _CredentialsDialogState extends State<CredentialsDialog> {
  bool withPassword = true, hidden = true, working = false, staged = false;
  String? keyfile, error;
  bool get current => mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  @override
  void dispose() {
    // The parent owns these controllers; the dialog revokes their contents as
    // soon as its route disappears, including application/window disposal.
    widget.password.clear();
    widget.confirmation.clear();
    super.dispose();
  }

  Future<void> chooseKeyfile() async {
    setState(() {
      working = true;
      error = null;
    });
    try {
      final name = await widget.selectKeyfile();
      if (current && name != null) setState(() => keyfile = name);
    } on PlatformException catch (e) {
      if (current) setState(() => error = credentialsErrorMessage(e));
    } catch (_) {
      if (current) setState(() => error = '无法选择密钥文件，请重试');
    } finally {
      if (current) setState(() => working = false);
    }
  }

  Future<void> apply() async {
    if (working) return;
    if (!staged &&
        withPassword &&
        utf8.encode(widget.password.text).length > 4096) {
      setState(() => error = '主密码过长，请缩短后重试');
      return;
    }
    if (!staged && !withPassword && keyfile == null) {
      setState(() => error = '请设置主密码或选择密钥文件');
      return;
    }
    if (!staged &&
        withPassword &&
        widget.password.text.isEmpty &&
        keyfile == null) {
      setState(() => error = '请输入新的主密码');
      return;
    }
    if (!staged &&
        withPassword &&
        widget.password.text != widget.confirmation.text) {
      setState(() => error = '两次输入的密码不一致');
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      final result = await widget.apply(
        !staged && withPassword ? widget.password.text : null,
        keyfile != null,
      );
      if (!current) return;
      if (result.staged) {
        widget.password.clear();
        widget.confirmation.clear();
      }
      if (result.saved) {
        Navigator.pop(context, true);
      } else {
        setState(() {
          staged = result.staged;
          error =
              result.error ?? (staged ? '新凭据已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
        });
      }
    } on PlatformException catch (e) {
      if (current)
        setState(() => error = credentialsErrorMessage(e, staged: staged));
    } catch (_) {
      if (current)
        setState(
          () => error = staged ? '新凭据已保留，尚未写入密码库，请重试保存' : '无法修改解锁凭据，请重试',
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
            const Text('确认后会安全保存，新凭据将在保存成功后用于当前密码库。旧备份仍使用旧凭据，请保留对应密钥文件。'),
            const SizedBox(height: 12),
            if (staged) const Text('新凭据已安全保留，尚未写入原文件。恢复这些修改时也需要使用新凭据。'),
            if (!staged) ...[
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
                                    () => error = credentialsErrorMessage(e),
                                  );
                              } catch (_) {
                                if (current)
                                  setState(() => error = '无法移除选择，请重试');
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
            ],
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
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
        child: Text(staged ? '关闭' : '取消'),
      ),
      FilledButton(
        key: const Key('apply-credentials'),
        onPressed: working ? null : apply,
        child: Text(
          working
              ? '正在保存…'
              : staged
              ? '重试保存'
              : '保存新凭据',
        ),
      ),
    ],
  );
}
