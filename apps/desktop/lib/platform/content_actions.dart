import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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

/// Clipboard authority that must survive a delayed field read.
abstract interface class GuardedSensitiveClipboard implements SensitiveClipboard {
  Future<T?> withCopyAuthority<T extends Object>(
    Future<T> Function(bool Function() authorityIsCurrent) copy,
  );
}

class ChannelSensitiveClipboard implements SensitiveClipboard {
  const ChannelSensitiveClipboard(this.channel);
  final MethodChannel channel;

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register protected clipboard methods on newly supported hosts.
      throw UnimplementedError('Protected clipboard method $method is not registered');
    }
  }

  Future<int?> noticeSeconds() async {
    final value = await _invoke<Object>('clipboardNoticeSeconds');
    return decodeClipboardNoticeSeconds(value);
  }

  @override
  Future<void> clearOwned() async {
    requireClipboardWithdrawal(await _invoke<Object>('clearSensitiveClipboard'));
  }

  @override
  Future<bool> copy(
    String value, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
  }) async {
    final copied = await _invoke<Object>('copySensitiveText', {
      'text': value,
      if (notBeforeUnixSeconds != null) 'notBeforeUnixSeconds': notBeforeUnixSeconds,
      if (notAfterUnixSeconds != null) 'notAfterUnixSeconds': notAfterUnixSeconds,
    });
    if (copied is! bool) throw PlatformException(code: 'clipboard_invalid_reply');
    return copied;
  }
}

int? decodeClipboardNoticeSeconds(Object? value) =>
    value is int && value >= 0 ? value : null;

void requireClipboardWithdrawal(Object? reply) {
  if (reply != true) {
    throw PlatformException(
      code: 'clipboard_clear_unconfirmed',
      message: '无法确认剪贴板内容已清除。',
    );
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
  }) async {
    final Object? opened;
    try {
      opened = await channel.invokeMethod<Object>('openPreparedWebsite', {
        'host': host,
        'handle': handle,
        'epoch': epoch,
        'ticket': ticket,
      });
    } on MissingPluginException {
      // TODO: Register the one-use website launcher on newly supported hosts.
      throw UnimplementedError('Website launcher is not registered for this host');
    }
    if (opened is! bool) {
      throw PlatformException(
        code: 'website_invalid_reply',
        message: '无法确认网址是否已打开，请先查看浏览器。',
      );
    }
    return opened;
  }
}

typedef TotpQrDropTarget = Widget Function(
  ValueChanged<Future<String?> Function()> onImage,
);

/// Obtain a QR image through an explicit system interaction.
typedef TotpQrImages = ({
  Future<String?> Function() select,
  Future<String?> Function() paste,
  TotpQrDropTarget? dropTarget,
});

TotpQrImages channelTotpQrImages(MethodChannel channel, {TotpQrDropTarget? dropTarget}) {
  Future<String?> read(String method, {required bool cancellable}) async {
    final Object? payload;
    try {
      payload = await channel.invokeMethod<Object>(method);
    } on MissingPluginException {
      // TODO: Register QR image input when bringing up a new host.
      throw UnimplementedError('QR image input method $method is not registered');
    }
    if (payload == null && cancellable) return null;
    if (payload is! String || payload.isEmpty) throw PlatformException(code: 'qr_image');
    return payload;
  }

  return (
    select: () => read('selectTotpQrImage', cancellable: true),
    paste: () => read('pasteTotpQrImage', cancellable: false),
    dropTarget: dropTarget,
  );
}
