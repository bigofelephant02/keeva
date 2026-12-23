import 'package:keeva/src/rust/api/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('空密码报错紧随输入框，与密钥按钮留出间距', (tester) async {
    const target = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'fixture',
      fileName: 'Fixture.kdbx',
      directory: '',
      readOnly: false,
      canRevealInFileManager: true,
    );
    final view = AccessView(
      phase: AccessPhase.locked,
      target: target,
      recent: const [target],
      actions: const [
        AccessAction(
          kind: AccessIntentKind.unlockWithPassword,
          id: 'fixture',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.chooseKeyFile,
          id: 'fixture',
          enabled: true,
        ),
      ],
      issue: AccessIssue(
        kind: AccessIssueKind.password,
        openError: OpenErrorView.emptyPassword,
        id: 'fixture',
        serial: BigInt.one,
      ),
      autoQuickUnlockReady: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: UnlockPage(view: view, onIntent: (_) {}, onCreate: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final password = find.byKey(const Key('password'));
    final keyFile = find.byKey(const Key('choose-key-file'));
    final unlock = find.byKey(const Key('unlock'));
    final error = find.text('请输入主密码');
    final fieldToError =
        tester.getRect(error).top - tester.getRect(password).bottom;
    final keyFileRect = tester.getRect(keyFile);
    final unlockRect = tester.getRect(unlock);
    final errorToKeyFile = keyFileRect.top - tester.getRect(error).bottom;
    expect(fieldToError, isPositive);
    expect(errorToKeyFile, greaterThan(fieldToError));
    expect(unlockRect.top - keyFileRect.bottom, greaterThan(errorToKeyFile));

    await tester.enterText(password, 'fixture');
    await tester.pump();
    expect(error, findsNothing);
    expect(tester.getRect(keyFile), keyFileRect);
    expect(tester.getRect(unlock), unlockRect);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
