import 'dart:async' show Completer;

import 'package:flutter/foundation.dart' show ChangeNotifier, Key, UniqueKey;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

import '../src/rust/api/autofill.dart';

enum ChromeThirdPartyAutofillStatus { enabled, disabled, unknown }

class AndroidFillStatus {
  const AndroidFillStatus({
    required this.autofillEnabled,
    this.chromeThirdPartyAutofill = ChromeThirdPartyAutofillStatus.unknown,
    this.chromePackage,
  });

  final bool autofillEnabled;
  final ChromeThirdPartyAutofillStatus chromeThirdPartyAutofill;
  final String? chromePackage;
}

class PendingSystemFillRequest {
  const PendingSystemFillRequest({
    required this.mode,
    this.appId,
    this.webDomain,
    this.webScheme,
    this.rawCallingOrigin,
    this.webOriginVerifiedByOs = false,
    this.fieldSet = SystemAutofillFieldSetView.usernamePassword,
    this.requireUsernameAndPassword = false,
    this.pendingEntryToken,
    this.pendingRequiresConfirmation = false,
    this.targetLabel,
    this.requestJson,
    this.clientDataHashB64,
    this.apkCertSha256B64,
    this.rpId,
    this.username,
  });

  final String mode;
  final String? appId;
  final String? webDomain;
  final String? webScheme;
  final String? rawCallingOrigin;
  final bool webOriginVerifiedByOs;
  final SystemAutofillFieldSetView fieldSet;
  final bool requireUsernameAndPassword;
  final String? pendingEntryToken;
  final bool pendingRequiresConfirmation;
  final String? targetLabel;
  final String? requestJson;
  final String? clientDataHashB64;
  final String? apkCertSha256B64;
  final String? rpId;
  final String? username;

  SystemAutofillQueryView toQuery({String? search}) {
    final trimmedSearch = search?.trim();
    return SystemAutofillQueryView(
      target: SystemAutofillTargetView(
        appId: appId,
        webDomain: webDomain,
        webScheme: webScheme,
        webOriginVerifiedByOs: webOriginVerifiedByOs,
        rawVerifiedOrigin: rawCallingOrigin,
      ),
      fieldSet: fieldSet,
      search: trimmedSearch == null || trimmedSearch.isEmpty
          ? null
          : trimmedSearch,
      requireUsernameAndPassword: requireUsernameAndPassword,
    );
  }
}

enum SystemFillStatus {
  done,
  needsConfirmation,
  locked,
  expired,
  invalidToken,
  unavailable,
  failed,
}

/// Structured outcome of `completeFill`. Never carries credentials.
class SystemFillCompletion {
  const SystemFillCompletion(
    this.status, {
    this.targetLabel,
    this.entryTitle,
    this.error,
  });

  const SystemFillCompletion.failed({this.error})
    : status = SystemFillStatus.failed,
      targetLabel = null,
      entryTitle = null;

  final SystemFillStatus status;
  final String? targetLabel;
  final String? entryTitle;
  final String? error;

  bool get isDone => status == SystemFillStatus.done;

  static SystemFillCompletion _parse(Map<Object?, Object?>? raw) {
    if (raw == null) return const SystemFillCompletion.failed();
    final errorCode = raw['error'] as String?;
    final status = switch (raw['status']) {
      'done' => SystemFillStatus.done,
      'needsConfirmation' => SystemFillStatus.needsConfirmation,
      'locked' => SystemFillStatus.locked,
      'expired' => SystemFillStatus.expired,
      'invalidToken' => SystemFillStatus.invalidToken,
      'unavailable' => SystemFillStatus.unavailable,
      'error' => switch (errorCode) {
        'locked' => SystemFillStatus.locked,
        'expired' => SystemFillStatus.expired,
        'invalidToken' => SystemFillStatus.invalidToken,
        'unavailable' => SystemFillStatus.unavailable,
        _ => SystemFillStatus.failed,
      },
      _ => SystemFillStatus.failed,
    };
    return SystemFillCompletion(
      status,
      targetLabel: raw['targetLabel'] as String?,
      entryTitle: raw['entryTitle'] as String?,
      error: errorCode,
    );
  }
}

sealed class _PendingFillRead {
  const _PendingFillRead();
}

final class _PendingFillActive extends _PendingFillRead {
  const _PendingFillActive(this.request);
  final PendingSystemFillRequest request;
}

final class _PendingFillParked extends _PendingFillRead {
  const _PendingFillParked();
}

final class _PendingFillUnavailable extends _PendingFillRead {
  const _PendingFillUnavailable();
}

class AndroidFillBridge {
  const AndroidFillBridge();

  static const _channel = MethodChannel('keeva/system_fill');

  void setPendingFillRequestChangedHandler(Future<bool> Function()? handler) {
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pendingFillRequestChanged') {
        return await handler();
      }
      throw MissingPluginException(call.method);
    });
  }

  Future<AndroidFillStatus?> getSystemFillStatus() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getSystemFillStatus',
      );
      if (raw == null) return null;
      final chromeStatus = switch (raw['chromeThirdPartyAutofill']) {
        'enabled' => ChromeThirdPartyAutofillStatus.enabled,
        'disabled' => ChromeThirdPartyAutofillStatus.disabled,
        _ => ChromeThirdPartyAutofillStatus.unknown,
      };
      final chromePkg = raw['chromePackage'];
      return AndroidFillStatus(
        autofillEnabled: raw['autofillEnabled'] == true,
        chromeThirdPartyAutofill: chromeStatus,
        chromePackage: chromePkg is String && chromePkg.isNotEmpty
            ? chromePkg
            : null,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> openSystemFillSettings({
    String? target,
    String? packageName,
  }) async {
    try {
      final args = target == null
          ? null
          : <String, Object?>{'target': target, 'packageName': ?packageName};
      return await _channel.invokeMethod<bool>(
            'openSystemFillSettings',
            args,
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<PendingSystemFillRequest?> getPendingFillRequest() async =>
      switch (await _readPendingFillRequest()) {
        _PendingFillActive(:final request) => request,
        _PendingFillParked() || _PendingFillUnavailable() => null,
      };

  Future<_PendingFillRead> _readPendingFillRequest() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getPendingFillRequest',
      );
      if (raw == null) return const _PendingFillUnavailable();
      final state = raw['state'];
      if (state == 'parked') {
        return raw['mode'] == null
            ? const _PendingFillParked()
            : const _PendingFillUnavailable();
      }
      if (state != 'active') {
        return const _PendingFillUnavailable();
      }
      final mode = raw['mode'];
      if (mode is! String || mode.isEmpty) {
        return const _PendingFillUnavailable();
      }
      return _PendingFillActive(
        PendingSystemFillRequest(
          mode: mode,
          appId: _optionalString(raw['appId']),
          webDomain: _optionalString(raw['webDomain']),
          webScheme: _optionalString(raw['webScheme']),
          rawCallingOrigin: _optionalString(raw['rawCallingOrigin']),
          webOriginVerifiedByOs: _optionalBool(raw['webOriginVerifiedByOs']),
          fieldSet: _parseFieldSet(_optionalString(raw['fieldSet'])),
          requireUsernameAndPassword: _optionalBool(
            raw['requireUsernameAndPassword'],
          ),
          pendingEntryToken: _optionalString(raw['pendingEntryToken']),
          pendingRequiresConfirmation: _optionalBool(
            raw['pendingRequiresConfirmation'],
          ),
          targetLabel: _optionalString(raw['targetLabel']),
          requestJson: _optionalString(raw['requestJson']),
          clientDataHashB64: _optionalString(raw['clientDataHashB64']),
          apkCertSha256B64: _optionalString(raw['apkCertSha256B64']),
          rpId: _optionalString(raw['rpId']),
          username: _optionalString(raw['username']),
        ),
      );
    } on MissingPluginException {
      return const _PendingFillUnavailable();
    } on PlatformException {
      return const _PendingFillUnavailable();
    } on FormatException {
      return const _PendingFillUnavailable();
    } on TypeError {
      return const _PendingFillUnavailable();
    }
  }

  static String? _optionalString(Object? value) {
    if (value == null) return null;
    if (value is String) return value;
    throw const FormatException('Expected string field in fill request.');
  }

  static bool _optionalBool(Object? value) {
    if (value == null) return false;
    if (value is bool) return value;
    throw const FormatException('Expected bool field in fill request.');
  }

  /// Completes the fill. Sends only the entry token and the confirmation flag.
  /// The host releases credentials through JNI; they never reach Dart.
  /// `title` and `username` are display data for the `credential_auth` entry.
  Future<SystemFillCompletion> completeFill({
    required String entryToken,
    String? title,
    String? username,
    bool confirmed = false,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'completeFill',
        <String, Object?>{
          'entryToken': entryToken,
          'title': title,
          'username': username,
          'confirmed': confirmed,
        },
      );
      return SystemFillCompletion._parse(raw);
    } on MissingPluginException {
      return const SystemFillCompletion.failed();
    } on PlatformException {
      return const SystemFillCompletion.failed();
    }
  }

  Future<void> cancelFill() async {
    try {
      await _channel.invokeMethod<void>('cancelFill');
    } on MissingPluginException {
      // Nothing to cancel in tests without host channel.
    } on PlatformException {
      // Activity may already be closing.
    }
  }

  /// Completes a passkey assertion (`passkey_assert` / `passkey_auth`).
  /// Signed WebAuthn JSON stays inside the native host and never crosses Dart.
  Future<SystemFillCompletion> completePasskeyAssert({
    required String entryToken,
    String? title,
    String? username,
    bool confirmed = false,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'completePasskeyAssert',
        <String, Object?>{
          'entryToken': entryToken,
          'title': title,
          'username': username,
          'confirmed': confirmed,
        },
      );
      return SystemFillCompletion._parse(raw);
    } on MissingPluginException {
      return const SystemFillCompletion.failed();
    } on PlatformException {
      return const SystemFillCompletion.failed();
    }
  }

  /// Releases a persisted passkey registration receipt strictly after verified save.
  Future<SystemFillCompletion> completePasskeyCreate({
    required String sessionId,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'completePasskeyCreate',
        <String, Object?>{'sessionId': sessionId},
      );
      return SystemFillCompletion._parse(raw);
    } on MissingPluginException {
      return const SystemFillCompletion.failed();
    } on PlatformException {
      return const SystemFillCompletion.failed();
    }
  }

  Future<void> failPasskeyRequest({
    required String error,
    String? message,
  }) async {
    try {
      await _channel.invokeMethod<void>('failPasskeyRequest', <String, Object?>{
        'error': error,
        'message': ?message,
      });
    } on MissingPluginException {
      // Nothing to fail in tests without host channel.
    } on PlatformException {
      // Activity may already be closing.
    }
  }

  static SystemAutofillFieldSetView _parseFieldSet(String? wire) =>
      switch (wire) {
        'username' => SystemAutofillFieldSetView.username,
        'password' => SystemAutofillFieldSetView.password,
        'totp' => SystemAutofillFieldSetView.totp,
        _ => SystemAutofillFieldSetView.usernamePassword,
      };
}

class AutofillBridgeController extends ChangeNotifier {
  AutofillBridgeController({
    required this.bridge,
    this.onRefreshPlatform,
    this.onParkCleanup,
    PendingSystemFillRequest? initialRequest,
  }) : _request = initialRequest;

  final AndroidFillBridge bridge;
  final Future<void> Function()? onRefreshPlatform;
  final Future<bool> Function()? onParkCleanup;
  PendingSystemFillRequest? _request;
  Key _requestKey = UniqueKey();
  bool _disposed = false;
  bool _listening = false;
  int _generation = 0;
  Completer<bool>? _pendingFrameWait;

  PendingSystemFillRequest? get request => _request;
  Key get requestKey => _requestKey;

  void listen() {
    if (_disposed || _listening) return;
    _listening = true;
    bridge.setPendingFillRequestChangedHandler(reloadPendingRequest);
  }

  void _cancelPendingFrameWait() {
    final pending = _pendingFrameWait;
    _pendingFrameWait = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(false);
    }
  }

  Future<bool> reloadPendingRequest() {
    if (_disposed) return Future<bool>.value(false);
    final generation = ++_generation;
    _cancelPendingFrameWait();
    if (_request != null) {
      _request = null;
      notifyListeners();
    }
    if (_disposed || generation != _generation) {
      return Future<bool>.value(false);
    }
    return _runReload(generation);
  }

  Future<bool> _runReload(int generation) async {
    if (_disposed || generation != _generation) return false;
    try {
      await onRefreshPlatform?.call();
    } catch (_) {
      return false;
    }
    if (_disposed || generation != _generation) return false;
    final pending = await bridge._readPendingFillRequest();
    if (_disposed || generation != _generation) return false;
    switch (pending) {
      case _PendingFillUnavailable():
        return false;
      case _PendingFillActive(:final request):
        _request = request;
        _requestKey = UniqueKey();
        notifyListeners();
        return false;
      case _PendingFillParked():
        if (hasListeners) {
          final unmounted = await _waitForRenderFrame(generation);
          if (!unmounted ||
              _disposed ||
              generation != _generation ||
              _request != null) {
            return false;
          }
        }
        if (onParkCleanup case final cleanup?) {
          final bool cleaned;
          try {
            cleaned = await cleanup();
          } catch (_) {
            return false;
          }
          if (!cleaned ||
              _disposed ||
              generation != _generation ||
              _request != null) {
            return false;
          }
          if (hasListeners) {
            final finalized = await _waitForRenderFrame(generation);
            if (!finalized ||
                _disposed ||
                generation != _generation ||
                _request != null) {
              return false;
            }
          }
        }
        return !_disposed && generation == _generation && _request == null;
    }
  }

  Future<bool> _waitForRenderFrame(int generation) async {
    final binding = WidgetsBinding.instance;
    if (!binding.framesEnabled) return false;
    final completer = Completer<bool>();
    _pendingFrameWait = completer;
    void finish(bool value) {
      if (identical(_pendingFrameWait, completer)) {
        _pendingFrameWait = null;
      }
      if (!completer.isCompleted) {
        completer.complete(value);
      }
    }

    final observer = _FrameLifecycleObserver(() {
      if (!binding.framesEnabled) {
        finish(false);
      }
    });
    binding.addObserver(observer);
    try {
      binding.addPostFrameCallback((_) {
        finish(!_disposed && generation == _generation && _request == null);
      });
      binding.scheduleFrame();
      return await completer.future;
    } finally {
      binding.removeObserver(observer);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _cancelPendingFrameWait();
    if (_listening) {
      _listening = false;
      bridge.setPendingFillRequestChangedHandler(null);
    }
    super.dispose();
  }
}

class _FrameLifecycleObserver with WidgetsBindingObserver {
  _FrameLifecycleObserver(this.onStateChanged);

  final void Function() onStateChanged;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    onStateChanged();
  }
}
