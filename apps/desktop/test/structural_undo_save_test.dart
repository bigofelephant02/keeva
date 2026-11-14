import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/structural_undo_save.dart';

void main() {
  test(
    'failed save retries the identical receipt without repeating inverse',
    () async {
      final flow = StructuralUndoSaveCoordinator();
      var executions = 0;
      final saved = <int>[];
      var fail = true;
      Future<int> execute() async {
        executions++;
        return 8;
      }

      Future<void> save(int revision) async {
        saved.add(revision);
        if (fail) throw StateError('synthetic IO');
      }

      await expectLater(
        flow.run(isCurrent: () => true, execute: execute, save: save),
        throwsStateError,
      );
      expect(flow.pendingRevision, 8);
      fail = false;
      expect(
        await flow.run(isCurrent: () => true, execute: execute, save: save),
        true,
      );
      expect(executions, 1);
      expect(saved, [8, 8]);
    },
  );
  test('revocation before inverse does not execute or save', () async {
    var calls = 0;
    expect(
      await StructuralUndoSaveCoordinator().run(
        isCurrent: () => false,
        execute: () async {
          calls++;
          return 1;
        },
        save: (_) async {
          calls++;
        },
      ),
      false,
    );
    expect(calls, 0);
  });
  test('lock while inverse is pending cannot save its late receipt', () async {
    var current = true, saves = 0;
    final flow = StructuralUndoSaveCoordinator();
    expect(
      await flow.run(
        isCurrent: () => current,
        execute: () async {
          current = false;
          return 9;
        },
        save: (_) async {
          saves++;
        },
      ),
      false,
    );
    expect(saves, 0);
    // Core retains its accepted receipt; revocation suppresses UI/save publication.
    expect(flow.pendingRevision, 9);
  });
  test('lock while save is pending cannot acknowledge success', () async {
    var current = true;
    expect(
      await StructuralUndoSaveCoordinator().run(
        isCurrent: () => current,
        execute: () async => 4,
        save: (_) async {
          current = false;
        },
      ),
      false,
    );
  });
}
