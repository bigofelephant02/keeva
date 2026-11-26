import 'dart:async';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../bridge/safe_save.dart' show openDraftAttachmentScope;
import '../platform/editing_authorization_access.dart';
import '../platform/attachment_staging_access.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart'
    show
        BridgeAttachmentHandoff,
        BridgeAttachmentPage,
        BridgeAttachmentRetirementScope,
        BridgeReadError,
        BridgeStagedAttachment;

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
  required int total,
  required Future<BridgeAttachmentPage> Function(int) read,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || existing.length >= total) return null;
  final page = await read(existing.length);
  if (!isCurrent()) return null;
  return [
    ...existing,
    for (final item in page.attachments)
      DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
  ];
}

/// Transport exceptions are carried outside the typed business operation.
Future<T> attachmentHandoff<T>(
  Future<T> Function(Future<bool> Function(Future<void> Function()) transport)
  run,
) async {
  Object? failure;
  StackTrace? trace;
  Future<bool> transport(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (error, stack) {
      failure ??= error;
      trace ??= stack;
      return false;
    }
  }

  try {
    final result = await run(transport);
    if (failure != null) {
      Error.throwWithStackTrace(failure!, trace!);
    }
    return result;
  } on BridgeReadError catch (error) {
    if (error == BridgeReadError.staleEpoch) rethrow;
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    throw PlatformException(
      code: 'attachment_unavailable',
      message: switch (error) {
        BridgeReadError.invalidArgument => '无法读取附件信息，请重新选择文件',
        BridgeReadError.conflict => '已有同名附件待添加。请先移除它，或选择名称不同的文件。',
        BridgeReadError.resourceLimit => '本次编辑添加的附件数量已达上限，请先移除一项待添加的附件。',
        _ => '无法确认附件暂存权限，请重试',
      },
    );
  }
}

Future<bool> _attachmentCleanupEffect(Future<void> Function() execute) async {
  try {
    await execute();
    return true;
  } catch (_) {
    // Rust retains the exact cleanup effect until the platform confirms it.
    return false;
  }
}

Future<DraftAttachment?> stageDraftAttachment({
  required AttachmentStagingAccess access,
  required bool Function() isCurrent,
  required BridgeAttachmentHandoff owner,
}) async {
  final request = access.request;
  final BridgeStagedAttachment? attachment;
  try {
    attachment = await attachmentHandoff(
      (transport) => owner.pick(
        scope: BridgeAttachmentRetirementScope(
          host: request.hostHandle,
          session: request.sessionHandle,
          epoch: request.epoch,
        ),
        current: () async => isCurrent(),
        select: () async {
          if (!isCurrent()) return null;
          Map<Object?, Object?>? raw;
          final selected = await transport(() async {
            try {
              raw = await access.select();
            } on UnimplementedError {
              rethrow;
            } catch (error) {
              if (error is PlatformException &&
                  error.code == 'attachment_unavailable')
                rethrow;
              throw PlatformException(
                code: 'attachment_unavailable',
                message: '无法读取所选附件，请重新选择文件后重试',
              );
            }
          });
          if (!selected || raw == null) return null;
          final name = raw!['name'],
              bytes = raw!['bytes'],
              token = raw!['token'];
          return BridgeStagedAttachment(
            name: name is String ? name : null,
            bytes: bytes is int && bytes >= 0 ? BigInt.from(bytes) : null,
            token: token is String ? token : null,
          );
        },
        discard: (tokens) =>
            _attachmentCleanupEffect(() => access.discard(tokens)),
      ),
    );
  } on BridgeReadError catch (error) {
    if (error == BridgeReadError.staleEpoch) return null;
    rethrow;
  }
  if (attachment == null) return null;
  return DraftAttachment(
    name: attachment.name!,
    bytes: attachment.bytes!.toInt(),
    token: attachment.token!,
  );
}

Future<void> closeAttachmentHandoff(
  BridgeAttachmentHandoff owner, {
  required AttachmentStagingAccess? staging,
  required BridgeUnlockState session,
  bool consumed = false,
}) => owner.close(
  scope: attachmentRetirementScope(session),
  consumed: consumed,
  discard: (tokens) => staging == null
      ? Future.value(false)
      : _attachmentCleanupEffect(() => staging.discard(tokens)),
  close: () async => true,
);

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
      DraftAttachments(
        instance: instance,
        existing: attachments,
        added: added,
        removed: removed,
      );

  DraftAttachments withAdded(DraftAttachment attachment) => DraftAttachments(
    instance: instance,
    existing: existing,
    added: [...added, attachment],
    removed: removed,
  );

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
    return DraftAttachments(
      instance: instance,
      existing: existing,
      added: added,
      removed: next,
    );
  }

  DraftAttachments accepted() => DraftAttachments(
    instance: instance,
    existing: existing,
    added: [
      for (final item in added)
        DraftAttachment(name: item.name, bytes: item.bytes),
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
  BridgeAttachmentHandoff? _owner;
  ({AttachmentWriteAccess writer, BridgeUnlockState session})? _grant;

  AttachmentStagingAccess? _staging;

  AttachmentWriteAccess? get writer => _grant?.writer;
  DraftAttachmentGrant? get submissionGrant {
    final grant = _grant;
    final staging = _staging;
    if (grant == null || staging == null) return null;
    return (
      writer: grant.writer,
      scope: SafeWriteScope(request: staging.request),
    );
  }

  Future<AttachmentStagingAccess?> staging(
    int instance,
    BridgeUnlockState session,
    SafeWriteAccess Function()? createWriter, {
    required int revision,
    EditingAuthorizationAccess? editingGrant,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || !_current(instance, editing: true)) return null;
    if (_grant == null) {
      final writer = requireAttachmentWriteAccess(createWriter?.call());
      _owner = BridgeAttachmentHandoff();
      _grant = (writer: writer, session: session);
    }
    final grant = _grant!, owner = _owner!;
    if (!identical(grant.session, session)) return null;
    if (_staging case final ready?) return ready;
    bool current() =>
        isCurrent() && _current(instance, editing: true) && _grant == grant;
    late AttachmentStagingAccess staging;
    try {
      await openDraftAttachmentScope(
        session,
        owner: owner,
        revision: revision,
        editingGrant: editingGrant,
        isCurrent: current,
        close: () =>
            _attachmentCleanupEffect(() => grant.writer.close(session)),
        open: () async {
          staging = await grant.writer.attachmentStaging(session);
          return staging.request;
        },
      );
    } catch (_) {
      final report = current();
      if (_grant == grant && _staging == null) {
        _owner = null;
        _grant = null;
      }
      if (report) rethrow;
      return null;
    }
    if (current()) return _staging ??= staging;
    // The draft was withdrawn after the successful Rust reply crossed the bridge.
    if (_grant == grant) _release();
    return null;
  }

  void _release({bool consumed = false}) {
    final owner = _owner, grant = _grant, staging = _staging;
    _owner = null;
    _staging = null;
    _grant = null;
    if (grant != null && owner != null) {
      unawaited(
        closeAttachmentHandoff(
          owner,
          staging: staging,
          session: grant.session,
          consumed: consumed,
        ),
      );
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

  Future<bool> pick(int instance, {required bool Function() isCurrent}) async {
    final staging = _staging, owner = _owner;
    bool current() =>
        isCurrent() &&
        _current(instance, editing: true) &&
        identical(owner, _owner);
    if (staging == null || owner == null || !current()) return false;
    final item = await stageDraftAttachment(
      access: staging,
      isCurrent: current,
      owner: owner,
    );
    if (item == null || !current()) return false;
    state = state.withAdded(item);
    return true;
  }

  Future<bool> remove(
    int instance,
    String token, {
    required bool Function() isCurrent,
  }) async {
    bool editing() => isCurrent() && _current(instance, editing: true);
    final owner = _owner, staging = _staging;
    if (!editing() || owner == null || staging == null) return false;
    final bool removed;
    try {
      removed = await attachmentHandoff(
        (transport) => owner.remove(
          token: token,
          discard: (tokens) => transport(() => staging.discard(tokens)),
        ),
      );
    } on BridgeReadError catch (error) {
      if (error == BridgeReadError.staleEpoch) return false;
      rethrow;
    }
    if (!removed || !editing() || !identical(owner, _owner)) return false;
    state = state.withoutAdded(token);
    return true;
  }

  void toggleRemoval(int instance, String name) {
    if (!_current(instance, editing: true)) return;
    state = state.toggleRemoval(name);
  }

  void accepted(int instance) {
    if (!_current(instance)) return;
    _release(consumed: true);
    state = state.accepted();
  }

  void saved(int instance) {
    if (!_current(instance)) return;
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      removed: state.removed,
    );
  }
}
