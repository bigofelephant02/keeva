import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Presentation lifecycle; staged means Rust has accepted the candidate, while
/// its disk save still requires success. It never owns a vault or credentials.
enum DraftPhase { closed, loading, editing, saving, stagedSaving, staged }

class DraftLifecycle {
  const DraftLifecycle({
    this.instance = 0,
    this.phase = DraftPhase.closed,
    this.creating = false,
  });
  final int instance;
  final DraftPhase phase;
  final bool creating;
  bool get open => phase != DraftPhase.closed;
  bool get loading => phase == DraftPhase.loading;
  bool get saving =>
      phase == DraftPhase.saving || phase == DraftPhase.stagedSaving;
  bool get staged =>
      phase == DraftPhase.staged || phase == DraftPhase.stagedSaving;
}

final draftLifecycleProvider =
    NotifierProvider<DraftLifecycleController, DraftLifecycle>(
      DraftLifecycleController.new,
    );

class DraftLifecycleController extends Notifier<DraftLifecycle> {
  @override
  DraftLifecycle build() => const DraftLifecycle();

  bool accepts(int instance) => state.open && state.instance == instance;

  int begin({required bool creating}) {
    state = DraftLifecycle(
      instance: state.instance + 1,
      phase: creating ? DraftPhase.editing : DraftPhase.loading,
      creating: creating,
    );
    return state.instance;
  }

  void close() {
    state = DraftLifecycle(instance: state.instance + 1);
  }

  bool _transition(int instance, Set<DraftPhase> from, DraftPhase to) {
    if (!accepts(instance) || !from.contains(state.phase)) return false;
    state = DraftLifecycle(
      instance: instance,
      phase: to,
      creating: state.creating,
    );
    return true;
  }

  bool loaded(int instance) =>
      _transition(instance, {DraftPhase.loading}, DraftPhase.editing);

  bool beginSave(int instance) {
    final phase = state.staged ? DraftPhase.stagedSaving : DraftPhase.saving;
    return _transition(instance, {
      DraftPhase.editing,
      DraftPhase.staged,
    }, phase);
  }

  bool markStaged(int instance) =>
      _transition(instance, {DraftPhase.saving}, DraftPhase.stagedSaving);

  bool saveFailed(int instance) {
    final phase = state.staged ? DraftPhase.staged : DraftPhase.editing;
    return _transition(instance, {
      DraftPhase.saving,
      DraftPhase.stagedSaving,
    }, phase);
  }
}
