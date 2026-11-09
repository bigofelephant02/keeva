import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

/// The platform picks and reads the file. Dart receives only opaque metadata.
abstract interface class AttachmentStagingAccess {
  Future<Map<Object?, Object?>?> select();
  /// False from the host means the exact owner has already been retired.
  Future<void> discard(String token);
}

class ChannelAttachmentStagingAccess implements AttachmentStagingAccess {
  const ChannelAttachmentStagingAccess(this.channel, this.owner);
  final MethodChannel channel;
  final BridgeUnlockState owner;

  @override
  Future<Map<Object?, Object?>?> select() async {
    try {
      final reply = await channel.invokeMethod<Object>('stageAttachment', {
        'handle': owner.handle,
        'epoch': owner.epoch,
      });
      return decodeAttachmentSelection(reply);
    } on MissingPluginException {
      // TODO: Register attachment selection on hosts with native attachment input.
      throw UnimplementedError('Attachment staging picker is not registered for this host');
    }
  }

  @override
  Future<void> discard(String token) async {
    try {
      final reply = await channel.invokeMethod<Object>('discardStagedAttachment', {
        'handle': owner.handle,
        'epoch': owner.epoch,
        'token': token,
      });
      if (reply is! bool) throw PlatformException(code: 'attachment_unavailable');
    } on MissingPluginException {
      // TODO: Register staging withdrawal on hosts with native attachment input.
      throw UnimplementedError('Attachment staging withdrawal is not registered for this host');
    }
  }
}


Map<Object?, Object?>? decodeAttachmentSelection(Object? reply) {
  if (reply == null) return null;
  if (reply is Map<Object?, Object?>) return reply;
  throw PlatformException(
    code: 'attachment_unavailable',
    message: '无法读取附件信息，请重新选择文件',
  );
}
