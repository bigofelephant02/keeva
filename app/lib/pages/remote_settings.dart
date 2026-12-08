import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/remote.dart' show ConnectionKindView;
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

const _dropboxRedirectUri = 'keelune://auth/dropbox';

/// 自定义 Dropbox App Key 覆盖对话框（桌面）或底部面板（手机）。
/// 若保存成功或恢复默认后 Dropbox 可用，返回 `true`。
Future<bool> showDropboxAppKeyDialog(
  BuildContext context, {
  required EffectHost host,
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  final saved = await Navigator.of(context).push(
    confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => DropboxAppKeyDialog(host: host, onClose: close),
    ),
  );
  if (previousFocus?.context != null) previousFocus!.requestFocus();
  return saved ?? false;
}

class DropboxAppKeyDialog extends StatefulWidget {
  const DropboxAppKeyDialog({
    super.key,
    required this.host,
    required this.onClose,
  });

  final EffectHost host;
  final ValueChanged<bool> onClose;

  @override
  State<DropboxAppKeyDialog> createState() => _DropboxAppKeyDialogState();
}

class _DropboxAppKeyDialogState extends State<DropboxAppKeyDialog> {
  late AppSettingsView _settings;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  final _appKey = TextEditingController();
  final _appKeyFocus = FocusNode();
  bool _saving = false;
  String? _appKeyError;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _settings = appSettings();
    _appKey.text = _settings.customDropboxAppKey;
    _changes = widget.host.changes.listen((_) => _refresh());
    _lifecycle = AppLifecycleListener(onShow: _refresh, onResume: _refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _settings.canChangeDropboxAppKey &&
          _appKeyFocus.canRequestFocus) {
        _appKeyFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _appKey.dispose();
    _appKeyFocus.dispose();
    _changes.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final next = appSettings();
    setState(() {
      _settings = next;
    });
  }

  Future<void> _copyRedirect() async {
    await Clipboard.setData(const ClipboardData(text: _dropboxRedirectUri));
    if (!mounted) return;
    setState(() => _feedback = '已复制回调地址。');
  }

  Future<void> _save({required bool resetToDefault}) async {
    if (_saving || !_settings.canChangeDropboxAppKey) return;
    final trimmed = _appKey.text.trim();
    if (!resetToDefault && trimmed.isEmpty) {
      setState(() => _appKeyError = '请输入自定义 App Key。');
      _appKeyFocus.requestFocus();
      return;
    }
    setState(() {
      _saving = true;
      _appKeyError = null;
      _feedback = null;
    });
    try {
      final reply = setCustomDropboxAppKey(
        appKey: resetToDefault ? null : trimmed,
      );
      await widget.host.run(reply);
      await widget.host.notifyChanged();
      if (!mounted) return;
      final next = appSettings();
      widget.onClose(next.dropboxEnabled);
    } on DropboxSupportErrorView catch (error) {
      if (!mounted) return;
      switch (error) {
        case DropboxSupportErrorView.invalidAppKey:
          setState(() => _appKeyError = 'App Key 格式无效，请检查后重试。');
          _appKeyFocus.requestFocus();
        case DropboxSupportErrorView.activeDropboxVault:
          final next = appSettings();
          setState(() {
            _settings = next;
            _feedback = '请先锁定当前 Dropbox 密码库后再修改 App Key。';
          });
        case DropboxSupportErrorView.storage:
          setState(() => _feedback = '未能保存 Dropbox App Key 设置。');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _statusSummary() {
    if (_settings.customDropboxAppKey.isNotEmpty) {
      return '当前使用自定义 App Key';
    }
    if (_settings.hasBuiltinDropboxAppKey) {
      return '当前使用内置默认 App Key';
    }
    return '未配置内置 App Key，请输入自定义 App Key 以使用 Dropbox。';
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final canEdit = !_saving && _settings.canChangeDropboxAppKey;
    final hasCustom = _settings.customDropboxAppKey.isNotEmpty;
    return KDialogShell(
      key: const Key('dropbox-app-key-dialog'),
      title: 'Dropbox App Key',
      compact: compact,
      maxWidth: KLayout.dialogMax,
      leading: const KRemoteMark.provider(ConnectionKindView.dropbox),
      closeKey: const Key('dropbox-app-key-close'),
      closeLabel: '关闭 Dropbox App Key 设置',
      onClose: _saving ? null : () => widget.onClose(false),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: KSpace.sm,
        children: [
          if (hasCustom)
            KButton(
              '恢复默认',
              key: const Key('dropbox-app-key-reset'),
              kind: KButtonKind.neutral,
              capsule: true,
              onPressed: canEdit ? () => _save(resetToDefault: true) : null,
            ),
          KButton(
            '保存',
            key: const Key('dropbox-app-key-save'),
            kind: KButtonKind.primary,
            capsule: true,
            busy: _saving,
            onPressed: canEdit ? () => _save(resetToDefault: false) : null,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.fieldGap,
        children: [
          Text(
            _statusSummary(),
            key: const Key('dropbox-app-key-status'),
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
          if (!_settings.canChangeDropboxAppKey)
            const KRemoteStatus(
              key: Key('dropbox-app-key-locked-notice'),
              message: '请先锁定当前 Dropbox 密码库后再修改 App Key。',
              error: false,
            ),
          KField(
            label: '自定义 App Key',
            fieldKey: const Key('dropbox-app-key-input'),
            controller: _appKey,
            focusNode: _appKeyFocus,
            error: _appKeyError,
            enabled: canEdit,
            reserveValidationSpace: false,
            onChanged: (_) {
              if (_appKeyError != null) {
                setState(() => _appKeyError = null);
              }
            },
            onSubmitted: (_) => _save(resetToDefault: false),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.labelField,
            children: [
              Text(
                'Redirect URI',
                style: ui.style(
                  ui.type.fieldLabel,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
              KRemoteCopyBar(
                key: const Key('dropbox-redirect'),
                copyKey: const Key('dropbox-copy-redirect'),
                value: _dropboxRedirectUri,
                copyLabel: '复制 Redirect URI',
                onCopy: _copyRedirect,
              ),
            ],
          ),
          if (_feedback case final message?)
            KRemoteStatus(
              key: const Key('dropbox-app-key-feedback'),
              message: message,
              error: false,
            ),
        ],
      ),
    );
  }
}
