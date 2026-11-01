import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/reconcile_output.dart';

void main() {
  test('lost create ACK reconciles once without repeating create', () async {
    final calls = <bool>[];
    final result = await runOutputWithReconciliation(
      run: (check) async {
        calls.add(check);
        if (!check) throw PlatformException(code: 'save_as_pending');
        return 'created';
      },
      reconcile: false,
      isCurrent: () => true,
    );
    expect(result, 'created');
    expect(calls, [false, true]);
  });
  test('absence returns authority result without another write', () async {
    final calls = <bool>[];
    expect(
      await runOutputWithReconciliation(
        run: (check) async {
          calls.add(check);
          if (!check) throw PlatformException(code: 'save_as_pending');
          return 'ready';
        },
        reconcile: false,
        isCurrent: () => true,
      ),
      'ready',
    );
    expect(calls, [false, true]);
  });
  test('failed check propagates and does not recurse', () async {
    final calls = <bool>[];
    await expectLater(
      runOutputWithReconciliation<String>(
        run: (check) async {
          calls.add(check);
          throw PlatformException(
            code: check ? 'check_failed' : 'create_failed',
          );
        },
        reconcile: false,
        isCurrent: () => true,
      ),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'check_failed'),
      ),
    );
    expect(calls, [false, true]);
  });
  for (final code in ['core_4', 'saved_not_opened', 'cancelled', 'canceled']) {
    test('$code does not attempt reconciliation', () async {
      var count = 0;
      await expectLater(
        runOutputWithReconciliation<String>(
          run: (_) async {
            count++;
            throw PlatformException(code: code);
          },
          reconcile: false,
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(count, 1);
    });
  }
  test('lock after late check blocks completion', () async {
    var current = true;
    final pending = Completer<String>();
    var calls = 0;
    final result = runOutputWithReconciliation(
      run: (check) async {
        calls++;
        if (!check) throw PlatformException(code: 'pending');
        return pending.future;
      },
      reconcile: false,
      isCurrent: () => current,
    );
    await Future<void>.delayed(Duration.zero);
    current = false;
    pending.complete('created');
    await expectLater(
      result,
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(calls, 2);
  });
  test('explicit failed check is never repeated automatically', () async {
    var count = 0;
    await expectLater(
      runOutputWithReconciliation<String>(
        run: (_) async {
          count++;
          throw PlatformException(code: 'pending');
        },
        reconcile: true,
        isCurrent: () => true,
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(count, 1);
  });
}
