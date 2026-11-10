import 'package:flutter/services.dart';

import '../src/rust/api.dart' as rust;

/// The platform picks and reads the file. Dart receives only opaque metadata.
abstract interface class AttachmentStagingAccess {
  rust.BridgeSafeSaveRequest get request;
  Future<Map<Object?, Object?>?> select();
  /// Revokes the token against the original Rust grant.
  Future<void> discard(List<String> tokens);
}

class ChannelAttachmentStagingAccess implements AttachmentStagingAccess {
  ChannelAttachmentStagingAccess(this.channel, this.request)
      : _selectMethod = 'stageAttachment';

  ChannelAttachmentStagingAccess.document(this.channel, this.request)
      : _selectMethod = 'stageDocumentAttachment';

  final MethodChannel channel;
  @override
  final rust.BridgeSafeSaveRequest request;
  final String _selectMethod;
  Map<String, int> get _identity => {
    'host': request.hostHandle.toInt(),
    'handle': request.sessionHandle.toInt(),
    'epoch': request.epoch.toInt(),
    'writer': request.writer.toInt(),
    'registration': request.registration.toInt(),
  };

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
  Future<void> discard(List<String> tokens) async {
    try {
      await rust.discardStagedAttachments(request: request, tokens: tokens);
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
