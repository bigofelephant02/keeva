import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'passkey_flow_views.dart';
import 'shared/entry_visuals.dart';
import 'workspace_reader_fields.dart';
import 'workspace_reader_media.dart';
import 'workspace_structure.dart';

class WorkspaceReader extends StatefulWidget {
  const WorkspaceReader({
    super.key,
    required this.session,
    required this.entry,
    required this.host,
    this.onFavorite,
    required this.favorite,
    required this.onMedia,
    required this.hideRevealed,
    this.onBack,
    this.onEdit,
    this.onStructure,
    this.editFocus,
    this.clock,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final VoidCallback? onFavorite;
  final bool favorite, hideRevealed;
  final ValueChanged<ReaderMediaRequest> onMedia;
  final VoidCallback? onBack;
  final VoidCallback? onEdit;
  final ValueChanged<StructureRequest>? onStructure;
  final FocusNode? editFocus;
  final DateTime Function()? clock;

  @override
  State<WorkspaceReader> createState() => _WorkspaceReaderState();
}

class _WorkspaceReaderState extends State<WorkspaceReader> {
  EntryDetailView? _detail;
  OpenErrorView? _error;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(covariant WorkspaceReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.entry.id != widget.entry.id) {
      _read();
    }
  }

  void _read() {
    try {
      _detail = workspaceEntry(session: widget.session, id: widget.entry.id);
      _error = null;
    } on OpenErrorView catch (error) {
      _detail = null;
      _error = error;
    }
  }

  Future<void> _openWebsite() async {
    try {
      await widget.host.run(
        workspaceOpenWebsite(session: widget.session, id: widget.entry.id),
      );
    } on OpenErrorView catch (error) {
      if (mounted) showToast(context, errorText(error), tone: KToastTone.error);
    }
  }

  List<Widget> _buildActions(BrowseEntryView entry) => <Widget>[
    if (widget.onEdit != null)
      KButton(
        '编辑',
        key: const Key('workspace-edit-entry'),
        focusNode: widget.editFocus,
        kind: KButtonKind.tonal,
        onPressed: widget.onEdit,
      ),
    if (widget.onStructure case final submit? when entry.recycled)
      KButton(
        '恢复',
        key: const Key('workspace-entry-restore'),
        kind: KButtonKind.tonal,
        onPressed: () => submit(
          StructureRequest.entry(StructureIntentKindView.restore, entry.id),
        ),
      ),
    if (!entry.recycled && widget.onFavorite != null)
      KIconAction(
        key: const Key('workspace-favorite'),
        label: widget.favorite ? '取消收藏' : '收藏条目',
        glyph: Glyph.star,
        selected: widget.favorite,
        onPressed: widget.onFavorite,
      ),
    if (widget.onStructure case final submit?)
      EntryStructureMenu(entry: entry, onOpen: submit),
  ];

  Widget? _buildToolbar(EntryDetailView? detail, List<Widget> actions) {
    final back = widget.onBack;
    if (back == null) return null;
    return WorkspaceEntryToolbar(
      children: [
        KIconAction(
          key: const Key('workspace-back'),
          style: KIconActionStyle.liquidToolbar,
          label: '返回',
          glyph: Glyph.back,
          onPressed: back,
        ),
        const Spacer(),
        if (detail != null) ...actions,
      ],
    );
  }

  Widget _buildDetailBody(
    BuildContext context,
    KUi ui,
    EntryDetailView detail,
    List<Widget> actions,
    bool single,
  ) {
    final entry = widget.entry;
    final modified = entry.modifiedAt;
    final modifiedDate = modified == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            modified.toInt() * Duration.millisecondsPerSecond,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!single && KWindowChrome.paddingOf(context).top > 0)
          SizedBox(
            height: KWindowChrome.paddingOf(context).top,
            child: const KWindowDragArea(),
          ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: single ? KWindowChrome.paddingOf(context).bottom : 0,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
                child: ListView(
                  key: PageStorageKey('reader-${entry.id}'),
                  padding: workspaceEntryPadding(
                    context,
                    ui,
                    hasToolbar: single,
                    hasBottomBar: single,
                  ),
                  children: [
                    _buildIdentity(context, ui, entry, actions, single),
                    const SizedBox(height: KSpace.fieldGap),
                    _buildFieldList(entry, detail),
                    if (detail.passkey case final passkey?)
                      WorkspacePasskeyCard(passkey: passkey),
                    if (detail.tags.isNotEmpty) _buildTagList(ui, detail.tags),
                    WorkspaceReaderMedia(
                      session: widget.session,
                      entry: entry,
                      host: widget.host,
                      onOpen: widget.onMedia,
                      clock: widget.clock,
                    ),
                    if (detail.totpOnly && widget.onEdit != null)
                      Container(
                        key: const Key('workspace-reader-totp-only-hint'),
                        margin: const EdgeInsets.only(top: KSpace.sm),
                        padding: const EdgeInsets.all(KSpace.md),
                        decoration: BoxDecoration(
                          color: ui.colors.container,
                          borderRadius: BorderRadius.circular(KRadius.control),
                        ),
                        child: Text(
                          '仅包含二次验证码，随时可点『编辑』补充密码和网址。',
                          style: ui.style(
                            ui.type.caption,
                            color: ui.colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (modifiedDate != null)
                      _buildModifiedDate(ui, modifiedDate),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIdentity(
    BuildContext context,
    KUi ui,
    BrowseEntryView entry,
    List<Widget> actions,
    bool single,
  ) {
    final titleStyle = ui.style(workspaceTitleRole(ui));
    return WorkspaceEntryIdentity(
      badge: EntryBadge(
        entry: entry,
        visibleTitle: entry.title,
        session: widget.session,
        large: true,
        compact: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      ),
      title: Text(
        entry.title ?? '（无标题）',
        key: const Key('workspace-reader-title'),
        style: titleStyle,
        strutStyle: StrutStyle.fromTextStyle(
          titleStyle,
          forceStrutHeight: true,
        ),
      ),
      metadata:
          (entry.groupName.isNotEmpty ||
              widget.onEdit == null ||
              entry.recycled)
          ? Wrap(
              spacing: KSpace.sm,
              runSpacing: KSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (entry.groupName.isNotEmpty)
                  _WorkspaceReadingLocation(entry.groupName),
                if (entry.recycled)
                  Text(
                    '回收站',
                    key: const Key('workspace-reader-recycle-badge'),
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  )
                else if (widget.onEdit == null)
                  Text(
                    '只读',
                    key: const Key('workspace-reader-readonly-badge'),
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  ),
              ],
            )
          : null,
      actions: single
          ? null
          : Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: KSpace.xs,
              children: actions,
            ),
    );
  }

  Widget _buildFieldList(BrowseEntryView entry, EntryDetailView detail) =>
      ReaderFieldList(
        key: ValueKey((widget.session, entry.id)),
        identity: (widget.session, entry.id),
        heading: const WorkspaceFieldsHeading(),
        fields: detail.fields,
        safeNote: entry.safeNote,
        hideRevealed: widget.hideRevealed,
        clock: widget.clock,
        onReveal: (key) =>
            workspaceReveal(session: widget.session, id: entry.id, key: key),
        onCopy: (key) => widget.host.run(
          workspaceCopy(session: widget.session, id: entry.id, key: key),
        ),
        onWebsite: entry.recycled ? null : _openWebsite,
      );

  Widget _buildTagList(KUi ui, List<String> tags) {
    final c = ui.colors;
    return Padding(
      padding: const EdgeInsets.only(top: KSpace.lg),
      child: Wrap(
        spacing: KSpace.sm,
        runSpacing: KSpace.sm,
        children: [
          for (final tag in tags)
            Container(
              decoration: BoxDecoration(
                color: c.tealC,
                borderRadius: BorderRadius.circular(KRadius.chip),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: KControlShared.chipPadH,
                vertical: KControlShared.chipPadV,
              ),
              child: Text(
                tag,
                style: ui.style(ui.type.caption, color: c.onTealC),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildModifiedDate(KUi ui, DateTime modifiedDate) => Padding(
    padding: const EdgeInsets.only(top: KSpace.lg),
    child: Text(
      '最近修改 · ${modifiedDate.toIso8601String().split('T').first}',
      style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final detail = _detail;
    final single = widget.onBack != null;
    final actions = _buildActions(widget.entry);
    final toolbar = _buildToolbar(detail, actions);
    final body = detail == null
        ? WorkspaceMessage(
            '无法读取条目：${errorText(_error)}',
            retry: () => setState(_read),
          )
        : _buildDetailBody(context, ui, detail, actions, single);
    if (toolbar != null) {
      return KScrollUnderBar(header: toolbar, body: body);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [Expanded(child: body)],
    );
  }
}

class WorkspaceEmptyReader extends StatelessWidget {
  const WorkspaceEmptyReader({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return Stack(
      fit: StackFit.expand,
      children: [
        KWindowChrome.titlebarDragBand(context),
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: KIconSize.entrySlotDetail,
                height: KIconSize.entrySlotDetail,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ui.liquid
                      ? c.surface.withValues(alpha: KStateOpacity.emptyMarkFill)
                      : c.containerHigh,
                  borderRadius: BorderRadius.circular(KRadius.emptyMark),
                  border: Border.all(
                    color: ui.liquid
                        ? c.outline.withValues(
                            alpha: KStateOpacity.emptyMarkOutline,
                          )
                        : c.outline,
                  ),
                ),
                child: IdentityGlyphIcon(
                  IdentityGlyph.vault,
                  size: KIconSize.emptyMarkArt,
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: KSpace.md),
              Text(
                '尚未选择条目',
                style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _WorkspaceReadingLocation extends StatelessWidget {
  const _WorkspaceReadingLocation(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) return const SizedBox.shrink();
    final ui = KUi.of(context);
    final ink = ui.colors.onSurfaceVariant;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.iconLabel,
          children: [
            GlyphIcon(Glyph.folder, size: KIconSize.sm, color: ink),
            Flexible(
              child: Text(label, style: ui.style(ui.type.caption, color: ink)),
            ),
          ],
        ),
      ),
    );
  }
}
