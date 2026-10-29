import 'dart:convert';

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
                : field.removed || field.value != field.original) &&
            !(field.name == 'otp' && field.isNew && field.value.trim().isEmpty),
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

  String? get validationError {
    if (draft.fields.any(
      (field) => !field.removed && utf8.encode(field.value).length > 8192,
    ))
      return '内容过长，请缩短后重试';
    if (draft.fields.any(
      (field) =>
          !field.removed && field.name == 'Title' && field.value.trim().isEmpty,
    ))
      return '请输入标题';
    return null;
  }

  ({String method, Map<String, dynamic> arguments}) get mutation {
    if (creating)
      return (
        method: 'createEntry',
        arguments: {
          'attachmentTokens': attachmentTokens,
          'mutation': jsonEncode({
            'kind': 'create_entry',
            'group': draft.group,
            'tags': draft.tags,
            'fields': [
              for (final field in draft.fields)
                if (!field.removed)
                  {
                    'name': field.name,
                    'value': field.value,
                    'protected': field.name == 'otp' || field.protected
                        ? true
                        : null,
                  },
            ],
          }),
        },
      );
    final destination = draft.group ?? rootGroup;
    if (changed.isEmpty &&
        groupChanged &&
        !tagsChanged &&
        attachmentTokens.isEmpty &&
        removedAttachments.isEmpty) {
      return (
        method: 'mutate',
        arguments: {
          'mutation': jsonEncode({
            'kind': 'move_entry',
            'id': id,
            'group': destination,
          }),
        },
      );
    }
    return (
      method: 'edit',
      arguments: {
        'id': id,
        'revision': revision,
        'attachmentTokens': attachmentTokens,
        if (groupChanged) 'group': destination,
        if (tagsChanged) 'tags': jsonEncode(draft.tags),
        if (removedAttachments.isNotEmpty)
          'removeAttachments': removedAttachments,
        'fields': jsonEncode([
          for (final field in changed)
            {
              'name': field.name,
              'value': field.removed ? '' : field.value,
              'protected': field.removed
                  ? null
                  : field.name == 'otp'
                  ? true
                  : field.isNew
                  ? field.protected
                  : null,
              if (field.removed) 'remove': true,
            },
        ]),
      },
    );
  }
}
