import 'dart:async';

import 'package:flutter/services.dart';

/// Receives the host lock stream and exposes subscription failures to callers.
Stream<Object?> receiveSessionLockEvents(MethodChannel channel) {
  late StreamController<Object?> events;
  var generation = 0;
  var pending = Future<void>.value();

  events = StreamController<Object?>.broadcast(
    onListen: () {
      final started = ++generation;
      bool current() => started == generation && !events.isClosed;
      pending = pending.then((_) async {
        if (!current()) return;
        channel.binaryMessenger.setMessageHandler(channel.name, (message) async {
          if (!current()) return null;
          if (message == null) {
            unawaited(events.close());
          } else {
            try {
              events.add(channel.codec.decodeEnvelope(message));
            } catch (error, stack) {
              events.addError(error, stack);
            }
          }
          return null;
        });
        try {
          await channel.invokeMethod<void>('listen');
        } on MissingPluginException catch (_, stack) {
          if (current()) {
            // TODO: Register a system lock event source when bringing up a host.
            events.addError(UnimplementedError('System lock event source is not registered'), stack);
          }
        } catch (error, stack) {
          if (current()) events.addError(error, stack);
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
