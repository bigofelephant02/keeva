// 系统请求只由发起意图的宿主执行。其他窗口收到通知后重读 Rust 视图。
import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';

part 'save_effects.dart';
part 'draft_attachment_effects.dart';

BigInt _now() => BigInt.from(DateTime.now().millisecondsSinceEpoch);

FileErrorView _fileError(String? code) => switch (code) {
  'notFound' => FileErrorView.notFound,
  'permissionDenied' => FileErrorView.permissionDenied,
  'tooLarge' => FileErrorView.tooLarge,
  'alreadyExists' => FileErrorView.alreadyExists,
  'unsupported' || 'unavailable' => FileErrorView.unsupported,
  _ => FileErrorView.io,
};

class EffectHost {
  EffectHost(this._platform, {bool observeSystemEvents = true}) {
    if (observeSystemEvents) {
      _system = _platform.systemEvents().listen(_onSystemEvent);
      _drops = _platform.fileDrops().listen(
        (file) => run(fileDropped(handle: file.handle)),
      );
    }
    if (_multiWindow) {
      _peer = _platform.stateChanges().listen((_) => _changes.add(null));
    }
  }

  final PlatformChannel _platform;
  final _events = StreamController<EventView>.broadcast();
  final _changes = StreamController<void>.broadcast();
  final _accepted = <Future<void>>{};
  final _draftSaves = <Future<void>>{};
  Timer? _wake;
  StreamSubscription<String>? _system;
  StreamSubscription<DroppedFile>? _drops;
  StreamSubscription<void>? _peer;
  bool _disposed = false;

  static bool get _multiWindow => defaultTargetPlatform == TargetPlatform.macOS;
  Stream<EventView> get events => _events.stream;
  Stream<void> get changes => _changes.stream;

  void _onSystemEvent(String name) {
    final event = switch (name) {
      'screenLocked' => SystemEventView.screenLocked,
      'willSleep' => SystemEventView.willSleep,
      'appActivated' => SystemEventView.appActivated,
      'appDeactivated' => SystemEventView.appDeactivated,
      _ => null,
    };
    if (event != null) run(reportSystemEvent(event: event));
  }

  Future<void> notifyChanged() async {
    if (_disposed) return;
    _changes.add(null);
    if (_multiWindow) await _platform.notifyStateChanged();
  }

  Future<void> run(FutureOr<ReplyView> response) {
    final task = _drive(response);
    _accepted.add(task);
    return task.whenComplete(() => _accepted.remove(task));
  }

  Future<void> _drive(FutureOr<ReplyView> response) async {
    final reply = await response;
    if (reply.changed) await notifyChanged();
    for (final event in reply.events) {
      if (!_disposed) _events.add(event);
    }
    for (final effect in reply.effects) {
      if (effect.saveEffect case final save?) {
        await runDraftSave(
          Future.value(DraftSaveReplyView(effects: [save], events: const [])),
        );
        continue;
      }
      final result = await _execute(effect);
      if (result != null) {
        await _drive(reportEffect(outcome: result, nowMs: _now()));
      }
    }
  }

  Future<void> activity() => run(reportActivity(nowMs: _now()));

  Future<({int fd, String? scope, String? value})> _openReadFile(
    String lease,
  ) async {
    final fd = await _platform.openFd(lease, 'read');
    try {
      final identity = await _platform.fileIdentity(fd);
      return (fd: fd, scope: identity?.scope, value: identity?.value);
    } catch (_) {
      await _platform.closeFd(fd);
      rethrow;
    }
  }

  Future<OutcomeView?> _execute(EffectView e) async {
    OutcomeView result(
      OutcomeKind kind, {
      BiometricMethod? biometric,
      FileSelectionView? selection,
      String? lease,
      int? fd,
      String? scope,
      String? identity,
      String? owner,
      Uint8List? bytes,
      FileErrorView? error,
      KeychainErrorView? keychainError,
      List<String> accounts = const [],
      String? account,
    }) => OutcomeView(
      kind: kind,
      token: e.token,
      bytes: bytes ?? Uint8List(0),
      accounts: accounts,
      biometric: biometric,
      selection: selection,
      lease: lease,
      fd: fd,
      identityScope: scope,
      identityValue: identity,
      owner: owner,
      error: error,
      keychainError: keychainError,
      account: account,
    );
    try {
      switch (e.kind) {
        case EffectKind.continueSave:
          return null;
        case EffectKind.pickOpenFile || EffectKind.createReference:
          final file = e.kind == EffectKind.pickOpenFile
              ? await _platform.pickOpenFile(e.extensions ?? const [])
              : await _platform.createReference(e.reference);
          // 显示名和目录由平台回执给出，宿主只转发。
          return result(
            OutcomeKind.fileSelected,
            selection: file == null
                ? null
                : FileSelectionView(
                    reference: file.reference,
                    fileName: file.displayName ?? '',
                    directory: file.directory,
                    writable: file.writable,
                  ),
          );
        case EffectKind.beginAccess:
          return result(
            OutcomeKind.accessLease,
            lease: await _platform.beginAccess(e.reference),
          );
        case EffectKind.openFile:
          final file = await _openReadFile(e.reference);
          return result(
            OutcomeKind.fileOpened,
            fd: file.fd,
            scope: file.scope,
            identity: file.value,
          );
        case EffectKind.endAccess:
          await _platform.endAccess(e.reference);
        case EffectKind.releaseDrop:
          await _platform.discardHandle(e.reference);
        case EffectKind.writeFile:
          await _platform.atomicReplace(e.reference, e.bytes);
          return result(OutcomeKind.fileWritten);
        case EffectKind.clipboardWrite:
          final text = claimClipboard(token: e.token);
          if (text == null) return null;
          return result(
            OutcomeKind.clipboardWritten,
            owner: await _platform.clipboardWrite(text),
          );
        case EffectKind.clipboardClearIfOwner:
          await _platform.clipboardClearIfOwner(e.owner);
        case EffectKind.pickNewFile:
          final reference = await _platform.pickNewFile(e.name ?? '');
          return result(
            OutcomeKind.newFilePicked,
            selection: reference == null
                ? null
                : FileSelectionView(reference: reference, fileName: ''),
          );
        case EffectKind.stageNewFile:
          final bytes = claimExportBytes(token: e.token);
          if (bytes == null) return null;
          try {
            await _platform.stageNewFile(e.reference, bytes);
            return result(OutcomeKind.newFileStaged);
          } finally {
            bytes.fillRange(0, bytes.length, 0);
          }
        case EffectKind.publishNewFile:
          if (!claimExportPublication(token: e.token)) return null;
          await _platform.publishNewFile(e.reference);
          return result(OutcomeKind.newFilePublished);
        case EffectKind.discardNewFile:
          await _platform.discardNewFile(e.reference);
        case EffectKind.openUrl:
          final url = claimOpenUrl(token: e.token);
          if (url == null) return null;
          return result(
            await _platform.openUrl(url)
                ? OutcomeKind.urlOpened
                : OutcomeKind.urlOpenFailed,
          );
        case EffectKind.revealInFileManager:
          await _platform.revealInFileManager(e.reference);
        case EffectKind.releaseReference:
          await _platform.releaseReference(e.reference);
        case EffectKind.wakeAt:
          _wake?.cancel();
          final delta = e.atMs - _now();
          _wake = Timer(
            Duration(milliseconds: delta.isNegative ? 0 : delta.toInt()),
            () => run(
              reportEffect(outcome: result(OutcomeKind.woke), nowMs: _now()),
            ),
          );
        case EffectKind.biometricCapability:
          final method = switch (await _platform.biometricCapability()) {
            BiometricCapability.touchId => BiometricMethod.touchId,
            BiometricCapability.faceId => BiometricMethod.faceId,
            BiometricCapability.fingerprint => BiometricMethod.fingerprint,
            BiometricCapability.windowsHello => BiometricMethod.windowsHello,
            BiometricCapability.other => BiometricMethod.device,
            BiometricCapability.unavailable => null,
          };
          return result(OutcomeKind.biometricCapability, biometric: method);
        case EffectKind.keychainPut:
          await _platform.keychainPut(e.account, e.bytes, e.policy);
          return result(OutcomeKind.keychainStored);
        case EffectKind.keychainGet:
          return result(
            OutcomeKind.keychainRead,
            bytes: await _platform.keychainGet(e.account),
          );
        case EffectKind.keychainDelete:
          await _platform.keychainDelete(e.account);
        case EffectKind.keychainList:
          return result(
            OutcomeKind.keychainListed,
            accounts: await _platform.keychainList(),
          );
        case null:
          throw StateError('Missing platform operation');
      }
    } on Exception catch (exception) {
      if (exception is! PlatformException &&
          exception is! MissingPluginException) {
        rethrow;
      }
      final code = exception is PlatformException
          ? exception.code
          : 'unavailable';
      final keychain = switch (code) {
        'cancelled' => KeychainErrorView.cancelled,
        'notFound' => KeychainErrorView.notFound,
        'unavailable' => KeychainErrorView.unavailable,
        _ => KeychainErrorView.failed,
      };
      final fileError = _fileError(code);
      return switch (e.kind) {
        EffectKind.biometricCapability => result(
          OutcomeKind.biometricCapability,
        ),
        EffectKind.pickOpenFile ||
        EffectKind.createReference ||
        EffectKind.beginAccess ||
        EffectKind.openFile => result(
          OutcomeKind.accessFailed,
          error: fileError,
        ),
        EffectKind.writeFile => result(
          OutcomeKind.fileWriteFailed,
          error: fileError,
        ),
        EffectKind.keychainGet => result(
          OutcomeKind.keychainReadFailed,
          keychainError: keychain,
        ),
        EffectKind.keychainPut => result(
          OutcomeKind.keychainStoreFailed,
          keychainError: keychain,
        ),
        EffectKind.keychainList => result(
          OutcomeKind.keychainListFailed,
          keychainError: keychain,
        ),
        EffectKind.keychainDelete => result(
          OutcomeKind.keychainDeleteFailed,
          account: e.account,
          keychainError: keychain,
        ),
        EffectKind.clipboardWrite => result(OutcomeKind.clipboardWritten),
        EffectKind.pickNewFile => result(
          OutcomeKind.newFilePickFailed,
          error: fileError,
        ),
        EffectKind.stageNewFile => result(
          OutcomeKind.newFileStageFailed,
          error: fileError,
        ),
        EffectKind.publishNewFile => result(
          OutcomeKind.newFilePublishFailed,
          error: fileError,
        ),
        EffectKind.openUrl => result(OutcomeKind.urlOpenFailed),
        // 无回执的资源收尾和文件显示请求不阻塞后续请求。
        _ => null,
      };
    }
    return null;
  }

  /// 等待已受理的整条请求链，包括关闭页面后返回的系统面板回执。
  Future<void> drain() async {
    while (_accepted.isNotEmpty) {
      await Future.wait(_accepted.toList());
    }
  }

  void dispose() {
    _disposed = true;
    _system?.cancel();
    _drops?.cancel();
    _peer?.cancel();
    _wake?.cancel();
    _events.close();
    _changes.close();
  }
}
