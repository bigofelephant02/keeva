import 'dart:async';
import 'dart:typed_data';

import '../platform/platform_channel.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session_views.dart';

/// Orders per-connection IPC message decoding while letting disconnects preempt.
class LocalIpcRelay {
  LocalIpcRelay({required this.clock, required this.run});

  final BigInt Function() clock;
  final Future<List<EventView>> Function(FutureOr<ReplyView> response) run;
  final _replies = <String, Future<List<EventView>>>{};
  final _messages = <String, Future<ReplyView>>{};

  void handleEvent(LocalIpcEvent event) {
    // Messages use the worker pool in wire order. Disconnect bypasses this
    // queue so Rust can revoke an image decode that is still in flight.
    final FutureOr<ReplyView> reply = switch (event) {
      LocalIpcConnected(:final connectionId, :final peer) =>
        autofillLocalConnected(
          connectionId: connectionId,
          peer: peer,
          nowMs: clock(),
        ),
      LocalIpcMessage(:final connectionId, :final bytes) => _enqueueMessage(
        connectionId,
        bytes,
      ),
      LocalIpcDisconnected(:final connectionId) => autofillLocalDisconnected(
        connectionId: connectionId,
        nowMs: clock(),
      ),
    };
    unawaited(_deliverReply(event.connectionId, reply));
  }

  Future<ReplyView> _enqueueMessage(String connectionId, Uint8List bytes) {
    final receivedAt = clock();
    Future<ReplyView> receive() async {
      try {
        return await autofillLocalMessage(
          connectionId: connectionId,
          bytes: bytes,
          nowMs: receivedAt,
        );
      } finally {
        wipeBytes(bytes);
      }
    }

    final previous = _messages[connectionId];
    final message = previous == null
        ? receive()
        : previous.then(
            (_) => receive(),
            onError: (Object error, StackTrace stack) => receive(),
          );
    _messages[connectionId] = message;
    void release() {
      if (identical(_messages[connectionId], message)) {
        _messages.remove(connectionId);
      }
    }

    unawaited(
      message.then<void>(
        (_) => release(),
        onError: (Object error, StackTrace stack) => release(),
      ),
    );
    return message;
  }

  Future<void> _deliverReply(String id, FutureOr<ReplyView> reply) async {
    final previous = _replies[id];
    final task = run(
      previous == null
          ? reply
          : previous.then(
              (_) => reply,
              onError: (Object error, StackTrace stack) => reply,
            ),
    );
    _replies[id] = task;
    try {
      await task;
    } finally {
      if (identical(_replies[id], task)) _replies.remove(id);
    }
  }
}
