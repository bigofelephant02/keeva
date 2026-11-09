import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

/// The platform picks and reads the file. Dart receives only opaque metadata.
abstract interface class AttachmentStagingAccess {
  Future<Map<String, dynamic>?> select(BridgeUnlockState session);
  Future<void> discard(String token);
}

class ChannelAttachmentStagingAccess implements AttachmentStagingAccess {
  const ChannelAttachmentStagingAccess(this.channel, this.owner);
  final MethodChannel channel;
  final BridgeUnlockState owner;

  @override
  Future<Map<String, dynamic>?> select(BridgeUnlockState session) =>
      channel.invokeMapMethod<String, dynamic>('stageAttachment', {
        'handle': session.handle,
        'epoch': session.epoch,
      });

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
