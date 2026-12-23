import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/draft_save_feedback.dart';
import 'package:keeva/pages/workspace_history_detail.dart';
import 'package:keeva/pages/workspace_list_rows.dart';
import 'package:keeva/pages/workspace_reader.dart';
import 'package:keeva/pages/workspace_reader_fields.dart';
import 'package:keeva/pages/workspace_reader_media.dart';
import 'package:keeva/pages/workspace_text_layout.dart';
import 'package:keeva/pages/workspace_totp.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _harness(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light),
  home: KFocusVisibility(
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  group('ReaderFieldList lifecycle, clock & notes cache', () {
    testWidgets(
      'hides revealed secrets on paused/hidden and guards/clears when hideRevealed is true',
      _testFieldListLifecycleAndGuard,
    );
    testWidgets(
      'notes expand/collapse hits cached overflow measurement with zero extra TextPainters',
      _testNotesExpandCollapseCache,
    );
    testWidgets(
      'ReaderFieldList clears revealed secrets when identity or fields change',
      _testFieldListIdentityClearsReveal,
    );
    testWidgets(
      'WorkspaceReader clears old entry reveal when switching to entry with identical field keys',
      _testWorkspaceReaderEntrySwitchClearsReveal,
    );
    testWidgets(
      'WorkspaceHistoryDetail clears old version reveal when switching version',
      _testHistoryDetailVersionSwitchClearsReveal,
    );
  });

  group('WorkspaceEntrySummaryLine & TotpRow widgets', () {
    testWidgets(
      'WorkspaceEntrySummaryLine middle-truncates email and caches across rebuilds',
      _testSummaryLineEmailCache,
    );
    testWidgets(
      'TotpRow supports clock injection and lifecycle pause/resume',
      _testTotpRowClockAndLifecycle,
    );
  });

  group('WorkspaceHistoryPanel delete feedback', () {
    testWidgets(
      'history delete failure renders KStatusToast with error tone',
      _testHistoryDeleteErrorToastTone,
    );
  });
}

Future<void> _testFieldListLifecycleAndGuard(WidgetTester t) async {
  addTearDown(
    () => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  var now = DateTime.fromMillisecondsSinceEpoch(1000000);
  var revealCalls = 0;
  const fields = [
    FieldViewDto(
      key: 'Password',
      role: FieldRoleView.password,
      protected: true,
    ),
  ];

  Widget buildFieldList({required bool hideRevealed}) => _harness(
    ReaderFieldList(
      fields: fields,
      hideRevealed: hideRevealed,
      clock: () => now,
      onReveal: (_) {
        revealCalls++;
        return RevealedFieldView(
          value: 's3cr3t-value',
          deadlineMs: now.millisecondsSinceEpoch + 5000,
        );
      },
      onCopy: (_) async => const [],
    ),
  );

  await t.pumpWidget(buildFieldList(hideRevealed: false));
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('s3cr3t-value'), findsOneWidget);
  expect(revealCalls, 1);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  await t.pump();
  expect(find.text('s3cr3t-value'), findsNothing);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.pump();
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('s3cr3t-value'), findsOneWidget);
  expect(revealCalls, 2);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  await t.pump();
  expect(find.text('s3cr3t-value'), findsNothing);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.pump();
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('s3cr3t-value'), findsOneWidget);

  await t.pumpWidget(buildFieldList(hideRevealed: true));
  await t.pump();
  expect(find.text('s3cr3t-value'), findsNothing);

  final callsBefore = revealCalls;
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(revealCalls, callsBefore);
  expect(find.text('s3cr3t-value'), findsNothing);
}

Future<void> _testNotesExpandCollapseCache(WidgetTester t) async {
  final sessionCache = WorkspaceTextLayoutCache();
  const longNotes =
      'Line one of notes that is deliberately long enough to wrap across multiple lines inside the reader field container and trigger truncation.';

  await t.pumpWidget(
    _harness(
      WorkspaceTextLayoutScope(
        cache: sessionCache,
        child: SizedBox(
          width: 320,
          child: ReaderFieldList(
            fields: const [
              FieldViewDto(
                key: 'Notes',
                role: FieldRoleView.notes,
                protected: false,
                value: longNotes,
              ),
            ],
            onReveal: (_) => const RevealedFieldView(value: '', deadlineMs: 0),
            onCopy: (_) async => const [],
          ),
        ),
      ),
    ),
  );

  expect(find.text('展开备注'), findsOneWidget);
  final afterInitial = sessionCache.computations;
  expect(afterInitial, 1);

  await t.tap(find.text('展开备注'));
  await t.pump();
  expect(find.text('收起备注'), findsOneWidget);
  expect(sessionCache.computations, afterInitial);

  await t.tap(find.text('收起备注'));
  await t.pump();
  expect(find.text('展开备注'), findsOneWidget);
  expect(sessionCache.computations, afterInitial);

  sessionCache.clear();
  await t.pumpWidget(const SizedBox.shrink());
  expect(sessionCache.length, 0);
}

Future<void> _testSummaryLineEmailCache(WidgetTester t) async {
  final sessionCache = WorkspaceTextLayoutCache();

  Widget buildLine({required bool selected}) => _harness(
    WorkspaceTextLayoutScope(
      cache: sessionCache,
      child: SizedBox(
        width: 220,
        child: WorkspaceEntrySummaryLine(
          username: 'atlas.operations.service@atlas.example',
          group: '',
          selected: selected,
        ),
      ),
    ),
  );

  await t.pumpWidget(buildLine(selected: false));
  expect(sessionCache.computations, 1);

  await t.pumpWidget(buildLine(selected: false));
  expect(sessionCache.computations, 1);
  expect(sessionCache.hits, greaterThanOrEqualTo(1));
}

Future<void> _testTotpRowClockAndLifecycle(WidgetTester t) async {
  var now = DateTime.fromMillisecondsSinceEpoch(1000000);
  var refreshes = 0;

  await t.pumpWidget(
    _harness(
      TotpRow(
        code: TotpCodeView(
          digits: 6,
          nextCode: '654321',
          period: 30,
          code: '654321',
          validUntilMs: now.millisecondsSinceEpoch + 2500,
        ),
        clock: () => now,
        onCopy: () async => const [],
        onRefresh: () => refreshes++,
      ),
    ),
  );

  expect(find.text('654 321'), findsOneWidget);
  final ring = t.widget<KTotpRing>(find.byType(KTotpRing));
  expect(ring.remainingSeconds, 3);
  expect(ring.period, 30);
  expect(ring.urgent, isTrue);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  now = now.add(const Duration(seconds: 3));
  await t.pump(const Duration(seconds: 3));
  expect(refreshes, 0);

  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.pump();
  expect(refreshes, 1);
  expect(find.text('—'), findsOneWidget);
}

Future<void> _testFieldListIdentityClearsReveal(WidgetTester t) async {
  const fields = [
    FieldViewDto(
      key: 'Password',
      role: FieldRoleView.password,
      protected: true,
    ),
  ];
  Widget buildList(String entryId) => _harness(
    ReaderFieldList(
      identity: ('s1', entryId),
      fields: fields,
      onReveal: (_) => RevealedFieldView(
        value: 'secret-$entryId',
        deadlineMs: DateTime.now().millisecondsSinceEpoch + 30000,
      ),
      onCopy: (_) async => const [],
    ),
  );

  await t.pumpWidget(buildList('e1'));
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('secret-e1'), findsOneWidget);

  await t.pumpWidget(buildList('e2'));
  await t.pump();
  expect(find.text('secret-e1'), findsNothing);
  expect(find.byKey(const Key('password-mask')), findsOneWidget);
}

Future<void> _testWorkspaceReaderEntrySwitchClearsReveal(WidgetTester t) async {
  final api = _ReaderRevealMockApi();
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  t.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keeva/ui/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      null,
    ),
  );
  final host = EffectHost(const PlatformChannel(), observeSystemEvents: false);
  addTearDown(host.dispose);

  BrowseEntryView makeEntry(String id) => BrowseEntryView(
    id: id,
    title: 'Entry $id',
    groupId: 'g1',
    groupName: 'Group',
    favorite: false,
    safeNote: false,
    recycled: false,
    titleSection: 'E',
    glyph: EntryGlyphKindView.key,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  );

  await t.pumpWidget(
    _harness(
      WorkspaceReader(
        session: 's1',
        entry: makeEntry('e1'),
        host: host,
        favorite: false,
        hideRevealed: false,
        onFavorite: () {},
        onMedia: (_) {},
      ),
    ),
  );
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('secret-e1'), findsOneWidget);

  await t.pumpWidget(
    _harness(
      WorkspaceReader(
        session: 's1',
        entry: makeEntry('e2'),
        host: host,
        favorite: false,
        hideRevealed: false,
        onFavorite: () {},
        onMedia: (_) {},
      ),
    ),
  );
  await t.pump();
  expect(find.text('secret-e1'), findsNothing);
  expect(find.byKey(const Key('password-mask')), findsOneWidget);
}

Future<void> _testHistoryDetailVersionSwitchClearsReveal(WidgetTester t) async {
  final api = _ReaderRevealMockApi();
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  t.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keeva/ui/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      null,
    ),
  );
  final host = EffectHost(const PlatformChannel(), observeSystemEvents: false);
  addTearDown(host.dispose);

  WorkspaceHistoryVersionView makeVersion(String id) =>
      WorkspaceHistoryVersionView(
        id: id,
        modifiedAt: 1700000000,
        attachmentCount: BigInt.zero,
      );

  await t.pumpWidget(
    _harness(
      WorkspaceHistoryDetail(
        session: 's1',
        entryId: 'e1',
        version: makeVersion('v1'),
        host: host,
      ),
    ),
  );
  await t.tap(find.byKey(const Key('reveal-Password')));
  await t.pump();
  expect(find.text('secret-v1'), findsOneWidget);

  await t.pumpWidget(
    _harness(
      WorkspaceHistoryDetail(
        session: 's1',
        entryId: 'e1',
        version: makeVersion('v2'),
        host: host,
      ),
    ),
  );
  await t.pump();
  expect(find.text('secret-v1'), findsNothing);
  expect(find.byKey(const Key('password-mask')), findsOneWidget);
}

class _ReaderRevealMockApi implements RustLibApi {
  static const _fields = [
    FieldViewDto(
      key: 'Password',
      role: FieldRoleView.password,
      protected: true,
    ),
  ];

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) =>
      EntryDetailView(totpOnly: false, id: id, fields: _fields, tags: const []);

  @override
  RevealedFieldView crateApiWorkspaceWorkspaceReveal({
    required String session,
    required String id,
    required String key,
  }) => RevealedFieldView(
    value: 'secret-$id',
    deadlineMs: DateTime.now().millisecondsSinceEpoch + 30000,
  );

  @override
  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) => const [];

  @override
  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => const [];

  @override
  TotpCodeView? crateApiTotpWorkspaceReadTotp({
    required String session,
    required String id,
  }) => null;

  @override
  EntryDetailView crateApiWorkspaceMediaWorkspaceHistoryEntry({
    required String session,
    required String entryId,
    required String versionId,
  }) => EntryDetailView(
    totpOnly: false,
    id: versionId,
    fields: _fields,
    tags: const [],
  );

  @override
  RevealedFieldView crateApiWorkspaceMediaWorkspaceHistoryReveal({
    required String session,
    required String entryId,
    required String versionId,
    required String key,
  }) => RevealedFieldView(
    value: 'secret-$versionId',
    deadlineMs: DateTime.now().millisecondsSinceEpoch + 30000,
  );

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceDeleteHistory({
    required String session,
    required String entryId,
    required String versionId,
    required bool confirmed,
  }) async => throw DraftSaveIssueView.writeFailed;

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<void> _testHistoryDeleteErrorToastTone(WidgetTester t) async {
  final api = _ReaderRevealMockApi();
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  t.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keeva/ui/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  addTearDown(
    () => t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      null,
    ),
  );
  final host = EffectHost(const PlatformChannel(), observeSystemEvents: false);
  addTearDown(host.dispose);
  final origin = FocusNode();
  addTearDown(origin.dispose);

  await t.pumpWidget(
    _harness(
      WorkspaceHistoryPanel(
        request: ReadHistoryRequest('e1', origin, 'Mail', [
          WorkspaceHistoryVersionView(
            id: 'v1',
            modifiedAt: 1700000000,
            attachmentCount: BigInt.zero,
          ),
        ]),
        session: 's1',
        host: host,
        compact: false,
        onClose: () {},
        canDelete: true,
        onDeleted: () {},
      ),
    ),
  );
  await t.pumpAndSettle();

  await t.tap(find.byKey(const Key('workspace-history-actions')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('workspace-history-delete')));
  await t.pumpAndSettle();
  await t.tap(find.widgetWithText(KButton, '永久删除'));
  await t.pump();

  expect(find.text('永久删除此历史版本？'), findsNothing);
  expect(
    find.text(draftSaveIssueText(DraftSaveIssueView.writeFailed)),
    findsOneWidget,
  );
  final colors = KUi.of(t.element(find.byType(WorkspaceHistoryPanel))).colors;
  final badge = find.byKey(const Key('k-toast-icon'));
  final decoration = t.widget<Container>(badge).decoration! as BoxDecoration;
  expect(decoration.color, colors.errorContainer);
  final icon = t.widget<GlyphIcon>(
    find.descendant(of: badge, matching: find.byType(GlyphIcon)),
  );
  expect((icon.glyph, icon.color), (Glyph.error, colors.error));

  await t.pump(KDurations.errorToast);
  await t.pumpAndSettle();
}
