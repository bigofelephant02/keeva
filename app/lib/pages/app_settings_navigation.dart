import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart' show supportsSystemAutofillSettings;
import '../src/rust/api/access.dart';
import '../src/rust/api/diagnostics.dart';
import '../src/rust/api/vault.dart'
    show ClipboardTimeoutView, IdleTimeoutView, SettingsProjectionView;
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'app_settings_appearance.dart';
import 'shared/core_labels.dart';
import 'workspace_library_settings_views.dart';

const kIdleOptions = {
  IdleTimeoutView.oneMinute: '1 分钟',
  IdleTimeoutView.fiveMinutes: '5 分钟',
  IdleTimeoutView.fifteenMinutes: '15 分钟',
  IdleTimeoutView.thirtyMinutes: '30 分钟',
};

const kClipboardOptions = {
  ClipboardTimeoutView.fifteenSeconds: '15 秒',
  ClipboardTimeoutView.thirtySeconds: '30 秒',
  ClipboardTimeoutView.oneMinute: '1 分钟',
};

enum SettingsCategory {
  appearance('外观', IdentityGlyph.palette),
  security('安全与剪贴板', IdentityGlyph.timer),
  autofill('自动填充', IdentityGlyph.key),
  advanced('高级', IdentityGlyph.terminal),
  general('常规', IdentityGlyph.vault, LibrarySettingsSection.general),
  credentials('密码与密钥', IdentityGlyph.lock, LibrarySettingsSection.credentials),
  transfer('导入与导出', IdentityGlyph.folder, LibrarySettingsSection.transfer);

  const SettingsCategory(this.title, this.glyph, [this.section]);

  final String title;
  final IdentityGlyph glyph;
  final LibrarySettingsSection? section;

  (Color, Color) mark(KColors c) => switch (this) {
    appearance || general => (c.blueC, c.onBlueC),
    autofill => (c.orangeC, c.onOrangeC),
    security || transfer => (c.tealC, c.onTealC),
    advanced => (c.neutralC, c.onNeutralC),
    credentials => (c.roseC, c.onRoseC),
  };
}

class SettingsFocusNodes {
  final navScope = FocusScopeNode(
    debugLabel: 'settings-navigation',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final navFocus = {
    for (final c in SettingsCategory.values)
      c: FocusNode(debugLabel: 'settings-category-${c.name}'),
  };
  final detailHeading = FocusNode(
    debugLabel: 'settings-detail-heading',
    skipTraversal: true,
  );
  final backFocus = FocusNode(debugLabel: 'settings-back');

  void focusAfterLayout(
    FocusNode target, {
    required bool Function() isMounted,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isMounted() && target.context != null && target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }

  void dispose() {
    navScope.dispose();
    for (final node in navFocus.values) {
      node.dispose();
    }
    detailHeading.dispose();
    backFocus.dispose();
  }
}

/// Close/return button wrapped with pointer-down blur suppression.
Widget buildSettingsReturnButton({
  required String label,
  required Glyph glyph,
  required bool busy,
  required VoidCallback onLeaveRoute,
  VoidCallback? onPrepareLeaveRoute,
  VoidCallback? onCancelLeavePointer,
}) => Listener(
  onPointerDown: busy ? null : (_) => onPrepareLeaveRoute?.call(),
  onPointerUp: busy ? null : (_) => onCancelLeavePointer?.call(),
  onPointerCancel: busy ? null : (_) => onCancelLeavePointer?.call(),
  child: KIconAction(
    key: const Key('settings-return'),
    label: label,
    glyph: glyph,
    style: KIconActionStyle.standard,
    onPressed: busy ? null : onLeaveRoute,
  ),
);

class SettingsNavigationPane extends StatelessWidget {
  const SettingsNavigationPane({
    super.key,
    required this.compact,
    required this.selected,
    required this.busy,
    required this.canLeaveRoute,
    required this.projection,
    required this.diagnostics,
    required this.accessTarget,
    required this.library,
    required this.writable,
    required this.navFocus,
    required this.onSelectCategory,
    required this.onLeaveRoute,
    this.onPrepareLeaveRoute,
    this.onCancelLeavePointer,
  });

  final bool compact;
  final SettingsCategory selected;
  final bool busy;
  final bool canLeaveRoute;
  final SettingsProjectionView projection;
  final DiagnosticStatusView diagnostics;
  final VaultSummary? accessTarget;
  final LibrarySettingsView? library;
  final bool writable;
  final Map<SettingsCategory, FocusNode> navFocus;
  final ValueChanged<SettingsCategory> onSelectCategory;
  final VoidCallback onLeaveRoute;
  final VoidCallback? onPrepareLeaveRoute;
  final VoidCallback? onCancelLeavePointer;

  String _vaultDisplayName(String? libraryName) {
    final trimmed = libraryName?.trim();
    final primary = (trimmed != null && trimmed.isNotEmpty)
        ? trimmed
        : accessTarget?.displayName;
    return fallbackVaultName(primary, accessTarget?.fileName);
  }

  String? _categorySummary(SettingsCategory category) {
    switch (category) {
      case SettingsCategory.appearance:
        return '${colorStyleLabel(projection.colorStyle)} · ${kAppearanceModeLabels[projection.appearanceMode]}';
      case SettingsCategory.security:
        final idle = kIdleOptions[projection.idleTimeout]!;
        final clipboard = kClipboardOptions[projection.clipboardTimeout]!;
        return projection.quickUnlockConfigured
            ? '快速解锁 · 闲置 $idle · 剪贴板 $clipboard'
            : '闲置 $idle · 剪贴板 $clipboard';
      case SettingsCategory.autofill:
        return '系统自动填充与通行密钥';
      case SettingsCategory.general:
        if (library == null) return null;
        final hist = library!.historyEnabled
            ? (library!.historyMaxItems != null
                  ? '保留 ${library!.historyMaxItems} 个历史版本'
                  : '保留历史版本')
            : '不保留历史版本';
        return hist;
      case SettingsCategory.credentials:
        return accessTarget?.keyFileName != null ? '主密码 · 密钥文件' : '主密码';
      case SettingsCategory.transfer:
        return 'CSV · JSON · KDBX';
      case SettingsCategory.advanced:
        final switchPart = diagnostics.enabled ? '日志已开启' : '日志未开启';
        final logPart = switch (diagnostics.hasLogs) {
          true => '已有日志',
          null => '日志状态读取失败',
          false => null,
        };
        final diag = logPart == null ? switchPart : '$switchPart · $logPart';
        final hasCustomDropbox =
            (projection.customDropboxAppKey ?? '').isNotEmpty;
        return hasCustomDropbox ? '$diag · 自定义 Dropbox App Key' : diag;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final hasAutofill = supportsSystemAutofillSettings(defaultTargetPlatform);
    final categories = Semantics(
      key: Key(
        compact ? 'settings-category-list' : 'settings-category-sidebar',
      ),
      container: true,
      explicitChildNodes: true,
      label: '设置分类',
      child: _buildCategories(ui, hasAutofill),
    );
    final list = _buildScrollArea(context, ui, categories);
    if (compact) {
      return ColoredBox(
        color: ui.liquid ? Colors.transparent : c.container,
        child: list,
      );
    }
    return KGlassSurface.sidebar(
      ui,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(end: BorderSide(color: c.outline)),
        ),
        child: list,
      ),
    );
  }

  Widget _buildCategories(KUi ui, bool hasAutofill) {
    return Column(
      spacing: KSpace.lg,
      children: [
        _categoryGroup(
          ui,
          compact,
          '应用',
          SettingsCategory.values.where(
            (category) =>
                category.section == null &&
                (category != SettingsCategory.autofill || hasAutofill),
          ),
        ),
        if (library case final activeLibrary?)
          _categoryGroup(
            ui,
            compact,
            '当前密码库 · ${_vaultDisplayName(activeLibrary.name)}',
            SettingsCategory.values.where((c) => c.section != null),
            readOnly: !writable,
          ),
      ],
    );
  }

  Widget _buildScrollArea(BuildContext context, KUi ui, Widget categories) {
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final vertical = ui.touch ? KSpace.xl : KSpace.lg;
    final (horizontal, endInset) = switch ((compact, ui.touch)) {
      (true, _) => (KSpace.compactSettingsInset, chrome.end),
      (false, true) => (KSpace.md, 0.0),
      (false, false) => (KSpace.sm, KStroke.border),
    };
    final topBar = KWindowChrome.topBarSpacing(context, fallback: vertical);
    if (compact) {
      return KScrollUnderBar(
        headerPadding: EdgeInsetsDirectional.fromSTEB(
          horizontal + chrome.start,
          topBar,
          horizontal + endInset,
          KSpace.sm,
        ),
        header: Row(
          spacing: KSpace.sm,
          children: [
            if (canLeaveRoute)
              buildSettingsReturnButton(
                label: '返回',
                glyph: Glyph.back,
                busy: busy,
                onLeaveRoute: onLeaveRoute,
                onPrepareLeaveRoute: onPrepareLeaveRoute,
                onCancelLeavePointer: onCancelLeavePointer,
              ),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  '设置',
                  style: ui.style(
                    ui.touch ? KTypeTokens.pageTitle : KTypeTokens.dialogTitle,
                  ),
                ),
              ),
            ),
          ],
        ),
        body: ListView(
          key: const PageStorageKey('settings-category-scroll'),
          primary: false,
          padding: EdgeInsetsDirectional.fromSTEB(
            horizontal + chrome.start,
            ui.touch ? KSpace.md : KSpace.sm,
            horizontal + endInset,
            vertical + chrome.bottom,
          ),
          children: [categories],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, viewport) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (chrome.top > 0)
            SizedBox(
              height: chrome.top.clamp(0.0, viewport.maxHeight),
              child: const KWindowDragArea(),
            ),
          Expanded(
            child: ListView(
              key: const PageStorageKey('settings-category-scroll'),
              primary: false,
              padding: EdgeInsetsDirectional.fromSTEB(
                horizontal + chrome.start,
                topBar - chrome.top,
                horizontal + endInset,
                vertical + chrome.bottom,
              ),
              children: [categories],
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryGroup(
    KUi ui,
    bool compact,
    String title,
    Iterable<SettingsCategory> items, {
    bool readOnly = false,
  }) {
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, category) in items.indexed) ...[
          if (index != 0)
            compact
                ? Divider(
                    height: KStroke.border,
                    indent: KSpace.settingsCategoryDividerStart,
                    endIndent: KSpace.settingsCategoryDividerEnd,
                    color: ui.colors.outline,
                  )
                : const SizedBox(height: KSpace.xs),
          _categoryItem(ui, category, compact),
        ],
      ],
    );
    final pointerSidebar = !compact && !ui.touch;
    final style = ui.style(
      pointerSidebar
          ? KTypeTokens.settingsCategoryGroup
          : KTypeTokens.settingsSection,
      color: ui.colors.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: pointerSidebar ? KSpace.xs : KSpace.sm,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: pointerSidebar
                ? KSpace.rowGap
                : compact
                ? 0
                : KSpace.sm,
            vertical: pointerSidebar ? KSpace.settingsGroupPadV : 0,
          ),
          child: Semantics(
            header: true,
            child: Row(
              spacing: KSpace.xs,
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                if (readOnly)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: ui.colors.containerHigh,
                      borderRadius: BorderRadius.circular(KRadius.tag),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KControlShared.chipPadH,
                        vertical: KControlShared.chipPadV,
                      ),
                      child: Text('只读', style: style),
                    ),
                  ),
              ],
            ),
          ),
        ),
        compact
            ? SettingsRows(
                radius: KRadius.settingsCategoryGroup,
                children: [rows],
              )
            : rows,
      ],
    );
  }

  Widget _categoryItem(KUi ui, SettingsCategory category, bool compact) {
    final (fill, ink) = category.mark(ui.colors);
    return KNavigationItem(
      key: Key('settings-category-${category.name}'),
      label: category.title,
      subtitle: compact ? _categorySummary(category) : null,
      drillIn: compact,
      glyph: category.glyph,
      iconFill: fill,
      iconInk: ink,
      selected: !compact && category == selected,
      focusNode: navFocus[category],
      onPressed: busy ? null : () => onSelectCategory(category),
    );
  }
}
