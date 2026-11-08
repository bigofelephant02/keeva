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
    final scope = await channel.invokeMapMethod<String, dynamic>(
      'prepareAttachmentExportScope',
      {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'selection': session.selection,
        'suggestedName': suggestedName,
      },
    );
    if (scope == null) return null;
    final registration = scope['registration'];
    if (registration is! int || registration <= 0 ||
        registration > 0x7fffffffffffffff) {
      throw PlatformException(
        code: 'core_1',
        message: '无法确认导出文件授权，请重新选择位置',
      );
    }
    return (
      host: scope['host'] is int ? scope['host'] as int : 0,
      handle: scope['handle'] is int ? scope['handle'] as int : 0,
      epoch: scope['epoch'] is int ? scope['epoch'] as int : 0,
      registration: registration,
    );
  }

  @override
  Future<void> close(int host, int registration) async {
    await channel.invokeMethod<bool>('closeAttachmentExportScope', {
      'host': host,
      'registration': registration,
    });
  }
}
