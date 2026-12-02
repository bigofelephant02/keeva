import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, FocusNode, Size, Text;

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
  expect(workspaceKey('library-current-password'), findsNothing);
  await tapWorkspace(t, 'library-credentials-open');
  expect(find.text('当前库设置'), findsOneWidget);
  expect(workspaceKey('library-settings-name'), findsOneWidget);
}

Future<void> _chooseKeyPolicy(WidgetTester t, String label) async {
  final trigger = find.descendant(
    of: workspaceKey('library-credentials-key-policy'),
    matching: find.byType(KSelectionTrigger),
  );
  await t.ensureVisible(trigger);
  await t.pumpAndSettle();
  await t.tap(trigger);
  await t.pumpAndSettle();
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

Future<void> _typePassword(WidgetTester t, String name, String value) async {
  final field = find.descendant(
    of: workspaceKey('library-$name-password'),
    matching: find.byType(EditableText),
  );
  await t.ensureVisible(field);
  await t.enterText(field, value);
  await t.pumpAndSettle();
}

Future<void> _fill(WidgetTester t) async {
  for (final (name, value) in const [
    ('current', 'synthetic-current'),
    ('new', 'synthetic-replacement'),
    ('confirm', 'synthetic-replacement'),
  ]) {
    await _typePassword(t, name, value);
  }
}

class _CredentialsRetryFixture extends CredentialsFixture {
  bool retryBusy = false;

  @override
  void resetCredentials() {
    super.resetCredentials();
    retryBusy = false;
  }

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceRetryCredentialsReadback({
    required String session,
    required BigInt reference,
  }) async {
    if (retryBusy) {
      retryBusy = false;
      verifications.add(reference);
      throw DraftSaveIssueView.busy;
    }
    return super.crateApiWorkspaceSaveWorkspaceRetryCredentialsReadback(
      session: session,
      reference: reference,
    );
  }
}

void main() {
  final api = _CredentialsRetryFixture();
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
    await _chooseKeyPolicy(t, '选择密钥文件');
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

  testWidgets('仅更换密钥文件时，留空两个新密码框可保存', (t) async {
    final reference = BigInt.from(53);
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: reference,
        displayName: '合成密钥.keyx',
      ),
    );
    await _openCredentials(t, api);
    await _typePassword(t, 'current', 'synthetic-current');
    final save = workspaceKey('library-credentials-save');
    expect(t.widget<KButton>(save).onPressed, isNull);
    await _chooseKeyPolicy(t, '选择密钥文件');
    expect(t.widget<KButton>(save).onPressed, isNull);
    await tapWorkspace(t, 'library-credentials-key-file');
    for (final field in ['new', 'confirm']) {
      await _typePassword(t, field, 'synthetic-replacement');
      expect(t.widget<KButton>(save).onPressed, isNull);
      await _typePassword(t, field, '');
    }
    expect(t.widget<KButton>(save).onPressed, isNotNull);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.submissions, [
      (CredentialKeyFileChangeView.replace, reference, false),
    ]);
    expect(api.preservedPasswords, [true]);
  });

  testWidgets('生成密钥文件后，保存转发实际文件的引用', (t) async {
    final reference = BigInt.from(54);
    const name = '新生成的合成密钥.keyx';
    api.generated.add(
      CredentialKeyFileSelectionView(reference: reference, displayName: name),
    );
    await _openCredentials(t, api, phone: true);
    await _typePassword(t, 'current', 'synthetic-current');
    await _chooseKeyPolicy(t, '生成新密钥文件');
    final save = workspaceKey('library-credentials-save');
    final generateKeyFile = workspaceKey(
      'library-credentials-generate-key-file',
    );
    expect(t.widget<KButton>(save).onPressed, isNull);
    expect(workspaceKey('library-credentials-generate-note'), findsOneWidget);
    await tapWorkspace(t, 'library-credentials-generate-key-file');
    expect(t.widget<KFileButton>(generateKeyFile).label, name);
    expect(api.generationRequests, 1);
    expect(api.submissions, isEmpty);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.submissions, [
      (CredentialKeyFileChangeView.replace, reference, false),
    ]);
    expect(api.preservedPasswords, [true]);
    expect(api.released, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('取消生成不产生密钥文件引用，取消再次生成保留现有引用', (t) async {
    final reference = BigInt.from(55);
    const name = '保留的合成密钥.keyx';
    await _openCredentials(t, api);
    await _typePassword(t, 'current', 'synthetic-current');
    await _chooseKeyPolicy(t, '生成新密钥文件');
    final save = workspaceKey('library-credentials-save');
    final generateKeyFile = workspaceKey(
      'library-credentials-generate-key-file',
    );
    await tapWorkspace(t, 'library-credentials-generate-key-file');
    expect(t.widget<KButton>(save).onPressed, isNull);
    expect(api.released, isEmpty);
    for (final issue in [
      DraftSaveIssueView.alreadyExists,
      DraftSaveIssueView.outcomeUncertain,
    ]) {
      api.nextGenerationIssue = issue;
      await tapWorkspace(t, 'library-credentials-generate-key-file');
      expect(t.widget<KButton>(save).onPressed, isNull);
      expect(api.released, isEmpty);
    }
    api.generated.add(
      CredentialKeyFileSelectionView(reference: reference, displayName: name),
    );
    await tapWorkspace(t, 'library-credentials-generate-key-file');
    await tapWorkspace(t, 'library-credentials-generate-key-file');
    expect(t.widget<KFileButton>(generateKeyFile).label, name);
    expect(api.released, isEmpty);
    expect(api.submissions, isEmpty);
    await tapWorkspace(t, 'library-credentials-cancel');
    await t.tap(find.text('放弃修改'));
    await t.pumpAndSettle();
    expect(api.released, [reference]);
    expect(api.submissions, isEmpty);
  });

  testWidgets('改密使用桥接评分，三栏独立显示，提交后不恢复明文', (t) async {
    await _openCredentials(t, api);
    final meter = find.byType(KStrengthMeter);
    expect(t.widget<KStrengthMeter>(meter).empty, isTrue);
    api.strengthScore = 0;
    addTearDown(() => api.strengthScore = 2);
    await _fill(t);
    expect(t.widget<KStrengthMeter>(meter).empty, isFalse);
    expect(t.widget<KStrengthMeter>(meter).score, 0);
    const fields = ['current', 'new', 'confirm'];
    bool obscured(String name) =>
        t.widget<KInputSurface>(workspaceKey('library-$name-password')).obscure;
    for (final (i, name) in fields.indexed) {
      await tapWorkspace(t, 'toggle-library-$name-password-visibility');
      for (final (j, other) in fields.indexed) {
        expect(obscured(other), j > i);
      }
    }
    final pending = Completer<void>();
    api.saveBarrier = pending.future;
    api.nextSaveIssue = DraftSaveIssueView.currentCredentialRejected;
    await t.ensureVisible(workspaceKey('library-credentials-save'));
    await t.pumpAndSettle();
    await t.tap(workspaceKey('library-credentials-save'));
    await t.pump();
    for (final name in fields) {
      expect(obscured(name), isTrue);
      expect(
        t
            .widget<KIconAction>(
              workspaceKey('toggle-library-$name-password-visibility'),
            )
            .onPressed,
        isNull,
      );
    }
    pending.complete();
    await t.pumpAndSettle();
    for (final name in fields) {
      expect(obscured(name), isTrue);
    }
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
    expect(t.widget<Text>(workspaceKey('library-settings-state')).data, '待核对');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('library-settings-name'), findsNothing);
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-library-info');
    await tapWorkspace(t, 'workspace-library-settings');
    expect(workspaceKey('library-current-password'), findsNothing);
    api.retryBusy = true;
    await tapWorkspace(t, 'library-credentials-save');
    expect(t.widget<Text>(workspaceKey('library-settings-state')).data, '待核对');
    expect(workspaceKey('library-current-password'), findsNothing);
    await tapWorkspace(t, 'library-credentials-save');
    expect(api.verifications, [api.submission, api.submission]);
    expect(api.submissions, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('取消内联凭据草稿须确认，继续编辑保留输入', (t) async {
    await _openCredentials(t, api);
    await _fill(t);
    final status = workspaceKey('library-settings-state');
    expect(t.widget<Text>(status).data, '已修改');
    await tapWorkspace(t, 'library-credentials-cancel');
    expect(find.text('放弃凭据修改？'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(
      t.widget<KButton>(workspaceKey('library-credentials-save')).onPressed,
      isNotNull,
    );
    await tapWorkspace(t, 'library-credentials-cancel');
    await t.tap(find.text('放弃修改'));
    await t.pumpAndSettle();
    expect(workspaceKey('library-current-password'), findsNothing);
    expect(t.widget<Text>(status).data, '未修改');
    expect(api.submissions, isEmpty);
  });

  testWidgets('已有凭据草稿时，退出页面先询问', (t) async {
    await _openCredentials(t, api);
    await _fill(t);
    await tapWorkspace(t, 'library-settings-back');
    expect(find.text('放弃修改？'), findsOneWidget);
    await t.tap(find.text('放弃修改'));
    await t.pumpAndSettle();
    expect(workspaceKey('library-settings-name'), findsNothing);
    expect(api.submissions, isEmpty);
  });

  testWidgets('凭据提交成功保留未提交的库名', (t) async {
    await _openCredentials(t, api);
    final name = find.descendant(
      of: workspaceKey('library-settings-name'),
      matching: find.byType(EditableText),
    );
    await t.ensureVisible(name);
    await t.enterText(name, '合成修改');
    await _fill(t);
    expect(
      t.widget<KButton>(workspaceKey('library-settings-save')).onPressed,
      isNull,
    );
    await tapWorkspace(t, 'library-credentials-save');
    expect(workspaceKey('library-current-password'), findsNothing);
    expect(t.widget<EditableText>(name).controller.text, '合成修改');
    expect(api.settingsEdits, isEmpty);
    await tapWorkspace(t, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成修改');
  });
}
