import '../src/rust/api.dart'
    show
        clipboardAcceptsTextBytes,
        clipboardCleared,
        clipboardForget,
        clipboardDue,
        clipboardRemaining,
        clipboardWritten,
        prepareClipboardWindow;
import 'content_actions.dart';
import 'secure_input_access.dart' show InputPrivacyContext;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Window-scoped authority for native clipboard and editing events.
abstract interface class ClipboardContext {
  set onFailure(VoidCallback? callback);
  bool accepts(Object? context);
  void invalidate();
  Future<void> refresh();
}

typedef ClipboardCopySource = ({String? entry, String field});
typedef ClipboardNotice = ({int seconds, ClipboardCopySource? source});

typedef _ClipboardWriteWindow = ({
  int? notBefore,
  int? notAfter,
});

class _ClipboardTransport {
  _ClipboardTransport(this.channel);
  final MethodChannel channel;

  /// Clears only the claim named by this opaque token (platform capability).
  Future<({bool done, bool wasOwned})> clearIfToken(String token) async {
    final reply = await channel.invokeMethod<Object>('clearClipboardIfToken', {'token': token});
    if (reply is! Map) return (done: false, wasOwned: false);
    return (done: reply['done'] == true, wasOwned: reply['wasOwned'] == true);
  }

  Future<Object?> context() =>
      channel.invokeMethod<Object>('clipboardContext');

  Future<void> clearOwned() async {
    requireClipboardWithdrawal(
      await channel.invokeMethod<Object>('clearSensitiveClipboard'),
    );
  }

  /// Returns the platform's opaque ownership token, or null if not written.
  Future<String?> copy(String context, String text, _ClipboardWriteWindow window) async {
    final token = await channel.invokeMethod<Object>('copyText', {
      'context': context,
      'text': text,
      if (window.notBefore != null) 'notBeforeUnixSeconds': window.notBefore,
      if (window.notAfter != null) 'notAfterUnixSeconds': window.notAfter,
    });
    return token is String && token.isNotEmpty ? token : null;
  }
}

// Captures a Native platform generation at each synchronous copy gesture. No
// vault projection, session authority or copied text is retained in this relay.
class ClipboardRelay implements GuardedSensitiveClipboard, ClipboardContext, InputPrivacyContext {
  ClipboardRelay(MethodChannel channel)
    : _transport = _ClipboardTransport(channel);
  final _ClipboardTransport _transport;
  final _notice = ValueNotifier<ClipboardNotice?>(null);
  ValueListenable<ClipboardNotice?> get notice => _notice;
  Timer? _noticeTimer;
  int _noticeGeneration = 0;

  void _stopNotice() {
    _noticeGeneration++;
    _noticeTimer?.cancel();
    _notice.value = null;
  }

  static BigInt _now() => BigInt.from(clock.now().millisecondsSinceEpoch ~/ 1000);

  /// Rust owns the deadline. The UI only wakes up, asks Rust what is due,
  /// and asks the platform to clear that exact token.
  void _refreshNotice(ClipboardCopySource? source) {
    final generation = ++_noticeGeneration;
    _noticeTimer?.cancel();
    Future<void> tick() async {
      if (generation != _noticeGeneration) return;
      final due = clipboardDue(now: _now());
      if (due != null) {
        try {
          final outcome = await _transport.clearIfToken(due);
          if (outcome.done) {
            clipboardCleared(token: due, ownedByUs: outcome.wasOwned, now: _now());
          }
        } on MissingPluginException {
          // TODO: Register clearClipboardIfToken when bringing up a new host.
          throw UnimplementedError('Protected clipboard clearing is not registered for this host');
        } on Exception {
          // Still due in Rust; the next tick retries the exact token.
        }
      }
      if (generation != _noticeGeneration) return;
      final seconds = clipboardRemaining(now: _now())?.toInt();
      _notice.value = seconds == null ? null : (seconds: seconds, source: source);
      if (seconds == null) return;
      _noticeTimer = Timer(const Duration(milliseconds: 250), () => unawaited(tick()));
    }
    unawaited(tick());
  }

  String? _context;
  bool _contextProviderMissing = false;
  int _revision = 0;
  Future<void>? _refreshing;
  @override
  VoidCallback? onFailure;
  @override
  int get revision => _revision;
  @override
  Future<String?> contextForInput() async {
    final started = _revision;
    if (_context == null) await refresh();
    if (started != _revision) return null;
    _requireContextProvider();
    final context = _context;
    if (context == null) {
      throw PlatformException(
        code: 'clipboard_context_unavailable',
        message: '无法取得剪贴板授权，请重试。',
      );
    }
    return context;
  }

  @override
  bool accepts(Object? context) => _context != null && _context == context;
  @override
  void invalidate() {
    _revision++;
    _refreshing = null;
    _context = null;
    _contextProviderMissing = false;
  }

  @override
  Future<void> refresh() {
    final pending = _refreshing;
    if (pending != null) return pending;
    late final Future<void> request;
    request = _refresh(_revision).whenComplete(() {
      if (identical(_refreshing, request)) _refreshing = null;
    });
    return _refreshing = request;
  }

  Future<void> _refresh(int revision) async {
    bool current() => revision == _revision;
    try {
      final context = await _transport.context();
      if (current()) {
        _context = context is String && context.isNotEmpty ? context : null;
        _contextProviderMissing = false;
      }
    } on MissingPluginException {
      if (current()) {
        _context = null;
        _contextProviderMissing = true;
      }
    } on Exception {
      if (current()) {
        _context = null;
        _contextProviderMissing = false;
      }
    }
  }

  void _requireContextProvider() {
    if (_contextProviderMissing) {
      // TODO: Register a clipboard context provider on native clipboard hosts.
      throw UnimplementedError('Protected clipboard context is not registered for this host');
    }
  }

  @override
  Future<T?> withCopyAuthority<T extends Object>(
    Future<T> Function(bool Function() authorityIsCurrent) copy,
  ) async {
    final started = revision;
    final context = await contextForInput();
    bool current() => started == revision && accepts(context);
    if (!current()) return null;
    final result = await copy(current);
    return current() ? result : null;
  }

  @override
  Future<void> clearOwned() async {
    _stopNotice();
    invalidate();
    clipboardForget();
    try {
      await _transport.clearOwned();
    } on MissingPluginException {
      // TODO: Register protected clipboard revocation on the host.
      throw UnimplementedError('Protected clipboard revocation is not registered for this host');
    }
  }

  @override
  Future<bool> copy(
    String text, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
    ClipboardCopySource? noticeSource,
  }) async {
    _requireContextProvider();
    final revision = _revision, context = _context;
    bool copied = false;
    try {
      if (context != null &&
          clipboardAcceptsTextBytes(bytes: text.length) &&
          clipboardAcceptsTextBytes(bytes: utf8.encode(text).length)) {
        final window = prepareClipboardWindow(
          now: BigInt.from(clock.now().millisecondsSinceEpoch ~/ 1000),
          lifetime: lifetimeSeconds,
          notBefore: notBeforeUnixSeconds == null ? null : BigInt.from(notBeforeUnixSeconds),
          notAfter: notAfterUnixSeconds == null ? null : BigInt.from(notAfterUnixSeconds),
        );
        final token = await _transport.copy(context, text, (
          notBefore: window.notBefore.toInt(),
          notAfter: window.notAfter.toInt(),
        ));
        copied = token != null && clipboardWritten(token: token, notAfter: window.notAfter);
        if (revision != _revision) copied = false;
      }
    } on MissingPluginException {
      // TODO: Register protected clipboard writes when bringing up a new host.
      throw UnimplementedError('Protected clipboard writes are not registered for this host');
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      /* Report a task-level failure without serializing the value. */
    }
    if (copied) _refreshNotice(noticeSource);
    if (!copied && revision == _revision) onFailure?.call();
    return copied;
  }
}

class ProtectedClipboardBinding extends WidgetsFlutterBinding {
  ProtectedClipboardBinding(this.clipboard, {required this.readLifetime});

  final GuardedSensitiveClipboard? Function() clipboard;
  final Future<int> Function() readLifetime;

  @override
  BinaryMessenger createBinaryMessenger() => ClipboardPolicyMessenger(
    super.createBinaryMessenger(),
    (text) async {
      final access = clipboard();
      if (access == null) {
        // TODO: Provide a protected clipboard adapter on remaining hosts.
        throw UnimplementedError('Protected clipboard is not configured for this host');
      }
      return await access.withCopyAuthority((current) async {
        final seconds = await readLifetime();
        return current() && await access.copy(text, lifetimeSeconds: seconds);
      }) == true;
    },
  );
}

class ClipboardPolicyMessenger implements BinaryMessenger {
  ClipboardPolicyMessenger(this.delegate, this.copy);
  final BinaryMessenger delegate;
  final Future<bool> Function(String) copy;
  static const _codec = JSONMethodCodec();
  @override
  Future<ByteData?> send(String channel, ByteData? message) async {
    if (channel == 'flutter/platform' && message != null) {
      final call = _codec.decodeMethodCall(message);
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments;
        if (arguments is! Map || arguments['text'] is! String) {
          return _codec.encodeErrorEnvelope(code: 'clipboard_invalid');
        }
        if (!await copy(arguments['text'] as String)) {
          return _codec.encodeErrorEnvelope(
            code: 'clipboard_unavailable',
            message: '无法复制到剪贴板，请重试。',
          );
        }
        return _codec.encodeSuccessEnvelope(null);
      }
    }
    return delegate.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      delegate.setMessageHandler(channel, handler);
  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) {
    // Preserve the deprecated BinaryMessenger compatibility entry unchanged.
    // ignore: deprecated_member_use
    return delegate.handlePlatformMessage(channel, data, callback);
  }
}
