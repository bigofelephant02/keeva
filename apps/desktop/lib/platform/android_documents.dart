import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'document_files.dart';
import '../src/rust/frb_generated.dart';
import 'contracts.dart';

class AndroidDocumentRuntime implements CoreRuntime {
  @override
  Future<void> initialize() =>
      RustLib.init(externalLibrary: ExternalLibrary.open('libvault_native.so'));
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
  Future<void> release(String id) async {
    await _channel.invokeMethod<void>('release', {'id': id});
  }
}
