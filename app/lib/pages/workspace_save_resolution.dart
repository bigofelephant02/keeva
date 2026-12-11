import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_save.dart';

/// Pure post-save navigation and detail-visibility resolution derived from Rust.
class PostSaveResolution {
  const PostSaveResolution({
    required this.entryId,
    required this.targetScope,
    required this.clearSearch,
    required this.clearHistory,
    required this.rememberScope,
    required this.newlyCreated,
  });

  final String entryId;
  final BrowseScopeView targetScope;
  final bool clearSearch;
  final bool clearHistory;
  final bool rememberScope;
  final bool newlyCreated;

  /// Shows the reader when an entry matched and is not a newly created single-pane item.
  bool showDetail({required bool hasSelectedEntry, required bool single}) =>
      hasSelectedEntry && !(newlyCreated && single);
}

/// Resolves post-save workspace transitions directly from Rust's [SaveEventView_Saved].
PostSaveResolution resolvePostSave({
  required SaveEventView_Saved saved,
  required BrowseScopeView currentScope,
}) => PostSaveResolution(
  entryId: saved.entryId,
  targetScope: saved.targetScope,
  clearSearch: saved.clearSearch,
  clearHistory: saved.targetScope != currentScope,
  rememberScope: saved.rememberScope,
  newlyCreated: saved.newlyCreated,
);
