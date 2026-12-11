import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

class _PairingFixture extends WorkspaceStructureFixture {
  AutofillPairingView? pending;
  final decisions = <(String, bool)>[];

  @override
  AutofillView crateApiAutofillAutofillView() => AutofillView(
    enabled: true,
    listening: true,
    busy: false,
    pairing: pending,
    clientIds: const [],
  );

  @override
  ReplyView crateApiAutofillAutofillDecidePairing({
    required String id,
    required bool approved,
  }) {
    decisions.add((id, approved));
    pending = null;
    return changed;
  }
}

void main() {
  final api = _PairingFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api.resetStructure();
    api.decisions.clear();
    api.pending = const AutofillPairingView(id: 'synthetic-request-a');
  });
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  Future<void> mount(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keelune/platform'),
      (call) async => null,
    );
    await mountWorkspace(tester, api);
  }

  testWidgets('新浏览器请求连接时默认聚焦拒绝', (t) async {
    await mount(t);
    expect(find.text('允许新的浏览器扩展连接？'), findsOneWidget);
    expect(
      find.text('仅在你刚在 Chrome 中点击 Keelune 扩展时允许。允许后，该客户端可在密码库解锁时请求自动填充。'),
      findsOneWidget,
    );
    expect(find.byType(KConfirmation), findsOneWidget);
    final focus = find.descendant(
      of: find.widgetWithText(KButton, '拒绝'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(focus).focusNode!.hasFocus,
      isTrue,
    );
    expect(
      t.state<AppShellState>(find.byType(AppShell)).canRequestClose,
      isFalse,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(api.decisions, [('synthetic-request-a', false)]);
    expect(find.byType(KConfirmation), findsNothing);
  }, variant: macOS);

  testWidgets('无帧时推入配对确认路由，用户允许后才提交', (t) async {
    api.pending = null;
    await mount(t);
    final shell = t.element(find.byType(AppShell));
    final mainRoute = ModalRoute.of(shell)!;
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    expect(mainRoute.isCurrent, isTrue);

    api.pending = const AutofillPairingView(id: 'hidden-request');
    await host.notifyChanged();
    await t.idle();
    expect(mainRoute.isCurrent, isFalse);
    expect(api.decisions, isEmpty);

    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);
    await t.tap(find.text('允许'));
    await t.pumpAndSettle();
    expect(api.decisions, [('hidden-request', true)]);
    expect(mainRoute.isCurrent, isTrue);
  }, variant: macOS);

  testWidgets('Rust 撤回旧请求时关闭弹窗并保留当前页面', (t) async {
    await mount(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    expect(find.byType(KConfirmation), findsOneWidget);
    api.pending = null;
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsNothing);
    expect(api.decisions, isEmpty);
    api.pending = const AutofillPairingView(id: 'synthetic-request-b');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);
    await t.tap(find.text('允许'));
    await t.pumpAndSettle();
    expect(api.decisions, [('synthetic-request-b', true)]);
  }, variant: macOS);

  testWidgets('新请求替换旧请求时只提交新决定', (t) async {
    await mount(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    final oldDialog = t.element(find.byType(KConfirmation));
    api.pending = const AutofillPairingView(id: 'replacement');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(oldDialog.mounted, isFalse);
    expect(find.byType(KConfirmation), findsOneWidget);
    expect(api.decisions, isEmpty);
    await t.tap(find.text('允许'));
    await t.pumpAndSettle();
    expect(api.decisions, [('replacement', true)]);
    expect(find.byType(KConfirmation), findsNothing);
  }, variant: macOS);

  testWidgets('先完成当前操作，再处理授权请求', (t) async {
    api.pending = null;
    await mount(t);
    final context = t.element(find.byType(AppShell));
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成原任务'),
          ),
        ],
      ),
    );
    await t.pumpAndSettle();
    api.pending = const AutofillPairingView(id: 'deferred');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsNothing);
    await t.tap(find.text('完成原任务'));
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);
    expect(api.decisions, isEmpty);
    await t.tap(find.text('拒绝'));
    await t.pumpAndSettle();
    expect(api.decisions, [('deferred', false)]);
    expect(find.byType(KConfirmation), findsNothing);
  }, variant: macOS);

  testWidgets('生成器关闭后呈现挂起配对请求（不依赖 build 重试）', (t) async {
    api.pending = null;
    await mount(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await tapWorkspace(t, 'workspace-generator');
    expect(workspaceKey('generator-close'), findsOneWidget);

    api.pending = const AutofillPairingView(id: 'after-generator');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsNothing);

    await tapWorkspace(t, 'generator-close');
    expect(find.byType(KConfirmation), findsOneWidget);
    await t.tap(find.text('允许'));
    await t.pumpAndSettle();
    expect(api.decisions, [('after-generator', true)]);
  }, variant: macOS);
}
