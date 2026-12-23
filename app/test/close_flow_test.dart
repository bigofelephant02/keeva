import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/close_flow.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _Platform extends PlatformChannel {
  final changes = StreamController<void>.broadcast();
  @override
  Stream<void> stateChanges() => changes.stream;
  @override
  Future<void> notifyStateChanged() async {}
}

void main() {
  final api = _CloseFixture();
  RustLib.initMock(api: api);
  late _Platform platform;
  late EffectHost host;
  late GlobalKey<NavigatorState> navigator;
  late bool composing, unsubmitted;
  setUp(() {
    api.reset();
    composing = false;
    unsubmitted = false;
  });

  Future<void> buildApp(WidgetTester t) async {
    platform = _Platform();
    host = EffectHost(platform, observeSystemEvents: false);
    navigator = GlobalKey<NavigatorState>();
    addTearDown(() {
      host.dispose();
      unawaited(platform.changes.close());
    });
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: keevaTheme(brightness: Brightness.light),
        home: const Scaffold(body: Text('原窗口')),
      ),
    );
  }

  Future<bool> request({CloseScopeView scope = CloseScopeView.window}) =>
      handleCloseRequest(
        host,
        navigator,
        'close-id',
        scope,
        canRequestClose: () =>
            !composing && navigator.currentState?.canPop() == false,
        hasUnsubmittedInput: () => unsubmitted,
      );

  testWidgets('输入法组合时拒绝关窗和退出，保留输入', (t) async {
    await buildApp(t);
    composing = true;
    unsubmitted = true;
    expect(await request(), isFalse);
    expect(await request(scope: CloseScopeView.process), isFalse);
    expect(api.requests, isEmpty);
    expect(find.byKey(const Key('close-confirmation')), findsNothing);
  });

  testWidgets('Rust 拒绝的输入经确认后可继续编辑', (t) async {
    await buildApp(t);
    unsubmitted = true;
    api.status = const CloseReplyView.confirm(canSave: false);
    final pending = request();
    await t.pumpAndSettle();
    expect(api.unsubmittedInputs, [true]);
    expect(find.text('保存并关闭'), findsNothing);
    expect(find.text('放弃并关闭'), findsOneWidget);
    expect(find.text('当前无法保存，未保存的修改将丢失'), findsOneWidget);
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(await pending, isFalse);
    expect(api.decisions, [('close-id', CloseDecisionView.continueEditing)]);
  });

  testWidgets('确认期间的退出请求保留原弹窗', (t) async {
    await buildApp(t);
    final pending = request();
    await t.pumpAndSettle();
    expect(await request(scope: CloseScopeView.process), isFalse);
    expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
    expect(api.requests, ['close-id']);
    expect(find.text('可先保存修改，或直接放弃未保存的更改'), findsOneWidget);
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(await pending, isFalse);
  });

  testWidgets('保存失败后保留原窗口并显示原因', (t) async {
    api.save = const CloseReplyView.startSave(
      reply: ReplyView(
        changed: false,
        effects: [],
        events: [
          EventView.save(
            event: SaveEventView.failed(issue: DraftSaveIssueView.writeFailed),
          ),
        ],
      ),
    );
    api.afterSave = const CloseReplyView.confirm(canSave: true);
    await buildApp(t);
    final pending = request();
    await t.pumpAndSettle();
    await t.tap(find.text('保存并关闭'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
    expect(find.byKey(const Key('k-toast')), findsNothing);
    expect(api.decisions, [('close-id', CloseDecisionView.save)]);
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(await pending, isFalse);
    expect(find.text('原窗口'), findsOneWidget);
  });

  testWidgets('系统超时只撤销同一个关闭请求', (t) async {
    await buildApp(t);
    final pending = request(scope: CloseScopeView.process);
    await t.pumpAndSettle();
    api.activeRequests.add('other-id');
    api.activeRequests.remove('other-id');
    platform.changes.add(null);
    await t.pumpAndSettle();
    expect(find.text('保存并退出'), findsOneWidget);
    expect(api.decisions, isEmpty);
    api.activeRequests.remove('close-id');
    platform.changes.add(null);
    await t.pumpAndSettle();
    expect(await pending, isFalse);
    expect(api.decisions, isEmpty);
    expect(find.text('保存并退出'), findsNothing);
    expect(find.text('原窗口'), findsOneWidget);
  });

  testWidgets('保存一次，收到放行后才关闭窗口', (t) async {
    api.save = const CloseReplyView.startSave(
      reply: ReplyView(
        changed: true,
        effects: [],
        events: [
          EventView.save(
            event: SaveEventView.saved(
              entryId: 'entry',
              groupId: 'group',
              newlyCreated: false,
              groupChanged: false,
              targetScope: BrowseScopeView(kind: ScopeKindView.all),
              clearSearch: false,
              rememberScope: false,
            ),
          ),
        ],
      ),
    );
    api.afterSave = const CloseReplyView.allow(reply: unchanged);
    await buildApp(t);
    bool? finished;
    final pending = request().then((value) => finished = value);
    await t.pumpAndSettle();
    expect(finished, isNull);
    await t.tap(find.text('保存并关闭'));
    await t.pumpAndSettle();
    expect(await pending, isTrue);
    expect(api.decisions, [('close-id', CloseDecisionView.save)]);
    expect(api.requests, ['close-id', 'close-id']);
  });

  testWidgets('保存受阻时可放弃草稿退出，但不能保存', (t) async {
    api.status = const CloseReplyView.confirm(canSave: false);
    await buildApp(t);
    final pending = request(scope: CloseScopeView.process);
    await t.pumpAndSettle();
    expect(find.text('保存并退出'), findsNothing);
    await t.tap(find.text('放弃并退出'));
    await t.pumpAndSettle();
    expect(await pending, isTrue);
    expect(api.decisions, [('close-id', CloseDecisionView.discard)]);
  });

  testWidgets('保存并关闭进行中显示加载弹窗，完成后消失', (t) async {
    api.status = const CloseReplyView.waitForSave();
    api.afterSave = const CloseReplyView.allow(reply: unchanged);
    await buildApp(t);
    final pendingSave = Completer<ReplyView>();
    final done = host.run(pendingSave.future);
    final closing = request(scope: CloseScopeView.window);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);
    expect(find.byKey(const Key('close-flow-saving-spinner')), findsOneWidget);
    api.status = const CloseReplyView.allow(reply: unchanged);
    pendingSave.complete(
      const ReplyView(
        changed: true,
        effects: [],
        events: [EventView.closeSaveSettled(requestId: 'close-id')],
      ),
    );
    await done;
    await t.pumpAndSettle();
    expect(await closing, isTrue);
    expect(find.byKey(const Key('close-flow-saving')), findsNothing);
  });

  testWidgets('WaitForSave 在保存失败或会话失效时遵循 Core Cancel，不自行推断成功', (t) async {
    api.status = const CloseReplyView.waitForSave();
    await buildApp(t);
    final pendingSave = Completer<ReplyView>();
    final done = host.run(pendingSave.future);
    final closing = request(scope: CloseScopeView.window);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

    // Unrelated event id does not settle or abort.
    await host.run(
      const ReplyView(
        changed: false,
        effects: [],
        events: [EventView.closeSaveSettled(requestId: 'other-close')],
      ),
    );
    await t.pump();
    expect(api.requests, ['close-id']);

    // Real terminal CloseSaveSettled with Core returning Cancel -> returns false.
    api.status = const CloseReplyView.cancel();
    pendingSave.complete(
      const ReplyView(
        changed: true,
        effects: [],
        events: [EventView.closeSaveSettled(requestId: 'close-id')],
      ),
    );
    await done;
    await t.pumpAndSettle();
    expect(await closing, isFalse);
    expect(find.byKey(const Key('close-flow-saving')), findsNothing);
    expect(api.requests, ['close-id', 'close-id']);
    expect(api.decisions, isEmpty);
  });
}

class _CloseFixture extends AccessFixture {
  var status = const CloseReplyView.confirm(canSave: true);
  var save = const CloseReplyView.cancel();
  var afterSave = const CloseReplyView.cancel();
  final activeRequests = <String>{};
  final requests = <String>[];
  final unsubmittedInputs = <bool?>[];
  final decisions = <(String, CloseDecisionView)>[];

  void reset() {
    status = const CloseReplyView.confirm(canSave: true);
    save = const CloseReplyView.cancel();
    afterSave = const CloseReplyView.cancel();
    activeRequests.clear();
    requests.clear();
    unsubmittedInputs.clear();
    decisions.clear();
  }

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      activeRequests.contains(requestId);

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) => false;

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    unsubmittedInputs.add(unsubmitted);
    requests.add(requestId);
    switch (status) {
      case CloseReplyView_Allow() || CloseReplyView_Cancel():
        activeRequests.remove(requestId);
      case CloseReplyView_Confirm() ||
          CloseReplyView_StartSave() ||
          CloseReplyView_WaitForSave():
        activeRequests.add(requestId);
    }
    return status;
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    decisions.add((requestId, decision));
    final reply = switch (decision) {
      CloseDecisionView.continueEditing => const CloseReplyView.cancel(),
      CloseDecisionView.discard => const CloseReplyView.allow(reply: unchanged),
      CloseDecisionView.save => () {
        status = afterSave;
        return save;
      }(),
    };
    switch (reply) {
      case CloseReplyView_Allow() || CloseReplyView_Cancel():
        activeRequests.remove(requestId);
      case CloseReplyView_Confirm() ||
          CloseReplyView_StartSave() ||
          CloseReplyView_WaitForSave():
        activeRequests.add(requestId);
    }
    return reply;
  }
}
