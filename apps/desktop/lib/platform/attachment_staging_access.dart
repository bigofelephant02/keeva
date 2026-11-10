import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

/// The platform picks and reads the file. Dart receives only opaque metadata.
abstract interface class AttachmentStagingAccess {
  Future<Map<Object?, Object?>?> select();
  /// False from the host means the exact owner has already been retired.
  Future<void> discard(String token);
}

class ChannelAttachmentStagingAccess implements AttachmentStagingAccess {
  ChannelAttachmentStagingAccess(MethodChannel channel, BridgeUnlockState owner)
      : this._(channel, 'stageAttachment', 'discardStagedAttachment', {
          'handle': owner.handle,
          'epoch': owner.epoch,
        });

  ChannelAttachmentStagingAccess.document({
    required MethodChannel channel,
    required BridgeUnlockState session,
    required int writer,
    required int registration,
  }) : this._(channel, 'stageDocumentAttachment', 'discardDocumentAttachment', {
         'host': session.host,
         'handle': session.handle,
         'epoch': session.epoch,
         'writer': writer,
         'registration': registration,
       });

  const ChannelAttachmentStagingAccess._(
    this.channel, this._selectMethod, this._discardMethod, this._identity,
  );

  final MethodChannel channel;
  final String _selectMethod, _discardMethod;
  final Map<String, int> _identity;

  @override
  Future<Map<Object?, Object?>?> select() async {
    try {
      final reply = await channel.invokeMethod<Object>(_selectMethod, _identity);
      return _decodeAttachmentSelection(reply);
    } on MissingPluginException {
      // TODO: Register attachment selection on hosts with native attachment input.
      throw UnimplementedError('Attachment staging picker is not registered for this host');
    }
  }

  @override
  Future<void> discard(String token) async {
    try {
      final reply = await channel.invokeMethod<Object>(_discardMethod, {
        ..._identity,
        'token': token,
      });
      if (reply is! bool) throw PlatformException(code: 'attachment_unavailable');
    } on MissingPluginException {
      // TODO: Register staging withdrawal on hosts with native attachment input.
      throw UnimplementedError('Attachment staging withdrawal is not registered for this host');
    }
  }
}

Map<Object?, Object?>? _decodeAttachmentSelection(Object? reply) {
  if (reply == null) return null;
  if (reply is Map<Object?, Object?>) return reply;
  throw PlatformException(
    code: 'attachment_unavailable',
    message: '无法读取附件信息，请重新选择文件',
  );
}
