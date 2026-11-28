import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const target = VaultSummary(
    id: 'a',
    fileName: 'A.kdbx',
    directory: '',
    readOnly: false,
  );
  const other = VaultSummary(
    id: 'b',
    fileName: 'A.kdbx',
    directory: '',
    readOnly: false,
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

  testWidgets('开场标志经过密码框时仍可点入输入框', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: target,
              recent: [target],
              actions: [password],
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

  testWidgets('当前目标独立于最近记录；提交携带明确的目标 ID', (t) async {
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              biometric: BiometricMethod.touchId,
              phase: AccessPhase.locked,
              target: target,
              recent: [other],
              actions: [password],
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
      ),
    );
    addTearDown(view.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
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
      of: find.byType(KStatusToast),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.liveRegion == true,
      ),
    );
    expect(live, findsOneWidget);
    expect(
      t.widget<KButton>(find.byKey(const Key('quick-unlock'))).onPressed,
      isNull,
    );
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.byType(KStatusToast), findsNothing);
    expect(t.getRect(field), rect);
    final same = view.value;
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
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
    (null, '.kdbx', '.kdbx'),
  ]) {
    testWidgets('库名显示为 $expected', (t) async {
      final row = VaultSummary(
        id: 'a',
        displayName: displayName,
        fileName: fileName,
        directory: '/synthetic',
        readOnly: false,
      );
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light),
          home: Scaffold(
            body: UnlockPage(
              view: AccessView(
                phase: AccessPhase.locked,
                target: row,
                recent: [row],
                actions: const [password],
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

  testWidgets('同名库重新授权带原目标；普通打开不指定目标', (t) async {
    const row = VaultSummary(
      id: 'a',
      fileName: 'A.kdbx',
      directory: '/old',
      readOnly: false,
      unavailableReason: UnavailableReasonView.permissionDenied,
    );
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(
            view: const AccessView(
              phase: AccessPhase.locked,
              target: row,
              recent: [other, row],
              actions: [
                AccessAction(
                  kind: AccessIntentKind.reauthorize,
                  id: 'a',
                  enabled: true,
                ),
                AccessAction(kind: AccessIntentKind.openFile, enabled: true),
              ],
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('reauthorize')));
    await t.tap(find.byKey(const Key('reselect')));
    expect(intents.map((i) => (i.kind, i.id)), [
      (AccessIntentKind.reauthorize, 'a'),
      (AccessIntentKind.openFile, null),
    ]);
  });

  testWidgets('密钥文件错误指向文件，重新选择和清除都针对当前库', (t) async {
    const row = VaultSummary(
      id: 'a',
      fileName: 'A.kdbx',
      directory: '/synthetic',
      readOnly: false,
      keyFileName: 'personal.keyx',
    );
    final intents = <AccessIntent>[];
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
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
            ),
            onIntent: intents.add,
            onCreate: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final field = find.byKey(const Key('password'));
    expect(find.text('personal.keyx'), findsOneWidget);
    expect(
      t.getTopLeft(find.byKey(const Key('key-file-error'))).dy,
      greaterThan(t.getBottomLeft(field).dy),
    );
    expect(find.text('密钥文件格式无效，请重新选择。'), findsOneWidget);
    await t.enterText(field, 'local draft');
    await t.tap(find.byKey(const Key('choose-key-file')));
    await t.tap(find.byKey(const Key('clear-key-file')));
    expect(intents.map((i) => (i.kind, i.id, i.secret == null)), [
      (AccessIntentKind.chooseKeyFile, 'a', true),
      (AccessIntentKind.clearKeyFile, 'a', true),
    ]);
  });
}
