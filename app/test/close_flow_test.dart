import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/host/close_flow.dart';
import 'package:keelune/pages/unlock_page.dart' show CloseAuthentication;
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

void main() {
  final api = _CloseFixture();
  RustLib.initMock(api: api);
  late EffectHost host;
  late GlobalKey<NavigatorState> navigator;
  late ValueNotifier<CloseAuthentication?> authentication;

  setUp(() {
    host = EffectHost(const PlatformChannel(), observeSystemEvents: false);
    navigator = GlobalKey<NavigatorState>();
    authentication = ValueNotifier(null);
    api.reset();
  });

  tearDown(() {
    authentication.dispose();
    host.dispose();
  });

  Future<void> buildApp(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      theme: keeluneTheme(brightness: Brightness.light),
      home: const Scaffold(body: Text('原窗口')),
    ),
  );

  testWidgets('启动保存后显示失败原因，原窗口仍在', (t) async {
    api.save = const CloseReplyView(
      status: CloseStatusView.startSave,
      canSave: false,
      save: DraftSaveReplyView(
        effects: [],
        events: [
          DraftSaveEventView(
            kind: DraftSaveEventKindView.failed,
            issue: DraftSaveIssueView.stageFailed,
          ),
        ],
      ),
    );
    await buildApp(t);
    final request = handleCloseRequest(
      host,
      navigator,
      authentication,
      'actual-close-id',
      CloseScopeView.window,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('保存并关闭'));
    await t.pumpAndSettle();
    expect(await request, isFalse);
    expect(find.text('原窗口'), findsOneWidget);
    expect(find.byKey(const Key('k-toast')), findsOneWidget);
    expect(api.decisions, [('actual-close-id', CloseDecisionView.save)]);
    expect(api.requests.toSet(), {'actual-close-id'});
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
  });

  testWidgets('锁态认证取消时交回准确的退出请求并保留窗口', (t) async {
    api.save = const CloseReplyView(
      status: CloseStatusView.authenticate,
      canSave: false,
      reply: changed,
    );
    await buildApp(t);
    bool? finished;
    handleCloseRequest(
      host,
      navigator,
      authentication,
      'actual-quit-id',
      CloseScopeView.process,
    ).then((value) => finished = value);
    await t.pumpAndSettle();
    await t.tap(find.text('保存并退出'));
    await t.pumpAndSettle();
    expect(authentication.value?.cancel, '取消退出');
    authentication.value!.onCancel();
    await t.pump();
    await t.pumpAndSettle();
    expect(api.decisions, [
      ('actual-quit-id', CloseDecisionView.save),
      ('actual-quit-id', CloseDecisionView.continueEditing),
    ]);
    expect(authentication.value, isNull);
    expect(finished, isFalse);
    expect(find.text('原窗口'), findsOneWidget);
    expect(api.requests.toSet(), {'actual-quit-id'});
  });

  testWidgets('认证通过后执行一次保存，收到放行才关闭窗口', (t) async {
    api.save = const CloseReplyView(
      status: CloseStatusView.authenticate,
      canSave: false,
      reply: changed,
    );
    await buildApp(t);
    bool? finished;
    handleCloseRequest(
      host,
      navigator,
      authentication,
      'authenticated-close',
      CloseScopeView.window,
    ).then((value) => finished = value);
    await t.pumpAndSettle();
    await t.tap(find.text('保存并关闭'));
    await t.pumpAndSettle();
    expect(finished, isNull);

    api.status = const CloseReplyView(
      status: CloseStatusView.startSave,
      canSave: false,
      save: DraftSaveReplyView(
        effects: [],
        events: [DraftSaveEventView(kind: DraftSaveEventKindView.saved)],
      ),
    );
    api.afterSave = const CloseReplyView(
      status: CloseStatusView.allow,
      canSave: false,
    );
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(finished, isTrue);
    expect(authentication.value, isNull);
    expect(api.savedStarts, 1);
    expect(api.decisions, [('authenticated-close', CloseDecisionView.save)]);
  });
}

class _CloseFixture extends AccessFixture {
  static const cancel = CloseReplyView(
    status: CloseStatusView.cancel,
    canSave: false,
  );
  late CloseReplyView save;
  CloseReplyView afterSave = cancel;
  int savedStarts = 0;
  var status = const CloseReplyView(
    status: CloseStatusView.confirm,
    canSave: true,
  );
  final requests = <String>[];
  final decisions = <(String, CloseDecisionView)>[];

  void reset() {
    requests.clear();
    decisions.clear();
    savedStarts = 0;
    afterSave = cancel;
    status = const CloseReplyView(
      status: CloseStatusView.confirm,
      canSave: true,
    );
  }

  @override
  CloseReplyView crateApiSessionRequestClose({
    required String requestId,
    required CloseScopeView scope,
  }) {
    requests.add(requestId);
    final result = status;
    if (result.status == CloseStatusView.startSave) {
      savedStarts++;
      status = afterSave;
    }
    return result;
  }

  @override
  CloseReplyView crateApiSessionDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    decisions.add((requestId, decision));
    if (decision != CloseDecisionView.save) return status = cancel;
    status = save.status == CloseStatusView.authenticate ? save : cancel;
    return save;
  }
}
