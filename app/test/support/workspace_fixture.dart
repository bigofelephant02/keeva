// Test projections model Rust replies. Matching, sorting, and permission checks
// are exercised in Rust; widget tests supply their expected responses directly.
import 'dart:convert';
import 'dart:typed_data';

import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/totp.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_media.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';

const workspaceRoot = GroupNodeView(
  id: 'root',
  name: '合成密码库',
  entryCount: 0,
  children: [
    GroupNodeView(
      id: 'work',
      name: '工作',
      entryCount: 2,
      children: [
        GroupNodeView(
          id: 'ops',
          name: '运维',
          entryCount: 0,
          children: [
            GroupNodeView(
              id: 'prod',
              name: '生产',
              entryCount: 1,
              children: [
                GroupNodeView(
                  id: 'east',
                  name: '华东',
                  entryCount: 1,
                  children: [],
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    GroupNodeView(id: 'home', name: '个人', entryCount: 1, children: []),
    GroupNodeView(id: 'finance', name: '财务', entryCount: 1, children: []),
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
);

BrowsePageView workspacePage({
  List<BrowseEntryView> entries = workspaceRows,
  List<GroupNodeView> groups = const [],
  bool selectedMatches = false,
  int? selectedPage,
  String? scopeName,
  BrowseScopeView? parentScope,
  bool inRecycle = false,
  int totalEntries = 5,
  int favoriteEntries = 2,
}) => BrowsePageView(
  inRecycle: inRecycle,
  scopeName: scopeName,
  parentScope: parentScope,
  groups: groups,
  entries: entries,
  total: entries.length,
  pages: 1,
  page: 0,
  selectedMatches: selectedMatches,
  selectedPage: selectedPage,
  totalEntries: totalEntries,
  favoriteEntries: favoriteEntries,
);

typedef WorkspaceBrowseCall = ({
  BrowseScopeView scope,
  String query,
  BrowseOrderView order,
  bool descending,
  int page,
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

  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => const [];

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
  final websiteRequests = <(String, String)>[];
  OpenErrorView? websiteError;

  final favoriteRequests = <(String, bool)>[];
  BrowsePageView Function(WorkspaceBrowseCall call)? browseReply;
  String revealedValue = 'synthetic-only-reveal';
  int revealDurationMs = 30000;
  OpenErrorView? entryError;

  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        session: 'fixture-session',
        groups: workspaceRoot,
        tags: workspaceTags,
        scope: initialWorkspaceScope,
        writeRestriction: workspaceWriteRestriction,
        totalEntries: 5,
        favoriteEntries: 2,
      );

  BrowsePageView crateApiWorkspaceWorkspaceBrowse({
    required String session,
    required BrowseScopeView scope,
    required String query,
    required BrowseOrderView order,
    required bool descending,
    required int page,
    String? selectedId,
  }) {
    final call = (
      scope: scope,
      query: query,
      order: order,
      descending: descending,
      page: page,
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

  void crateApiWorkspaceWorkspaceRemember({
    required String session,
    required BrowseScopeView scope,
  }) => workspaceScopes.add(scope);

  void crateApiWorkspaceWorkspaceFavorite({
    required String session,
    required String id,
    required bool favorite,
  }) => favoriteRequests.add((id, favorite));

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
        FieldViewDto(key: 'Title', protected: false, value: row.title),
        if (!row.safeNote) ...[
          FieldViewDto(key: 'UserName', protected: false, value: row.username),
          const FieldViewDto(key: 'Password', protected: true),
          const FieldViewDto(
            key: 'URL',
            protected: false,
            value: 'https://atlas.example',
          ),
        ],
        const FieldViewDto(
          key: 'Notes',
          protected: false,
          value: '发布前核对交接清单。\n核对当班人员。\n更新本周维护时间。\n安排下次演练。',
        ),
      ],
      notes: '发布前核对交接清单。\n核对当班人员。\n更新本周维护时间。\n安排下次演练。',
      tags: const ['团队'],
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

  ReplyView crateApiWorkspaceWorkspaceOpenWebsite({
    required String session,
    required String id,
  }) {
    websiteRequests.add((session, id));
    if (websiteError case final error?) throw error;
    return const ReplyView(changed: false, effects: [], events: []);
  }

  TotpCodeView? crateApiTotpWorkspaceReadTotp({
    required String session,
    required String id,
  }) {
    totpReads.add((session, id));
    return totpReply?.call(id);
  }

  ReplyView crateApiTotpWorkspaceCopyTotp({
    required String session,
    required String id,
  }) {
    totpCopies.add((session, id));
    return const ReplyView(changed: false, effects: [], events: []);
  }

  ReplyView crateApiWorkspaceWorkspaceCopy({
    required String session,
    required String id,
    required String key,
  }) {
    copiedFields.add((id, key));
    return const ReplyView(changed: false, effects: [], events: []);
  }
}
