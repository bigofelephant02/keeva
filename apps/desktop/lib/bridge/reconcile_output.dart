import 'package:flutter/services.dart';

/// After an unconfirmed create, inspect the same Rust request once. This never
/// obtains a new scope or repeats creation. An explicit retry first reconciles;
/// only a verified missing output may be created once within that retry intent.
Future<T> runOutputWithReconciliation<T>({
  required Future<T> Function(bool reconcile) run,
  required bool reconcile,
  required bool Function() isCurrent,
  bool explicitRetry = false,
  bool Function(T result)? readyToCreate,
}) async {
  void checkCurrent() {
    if (!isCurrent()) throw PlatformException(code: 'core_4');
  }

  checkCurrent();
  if (explicitRetry) {
    final checked = await run(true);
    checkCurrent();
    if (readyToCreate?.call(checked) != true) return checked;
    return runOutputWithReconciliation(
      run: run,
      reconcile: false,
      isCurrent: isCurrent,
    );
  }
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
