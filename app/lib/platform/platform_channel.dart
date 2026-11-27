// 平台原子能力的带类型薄代理（docs/dev/architecture.md「能力清单」）。
// 只编解码与转发：不含分支、重试、状态或流程顺序。

import 'package:flutter/services.dart';

class PickedFile {
  const PickedFile(this.reference, this.path, {this.writable = true});
  final String reference;
  final String path;

  /// 选中时系统报告的可写性（§2.2 只读标记）。
  final bool writable;
}

class ResolvedReference {
  const ResolvedReference(this.path, this.stale);
  final String path;
  final bool stale;
}

/// 系统拖入的文件：不透明句柄与显示路径。
class DroppedFile {
  const DroppedFile(this.handle, this.path);
  final String handle;
  final String path;
}

class PlatformChannel {
  const PlatformChannel();

  static const _methods = MethodChannel('keelune/platform');
  static const _events = EventChannel('keelune/platform/events');

  /// 全应用共用一个原生订阅；系统事件与拖入按类型分流。
  static final Stream<Object?> _stream = _events.receiveBroadcastStream();

  /// 为拖入句柄签发文件引用。句柄失效时抛 notFound。
  Future<PickedFile?> createReference(String handle) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'createReference',
      {'handle': handle},
    );
    return r == null
        ? null
        : PickedFile(
            r['reference']! as String,
            r['path']! as String,
            writable: r['writable'] as bool? ?? true,
          );
  }

  /// 文件拖入事件。
  Stream<DroppedFile> fileDrops() =>
      _stream.where((e) => e is Map && e['event'] == 'fileDropped').map((e) {
        final m = e! as Map;
        return DroppedFile(m['handle']! as String, m['path']! as String);
      });

  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickOpenFile', {
      'allowedExtensions': allowedExtensions,
    });
    return r == null
        ? null
        : PickedFile(
            r['reference']! as String,
            r['path']! as String,
            writable: r['writable'] as bool? ?? true,
          );
  }

  Future<ResolvedReference> resolveReference(String reference) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'resolveReference',
      {'reference': reference},
    );
    return ResolvedReference(r!['path']! as String, r['stale']! as bool);
  }

  /// 在系统文件管理器中显示并选中文件。
  Future<void> revealInFileManager(String reference) => _methods
      .invokeMethod<void>('revealInFileManager', {'reference': reference});

  Future<void> releaseReference(String reference) =>
      _methods.invokeMethod<void>('releaseReference', {'reference': reference});

  /// 失败时抛出 [PlatformException]，code 为 notFound、permissionDenied、io、tooLarge。
  Future<Uint8List> readFile(String reference) async => (await _methods
      .invokeMethod<Uint8List>('readFile', {'reference': reference}))!;

  /// 系统保存面板；返回可读写引用。取消为 null。
  Future<PickedFile?> pickSaveFile(String suggestedName) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickSaveFile', {
      'suggestedName': suggestedName,
    });
    return r == null
        ? null
        : PickedFile(r['reference']! as String, r['path']! as String);
  }

  /// 原子替换写入。失败时抛出 [PlatformException]，code 同 [readFile]。
  Future<void> atomicReplace(String reference, Uint8List bytes) =>
      _methods.invokeMethod<void>('atomicReplace', {
        'reference': reference,
        'bytes': bytes,
      });

  /// 返回剪贴板所有权标识。
  Future<String> clipboardWrite(String text) async =>
      (await _methods.invokeMethod<String>('clipboardWrite', {'text': text}))!;

  Future<bool> clipboardClearIfOwner(String owner) async => (await _methods
      .invokeMethod<bool>('clipboardClearIfOwner', {'owner': owner}))!;

  /// screenLocked、willSleep、appActivated、appDeactivated。
  Stream<String> systemEvents() =>
      _stream.where((e) => e is String).cast<String>();
}
