import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/vault.dart';
import '../../src/rust/api/workspace_save.dart';
import '../../theme/theme.dart';
import '../../ui/glyphs.dart';
import '../../ui/ui.dart';

export 'entry_badge.dart';

EditableText? get focusedEditField {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null || !context.mounted) return null;
  return context.findAncestorWidgetOfExactType<EditableText>();
}

String entryFieldLabel(FieldRoleView role, String name) => switch (role) {
  FieldRoleView.title => '标题',
  FieldRoleView.username => '用户名',
  FieldRoleView.password => '密码',
  FieldRoleView.url => '网址',
  FieldRoleView.notes => '备注',
  FieldRoleView.custom => name,
};

Widget entryFieldBadge(KUi ui, FieldRoleView role) {
  final c = ui.colors;
  final (glyph, ink, fill) = switch (role) {
    FieldRoleView.password => (IdentityGlyph.lock, c.onRoseC, c.roseC),
    FieldRoleView.username => (IdentityGlyph.identity, c.onBlueC, c.blueC),
    FieldRoleView.url => (IdentityGlyph.globe, c.onTealC, c.tealC),
    FieldRoleView.notes => (IdentityGlyph.note, c.onOrangeC, c.orangeC),
    FieldRoleView.title ||
    FieldRoleView.custom => (IdentityGlyph.note, c.onNeutralC, c.neutralC),
  };
  return workspaceFieldBadge(ui.context, IdentityGlyphIcon(glyph), fill, ink);
}

Widget workspaceFieldBadge(
  BuildContext context,
  Widget icon,
  Color fill,
  Color ink,
) {
  final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
  final size = compact ? KIconSize.fieldMarkCompact : KIconSize.fieldMark;
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(
        compact ? KRadius.liquidCheck : KRadius.tag,
      ),
    ),
    alignment: Alignment.center,
    child: IconTheme.merge(
      data: IconThemeData(size: KIconSize.md, color: ink),
      child: icon,
    ),
  );
}

/// Reading and editing use the same frame. The painted border takes no space.
class WorkspaceFieldCard extends StatelessWidget {
  const WorkspaceFieldCard({super.key, required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: const Key('workspace-field-card'),
      child: workspaceGlassRows(KUi.of(context), rows),
    );
  }
}

Widget workspaceGlassRows(KUi ui, List<Widget> rows) => KGlassSurface.fieldCard(
  ui,
  compact: MediaQuery.sizeOf(ui.context).width < KBreakpoint.medium,
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: KSpace.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0)
            Divider(
              height: KStroke.border,
              thickness: KStroke.border,
              color: ui.colors.outline,
            ),
          row,
        ],
      ],
    ),
  ),
);

KTypeRole workspaceTitleRole(KUi ui) => KTypeRole(
  ui.type.title.size,
  ui.type.title.line,
  KTypeTokens.workspaceHeading.weight,
);

double workspaceEntryInset(BuildContext context) =>
    KUi.of(context).metrics.pageInset;

double workspaceFieldRowInset(BuildContext context) =>
    MediaQuery.sizeOf(context).width < KBreakpoint.medium
    ? KSpace.md
    : KSpace.sm;

EdgeInsetsGeometry workspaceEntryPadding(
  BuildContext context,
  KUi ui, {
  required bool hasToolbar,
  bool hasBottomBar = false,
}) {
  final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
  final chrome = KWindowChrome.directionalPaddingOf(context);
  final inset = workspaceEntryInset(context);
  return EdgeInsetsDirectional.fromSTEB(
    inset + (compact ? chrome.start : 0),
    hasToolbar ? KSpace.lg : KWindowChrome.topBarSpacing(context) - chrome.top,
    inset + chrome.end,
    ui.metrics.pageInset + (hasBottomBar ? 0 : chrome.bottom),
  );
}

class WorkspaceEntryToolbar extends StatelessWidget {
  const WorkspaceEntryToolbar({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    return SafeArea(
      top: false,
      bottom: false,
      left: false,
      right: false,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          ui.metrics.pageInset + (compact ? chrome.start : 0),
          KWindowChrome.topBarSpacing(context, fallback: KSpace.md),
          ui.metrics.pageInset + chrome.end,
          KSpace.xs,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: ui.actionExtent),
          child: Row(
            spacing: KSpace.xs,
            children: [
              for (final (index, child) in children.indexed)
                index == 0 ? KPageHeader.opticalLeading(child: child) : child,
            ],
          ),
        ),
      ),
    );
  }
}

const _actionsWidthCacheLimit = 32;
final _actionsWidthCache =
    <(double, double, TextStyle, TextScaler, TextDirection), double>{};

class WorkspaceEntryIdentity extends StatelessWidget {
  const WorkspaceEntryIdentity({
    super.key,
    required this.badge,
    required this.title,
    this.metadata,
    this.issue,
    this.actions,
  });

  final Widget badge, title;
  final Widget? metadata, issue, actions;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Row(
      crossAxisAlignment: metadata == null && issue == null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      spacing: KSpace.md,
      children: [
        badge,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.xs,
            children: [title, ?issue, ?metadata],
          ),
        ),
        if (actions case final actions?)
          SizedBox(width: _actionsWidth(ui), child: actions),
      ],
    );
  }

  // Keep the title's wrapping width when read and edit commands are exchanged.
  double _actionsWidth(KUi ui) {
    final style = ui.style(ui.type.control);
    final textScaler = MediaQuery.textScalerOf(ui.context);
    final direction = Directionality.of(ui.context);
    final padH = ui.metrics.buttonPadH;
    final target = ui.metrics.target;
    final key = (padH, target, style, textScaler, direction);
    final cached = _actionsWidthCache.remove(key);
    if (cached != null) {
      _actionsWidthCache[key] = cached;
      return cached;
    }
    final painter = TextPainter(
      textDirection: direction,
      textScaler: textScaler,
      maxLines: 1,
    );
    var buttonWidth = KControlShared.buttonMinWidth;
    for (final label in const ['编辑', '恢复']) {
      painter.text = TextSpan(text: label, style: style);
      painter.layout();
      final width = painter.width + 2 * padH;
      if (width > buttonWidth) buttonWidth = width;
    }
    painter.dispose();
    final totalWidth = 2 * (target + KSpace.xs) + buttonWidth;
    if (_actionsWidthCache.length >= _actionsWidthCacheLimit) {
      _actionsWidthCache.remove(_actionsWidthCache.keys.first);
    }
    return _actionsWidthCache[key] = totalWidth;
  }
}

class WorkspaceFieldsHeading extends StatelessWidget {
  const WorkspaceFieldsHeading({super.key, this.trailing});

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '字段',
              style: ui
                  .style(ui.type.control, color: ui.colors.onSurfaceVariant)
                  .copyWith(fontWeight: KTypeTokens.medium),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class WorkspaceMessage extends StatelessWidget {
  const WorkspaceMessage(this.message, {super.key, this.retry});

  final String message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(
            Glyph.empty,
            color: ui.colors.onSurfaceVariant,
            size: KIconSize.lg,
          ),
          const SizedBox(height: KSpace.md),
          Text(
            message,
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
          if (retry != null) ...[
            const SizedBox(height: KSpace.md),
            KButton('重试', onPressed: retry),
          ],
        ],
      ),
    );
  }
}

class SaveBlockBanner extends StatelessWidget {
  const SaveBlockBanner({
    super.key,
    required this.kind,
    required this.onReload,
    this.onDiscard,
    this.busy = false,
  });

  final SaveBlockKindView kind;
  final VoidCallback onReload;
  final VoidCallback? onDiscard;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final message = switch ((kind, onDiscard != null)) {
      (SaveBlockKindView.externalModification, true) => '密码库已被其他应用修改，当前内容未被覆盖。',
      (SaveBlockKindView.conflict, true) => '密码库版本冲突，当前内容未被覆盖。',
      (SaveBlockKindView.outcomeUncertain, true) => '无法确认上次保存是否成功，草稿已保留。',
      (SaveBlockKindView.externalModification, false) => '密码库已被其他应用修改。',
      (SaveBlockKindView.conflict, false) => '密码库版本冲突。',
      (SaveBlockKindView.outcomeUncertain, false) => '无法确认上次保存是否成功。',
    };
    return Container(
      key: const Key('workspace-save-block'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: ui.colors.orangeC,
        borderRadius: BorderRadius.circular(KRadius.control),
        border: Border.all(
          color: MediaQuery.highContrastOf(context)
              ? ui.colors.outlineStrong
              : ui.colors.orange.withValues(alpha: KStateOpacity.selectionRim),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.sm,
            children: [
              GlyphIcon(
                Glyph.error,
                size: ui.metrics.buttonIcon,
                color: ui.colors.onOrangeC,
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    onDiscard == null ? message : '$message可先复制内容，重新加载将放弃当前草稿。',
                    style: ui.style(ui.type.body, color: ui.colors.onOrangeC),
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: KSpace.sm,
            runSpacing: KSpace.sm,
            children: [
              KButton(
                onDiscard == null ? '重新加载' : '加载最新版',
                kind: KButtonKind.tonal,
                busy: busy,
                onPressed: busy ? null : onReload,
              ),
              if (onDiscard != null)
                KButton(
                  '放弃修改',
                  kind: KButtonKind.danger,
                  onPressed: busy ? null : onDiscard,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
