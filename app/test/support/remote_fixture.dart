// Synthetic bridge projections. Rust tests own remote validation and storage.
import 'dart:async';

import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';

import 'access_fixture.dart';

const syntheticWebdav = ConnectionSummaryView(
  id: 'dav-synthetic',
  kind: ConnectionKindView.webDav,
  displayName: '合成 WebDAV',
);
const syntheticDropbox = ConnectionSummaryView(
  id: 'dropbox-synthetic',
  kind: ConnectionKindView.dropbox,
  displayName: '合成 Dropbox',
);
const syntheticRemoteVault = VaultSummary(
  id: 'remote-synthetic',
  sourceKind: VaultSourceKindView.dropbox,
  sourceLabel: '合成 Dropbox',
  connectionId: 'dropbox-synthetic',
  displayName: '合成远端库',
  fileName: 'Synthetic.kdbx',
  directory: '/团队/凭据',
  kdbxMinor: 1,
  readOnly: false,
  canRevealInFileManager: false,
);

VaultSummary remoteVault({
  VaultSourceKindView sourceKind = VaultSourceKindView.dropbox,
  UnavailableReasonView? reason,
  bool readOnly = false,
}) => VaultSummary(
  id: syntheticRemoteVault.id,
  sourceKind: sourceKind,
  sourceLabel: sourceKind == VaultSourceKindView.webDav
      ? syntheticWebdav.displayName
      : syntheticDropbox.displayName,
  connectionId: sourceKind == VaultSourceKindView.webDav
      ? syntheticWebdav.id
      : syntheticDropbox.id,
  displayName: syntheticRemoteVault.displayName,
  fileName: syntheticRemoteVault.fileName,
  directory: syntheticRemoteVault.directory,
  kdbxMinor: 1,
  readOnly: readOnly,
  unavailableReason: reason,
  canRevealInFileManager: false,
);

CommandResultView remoteEvents(List<EventView> events) =>
    commandResult(changed: true, events: events);

class RemoteFixture extends AccessFixture {
  List<ConnectionSummaryView> connections = [syntheticWebdav, syntheticDropbox];
  RemoteBrowseView? folder;
  int connectionReads = 0;
  final folderRequests = <({String connectionId, String folderPath})>[];
  final opens =
      <({String connectionId, String path, String? fileId, BigInt nowMs})>[];
  final additions = <({String displayName, String baseUrl, String username})>[];
  final updates = <({String connectionId, String username})>[];
  final reauthorizations = <String>[];
  final deletions = <String>[];
  final offlineOpens = <({String vaultId, BigInt nowMs})>[];
  int dropboxAuthRequests = 0;
  bool submittedSyntheticCredential = false;
  FutureOr<CommandResultView> Function()? addReply;
  FutureOr<CommandResultView> Function()? updateReply;
  FutureOr<CommandResultView> Function()? dropboxReply;
  FutureOr<CommandResultView> Function()? deleteReply;
  FutureOr<CommandResultView> Function(String)? browseReplyRemote;
  FutureOr<CommandResultView> Function()? openReply;
  FutureOr<CommandResultView> Function(AccessIntent)? accessReply;
  List<AccessAction>? projectedActions;

  void resetRemote() {
    connections = [syntheticWebdav, syntheticDropbox];
    folder = null;
    connectionReads = 0;
    folderRequests.clear();
    opens.clear();
    additions.clear();
    updates.clear();
    reauthorizations.clear();
    deletions.clear();
    offlineOpens.clear();
    intents.clear();
    accessTimes.clear();
    dropboxAuthRequests = 0;
    submittedSyntheticCredential = false;
    addReply = null;
    updateReply = null;
    dropboxReply = null;
    deleteReply = null;
    browseReplyRemote = null;
    openReply = null;
    projectedActions = null;
    accessReply = null;
    recent = [];
    startup = null;
    hang = false;
    quick = false;
    unlockError = OpenErrorView.wrongPassword;
    recovery = [AccessIntentKind.retry];
    dropboxEnabled = true;
    hasBuiltinDropboxAppKey = true;
    customDropboxAppKey = '';
    canChangeDropboxAppKey = true;
    createDestinations.clear();
    remoteCreateReply = null;
  }

  @override
  Future<CommandResultView> crateApiAccessSubmitAccessAt({
    required AccessIntent intent,
    required BigInt nowMs,
  }) async {
    final reply = await super.crateApiAccessSubmitAccessAt(
      intent: intent,
      nowMs: nowMs,
    );
    return accessReply?.call(intent) ?? reply;
  }

  AccessRecoveryView? _recoveryFromProjectedActions(VaultSummary vault) {
    final custom = projectedActions;
    final reason = vault.unavailableReason;
    if (custom == null || reason == null) return null;
    RecoveryActionKindView? mapKind(AccessIntentKind kind) => switch (kind) {
      AccessIntentKind.retry => const RecoveryActionKindView.retry(),
      AccessIntentKind.reauthorize => switch (vault.sourceKind) {
        VaultSourceKindView.local =>
          const RecoveryActionKindView.pickOriginalFile(),
        VaultSourceKindView.dropbox =>
          const RecoveryActionKindView.reauthorizeDropbox(),
        VaultSourceKindView.webDav => RecoveryActionKindView.reauthorizeWebDav(
          connectionId: vault.connectionId ?? '',
        ),
      },
      AccessIntentKind.openOfflineCache =>
        const RecoveryActionKindView.openOfflineCache(),
      AccessIntentKind.openFile => const RecoveryActionKindView.chooseAnother(),
      _ => null,
    };
    final items = <(AccessAction, RecoveryActionKindView)>[
      for (final action in custom)
        if (action.enabled && mapKind(action.kind) != null)
          (action, mapKind(action.kind)!),
    ];
    return AccessRecoveryView(
      reason: reason,
      actions: [
        for (var i = 0; i < items.length; i++)
          RecoveryActionView(
            kind: items[i].$2,
            id: items[i].$1.id,
            enabled: items[i].$1.enabled,
            isPrimary: i == 0,
          ),
      ],
    );
  }

  @override
  AccessView crateApiAccessAccessView() {
    final view = super.crateApiAccessAccessView();
    final target = view.target;
    final customRecovery = target == null
        ? null
        : _recoveryFromProjectedActions(target);
    return AccessView(
      biometric: view.biometric,
      phase: view.phase,
      target: target,
      recent: view.recent,
      actions: projectedActions ?? view.actions,
      recovery: customRecovery ?? view.recovery,
      issue: view.issue,
      autoQuickUnlockReady: view.autoQuickUnlockReady,
    );
  }

  @override
  Future<CommandResultView> crateApiRemoteBeginDropboxConnect() async {
    if (!dropboxEnabled) {
      throw const RemoteSubmitErrorView.dropboxDisabled();
    }
    dropboxAuthRequests++;
    return dropboxReply?.call() ??
        remoteEvents([const EventView.dropboxAuthCancelled()]);
  }

  @override
  RemoteErrorView crateApiRemoteRemoteErrorForUnavailable({
    required UnavailableReasonView reason,
  }) => switch (reason) {
    UnavailableReasonView.authExpired => RemoteErrorView.authExpired,
    UnavailableReasonView.networkUnavailable =>
      RemoteErrorView.networkUnavailable,
    UnavailableReasonView.notFound => RemoteErrorView.notFound,
    UnavailableReasonView.permissionDenied ||
    UnavailableReasonView.unreadable => RemoteErrorView.invalidResponse,
  };

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) {
    final connectionsChanged = events.any(
      (e) =>
          e is EventView_ConnectionsChanged ||
          e is EventView_ConnectionAdded ||
          e is EventView_ConnectionUpdated,
    );
    final addedId = events
        .whereType<EventView_ConnectionAdded>()
        .lastOrNull
        ?.id;
    final updatedId = events
        .whereType<EventView_ConnectionUpdated>()
        .lastOrNull
        ?.id;
    final reauthorizedId = events
        .whereType<EventView_RemoteReauthorized>()
        .lastOrNull
        ?.id;
    final browseChanged = events.any((e) => e is EventView_RemoteBrowseChanged);
    final vaultOpened = events.any((e) => e is EventView_RemoteVaultOpened);
    final cancelled = events.any((e) => e is EventView_DropboxAuthCancelled);
    final remoteError = events
        .map(
          (e) => switch (e) {
            EventView_ConnectionFailed(:final error) ||
            EventView_RemoteBrowseFailed(:final error) => error,
            _ => null,
          },
        )
        .nonNulls
        .lastOrNull;

    switch (kind) {
      case RemoteSubmitKindView_AddWebDav():
        final hasUpdate =
            updatedId != null ||
            reauthorizedId != null ||
            connectionsChanged ||
            browseChanged;
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        if (!hasUpdate) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged && folder != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: folder!.connectionId,
                browseFolder: folder!.folderPath,
              )
            : addedId != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: addedId,
                browseFolder: '/',
              )
            : const RemoteSubmitNavigationView.connections();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: true,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_ReauthorizeWebDav(
        :final connectionId,
        :final fromBrowser,
        :final browseFolder,
        :final modalReauthorize,
      ):
        final hasUpdate =
            updatedId != null ||
            reauthorizedId != null ||
            connectionsChanged ||
            browseChanged;
        if (!hasUpdate || remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: remoteError == null
                ? null
                : RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: hasUpdate && remoteError != null,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final defaultNav = fromBrowser
            ? RemoteSubmitNavigationView.browser(
                connectionId: connectionId,
                browseFolder: browseFolder,
              )
            : modalReauthorize
            ? const RemoteSubmitNavigationView.close()
            : const RemoteSubmitNavigationView.connections();
        if (reauthorizedId == connectionId) {
          return RemoteSubmitOutcomeView(
            navigation: defaultNav,
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final access = crateApiAccessAccessView();
        if (access.target?.connectionId != connectionId) {
          return RemoteSubmitOutcomeView(
            navigation: defaultNav,
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final reason = access.target?.unavailableReason;
        if (reason == null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: RemoteSubmitErrorView.remote(
            error: crateApiRemoteRemoteErrorForUnavailable(reason: reason),
          ),
          clearCredentials: true,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
      case RemoteSubmitKindView_ConnectDropbox():
        if (cancelled) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: true,
          );
        }
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged && folder != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: folder!.connectionId,
                browseFolder: folder!.folderPath,
              )
            : addedId != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: addedId,
                browseFolder: '/',
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_ReauthorizeDropbox(
        :final connectionId,
        :final fromBrowser,
        :final browseFolder,
      ):
        if (cancelled) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: true,
          );
        }
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav =
            fromBrowser &&
                (reauthorizedId != null ||
                    updatedId != null ||
                    connectionsChanged)
            ? RemoteSubmitNavigationView.browser(
                connectionId: connectionId,
                browseFolder: browseFolder,
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_BrowseFolder(
        :final connectionId,
        :final folderPath,
      ):
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged
            ? RemoteSubmitNavigationView.browser(
                connectionId: folder?.connectionId ?? connectionId,
                browseFolder: folder?.folderPath ?? folderPath,
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_OpenVault():
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        if (vaultOpened) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final access = crateApiAccessAccessView();
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: access.issue == null
              ? null
              : RemoteSubmitErrorView.accessIssue(
                  issue: access.issue!,
                  unavailableReason: access.target?.unavailableReason,
                ),
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
      case RemoteSubmitKindView_RecoverAccess(:final action):
        final access = crateApiAccessAccessView();
        final reason = access.target?.unavailableReason;
        final recovered =
            reauthorizedId != null ||
            vaultOpened ||
            (action == AccessIntentKind.openOfflineCache &&
                access.target != null &&
                reason == null);
        if (recovered) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final err = reason != null
            ? crateApiRemoteRemoteErrorForUnavailable(reason: reason)
            : remoteError;
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: err == null ? null : RemoteSubmitErrorView.remote(error: err),
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
    }
  }

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() {
    connectionReads++;
    return dropboxEnabled
        ? connections
        : connections
              .where(
                (connection) => connection.kind != ConnectionKindView.dropbox,
              )
              .toList();
  }

  @override
  RemoteBrowseView? crateApiRemoteRemoteBrowse() => folder;

  @override
  Future<CommandResultView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) async {
    folderRequests.add((connectionId: connectionId, folderPath: folderPath));
    if (browseReplyRemote != null) return browseReplyRemote!(folderPath);
    folder = RemoteBrowseView(
      connectionId: connectionId,
      folderPath: folderPath,
      entries: folderPath == '/'
          ? const [
              RemoteEntryView(
                path: '/团队',
                displayName: '团队',
                kind: RemoteEntryKindView.folder,
              ),
            ]
          : const [
              RemoteEntryView(
                path: '/团队/凭据',
                displayName: '凭据',
                kind: RemoteEntryKindView.folder,
              ),
              RemoteEntryView(
                path: '/团队/Synthetic.kdbx',
                displayName: 'Synthetic.kdbx',
                kind: RemoteEntryKindView.vault,
                fileId: 'file-synthetic-stable',
              ),
            ],
    );
    return remoteEvents([const EventView.remoteBrowseChanged()]);
  }

  @override
  Future<CommandResultView> crateApiRemoteAddWebdavConnection({
    required String displayName,
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    additions.add((
      displayName: displayName,
      baseUrl: baseUrl,
      username: username,
    ));
    submittedSyntheticCredential = password == 'synthetic-credential';
    if (addReply != null) return addReply!();
    const addedId = 'dav-added-synthetic';
    connections = [
      ...connections,
      ConnectionSummaryView(
        id: addedId,
        kind: ConnectionKindView.webDav,
        displayName: displayName,
      ),
    ];
    folder = const RemoteBrowseView(
      connectionId: addedId,
      folderPath: '/',
      entries: [
        RemoteEntryView(
          path: '/团队',
          displayName: '团队',
          kind: RemoteEntryKindView.folder,
        ),
      ],
    );
    return remoteEvents([
      const EventView.connectionsChanged(),
      const EventView.connectionAdded(id: addedId),
      const EventView.remoteBrowseChanged(),
    ]);
  }

  @override
  Future<CommandResultView> crateApiRemoteUpdateWebdavCredentials({
    required String connectionId,
    required String username,
    required String password,
  }) async {
    updates.add((connectionId: connectionId, username: username));
    submittedSyntheticCredential = password == 'synthetic-credential';
    return updateReply?.call() ??
        remoteEvents([
          const EventView.connectionsChanged(),
          EventView.connectionUpdated(id: connectionId),
          EventView.remoteReauthorized(id: connectionId),
        ]);
  }

  @override
  Future<CommandResultView> crateApiRemoteReauthorizeDropboxConnection({
    required String connectionId,
  }) async {
    reauthorizations.add(connectionId);
    return dropboxReply?.call() ??
        remoteEvents([const EventView.dropboxAuthCancelled()]);
  }

  @override
  Future<CommandResultView> crateApiRemoteDeleteConnection({
    required String connectionId,
  }) async {
    deletions.add(connectionId);
    return deleteReply?.call() ??
        remoteEvents([const EventView.connectionsChanged()]);
  }

  @override
  Future<CommandResultView> crateApiRemoteOpenRemoteVault({
    required String connectionId,
    required String path,
    String? fileId,
    required BigInt nowMs,
  }) async {
    opens.add((
      connectionId: connectionId,
      path: path,
      fileId: fileId,
      nowMs: nowMs,
    ));
    if (openReply != null) return openReply!();
    recent = [
      remoteVault(
        sourceKind: connectionId == syntheticWebdav.id
            ? VaultSourceKindView.webDav
            : VaultSourceKindView.dropbox,
      ),
    ];
    startup = syntheticRemoteVault.id;
    return remoteEvents([
      const EventView.remoteVaultOpened(id: 'remote-synthetic'),
    ]);
  }
}
