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
  int? lifetime,
  int? notBefore,
  int? notAfter,
});

abstract interface class _ClipboardTransport {
  bool get refreshAfterClear;
  Future<int?> noticeSeconds();
  FutureOr<Object?> context(int revision);
  Future<void> clearOwned();
  Future<bool> copy(String context, String text, _ClipboardWriteWindow window);
}

class _NativeClipboardTransport implements _ClipboardTransport {
  _NativeClipboardTransport(this.channel);
  final MethodChannel channel;

  @override
  Future<int?> noticeSeconds() => channel.invokeMethod<int>('clipboardNoticeSeconds');

  @override
  bool get refreshAfterClear => false;

  @override
  Future<Object?> context(int revision) =>
      channel.invokeMethod<Object>('clipboardContext');

  @override
  Future<void> clearOwned() async {
    requireClipboardWithdrawal(
      await channel.invokeMethod<Object>('clearSensitiveClipboard'),
    );
  }

  @override
  Future<bool> copy(String context, String text, _ClipboardWriteWindow window) async =>
      await channel.invokeMethod<Object>('copyText', {
        'context': context,
        'text': text,
        if (window.lifetime != null) 'seconds': window.lifetime,
        if (window.notBefore != null) 'notBeforeUnixSeconds': window.notBefore,
        if (window.notAfter != null) 'notAfterUnixSeconds': window.notAfter,
      }) == true;
}

class _LocalClipboardTransport implements _ClipboardTransport {
  _LocalClipboardTransport(this.transport);
  final SensitiveClipboard transport;

  @override
  Future<int?> noticeSeconds() {
    final clipboard = transport;
    if (clipboard is ChannelSensitiveClipboard) return clipboard.noticeSeconds();
    return Future.value();
  }

  @override
  bool get refreshAfterClear => true;

  @override
  String context(int revision) => 'clipboard-generation-$revision';

  @override
  Future<void> clearOwned() => transport.clearOwned();

  @override
  Future<bool> copy(String context, String text, _ClipboardWriteWindow window) =>
      transport.copy(
        text,
        lifetimeSeconds: window.lifetime,
        notBeforeUnixSeconds: window.notBefore,
        notAfterUnixSeconds: window.notAfter,
      );
}

// Captures a Native platform generation at each synchronous copy gesture. No
// vault projection, session authority or copied text is retained in this relay.
class ClipboardRelay implements GuardedSensitiveClipboard, ClipboardContext, InputPrivacyContext {
  ClipboardRelay(MethodChannel channel)
    : _transport = _NativeClipboardTransport(channel);
  ClipboardRelay.forTransport(SensitiveClipboard transport)
    : _transport = _LocalClipboardTransport(transport),
      _context = 'clipboard-generation-0';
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

  void _refreshNotice(ClipboardCopySource? source) {
    final generation = ++_noticeGeneration;
    _noticeTimer?.cancel();
    Future<void> poll() async {
      int? seconds;
      try {
        seconds = await _transport.noticeSeconds();
      } on Exception {
        // The notice can only display a confirmed platform state.
      } on UnimplementedError {
        // Clipboard status is optional for transports outside the product.
      }
      if (generation != _noticeGeneration) return;
      _notice.value = seconds == null
          ? null
          : (seconds: seconds, source: seconds == 0 ? null : source);
      if (seconds == null) return;
      _noticeTimer = seconds == 0
          ? Timer(const Duration(seconds: 2), _stopNotice)
          : Timer(const Duration(milliseconds: 250), () => unawaited(poll()));
    }
    unawaited(poll());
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
      final read = _transport.context(revision);
      final context = read is Future<Object?> ? await read : read;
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
    final started = revision;
    try {
      try {
        await _transport.clearOwned();
      } finally {
        if (_transport.refreshAfterClear && started == revision) await refresh();
      }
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
      final now = clock.now().millisecondsSinceEpoch ~/ 1000;
      final usesLifetime = lifetimeSeconds != null &&
          notBeforeUnixSeconds == null &&
          notAfterUnixSeconds == null;
      if (usesLifetime) {
        notBeforeUnixSeconds = now;
        notAfterUnixSeconds = now + lifetimeSeconds.clamp(1, 300);
      }
      final hasWindow =
          notBeforeUnixSeconds != null || notAfterUnixSeconds != null;
      final windowValid =
          !hasWindow ||
          (notBeforeUnixSeconds != null &&
              notAfterUnixSeconds != null &&
              notBeforeUnixSeconds >= 0 &&
              notAfterUnixSeconds > notBeforeUnixSeconds &&
              now >= notBeforeUnixSeconds &&
              now < notAfterUnixSeconds);
      if (context != null &&
          windowValid &&
          text.length <= 1024 * 1024 &&
          utf8.encode(text).length <= 1024 * 1024) {
        copied = await _transport.copy(context, text, (
          lifetime: lifetimeSeconds,
          notBefore: notBeforeUnixSeconds,
          notAfter: notAfterUnixSeconds,
        ));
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
