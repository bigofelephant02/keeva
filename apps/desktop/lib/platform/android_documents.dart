import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'document_files.dart';
import 'contracts.dart';
import 'core_runtime.dart';

class AndroidDocumentRuntime implements CoreRuntime {
  @override
  Future<void> initialize() =>
      initializeRustRuntime(ExternalLibrary.open('libvault_native.so'));
}

class AndroidDocumentFiles implements DocumentFiles {
  const AndroidDocumentFiles();
  static const _channel = MethodChannel('dev.keeplune/documents');
  Future<Map<Object?, Object?>?> _call(String method, [Object? args]) async {
    final reply = await _invoke(method, () => _channel.invokeMethod<Object>(method, args));
    if (reply == null) return null;
    if (reply is! Map<Object?, Object?>) {
      throw const PlatformFailure('invalid', '无法确认所选文件，请重新选择');
    }
    return reply;
  }

  Future<T> _invoke<T>(String method, Future<T> Function() invoke) async {
    try {
      return await invoke();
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
    final raw = await _call('choose');
    return raw == null ? null : _decode(raw);
  }

  @override
  Future<void> remember(String selectionId) async {
    final raw = await _call('remember', {'id': selectionId});
    final id = raw?['id'];
    if (id is! String || id.isEmpty) {
      throw const PlatformFailure('invalid', '未能保存最近记录');
    }
  }

  @override
  Future<RecentLocation?> lastOpened() async {
    final raw = await _call('lastOpened');
    if (raw == null) return null;
    final id = raw['id'], name = raw['name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) {
      throw const PlatformFailure('invalid', '暂时无法读取上次打开的密码库');
    }
    return RecentLocation(id: id, name: name);
  }

  @override
  Future<SelectedDocument> reopen(String id, {String? currentSelection}) async {
    final raw = await _call('reopen', {'id': id});
    if (raw == null)
      throw const PlatformFailure('file_access', '文件访问已失效，请重新选择密码库。');
    return _decode(raw);
  }

  @override
  Future<SelectedDocument> refresh(String selectionId) async {
    final raw = await _call('refresh', {'id': selectionId});
    if (raw == null) {
      throw const PlatformFailure('file_access', '文件访问已失效，请重新选择密码库。');
    }
    return _decode(raw);
  }

  @override
  Future<bool> release(String id) async {
    final released = await _invoke(
      'release',
      () => _channel.invokeMethod<Object>('release', {'id': id}),
    );
    if (released is! bool) {
      throw const PlatformFailure('invalid', '无法确认文件授权是否已释放');
    }
    return released;
  }
}
