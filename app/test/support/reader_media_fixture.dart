import 'dart:convert';
import 'dart:typed_data';

import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';

import 'access_fixture.dart';
import 'generator_fixture.dart';
import 'workspace_fixture.dart';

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

WorkspaceAttachmentView attachmentView({
  required String id,
  required String name,
  required BigInt size,
  bool previewable = false,
  bool slowSaveWarning = false,
}) => WorkspaceAttachmentView(
  id: id,
  name: name,
  size: size,
  previewable: previewable,
  slowSaveWarning: slowSaveWarning,
);

class ReaderMediaFixture extends GeneratorFixture {
  static const attachName = '华东运维账号访问权限审核与交接清单_v2.txt';

  bool showMedia = true;
  bool failExport = false;
  Uint8List? imagePreviewBytes;

  void showPngPreview({bool damaged = false}) {
    imagePreviewBytes = damaged
        ? Uint8List.fromList([0x89, 0x50, 0x4e, 0x47])
        : base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAADUlEQVR4nGP4zwAE/wEHAAH/4iOeWQAAAABJRU5ErkJggg==',
          );
  }

  final previewed = <AttachmentCall>[];
  final exported = <AttachmentCall>[];
  final copied = <HistoryFieldCall>[];
  final revealed = <HistoryFieldCall>[];
  static const revealedHistoryValue = '合成版本明文占位';

  void resetReaderMedia() {
    showMedia = true;
    imagePreviewBytes = null;
    previewed.clear();
    exported.clear();
    failExport = false;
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
      attachmentView(
        id: versionId == null ? 'current-note' : 'old-note',
        name: versionId == null && imagePreviewBytes != null
            ? '合成附件.png'
            : attachName,
        size: BigInt.from(148),
        previewable: versionId == null,
      ),
      if (versionId == null)
        attachmentView(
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
      fieldView(
        key: 'Title',
        value: versionId == 'newer' ? '交接时使用的标题' : '首次创建时的标题',
      ),
      fieldView(key: 'Password', protected: true),
    ],
    tags: const [],
    totpOnly: false,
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
  CommandResultView crateApiWorkspaceMediaWorkspaceHistoryCopy({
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
  Future<WorkspaceAttachmentPreviewView?>
  crateApiWorkspaceMediaWorkspaceAttachmentPreview({
    required String session,
    required String entryId,
    required String attachmentId,
  }) async {
    previewed.add((
      session: session,
      entry: entryId,
      version: null,
      attachment: attachmentId,
    ));
    final bytes = imagePreviewBytes;
    return bytes == null
        ? const WorkspaceAttachmentPreviewView.text(
            content: '合成附件预览\n\n复核登录网址和访问权限。\n归档交接清单。',
          )
        : WorkspaceAttachmentPreviewView.image(bytes: bytes);
  }

  @override
  CommandResultView crateApiWorkspaceMediaWorkspaceExportAttachment({
    required String session,
    required String entryId,
    required String attachmentId,
    String? versionId,
  }) {
    if (failExport) throw StateError('synthetic');
    exported.add((
      session: session,
      entry: entryId,
      version: versionId,
      attachment: attachmentId,
    ));
    return unchanged;
  }
}
