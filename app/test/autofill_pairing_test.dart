import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/session.dart';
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
    authorized: true,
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
    api.pending = const AutofillPairingView(
      id: 'synthetic-request-a',
      code: '037819',
    );
  });
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  Future<void> mount(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keelune/platform'),
      (call) async => null,
    );
    await mountWorkspace(tester, api);
  }

  testWidgets('六位配对码分组，初始焦点为拒绝', (t) async {
    await mount(t);
    expect(find.text('与 Chrome 扩展配对？'), findsOneWidget);
    expect(find.text('请核对扩展中显示的六位配对码。'), findsOneWidget);
    expect(find.text('037 819'), findsOneWidget);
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

  testWidgets('Rust 撤回旧配对时关闭弹窗并保留当前页面', (t) async {
    await mount(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    expect(find.text('037 819'), findsOneWidget);
    api.pending = null;
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsNothing);
    expect(api.decisions, isEmpty);
    api.pending = const AutofillPairingView(
      id: 'synthetic-request-b',
      code: '918270',
    );
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.text('918 270'), findsOneWidget);
    await t.tap(find.text('确认配对'));
    await t.pumpAndSettle();
    expect(api.decisions, [('synthetic-request-b', true)]);
  }, variant: macOS);

  testWidgets('相同配对码的新请求只提交新决定', (t) async {
    await mount(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    final oldDialog = t.element(find.byType(KConfirmation));
    api.pending = const AutofillPairingView(id: 'replacement', code: '037819');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(oldDialog.mounted, isFalse);
    expect(find.text('037 819'), findsOneWidget);
    expect(api.decisions, isEmpty);
    await t.tap(find.text('确认配对'));
    await t.pumpAndSettle();
    expect(api.decisions, [('replacement', true)]);
    expect(find.byType(KConfirmation), findsNothing);
  }, variant: macOS);

  testWidgets('先完成正在操作的弹窗，再核对配对码', (t) async {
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
    api.pending = const AutofillPairingView(id: 'deferred', code: '038017');
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(find.text('038 017'), findsNothing);
    await t.tap(find.text('完成原任务'));
    await t.pumpAndSettle();
    expect(find.text('038 017'), findsOneWidget);
    expect(api.decisions, isEmpty);
    await t.tap(find.text('拒绝'));
    await t.pumpAndSettle();
    expect(api.decisions, [('deferred', false)]);
    expect(find.byType(KConfirmation), findsNothing);
  }, variant: macOS);
}
