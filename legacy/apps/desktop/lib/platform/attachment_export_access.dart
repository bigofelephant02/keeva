import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../application/picker_prompts.dart';
import 'filename_suggestion.dart';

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
          'prompt': PickerPrompts.exportAttachment,
        },
      );
    } on MissingPluginException {
      // TODO: Register the attachment output provider on newly supported hosts.
      throw UnimplementedError(
        'Attachment export provider is not registered for this host',
      );
    }
    if (scope == null) return null;
    if (scope is! Map) throw _invalidScope();
    final registration = scope['registration'];
    if (registration is! int ||
        registration <= 0 ||
        registration > 0x7fffffffffffffff) {
      throw _invalidScope();
    }
    // Keep the addressable registration for Rust to retire even if its
    // returned identity cannot match the current session.
    return (
      host: _wireIdentifier(scope['host']),
      handle: _wireIdentifier(scope['handle']),
      epoch: _wireIdentifier(scope['epoch']),
      registration: registration,
      release: () => _close(session.host, registration),
    );
  }

  int _wireIdentifier(Object? value) => value is int && value > 0 ? value : 0;

  PlatformException _invalidScope() =>
      PlatformException(code: 'core_1', message: '无法确认导出文件授权，请重新选择位置');

  Future<void> _close(int host, int registration) async {
    try {
      final closed = await channel.invokeMethod<Object>(
        'closeAttachmentExportScope',
        {'host': host, 'registration': registration},
      );
      // False is a valid acknowledgement for an already retired scope.
      if (closed is! bool) {
        throw PlatformException(code: 'file_access', message: '无法确认附件导出授权已撤销');
      }
    } on MissingPluginException {
      // TODO: Register attachment output scope withdrawal on newly supported hosts.
      throw UnimplementedError(
        'Attachment export scope withdrawal is not registered for this host',
      );
    }
  }
}

String _outputSuggestion(String name) {
  final suggested = boundedFilenameSuggestion(
    name,
    maxBytes: 255,
    replacement: 0x5f,
  );
  return suggested.isEmpty || suggested == '.' || suggested == '..'
      ? '附件'
      : suggested;
}
