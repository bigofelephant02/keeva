import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart' show KButton;
import 'package:material_ui/material_ui.dart';

import '../test/support/structure_fixture.dart';
import '../test/support/workspace_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts, variants;

void main() {
  final api = _WriteFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });

  for (final (name, brightness, contrast, style) in variants.take(4)) {
    testWidgets('新建模板、分组和恢复 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.resetStructure();
        final editor = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'workspace-new-entry');
        await capture(t, editor, 'new-login-$surface-$name');
        var selected = '登录账号';
        for (final (label, file) in const [
          ('安全笔记', 'secure-note'),
          ('银行卡', 'bank-card'),
          ('身份信息', 'identity'),
          ('服务器 / SSH', 'server'),
        ]) {
          await t.tap(find.widgetWithText(KButton, selected));
          await t.pumpAndSettle();
          await t.tap(find.text(label));
          await t.pumpAndSettle();
          await capture(t, editor, 'new-$file-$surface-$name');
          selected = label;
        }
        await t.pumpWidget(const SizedBox.shrink());

        api.resetStructure();
        final group = await mountWorkspace(t, api, size: size, theme: theme);
        if (surface == 'phone') await tapWorkspace(t, 'workspace-drawer');
        await tapWorkspace(t, 'workspace-new-group');
        await t.enterText(workspaceKey('workspace-structure-name'), '合成分组');
        await t.pumpAndSettle();
        await capture(t, group, 'new-group-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());

        api.resetStructure();
        api.initialWorkspaceScope = const BrowseScopeView(
          kind: ScopeKindView.recycle,
        );
        api.browseReply = (_) => workspacePage(
          entries: api.committed.isEmpty ? [recycledWorkspaceEntry] : const [],
          inRecycle: true,
        );
        final restore = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-retired');
        await tapWorkspace(t, 'workspace-entry-restore');
        await tapWorkspace(t, 'workspace-structure-target-work');
        await tapWorkspace(t, 'workspace-structure-select');
        await capture(t, restore, 'restore-destination-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}

class _WriteFixture extends WorkspaceStructureFixture {
  @override
  DraftView crateApiWorkspaceDraftWorkspaceBeginDraft({
    required String session,
    String? entryId,
    String? groupId,
  }) => _withTemplate(
    super.crateApiWorkspaceDraftWorkspaceBeginDraft(
      session: session,
      entryId: entryId,
      groupId: groupId,
    ),
    DraftTemplateView.login,
  );

  @override
  DraftView crateApiWorkspaceDraftWorkspaceUpdateDraft({
    required String session,
    required String revision,
    required BigInt operation,
    required DraftChangeView change,
  }) {
    final draft = super.crateApiWorkspaceDraftWorkspaceUpdateDraft(
      session: session,
      revision: revision,
      operation: operation,
      change: change,
    );
    final template = change.template;
    return template == null ? draft : _withTemplate(draft, template);
  }

  DraftView _withTemplate(DraftView draft, DraftTemplateView template) {
    final fields = switch (template) {
      DraftTemplateView.login => const ['UserName', 'Password', 'URL'],
      DraftTemplateView.secureNote => const <String>[],
      DraftTemplateView.bankCard => const ['持卡人', '卡号', '有效期', '安全码'],
      DraftTemplateView.identity => const ['姓名', '证件号码', '出生日期'],
      DraftTemplateView.server => const [
        'UserName',
        'Password',
        '主机',
        '端口',
        '私钥',
      ],
    };
    const protected = {'Password', '卡号', '安全码', '证件号码', '私钥'};
    final glyph = switch (template) {
      DraftTemplateView.login => EntryGlyphKindView.key,
      DraftTemplateView.secureNote => EntryGlyphKindView.note,
      DraftTemplateView.bankCard => EntryGlyphKindView.card,
      DraftTemplateView.identity => EntryGlyphKindView.identity,
      DraftTemplateView.server => EntryGlyphKindView.terminal,
    };
    final builtFields = [
      for (final field in ['Title', ...fields, 'Notes'])
        DraftFieldView(
          name: field,
          role: fieldRoleForName(field),
          value: '',
          isProtected: protected.contains(field),
          isSecret: protected.contains(field),
          fixedName: true,
          templateFieldKind: _templateFieldKind(template, field),
        ),
    ];
    return current = DraftView(
      draftId: draft.draftId,
      revision: draft.revision,
      entryId: draft.entryId,
      groupId: draft.groupId,
      template: template,
      glyph: glyph,
      toneSlot: draft.toneSlot,
      fields: builtFields,
      orderedFields: [
        for (final f in builtFields)
          DraftOrderedFieldView(
            name: f.name,
            role: f.role,
            isRemoved: false,
            value: f.value,
            isProtected: f.isProtected,
            isSecret: f.isSecret,
            fixedName: f.fixedName,
            templateFieldKind: f.templateFieldKind,
          ),
      ],
      tags: const [],
      hasTotp: false,
      supportsTotp: template == DraftTemplateView.login,
      attachments: const [],
      dirty: draft.dirty,
      canUndo: draft.canUndo,
      canRedo: draft.canRedo,
      availableStandardFields: draft.availableStandardFields,
      removedFields: draft.removedFields,
      lastAddedField: draft.lastAddedField,
    );
  }

  TemplateFieldKindView? _templateFieldKind(
    DraftTemplateView template,
    String name,
  ) => switch ((template, name)) {
    (_, 'Title') => TemplateFieldKindView.title,
    (_, 'UserName') => TemplateFieldKindView.username,
    (_, 'Password') => TemplateFieldKindView.password,
    (_, 'URL') => TemplateFieldKindView.url,
    (_, 'Notes') => TemplateFieldKindView.notes,
    (DraftTemplateView.bankCard, '持卡人') => TemplateFieldKindView.cardholder,
    (DraftTemplateView.bankCard, '卡号') => TemplateFieldKindView.cardNumber,
    (DraftTemplateView.bankCard, '有效期') => TemplateFieldKindView.expiryDate,
    (DraftTemplateView.bankCard, '安全码') => TemplateFieldKindView.securityCode,
    (DraftTemplateView.identity, '姓名') => TemplateFieldKindView.fullName,
    (DraftTemplateView.identity, '证件号码') => TemplateFieldKindView.idNumber,
    (DraftTemplateView.identity, '出生日期') => TemplateFieldKindView.birthDate,
    (DraftTemplateView.server, '主机') => TemplateFieldKindView.host,
    (DraftTemplateView.server, '端口') => TemplateFieldKindView.port,
    (DraftTemplateView.server, '私钥') => TemplateFieldKindView.privateKey,
    _ => null,
  };
}
