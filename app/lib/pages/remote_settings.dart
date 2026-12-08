import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';

const _dropboxRedirectUri = 'keelune://auth/dropbox';

class RemoteSettings extends StatefulWidget {
  const RemoteSettings({
    super.key,
    required this.host,
    required this.onBusyChanged,
  });

  final EffectHost host;
  final ValueChanged<bool> onBusyChanged;

  @override
  State<RemoteSettings> createState() => _RemoteSettingsState();
}

class _RemoteSettingsState extends State<RemoteSettings> {
  late AppSettingsView _settings;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  final _appKey = TextEditingController();
  final _appKeyFocus = FocusNode();
  bool _draftEnable = false;
  bool _saving = false;
  String? _appKeyError;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _settings = appSettings();
    _appKey.text = _settings.dropboxAppKey;
    _changes = widget.host.changes.listen((_) => _refresh());
    _lifecycle = AppLifecycleListener(onShow: _refresh, onResume: _refresh);
  }

  @override
  void dispose() {
    _appKey.dispose();
    _appKeyFocus.dispose();
    _changes.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  bool get _expanded => _settings.dropboxEnabled || _draftEnable;

  bool get _canToggleSwitch =>
      !_saving && (!_settings.dropboxEnabled || _settings.canDisableDropbox);

  String get _switchSubtitle =>
      _settings.dropboxEnabled && !_settings.canDisableDropbox
      ? '请先锁定当前 Dropbox 密码库后再关闭。'
      : '使用你自己的 Dropbox 应用完成在线授权与同步。';

  void _refresh() {
    if (!mounted) return;
    final next = appSettings();
    setState(() {
      _settings = next;
      if (next.dropboxEnabled) _draftEnable = false;
      if (!_draftEnable && !_appKeyFocus.hasFocus && !_saving) {
        _appKey.text = next.dropboxAppKey;
      }
    });
  }

  void _focusAppKey() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _appKeyFocus.canRequestFocus) {
        _appKeyFocus.requestFocus();
      }
    });
  }

  void _cancelDraft() {
    setState(() {
      _draftEnable = false;
      _appKeyError = null;
      _appKey.text = _settings.dropboxAppKey;
    });
  }

  void _onSwitchChanged(bool next) {
    if (next) {
      setState(() {
        _draftEnable = true;
        _appKeyError = null;
        _feedback = null;
        _appKey.text = _settings.dropboxAppKey;
      });
      _focusAppKey();
      return;
    }
    if (_draftEnable && !_settings.dropboxEnabled) {
      _cancelDraft();
      return;
    }
    if (_settings.dropboxEnabled) {
      unawaited(_saveDropbox(enabled: false));
    }
  }

  Future<void> _copyRedirect() async {
    await Clipboard.setData(const ClipboardData(text: _dropboxRedirectUri));
    if (!mounted) return;
    setState(() => _feedback = '已复制回调地址。');
  }

  Future<void> _saveDropbox({required bool enabled}) async {
    if (_saving) return;
    final trimmed = _appKey.text.trim();
    if (enabled && trimmed.isEmpty) {
      setState(() => _appKeyError = '请输入 App Key。');
      _focusAppKey();
      return;
    }
    setState(() {
      _saving = true;
      _appKeyError = null;
      _feedback = null;
    });
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged(true);
    try {
      final reply = setDropboxSupport(
        enabled: enabled,
        appKey: enabled ? trimmed : null,
      );
      await widget.host.run(reply);
      await widget.host.notifyChanged();
      if (!mounted) return;
      final next = appSettings();
      setState(() {
        _settings = next;
        _draftEnable = false;
        _appKey.text = next.dropboxAppKey;
        _feedback = enabled ? '已保存 Dropbox 设置。' : '已关闭 Dropbox 支持。';
      });
    } on DropboxSupportErrorView catch (error) {
      if (!mounted) return;
      switch (error) {
        case DropboxSupportErrorView.missingAppKey:
          setState(() => _appKeyError = '请输入 App Key。');
          _focusAppKey();
        case DropboxSupportErrorView.activeDropboxVault:
          final next = appSettings();
          setState(() {
            _settings = next;
            _feedback = '请先锁定当前 Dropbox 密码库后再关闭。';
          });
        case DropboxSupportErrorView.storage:
          setState(() => _feedback = '未能保存远端存储设置。');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
      onBusyChanged(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'Dropbox',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('settings-dropbox-switch'),
                fill: Colors.transparent,
                title: '开启 Dropbox 支持',
                subtitle: _switchSubtitle,
                value: _expanded,
                onChanged: _canToggleSwitch ? _onSwitchChanged : null,
              ),
              if (_expanded)
                Padding(
                  padding: ui.settingsRowPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: KSpace.md,
                    children: [
                      KField(
                        label: 'App Key',
                        fieldKey: const Key('settings-dropbox-app-key'),
                        controller: _appKey,
                        focusNode: _appKeyFocus,
                        hint: '输入 Dropbox 应用的 App Key',
                        error: _appKeyError,
                        enabled: !_saving,
                        onChanged: (_) {
                          if (_appKeyError != null) {
                            setState(() => _appKeyError = null);
                          }
                        },
                        onSubmitted: (_) => _saveDropbox(enabled: true),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: KSpace.labelField,
                        children: [
                          Text(
                            '回调地址',
                            style: ui.style(
                              ui.type.fieldLabel,
                              color: ui.colors.onSurfaceVariant,
                            ),
                          ),
                          KRemoteCopyBar(
                            key: const Key('settings-dropbox-redirect'),
                            copyKey: const Key(
                              'settings-dropbox-copy-redirect',
                            ),
                            value: _dropboxRedirectUri,
                            copyLabel: '复制回调地址',
                            helper: '请添加到 Dropbox 应用后台的 Redirect URIs。',
                            onCopy: _copyRedirect,
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: KSpace.sm,
                        runSpacing: KSpace.sm,
                        children: [
                          KButton(
                            _settings.dropboxEnabled ? '保存' : '保存并开启',
                            key: const Key('settings-dropbox-save'),
                            kind: KButtonKind.primary,
                            busy: _saving,
                            onPressed: _saving
                                ? null
                                : () => _saveDropbox(enabled: true),
                          ),
                          if (!_settings.dropboxEnabled)
                            KButton(
                              '取消',
                              key: const Key('settings-dropbox-cancel'),
                              kind: KButtonKind.neutral,
                              onPressed: _saving ? null : _cancelDraft,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (_feedback case final message?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: KSpace.md),
            child: Semantics(
              liveRegion: true,
              child: Text(
                message,
                style: ui.style(
                  ui.type.body,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
