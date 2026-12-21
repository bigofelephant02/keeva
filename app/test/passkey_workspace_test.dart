import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/passkey_flow_views.dart';
import 'package:keeva/pages/workspace_draft_panels.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

DraftView _draftWithPasskey(PasskeySummaryView? passkey) => DraftView(
  draftId: 'd-passkey',
  revision: 'rev-1',
  entryId: 's/e-1',
  groupId: 'g-1',
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  fields: const [],
  orderedFields: const [],
  tags: const [],
  hasTotp: false,
  supportsTotp: true,
  passkey: passkey,
  attachments: const [],
  dirty: false,
  canUndo: false,
  canRedo: false,
  availableStandardFields: const [],
  removedFields: const [],
);

void main() {
  testWidgets(
    'WorkspacePasskeyCard shows rpId, username, distinct display name, and omits private key',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          _wrap(
            const WorkspacePasskeyCard(
              passkey: PasskeySummaryView(
                rpId: 'login.example.invalid',
                username: 'alice@example.invalid',
                userDisplayName: 'Alice Example',
                credentialId: 'cred-id-only',
              ),
            ),
          ),
        );
        expect(
          find.byKey(const Key('workspace-reader-passkey-card')),
          findsOneWidget,
        );
        expect(find.text('通行密钥'), findsOneWidget);
        expect(find.text('login.example.invalid'), findsOneWidget);
        expect(find.text('alice@example.invalid'), findsOneWidget);
        expect(find.text('Alice Example'), findsOneWidget);
        expect(find.textContaining('BEGIN PRIVATE KEY'), findsNothing);

        await tester.pumpWidget(
          _wrap(
            const WorkspacePasskeyCard(
              passkey: PasskeySummaryView(
                rpId: 'same.example.invalid',
                username: 'bob@example.invalid',
                userDisplayName: 'bob@example.invalid',
                credentialId: 'cred-2',
              ),
            ),
          ),
        );
        expect(find.text('bob@example.invalid'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'DraftDetailsPanel renders passkey row and remove action invokes callback',
    (tester) async {
      final tagFocus = FocusNode();
      final totpFocus = FocusNode();
      final attachmentFocus = FocusNode();
      addTearDown(tagFocus.dispose);
      addTearDown(totpFocus.dispose);
      addTearDown(attachmentFocus.dispose);

      var removeTapped = 0;
      await tester.pumpWidget(
        _wrap(
          DraftDetailsPanel(
            draft: _draftWithPasskey(
              const PasskeySummaryView(
                rpId: 'example.invalid',
                username: 'alice@example.invalid',
                credentialId: 'cred-1',
              ),
            ),
            compact: true,
            busy: false,
            addingAttachment: false,
            hasPendingAttachmentDecision: false,
            tagFocus: tagFocus,
            totpFocus: totpFocus,
            attachmentFocus: attachmentFocus,
            onPickTags: () {},
            onSetupTotp: () {},
            onRemoveTotp: () {},
            onRemovePasskey: () => removeTapped++,
            onPickAttachment: () {},
            onRemoveAttachment: (_) {},
          ),
        ),
      );
      expect(find.text('通行密钥'), findsOneWidget);
      expect(
        find.text('example.invalid · alice@example.invalid'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('workspace-draft-remove-passkey')));
      await tester.pump();
      expect(removeTapped, 1);
    },
  );

  testWidgets('buildRemovePasskeyDialog confirms removal with rpId context', (
    tester,
  ) async {
    var cancelled = 0;
    var removed = 0;
    await tester.pumpWidget(
      _wrap(
        buildRemovePasskeyDialog(
          rpId: 'example.invalid',
          onCancel: () => cancelled++,
          onRemove: () => removed++,
        ),
      ),
    );
    expect(
      find.byKey(const Key('workspace-draft-remove-passkey-dialog')),
      findsOneWidget,
    );
    expect(find.textContaining('example.invalid'), findsOneWidget);
    await tester.tap(find.text('移除'));
    await tester.pump();
    expect(removed, 1);
    expect(cancelled, 0);
  });
}
