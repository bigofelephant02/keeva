// Test projections model Rust replies. Matching, sorting, and permission checks
// are exercised in Rust; widget tests supply their expected responses directly.
import 'dart:convert';
import 'dart:typed_data';

import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';

import 'access_fixture.dart';

import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';

FieldRoleView fieldRoleForName(String name) => switch (name) {
  'Title' => FieldRoleView.title,
  'UserName' => FieldRoleView.username,
  'Password' => FieldRoleView.password,
  'URL' => FieldRoleView.url,
  'Notes' => FieldRoleView.notes,
  _ => FieldRoleView.custom,
};

FieldViewDto fieldView({
  required String key,
  FieldRoleView? role,
  bool protected = false,
  String? value,
}) => FieldViewDto(
  key: key,
  role: role ?? fieldRoleForName(key),
  protected: protected,
  value: value,
);

GroupNodeView groupNode({
  required String id,
  required String name,
  List<GroupNodeView> children = const [],
  int entryCount = 0,
  RemoveMenuKindView removeMenu = RemoveMenuKindView.moveToRecycle,
}) => GroupNodeView(
  id: id,
  name: name,
  children: children,
  entryCount: entryCount,
  removeMenu: removeMenu,
);

EntryGlyphKindView entryGlyphFor({
  DraftTemplateView? template,
  bool safeNote = false,
  int? iconId,
}) {
  if (template != null) {
    return switch (template) {
      DraftTemplateView.secureNote => EntryGlyphKindView.note,
      DraftTemplateView.bankCard => EntryGlyphKindView.card,
      DraftTemplateView.identity => EntryGlyphKindView.identity,
      DraftTemplateView.server => EntryGlyphKindView.terminal,
      DraftTemplateView.login => EntryGlyphKindView.key,
    };
  }
  if (safeNote) return EntryGlyphKindView.note;
  return switch (iconId) {
    3 || 18 || 23 || 29 || 30 => EntryGlyphKindView.terminal,
    5 || 9 || 58 => EntryGlyphKindView.identity,
    7 || 10 || 22 || 41 || 44 || 56 => EntryGlyphKindView.note,
    37 || 66 => EntryGlyphKindView.card,
    8 || 12 || 35 => EntryGlyphKindView.wifi,
    _ => EntryGlyphKindView.key,
  };
}

BrowseEntryView browseEntry({
  required String id,
  String? title,
  String? username,
  required String groupId,
  required String groupName,
  bool favorite = false,
  bool safeNote = false,
  DraftTemplateView? template,
  bool recycled = false,
  int? iconId,
  String? customIconId,
  int? createdAt,
  int? modifiedAt,
  required String titleSection,
  EntryGlyphKindView? glyph,
  int toneSlot = 0,
  RemoveMenuKindView? removeMenu,
}) => BrowseEntryView(
  id: id,
  title: title,
  username: username,
  groupId: groupId,
  groupName: groupName,
  favorite: favorite,
  safeNote: safeNote,
  template: template,
  recycled: recycled,
  iconId: iconId,
  customIconId: customIconId,
  createdAt: createdAt,
  modifiedAt: modifiedAt,
  titleSection: titleSection,
  glyph:
      glyph ??
      entryGlyphFor(template: template, safeNote: safeNote, iconId: iconId),
  toneSlot: toneSlot,
  removeMenu:
      removeMenu ??
      (recycled
          ? RemoveMenuKindView.deletePermanently
          : RemoveMenuKindView.moveToRecycle),
);

List<DraftGroupView> flattenDraftGroups(GroupNodeView root) {
  final out = <DraftGroupView>[];
  void visit(GroupNodeView node, int depth, {required bool isRoot}) {
    out.add(
      DraftGroupView(
        id: node.id,
        name: node.name,
        depth: depth,
        isRoot: isRoot,
      ),
    );
    for (final child in node.children) {
      visit(child, depth + 1, isRoot: false);
    }
  }

  visit(root, 0, isRoot: true);
  return out;
}

const workspaceRoot = GroupNodeView(
  id: 'root',
  name: '合成密码库',
  entryCount: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
  children: [
    GroupNodeView(
      id: 'work',
      name: '工作',
      entryCount: 2,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [
        GroupNodeView(
          id: 'ops',
          name: '运维',
          entryCount: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
          children: [
            GroupNodeView(
              id: 'prod',
              name: '生产',
              entryCount: 1,
              removeMenu: RemoveMenuKindView.moveToRecycle,
              children: [
                GroupNodeView(
                  id: 'east',
                  name: '华东',
                  entryCount: 1,
                  removeMenu: RemoveMenuKindView.moveToRecycle,
                  children: [],
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    GroupNodeView(
      id: 'home',
      name: '个人',
      entryCount: 1,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [],
    ),
    GroupNodeView(
      id: 'finance',
      name: '财务',
      entryCount: 1,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [],
    ),
  ],
);

const workspaceRows = [
  BrowseEntryView(
    id: 'synthetic',
    iconId: 0,
    title: 'Atlas 工作空间',
    username: 'lin@atlas.example',
    groupId: 'work',
    groupName: '工作',
    modifiedAt: 1794355200,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'A',
    glyph: EntryGlyphKindView.key,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'aurora',
    customIconId: 'image-aurora',
    iconId: 30,
    title: 'Aurora 控制台',
    username: 'lin@studio.example',
    groupId: 'ops',
    groupName: '运维',
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'A',
    glyph: EntryGlyphKindView.terminal,
    toneSlot: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'beacon',
    iconId: 19,
    title: 'Beacon 邮箱',
    username: 'service.deployment.notifications@beacon.example',
    groupId: 'work',
    groupName: '工作',
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'B',
    glyph: EntryGlyphKindView.key,
    toneSlot: 2,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'brief',
    iconId: 44,
    title: '部署备忘',
    groupId: 'prod',
    groupName: '生产',
    favorite: false,
    recycled: false,
    safeNote: true,
    titleSection: 'D',
    glyph: EntryGlyphKindView.note,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'home-wifi',
    iconId: 8,
    title: '家庭 Wi-Fi',
    username: 'Home Studio',
    groupId: 'home',
    groupName: '个人',
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'J',
    glyph: EntryGlyphKindView.wifi,
    toneSlot: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
];

const atlasNamesake = BrowseEntryView(
  id: 'atlas-east',
  title: 'Atlas 工作空间',
  username: 'service.deployment.notifications@atlas.example',
  groupId: 'east',
  groupName: '华东',
  favorite: false,
  safeNote: false,
  recycled: false,
  iconId: 30,
  titleSection: 'A',
  glyph: EntryGlyphKindView.terminal,
  toneSlot: 2,
  removeMenu: RemoveMenuKindView.moveToRecycle,
);

const recycledWorkspaceEntry = BrowseEntryView(
  id: 'retired',
  title: '旧项目账号',
  username: 'archive@studio.example',
  groupId: 'archive',
  groupName: '旧项目',
  favorite: false,
  recycled: true,
  safeNote: false,
  titleSection: 'J',
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  removeMenu: RemoveMenuKindView.deletePermanently,
);

BrowsePageView workspacePage({
  List<BrowseEntryView> entries = workspaceRows,
  List<GroupNodeView> groups = const [],
  bool selectedMatches = false,
  String? scopeName,
  BrowseScopeView? parentScope,
  bool inRecycle = false,
  int totalEntries = 5,
  int favoriteEntries = 2,
  int totpEntries = 0,
  bool? showSections,
  RemoveMenuKindView? removeMenu,
}) => BrowsePageView(
  inRecycle: inRecycle,
  scopeName: scopeName,
  parentScope: parentScope,
  groups: groups,
  entries: entries,
  total: entries.length,
  selectedMatches: selectedMatches,
  totalEntries: totalEntries,
  favoriteEntries: favoriteEntries,
  totpEntries: totpEntries,
  showSections: showSections ?? (scopeName == null && !inRecycle),
  removeMenu:
      removeMenu ??
      (inRecycle
          ? RemoveMenuKindView.deletePermanently
          : RemoveMenuKindView.moveToRecycle),
);

typedef WorkspaceBrowseCall = ({
  BrowseScopeView scope,
  String query,
  BrowseOrderView order,
  bool descending,
  String? selectedId,
});

mixin WorkspaceFixtureResponses {
  StructureUndoStateView crateApiWorkspaceStructureWorkspaceStructureUndoState({
    required String session,
  }) => StructureUndoStateView(
    reference: BigInt.zero,
    canUndo: false,
    canRedo: false,
  );

  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) => const [];

  List<WorkspaceHistoryVersionView> Function(String entryId)? historyReply;

  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => historyReply?.call(entryId) ?? const [];

  List<String> workspaceTags = const ['团队', '工作'];
  BrowseScopeView initialWorkspaceScope = const BrowseScopeView(
    kind: ScopeKindView.all,
  );
  WriteRestrictionView? workspaceWriteRestriction =
      WriteRestrictionView.safePublicationUnavailable;
  final workspaceQueries = <WorkspaceBrowseCall>[];
  final workspaceScopes = <BrowseScopeView>[];
  final fieldRequests = <(String, String)>[];
  final copiedFields = <(String, String)>[];
  final totpReads = <(String, String)>[];
  final totpCopies = <(String, String)>[];
  TotpCodeView? Function(String id)? totpReply;
  List<EntryTotpCodeView> Function(List<String> ids)? totpBatchReply;
  final totpBatchReads = <(String, List<String>)>[];
  final websiteRequests = <(String, String)>[];
  OpenErrorView? websiteError;

  final favoriteRequests = <(String, bool)>[];
  BrowsePageView Function(WorkspaceBrowseCall call)? browseReply;
  GroupNodeView workspaceGroupsRoot = workspaceRoot;
  List<GroupNodeView> workspaceRecycleGroups = const [];
  List<DraftGroupView>? draftGroupsReply;
  String revealedValue = 'synthetic-only-reveal';
  int revealDurationMs = 30000;
  OpenErrorView? entryError;

  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        session: 'fixture-session',
        groups: workspaceGroupsRoot,
        recycleGroups: workspaceRecycleGroups,
        tags: workspaceTags,
        scope: initialWorkspaceScope,
        writeRestriction: workspaceWriteRestriction,
        totalEntries: 5,
        favoriteEntries: 2,
        totpEntries: 0,
      );

  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) => draftGroupsReply ?? flattenDraftGroups(workspaceGroupsRoot);

  BrowsePageView crateApiWorkspaceWorkspaceBrowse({
    required String session,
    required BrowseScopeView scope,
    required String query,
    required BrowseOrderView order,
    required bool descending,
    String? selectedId,
  }) {
    final call = (
      scope: scope,
      query: query,
      order: order,
      descending: descending,
      selectedId: selectedId,
    );
    workspaceQueries.add(call);
    return browseReply?.call(call) ??
        workspacePage(selectedMatches: selectedId != null);
  }

  // A 32 × 32 synthetic landscape for testing KDBX custom icons.
  final _auroraIcon = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAA1klEQVR4nO2VvQ0CMQxGHetWgRUokDwINR0SFWNcdUMwCIV3IBKzQIEOBeXXTsJdgbtL8Z7zObmYzf4IPQu70uEv+NkM7GjsaHoJ7IwOOmoF9hvqO1Z/TLeXZ+KzVEDTocTh0wHAZH8VNNNv5yvIa+kZkBNOOiiNQEesiog85XDaKQWx9slZf9PTDlSHMzjchENzikgyG6xvP70JzQ74/giuBx0obZ8j9JgDG9KDDkFEXED3Hdj23vqFDcMJbqIoIhbSXQdm22cV/ePIPziVtfSDA+sXvADFKEBGsHULIQAAAABJRU5ErkJggg==',
  );
  Uint8List? crateApiWorkspaceWorkspaceIcon({
    required String session,
    required String id,
  }) => id == 'aurora' ? _auroraIcon : null;

  Future<void> crateApiWorkspaceWorkspaceRemember({
    required String session,
    required BrowseScopeView scope,
  }) async => workspaceScopes.add(scope);

  Future<void> crateApiWorkspaceWorkspaceFavorite({
    required String session,
    required String id,
    required bool favorite,
  }) async => favoriteRequests.add((id, favorite));

  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    if (entryError case final error?) throw error;
    final row = [
      ...workspaceRows,
      atlasNamesake,
      recycledWorkspaceEntry,
    ].firstWhere((e) => e.id == id);
    return EntryDetailView(
      id: id,
      fields: [
        fieldView(key: 'Title', value: row.title),
        if (!row.safeNote) ...[
          fieldView(key: 'UserName', value: row.username),
          fieldView(key: 'Password', protected: true),
          fieldView(key: 'URL', value: 'https://atlas.example'),
        ],
        fieldView(
          key: 'Notes',
          value: '发布前核对交接清单。\n核对当班人员。\n更新本周维护时间。\n安排下次演练。',
        ),
      ],
      notes: '发布前核对交接清单。\n核对当班人员。\n更新本周维护时间。\n安排下次演练。',
      tags: const ['团队'],
      totpOnly: false,
    );
  }

  RevealedFieldView crateApiWorkspaceWorkspaceReveal({
    required String session,
    required String id,
    required String key,
  }) {
    fieldRequests.add((id, key));
    return RevealedFieldView(
      value: revealedValue,
      deadlineMs: DateTime.now().millisecondsSinceEpoch + revealDurationMs,
    );
  }

  CommandResultView crateApiWorkspaceWorkspaceOpenWebsite({
    required String session,
    required String id,
  }) {
    websiteRequests.add((session, id));
    if (websiteError case final error?) throw error;
    return unchanged;
  }

  TotpCodeView? crateApiTotpWorkspaceReadTotp({
    required String session,
    required String id,
  }) {
    totpReads.add((session, id));
    return totpReply?.call(id);
  }

  List<EntryTotpCodeView> crateApiTotpWorkspaceReadTotpCodes({
    required String session,
    required List<String> ids,
  }) {
    totpBatchReads.add((session, List.of(ids)));
    if (totpBatchReply case final reply?) return reply(ids);
    final result = <EntryTotpCodeView>[];
    for (final id in ids) {
      final code = totpReply?.call(id);
      if (code != null) {
        result.add(EntryTotpCodeView(id: id, code: code));
      }
    }
    return result;
  }

  CommandResultView crateApiTotpWorkspaceCopyTotp({
    required String session,
    required String id,
  }) {
    totpCopies.add((session, id));
    return unchanged;
  }

  CommandResultView crateApiWorkspaceWorkspaceCopy({
    required String session,
    required String id,
    required String key,
  }) {
    copiedFields.add((id, key));
    return unchanged;
  }
}
