import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

typedef AttachmentExportScope = ({
  int host,
  int handle,
  int epoch,
  int registration,
  Future<void> Function() release,
});

/// Selects a destination and lends its create-only authority to Rust.
abstract interface class AttachmentExportAccess {
  Future<AttachmentExportScope?> open(
    BridgeUnlockState session,
    String suggestedName,
  );

}

class ChannelAttachmentExportAccess implements AttachmentExportAccess {
  const ChannelAttachmentExportAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<AttachmentExportScope?> open(
    BridgeUnlockState session,
    String suggestedName,
  ) async {
    final Object? scope;
    try {
      scope = await channel.invokeMethod<Object>(
        'prepareAttachmentExportScope',
        {
          'host': session.host,
          'handle': session.handle,
          'epoch': session.epoch,
          'selection': session.selection,
          'suggestedName': _outputSuggestion(suggestedName),
        },
      );
    } on MissingPluginException {
      // TODO: Register the attachment output provider on newly supported hosts.
      throw UnimplementedError('Attachment export provider is not registered for this host');
    }
    if (scope == null) return null;
    if (scope is! Map) throw _invalidScope();
    final registration = scope['registration'];
    if (registration is! int || registration <= 0 ||
        registration > 0x7fffffffffffffff) {
      throw _invalidScope();
    }
    final host = scope['host'], handle = scope['handle'], epoch = scope['epoch'];
    Future<void> release() => _close(session.host, registration);
    if (host is! int || handle is! int || epoch is! int) {
      await release();
      throw _invalidScope();
    }
    return (
      host: host, handle: handle, epoch: epoch,
      registration: registration, release: release,
    );
  }

  PlatformException _invalidScope() => PlatformException(
    code: 'core_1',
    message: '无法确认导出文件授权，请重新选择位置',
  );

  Future<void> _close(int host, int registration) async {
    try {
      final closed = await channel.invokeMethod<Object>('closeAttachmentExportScope', {
        'host': host,
        'registration': registration,
      });
      // False is a valid acknowledgement for an already retired scope.
      if (closed is! bool) {
        throw PlatformException(
          code: 'file_access',
          message: '无法确认附件导出授权已撤销',
        );
      }
    } on MissingPluginException {
      // TODO: Register attachment output scope withdrawal on newly supported hosts.
      throw UnimplementedError('Attachment export scope withdrawal is not registered for this host');
    }
  }
}

String _outputSuggestion(String name) {
  final output = StringBuffer();
  var bytes = 0;
  for (final rune in name.runes) {
    final safe = rune == 0x2f || rune == 0x5c || rune < 0x20 || rune == 0x7f
        ? 0x5f
        : rune;
    final width = switch (safe) {
      < 0x80 => 1,
      < 0x800 => 2,
      < 0x10000 => 3,
      _ => 4,
    };
    if (bytes + width > 255) break;
    output.writeCharCode(safe);
    bytes += width;
  }
  final suggested = output.toString();
  return suggested.isEmpty || suggested == '.' || suggested == '..'
      ? '附件'
      : suggested;
}
