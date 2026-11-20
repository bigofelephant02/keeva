import 'package:flutter/services.dart';

import '../src/rust/api.dart' show documentSnapshotLimit, BridgeLegacyReferenceFormat;
import 'rust_recent_vaults.dart' show importLegacyReferences;
import 'document_files.dart';
import 'contracts.dart';

class AndroidDocumentFiles implements DocumentFiles, DocumentRecoveryAccess, VaultFileReferenceAccess {
  const AndroidDocumentFiles();
  static const _channel = MethodChannel('dev.keeplune/documents');
  Future<Map<Object?, Object?>?> _call(String method, [Object? args]) async {
    final reply = await _invoke(method, args);
    if (reply == null) return null;
    if (reply is! Map<Object?, Object?>) {
      throw const PlatformFailure('invalid', '无法确认所选文件，请重新选择');
    }
    return reply;
  }

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object>(method, arguments);
    } on MissingPluginException {
      // TODO: Register document file methods on the Android host.
      throw UnimplementedError('Android document method $method is not registered');
    } on PlatformException catch (e) {
      throw PlatformFailure(e.code, e.message ?? '无法访问文件，请重新选择', details: e.details);
    }
  }

  SelectedDocument _decode(Map<Object?, Object?> raw) {
    final id = raw['id'], name = raw['name'], path = raw['path'];
    if (id is! String || id.isEmpty ||
        name is! String || name.trim().isEmpty ||
        path is! String || path.isEmpty) {
      throw const PlatformFailure('invalid', '无法读取所选文件，请重试');
    }
    return SelectedDocument(id, name, path);
  }

  @override
  Future<SelectedDocument?> choose({String? currentSelection}) async {
    final raw = await _call('choose', {'maximumBytes': documentSnapshotLimit()});
    return raw == null ? null : _decode(raw);
  }

  @override
  Future<VaultFileReference> retainFileReference(String selection, {String? expectedReference}) async =>
      decodeVaultFileReference(await _invoke('retainFileReference', {
        'id': selection, 'reference': expectedReference,
      }));

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async =>
      importLegacyReferences(BridgeLegacyReferenceFormat.contentUris,
          await _invoke('readLegacyFileReferences') as String?,
          (reference) async => decodeVaultFileReference(await _invoke('describeFileReference', {'reference': reference})));

  Future<String> identifyFileReference(String selection) async {
    final value = await _invoke('identifyFileReference', {'id': selection});
    if (value is! String || value.isEmpty) {
      throw const PlatformFailure('recent_history', '无法确认所选文件的引用。');
    }
    return value;
  }

  Future<void> releaseFileReference(String reference) async {
    if (await _invoke('releaseFileReference', {'reference': reference}) != true) {
      throw const PlatformFailure('recent_history', '未能释放旧文件访问。');
    }
  }

  @override
  Future<SelectedDocument> reopen(String reference, {String? currentSelection}) async {
    final raw = await _call('reopenFileReference', {
      'reference': reference, 'maximumBytes': documentSnapshotLimit(),
    });
    if (raw == null) throw const PlatformFailure.reselectVault();
    return _decode(raw);
  }

  @override
  Future<SelectedDocument> refresh(String selectionId) =>
      _readSelection('refresh', selectionId);

  Future<SelectedDocument> _readSelection(String method, String id) async {
    final raw = await _call(method, {'id': id, 'maximumBytes': documentSnapshotLimit()});
    if (raw == null) {
      throw const PlatformFailure.reselectVault();
    }
    return _decode(raw);
  }

  @override
  Future<void> release(String id) async =>
      confirmSelectionRelease(await _invoke('release', {'id': id}));

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) async {
    final registration = await _invoke('prepareDocumentRecoveryReadScope', {
      'id': selection, 'host': host.toInt(), 'source': source.toInt(),
    });
    if (registration is! int || registration <= 0) {
      throw const PlatformFailure('file_access', '无法取得密码库恢复目录授权。');
    }
    return registration;
  }

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    final closed = await _invoke('closeDocumentRecoveryReadScope', {
      'host': host.toInt(), 'registration': registration,
    });
    if (closed is! bool) {
      throw const PlatformFailure('file_access', '无法撤销密码库恢复目录授权。');
    }
  }
}
