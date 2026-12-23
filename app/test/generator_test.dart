import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/session.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/ui.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

class _CopyFixture extends WorkspaceDraftFixture {
  List<EventView>? copyEvents;

  @override
  CommandResultView crateApiGeneratorGeneratorCopy({
    String? session,
    required BigInt id,
  }) {
    final reply = super.crateApiGeneratorGeneratorCopy(
      session: session,
      id: id,
    );
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: reply.changed,
      events: copyEvents ?? reply.events,
    );
  }
}

void main() {
  final api = _CopyFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api.resetDraft();
    api.copyEvents = null;
  });

  Finder panelText(String text) => find.descendant(
    of: workspaceKey('password-generator'),
    matching: find.text(text),
  );

  testWidgets('打开生成器即聚焦关闭按钮，可直接按 Escape 返回', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    expect(
      FocusManager.instance.primaryFocus?.rect,
      t.getRect(workspaceKey('generator-close')),
    );

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('password-generator'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.rect,
      t.getRect(workspaceKey('workspace-generator')),
    );
  });

  testWidgets('随机生成转发 Rust 选项，复制只交回最新候选引用', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    expect(api.random.single.session, isNull);
    expect(api.random.single.length, 24);
    expect(api.random.single.classes, 15);
    expect(
      t.widget<KDialogShell>(workspaceKey('password-generator')).footer,
      isNull,
    );
    final regenerate = t.getRect(workspaceKey('generator-regenerate'));
    final copy = t.getRect(workspaceKey('generator-copy'));
    expect(regenerate.right, lessThan(copy.left));
    expect(regenerate.center.dy, copy.center.dy);
    expect(regenerate.size, copy.size);
    final first = api.currentCandidate;

    await t.tap(find.text('符号'));
    await t.pumpAndSettle();
    expect(api.random.last.classes, 7);
    final candidate = api.currentCandidate;
    expect(candidate, isNot(first));

    await tapWorkspace(t, 'generator-candidate');
    expect(api.copies.single, (api.random.first.session, candidate));
    expect(panelText('已复制'), findsOneWidget);
    expect(workspaceKey('k-toast'), findsNothing);
    await t.pump(KDurations.copied);
    expect(panelText('已复制'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('password-generator'), findsNothing);
    expect(api.discards.single, (api.random.first.session, candidate));
  });

  testWidgets('复制失败或缺少回执时，候选卡不显示已复制', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    api.copyEvents = const [EventView.clipboardCopyFailed()];
    await tapWorkspace(t, 'generator-copy');
    expect(panelText('复制失败，请重试'), findsOneWidget);
    expect(panelText('已复制'), findsNothing);
    api.copyEvents = [];
    await tapWorkspace(t, 'generator-copy');
    expect(panelText('已复制'), findsNothing);
  });

  testWidgets('旧候选的复制回执不能更新新候选', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    final previous = api.currentCandidate;
    t.widget<KIconAction>(workspaceKey('generator-copy')).onPressed!();
    t.widget<KIconAction>(workspaceKey('generator-regenerate')).onPressed!();
    await t.pumpAndSettle();
    expect(api.copies.single.$2, previous);
    expect(api.currentCandidate, isNot(previous));
    expect(panelText('已复制'), findsNothing);
  });

  testWidgets('填入草稿只提交当前候选引用，不请求复制', (t) async {
    await mountWorkspace(t, api, size: const Size(700, 600), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await tapWorkspace(t, 'draft-generate-password');
    expect(api.random.last.session, isNotNull);
    final previous = api.currentCandidate;
    await tapWorkspace(t, 'generator-regenerate');
    final candidate = api.currentCandidate;
    expect(candidate, isNot(previous));
    final fill = workspaceKey('generator-use');
    expect(t.widget<KButton>(fill).label, '填入密码');
    expect(
      t.widget<KDialogShell>(workspaceKey('password-generator')).footer?.key,
      const Key('generator-use'),
    );
    expect(fill.hitTestable(), findsOneWidget);
    await tapWorkspace(t, 'generator-use');
    expect(api.filled.single, candidate);
    expect(api.copies, isEmpty);
    expect(workspaceKey('password-generator'), findsNothing);
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('输入排除项后采用 Rust 的无效范围反馈，保留操作位置', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-generator');
    final copy = workspaceKey('generator-copy');
    final position = t.getCenter(copy) - t.getCenter(panelText('候选密码'));
    await tapWorkspace(t, 'generator-character-exclusions');
    final ui = KUi.of(t.element(copy));
    for (final label in ['候选密码', '密码长度', '排除指定字符']) {
      expect(
        t.widget<Text>(panelText(label)).style,
        ui.style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant),
      );
    }
    final excluded = t.getRect(workspaceKey('generator-excluded'));
    final excludedLabel = t.getRect(panelText('排除指定字符'));
    expect(t.getTopLeft(panelText('排除易混淆字符')).dx, excluded.left);
    expect(excludedLabel.left, excluded.left);
    expect(excluded.top - excludedLabel.bottom, KSpace.labelField);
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
    expect(find.textContaining('请至少保留一类字符'), findsOneWidget);
    expect(
      t.widget<KIconAction>(workspaceKey('generator-copy')).onPressed,
      isNull,
    );
    expect(t.getCenter(copy) - t.getCenter(panelText('候选密码')), position);
  });

  testWidgets('窄屏放大文字后完整显示反馈，候选操作仍可用', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 600), textScale: 1.3);
    await tapWorkspace(t, 'workspace-drawer');
    await t.scrollUntilVisible(
      workspaceKey('workspace-generator'),
      200,
      scrollable: find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(Scrollable),
      ),
    );
    await tapWorkspace(t, 'workspace-generator');

    api.refuseOptions = true;
    await tapWorkspace(t, 'generator-regenerate');
    final feedback = find.textContaining('请至少保留一类字符');
    await t.ensureVisible(feedback);
    await t.pumpAndSettle();
    expect(feedback.hitTestable(at: const Alignment(0, -.8)), findsOneWidget);
    expect(feedback.hitTestable(at: const Alignment(0, .8)), findsOneWidget);
    expect(workspaceKey('generator-close'), findsOneWidget);
    expect(workspaceKey('generator-regenerate').hitTestable(), findsOneWidget);

    api.refuseOptions = false;
    await tapWorkspace(t, 'generator-regenerate');
    expect(workspaceKey('generator-copy').hitTestable(), findsOneWidget);
    await tapWorkspace(t, 'generator-copy');
    expect(api.copies.single.$2, api.currentCandidate);
    expect(t.takeException(), isNull);
  });

  testWidgets('窄屏回到原列表，词数及分隔符交由 Rust 生成', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 740), textScale: 1.3);
    await searchWorkspace(t, 'atlas');
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-generator');
    final sheetSurface = find
        .descendant(
          of: workspaceKey('password-generator'),
          matching: find.byType(KGlassSurface),
        )
        .first;
    final randomHeight = t.getSize(sheetSurface).height;
    final position = t.getRect(workspaceKey('generator-copy'));
    await t.tap(find.text('易记密码短语'));
    await t.pumpAndSettle();
    final phraseHeight = t.getSize(sheetSurface).height;
    expect(phraseHeight, lessThan(randomHeight));
    expect(phraseHeight, lessThan(KGenerator.compactHeight));
    for (final label in ['单词数量', '分隔符']) {
      expect(
        t.getTopLeft(panelText(label)).dx,
        t.getTopLeft(workspaceKey('generator-words')).dx,
      );
    }
    expect(api.phrases.single.words, 6);
    expect(api.phrases.single.separator, GeneratorSeparatorView.hyphen);
    final copyRect = t.getRect(workspaceKey('generator-copy'));
    expect(copyRect.left, position.left);
    expect(copyRect.size, position.size);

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
    expect(workspaceKey('generator-close'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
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
    final length = t.widget<Text>(panelText('${api.random.last.length} 个字符'));
    expect(
      length.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    expect(length.style?.fontWeight, FontWeight.w600);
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
