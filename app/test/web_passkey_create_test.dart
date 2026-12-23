import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/web_passkey_create.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _CreateApi extends AccessFixture {
  WebPasskeyCreateView? create;
  final confirmations = <PasskeyCreateConfirmInput>[];
  final cancellations = <String>[];
  ReplyView Function(PasskeyCreateConfirmInput)? onConfirm;
  ReplyView Function(String)? onCancel;

  void resetCreate() {
    create = null;
    confirmations.clear();
    cancellations.clear();
    onConfirm = null;
    onCancel = null;
  }

  @override
  WebPasskeyCreateView? crateApiPasskeyAutofillWebPasskeyCreateView() => create;

  @override
  ReplyView crateApiPasskeyAutofillConfirmWebPasskeyCreate({
    required PasskeyCreateConfirmInput input,
  }) {
    confirmations.add(input);
    return onConfirm?.call(input) ?? changed;
  }

  @override
  ReplyView crateApiPasskeyAutofillCancelWebPasskeyCreate({
    required String sessionId,
  }) {
    cancellations.add(sessionId);
    return onCancel?.call(sessionId) ?? changed;
  }
}

class _NoopPlatform extends PlatformChannel {
  const _NoopPlatform();

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> notifyStateChanged() async {}
}

WebPasskeyCreateView _create({
  String sessionId = 'create-1',
  String requestId = 'request-1',
  WebPasskeyCreatePhaseView phase =
      const WebPasskeyCreatePhaseView.pendingConfirm(),
  List<PasskeyCreateCandidateView> candidates = const [],
  bool? canSave,
  PasskeyBlockReasonView? blockReason,
  String title = 'Beacon',
}) => WebPasskeyCreateView(
  sessionId: sessionId,
  requestId: requestId,
  session: 'synthetic-vault-session',
  rpId: 'beacon.example',
  rpName: 'Beacon',
  originLabel: 'https://accounts.beacon.example',
  username: 'demo@beacon.example',
  userDisplayName: 'Demo',
  prefillTitle: title,
  prefillUsername: 'demo@beacon.example',
  prefillUrl: 'https://accounts.beacon.example',
  candidates: candidates,
  phase: phase,
  canSave: canSave ?? phase is WebPasskeyCreatePhaseView_PendingConfirm,
  blockReason: blockReason,
);

const _existing = PasskeyCreateCandidateView(
  entryId: 'synthetic-entry',
  title: 'Beacon account',
  username: 'demo@beacon.example',
  hasExistingPasskey: true,
  existingPasskeyRpId: 'beacon.example',
);

class _CreateHarness {
  _CreateHarness(this.tester)
    : host = EffectHost(const _NoopPlatform(), observeSystemEvents: false) {
    presenter = WebPasskeyCreatePresenter(
      host: host,
      contextGetter: () => context,
      canPresent: () => canPresent,
    );
  }

  final WidgetTester tester;
  final EffectHost host;
  late final WebPasskeyCreatePresenter presenter;
  BuildContext? context;
  bool canPresent = true;

  Future<void> mount({bool saving = false}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      try {
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        presenter.dispose();
        host.dispose();
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (captured) {
              context = captured;
              return const Text('Synthetic workspace');
            },
          ),
        ),
      ),
    );
    presenter.schedule();
    if (saving) {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    } else {
      await tester.pumpAndSettle();
    }
  }

  Future<void> refresh() async {
    await host.run(changed);
    presenter.schedule();
    await tester.pumpAndSettle();
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));

Future<void> _tap(WidgetTester tester, String key) async {
  final target = _key(key);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  final api = _CreateApi();
  RustLib.initMock(api: api);
  setUp(api.resetCreate);

  Future<_CreateHarness> open(
    WidgetTester tester,
    WebPasskeyCreateView view,
  ) async {
    api.create = view;
    final harness = _CreateHarness(tester);
    await harness.mount(saving: view.phase is WebPasskeyCreatePhaseView_Saving);
    return harness;
  }

  testWidgets(
    'pending request presents one modal with verified website metadata',
    (tester) async {
      final harness = await open(tester, _create());
      expect(find.byType(WebPasskeyCreateDialog), findsOneWidget);
      expect(find.text('beacon.example'), findsOneWidget);
      expect(find.text('https://accounts.beacon.example'), findsWidgets);
      expect(_key('passkey-origin-unverified-warning'), findsNothing);
      expect(_key('passkey-create-new-submit'), findsOneWidget);
      harness.presenter.schedule();
      harness.presenter.schedule();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(WebPasskeyCreateDialog), findsOneWidget);
      expect(api.confirmations, isEmpty);
      expect(api.cancellations, isEmpty);
    },
  );

  testWidgets('a missing projection does not present a create modal', (
    tester,
  ) async {
    final harness = _CreateHarness(tester);
    await harness.mount();
    harness.presenter.schedule();
    await tester.pumpAndSettle();
    expect(find.byType(WebPasskeyCreateDialog), findsNothing);
    expect(api.confirmations, isEmpty);
    expect(api.cancellations, isEmpty);
  });

  testWidgets('presenter waits until the shell can present a pending request', (
    tester,
  ) async {
    api.create = _create();
    final harness = _CreateHarness(tester)..canPresent = false;
    await harness.mount();
    expect(find.byType(WebPasskeyCreateDialog), findsNothing);
    harness.canPresent = true;
    harness.presenter.schedule();
    await tester.pumpAndSettle();
    expect(find.byType(WebPasskeyCreateDialog), findsOneWidget);
  });

  testWidgets(
    'creating a login submits edited fields and rereads the Rust phase',
    (tester) async {
      api.onConfirm = (_) {
        api.create = _create(
          phase: const WebPasskeyCreatePhaseView.completed(
            entryId: 'new-entry',
            groupId: 'root-group',
          ),
        );
        return changed;
      };
      await open(tester, _create());
      await tester.enterText(_key('passkey-new-title'), 'Synthetic title');
      await tester.enterText(
        _key('passkey-new-username'),
        'edited@beacon.example',
      );
      await tester.enterText(
        _key('passkey-new-url'),
        'https://accounts.beacon.example/login',
      );
      await _tap(tester, 'passkey-create-new-submit');
      expect(api.confirmations, const [
        PasskeyCreateConfirmInput(
          sessionId: 'create-1',
          target: PasskeyCreateTargetInput.newLogin(
            title: 'Synthetic title',
            username: 'edited@beacon.example',
            url: 'https://accounts.beacon.example/login',
          ),
          overwriteConfirmed: false,
        ),
      ]);
      expect(_key('web-passkey-create-terminal'), findsOneWidget);
      expect(_key('passkey-create-new-submit'), findsNothing);
      expect(api.cancellations, isEmpty);
    },
  );

  testWidgets('binding without an existing passkey submits without overwrite', (
    tester,
  ) async {
    await open(
      tester,
      _create(
        candidates: const [
          PasskeyCreateCandidateView(
            entryId: 'synthetic-empty-entry',
            title: 'Beacon account',
            username: 'demo@beacon.example',
            hasExistingPasskey: false,
          ),
        ],
      ),
    );
    await _tap(tester, 'passkey-bind-synthetic-empty-entry');
    expect(api.confirmations, const [
      PasskeyCreateConfirmInput(
        sessionId: 'create-1',
        target: PasskeyCreateTargetInput.existing(
          entryId: 'synthetic-empty-entry',
        ),
        overwriteConfirmed: false,
      ),
    ]);
  });

  testWidgets(
    'overwriting an existing passkey requires a second confirmation',
    (tester) async {
      await open(tester, _create(candidates: const [_existing]));
      await _tap(tester, 'passkey-bind-synthetic-entry');
      expect(_key('passkey-overwrite-confirm'), findsOneWidget);
      expect(api.confirmations, isEmpty);
      expect(find.textContaining('历史版本'), findsOneWidget);
      await tester.tap(find.text('确认覆盖'));
      await tester.pumpAndSettle();
      expect(api.confirmations, const [
        PasskeyCreateConfirmInput(
          sessionId: 'create-1',
          target: PasskeyCreateTargetInput.existing(entryId: 'synthetic-entry'),
          overwriteConfirmed: true,
        ),
      ]);
    },
  );

  for (final useEscape in [false, true]) {
    testWidgets(
      'pending ${useEscape ? 'Escape' : 'cancel button'} cancels once and closes',
      (tester) async {
        api.onCancel = (_) {
          api.create = null;
          return changed;
        };
        await open(tester, _create());
        if (useEscape) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        } else {
          await _tap(tester, 'autofill-cancel');
        }
        expect(api.cancellations, ['create-1']);
        expect(api.confirmations, isEmpty);
        expect(find.byType(WebPasskeyCreateDialog), findsNothing);
      },
    );
  }

  testWidgets('saving cannot cancel through button, Escape or modal scrim', (
    tester,
  ) async {
    await open(
      tester,
      _create(phase: const WebPasskeyCreatePhaseView.saving()),
    );
    expect(find.text('正在保存通行密钥…'), findsOneWidget);
    final submit = _key('passkey-create-new-submit');
    expect(tester.widget<KButton>(submit).onPressed, isNull);
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pump();
    final cancel = _key('autofill-cancel');
    if (cancel.evaluate().isNotEmpty) {
      expect(tester.widget<KIconAction>(cancel).onPressed, isNull);
      await tester.tap(cancel);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(WebPasskeyCreateDialog), findsOneWidget);
    expect(api.cancellations, isEmpty);
    expect(api.confirmations, isEmpty);
  });

  for (final (name, phase, message) in const [
    (
      'completed',
      WebPasskeyCreatePhaseView.completed(
        entryId: 'synthetic-entry',
        groupId: 'root-group',
      ),
      '通行密钥已保存到密码库',
    ),
    (
      'readback uncertain',
      WebPasskeyCreatePhaseView.readbackUncertain(),
      '无法确认保存结果，未向网站返回注册结果，请返回密码库检查是否已保存',
    ),
    (
      'failed',
      WebPasskeyCreatePhaseView.failed(
        error: PasskeySessionErrorView.saveFailed,
      ),
      '保存通行密钥失败，未向网站返回注册结果',
    ),
  ]) {
    testWidgets('$name displays a terminal result with dismiss only', (
      tester,
    ) async {
      api.onCancel = (_) {
        api.create = null;
        return changed;
      };
      await open(tester, _create(phase: phase));
      expect(_key('web-passkey-create-terminal'), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(_key('web-passkey-create-dismiss'), findsOneWidget);
      expect(_key('passkey-create-new-submit'), findsNothing);
      expect(_key('passkey-bind-synthetic-entry'), findsNothing);
      await _tap(tester, 'web-passkey-create-dismiss');
      expect(api.cancellations, ['create-1']);
      expect(api.confirmations, isEmpty);
      expect(find.byType(WebPasskeyCreateDialog), findsNothing);
    });
  }

  testWidgets(
    'a revoked projection closes the modal without submitting cancel',
    (tester) async {
      final harness = await open(tester, _create());
      api.create = null;
      await harness.refresh();
      expect(find.byType(WebPasskeyCreateDialog), findsNothing);
      expect(api.cancellations, isEmpty);
      expect(api.confirmations, isEmpty);
    },
  );

  testWidgets(
    'a replaced request closes the old modal and drops its unsubmitted input',
    (tester) async {
      final harness = await open(tester, _create());
      await tester.enterText(
        _key('passkey-new-title'),
        'Unsubmitted old title',
      );
      harness.canPresent = false;
      api.create = _create(
        sessionId: 'create-2',
        requestId: 'request-2',
        title: 'New request title',
      );
      await harness.refresh();
      expect(find.byType(WebPasskeyCreateDialog), findsNothing);
      expect(api.cancellations, isEmpty);
      expect(api.confirmations, isEmpty);
      harness.canPresent = true;
      harness.presenter.schedule();
      await tester.pumpAndSettle();
      expect(find.byType(WebPasskeyCreateDialog), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: _key('passkey-new-title'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'New request title',
      );
    },
  );

  testWidgets(
    'disposing after Navigator detaches leaves no pending route error',
    (tester) async {
      final harness = await open(tester, _create());
      await tester.pumpWidget(const SizedBox.shrink());
      harness.presenter.dispose();
      harness.presenter.schedule();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(api.cancellations, isEmpty);
      expect(api.confirmations, isEmpty);
    },
  );
}
