import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart' show KeepluneApp, buildVaultWindow;

import 'editing_test.dart' show SyntheticCore;
import 'secure_input_test.dart' show InputHost;
import 'history_restore_save_test.dart' show nativeEvent;
import 'synthetic_macos_host.dart';

List<SemanticsNode> allNodes(SemanticsNode anchor) {
  final result = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    result.add(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(anchor.owner!.rootSemanticsNode!);
  return result;
}

SemanticsNode action(WidgetTester tester, String label) {
  final anchor = tester.getSemantics(
    find.byKey(const Key('open-password-generator')),
  );
  final nodes = allNodes(anchor)
      .where(
        (node) =>
            node.getSemanticsData().label == label &&
            node.getSemanticsData().flagsCollection.isButton,
      )
      .toList();
  expect(
    nodes.length,
    1,
    reason: 'each field action must own exactly one named button node: $label',
  );
  return nodes.single;
}

Future<void> activate(WidgetTester tester, SemanticsNode node) async {
  expect(node.getSemanticsData().hasAction(SemanticsAction.tap), true);
  node.owner!.performAction(node.id, SemanticsAction.tap);
  await tester.pumpAndSettle();
}

Future<void> workspace(
  WidgetTester tester,
  Future<void> Function(SyntheticCore, InputHost) body, {
  double width = 1120,
}) async {
  final semantics = tester.ensureSemantics();
  final host = InputHost()..install();
  final core = SyntheticCore();
  tester.view.physicalSize = Size(width, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  try {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, core.handle);
    await tester.pumpWidget(ProviderScope(overrides: [platformServicesProvider.overrideWithValue(syntheticMacosHost(nativeInputs: true))], child: KeepluneApp(home: buildVaultWindow())));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    final secret = host.slots.lastWhere(
      (slot) => slot.type == 'dev.keeplune/secure-input',
    );
    await host.event(secret, 'changed', {
      'revision': 2,
      'value': 'synthetic-only',
    });
    await host.event(secret, 'submitted');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('open-password-generator')),
    );
    await tester.pumpAndSettle();
    await body(core, host);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    host.uninstall();
    semantics.dispose();
  }
}

void main() {
  for (final width in [1120.0, 700.0]) {
    testWidgets(
      'Mac password actions have independent semantics nodes and executable actions at width $width',
      (tester) async {
        await workspace(tester, (core, host) async {
          final generate = action(tester, '生成密码'),
              show = action(tester, '显示密码'),
              more = action(tester, '密码操作');
          expect({generate.id, show.id, more.id}.length, 3);
          expect(
            allNodes(generate).any(
              (node) =>
                  node.getSemanticsData().label.contains('synthetic-secret') ||
                  node.getSemanticsData().value.contains('synthetic-secret'),
            ),
            false,
          );
          await activate(tester, generate);
          expect(find.byKey(const Key('generator-popover')), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('generator-popover')), findsNothing);
          await activate(tester, action(tester, '显示密码'));
          expect(
            action(
              tester,
              '隐藏密码',
            ).getSemanticsData().hasAction(SemanticsAction.tap),
            true,
          );
          await activate(tester, action(tester, '隐藏密码'));
          final hidden = action(tester, '显示密码');
          expect(
            allNodes(hidden).any(
              (node) =>
                  node.getSemanticsData().value.contains('synthetic-secret'),
            ),
            false,
          );
          await activate(tester, action(tester, '密码操作'));
          expect(
            find.byKey(const Key('workspace-remove-Password')),
            findsOneWidget,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(core.fieldEdits, 0);
          expect(core.saves, 0);
        }, width: width);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }
  testWidgets(
    'generator keyboard activation and Escape preserve the trigger focus',
    (tester) async {
      await workspace(tester, (core, host) async {
        final trigger = tester
            .widget<IconButton>(
              find.byKey(const Key('open-password-generator')),
            )
            .focusNode!;
        trigger.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('generator-popover')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(trigger.hasFocus, true);
        expect(find.byKey(const Key('generator-popover')), findsNothing);
        expect(core.generations, 1);
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets(
    'staged editing disables action semantics and lock revokes retired nodes',
    (tester) async {
      await workspace(tester, (core, host) async {
        core.failSave = true;
        await tester.enterText(
          find.byKey(const Key('workspace-Title')),
          'Synthetic semantics state',
        );
        await tester.ensureVisible(find.byKey(const Key('workspace-save')));
        await tester.tap(find.byKey(const Key('workspace-save')));
        await tester.pumpAndSettle();
        final generate = action(tester, '生成密码'), more = action(tester, '密码操作');
        expect(
          generate.getSemanticsData().hasAction(SemanticsAction.tap),
          false,
        );
        expect(more.getSemanticsData().hasAction(SemanticsAction.tap), false);
        final slot = host.slots.lastWhere(
          (s) => s.type == 'dev.keeplune/secure-input' && !s.disposed,
        );
        expect(slot.settings.last['enabled'], false);
        final owner = generate.owner!, id = generate.id;
        owner.performAction(id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('generator-popover')), findsNothing);
        expect(core.generations, 0);
        await nativeEvent(tester, const MethodCall('locked'));
        owner.performAction(id, SemanticsAction.tap);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('generator-popover')), findsNothing);
        expect(core.generations, 0);
      });
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
