import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, FocusNode, Size, SizedBox;

import 'support/credentials_fixture.dart';
import 'support/library_settings_harness.dart';

Future<EffectHost> _openCredentials(
  WidgetTester t,
  CredentialsFixture api, {
  bool phone = false,
  bool readOnly = false,
}) => mountLibrarySettings(
  t,
  api,
  size: phone ? const Size(390, 844) : const Size(900, 700),
  textScale: phone ? 1.3 : 1,
  readOnly: readOnly,
  section: 'credentials',
);

KInputSurface _password(WidgetTester t, String name) =>
    t.widget<KInputSurface>(settingsKey('library-$name-password'));

Future<void> _chooseKeyPolicy(WidgetTester t, String label) async {
  final trigger = find.descendant(
    of: settingsKey('library-credentials-key-policy'),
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
    of: settingsKey('library-$name-password'),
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

Finder _confirmationAction(String label) =>
    find.descendant(of: find.byType(KConfirmation), matching: find.text(label));

Future<void> _updateCredentials(WidgetTester t) async {
  await tapSettings(t, 'library-credentials-save');
  await t.ensureVisible(_confirmationAction('更新凭据'));
  await t.tap(_confirmationAction('更新凭据'));
  await t.pumpAndSettle();
}

class _CredentialsRetryFixture extends CredentialsFixture {
  bool retryBusy = false;
  String currentSession = 'fixture-session';
  final releasedSessions = <String>[];

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) {
    final view = super.crateApiWorkspaceWorkspaceStart(
      navigationDepth: navigationDepth,
    );
    return WorkspaceStartView(
      session: currentSession,
      groups: view.groups,
      recycleGroups: view.recycleGroups,
      tags: view.tags,
      scope: view.scope,
      writeRestriction: view.writeRestriction,
      totalEntries: view.totalEntries,
      favoriteEntries: view.favoriteEntries,
    );
  }

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    releasedSessions.add(session);
    return super.crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile(
      session: session,
      reference: reference,
    );
  }

  @override
  void resetCredentials() {
    super.resetCredentials();
    retryBusy = false;
    currentSession = 'fixture-session';
    releasedSessions.clear();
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

  testWidgets('只读长密钥文件名保留扩展名并提供完整名称', (t) async {
    final host = await _openCredentials(t, api, phone: true, readOnly: true);
    final name = '${'synthetic-' * 15}fixture.keyx';
    final vault = api.target!;
    api.target = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: vault.id,
      fileName: vault.fileName,
      directory: vault.directory,
      readOnly: true,
      keyFileName: name,
      canRevealInFileManager: false,
    );
    await host.notifyChanged();
    await t.pumpAndSettle();
    final abbreviated = find.textContaining(RegExp(r'^.*….*\.keyx$'));
    expect(abbreviated, findsOneWidget);
    await t.ensureVisible(abbreviated);
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel(name), findsOneWidget);
    await t.longPress(abbreviated);
    await t.pumpAndSettle();
    expect(find.text(name), findsOneWidget);
  });

  testWidgets('取消更新保留输入并阻止凭据提交', (t) async {
    await _openCredentials(t, api);
    await _fill(t);
    await tapSettings(t, 'library-credentials-save');
    expect(api.submissions, isEmpty);
    await t.ensureVisible(_confirmationAction('取消'));
    await t.tap(_confirmationAction('取消'));
    await t.pumpAndSettle();
    expect(api.submissions, isEmpty);
    expect(
      t.widget<KButton>(settingsKey('library-credentials-save')).onPressed,
      isNotNull,
    );
    await _updateCredentials(t);
    expect(api.submissions, [(CredentialKeyFileChangeView.keep, null, true)]);
  });

  testWidgets('凭据更新后清空密码并保留凭据表单', (t) async {
    await _openCredentials(t, api);
    await _fill(t);
    await _updateCredentials(t);
    for (final name in ['current', 'new', 'confirm']) {
      final field = _password(t, name);
      expect(field.controller.text.isEmpty, isTrue);
      expect(field.obscure, isTrue);
    }
    expect(api.submissions, hasLength(1));
    api.validations.clear();
    api.nextValidationIssue = DraftSaveIssueView.emptyCredential;
    await tapSettings(t, 'library-credentials-save');
    expect(api.validations, hasLength(1));
    expect(find.byType(KConfirmation), findsNothing);
    expect(find.text('请输入新主密码'), findsOneWidget);
    expect(_password(t, 'current').focusNode!.hasFocus, isFalse);
    expect(api.submissions, hasLength(1));
  });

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
    await _chooseKeyPolicy(t, '更换密钥文件');
    expect(
      t.widget<KButton>(settingsKey('library-credentials-save')).onPressed,
      isNull,
    );
    await tapSettings(t, 'library-credentials-key-file');
    await tapSettings(t, 'library-credentials-key-file');
    expect(api.released, [first]);
    await _updateCredentials(t);
    expect(api.submissions, [
      (CredentialKeyFileChangeView.replace, second, true),
    ]);
    expect(api.released, [first]);
  });

  testWidgets('密钥文件菜单用方向键选择，焦点回到触发器', (t) async {
    await _openCredentials(t, api);
    final trigger = find.descendant(
      of: settingsKey('library-credentials-key-policy'),
      matching: find.byType(KSelectionTrigger),
    );
    await t.ensureVisible(trigger);
    await t.tap(trigger);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(t.widget<KSelectionTrigger>(trigger).label, '更换密钥文件');
    expect(
      t.widget<KSelectionTrigger>(trigger).focusNode!.hasPrimaryFocus,
      isTrue,
    );
    expect(api.submissions, isEmpty);
  });

  testWidgets('仅更换密钥文件时，留空两个新密码框可保存；空/不一致由 Core preflight 拒绝且不弹确认', (t) async {
    final reference = BigInt.from(53);
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: reference,
        displayName: '合成密钥.keyx',
      ),
    );
    await _openCredentials(t, api);
    await _typePassword(t, 'current', 'synthetic-current');
    final save = settingsKey('library-credentials-save');
    api.nextValidationIssue = DraftSaveIssueView.emptyCredential;
    await tapSettings(t, 'library-credentials-save');
    expect(api.validations.single.hasNew, isFalse);
    expect(find.byType(KConfirmation), findsNothing);
    expect(find.text('请输入新主密码'), findsOneWidget);
    expect(api.submissions, isEmpty);

    await _chooseKeyPolicy(t, '更换密钥文件');
    expect(t.widget<KButton>(save).onPressed, isNull);
    await tapSettings(t, 'library-credentials-key-file');
    for (final field in ['new', 'confirm']) {
      await _typePassword(t, field, 'synthetic-replacement');
      api.nextValidationIssue =
          DraftSaveIssueView.credentialConfirmationMismatch;
      await tapSettings(t, 'library-credentials-save');
      expect(api.validations.last.matchesConfirmation, isFalse);
      expect(find.byType(KConfirmation), findsNothing);
      expect(find.text('两次输入的新主密码不同'), findsOneWidget);
      expect(api.submissions, isEmpty);
      await _typePassword(t, field, '');
    }
    expect(t.widget<KButton>(save).onPressed, isNotNull);
    await _updateCredentials(t);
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
    final inputWidth = t.getSize(settingsKey('library-current-password')).width;
    expect(
      t.getSize(settingsKey('library-credentials-save')).width,
      inputWidth,
    );
    final trigger = find.descendant(
      of: settingsKey('library-credentials-key-policy'),
      matching: find.byType(KSelectionTrigger),
    );
    expect(t.getSize(trigger).width, inputWidth);
    await _typePassword(t, 'current', 'synthetic-current');
    await _chooseKeyPolicy(t, '生成新密钥文件');
    final save = settingsKey('library-credentials-save');
    final generateKeyFile = settingsKey(
      'library-credentials-generate-key-file',
    );
    expect(t.widget<KButton>(save).onPressed, isNull);
    expect(settingsKey('library-credentials-generate-note'), findsOneWidget);
    await tapSettings(t, 'library-credentials-generate-key-file');
    expect(t.widget<KFileButton>(generateKeyFile).label, name);
    expect(api.generationRequests, 1);
    expect(api.submissions, isEmpty);
    await _updateCredentials(t);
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
    final save = settingsKey('library-credentials-save');
    final generateKeyFile = settingsKey(
      'library-credentials-generate-key-file',
    );
    await tapSettings(t, 'library-credentials-generate-key-file');
    expect(t.widget<KButton>(save).onPressed, isNull);
    expect(api.released, isEmpty);
    for (final issue in [
      DraftSaveIssueView.alreadyExists,
      DraftSaveIssueView.outcomeUncertain,
    ]) {
      api.nextGenerationIssue = issue;
      await tapSettings(t, 'library-credentials-generate-key-file');
      expect(t.widget<KButton>(save).onPressed, isNull);
      expect(api.released, isEmpty);
    }
    api.generated.add(
      CredentialKeyFileSelectionView(reference: reference, displayName: name),
    );
    await tapSettings(t, 'library-credentials-generate-key-file');
    await tapSettings(t, 'library-credentials-generate-key-file');
    expect(t.widget<KFileButton>(generateKeyFile).label, name);
    expect(api.released, isEmpty);
    expect(api.submissions, isEmpty);
    await _chooseKeyPolicy(t, '保持不变');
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
        t.widget<KInputSurface>(settingsKey('library-$name-password')).obscure;
    for (final (i, name) in fields.indexed) {
      await tapSettings(t, 'toggle-library-$name-password-visibility');
      for (final (j, other) in fields.indexed) {
        expect(obscured(other), j > i);
      }
    }
    final pending = Completer<void>();
    api.saveBarrier = pending.future;
    api.nextSaveIssue = DraftSaveIssueView.currentCredentialRejected;
    await tapSettings(t, 'library-credentials-save');
    await t.ensureVisible(_confirmationAction('更新凭据'));
    await t.tap(_confirmationAction('更新凭据'));
    await t.pump();
    for (final name in fields) {
      expect(obscured(name), isTrue);
      expect(
        t
            .widget<KIconAction>(
              settingsKey('toggle-library-$name-password-visibility'),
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
            of: settingsKey(key),
            matching: find.byType(EditableText),
          ),
        )
        .focusNode;
    await t.tap(settingsKey('library-current-password'));
    await t.pumpAndSettle();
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
    await _updateCredentials(t);
    expect(api.submissions, [(CredentialKeyFileChangeView.keep, null, true)]);
    expect(settingsKey('library-new-password'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await mountLibrarySettings(
      t,
      api,
      size: const Size(390, 844),
      textScale: 1.3,
    );
    expect(find.text('上次更新的解锁凭据仍待核对。'), findsOneWidget);
    await tapSettings(t, 'library-settings-open-credentials-readback');
    expect(api.verifications, isEmpty);
    expect(settingsKey('settings-detail-credentials'), findsOneWidget);

    expect(settingsKey('library-current-password'), findsNothing);
    api.retryBusy = true;
    await tapSettings(t, 'library-credentials-save');
    expect(settingsKey('library-current-password'), findsNothing);
    await tapSettings(t, 'library-credentials-save');
    expect(api.verifications, [api.submission, api.submission]);
    expect(api.submissions, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('外部核对状态变化时表单清空草稿并恢复输入', (t) async {
    final host = await _openCredentials(t, api);
    await _fill(t);
    api.pendingCredentialsReadback = BigInt.from(453);
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(settingsKey('library-current-password'), findsNothing);
    expect(
      t.widget<KButton>(settingsKey('library-credentials-save')).onPressed,
      isNotNull,
    );
    api.pendingCredentialsReadback = null;
    await host.notifyChanged();
    await t.pumpAndSettle();
    for (final name in ['current', 'new', 'confirm']) {
      expect(_password(t, name).controller.text.isEmpty, isTrue);
    }
    api.validations.clear();
    api.nextValidationIssue = DraftSaveIssueView.emptyCredential;
    await tapSettings(t, 'library-credentials-save');
    expect(api.validations, hasLength(1));
    expect(api.validations.single.keyFile, CredentialKeyFileChangeView.keep);
    expect(api.validations.single.pickedReference, isNull);
    expect(api.validations.single.hasCurrent, isFalse);
    expect(api.validations.single.hasNew, isFalse);
    expect(find.byType(KConfirmation), findsNothing);
    expect(find.text('请输入新主密码'), findsOneWidget);
    expect(api.submissions, isEmpty);
    expect(api.verifications, isEmpty);
  });

  testWidgets('切换分类保留密码和密钥文件草稿', (t) async {
    final reference = BigInt.from(58);
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: reference,
        displayName: '合成选择.keyx',
      ),
    );
    await _openCredentials(t, api);
    await _fill(t);
    await _chooseKeyPolicy(t, '更换密钥文件');
    await tapSettings(t, 'library-credentials-key-file');
    await selectLibrarySection(t, 'general');
    expect(api.submissions, isEmpty);
    expect(api.released, isEmpty);
    await selectLibrarySection(t, 'credentials');
    await _updateCredentials(t);
    expect(api.submissions, [
      (CredentialKeyFileChangeView.replace, reference, true),
    ]);
    expect(api.released, isEmpty);
  });

  testWidgets('切换会话归还原会话的密钥文件并清除密码草稿', (t) async {
    final reference = BigInt.from(59);
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: reference,
        displayName: '合成选择.keyx',
      ),
    );
    final host = await _openCredentials(t, api);
    await _fill(t);
    await _chooseKeyPolicy(t, '更换密钥文件');
    await tapSettings(t, 'library-credentials-key-file');
    await tapSettings(t, 'library-credentials-save');
    expect(find.byType(KConfirmation), findsOneWidget);
    api.currentSession = 'another-synthetic-session';
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(api.released, [reference]);
    expect(api.releasedSessions, ['fixture-session']);
    expect(find.byType(KConfirmation), findsNothing);
    await selectLibrarySection(t, 'credentials');
    for (final name in ['current', 'new', 'confirm']) {
      expect(_password(t, name).controller.text.isEmpty, isTrue);
    }
    api.validations.clear();
    api.nextValidationIssue = DraftSaveIssueView.emptyCredential;
    await tapSettings(t, 'library-credentials-save');
    expect(api.validations, hasLength(1));
    expect(api.validations.single.keyFile, CredentialKeyFileChangeView.keep);
    expect(api.validations.single.pickedReference, isNull);
    expect(api.validations.single.hasCurrent, isFalse);
    expect(api.validations.single.hasNew, isFalse);
    expect(find.byType(KConfirmation), findsNothing);
    expect(find.text('请输入新主密码'), findsOneWidget);
    expect(api.submissions, isEmpty);
  });

  testWidgets('切换会话后原提交失败时归还原会话的密钥文件', (t) async {
    final reference = BigInt.from(60);
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: reference,
        displayName: '合成选择.keyx',
      ),
    );
    final barrier = Completer<void>();
    api.saveBarrier = barrier.future;
    api.nextSaveIssue = DraftSaveIssueView.currentCredentialRejected;
    final host = await _openCredentials(t, api);
    await _typePassword(t, 'current', 'synthetic-current');
    await _chooseKeyPolicy(t, '更换密钥文件');
    await tapSettings(t, 'library-credentials-key-file');
    await tapSettings(t, 'library-credentials-save');
    await t.tap(_confirmationAction('更新凭据'));
    await t.pump();
    expect(api.submissions, hasLength(1));
    api.currentSession = 'another-synthetic-session';
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(api.released, isEmpty);
    barrier.complete();
    await t.pumpAndSettle();
    expect(api.released, [reference]);
    expect(api.releasedSessions, ['fixture-session']);
    expect(t.takeException(), isNull);
  });

  testWidgets('只读密码库无法编辑或更新解锁凭据', (t) async {
    await _openCredentials(t, api, readOnly: true);
    for (final name in ['current', 'new', 'confirm']) {
      expect(_password(t, name).enabled, isFalse);
      expect(
        t
            .widget<KIconAction>(
              settingsKey('toggle-library-$name-password-visibility'),
            )
            .onPressed,
        isNull,
      );
    }
    final trigger = find.descendant(
      of: settingsKey('library-credentials-key-policy'),
      matching: find.byType(KSelectionTrigger),
    );
    expect(t.widget<KSelectionTrigger>(trigger).onPressed, isNull);
    expect(
      t.widget<KButton>(settingsKey('library-credentials-save')).onPressed,
      isNull,
    );
    expect(api.submissions, isEmpty);
    expect(api.generationRequests, isZero);
  });
}
