import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart' show SettingsProjectionView;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'app_settings_navigation.dart';

/// Detail pane header for settings categories.
class SettingsDetailHeader extends StatelessWidget {
  const SettingsDetailHeader({
    super.key,
    required this.compact,
    required this.showBack,
    required this.canLeaveRoute,
    required this.busy,
    required this.title,
    required this.titleKey,
    required this.titleFocusNode,
    required this.backFocusNode,
    required this.onBack,
    required this.onLeaveRoute,
    this.onPrepareLeaveRoute,
    this.onCancelLeavePointer,
  });

  final bool compact;
  final bool showBack;
  final bool canLeaveRoute;
  final bool busy;
  final String title;
  final Key titleKey;
  final FocusNode titleFocusNode;
  final FocusNode backFocusNode;
  final VoidCallback onBack;
  final VoidCallback onLeaveRoute;
  final VoidCallback? onPrepareLeaveRoute;
  final VoidCallback? onCancelLeavePointer;

  @override
  Widget build(BuildContext context) {
    return KPageHeader(
      compact: compact && showBack,
      title: title,
      titleKey: titleKey,
      titleFocusNode: titleFocusNode,
      leading: showBack
          ? KIconAction(
              key: const Key('settings-back'),
              label: '返回设置',
              glyph: Glyph.back,
              style: KIconActionStyle.standard,
              focusNode: backFocusNode,
              onPressed: busy ? null : onBack,
            )
          : null,
      trailing: (!compact && canLeaveRoute)
          ? buildSettingsReturnButton(
              label: '关闭设置',
              glyph: Glyph.close,
              busy: busy,
              onLeaveRoute: onLeaveRoute,
              onPrepareLeaveRoute: onPrepareLeaveRoute,
              onCancelLeavePointer: onCancelLeavePointer,
            )
          : null,
    );
  }
}

/// Positioned settings pane that hides and excludes focus when offstage.
Widget settingsOverlayPane({
  double? start,
  double? end,
  double? width,
  required bool visible,
  required Widget child,
}) => PositionedDirectional(
  start: start,
  end: end,
  top: 0,
  bottom: 0,
  width: width,
  child: Offstage(
    offstage: !visible,
    child: ExcludeFocus(excluding: !visible, child: child),
  ),
);

/// Computes detail content padding aligned with window safe areas.
EdgeInsetsDirectional settingsDetailContentPadding(
  BuildContext context,
  bool compact,
) {
  final chrome = KWindowChrome.directionalPaddingOf(context);
  final inset = compact ? KSpace.compactSettingsInset : KSpace.settingsInset;
  return EdgeInsetsDirectional.fromSTEB(
    inset + (compact ? chrome.start : 0),
    KSpace.xs,
    inset + chrome.end,
    KSpace.lg + chrome.bottom,
  );
}

/// Detail pane shell with scroll-under header, liquid surface, and drag band.
class SettingsDetailPane extends StatelessWidget {
  const SettingsDetailPane({
    super.key,
    required this.compact,
    required this.showBack,
    required this.canLeaveRoute,
    required this.busy,
    required this.selected,
    required this.titleFocusNode,
    required this.backFocusNode,
    required this.onBack,
    required this.onLeaveRoute,
    this.onPrepareLeaveRoute,
    this.onCancelLeavePointer,
    required this.contentPadding,
    this.applicationChild,
    this.libraryChild,
  });

  final bool compact;
  final bool showBack;
  final bool canLeaveRoute;
  final bool busy;
  final SettingsCategory selected;
  final FocusNode titleFocusNode;
  final FocusNode backFocusNode;
  final VoidCallback onBack;
  final VoidCallback onLeaveRoute;
  final VoidCallback? onPrepareLeaveRoute;
  final VoidCallback? onCancelLeavePointer;
  final EdgeInsetsDirectional contentPadding;
  final Widget? applicationChild;
  final Widget? libraryChild;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final inset = compact ? KSpace.compactSettingsInset : KSpace.settingsInset;
    return ColoredBox(
      color: ui.liquid
          ? ui.colors.surface.withValues(
              alpha: KStateOpacity.settingsDetailSurface,
            )
          : Colors.transparent,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: AlignmentDirectional.topStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
              child: KScrollUnderBar(
                headerPadding: EdgeInsetsDirectional.fromSTEB(
                  inset + (compact ? chrome.start : 0),
                  KWindowChrome.topBarSpacing(
                    context,
                    fallback: !compact && !ui.touch ? KSpace.rowGap : KSpace.xs,
                  ),
                  inset + chrome.end,
                  KSpace.sm,
                ),
                header: SettingsDetailHeader(
                  compact: compact,
                  showBack: showBack,
                  canLeaveRoute: canLeaveRoute,
                  busy: busy,
                  title: selected.title,
                  titleKey: Key('settings-detail-${selected.name}'),
                  titleFocusNode: titleFocusNode,
                  backFocusNode: backFocusNode,
                  onBack: onBack,
                  onLeaveRoute: onLeaveRoute,
                  onPrepareLeaveRoute: onPrepareLeaveRoute,
                  onCancelLeavePointer: onCancelLeavePointer,
                ),
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (applicationChild case final child?)
                      ListView(
                        key: PageStorageKey(
                          'settings-detail-scroll-${selected.name}',
                        ),
                        primary: false,
                        padding: contentPadding,
                        children: [child],
                      ),
                    ?libraryChild,
                  ],
                ),
              ),
            ),
          ),
          KWindowChrome.titlebarDragBand(context),
        ],
      ),
    );
  }
}

/// Dropbox App Key summary and override trigger section.
class DropboxAppKeySettingsSection extends StatelessWidget {
  const DropboxAppKeySettingsSection({
    super.key,
    required this.projection,
    required this.busy,
    required this.onOpenDropboxAppKey,
  });

  final SettingsProjectionView projection;
  final bool busy;
  final VoidCallback onOpenDropboxAppKey;

  @override
  Widget build(BuildContext context) {
    final summary = (projection.customDropboxAppKey ?? '').isNotEmpty
        ? '当前使用自定义 App Key'
        : projection.hasBuiltinDropboxAppKey
        ? '当前使用内置默认 App Key'
        : '未配置内置 App Key，可填写自定义值。';
    return SettingsSection(
      title: '远端连接',
      child: SettingsRows(
        children: [
          SettingsActionRow(
            title: 'Dropbox App Key',
            subtitle: summary,
            actions: [
              KButton(
                '配置…',
                key: const Key('settings-dropbox-app-key-open'),
                kind: KButtonKind.neutral,
                capsule: true,
                onPressed: busy ? null : onOpenDropboxAppKey,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Informational note row inside a settings group.
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(
        padding: ui.settingsRowPadding,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            text,
            style: ui.style(ui.type.body, color: ui.colors.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
