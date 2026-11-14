import 'dart:io';

import 'package:flutter/services.dart';

import 'contracts.dart';
import 'document_files.dart';

class WindowsDocumentFiles implements DocumentFiles, VaultFileReferenceAccess, DocumentRecoveryAccess {
  const WindowsDocumentFiles();
  static const channel = MethodChannel('dev.keeplune/windows');

  Future<SelectedDocument> _resolve(String path) async {
    if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
      throw const PlatformFailure.reselectVault();
    }
    final file = File(path);
    return SelectedDocument(path, file.uri.pathSegments.last, path);
  }

  @override
  Future<SelectedDocument?> choose({String? currentSelection}) async {
    final path = await channel.invokeMethod<String>('chooseVault');
    return path == null ? null : _resolve(path);
  }

  @override
  Future<SelectedDocument> reopen(String reference, {String? currentSelection}) =>
      _resolve(reference);

  @override
  Future<SelectedDocument> refresh(String selectionId) => _resolve(selectionId);

  @override
  Future<void> release(String selection) async {}

  @override
  Future<VaultFileReference> retainFileReference(String selection) async {
    final file = await _resolve(selection);
    return (
      reference: file.id,
      filename: file.name,
      directory: File(file.id).parent.path,
      title: null,
      format: null,
      readOnly: true,
    );
  }

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async => [];

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) async {
    final handle = await channel.invokeMethod<int>('prepareDocumentRecoveryReadScope',
        {'id': selection, 'host': host.toInt(), 'source': source.toInt()});
    if (handle == null || handle <= 0) {
      throw PlatformException(code: 'recovery_unavailable');
    }
    return handle;
  }

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    final reply = await channel.invokeMethod<bool>('closeDocumentRecoveryReadScope',
        {'host': host.toInt(), 'registration': registration});
    if (reply == null) throw PlatformException(code: 'recovery_release_unconfirmed');
  }
}
