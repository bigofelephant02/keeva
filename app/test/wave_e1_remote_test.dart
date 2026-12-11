// Disjoint Wave E1 tests for RemoteSourcesController, views, and panel.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/remote_connections_view.dart';
import 'package:keelune/pages/remote_sources.dart';
import 'package:keelune/pages/remote_sources_controller.dart';
import 'package:keelune/pages/remote_webdav_form_view.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/remote_fixture.dart';
import 'support/remote_harness.dart';

class _WaveE1RemoteApi extends RemoteFixture {
  AccessRecoveryView? accessRecovery;
  FutureOr<ReplyView> Function()? beginDropboxConnectReply;
  RemoteSubmitOutcomeView Function(
    RemoteSubmitKindView kind,
    List<EventView> events,
  )?
  resolveSubmitOverride;
  final List<RemoteSubmitKindView> resolvedKinds = [];
  int beginDropboxConnectCalls = 0;
  final List<UnavailableReasonView> unavailableErrorCalls = [];

  @override
  void resetRemote() {
    super.resetRemote();
    accessRecovery = null;
    beginDropboxConnectReply = null;
    resolveSubmitOverride = null;
    resolvedKinds.clear();
    beginDropboxConnectCalls = 0;
    unavailableErrorCalls.clear();
  }

  @override
  AccessView crateApiAccessAccessView() {
    final base = super.crateApiAccessAccessView();
    return AccessView(
      biometric: base.biometric,
      phase: base.phase,
      target: base.target,
      recent: base.recent,
      actions: base.actions,
      recovery: accessRecovery ?? base.recovery,
      issue: base.issue,
    );
  }

  @override
  Future<ReplyView> crateApiRemoteBeginDropboxConnect() async {
    beginDropboxConnectCalls++;
    if (beginDropboxConnectReply != null) {
      return await beginDropboxConnectReply!();
    }
    if (!dropboxEnabled) {
      throw const RemoteSubmitErrorView.dropboxDisabled();
    }
    return crateApiRemoteBeginDropboxAuth();
  }

  @override
  RemoteErrorView crateApiRemoteRemoteErrorForUnavailable({
    required UnavailableReasonView reason,
  }) {
    unavailableErrorCalls.add(reason);
    return switch (reason) {
      UnavailableReasonView.authExpired => RemoteErrorView.authExpired,
      UnavailableReasonView.networkUnavailable =>
        RemoteErrorView.networkUnavailable,
      UnavailableReasonView.notFound => RemoteErrorView.notFound,
      UnavailableReasonView.permissionDenied ||
      UnavailableReasonView.unreadable => RemoteErrorView.invalidResponse,
    };
  }

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) {
    resolvedKinds.add(kind);
    if (resolveSubmitOverride case final override?) {
      return override(kind, events);
    }
    return _defaultResolveSubmit(kind, events);
  }

  RemoteSubmitOutcomeView _defaultResolveSubmit(
    RemoteSubmitKindView kind,
    List<EventView> events,
  ) {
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
}

Widget _wrapTestApp(Widget child) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light),
  home: KFocusVisibility(
    child: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

void main() {
  final api = _WaveE1RemoteApi();
  RustLib.initMock(api: api);
  setUp(api.resetRemote);

  group('RemoteConnectionsView pure view', () {
    for (final connections in [
      const <ConnectionSummaryView>[],
      const [syntheticWebdav, syntheticDropbox],
    ]) {
      testWidgets(
        'always renders add-dropbox and add-webdav when connections=${connections.length}',
        (tester) async {
          final focusNodes = <String, FocusNode>{};
          addTearDown(() {
            for (final node in focusNodes.values) {
              node.dispose();
            }
          });
          var dropboxTapped = 0;
          var webdavTapped = 0;
          await tester.pumpWidget(
            _wrapTestApp(
              RemoteConnectionsView(
                connections: connections,
                busy: false,
                busyKind: null,
                busyConnectionId: null,
                error: null,
                onBrowseConnection: (_) {},
                onReauthorizeConnection: (_) {},
                onDeleteConnection: (_) {},
                onConnectDropbox: () => dropboxTapped++,
                onAddWebdav: () => webdavTapped++,
                moreFocusFor: (id) => focusNodes.putIfAbsent(id, FocusNode.new),
                onPickLocalFile: () {},
              ),
            ),
          );
          expect(remoteKey('open-local-file'), findsOneWidget);
          expect(remoteKey('add-dropbox'), findsOneWidget);
          expect(remoteKey('add-webdav'), findsOneWidget);
          for (final conn in connections) {
            expect(remoteKey('connection-${conn.id}'), findsOneWidget);
          }
          await tester.tap(remoteKey('add-dropbox'));
          await tester.tap(remoteKey('add-webdav'));
          expect(dropboxTapped, 1);
          expect(webdavTapped, 1);
          expect(remoteKey('remote-dropbox-app-key'), findsNothing);
        },
      );
    }

    testWidgets(
      'renders remote-dropbox-app-key when callback provided and disables it when busy',
      (tester) async {
        final focusNodes = <String, FocusNode>{};
        addTearDown(() {
          for (final node in focusNodes.values) {
            node.dispose();
          }
        });
        var tapped = 0;
        Widget buildView({required bool busy}) => _wrapTestApp(
          RemoteConnectionsView(
            connections: const [],
            busy: busy,
            busyKind: busy ? RemoteBusyKind.connectDropbox : null,
            busyConnectionId: null,
            error: null,
            onBrowseConnection: (_) {},
            onReauthorizeConnection: (_) {},
            onDeleteConnection: (_) {},
            onConnectDropbox: () {},
            onAddWebdav: () {},
            onConfigureDropboxAppKey: () => tapped++,
            moreFocusFor: (id) => focusNodes.putIfAbsent(id, FocusNode.new),
          ),
        );

        await tester.pumpWidget(buildView(busy: false));
        final btn = tester.widget<KButton>(remoteKey('remote-dropbox-app-key'));
        expect(btn.label, '自定义 Dropbox App Key…');
        expect(btn.kind, KButtonKind.neutral);
        expect(btn.layout, KButtonLayout.compact);
        expect(btn.glyph, Glyph.key);
        expect(btn.capsule, isTrue);
        expect(btn.onPressed, isNotNull);
        await tester.tap(remoteKey('remote-dropbox-app-key'));
        expect(tapped, 1);

        await tester.pumpWidget(buildView(busy: true));
        expect(
          tester.widget<KButton>(remoteKey('remote-dropbox-app-key')).onPressed,
          isNull,
        );
      },
    );
  });

  group('WebdavFormView pure view', () {
    testWidgets(
      'renders access.recovery Retry and OpenOfflineCache directly respecting isPrimary, enabled, and id fallback',
      (tester) async {
        final name = TextEditingController();
        final url = TextEditingController();
        final user = TextEditingController();
        final pass = TextEditingController();
        final nameFocus = FocusNode();
        final urlFocus = FocusNode();
        final userFocus = FocusNode();
        final passFocus = FocusNode();
        addTearDown(() {
          name.dispose();
          url.dispose();
          user.dispose();
          pass.dispose();
          nameFocus.dispose();
          urlFocus.dispose();
          userFocus.dispose();
          passFocus.dispose();
        });

        final recovered = <AccessAction>[];
        await tester.pumpWidget(
          _wrapTestApp(
            WebdavFormView(
              compact: false,
              reauthorizing: true,
              networkRecovery: true,
              busy: false,
              busyKind: null,
              connection: syntheticWebdav,
              access: AccessView(
                phase: AccessPhase.locked,
                target: remoteVault(
                  sourceKind: VaultSourceKindView.webDav,
                  reason: UnavailableReasonView.networkUnavailable,
                ),
                recent: const [],
                actions: const [],
                recovery: const AccessRecoveryView(
                  reason: UnavailableReasonView.networkUnavailable,
                  actions: [
                    RecoveryActionView(
                      kind: RecoveryActionKindView.openOfflineCache(),
                      id: 'override-vault-id',
                      enabled: true,
                      isPrimary: true,
                    ),
                    RecoveryActionView(
                      kind: RecoveryActionKindView.retry(),
                      id: null,
                      enabled: false,
                      isPrimary: false,
                    ),
                  ],
                ),
              ),
              error: RemoteErrorView.networkUnavailable,
              nameController: name,
              urlController: url,
              usernameController: user,
              passwordController: pass,
              nameFocus: nameFocus,
              urlFocus: urlFocus,
              usernameFocus: userFocus,
              passwordFocus: passFocus,
              revealPassword: false,
              onToggleRevealPassword: () {},
              onSubmit: () {},
              onCancel: () {},
              onRecoverAccess: recovered.add,
              onClose: () {},
            ),
          ),
        );

        final cacheBtn = tester.widget<KButton>(remoteKey('offline-cache'));
        final retryBtn = tester.widget<KButton>(remoteKey('retry'));
        expect(cacheBtn.kind, KButtonKind.primary);
        expect(cacheBtn.onPressed, isNotNull);
        expect(retryBtn.kind, KButtonKind.tonal);
        expect(retryBtn.onPressed, isNull);

        await tester.tap(remoteKey('offline-cache'));
        expect(recovered, const [
          AccessAction(
            kind: AccessIntentKind.openOfflineCache,
            id: 'override-vault-id',
            enabled: true,
          ),
        ]);

        // Re-render with null id on Retry and enabled: true -> falls back to access.target?.id.
        await tester.pumpWidget(
          _wrapTestApp(
            WebdavFormView(
              compact: false,
              reauthorizing: true,
              networkRecovery: true,
              busy: false,
              busyKind: null,
              connection: syntheticWebdav,
              access: AccessView(
                phase: AccessPhase.locked,
                target: remoteVault(
                  sourceKind: VaultSourceKindView.webDav,
                  reason: UnavailableReasonView.networkUnavailable,
                ),
                recent: const [],
                actions: const [],
                recovery: const AccessRecoveryView(
                  reason: UnavailableReasonView.networkUnavailable,
                  actions: [
                    RecoveryActionView(
                      kind: RecoveryActionKindView.retry(),
                      id: null,
                      enabled: true,
                      isPrimary: true,
                    ),
                  ],
                ),
              ),
              error: RemoteErrorView.networkUnavailable,
              nameController: name,
              urlController: url,
              usernameController: user,
              passwordController: pass,
              nameFocus: nameFocus,
              urlFocus: urlFocus,
              usernameFocus: userFocus,
              passwordFocus: passFocus,
              revealPassword: false,
              onToggleRevealPassword: () {},
              onSubmit: () {},
              onCancel: () {},
              onRecoverAccess: recovered.add,
              onClose: () {},
            ),
          ),
        );
        await tester.tap(remoteKey('retry'));
        expect(
          recovered.last,
          AccessAction(
            kind: AccessIntentKind.retry,
            id: remoteVault(sourceKind: VaultSourceKindView.webDav).id,
            enabled: true,
          ),
        );
      },
    );

    testWidgets('preserves form text values when error is shown', (
      tester,
    ) async {
      final name = TextEditingController(text: 'Work DAV');
      final url = TextEditingController(text: 'http://insecure.test');
      final user = TextEditingController(text: 'alice');
      final pass = TextEditingController(text: 'synthetic-secret');
      final nameFocus = FocusNode();
      final urlFocus = FocusNode();
      final userFocus = FocusNode();
      final passFocus = FocusNode();
      addTearDown(() {
        name.dispose();
        url.dispose();
        user.dispose();
        pass.dispose();
        nameFocus.dispose();
        urlFocus.dispose();
        userFocus.dispose();
        passFocus.dispose();
      });

      await tester.pumpWidget(
        _wrapTestApp(
          WebdavFormView(
            compact: false,
            reauthorizing: false,
            networkRecovery: false,
            busy: false,
            busyKind: null,
            connection: null,
            access: const AccessView(
              phase: AccessPhase.welcome,
              recent: [],
              actions: [],
            ),
            error: RemoteErrorView.insecureTransport,
            nameController: name,
            urlController: url,
            usernameController: user,
            passwordController: pass,
            nameFocus: nameFocus,
            urlFocus: urlFocus,
            usernameFocus: userFocus,
            passwordFocus: passFocus,
            revealPassword: false,
            onToggleRevealPassword: () {},
            onSubmit: () {},
            onCancel: () {},
            onRecoverAccess: (_) {},
            onClose: () {},
          ),
        ),
      );
      expect(name.text, 'Work DAV');
      expect(url.text, 'http://insecure.test');
      expect(user.text, 'alice');
      expect(pass.text, 'synthetic-secret');
      expect(
        tester
            .widget<KField>(
              find
                  .ancestor(
                    of: remoteKey('webdav-url'),
                    matching: find.byType(KField),
                  )
                  .first,
            )
            .error,
        isNotNull,
      );
    });
  });

  group('RemoteSourcesController Core submit migration', () {
    test('beginDropboxConnect handles DropboxDisabled info toast, Remote error, and RemoteErrorView', () async {
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      api.dropboxEnabled = false;
      final disabledOutcome = await controller.connectDropbox();
      expect(api.beginDropboxConnectCalls, 1);
      expect(disabledOutcome.toastMessage, '请先在设置中配置 Dropbox App Key。');
      expect(disabledOutcome.toastIsError, isTrue);
      expect(disabledOutcome.clearCredentials, isFalse);
      expect(controller.error, isNull);

      api.dropboxEnabled = true;
      api.beginDropboxConnectReply = () =>
          throw const RemoteSubmitErrorView.remote(
            error: RemoteErrorView.tlsFailed,
          );
      final remoteOutcome = await controller.connectDropbox();
      expect(remoteOutcome.toastMessage, isNull);
      expect(remoteOutcome.clearCredentials, isFalse);
      expect(controller.error, RemoteErrorView.tlsFailed);

      api.beginDropboxConnectReply = () =>
          throw RemoteErrorView.networkUnavailable;
      final errOutcome = await controller.connectDropbox();
      expect(errOutcome.clearCredentials, isFalse);
      expect(controller.error, RemoteErrorView.networkUnavailable);
    });

    test('uses resolveRemoteSubmit across all 7 RemoteSubmitKindView flows without re-fetching browse on Add/Connect', () async {
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      // 1. AddWebDav -> Browser with RemoteBrowseChanged updates browse without browseRemoteFolder.
      controller.openAddWebdav();
      final addOutcome = await controller.submitWebdav(
        displayName: 'DAV',
        baseUrl: 'https://dav.example.test/',
        username: 'u',
        password: 'synthetic-credential',
      );
      expect(addOutcome.clearCredentials, isTrue);
      expect(controller.page, RemotePage.browser);
      expect(controller.browse?.connectionId, 'dav-added-synthetic');
      expect(api.folderRequests, isEmpty);

      // 2. BrowseFolder -> updates browse via resolveRemoteSubmit.
      await controller.browseFolder(syntheticWebdav, '/团队');
      expect(controller.browse?.folderPath, '/团队');

      // 3. ReauthorizeWebDav(fromBrowser: true) without RemoteBrowseChanged refreshes browser.
      api.folderRequests.clear();
      controller.openWebdavReauth(syntheticWebdav, fromBrowser: true);
      final reauthDavOutcome = await controller.submitWebdav(
        displayName: '',
        baseUrl: '',
        username: 'u',
        password: 'synthetic-credential',
      );
      expect(reauthDavOutcome.clearCredentials, isTrue);
      expect(controller.page, RemotePage.browser);
      expect(api.folderRequests, [
        (connectionId: syntheticWebdav.id, folderPath: '/团队'),
      ]);

      // 4. ConnectDropbox -> Browser with RemoteBrowseChanged updates browse without browseRemoteFolder.
      api.folderRequests.clear();
      controller.backToConnections();
      api.beginDropboxConnectReply = () {
        api.connections = [...api.connections, syntheticDropbox];
        api.folder = const RemoteBrowseView(
          connectionId: 'dropbox-synthetic',
          folderPath: '/',
          entries: [],
        );
        return remoteEvents([
          const EventView.connectionsChanged(),
          const EventView.connectionAdded(id: 'dropbox-synthetic'),
          const EventView.remoteBrowseChanged(),
        ]);
      };
      await controller.connectDropbox();
      expect(controller.page, RemotePage.browser);
      expect(controller.connection?.id, 'dropbox-synthetic');
      expect(controller.browse?.connectionId, 'dropbox-synthetic');
      expect(api.folderRequests, isEmpty);

      // 5. ReauthorizeDropbox(fromBrowser: true) without RemoteBrowseChanged refreshes browser.
      api.dropboxReply = () => remoteEvents([
        const EventView.connectionsChanged(),
        const EventView.connectionUpdated(id: 'dropbox-synthetic'),
        const EventView.remoteReauthorized(id: 'dropbox-synthetic'),
      ]);
      await controller.reauthorizeDropbox(syntheticDropbox, browseAfter: true);
      expect(api.folderRequests, [
        (connectionId: 'dropbox-synthetic', folderPath: '/'),
      ]);

      // 6. OpenVault -> AccessIssue(unavailable) maps via remoteErrorForUnavailable.
      api.recent = [
        remoteVault(reason: UnavailableReasonView.networkUnavailable),
      ];
      api.startup = syntheticRemoteVault.id;
      api.fail(AccessIssueKind.unavailable);
      api.openReply = () =>
          const ReplyView(changed: true, effects: [], events: []);
      await controller.openVault(
        const RemoteEntryView(
          path: '/a.kdbx',
          displayName: 'a.kdbx',
          kind: RemoteEntryKindView.vault,
          fileId: 'f1',
        ),
      );
      expect(
        api.unavailableErrorCalls,
        contains(UnavailableReasonView.networkUnavailable),
      );
      expect(controller.error, RemoteErrorView.networkUnavailable);

      // 7. RecoverAccess -> closes when resolved Close.
      api.recent = [remoteVault()];
      api.startup = syntheticRemoteVault.id;
      api.accessReply = (_) => remoteEvents([
        const EventView.remoteVaultOpened(id: 'remote-synthetic'),
      ]);
      final recoverOutcome = await controller.recoverAccess(
        const AccessAction(
          kind: AccessIntentKind.retry,
          id: 'remote-synthetic',
          enabled: true,
        ),
      );
      expect(recoverOutcome.closed, isTrue);

      expect(api.resolvedKinds.map((k) => k.runtimeType).toList(), [
        RemoteSubmitKindView_AddWebDav,
        RemoteSubmitKindView_BrowseFolder,
        RemoteSubmitKindView_ReauthorizeWebDav,
        RemoteSubmitKindView_BrowseFolder,
        RemoteSubmitKindView_ConnectDropbox,
        RemoteSubmitKindView_ReauthorizeDropbox,
        RemoteSubmitKindView_BrowseFolder,
        RemoteSubmitKindView_OpenVault,
        RemoteSubmitKindView_RecoverAccess,
      ]);
    });

    test('obeys Rust clearCredentials flag strictly without guessing from raw events', () async {
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      api.resolveSubmitOverride = (_, _) => const RemoteSubmitOutcomeView(
        navigation: RemoteSubmitNavigationView.unchanged(),
        error: RemoteSubmitErrorView.remote(error: RemoteErrorView.busy),
        clearCredentials: false,
        connectionsChanged: false,
        needsAccessRefresh: false,
        cancelled: false,
      );
      controller.openAddWebdav();
      final kept = await controller.submitWebdav(
        displayName: 'DAV',
        baseUrl: 'https://dav.example.test/',
        username: 'u',
        password: 'synthetic-credential',
      );
      expect(kept.clearCredentials, isFalse);
      expect(controller.error, RemoteErrorView.busy);
    });

    test('refresh() and host.changes re-read connections, access, and reconcile active connection', () async {
      api.dropboxEnabled = false;
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      expect(controller.connections.map((c) => c.id), [syntheticWebdav.id]);

      api.dropboxEnabled = true;
      controller.refresh();
      expect(controller.connections.map((c) => c.id), [
        syntheticWebdav.id,
        syntheticDropbox.id,
      ]);

      await controller.browseFolder(syntheticDropbox, '/');
      expect(controller.connection?.id, syntheticDropbox.id);

      api.dropboxEnabled = false;
      await host.notifyChanged();
      expect(controller.connections.map((c) => c.id), [syntheticWebdav.id]);
      expect(controller.connection, isNull);
    });
  });

  group('RemoteSourcesPanel focus, credentials, and add entries', () {
    Future<void> mountPanel(
      WidgetTester tester, {
      VoidCallback? onPickLocalFile,
      VoidCallback? onClose,
    }) async {
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light),
          home: KFocusVisibility(
            child: Scaffold(
              body: RemoteSourcesPanel(
                host: host,
                onPickLocalFile: onPickLocalFile,
                onClose: onClose ?? () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'removes remote-add-menu and keeps add-dropbox and add-webdav visible with existing connections',
      (tester) async {
        await mountPanel(tester, onPickLocalFile: () {});
        expect(remoteKey('remote-add-menu'), findsNothing);
        expect(remoteKey('add-dropbox'), findsOneWidget);
        expect(remoteKey('add-webdav'), findsOneWidget);
        expect(remoteKey('connection-dav-synthetic'), findsOneWidget);
      },
    );

    testWidgets(
      'preserves credentials and restores field focus on WebDAV submit failures; clears only on clearCredentials=true',
      (tester) async {
        await mountPanel(tester, onPickLocalFile: () {});
        await tapRemote(tester, 'add-webdav');
        await tester.enterText(remoteKey('webdav-name'), 'DAV');
        await tester.enterText(remoteKey('webdav-url'), 'http://bad.test');
        await tester.enterText(remoteKey('webdav-username'), 'synthetic-user');
        await tester.enterText(
          remoteKey('webdav-password'),
          'synthetic-credential',
        );

        // 1. invalidUrl -> preserves credentials, restores _urlFocus after busy ends.
        final pendingUrl = Completer<ReplyView>();
        api.addReply = () => pendingUrl.future;
        await tester.ensureVisible(remoteKey('webdav-submit'));
        await tester.tap(remoteKey('webdav-submit'));
        await tester.pump();
        pendingUrl.complete(
          remoteEvents([
            const EventView.connectionFailed(error: RemoteErrorView.invalidUrl),
          ]),
        );
        await tester.pumpAndSettle();
        expect(
          remoteInput(tester, 'webdav-username').controller.text,
          'synthetic-user',
        );
        expect(
          remoteInput(tester, 'webdav-password').controller.text,
          'synthetic-credential',
        );
        expect(remoteInput(tester, 'webdav-url').focusNode.hasFocus, isTrue);

        // 2. invalidConnection while adding -> restores _nameFocus.
        api.addReply = () => remoteEvents([
          const EventView.connectionFailed(
            error: RemoteErrorView.invalidConnection,
          ),
        ]);
        await tapRemote(tester, 'webdav-submit');
        expect(remoteInput(tester, 'webdav-name').focusNode.hasFocus, isTrue);
        expect(
          remoteInput(tester, 'webdav-password').controller.text,
          'synthetic-credential',
        );

        // 3. Submit via active password field -> preserves _passwordFocus on failure.
        await tester.tap(remoteKey('webdav-password'));
        await tester.pump();
        expect(
          remoteInput(tester, 'webdav-password').focusNode.hasFocus,
          isTrue,
        );
        api.addReply = () => remoteEvents([
          const EventView.connectionFailed(error: RemoteErrorView.tlsFailed),
        ]);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(
          remoteInput(tester, 'webdav-password').focusNode.hasFocus,
          isTrue,
        );

        // 4. Success -> clearCredentials=true clears username and password.
        api.addReply = null;
        await tapRemote(tester, 'webdav-submit');
        expect(remoteKey('remote-browser'), findsOneWidget);
        await tapRemote(tester, 'remote-back');
        await tapRemote(tester, 'add-webdav');
        expect(remoteInput(tester, 'webdav-username').controller.text, isEmpty);
        expect(remoteInput(tester, 'webdav-password').controller.text, isEmpty);
      },
    );

    testWidgets(
      'connectDropbox shows error toast without error banner when DropboxDisabled is thrown',
      (tester) async {
        api.dropboxEnabled = false;
        await mountPanel(tester, onPickLocalFile: () {});
        await tapRemote(tester, 'add-dropbox');
        expect(find.text('请先在设置中配置 Dropbox App Key。'), findsOneWidget);
        expect(
          tester.widget<KStatusToast>(find.byType(KStatusToast)).tone,
          KToastTone.error,
        );
        expect(find.byType(KRemoteStatus), findsNothing);
      },
    );

    testWidgets(
      'recoverAccess keeps isNetworkRecovery busy on recovery view without flashing WebDAV credential form',
      (tester) async {
        api.recent = [
          remoteVault(
            sourceKind: VaultSourceKindView.webDav,
            reason: UnavailableReasonView.networkUnavailable,
          ),
        ];
        api.startup = syntheticRemoteVault.id;
        api.accessRecovery = const AccessRecoveryView(
          reason: UnavailableReasonView.networkUnavailable,
          actions: [
            RecoveryActionView(
              kind: RecoveryActionKindView.retry(),
              id: null,
              enabled: true,
              isPrimary: true,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.openOfflineCache(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
          ],
        );

        final host = EffectHost(
          const RemoteTestPlatform(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        var closedCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(brightness: Brightness.light),
            home: KFocusVisibility(
              child: Scaffold(
                body: RemoteSourcesPanel(
                  host: host,
                  reauthorizeConnectionId: syntheticWebdav.id,
                  onClose: () => closedCount++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Fail reauth once with networkUnavailable to enter network recovery view.
        api.updateReply = () => remoteEvents([
          const EventView.connectionFailed(
            error: RemoteErrorView.networkUnavailable,
          ),
        ]);
        await tester.enterText(remoteKey('webdav-username'), 'synthetic-user');
        await tester.enterText(
          remoteKey('webdav-password'),
          'synthetic-credential',
        );
        await tapRemote(tester, 'webdav-submit');
        expect(remoteKey('retry'), findsOneWidget);
        expect(remoteKey('webdav-username'), findsNothing);

        // Start async recovery: recovery view must stay visible and busy instead of
        // clearing _error and flashing the WebDAV credential form.
        final pendingRecovery = Completer<ReplyView>();
        api.accessReply = (_) => pendingRecovery.future;
        await tester.tap(remoteKey('retry'));
        await tester.pump();

        expect(remoteKey('webdav-username'), findsNothing);
        expect(remoteKey('webdav-password'), findsNothing);
        expect(remoteKey('retry'), findsOneWidget);
        expect(tester.widget<KButton>(remoteKey('retry')).busy, isTrue);
        expect(tester.widget<KButton>(remoteKey('offline-cache')).busy, isTrue);

        // Complete recovery successfully -> outcome closes modal cleanly.
        api.recent = [remoteVault(sourceKind: VaultSourceKindView.webDav)];
        pendingRecovery.complete(
          remoteEvents([
            const EventView.remoteVaultOpened(id: 'remote-synthetic'),
          ]),
        );
        await tester.pumpAndSettle();
        expect(closedCount, 1);
      },
    );

    test('deleteConnectionById surfaces explicit storage failure on missing events or unexpected error and keeps ConnectionFailed/ConnectionsChanged semantics', () async {
      final host = EffectHost(
        const RemoteTestPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      // Missing both ConnectionsChanged and ConnectionFailed must not be silent.
      api.deleteReply = () => remoteEvents(const []);
      final missingOutcome = await controller.deleteConnectionById(
        syntheticWebdav.id,
      );
      expect(missingOutcome.deleted, isFalse);
      expect(missingOutcome.error, RemoteErrorView.storage);

      // Unexpected non-RemoteErrorView exception maps to explicit storage failure.
      api.deleteReply = () => throw StateError('unexpected delete failure');
      final unexpectedOutcome = await controller.deleteConnectionById(
        syntheticWebdav.id,
      );
      expect(unexpectedOutcome.deleted, isFalse);
      expect(unexpectedOutcome.error, RemoteErrorView.storage);

      // Typed RemoteErrorView is preserved.
      api.deleteReply = () => throw RemoteErrorView.notFound;
      final typedOutcome = await controller.deleteConnectionById(
        syntheticWebdav.id,
      );
      expect(typedOutcome.deleted, isFalse);
      expect(typedOutcome.error, RemoteErrorView.notFound);

      // Committed ConnectionsChanged + cleanup ConnectionFailed refreshes list while returning error.
      api.connections = [syntheticDropbox];
      api.deleteReply = () => remoteEvents([
        const EventView.connectionsChanged(),
        const EventView.connectionFailed(error: RemoteErrorView.keychain),
      ]);
      final partialOutcome = await controller.deleteConnectionById(
        syntheticWebdav.id,
      );
      expect(partialOutcome.deleted, isFalse);
      expect(partialOutcome.error, RemoteErrorView.keychain);
      expect(controller.connections, [syntheticDropbox]);
    });
  });
}
