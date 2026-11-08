import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'secure_input.dart';

class CredentialsSaveResult {
  const CredentialsSaveResult({
    required this.saved,
    required this.staged,
    this.error,
    this.canRetry = true,
  });
  final bool saved, staged;
  final bool canRetry;
  final String? error;
}

/// Presentation-only error mapping. Never display raw platform diagnostics.
String credentialsErrorMessage(
  PlatformException error, {
  bool staged = false,
}) => switch (error.code) {
  'core_10' || 'conflict' =>
    staged ? '密码库文件已改变，无法覆盖。请关闭后使用“另存为”保留修改。' : '密码库已改变，请关闭后重新打开主密码设置',
  'core_1' || 'master_password_required' => '请输入有效的新主密码',
  'core_7' => '当前密码库不支持修改主密码',
  'unsupported_credentials' => '当前版本仅支持使用主密码，不支持密钥文件或复合凭据',
  'authorization' => '请重新授权编辑后再修改主密码',
  'dirty' => '请先保存或处理尚未写入的修改，再更改主密码',
  'stale' ||
  'closed' ||
  'core_2' ||
  'core_3' ||
  'core_4' => '密码库已锁定或切换，请重新解锁后再试',
  'backup' =>
    staged
        ? '新主密码已保留，尚未写入密码库。无法创建备份，请检查备份位置、磁盘连接、空间与权限后重试保存'
        : '无法创建安全备份，主密码未更改。请检查备份位置、磁盘连接、空间与权限后重试',
  'credential_state_unavailable' => '无法读取当前密码库状态，请重新打开密码库后重试',
  'credential_unconfirmed' => '无法确认主密码修改结果，请关闭后重新打开密码库核对',
  'save_unconfirmed' =>
    staged ? '无法确认保存结果，请重试保存；不会再次更改主密码' : '无法确认主密码修改结果，请关闭后重新打开密码库核对',
  'core_13' || 'file_access' =>
    staged ? '新主密码已保留，尚未写入密码库。请检查空间与权限后重试保存' : '无法安全保留新主密码，请检查空间与权限后重试',
  'core_14' || 'core_15' => '保存结果需要检查，请关闭后重新打开密码库并按提示恢复',
  _ => staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '无法修改主密码，请重试',
};

class CredentialsDialog extends StatefulWidget {
  const CredentialsDialog({
    super.key,
    required this.password,
    required this.confirmation,
    required this.apply,
    this.allowCloseWhileStaged = true,
  });
  final TextEditingController password, confirmation;
  final bool allowCloseWhileStaged;
  final Future<CredentialsSaveResult> Function(String) apply;
  @override
  State<CredentialsDialog> createState() => _CredentialsDialogState();
}

class _CredentialsDialogState extends State<CredentialsDialog> {
  bool hidden = true, working = false, staged = false, retryBlocked = false;
  String? error;
  bool get current => mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  @override
  void dispose() {
    widget.password.clear();
    widget.confirmation.clear();
    super.dispose();
  }

  Future<void> apply() async {
    if (working || retryBlocked) return;
    // Existing product admission matches vault_kdbx::MAX_PASSWORD_BYTES;
    // the Rust credential adapter remains authoritative for this bound.
    if (!staged && utf8.encode(widget.password.text).length > 4096) {
      setState(() => error = '主密码过长，请缩短后重试');
      return;
    }
    if (!staged && widget.password.text.isEmpty) {
      setState(() => error = '请输入新的主密码');
      return;
    }
    if (!staged && widget.password.text != widget.confirmation.text) {
      setState(() => error = '两次输入的密码不一致');
      return;
    }
    setState(() {
      working = true;
      error = null;
    });
    try {
      final result = await widget.apply(widget.password.text);
      if (!current) return;
      if (result.staged || !result.canRetry) {
        widget.password.clear();
        widget.confirmation.clear();
      }
      if (result.saved) {
        Navigator.pop(context, true);
      } else {
        setState(() {
          staged = result.staged;
          retryBlocked = !result.canRetry;
          error =
              result.error ?? (staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
        });
      }
    } on PlatformException catch (failure) {
      if (current)
        setState(
          () => error = credentialsErrorMessage(failure, staged: staged),
        );
    } catch (_) {
      if (current)
        setState(
          () => error = staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '无法修改主密码，请重试',
        );
    } finally {
      if (current) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('修改主密码'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('确认后会安全保存，新主密码将在保存成功后用于当前密码库。旧备份仍使用旧主密码。'),
            const SizedBox(height: 16),
            if (staged)
              const Text('新主密码已安全保留，尚未写入原文件。恢复这些修改时也需要使用新主密码。')
            else ...[
              Semantics(
                label: '新的主密码',
                child: protectedTextField(
                  KTextInput(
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
                    enabled: !working && !retryBlocked,
                    obscureText: hidden,
                    autofocus: true,
                    decoration: const InputDecoration(
                      label: ExcludeSemantics(child: Text('新的主密码')),
                      suffixIcon: SizedBox(width: 48),
                    ),
                  ),
                  visibilityControl: KIconButton(
                    tooltip: hidden ? '显示主密码' : '隐藏主密码',
                    onPressed: working || retryBlocked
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
                  KTextInput(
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
                    enabled: !working && !retryBlocked,
                    obscureText: true,
                    decoration: const InputDecoration(
                      label: ExcludeSemantics(child: Text('再次输入新的主密码')),
                    ),
                  ),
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
      KTextAction(
        onPressed: working || (staged && !retryBlocked && !widget.allowCloseWhileStaged)
            ? null
            : () => Navigator.pop(context, false),
        child: Text(staged || retryBlocked ? '关闭' : '取消'),
      ),
      KPrimaryAction(
        key: const Key('apply-credentials'),
        onPressed: working || retryBlocked ? null : apply,
        child: Text(
          working
              ? '正在保存…'
              : staged
              ? '重试保存'
              : '保存新主密码',
        ),
      ),
    ],
  );
}
