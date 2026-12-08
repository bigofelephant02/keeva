// Synthetic bridge projections. Rust tests own remote validation and storage.
import 'dart:async';

import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';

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
);

ReplyView remoteEvents(List<EventView> events) =>
    ReplyView(changed: true, effects: const [], events: events);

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
  FutureOr<ReplyView> Function()? addReply;
  FutureOr<ReplyView> Function()? updateReply;
  FutureOr<ReplyView> Function()? dropboxReply;
  FutureOr<ReplyView> Function()? deleteReply;
  FutureOr<ReplyView> Function(String)? browseReplyRemote;
  FutureOr<ReplyView> Function()? openReply;
  FutureOr<ReplyView> Function(AccessIntent)? accessReply;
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
  Future<ReplyView> crateApiAccessSubmitAccessAt({
    required AccessIntent intent,
    required BigInt nowMs,
  }) async {
    final reply = await super.crateApiAccessSubmitAccessAt(
      intent: intent,
      nowMs: nowMs,
    );
    return accessReply?.call(intent) ?? reply;
  }

  @override
  AccessView crateApiAccessAccessView() {
    final view = super.crateApiAccessAccessView();
    return AccessView(
      biometric: view.biometric,
      phase: view.phase,
      target: view.target,
      recent: view.recent,
      actions: projectedActions ?? view.actions,
      issue: view.issue,
    );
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
  Future<ReplyView> crateApiRemoteBrowseRemoteFolder({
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
  Future<ReplyView> crateApiRemoteAddWebdavConnection({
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
    connections = [
      ...connections,
      ConnectionSummaryView(
        id: 'dav-added-synthetic',
        kind: ConnectionKindView.webDav,
        displayName: displayName,
      ),
    ];
    folder = const RemoteBrowseView(
      connectionId: 'dav-added-synthetic',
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
      const EventView.remoteBrowseChanged(),
    ]);
  }

  @override
  Future<ReplyView> crateApiRemoteUpdateWebdavCredentials({
    required String connectionId,
    required String username,
    required String password,
  }) async {
    updates.add((connectionId: connectionId, username: username));
    submittedSyntheticCredential = password == 'synthetic-credential';
    return updateReply?.call() ??
        remoteEvents([const EventView.connectionsChanged()]);
  }

  @override
  Future<ReplyView> crateApiRemoteBeginDropboxAuth() async {
    dropboxAuthRequests++;
    return dropboxReply?.call() ??
        remoteEvents([const EventView.dropboxAuthCancelled()]);
  }

  @override
  Future<ReplyView> crateApiRemoteReauthorizeDropboxConnection({
    required String connectionId,
  }) async {
    reauthorizations.add(connectionId);
    return dropboxReply?.call() ??
        remoteEvents([const EventView.dropboxAuthCancelled()]);
  }

  @override
  Future<ReplyView> crateApiRemoteDeleteConnection({
    required String connectionId,
  }) async {
    deletions.add(connectionId);
    return deleteReply?.call() ??
        remoteEvents([const EventView.connectionsChanged()]);
  }

  @override
  Future<ReplyView> crateApiRemoteOpenRemoteVault({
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
    return changed;
  }

  @override
  Future<ReplyView> crateApiRemoteOpenOfflineCache({
    required String vaultId,
    required BigInt nowMs,
  }) async {
    offlineOpens.add((vaultId: vaultId, nowMs: nowMs));
    return changed;
  }
}
