import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/close_flow.dart'
    show showExternalModificationConflict;
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

void main() {
  final api = _ConflictFixture();
  RustLib.initMock(api: api);

  testWidgets('外部修改提示只允许明确退出，等待系统处理时不重复请求', (t) async {
    final termination = Completer<void>();
    var acknowledgements = 0;
    var requests = 0;
    var backgroundActions = 0;
    late BuildContext origin;
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              origin = context;
              return KButton('背景操作', onPressed: () => backgroundActions++);
            },
          ),
        ),
      ),
    );
    unawaited(
      showExternalModificationConflict(
        origin,
        acknowledge: () {
          acknowledgements++;
          return true;
        },
        requestTermination: () {
          requests++;
          return termination.future;
        },
      ),
    );
    await t.pumpAndSettle();
    await t.tapAt(t.getCenter(find.text('背景操作')));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(await Navigator.of(origin).maybePop(), isTrue);
    await t.pumpAndSettle();
    expect(backgroundActions, 0);
    expect(acknowledgements, 0);
    expect(requests, 0);

    final exit = find.widgetWithText(KButton, '退出应用');
    await t.tap(exit);
    await t.pump();
    expect(acknowledgements, 1);
    expect(requests, 1);
    expect(t.widget<KButton>(exit).onPressed, isNull);
    termination.complete();
    await t.pump();
    expect(t.widget<KButton>(exit).onPressed, isNull);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('仅确认的外部修改中断主窗口，重复刷新只显示一个提示', (t) async {
    const platform = PlatformChannel();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = MethodChannel('keelune/platform');
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      KeeluneApp(
        host: host,
        platform: platform,
        navigatorKey: GlobalKey<NavigatorState>(),
      ),
    );

    Future<void> fail(DraftSaveIssueView issue) async {
      await host.runDraftSave(
        Future.value(
          DraftSaveReplyView(
            effects: const [],
            events: [
              DraftSaveEventView(
                kind: DraftSaveEventKindView.failed,
                issue: issue,
              ),
            ],
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    final exit = find.widgetWithText(KButton, '退出应用');
    await fail(DraftSaveIssueView.conflict);
    expect(exit, findsNothing);
    expect(calls, isEmpty);

    api.conflict = BigInt.from(7301);
    await fail(DraftSaveIssueView.externalModification);
    await host.notifyChanged();
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(exit, findsOneWidget);
    expect(calls, isEmpty);

    await t.tap(exit);
    await t.pumpAndSettle();
    expect(api.acknowledgements, [api.conflict]);
    expect(calls.map((call) => call.method), ['requestApplicationTermination']);
    expect(calls.single.arguments, isNull);
    expect(t.widget<KButton>(exit).onPressed, isNull);
    expect(t.takeException(), isNull);
  });
}

class _ConflictFixture extends AccessFixture {
  BigInt? conflict;
  final acknowledgements = <BigInt>[];

  @override
  BigInt? crateApiWorkspaceSaveExternalModificationConflict() => conflict;

  @override
  bool crateApiWorkspaceSaveAcknowledgeExternalModificationConflict({
    required BigInt reference,
  }) {
    acknowledgements.add(reference);
    return reference == conflict;
  }
}
