import 'package:material_ui/material_ui.dart';

import '../src/rust/api/remote.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph, GlyphIcon;
import '../ui/ui.dart';
import 'remote_sources_controller.dart' show RemoteFolderPick;

/// Location selector row for choosing local or remote destination during vault creation.
class CreateLocationPicker extends StatelessWidget {
  const CreateLocationPicker({
    super.key,
    required this.locationLabel,
    required this.remoteDestination,
    required this.remoteConnections,
    required this.busy,
    required this.onSelectLocal,
    required this.onChooseRemoteConnection,
    this.canAddRemote = false,
  });

  final String locationLabel;
  final RemoteFolderPick? remoteDestination;
  final List<ConnectionSummaryView> remoteConnections;
  final bool busy;
  final VoidCallback onSelectLocal;
  final ValueChanged<ConnectionSummaryView?> onChooseRemoteConnection;
  final bool canAddRemote;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final leadingGlyph = switch (remoteDestination?.connection.kind) {
      ConnectionKindView.dropbox => Glyph.providerDropbox,
      ConnectionKindView.webDav => Glyph.providerWebdav,
      null => Glyph.folder,
    };
    final leadingColor = switch (remoteDestination?.connection.kind) {
      ConnectionKindView.dropbox => ui.colors.blue,
      ConnectionKindView.webDav => ui.colors.teal,
      null => ui.colors.onSurfaceVariant,
    };
    return LayoutBuilder(
      builder: (context, box) => KMenuAnchor(
        adaptiveSheet: true,
        sheetTitle: '选择存储位置',
        width:
            (box.maxWidth.isFinite ? box.maxWidth : KLayout.authMax) -
            2 * KControlShared.menuInset,
        menuChildren: _buildMenuItems(),
        builder: (context, controller) => KCreateLocationField(
          label: '存储位置',
          valueLabel: locationLabel,
          leadingGlyph: leadingGlyph,
          leadingColor: leadingColor,
          open: controller.isOpen,
          enabled: !busy,
          triggerKey: const Key('create-location-trigger'),
          labelKey: const Key('create-location-label'),
          onPressed: busy
              ? null
              : () =>
                    controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    );
  }

  List<Widget> _buildMenuItems() => [
    KMenuRow(
      key: const Key('create-location-local'),
      leading: const GlyphIcon(Glyph.folder),
      label: '本机',
      selected: remoteDestination == null,
      onPressed: onSelectLocal,
    ),
    for (final conn in remoteConnections)
      KMenuRow(
        key: Key('create-location-${conn.id}'),
        leading: KRemoteMark.provider(conn.kind, compact: true),
        label: formatRemoteSourceLabel(conn.kind, conn.displayName),
        selected: remoteDestination?.connection.id == conn.id,
        onPressed: () => onChooseRemoteConnection(conn),
      ),
    if (canAddRemote) ...[
      const Padding(
        padding: EdgeInsets.symmetric(vertical: KSpace.xs),
        child: Divider(height: KStroke.border),
      ),
      KMenuRow(
        key: const Key('create-location-add-remote'),
        leading: const GlyphIcon(Glyph.plus),
        label: '添加远端连接…',
        onPressed: () => onChooseRemoteConnection(null),
      ),
    ],
  ];
}

/// Password or confirmation field with visibility toggle for vault creation.
class CreateSecretField extends StatelessWidget {
  const CreateSecretField({
    super.key,
    required this.label,
    required this.fieldKey,
    required this.toggleKey,
    required this.showTooltip,
    required this.hideTooltip,
    required this.controller,
    required this.focusNode,
    required this.error,
    required this.reveal,
    required this.busy,
    required this.onChanged,
    required this.onSubmitted,
    required this.onToggleReveal,
  });

  final String label;
  final Key fieldKey;
  final Key toggleKey;
  final String showTooltip;
  final String hideTooltip;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String? error;
  final bool reveal;
  final bool busy;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onToggleReveal;

  @override
  Widget build(BuildContext context) => KField(
    label: label,
    fieldKey: fieldKey,
    controller: controller,
    focusNode: focusNode,
    error: error,
    reserveValidationSpace: false,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    sensitive: true,
    obscure: !reveal || busy,
    enabled: !busy,
    trailing: KIconAction(
      key: toggleKey,
      glyph: reveal && !busy ? Glyph.eyeOff : Glyph.eye,
      label: reveal && !busy ? hideTooltip : showTooltip,
      onPressed: busy ? null : onToggleReveal,
    ),
  );
}

/// Key-file generation switch, live pending filename hint, and custody notice.
class CreateKeyFileSection extends StatelessWidget {
  const CreateKeyFileSection({
    super.key,
    required this.generateKeyFile,
    required this.pendingKeyFileName,
    required this.hasRemoteDestination,
    required this.busy,
    required this.onChanged,
  });

  final bool generateKeyFile;
  final String pendingKeyFileName;
  final bool hasRemoteDestination;
  final bool busy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final captionStyle = ui.style(
      ui.type.caption,
      color: ui.colors.onSurfaceVariant,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KSwitchRow(
          key: const Key('create-key-file'),
          compact: true,
          padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
          title: '生成密钥文件',
          value: generateKeyFile,
          onChanged: busy ? null : onChanged,
        ),
        if (generateKeyFile) ...[
          const SizedBox(height: KSpace.sm),
          Text(
            '将同时生成 $pendingKeyFileName',
            key: const Key('create-key-file-hint'),
            textAlign: TextAlign.center,
            style: captionStyle,
          ),
        ],
        const SizedBox(height: KSpace.md),
        Text(
          generateKeyFile && hasRemoteDestination
              ? '主密码无法找回，密钥文件仅存于本机。'
              : generateKeyFile
              ? '主密码无法找回，请将密钥文件分开保管。'
              : '主密码无法找回，请妥善保管。',
          key: const Key('create-notice'),
          textAlign: TextAlign.center,
          style: captionStyle,
        ),
      ],
    );
  }
}

/// Creation error message and submit/cancel action buttons.
class CreateActionFooter extends StatelessWidget {
  const CreateActionFooter({
    super.key,
    required this.error,
    required this.busy,
    required this.compact,
    required this.hasRemoteDestination,
    required this.onSubmit,
    required this.onCancel,
  });

  final String? error;
  final bool busy;
  final bool compact;
  final bool hasRemoteDestination;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error case final message?) ...[
          const SizedBox(height: KSpace.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: ui.style(ui.type.caption, color: ui.colors.error),
            ),
          ),
        ],
        const SizedBox(height: KSpace.md),
        KButton(
          busy ? '正在创建…' : (hasRemoteDestination ? '创建密码库' : '选择位置并创建'),
          key: const Key('create-submit'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          busy: busy,
          onPressed: busy ? null : onSubmit,
        ),
        if (!compact) ...[
          const SizedBox(height: KSpace.sm),
          KButton(
            '取消',
            key: const Key('create-cancel'),
            kind: KButtonKind.neutral,
            layout: KButtonLayout.form,
            onPressed: busy ? null : onCancel,
          ),
        ],
      ],
    );
  }
}
