import 'draft_history.dart';

/// The user's proposed draft. Rust computes its delta against the bound revision.
class DraftSubmission {
  DraftSubmission({
    required this.draft,
    required this.id,
    required List<String> attachmentTokens,
    required List<String> removedAttachments,
  }) : attachmentTokens = List.unmodifiable(attachmentTokens),
       removedAttachments = List.unmodifiable(removedAttachments);

  final WorkspaceDraft draft;
  final String? id;
  final List<String> attachmentTokens, removedAttachments;
}
