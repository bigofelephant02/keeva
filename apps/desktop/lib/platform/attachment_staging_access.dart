import 'package:flutter/services.dart';

import '../src/rust/api.dart' as rust;

/// The platform picks and reads the file. Dart receives only opaque metadata.
abstract interface class AttachmentStagingAccess {
  Future<Map<Object?, Object?>?> select();
  /// False from the host means the exact owner has already been retired.
  Future<void> discard(String token);
}

class ChannelAttachmentStagingAccess implements AttachmentStagingAccess {
  ChannelAttachmentStagingAccess(this.channel, this.request)
      : _selectMethod = 'stageAttachment',
        _identity = {
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
        };

  ChannelAttachmentStagingAccess.document(this.channel, this.request)
      : _selectMethod = 'stageDocumentAttachment',
        _identity = {
          'host': request.hostHandle.toInt(),
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
          'writer': request.writer.toInt(),
          'registration': request.registration.toInt(),
        };

  final MethodChannel channel;
  final rust.BridgeSafeSaveRequest request;
  final String _selectMethod;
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
      await rust.discardStagedAttachments(request: request, tokens: [token]);
    } on rust.BridgeSaveError catch (error) {
      switch (error) {
        case rust.BridgeSaveError.invalidHandle:
        case rust.BridgeSaveError.locked:
        case rust.BridgeSaveError.staleEpoch:
          return;
        default:
          throw PlatformException(code: 'attachment_unavailable');
      }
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
