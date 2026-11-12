import 'dart:convert';

import '../src/rust/api.dart' as core;
import 'draft_history.dart';

/// One immutable submission. It contains no Widgets, controllers or transport.
/// Rust remains responsible for revision checks and atomic model publication.
class DraftSubmission {
  DraftSubmission({
    required this.draft,
    required this.creating,
    required this.id,
    required this.revision,
    required this.initialGroup,
    required List<String> initialTags,
    required this.rootGroup,
    required List<String> attachmentTokens,
    required List<String> removedAttachments,
  }) : initialTags = List.unmodifiable(initialTags),
       attachmentTokens = List.unmodifiable(attachmentTokens),
       removedAttachments = List.unmodifiable(removedAttachments);

  final WorkspaceDraft draft;
  final bool creating;
  final String? id, initialGroup, rootGroup;
  final int? revision;
  final List<String> initialTags, attachmentTokens, removedAttachments;

  List<DraftFieldState> get changed => draft.fields
      .where(
        (field) =>
            (field.isNew
                ? !field.removed
                : field.removed || field.value != field.original || field.protected != field.originalProtected || field.name != field.originalName) &&
            _check(field) != core.BridgeDraftFieldCheck.omit,
      )
      .toList(growable: false);
  bool get groupChanged => !creating && draft.group != initialGroup;
  bool get tagsChanged =>
      !creating &&
      (draft.tags.length != initialTags.length ||
          List.generate(
            draft.tags.length,
            (index) => draft.tags[index] != initialTags[index],
          ).any((different) => different));
  bool get hasChanges =>
      creating ||
      changed.isNotEmpty ||
      groupChanged ||
      tagsChanged ||
      attachmentTokens.isNotEmpty ||
      removedAttachments.isNotEmpty;

  core.BridgeDraftFieldCheck _check(DraftFieldState field) => core.checkDraftField(
    name: field.name,
    bytes: utf8.encode(field.value).length,
    blank: field.value.trim().isEmpty,
    isNew: field.isNew,
  );

  String? get validationError {
    final checks = draft.fields.where((field) => !field.removed).map(_check).toSet();
    if (checks.contains(core.BridgeDraftFieldCheck.tooLong))
      return '内容过长，请缩短后重试';
    if (checks.contains(core.BridgeDraftFieldCheck.titleRequired))
      return '请输入标题';
    return null;
  }
}
