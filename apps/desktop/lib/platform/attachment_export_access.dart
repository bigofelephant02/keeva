import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

typedef AttachmentExportScope = ({
  int host,
  int handle,
  int epoch,
  int registration,
});

/// Selects a destination and lends its create-only authority to Rust.
abstract interface class AttachmentExportAccess {
  Future<AttachmentExportScope?> open(
    BridgeUnlockState session,
    String suggestedName,
  );

  Future<void> close(int host, int registration);
}

class ChannelAttachmentExportAccess implements AttachmentExportAccess {
  const ChannelAttachmentExportAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<AttachmentExportScope?> open(
    BridgeUnlockState session,
    String suggestedName,
  ) async {
    final Map<String, dynamic>? scope;
    try {
      scope = await channel.invokeMapMethod<String, dynamic>(
        'prepareAttachmentExportScope',
        {
          'host': session.host,
          'handle': session.handle,
          'epoch': session.epoch,
          'selection': session.selection,
          'suggestedName': suggestedName,
        },
      );
    } on MissingPluginException {
      // TODO: Register the attachment output provider on newly supported hosts.
      throw UnimplementedError('Attachment export provider is not registered for this host');
    }
    if (scope == null) return null;
    final registration = scope['registration'];
    if (registration is! int || registration <= 0 ||
        registration > 0x7fffffffffffffff) {
      throw PlatformException(
        code: 'core_1',
        message: '无法确认导出文件授权，请重新选择位置',
      );
    }
    final host = scope['host'], handle = scope['handle'], epoch = scope['epoch'];
    if (host is! int || handle is! int || epoch is! int) {
      try {
        await close(session.host, registration);
      } on Exception {
        // The session may already have retired this registration.
      }
      throw PlatformException(
        code: 'core_1',
        message: '无法确认导出文件授权，请重新选择位置',
      );
    }
    return (host: host, handle: handle, epoch: epoch, registration: registration);
  }

  @override
  Future<void> close(int host, int registration) async {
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
