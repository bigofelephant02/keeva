import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/access_feedback.dart';
import 'package:keeva/pages/draft_editor_controller.dart';
import 'package:keeva/pages/draft_save_feedback.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/pages/web_totp_bind_views.dart';
import 'package:keeva/pages/workspace_controller_operations.dart';
import 'package:keeva/pages/workspace_draft_fields.dart';
import 'package:keeva/pages/workspace_draft_layout.dart';
import 'package:keeva/pages/workspace_draft_panels.dart';
import 'package:keeva/pages/workspace_totp.dart';
import 'package:keeva/pages/workspace_totp_setup_views.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _CopyFeedbackMockApi extends Fake implements RustLibApi {
  Object? draftGroupsError;
  List<DraftGroupView> draftGroups = const [
    DraftGroupView(id: 'root', name: '', depth: 0, isRoot: true),
    DraftGroupView(id: 'work', name: '工作', depth: 1, isRoot: false),
  ];

  @override
  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) {
    if (draftGroupsError case final error?) throw error;
    return draftGroups;
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;
}

Widget _harness(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light),
  home: Scaffold(body: KAmbientCanvas.workspace(child: child)),
);

DraftView _draftWithTitle({bool hasTotp = true, bool supportsTotp = true}) =>
    DraftView(
      draftId: 'draft-copy-1',
      revision: 'rev-1',
      groupId: 'root',
      template: DraftTemplateView.login,
      glyph: EntryGlyphKindView.key,
      toneSlot: 0,
      fields: const [
        DraftFieldView(
          name: 'Title',
          role: FieldRoleView.title,
          value: 'Synthetic Entry',
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.title,
        ),
      ],
      orderedFields: const [
        DraftOrderedFieldView(
          name: 'Title',
          role: FieldRoleView.title,
          isRemoved: false,
          value: 'Synthetic Entry',
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.title,
        ),
      ],
      tags: const [],
      hasTotp: hasTotp,
      supportsTotp: supportsTotp,
      attachments: const [],
      dirty: false,
      canUndo: false,
      canRedo: false,
      availableStandardFields: const [],
      removedFields: const [],
    );

void main() {
  final api = _CopyFeedbackMockApi();
  RustLib.initMock(api: api);

  setUp(() {
    api.draftGroupsError = null;
    api.draftGroups = const [
      DraftGroupView(id: 'root', name: '', depth: 0, isRoot: true),
      DraftGroupView(id: 'work', name: '工作', depth: 1, isRoot: false),
    ];
  });

  group('Formal error classification mapping', () {
    test('workspaceOperationErrorText classifies DraftSaveIssueView, OpenErrorView, and Object fallback', () {
      expect(
        workspaceOperationErrorText(DraftSaveIssueView.writeFailed),
        draftSaveIssueText(DraftSaveIssueView.writeFailed),
      );
      expect(
        workspaceOperationErrorText(
          DraftSaveIssueView.writeFailed,
          suppressBlockedSave: true,
        ),
        draftSaveIssueText(DraftSaveIssueView.writeFailed),
      );
      for (final blocked in [
        DraftSaveIssueView.externalModification,
        DraftSaveIssueView.conflict,
        DraftSaveIssueView.outcomeUncertain,
      ]) {
        expect(
          workspaceOperationErrorText(blocked),
          draftSaveIssueText(blocked),
        );
        expect(
          workspaceOperationErrorText(blocked, suppressBlockedSave: true),
          isNull,
        );
      }
      for (final openError in [
        OpenErrorView.staleSession,
        OpenErrorView.permissionDenied,
        OpenErrorView.outcomeUncertain,
        OpenErrorView.io,
      ]) {
        expect(workspaceOperationErrorText(openError), errorText(openError));
      }
      expect(
        workspaceOperationErrorText(StateError('unexpected')),
        '操作失败，请稍后重试',
      );
      expect(workspaceOperationErrorText(const Object()), '操作失败，请稍后重试');
    });
  });

  group('Workspace copy and accessibility label cleanup', () {
    testWidgets(
      'TotpSetupPanel manual input uses 粘贴 Base32 密钥或 otpauth:// 链接 hint',
      (t) async {
        final countdown = TotpCountdownController(onExpired: () {});
        addTearDown(countdown.dispose);
        final input = TextEditingController();
        addTearDown(input.dispose);
        final inputFocus = FocusNode();
        final confirmFocus = FocusNode();
        addTearDown(() {
          inputFocus.dispose();
          confirmFocus.dispose();
        });

        await t.pumpWidget(
          _harness(
            TotpSetupPanel(
              hasTotp: false,
              desktop: true,
              busy: false,
              manual: true,
              canRead: true,
              preview: null,
              countdown: countdown,
              persistentError: null,
              lastSource: null,
              inputError: null,
              inputController: input,
              inputFocus: inputFocus,
              confirmFocus: confirmFocus,
              sources: const SizedBox.shrink(),
              onClose: () {},
              onPasteShortcut: () {},
              onReselect: () {},
              onConfirm: () {},
              onPreviewManual: () {},
              onManualInputChanged: () {},
              onCancelRead: () {},
            ),
          ),
        );

        final field = t.widget<KField>(
          find.ancestor(
            of: find.byKey(const Key('workspace-draft-prompt-input')),
            matching: find.byType(KField),
          ),
        );
        expect(field.hint, '粘贴 Base32 密钥或 otpauth:// 链接');
      },
    );

    testWidgets('DraftDetailsPanel and TotpRow use 验证码 and 移除验证码', (t) async {
      final tagFocus = FocusNode();
      final totpFocus = FocusNode();
      final attachmentFocus = FocusNode();
      addTearDown(() {
        tagFocus.dispose();
        totpFocus.dispose();
        attachmentFocus.dispose();
      });
      final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);

      await t.pumpWidget(
        _harness(
          Column(
            children: [
              DraftDetailsPanel(
                draft: _draftWithTitle(hasTotp: true, supportsTotp: true),
                compact: false,
                busy: false,
                addingAttachment: false,
                hasPendingAttachmentDecision: false,
                tagFocus: tagFocus,
                totpFocus: totpFocus,
                attachmentFocus: attachmentFocus,
                onPickTags: () {},
                onSetupTotp: () {},
                onRemoveTotp: () {},
                onPickAttachment: () {},
                onRemoveAttachment: (_) {},
              ),
              TotpRow(
                code: TotpCodeView(
                  digits: 6,
                  nextCode: '654321',
                  period: 30,
                  code: '123456',
                  validUntilMs: now.millisecondsSinceEpoch + 30000,
                ),
                clock: () => now,
                onCopy: () async => const [],
              ),
            ],
          ),
        ),
      );

      expect(find.text('验证码'), findsOneWidget);
      expect(find.text('验证码 · 30 秒刷新'), findsOneWidget);
      expect(find.text('一次性验证码'), findsNothing);
      final removeAction = t.widget<KIconAction>(
        find.byWidgetPredicate(
          (w) => w is KIconAction && w.glyph == Glyph.removeItem,
        ),
      );
      expect(removeAction.label, '移除验证码');
    });

    testWidgets(
      'DraftEditorController and DraftGroupPicker map empty root group to 密码库根目录',
      (t) async {
        final controller = DraftEditorController(
          session: 's-1',
          initialDraft: _draftWithTitle(),
        );
        addTearDown(controller.dispose);
        expect(controller.currentGroupName(), '密码库根目录');

        api.draftGroupsError = OpenErrorView.staleSession;
        final fallbackController = DraftEditorController(
          session: 's-1',
          initialDraft: _draftWithTitle(),
        );
        addTearDown(fallbackController.dispose);
        expect(fallbackController.currentGroupName(), '密码库根目录');

        api.draftGroupsError = null;
        await t.pumpWidget(
          _harness(
            DraftGroupPicker(
              session: 's-1',
              groupId: 'root',
              compact: false,
              onClose: () {},
              onSelect: (_, _) {},
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('draft-group-root')),
            matching: find.text('密码库根目录'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('WebTotpTargetDetails new entry title field uses 标题 label', (
      t,
    ) async {
      final title = TextEditingController();
      final username = TextEditingController();
      final url = TextEditingController(
        text: 'https://accounts.example.invalid',
      );
      addTearDown(() {
        title.dispose();
        username.dispose();
        url.dispose();
      });

      const view = WebTotpBindView(
        bindId: 'b-1',
        requestId: 'r-1',
        session: 's-1',
        pageUrl: 'https://accounts.example.invalid/login',
        topOrigin: 'https://accounts.example.invalid',
        frameOrigin: 'https://accounts.example.invalid',
        crossSiteIframe: false,
        account: 'demo@example.invalid',
        digits: 6,
        period: 30,
        prefillTitle: '',
        prefillUsername: '',
        prefillUrl: 'https://accounts.example.invalid',
        entries: [],
        phase: WebTotpBindPhaseView.pendingConfirm(),
        canSave: false,
      );

      await t.pumpWidget(
        _harness(
          WebTotpTargetDetails(
            view: view,
            entry: null,
            createNew: true,
            busy: false,
            overwrite: false,
            crossSite: false,
            titleController: title,
            usernameController: username,
            urlController: url,
            onFieldChanged: () {},
            onOverwriteChanged: (_) {},
            onCrossSiteChanged: (_) {},
          ),
        ),
      );

      final titleField = t.widget<KField>(
        find.ancestor(
          of: find.byKey(const Key('workspace-web-totp-title')),
          matching: find.byType(KField),
        ),
      );
      expect(titleField.label, '标题');
    });

    testWidgets(
      'WorkspaceDraftShell compact Glyph.back uses 返回 label while desktop cancel button keeps 取消',
      (t) async {
        final controller = DraftEditorController(
          session: 's-1',
          initialDraft: _draftWithTitle(),
        );
        addTearDown(controller.dispose);
        final focus = DraftEditorFocus();
        addTearDown(focus.dispose);
        final callbacks = DraftFieldCallbacks(
          onApply: (_) => true,
          onLocalInput: (_, _) {},
          nextEditGroup: () => BigInt.one,
          onToggleReveal: (_) {},
          onRemove: (_) {},
        );

        Widget buildShell({required bool compact, required bool single}) =>
            _harness(
              WorkspaceDraftShell(
                session: 's-1',
                controller: controller,
                focus: focus,
                compact: compact,
                single: single,
                saveBlock: null,
                prompt: null,
                fieldCallbacks: callbacks,
                onClosePrompt: () {},
                onCancel: () {},
                onSave: () {},
                onDiscard: () {},
                onReloadLatest: () {},
                onApply: (_) => true,
                onPickGroup: () {},
                onSelectTemplate: (_) {},
                onOpenCustomField: () {},
                onCloseCustomField: () {},
                onSubmitCustomField: (_, _) => null,
                onAddStandardField: (_) {},
                onRestoreField: (_) {},
                onPickTags: () {},
                onSetupTotp: () {},
                onPickAttachment: () {},
              ),
            );

        await t.pumpWidget(buildShell(compact: true, single: true));
        await t.pumpAndSettle();
        final backAction = t.widget<KIconAction>(
          find.byKey(const Key('workspace-draft-cancel')),
        );
        expect(backAction.glyph, Glyph.back);
        expect(backAction.label, '返回');

        await t.pumpWidget(buildShell(compact: false, single: false));
        await t.pumpAndSettle();
        final desktopCancel = t.widget<KButton>(
          find.byKey(const Key('workspace-draft-cancel')),
        );
        expect(desktopCancel.label, '取消');
      },
    );
  });
}
