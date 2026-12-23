import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/autofill_picker.dart';
import 'package:keeva/pages/passkey_flow_views.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

class _PasskeyTestApi implements RustLibApi {
  AccessPhase phase = AccessPhase.unlocked;

  @override
  AccessView crateApiAccessAccessView() => AccessView(
    phase: phase,
    target: const VaultSummary(
      id: 'v-a',
      sourceKind: VaultSourceKindView.local,
      displayName: 'Vault A',
      fileName: 'a.kdbx',
      directory: '/synthetic',
      readOnly: false,
      canRevealInFileManager: true,
    ),
    recent: const [],
    actions: const [],
    autoQuickUnlockReady: false,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopPlatform extends PlatformChannel {
  const _NoopPlatform();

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
}

class _RecordingBridge extends AndroidFillBridge {
  final completeCreateCalls = <String>[];
  final completeAssertCalls = <({String token, bool confirmed})>[];
  int cancelCalls = 0;

  @override
  Future<SystemFillCompletion> completePasskeyAssert({
    required String entryToken,
    String? title,
    String? username,
    bool confirmed = false,
  }) async {
    completeAssertCalls.add((token: entryToken, confirmed: confirmed));
    return const SystemFillCompletion(SystemFillStatus.done);
  }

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

Widget _wrap(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light),
  home: Scaffold(body: child),
);

PasskeyCreatePreviewView _preview({
  bool canSave = true,
  PasskeyBlockReasonView? blockReason,
  bool originVerifiedByBrowser = false,
  List<PasskeyCreateCandidateView> candidates = const [],
}) => PasskeyCreatePreviewView(
  sessionId: 'sess-1',
  rpId: 'example.invalid',
  rpName: 'Example',
  originLabel: originVerifiedByBrowser
      ? 'https://example.invalid'
      : 'android:apk-key-hash:synthetic',
  appId: 'com.synthetic.app',
  originVerifiedByBrowser: originVerifiedByBrowser,
  username: 'alice@example.invalid',
  userDisplayName: 'Alice',
  prefillTitle: 'Example',
  prefillUsername: 'alice@example.invalid',
  prefillUrl: 'https://example.invalid',
  candidates: candidates,
  canSave: canSave,
  blockReason: blockReason,
);

void main() {
  final api = _PasskeyTestApi();
  RustLib.initMock(api: api);

  testWidgets(
    'PasskeyOriginSummaryCard shows package name, rpId, and native warning when unverified',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          const PasskeyOriginSummaryCard(
            rpId: 'example.invalid',
            originLabel: 'android:apk-key-hash:synthetic',
            originVerifiedByBrowser: false,
            appId: 'com.synthetic.app',
          ),
        ),
      );
      expect(find.text('example.invalid'), findsOneWidget);
      expect(find.text('com.synthetic.app'), findsOneWidget);
      expect(
        find.byKey(const Key('passkey-origin-unverified-warning')),
        findsOneWidget,
      );

      await tester.pumpWidget(
        _wrap(
          const PasskeyOriginSummaryCard(
            rpId: 'example.invalid',
            originLabel: 'https://example.invalid',
            originVerifiedByBrowser: true,
            appId: 'com.android.chrome',
          ),
        ),
      );
      expect(
        find.byKey(const Key('passkey-origin-unverified-warning')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'PasskeyCreateFlowView blocks creation when read-only and requires overwrite confirmation for existing passkey',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _wrap(
            PasskeyCreateFlowView(
              preview: _preview(
                canSave: false,
                blockReason: PasskeyBlockReasonView.readOnly,
              ),
              busy: false,
              saving: false,
              onCancel: () {},
              onConfirmExisting: (_, _) {},
              onConfirmNewLogin: (_, _, _) {},
            ),
          ),
        );
        expect(find.byKey(const Key('passkey-create-blocked')), findsOneWidget);
        expect(find.textContaining('只读'), findsOneWidget);

        PasskeyCreateCandidateView? confirmedCandidate;
        bool? confirmedOverwrite;
        const candidate = PasskeyCreateCandidateView(
          entryId: 's/e-existing',
          title: 'Example Account',
          username: 'alice@example.invalid',
          hasExistingPasskey: true,
          existingPasskeyRpId: 'example.invalid',
        );
        await tester.pumpWidget(
          _wrap(
            PasskeyCreateFlowView(
              preview: _preview(candidates: const [candidate]),
              busy: false,
              saving: false,
              onCancel: () {},
              onConfirmExisting: (c, overwrite) {
                confirmedCandidate = c;
                confirmedOverwrite = overwrite;
              },
              onConfirmNewLogin: (_, _, _) {},
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('passkey-bind-s/e-existing')),
        );
        await tester.pump();
        expect(confirmedCandidate, isNull);
        expect(
          find.byKey(const Key('passkey-overwrite-confirm')),
          findsOneWidget,
        );
        expect(find.textContaining('历史版本'), findsOneWidget);

        await tester.tap(find.text('确认覆盖'));
        await tester.pump();
        expect(confirmedCandidate, candidate);
        expect(confirmedOverwrite, isTrue);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'AutofillFlowPage passkey_create never completes registration when save fails or is uncertain',
    (tester) async {
      final host = EffectHost(
        const _NoopPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final bridge = _RecordingBridge();

      await tester.pumpWidget(
        _wrap(
          AutofillFlowPage(
            host: host,
            bridge: bridge,
            request: const PendingSystemFillRequest(
              mode: 'passkey_create',
              appId: 'com.android.chrome',
              rawCallingOrigin: 'https://example.invalid',
              requestJson: '{}',
            ),
            clock: () => BigInt.from(1000),
            passkeyPrepareCreateFn: (_, _) =>
                _preview(originVerifiedByBrowser: true, candidates: const []),
            passkeyConfirmCreateFn: (_, _) => const ReplyView(
              changed: false,
              effects: [],
              events: [
                EventView.save(
                  event: SaveEventView.failed(
                    issue: DraftSaveIssueView.outcomeUncertain,
                  ),
                ),
              ],
            ),
            passkeyCancelCreateFn: (_) {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('passkey-create-new-submit')));
      await tester.pumpAndSettle();

      expect(bridge.completeCreateCalls, isEmpty);
      expect(find.byKey(const Key('passkey-create-error')), findsOneWidget);
    },
  );

  testWidgets(
    'AutofillFlowPage passkey_create completes registration only after PasskeyCreated event',
    (tester) async {
      final host = EffectHost(
        const _NoopPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      final bridge = _RecordingBridge();

      await tester.pumpWidget(
        _wrap(
          AutofillFlowPage(
            host: host,
            bridge: bridge,
            request: const PendingSystemFillRequest(
              mode: 'passkey_create',
              appId: 'com.android.chrome',
              rawCallingOrigin: 'https://example.invalid',
              requestJson: '{}',
            ),
            clock: () => BigInt.from(1000),
            passkeyPrepareCreateFn: (_, _) =>
                _preview(originVerifiedByBrowser: true, candidates: const []),
            passkeyConfirmCreateFn: (_, _) => const ReplyView(
              changed: true,
              effects: [],
              events: [
                EventView.save(
                  event: SaveEventView.passkeyCreated(
                    sessionId: 'sess-1',
                    entryId: 's/e-new',
                    groupId: 'g-root',
                  ),
                ),
              ],
            ),
            passkeyCancelCreateFn: (_) {},
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('passkey-create-new-submit')));
      await tester.pumpAndSettle();

      expect(bridge.completeCreateCalls, ['sess-1']);
      expect(find.byKey(const Key('passkey-create-error')), findsNothing);
    },
  );
}
