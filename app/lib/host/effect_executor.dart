import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;
import 'package:flutter/services.dart';

import '../pages/shared/core_labels.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/session_views.dart';
import 'effect_errors.dart';
import 'effect_io_executor.dart';

bool isReadOnlyEffect(EffectView effect) => switch (effect) {
  EffectView_ReadFile() ||
  EffectView_KeychainGet() ||
  EffectView_KeychainList() ||
  EffectView_BiometricCapability() ||
  EffectView_ClipboardReadImage() ||
  EffectView_CaptureScreenImage() => true,
  EffectView_RunHttpTask(:final mutating) => !mutating,
  _ => false,
};

bool isCleanupEffect(EffectView effect) => switch (effect) {
  EffectView_ReleaseReference() ||
  EffectView_DiscardHandle() ||
  EffectView_DiscardSaveGrant() ||
  EffectView_KeychainDelete() ||
  EffectView_ClipboardClearIfToken() ||
  EffectView_LocalIpcStop() ||
  EffectView_LocalIpcClose() => true,
  EffectView_SetStatusItem(:final item) => item == null,
  _ => false,
};

bool isMutatingOutcomeEffect(EffectView effect) => switch (effect) {
  EffectView_AtomicReplace() ||
  EffectView_WriteNewFile() ||
  EffectView_LocalIpcSend() => true,
  _ => false,
};

Uint8List? effectSecretBytes(EffectView effect) => switch (effect) {
  EffectView_LocalIpcSend(:final bytes) => bytes,
  EffectView_AtomicReplace(:final bytes) => bytes,
  EffectView_WriteNewFile(:final bytes) => bytes,
  EffectView_KeychainPut(:final bytes) => bytes,
  _ => null,
};

Uint8List? outcomeSecretBytes(OutcomeInput? outcome) => switch (outcome) {
  OutcomeInput_FileRead(:final read) => read?.bytes,
  OutcomeInput_KeychainRead(:final bytes) => bytes,
  OutcomeInput_ClipboardImageRead(:final bytes) => bytes,
  OutcomeInput_ScreenImageCaptured(:final bytes) => bytes,
  OutcomeInput_PhotoImagePicked(:final bytes) => bytes,
  OutcomeInput_CameraImageCaptured(:final bytes) => bytes,
  _ => null,
};

Future<OutcomeInput?> executeEffect(
  PlatformChannel platform,
  EffectView effect,
  void Function(BigInt atMs) scheduleWake, {
  VoidCallback? onWindowActivated,
}) async {
  try {
    return await _dispatchEffect(
      platform,
      effect,
      scheduleWake,
      onWindowActivated: onWindowActivated,
    );
  } on PlatformException catch (error) {
    return effectFailureOutcome(
      effect,
      error.code,
      systemErrorView(error.details),
    );
  } on MissingPluginException {
    return effectFailureOutcome(effect, 'unsupported');
  } on FormatException {
    return effectFailureOutcome(
      effect,
      isMutatingOutcomeEffect(effect)
          ? 'outcomeUncertain'
          : 'malformedResponse',
    );
  } on Object catch (error) {
    debugPrint('EffectHost unexpected effect failure: ${error.runtimeType}');
    return effectFailureOutcome(
      effect,
      isMutatingOutcomeEffect(effect) ? 'outcomeUncertain' : 'unexpected',
    );
  }
}

Future<OutcomeInput?> _dispatchEffect(
  PlatformChannel platform,
  EffectView effect,
  void Function(BigInt atMs) scheduleWake, {
  VoidCallback? onWindowActivated,
}) => switch (effect) {
  EffectView_PickOpenFile() ||
  EffectView_PickSaveFile() ||
  EffectView_CreateReference() ||
  EffectView_ReleaseReference() ||
  EffectView_DiscardHandle() ||
  EffectView_ReadFile() ||
  EffectView_AtomicReplace() ||
  EffectView_WriteNewFile() ||
  EffectView_DiscardSaveGrant() => executeFileEffect(platform, effect),
  EffectView_LocalIpcListen() ||
  EffectView_LocalIpcStop() ||
  EffectView_LocalIpcSend() ||
  EffectView_LocalIpcClose() => executeIpcEffect(platform, effect),
  EffectView_KeychainPut() ||
  EffectView_KeychainGet() ||
  EffectView_KeychainDelete() ||
  EffectView_KeychainList() ||
  EffectView_BiometricCapability() => _executeKeychainEffect(platform, effect),
  EffectView_ClipboardWrite() || EffectView_ClipboardClearIfToken() =>
    executeClipboardEffect(platform, effect),
  EffectView_ClipboardReadImage() ||
  EffectView_CaptureScreenImage() ||
  EffectView_PickPhotoImage() ||
  EffectView_CaptureCameraImage() => executeImageEffect(platform, effect),
  _ => _executeWindowOrAuthEffect(
    platform,
    effect,
    scheduleWake,
    onWindowActivated: onWindowActivated,
  ),
};

Future<OutcomeInput?> _executeKeychainEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_KeychainPut(
      :final token,
      :final account,
      :final policy,
      :final bytes,
    ):
      try {
        if (!claimEffect(token: token)) return null;
        await platform.keychainPut(
          account,
          bytes,
          policy,
          prompt: policy == 'biometryCurrentSet' || policy == 'windowsHello'
              ? kEnableBiometricKeychainPrompt
              : '',
        );
        return OutcomeInput.keychainStored(token: token);
      } finally {
        wipeBytes(bytes);
      }
    case EffectView_KeychainGet(
      :final token,
      :final account,
      :final interactive,
    ):
      return OutcomeInput.keychainRead(
        token: token,
        bytes: await platform.keychainGet(
          account,
          prompt: interactive ? kInteractiveKeychainPrompt : '',
        ),
      );
    case EffectView_KeychainDelete(:final token, :final account):
      // Rust intentionally skips claim_effect for cleanup deletes across lock/epoch.
      await platform.keychainDelete(account);
      return OutcomeInput.keychainDeleted(token: token);
    case EffectView_KeychainList(:final token):
      return OutcomeInput.keychainListed(
        token: token,
        accounts: List<String>.of(await platform.keychainList()),
      );
    case EffectView_BiometricCapability(:final token):
      final method = switch (await platform.biometricCapability()) {
        BiometricCapability.touchId => BiometricMethod.touchId,
        BiometricCapability.faceId => BiometricMethod.faceId,
        BiometricCapability.fingerprint => BiometricMethod.fingerprint,
        BiometricCapability.windowsHello => BiometricMethod.windowsHello,
        BiometricCapability.other => BiometricMethod.device,
        BiometricCapability.unavailable => null,
      };
      return OutcomeInput.biometricCapability(token: token, method: method);
    default:
      return null;
  }
}

Future<OutcomeInput?> _executeWindowOrAuthEffect(
  PlatformChannel platform,
  EffectView effect,
  void Function(BigInt atMs) scheduleWake, {
  VoidCallback? onWindowActivated,
}) async {
  switch (effect) {
    case EffectView_OpenUrl(:final token, :final url):
      if (!claimEffect(token: token)) return null;
      return OutcomeInput.urlOpened(
        token: token,
        opened: await platform.openUrl(url),
      );
    case EffectView_OpenWebAuth(
      :final token,
      :final authUrl,
      :final callbackScheme,
    ):
      return OutcomeInput.webAuthOpened(
        token: token,
        callbackUrl: await platform.openWebAuth(authUrl, callbackScheme),
      );
    case EffectView_RunHttpTask():
      return null;
    case EffectView_RevealInFileManager(:final reference):
      await platform.revealInFileManager(reference);
    case EffectView_SetStatusItem(:final item):
      await platform.setStatusItem(_encodeStatusItem(item));
    case EffectView_ActivateWindow():
      await platform.activateWindow();
      onWindowActivated?.call();
    case EffectView_HideWindow():
      await platform.hideWindow();
    case EffectView_RequestApplicationTermination():
      await platform.requestApplicationTermination();
    case EffectView_WakeAt(:final atMs):
      scheduleWake(atMs);
    default:
      break;
  }
  return null;
}

Map<String, Object?>? _encodeStatusItem(StatusItemView? item) => item == null
    ? null
    : {
        'header': item.titleKind != null
            ? statusTitleLabel(item.titleKind!, item.vaultName)
            : item.header,
        'primaryReference': item.primaryReference,
        'actions': [
          for (final a in item.actions)
            {
              'id': a.id,
              'title': a.action != null ? menuItemLabel(a.action!) : a.title,
              'enabled': a.enabled,
              'reference': a.reference,
              'separatorBefore': a.separatorBefore,
            },
        ],
      };
