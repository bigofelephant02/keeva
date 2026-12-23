import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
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
    digits: 6,
    nextCode: '654321',
    period: 30,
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
    final countdown = find.byType(KTotpRing);
    final codeColumn = find
        .ancestor(of: find.text('123 456'), matching: find.byType(Column))
        .first;
    expect(tester.getCenter(codeColumn).dy, tester.getCenter(copy).dy);
    expect(
      tester.getTopLeft(countdown).dx - tester.getTopRight(codeColumn).dx,
      greaterThanOrEqualTo(KSpace.sm),
    );
    expect(
      tester.getTopLeft(copy).dx - tester.getTopRight(countdown).dx,
      KSpace.sm,
    );
    expect(api.totpReads, [('fixture-session', 'synthetic')]);
    await tapWorkspace(tester, 'workspace-copy-totp');
    expect(api.totpCopies, [('fixture-session', 'synthetic')]);
    expect(api.copiedFields, isEmpty);

    await tapWorkspace(tester, 'entry-aurora');
    expect(workspaceKey('workspace-copy-totp'), findsNothing);
    expect(find.text('123 456'), findsNothing);
  });

  testWidgets('窄屏放大字号保持每组验证码完整，复制热区可用', (tester) async {
    final digits = List.generate(8, (i) => i.toString()).join();
    api.totpReply = (_) => code(digits, 30);
    await mountWorkspace(tester, api, size: const Size(320, 844), textScale: 2);
    await tapWorkspace(tester, 'entry-synthetic');
    final copy = workspaceKey('workspace-copy-totp');
    final reader = find.byKey(const PageStorageKey('reader-synthetic'));
    await tester.scrollUntilVisible(
      copy,
      180,
      scrollable: find
          .descendant(of: reader, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    final display = '${digits.substring(0, 4)} ${digits.substring(4)}';
    final paragraph = tester.renderObject<RenderParagraph>(find.text(display));
    for (final start in [0, 5]) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 4),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(
        boxes.every(
          (box) => box.left >= 0 && box.right <= paragraph.size.width,
        ),
        isTrue,
      );
    }
    expect(paragraph.textScaler.scale(1), 2);
    expect(
      tester.getSize(copy).shortestSide,
      greaterThanOrEqualTo(KControlMetrics.touch.target),
    );
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(api.totpCopies, hasLength(1));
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
