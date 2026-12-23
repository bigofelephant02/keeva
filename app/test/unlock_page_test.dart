import 'dart:async' show Completer;

import 'package:keeva/src/rust/api/remote.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, TextInputAction, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/access_feedback.dart' show unavailableCopy;
import 'package:keeva/pages/access_recovery_card.dart';
import 'package:keeva/pages/shared/access_visuals.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart' show IdentityGlyph, IdentityGlyphIcon;
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const target = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'a',
    fileName: 'A.kdbx',
    directory: '',
    readOnly: false,
    canRevealInFileManager: true,
  );
  const other = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'b',
    fileName: 'A.kdbx',
    directory: '',
    readOnly: false,
    canRevealInFileManager: true,
  );
  const password = AccessAction(
    kind: AccessIntentKind.unlockWithPassword,
    id: 'a',
    enabled: true,
  );
  const quick = AccessAction(
    kind: AccessIntentKind.quickUnlock,
    id: 'a',
    enabled: true,
  );
  const paused = AccessAction(
    kind: AccessIntentKind.quickUnlock,
    id: 'a',
    enabled: false,
  );

  Future<void> showAccess(
    WidgetTester t,
    AccessView view,
    ValueChanged<AccessIntent> onIntent, {
    VoidCallback? onCreate,
  }) => t.pumpWidget(
    MaterialApp(
      theme: keevaTheme(brightness: Brightness.light),
      home: Scaffold(
        body: UnlockPage(
          view: view,
          onIntent: onIntent,
          onCreate: onCreate ?? () {},
        ),
      ),
    ),
  );

  Finder control(String name) => find.byKey(Key(name));
  EditableText editor(WidgetTester t) => t.widget<EditableText>(
    find.descendant(
      of: control('password'),
      matching: find.byType(EditableText),
    ),
  );

  testWidgets('切换密码库时清除草稿并恢复密码输入焦点', (t) async {
    final intents = <AccessIntent>[];
    AccessView locked(VaultSummary row, {AccessIssue? issue}) => AccessView(
      phase: AccessPhase.locked,
      target: row,
      recent: const [target, other],
      actions: [AccessAction(kind: password.kind, id: row.id, enabled: true)],
      issue: issue,
      autoQuickUnlockReady: false,
    );
    AccessIssue wrong(String id, BigInt serial) => AccessIssue(
      kind: AccessIssueKind.password,
      openError: OpenErrorView.wrongPassword,
      id: id,
      serial: serial,
    );
    final feedback = find.text('主密码或密钥文件不正确，请确认后重试；如均无误，请检查文件是否被修改');
    await showAccess(
      t,
      locked(target, issue: wrong('a', BigInt.one)),
      intents.add,
    );
    await t.pumpAndSettle();
    expect(feedback, findsOneWidget);
    expect(t.widget<KInputSurface>(control('password')).sensitive, isTrue);
    await t.enterText(control('password'), 'synthetic-a');
    await t.tap(control('toggle-password-visibility'));
    await t.pump();
    expect(feedback, findsNothing);
    expect(editor(t).obscureText, isFalse);
    expect(t.widget<KInputSurface>(control('password')).sensitive, isTrue);
    await showAccess(t, locked(other), intents.add);
    await t.pumpAndSettle();
    expect(editor(t).controller.text.isEmpty, isTrue);
    expect(editor(t).obscureText, isTrue);
    expect(editor(t).focusNode.hasFocus, isTrue);
    await showAccess(
      t,
      locked(other, issue: wrong('b', BigInt.two)),
      intents.add,
    );
    await t.pumpAndSettle();
    expect(feedback, findsOneWidget);
    await t.enterText(control('password'), 'synthetic-b');
    await t.tap(control('unlock'));
    expect((intents.single.kind, intents.single.id), (password.kind, 'b'));
    expect(intents.single.secret == 'synthetic-b', isTrue);
  });

  testWidgets('同一密码库恢复解锁权限后可用完成键提交草稿', (t) async {
    final intents = <AccessIntent>[];
    AccessView locked(bool enabled) => AccessView(
      phase: AccessPhase.locked,
      target: target,
      recent: const [target],
      actions: [AccessAction(kind: password.kind, id: 'a', enabled: enabled)],
      autoQuickUnlockReady: false,
    );
    await showAccess(t, locked(true), intents.add);
    await t.pumpAndSettle();
    await t.enterText(control('password'), 'synthetic');
    await t.tap(control('toggle-password-visibility'));
    await t.pump();
    expect(editor(t).obscureText, isFalse);
    await showAccess(t, locked(false), intents.add);
    await t.pump();
    await t.tap(control('unlock'));
    expect(intents.isEmpty, isTrue);
    expect(editor(t).obscureText, isTrue);
    expect(editor(t).controller.text == 'synthetic', isTrue);
    await showAccess(t, locked(true), intents.add);
    await t.showKeyboard(control('password'));
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect((intents.single.kind, intents.single.id), (password.kind, 'a'));
    expect(intents.single.secret == 'synthetic', isTrue);
    expect(editor(t).controller.text.isEmpty, isTrue);
    expect(editor(t).obscureText, isTrue);
  });

  testWidgets('检查期间阻止密码解锁、快速解锁和选库', (t) async {
    final intents = <AccessIntent>[];
    AccessView view(AccessPhase phase) => AccessView(
      phase: phase,
      target: target,
      recent: const [target],
      actions: const [password, quick],
      autoQuickUnlockReady: false,
    );
    await showAccess(t, view(AccessPhase.locked), intents.add);
    await t.pumpAndSettle();
    await showAccess(t, view(AccessPhase.checking), intents.add);
    await t.pump();
    for (final name in ['unlock', 'quick-unlock', 'vault-trigger']) {
      await t.tap(control(name));
    }
    await t.pump();
    expect(intents.isEmpty, isTrue);
    expect(control('recent-list'), findsNothing);
    await showAccess(t, view(AccessPhase.locked), intents.add);
    await t.pumpAndSettle();
    await t.enterText(control('password'), 'synthetic');
    await t.tap(control('unlock'));
    await t.tap(control('quick-unlock'));
    await t.tap(control('vault-trigger'));
    await t.pumpAndSettle();
    expect(intents.map((i) => (i.kind, i.id)), [
      (password.kind, 'a'),
      (quick.kind, 'a'),
    ]);
    expect(control('recent-list'), findsOneWidget);
  });

  testWidgets('系统返回依次关闭密码库信息和菜单并恢复焦点', (t) async {
    await showAccess(
      t,
      const AccessView(
        phase: AccessPhase.locked,
        target: target,
        recent: [target],
        actions: [password],
        autoQuickUnlockReady: false,
      ),
      (_) {},
    );
    await t.pumpAndSettle();
    await t.tap(control('vault-trigger'));
    await t.pumpAndSettle();
    await t.tap(control('info-a'));
    await t.pumpAndSettle();
    expect(control('vault-info-panel'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(control('vault-info-panel'), findsNothing);
    expect(control('recent-list'), findsOneWidget);
    expect(
      t.widget<KIconAction>(control('info-a')).focusNode!.hasFocus,
      isTrue,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(control('recent-list'), findsNothing);
    expect(
      t.widget<KSelectionTrigger>(control('vault-trigger')).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('欢迎页支持从最近记录选库和新建密码库', (t) async {
    final intents = <AccessIntent>[];
    var creates = 0;
    await showAccess(
      t,
      const AccessView(
        phase: AccessPhase.welcome,
        recent: [target, other],
        actions: [
          AccessAction(
            kind: AccessIntentKind.selectRecent,
            id: 'b',
            enabled: true,
          ),
        ],
        autoQuickUnlockReady: false,
      ),
      intents.add,
      onCreate: () => creates++,
    );
    await t.pumpAndSettle();
    expect(control('password'), findsNothing);
    await t.tap(control('vault-trigger'));
    await t.pumpAndSettle();
    await t.tap(control('recent-b'));
    await t.pumpAndSettle();
    expect(
      (intents.single.kind, intents.single.id),
      (AccessIntentKind.selectRecent, 'b'),
    );
    await t.tap(control('create'));
    expect(creates, 1);
  });

  testWidgets('传入 onRemoteSources 时，欢迎页与菜单打开入口触发统一源选择且不再展示独立远端入口', (t) async {
    final intents = <AccessIntent>[];
    var remoteOpens = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.welcome,
              recent: [],
              actions: [
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
            onRemoteSources: () => remoteOpens++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(control('open-remote'), findsNothing);
    await t.tap(control('open'));
    expect(remoteOpens, 1);
    expect(intents, isEmpty);

    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [
                password,
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
            onRemoteSources: () => remoteOpens++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(control('vault-trigger'));
    await t.pumpAndSettle();
    expect(control('menu-open-remote'), findsNothing);
    expect(find.text('打开密码库…'), findsOneWidget);
    await t.tap(control('open'));
    await t.pumpAndSettle();
    expect(remoteOpens, 2);
    expect(intents, isEmpty);
  });

  testWidgets('恢复卡片重新选择使用统一来源入口', (t) async {
    final intents = <AccessIntent>[];
    var sourceOpens = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              recovery: AccessRecoveryView(
                reason: UnavailableReasonView.notFound,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.chooseAnother(),
                    enabled: true,
                    isPrimary: true,
                  ),
                ],
              ),
              actions: [
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
            onRemoteSources: () => sourceOpens++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(control('reselect'));
    expect(sourceOpens, 1);
    expect(
      intents,
      isEmpty,
      reason: 'recovery does not bypass the source picker',
    );
  });

  testWidgets('开场标志经过密码框时仍可点入输入框', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [password],
              autoQuickUnlockReady: false,
            ),
            onIntent: (_) {},
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    final field = find.byKey(const Key('password'));
    for (int frame = 0; frame < 7; frame++) {
      await t.pump(const Duration(milliseconds: 80));
      expect(field.hitTestable(), findsOneWidget);
    }
    await t.pumpAndSettle();
  });

  testWidgets('开场标志沿窗口中线飞向表单标志，不会飞向左上角', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [password],
              autoQuickUnlockReady: false,
            ),
            onIntent: (_) {},
            onCreate: () {},
          ),
        ),
      ),
    );
    final centerX = t.view.physicalSize.width / t.view.devicePixelRatio / 2;
    await t.pump(KDurations.splashHold);
    for (var frame = 0; frame < 8; frame++) {
      await t.pump(const Duration(milliseconds: 80));
      final splash = find.byKey(const Key('splash'));
      if (splash.evaluate().isEmpty) break;
      final center = t.getCenter(splash);
      expect(center.dx, closeTo(centerX, 2));
      expect(center.dy, greaterThan(60));
    }
    await t.pumpAndSettle();
  });

  testWidgets('当前目标独立于最近记录；提交携带明确的目标 ID', (t) async {
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              biometric: BiometricMethod.touchId,
              phase: AccessPhase.locked,
              target: target,
              recent: [other],
              actions: [password],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('password')), 'synthetic');
    await t.tap(find.byKey(const Key('unlock')));
    expect(intents.single.kind, AccessIntentKind.unlockWithPassword);
    expect(intents.single.id, 'a');
  });

  testWidgets('快速解锁失败只提示一次，焦点、草稿和控件位置保持稳定', (t) async {
    final view = ValueNotifier(
      const AccessView(
        biometric: BiometricMethod.touchId,
        phase: AccessPhase.locked,
        target: target,
        recent: [target],
        actions: [password, quick],
        autoQuickUnlockReady: false,
      ),
    );
    addTearDown(view.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: view,
            builder: (_, v, _) =>
                UnlockPage(view: v, onCreate: () {}, onIntent: (_) {}),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final field = find.byKey(const Key('password'));
    await t.enterText(field, 'synthetic');
    final rect = t.getRect(field);
    view.value = const AccessView(
      phase: AccessPhase.unlocking,
      target: target,
      recent: [target],
      actions: [paused],
      biometric: BiometricMethod.touchId,
      autoQuickUnlockReady: false,
    );
    await t.pump();
    view.value = AccessView(
      phase: AccessPhase.locked,
      target: target,
      recent: const [target],
      actions: const [password, quick],
      biometric: BiometricMethod.touchId,
      issue: AccessIssue(
        serial: BigInt.zero,
        id: 'a',
        kind: AccessIssueKind.quick,
        quickError: QuickUnlockErrorView.cancelled,
      ),
      autoQuickUnlockReady: false,
    );
    await t.pumpAndSettle();
    final restored = t.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(restored.controller.text.isNotEmpty, isTrue);
    expect(restored.focusNode.hasFocus, isTrue);
    expect(
      t.widget<KButton>(find.byKey(const Key('quick-unlock'))).onPressed,
      isNotNull,
    );
    expect(find.byType(KStatusToast), findsNothing);
    view.value = AccessView(
      biometric: BiometricMethod.touchId,
      phase: AccessPhase.locked,
      target: target,
      recent: const [target],
      actions: const [password, paused],
      issue: AccessIssue(
        serial: BigInt.one,
        id: 'a',
        kind: AccessIssueKind.requiresPassword,
      ),
      autoQuickUnlockReady: false,
    );
    await t.pumpAndSettle();
    final editable = t.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, 'synthetic');
    expect(editable.focusNode.hasFocus, isTrue);
    expect(t.getRect(field), rect);
    expect(find.byType(KStatusToast), findsOneWidget);
    final live = find.ancestor(
      of: find.byKey(const Key('k-toast-text')),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.liveRegion == true,
      ),
    );
    expect(live, findsOneWidget);
    expect(
      t.widget<KButton>(find.byKey(const Key('quick-unlock'))).onPressed,
      isNull,
    );
    await t.pump(KDurations.errorToast);
    await t.pumpAndSettle();
    expect(find.byType(KStatusToast), findsNothing);
    expect(t.getRect(field), rect);
    final same = view.value;
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(view: same, onIntent: (_) {}, onCreate: () {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(KStatusToast), findsNothing);
    expect(
      t.widget<KButton>(find.byKey(const Key('quick-unlock'))).onPressed,
      isNull,
    );
  });

  for (final (displayName, fileName, expected) in [
    ('库内名称', 'other.kdbx', '库内名称'),
    (null, 'family.2026.kdbx', 'family.2026'),
    (null, 'Work.KDBX', 'Work'),
    (null, '.kdbx', '.kdbx'),
    (null, null, '未命名密码库'),
  ]) {
    testWidgets('库名显示为 $expected', (t) async {
      final row = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'a',
        displayName: displayName,
        fileName: fileName,
        directory: '/synthetic',
        readOnly: false,
        canRevealInFileManager: true,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: UnlockPage(
              view: AccessView(
                phase: AccessPhase.locked,
                target: row,
                recent: [row],
                actions: const [password],
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(find.byKey(const Key('selected-vault'))).data,
        expected,
      );
    });
  }

  testWidgets('窄屏放大文字：恢复按钮等宽等高且可操作', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    const unavailable = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'a',
      fileName: 'A.kdbx',
      directory: '',
      readOnly: false,
      unavailableReason: UnavailableReasonView.unreadable,
      canRevealInFileManager: false,
    );
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: unavailable,
              recent: [unavailable],
              recovery: AccessRecoveryView(
                reason: UnavailableReasonView.unreadable,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.retry(),
                    id: 'a',
                    enabled: true,
                    isPrimary: true,
                  ),
                  RecoveryActionView(
                    kind: RecoveryActionKindView.chooseAnother(),
                    enabled: true,
                    isPrimary: false,
                  ),
                ],
              ),
              actions: [
                AccessAction(
                  kind: AccessIntentKind.retry,
                  id: 'a',
                  enabled: true,
                ),
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: (_) {},
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final retry = find.byKey(const Key('retry'));
    final reselect = find.byKey(const Key('reselect'));
    expect(t.getSize(retry), t.getSize(reselect));
    expect(t.getRect(retry).bottom, lessThan(t.getRect(reselect).top));
    expect(t.getRect(retry).left, t.getRect(reselect).left);
    expect(t.widget<KButton>(retry).kind, KButtonKind.primary);
    expect(t.widget<KButton>(reselect).kind, KButtonKind.tonal);
    expect(retry.hitTestable(), findsOneWidget);
    expect(reselect.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('同名库重新授权带原目标；普通打开不指定目标', (t) async {
    const filename = 'synthetic-file-number-one-with-a-long-recovery-name.kdbx';
    const row = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'a',
      displayName: '库内名称',
      fileName: filename,
      directory: '/old',
      readOnly: false,
      unavailableReason: UnavailableReasonView.permissionDenied,
      canRevealInFileManager: false,
    );
    const sameName = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'b',
      fileName: filename,
      directory: '/different',
      readOnly: false,
      canRevealInFileManager: true,
    );
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: row,
              recent: [sameName, row],
              recovery: AccessRecoveryView(
                reason: UnavailableReasonView.permissionDenied,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.pickOriginalFile(),
                    id: 'a',
                    enabled: true,
                    isPrimary: true,
                  ),
                ],
              ),
              actions: [
                AccessAction(
                  kind: AccessIntentKind.reauthorize,
                  id: 'a',
                  enabled: true,
                ),
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final label = find.text(filename);
    final paragraph = t.renderObject<RenderParagraph>(label);
    // 长文件名在窄窗口可换行，最后的扩展名也必须可见。
    expect(
      paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: filename.length - 5,
          extentOffset: filename.length,
        ),
      ),
      isNotEmpty,
    );
    await t.tap(find.text('选择原文件…'));
    await t.tap(find.byKey(const Key('vault-trigger')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('open')));
    expect(intents.map((i) => (i.kind, i.id)), [
      (AccessIntentKind.reauthorize, 'a'),
      (AccessIntentKind.openFile, null),
    ]);
  });

  for (final (platform, size) in [
    (TargetPlatform.macOS, const Size(800, 640)),
    (TargetPlatform.iOS, const Size(320, 640)),
  ]) {
    testWidgets('密钥文件选择、更换和移除保留输入与控件位置（${platform.name}）', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final intents = <AccessIntent>[];

      Future<void> showFile(String? name) async {
        final row = VaultSummary(
          sourceKind: VaultSourceKindView.local,
          id: target.id,
          fileName: target.fileName,
          directory: target.directory,
          readOnly: false,
          keyFileName: name,
          canRevealInFileManager: true,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light)
                .copyWith(platform: platform),
            home: Scaffold(
              body: UnlockPage(
                view: AccessView(
                  phase: AccessPhase.locked,
                  target: row,
                  recent: [row],
                  biometric: BiometricMethod.touchId,
                  actions: [
                    password,
                    name == null ? quick : paused,
                    const AccessAction(
                      kind: AccessIntentKind.chooseKeyFile,
                      id: 'a',
                      enabled: true,
                    ),
                    if (name != null)
                      const AccessAction(
                        kind: AccessIntentKind.clearKeyFile,
                        id: 'a',
                        enabled: true,
                      ),
                  ],
                  autoQuickUnlockReady: false,
                ),
                onIntent: intents.add,
                onCreate: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await showFile(null);
      final field = find.byKey(const Key('password'));
      await t.enterText(field, 'synthetic');
      final pick = find.byKey(const Key('choose-key-file'));
      final clear = find.byKey(const Key('clear-key-file'));
      final anchors = ['password', 'unlock', 'quick-unlock'];
      List<Rect> positions() => [
        for (final key in anchors) t.getRect(find.byKey(Key(key))),
      ];
      final initial = positions();
      final icon = find.descendant(
        of: pick,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is IdentityGlyphIcon &&
              widget.glyph == IdentityGlyph.keyFile,
        ),
      );
      expect(icon.hitTestable(), findsOneWidget, reason: '图标应在文件选择入口内');
      final iconRect = t.getRect(icon);
      final pickOrigin = t.getTopLeft(pick);
      final textOrigin = t.getTopLeft(find.text('密钥文件（可选）'));
      // 点文字本身即可选择。用户取消后，同一处仍能操作。
      expect(clear, findsNothing);
      await t.tap(find.text('密钥文件（可选）'));
      expect(intents.single.kind, AccessIntentKind.chooseKeyFile);
      await showFile(null);
      expect(positions(), initial);
      expect(t.getTopLeft(pick), pickOrigin);
      await t.tap(icon);
      const filename =
          'synthetic-annual-backup-for-projects-and-archived-design-files-2026-11.keyx';
      await showFile(filename);
      expect(positions(), initial);
      expect(t.getRect(icon), iconRect);
      expect(t.getTopLeft(pick), pickOrigin);
      expect(
        find.bySemanticsLabel(RegExp(RegExp.escape(filename))),
        findsOneWidget,
      );

      final shortened = find.descendant(
        of: pick,
        matching: find.textContaining('…'),
      );
      final paragraph = t.renderObject<RenderParagraph>(shortened);
      final visibleName = paragraph.text.toPlainText();
      expect(visibleName, startsWith('s'));
      final suffix = platform == TargetPlatform.macOS
          ? '2026-11.keyx'
          : '11.keyx';
      expect(visibleName, endsWith(suffix));
      expect(t.getTopLeft(shortened).dx, textOrigin.dx);
      // 点末尾字符时也应打开面板，扩展名不能落在按钮外。
      final suffixBox = paragraph
          .getBoxesForSelection(
            TextSelection(
              baseOffset: visibleName.length - suffix.length,
              extentOffset: visibleName.length,
            ),
          )
          .single
          .toRect()
          .shift(paragraph.localToGlobal(Offset.zero));
      expect(suffixBox.right, lessThanOrEqualTo(t.getRect(pick).right));
      await t.tapAt(suffixBox.center);
      await showFile('another.keyx');
      expect(positions(), initial);
      expect(t.getRect(icon), iconRect);
      expect(t.getTopLeft(pick), pickOrigin);
      await t.tap(clear);
      await showFile(null);
      expect(positions(), initial);
      expect(t.getRect(icon), iconRect);
      expect(t.getTopLeft(find.text('密钥文件（可选）')), textOrigin);
      // 移除以后，回车直接打开文件选择器。
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      // 移除密钥文件后，用户仍能用刚才输入的主密码提交。
      await t.tap(find.byKey(const Key('unlock')));
      expect(intents.map((i) => (i.kind, i.id)), [
        (AccessIntentKind.chooseKeyFile, 'a'),
        (AccessIntentKind.chooseKeyFile, 'a'),
        (AccessIntentKind.chooseKeyFile, 'a'),
        (AccessIntentKind.clearKeyFile, 'a'),
        (AccessIntentKind.chooseKeyFile, 'a'),
        (AccessIntentKind.unlockWithPassword, 'a'),
      ]);
      expect(intents.last.secret?.isNotEmpty, isTrue);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('密钥文件错误指向文件，重新选择和清除都针对当前库', (t) async {
    const row = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'a',
      fileName: 'A.kdbx',
      directory: '/synthetic',
      readOnly: false,
      keyFileName: 'personal.keyx',
      canRevealInFileManager: true,
    );
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: AccessView(
              phase: AccessPhase.locked,
              target: row,
              recent: const [other],
              actions: const [
                password,
                AccessAction(
                  kind: AccessIntentKind.chooseKeyFile,
                  id: 'a',
                  enabled: true,
                ),
                AccessAction(
                  kind: AccessIntentKind.clearKeyFile,
                  id: 'a',
                  enabled: true,
                ),
              ],
              issue: AccessIssue(
                serial: BigInt.one,
                id: 'a',
                kind: AccessIssueKind.keyFile,
                openError: OpenErrorView.invalidKeyFile,
              ),
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final field = find.byKey(const Key('password'));
    expect(find.bySemanticsLabel(RegExp(r'personal\.keyx')), findsOneWidget);
    expect(
      t.getTopLeft(find.byKey(const Key('key-file-error'))).dy,
      greaterThan(t.getBottomLeft(find.byKey(const Key('choose-key-file'))).dy),
    );
    expect(find.text('密钥文件格式无效，请重新选择'), findsOneWidget);
    await t.enterText(field, 'local draft');
    await t.tap(find.byKey(const Key('choose-key-file')));
    await t.tap(find.byKey(const Key('clear-key-file')));
    expect(intents.map((i) => (i.kind, i.id, i.secret == null)), [
      (AccessIntentKind.chooseKeyFile, 'a', true),
      (AccessIntentKind.clearKeyFile, 'a', true),
    ]);
  });

  testWidgets('主密码可切换显示状态且提交后恢复隐藏，密钥文件与解锁按钮分组明确', (t) async {
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [
                password,
                AccessAction(
                  kind: AccessIntentKind.chooseKeyFile,
                  id: 'a',
                  enabled: true,
                ),
              ],
              autoQuickUnlockReady: false,
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final passwordGroup = t.getRect(
      find.ancestor(
        of: find.byKey(const Key('password')),
        matching: find.byType(KField),
      ),
    );
    final keyFileRect = t.getRect(find.byKey(const Key('choose-key-file')));
    final unlockRect = t.getRect(find.byKey(const Key('unlock')));
    expect(
      unlockRect.top - keyFileRect.bottom,
      greaterThan(keyFileRect.top - passwordGroup.bottom),
      reason: '密钥文件紧接主密码校验行，解锁按钮独立分组',
    );

    expect(unlockRect.top - keyFileRect.bottom, closeTo(KSpace.lg, 1));

    TextField passwordField() => t.widget<TextField>(
      find.descendant(
        of: find.byKey(const Key('password')),
        matching: find.byType(TextField),
      ),
    );

    expect(passwordField().obscureText, isTrue);
    await t.enterText(find.byKey(const Key('password')), 'synthetic');
    await t.tap(find.byKey(const Key('toggle-password-visibility')));
    await t.pump();
    expect(passwordField().obscureText, isFalse);

    await t.tap(find.byKey(const Key('unlock')));
    await t.pump();
    expect(intents.single.kind, AccessIntentKind.unlockWithPassword);
    expect(passwordField().obscureText, isTrue);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('${platform.name} 启动焦点符合输入方式且动画后保留 Logo', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 850);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(
            brightness: Brightness.light,
            platform: platform,
          ).copyWith(platform: platform),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: KAmbientCanvas(
              child: UnlockPage(
                view: const AccessView(
                  phase: AccessPhase.locked,
                  target: target,
                  recent: [target],
                  actions: [password],
                  autoQuickUnlockReady: false,
                ),
                onIntent: (_) {},
                onCreate: () {},
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump(KDurations.splashHold + const Duration(milliseconds: 20));
      await t.pump();
      expect(editor(t).focusNode.hasFocus, platform == TargetPlatform.macOS);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await t.pump();
      await t.pump(KDurations.logoTravel);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('splash')), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('紧凑安卓解锁页无快速解锁时不保留底部空占位', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 850)
      ..padding = FakeViewPadding.zero
      ..viewInsets = FakeViewPadding.zero;
    addTearDown(t.view.reset);

    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.android,
        ).copyWith(platform: TargetPlatform.android),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: KAmbientCanvas(
            child: UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: target,
                recent: [target],
                actions: [password],
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.byKey(const Key('quick-unlock')), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is KGlassSurface && w.kind == KGlassKind.card,
      ),
      findsNothing,
    );
    final unlockRect = t.getRect(find.byKey(const Key('unlock')));
    final columnRect = t.getRect(
      find
          .ancestor(
            of: find.byKey(const Key('unlock')),
            matching: find.byType(Column),
          )
          .first,
    );
    expect(
      columnRect.bottom - unlockRect.bottom,
      0,
      reason: '未配置快速解锁时不保留底部占位高度',
    );
  });

  testWidgets('紧凑安卓解锁页软键盘弹起时压缩头部并保持主密码与解锁在键盘上方', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 850)
      ..padding = const FakeViewPadding(top: 32, bottom: 24)
      ..viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(t.view.reset);

    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.android,
        ).copyWith(platform: TargetPlatform.android),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: KAmbientCanvas(
            child: UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: target,
                recent: [target],
                actions: [password],
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.byType(Image), findsOneWidget);
    expect(
      t.getRect(find.byKey(const Key('password'))).bottom,
      lessThanOrEqualTo(550),
    );
    expect(
      t.getRect(find.byKey(const Key('unlock'))).bottom,
      lessThanOrEqualTo(550),
    );
    expect(find.byKey(const Key('unlock')).hitTestable(), findsOneWidget);
  });

  testWidgets('precacheBrandMark 在挂载前填充品牌标志图片缓存', (t) async {
    final cache = PaintingBinding.instance.imageCache;
    final config = ImageConfiguration(
      bundle: rootBundle,
      devicePixelRatio: 1,
      platform: defaultTargetPlatform,
    );
    final key = await t.runAsync(() => kBrandMarkAsset.obtainKey(config));
    expect(key, isNotNull);
    cache.evict(key!);
    expect(cache.containsKey(key), isFalse);

    await t.runAsync(() => precacheBrandMark(devicePixelRatio: 1));
    await t.pump();

    expect(cache.containsKey(key), isTrue);
  });

  testWidgets('桌面端开场停留期间预构建解锁表单，但屏蔽交互与焦点直至展开', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.macOS,
        ).copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [password],
              autoQuickUnlockReady: false,
            ),
            onIntent: (_) {},
            onCreate: () {},
            topActions: const SizedBox(
              key: Key('unlock-top-actions'),
              width: 40,
              height: 40,
            ),
          ),
        ),
      ),
    );

    // 首帧仍在 splashHold 期间：表单已预构建但不可点击、无焦点，顶部操作尚未显示。
    final passwordFinder = control('password');
    expect(passwordFinder, findsOneWidget);
    final initialEditable = t.element(
      find.descendant(of: passwordFinder, matching: find.byType(EditableText)),
    );
    expect(passwordFinder.hitTestable(), findsNothing);
    expect(editor(t).focusNode.hasFocus, isFalse);
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);

    // splashHold 结束但表单尚未开始显现（formT == 0）。
    await t.pump();
    await t.pump(KDurations.splashHold + const Duration(milliseconds: 20));
    await t.pump();
    expect(editor(t).focusNode.hasFocus, isTrue);
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);

    // 进入 formReveal 区间后，顶部操作随表单一起显现，且预构建子树被复用。
    final revealAdvance = Duration(
      milliseconds:
          (KDurations.logoTravel.inMilliseconds *
                  KBrand.formRevealStartFraction)
              .ceil() +
          40,
    );
    await t.pump(revealAdvance);
    final topActions = find.byKey(const Key('unlock-top-actions'));
    expect(topActions, findsOneWidget);
    final topFade = t.widget<FadeTransition>(
      find
          .ancestor(of: topActions, matching: find.byType(FadeTransition))
          .first,
    );
    expect(topFade.opacity.value, greaterThan(0));
    expect(topFade.opacity.value, lessThan(1));
    final currentEditable = t.element(
      find.descendant(of: passwordFinder, matching: find.byType(EditableText)),
    );
    expect(currentEditable, same(initialEditable));
    await t.pumpAndSettle();
  });

  testWidgets('Android 方案 A 首帧即全不透明无淡入，保持居中覆盖原生淡出后再起飞', (t) async {
    Widget buildPage(AccessPhase phase) => MaterialApp(
      theme: keevaTheme(
        brightness: Brightness.light,
        platform: TargetPlatform.android,
      ).copyWith(platform: TargetPlatform.android),
      home: Scaffold(
        body: UnlockPage(
          view: AccessView(
            phase: phase,
            target: phase == AccessPhase.restoring ? null : target,
            recent: const [target],
            actions: phase == AccessPhase.restoring
                ? const []
                : const [password],
            autoQuickUnlockReady: false,
          ),
          onIntent: (_) {},
          onCreate: () {},
          topActions: const SizedBox(
            key: Key('unlock-top-actions'),
            width: 40,
            height: 40,
          ),
        ),
      ),
    );

    final screenCenter = t.view.physicalSize / t.view.devicePixelRatio / 2;

    // restoring 期间：居中标志全不透明显示，不渲染表单或顶部操作。
    await t.pumpWidget(buildPage(AccessPhase.restoring));
    expect(find.byKey(const Key('splash')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('splash')),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('splash')),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );
    expect(
      t.getCenter(find.byKey(const Key('splash'))).dx,
      closeTo(screenCenter.width, 2),
    );
    expect(
      t.getCenter(find.byKey(const Key('splash'))).dy,
      closeTo(screenCenter.height, 2),
    );
    expect(find.byKey(const Key('password')), findsNothing);
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);

    // 切到 locked 后：首帧仍无淡入并保持居中 splashHold 以覆盖原生启动页淡出，之后再起飞。
    await t.pumpWidget(buildPage(AccessPhase.locked));
    await t.pump();
    expect(find.byKey(const Key('splash')), findsOneWidget);
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);
    expect(
      t.getCenter(find.byKey(const Key('splash'))).dy,
      closeTo(screenCenter.height, 2),
    );
    await t.pump(KDurations.splashHold + const Duration(milliseconds: 20));
    await t.pump(); // post-frame callback calls intro.forward()
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('unlock-top-actions')), findsNothing);
    expect(
      t.getCenter(find.byKey(const Key('splash'))).dy,
      lessThan(screenCenter.height),
    );

    await t.pump(KDurations.logoTravel);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('splash')), findsNothing);
    expect(find.byKey(const Key('unlock-top-actions')), findsOneWidget);
  });

  testWidgets('点击解锁和快速解锁时立即显示 loading，完成后恢复', (t) async {
    final pending = <Completer<void>>[];
    const quick = AccessAction(
      kind: AccessIntentKind.quickUnlock,
      id: 'a',
      enabled: true,
    );
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            skipSplashHold: true,
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [password, quick],
              biometric: BiometricMethod.device,
              autoQuickUnlockReady: false,
            ),
            onIntent: (intent) {
              if (intent.kind == AccessIntentKind.unlockWithPassword ||
                  intent.kind == AccessIntentKind.quickUnlock) {
                final c = Completer<void>();
                pending.add(c);
                return c.future;
              }
              return null;
            },
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pump();

    expect(t.widget<KButton>(control('unlock')).busy, isFalse);
    expect(find.byType(KSpinner), findsNothing);

    await t.enterText(find.byKey(const Key('password')), 'secret');
    await t.tap(control('unlock'));
    await t.pump();

    expect(pending.length, 1);
    expect(t.widget<KButton>(control('unlock')).busy, isTrue);
    expect(find.byType(KSpinner), findsOneWidget);
    expect(
      editor(t).readOnly || !t.widget<KField>(find.byType(KField)).enabled,
      isTrue,
    );

    pending.removeAt(0).complete();
    await t.pump();

    expect(t.widget<KButton>(control('unlock')).busy, isFalse);
    expect(find.byType(KSpinner), findsNothing);

    await t.tap(control('quick-unlock'));
    await t.pump();

    expect(pending.length, 1);
    expect(t.widget<KButton>(control('unlock')).busy, isTrue);
    expect(find.byType(KSpinner), findsOneWidget);

    pending.removeAt(0).complete();
    await t.pump();

    expect(t.widget<KButton>(control('unlock')).busy, isFalse);
    expect(find.byType(KSpinner), findsNothing);
  });

  testWidgets('阶段从 unlocking 回到 locked 时立即清除按钮 busy，不等未完成 Future', (t) async {
    final pending = Completer<void>();
    Widget buildPage(AccessPhase phase) => MaterialApp(
      theme: keevaTheme(brightness: Brightness.light),
      home: Scaffold(
        body: UnlockPage(
          skipSplashHold: true,
          view: AccessView(
            phase: phase,
            target: target,
            recent: const [target],
            actions: const [password],
            autoQuickUnlockReady: false,
          ),
          onIntent: (intent) =>
              intent.kind == AccessIntentKind.unlockWithPassword
              ? pending.future
              : null,
          onCreate: () {},
        ),
      ),
    );

    await t.pumpWidget(buildPage(AccessPhase.locked));
    await t.pump();
    await t.enterText(find.byKey(const Key('password')), 'secret');
    await t.tap(control('unlock'));
    await t.pump();
    expect(t.widget<KButton>(control('unlock')).busy, isTrue);

    await t.pumpWidget(buildPage(AccessPhase.unlocking));
    await t.pump();
    expect(t.widget<KButton>(control('unlock')).busy, isTrue);

    await t.pumpWidget(buildPage(AccessPhase.locked));
    await t.pump();
    expect(t.widget<KButton>(control('unlock')).busy, isFalse);
    expect(find.byType(KSpinner), findsNothing);

    pending.complete();
    await t.pump();
  });

  group('解锁页头部方案 A（A2 + R1 + 视觉补偿居中）', () {
    for (final sourceKind in [
      VaultSourceKindView.local,
      VaultSourceKindView.webDav,
    ]) {
      testWidgets('正常解锁隐藏通用标题并让库名在图标下视觉居中 ($sourceKind)', (t) async {
        final row = VaultSummary(
          sourceKind: sourceKind,
          id: 'a',
          displayName: 'Personal',
          fileName: 'personal.kdbx',
          directory: '/synthetic',
          readOnly: false,
          canRevealInFileManager: false,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: UnlockPage(
                view: AccessView(
                  phase: AccessPhase.locked,
                  target: row,
                  recent: [row],
                  actions: const [password],
                  autoQuickUnlockReady: false,
                ),
                skipSplashHold: true,
                onIntent: (_) {},
                onCreate: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(find.text('解锁密码库'), findsNothing);
        expect(find.byKey(const Key('selected-vault')), findsOneWidget);
        expect(
          t.widget<Text>(find.byKey(const Key('selected-vault'))).data,
          'Personal',
        );
        final logoRect = t.getRect(
          find.descendant(
            of: find.byType(AccessHeading),
            matching: find.byType(Image),
          ),
        );
        final textRect = t.getRect(find.byKey(const Key('selected-vault')));
        expect(
          (textRect.center.dx - logoRect.center.dx).abs(),
          lessThanOrEqualTo(1.0),
        );
      });
    }

    testWidgets('首次导入去掉 .kdbx 时提供原文件名 tooltip，已知库名不重复提示', (t) async {
      const firstImport = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'a',
        displayName: null,
        fileName: 'family.2026.kdbx',
        directory: '/synthetic',
        readOnly: false,
        canRevealInFileManager: false,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: firstImport,
                recent: [firstImport],
                actions: [password],
                autoQuickUnlockReady: false,
              ),
              skipSplashHold: true,
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(
        t.widget<Text>(find.byKey(const Key('selected-vault'))).data,
        'family.2026',
      );
      final tipFinder = find.ancestor(
        of: find.byKey(const Key('selected-vault')),
        matching: find.byType(KTooltip),
      );
      expect(tipFinder, findsOneWidget);
      expect(t.widget<KTooltip>(tipFinder).message, 'family.2026.kdbx');

      const known = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'a',
        displayName: '工作库',
        fileName: 'work.kdbx',
        directory: '/synthetic',
        readOnly: false,
        canRevealInFileManager: false,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: known,
                recent: [known],
                actions: [password],
                autoQuickUnlockReady: false,
              ),
              skipSplashHold: true,
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.byKey(const Key('selected-vault')),
          matching: find.byType(KTooltip),
        ),
        findsNothing,
      );
    });

    testWidgets('不可用恢复态保持库名置顶并在下方显示状态胶囊', (t) async {
      const reason = UnavailableReasonView.notFound;
      const unavailable = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'a',
        fileName: 'archive.kdbx',
        directory: '/synthetic',
        readOnly: false,
        unavailableReason: reason,
        canRevealInFileManager: false,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: unavailable,
                recent: [unavailable],
                actions: [],
                autoQuickUnlockReady: false,
              ),
              skipSplashHold: true,
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      final triggerRect = t.getRect(find.byKey(const Key('vault-trigger')));
      final recoveryFinder = find.byType(AccessRecoveryCard);
      final recoveryRect = t.getRect(recoveryFinder);
      final headingFinder = find.byKey(const Key('unavailable-heading'));
      final reasonFinder = find.byKey(const Key('unavailable-reason'));

      expect(find.byType(KStatusChip), findsNothing);
      expect(
        find.descendant(of: recoveryFinder, matching: headingFinder),
        findsOneWidget,
      );
      expect(
        find.descendant(of: recoveryFinder, matching: reasonFinder),
        findsOneWidget,
      );
      expect(
        t.widget<Text>(headingFinder).data,
        unavailableCopy(reason).heading,
      );
      expect(triggerRect.bottom, lessThanOrEqualTo(recoveryRect.top));
    });
  });
}
