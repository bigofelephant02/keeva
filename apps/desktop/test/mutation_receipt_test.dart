import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/accepted_mutation_save.dart';
import 'package:keeplune/application/mutation_save.dart';
import 'package:keeplune/src/rust/api.dart';

BridgeSaveState accepted(int revision) => BridgeSaveState(
  epoch: BigInt.one,
  revision: BigInt.from(revision),
  savedRevision: BigInt.from(revision - 1),
  phase: BridgeSavePhase.dirty,
);

void main() {
  test('unconfirmed save authorization preserves the accepted revision and blocks retry', () async {
    final coordinator = AcceptedMutationSaveCoordinator();
    final failure = PlatformException(code: 'save_grant_unconfirmed');
    var writes = 0;
    Future<bool> run() => coordinator.run(
      isCurrent: () => true,
      execute: () async => 7,
      save: (_) async {
        writes++;
        throw failure;
      },
    );
    await expectLater(run(), throwsA(same(failure)));
    expect(coordinator.pendingRevision, 7);
    expect(coordinator.retryBlocked, isTrue);
    expect(await run(), isFalse);
    expect(writes, 1);
  });

  test('a missing mutation interface does not mark the write result uncertain', () async {
    final coordinator = MutationSaveCoordinator(
      onUnconfirmed: () => fail('No mutation was submitted'),
    );
    final error = UnimplementedError('Synthetic missing mutation interface');

    await expectLater(
      coordinator.run(
        staged: false,
        isCurrent: () => true,
        submit: () async => throw error,
        save: (_) async => fail('No mutation was accepted'),
        onStaged: (_) => fail('No mutation was accepted'),
      ),
      throwsA(same(error)),
    );
    expect(coordinator.retryBlocked, isFalse);
    expect(coordinator.receipt.pendingRevision, isNull);
  });

  test(
    'failed save retains the exact accepted revision across run calls',
    () async {
      final coordinator = MutationSaveCoordinator();
      var mutations = 0, saves = 0;
      final revisions = <int>[];
      Future<MutationSaveResult> run(bool staged) => coordinator.run(
        staged: staged,
        isCurrent: () => true,
        submit: () async {
          mutations++;
          return accepted(7);
        },
        save: (revision) async {
          revisions.add(revision);
          if (++saves == 1) throw PlatformException(code: 'core_13');
        },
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
        isCurrent: () => true,
        submit: () async {
          calls++;
          return null;
        },
        save: (_) async => fail('unconfirmed mutations must not be saved'),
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
        isCurrent: () => true,
        submit: () async {
          calls++;
          throw PlatformException(code: code);
        },
        save: (_) async => fail('unconfirmed mutations must not be saved'),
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
      isCurrent: () => current,
      submit: () async {
        mutations++;
        return accepted(11);
      },
      save: (_) async {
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
