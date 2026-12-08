import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart' show UnavailableReasonView;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';

/// One adaptive task route serves connection management and remote browsing.
Future<void> showRemoteSources(
  BuildContext context, {
  required EffectHost host,
  String? reauthorizeConnectionId,
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  await Navigator.of(context).push(
    confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => RemoteSourcesPanel(
        host: host,
        reauthorizeConnectionId: reauthorizeConnectionId,
        onClose: () => close(false),
      ),
    ),
  );
  if (previousFocus?.context != null) previousFocus!.requestFocus();
}

enum _RemotePage { connections, webdav, browser }

class RemoteSourcesPanel extends StatefulWidget {
  const RemoteSourcesPanel({
    super.key,
    required this.host,
    required this.onClose,
    this.reauthorizeConnectionId,
  });
  final EffectHost host;
  final VoidCallback onClose;
  final String? reauthorizeConnectionId;

  @override
  State<RemoteSourcesPanel> createState() => _RemoteSourcesPanelState();
}

class _RemoteSourcesPanelState extends State<RemoteSourcesPanel> {
  final _nameFocus = FocusNode();
  final _usernameFocus = FocusNode();
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _deleteFocus = <String, FocusNode>{};
  List<ConnectionSummaryView> _connections = [];
  ConnectionSummaryView? _connection;
  RemoteBrowseView? _browse;
  _RemotePage _page = _RemotePage.connections;
  RemoteErrorView? _error;
  bool _busy = false;
  bool _reauthorizing = false;
  bool _reauthorizingBrowser = false;
  String? _reauthorizeId;

  @override
  void initState() {
    super.initState();
    _connections = listConnections();
    final id = widget.reauthorizeConnectionId;
    if (id != null) {
      _connection = _connections
          .where((connection) => connection.id == id)
          .firstOrNull;
      _reauthorizing = true;
      _reauthorizeId = id;
      _page = _RemotePage.webdav;
      _focusForm();
    }
  }

  void _focusForm() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      (_reauthorizing ? _usernameFocus : _nameFocus).requestFocus();
    });
  }

  void _clearCredentials() {
    _username.clear();
    _password.clear();
  }

  void _back() {
    _clearCredentials();
    setState(() {
      _reauthorizing = false;
      _reauthorizingBrowser = false;
      _reauthorizeId = null;
      _error = null;
      _page = _RemotePage.connections;
    });
  }

  Future<List<EventView>> _run(
    Future<List<EventView>> Function() command,
  ) async {
    if (_busy) return [];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final events = await command();
      if (!mounted) return events;
      setState(() {
        for (final event in events) {
          switch (event) {
            case EventView_ConnectionsChanged():
              _connections = listConnections();
            case EventView_ConnectionFailed(:final error) ||
                EventView_RemoteBrowseFailed(:final error):
              _error = error;
            case EventView_RemoteBrowseChanged():
              _browse = remoteBrowse();
              final id = _browse?.connectionId;
              _connection =
                  _connections
                      .where((connection) => connection.id == id)
                      .firstOrNull ??
                  _connection;
              _page = _RemotePage.browser;
            case EventView_DropboxAuthCancelled():
              break;
            default:
              break;
          }
        }
      });
      _showTransientError();
      return events;
    } on RemoteErrorView catch (error) {
      if (mounted) {
        setState(() => _error = error);
        _showTransientError();
      }
      return [];
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _persistentBrowserError =>
      _error == RemoteErrorView.authExpired ||
      _error == RemoteErrorView.networkUnavailable;

  void _showTransientError() {
    if (mounted &&
        _page == _RemotePage.browser &&
        _error != null &&
        !_persistentBrowserError) {
      showToast(context, remoteErrorText(_error!), tone: KToastTone.error);
    }
  }

  Future<void> _folder(ConnectionSummaryView connection, String path) async {
    setState(() {
      if (_connection?.id != connection.id) _browse = null;
      _connection = connection;
      _page = _RemotePage.browser;
    });
    await _run(
      () => widget.host.run(
        browseRemoteFolder(connectionId: connection.id, folderPath: path),
      ),
    );
  }

  Future<void> _open(RemoteEntryView entry) async {
    final connection = _connection;
    if (connection == null) return;
    await _run(
      () => widget.host.openRemoteVaultAt(
        connectionId: connection.id,
        path: entry.path,
        fileId: entry.fileId,
      ),
    );
    if (!mounted || _error != null) return;
    final access = accessView();
    if (access.phase == AccessPhase.locked &&
        access.target != null &&
        access.target?.unavailableReason == null &&
        access.target?.sourceKind != VaultSourceKindView.local &&
        access.target?.connectionId == connection.id &&
        access.issue?.kind != AccessIssueKind.open) {
      widget.onClose();
    } else if (access.issue case final issue?) {
      final text = accessToastText(
        issue,
        biometricName(access.biometric),
        unavailableReason: access.target?.unavailableReason,
      );
      if (text != null) showToast(context, text, tone: KToastTone.error);
    }
  }

  Future<void> _submitWebdav() async {
    final id = _reauthorizeId;
    final before = _connections.map((connection) => connection.id).toSet();
    final events = await _run(
      () => widget.host.run(
        _reauthorizing
            ? updateWebdavCredentials(
                connectionId: id!,
                username: _username.text,
                password: _password.text,
              )
            : addWebdavConnection(
                displayName: _name.text,
                baseUrl: _url.text,
                username: _username.text,
                password: _password.text,
              ),
      ),
    );
    if (!mounted) return;
    if (events.any(
      (event) =>
          event is EventView_ConnectionsChanged ||
          event is EventView_RemoteBrowseChanged,
    )) {
      _clearCredentials();
      if (_error != null) return;
      if (_reauthorizing) {
        final access = accessView();
        if (_reauthorizingBrowser && access.target?.connectionId != id) {
          _reauthorizing = false;
          final connection = _connection;
          if (connection != null) {
            await _folder(connection, _browse?.folderPath ?? '/');
          }
        } else if (access.target?.unavailableReason == null) {
          widget.onClose();
        } else {
          setState(
            () => _error = switch (access.target?.unavailableReason) {
              UnavailableReasonView.authExpired => RemoteErrorView.authExpired,
              UnavailableReasonView.networkUnavailable =>
                RemoteErrorView.networkUnavailable,
              _ => RemoteErrorView.invalidResponse,
            },
          );
        }
      } else if (!events.any(
        (event) => event is EventView_RemoteBrowseChanged,
      )) {
        final added = _connections
            .where((connection) => !before.contains(connection.id))
            .firstOrNull;
        if (added != null) await _folder(added, '/');
      }
    }
  }

  Future<void> _dropbox() async {
    final before = _connections.map((connection) => connection.id).toSet();
    final events = await _run(() => widget.host.run(beginDropboxAuth()));
    if (!mounted ||
        _error != null ||
        events.any((event) => event is EventView_DropboxAuthCancelled)) {
      return;
    }
    if (events.any((event) => event is EventView_ConnectionsChanged) &&
        !events.any((event) => event is EventView_RemoteBrowseChanged)) {
      final added = _connections
          .where((connection) => !before.contains(connection.id))
          .firstOrNull;
      if (added != null) await _folder(added, '/');
    }
  }

  Future<void> _reauthorizeBrowser() async {
    final connection = _connection;
    if (connection == null) return;
    if (connection.kind == ConnectionKindView.webDav) {
      _clearCredentials();
      setState(() {
        _reauthorizing = true;
        _reauthorizingBrowser = true;
        _reauthorizeId = connection.id;
        _error = null;
        _page = _RemotePage.webdav;
      });
      _focusForm();
    } else {
      final events = await _run(
        () => widget.host.run(
          reauthorizeDropboxConnection(connectionId: connection.id),
        ),
      );
      if (!mounted ||
          _error != null ||
          events.any((event) => event is EventView_DropboxAuthCancelled)) {
        return;
      }
      if (events.any((event) => event is EventView_ConnectionsChanged)) {
        await _folder(connection, _browse?.folderPath ?? '/');
      }
    }
  }

  Future<void> _delete(ConnectionSummaryView connection) async {
    var busy = false;
    RemoteErrorView? error;
    await Navigator.of(context).push(
      confirmationRoute<bool>(
        context,
        cancelled: false,
        builder: (close) => StatefulBuilder(
          builder: (context, update) => KConfirmation(
            key: const Key('remote-delete'),
            title: '删除此连接？',
            subject: connection.displayName,
            detail: '只删除本机连接和缓存。远端密码库不受影响。',
            error: error == null ? null : remoteErrorText(error!),
            cancel: '取消',
            action: busy ? '正在删除…' : '删除连接',
            danger: true,
            cancelKey: const Key('delete-connection-cancel'),
            actionKey: const Key('delete-connection-confirm'),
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
                      if (mounted) {
                        setState(() => _connections = listConnections());
                      }
                    } else {
                      update(() => busy = false);
                    }
                  },
          ),
        ),
      ),
    );
    if (mounted) _deleteFocus[connection.id]?.requestFocus();
  }

  Widget _connectionsBody(KUi ui) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_connections.isEmpty)
        const KRemoteStatus(message: '暂无远端连接', error: false),
      for (final connection in _connections)
        Row(
          spacing: KSpace.sm,
          children: [
            Expanded(
              child: KListAction(
                key: Key('connection-${connection.id}'),
                label: connection.displayName,
                onPressed: () {
                  if (!_busy) _folder(connection, '/');
                },
                child: Padding(
                  padding: const EdgeInsets.all(KSpace.sm),
                  child: Row(
                    spacing: KSpace.sm,
                    children: [
                      Expanded(
                        child: Text(
                          connection.displayName,
                          style: ui.style(ui.type.control),
                        ),
                      ),
                      KSourceBadge(kind: connectionSourceKind(connection.kind)),
                    ],
                  ),
                ),
              ),
            ),
            KIconAction(
              key: Key('delete-${connection.id}'),
              label: '删除${connection.displayName}',
              glyph: Glyph.trash,
              focusNode: _deleteFocus.putIfAbsent(connection.id, FocusNode.new),
              onPressed: _busy ? null : () => _delete(connection),
            ),
          ],
        ),
      if (_error != null) ...[
        const SizedBox(height: KSpace.md),
        KRemoteStatus(message: remoteErrorText(_error!)),
      ],
    ],
  );

  Future<void> _recoverAccess(AccessAction action) async {
    await _run(
      () => widget.host.submitAccessIntent(
        AccessIntent(kind: action.kind, id: action.id),
      ),
    );
    if (!mounted) return;
    final access = accessView();
    final reason = access.target?.unavailableReason;
    if (access.phase == AccessPhase.locked &&
        access.target != null &&
        reason == null) {
      widget.onClose();
    } else if (reason != null) {
      setState(
        () => _error = reason == UnavailableReasonView.authExpired
            ? RemoteErrorView.authExpired
            : RemoteErrorView.networkUnavailable,
      );
    }
  }

  Widget _networkRecovery(AccessView access) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      KRemoteStatus(
        message: remoteErrorText(RemoteErrorView.networkUnavailable),
      ),
      const SizedBox(height: KSpace.md),
      for (final action in access.actions)
        if (action.id == access.target?.id &&
            (action.kind == AccessIntentKind.retry ||
                action.kind == AccessIntentKind.openOfflineCache &&
                    action.enabled)) ...[
          KButton(
            action.kind == AccessIntentKind.retry ? '重试' : '以只读离线缓存打开',
            key: Key(
              action.kind == AccessIntentKind.retry ? 'retry' : 'offline-cache',
            ),
            kind: action.kind == AccessIntentKind.retry
                ? KButtonKind.primary
                : KButtonKind.tonal,
            layout: KButtonLayout.form,
            busy: _busy,
            onPressed: !_busy && action.enabled
                ? () => _recoverAccess(action)
                : null,
          ),
          const SizedBox(height: KSpace.md),
        ],
      KButton(
        '取消',
        key: const Key('webdav-cancel'),
        kind: KButtonKind.neutral,
        layout: KButtonLayout.form,
        onPressed: _busy ? null : widget.onClose,
      ),
    ],
  );

  Widget _form(KUi ui) {
    final access = accessView();
    final target = access.target;
    if (_reauthorizing &&
        _error == RemoteErrorView.networkUnavailable &&
        target?.connectionId == _reauthorizeId) {
      return _networkRecovery(access);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_reauthorizing) ...[
          Text(
            _connection?.displayName ?? 'WebDAV',
            style: ui.style(ui.type.control),
          ),
          const SizedBox(height: KSpace.md),
        ],
        if (!_reauthorizing) ...[
          KField(
            label: '连接名称',
            fieldKey: const Key('webdav-name'),
            focusNode: _nameFocus,
            controller: _name,
            error: _error == RemoteErrorView.invalidConnection
                ? '请检查连接名称。'
                : null,
            enabled: !_busy,
            autofocus: true,
          ),
          const SizedBox(height: KSpace.md),
          KField(
            label: 'HTTPS 地址',
            fieldKey: const Key('webdav-url'),
            controller: _url,
            enabled: !_busy,
            error:
                _error == RemoteErrorView.invalidUrl ||
                    _error == RemoteErrorView.insecureTransport
                ? remoteErrorText(_error!)
                : null,
          ),
          const SizedBox(height: KSpace.md),
        ],
        KField(
          label: '账号',
          fieldKey: const Key('webdav-username'),
          focusNode: _usernameFocus,
          controller: _username,
          enabled: !_busy,
          autofocus: _reauthorizing,
          error: _error == RemoteErrorView.authExpired
              ? '请检查账号和密码。'
              : _reauthorizing && _error == RemoteErrorView.invalidConnection
              ? remoteErrorText(_error!)
              : null,
        ),
        const SizedBox(height: KSpace.md),
        KField(
          label: '密码',
          fieldKey: const Key('webdav-password'),
          controller: _password,
          enabled: !_busy,
          sensitive: true,
          obscure: true,
          error: _error == RemoteErrorView.authExpired
              ? '请检查账号和密码。'
              : _reauthorizing && _error == RemoteErrorView.invalidConnection
              ? remoteErrorText(_error!)
              : null,
        ),
        if (_error != null) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(message: remoteErrorText(_error!)),
        ],
        const SizedBox(height: KSpace.lg),
        KButton(
          _reauthorizing ? '重新授权' : '连接并浏览',
          key: const Key('webdav-submit'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          busy: _busy,
          onPressed: _busy ? null : _submitWebdav,
        ),
        const SizedBox(height: KSpace.md),
        KButton(
          '取消',
          key: const Key('webdav-cancel'),
          kind: KButtonKind.neutral,
          layout: KButtonLayout.form,
          onPressed: _busy
              ? null
              : _reauthorizing
              ? () {
                  if (_reauthorizingBrowser) {
                    _clearCredentials();
                    setState(() {
                      _page = _RemotePage.browser;
                      _reauthorizing = false;
                      _reauthorizingBrowser = false;
                    });
                  } else {
                    widget.onClose();
                  }
                }
              : _back,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return KDialogShell(
      key: Key(
        _page == _RemotePage.browser ? 'remote-browser' : 'remote-manager',
      ),
      title: switch (_page) {
        _RemotePage.connections => '远端连接',
        _RemotePage.webdav => _reauthorizing ? '重新授权 WebDAV' : '添加 WebDAV',
        _RemotePage.browser => '选择密码库',
      },
      compact: compact,
      maxWidth: KLayout.dialogMax,
      onClose: widget.onClose,
      closeKey: const Key('remote-close'),
      closeLabel: '关闭远端连接',
      focusClose: _page == _RemotePage.connections,
      leading: _page == _RemotePage.connections || _reauthorizing
          ? null
          : KIconAction(
              key: const Key('remote-back'),
              label: '返回远端连接',
              glyph: Glyph.back,
              onPressed: _busy ? null : _back,
            ),
      footer: _page != _RemotePage.connections
          ? null
          : Wrap(
              spacing: KSpace.sm,
              runSpacing: KSpace.sm,
              children: [
                KButton(
                  '添加 WebDAV',
                  key: const Key('add-webdav'),
                  kind: KButtonKind.tonal,
                  glyph: Glyph.plus,
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _error = null;
                          _page = _RemotePage.webdav;
                          _focusForm();
                        }),
                ),
                KButton(
                  '连接 Dropbox',
                  key: const Key('add-dropbox'),
                  kind: KButtonKind.tonal,
                  busy: _busy,
                  onPressed: _busy ? null : _dropbox,
                ),
              ],
            ),
      child: switch (_page) {
        _RemotePage.connections => _connectionsBody(ui),
        _RemotePage.webdav => _form(ui),
        _RemotePage.browser =>
          _connection == null
              ? const KRemoteStatus(message: '连接不存在。')
              : KRemoteBrowser(
                  connection: _connection!,
                  view: _browse?.connectionId == _connection!.id
                      ? _browse
                      : null,
                  loading: _busy,
                  error: _persistentBrowserError
                      ? remoteErrorText(_error!)
                      : null,
                  onRetry: _error == RemoteErrorView.networkUnavailable
                      ? () => _folder(_connection!, _browse?.folderPath ?? '/')
                      : null,
                  onReauthorize: _error == RemoteErrorView.authExpired
                      ? _reauthorizeBrowser
                      : null,
                  onFolder: (path) => _folder(_connection!, path),
                  onVault: _open,
                ),
      },
    );
  }

  @override
  void dispose() {
    _clearCredentials();
    _nameFocus.dispose();
    _usernameFocus.dispose();
    _name.dispose();
    _url.dispose();
    _username.dispose();
    _password.dispose();
    for (final node in _deleteFocus.values) {
      node.dispose();
    }
    super.dispose();
  }
}
