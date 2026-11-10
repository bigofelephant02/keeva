import 'dart:async';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../platform/attachment_staging_access.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' show BridgeAttachmentPage;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'draft_lifecycle.dart';

class DraftAttachment {
  const DraftAttachment({required this.name, required this.bytes, this.token});
  final String name;
  final int bytes;
  final String? token;

  static DraftAttachment? parse(
    Map<Object?, Object?> value, {
    bool staged = false,
  }) {
    final name = value['name'], bytes = value['bytes'], token = value['token'];
    if (name is! String ||
        bytes is! int ||
        bytes < 0 ||
        (staged && (token is! String || token.isEmpty)))
      return null;
    return DraftAttachment(
      name: name,
      bytes: bytes,
      token: staged ? token as String : null,
    );
  }

  Map<String, dynamic> toMap() => Map.unmodifiable({
    'name': name,
    'bytes': bytes,
    if (token != null) 'token': token,
  });
}

Future<List<DraftAttachment>?> readMoreDraftAttachments({
  required List<DraftAttachment> existing,
  required int revision,
  required int total,
  required Future<BridgeAttachmentPage> Function(int) read,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || existing.length >= total) return null;
  final page = await read(existing.length);
  if (!isCurrent()) return null;
  final names = existing.map((item) => item.name).toSet();
  if (page.revision != BigInt.from(revision) ||
      page.offset != BigInt.from(existing.length) ||
      page.total != BigInt.from(total) ||
      page.attachments.isEmpty ||
      existing.length + page.attachments.length > total ||
      page.attachments.any((item) => !names.add(item.name))) {
    throw PlatformException(
      code: 'core_10',
      message: '附件列表已改变，请关闭后重新打开编辑器',
    );
  }
  return [
    ...existing,
    for (final item in page.attachments)
      DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
  ];
}

/// Retire a picker result that never became part of the current draft.
Future<DraftAttachment?> stageDraftAttachment({
  required AttachmentStagingAccess access,
  required bool Function() isCurrent,
  bool Function(String token)? alreadyOwned,
}) async {
  if (!isCurrent()) return null;
  final Map<Object?, Object?>? raw;
  try {
    raw = await access.select();
  } on UnimplementedError {
    rethrow;
  } catch (error) {
    if (error is PlatformException && error.code == 'attachment_unavailable') rethrow;
    throw PlatformException(
      code: 'attachment_unavailable',
      message: '无法读取所选附件，请重新选择文件后重试',
    );
  }
  if (raw == null) return null;
  final attachment = DraftAttachment.parse(raw, staged: true);
  if (isCurrent() && attachment != null) return attachment;
  await discardUnclaimedAttachment(access, raw['token'], alreadyOwned: alreadyOwned);
  if (!isCurrent()) return null;
  throw PlatformException(
    code: 'attachment_unavailable',
    message: '无法读取附件信息，请重新选择文件',
  );
}

Future<void> discardUnclaimedAttachment(
  AttachmentStagingAccess access,
  Object? token, {
  bool Function(String token)? alreadyOwned,
}) async {
  if (token is String && token.isNotEmpty && !(alreadyOwned?.call(token) ?? false)) {
    await access.discard([token]);
  }
}

/// Metadata and opaque native tokens only; attachment bytes stay outside Dart.
class DraftAttachments {
  DraftAttachments({
    this.instance = -1,
    List<DraftAttachment> existing = const [],
    List<DraftAttachment> added = const [],
    Set<String> removed = const {},
  }) : existing = List.unmodifiable(existing),
       added = List.unmodifiable(added),
       removed = Set.unmodifiable(removed);
  final int instance;
  final List<DraftAttachment> existing;
  final List<DraftAttachment> added;
  final Set<String> removed;

  DraftAttachments withExisting(List<DraftAttachment> attachments) =>
      DraftAttachments(instance: instance, existing: attachments, added: added, removed: removed);

  DraftAttachments withAdded(DraftAttachment attachment) =>
      DraftAttachments(instance: instance, existing: existing, added: [...added, attachment], removed: removed);

  DraftAttachments withoutAdded(String token) => DraftAttachments(
    instance: instance,
    existing: existing,
    added: added.where((item) => item.token != token).toList(),
    removed: removed,
  );

  DraftAttachments toggleRemoval(String name) {
    if (!existing.any((item) => item.name == name)) return this;
    final next = {...removed};
    if (!next.remove(name)) next.add(name);
    return DraftAttachments(instance: instance, existing: existing, added: added, removed: next);
  }

  DraftAttachments accepted() => DraftAttachments(
    instance: instance,
    existing: existing,
    added: [
      for (final item in added) DraftAttachment(name: item.name, bytes: item.bytes),
    ],
    removed: removed,
  );

}

final draftAttachmentsProvider =
    NotifierProvider<DraftAttachmentsController, DraftAttachments>(
      DraftAttachmentsController.new,
    );

typedef DraftAttachmentGrant = ({
  AttachmentWriteAccess writer,
  SafeWriteScope scope,
});

class DraftAttachmentsController extends Notifier<DraftAttachments> {
  final Set<String> _ownedTokens = {};
  ({AttachmentWriteAccess writer, BridgeUnlockState session})? _grant;

  AttachmentStagingAccess? _staging;

  AttachmentWriteAccess? get writer => _grant?.writer;
  DraftAttachmentGrant? get submissionGrant {
    final grant = _grant;
    final staging = _staging;
    if (grant == null || staging == null) return null;
    return (writer: grant.writer, scope: SafeWriteScope(request: staging.request));
  }

  Future<AttachmentStagingAccess?> staging(
    int instance,
    BridgeUnlockState session,
    SafeWriteAccess Function()? createWriter,
  ) async {
    if (!_current(instance, editing: true)) return null;
    if (_grant == null) {
      final writer = createWriter?.call();
      if (writer is! AttachmentWriteAccess) {
        // TODO: Supply attachment staging when enabling editing on a new host.
        throw UnimplementedError('Attachment staging access is not configured for this host');
      }
      _grant = (writer: writer, session: session);
    }
    final grant = _grant!;
    if (!identical(grant.session, session)) return null;
    try {
      final staging = _staging ?? await grant.writer.attachmentStaging(session);
      if (!_current(instance, editing: true) || _grant != grant) return null;
      return _staging ??= staging;
    } catch (_) {
      if (_grant == grant && _ownedTokens.isEmpty) _release();
      rethrow;
    }
  }

  void _release() {
    final tokens = List<String>.of(_ownedTokens);
    final grant = _grant;
    final staging = _staging;
    _staging = null;
    _ownedTokens.clear();
    _grant = null;
    if (grant != null) {
      unawaited(_releaseGrant(grant.writer, grant.session, staging, tokens).catchError(
        (Object _) {},
        test: (error) => error is Exception,
      ));
    }
  }

  Future<void> _releaseGrant(
    AttachmentWriteAccess writer,
    BridgeUnlockState session,
    AttachmentStagingAccess? staging,
    List<String> tokens,
  ) async {
    try {
      if (staging != null && tokens.isNotEmpty) await staging.discard(tokens);
    } finally {
      await writer.close(session);
    }
  }

  @override
  DraftAttachments build() {
    ref.onDispose(_release);
    return DraftAttachments();
  }

  bool _current(int instance, {bool editing = false}) {
    final lifecycle = ref.read(draftLifecycleProvider);
    return state.instance == instance &&
        lifecycle.open &&
        lifecycle.instance == instance &&
        (!editing ||
            (!lifecycle.loading && !lifecycle.saving && !lifecycle.staged));
  }

  void begin(int instance) {
    _release();
    state = DraftAttachments(instance: instance);
  }

  void clear() {
    _release();
    state = DraftAttachments();
  }

  bool load(int instance, List<DraftAttachment> existing) {
    if (!_current(instance)) return false;
    state = state.withExisting(existing);
    return true;
  }

  bool add(int instance, DraftAttachment attachment) {
    if (!_current(instance, editing: true) ||
        _staging == null ||
        attachment.token == null ||
        state.added.any((item) => item.token == attachment.token))
      return false;
    _ownedTokens.add(attachment.token!);
    state = state.withAdded(attachment);
    return true;
  }

  Future<bool> remove(
    int instance,
    String token, {
    required bool Function() isCurrent,
  }) async {
    bool editing() => isCurrent() && _current(instance, editing: true);
    if (!editing() || !_ownedTokens.contains(token)) return false;
    final grant = _grant;
    final staging = _staging;
    if (grant == null || staging == null) {
      throw PlatformException(
        code: 'attachment_unavailable',
        message: '无法确认附件暂存权限，请重试',
      );
    }
    bool current() => editing() && _grant == grant;
    await staging.discard([token]);
    if (!current()) return false;
    _ownedTokens.remove(token);
    state = state.withoutAdded(token);
    return true;
  }

  void toggleRemoval(int instance, String name) {
    if (!_current(instance, editing: true)) return;
    state = state.toggleRemoval(name);
  }

  void accepted(int instance) {
    if (!_current(instance)) return;
    _ownedTokens.clear();
    _release();
    state = state.accepted();
  }

  void saved(int instance) {
    if (!_current(instance)) return;
    _ownedTokens.clear();
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      removed: state.removed,
    );
  }
}
