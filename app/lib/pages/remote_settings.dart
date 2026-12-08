import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_sources.dart' show showWebdavConnectionDialog;

const _dropboxRedirectUri = 'keelune://auth/dropbox';

enum _RemoteSettingsAction {
  addWebdav,
  connectDropbox,
  reauthorizeDropbox,
  reauthorizeWebdav,
  delete,
}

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
  late List<ConnectionSummaryView> _connections;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  final _appKey = TextEditingController();
  final _appKeyFocus = FocusNode();
  bool _draftEnable = false;
  bool _editingAppKey = false;
  bool _saving = false;
  _RemoteSettingsAction? _activeAction;
  String? _activeConnectionId;
  String? _appKeyError;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _settings = appSettings();
    _connections = listConnections();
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

  bool get _showEditor => _draftEnable || _editingAppKey;

  bool get _connBusy => _activeAction != null;

  bool get _busy => _saving || _connBusy;

  bool get _canToggleSwitch =>
      !_busy && (!_settings.dropboxEnabled || _settings.canDisableDropbox);

  String? get _switchSubtitle =>
      _settings.dropboxEnabled && !_settings.canDisableDropbox
      ? '请先锁定当前 Dropbox 密码库'
      : null;

  void _refresh() {
    if (!mounted) return;
    final next = appSettings();
    final connections = listConnections();
    setState(() {
      if (_settings.dropboxEnabled && !next.dropboxEnabled) {
        _draftEnable = false;
        _editingAppKey = false;
        _appKeyError = null;
        _feedback = null;
      }
      _settings = next;
      _connections = connections;
      if (!_showEditor && !_saving) {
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

  void _editAppKey() {
    if (_busy) return;
    setState(() {
      _editingAppKey = true;
      _appKeyError = null;
      _feedback = null;
      _appKey.text = _settings.dropboxAppKey;
    });
    _focusAppKey();
  }

  void _cancelDraft() {
    if (_busy) return;
    setState(() {
      _draftEnable = false;
      _editingAppKey = false;
      _appKeyError = null;
      _feedback = null;
      _appKey.text = _settings.dropboxAppKey;
    });
  }

  void _onSwitchChanged(bool next) {
    if (!_canToggleSwitch) return;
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
    if (_busy) return;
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
        _connections = listConnections();
        _draftEnable = false;
        _editingAppKey = false;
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

  Future<void> _runConnection(
    Future<void> Function() action, {
    required _RemoteSettingsAction kind,
    String? connectionId,
    bool notify = true,
  }) async {
    if (_connBusy || _saving) return;
    setState(() {
      _activeAction = kind;
      _activeConnectionId = connectionId;
      _feedback = null;
    });
    widget.onBusyChanged(true);
    try {
      await action();
    } on RemoteErrorView catch (error) {
      if (mounted) setState(() => _feedback = remoteErrorText(error));
    } finally {
      if (mounted) {
        setState(() {
          _activeAction = null;
          _activeConnectionId = null;
          _settings = appSettings();
          _connections = listConnections();
        });
      }
      widget.onBusyChanged(false);
    }
    if (notify) await widget.host.notifyChanged();
  }

  /// Returns true when a provider browser flow changed the connection list.
  Future<bool> _runDropboxAuth(Future<ReplyView> reply) async {
    final events = await widget.host.run(reply);
    final failure = events
        .whereType<EventView_ConnectionFailed>()
        .firstOrNull
        ?.error;
    if (failure != null) {
      if (mounted) setState(() => _feedback = remoteErrorText(failure));
      return false;
    }
    return events.any((event) => event is EventView_ConnectionsChanged);
  }

  Future<void> _addWebdav() async {
    var changed = false;
    await _runConnection(
      () async {
        changed = await showWebdavConnectionDialog(context, host: widget.host);
      },
      kind: _RemoteSettingsAction.addWebdav,
      notify: false,
    );
    if (changed) await widget.host.notifyChanged();
  }

  Future<void> _connectDropbox() async {
    var changed = false;
    await _runConnection(
      () async {
        changed = await _runDropboxAuth(beginDropboxAuth());
      },
      kind: _RemoteSettingsAction.connectDropbox,
      notify: false,
    );
    if (changed) await widget.host.notifyChanged();
  }

  Future<void> _reauthorize(ConnectionSummaryView connection) async {
    var changed = false;
    await _runConnection(
      () async {
        switch (connection.kind) {
          case ConnectionKindView.webDav:
            changed = await showWebdavConnectionDialog(
              context,
              host: widget.host,
              reauthorizeConnection: connection,
            );
          case ConnectionKindView.dropbox:
            changed = await _runDropboxAuth(
              reauthorizeDropboxConnection(connectionId: connection.id),
            );
        }
      },
      kind: connection.kind == ConnectionKindView.dropbox
          ? _RemoteSettingsAction.reauthorizeDropbox
          : _RemoteSettingsAction.reauthorizeWebdav,
      connectionId: connection.id,
      notify: false,
    );
    if (changed) await widget.host.notifyChanged();
  }

  Future<void> _delete(ConnectionSummaryView connection) async {
    if (_connBusy || _saving) return;
    setState(() {
      _activeAction = _RemoteSettingsAction.delete;
      _activeConnectionId = connection.id;
    });
    widget.onBusyChanged(true);
    var deleted = false;
    var busy = false;
    RemoteErrorView? error;
    try {
      deleted =
          await Navigator.of(context).push(
            confirmationRoute<bool>(
              context,
              cancelled: false,
              builder: (close) => StatefulBuilder(
                builder: (context, update) => KConfirmation(
                  key: const Key('settings-delete-connection'),
                  title: '删除连接？',
                  subject: connection.displayName,
                  detail: '只删除本机连接和缓存。远端密码库不受影响。',
                  error: error == null ? null : remoteErrorText(error!),
                  cancel: '取消',
                  action: busy ? '正在删除…' : '删除连接',
                  danger: true,
                  cancelKey: const Key('settings-delete-cancel'),
                  actionKey: const Key('settings-delete-confirm'),
                  onCancel: () => close(false),
                  onAction: busy || error == RemoteErrorView.busy
                      ? null
                      : () async {
                          update(() => busy = true);
                          final List<EventView> events;
                          try {
                            events = await widget.host.run(
                              deleteConnection(connectionId: connection.id),
                            );
                          } on RemoteErrorView catch (failure) {
                            if (context.mounted) {
                              update(() {
                                error = failure;
                                busy = false;
                              });
                            }
                            return;
                          }
                          if (!context.mounted) return;
                          error = events
                              .whereType<EventView_ConnectionFailed>()
                              .firstOrNull
                              ?.error;
                          if (error != null) {
                            update(() => busy = false);
                            return;
                          }
                          if (events.any(
                            (event) => event is EventView_ConnectionsChanged,
                          )) {
                            close(true);
                            _refresh();
                          } else {
                            update(() => busy = false);
                          }
                        },
                ),
              ),
            ),
          ) ??
          false;
    } finally {
      if (mounted) {
        setState(() {
          _activeAction = null;
          _activeConnectionId = null;
          _settings = appSettings();
          _connections = listConnections();
        });
      }
      widget.onBusyChanged(false);
    }
    if (deleted) await widget.host.notifyChanged();
  }

  Widget _connectionRow(KUi ui, ConnectionSummaryView connection) {
    return Padding(
      key: Key('settings-connection-${connection.id}'),
      padding: ui.settingsRowPadding,
      child: Row(
        spacing: KSpace.md,
        children: [
          KRemoteMark.provider(connection.kind),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  connection.displayName,
                  style: ui.style(ui.settingsRowTitle),
                ),
                if (hasDistinctRemoteDisplayName(
                  connection.kind,
                  connection.displayName,
                ))
                  Text(
                    sourceKindLabel(connectionSourceKind(connection.kind)),
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (_activeAction == _RemoteSettingsAction.reauthorizeDropbox &&
              _activeConnectionId == connection.id)
            SizedBox.square(
              key: Key('settings-connection-loading-${connection.id}'),
              dimension: ui.metrics.target,
              child: const Center(child: KSpinner()),
            )
          else
            KMenuAnchor(
              alignEnd: true,
              outerWidth: KPopover.contextWidth,
              menuChildren: [
                KMenuRow(
                  key: Key('settings-connection-reauth-${connection.id}'),
                  leading: const GlyphIcon(Glyph.globe),
                  label: '重新授权',
                  onPressed: _connBusy || _saving
                      ? null
                      : () => unawaited(_reauthorize(connection)),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: KSpace.xs),
                  child: Divider(height: KStroke.border),
                ),
                KMenuRow(
                  key: Key('settings-connection-delete-${connection.id}'),
                  destructive: true,
                  leading: const GlyphIcon(Glyph.trash),
                  label: '删除连接',
                  onPressed: _connBusy || _saving
                      ? null
                      : () => unawaited(_delete(connection)),
                ),
              ],
              builder: (context, controller) => KIconAction(
                key: Key('settings-connection-more-${connection.id}'),
                label: '更多操作 · ${connection.displayName}',
                glyph: Glyph.more,
                onPressed: _connBusy || _saving
                    ? null
                    : () => controller.isOpen
                          ? controller.close()
                          : controller.open(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _connectionsSection(KUi ui) {
    final disabled = _saving || _connBusy;
    final dropboxBusy =
        _activeAction == _RemoteSettingsAction.connectDropbox ||
        _activeAction == _RemoteSettingsAction.reauthorizeDropbox;
    return SettingsSection(
      title: '已连接',
      child: SettingsRows(
        children: [
          for (final connection in _connections) _connectionRow(ui, connection),
          Padding(
            padding: ui.settingsRowPadding.copyWith(
              top: KSpace.sm,
              bottom: KSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: KSpace.sm,
              children: [
                Wrap(
                  spacing: KSpace.sm,
                  runSpacing: KSpace.sm,
                  children: [
                    KButton(
                      '添加 WebDAV',
                      key: const Key('settings-add-webdav'),
                      kind: KButtonKind.tonal,
                      glyph: Glyph.plus,
                      onPressed: disabled
                          ? null
                          : () => unawaited(_addWebdav()),
                    ),
                    if (_settings.dropboxEnabled)
                      KButton(
                        '连接 Dropbox',
                        key: const Key('settings-add-dropbox'),
                        kind: KButtonKind.tonal,
                        glyph: Glyph.providerDropbox,
                        busy:
                            _activeAction ==
                            _RemoteSettingsAction.connectDropbox,
                        onPressed: disabled
                            ? null
                            : () => unawaited(_connectDropbox()),
                      ),
                  ],
                ),
                if (dropboxBusy)
                  KRemoteStatus(
                    key: const Key('settings-remote-loading'),
                    message:
                        _activeAction ==
                            _RemoteSettingsAction.reauthorizeDropbox
                        ? '正在重新授权 Dropbox…'
                        : '正在连接 Dropbox…',
                    error: false,
                    loading: true,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _appKeySummary(KUi ui) {
    final appKey = _settings.dropboxAppKey;
    final summary = appKey.length > 10
        ? '${appKey.substring(0, 4)}…${appKey.substring(appKey.length - 4)}'
        : appKey;
    return Padding(
      key: const Key('settings-dropbox-summary'),
      padding: ui.settingsRowPadding,
      child: Row(
        spacing: KSpace.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('App Key', style: ui.style(ui.settingsRowTitle)),
                Text(
                  summary,
                  style: ui
                      .monospace(ui.type.caption)
                      .copyWith(color: ui.colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          KButton(
            '修改',
            key: const Key('settings-dropbox-edit'),
            kind: KButtonKind.quiet,
            onPressed: _busy ? null : _editAppKey,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _connectionsSection(ui),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: 'Dropbox',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('settings-dropbox-switch'),
                fill: Colors.transparent,
                title: '开启 Dropbox 支持',
                subtitle: _switchSubtitle,
                value: _settings.dropboxEnabled || _draftEnable,
                onChanged: _canToggleSwitch ? _onSwitchChanged : null,
              ),
              if (_settings.dropboxEnabled && !_showEditor) _appKeySummary(ui),
              if (_showEditor)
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
                        hint: 'App Key',
                        error: _appKeyError,
                        enabled: !_busy,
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
                            'Redirect URI',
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
                            copyLabel: '复制 Redirect URI',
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
                            onPressed: _busy
                                ? null
                                : () => _saveDropbox(enabled: true),
                          ),
                          KButton(
                            '取消',
                            key: const Key('settings-dropbox-cancel'),
                            kind: KButtonKind.neutral,
                            onPressed: _busy ? null : _cancelDraft,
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
