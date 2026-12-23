// Widget and unit tests covering P0/P1 UI copy and UX audit fixes.
import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/autofill_picker.dart';
import 'package:keeva/pages/create_vault.dart';
import 'package:keeva/pages/diagnostics_settings.dart';
import 'package:keeva/pages/passkey_flow_views.dart';
import 'package:keeva/pages/password_generator.dart';
import 'package:keeva/pages/remote_settings.dart';
import 'package:keeva/pages/remote_sources.dart';
import 'package:keeva/pages/shared/entry_visuals.dart';
import 'package:keeva/pages/shared/settings_feedback.dart';
import 'package:keeva/pages/workspace_attachment_preview.dart';
import 'package:keeva/pages/workspace_library_credentials.dart';
import 'package:keeva/pages/workspace_library_credentials_views.dart';
import 'package:keeva/pages/workspace_media_requests.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/diagnostics.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

class _AuditTestApi extends WorkspaceDraftFixture {
  int lockCalls = 0;

  DiagnosticStatusView diagnostics = const DiagnosticStatusView(
    enabled: false,
    hasLogs: false,
    clearing: false,
    exportInProgress: false,
    canExport: false,
    canClear: false,
  );
  int diagnosticStatusCalls = 0;
  int clearDiagnosticCalls = 0;
  VoidCallback? onDiagnosticStatusRead;

  GeneratorErrorView? generatorError;

  DropboxAppKeyBlockReasonView? blockReasonOverride;
  bool useBlockReasonOverride = false;

  Future<WorkspaceAttachmentPreviewView?> Function(
    String session,
    String entryId,
    String attachmentId,
  )?
  onAttachmentPreview;

  List<ConnectionSummaryView> remoteConnections = const [];
  RemoteBrowseView? remoteFolder;
  bool remoteDropboxDisabled = false;
  RemoteErrorView? nextBrowseError;

  void resetAll() {
    resetDraft();
    lockCalls = 0;
    diagnostics = const DiagnosticStatusView(
      enabled: false,
      hasLogs: false,
      clearing: false,
      exportInProgress: false,
      canExport: false,
      canClear: false,
    );
    diagnosticStatusCalls = 0;
    clearDiagnosticCalls = 0;
    onDiagnosticStatusRead = null;
    generatorError = null;
    canChangeDropboxAppKey = true;
    hasBuiltinDropboxAppKey = false;
    customDropboxAppKey = '';
    dropboxEnabled = false;
    blockReasonOverride = null;
    useBlockReasonOverride = false;
    onAttachmentPreview = null;
    remoteConnections = const [];
    remoteFolder = null;
    remoteDropboxDisabled = false;
    nextBrowseError = null;
  }

  @override
  ReplyView crateApiSessionLock() {
    lockCalls++;
    return super.crateApiSessionLock();
  }

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() {
    diagnosticStatusCalls++;
    onDiagnosticStatusRead?.call();
    return diagnostics;
  }

  @override
  Future<void> crateApiDiagnosticsClearDiagnosticLogs() async {
    clearDiagnosticCalls++;
    diagnostics = DiagnosticStatusView(
      enabled: diagnostics.enabled,
      hasLogs: false,
      clearing: false,
      exportInProgress: false,
      canExport: false,
      canClear: false,
    );
  }

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    String? session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) {
    if (generatorError case final error?) {
      throw error;
    }
    return super.crateApiGeneratorGeneratorGenerateRandom(
      session: session,
      length: length,
      classes: classes,
      excludeSimilar: excludeSimilar,
      excluded: excluded,
    );
  }

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() {
    final base = super.crateApiVaultSettingsProjection();
    if (!useBlockReasonOverride) return base;
    return SettingsProjectionView(
      colorStyle: base.colorStyle,
      appearanceMode: base.appearanceMode,
      surfaceMaterial: base.surfaceMaterial,
      iconPack: base.iconPack,
      idleTimeout: base.idleTimeout,
      lockOnScreenSleep: base.lockOnScreenSleep,
      clipboardTimeout: base.clipboardTimeout,
      diagnosticLoggingEnabled: base.diagnosticLoggingEnabled,
      dropboxEnabled: base.dropboxEnabled,
      hasBuiltinDropboxAppKey: base.hasBuiltinDropboxAppKey,
      customDropboxAppKey: base.customDropboxAppKey,
      canChangeDropboxAppKey: base.canChangeDropboxAppKey,
      dropboxAppKeyBlockReason: blockReasonOverride,
      canResetDropboxAppKey: base.canResetDropboxAppKey,
      quickUnlockConfigured: base.quickUnlockConfigured,
      canToggleQuickUnlock: base.canToggleQuickUnlock,
    );
  }

  @override
  Future<WorkspaceAttachmentPreviewView?>
  crateApiWorkspaceMediaWorkspaceAttachmentPreview({
    required String session,
    required String entryId,
    required String attachmentId,
  }) {
    if (onAttachmentPreview case final handler?) {
      return handler(session, entryId, attachmentId);
    }
    return super.crateApiWorkspaceMediaWorkspaceAttachmentPreview(
      session: session,
      entryId: entryId,
      attachmentId: attachmentId,
    );
  }

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() =>
      remoteConnections;

  @override
  RemoteBrowseView? crateApiRemoteRemoteBrowse() => remoteFolder;

  @override
  Future<ReplyView> crateApiRemoteBeginDropboxConnect() async {
    if (remoteDropboxDisabled) {
      throw const RemoteSubmitErrorView.dropboxDisabled();
    }
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.dropboxAuthCancelled()],
    );
  }

  @override
  Future<ReplyView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) async {
    if (nextBrowseError case final error?) {
      nextBrowseError = null;
      return ReplyView(
        changed: false,
        effects: const [],
        events: [EventView.remoteBrowseFailed(error: error)],
      );
    }
    remoteFolder = RemoteBrowseView(
      connectionId: connectionId,
      folderPath: folderPath,
      entries: const [
        RemoteEntryView(
          path: '/docs',
          displayName: 'docs',
          kind: RemoteEntryKindView.folder,
        ),
      ],
    );
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.remoteBrowseChanged()],
    );
  }

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) {
    final remoteError = events
        .whereType<EventView_RemoteBrowseFailed>()
        .lastOrNull
        ?.error;
    final browseChanged = events.any((e) => e is EventView_RemoteBrowseChanged);
    if (kind is RemoteSubmitKindView_BrowseFolder) {
      if (remoteError != null) {
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: RemoteSubmitErrorView.remote(error: remoteError),
          clearCredentials: false,
          connectionsChanged: false,
          needsAccessRefresh: false,
          cancelled: false,
        );
      }
      return RemoteSubmitOutcomeView(
        navigation: browseChanged
            ? RemoteSubmitNavigationView.browser(
                connectionId: kind.connectionId,
                browseFolder: remoteFolder?.folderPath ?? kind.folderPath,
              )
            : const RemoteSubmitNavigationView.unchanged(),
        clearCredentials: false,
        connectionsChanged: false,
        needsAccessRefresh: false,
        cancelled: false,
      );
    }
    return const RemoteSubmitOutcomeView(
      navigation: RemoteSubmitNavigationView.unchanged(),
      clearCredentials: false,
      connectionsChanged: false,
      needsAccessRefresh: false,
      cancelled: true,
    );
  }
}

class _TestPlatform extends PlatformChannel {
  _TestPlatform({this.savePickerCompleter});

  final Completer<SaveGrant?>? savePickerCompleter;

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> notifyStateChanged() async {}

  @override
  Future<WindowInsets?> probeWindowInsets() async => null;

  @override
  Stream<WindowInsets> windowInsetsChanges() => const Stream.empty();

  @override
  Future<void> reattachEventStream() async {}

  @override
  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) => savePickerCompleter?.future ?? Future.value(null);
}

class _RecordingFillBridge extends AndroidFillBridge {
  int cancelCalls = 0;
  final completeCreateCalls = <String>[];

  @override
  Future<SystemFillCompletion> completePasskeyCreate({
    required String sessionId,
  }) async {
    completeCreateCalls.add(sessionId);
    return const SystemFillCompletion(SystemFillStatus.done);
  }

  @override
  Future<void> cancelFill() async {
    cancelCalls++;
  }
}

PasskeyCreatePreviewView _passkeyPreview({
  List<PasskeyCreateCandidateView> candidates = const [],
}) => PasskeyCreatePreviewView(
  sessionId: 'sess-synthetic',
  rpId: 'example.invalid',
  rpName: 'Example',
  originLabel: 'https://example.invalid',
  appId: 'com.synthetic.browser',
  originVerifiedByBrowser: true,
  username: 'alice@example.invalid',
  userDisplayName: 'Alice',
  prefillTitle: 'Example',
  prefillUsername: 'alice@example.invalid',
  prefillUrl: 'https://example.invalid',
  candidates: candidates,
  canSave: true,
);

Widget _wrap(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  final api = _AuditTestApi();
  RustLib.initMock(api: api);
  setUp(api.resetAll);

  group('P0-1 libraryCredentialConfirmCopy & form dialog', () {
    test('covers all password and keyfile policy combinations', () {
      expect(
        libraryCredentialConfirmCopy(
          changingPassword: true,
          keyFilePolicy: LibraryKeyFilePolicy.keep,
          hasExistingKeyFile: false,
        ),
        (title: '更新主密码？', detail: '保存后，下次解锁需使用新主密码，旧主密码将失效'),
      );

      expect(
        libraryCredentialConfirmCopy(
          changingPassword: true,
          keyFilePolicy: LibraryKeyFilePolicy.keep,
          hasExistingKeyFile: true,
        ),
        (title: '更新主密码？', detail: '保存后，下次解锁需同时使用更新后的主密码和密钥文件，旧凭据将失效'),
      );

      expect(
        libraryCredentialConfirmCopy(
          changingPassword: false,
          keyFilePolicy: LibraryKeyFilePolicy.keep,
          hasExistingKeyFile: true,
        ),
        (title: '更新密钥文件？', detail: '保存后，下次解锁需同时使用当前主密码和新密钥文件，旧凭据将失效'),
      );

      for (final policy in [
        LibraryKeyFilePolicy.replace,
        LibraryKeyFilePolicy.generate,
      ]) {
        for (final hasExisting in [false, true]) {
          expect(
            libraryCredentialConfirmCopy(
              changingPassword: false,
              keyFilePolicy: policy,
              hasExistingKeyFile: hasExisting,
            ),
            (
              title: hasExisting ? '更换密钥文件？' : '添加密钥文件？',
              detail: '保存后，下次解锁需同时使用当前主密码和新密钥文件，旧凭据将失效。请务必另行备份新密钥文件',
            ),
          );
          expect(
            libraryCredentialConfirmCopy(
              changingPassword: true,
              keyFilePolicy: policy,
              hasExistingKeyFile: hasExisting,
            ),
            (
              title: '更新主密码与密钥文件？',
              detail: '保存后，下次解锁需同时使用更新后的主密码和密钥文件，旧凭据将失效。请务必另行备份新密钥文件',
            ),
          );
        }
      }

      expect(
        libraryCredentialConfirmCopy(
          changingPassword: false,
          keyFilePolicy: LibraryKeyFilePolicy.remove,
          hasExistingKeyFile: true,
        ),
        (title: '移除密钥文件？', detail: '保存后，下次解锁仅需使用当前主密码，不再需要密钥文件，旧凭据将失效'),
      );
      expect(
        libraryCredentialConfirmCopy(
          changingPassword: true,
          keyFilePolicy: LibraryKeyFilePolicy.remove,
          hasExistingKeyFile: true,
        ),
        (title: '更新主密码并移除密钥文件？', detail: '保存后，下次解锁仅需使用新主密码，不再需要密钥文件，旧凭据将失效'),
      );
    });

    testWidgets(
      'LibraryCredentialsForm displays combined title and backup note in confirm dialog',
      (t) async {
        await t.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: LibraryCredentialsForm(
                session: 's-cred',
                compact: false,
                enabled: true,
                verifying: false,
                existingKeyFileName: 'existing.keyx',
                onStateChanged: ({
                  required bool busy,
                  required String? issue,
                }) {},
                onPickKeyFile: () async =>
                    (reference: BigInt.from(7), name: 'replacement.keyx'),
                onGenerateKeyFile: () async => null,
                onReleaseKeyFile: (_) async {},
                onValidate: ({
                  required currentPassword,
                  required newPassword,
                  required confirmation,
                  required keyFilePolicy,
                  required pickedReference,
                }) => null,
                onSubmit: ({
                  required currentPassword,
                  required newPassword,
                  required confirmation,
                  required keyFilePolicy,
                  required pickedReference,
                }) async => (issue: null, verify: false),
                onVerify: () async => (issue: null, verify: false),
                onSaved: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-new-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-new-pass',
        );
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-confirm-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-new-pass',
        );

        await t.tap(
          find.descendant(
            of: find.byKey(const Key('library-credentials-key-policy')),
            matching: find.byType(KSelectionTrigger),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('更换'));
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('library-credentials-key-file')));
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('library-credentials-save')));
        await t.pumpAndSettle();

        expect(find.byType(KConfirmation), findsOneWidget);
        expect(find.text('更新主密码与密钥文件？'), findsOneWidget);
        expect(
          find.text('保存后，下次解锁需同时使用更新后的主密码和密钥文件，旧凭据将失效。请务必另行备份新密钥文件'),
          findsOneWidget,
        );

        await t.tap(find.widgetWithText(KButton, '取消'));
        await t.pumpAndSettle();
        expect(find.byType(KConfirmation), findsNothing);
      },
    );
  });

  group('P0-2 manual sidebar lock with dirty draft', () {
    testWidgets('locks immediately when no draft is dirty', (t) async {
      await mountWorkspace(t, api);
      expect(api.lockCalls, 0);

      await tapWorkspace(t, 'lock');

      expect(find.byType(KConfirmation), findsNothing);
      expect(api.lockCalls, 1);
    });

    testWidgets(
      'dirty draft prompts confirmation: 继续编辑 keeps draft, 丢弃并锁定 locks',
      (t) async {
        await mountWorkspace(t, api);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');

        final title = find.descendant(
          of: workspaceKey('workspace-draft-title'),
          matching: find.byType(EditableText),
        );
        await t.enterText(title, '未保存草稿');
        await t.pumpAndSettle();

        await tapWorkspace(t, 'lock');
        expect(api.lockCalls, 0);
        expect(find.byType(KConfirmation), findsOneWidget);
        expect(find.text('锁定密码库？'), findsOneWidget);
        expect(find.text('尚有未保存的修改，锁定后将丢弃'), findsOneWidget);

        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.widgetWithText(KButton, '继续编辑'),
          ),
        );
        await t.pumpAndSettle();
        expect(api.lockCalls, 0);
        expect(t.widget<EditableText>(title).controller.text, '未保存草稿');

        await tapWorkspace(t, 'lock');
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.widgetWithText(KButton, '丢弃并锁定'),
          ),
        );
        await t.pumpAndSettle();
        expect(api.lockCalls, 1);
      },
    );
  });

  group('P0-3 PasskeyCreatePendingView & AutofillFlowPage', () {
    testWidgets('PasskeyCreatePendingView renders loading and error retry', (
      t,
    ) async {
      var retries = 0;
      await t.pumpWidget(
        _wrap(
          PasskeyCreatePendingView(
            rpId: 'example.invalid',
            originLabel: 'https://example.invalid',
            originVerifiedByBrowser: true,
            onCancel: () {},
            onRetry: () => retries++,
          ),
        ),
      );
      expect(find.byKey(const Key('passkey-create-loading')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('passkey-create-loading')),
          matching: find.byType(KSpinner),
        ),
        findsOneWidget,
      );

      await t.pumpWidget(
        _wrap(
          PasskeyCreatePendingView(
            rpId: 'example.invalid',
            originLabel: 'https://example.invalid',
            originVerifiedByBrowser: true,
            errorText: '准备失败，请重试',
            onCancel: () {},
            onRetry: () => retries++,
          ),
        ),
      );
      expect(find.byKey(const Key('passkey-create-error')), findsOneWidget);
      expect(find.text('准备失败，请重试'), findsOneWidget);

      await t.tap(find.byKey(const Key('passkey-create-retry')));
      await t.pump();
      expect(retries, 1);
    });

    testWidgets(
      'AutofillFlowPage retry reloads preview and Escape/back cannot dismiss overwrite confirm or saving state',
      (t) async {
        api.phase = AccessPhase.unlocked;
        final pickerGate = Completer<SaveGrant?>();
        addTearDown(() {
          if (!pickerGate.isCompleted) pickerGate.complete(null);
        });
        final host = EffectHost(
          _TestPlatform(savePickerCompleter: pickerGate),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final bridge = _RecordingFillBridge();
        var prepareCalls = 0;
        var cancelCreateCalls = 0;

        const existingCandidate = PasskeyCreateCandidateView(
          entryId: 's/existing',
          title: 'Example Existing',
          username: 'alice@example.invalid',
          hasExistingPasskey: true,
          existingPasskeyRpId: 'example.invalid',
        );

        await t.pumpWidget(
          _wrap(
            AutofillFlowPage(
              host: host,
              bridge: bridge,
              request: const PendingSystemFillRequest(
                mode: 'passkey_create',
                appId: 'com.synthetic.browser',
                rawCallingOrigin: 'https://example.invalid',
                requestJson: '{}',
              ),
              clock: () => BigInt.from(1000),
              passkeyPrepareCreateFn: (_, _) {
                prepareCalls++;
                if (prepareCalls == 1) {
                  throw PasskeySessionErrorView.unavailable;
                }
                return _passkeyPreview(candidates: const [existingCandidate]);
              },
              passkeyConfirmCreateFn: (_, _) => ReplyView(
                changed: false,
                effects: [
                  EffectView.pickSaveFile(
                    token: BigInt.one,
                    suggestedName: 'synthetic.kdbx',
                    extensions: const ['kdbx'],
                  ),
                ],
                events: const [],
              ),
              passkeyCancelCreateFn: (_) => cancelCreateCalls++,
            ),
          ),
        );
        await t.pump();
        await t.pump();

        expect(prepareCalls, 1);
        expect(find.byKey(const Key('passkey-create-error')), findsOneWidget);

        await t.tap(find.byKey(const Key('passkey-create-retry')));
        await t.pumpAndSettle();
        expect(prepareCalls, 2);
        expect(find.byType(PasskeyCreateFlowView), findsOneWidget);

        // Open overwrite confirmation overlay and verify Escape dismisses only the overlay.
        await t.tap(find.byKey(const ValueKey('passkey-bind-s/existing')));
        await t.pump();
        expect(
          find.byKey(const Key('passkey-overwrite-confirm')),
          findsOneWidget,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(
          find.byKey(const Key('passkey-overwrite-confirm')),
          findsNothing,
        );
        expect(bridge.cancelCalls, 0);
        expect(cancelCreateCalls, 0);

        // Re-open overlay and confirm save so _saving stays true while effect is pending.
        await t.tap(find.byKey(const ValueKey('passkey-bind-s/existing')));
        await t.pump();
        await t.tap(find.text('确认覆盖'));
        await t.pump();
        expect(find.byKey(const Key('passkey-create-saving')), findsOneWidget);

        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(bridge.cancelCalls, 0);
        expect(cancelCreateCalls, 0);

        final popScope = t.widget<PopScope<Object?>>(
          find.byType(PopScope<Object?>),
        );
        popScope.onPopInvokedWithResult?.call(false, null);
        await t.pump();
        expect(bridge.cancelCalls, 0);
        expect(cancelCreateCalls, 0);

        pickerGate.complete(null);
        await t.pumpAndSettle();
      },
    );
  });

  group('P1 CreateVaultForm dirty cancel', () {
    testWidgets('prompts discard confirmation when form has input', (t) async {
      var cancelled = 0;
      await t.pumpWidget(_wrap(CreateVaultForm(onCancel: () => cancelled++)));
      await t.pumpAndSettle();

      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('create-name')),
          matching: find.byType(EditableText),
        ),
        '合成新库',
      );
      await t.pumpAndSettle();

      final cancel = find.byKey(const Key('create-cancel'));
      await t.ensureVisible(cancel);
      await t.tap(cancel);
      await t.pumpAndSettle();

      expect(cancelled, 0);
      expect(find.byType(KConfirmation), findsOneWidget);
      expect(find.text('放弃新建密码库？'), findsOneWidget);

      await t.tap(
        find.descendant(
          of: find.byType(KConfirmation),
          matching: find.widgetWithText(KButton, '继续填写'),
        ),
      );
      await t.pumpAndSettle();
      expect(cancelled, 0);

      await t.ensureVisible(cancel);
      await t.tap(cancel);
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byType(KConfirmation),
          matching: find.widgetWithText(KButton, '放弃'),
        ),
      );
      await t.pumpAndSettle();
      expect(cancelled, 1);
    });
  });

  group('P1 DiagnosticsSettings retry & clear feedback', () {
    testWidgets(
      'hasLogs == null shows retry that refreshes status, and clear shows feedback',
      (t) async {
        api.diagnostics = const DiagnosticStatusView(
          enabled: false,
          hasLogs: null,
          clearing: false,
          exportInProgress: false,
          canExport: false,
          canClear: true,
        );
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: DiagnosticsSettings(host: host, onBusyChanged: (_) {}),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(find.text('无法读取日志状态'), findsOneWidget);
        expect(find.byKey(const Key('diagnostics-retry')), findsOneWidget);
        final beforeRetry = api.diagnosticStatusCalls;

        api.diagnostics = const DiagnosticStatusView(
          enabled: false,
          hasLogs: true,
          clearing: false,
          exportInProgress: false,
          canExport: true,
          canClear: true,
        );
        await t.tap(find.byKey(const Key('diagnostics-retry')));
        await t.pumpAndSettle();

        expect(api.diagnosticStatusCalls, greaterThan(beforeRetry));
        expect(find.text('已有日志'), findsOneWidget);
        expect(find.byKey(const Key('diagnostics-retry')), findsNothing);

        await t.tap(find.byKey(const Key('diagnostics-clear')));
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.widgetWithText(KButton, '清除日志'),
          ),
        );
        await t.pumpAndSettle();

        expect(api.clearDiagnosticCalls, 1);
        expect(find.text('已清除诊断日志'), findsOneWidget);
      },
    );
  });

  group('P1 WorkspaceAttachmentPreview loading & export', () {
    testWidgets(
      'shows KSpinner while loading and provides 保存到本机 export action',
      (t) async {
        final gate = Completer<WorkspaceAttachmentPreviewView?>();
        api.onAttachmentPreview = (_, _, _) => gate.future;
        final origin = FocusNode();
        addTearDown(origin.dispose);
        var exported = 0;

        await t.pumpWidget(
          _wrap(
            WorkspaceAttachmentPreview(
              request: ReadAttachmentRequest(
                'synthetic',
                origin,
                WorkspaceAttachmentView(
                  id: 'att-1',
                  name: 'archive.bin',
                  size: BigInt.from(32),
                  previewable: true,
                  slowSaveWarning: false,
                ),
              ),
              session: 's-1',
              onClose: () {},
              onExport: (_) async {
                exported++;
              },
            ),
          ),
        );

        expect(
          find.byKey(const Key('workspace-attachment-loading')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('workspace-attachment-loading')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );

        gate.complete(null);
        await t.pumpAndSettle();

        final exportButton = find.byKey(
          const Key('workspace-attachment-preview-export'),
        );
        expect(exportButton, findsOneWidget);
        expect(find.text('保存到本机'), findsOneWidget);
        await t.tap(exportButton);
        await t.pumpAndSettle();
        expect(exported, 1);
      },
    );
  });

  group('P1 RemoteSources DropboxDisabled & pickFolderMode guards', () {
    const singleWebdav = ConnectionSummaryView(
      id: 'dav-1',
      kind: ConnectionKindView.webDav,
      displayName: '合成 WebDAV',
    );

    testWidgets(
      'DropboxDisabled shows inline status with 去配置 action opening DropboxAppKeyDialog',
      (t) async {
        api.remoteDropboxDisabled = true;
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          _wrap(RemoteSourcesPanel(host: host, onClose: () {})),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('add-dropbox')));
        await t.pumpAndSettle();

        expect(
          find.byKey(const Key('remote-dropbox-disabled')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('remote-configure-dropbox')),
          findsOneWidget,
        );
        expect(find.text('去配置'), findsOneWidget);

        await t.tap(find.byKey(const Key('remote-configure-dropbox')));
        await t.pumpAndSettle();
        expect(find.byType(DropboxAppKeyDialog), findsOneWidget);
      },
    );

    testWidgets(
      'pickFolderMode stays on connections with single connection and disables confirm on browse error',
      (t) async {
        api.remoteConnections = const [singleWebdav];
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          _wrap(
            RemoteSourcesPanel(
              host: host,
              pickFolderMode: true,
              onClose: () {},
              onSelectFolder: (_) {},
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(find.byKey(const Key('remote-manager')), findsOneWidget);
        expect(find.text('选择存储位置'), findsOneWidget);

        // Browse succeeds: footer button enabled.
        await t.tap(find.byKey(const Key('connection-dav-1')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('remote-browser')), findsOneWidget);
        expect(
          t
              .widget<KButton>(find.byKey(const Key('remote-use-folder')))
              .onPressed,
          isNotNull,
        );

        // Refresh fails with error: footer button disabled.
        api.nextBrowseError = RemoteErrorView.networkUnavailable;
        await t.tap(find.byKey(const Key('remote-browser-menu')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('browser-refresh')));
        await t.pumpAndSettle();
        expect(
          t
              .widget<KButton>(find.byKey(const Key('remote-use-folder')))
              .onPressed,
          isNull,
        );
      },
    );
  });

  group('Stage 4 typed Rust enum wiring', () {
    testWidgets(
      'PasswordGeneratorPanel displays distinct errors for invalidExcludedChars and emptyCharacterClass',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          _wrap(
            PasswordGeneratorPanel.standalone(
              host: host,
              compact: false,
              onClose: () {},
            ),
          ),
        );
        await t.pumpAndSettle();

        api.generatorError = GeneratorErrorView.invalidExcludedChars;
        await t.tap(find.byKey(const Key('generator-regenerate')));
        await t.pumpAndSettle();
        expect(find.text('排除字符仅限半角 ASCII，且最多 96 个'), findsOneWidget);

        api.generatorError = GeneratorErrorView.emptyCharacterClass;
        await t.tap(find.byKey(const Key('generator-regenerate')));
        await t.pumpAndSettle();
        expect(find.text('排除规则排空了某类已选字符，请减少排除字符或取消该类'), findsOneWidget);
      },
    );

    testWidgets(
      'SaveBlockBanner renders distinct conflict copy with and without onDiscard',
      (t) async {
        await t.pumpWidget(
          _wrap(
            SaveBlockBanner(
              kind: SaveBlockKindView.conflict,
              onReload: () {},
              onDiscard: () {},
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.text('密码库版本冲突，当前内容未被覆盖。可先复制内容，重新加载将放弃当前草稿。'),
          findsOneWidget,
        );

        await t.pumpWidget(
          _wrap(
            SaveBlockBanner(kind: SaveBlockKindView.conflict, onReload: () {}),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('密码库版本冲突。'), findsOneWidget);
      },
    );

    testWidgets(
      'DropboxAppKeyDialog renders distinct blocked notices for activeDropboxVault and unavailable',
      (t) async {
        api
          ..canChangeDropboxAppKey = false
          ..useBlockReasonOverride = true
          ..blockReasonOverride =
              DropboxAppKeyBlockReasonView.activeDropboxVault;
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          _wrap(DropboxAppKeyDialog(host: host, onClose: (_) {})),
        );
        await t.pumpAndSettle();
        expect(
          t
              .widget<KRemoteStatus>(
                find.byKey(const Key('dropbox-app-key-locked-notice')),
              )
              .message,
          '请先锁定当前 Dropbox 密码库后再修改',
        );

        api.blockReasonOverride = DropboxAppKeyBlockReasonView.unavailable;
        await host.notifyChanged();
        await t.pumpAndSettle();
        expect(
          t
              .widget<KRemoteStatus>(
                find.byKey(const Key('dropbox-app-key-locked-notice')),
              )
              .message,
          '当前无法修改 Dropbox App Key，请稍后重试',
        );
      },
    );
  });
}
