import 'dart:async';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../platform/attachment_staging_access.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'draft_lifecycle.dart';

class DraftAttachment {
  const DraftAttachment({required this.name, required this.bytes, this.token});
  final String name;
  final int bytes;
  final String? token;

  static DraftAttachment? parse(
    Map<String, dynamic> value, {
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

/// Retire a picker result that never became part of the current draft.
Future<DraftAttachment?> stageDraftAttachment({
  required AttachmentStagingAccess access,
  required BridgeUnlockState session,
  required bool Function() isCurrent,
  bool Function(String token)? alreadyOwned,
}) async {
  if (!isCurrent()) return null;
  final raw = await access.select(session);
  if (raw == null) return null;
  final attachment = DraftAttachment.parse(raw, staged: true);
  if (isCurrent() && attachment != null) return attachment;
  final token = raw['token'];
  if (token is String && token.isNotEmpty && !(alreadyOwned?.call(token) ?? false)) {
    unawaited(access.discard(token).catchError((Object _) {}));
  }
  if (!isCurrent()) return null;
  throw PlatformException(
    code: 'attachment_unavailable',
    message: '无法读取附件信息，请重新选择文件',
  );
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
}

final draftAttachmentsProvider =
    NotifierProvider<DraftAttachmentsController, DraftAttachments>(
      DraftAttachmentsController.new,
    );

class DraftAttachmentsController extends Notifier<DraftAttachments> {
  DraftAttachmentsController({this.discard});
  final void Function(Iterable<String>)? discard;
  final Set<String> _ownedTokens = {};

  void _release() {
    final tokens = List<String>.of(_ownedTokens);
    _ownedTokens.clear();
    if (tokens.isNotEmpty) discard?.call(tokens);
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
    state = DraftAttachments(
      instance: instance,
      existing: existing,
      added: state.added,
      removed: state.removed,
    );
    return true;
  }

  bool add(int instance, DraftAttachment attachment) {
    if (!_current(instance, editing: true) ||
        attachment.token == null ||
        state.added.any((item) => item.token == attachment.token))
      return false;
    _ownedTokens.add(attachment.token!);
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      added: [...state.added, attachment],
      removed: state.removed,
    );
    return true;
  }

  bool remove(int instance, String token) {
    if (!_current(instance, editing: true)) return false;
    _ownedTokens.remove(token);
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      added: state.added.where((item) => item.token != token).toList(),
      removed: state.removed,
    );
    return true;
  }

  void toggleRemoval(int instance, String name) {
    if (!_current(instance, editing: true) ||
        !state.existing.any((item) => item.name == name))
      return;
    final removed = {...state.removed};
    if (!removed.remove(name)) removed.add(name);
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      added: state.added,
      removed: removed,
    );
  }

  void accepted(int instance) {
    if (!_current(instance)) return;
    _ownedTokens.clear();
    state = DraftAttachments(
      instance: instance,
      existing: state.existing,
      added: [
        for (final item in state.added)
          DraftAttachment(name: item.name, bytes: item.bytes),
      ],
      removed: state.removed,
    );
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
