import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/generator.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/generator_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = GeneratorFixture();
  RustLib.initMock(api: api);
  setUp(api.resetGenerator);

  testWidgets('随机生成转发 Rust 选项，复制只交回最新候选引用', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    expect(api.random.single.length, 24);
    expect(api.random.single.classes, 15);
    final first = api.currentCandidate;

    await t.tap(find.text('符号'));
    await t.pumpAndSettle();
    expect(api.random.last.classes, 7);
    final candidate = api.currentCandidate;
    expect(candidate, isNot(first));

    await tapWorkspace(t, 'generator-copy');
    expect(api.copies.single, (api.random.first.session, candidate));
    expect(find.text('已复制'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('password-generator'), findsNothing);
    expect(api.discards.single, (api.random.first.session, candidate));
    final navigation = find.descendant(
      of: workspaceKey('workspace-generator'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(navigation).focusNode?.hasFocus,
      isTrue,
    );
  });

  testWidgets('输入排除项后采用 Rust 的无效范围反馈，保留操作位置', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    final position = t.getRect(workspaceKey('generator-copy'));
    await tapWorkspace(t, 'generator-character-exclusions');
    await tapWorkspace(t, 'generator-exclude-similar');
    final input = find.descendant(
      of: workspaceKey('generator-excluded'),
      matching: find.byType(EditableText),
    );
    await t.ensureVisible(input);
    api.refuseOptions = true;
    await t.enterText(input, '@#%');
    await t.pumpAndSettle();
    expect(api.random.last.excluded, '@#%');
    expect(api.random.last.excludeSimilar, isFalse);
    expect(find.textContaining('请保留至少一类可用字符'), findsOneWidget);
    expect(t.widget<KButton>(workspaceKey('generator-copy')).onPressed, isNull);
    expect(t.getRect(workspaceKey('generator-copy')), position);
  });

  testWidgets('窄屏回到原列表，词数及分隔符交由 Rust 生成', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 740), textScale: 1.3);
    await searchWorkspace(t, 'atlas');
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-generator');
    final position = t.getRect(workspaceKey('generator-copy'));
    await t.tap(find.text('易记密码短语'));
    await t.pumpAndSettle();
    expect(api.phrases.single.words, 6);
    expect(api.phrases.single.separator, GeneratorSeparatorView.hyphen);
    expect(t.getRect(workspaceKey('generator-copy')), position);

    final words = find.descendant(
      of: workspaceKey('generator-words'),
      matching: find.byType(KSelectionTrigger),
    );
    await t.ensureVisible(words);
    await t.tap(words);
    await t.pumpAndSettle();
    await t.tap(find.text('8 个单词'));
    await t.pumpAndSettle();
    expect(api.phrases.last.words, 8);

    final separator = find.descendant(
      of: workspaceKey('generator-separator'),
      matching: find.byType(KSelectionTrigger),
    );
    await t.ensureVisible(separator);
    await t.tap(separator);
    await t.pumpAndSettle();
    await t.tap(find.text('圆点 .'));
    await t.pumpAndSettle();
    expect(api.phrases.last.separator, GeneratorSeparatorView.dot);
    await tapWorkspace(t, 'generator-close');
    expect(workspaceKey('password-generator'), findsNothing);
    final input = find.descendant(
      of: workspaceKey('workspace-search'),
      matching: find.byType(EditableText),
    );
    expect(t.widget<EditableText>(input).controller.text, 'atlas');
    expect(workspaceKey('workspace-generator'), findsNothing);
  });

  testWidgets('方向键调整长度并生成新候选', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    final slider = workspaceKey('generator-length');
    final settings = t.widget<KSlider>(slider);
    await t.tapAt(t.getCenter(slider));
    await t.pumpAndSettle();
    final previous = api.random.last;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(api.random.last.length, greaterThan(previous.length));
    expect(api.random.last.length, lessThanOrEqualTo(settings.max));
    expect(api.random.last.session, previous.session);
    await tapWorkspace(t, 'generator-close');
  });

  testWidgets('锁定立即卸载任务面板并释放候选', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    final candidate = api.currentCandidate;
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(lock());
    await t.pumpAndSettle();
    expect(workspaceKey('password-generator'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
    expect(api.discards.single.$2, candidate);
  });
}
