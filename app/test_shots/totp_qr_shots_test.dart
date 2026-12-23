// V-02: review shots for the web TOTP bind dialog. Synthetic data only.
// Run with make shots. No pixel assertions. PNG files are not committed.
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/draft_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts, variants;

const _entries = [
  WebTotpBindEntryView(
    entryId: 'synthetic',
    groupId: 'work',
    title: 'Atlas 工作空间',
    username: 'lin@atlas.example',
    matchLevel: WebTotpMatchLevelView.host,
    requiresOverwriteConfirm: false,
    requiresCrossSiteConfirm: false,
  ),
  WebTotpBindEntryView(
    entryId: 'beacon',
    groupId: 'work',
    title: 'Beacon 邮箱',
    username: 'demo@beacon.example',
    matchLevel: WebTotpMatchLevelView.site,
    requiresOverwriteConfirm: true,
    requiresCrossSiteConfirm: false,
  ),
];

WebTotpBindView _bind(
  WebTotpBindPhaseView phase, {
  bool crossSite = false,
  bool? canSave,
  List<WebTotpBindEntryView> entries = _entries,
}) => WebTotpBindView(
  bindId: 'bind-shot',
  requestId: 'request-shot',
  session: 'fixture-session',
  pageUrl: 'https://accounts.beacon.example/security/2fa',
  topOrigin: 'https://accounts.beacon.example',
  frameOrigin: crossSite
      ? 'https://frame.other.example'
      : 'https://accounts.beacon.example',
  crossSiteIframe: crossSite,
  issuer: 'Beacon',
  account: 'demo@beacon.example',
  digits: 6,
  period: 30,
  currentCode: '482619',
  validUntilMs: PlatformInt64Util.from(
    DateTime.now().millisecondsSinceEpoch + 22000,
  ),
  prefillTitle: 'Beacon',
  prefillUsername: 'demo@beacon.example',
  prefillUrl: 'https://accounts.beacon.example',
  entries: entries,
  phase: phase,
  canSave: canSave ?? phase is WebTotpBindPhaseView_PendingConfirm,
);

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });
  setUp(api.resetDraft);

  final states = <String, WebTotpBindView>{
    'pending': _bind(const WebTotpBindPhaseView.pendingConfirm()),
    'cross-site': _bind(
      const WebTotpBindPhaseView.pendingConfirm(),
      crossSite: true,
    ),
    'no-match': _bind(
      const WebTotpBindPhaseView.pendingConfirm(),
      entries: const [],
    ),
    'saving': _bind(const WebTotpBindPhaseView.saving()),
    'uncertain': _bind(const WebTotpBindPhaseView.readbackUncertain()),
    'done-filled': _bind(
      const WebTotpBindPhaseView.completed(
        entryId: 'synthetic',
        groupId: 'work',
        filled: true,
      ),
    ),
    'done-not-filled': _bind(
      const WebTotpBindPhaseView.completed(
        entryId: 'synthetic',
        groupId: 'work',
        filled: false,
      ),
    ),
    'failed': _bind(
      const WebTotpBindPhaseView.failed(
        error: WebTotpBindErrorView.multipleQrCodes,
      ),
    ),
  };

  for (final (name, brightness, contrast, style) in variants) {
    testWidgets('网页绑定验证码各阶段 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        for (final MapEntry(key: state, value: view) in states.entries) {
          api.webTotpBind = view;
          final boundary = await mountWorkspace(
            t,
            api,
            size: size,
            theme: theme,
            settle: state != 'saving',
          );
          if (state == 'saving') {
            await t.pump(const Duration(milliseconds: 120));
          }
          await capture(
            t,
            boundary,
            '$state-$surface-$name',
            prefix: 'totp-bind-',
          );
          await t.pumpWidget(const SizedBox.shrink());
        }
      }
    });
  }

  // V-02: draft TOTP setup. Input state first, then the preview after a
  // clipboard read. Both come from the mock projection.
  for (final (name, brightness, contrast, style) in variants) {
    testWidgets('草稿验证码设置 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.webTotpBind = null;
        // The previous surface leaves its draft open. Reset it, or the
        // next mount starts inside the editor and finds no entry row.
        api.current = null;
        api.totpRequest = (_) => totpReply(
          TotpSetupStatusView.preview(
            preview: totpPreview(
              issuer: 'Beacon',
              account: 'demo@beacon.example',
              validUntilMs: DateTime.now().millisecondsSinceEpoch + 22000,
            ),
          ),
        );
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');
        await t.scrollUntilVisible(
          workspaceKey('workspace-draft-totp'),
          180,
          scrollable: find
              .descendant(
                of: workspaceKey('workspace-draft-editor'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await t.pumpAndSettle();
        await tapWorkspace(t, 'workspace-draft-totp');
        await capture(
          t,
          boundary,
          'input-$surface-$name',
          prefix: 'totp-draft-',
        );
        if (surface == 'desktop') {
          await tapWorkspace(t, 'workspace-totp-paste');
        } else {
          // The phone layout has no clipboard button. Use manual input.
          api.totpManualPreview = () => totpPreview(
            issuer: 'Beacon',
            account: 'demo@beacon.example',
            validUntilMs: DateTime.now().millisecondsSinceEpoch + 22000,
          );
          await tapWorkspace(t, 'workspace-totp-manual');
          await t.enterText(
            find.descendant(
              of: workspaceKey('workspace-draft-prompt-input'),
              matching: find.byType(EditableText),
            ),
            'synthetic-manual-input',
          );
          await t.pump();
          await tapWorkspace(t, 'workspace-totp-manual-preview');
        }
        await capture(
          t,
          boundary,
          'preview-$surface-$name',
          prefix: 'totp-draft-',
        );
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}
