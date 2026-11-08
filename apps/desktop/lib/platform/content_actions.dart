import 'package:flutter/services.dart';

/// System-owned transient content transport; no vault/session business rules.
abstract interface class SensitiveClipboard {
  Future<bool> copy(
    String value, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
  });
  Future<void> clearOwned();
}

/// Optional system clipboard authority that must survive a delayed field read.
abstract interface class GuardedSensitiveClipboard implements SensitiveClipboard {
  Future<T?> withCopyAuthority<T extends Object>(
    Future<T> Function(bool Function() authorityIsCurrent) copy,
  );
}

class ChannelSensitiveClipboard implements SensitiveClipboard {
  const ChannelSensitiveClipboard(this.channel);
  final MethodChannel channel;
  @override
  Future<void> clearOwned() => channel.invokeMethod<void>('clearSensitiveClipboard');

  @override
  Future<bool> copy(
    String value, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
  }) async =>
      await channel.invokeMethod<bool>('copySensitiveText', {
        'text': value,
        if (lifetimeSeconds != null) 'seconds': lifetimeSeconds.clamp(1, 300),
        if (notBeforeUnixSeconds != null) 'notBeforeUnixSeconds': notBeforeUnixSeconds,
        if (notAfterUnixSeconds != null) 'notAfterUnixSeconds': notAfterUnixSeconds,
      }) ==
      true;
}

class MacosSensitiveClipboard implements SensitiveClipboard {
  const MacosSensitiveClipboard(this.channel);
  final MethodChannel channel;
  @override
  Future<void> clearOwned() => channel.invokeMethod<void>('clearSensitiveClipboard');

  @override
  Future<bool> copy(
    String value, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
  }) async {
    // Existing native policy owns the expiry and exact window generation.
    final context = await channel.invokeMethod<String>('clipboardContext');
    if (context == null) return false;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final start = notBeforeUnixSeconds ?? (lifetimeSeconds == null ? null : now);
    final end = notAfterUnixSeconds ??
        (lifetimeSeconds == null ? null : now + lifetimeSeconds.clamp(1, 300));
    return await channel.invokeMethod<bool>('copyText', {
          'context': context,
          'text': value,
          if (start != null) 'notBeforeUnixSeconds': start,
          if (end != null) 'notAfterUnixSeconds': end,
        }) ==
        true;
  }
}

/// The platform consumes a one-use Rust authority. The opening handoff carries no URL through Dart.
abstract interface class EntryWebsiteLauncher {
  Future<bool> open({
    required int host,
    required int handle,
    required int epoch,
    required int ticket,
  });
}

class ChannelWebsiteLauncher implements EntryWebsiteLauncher {
  const ChannelWebsiteLauncher(this.channel);
  final MethodChannel channel;
  @override
  Future<bool> open({
    required int host,
    required int handle,
    required int epoch,
    required int ticket,
  }) async =>
      await channel.invokeMethod<bool>('openPreparedWebsite', {
        'host': host,
        'handle': handle,
        'epoch': epoch,
        'ticket': ticket,
      }) ==
      true;
}

/// The macOS engine already owns its host handle and checks the window generation.
class MacosWebsiteLauncher implements EntryWebsiteLauncher {
  const MacosWebsiteLauncher(this.channel);
  final MethodChannel channel;

  @override
  Future<bool> open({
    required int host,
    required int handle,
    required int epoch,
    required int ticket,
  }) async =>
      await channel.invokeMethod<bool>('openPreparedWebsite', {
        'handle': handle,
        'epoch': epoch,
        'launchToken': ticket,
      }) ==
      true;
}
