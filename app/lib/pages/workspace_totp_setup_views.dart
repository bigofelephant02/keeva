import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_draft.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/totp_preview_card.dart';

String totpSetupErrorText(
  TotpSetupErrorView error, [
  TotpSetupSourceView? source,
  TargetPlatform? platform,
]) => switch (error) {
  TotpSetupErrorView.multipleQrCodes => '不支持多个二维码',
  TotpSetupErrorView.noQrFound => '未识别到二维码',
  TotpSetupErrorView.notOtpAuth => '不是验证码二维码',
  TotpSetupErrorView.unsupportedHotp => '不支持 HOTP 验证码',
  TotpSetupErrorView.fileReadFailed ||
  TotpSetupErrorView.invalidImage => switch (source) {
    TotpSetupSourceView.clipboardImage => '无法读取剪贴板中的图片，请重新复制后重试',
    TotpSetupSourceView.screenCapture => '无法读取截取的屏幕图像，请重试',
    TotpSetupSourceView.cameraImage => '无法读取拍摄的图片，请重试',
    TotpSetupSourceView.photoImage => '无法读取所选相册图片，请更换图片重试',
    _ => '无法读取此图片，请确认文件完整后重试',
  },
  TotpSetupErrorView.unsupportedFormat => '仅支持 PNG 或 JPEG',
  TotpSetupErrorView.tooLarge => '图片过大，请缩小后重试',
  TotpSetupErrorView.clipboardEmpty => '剪贴板中没有图片',
  TotpSetupErrorView.screenUnavailable =>
    source == TotpSetupSourceView.cameraImage ? '当前设备没有可用相机' : '当前没有可用显示器',
  TotpSetupErrorView.unsupportedPlatform => '当前系统暂不支持此操作',
  TotpSetupErrorView.invalidConfig ||
  TotpSetupErrorView.unrecognizedTotp => '验证码配置无效',
  TotpSetupErrorView.screenPermissionDenied =>
    source == TotpSetupSourceView.cameraImage
        ? '未获得相机权限，请在系统设置中开启'
        : (platform ?? defaultTargetPlatform) == TargetPlatform.windows
        ? '无法截取当前屏幕，请确认窗口未被防截屏保护后重试'
        : (platform ?? defaultTargetPlatform) == TargetPlatform.linux
        ? '无法截取当前屏幕，请确认已允许截屏后重试'
        : '未获得屏幕录制权限，请在系统设置中开启',
  TotpSetupErrorView.readOnly => '密码库只读，无法设置验证码',
  TotpSetupErrorView.saveBlocked => '存在未解决的保存冲突，请先重新加载密码库',
  TotpSetupErrorView.busy => '正在保存草稿，请稍后再试',
  TotpSetupErrorView.staleSession ||
  TotpSetupErrorView.staleRevision ||
  TotpSetupErrorView.noDraft => '草稿已失效，请关闭后重试',
};

bool isPersistentTotpSetupError(TotpSetupErrorView error) => switch (error) {
  TotpSetupErrorView.screenPermissionDenied ||
  TotpSetupErrorView.readOnly ||
  TotpSetupErrorView.saveBlocked ||
  TotpSetupErrorView.staleSession ||
  TotpSetupErrorView.staleRevision ||
  TotpSetupErrorView.noDraft => true,
  _ => false,
};

class TotpSetupFocus {
  final input = FocusNode();
  final image = FocusNode();
  final paste = FocusNode();
  final screen = FocusNode();
  final camera = FocusNode();
  final album = FocusNode();
  final manual = FocusNode();
  final confirm = FocusNode();

  void dispose() {
    for (final node in [
      input,
      image,
      paste,
      screen,
      camera,
      album,
      manual,
      confirm,
    ]) {
      node.dispose();
    }
  }
}

class TotpSetupDropzone extends StatelessWidget {
  const TotpSetupDropzone({
    super.key,
    required this.canRead,
    required this.focusNode,
    required this.onPickImage,
  });

  final bool canRead;
  final FocusNode focusNode;
  final VoidCallback onPickImage;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final body = Padding(
      padding: const EdgeInsets.all(KSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: KSpace.sm,
        children: [
          GlyphIcon(Glyph.paperclip, color: ui.colors.onSurfaceVariant),
          Text('拖入二维码图片，或点击选择', style: ui.style(ui.type.body)),
          Text(
            '支持 PNG、JPEG',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ],
      ),
    );
    return DecoratedBox(
      key: const Key('workspace-totp-dropzone'),
      decoration: BoxDecoration(
        color: ui.colors.container,
        border: Border.all(color: ui.colors.outline),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: canRead
          ? KListAction(
              label: '拖入二维码图片或点击选择，支持 PNG、JPEG',
              focusNode: focusNode,
              onPressed: onPickImage,
              child: body,
            )
          : Semantics(
              button: true,
              enabled: false,
              label: '拖入二维码图片或点击选择，支持 PNG、JPEG',
              child: ExcludeSemantics(child: body),
            ),
    );
  }
}

class TotpSetupSources extends StatelessWidget {
  const TotpSetupSources({
    super.key,
    required this.desktop,
    required this.canRead,
    required this.imageFocus,
    required this.pasteFocus,
    required this.screenFocus,
    required this.cameraFocus,
    required this.albumFocus,
    required this.manualFocus,
    required this.onPickImage,
    required this.onPasteImage,
    required this.onScanScreen,
    required this.onCaptureCamera,
    required this.onPickPhoto,
    required this.onEnterManual,
  });

  final bool desktop, canRead;
  final FocusNode imageFocus,
      pasteFocus,
      screenFocus,
      cameraFocus,
      albumFocus,
      manualFocus;
  final VoidCallback onPickImage,
      onPasteImage,
      onScanScreen,
      onCaptureCamera,
      onPickPhoto,
      onEnterManual;

  Widget _mobileSources() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.sm,
    children: [
      KButton(
        '扫描二维码',
        key: const Key('workspace-totp-mobile-scan'),
        focusNode: cameraFocus,
        glyph: Glyph.search,
        kind: KButtonKind.primary,
        layout: KButtonLayout.form,
        onPressed: canRead ? onCaptureCamera : null,
      ),
      KButton(
        '从相册选图',
        key: const Key('workspace-totp-mobile-album'),
        focusNode: albumFocus,
        glyph: Glyph.folder,
        kind: KButtonKind.tonal,
        layout: KButtonLayout.form,
        onPressed: canRead ? onPickPhoto : null,
      ),
      KButton(
        '读取剪贴板',
        key: const Key('workspace-totp-paste'),
        focusNode: pasteFocus,
        glyph: Glyph.copy,
        kind: KButtonKind.tonal,
        layout: KButtonLayout.form,
        onPressed: canRead ? onPasteImage : null,
      ),
      KButton(
        '手动输入',
        key: const Key('workspace-totp-manual'),
        focusNode: manualFocus,
        glyph: Glyph.key,
        kind: KButtonKind.neutral,
        layout: KButtonLayout.form,
        onPressed: canRead ? onEnterManual : null,
      ),
    ],
  );

  Widget _desktopSources(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.md,
    children: [
      TotpSetupDropzone(
        canRead: canRead,
        focusNode: imageFocus,
        onPickImage: onPickImage,
      ),
      Wrap(
        spacing: KSpace.sm,
        runSpacing: KSpace.sm,
        children: [
          KButton(
            Theme.of(context).platform == TargetPlatform.macOS
                ? '读取剪贴板（⌘V）'
                : '读取剪贴板（Ctrl+V）',
            key: const Key('workspace-totp-paste'),
            focusNode: pasteFocus,
            glyph: Glyph.copy,
            capsule: true,
            kind: KButtonKind.quiet,
            onPressed: canRead ? onPasteImage : null,
          ),
          KButton(
            '扫描屏幕',
            key: const Key('workspace-totp-screen'),
            focusNode: screenFocus,
            glyph: Glyph.search,
            capsule: true,
            kind: KButtonKind.quiet,
            onPressed: canRead ? onScanScreen : null,
          ),
          KButton(
            '手动输入',
            key: const Key('workspace-totp-manual'),
            focusNode: manualFocus,
            glyph: Glyph.key,
            capsule: true,
            kind: KButtonKind.quiet,
            onPressed: canRead ? onEnterManual : null,
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      desktop ? _desktopSources(context) : _mobileSources();
}

class TotpSetupPersistentMessage extends StatelessWidget {
  const TotpSetupPersistentMessage({
    super.key,
    required this.error,
    this.source,
  });

  final TotpSetupErrorView error;
  final TotpSetupSourceView? source;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final permission = error == TotpSetupErrorView.screenPermissionDenied;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: Key(
          permission ? 'workspace-totp-permission' : 'workspace-totp-guard',
        ),
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: permission ? ui.colors.orangeC : ui.colors.errorContainer,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Text(
          totpSetupErrorText(error, source),
          style: ui.style(
            ui.type.body,
            color: permission
                ? ui.colors.onOrangeC
                : ui.colors.onErrorContainer,
          ),
        ),
      ),
    );
  }
}

class TotpSetupPanel extends StatelessWidget {
  const TotpSetupPanel({
    super.key,
    required this.hasTotp,
    required this.desktop,
    required this.busy,
    required this.manual,
    this.revealManual = false,
    required this.canRead,
    required this.preview,
    required this.countdown,
    required this.persistentError,
    required this.lastSource,
    required this.inputError,
    required this.inputController,
    required this.inputFocus,
    required this.confirmFocus,
    required this.sources,
    required this.onClose,
    required this.onPasteShortcut,
    required this.onReselect,
    required this.onConfirm,
    required this.onPreviewManual,
    required this.onManualInputChanged,
    this.onToggleRevealManual,
    required this.onCancelRead,
  });

  final bool hasTotp, desktop, busy, manual, revealManual, canRead;
  final TotpPreviewView? preview;
  final TotpCountdownController countdown;
  final TotpSetupErrorView? persistentError;
  final TotpSetupSourceView? lastSource;
  final String? inputError;
  final TextEditingController inputController;
  final FocusNode inputFocus, confirmFocus;
  final Widget sources;
  final VoidCallback onClose,
      onPasteShortcut,
      onReselect,
      onConfirm,
      onPreviewManual,
      onManualInputChanged,
      onCancelRead;
  final VoidCallback? onToggleRevealManual;

  bool get _canReselect =>
      preview != null ||
      persistentError == TotpSetupErrorView.screenPermissionDenied ||
      manual;

  Widget _buildPreview(TotpPreviewView active) => ValueListenableBuilder<int>(
    valueListenable: countdown,
    builder: (_, _, _) => TotpPreviewCard(
      keyPrefix: 'workspace-totp',
      issuer: active.issuer,
      account: active.account,
      digits: active.digits,
      period: active.period,
      code: active.code,
      remainingMs: countdown.remainingMs,
    ),
  );

  Widget? _buildFooter(bool compact) {
    if (compact && preview == null && !manual) {
      return KButton('取消', capsule: true, onPressed: onClose);
    }
    final active = preview;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: KSpace.sm,
      runSpacing: KSpace.sm,
      children: [
        if (!compact || active != null)
          KButton('取消', capsule: true, onPressed: onClose),
        if (active != null)
          KButton(
            active.replacesExisting ? '更换' : '添加',
            key: const Key('workspace-totp-confirm'),
            focusNode: confirmFocus,
            kind: KButtonKind.primary,
            capsule: true,
            onPressed: busy ? null : onConfirm,
          )
        else if (manual)
          KButton(
            '预览',
            key: const Key('workspace-totp-manual-preview'),
            kind: KButtonKind.primary,
            capsule: true,
            onPressed: busy || inputController.text.trim().isEmpty
                ? null
                : onPreviewManual,
          ),
      ],
    );
  }

  Widget _buildBody(KUi ui, bool compact) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.md,
    children: [
      if (preview case final active?) ...[
        _buildPreview(active),
        if (active.replacesExisting)
          Text(
            '确认后将覆盖当前验证码，保存条目后生效',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
      ] else if (manual)
        KField(
          label: '密钥或配置链接',
          hint: '粘贴 Base32 密钥或 otpauth:// 链接',
          fieldKey: const Key('workspace-draft-prompt-input'),
          controller: inputController,
          focusNode: inputFocus,
          reserveValidationSpace: false,
          sensitive: true,
          obscure: !revealManual,
          trailing: onToggleRevealManual == null
              ? null
              : KIconAction(
                  key: const Key('workspace-totp-manual-reveal'),
                  label: revealManual ? '隐藏密钥' : '显示密钥',
                  glyph: revealManual ? Glyph.eyeOff : Glyph.eye,
                  style: KIconActionStyle.round,
                  onPressed: busy ? null : onToggleRevealManual,
                ),
          error: inputError,
          enabled: !busy,
          onChanged: (_) => onManualInputChanged(),
          onSubmitted: (_) => onPreviewManual(),
        )
      else
        sources,
      if (busy) ...[
        Semantics(
          liveRegion: true,
          child: Row(
            spacing: KSpace.sm,
            children: [
              const KSpinner(key: Key('workspace-totp-reading-spinner')),
              Expanded(
                child: Text(switch (lastSource) {
                  TotpSetupSourceView.clipboardImage => '正在读取剪贴板…',
                  TotpSetupSourceView.screenCapture => '正在扫描屏幕…',
                  TotpSetupSourceView.cameraImage => '正在扫描二维码…',
                  _ => '正在读取图片…',
                }, style: ui.style(ui.type.body)),
              ),
            ],
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: KButton(
            '取消识别',
            key: const Key('workspace-totp-cancel-read'),
            onPressed: onCancelRead,
          ),
        ),
      ],
      if (persistentError case final error?)
        TotpSetupPersistentMessage(error: error, source: lastSource),
      if (!compact && _canReselect)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: KButton(
            '重新选择',
            key: const Key('workspace-totp-reselect'),
            kind: KButtonKind.quiet,
            onPressed: busy ? null : onReselect,
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): busy
            ? onCancelRead
            : onClose,
        if (desktop && !manual) ...{
          const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
              onPasteShortcut,
          const SingleActivator(LogicalKeyboardKey.keyV, control: true):
              onPasteShortcut,
        },
      },
      child: KDialogShell(
        compact: compact,
        title: hasTotp ? '更换验证码' : '设置验证码',
        leading: compact && _canReselect
            ? KIconAction(
                key: const Key('workspace-totp-reselect'),
                label: '重新选择',
                glyph: Glyph.back,
                style: KIconActionStyle.liquidToolbar,
                onPressed: busy ? null : onReselect,
              )
            : null,
        closeKey: const Key('workspace-totp-close'),
        onClose: onClose,
        focusClose: true,
        footer: _buildFooter(compact),
        child: _buildBody(ui, compact),
      ),
    );
  }
}
