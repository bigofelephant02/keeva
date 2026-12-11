import '../pages/shared/core_labels.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/session_views.dart';

FileIdentityView? fileIdentityView(FileIdentity? value) => value == null
    ? null
    : FileIdentityView(scope: value.scope, value: value.value);

FileSelectionView? fileSelectionView(PickedFile? value) => value == null
    ? null
    : FileSelectionView(
        reference: value.reference,
        displayName: value.displayName,
        directory: value.directory,
        writable: value.writable,
      );

Future<OutcomeInput?> executeFileEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_PickOpenFile(:final token, :final extensions):
      final file = await platform.pickOpenFile(extensions);
      return OutcomeInput.openFilePicked(
        token: token,
        file: fileSelectionView(file),
      );
    case EffectView_PickSaveFile(
      :final token,
      :final suggestedName,
      :final extensions,
    ):
      final effectiveName = suggestedName.trim().isEmpty
          ? fallbackSaveName(extensions)
          : suggestedName;
      final grant = await platform.pickSaveFile(effectiveName, extensions);
      return OutcomeInput.saveFilePicked(
        token: token,
        grant: grant == null
            ? null
            : SaveGrantView(
                token: grant.token,
                displayName: grant.displayName,
                directory: grant.directory,
                destinationIdentity: fileIdentityView(
                  grant.destinationIdentity,
                ),
              ),
      );
    case EffectView_CreateReference(:final token, :final handle):
      final file = await platform.createReference(handle);
      return OutcomeInput.referenceCreated(
        token: token,
        file: fileSelectionView(file),
      );
    case EffectView_ReleaseReference(:final reference):
      await platform.releaseReference(reference);
    case EffectView_DiscardHandle(:final handle):
      await platform.discardHandle(handle);
    case EffectView_DiscardSaveGrant(:final grant):
      await platform.discardSaveGrant(grant);
    case EffectView_ReadFile() ||
        EffectView_AtomicReplace() ||
        EffectView_WriteNewFile():
      return _executeFileIoEffect(platform, effect);
    default:
      break;
  }
  return null;
}

Future<OutcomeInput?> _executeFileIoEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_ReadFile(:final token, :final reference, :final maxBytes):
      final read = await platform.readFile(reference, maxBytes.toInt());
      return OutcomeInput.fileRead(
        token: token,
        read: FileReadView(
          bytes: read.bytes,
          identity: fileIdentityView(read.identity),
          writable: read.writable,
        ),
      );
    case EffectView_AtomicReplace(:final token, :final reference, :final bytes):
      try {
        if (!claimEffect(token: token)) return null;
        final identity = await platform.atomicReplace(reference, bytes);
        return OutcomeInput.fileReplaced(
          token: token,
          identity: fileIdentityView(identity),
        );
      } finally {
        wipeBytes(bytes);
      }
    case EffectView_WriteNewFile(:final token, :final grant, :final bytes):
      try {
        if (!claimEffect(token: token)) return null;
        final file = await platform.writeNewFile(grant, bytes);
        return OutcomeInput.newFileWritten(
          token: token,
          created: CreatedFileView(
            reference: file.reference,
            displayName: file.displayName,
            directory: file.directory,
            identity: fileIdentityView(file.identity),
          ),
        );
      } finally {
        wipeBytes(bytes);
      }
    default:
      return null;
  }
}

Future<OutcomeInput?> executeIpcEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_LocalIpcListen(:final token, :final endpoint):
      await platform.localIpcListen(endpoint);
      return OutcomeInput.localIpcListening(token: token);
    case EffectView_LocalIpcStop(:final token, :final endpoint):
      await platform.localIpcStop(endpoint);
      return OutcomeInput.localIpcStopped(token: token);
    case EffectView_LocalIpcSend(
      :final token,
      :final connectionId,
      :final bytes,
    ):
      try {
        if (!claimEffect(token: token)) return null;
        await platform.localIpcSend(connectionId, bytes);
        return OutcomeInput.localIpcSent(token: token);
      } finally {
        wipeBytes(bytes);
      }
    case EffectView_LocalIpcClose(:final token, :final connectionId):
      await platform.localIpcClose(connectionId);
      return OutcomeInput.localIpcClosed(token: token);
    default:
      return null;
  }
}

Future<OutcomeInput?> executeClipboardEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_ClipboardWrite(:final token, :final text, :final concealed):
      if (!claimEffect(token: token)) return null;
      return OutcomeInput.clipboardWritten(
        token: token,
        clipboardToken: await platform.clipboardWrite(
          text,
          concealed: concealed,
        ),
      );
    case EffectView_ClipboardClearIfToken(:final token, :final clipboardToken):
      final result = await platform.clipboardClearIfToken(clipboardToken);
      return OutcomeInput.clipboardCleared(
        token: token,
        result: switch (result) {
          ClipboardClearResult.cleared => ClipboardClearResultView.cleared,
          ClipboardClearResult.ownerChanged =>
            ClipboardClearResultView.ownerChanged,
          ClipboardClearResult.failed => ClipboardClearResultView.failed,
        },
      );
    default:
      return null;
  }
}

Future<OutcomeInput?> executeImageEffect(
  PlatformChannel platform,
  EffectView effect,
) async {
  switch (effect) {
    case EffectView_ClipboardReadImage(
      :final token,
      :final maxEdgePx,
      :final maxBytes,
    ):
      return OutcomeInput.clipboardImageRead(
        token: token,
        bytes: await platform.clipboardReadImage(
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
        bytes: await platform.captureScreenImage(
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
        bytes: await platform.pickPhotoImage(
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
        bytes: await platform.captureCameraImage(
          maxEdgePx: maxEdgePx,
          maxBytes: maxBytes.toInt(),
        ),
      );
    default:
      return null;
  }
}
