import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_media.dart';

import 'access_fixture.dart';
import 'generator_fixture.dart';

typedef AttachmentCall = ({
  String session,
  String entry,
  String? version,
  String attachment,
});
typedef HistoryFieldCall = ({
  String session,
  String entry,
  String version,
  String key,
});

class ReaderMediaFixture extends GeneratorFixture {
  static const attachName = '华东运维账号访问权限审核与交接清单_v2.txt';

  bool showMedia = true;
  final previewed = <AttachmentCall>[];
  final exported = <AttachmentCall>[];
  final copied = <HistoryFieldCall>[];
  final revealed = <HistoryFieldCall>[];
  static const revealedHistoryValue = '合成版本明文占位';

  void resetReaderMedia() {
    showMedia = true;
    previewed.clear();
    exported.clear();
    copied.clear();
    revealed.clear();
  }

  @override
  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => showMedia && entryId == 'synthetic'
      ? [
          WorkspaceHistoryVersionView(
            id: 'newer',
            modifiedAt:
                DateTime.utc(2026, 11, 10, 12).millisecondsSinceEpoch ~/ 1000,
            attachmentCount: BigInt.one,
          ),
          WorkspaceHistoryVersionView(
            id: 'older',
            modifiedAt:
                DateTime.utc(2026, 11, 8, 9).millisecondsSinceEpoch ~/ 1000,
            attachmentCount: BigInt.zero,
          ),
        ]
      : const [];

  @override
  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) {
    if (!showMedia || entryId != 'synthetic' || versionId == 'older') return [];
    return [
      WorkspaceAttachmentView(
        id: versionId == null ? 'current-note' : 'old-note',
        name: attachName,
        size: BigInt.from(148),
        previewable: versionId == null,
      ),
      if (versionId == null)
        WorkspaceAttachmentView(
          id: 'current-archive',
          name: '报表.zip',
          size: BigInt.from(9832),
          previewable: false,
        ),
    ];
  }

  @override
  EntryDetailView crateApiWorkspaceMediaWorkspaceHistoryEntry({
    required String session,
    required String entryId,
    required String versionId,
  }) => EntryDetailView(
    id: versionId,
    fields: [
      FieldViewDto(
        key: 'Title',
        protected: false,
        value: versionId == 'newer' ? '交接时使用的标题' : '首次创建时的标题',
      ),
      const FieldViewDto(key: 'Password', protected: true),
    ],
    tags: const [],
  );

  @override
  RevealedFieldView crateApiWorkspaceMediaWorkspaceHistoryReveal({
    required String session,
    required String entryId,
    required String versionId,
    required String key,
  }) {
    revealed.add((
      session: session,
      entry: entryId,
      version: versionId,
      key: key,
    ));
    return RevealedFieldView(
      value: revealedHistoryValue,
      deadlineMs: DateTime.now().millisecondsSinceEpoch + 30000,
    );
  }

  @override
  ReplyView crateApiWorkspaceMediaWorkspaceHistoryCopy({
    required String session,
    required String entryId,
    required String versionId,
    required String key,
  }) {
    copied.add((
      session: session,
      entry: entryId,
      version: versionId,
      key: key,
    ));
    return unchanged;
  }

  @override
  String? crateApiWorkspaceMediaWorkspaceAttachmentPreview({
    required String session,
    required String entryId,
    required String attachmentId,
  }) {
    previewed.add((
      session: session,
      entry: entryId,
      version: null,
      attachment: attachmentId,
    ));
    return '合成附件预览\n\n复核登录网址和访问权限。\n归档交接清单。';
  }

  @override
  ReplyView crateApiWorkspaceMediaWorkspaceExportAttachment({
    required String session,
    required String entryId,
    required String attachmentId,
    String? versionId,
  }) {
    exported.add((
      session: session,
      entry: entryId,
      version: versionId,
      attachment: attachmentId,
    ));
    return unchanged;
  }
}
