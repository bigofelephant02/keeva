// Flutter navigation, focus and intent forwarding only; all data is synthetic.
import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/remote_sources.dart';
import 'package:keeva/pages/native_menu.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/pages/access_feedback.dart';
import 'package:keeva/pages/vault_info_panel.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/remote_fixture.dart';

import 'support/remote_harness.dart';
import 'support/workspace_harness.dart' show searchWorkspace;

void main() {
  final api = RemoteFixture();
  RustLib.initMock(api: api);
  setUp(api.resetRemote);

  VaultSummary localVault(String id, String name) => VaultSummary(
    id: id,
    sourceKind: VaultSourceKindView.local,
    displayName: name,
    fileName: '$name.kdbx',
    directory: '/synthetic',
    kdbxMinor: 1,
    readOnly: false,
    canRevealInFileManager: true,
  );

  Future<void> fillWebdav(
    WidgetTester tester, {
    bool reauthorize = false,
  }) async {
    if (!reauthorize) {
      await tester.enterText(remoteKey('webdav-name'), '合成 WebDAV');
      await tester.enterText(
        remoteKey('webdav-url'),
        'https://dav.example.test/vaults/',
      );
    }
    await tester.enterText(remoteKey('webdav-username'), 'synthetic-user');
    await tester.enterText(
      remoteKey('webdav-password'),
      'synthetic-credential',
    );
  }

  for (final compact in [false, true]) {
    testWidgets('busy WebDAV rejects every dismissal compact=$compact', (
      tester,
    ) async {
      await mountRemoteShell(
        tester,
        api,
        size: compact ? const Size(390, 760) : const Size(1036, 690),
      );
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-webdav');
      await fillWebdav(tester);
      final pending = Completer<CommandResultView>();
      api.addReply = () => pending.future;
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(remoteEvents([]));
      });
      await tester.ensureVisible(remoteKey('webdav-submit'));
      await tester.tap(remoteKey('webdav-submit'));
      await tester.pump();
      if (!compact) {
        expect(
          tester.widget<KIconAction>(remoteKey('remote-close')).onPressed,
          isNull,
        );
        expect(
          tester.widget<KButton>(remoteKey('webdav-cancel')).onPressed,
          isNull,
        );
      } else {
        await tester.fling(find.text('添加 WebDAV'), const Offset(0, 160), 1000);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(RemoteSourcesPanel), findsOneWidget);
      }
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(RemoteSourcesPanel),
        findsOneWidget,
        reason: 'busy task rejects backdrop dismissal',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(RemoteSourcesPanel),
        findsOneWidget,
        reason: 'busy task rejects Escape',
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(RemoteSourcesPanel),
        findsOneWidget,
        reason: 'busy task rejects system back',
      );
      pending.complete(remoteEvents([]));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(RemoteSourcesPanel), findsNothing);
    });
  }

  testWidgets('busy delete rejects cancel Escape and system back', (
    tester,
  ) async {
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tapRemote(tester, 'more-dav-synthetic');
    await tapRemote(tester, 'delete-dav-synthetic');
    final pending = Completer<CommandResultView>();
    api.deleteReply = () => pending.future;
    addTearDown(() {
      if (!pending.isCompleted) pending.complete(remoteEvents([]));
    });
    await tester.tap(remoteKey('delete-connection-confirm'));
    await tester.pump();
    await tester.tap(remoteKey('delete-connection-cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      remoteKey('remote-delete'),
      findsOneWidget,
      reason: 'delete remains until reply arrives',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(remoteKey('remote-delete'), findsOneWidget);
    pending.complete(
      remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.storage),
      ]),
    );
    await tester.pumpAndSettle();
    await tapRemote(tester, 'delete-connection-cancel');
    expect(remoteKey('remote-delete'), findsNothing);
  });

  for (final error in [
    RemoteErrorView.invalidUrl,
    RemoteErrorView.insecureTransport,
    RemoteErrorView.invalidConnection,
    RemoteErrorView.authExpired,
  ]) {
    testWidgets('WebDAV ${error.name} appears in one field only', (
      tester,
    ) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-webdav');
      await fillWebdav(tester);
      api.addReply = () =>
          remoteEvents([EventView.connectionFailed(error: error)]);
      await tapRemote(tester, 'webdav-submit');
      final fields = tester
          .widgetList<KField>(find.byType(KField))
          .where((field) => field.error != null)
          .toList();
      expect(
        fields,
        hasLength(1),
        reason: 'one validation error has one presentation owner',
      );
      expect(
        find.byType(KRemoteStatus),
        findsNothing,
        reason: 'field error must not repeat below form',
      );
      if (error == RemoteErrorView.authExpired) {
        expect(fields.single.fieldKey, const Key('webdav-password'));
        expect(fields.single.error, '请检查用户名和密码');
      }
      expect(find.byType(KStatusToast), findsNothing);
    });
  }

  testWidgets('compact standalone WebDAV reauthorization has a safe cancel', (
    tester,
  ) async {
    api.recent = [
      remoteVault(
        sourceKind: VaultSourceKindView.webDav,
        reason: UnavailableReasonView.authExpired,
      ),
    ];
    api.recovery = [AccessIntentKind.reauthorize];
    await mountRemoteShell(tester, api, size: const Size(390, 760));
    await tapRemote(tester, 'reauthorize');
    expect(remoteKey('remote-back'), findsNothing);
    expect(remoteKey('webdav-cancel'), findsOneWidget);
    await fillWebdav(tester, reauthorize: true);
    await tapRemote(tester, 'webdav-cancel');
    expect(find.byType(RemoteSourcesPanel), findsNothing);
    expect(api.updates, isEmpty);
    expect(api.additions, isEmpty);
  });

  testWidgets('WebDAV failure preserves draft and success clears credentials', (
    tester,
  ) async {
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tapRemote(tester, 'add-webdav');
    expect(remoteInput(tester, 'webdav-name').focusNode.hasFocus, isTrue);
    await fillWebdav(tester);
    final pending = Completer<CommandResultView>();
    api.addReply = () => pending.future;
    await tester.ensureVisible(remoteKey('webdav-submit'));
    await tester.tap(remoteKey('webdav-submit'));
    await tester.pump();
    expect(api.additions, [
      (
        displayName: '合成 WebDAV',
        baseUrl: 'https://dav.example.test/vaults/',
        username: 'synthetic-user',
      ),
    ]);
    expect(api.submittedSyntheticCredential, isTrue);
    expect(
      tester.widget<KButton>(remoteKey('webdav-submit')).onPressed,
      isNull,
    );
    expect(
      tester.widget<KButton>(remoteKey('webdav-cancel')).onPressed,
      isNull,
    );
    expect(remoteInput(tester, 'webdav-password').readOnly, isTrue);
    pending.complete(
      remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.invalidUrl),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      remoteInput(tester, 'webdav-password').controller.text.isNotEmpty,
      isTrue,
    );
    expect(
      remoteInput(tester, 'webdav-username').controller.text.isNotEmpty,
      isTrue,
    );
    final urlField = tester.widget<KField>(
      find
          .ancestor(of: remoteKey('webdav-url'), matching: find.byType(KField))
          .first,
    );
    expect(
      urlField.error,
      isNotNull,
      reason: 'Core invalidUrl maps to URL field feedback',
    );
    api.addReply = null;
    await tapRemote(tester, 'webdav-submit');
    expect(api.additions, hasLength(2));
    expect(api.folderRequests, isEmpty);
    expect(remoteKey('remote-browser'), findsOneWidget);
    expect(remoteKey('remote-entry-/团队'), findsOneWidget);
    await tapRemote(tester, 'remote-back');
    await tapRemote(tester, 'add-webdav');
    expect(
      remoteInput(tester, 'webdav-username').controller.text.isEmpty,
      isTrue,
    );
    expect(
      remoteInput(tester, 'webdav-password').controller.text.isEmpty,
      isTrue,
    );
  });

  testWidgets(
    'WebDAV cancel clears credentials and manager close restores entry focus',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-webdav');
      await fillWebdav(tester);
      await tapRemote(tester, 'webdav-cancel');
      expect(api.additions, isEmpty);
      await tapRemote(tester, 'add-webdav');
      expect(
        remoteInput(tester, 'webdav-password').controller.text.isEmpty,
        isTrue,
      );
      expect(
        remoteInput(tester, 'webdav-username').controller.text.isEmpty,
        isTrue,
      );
      await tapRemote(tester, 'remote-close');
      expect(remoteButtonFocused(tester, 'open'), isTrue);
    },
  );

  testWidgets(
    'delete confirmation starts on cancel and Busy keeps connection',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'more-dav-synthetic');
      await tapRemote(tester, 'delete-dav-synthetic');
      expect(remoteButtonFocused(tester, 'delete-connection-cancel'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(api.deletions, isEmpty);
      expect(
        tester
            .widget<KIconAction>(remoteKey('more-dav-synthetic'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await tapRemote(tester, 'more-dav-synthetic');
      await tapRemote(tester, 'delete-dav-synthetic');
      api.deleteReply = () => remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.busy),
      ]);
      await tapRemote(tester, 'delete-connection-confirm');
      expect(api.deletions, ['dav-synthetic']);
      expect(
        api.connections.map((connection) => connection.id),
        contains('dav-synthetic'),
      );
      expect(
        tester
            .widget<KButton>(remoteKey('delete-connection-confirm'))
            .onPressed,
        isNotNull,
      );
      await tapRemote(tester, 'delete-connection-cancel');
      expect(
        tester
            .widget<KIconAction>(remoteKey('more-dav-synthetic'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await tapRemote(tester, 'connection-dav-synthetic');
      expect(api.folderRequests.single.connectionId, 'dav-synthetic');
    },
  );

  testWidgets(
    'Dropbox unconfigured reports Core error and cancellation preserves task',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      api.dropboxReply = () => remoteEvents([
        const EventView.connectionFailed(
          error: RemoteErrorView.dropboxNotConfigured,
        ),
      ]);
      await tapRemote(tester, 'add-dropbox');
      expect(api.dropboxAuthRequests, 1);
      expect(api.connections, hasLength(2));
      expect(
        tester.widget<KRemoteStatus>(find.byType(KRemoteStatus)).message,
        remoteErrorText(RemoteErrorView.dropboxNotConfigured),
      );
      final pending = Completer<CommandResultView>();
      api.dropboxReply = () => pending.future;
      await tester.ensureVisible(remoteKey('add-dropbox'));
      await tester.tap(remoteKey('add-dropbox'));
      await tester.pump();
      expect(api.dropboxAuthRequests, 2);
      expect(remoteKey('add-dropbox-loading'), findsOneWidget);
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: remoteKey('add-dropbox'),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: remoteKey('add-webdav'),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
      pending.complete(remoteEvents([const EventView.dropboxAuthCancelled()]));
      await tester.pumpAndSettle();
      expect(
        find.byType(KStatusToast),
        findsNothing,
        reason: 'OAuth cancellation is not an error',
      );
      expect(remoteKey('add-dropbox-loading'), findsNothing);
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: remoteKey('add-dropbox'),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isFalse,
      );
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: remoteKey('add-webdav'),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isFalse,
      );
      await tapRemote(tester, 'connection-dropbox-synthetic');
      expect(api.folderRequests.single, (
        connectionId: 'dropbox-synthetic',
        folderPath: '/',
      ));
    },
  );

  testWidgets(
    'WebDAV recovery updates same identity and does not add or reopen a file',
    (tester) async {
      api.recent = [
        remoteVault(
          sourceKind: VaultSourceKindView.webDav,
          reason: UnavailableReasonView.authExpired,
        ),
      ];
      api.recovery = [AccessIntentKind.reauthorize];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'reauthorize');
      expect(remoteInput(tester, 'webdav-username').focusNode.hasFocus, isTrue);
      expect(
        remoteKey('webdav-url'),
        findsNothing,
        reason: 'Reauthorization cannot alter original URL',
      );
      await fillWebdav(tester, reauthorize: true);
      api.updateReply = () => remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.authExpired),
      ]);
      await tapRemote(tester, 'webdav-submit');
      expect(api.updates, [
        (connectionId: 'dav-synthetic', username: 'synthetic-user'),
      ]);
      expect(api.additions, isEmpty);
      expect(
        remoteInput(tester, 'webdav-password').controller.text.isNotEmpty,
        isTrue,
      );
      api.updateReply = () {
        api.recent = [remoteVault(sourceKind: VaultSourceKindView.webDav)];
        api.startup = 'remote-synthetic';
        return remoteEvents([
          const EventView.connectionsChanged(),
          const EventView.connectionUpdated(id: 'dav-synthetic'),
          const EventView.remoteReauthorized(id: 'dav-synthetic'),
        ]);
      };
      await tapRemote(tester, 'webdav-submit');
      expect(api.updates.map((update) => update.connectionId), [
        'dav-synthetic',
        'dav-synthetic',
      ]);
      expect(
        api.submitted(AccessIntentKind.retry),
        isEmpty,
        reason: 'Core continues recovery without a second retry click',
      );
      expect(remoteInput(tester, 'password').focusNode.hasFocus, isTrue);
      await tester.enterText(remoteKey('password'), 'synthetic-unlock');
      await tapRemote(tester, 'unlock');
      expect(api.submitted(AccessIntentKind.unlockWithPassword), [
        'remote-synthetic',
      ]);
    },
  );

  testWidgets(
    'Dropbox recovery keeps same identity and cancellation gives no toast',
    (tester) async {
      api.recent = [remoteVault(reason: UnavailableReasonView.authExpired)];
      api.recovery = [AccessIntentKind.reauthorize];
      api.accessReply = (_) =>
          remoteEvents([const EventView.dropboxAuthCancelled()]);
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'reauthorize');
      expect(api.submitted(AccessIntentKind.reauthorize), ['remote-synthetic']);
      expect(api.accessTimes, [BigInt.from(424242)]);
      expect(api.dropboxAuthRequests, 0);
      expect(api.additions, isEmpty);
      expect(api.submitted(AccessIntentKind.openFile), isEmpty);
      expect(find.byType(KStatusToast), findsNothing);
      await tapRemote(tester, 'reauthorize');
      expect(api.submitted(AccessIntentKind.reauthorize), [
        'remote-synthetic',
        'remote-synthetic',
      ]);
    },
  );

  for (final reason in [
    UnavailableReasonView.authExpired,
    UnavailableReasonView.networkUnavailable,
  ]) {
    for (final includeDisabledCache in [false, true]) {
      testWidgets(
        '${reason.name} does not invent absent or disabled recovery actions cache=$includeDisabledCache',
        (tester) async {
          api.recent = [remoteVault(reason: reason)];
          api.projectedActions = [
            const AccessAction(
              kind: AccessIntentKind.retry,
              id: 'remote-synthetic',
              enabled: true,
            ),
            if (includeDisabledCache)
              const AccessAction(
                kind: AccessIntentKind.openOfflineCache,
                id: 'remote-synthetic',
                enabled: false,
              ),
          ];
          await mountRemoteShell(tester, api);
          expect(remoteKey('reauthorize'), findsNothing);
          expect(remoteKey('offline-cache'), findsNothing);
          await tapRemote(tester, 'retry');
          expect(api.submitted(AccessIntentKind.retry), ['remote-synthetic']);
          expect(api.accessTimes, [BigInt.from(424242)]);
        },
      );
    }
  }

  testWidgets(
    'remote browse failure never applies previous connection entries to new identity',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'connection-dav-synthetic');
      await tapRemote(tester, 'remote-entry-/团队');
      await tapRemote(tester, 'remote-back');
      api.browseReplyRemote = (_) => remoteEvents([
        const EventView.remoteBrowseFailed(
          error: RemoteErrorView.networkUnavailable,
        ),
      ]);
      await tapRemote(tester, 'connection-dropbox-synthetic');
      expect(api.folderRequests.last.connectionId, 'dropbox-synthetic');
      expect(
        remoteKey('remote-entry-/团队/Synthetic.kdbx'),
        findsNothing,
        reason: 'DAV projection cannot become Dropbox open identity',
      );
      expect(
        tester.widget<KRemoteBrowser>(find.byType(KRemoteBrowser)).view,
        isNull,
      );
      expect(api.opens, isEmpty);
      api.browseReplyRemote = null;
      await tapRemote(tester, 'remote-retry');
      await tapRemote(tester, 'remote-entry-/团队');
      await tapRemote(tester, 'remote-entry-/团队/Synthetic.kdbx');
      expect(api.opens.single.connectionId, 'dropbox-synthetic');
      expect(api.opens.single.fileId, 'file-synthetic-stable');
    },
  );

  testWidgets('immediate WebDAV bridge error preserves credentials for retry', (
    tester,
  ) async {
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tapRemote(tester, 'add-webdav');
    await fillWebdav(tester);
    api.addReply = () => throw RemoteErrorView.networkUnavailable;
    await tapRemote(tester, 'webdav-submit');
    expect(api.additions, hasLength(1));
    expect(
      remoteInput(tester, 'webdav-password').controller.text.isNotEmpty,
      isTrue,
    );
    expect(
      tester.widget<KButton>(remoteKey('webdav-submit')).onPressed,
      isNotNull,
    );
    api.addReply = null;
    await tapRemote(tester, 'webdav-submit');
    expect(api.additions, hasLength(2));
    expect(api.folderRequests, isEmpty);
    expect(remoteKey('remote-browser'), findsOneWidget);
    expect(remoteKey('remote-entry-/团队'), findsOneWidget);
  });

  testWidgets(
    'offline workspace preserves browse search and copy but removes writes',
    (tester) async {
      api.recent = [remoteVault(readOnly: true)];
      api.workspaceWriteRestriction = WriteRestrictionView.offlineCache;
      api.workspaceQueries.clear();
      api.copiedFields.clear();
      await mountRemoteShell(
        tester,
        api,
        size: const Size(1280, 800),
        unlocked: true,
      );
      expect(remoteKey('offline-banner'), findsNothing);
      expect(remoteKey('offline-pill'), findsOneWidget);
      await tapRemote(tester, 'offline-pill');
      expect(find.text('离线缓存（只读）· 无法连接远端，暂不可编辑'), findsOneWidget);
      expect(remoteKey('offline-pill-retry'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(remoteKey('workspace-new-entry'), findsNothing);
      expect(remoteKey('workspace-new-group'), findsNothing);
      await searchWorkspace(tester, 'synthetic');
      expect(api.workspaceQueries.last.query, 'synthetic');
      await tapRemote(tester, 'entry-synthetic');
      expect(remoteKey('workspace-edit-entry'), findsNothing);
      expect(
        remoteKey('workspace-entry-actions'),
        findsNothing,
        reason: 'Read-only removes delete and move commands',
      );
      expect(remoteKey('workspace-draft-save'), findsNothing);
      await tapRemote(tester, 'workspace-favorite');
      expect(api.favoriteRequests, [('synthetic', false)]);
      await tapRemote(tester, 'copy-Password');
      expect(api.copiedFields, [('synthetic', 'Password')]);
      await tapRemote(tester, 'workspace-library-info');
      final info = tester.widget<VaultInfoPanel>(find.byType(VaultInfoPanel));
      expect(info.vault.sourceKind, VaultSourceKindView.dropbox);
      expect(info.vault.connectionId, 'dropbox-synthetic');
      expect(info.vault.sourceLabel, '合成 Dropbox');
      expect(info.writeRestriction, WriteRestrictionView.offlineCache);
      expect(info.status, '离线缓存 · 只读');
    },
  );

  testWidgets(
    'narrow enlarged remote task keeps fields aligned and actions reachable',
    (tester) async {
      await mountRemoteShell(
        tester,
        api,
        size: const Size(320, 740),
        textScale: 1.3,
      );
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-webdav');
      expect(remoteKey('webdav-cancel'), findsNothing);
      await fillWebdav(tester);
      api.addReply = () => remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.invalidUrl),
      ]);
      await tapRemote(tester, 'webdav-submit');
      final name = tester.getRect(remoteKey('webdav-name'));
      final url = tester.getRect(remoteKey('webdav-url'));
      final username = tester.getRect(remoteKey('webdav-username'));
      final password = tester.getRect(remoteKey('webdav-password'));
      final submit = tester.getRect(remoteKey('webdav-submit'));
      expect(name.left, url.left);
      expect(url.left, username.left);
      expect(username.left, password.left);
      expect(name.width, password.width);
      expect(submit.left, lessThanOrEqualTo(password.left));
      expect(submit.right, greaterThanOrEqualTo(password.right));
      expect(name.left, greaterThanOrEqualTo(0));
      expect(submit.right, lessThanOrEqualTo(tester.view.physicalSize.width));
      expect(submit.top, greaterThanOrEqualTo(password.bottom));
      expect(tester.takeException(), isNull);
      await tapRemote(tester, 'remote-back');
      await tapRemote(tester, 'connection-dav-synthetic');
      await tapRemote(tester, 'remote-entry-/团队');
      await tapRemote(tester, 'remote-entry-/团队/凭据');
      await tapRemote(tester, 'remote-breadcrumb-/团队');
      expect(api.folderRequests.last.folderPath, '/团队');
      expect(tester.takeException(), isNull);
      expect(remoteKey('remote-close'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(api.opens, isEmpty);
      expect(remoteButtonFocused(tester, 'open'), isTrue);
    },
  );

  for (final connection in [syntheticWebdav, syntheticDropbox]) {
    testWidgets(
      'browser auth recovery preserves ${connection.kind.name} connection identity',
      (tester) async {
        await mountRemoteShell(tester, api);
        await tapRemote(tester, 'open');
        api.browseReplyRemote = (_) => remoteEvents([
          const EventView.remoteBrowseFailed(
            error: RemoteErrorView.authExpired,
          ),
        ]);
        await tapRemote(tester, 'connection-${connection.id}');
        expect(
          remoteKey('remote-retry'),
          findsNothing,
          reason: 'Authorization failure is not a network retry',
        );
        await tapRemote(tester, 'reauthorize');
        if (connection.kind == ConnectionKindView.webDav) {
          expect(
            remoteInput(tester, 'webdav-username').focusNode.hasFocus,
            isTrue,
          );
          await fillWebdav(tester, reauthorize: true);
          api.updateReply = () => remoteEvents([
            const EventView.connectionsChanged(),
            EventView.connectionUpdated(id: connection.id),
            EventView.remoteReauthorized(id: connection.id),
          ]);
          api.browseReplyRemote = null;
          await tapRemote(tester, 'webdav-submit');
          expect(api.updates.single.connectionId, connection.id);
          expect(api.folderRequests.last.connectionId, connection.id);
        } else {
          expect(api.reauthorizations, [connection.id]);
          expect(api.dropboxAuthRequests, 0);
          expect(find.byType(KStatusToast), findsNothing);
        }
        expect(api.additions, isEmpty);
        expect(api.submitted(AccessIntentKind.openFile), isEmpty);
      },
    );
  }

  testWidgets(
    'credential save does not declare online recovery before Core verification',
    (tester) async {
      api.recent = [
        remoteVault(
          sourceKind: VaultSourceKindView.webDav,
          reason: UnavailableReasonView.authExpired,
        ),
      ];
      api.recovery = [AccessIntentKind.reauthorize];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'reauthorize');
      await fillWebdav(tester, reauthorize: true);
      api.updateReply = () {
        api.recent = [
          remoteVault(
            sourceKind: VaultSourceKindView.webDav,
            reason: UnavailableReasonView.networkUnavailable,
          ),
        ];
        api.startup = 'remote-synthetic';
        api.recovery = [
          AccessIntentKind.retry,
          AccessIntentKind.openOfflineCache,
        ];
        return remoteEvents([
          const EventView.connectionsChanged(),
          const EventView.connectionUpdated(id: 'dav-synthetic'),
        ]);
      };
      await tapRemote(tester, 'webdav-submit');
      expect(api.updates.single.connectionId, 'dav-synthetic');
      expect(
        remoteKey('password'),
        findsNothing,
        reason: 'Saved credential is not an online vault',
      );
      expect(remoteKey('webdav-submit'), findsNothing);
      final panel = find.byType(RemoteSourcesPanel);
      final retry = find.descendant(of: panel, matching: remoteKey('retry'));
      final offline = find.descendant(
        of: panel,
        matching: remoteKey('offline-cache'),
      );
      expect(tester.widget<KButton>(offline).onPressed, isNotNull);
      final pending = Completer<CommandResultView>();
      api.accessReply = (_) => pending.future;
      addTearDown(() {
        if (!pending.isCompleted) pending.complete(remoteEvents([]));
      });
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      expect(tester.widget<KButton>(retry).busy, isTrue);
      expect(
        tester.widget<KButton>(offline).busy,
        isFalse,
        reason: 'only clicked recovery action spins',
      );
      expect(tester.widget<KButton>(offline).onPressed, isNull);
      pending.complete(remoteEvents([]));
      await tester.pumpAndSettle();
      expect(tester.widget<KButton>(retry).busy, isFalse);
      expect(api.submitted(AccessIntentKind.retry), ['remote-synthetic']);
      expect(api.accessTimes, [BigInt.from(424242)]);
      final offlinePending = Completer<CommandResultView>();
      api.accessReply = (_) => offlinePending.future;
      addTearDown(() {
        if (!offlinePending.isCompleted) {
          offlinePending.complete(remoteEvents([]));
        }
      });
      await tester.ensureVisible(offline);
      await tester.tap(offline);
      await tester.pump();
      expect(tester.widget<KButton>(offline).busy, isTrue);
      expect(tester.widget<KButton>(retry).busy, isFalse);
      expect(tester.widget<KButton>(retry).onPressed, isNull);
      offlinePending.complete(remoteEvents([]));
      await tester.pumpAndSettle();
      expect(tester.widget<KButton>(offline).busy, isFalse);
      expect(api.submitted(AccessIntentKind.openOfflineCache), [
        'remote-synthetic',
      ]);
    },
  );

  test('host forwards remote identities and uses its injected clock', () async {
    const platform = RemoteTestPlatform();
    final host = EffectHost(platform, clock: () => BigInt.from(424242));
    addTearDown(host.dispose);
    await host.submitAccessIntent(
      const AccessIntent(kind: AccessIntentKind.retry, id: 'remote-synthetic'),
    );
    await host.openRemoteVaultAt(
      connectionId: 'dropbox-synthetic',
      path: '/团队/Synthetic.kdbx',
      fileId: 'file-synthetic-stable',
    );
    await host.submitAccessIntent(
      const AccessIntent(
        kind: AccessIntentKind.openOfflineCache,
        id: 'remote-synthetic',
      ),
    );
    expect(api.submitted(AccessIntentKind.retry), ['remote-synthetic']);
    expect(api.opens, [
      (
        connectionId: 'dropbox-synthetic',
        path: '/团队/Synthetic.kdbx',
        fileId: 'file-synthetic-stable',
        nowMs: BigInt.from(424242),
      ),
    ]);
    expect(api.submitted(AccessIntentKind.openOfflineCache), [
      'remote-synthetic',
    ]);
    expect(api.accessTimes, [BigInt.from(424242), BigInt.from(424242)]);
  });

  testWidgets('offline recovery forwards Core available action and host time', (
    tester,
  ) async {
    api.recent = [
      remoteVault(reason: UnavailableReasonView.networkUnavailable),
    ];
    api.projectedActions = const [
      AccessAction(
        kind: AccessIntentKind.openOfflineCache,
        id: 'remote-synthetic',
        enabled: true,
      ),
    ];
    await mountRemoteShell(tester, api);
    expect(
      remoteKey('retry'),
      findsNothing,
      reason: 'Core omitted retry; UI must not invent it',
    );
    await tapRemote(tester, 'offline-cache');
    expect(api.submitted(AccessIntentKind.openOfflineCache), [
      'remote-synthetic',
    ]);
    expect(api.accessTimes, [BigInt.from(424242)]);
  });

  testWidgets(
    'connection selection forwards its identity and navigates into root',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      expect(api.connectionReads, greaterThan(0));
      await tapRemote(tester, 'connection-dav-synthetic');
      expect(api.folderRequests, [
        (connectionId: 'dav-synthetic', folderPath: '/'),
      ]);
      await tapRemote(tester, 'remote-entry-/团队');
      expect(api.folderRequests.last, (
        connectionId: 'dav-synthetic',
        folderPath: '/团队',
      ));
      await tapRemote(tester, 'remote-entry-/团队/凭据');
      expect(api.folderRequests.last, (
        connectionId: 'dav-synthetic',
        folderPath: '/团队/凭据',
      ));
      await tapRemote(tester, 'remote-breadcrumb-/团队');
      expect(api.folderRequests.last, (
        connectionId: 'dav-synthetic',
        folderPath: '/团队',
      ));
      await tapRemote(tester, 'remote-root');
      expect(api.folderRequests.last, (
        connectionId: 'dav-synthetic',
        folderPath: '/',
      ));
      await tapRemote(tester, 'remote-entry-/团队');
      await tapRemote(tester, 'remote-entry-/团队/Synthetic.kdbx');
      expect(api.opens, [
        (
          connectionId: 'dav-synthetic',
          path: '/团队/Synthetic.kdbx',
          fileId: 'file-synthetic-stable',
          nowMs: BigInt.from(424242),
        ),
      ]);
      expect(remoteInput(tester, 'password').focusNode.hasFocus, isTrue);
      expect(remoteKey('remote-keyfile-hint'), findsNothing);
      await tester.enterText(remoteKey('password'), 'synthetic-unlock');
      await tapRemote(tester, 'unlock');
      expect(api.submitted(AccessIntentKind.unlockWithPassword), [
        'remote-synthetic',
      ]);
      expect(api.accessTimes, [BigInt.from(424242)]);
    },
  );

  testWidgets(
    'empty state in unified open shows local group and provider group; connected state keeps connections and provider group visible',
    (tester) async {
      api.connections = [];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      expect(find.text('暂无远端连接'), findsNothing);
      expect(find.text('选择一个远端服务开始连接'), findsNothing);
      expect(find.byType(KRemoteGroup), findsNWidgets(2));
      expect(remoteKey('open-local-file'), findsOneWidget);
      expect(remoteKey('remote-add-menu'), findsNothing);
      expect(remoteKey('add-dropbox'), findsOneWidget);
      expect(remoteKey('add-webdav'), findsOneWidget);
      expect(remoteKey('dropbox-app-key-settings'), findsNothing);

      final pending = Completer<CommandResultView>();
      api.dropboxReply = () => pending.future;
      await tester.tap(remoteKey('add-dropbox'));
      await tester.pump();
      expect(api.dropboxAuthRequests, 1);
      pending.complete(remoteEvents([const EventView.dropboxAuthCancelled()]));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      api.resetRemote();
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      expect(remoteKey('open-local-file'), findsOneWidget);
      expect(find.byType(KRemoteGroup), findsNWidgets(3));
      expect(remoteKey('remote-add-menu'), findsNothing);
      expect(remoteKey('connection-dav-synthetic'), findsOneWidget);
      expect(remoteKey('connection-dropbox-synthetic'), findsOneWidget);
      expect(remoteKey('add-dropbox'), findsOneWidget);
      expect(remoteKey('add-webdav'), findsOneWidget);
      expect(remoteKey('dropbox-app-key-settings'), findsNothing);
    },
  );

  testWidgets(
    'unlock chooser menu exposes unified open and create without standalone remote entry',
    (tester) async {
      api.recent = [remoteVault(), localVault('local-a', '本机库')];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'vault-trigger');
      expect(find.text('打开密码库…'), findsOneWidget);
      expect(find.text('打开本机密码库…'), findsNothing);
      expect(remoteKey('menu-open-remote'), findsNothing);
      expect(find.text('打开远端密码库…'), findsNothing);
      expect(find.text('新建密码库'), findsOneWidget);
      expect(remoteKey('menu-remote-webdav'), findsNothing);
      expect(remoteKey('menu-remote-dropbox'), findsNothing);
      await tapRemote(tester, 'open');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(find.text('打开密码库'), findsOneWidget);
      expect(remoteKey('open-local-file'), findsOneWidget);
      expect(remoteKey('connection-dav-synthetic'), findsOneWidget);
      expect(remoteKey('connection-dropbox-synthetic'), findsOneWidget);
    },
  );

  testWidgets('local vault shows no source mark and no remote shortcut', (
    tester,
  ) async {
    api.recent = [localVault('local-a', '本机库甲'), localVault('local-b', '本机库乙')];
    await mountRemoteShell(tester, api);
    expect(remoteKey('target-source'), findsNothing);
    expect(remoteKey('connections'), findsNothing);
    expect(remoteKey('open-remote'), findsNothing);
    await tapRemote(tester, 'vault-trigger');
    expect(remoteKey('source-local-a'), findsNothing);
    expect(remoteKey('source-local-b'), findsNothing);
    expect(find.byType(KRemoteInlineMark), findsNothing);
    expect(remoteKey('menu-open-remote'), findsNothing);
    expect(remoteKey('open'), findsOneWidget);
  });

  testWidgets(
    'remote vault marks the trigger and only remote rows with icon only',
    (tester) async {
      api.recent = [
        remoteVault(sourceKind: VaultSourceKindView.webDav),
        localVault('local-a', '本机库甲'),
      ];
      await mountRemoteShell(tester, api);
      expect(
        find.descendant(
          of: remoteKey('vault-trigger'),
          matching: remoteKey('target-source'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: remoteKey('target-source'),
          matching: find.text('WebDAV'),
        ),
        findsNothing,
      );
      expect(remoteKey('connections'), findsNothing);
      await tapRemote(tester, 'vault-trigger');
      expect(remoteKey('source-remote-synthetic'), findsOneWidget);
      expect(
        find.descendant(
          of: remoteKey('source-remote-synthetic'),
          matching: find.text('WebDAV'),
        ),
        findsNothing,
      );
      expect(remoteKey('source-local-a'), findsNothing);
    },
  );

  testWidgets(
    'Welcome hides standalone remote button while recent vaults exist and vault menu opens unified picker',
    (tester) async {
      api.recent = [localVault('local-a', '本机库甲')];
      await mountRemoteShell(tester, api);
      expect(remoteKey('open-remote'), findsNothing);
      await tapRemote(tester, 'vault-trigger');
      await tapRemote(tester, 'open');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(remoteKey('open-local-file'), findsOneWidget);
    },
  );

  testWidgets(
    '0 connections with Dropbox off still shows unified open with Dropbox reachable',
    (tester) async {
      api.dropboxEnabled = false;
      api.hasBuiltinDropboxAppKey = false;
      api.connections = [];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(
        find.descendant(
          of: remoteKey('remote-manager'),
          matching: find.text('打开密码库'),
        ),
        findsOneWidget,
      );
      expect(remoteKey('open-local-file'), findsOneWidget);
      expect(remoteKey('add-dropbox'), findsOneWidget);
      expect(remoteKey('add-webdav'), findsOneWidget);
      expect(remoteKey('dropbox-app-key-settings'), findsNothing);
      await tapRemote(tester, 'add-webdav');
      expect(remoteKey('webdav-url'), findsOneWidget);
      expect(find.text('添加 WebDAV'), findsOneWidget);
      expect(remoteInput(tester, 'webdav-name').focusNode.hasFocus, isTrue);
      await tapRemote(tester, 'webdav-cancel');
      expect(remoteKey('remote-manager'), findsOneWidget);
      await tapRemote(tester, 'add-webdav');
      await fillWebdav(tester);
      await tapRemote(tester, 'webdav-submit');
      expect(api.additions, [
        (
          displayName: '合成 WebDAV',
          baseUrl: 'https://dav.example.test/vaults/',
          username: 'synthetic-user',
        ),
      ]);
      expect(api.submittedSyntheticCredential, isTrue);
      expect(remoteKey('remote-browser'), findsOneWidget);
    },
  );

  testWidgets(
    'unified open with one connection keeps connection list so local file stays reachable',
    (tester) async {
      api.connections = [syntheticWebdav];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(remoteKey('open-local-file'), findsOneWidget);
      expect(remoteKey('connection-dav-synthetic'), findsOneWidget);
      expect(api.folderRequests, isEmpty);
      await tapRemote(tester, 'connection-dav-synthetic');
      expect(remoteKey('remote-browser'), findsOneWidget);
      expect(api.folderRequests, [
        (connectionId: 'dav-synthetic', folderPath: '/'),
      ]);
      await tapRemote(tester, 'remote-back');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(remoteKey('connection-dav-synthetic'), findsOneWidget);
    },
  );

  for (final unlocked in [false, true]) {
    testWidgets(
      'native open menu uses unified source panel unlocked=$unlocked',
      (tester) async {
        api.recent = [remoteVault()];
        await mountRemoteShell(tester, api, unlocked: unlocked);
        final menu = tester.widget<NativeMenuHost>(find.byType(NativeMenuHost));
        unawaited(menu.onCommand!(MenuItemActionView.openVault));
        await tester.pumpAndSettle();
        expect(remoteKey('remote-manager'), findsOneWidget);
        expect(remoteKey('open-local-file'), findsOneWidget);
        expect(
          api.submitted(AccessIntentKind.openFile),
          isEmpty,
          reason: 'menu does not bypass source selection',
        );
        await tapRemote(tester, 'remote-close');
      },
    );
  }

  testWidgets('folder picking lists a single connection instead of browsing', (
    tester,
  ) async {
    api.connections = [syntheticWebdav];
    api.browseReplyRemote = (folderPath) {
      api.folder = RemoteBrowseView(
        connectionId: syntheticWebdav.id,
        folderPath: folderPath,
        entries: const [],
      );
      return remoteEvents([const EventView.remoteBrowseChanged()]);
    };
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'create');
    await tapRemote(tester, 'create-location-trigger');
    await tapRemote(tester, 'create-location-dav-synthetic');
    expect(remoteKey('remote-use-folder'), findsOneWidget);
    expect(
      tester.widget<KRemoteBrowser>(find.byType(KRemoteBrowser)).pickFolderMode,
      isTrue,
    );
    expect(find.text('此文件夹没有子文件夹'), findsOneWidget);
    expect(find.text('此文件夹没有密码库'), findsNothing);
  });

  testWidgets('connection changes notify the host so Settings stays in sync', (
    tester,
  ) async {
    final mounted = await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    var notified = 0;
    final sub = mounted.host.changes.listen((_) => notified++);
    addTearDown(sub.cancel);
    await tapRemote(tester, 'add-webdav');
    await fillWebdav(tester);
    await tapRemote(tester, 'webdav-submit');
    expect(api.additions, hasLength(1));
    expect(notified, greaterThan(0));
  });

  testWidgets(
    'row menu reauthorize preserves connection identity and toggles password visibility',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'more-dav-synthetic');
      await tapRemote(tester, 'reauth-dav-synthetic');
      expect(find.text('合成 WebDAV'), findsOneWidget);
      expect(find.text('更新授权'), findsOneWidget);
      expect(remoteInput(tester, 'webdav-password').obscureText, isTrue);
      await tapRemote(tester, 'toggle-webdav-password');
      expect(remoteInput(tester, 'webdav-password').obscureText, isFalse);
      await fillWebdav(tester, reauthorize: true);
      api.updateReply = () => remoteEvents([
        const EventView.connectionsChanged(),
        const EventView.connectionUpdated(id: 'dav-synthetic'),
        const EventView.remoteReauthorized(id: 'dav-synthetic'),
      ]);
      await tapRemote(tester, 'webdav-submit');
      expect(api.updates.single.connectionId, 'dav-synthetic');
    },
  );

  testWidgets(
    'Dropbox disabled hides Dropbox connection in list and create location menu while keeping add-dropbox reachable',
    (tester) async {
      api.dropboxEnabled = false;
      api.hasBuiltinDropboxAppKey = false;
      api.recent = [remoteVault(sourceKind: VaultSourceKindView.webDav)];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'vault-trigger');
      expect(remoteKey('menu-open-remote'), findsNothing);
      expect(remoteKey('menu-remote-dropbox'), findsNothing);
      await tapRemote(tester, 'create-menu');
      await tapRemote(tester, 'create-location-trigger');
      expect(remoteKey('create-location-dav-synthetic'), findsOneWidget);
      expect(remoteKey('create-location-dropbox-synthetic'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tapRemote(tester, 'create-cancel');
      await tapRemote(tester, 'vault-trigger');
      await tapRemote(tester, 'open');
      expect(remoteKey('remote-manager'), findsOneWidget);
      expect(remoteKey('remote-add-menu'), findsNothing);
      expect(remoteKey('add-dropbox'), findsOneWidget);
      expect(remoteKey('add-webdav'), findsOneWidget);
      expect(remoteKey('dropbox-app-key-settings'), findsNothing);
      expect(remoteKey('connection-dropbox-synthetic'), findsNothing);
      await tapRemote(tester, 'remote-close');
    },
  );

  testWidgets(
    'de-duplicates Dropbox display name in connection row and browser header',
    (tester) async {
      api.connections = const [
        ConnectionSummaryView(
          id: 'dropbox-synthetic',
          kind: ConnectionKindView.dropbox,
          displayName: 'Dropbox',
        ),
      ];
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      final row = remoteKey('connection-dropbox-synthetic');
      expect(
        find.descendant(of: row, matching: find.text('Dropbox')),
        findsOneWidget,
      );
      await tapRemote(tester, 'connection-dropbox-synthetic');
      final browser = remoteKey('remote-browser');
      expect(
        find.descendant(
          of: browser,
          matching: remoteKey('remote-browser-provider'),
        ),
        findsNothing,
      );

      api.connections = [syntheticWebdav];
      await tapRemote(tester, 'remote-close');
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'connection-dav-synthetic');
      expect(
        find.descendant(
          of: remoteKey('remote-browser'),
          matching: remoteKey('remote-browser-provider'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'workspace sidebar hides source badge while vault info shows remote source only',
    (tester) async {
      api.recent = [remoteVault()];
      await mountRemoteShell(tester, api, unlocked: true);
      expect(find.byKey(const Key('target-source')), findsNothing);
      expect(find.text('Dropbox'), findsNothing);
      await tapRemote(tester, 'workspace-library-info');
      final infoPanel = remoteKey('vault-info-panel');
      final sourceLabelFinder = find.descendant(
        of: infoPanel,
        matching: find.text('来源'),
      );
      final dropboxValueFinder = find.descendant(
        of: infoPanel,
        matching: find.text('Dropbox'),
      );
      final versionValueFinder = find.descendant(
        of: infoPanel,
        matching: find.text('KDBX 4.1'),
      );
      expect(sourceLabelFinder, findsOneWidget);
      expect(dropboxValueFinder, findsOneWidget);
      expect(
        tester.getRect(dropboxValueFinder).right,
        closeTo(tester.getRect(versionValueFinder).right, 2),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      api.resetRemote();
      api.recent = const [
        VaultSummary(
          sourceKind: VaultSourceKindView.local,
          id: 'local-synthetic',
          displayName: '本机合成库',
          fileName: 'local.kdbx',
          directory: '/tmp/synthetic',
          kdbxMinor: 1,
          readOnly: false,
          canRevealInFileManager: true,
        ),
      ];
      await mountRemoteShell(tester, api, unlocked: true);
      await tapRemote(tester, 'workspace-library-info');
      expect(
        find.descendant(
          of: remoteKey('vault-info-panel'),
          matching: find.text('来源'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'empty remote folder offers create-here and submits CreateDestinationView.remote',
    (tester) async {
      api.browseReplyRemote = (folderPath) {
        api.folder = RemoteBrowseView(
          connectionId: 'dav-synthetic',
          folderPath: folderPath,
          entries: const [],
        );
        return remoteEvents([const EventView.remoteBrowseChanged()]);
      };
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'connection-dav-synthetic');
      expect(find.text('此文件夹没有密码库'), findsOneWidget);
      expect(remoteKey('remote-create-here'), findsOneWidget);
      await tapRemote(tester, 'remote-create-here');
      expect(
        tester.widget<Text>(remoteKey('create-location-label')).data,
        '合成 WebDAV · WebDAV',
      );
      expect(find.text('创建密码库'), findsOneWidget);
      await tapRemote(tester, 'create-key-file');
      expect(
        tester.widget<Text>(remoteKey('create-notice')).data,
        '主密码无法找回，密钥文件仅存于本机',
      );
      await tester.enterText(remoteKey('create-name'), '合成远端新库');
      await tester.enterText(remoteKey('create-password'), 'synthetic-pass-1');
      await tester.enterText(remoteKey('create-confirm'), 'synthetic-pass-1');
      await tapRemote(tester, 'create-submit');
      expect(api.createDestinations, const [
        CreateDestinationView.remote(
          connectionId: 'dav-synthetic',
          folderPath: '/',
        ),
      ]);
      expect(api.createRequests.last, (name: '合成远端新库', generateKeyFile: true));
    },
  );

  testWidgets(
    'create vault location menu picks remote folder with vaults disabled and submits remote destination',
    (tester) async {
      await mountRemoteShell(tester, api);
      await tapRemote(tester, 'create');
      expect(
        tester.widget<Text>(remoteKey('create-location-label')).data,
        '本机',
      );
      await tapRemote(tester, 'create-location-trigger');
      await tapRemote(tester, 'create-location-dav-synthetic');
      expect(remoteKey('remote-use-folder'), findsOneWidget);
      await tapRemote(tester, 'remote-entry-/团队');
      expect(
        tester
            .widget<Semantics>(remoteKey('remote-entry-/团队/Synthetic.kdbx'))
            .properties
            .enabled,
        isFalse,
      );
      await tapRemote(tester, 'remote-entry-/团队/Synthetic.kdbx');
      expect(api.opens, isEmpty);
      await tapRemote(tester, 'remote-use-folder');
      expect(
        tester.widget<Text>(remoteKey('create-location-label')).data,
        '合成 WebDAV · WebDAV · /团队',
      );
      expect(find.text('创建密码库'), findsOneWidget);
      await tester.enterText(remoteKey('create-name'), '合成团队库');
      await tester.enterText(remoteKey('create-password'), 'synthetic-pass-2');
      await tester.enterText(remoteKey('create-confirm'), 'synthetic-pass-2');
      await tapRemote(tester, 'create-submit');
      expect(api.createDestinations, const [
        CreateDestinationView.remote(
          connectionId: 'dav-synthetic',
          folderPath: '/团队',
        ),
      ]);
    },
  );

  testWidgets('0 连接点击 Dropbox 与 1+ 连接重新授权时显示明确 loading 状态', (tester) async {
    api.connections = const [];
    final connectPending = Completer<CommandResultView>();
    api.dropboxReply = () => connectPending.future;
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tester.tap(remoteKey('add-dropbox'));
    await tester.pump();
    expect(remoteKey('add-dropbox-loading'), findsOneWidget);
    expect(remoteKey('remote-connections-loading'), findsOneWidget);
    expect(find.text('正在连接 Dropbox…'), findsOneWidget);
    connectPending.complete(
      remoteEvents([const EventView.dropboxAuthCancelled()]),
    );
    await tester.pumpAndSettle();
    expect(remoteKey('add-dropbox-loading'), findsNothing);
    expect(remoteKey('remote-connections-loading'), findsNothing);

    await tapRemote(tester, 'remote-close');
    api.resetRemote();
    final reauthPending = Completer<CommandResultView>();
    api.dropboxReply = () => reauthPending.future;
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tapRemote(tester, 'more-dropbox-synthetic');
    await tester.tap(remoteKey('reauth-dropbox-synthetic'));
    await tester.pump();
    expect(remoteKey('reauth-loading-dropbox-synthetic'), findsOneWidget);
    expect(remoteKey('remote-connections-loading'), findsOneWidget);
    expect(find.text('正在重新授权 Dropbox…'), findsOneWidget);
    expect(remoteKey('add-dropbox-loading'), findsNothing);
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: remoteKey('add-dropbox'),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: remoteKey('add-webdav'),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );
    expect(
      tester.widget<KIconAction>(remoteKey('more-dav-synthetic')).onPressed,
      isNull,
    );
    await tester.tap(
      remoteKey('connection-dav-synthetic'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(api.folderRequests, isEmpty);
    expect(
      tester.widget<KIconAction>(remoteKey('remote-close')).onPressed,
      isNull,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(remoteKey('remote-manager'), findsOneWidget);
    reauthPending.complete(
      remoteEvents([
        const EventView.connectionsChanged(),
        const EventView.connectionUpdated(id: 'dropbox-synthetic'),
        const EventView.remoteReauthorized(id: 'dropbox-synthetic'),
      ]),
    );
    await tester.pumpAndSettle();
    expect(remoteKey('reauth-loading-dropbox-synthetic'), findsNothing);
    expect(remoteKey('remote-connections-loading'), findsNothing);
  });

  testWidgets('WebDAV 提交、仅添加对话框文案与目录浏览 loading 均显示转圈提示', (tester) async {
    final submitPending = Completer<CommandResultView>();
    api.addReply = () => submitPending.future;
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    await tapRemote(tester, 'add-webdav');
    await fillWebdav(tester);
    await tester.ensureVisible(remoteKey('webdav-submit'));
    await tester.tap(remoteKey('webdav-submit'));
    await tester.pump();
    expect(remoteKey('webdav-loading'), findsOneWidget);
    expect(find.text('正在连接 WebDAV…'), findsOneWidget);
    expect(
      find.descendant(
        of: remoteKey('webdav-loading'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    submitPending.complete(
      remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.invalidUrl),
      ]),
    );
    await tester.pumpAndSettle();
    expect(remoteKey('webdav-loading'), findsNothing);

    await tapRemote(tester, 'remote-close');
    final browsePending = Completer<CommandResultView>();
    api.browseReplyRemote = (_) => browsePending.future;
    await tapRemote(tester, 'open');
    await tester.tap(remoteKey('connection-dav-synthetic'));
    await tester.pump();
    expect(remoteKey('remote-loading'), findsOneWidget);
    expect(
      tester.widget<KIconAction>(remoteKey('remote-close')).onPressed,
      isNull,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 300));
    expect(remoteKey('remote-browser'), findsOneWidget);
    expect(
      find.descendant(
        of: remoteKey('remote-loading'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    browsePending.complete(
      remoteEvents([
        const EventView.remoteBrowseFailed(
          error: RemoteErrorView.networkUnavailable,
        ),
      ]),
    );
    await tester.pumpAndSettle();

    await tapRemote(tester, 'remote-close');
  });

  testWidgets('unified open picks local file and submits openFile intent', (
    tester,
  ) async {
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    expect(
      find.descendant(
        of: remoteKey('remote-manager'),
        matching: find.text('打开密码库'),
      ),
      findsOneWidget,
    );
    expect(remoteKey('open-local-file'), findsOneWidget);
    await tapRemote(tester, 'open-local-file');
    expect(remoteKey('remote-manager'), findsNothing);
    expect(api.intents.map((intent) => intent.kind), [
      AccessIntentKind.openFile,
    ]);

    api.recent = [localVault('local-a', '本机库甲')];
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'vault-trigger');
    await tapRemote(tester, 'open');
    expect(remoteKey('open-local-file'), findsOneWidget);
    await tapRemote(tester, 'open-local-file');
    expect(remoteKey('remote-manager'), findsNothing);
    expect(api.intents.map((intent) => intent.kind), [
      AccessIntentKind.openFile,
      AccessIntentKind.openFile,
    ]);
  });

  testWidgets(
    'Open Vault directs unconfigured Dropbox to Settings and Settings configures custom key before auth',
    (tester) async {
      api.dropboxEnabled = false;
      api.hasBuiltinDropboxAppKey = false;
      api.connections = [];
      await mountRemoteShell(tester, api, size: const Size(390, 844));
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-dropbox');
      expect(remoteKey('dropbox-app-key-dialog'), findsNothing);
      expect(api.dropboxAuthRequests, 0);
      expect(find.text('请先在设置中配置 Dropbox App Key'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapRemote(tester, 'app-settings');
      await tapRemote(tester, 'settings-category-advanced');
      expect(find.text('未配置，暂无法授权 Dropbox'), findsOneWidget);
      await tapRemote(tester, 'settings-dropbox-app-key-open');
      expect(remoteKey('dropbox-app-key-dialog'), findsOneWidget);
      expect(
        tester.widget<Text>(remoteKey('dropbox-app-key-status')).data,
        '当前：未配置（Dropbox 暂不可用）',
      );
      expect(remoteKey('dropbox-app-key-locked-notice'), findsNothing);
      expect(find.text('keeva://auth/dropbox'), findsOneWidget);

      await tester.enterText(
        remoteKey('dropbox-app-key-input'),
        'synthetic-custom-app-key',
      );
      await tapRemote(tester, 'dropbox-app-key-save');
      expect(api.customDropboxAppKey, 'synthetic-custom-app-key');
      expect(api.dropboxEnabled, isTrue);

      await tapRemote(tester, 'settings-back');
      await tapRemote(tester, 'settings-return');
      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-dropbox');
      expect(api.dropboxAuthRequests, 1);
    },
  );

  testWidgets(
    'compact WebDAV form drops double-card squeeze and compact bottom sheets open for menus',
    (tester) async {
      await mountRemoteShell(
        tester,
        api,
        size: const Size(390, 844),
        textScale: 1.3,
      );
      await tapRemote(tester, 'create');
      await tapRemote(tester, 'create-location-trigger');
      expect(find.text('选择存储位置'), findsOneWidget);
      expect(remoteKey('create-location-dav-synthetic'), findsOneWidget);
      await tapRemote(tester, 'create-location-local');
      await tapRemote(tester, 'create-cancel');

      await tapRemote(tester, 'open');
      await tapRemote(tester, 'add-webdav');
      expect(remoteKey('webdav-cancel'), findsNothing);
      final nameRect = tester.getRect(remoteKey('webdav-name'));
      final urlRect = tester.getRect(remoteKey('webdav-url'));
      final submitRect = tester.getRect(remoteKey('webdav-submit'));
      expect(nameRect.left, closeTo(submitRect.left, 1));
      expect(nameRect.width, closeTo(submitRect.width, 1));
      expect(urlRect.top, greaterThan(nameRect.bottom));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('打开密码库点击面板外取消并归还首页', (tester) async {
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    expect(remoteKey('remote-manager'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(remoteKey('remote-manager'), findsNothing);
    expect(remoteKey('open'), findsOneWidget);
  });

  testWidgets('打开密码库与存储位置面板不提供自定义 Dropbox App Key', (tester) async {
    api.dropboxEnabled = false;
    api.hasBuiltinDropboxAppKey = false;
    await mountRemoteShell(tester, api);
    await tapRemote(tester, 'open');
    expect(remoteKey('connection-dropbox-synthetic'), findsNothing);
    expect(remoteKey('remote-dropbox-app-key'), findsNothing);

    await tapRemote(tester, 'remote-close');
    await tapRemote(tester, 'create');
    await tapRemote(tester, 'create-location-trigger');
    await tapRemote(tester, 'create-location-add-remote');
    expect(remoteKey('remote-manager'), findsOneWidget);
    expect(remoteKey('remote-dropbox-app-key'), findsNothing);
  });
}
