// Rust owns operation rules and tokens. This host transports effects and receipts.
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart'
    show TargetPlatform, VoidCallback, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/remote.dart' as remote;
import '../src/rust/api/session.dart';

BigInt _now() => BigInt.from(DateTime.now().millisecondsSinceEpoch);

FileErrorView _fileError(String code, {bool write = false}) => switch (code) {
  'notFound' => FileErrorView.notFound,
  'permissionDenied' => FileErrorView.permissionDenied,
  'tooLarge' => FileErrorView.tooLarge,
  'alreadyExists' => FileErrorView.alreadyExists,
  'invalidReference' => FileErrorView.invalidReference,
  'unsupported' || 'unavailable' => FileErrorView.unsupported,
  'io' => FileErrorView.io,
  'outcomeUncertain' => FileErrorView.outcomeUncertain,
  _ => write ? FileErrorView.outcomeUncertain : FileErrorView.io,
};

KeychainErrorView _keychainError(String code) => switch (code) {
  'cancelled' => KeychainErrorView.cancelled,
  'notFound' => KeychainErrorView.notFound,
  'unsupported' || 'unavailable' => KeychainErrorView.unavailable,
  _ => KeychainErrorView.failed,
};

ImageReadErrorView _imageReadError(String code) => switch (code) {
  'empty' => ImageReadErrorView.empty,
  'tooLarge' => ImageReadErrorView.tooLarge,
  'permissionDenied' => ImageReadErrorView.permissionDenied,
  'cancelled' => ImageReadErrorView.cancelled,
  'unavailable' => ImageReadErrorView.unavailable,
  'unsupported' => ImageReadErrorView.unsupported,
  _ => ImageReadErrorView.failed,
};

WebAuthErrorView _webAuthError(String code) => switch (code) {
  'cancelled' => WebAuthErrorView.cancelled,
  'unsupported' || 'unavailable' => WebAuthErrorView.unsupported,
  _ => WebAuthErrorView.failed,
};

SystemErrorView? _systemError(Object? details) {
  if (details case {'domain': final String name, 'code': final int code}
      when code >= -0x80000000 && code <= 0x7fffffff) {
    final domain = switch (name) {
      'cocoa' => SystemErrorDomainView.cocoa,
      'posix' => SystemErrorDomainView.posix,
      'local_authentication' => SystemErrorDomainView.localAuthentication,
      'os_status' => SystemErrorDomainView.osStatus,
      'http' => SystemErrorDomainView.http,
      'tls' => SystemErrorDomainView.tls,
      _ => null,
    };
    if (domain != null) return SystemErrorView(domain: domain, code: code);
  }
  return null;
}

FileIdentityView? _identity(FileIdentity? value) => value == null
    ? null
    : FileIdentityView(scope: value.scope, value: value.value);

FileSelectionView? _selection(PickedFile? value) => value == null
    ? null
    : FileSelectionView(
        reference: value.reference,
        displayName: value.displayName,
        directory: value.directory,
        writable: value.writable,
      );

bool usesDesktopWindows(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  _ => false,
};

class _DropRegistration {
  const _DropRegistration(this.context, this.onDrop);

  final DropContextView context;
  final void Function(Future<List<EventView>> task)? onDrop;
}

class EffectHost {
  EffectHost(
    this._platform, {
    bool observeSystemEvents = true,
    BigInt Function()? clock,
  }) : _clock = clock ?? _now {
    if (observeSystemEvents) {
      _ipc = _platform.localIpcEvents().listen(_onLocalIpcEvent);
      _system = _platform.systemEvents().listen(_onSystemEvent);
      _drops = _platform.fileDrops().listen((file) {
        final active = _dropRegistration;
        final task = run(
          fileDropped(handle: file.handle, context: active?.context),
        );
        active?.onDrop?.call(task);
      });
    }
    if (usesDesktopWindows(defaultTargetPlatform)) {
      _peer = _platform.stateChanges().listen((_) {
        if (_disposed) return;
        _changes.add(null);
        if (observeSystemEvents && _wakeAt != null) {
          _wake?.cancel();
          _reportWake();
        }
      });
    }
  }

  final PlatformChannel _platform;
  final BigInt Function() _clock;
  // Deliver the reply's events before the caller starts its next action.
  final _events = StreamController<EventView>.broadcast(sync: true);
  final _changes = StreamController<void>.broadcast();
  final _accepted = <Future<List<EventView>>>{};
  final _saves = <Future<List<EventView>>>{};
  Timer? _wake;
  BigInt? _wakeAt;
  StreamSubscription<LocalIpcEvent>? _ipc;
  final _ipcReplies = <String, Future<List<EventView>>>{};
  final _ipcMessages = <String, Future<ReplyView>>{};
  StreamSubscription<String>? _system;
  StreamSubscription<DroppedFile>? _drops;
  _DropRegistration? _dropRegistration;
  StreamSubscription<void>? _peer;
  bool _disposed = false;

  Stream<EventView> get events => _events.stream;
  Stream<void> get changes => _changes.stream;

  /// Registers the active window drop context until its owner releases it.
  VoidCallback pushDropContext(
    DropContextView context, {
    void Function(Future<List<EventView>> task)? onDrop,
  }) {
    final registration = _DropRegistration(context, onDrop);
    _dropRegistration = registration;
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (identical(_dropRegistration, registration)) _dropRegistration = null;
    };
  }

  void _onLocalIpcEvent(LocalIpcEvent event) {
    if (_disposed) return;
    // Messages use the worker pool in wire order. Disconnect bypasses this
    // queue so Rust can revoke an image decode that is still in flight.
    final FutureOr<ReplyView> reply;
    switch (event) {
      case LocalIpcConnected(:final connectionId, :final peer):
        reply = autofillLocalConnected(
          connectionId: connectionId,
          peer: peer,
          nowMs: _clock(),
        );
      case LocalIpcMessage(:final connectionId, :final bytes):
        final receivedAt = _clock();
        Future<ReplyView> receive() async {
          try {
            return await autofillLocalMessage(
              connectionId: connectionId,
              bytes: bytes,
              nowMs: receivedAt,
            );
          } finally {
            wipeBytes(bytes);
          }
        }
        final previous = _ipcMessages[connectionId];
        final message = previous == null
            ? receive()
            : previous.then(
                (_) => receive(),
                onError: (Object error, StackTrace stack) => receive(),
              );
        _ipcMessages[connectionId] = message;
        void release() {
          if (identical(_ipcMessages[connectionId], message)) {
            _ipcMessages.remove(connectionId);
          }
        }
        unawaited(
          message.then<void>(
            (_) => release(),
            onError: (Object error, StackTrace stack) => release(),
          ),
        );
        reply = message;
      case LocalIpcDisconnected(:final connectionId):
        reply = autofillLocalDisconnected(
          connectionId: connectionId,
          nowMs: _clock(),
        );
    }
    unawaited(_deliverLocalReply(event.connectionId, reply));
  }

  // A connection can receive another frame while a prior reply is still
  // notifying the settings window or waiting for a native operation. Register
  // every reply with drain now, and dispatch its effects in receive order.
  Future<void> _deliverLocalReply(String id, FutureOr<ReplyView> reply) async {
    final previous = _ipcReplies[id];
    final task = run(
      previous == null
          ? reply
          : previous.then(
              (_) => reply,
              onError: (Object error, StackTrace stack) => reply,
            ),
    );
    _ipcReplies[id] = task;
    try {
      await task;
    } finally {
      if (identical(_ipcReplies[id], task)) _ipcReplies.remove(id);
    }
  }

  void _onSystemEvent(String name) {
    if (_disposed) return;
    final event = switch (name) {
      'screenLocked' => SystemEventView.screenLocked,
      'willSleep' => SystemEventView.willSleep,
      'didWake' => SystemEventView.didWake,
      'appActivated' => SystemEventView.appActivated,
      'appDeactivated' => SystemEventView.appDeactivated,
      _ => null,
    };
    if (event == SystemEventView.didWake ||
        event == SystemEventView.appActivated) {
      final atMs = _wakeAt;
      if (atMs != null) _scheduleWake(atMs, force: true);
    }
    if (event != null) run(reportSystemEvent(event: event));
  }

  Future<void> notifyChanged() async {
    if (_disposed) return;
    _changes.add(null);
    if (usesDesktopWindows(defaultTargetPlatform)) {
      try {
        await _platform.notifyStateChanged();
      } on MissingPluginException {
        // A host without a peer window can still finish this effect chain.
      } on PlatformException {
        // Peer notification is independent of executing a pending effect.
      }
    }
  }

  Future<List<EventView>> run(FutureOr<ReplyView> response) {
    final task = _drive(response);
    _accepted.add(task);
    return task.whenComplete(() => _accepted.remove(task));
  }

  Future<List<EventView>> submitAccessIntent(AccessIntent intent) =>
      run(submitAccessAt(intent: intent, nowMs: _clock()));

  Future<List<EventView>> openRemoteVaultAt({
    required String connectionId,
    required String path,
    String? fileId,
  }) => run(
    remote.openRemoteVault(
      connectionId: connectionId,
      path: path,
      fileId: fileId,
      nowMs: _clock(),
    ),
  );

  Future<List<EventView>> openOfflineCacheAt({required String vaultId}) =>
      run(remote.openOfflineCache(vaultId: vaultId, nowMs: _clock()));

  Future<List<EventView>> runSave(FutureOr<ReplyView> response) {
    final task = run(response);
    _saves.add(task);
    return task.whenComplete(() => _saves.remove(task));
  }

  Future<List<EventView>> _drive(FutureOr<ReplyView> response) async {
    final events = <EventView>[];
    final queue = Queue<EffectView>();
    Future<void> accept(ReplyView reply) async {
      queue.addAll(reply.effects);
      events.addAll(reply.events);
      if (reply.changed) await notifyChanged();
      if (!_disposed) {
        for (final event in reply.events) {
          _events.add(event);
        }
      }
    }

    await accept(await response);
    while (queue.isNotEmpty) {
      final effect = queue.removeFirst();
      if (effect case EffectView_RunHttpTask(:final token, :final mutating)) {
        if (mutating && !claimEffect(token: token)) continue;
        await accept(await runHttpTask(token: token, nowMs: _clock()));
        continue;
      }
      final outcome = await _execute(effect);
      if (outcome == null) continue;
      final bytes = switch (outcome) {
        OutcomeInput_FileRead(:final read) => read?.bytes,
        OutcomeInput_KeychainRead(:final bytes) => bytes,
        OutcomeInput_ClipboardImageRead(:final bytes) => bytes,
        OutcomeInput_ScreenImageCaptured(:final bytes) => bytes,
        OutcomeInput_PhotoImagePicked(:final bytes) => bytes,
        OutcomeInput_CameraImageCaptured(:final bytes) => bytes,
        _ => null,
      };
      final ReplyView reply;
      try {
        reply = await reportEffect(outcome: outcome, nowMs: _clock());
      } finally {
        wipeBytes(bytes);
      }
      await accept(reply);
    }
    return events;
  }

  void _scheduleWake(BigInt atMs, {bool force = false}) {
    if (_disposed) return;
    final current = _clock();
    final pending = _wakeAt;
    if (!force && pending != null && pending <= atMs && pending > current) {
      return;
    }
    final target = pending != null && pending < atMs ? pending : atMs;
    _wake?.cancel();
    _wakeAt = target;
    final delta = target - current;
    _wake = Timer(
      Duration(milliseconds: delta.isNegative ? 0 : delta.toInt()),
      _reportWake,
    );
  }

  void _reportWake() {
    _wake = null;
    _wakeAt = null;
    if (_disposed) return;
    unawaited(
      run(reportEffect(outcome: const OutcomeInput.woke(), nowMs: _clock())),
    );
  }

  Future<void> activity() async => await run(reportActivity(nowMs: _clock()));

  Future<OutcomeInput?> _execute(EffectView effect) async {
    try {
      switch (effect) {
        case EffectView_PickOpenFile(:final token, :final extensions):
          final file = await _platform.pickOpenFile(extensions);
          return OutcomeInput.openFilePicked(
            token: token,
            file: _selection(file),
          );
        case EffectView_PickSaveFile(
          :final token,
          :final suggestedName,
          :final extensions,
        ):
          final grant = await _platform.pickSaveFile(suggestedName, extensions);
          return OutcomeInput.saveFilePicked(
            token: token,
            grant: grant == null
                ? null
                : SaveGrantView(
                    token: grant.token,
                    displayName: grant.displayName,
                    directory: grant.directory,
                  ),
          );
        case EffectView_LocalIpcListen(:final token, :final endpoint):
          await _platform.localIpcListen(endpoint);
          return OutcomeInput.localIpcListening(token: token);
        case EffectView_LocalIpcStop(:final token, :final endpoint):
          await _platform.localIpcStop(endpoint);
          return OutcomeInput.localIpcStopped(token: token);
        case EffectView_LocalIpcSend(
          :final token,
          :final connectionId,
          :final bytes,
        ):
          try {
            if (!claimEffect(token: token)) {
              return OutcomeInput.localIpcSent(
                token: token,
                error: FileErrorView.invalidReference,
              );
            }
            await _platform.localIpcSend(connectionId, bytes);
            return OutcomeInput.localIpcSent(token: token);
          } finally {
            wipeBytes(bytes);
          }
        case EffectView_LocalIpcClose(:final token, :final connectionId):
          await _platform.localIpcClose(connectionId);
          return OutcomeInput.localIpcClosed(token: token);
        case EffectView_CreateReference(:final token, :final handle):
          final file = await _platform.createReference(handle);
          return OutcomeInput.referenceCreated(
            token: token,
            file: _selection(file),
          );
        case EffectView_ReleaseReference(:final reference):
          await _platform.releaseReference(reference);
        case EffectView_DiscardHandle(:final handle):
          await _platform.discardHandle(handle);
        case EffectView_ReadFile(
          :final token,
          :final reference,
          :final maxBytes,
        ):
          final read = await _platform.readFile(reference, maxBytes.toInt());
          return OutcomeInput.fileRead(
            token: token,
            read: FileReadView(
              bytes: read.bytes,
              identity: _identity(read.identity),
              writable: read.writable,
            ),
          );
        case EffectView_AtomicReplace(
          :final token,
          :final reference,
          :final bytes,
        ):
          try {
            if (!claimEffect(token: token)) return null;
            final identity = await _platform.atomicReplace(reference, bytes);
            return OutcomeInput.fileReplaced(
              token: token,
              identity: _identity(identity),
            );
          } finally {
            wipeBytes(bytes);
          }
        case EffectView_WriteNewFile(:final token, :final grant, :final bytes):
          try {
            if (!claimEffect(token: token)) return null;
            final file = await _platform.writeNewFile(grant, bytes);
            return OutcomeInput.newFileWritten(
              token: token,
              created: CreatedFileView(
                reference: file.reference,
                displayName: file.displayName,
                directory: file.directory,
                identity: _identity(file.identity),
              ),
            );
          } finally {
            wipeBytes(bytes);
          }
        case EffectView_DiscardSaveGrant(:final grant):
          await _platform.discardSaveGrant(grant);
        case EffectView_KeychainPut(
          :final token,
          :final account,
          :final policy,
          :final bytes,
        ):
          try {
            if (!claimEffect(token: token)) return null;
            await _platform.keychainPut(account, bytes, policy);
            return OutcomeInput.keychainStored(token: token);
          } finally {
            wipeBytes(bytes);
          }
        case EffectView_KeychainGet(
          :final token,
          :final account,
          :final prompt,
        ):
          return OutcomeInput.keychainRead(
            token: token,
            bytes: await _platform.keychainGet(account, prompt: prompt),
          );
        case EffectView_KeychainDelete(:final token, :final account):
          await _platform.keychainDelete(account);
          return OutcomeInput.keychainDeleted(token: token);
        case EffectView_KeychainList(:final token):
          return OutcomeInput.keychainListed(
            token: token,
            accounts: await _platform.keychainList(),
          );
        case EffectView_BiometricCapability(:final token):
          final method = switch (await _platform.biometricCapability()) {
            BiometricCapability.touchId => BiometricMethod.touchId,
            BiometricCapability.faceId => BiometricMethod.faceId,
            BiometricCapability.fingerprint => BiometricMethod.fingerprint,
            BiometricCapability.windowsHello => BiometricMethod.windowsHello,
            BiometricCapability.other => BiometricMethod.device,
            BiometricCapability.unavailable => null,
          };
          return OutcomeInput.biometricCapability(token: token, method: method);
        case EffectView_ClipboardWrite(
          :final token,
          :final text,
          :final concealed,
        ):
          if (!claimEffect(token: token)) return null;
          return OutcomeInput.clipboardWritten(
            token: token,
            clipboardToken: await _platform.clipboardWrite(
              text,
              concealed: concealed,
            ),
          );
        case EffectView_ClipboardClearIfToken(
          :final token,
          :final clipboardToken,
        ):
          final cleared = await _platform.clipboardClearIfToken(clipboardToken);
          return OutcomeInput.clipboardCleared(
            token: token,
            result: cleared
                ? ClipboardClearResultView.cleared
                : ClipboardClearResultView.ownerChanged,
          );
        case EffectView_ClipboardReadImage(
          :final token,
          :final maxEdgePx,
          :final maxBytes,
        ):
          return OutcomeInput.clipboardImageRead(
            token: token,
            bytes: await _platform.clipboardReadImage(
              maxEdgePx: maxEdgePx,
              maxBytes: maxBytes.toInt(),
            ),
          );
        case EffectView_CaptureScreenImage(
          :final token,
          :final displayId,
          :final excludeSelf,
          :final maxEdgePx,
          :final maxBytes,
        ):
          return OutcomeInput.screenImageCaptured(
            token: token,
            bytes: await _platform.captureScreenImage(
              displayId: displayId,
              excludeSelf: excludeSelf,
              maxEdgePx: maxEdgePx,
              maxBytes: maxBytes.toInt(),
            ),
          );
        case EffectView_PickPhotoImage(
          :final token,
          :final maxEdgePx,
          :final maxBytes,
        ):
          return OutcomeInput.photoImagePicked(
            token: token,
            bytes: await _platform.pickPhotoImage(
              maxEdgePx: maxEdgePx,
              maxBytes: maxBytes.toInt(),
            ),
          );
        case EffectView_CaptureCameraImage(
          :final token,
          :final maxEdgePx,
          :final maxBytes,
        ):
          return OutcomeInput.cameraImageCaptured(
            token: token,
            bytes: await _platform.captureCameraImage(
              maxEdgePx: maxEdgePx,
              maxBytes: maxBytes.toInt(),
            ),
          );
        case EffectView_OpenUrl(:final token, :final url):
          if (!claimEffect(token: token)) return null;
          return OutcomeInput.urlOpened(
            token: token,
            opened: await _platform.openUrl(url),
          );
        case EffectView_OpenWebAuth(
          :final token,
          :final authUrl,
          :final callbackScheme,
        ):
          return OutcomeInput.webAuthOpened(
            token: token,
            callbackUrl: await _platform.openWebAuth(authUrl, callbackScheme),
          );
        case EffectView_RunHttpTask():
          return null;
        case EffectView_RevealInFileManager(:final reference):
          await _platform.revealInFileManager(reference);
        case EffectView_SetMenuItems(:final items):
          await _platform.setMenuItems({
            for (final item in items) item.id: item.enabled,
          });
        case EffectView_SetStatusItem(:final item):
          await _platform.setStatusItem(
            item == null
                ? null
                : {
                    'header': item.header,
                    'actions': [
                      for (final action in item.actions)
                        {
                          'id': action.id,
                          'title': action.title,
                          'enabled': action.enabled,
                        },
                    ],
                  },
          );
        case EffectView_ActivateWindow():
          await _platform.activateWindow();
        case EffectView_HideWindow():
          await _platform.hideWindow();
        case EffectView_RequestApplicationTermination():
          await _platform.requestApplicationTermination();
        case EffectView_WakeAt(:final atMs):
          _scheduleWake(atMs);
      }
    } on PlatformException catch (error) {
      return _failure(effect, error.code, _systemError(error.details));
    } on MissingPluginException {
      return _failure(effect, 'unsupported');
    } on FormatException {
      return _failure(effect, 'malformedResponse');
    }
    return null;
  }

  OutcomeInput? _failure(
    EffectView effect,
    String code, [
    SystemErrorView? systemError,
  ]) => switch (effect) {
    EffectView_PickOpenFile(:final token) => OutcomeInput.openFilePicked(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_PickSaveFile(:final token) => OutcomeInput.saveFilePicked(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_LocalIpcListen(:final token) => OutcomeInput.localIpcListening(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_LocalIpcStop(:final token) => OutcomeInput.localIpcStopped(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_LocalIpcSend(:final token) => OutcomeInput.localIpcSent(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_LocalIpcClose(:final token) => OutcomeInput.localIpcClosed(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_CreateReference(:final token) => OutcomeInput.referenceCreated(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_ReadFile(:final token) => OutcomeInput.fileRead(
      token: token,
      error: _fileError(code),
      systemError: systemError,
    ),
    EffectView_AtomicReplace(:final token) => OutcomeInput.fileReplaced(
      token: token,
      error: _fileError(code, write: true),
      systemError: systemError,
    ),
    EffectView_WriteNewFile(:final token) => OutcomeInput.newFileWritten(
      token: token,
      error: _fileError(code, write: true),
      systemError: systemError,
    ),
    EffectView_KeychainPut(:final token) => OutcomeInput.keychainStored(
      token: token,
      error: _keychainError(code),
      systemError: systemError,
    ),
    EffectView_KeychainGet(:final token) => OutcomeInput.keychainRead(
      token: token,
      error: _keychainError(code),
      systemError: systemError,
    ),
    EffectView_KeychainDelete(:final token) => OutcomeInput.keychainDeleted(
      token: token,
      error: _keychainError(code),
      systemError: systemError,
    ),
    EffectView_KeychainList(:final token) => OutcomeInput.keychainListed(
      token: token,
      error: _keychainError(code),
      systemError: systemError,
    ),
    EffectView_BiometricCapability(:final token) =>
      OutcomeInput.biometricCapability(token: token),
    EffectView_ClipboardWrite(:final token) => OutcomeInput.clipboardWritten(
      token: token,
    ),
    EffectView_ClipboardClearIfToken(:final token) =>
      OutcomeInput.clipboardCleared(
        token: token,
        result: ClipboardClearResultView.failed,
        systemError: systemError,
      ),
    EffectView_ClipboardReadImage(:final token) =>
      OutcomeInput.clipboardImageRead(
        token: token,
        error: _imageReadError(code),
        systemError: systemError,
      ),
    EffectView_CaptureScreenImage(:final token) =>
      OutcomeInput.screenImageCaptured(
        token: token,
        error: _imageReadError(code),
        systemError: systemError,
      ),
    EffectView_PickPhotoImage(:final token) => OutcomeInput.photoImagePicked(
      token: token,
      error: _imageReadError(code),
      systemError: systemError,
    ),
    EffectView_CaptureCameraImage(:final token) =>
      OutcomeInput.cameraImageCaptured(
        token: token,
        error: _imageReadError(code),
        systemError: systemError,
      ),
    EffectView_OpenWebAuth(:final token) => OutcomeInput.webAuthOpened(
      token: token,
      error: _webAuthError(code),
      systemError: systemError,
    ),
    EffectView_OpenUrl(:final token) => OutcomeInput.urlOpened(
      token: token,
      opened: false,
    ),
    _ => null,
  };

  Future<void> drain() async {
    while (_accepted.isNotEmpty) {
      await Future.wait(_accepted.toList());
    }
  }

  Future<void> drainSaves() async => await Future.wait(_saves.toList());

  void dispose() {
    _disposed = true;
    _wake?.cancel();
    _ipc?.cancel();
    _system?.cancel();
    _drops?.cancel();
    _dropRegistration = null;
    _peer?.cancel();
    _events.close();
    _changes.close();
  }
}
