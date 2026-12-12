import '../src/rust/api/session_views.dart';

FileErrorView fileErrorView(String code) => switch (code) {
  'notFound' => FileErrorView.notFound,
  'permissionDenied' => FileErrorView.permissionDenied,
  'tooLarge' => FileErrorView.tooLarge,
  'alreadyExists' => FileErrorView.alreadyExists,
  'invalidReference' => FileErrorView.invalidReference,
  'unsupported' || 'unavailable' => FileErrorView.unsupported,
  'io' => FileErrorView.io,
  'outcomeUncertain' => FileErrorView.outcomeUncertain,
  'unexpected' || _ => FileErrorView.unexpected,
};

KeychainErrorView keychainErrorView(String code) => switch (code) {
  'cancelled' => KeychainErrorView.cancelled,
  'notFound' => KeychainErrorView.notFound,
  'unsupported' || 'unavailable' => KeychainErrorView.unavailable,
  _ => KeychainErrorView.failed,
};

ImageReadErrorView imageReadErrorView(String code) => switch (code) {
  'empty' => ImageReadErrorView.empty,
  'tooLarge' => ImageReadErrorView.tooLarge,
  'permissionDenied' => ImageReadErrorView.permissionDenied,
  'cancelled' => ImageReadErrorView.cancelled,
  'unavailable' => ImageReadErrorView.unavailable,
  'unsupported' => ImageReadErrorView.unsupported,
  _ => ImageReadErrorView.failed,
};

WebAuthErrorView webAuthErrorView(String code) => switch (code) {
  'cancelled' => WebAuthErrorView.cancelled,
  'unsupported' || 'unavailable' => WebAuthErrorView.unsupported,
  _ => WebAuthErrorView.failed,
};

SystemErrorView? systemErrorView(Object? details) {
  if (details case {'domain': final String name, 'code': final int code}
      when code >= -0x80000000 && code <= 0x7fffffff) {
    final domain = switch (name) {
      'cocoa' => SystemErrorDomainView.cocoa,
      'posix' => SystemErrorDomainView.posix,
      'local_authentication' => SystemErrorDomainView.localAuthentication,
      'os_status' => SystemErrorDomainView.osStatus,
      'android_biometric' => SystemErrorDomainView.androidBiometric,
      'android_keystore' => SystemErrorDomainView.androidKeystore,
      'http' => SystemErrorDomainView.http,
      'tls' => SystemErrorDomainView.tls,
      'win32' => SystemErrorDomainView.win32,
      'h_result' || 'hresult' => SystemErrorDomainView.hResult,
      _ => null,
    };
    if (domain != null) return SystemErrorView(domain: domain, code: code);
  }
  return null;
}

OutcomeInput? effectFailureOutcome(
  EffectView effect,
  String code, [
  SystemErrorView? systemError,
]) =>
    _fileFailureOutcome(effect, code, systemError) ??
    _imageFailureOutcome(effect, code, systemError) ??
    _securityFailureOutcome(effect, code, systemError);

OutcomeInput? _fileFailureOutcome(
  EffectView effect,
  String code,
  SystemErrorView? systemError,
) => switch (effect) {
  EffectView_PickOpenFile(:final token) => OutcomeInput.openFilePicked(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_PickSaveFile(:final token) => OutcomeInput.saveFilePicked(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_LocalIpcListen(:final token) => OutcomeInput.localIpcListening(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_LocalIpcStop(:final token) => OutcomeInput.localIpcStopped(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_LocalIpcSend(:final token) => OutcomeInput.localIpcSent(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_LocalIpcClose(:final token) => OutcomeInput.localIpcClosed(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_CreateReference(:final token) => OutcomeInput.referenceCreated(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_ReadFile(:final token) => OutcomeInput.fileRead(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_AtomicReplace(:final token) => OutcomeInput.fileReplaced(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  EffectView_WriteNewFile(:final token) => OutcomeInput.newFileWritten(
    token: token,
    error: fileErrorView(code),
    systemError: systemError,
  ),
  _ => null,
};

OutcomeInput? _imageFailureOutcome(
  EffectView effect,
  String code,
  SystemErrorView? systemError,
) => switch (effect) {
  EffectView_ClipboardReadImage(:final token) =>
    OutcomeInput.clipboardImageRead(
      token: token,
      error: imageReadErrorView(code),
      systemError: systemError,
    ),
  EffectView_CaptureScreenImage(:final token) =>
    OutcomeInput.screenImageCaptured(
      token: token,
      error: imageReadErrorView(code),
      systemError: systemError,
    ),
  EffectView_PickPhotoImage(:final token) => OutcomeInput.photoImagePicked(
    token: token,
    error: imageReadErrorView(code),
    systemError: systemError,
  ),
  EffectView_CaptureCameraImage(:final token) =>
    OutcomeInput.cameraImageCaptured(
      token: token,
      error: imageReadErrorView(code),
      systemError: systemError,
    ),
  _ => null,
};

OutcomeInput? _securityFailureOutcome(
  EffectView effect,
  String code,
  SystemErrorView? systemError,
) => switch (effect) {
  EffectView_KeychainPut(:final token) => OutcomeInput.keychainStored(
    token: token,
    error: keychainErrorView(code),
    systemError: systemError,
  ),
  EffectView_KeychainGet(:final token) => OutcomeInput.keychainRead(
    token: token,
    error: keychainErrorView(code),
    systemError: systemError,
  ),
  EffectView_KeychainDelete(:final token) => OutcomeInput.keychainDeleted(
    token: token,
    error: keychainErrorView(code),
    systemError: systemError,
  ),
  EffectView_KeychainList(:final token) => OutcomeInput.keychainListed(
    token: token,
    error: keychainErrorView(code),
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
  EffectView_OpenWebAuth(:final token) => OutcomeInput.webAuthOpened(
    token: token,
    error: webAuthErrorView(code),
    systemError: systemError,
  ),
  EffectView_OpenUrl(:final token) => OutcomeInput.urlOpened(
    token: token,
    opened: false,
  ),
  _ => null,
};
