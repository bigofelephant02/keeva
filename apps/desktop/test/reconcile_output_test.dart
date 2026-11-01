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
  for (final checked in ['ready', 'created', 'foreign']) {
    test(
      'one explicit retry checks before deciding to create: $checked',
      () async {
        final calls = <bool>[];
        final value = await runOutputWithReconciliation(
          run: (check) async {
            calls.add(check);
            return check ? checked : 'created';
          },
          reconcile: false,
          explicitRetry: true,
          readyToCreate: (value) => value == 'ready',
          isCurrent: () => true,
        );
        expect(calls, checked == 'ready' ? [true, false] : [true]);
        expect(value, checked == 'ready' ? 'created' : checked);
      },
    );
  }
  for (final failure in ['pending', 'core_4', 'cancelled']) {
    test('failed explicit retry check never creates: $failure', () async {
      final calls = <bool>[];
      await expectLater(
        runOutputWithReconciliation<String>(
          run: (check) async {
            calls.add(check);
            throw PlatformException(code: failure);
          },
          reconcile: false,
          explicitRetry: true,
          readyToCreate: (value) => value == 'ready',
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, [true]);
    });
  }
  test('lock after missing result prevents retry creation', () async {
    var current = true;
    final calls = <bool>[];
    await expectLater(
      runOutputWithReconciliation(
        run: (check) async {
          calls.add(check);
          current = false;
          return 'ready';
        },
        reconcile: false,
        explicitRetry: true,
        readyToCreate: (value) => value == 'ready',
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, [true]);
  });
  for (final afterCreate in ['created', 'ready', 'unknown']) {
    test(
      'explicit retry create ACK loss checks once without a second write: $afterCreate',
      () async {
        final calls = <bool>[];
        final result = runOutputWithReconciliation(
          run: (check) async {
            calls.add(check);
            if (!check) throw PlatformException(code: 'pending');
            if (calls.length == 1) return 'ready';
            if (afterCreate == 'unknown')
              throw PlatformException(code: 'pending');
            return afterCreate;
          },
          reconcile: false,
          explicitRetry: true,
          readyToCreate: (value) => value == 'ready',
          isCurrent: () => true,
        );
        if (afterCreate == 'unknown') {
          await expectLater(result, throwsA(isA<PlatformException>()));
        } else {
          expect(await result, afterCreate);
        }
        expect(calls, [true, false, true]);
      },
    );
  }
  test('already verified output finishes once on ordinary success', () async {
    var calls = 0;
    await finishOutputWithRetry(
      finish: () async {
        calls++;
      },
      isCurrent: () => true,
    );
    expect(calls, 1);
  });
  for (final code in ['save_as_pending', 'file_access']) {
    test(
      'transient finish $code retries the same closure once without user action',
      () async {
        var calls = 0;
        await finishOutputWithRetry(
          finish: () async {
            calls++;
            if (calls == 1) throw PlatformException(code: code);
          },
          isCurrent: () => true,
        );
        expect(calls, 2);
      },
    );
  }
  test(
    'persistent finish failure is surfaced after exactly one retry',
    () async {
      var calls = 0;
      await expectLater(
        finishOutputWithRetry(
          finish: () async {
            calls++;
            throw PlatformException(code: calls == 1 ? 'first' : 'second');
          },
          isCurrent: () => true,
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'second'),
        ),
      );
      expect(calls, 2);
    },
  );
  for (final code in [
    'core_2',
    'core_3',
    'core_4',
    'stale',
    'closed',
    'locked',
    'saved_not_opened',
    'cancelled',
    'canceled',
  ]) {
    test('terminal finish $code is never retried', () async {
      var calls = 0;
      await expectLater(
        finishOutputWithRetry(
          finish: () async {
            calls++;
            throw PlatformException(code: code);
          },
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, 1);
    });
  }
  test('a stale intent cannot begin completion', () async {
    var calls = 0;
    await expectLater(
      finishOutputWithRetry(
        finish: () async {
          calls++;
        },
        isCurrent: () => false,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(calls, 0);
  });
  test('lock after a failed completion prevents its automatic retry', () async {
    var calls = 0;
    var current = true;
    await expectLater(
      finishOutputWithRetry(
        finish: () async {
          calls++;
          current = false;
          throw PlatformException(code: 'save_as_pending');
        },
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(calls, 1);
  });
  test(
    'late second completion after lock cannot publish a successful result',
    () async {
      var calls = 0;
      var current = true;
      final pending = Completer<void>();
      final result = finishOutputWithRetry(
        finish: () async {
          calls++;
          if (calls == 1) throw PlatformException(code: 'save_as_pending');
          await pending.future;
        },
        isCurrent: () => current,
      );
      await Future<void>.delayed(Duration.zero);
      current = false;
      pending.complete();
      await expectLater(
        result,
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
        ),
      );
      expect(calls, 2);
    },
  );
  test(
    'programming errors are not treated as retryable completion failures',
    () async {
      var calls = 0;
      await expectLater(
        finishOutputWithRetry(
          finish: () async {
            calls++;
            throw StateError('not a normalized transport error');
          },
          isCurrent: () => true,
        ),
        throwsA(isA<StateError>()),
      );
      expect(calls, 1);
    },
  );
}
