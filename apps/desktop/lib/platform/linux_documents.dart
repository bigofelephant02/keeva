import 'dart:io';

import 'package:flutter/services.dart';

import 'contracts.dart';
import '../src/rust/api.dart' show BridgeLegacyReferenceFormat;
import 'rust_recent_vaults.dart' show importLegacyReferences;
import 'document_files.dart';
import 'recovery_directory_access.dart'
    show isRecoveryScopeHandle, requireRecoveryWithdrawalReceipt;

class LinuxDocumentFiles
    implements
        DocumentFiles,
        DocumentRecoveryAccess,
        DocumentRecoveryCleanupAccess,
        DocumentRestoreAccess,
        DocumentEditingAccess,
        VaultFileReferenceAccess {
  const LinuxDocumentFiles();

  @override
  DocumentRestoreScopeAccess get cleanupAccess => this;

  static const _channel = MethodChannel('dev.keeplune/linux-documents');
  String _name(String path) => File(path).uri.pathSegments.last;

  VaultFileReference _reference(String path) {
    final file = File(path).absolute;
    return (
      reference: file.path,
      filename: _name(file.path),
      directory: file.parent.path,
      // TODO: Attach a conditional writer before advertising editing on Linux.
      readOnly: true,
      title: null,
      format: null,
    );
  }

  @override
  Future<SelectedDocument?> choose({String? currentSelection}) async {
    try {
      final path = await _channel.invokeMethod<Object>('choose');
      if (path == null) return null;
      if (path is! String || path.isEmpty) {
        throw const PlatformFailure('invalid', '无法确认所选文件，请重新选择');
      }
      return await refresh(path);
    } on MissingPluginException {
      // TODO: Register the native Linux file picker.
      throw UnimplementedError('Linux document picker is not registered');
    } on PlatformException {
      throw const PlatformFailure('file_access', '无法打开文件选择器，请重试。');
    }
  }

  @override
  Future<SelectedDocument> refresh(String selectionId) async {
    final file = File(selectionId);
    return SelectedDocument(selectionId, _name(file.path), file.path);
  }

  @override
  Future<VaultFileReference> retainFileReference(String selection, {String? expectedReference}) async =>
      _reference(selection);

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async {
    try {
      final stored = await _channel.invokeMethod<String>('readLastOpened');
      return await importLegacyReferences(BridgeLegacyReferenceFormat.localPaths, stored, (path) async => _reference(path));
    } on PlatformException {
      throw const PlatformFailure('recent_history', '无法读取以前打开的密码库。');
    }
  }

  @override
  Future<void> release(String id) async {
    // Local paths own no persistent grant.
  }

  @override
  Future<SelectedDocument> reopen(
    String reference, {
    String? currentSelection,
  }) => refresh(reference);

  Future<T?> _invokeScope<T>(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register the document scope capability on the Linux host.
      throw UnimplementedError(
        'Linux document scope method $method is not registered',
      );
    }
  }

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) =>
      _openRecoveryScope(
        'prepareDocumentRecoveryReadScope',
        selection,
        host,
        source,
        invalidCode: 'recovery_unavailable',
      );

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRecoveryReadScope', host, registration);

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) =>
      _openRecoveryScope(
        'prepareDocumentRestoreScope',
        selection,
        host,
        source,
        invalidCode: 'core_1',
        invalidMessage: '无法确认密码库恢复目录授权。',
      );

  Future<int> _openRecoveryScope(
    String method,
    String selection,
    BigInt host,
    BigInt source, {
    required String invalidCode,
    String? invalidMessage,
  }) async {
    final registration = await _invokeScope<Object>(method, {
      'selection': selection,
      'host': host.toInt(),
      'source': source.toInt(),
    });
    if (!isRecoveryScopeHandle(registration)) {
      throw PlatformException(code: invalidCode, message: invalidMessage);
    }
    return registration as int;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRestoreScope', host, registration);

  Future<void> _closeRecoveryScope(
    String method,
    BigInt host,
    int registration,
  ) async {
    final reply = await _invokeScope<Object>(method, {
      'host': host.toInt(),
      'registration': registration,
    });
    requireRecoveryWithdrawalReceipt(reply);
  }
}
