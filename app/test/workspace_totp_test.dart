import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/totp.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = AccessFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api.totpReply = null;
    api.totpReads.clear();
    api.totpCopies.clear();
  });

  TotpCodeView code(String value, int secondsRemaining) => TotpCodeView(
    code: value,
    validUntilMs:
        DateTime.now().millisecondsSinceEpoch + secondsRemaining * 1000,
  );

  testWidgets('只读库显示条目验证码，复制使用专用命令，离开条目后清除', (tester) async {
    api.totpReply = (id) => id == 'synthetic' ? code('123456', 30) : null;
    await mountWorkspace(tester, api, readOnly: true);
    await tapWorkspace(tester, 'entry-synthetic');

    expect(find.text('123 456'), findsOneWidget);
    final copy = workspaceKey('workspace-copy-totp');
    final countdown = find
        .ancestor(of: find.text('剩 000 秒'), matching: find.byType(Stack))
        .first;
    final codeColumn = find
        .ancestor(of: find.text('123 456'), matching: find.byType(Column))
        .first;
    expect(
      tester.getTopLeft(countdown).dx - tester.getTopRight(codeColumn).dx,
      8,
    );
    expect(tester.getTopLeft(copy).dx - tester.getTopRight(countdown).dx, 8);
    expect(api.totpReads, [('fixture-session', 'synthetic')]);
    await tapWorkspace(tester, 'workspace-copy-totp');
    expect(api.totpCopies, [('fixture-session', 'synthetic')]);
    expect(api.copiedFields, isEmpty);

    await tapWorkspace(tester, 'entry-aurora');
    expect(workspaceKey('workspace-copy-totp'), findsNothing);
    expect(find.text('123 456'), findsNothing);
  });

  testWidgets('过期验证码被遮住，到下一次读取时才显示新码', (tester) async {
    api.totpReply = (_) =>
        api.totpReads.length == 1 ? code('123456', -1) : code('654321', 30);
    await mountWorkspace(tester, api, size: const Size(390, 844));
    await tapWorkspace(tester, 'entry-synthetic');

    expect(find.text('123 456'), findsNothing);
    expect(find.text('654 321'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('654 321'), findsOneWidget);
    expect(api.totpReads, hasLength(2));
    expect(api.totpCopies, isEmpty);
  });
}
