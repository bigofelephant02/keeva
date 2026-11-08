import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../application/recent_file_history.dart';
import '../src/rust/frb_generated.dart';
import 'contracts.dart';
import 'document_files.dart';

class LinuxDocumentRuntime implements CoreRuntime {
  @override
  Future<void> initialize() {
    final library = File(Platform.resolvedExecutable).parent.uri
        .resolve('lib/libvault_native.so')
        .toFilePath();
    return RustLib.init(externalLibrary: ExternalLibrary.open(library));
  }
}

class LinuxDocumentFiles implements DocumentFiles, DocumentRecoveryAccess {
  const LinuxDocumentFiles();

  static const _channel = MethodChannel('dev.keeplune/linux-documents');
  static final _history = RecentFileHistory(
    () => _channel.invokeMethod<String>('readRecent'),
    (value) => _channel.invokeMethod<void>('writeRecent', value),
  );

  String _name(String path) => File(path).uri.pathSegments.last;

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
    return SelectedDocument(selectionId, _name(file.path), file.path);
  }

  @override
  Future<List<RecentLocation>> recent() async => [
    for (final path in await _history.locations())
      RecentLocation(id: path, name: _name(path)),
  ];

  @override
  Future<void> remember(String selectionId) => _history.remember(selectionId);

  @override
  Future<void> release(String id) async {}

  @override
  Future<void> forget(String id) => _history.forget(id);

  @override
  Future<SelectedDocument> reopen(String id) async {
    if (!(await _history.locations()).contains(id)) {
      throw const PlatformFailure('file_access', '最近记录已失效，请重新选择密码库。');
    }
    return refresh(id);
  }

  @override
  Future<int?> openRecoveryRead(String selection, BigInt host, BigInt source) =>
      _channel.invokeMethod<int>('prepareDocumentRecoveryReadScope', {
        'selection': selection,
        'host': host.toInt(),
        'source': source.toInt(),
      });

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    try {
      await _channel.invokeMethod<bool>('closeDocumentRecoveryReadScope', {
        'host': host.toInt(),
        'registration': registration,
      });
    } on PlatformException {
      // Lock or host retirement may already have closed the registration.
    }
  }

  @override
  Future<int> openRecoveryCleanup(String selection, BigInt host, BigInt source) async {
    final registration = await _channel.invokeMethod<int>('prepareDocumentRestoreScope', {
      'selection': selection,
      'host': host.toInt(),
      'source': source.toInt(),
    });
    if (registration == null || registration <= 0) {
      throw const PlatformFailure('file_access', '无法取得密码库恢复目录授权。');
    }
    return registration;
  }

  @override
  Future<void> closeRecoveryCleanup(BigInt host, int registration) async {
    try {
      await _channel.invokeMethod<bool>('closeDocumentRestoreScope', {
        'host': host.toInt(),
        'registration': registration,
      });
    } on PlatformException {
      // Lock or host retirement may already have closed the registration.
    }
  }

  @override
  Future<StagedDocument> stage() async => _unavailable();

  @override
  Future<SelectedDocument?> publish(StagedDocument stage, String name) async =>
      _unavailable();

  Never _unavailable() =>
      throw const PlatformFailure('unsupported', '此版本仅支持打开现有密码库。');
}
