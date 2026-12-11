import 'dart:async';

import 'package:flutter/services.dart' show EventChannel, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/draft_editor_controller.dart';
import 'package:keelune/pages/draft_save_feedback.dart';
import 'package:keelune/pages/shared/entry_visuals.dart';
import 'package:keelune/pages/shared/totp_preview_card.dart';
import 'package:keelune/pages/workspace_draft_editor.dart';
import 'package:keelune/pages/workspace_draft_fields.dart';
import 'package:keelune/pages/workspace_draft_layout.dart';
import 'package:keelune/pages/workspace_draft_panels.dart';
import 'package:keelune/pages/workspace_totp_setup.dart';
import 'package:keelune/pages/workspace_totp_setup_views.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _DraftMockApi extends Fake implements RustLibApi {
  DraftView? nextUpdate;
  Object? nextUpdateError;
  final List<({String revision, DraftChangeView change})> updateCalls = [];
  final List<DraftChangeView> changes = [];
  TotpPreviewView Function()? totpPreview;
  TotpPreviewView Function(BigInt candidate)? totpRefresh;
  int totpCancelCount = 0;
  ReplyView? nextAttachmentReply;
  ReplyView Function(OutcomeInput outcome)? onReportEffect;

  @override
  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) => const [
    DraftGroupView(id: 'root', name: '', depth: 0, isRoot: true),
    DraftGroupView(id: 'work', name: 'Work', depth: 1, isRoot: false),
  ];

  @override
  DraftView crateApiWorkspaceDraftWorkspaceUpdateDraft({
    required String session,
    required String revision,
    required BigInt operation,
    required DraftChangeView change,
  }) {
    updateCalls.add((revision: revision, change: change));
    changes.add(change);
    if (nextUpdateError case final err?) {
      nextUpdateError = null;
      throw err;
    }
    return nextUpdate!;
  }

  @override
  ReplyView crateApiWorkspaceDraftWorkspacePickDraftAttachment({
    required String session,
    required String revision,
    required BigInt operation,
  }) => nextAttachmentReply!;

  @override
  bool crateApiSessionClaimEffect({required BigInt token}) => true;

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async =>
      onReportEffect?.call(outcome) ??
      const ReplyView(changed: false, effects: [], events: []);

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspacePreviewDraftTotpManual({
    required String session,
    required String revision,
    required String input,
  }) => totpPreview!();

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspaceRefreshDraftTotpPreview({
    required String session,
    required String revision,
    required BigInt candidate,
  }) => totpRefresh!(candidate);

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceCancelDraftTotpSetup({
    required String session,
  }) {
    totpCancelCount++;
    return const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueRetryable({
    required DraftSaveIssueView issue,
  }) => switch (issue) {
    DraftSaveIssueView.writeFailed ||
    DraftSaveIssueView.readFailed ||
    DraftSaveIssueView.readbackUnavailable => true,
    _ => false,
  };

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;
}

Widget _harness(Widget child) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light),
  home: Scaffold(body: child),
);

DraftFieldCallbacks _noopCallbacks() => DraftFieldCallbacks(
  onApply: (_) => true,
  onLocalInput: (_, _) {},
  nextEditGroup: () => BigInt.one,
  onToggleReveal: (_) {},
  onRemove: (_) {},
);

DraftView _draftShell({
  String draftId = 'draft-1',
  DraftTemplateView? template = DraftTemplateView.login,
  bool hasTotp = false,
  bool supportsTotp = false,
  List<DraftFieldView> fields = const [],
  List<DraftOrderedFieldView> orderedFields = const [],
  List<DraftStandardFieldView> availableStandardFields = const [],
  String? lastAddedField,
}) => DraftView(
  draftId: draftId,
  revision: 'rev-1',
  groupId: 'root',
  template: template,
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  fields: fields,
  orderedFields: orderedFields,
  tags: const [],
  hasTotp: hasTotp,
  supportsTotp: supportsTotp,
  attachments: const [],
  dirty: false,
  canUndo: false,
  canRedo: false,
  availableStandardFields: availableStandardFields,
  removedFields: const [],
  lastAddedField: lastAddedField,
);

void main() {
  final api = _DraftMockApi();
  RustLib.initMock(api: api);

  setUp(() {
    api.nextUpdate = null;
    api.nextUpdateError = null;
    api.updateCalls.clear();
    api.changes.clear();
    api.totpPreview = null;
    api.totpRefresh = null;
    api.totpCancelCount = 0;
    api.nextAttachmentReply = null;
    api.onReportEffect = null;
  });

  group('Red->Green: DraftTextState scope reset and sensitive dispose', () {
    testWidgets(
      'resets _rejected and controller text when identity changes even with equal accepted',
      (t) async {
        final identity = ValueNotifier<Object>('field-a');
        addTearDown(identity.dispose);

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<Object>(
              valueListenable: identity,
              builder: (_, id, _) => DraftText(
                identity: id,
                accepted: 'shared-initial',
                label: 'Field',
                onInput: (_, _) => false,
                unaccepted: (_, _) {},
                nextEditGroup: () => BigInt.one,
              ),
            ),
          ),
        );

        await t.enterText(find.byType(EditableText), 'rejected-local-input');
        await t.pump();
        expect(
          t.widget<KInputSurface>(find.byType(KInputSurface)).error,
          isTrue,
        );

        identity.value = 'field-b';
        await t.pump();

        expect(
          t.widget<KInputSurface>(find.byType(KInputSurface)).error,
          isFalse,
        );
        expect(
          t.widget<EditableText>(find.byType(EditableText)).controller.text,
          'shared-initial',
        );
      },
    );

    testWidgets(
      'resets _rejected, _group, and text when draftId changes with equal accepted without sync unaccepted',
      (t) async {
        final draftId = ValueNotifier<String>('draft-a');
        addTearDown(draftId.dispose);
        var nextGroup = 0;
        final recordedGroups = <BigInt>[];
        var unacceptedCalls = 0;

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<String>(
              valueListenable: draftId,
              builder: (_, id, _) => DraftText(
                identity: 'same-focus',
                draftId: id,
                accepted: 'shared-title',
                label: 'Title',
                onInput: (_, group) {
                  recordedGroups.add(group);
                  return false;
                },
                unaccepted: (_, _) => unacceptedCalls++,
                nextEditGroup: () => BigInt.from(++nextGroup),
              ),
            ),
          ),
        );

        await t.enterText(find.byType(EditableText), 'bad-title');
        await t.pump();
        expect(
          t.widget<KInputSurface>(find.byType(KInputSurface)).error,
          isTrue,
        );
        expect(recordedGroups, [BigInt.one]);

        final callsBeforeSwitch = unacceptedCalls;
        draftId.value = 'draft-b';
        await t.pump();
        expect(unacceptedCalls, callsBeforeSwitch);
        expect(
          t.widget<KInputSurface>(find.byType(KInputSurface)).error,
          isFalse,
        );
        expect(
          t.widget<EditableText>(find.byType(EditableText)).controller.text,
          'shared-title',
        );

        await t.enterText(find.byType(EditableText), 'new-input');
        await t.pump();
        expect(recordedGroups, [BigInt.one, BigInt.two]);
      },
    );

    testWidgets(
      'clears sensitive TextEditingController before disposing DraftTextState',
      (t) async {
        await t.pumpWidget(
          _harness(
            DraftText(
              identity: 'pw',
              accepted: 'synthetic-secret-value',
              label: 'Password',
              sensitive: true,
              obscure: true,
              onInput: (_, _) => true,
              unaccepted: (_, _) {},
              nextEditGroup: () => BigInt.one,
            ),
          ),
        );

        final controller = t
            .widget<EditableText>(find.byType(EditableText))
            .controller;
        expect(controller.text, 'synthetic-secret-value');

        await t.pumpWidget(_harness(const SizedBox.shrink()));
        expect(controller.text, isEmpty);
      },
    );

    testWidgets(
      'clears TextEditingController on dispose if widget was ever sensitive',
      (t) async {
        final sensitive = ValueNotifier<bool>(true);
        addTearDown(sensitive.dispose);

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<bool>(
              valueListenable: sensitive,
              builder: (_, isSensitive, _) => DraftText(
                identity: 'pw-was-sensitive',
                accepted: 'synthetic-pin',
                label: 'PIN',
                sensitive: isSensitive,
                obscure: isSensitive,
                onInput: (_, _) => true,
                unaccepted: (_, _) {},
                nextEditGroup: () => BigInt.one,
              ),
            ),
          ),
        );

        final controller = t
            .widget<EditableText>(find.byType(EditableText))
            .controller;
        sensitive.value = false;
        await t.pump();
        await t.pumpWidget(_harness(const SizedBox.shrink()));
        expect(controller.text, isEmpty);
      },
    );
  });

  group(
    'Red->Green: Core FRB truth in DraftFieldRow and DraftDetailsPanel',
    () {
      testWidgets(
        'DraftFieldRow obeys field.isSecret instead of isProtected or password role',
        (t) async {
          final secretUnprotectedCustom = DraftOrderedFieldView(
            name: 'ApiToken',
            role: FieldRoleView.custom,
            isRemoved: false,
            value: 'tok-123',
            isProtected: false,
            isSecret: true,
            fixedName: true,
          );
          await t.pumpWidget(
            _harness(
              DraftFieldRow(
                field: secretUnprotectedCustom,
                identity: GlobalKey(),
                callbacks: _noopCallbacks(),
                revealed: false,
                readOnly: false,
              ),
            ),
          );
          expect(
            find.byKey(const Key('draft-reveal-ApiToken')),
            findsOneWidget,
          );
          final secretInput = t.widget<DraftText>(find.byType(DraftText));
          expect(secretInput.sensitive, isTrue);
          expect(secretInput.obscure, isTrue);
          expect(
            t
                .widget<KCompactSwitch>(
                  find.byKey(const Key('draft-protect-ApiToken')),
                )
                .value,
            isFalse,
          );

          final nonSecretPasswordRole = DraftOrderedFieldView(
            name: 'PublicHint',
            role: FieldRoleView.password,
            isRemoved: false,
            value: 'hint',
            isProtected: false,
            isSecret: false,
            fixedName: true,
          );
          await t.pumpWidget(
            _harness(
              DraftFieldRow(
                field: nonSecretPasswordRole,
                identity: GlobalKey(),
                callbacks: _noopCallbacks(),
                revealed: false,
                readOnly: false,
              ),
            ),
          );
          expect(
            find.byKey(const Key('draft-reveal-PublicHint')),
            findsNothing,
          );
          final publicInput = t.widget<DraftText>(find.byType(DraftText));
          expect(publicInput.sensitive, isFalse);
          expect(publicInput.obscure, isFalse);
        },
      );

      testWidgets(
        'DraftDetailsPanel obeys draft.supportsTotp instead of template heuristic',
        (t) async {
          await t.pumpWidget(
            _harness(
              DraftDetailsPanel(
                draft: _draftShell(
                  template: DraftTemplateView.login,
                  hasTotp: false,
                  supportsTotp: false,
                ),
                compact: false,
                busy: false,
                addingAttachment: false,
                hasPendingAttachmentDecision: false,
                tagFocus: FocusNode(),
                totpFocus: FocusNode(),
                attachmentFocus: FocusNode(),
                onPickTags: () {},
                onSetupTotp: () {},
                onRemoveTotp: () {},
                onPickAttachment: () {},
                onRemoveAttachment: (_) {},
              ),
            ),
          );
          expect(find.byKey(const Key('workspace-draft-totp')), findsNothing);

          await t.pumpWidget(
            _harness(
              DraftDetailsPanel(
                draft: _draftShell(
                  template: DraftTemplateView.bankCard,
                  hasTotp: false,
                  supportsTotp: true,
                ),
                compact: false,
                busy: false,
                addingAttachment: false,
                hasPendingAttachmentDecision: false,
                tagFocus: FocusNode(),
                totpFocus: FocusNode(),
                attachmentFocus: FocusNode(),
                onPickTags: () {},
                onSetupTotp: () {},
                onRemoveTotp: () {},
                onPickAttachment: () {},
                onRemoveAttachment: (_) {},
              ),
            ),
          );
          expect(find.byKey(const Key('workspace-draft-totp')), findsOneWidget);
        },
      );
    },
  );

  group('Structural migrations: templateFieldLabel & layout/pickers', () {
    testWidgets(
      'DraftFieldRow and DraftRemovedFieldRow consume templateFieldKind via templateFieldLabel',
      (t) async {
        const cardNumber = DraftOrderedFieldView(
          name: 'CardNumber',
          role: FieldRoleView.custom,
          isRemoved: false,
          value: '4111',
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.cardNumber,
        );
        const removedCvv = DraftOrderedFieldView(
          name: 'SecurityCode',
          role: FieldRoleView.custom,
          isRemoved: true,
          isProtected: true,
          isSecret: true,
          fixedName: true,
          removedIndex: 0,
          templateFieldKind: TemplateFieldKindView.securityCode,
        );
        await t.pumpWidget(
          _harness(
            Column(
              children: [
                DraftFieldRow(
                  field: cardNumber,
                  identity: GlobalKey(),
                  draftId: 'd-tpl',
                  callbacks: _noopCallbacks(),
                  revealed: false,
                  readOnly: false,
                ),
                DraftRemovedFieldRow(
                  field: removedCvv,
                  busy: false,
                  onRestore: () {},
                ),
              ],
            ),
          ),
        );
        expect(find.text('卡号'), findsOneWidget);
        expect(find.text('安全码'), findsOneWidget);
        expect(
          t.widget<DraftFieldRow>(find.byType(DraftFieldRow)).draftId,
          'd-tpl',
        );
        expect(t.widget<DraftText>(find.byType(DraftText)).draftId, 'd-tpl');
      },
    );

    testWidgets(
      'WorkspaceDraftIdentity uses title.isSecret, templateFieldLabel, and passes draftId',
      (t) async {
        final draft = _draftShell(
          draftId: 'd-secret-title',
          orderedFields: const [
            DraftOrderedFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              isRemoved: false,
              value: 'HiddenTitle',
              isProtected: true,
              isSecret: true,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.title,
            ),
          ],
        );
        final controller = DraftEditorController(
          session: 's-1',
          initialDraft: draft,
        );
        addTearDown(controller.dispose);
        final focus = DraftEditorFocus();
        addTearDown(focus.dispose);

        await t.pumpWidget(
          _harness(
            WorkspaceDraftIdentity(
              session: 's-1',
              controller: controller,
              focus: focus,
              templateLabels: const {DraftTemplateView.login: '登录账号'},
              onApply: (_) => true,
              onPickGroup: () {},
              onSelectTemplate: (_) {},
            ),
          ),
        );

        final badge = t.widget<EntryBadge>(find.byType(EntryBadge));
        expect(badge.visibleTitle, isNull);
        final titleInput = t.widget<DraftText>(
          find.byKey(const Key('workspace-draft-title')),
        );
        expect(titleInput.draftId, 'd-secret-title');
        expect(titleInput.sensitive, isTrue);
        expect(titleInput.obscure, isTrue);
        expect(titleInput.grow, isFalse);
        expect(titleInput.label, '标题');
      },
    );

    testWidgets(
      'WorkspaceDraftFieldsSection renders standard field menu labels from templateFieldLabel with expected keys',
      (t) async {
        final draft = _draftShell(
          availableStandardFields: const [
            DraftStandardFieldView.username,
            DraftStandardFieldView.password,
            DraftStandardFieldView.url,
            DraftStandardFieldView.notes,
          ],
        );
        final controller = DraftEditorController(
          session: 's-1',
          initialDraft: draft,
        );
        addTearDown(controller.dispose);
        final focus = DraftEditorFocus();
        addTearDown(focus.dispose);
        final addedFields = <DraftStandardFieldView>[];

        await t.pumpWidget(
          _harness(
            WorkspaceDraftFieldsSection(
              controller: controller,
              addFieldFocus: focus.addField,
              restoreFocus: focus.restore,
              generatorFocus: focus.generator,
              fieldCallbacks: _noopCallbacks(),
              onOpenCustomField: () {},
              onCloseCustomField: () {},
              onSubmitCustomField: (_, _) => null,
              onAddStandardField: addedFields.add,
              onRestoreField: (_) {},
            ),
          ),
        );

        await t.tap(find.byKey(const Key('workspace-draft-add-field')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('draft-add-UserName')), findsOneWidget);
        expect(find.byKey(const Key('draft-add-Password')), findsOneWidget);
        expect(find.byKey(const Key('draft-add-URL')), findsOneWidget);
        expect(find.byKey(const Key('draft-add-Notes')), findsOneWidget);
        expect(find.text('用户名'), findsOneWidget);
        expect(find.text('密码'), findsOneWidget);
        expect(find.text('网址'), findsOneWidget);
        expect(find.text('备注'), findsOneWidget);

        await t.tap(find.byKey(const Key('draft-add-Password')));
        await t.pumpAndSettle();
        expect(addedFields, [DraftStandardFieldView.password]);
      },
    );

    test('panels re-exports pickers and orderedDraftFieldLabel uses templateFieldLabel', () {
      expect(DraftTagPicker, isNotNull);
      expect(DraftGroupPicker, isNotNull);
      final draft = _draftShell(
        orderedFields: const [
          DraftOrderedFieldView(
            name: 'Host',
            role: FieldRoleView.custom,
            isRemoved: false,
            isProtected: false,
            isSecret: false,
            fixedName: true,
            templateFieldKind: TemplateFieldKindView.host,
          ),
        ],
      );
      expect(orderedDraftFieldLabel(draft, 'Host'), '主机');
      expect(orderedDraftFieldLabel(draft, 'Missing'), 'Missing');
      expect(
        draftAttachmentErrorText(
          const DraftAttachmentStatusView.readFailed(
            error: FileErrorView.tooLarge,
          ),
        ),
        '附件超出大小限制',
      );
    });
  });

  group('Structural migrations: DraftEditorController', () {
    test('titleField fallback preserves isSecret and templateFieldKind; submitCustomField & addStandardField read lastAddedField', () {
      final initial = _draftShell(
        fields: const [
          DraftFieldView(
            name: 'Title',
            role: FieldRoleView.title,
            value: 'Secret Title',
            isProtected: false,
            isSecret: true,
            fixedName: true,
            templateFieldKind: TemplateFieldKindView.title,
          ),
        ],
        orderedFields: const [
          DraftOrderedFieldView(
            name: 'PreExisting',
            role: FieldRoleView.custom,
            isRemoved: false,
            value: 'v',
            isProtected: false,
            isSecret: false,
            fixedName: false,
          ),
        ],
      );
      final controller = DraftEditorController(
        session: 's-ctrl',
        initialDraft: initial,
      );
      addTearDown(controller.dispose);

      final fallbackTitle = controller.titleField;
      expect(fallbackTitle, isNotNull);
      expect(fallbackTitle!.isSecret, isTrue);
      expect(fallbackTitle.templateFieldKind, TemplateFieldKindView.title);

      api.nextUpdate = _draftShell(
        orderedFields: initial.orderedFields,
        lastAddedField: 'PreExisting',
      );
      final addedNames = <String>[];
      expect(
        controller.submitCustomField(
          'IgnoredInputName',
          true,
          onAdded: addedNames.add,
        ),
        isNull,
      );
      expect(addedNames, ['PreExisting']);

      api.nextUpdate = _draftShell(
        orderedFields: initial.orderedFields,
        lastAddedField: 'Password',
      );
      expect(
        controller.addStandardField(
          DraftStandardFieldView.password,
          onAdded: addedNames.add,
        ),
        isTrue,
      );
      expect(addedNames, ['PreExisting', 'Password']);
    });
  });

  group('Structural migrations: TotpCountdownController & setup views', () {
    testWidgets(
      'TotpCountdownController uses injectable DateTime clock and drives TotpSetupPanel preview',
      (t) async {
        var nowMs = 1700000000000;
        var expiredCount = 0;
        final countdown = TotpCountdownController(
          now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
          onExpired: () => expiredCount++,
        );
        addTearDown(countdown.dispose);
        final input = TextEditingController();
        addTearDown(input.dispose);
        final inputFocus = FocusNode();
        addTearDown(inputFocus.dispose);
        final confirmFocus = FocusNode();
        addTearDown(confirmFocus.dispose);

        final preview = TotpPreviewView(
          candidate: BigInt.from(9),
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic Issuer',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '123456',
          validUntilMs: nowMs + 2500,
          replacesExisting: false,
        );
        countdown.restart(preview.validUntilMs.toInt());
        expect(countdown.remainingMs, 2500);
        expect(countdown.remainingSeconds, 3);

        await t.pumpWidget(
          _harness(
            TotpSetupPanel(
              hasTotp: false,
              desktop: true,
              busy: false,
              manual: false,
              canRead: true,
              preview: preview,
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

        expect(
          t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data,
          '123 456',
        );
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 3 秒',
        );

        nowMs += 500;
        await t.pump(const Duration(milliseconds: 500));
        expect(expiredCount, 0);
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 2 秒',
        );

        nowMs += 1000;
        await t.pump(const Duration(seconds: 1));
        expect(expiredCount, 0);
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 1 秒',
        );

        nowMs += 1000;
        await t.pump(const Duration(seconds: 1));
        expect(expiredCount, 1);
        expect(
          t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data,
          '—',
        );

        countdown.handleLifecycleState(AppLifecycleState.resumed);
        expect(expiredCount, 2);
      },
    );

    testWidgets(
      'workspace_totp_setup_views maps errors and renders persistent banners',
      (t) async {
        expect(
          totpSetupErrorText(
            TotpSetupErrorView.screenPermissionDenied,
            TotpSetupSourceView.cameraImage,
          ),
          '未获得相机权限，请在系统设置中开启。',
        );
        expect(
          totpSetupErrorText(
            TotpSetupErrorView.screenPermissionDenied,
            TotpSetupSourceView.screenCapture,
          ),
          '未获得屏幕录制权限，请在系统设置中开启。',
        );
        expect(
          isPersistentTotpSetupError(TotpSetupErrorView.screenPermissionDenied),
          isTrue,
        );
        expect(
          isPersistentTotpSetupError(TotpSetupErrorView.multipleQrCodes),
          isFalse,
        );

        await t.pumpWidget(
          _harness(
            const Column(
              children: [
                TotpSetupPersistentMessage(
                  error: TotpSetupErrorView.screenPermissionDenied,
                  source: TotpSetupSourceView.cameraImage,
                ),
                TotpSetupPersistentMessage(error: TotpSetupErrorView.readOnly),
              ],
            ),
          ),
        );
        expect(
          find.byKey(const Key('workspace-totp-permission')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('workspace-totp-guard')), findsOneWidget);
        expect(find.text('密码库只读，无法设置验证码。'), findsOneWidget);
      },
    );
  });

  group('Integrated Widget Verification: WorkspaceDraftEditor & TotpSetupDialog', () {
    void mockPlatformMessenger(WidgetTester t) {
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('keelune/platform'),
        (_) async => null,
      );
      messenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel('keelune/platform'),
          null,
        );
        messenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          null,
        );
      });
    }

    testWidgets(
      'WorkspaceDraftEditor recreates controller on draftId change, clears modal prompt, resets _rejected, and routes _fieldCallbacks to new controller',
      (t) async {
        mockPlatformMessenger(t);
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        DraftView makeDraft(String id, String revision, String title) =>
            DraftView(
              draftId: id,
              revision: revision,
              groupId: 'root',
              template: DraftTemplateView.login,
              glyph: EntryGlyphKindView.key,
              toneSlot: 0,
              fields: [
                DraftFieldView(
                  name: 'Title',
                  role: FieldRoleView.title,
                  value: title,
                  isProtected: false,
                  isSecret: false,
                  fixedName: true,
                  templateFieldKind: TemplateFieldKindView.title,
                ),
                const DraftFieldView(
                  name: 'UserName',
                  role: FieldRoleView.username,
                  value: 'user',
                  isProtected: false,
                  isSecret: false,
                  fixedName: true,
                  templateFieldKind: TemplateFieldKindView.username,
                ),
              ],
              orderedFields: [
                DraftOrderedFieldView(
                  name: 'Title',
                  role: FieldRoleView.title,
                  isRemoved: false,
                  value: title,
                  isProtected: false,
                  isSecret: false,
                  fixedName: true,
                  templateFieldKind: TemplateFieldKindView.title,
                ),
                const DraftOrderedFieldView(
                  name: 'UserName',
                  role: FieldRoleView.username,
                  isRemoved: false,
                  value: 'user',
                  isProtected: false,
                  isSecret: false,
                  fixedName: true,
                  templateFieldKind: TemplateFieldKindView.username,
                ),
              ],
              tags: const [],
              hasTotp: false,
              supportsTotp: true,
              attachments: const [],
              dirty: false,
              canUndo: false,
              canRedo: false,
              availableStandardFields: const [],
              removedFields: const [],
            );

        final currentDraft = ValueNotifier<DraftView>(
          makeDraft('draft-one', 'rev-draft-1', 'SharedTitle'),
        );
        addTearDown(currentDraft.dispose);
        final editorKey = GlobalKey<WorkspaceDraftEditorState>();

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<DraftView>(
              valueListenable: currentDraft,
              builder: (_, draft, _) => WorkspaceDraftEditor(
                key: editorKey,
                session: 's-1',
                host: host,
                draft: draft,
                tags: const [],
                compact: false,
                single: false,
                onClose: (_, {restoreFocus = true}) {},
                onOpenGenerator: (_) {},
                onSave: (_) async {},
                onReloadLatest: () {},
                onHistoryChanged: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Reject title input and open group modal prompt in draft-one.
        api.nextUpdateError = const DraftIssueView(
          kind: DraftIssueKindView.invalidField,
          fields: ['Title'],
        );
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('workspace-draft-title')),
            matching: find.byType(EditableText),
          ),
          'bad-title',
        );
        await t.pump();
        expect(editorKey.currentState!.hasUnsubmittedInput, isTrue);

        await t.tap(find.byKey(const Key('workspace-draft-group')));
        await t.pumpAndSettle();
        expect(editorKey.currentState!.hasModalPrompt, isTrue);

        // Switch draftId within the SAME session, keeping identical title text.
        currentDraft.value = makeDraft(
          'draft-two',
          'rev-draft-2',
          'SharedTitle',
        );
        await t.pumpAndSettle();

        expect(editorKey.currentState!.hasModalPrompt, isFalse);
        expect(editorKey.currentState!.hasUnsubmittedInput, isFalse);
        expect(
          t
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const Key('workspace-draft-title')),
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'SharedTitle',
        );

        // Field callback must invoke updateDraft with the NEW draft's revision (and mark unsubmitted on new controller).
        api.nextUpdateError = const DraftIssueView(
          kind: DraftIssueKindView.invalidField,
          fields: ['UserName'],
        );
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('draft-field-UserName')),
            matching: find.byType(EditableText),
          ),
          'rejected-in-draft-two',
        );
        await t.pump();
        expect(api.updateCalls.last.revision, 'rev-draft-2');
        expect(editorKey.currentState!.hasUnsubmittedInput, isTrue);
      },
    );

    testWidgets(
      'TotpSetupDialog injects DateTime clock into TotpCountdownController and disposes cleanly with visible toast',
      (t) async {
        mockPlatformMessenger(t);
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        var nowMs = 1700000000000;
        api.totpPreview = () => TotpPreviewView(
          candidate: BigInt.from(7),
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '112233',
          validUntilMs: nowMs + 2500,
          replacesExisting: false,
        );
        api.totpRefresh = (candidate) => TotpPreviewView(
          candidate: candidate,
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '445566',
          validUntilMs: nowMs + 30000,
          replacesExisting: false,
        );

        await t.pumpWidget(
          _harness(
            TotpSetupDialog(
              session: 's-1',
              revision: 'rev-1',
              host: host,
              hasTotp: false,
              nextOperation: () => BigInt.one,
              onApplied: (_) {},
              onClose: () {},
              now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('workspace-totp-manual')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('workspace-draft-prompt-input')),
          'JBSWY3DPEHPK3PXP',
        );
        await t.pump();
        await t.tap(find.byKey(const Key('workspace-totp-manual-preview')));
        await t.pump();

        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 3 秒',
        );

        // Advance injected clock to trigger expiry refresh.
        nowMs += 2500;
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(seconds: 2));
        expect(
          t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data,
          '445 566',
        );

        // Reset count after manual-mode cancel, then unmount directly (dispose without _close).
        api.totpCancelCount = 0;
        await t.pumpWidget(_harness(const SizedBox.shrink()));
        await t.pumpAndSettle();
        expect(api.totpCancelCount, 1);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'QA-1: _setTotp preserves TotpSetupDialog state across parent rebuilds',
      (t) async {
        mockPlatformMessenger(t);
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final tags = ValueNotifier<List<String>>(const ['a']);
        addTearDown(tags.dispose);
        final draft = _draftShell(
          draftId: 'draft-totp-key',
          supportsTotp: true,
          fields: const [
            DraftFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              value: 'Entry',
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
              value: 'Entry',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.title,
            ),
          ],
        );

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<List<String>>(
              valueListenable: tags,
              builder: (_, currentTags, _) => WorkspaceDraftEditor(
                session: 's-1',
                host: host,
                draft: draft,
                tags: currentTags,
                compact: false,
                single: false,
                onClose: (_, {restoreFocus = true}) {},
                onOpenGenerator: (_) {},
                onSave: (_) async {},
                onReloadLatest: () {},
                onHistoryChanged: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('workspace-draft-totp')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('workspace-totp-manual')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('workspace-draft-prompt-input')),
          'seed-must-survive-rebuild',
        );
        await t.pump();

        api.totpCancelCount = 0;
        tags.value = const ['a', 'b'];
        await t.pumpAndSettle();

        expect(api.totpCancelCount, 0);
        expect(
          find.byKey(const Key('workspace-draft-prompt-input')),
          findsOneWidget,
        );
        expect(
          t
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const Key('workspace-draft-prompt-input')),
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'seed-must-survive-rebuild',
        );
      },
    );

    testWidgets(
      'QA-2: stale attachment, save failure, and post-frame focus from old controller do not mutate or steal focus after draftId switch',
      (t) async {
        final pickCompleter = Completer<Map<String, Object?>?>();
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('keelune/platform'),
          (call) {
            if (call.method == 'pickOpenFile') return pickCompleter.future;
            return Future<Object?>.value(null);
          },
        );
        messenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(
            const MethodChannel('keelune/platform'),
            null,
          );
          messenger.setMockStreamHandler(
            const EventChannel('keelune/platform/events'),
            null,
          );
        });

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        DraftView makeDraft(
          String id,
          String revision, {
          bool dirty = false,
          List<DraftAttachmentView> attachments = const [],
        }) => DraftView(
          draftId: id,
          revision: revision,
          groupId: 'root',
          template: DraftTemplateView.login,
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          fields: const [
            DraftFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              value: 'Entry',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.title,
            ),
            DraftFieldView(
              name: 'UserName',
              role: FieldRoleView.username,
              value: 'user',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.username,
            ),
          ],
          orderedFields: const [
            DraftOrderedFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              isRemoved: false,
              value: 'Entry',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.title,
            ),
            DraftOrderedFieldView(
              name: 'UserName',
              role: FieldRoleView.username,
              isRemoved: false,
              value: 'user',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.username,
            ),
          ],
          tags: const [],
          hasTotp: false,
          supportsTotp: true,
          attachments: attachments,
          dirty: dirty,
          canUndo: false,
          canRedo: false,
          availableStandardFields: const [],
          removedFields: const [],
        );

        final currentDraft = ValueNotifier<DraftView>(
          makeDraft('draft-old', 'rev-old', dirty: true),
        );
        addTearDown(currentDraft.dispose);
        final editorKey = GlobalKey<WorkspaceDraftEditorState>();
        Completer<void>? saveGate;

        await t.pumpWidget(
          _harness(
            ValueListenableBuilder<DraftView>(
              valueListenable: currentDraft,
              builder: (_, draft, _) => WorkspaceDraftEditor(
                key: editorKey,
                session: 's-1',
                host: host,
                draft: draft,
                tags: const [],
                compact: false,
                single: false,
                onClose: (_, {restoreFocus = true}) {},
                onOpenGenerator: (_) {},
                onSave: (_) => saveGate!.future,
                onReloadLatest: () {},
                onHistoryChanged: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        // 1) Start attachment pick in draft-old, switch to draft-new, then fail old pick.
        api.nextAttachmentReply = ReplyView(
          changed: false,
          effects: [
            EffectView.pickOpenFile(token: BigInt.one, extensions: const []),
          ],
          events: const [],
        );
        api.onReportEffect = (_) => const ReplyView(
          changed: false,
          effects: [],
          events: [
            EventView.attachmentPicker(
              status: DraftAttachmentStatusView.readFailed(
                error: FileErrorView.permissionDenied,
              ),
            ),
          ],
        );
        await t.ensureVisible(
          find.byKey(const Key('workspace-draft-add-attachment')),
        );
        await t.tap(find.byKey(const Key('workspace-draft-add-attachment')));
        await t.pump();
        expect(editorKey.currentState!.isBusy, isTrue);

        // Switch to draft-new while pick is in flight.
        currentDraft.value = makeDraft('draft-new', 'rev-new', dirty: true);
        await t.pumpAndSettle();
        expect(editorKey.currentState!.isBusy, isFalse);

        // Complete old pick: must NOT show error toast or alter draft-new.
        pickCompleter.complete({
          'reference': 'old-ref',
          'displayName': 'a.bin',
        });
        await t.pumpAndSettle();
        expect(find.text('没有读取附件的权限'), findsNothing);

        // 2) Start save in draft-new-A, switch to draft-new-B, then fail old save with titleRequired.
        saveGate = Completer<void>();
        await t.tap(find.byKey(const Key('workspace-draft-save')));
        await t.pump();
        expect(editorKey.currentState!.isBusy, isTrue);

        currentDraft.value = makeDraft('draft-final', 'rev-final', dirty: true);
        await t.pumpAndSettle();
        expect(editorKey.currentState!.isBusy, isFalse);

        saveGate.completeError(DraftSaveIssueView.titleRequired);
        await t.pumpAndSettle();
        expect(find.text('请输入条目标题'), findsNothing);
        expect(
          t
              .widget<KInputSurface>(
                find.descendant(
                  of: find.byKey(const Key('workspace-draft-title')),
                  matching: find.byType(KInputSurface),
                ),
              )
              .error,
          isFalse,
        );

        // 3) Schedule post-frame focus via opening & closing custom field in draft-final,
        // then switch draftId before post-frame runs and confirm focus stays on new draft title.
        await t.tap(find.byKey(const Key('workspace-draft-add-field')));
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byKey(const Key('workspace-draft-custom-field')),
            matching: find.text('取消'),
          ),
        );
        currentDraft.value = makeDraft(
          'draft-postframe',
          'rev-pf',
          dirty: false,
        );
        await t.pump();
        final titleFocus = t
            .widget<EditableText>(
              find.descendant(
                of: find.byKey(const Key('workspace-draft-title')),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode;
        titleFocus.requestFocus();
        await t.pumpAndSettle();
        expect(titleFocus.hasFocus, isTrue);
      },
    );

    testWidgets(
      'QA-3: TotpSetupDialog always unpauses countdown on AppLifecycleState.resumed even when _preview is null',
      (t) async {
        mockPlatformMessenger(t);
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        var nowMs = 1700000000000;
        api.totpPreview = () => TotpPreviewView(
          candidate: BigInt.from(11),
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '123456',
          validUntilMs: nowMs + 2500,
          replacesExisting: false,
        );
        api.totpRefresh = (candidate) => TotpPreviewView(
          candidate: candidate,
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '654321',
          validUntilMs: nowMs + 30000,
          replacesExisting: false,
        );

        await t.pumpWidget(
          _harness(
            TotpSetupDialog(
              session: 's-1',
              revision: 'rev-1',
              host: host,
              hasTotp: false,
              nextOperation: () => BigInt.one,
              onApplied: (_) {},
              onClose: () {},
              now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('workspace-totp-manual')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('workspace-draft-prompt-input')),
          'JBSWY3DPEHPK3PXP',
        );
        await t.pump();
        await t.tap(find.byKey(const Key('workspace-totp-manual-preview')));
        await t.pump();

        // Pause while preview is active, clear preview (_preview == null), then resume.
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await t.pump();
        await t.tap(find.byKey(const Key('workspace-totp-reselect')));
        await t.pumpAndSettle();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();

        // Next preview must tick normally (not stuck paused).
        await t.tap(find.byKey(const Key('workspace-totp-manual')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('workspace-draft-prompt-input')),
          'JBSWY3DPEHPK3PXP',
        );
        await t.pump();
        await t.tap(find.byKey(const Key('workspace-totp-manual-preview')));
        await t.pump();
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 3 秒',
        );
        nowMs += 1000;
        await t.pump(const Duration(seconds: 1));
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '剩 2 秒',
        );
      },
    );

    testWidgets(
      'WorkspaceDraftEditor save failure renders KStatusToast with error tone',
      (t) async {
        mockPlatformMessenger(t);
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final draft = DraftView(
          draftId: 'draft-save-toast',
          revision: 'rev-1',
          groupId: 'root',
          template: DraftTemplateView.login,
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          fields: const [
            DraftFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              value: 'Entry',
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
              value: 'Entry',
              isProtected: false,
              isSecret: false,
              fixedName: true,
              templateFieldKind: TemplateFieldKindView.title,
            ),
          ],
          tags: const [],
          hasTotp: false,
          supportsTotp: false,
          attachments: const [],
          dirty: true,
          canUndo: false,
          canRedo: false,
          availableStandardFields: const [],
          removedFields: const [],
        );

        await t.pumpWidget(
          _harness(
            WorkspaceDraftEditor(
              session: 's-1',
              host: host,
              draft: draft,
              tags: const [],
              compact: false,
              single: false,
              onClose: (_, {restoreFocus = true}) {},
              onOpenGenerator: (_) {},
              onSave: (_) async => throw DraftSaveIssueView.writeFailed,
              onReloadLatest: () {},
              onHistoryChanged: () {},
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('workspace-draft-save')));
        await t.pump();

        expect(
          find.text(draftSaveIssueText(DraftSaveIssueView.writeFailed)),
          findsOneWidget,
        );
        final colors = KUi.of(t.element(find.byType(WorkspaceDraftEditor)))
            .colors;
        final badge = find.byKey(const Key('k-toast-icon'));
        final decoration =
            t.widget<Container>(badge).decoration! as BoxDecoration;
        expect(decoration.color, colors.errorContainer);
        final icon = t.widget<GlyphIcon>(
          find.descendant(of: badge, matching: find.byType(GlyphIcon)),
        );
        expect((icon.glyph, icon.color), (Glyph.info, colors.error));

        await t.pump(KDurations.toast);
        await t.pumpAndSettle();
      },
    );
  });
}
