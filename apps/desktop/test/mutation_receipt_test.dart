import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/mutation_save.dart';

void main() {
  test(
    'failed save retains the exact accepted revision across run calls',
    () async {
      final coordinator = MutationSaveCoordinator();
      var mutations = 0, saves = 0;
      final revisions = <Object?>[];
      Future<Map<String, dynamic>?> invoke(
        String method,
        Map<String, dynamic> args,
      ) async {
        if (method == 'mutate') {
          mutations++;
          return {'dirty': true, 'revision': 7};
        }
        revisions.add(args['expectedRevision']);
        if (++saves == 1) throw PlatformException(code: 'core_13');
        return {'dirty': false};
      }

      Future<MutationSaveResult> run(bool staged) => coordinator.run(
        staged: staged,
        method: 'mutate',
        arguments: const {},
        isCurrent: () => true,
        invoke: invoke,
        onStaged: (_) {},
      );
      await expectLater(run(false), throwsA(isA<PlatformException>()));
      expect(await run(true), MutationSaveResult.saved);
      expect(mutations, 1);
      expect(revisions, [7, 7]);
    },
  );
  test(
    'an unconfirmed mutation cannot be resent by a second confirmation',
    () async {
      final coordinator = MutationSaveCoordinator();
      var calls = 0;
      Future<MutationSaveResult> run() => coordinator.run(
        staged: false,
        method: 'mutate',
        arguments: const {},
        isCurrent: () => true,
        invoke: (method, args) async {
          calls++;
          return null;
        },
        onStaged: (_) {},
      );
      expect(await run(), MutationSaveResult.editUnconfirmed);
      expect(await run(), MutationSaveResult.editUnconfirmed);
      expect(calls, 1);
    },
  );
  test('uncertain acceptance blocks mutation replay but validation failure allows correction', () async {
    for (final code in ['core_15', 'core_255', 'core_1']) {
      final coordinator = MutationSaveCoordinator();
      var calls = 0;
      Future<MutationSaveResult> run() => coordinator.run(
        staged: false,
        method: 'mutate',
        arguments: const {},
        isCurrent: () => true,
        invoke: (method, args) async {
          calls++;
          throw PlatformException(code: code);
        },
        onStaged: (_) {},
      );
      await expectLater(run(), throwsA(isA<PlatformException>()));
      if (code != 'core_1')
        expect(await run(), MutationSaveResult.editUnconfirmed);
      else
        await expectLater(run(), throwsA(isA<PlatformException>()));
      expect(calls, code != 'core_1' ? 1 : 2);
    }
  });
  test('a retired interaction never saves its accepted receipt into a replacement session', () async {
    final coordinator = MutationSaveCoordinator();
    var current = true, mutations = 0, saves = 0;
    Future<MutationSaveResult> run(bool staged) => coordinator.run(
      staged: staged,
      method: 'mutate',
      arguments: const {},
      isCurrent: () => current,
      invoke: (method, args) async {
        if (method == 'mutate') {
          mutations++;
          return {'dirty': true, 'revision': 11};
        }
        saves++;
        throw PlatformException(code: 'core_13');
      },
      onStaged: (_) {},
    );
    await expectLater(run(false), throwsA(isA<PlatformException>()));
    current = false;
    expect(await run(true), MutationSaveResult.revoked);
    expect(mutations, 1);
    expect(saves, 1);
  });
}
