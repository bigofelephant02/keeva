import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, FocusNode, Size;

import 'support/credentials_fixture.dart';
import 'support/workspace_harness.dart';

Future<void> _openCredentials(
  WidgetTester t,
  CredentialsFixture api, {
  bool phone = false,
}) async {
  await mountWorkspace(
    t,
    api,
    size: phone ? const Size(390, 844) : const Size(1280, 800),
    textScale: phone ? 1.3 : 1,
  );
  if (phone) await tapWorkspace(t, 'workspace-drawer');
  await tapWorkspace(t, 'workspace-library-info');
  await tapWorkspace(t, 'workspace-library-settings');
  await tapWorkspace(t, 'library-credentials-open');
}

Future<void> _fill(WidgetTester t) async {
  for (final (name, value) in const [
    ('library-current-password', 'synthetic-current'),
    ('library-new-password', 'synthetic-replacement'),
    ('library-confirm-password', 'synthetic-replacement'),
  ]) {
    final field = find.descendant(
      of: workspaceKey(name),
      matching: find.byType(EditableText),
    );
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pumpAndSettle();
  }
}

void main() {
  final api = CredentialsFixture();
  RustLib.initMock(api: api);
  setUp(api.resetCredentials);

  testWidgets('换选密钥文件后归还上一个引用，保存只提交最后一次选择', (t) async {
    final first = BigInt.from(51);
    final second = BigInt.from(52);
    api.picks.addAll([
      CredentialKeyFileSelectionView(
        reference: first,
        displayName: '合成密钥一.keyx',
      ),
      CredentialKeyFileSelectionView(
        reference: second,
        displayName: '合成密钥二.keyx',
      ),
    ]);
    await _openCredentials(t, api);
    await _fill(t);
    await t.tap(find.text('选择'));
    await t.pumpAndSettle();
    expect(
      t.widget<KButton>(workspaceKey('library-credentials-save')).onPressed,
      isNull,
    );
    await tapWorkspace(t, 'library-credentials-key-file');
    await tapWorkspace(t, 'library-credentials-key-file');
    expect(api.released, [first]);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.submissions, [
      (CredentialKeyFileChangeView.replace, second, true),
    ]);
    expect(api.released, [first]);
  });

  testWidgets('手机大字号仍可编辑；保存未定后重开只核对已有请求', (t) async {
    api.nextSaveIssue = DraftSaveIssueView.readbackUnavailable;
    await _openCredentials(t, api, phone: true);
    expect(t.takeException(), isNull);
    FocusNode focus(String key) => t
        .widget<EditableText>(
          find.descendant(
            of: workspaceKey(key),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode;
    expect(focus('library-current-password').hasFocus, isTrue);
    for (final key in ['library-new-password', 'library-confirm-password']) {
      final next = focus(key);
      // The password visibility button can precede the next field.
      for (var step = 0; step < 3 && !next.hasFocus; step++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
      }
      expect(next.hasFocus, isTrue);
    }
    await _fill(t);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.submissions, [(CredentialKeyFileChangeView.keep, null, true)]);
    expect(workspaceKey('library-new-password'), findsNothing);
    await t.tap(find.widgetWithText(KButton, '关闭'));
    await t.pumpAndSettle();
    await tapWorkspace(t, 'library-credentials-open');
    expect(workspaceKey('library-current-password'), findsNothing);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.verifications, [api.submission]);
    expect(api.submissions, hasLength(1));
    expect(t.takeException(), isNull);
  });
}
