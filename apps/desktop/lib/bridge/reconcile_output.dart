import 'package:flutter/services.dart';

/// After an unconfirmed create, inspect the same Rust request once. This never
/// obtains a new scope or repeats creation; absence still requires user consent.
Future<T> runOutputWithReconciliation<T>({
  required Future<T> Function(bool reconcile) run,
  required bool reconcile,
  required bool Function() isCurrent,
}) async {
  void checkCurrent() {
    if (!isCurrent()) throw PlatformException(code: 'core_4');
  }

  checkCurrent();
  try {
    final result = await run(reconcile);
    checkCurrent();
    return result;
  } on PlatformException catch (error) {
    checkCurrent();
    if (reconcile ||
        error.code == 'core_4' ||
        error.code == 'saved_not_opened' ||
        error.code == 'cancelled' ||
        error.code == 'canceled') {
      rethrow;
    }
    final result = await run(true);
    checkCurrent();
    return result;
  }
}

/// Finish only an already verified output. One retry uses the caller's same
/// request and capabilities; it never authenticates, creates, or selects a path.
Future<void> finishOutputWithRetry({
  required Future<void> Function() finish,
  required bool Function() isCurrent,
}) async {
  void checkCurrent() {
    if (!isCurrent()) throw PlatformException(code: 'core_4');
  }

  checkCurrent();
  try {
    await finish();
    checkCurrent();
  } on PlatformException catch (error) {
    checkCurrent();
    if ({
      'core_2',
      'core_3',
      'core_4',
      'stale',
      'closed',
      'locked',
      'saved_not_opened',
      'cancelled',
      'canceled',
    }.contains(error.code)) {
      rethrow;
    }
    await finish();
    checkCurrent();
  }
}
