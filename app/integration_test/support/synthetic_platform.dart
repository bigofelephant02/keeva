// A PlatformChannel substitute for temporary synthetic files.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:keelune/platform/platform_channel.dart';

class SyntheticPlatform extends PlatformChannel {
  SyntheticPlatform(this.files);
  final List<File> files;
  final _refs = <String, File>{};
  int _next = 0;
  bool denyNextAccess = false;
  bool cancelNextAuthentication = false;
  Completer<void>? beforeNextOpen;

  // Atomic image capabilities. Tests supply bytes and outcomes only.
  // The platform holds no QR or TOTP logic. Rust decodes the image.
  Uint8List? clipboardImage;
  Uint8List? screenImage;
  Uint8List? photoImage;
  Uint8List? cameraImage;
  // A platform error code: cancelled, empty, tooLarge, permissionDenied or failed.
  String? clipboardImageError;
  String? screenImageError;
  String? photoImageError;
  String? cameraImageError;
  // Holds the next image read until the test completes it.
  Completer<void>? beforeNextImageRead;
  // Complete when an image read starts and right before it returns.
  Completer<void>? onImageReadEntered;
  Completer<void>? onImageReadFinished;
  int clipboardImageReads = 0;
  int screenImageReads = 0;
  int photoImageReads = 0;
  int cameraImageReads = 0;

  Future<Uint8List> _image(
    Uint8List? bytes,
    String? error,
    int maxBytes,
  ) async {
    final entered = onImageReadEntered;
    final finished = onImageReadFinished;
    if (entered != null && !entered.isCompleted) entered.complete();
    try {
      final gate = beforeNextImageRead;
      beforeNextImageRead = null;
      if (gate != null) await gate.future;
      if (error != null) throw PlatformException(code: error);
      if (bytes == null) throw PlatformException(code: 'empty');
      if (bytes.length > maxBytes) throw PlatformException(code: 'tooLarge');
      return Uint8List.fromList(bytes);
    } finally {
      if (finished != null && !finished.isCompleted) finished.complete();
    }
  }

  @override
  Future<Uint8List> clipboardReadImage({
    required int maxEdgePx,
    required int maxBytes,
  }) {
    clipboardImageReads++;
    return _image(clipboardImage, clipboardImageError, maxBytes);
  }

  @override
  Future<Uint8List> captureScreenImage({
    int? displayId,
    required bool excludeSelf,
    required int maxEdgePx,
    required int maxBytes,
  }) {
    screenImageReads++;
    return _image(screenImage, screenImageError, maxBytes);
  }

  @override
  Future<Uint8List> pickPhotoImage({
    required int maxEdgePx,
    required int maxBytes,
  }) {
    photoImageReads++;
    return _image(photoImage, photoImageError, maxBytes);
  }

  @override
  Future<Uint8List> captureCameraImage({
    required int maxEdgePx,
    required int maxBytes,
  }) {
    cameraImageReads++;
    return _image(cameraImage, cameraImageError, maxBytes);
  }

  @override
  Future<FileIdentity?> atomicReplace(String reference, Uint8List bytes) async {
    final file =
        _refs[reference] ?? (throw PlatformException(code: 'invalidReference'));
    final temp = File('${file.path}.synthetic-replace');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
    return _identity(file);
  }

  File? saveTarget;
  bool chooseExport = false;
  final _grants = <String, File>{};
  Uint8List? exported;
  BiometricCapability capability = BiometricCapability.unavailable;
  String? clipboard;
  int _clipboardRevision = 0;
  final _keys = <String, Uint8List>{};

  @override
  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final file = files[_next % files.length];
    return _picked(file);
  }

  PickedFile _picked(File file) {
    final reference = 'test-ref-${++_next}';
    _refs[reference] = file;
    return PickedFile(
      reference,
      writable: true,
      displayName: file.uri.pathSegments.last,
      directory: file.parent.path,
    );
  }

  FileIdentity _identity(File file) => FileIdentity('synthetic', file.path);

  @override
  Future<PlatformFileRead> readFile(String reference, int maxBytes) async {
    if (denyNextAccess) {
      denyNextAccess = false;
      throw PlatformException(code: 'permissionDenied');
    }
    final file = _refs[reference];
    if (file == null || !await file.exists()) {
      throw PlatformException(code: 'notFound');
    }
    final gate = beforeNextOpen;
    beforeNextOpen = null;
    if (gate != null) await gate.future;
    final stream = await file.open();
    try {
      final bytes = await stream.read(maxBytes + 1);
      if (bytes.length > maxBytes) throw PlatformException(code: 'tooLarge');
      return PlatformFileRead(bytes, identity: _identity(file), writable: true);
    } finally {
      await stream.close();
    }
  }

  @override
  Future<void> releaseReference(String reference) async =>
      _refs.remove(reference);
  @override
  Future<BiometricCapability> biometricCapability() async => capability;
  @override
  Future<String> clipboardWrite(String text, {required bool concealed}) async {
    clipboard = text;
    return (++_clipboardRevision).toString();
  }

  @override
  Future<ClipboardClearResult> clipboardClearIfToken(
    String clipboardToken,
  ) async {
    if (clipboard == null || clipboardToken != _clipboardRevision.toString()) {
      return ClipboardClearResult.ownerChanged;
    }
    clipboard = null;
    return ClipboardClearResult.cleared;
  }

  @override
  Future<void> keychainPut(
    String account,
    Uint8List bytes,
    String policy, {
    String prompt = '',
  }) async => _keys[account] = Uint8List.fromList(bytes);
  @override
  Future<Uint8List> keychainGet(
    String account, {
    required String prompt,
  }) async {
    if (cancelNextAuthentication) {
      cancelNextAuthentication = false;
      throw PlatformException(code: 'cancelled');
    }
    return Uint8List.fromList(
      _keys[account] ?? (throw PlatformException(code: 'notFound')),
    );
  }

  @override
  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> extensions,
  ) async {
    final target = saveTarget;
    if (chooseExport) return SaveGrant('synthetic-output', suggestedName);
    if (target == null) return null;
    final token = 'test-save-${++_next}';
    _grants[token] = target;
    return SaveGrant(
      token,
      target.uri.pathSegments.last,
      directory: target.parent.path,
    );
  }

  @override
  Future<PlatformCreatedFile> writeNewFile(
    String grant,
    Uint8List bytes,
  ) async {
    if (grant == 'synthetic-output') {
      exported = Uint8List.fromList(bytes);
      return const PlatformCreatedFile(
        'synthetic-export',
        'Synthetic attachment',
      );
    }
    final file = _grants.remove(grant);
    if (file == null) throw PlatformException(code: 'invalidReference');
    if (await file.exists()) throw PlatformException(code: 'alreadyExists');
    await file.writeAsBytes(bytes, flush: true);
    final picked = _picked(file);
    return PlatformCreatedFile(
      picked.reference,
      picked.displayName,
      directory: picked.directory,
      identity: _identity(file),
    );
  }

  @override
  Future<void> discardSaveGrant(String grant) async => _grants.remove(grant);

  @override
  Future<void> keychainDelete(String account) async => _keys.remove(account);
  @override
  Future<List<String>> keychainList() async => _keys.keys.toList();
}
