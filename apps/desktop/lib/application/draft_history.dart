import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../entry_templates.dart';

class DraftFieldState {
  const DraftFieldState({
    required this.name,
    required this.protected,
    required this.value,
    required this.original,
    required this.removed,
    required this.isNew,
    bool? originalProtected,
    String? originalName,
  }) : originalProtected = originalProtected ?? protected,
       originalName = originalName ?? name;
  final String name;
  final String originalName;
  final bool protected;
  final bool originalProtected;
  final String value;
  final String original;
  final bool removed;
  final bool isNew;

  bool sameAs(DraftFieldState other) =>
      name == other.name &&
      originalName == other.originalName &&
      protected == other.protected &&
      originalProtected == other.originalProtected &&
      value == other.value &&
      original == other.original &&
      removed == other.removed &&
      isNew == other.isNew;
}

class WorkspaceDraft {
  WorkspaceDraft({
    required List<DraftFieldState> fields,
    required this.group,
    required this.template,
    required List<String> tags,
  }) : fields = List.unmodifiable(fields),
       tags = List.unmodifiable(tags);
  final List<DraftFieldState> fields;
  final String? group;
  final EntryTemplate template;
  final List<String> tags;

  bool sameAs(WorkspaceDraft other) {
    if (group != other.group ||
        template != other.template ||
        fields.length != other.fields.length ||
        tags.length != other.tags.length) {
      return false;
    }
    for (var index = 0; index < tags.length; index++) {
      if (tags[index] != other.tags[index]) return false;
    }
    for (var index = 0; index < fields.length; index++) {
      if (!fields[index].sameAs(other.fields[index])) return false;
    }
    return true;
  }
}

class DraftHistory {
  DraftHistory({
    List<WorkspaceDraft> undo = const [],
    List<WorkspaceDraft> redo = const [],
  }) : undo = List.unmodifiable(undo),
       redo = List.unmodifiable(redo);
  final List<WorkspaceDraft> undo;
  final List<WorkspaceDraft> redo;
  bool get canUndo => undo.length > 1;
  bool get canRedo => redo.isNotEmpty;
}

final draftHistoryProvider =
    NotifierProvider<DraftHistoryController, DraftHistory>(
      DraftHistoryController.new,
    );

class DraftHistoryController extends Notifier<DraftHistory> {
  Timer? _timer;
  WorkspaceDraft? _pending;

  @override
  DraftHistory build() {
    ref.onDispose(_cancelPending);
    return DraftHistory();
  }

  void _cancelPending() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }

  void reset(WorkspaceDraft draft) {
    _cancelPending();
    state = DraftHistory(undo: [draft]);
  }

  void clear() {
    _cancelPending();
    state = DraftHistory();
  }

  void _push(WorkspaceDraft draft) {
    if (state.undo.isNotEmpty && state.undo.last.sameAs(draft)) return;
    final undo = [...state.undo, draft];
    state = DraftHistory(
      undo: undo.length > 60 ? undo.sublist(undo.length - 60) : undo,
    );
  }

  void flush(WorkspaceDraft draft) {
    _cancelPending();
    _push(draft);
  }

  void record(WorkspaceDraft draft, {bool immediate = false}) {
    _cancelPending();
    if (immediate) {
      _push(draft);
      return;
    }
    if (state.undo.isNotEmpty && state.undo.last.sameAs(draft)) return;
    // A new edit branches history immediately, even before text coalescing ends.
    if (state.canRedo) state = DraftHistory(undo: state.undo);
    _pending = draft;
    _timer = Timer(const Duration(milliseconds: 350), () {
      final pending = _pending;
      _pending = null;
      _timer = null;
      if (pending != null) _push(pending);
    });
  }

  WorkspaceDraft? undo(WorkspaceDraft current) {
    flush(current);
    if (!state.canUndo) return null;
    final undo = state.undo.sublist(0, state.undo.length - 1);
    state = DraftHistory(undo: undo, redo: [...state.redo, state.undo.last]);
    return undo.last;
  }

  WorkspaceDraft? redo() {
    if (!state.canRedo) return null;
    _cancelPending();
    final draft = state.redo.last;
    state = DraftHistory(
      undo: [...state.undo, draft],
      redo: state.redo.sublist(0, state.redo.length - 1),
    );
    return draft;
  }
}
