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

  DraftLifecycle? _transition(Set<DraftPhase> from, DraftPhase next) =>
      from.contains(phase)
          ? DraftLifecycle(instance: instance, phase: next, creating: creating)
          : null;

  DraftLifecycle? loaded() =>
      _transition({DraftPhase.loading}, DraftPhase.editing);

  DraftLifecycle? beginSave() => _transition(
    {DraftPhase.editing, DraftPhase.staged},
    staged ? DraftPhase.stagedSaving : DraftPhase.saving,
  );

  DraftLifecycle? markStaged() =>
      _transition({DraftPhase.saving}, DraftPhase.stagedSaving);

  DraftLifecycle? endSave() => _transition(
    {DraftPhase.saving, DraftPhase.stagedSaving},
    staged ? DraftPhase.staged : DraftPhase.editing,
  );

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

  bool _update(int instance, DraftLifecycle? next) {
    if (!accepts(instance) || next == null) return false;
    state = next;
    return true;
  }

  bool loaded(int instance) => _update(instance, state.loaded());

  bool beginSave(int instance) => _update(instance, state.beginSave());

  bool markStaged(int instance) => _update(instance, state.markStaged());

  bool saveFailed(int instance) => _update(instance, state.endSave());
}
