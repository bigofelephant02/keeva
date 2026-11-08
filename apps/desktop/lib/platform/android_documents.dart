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
    try {
      return await _channel.invokeMapMethod<Object?, Object?>(method, args);
    } on PlatformException catch (e) {
      throw PlatformFailure(e.code, e.message ?? '无法访问文件，请重新选择');
    }
  }

  SelectedDocument _decode(Map<Object?, Object?> raw) {
    if (raw['id'] is! String ||
        raw['name'] is! String ||
        raw['path'] is! String) {
      throw const PlatformFailure('invalid', '无法读取所选文件，请重试');
    }
    return SelectedDocument(
      raw['id'] as String,
      raw['name'] as String,
      raw['path'] as String,
    );
  }

  @override
  Future<SelectedDocument?> choose() async {
    final raw = await _call('choose');
    return raw == null ? null : _decode(raw);
  }

  @override
  Future<StagedDocument> stage() async {
    final raw = await _call('stage');
    if (raw?['id'] is! String || raw?['directory'] is! String)
      throw const PlatformFailure('invalid', '无法准备新密码库');
    return StagedDocument(raw!['id'] as String, raw['directory'] as String);
  }

  @override
  Future<SelectedDocument?> publish(StagedDocument stage, String name) async {
    final raw = await _call('publish', {'id': stage.id, 'name': name});
    return raw == null ? null : _decode(raw);
  }

  @override
  Future<String> remember(String selectionId) async {
    final raw = await _call('remember', {'id': selectionId});
    final id = raw?['id'];
    if (id is! String || id.isEmpty) {
      throw const PlatformFailure('invalid', '未能保存最近记录');
    }
    return id;
  }

  @override
  Future<List<RecentLocation>> recent() async {
    try {
      final raw = await _channel.invokeListMethod<Object?>('recent');
      if (raw == null || raw.length > 10)
        throw const PlatformFailure('invalid', '暂时无法读取最近记录');
      final ids = <String>{};
      return [
        for (final item in raw)
          if (item is Map &&
              item['id'] is String &&
              item['name'] is String &&
              ids.add(item['id'] as String))
            RecentLocation(
              id: item['id'] as String,
              name: item['name'] as String,
            )
          else
            throw const PlatformFailure('invalid', '暂时无法读取最近记录'),
      ];
    } on PlatformException {
      throw const PlatformFailure('file_access', '暂时无法读取最近记录');
    }
  }

  @override
  Future<SelectedDocument> reopen(String id) async {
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
  Future<void> forget(String id) async {
    await _call('forget', {'id': id});
  }

  @override
  Future<void> clearRecent() async {
    await _call('clearRecent');
  }

  @override
  Future<void> release(String id) async {
    await _channel.invokeMethod<void>('release', {'id': id});
  }
}
