import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../src/rust/frb_generated.dart';
import 'contracts.dart';
import 'document_files.dart';

class LinuxDocumentRuntime implements CoreRuntime {
  @override
  Future<void> initialize() {
    final library = File(Platform.resolvedExecutable)
        .parent.uri.resolve('lib/libvault_native.so').toFilePath();
    return RustLib.init(externalLibrary: ExternalLibrary.open(library));
  }
}

class LinuxDocumentFiles implements DocumentFiles {
  const LinuxDocumentFiles();

  static const _channel = MethodChannel('dev.keeplune/linux-documents');

  @override
  Future<SelectedDocument?> choose() async {
    try {
      final path = await _channel.invokeMethod<String>('choose');
      return path == null ? null : await refresh(path);
    } on PlatformException {
      throw const PlatformFailure('file_access', '无法打开文件选择器，请重试。');
    }
  }

  @override
  Future<SelectedDocument> refresh(String selectionId) async {
    if (await FileSystemEntity.type(selectionId) != FileSystemEntityType.file) {
      throw const PlatformFailure('file_access', '文件已无法访问，请重新选择密码库。');
    }
    final file = File(selectionId);
    return SelectedDocument(selectionId, file.uri.pathSegments.last, file.path);
  }

  @override
  Future<List<RecentLocation>> recent() async => const [];

  @override
  Future<void> remember(String selectionId) async {}

  @override
  Future<void> release(String id) async {}

  @override
  Future<void> forget(String id) async {}

  @override
  Future<SelectedDocument> reopen(String id) async => _unavailable();

  @override
  Future<StagedDocument> stage() async => _unavailable();

  @override
  Future<SelectedDocument?> publish(StagedDocument stage, String name) async =>
      _unavailable();

  Never _unavailable() =>
      throw const PlatformFailure('unsupported', '此版本仅支持打开现有密码库。');
}
