import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart' show UnavailableReasonView, appSettings;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_settings.dart';

class RemoteFolderPick {
  const RemoteFolderPick({required this.connection, required this.folderPath});
  final ConnectionSummaryView connection;
  final String folderPath;
}

/// One adaptive task route serves connection management and remote browsing.
Future<RemoteFolderPick?> showRemoteSources(
  BuildContext context, {
  required EffectHost host,
  String? reauthorizeConnectionId,
  bool pickFolderMode = false,
  ConnectionSummaryView? initialConnection,
  VoidCallback? onPickLocalFile,
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  final picked = await Navigator.of(context).push(
    confirmationRoute<RemoteFolderPick?>(
      context,
      cancelled: null,
      builder: (close) => RemoteSourcesPanel(
        host: host,
        reauthorizeConnectionId: reauthorizeConnectionId,
        pickFolderMode: pickFolderMode,
        initialConnection: initialConnection,
        onPickLocalFile: onPickLocalFile,
        onClose: () => close(null),
        onCreateVaultHere: pickFolderMode ? null : (pick) => close(pick),
        onSelectFolder: pickFolderMode ? (pick) => close(pick) : null,
      ),
    ),
  );
  if (previousFocus?.context != null) previousFocus!.requestFocus();
  return picked;
}

/// Opens the WebDAV form directly. Adds a connection, or reauthorizes
/// [reauthorizeConnection]. Returns `true` once a connection was saved.
Future<bool> showWebdavConnectionDialog(
  BuildContext context, {
  required EffectHost host,
  ConnectionSummaryView? reauthorizeConnection,
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  final saved = await Navigator.of(context).push(
    confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => RemoteSourcesPanel(
        host: host,
        reauthorizeConnectionId: reauthorizeConnection?.id,
        initialConnection: reauthorizeConnection,
        webdavOnly: true,
        onClose: () => close(false),
        onWebdavSaved: () => close(true),
      ),
    ),
  );
  if (previousFocus?.context != null) previousFocus!.requestFocus();
  return saved ?? false;
}

enum _RemotePage { connections, webdav, browser }

enum _RemoteBusyKind {
  connectDropbox,
  reauthorizeDropbox,
  submitWebdav,
  reauthorizeWebdav,
  browse,
  openVault,
  recover,
}

class RemoteSourcesPanel extends StatefulWidget {
  const RemoteSourcesPanel({
    super.key,
    required this.host,
    required this.onClose,
    this.reauthorizeConnectionId,
    this.pickFolderMode = false,
    this.initialConnection,
    this.onCreateVaultHere,
    this.onSelectFolder,
    this.onPickLocalFile,
    this.webdavOnly = false,
    this.onWebdavSaved,
  });
  final EffectHost host;
  final VoidCallback onClose;
  final String? reauthorizeConnectionId;
  final bool pickFolderMode;
  final ConnectionSummaryView? initialConnection;
  final ValueChanged<RemoteFolderPick>? onCreateVaultHere;
  final ValueChanged<RemoteFolderPick>? onSelectFolder;
  final VoidCallback? onPickLocalFile;

  /// Shows only the WebDAV form. Cancel closes the panel. Saving calls
  /// [onWebdavSaved]. Used by [showWebdavConnectionDialog].
  final bool webdavOnly;
  final VoidCallback? onWebdavSaved;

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
  final _moreFocus = <String, FocusNode>{};
  List<ConnectionSummaryView> _connections = [];
  ConnectionSummaryView? _connection;
  RemoteBrowseView? _browse;
  _RemotePage _page = _RemotePage.connections;
  RemoteErrorView? _error;
  _RemoteBusyKind? _busyKind;
  String? _busyConnectionId;
  bool get _busy => _busyKind != null;
  bool _reauthorizing = false;
  bool _reauthorizingBrowser = false;
  bool _revealPassword = false;
  String? _reauthorizeId;

  bool get _unifiedOpenMode =>
      widget.onPickLocalFile != null &&
      !widget.pickFolderMode &&
      widget.reauthorizeConnectionId == null &&
      widget.initialConnection == null &&
      !widget.webdavOnly;

  @override
  void initState() {
    super.initState();
    _connections = listConnections();
    final id = widget.reauthorizeConnectionId;
    if (id != null) {
      _connection =
          _connections.where((connection) => connection.id == id).firstOrNull ??
          widget.initialConnection;
      _reauthorizing = true;
      _reauthorizeId = id;
      _page = _RemotePage.webdav;
      _focusForm();
    } else if (widget.webdavOnly) {
      _page = _RemotePage.webdav;
      _focusForm();
    } else if (widget.initialConnection case final conn?) {
      _startBrowse(
        _connections
                .where((connection) => connection.id == conn.id)
                .firstOrNull ??
            conn,
      );
    } else if (!_unifiedOpenMode &&
        _connections.length == 1 &&
        !widget.pickFolderMode) {
      _startBrowse(_connections.single);
    }
  }

  void _startBrowse(ConnectionSummaryView connection) {
    _connection = connection;
    _page = _RemotePage.browser;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _folder(connection, '/');
    });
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
    _revealPassword = false;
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

  /// The browser back button returns to the connection list. An empty list
  /// has nothing to show, so the panel closes instead.
  void _browserBack() {
    if (_connections.isEmpty && !_unifiedOpenMode) {
      widget.onClose();
    } else {
      _back();
    }
  }

  void _cancelWebdav() {
    if (_reauthorizingBrowser) {
      _backToBrowser();
    } else if (widget.reauthorizeConnectionId != null || widget.webdavOnly) {
      widget.onClose();
    } else {
      _back();
    }
  }

  void _finishReauthorize() {
    if (widget.webdavOnly) {
      widget.onWebdavSaved?.call();
    } else {
      widget.onClose();
    }
  }

  void _backToBrowser() {
    _clearCredentials();
    setState(() {
      _page = _RemotePage.browser;
      _reauthorizing = false;
      _reauthorizingBrowser = false;
      _reauthorizeId = null;
      _error = null;
    });
  }

  void _openAddWebdav() {
    if (_busy) return;
    setState(() {
      _reauthorizing = false;
      _reauthorizingBrowser = false;
      _reauthorizeId = null;
      _error = null;
      _page = _RemotePage.webdav;
    });
    _focusForm();
  }

  Future<List<EventView>> _run(
    _RemoteBusyKind kind,
    Future<List<EventView>> Function() command, {
    String? connectionId,
  }) async {
    if (_busy) return [];
    setState(() {
      _busyKind = kind;
      _busyConnectionId = connectionId;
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
              unawaited(widget.host.notifyChanged());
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
              if (!widget.webdavOnly) _page = _RemotePage.browser;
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
      if (mounted) {
        setState(() {
          _busyKind = null;
          _busyConnectionId = null;
        });
      }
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
      _RemoteBusyKind.browse,
      () => widget.host.run(
        browseRemoteFolder(connectionId: connection.id, folderPath: path),
      ),
      connectionId: connection.id,
    );
  }

  Future<void> _open(RemoteEntryView entry) async {
    final connection = _connection;
    if (connection == null) return;
    await _run(
      _RemoteBusyKind.openVault,
      () => widget.host.openRemoteVaultAt(
        connectionId: connection.id,
        path: entry.path,
        fileId: entry.fileId,
      ),
      connectionId: connection.id,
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
      _reauthorizing
          ? _RemoteBusyKind.reauthorizeWebdav
          : _RemoteBusyKind.submitWebdav,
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
      connectionId: id,
    );
    if (!mounted) return;
    if (widget.webdavOnly &&
        !_reauthorizing &&
        _error == null &&
        events.any((event) => event is EventView_ConnectionsChanged)) {
      _clearCredentials();
      widget.onWebdavSaved?.call();
      return;
    }
    if (events.any(
      (event) =>
          event is EventView_ConnectionsChanged ||
          event is EventView_RemoteBrowseChanged,
    )) {
      _clearCredentials();
      if (_reauthorizing) {
        if (_error != null) return;
        final access = accessView();
        if (_reauthorizingBrowser && access.target?.connectionId != id) {
          _reauthorizing = false;
          _reauthorizingBrowser = false;
          _reauthorizeId = null;
          final connection = _connection;
          if (connection != null) {
            await _folder(connection, _browse?.folderPath ?? '/');
          }
        } else if (widget.reauthorizeConnectionId == null &&
            !_reauthorizingBrowser &&
            access.target?.connectionId != id) {
          _back();
        } else if (access.target?.unavailableReason == null) {
          _finishReauthorize();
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
      } else if (events.any((event) => event is EventView_ConnectionsChanged) &&
          !events.any((event) => event is EventView_RemoteBrowseChanged)) {
        final added = _connections
            .where((connection) => !before.contains(connection.id))
            .firstOrNull;
        if (added != null) {
          setState(() {
            _connection = added;
            _page = _RemotePage.browser;
          });
        }
      }
    }
  }

  Future<void> _openDropboxAppKeySettings() async {
    if (_busy) return;
    await showDropboxAppKeyDialog(context, host: widget.host);
    if (!mounted) return;
    setState(() => _connections = listConnections());
  }

  Future<void> _dropbox() async {
    if (_busy) return;
    if (!appSettings().dropboxEnabled) {
      final ready = await showDropboxAppKeyDialog(context, host: widget.host);
      if (!mounted) return;
      setState(() => _connections = listConnections());
      if (!ready || !appSettings().dropboxEnabled) return;
    }
    final before = _connections.map((connection) => connection.id).toSet();
    final events = await _run(
      _RemoteBusyKind.connectDropbox,
      () => widget.host.run(beginDropboxAuth()),
    );
    if (!mounted ||
        events.any((event) => event is EventView_DropboxAuthCancelled)) {
      return;
    }
    if (events.any((event) => event is EventView_ConnectionsChanged) &&
        !events.any((event) => event is EventView_RemoteBrowseChanged)) {
      final added = _connections
          .where((connection) => !before.contains(connection.id))
          .firstOrNull;
      if (added != null) {
        setState(() {
          _connection = added;
          _page = _RemotePage.browser;
        });
      }
    }
  }

  void _createHere() {
    if (_connection case final conn?) {
      widget.onCreateVaultHere?.call(
        RemoteFolderPick(
          connection: conn,
          folderPath: _browse?.folderPath ?? '/',
        ),
      );
    }
  }

  void _openWebdavReauth(
    ConnectionSummaryView connection, {
    required bool fromBrowser,
  }) {
    _clearCredentials();
    setState(() {
      _connection = connection;
      _reauthorizing = true;
      _reauthorizingBrowser = fromBrowser;
      _reauthorizeId = connection.id;
      _error = null;
      _page = _RemotePage.webdav;
    });
    _focusForm();
  }

  Future<void> _reauthorizeDropbox(
    ConnectionSummaryView connection, {
    bool browseAfter = false,
  }) async {
    final events = await _run(
      _RemoteBusyKind.reauthorizeDropbox,
      () => widget.host.run(
        reauthorizeDropboxConnection(connectionId: connection.id),
      ),
      connectionId: connection.id,
    );
    if (!mounted ||
        _error != null ||
        events.any((event) => event is EventView_DropboxAuthCancelled)) {
      return;
    }
    if (browseAfter &&
        events.any((event) => event is EventView_ConnectionsChanged)) {
      await _folder(connection, _browse?.folderPath ?? '/');
    }
  }

  Future<void> _reauthorizeConnection(ConnectionSummaryView connection) async {
    switch (connection.kind) {
      case ConnectionKindView.webDav:
        _openWebdavReauth(connection, fromBrowser: false);
      case ConnectionKindView.dropbox:
        await _reauthorizeDropbox(connection);
    }
  }

  Future<void> _reauthorizeBrowser() async {
    final connection = _connection;
    if (connection == null) return;
    switch (connection.kind) {
      case ConnectionKindView.webDav:
        _openWebdavReauth(connection, fromBrowser: true);
      case ConnectionKindView.dropbox:
        await _reauthorizeDropbox(connection, browseAfter: true);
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
            title: '删除连接？',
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
    if (!mounted) return;
    if (_connections.any((item) => item.id == connection.id)) {
      _moreFocus[connection.id]?.requestFocus();
    } else {
      _moreFocus.remove(connection.id)?.dispose();
    }
  }

  Widget _providerRow(
    KUi ui, {
    required Key key,
    required ConnectionKindView kind,
    required String label,
    required VoidCallback onPressed,
    bool loading = false,
    Key? loadingKey,
    bool enabled = true,
  }) => KListAction(
    key: key,
    cornerRadius: KRadius.row,
    label: label,
    onPressed: () {
      if (!_busy && enabled) onPressed();
    },
    child: Padding(
      padding: const EdgeInsets.all(KSpace.sm),
      child: Row(
        spacing: KSpace.md,
        children: [
          KRemoteMark.provider(kind),
          Expanded(
            child: Text(
              label,
              style: ui
                  .style(
                    ui.type.control,
                    color: enabled || loading
                        ? ui.colors.onSurface
                        : ui.disabled,
                  )
                  .copyWith(fontWeight: KTypeTokens.medium),
            ),
          ),
          if (loading)
            KSpinner(key: loadingKey)
          else
            GlyphIcon(
              Glyph.chevronRight,
              size: KIconSize.sm,
              color: enabled ? ui.colors.onSurfaceVariant : ui.disabled,
            ),
        ],
      ),
    ),
  );

  Widget _connectionsBody(KUi ui) {
    final dropboxBusy =
        _busyKind == _RemoteBusyKind.connectDropbox ||
        _busyKind == _RemoteBusyKind.reauthorizeDropbox;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onPickLocalFile != null) ...[
          KRemoteGroup(
            children: [
              IgnorePointer(
                ignoring: _busy,
                child: KListAction(
                  key: const Key('open-local-file'),
                  cornerRadius: KRadius.row,
                  label: '本机文件…',
                  onPressed: () {
                    if (_busy) return;
                    widget.onClose();
                    widget.onPickLocalFile!();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.sm),
                    child: Row(
                      spacing: KSpace.md,
                      children: [
                        SizedBox.square(
                          dimension: KIconSize.entrySlot,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: ui.colors.containerHigh,
                              borderRadius: BorderRadius.circular(
                                KRadius.navigationMark,
                              ),
                            ),
                            child: Center(
                              child: IconTheme(
                                data: IconThemeData(
                                  size: KIconSize.md,
                                  color: _busy
                                      ? ui.disabled
                                      : ui.colors.onSurfaceVariant,
                                ),
                                child: const GlyphIcon(Glyph.folder),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            '本机文件…',
                            style: ui
                                .style(
                                  ui.type.control,
                                  color: _busy
                                      ? ui.disabled
                                      : ui.colors.onSurface,
                                )
                                .copyWith(fontWeight: KTypeTokens.medium),
                          ),
                        ),
                        GlyphIcon(
                          Glyph.chevronRight,
                          size: KIconSize.sm,
                          color: _busy
                              ? ui.disabled
                              : ui.colors.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: KSpace.md),
        ],
        if (_connections.isNotEmpty)
          KRemoteGroup(
            children: [
              for (final connection in _connections)
                Row(
                  spacing: KSpace.xs,
                  children: [
                    Expanded(
                      child: IgnorePointer(
                        ignoring: _busy,
                        child: KListAction(
                          key: Key('connection-${connection.id}'),
                          cornerRadius: KRadius.row,
                          label: connection.displayName,
                          onPressed: () {
                            if (!_busy) _folder(connection, '/');
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(KSpace.sm),
                            child: Row(
                              spacing: KSpace.md,
                              children: [
                                KRemoteMark.provider(connection.kind),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        connection.displayName,
                                        style: ui
                                            .style(
                                              ui.type.control,
                                              color: _busy
                                                  ? ui.disabled
                                                  : ui.colors.onSurface,
                                            )
                                            .copyWith(
                                              fontWeight: KTypeTokens.medium,
                                            ),
                                      ),
                                      if (hasDistinctRemoteDisplayName(
                                        connection.kind,
                                        connection.displayName,
                                      ))
                                        Text(
                                          sourceKindLabel(
                                            connectionSourceKind(
                                              connection.kind,
                                            ),
                                          ),
                                          style: ui.style(
                                            ui.type.caption,
                                            color: _busy
                                                ? ui.disabled
                                                : ui.colors.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                GlyphIcon(
                                  Glyph.chevronRight,
                                  size: KIconSize.sm,
                                  color: _busy
                                      ? ui.disabled
                                      : ui.colors.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_busyKind == _RemoteBusyKind.reauthorizeDropbox &&
                        _busyConnectionId == connection.id)
                      SizedBox.square(
                        key: Key('reauth-loading-${connection.id}'),
                        dimension: ui.metrics.target,
                        child: const Center(child: KSpinner()),
                      )
                    else
                      KMenuAnchor(
                        alignEnd: true,
                        adaptiveSheet: true,
                        sheetTitle: '更多操作',
                        outerWidth: KPopover.contextWidth,
                        menuChildren: [
                          KMenuRow(
                            key: Key('browse-${connection.id}'),
                            leading: const GlyphIcon(Glyph.folder),
                            label: '浏览密码库',
                            onPressed: _busy
                                ? null
                                : () => _folder(connection, '/'),
                          ),
                          KMenuRow(
                            key: Key('reauth-${connection.id}'),
                            leading: const GlyphIcon(Glyph.globe),
                            label: '重新授权',
                            onPressed: _busy
                                ? null
                                : () => _reauthorizeConnection(connection),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: KSpace.xs),
                            child: Divider(height: KStroke.border),
                          ),
                          KMenuRow(
                            key: Key('delete-${connection.id}'),
                            destructive: true,
                            leading: const GlyphIcon(Glyph.trash),
                            label: '删除连接',
                            onPressed: _busy ? null : () => _delete(connection),
                          ),
                        ],
                        builder: (context, controller) => KIconAction(
                          key: Key('more-${connection.id}'),
                          focusNode: _moreFocus.putIfAbsent(
                            connection.id,
                            FocusNode.new,
                          ),
                          label: '更多操作 · ${connection.displayName}',
                          glyph: Glyph.more,
                          onPressed: _busy
                              ? null
                              : () => controller.isOpen
                                    ? controller.close()
                                    : controller.open(),
                        ),
                      ),
                  ],
                ),
            ],
          )
        else ...[
          KRemoteGroup(
            children: [
              _providerRow(
                ui,
                key: const Key('add-dropbox'),
                kind: ConnectionKindView.dropbox,
                label: 'Dropbox',
                onPressed: _dropbox,
                loading: _busyKind == _RemoteBusyKind.connectDropbox,
                loadingKey: const Key('add-dropbox-loading'),
                enabled: !_busy || _busyKind == _RemoteBusyKind.connectDropbox,
              ),
              _providerRow(
                ui,
                key: const Key('add-webdav'),
                kind: ConnectionKindView.webDav,
                label: 'WebDAV',
                onPressed: _openAddWebdav,
                enabled: !_busy,
              ),
            ],
          ),
        ],
        const SizedBox(height: KSpace.sm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: KButton(
            'Dropbox App Key…',
            key: const Key('dropbox-app-key-settings'),
            kind: KButtonKind.quiet,
            glyph: Glyph.key,
            layout: KButtonLayout.compact,
            onPressed: _busy ? null : _openDropboxAppKeySettings,
          ),
        ),
        if (dropboxBusy) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(
            key: const Key('remote-connections-loading'),
            message: _busyKind == _RemoteBusyKind.reauthorizeDropbox
                ? '正在重新授权 Dropbox…'
                : '正在连接 Dropbox…',
            error: false,
            loading: true,
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: KSpace.md),
          KRemoteStatus(message: remoteErrorText(_error!)),
        ],
      ],
    );
  }

  Future<void> _recoverAccess(AccessAction action) async {
    await _run(
      _RemoteBusyKind.recover,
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

  Widget _form(KUi ui, {required bool compact}) {
    final access = accessView();
    final target = access.target;
    if (_reauthorizing &&
        _error == RemoteErrorView.networkUnavailable &&
        target?.connectionId == _reauthorizeId) {
      return _networkRecovery(access);
    }
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_reauthorizing) ...[
          KField(
            label: '连接名称',
            fieldKey: const Key('webdav-name'),
            focusNode: _nameFocus,
            controller: _name,
            reserveValidationSpace: false,
            error: _error == RemoteErrorView.invalidConnection
                ? '请检查连接名称。'
                : null,
            enabled: !_busy,
            autofocus: true,
          ),
          const SizedBox(height: KSpace.fieldGap),
          KField(
            label: 'HTTPS 地址',
            fieldKey: const Key('webdav-url'),
            controller: _url,
            reserveValidationSpace: false,
            enabled: !_busy,
            error:
                _error == RemoteErrorView.invalidUrl ||
                    _error == RemoteErrorView.insecureTransport
                ? remoteErrorText(_error!)
                : null,
          ),
          const SizedBox(height: KSpace.fieldGap),
        ],
        KField(
          label: '账号',
          fieldKey: const Key('webdav-username'),
          focusNode: _usernameFocus,
          controller: _username,
          reserveValidationSpace: false,
          enabled: !_busy,
          autofocus: _reauthorizing,
          error: _error == RemoteErrorView.authExpired
              ? '请检查账号和密码。'
              : _reauthorizing && _error == RemoteErrorView.invalidConnection
              ? remoteErrorText(_error!)
              : null,
        ),
        const SizedBox(height: KSpace.fieldGap),
        KField(
          label: '密码',
          fieldKey: const Key('webdav-password'),
          controller: _password,
          reserveValidationSpace: false,
          enabled: !_busy,
          sensitive: true,
          obscure: !_revealPassword,
          trailing: KIconAction(
            key: const Key('toggle-webdav-password'),
            glyph: _revealPassword ? Glyph.eyeOff : Glyph.eye,
            label: _revealPassword ? '隐藏密码' : '显示密码',
            onPressed: _busy
                ? null
                : () => setState(() => _revealPassword = !_revealPassword),
          ),
          error: _error == RemoteErrorView.authExpired
              ? '请检查账号和密码。'
              : _reauthorizing && _error == RemoteErrorView.invalidConnection
              ? remoteErrorText(_error!)
              : null,
        ),
        if (_error != null) ...[
          const SizedBox(height: KSpace.fieldGap),
          KRemoteStatus(message: remoteErrorText(_error!)),
        ] else if (_busyKind == _RemoteBusyKind.submitWebdav ||
            _busyKind == _RemoteBusyKind.reauthorizeWebdav) ...[
          const SizedBox(height: KSpace.fieldGap),
          KRemoteStatus(
            key: const Key('webdav-loading'),
            message: _reauthorizing ? '正在更新 WebDAV 授权…' : '正在连接 WebDAV…',
            error: false,
            loading: true,
          ),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_reauthorizing) ...[
          Container(
            padding: const EdgeInsets.all(KSpace.md),
            decoration: BoxDecoration(
              color: ui.colors.container,
              borderRadius: BorderRadius.circular(KRadius.standardCard),
              border: Border.all(
                color: ui.colors.outline,
                width: KStroke.border,
              ),
            ),
            child: Row(
              spacing: KSpace.md,
              children: [
                const KRemoteMark.provider(ConnectionKindView.webDav),
                Expanded(
                  child: Text(
                    _connection?.displayName ?? 'WebDAV',
                    style: ui
                        .style(ui.type.control)
                        .copyWith(fontWeight: KTypeTokens.semibold),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: KSpace.md),
        ],
        if (compact)
          fields
        else
          Container(
            padding: const EdgeInsets.all(KSpace.lg),
            decoration: BoxDecoration(
              color: ui.colors.container,
              borderRadius: BorderRadius.circular(KRadius.standardCard),
              border: Border.all(
                color: ui.colors.outline,
                width: KStroke.border,
              ),
            ),
            child: fields,
          ),
        const SizedBox(height: KSpace.lg),
        KButton(
          _reauthorizing
              ? '更新授权'
              : widget.webdavOnly
              ? '添加连接'
              : '连接并浏览',
          key: const Key('webdav-submit'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          busy: _busy,
          onPressed: _busy ? null : _submitWebdav,
        ),
        if (!compact) ...[
          const SizedBox(height: KSpace.md),
          KButton(
            '取消',
            key: const Key('webdav-cancel'),
            kind: KButtonKind.neutral,
            layout: KButtonLayout.form,
            onPressed: _busy ? null : _cancelWebdav,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final showPickFooter =
        widget.pickFolderMode &&
        _page == _RemotePage.browser &&
        _connection != null;
    return KDialogShell(
      key: Key(
        _page == _RemotePage.browser ? 'remote-browser' : 'remote-manager',
      ),
      headerDivider: true,
      footerDivider: showPickFooter,
      footer: showPickFooter
          ? KButton(
              '使用此目录',
              key: const Key('remote-use-folder'),
              kind: KButtonKind.primary,
              layout: KButtonLayout.form,
              onPressed: _busy
                  ? null
                  : () => widget.onSelectFolder?.call(
                      RemoteFolderPick(
                        connection: _connection!,
                        folderPath: _browse?.folderPath ?? '/',
                      ),
                    ),
            )
          : null,
      title: switch (_page) {
        _RemotePage.connections =>
          widget.pickFolderMode
              ? '选择存储位置'
              : _unifiedOpenMode
              ? '打开密码库'
              : '打开远端密码库',
        _RemotePage.webdav => _reauthorizing ? '重新授权' : '添加 WebDAV',
        _RemotePage.browser => _connection?.displayName ?? '选择密码库',
      },
      subtitle:
          _page == _RemotePage.browser &&
              _connection != null &&
              hasDistinctRemoteDisplayName(
                _connection!.kind,
                _connection!.displayName,
              )
          ? Text(
              sourceKindLabel(connectionSourceKind(_connection!.kind)),
              key: const Key('remote-browser-provider'),
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            )
          : null,
      compact: compact,
      maxWidth: KLayout.dialogMax,
      onClose: widget.onClose,
      closeKey: const Key('remote-close'),
      closeLabel: '关闭远端连接',
      focusClose: _page == _RemotePage.connections,
      leading: switch (_page) {
        _RemotePage.connections => null,
        _RemotePage.webdav =>
          widget.reauthorizeConnectionId != null
              ? null
              : KIconAction(
                  key: const Key('remote-back'),
                  label: _reauthorizingBrowser ? '返回选择密码库' : '返回远端连接',
                  glyph: Glyph.back,
                  onPressed: _busy ? null : _cancelWebdav,
                ),
        _RemotePage.browser => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.sm,
          children: [
            KIconAction(
              key: const Key('remote-back'),
              label: '返回远端连接',
              glyph: Glyph.back,
              onPressed: _busy ? null : _browserBack,
            ),
            if (_connection != null) KRemoteMark.provider(_connection!.kind),
          ],
        ),
      },
      trailing: switch (_page) {
        _RemotePage.connections when _connections.isNotEmpty => KMenuAnchor(
          alignEnd: true,
          adaptiveSheet: true,
          sheetTitle: '添加连接',
          outerWidth: KPopover.contextWidth,
          menuChildren: [
            KMenuRow(
              key: const Key('add-dropbox'),
              leading: const KRemoteMark.provider(
                ConnectionKindView.dropbox,
                compact: true,
              ),
              label: 'Dropbox',
              onPressed: _busy ? null : _dropbox,
            ),
            KMenuRow(
              key: const Key('add-webdav'),
              leading: const KRemoteMark.provider(
                ConnectionKindView.webDav,
                compact: true,
              ),
              label: 'WebDAV',
              onPressed: _busy ? null : _openAddWebdav,
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: KSpace.xs),
              child: Divider(height: KStroke.border),
            ),
            KMenuRow(
              key: const Key('menu-dropbox-app-key'),
              leading: const GlyphIcon(Glyph.key),
              label: 'Dropbox App Key…',
              onPressed: _busy ? null : _openDropboxAppKeySettings,
            ),
          ],
          builder: (context, controller) => KButton(
            '添加',
            key: const Key('remote-add-menu'),
            kind: KButtonKind.tonal,
            glyph: Glyph.plus,
            trailingGlyph: Glyph.chevron,
            capsule: true,
            busy: _busyKind == _RemoteBusyKind.connectDropbox,
            onPressed: _busy
                ? null
                : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
          ),
        ),
        _RemotePage.browser when _connection != null => KMenuAnchor(
          alignEnd: true,
          adaptiveSheet: true,
          sheetTitle: '连接操作',
          outerWidth: KPopover.contextWidth,
          menuChildren: [
            if (!widget.pickFolderMode && widget.onCreateVaultHere != null)
              KMenuRow(
                key: const Key('browser-create-here'),
                leading: const GlyphIcon(Glyph.plus),
                label: '在此新建密码库',
                onPressed: _busy ? null : _createHere,
              ),
            KMenuRow(
              key: const Key('browser-reauth'),
              leading: const GlyphIcon(Glyph.globe),
              label: '重新授权',
              onPressed: _busy ? null : _reauthorizeBrowser,
            ),
            KMenuRow(
              key: const Key('browser-manage'),
              leading: const GlyphIcon(Glyph.settings),
              label: '管理远端连接',
              onPressed: _busy ? null : _back,
            ),
          ],
          builder: (context, controller) => KIconAction(
            key: const Key('remote-browser-menu'),
            label: '连接操作',
            glyph: Glyph.more,
            onPressed: _busy
                ? null
                : () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
          ),
        ),
        _ => null,
      },
      child: switch (_page) {
        _RemotePage.connections => _connectionsBody(ui),
        _RemotePage.webdav => _form(ui, compact: compact),
        _RemotePage.browser =>
          _connection == null
              ? const KRemoteStatus(message: '连接不存在。')
              : KRemoteBrowser(
                  connection: _connection!,
                  view: _browse?.connectionId == _connection!.id
                      ? _browse
                      : null,
                  loading: _busy,
                  loadingMessage: switch (_busyKind) {
                    _RemoteBusyKind.reauthorizeDropbox => '正在重新授权 Dropbox…',
                    _RemoteBusyKind.openVault => '正在打开远端密码库…',
                    _ => null,
                  },
                  error: _persistentBrowserError
                      ? remoteErrorText(_error!)
                      : null,
                  onRetry: _error == RemoteErrorView.networkUnavailable
                      ? () => _folder(_connection!, _browse?.folderPath ?? '/')
                      : null,
                  onReauthorize: _error == RemoteErrorView.authExpired
                      ? _reauthorizeBrowser
                      : null,
                  pickFolderMode: widget.pickFolderMode,
                  onCreateHere:
                      (!widget.pickFolderMode &&
                          widget.onCreateVaultHere != null)
                      ? _createHere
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
    for (final node in _moreFocus.values) {
      node.dispose();
    }
    super.dispose();
  }
}
