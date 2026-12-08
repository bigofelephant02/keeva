part of 'app_shell.dart';

/// Shows field values supplied by Rust. Both current and historical details use
/// the same expiration, selection and presentation paths.
class _ReaderFields extends StatefulWidget {
  const _ReaderFields({
    required this.fields,
    required this.onReveal,
    required this.onCopy,
    this.onWebsite,
    this.safeNote = false,
    this.hideRevealed = false,
    this.includeTitle = false,
    this.heading,
  });

  final List<FieldViewDto> fields;
  final Widget? heading;
  final RevealedFieldView Function(String) onReveal;
  final Future<List<EventView>> Function(String) onCopy;
  final VoidCallback? onWebsite;
  final bool safeNote, hideRevealed, includeTitle;

  @override
  State<_ReaderFields> createState() => _ReaderFieldsState();
}

class _ReaderFieldsState extends State<_ReaderFields>
    with WidgetsBindingObserver {
  final _reveals = <String, ({String value, int deadline, Timer timer})>{};
  bool _expandedNotes = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _clearReveals() {
    for (final grant in _reveals.values) {
      grant.timer.cancel();
    }
    _reveals.clear();
  }

  @override
  void didUpdateWidget(covariant _ReaderFields old) {
    super.didUpdateWidget(old);
    if (widget.hideRevealed && !old.hideRevealed) _clearReveals();
  }

  void _hide(String key) => _reveals.remove(key)?.timer.cancel();

  void _toggle(String key) {
    if (_reveals.containsKey(key)) {
      setState(() => _hide(key));
      return;
    }
    try {
      final grant = widget.onReveal(key);
      final deadline = grant.deadlineMs.toInt();
      final remaining = deadline - DateTime.now().millisecondsSinceEpoch;
      if (remaining <= 0) return;
      final timer = Timer(Duration(milliseconds: remaining), () {
        if (mounted) setState(() => _hide(key));
      });
      setState(
        () => _reveals[key] = (
          value: grant.value,
          deadline: deadline,
          timer: timer,
        ),
      );
    } on OpenErrorView catch (error) {
      showToast(context, errorText(error), tone: KToastTone.error);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final expired = _reveals.keys
          .where((key) => _reveals[key]!.deadline <= now)
          .toList();
      if (expired.isNotEmpty) setState(() => expired.forEach(_hide));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clearReveals();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allFields = widget.fields
        .where(
          (f) =>
              (widget.includeTitle || f.key != 'Title' || f.protected) &&
              (f.protected || (f.value?.isNotEmpty ?? false)),
        )
        .toList();
    allFields.sort((a, b) => _compareWorkspaceFields(a.key, b.key));
    if (allFields.isEmpty) return const SizedBox.shrink();
    final card = _WorkspaceFieldCard(
      rows: [for (final f in allFields) _field(context, f)],
    );
    if (widget.heading case final heading?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [heading, card],
      );
    }
    return card;
  }

  Widget _field(BuildContext context, FieldViewDto f) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final label = _fieldLabel(f.key);
    final grant = _reveals[f.key];
    final visible =
        grant != null && DateTime.now().millisecondsSinceEpoch < grant.deadline;
    final value = f.protected
        ? (visible ? grant.value : '••••••••')
        : (f.value ?? '');
    final Widget valueView;
    if (f.protected) {
      valueView = visible
          ? Text(value, style: ui.monospace(ui.type.body))
          : _PasswordMask(
              lineHeight: ui.line(ui.type.body),
              color: c.onSurface,
            );
    } else if (f.key == 'Notes' && !widget.safeNote) {
      valueView = _ReaderNotes(
        text: value,
        expanded: _expandedNotes,
        onToggle: () => setState(() => _expandedNotes = !_expandedNotes),
      );
    } else {
      valueView = SelectionArea(
        child: Text(
          value,
          style: ui.style(
            ui.type.body,
            color: f.key == 'URL' ? c.primary : null,
          ),
        ),
      );
    }
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final labelText = Text(
      label,
      style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
    );
    final valueRow = Row(
      children: [
        Expanded(child: valueView),
        if (f.key == 'URL' && widget.onWebsite != null)
          KIconAction(
            style: KIconActionStyle.round,
            key: const Key('workspace-open-website'),
            label: '打开网址',
            glyph: Glyph.openWebsite,
            preventRepeat: true,
            onPressed: f.protected && !visible ? null : widget.onWebsite,
          ),
        if (f.protected)
          KIconAction(
            style: KIconActionStyle.round,
            key: Key('reveal-${f.key}'),
            glyph: visible ? Glyph.eyeOff : Glyph.eye,
            label: '${visible ? '隐藏' : '显示'}$label',
            onPressed: () => _toggle(f.key),
          ),
        _ReaderCopyAction(
          actionKey: Key('copy-${f.key}'),
          label: '复制$label',
          onCopy: () => widget.onCopy(f.key),
        ),
      ],
    );
    return Padding(
      key: Key('field-${f.key}'),
      padding: EdgeInsets.symmetric(vertical: _workspaceFieldRowInset(context)),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.xs,
              children: [
                Row(
                  spacing: KSpace.sm,
                  children: [
                    _fieldBadge(ui, f.key),
                    Expanded(child: labelText),
                  ],
                ),
                valueRow,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _fieldBadge(ui, f.key),
                const SizedBox(width: KSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      labelText,
                      const SizedBox(height: KSpace.xs),
                      valueRow,
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

/// Reading and editing use the same frame. The painted border takes no space.
class _WorkspaceFieldCard extends StatelessWidget {
  const _WorkspaceFieldCard({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: const Key('workspace-field-card'),
      child: _workspaceGlassRows(KUi.of(context), rows),
    );
  }
}

Widget _workspaceGlassRows(KUi ui, List<Widget> rows) =>
    KGlassSurface.fieldCard(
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

Widget _workspaceFieldBadge(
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

class _ReaderCopyAction extends StatefulWidget {
  const _ReaderCopyAction({
    required this.actionKey,
    required this.label,
    required this.onCopy,
  });

  final Key actionKey;
  final String label;
  final Future<List<EventView>> Function() onCopy;

  @override
  State<_ReaderCopyAction> createState() => _ReaderCopyActionState();
}

class _ReaderCopyActionState extends State<_ReaderCopyAction> {
  Timer? _feedback;

  Future<void> _copy() async {
    try {
      final events = await widget.onCopy();
      if (!mounted) return;
      _feedback?.cancel();
      setState(() {
        _feedback = events.any((event) => event is EventView_ClipboardCopied)
            ? Timer(
                KDurations.fieldCopied,
                () => setState(() => _feedback = null),
              )
            : null;
      });
    } on OpenErrorView catch (error) {
      if (!mounted) return;
      _feedback?.cancel();
      setState(() => _feedback = null);
      showToast(context, errorText(error), tone: KToastTone.error);
    }
  }

  @override
  void dispose() {
    _feedback?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KIconAction(
    key: widget.actionKey,
    label: widget.label,
    glyph: _feedback == null ? Glyph.copy : Glyph.check,
    style: KIconActionStyle.round,
    preventRepeat: true,
    onPressed: _copy,
  );
}

/// 垂直居中的密码掩码圆点，避免中文字体下 `•` 基线偏低。
class _PasswordMask extends StatelessWidget {
  const _PasswordMask({required this.lineHeight, required this.color});

  static const _dotCount = 8;

  final double lineHeight;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dots = List.generate(
      _dotCount,
      (_) => DecoratedBox(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: const SizedBox.square(dimension: KIconSize.passwordDot),
      ),
    );
    return Semantics(
      label: '已隐藏',
      child: ExcludeSemantics(
        child: SizedBox(
          key: const Key('password-mask'),
          height: lineHeight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.xs,
            children: dots,
          ),
        ),
      ),
    );
  }
}
