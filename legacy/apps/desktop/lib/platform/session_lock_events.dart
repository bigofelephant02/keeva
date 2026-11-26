import 'dart:async';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' show BridgeWindowLockEvent;

/// Receives the host lock stream and exposes subscription failures to callers.
Stream<BridgeWindowLockEvent> receiveSessionLockEvents(MethodChannel channel) {
  late StreamController<BridgeWindowLockEvent> events;
  var generation = 0;
  var pending = Future<void>.value();
  void deliverFailure(Object error, StackTrace stack) {
    if (error is PlatformException &&
        error.code == 'vault_revocation_unconfirmed') {
      events.add(BridgeWindowLockEvent.lockUnconfirmed);
    } else {
      events.addError(error, stack);
    }
  }

  events = StreamController<BridgeWindowLockEvent>.broadcast(
    onListen: () {
      final started = ++generation;
      bool current() => started == generation && !events.isClosed;
      pending = pending.then((_) async {
        if (!current()) return;
        channel.binaryMessenger.setMessageHandler(channel.name, (
          message,
        ) async {
          if (!current()) return null;
          if (message == null) {
            unawaited(events.close());
          } else {
            try {
              final payload = channel.codec.decodeEnvelope(message);
              if (payload != null) {
                throw PlatformException(code: 'invalid_system_lock_event');
              }
              events.add(BridgeWindowLockEvent.systemLock);
            } catch (error, stack) {
              deliverFailure(error, stack);
            }
          }
          return null;
        });
        try {
          final reply = await channel.invokeMethod<Object>('listen');
          if (reply != null && current()) {
            events.addError(
              PlatformException(code: 'invalid_system_lock_subscription'),
            );
          }
        } on MissingPluginException catch (_, stack) {
          if (current()) {
            // TODO: Register a system lock event source when bringing up a host.
            events.addError(
              UnimplementedError('System lock event source is not registered'),
              stack,
            );
          }
        } catch (error, stack) {
          if (current()) deliverFailure(error, stack);
        }
      });
    },
    onCancel: () {
      generation++;
      channel.binaryMessenger.setMessageHandler(channel.name, null);
      pending = pending.then((_) async {
        try {
          await channel.invokeMethod<void>('cancel');
        } catch (_) {
          // The host or the subscription may already be gone.
        }
      });
    },
  );
  return events.stream;
}
