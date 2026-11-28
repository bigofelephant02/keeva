part of 'unlock_page.dart';

/// H5 vault-info-panel：库信息浮层。宽 320、内边距 16、圆角 14；
/// 放得下时贴菜单右侧 8，否则在 ⓘ 下方或上方，距窗口边至少 12。
class _VaultInfoPanel extends StatelessWidget {
  const _VaultInfoPanel({
    required this.vault,
    required this.anchor,
    required this.groupId,
    required this.onClose,
    required this.onReveal,
    this.beside,
  });
  final VaultSummary vault;
  final Rect anchor;
  final double? beside;
  final Object groupId;
  final VoidCallback onClose;
  final VoidCallback? onReveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    const inset = KPopover.edgeInset, gap = KPopover.anchorGap;
    final width = (size.width - inset * 2).clamp(0.0, KPopover.infoWidth);
    final minor = vault.kdbxMinor;

    Widget field(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: KSpace.xs),
          value,
        ],
      ),
    );

    final version = minor == null
        ? Text(
            '未知',
            key: const Key('vault-info-version-unknown'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          )
        : Container(
            padding: const EdgeInsets.symmetric(
              horizontal: KControlShared.chipPadH,
              vertical: KControlShared.chipPadV,
            ),
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(KRadius.chip),
            ),
            child: Text(
              'KDBX 4.$minor',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onTertiaryContainer,
              ),
            ),
          );

    final card = Material(
      key: const Key('vault-info-panel'),
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.popover),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.all(KPopover.infoPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: KPopover.headerIcon,
                    height: KPopover.headerIcon,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.lock_outline,
                      size: KIconSize.md,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: KSpace.sm),
                  Expanded(
                    child: Text(
                      vault.label,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  KIconAction(
                    key: const Key('vault-info-close'),
                    autofocus: true,
                    label: '关闭密码库信息',
                    icon: Icons.close,
                    onPressed: onClose,
                  ),
                ],
              ),
              const SizedBox(height: KSpace.md),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(KRadius.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field('文件名', Text(vault.fileName)),
                    Divider(height: 1, color: scheme.outlineVariant),
                    field('所在目录', Text(vault.directory)),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.md,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: KButton(
                          '在 Finder 中显示',
                          key: const Key('vault-info-reveal'),
                          kind: KButtonKind.quiet,
                          icon: Icons.folder_open_outlined,
                          onPressed: vault.unavailable ? null : onReveal,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.md,
                        vertical: KSpace.sm,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '格式版本',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          version,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return CustomSingleChildLayout(
      delegate: _InfoLayout(
        anchor: anchor,
        beside: beside,
        inset: inset,
        gap: gap,
      ),
      child: TapRegion(
        groupId: groupId,
        onTapOutside: (_) => onClose(),
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: {
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  onClose();
                  return null;
                },
              ),
            },
            // H5 .vault-info-panel：box-shadow 0 8px 26px #20283d25，大模糊、低不透明度。
            child: FocusScope(
              autofocus: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(KRadius.popover),
                  boxShadow: const [
                    BoxShadow(
                      offset: Offset(0, KPopover.shadowY),
                      blurRadius: KPopover.shadowBlur,
                      color: Color(0x2520283D),
                    ),
                  ],
                ),
                child: card,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoLayout extends SingleChildLayoutDelegate {
  const _InfoLayout({
    required this.anchor,
    required this.beside,
    required this.inset,
    required this.gap,
  });
  final Rect anchor;
  final double? beside;
  final double inset, gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints.loose(c.biggest).deflate(EdgeInsets.all(inset));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final side = beside == null ? null : beside! + gap;
    final fits = side != null && side + child.width <= size.width - inset;
    final left = fits ? side : anchor.right - child.width;
    final top = fits
        ? anchor.top
        : anchor.bottom + gap + child.height <= size.height - inset
        ? anchor.bottom + gap
        : anchor.top - child.height - gap;
    double clamp(double v, double max) =>
        v.clamp(inset, (max - inset).clamp(inset, double.infinity));
    return Offset(
      clamp(left, size.width - child.width),
      clamp(top, size.height - child.height),
    );
  }

  @override
  bool shouldRelayout(_InfoLayout old) =>
      old.anchor != anchor || old.beside != beside;
}
