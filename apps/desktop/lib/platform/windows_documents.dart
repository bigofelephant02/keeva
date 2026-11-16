import 'dart:io';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeEditingAuthorization;
import 'contracts.dart';
import 'document_files.dart';
import 'editing_authorization_access.dart';

class WindowsDocumentFiles
    implements
        DocumentFiles,
        VaultFileReferenceAccess,
        DocumentRecoveryAccess,
        DocumentQuickUnlockAccess,
        DocumentRecoveryCleanupAccess,
        DocumentRestoreAccess,
        DocumentEditingAccess {
  const WindowsDocumentFiles();
  static const channel = MethodChannel('dev.keeplune/windows');

  Future<SelectedDocument> _resolve(String path) async {
    var type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.notFound) {
      final restored = await channel.invokeMethod<bool>(
        'restoreDisplacedDocument',
        {'id': path},
      );
      if (restored == true) type = await FileSystemEntity.type(path);
    }
    if (type != FileSystemEntityType.file) {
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
  Future<SelectedDocument> reopen(
    String reference, {
    String? currentSelection,
  }) => _resolve(reference);

  @override
  Future<SelectedDocument> refresh(String selectionId) => _resolve(selectionId);

  @override
  Future<void> release(String selection) async {}

  @override
  Future<VaultFileReference> retainFileReference(String selection) async {
    final String reference;
    try {
      reference = await File(selection).resolveSymbolicLinks();
    } on FileSystemException {
      throw const PlatformFailure.reselectVault();
    }
    final file = await _resolve(reference);
    final writable = await channel.invokeMethod<bool>(
      'documentWriteAvailable',
      {'id': file.id},
    );
    return (
      reference: file.id,
      filename: file.name,
      directory: File(file.id).parent.path,
      title: null,
      format: null,
      readOnly: writable != true,
    );
  }

  @override
  Future<QuickUnlockContext> readQuickUnlockContext(
    String selection,
    BigInt host,
    BigInt source,
  ) async {
    final available = await channel.invokeMethod<bool>(
      'prepareQuickUnlockContext',
      {'id': selection, 'host': host.toInt(), 'source': source.toInt()},
    );
    if (available == null) throw PlatformException(code: 'quick_unlock');
    return (
      host: host.toInt(),
      source: source.toInt(),
      selection: selection,
      available: available,
    );
  }

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async => [];

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) =>
      _openScope('prepareDocumentRecoveryReadScope', selection, host, source);

  @override
  DocumentRestoreScopeAccess get cleanupAccess =>
      const _WindowsRecoveryCleanup();

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) =>
      _openScope('prepareDocumentRestoreScope', selection, host, source);

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) =>
      _closeScope('closeDocumentRecoveryReadScope', host, registration);

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) =>
      _closeScope('closeDocumentRestoreScope', host, registration);
}

/// Borrows an exact local file scope for the existing Rust editing handoff.
class WindowsEditingAuthorizationAccess implements EditingAuthorizationAccess {
  WindowsEditingAuthorizationAccess(this.files);

  final WindowsDocumentFiles files;
  final _owners = <int, int>{};

  @override
  Future<EditingAuthorizationSelection?> select(
    String selection,
    BridgeUnlockState? session,
  ) async {
    const channel = WindowsDocumentFiles.channel;
    if (session == null) {
      final available = await channel.invokeMethod<bool>(
        'documentWriteAvailable',
        {'id': selection},
      );
      return available == true ? const EditingDirectoryGrant() : null;
    }
    final Map<String, int>? identity;
    try {
      identity = await channel.invokeMapMethod<String, int>(
        'documentEditingIdentity',
        {
          'id': selection,
          'host': session.host,
          'handle': session.handle,
          'epoch': session.epoch,
        },
      );
    } on PlatformException catch (failure) {
      throw PlatformException(code: failure.code, message: '无法确认当前密码库的写入权限。');
    }
    final source = identity?['source'];
    final writer = identity?['writer'];
    final authority = identity?['authority'];
    if (source == null ||
        source <= 0 ||
        writer == null ||
        writer < 0 ||
        authority == null ||
        authority < 0 ||
        ((writer == 0) != (authority == 0))) {
      throw PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开。');
    }
    final registration = await files.openRestoreScope(
      selection,
      BigInt.from(session.host),
      BigInt.from(source),
    );
    _owners[registration] = session.host;
    return EditingSessionScope(
      source: source,
      registration: registration,
      ticket: registration.toString(),
      previousWriter: writer == 0 ? null : writer,
      previousAuthority: authority == 0 ? null : authority,
    );
  }

  @override
  Future<bool> adopt(
    String selection,
    String ticket,
    BridgeEditingAuthorization receipt,
  ) async {
    // Windows has no separate filesystem observer for a local file grant.
    // Rust verifies and claims the receipt after this transport acknowledgement.
    final registration = receipt.registration.toInt();
    return ticket == registration.toString() &&
        _owners[registration] == receipt.host.toInt();
  }

  @override
  Future<bool> close(int registration, {required bool complete}) async {
    final host = _owners[registration];
    if (host == null) return false;
    await files.closeRestoreScope(BigInt.from(host), registration);
    _owners.remove(registration);
    return true;
  }
}

class _WindowsRecoveryCleanup implements DocumentRestoreScopeAccess {
  const _WindowsRecoveryCleanup();

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) =>
      _openScope(
        'prepareDocumentRecoveryCleanupScope',
        selection,
        host,
        source,
      );

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) =>
      _closeScope('closeDocumentRecoveryReadScope', host, registration);
}

Future<int> _openScope(
  String method,
  String selection,
  BigInt host,
  BigInt source,
) async {
  final handle = await WindowsDocumentFiles.channel.invokeMethod<int>(method, {
    'id': selection,
    'host': host.toInt(),
    'source': source.toInt(),
  });
  if (handle == null || handle <= 0) {
    throw PlatformException(code: 'recovery_unavailable');
  }
  return handle;
}

Future<void> _closeScope(String method, BigInt host, int registration) async {
  final reply = await WindowsDocumentFiles.channel.invokeMethod<bool>(method, {
    'host': host.toInt(),
    'registration': registration,
  });
  if (reply == null) {
    throw PlatformException(code: 'recovery_release_unconfirmed');
  }
}
