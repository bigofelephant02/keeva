import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session_views.dart';
import 'access_feedback.dart';
import 'remote_sources_outcome.dart';

export 'remote_sources_outcome.dart'
    show RemoteActionOutcome, RemoteBusyKind, RemoteFolderPick, RemotePage;

class RemoteSourcesController extends ChangeNotifier {
  RemoteSourcesController({
    required this._host,
    this.reauthorizeConnectionId,
    this.pickFolderMode = false,
    this.initialConnection,
    this.unifiedOpenMode = false,
    AccessView Function()? readAccess,
    List<ConnectionSummaryView> Function()? readConnections,
    RemoteBrowseView? Function()? readBrowse,
  }) : _readAccess = readAccess ?? accessView,
       _readConnections = readConnections ?? listConnections,
       _readBrowse = readBrowse ?? remoteBrowse {
    _connections = _readConnections();
    _access = _readAccess();
    _changes = _host.changes.listen((_) => refresh());
    _initializeRoute();
  }

  final EffectHost _host;
  final String? reauthorizeConnectionId;
  final bool pickFolderMode;
  final ConnectionSummaryView? initialConnection;
  final bool unifiedOpenMode;
  final AccessView Function() _readAccess;
  final List<ConnectionSummaryView> Function() _readConnections;
  final RemoteBrowseView? Function() _readBrowse;

  late final StreamSubscription<void> _changes;
  List<ConnectionSummaryView> _connections = const [];
  ConnectionSummaryView? _connection;
  ConnectionSummaryView? _pendingInitialBrowse;
  RemoteBrowseView? _browse;
  RemotePage _page = RemotePage.connections;
  RemoteErrorView? _error;
  bool _dropboxDisabled = false;
  RemoteBusyKind? _busyKind;
  String? _busyConnectionId;
  String? _failedBrowsePath;
  AccessIntentKind? _busyRecoveryAction;
  late AccessView _access;
  bool _reauthorizing = false;
  bool _reauthorizingBrowser = false;
  String? _reauthorizeId;
  bool _disposed = false;

  List<ConnectionSummaryView> get connections => _connections;
  ConnectionSummaryView? get connection => _connection;
  RemoteBrowseView? get browse => _browse;
  RemoteBrowseView? get browseForCurrentConnection =>
      _connection != null && _browse?.connectionId == _connection!.id
      ? _browse
      : null;
  RemotePage get page => _page;
  RemoteErrorView? get error => _error;
  bool get dropboxDisabled => _dropboxDisabled;
  RemoteBusyKind? get busyKind => _busyKind;
  String? get busyConnectionId => _busyConnectionId;
  AccessIntentKind? get busyRecoveryAction => _busyRecoveryAction;
  bool get busy => _busyKind != null;
  AccessView get access => _access;
  bool get reauthorizing => _reauthorizing;
  bool get reauthorizingBrowser => _reauthorizingBrowser;

  String get retryBrowsePath =>
      _failedBrowsePath ?? browseForCurrentConnection?.folderPath ?? '/';

  bool get persistentBrowserError => _isPersistentBrowserError(_error);

  static bool _isPersistentBrowserError(RemoteErrorView? error) =>
      error != null;

  bool get isNetworkRecovery =>
      _reauthorizing &&
      _error == RemoteErrorView.networkUnavailable &&
      _access.target?.connectionId == _reauthorizeId;

  bool get hasBrowserEntries =>
      _page == RemotePage.browser &&
      _connection != null &&
      !busy &&
      browseForCurrentConnection != null &&
      browseForCurrentConnection!.entries.isNotEmpty;

  void _initializeRoute() {
    final id = reauthorizeConnectionId;
    if (id != null) {
      _connection = _findConnection(id) ?? initialConnection;
      _reauthorizing = true;
      _reauthorizeId = id;
      _page = RemotePage.webdav;
    } else if (initialConnection case final conn?) {
      _connection = _findConnection(conn.id) ?? conn;
      _page = RemotePage.browser;
      _pendingInitialBrowse = _connection;
    } else if (!unifiedOpenMode &&
        _connections.length == 1 &&
        !pickFolderMode) {
      _connection = _connections.single;
      _page = RemotePage.browser;
      _pendingInitialBrowse = _connection;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void refresh() {
    if (_disposed) return;
    _connections = _readConnections();
    _access = _readAccess();
    if (_connection case final current?) {
      _connection = _findConnection(current.id);
    }
    _notify();
  }

  ConnectionSummaryView? takeInitialBrowse() {
    final next = _pendingInitialBrowse;
    _pendingInitialBrowse = null;
    return next;
  }

  void backToConnections() {
    _reauthorizing = false;
    _reauthorizingBrowser = false;
    _reauthorizeId = null;
    _error = null;
    _dropboxDisabled = false;
    _page = RemotePage.connections;
    _notify();
  }

  void clearDropboxDisabled() {
    if (!_dropboxDisabled) return;
    _dropboxDisabled = false;
    _notify();
  }

  void backToBrowser() {
    _page = RemotePage.browser;
    _reauthorizing = false;
    _reauthorizingBrowser = false;
    _reauthorizeId = null;
    _error = null;
    _notify();
  }

  void openAddWebdav() {
    if (busy) return;
    _reauthorizing = false;
    _reauthorizingBrowser = false;
    _reauthorizeId = null;
    _error = null;
    _page = RemotePage.webdav;
    _notify();
  }

  void openWebdavReauth(
    ConnectionSummaryView connection, {
    required bool fromBrowser,
  }) {
    _connection = connection;
    _reauthorizing = true;
    _reauthorizingBrowser = fromBrowser;
    _reauthorizeId = connection.id;
    _error = null;
    _page = RemotePage.webdav;
    _notify();
  }

  ConnectionSummaryView? _findConnection(String id) =>
      _connections.where((c) => c.id == id).firstOrNull;

  String? _transientBrowserToast() {
    if (_page == RemotePage.browser &&
        _error != null &&
        !persistentBrowserError) {
      return remoteErrorText(_error!);
    }
    return null;
  }

  RemoteActionOutcome _applySubmitError(RemoteSubmitErrorView submitError) {
    final mapped = mapRemoteSubmitError(
      submitError,
      access: _access,
      page: _page,
      isPersistentBrowserError: _isPersistentBrowserError,
    );
    if (mapped.error != null) _error = mapped.error;
    _dropboxDisabled = mapped.dropboxDisabled;
    return RemoteActionOutcome(
      clearCredentials: false,
      dropboxDisabled: mapped.dropboxDisabled,
      toastMessage: mapped.toastMessage,
      toastIsError: mapped.toastIsError,
    );
  }

  RemoteBrowseRefresh? _applyBrowserNavigation(
    RemoteSubmitKindView submitKind,
    String connectionId,
    String browseFolder,
    bool browseChanged,
    bool connectionsChanged,
  ) {
    _reauthorizing = false;
    _reauthorizingBrowser = false;
    _reauthorizeId = null;
    var target = _findConnection(connectionId);
    if (target == null && !connectionsChanged) {
      _connections = _readConnections();
      target = _findConnection(connectionId);
    }
    target ??= _connection;
    if (target != null) _connection = target;
    _page = RemotePage.browser;
    final reauthFromBrowser =
        (submitKind is RemoteSubmitKindView_ReauthorizeWebDav &&
            submitKind.fromBrowser) ||
        (submitKind is RemoteSubmitKindView_ReauthorizeDropbox &&
            submitKind.fromBrowser);
    if (reauthFromBrowser && !browseChanged && target != null) {
      return (connection: target, folderPath: browseFolder);
    }
    return null;
  }

  ({RemoteActionOutcome outcome, RemoteBrowseRefresh? refreshBrowse})
  _applySubmitOutcome(
    RemoteSubmitKindView submitKind,
    List<EventView> events,
    RemoteSubmitOutcomeView resolved,
  ) {
    if (resolved.connectionsChanged) {
      _connections = _readConnections();
      if (_connection case final current?) {
        _connection = _findConnection(current.id) ?? current;
      }
      unawaited(_host.notifyChanged());
    }
    if (resolved.needsAccessRefresh) _access = _readAccess();
    if (resolved.cancelled) {
      _notify();
      return (
        outcome: RemoteActionOutcome(
          clearCredentials: resolved.clearCredentials,
        ),
        refreshBrowse: null,
      );
    }
    final browseChanged = events.any((e) => e is EventView_RemoteBrowseChanged);
    if (browseChanged) _browse = _readBrowse();
    RemoteBrowseRefresh? refreshBrowse;
    var closed = false;
    switch (resolved.navigation) {
      case RemoteSubmitNavigationView_Unchanged():
        break;
      case RemoteSubmitNavigationView_Connections():
        backToConnections();
      case RemoteSubmitNavigationView_Browser(
        :final connectionId,
        :final browseFolder,
      ):
        refreshBrowse = _applyBrowserNavigation(
          submitKind,
          connectionId,
          browseFolder,
          browseChanged,
          resolved.connectionsChanged,
        );
      case RemoteSubmitNavigationView_Close():
        closed = true;
    }
    if (!resolved.cancelled) _error = null;
    RemoteActionOutcome? errorOutcome;
    if (resolved.error case final submitError?) {
      errorOutcome = _applySubmitError(submitError);
    }
    _notify();
    return (
      outcome: RemoteActionOutcome(
        closed: closed,
        clearCredentials: resolved.clearCredentials,
        toastMessage: errorOutcome?.toastMessage,
        toastIsError: errorOutcome?.toastIsError ?? true,
      ),
      refreshBrowse: refreshBrowse,
    );
  }

  Future<RemoteActionOutcome> _executeSubmit({
    required RemoteBusyKind busyKind,
    required RemoteSubmitKindView submitKind,
    required Future<List<EventView>> Function() command,
    String? connectionId,
    bool preserveErrorWhileBusy = false,
  }) async {
    if (busy) return const RemoteActionOutcome();
    _busyKind = busyKind;
    _busyConnectionId = connectionId;
    _busyRecoveryAction = switch (submitKind) {
      RemoteSubmitKindView_RecoverAccess(:final action) => action,
      _ => null,
    };
    if (!preserveErrorWhileBusy) {
      _error = null;
      _dropboxDisabled = false;
    }
    _notify();
    ({RemoteActionOutcome outcome, RemoteBrowseRefresh? refreshBrowse})?
    pending;
    try {
      final events = await command();
      if (_disposed) return const RemoteActionOutcome();
      final resolved = resolveRemoteSubmit(kind: submitKind, events: events);
      pending = _applySubmitOutcome(submitKind, events, resolved);
      if (pending.refreshBrowse == null) return pending.outcome;
    } on RemoteSubmitErrorView catch (error) {
      if (_disposed) return const RemoteActionOutcome();
      if (preserveErrorWhileBusy) _error = null;
      final outcome = _applySubmitError(error);
      _notify();
      return outcome;
    } on RemoteErrorView catch (error) {
      if (_disposed) return const RemoteActionOutcome();
      _error = error;
      final toast = _transientBrowserToast();
      _notify();
      return RemoteActionOutcome(clearCredentials: false, toastMessage: toast);
    } finally {
      if (!_disposed) {
        _busyKind = null;
        _busyConnectionId = null;
        _busyRecoveryAction = null;
        _notify();
      }
    }
    final refresh = pending.refreshBrowse!;
    final browseToast = await browseFolder(
      refresh.connection,
      refresh.folderPath,
    );
    if (_disposed) return const RemoteActionOutcome();
    return RemoteActionOutcome(
      closed: pending.outcome.closed,
      clearCredentials: pending.outcome.clearCredentials,
      toastMessage: browseToast ?? pending.outcome.toastMessage,
      toastIsError: browseToast != null ? true : pending.outcome.toastIsError,
    );
  }

  Future<String?> browseFolder(
    ConnectionSummaryView connection,
    String path,
  ) async {
    if (busy) return null;
    if (_connection?.id != connection.id) {
      _browse = null;
      _failedBrowsePath = null;
    }
    _connection = connection;
    _page = RemotePage.browser;
    _notify();
    final outcome = await _executeSubmit(
      busyKind: RemoteBusyKind.browse,
      connectionId: connection.id,
      submitKind: RemoteSubmitKindView.browseFolder(
        connectionId: connection.id,
        folderPath: path,
      ),
      command: () => _host.run(
        browseRemoteFolder(connectionId: connection.id, folderPath: path),
      ),
    );
    if (_error != null) {
      _failedBrowsePath = path;
    } else {
      _failedBrowsePath = null;
    }
    return outcome.toastMessage;
  }

  Future<RemoteActionOutcome> openVault(RemoteEntryView entry) async {
    final conn = _connection;
    if (conn == null) return const RemoteActionOutcome();
    return _executeSubmit(
      busyKind: RemoteBusyKind.openVault,
      connectionId: conn.id,
      submitKind: const RemoteSubmitKindView.openVault(),
      command: () => _host.openRemoteVaultAt(
        connectionId: conn.id,
        path: entry.path,
        fileId: entry.fileId,
      ),
    );
  }

  Future<RemoteActionOutcome> submitWebdav({
    required String displayName,
    required String baseUrl,
    required String username,
    required String password,
  }) {
    final id = _reauthorizeId;
    final submitKind = _reauthorizing
        ? RemoteSubmitKindView.reauthorizeWebDav(
            connectionId: id!,
            fromBrowser: _reauthorizingBrowser,
            browseFolder: browseForCurrentConnection?.folderPath ?? '/',
            modalReauthorize: reauthorizeConnectionId != null,
          )
        : const RemoteSubmitKindView.addWebDav();
    return _executeSubmit(
      busyKind: _reauthorizing
          ? RemoteBusyKind.reauthorizeWebdav
          : RemoteBusyKind.submitWebdav,
      connectionId: id,
      submitKind: submitKind,
      command: () => _host.run(
        _reauthorizing
            ? updateWebdavCredentials(
                connectionId: id!,
                username: username,
                password: password,
              )
            : addWebdavConnection(
                displayName: displayName,
                baseUrl: baseUrl,
                username: username,
                password: password,
              ),
      ),
    );
  }

  Future<RemoteActionOutcome> connectDropbox() => _executeSubmit(
    busyKind: RemoteBusyKind.connectDropbox,
    submitKind: const RemoteSubmitKindView.connectDropbox(),
    command: () => _host.run(beginDropboxConnect()),
  );

  Future<RemoteActionOutcome> recoverAccess(AccessAction action) =>
      _executeSubmit(
        busyKind: RemoteBusyKind.recover,
        submitKind: RemoteSubmitKindView.recoverAccess(action: action.kind),
        preserveErrorWhileBusy: isNetworkRecovery,
        command: () => _host.submitAccessIntent(
          AccessIntent(kind: action.kind, id: action.id),
        ),
      );

  Future<String?> reauthorizeDropbox(
    ConnectionSummaryView connection, {
    bool browseAfter = false,
  }) async {
    final folderPath = _browse?.connectionId == connection.id
        ? _browse!.folderPath
        : '/';
    final outcome = await _executeSubmit(
      busyKind: RemoteBusyKind.reauthorizeDropbox,
      connectionId: connection.id,
      submitKind: RemoteSubmitKindView.reauthorizeDropbox(
        connectionId: connection.id,
        fromBrowser: browseAfter,
        browseFolder: folderPath,
      ),
      command: () =>
          _host.run(reauthorizeDropboxConnection(connectionId: connection.id)),
    );
    return outcome.toastMessage;
  }

  Future<({bool deleted, RemoteErrorView? error})> deleteConnectionById(
    String id,
  ) async {
    try {
      final events = await _host.run(deleteConnection(connectionId: id));
      if (_disposed) return (deleted: false, error: null);
      final changed = events.any((e) => e is EventView_ConnectionsChanged);
      if (changed) {
        _connections = _readConnections();
        if (_connection?.id == id) _connection = null;
        _notify();
      }
      final failed = events
          .whereType<EventView_ConnectionFailed>()
          .firstOrNull
          ?.error;
      if (failed != null) return (deleted: false, error: failed);
      if (changed) return (deleted: true, error: null);
      return (deleted: false, error: RemoteErrorView.storage);
    } on RemoteErrorView catch (error) {
      if (_disposed) return (deleted: false, error: null);
      return (deleted: false, error: error);
    } on Object {
      if (_disposed) return (deleted: false, error: null);
      return (deleted: false, error: RemoteErrorView.storage);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes.cancel());
    super.dispose();
  }
}
