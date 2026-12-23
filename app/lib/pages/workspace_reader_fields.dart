import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'shared/entry_visuals.dart';
import 'workspace_reader_reveals.dart';
import 'workspace_text_layout.dart';

/// Shows field values supplied by Rust in Core's canonical order. Both current
/// and historical details share the same expiration and presentation paths.
class ReaderFieldList extends StatefulWidget {
  const ReaderFieldList({
    super.key,
    required this.fields,
    required this.onReveal,
    required this.onCopy,
    this.onWebsite,
    this.safeNote = false,
    this.hideRevealed = false,
    this.includeTitle = false,
    this.heading,
    this.clock,
    this.identity,
  });

  final List<FieldViewDto> fields;
  final Widget? heading;
  final RevealedFieldView Function(String) onReveal;
  final Future<List<EventView>> Function(String) onCopy;
  final VoidCallback? onWebsite;
  final bool safeNote, hideRevealed, includeTitle;
  final DateTime Function()? clock;
  final Object? identity;

  @override
  State<ReaderFieldList> createState() => _ReaderFieldListState();
}

class _ReaderFieldListState extends State<ReaderFieldList>
    with WidgetsBindingObserver {
  late final ReaderRevealTracker _tracker;
  WorkspaceTextLayoutCache? _localTextCache;
  bool _expandedNotes = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tracker = ReaderRevealTracker(
      clock: widget.clock,
      onChanged: () {
        if (!mounted) return;
        setState(() {});
        final binding = SchedulerBinding.instance;
        if (!binding.framesEnabled) binding.scheduleForcedFrame();
      },
    );
  }

  @override
  void didUpdateWidget(covariant ReaderFieldList old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) _tracker.clock = widget.clock;
    final identityChanged = old.identity != widget.identity;
    final fieldsChanged =
        widget.identity == null && !listEquals(old.fields, widget.fields);
    if (identityChanged || fieldsChanged) {
      _tracker.clear();
      _expandedNotes = false;
    } else if (widget.hideRevealed &&
        (!old.hideRevealed || _tracker.isNotEmpty)) {
      if (_tracker.clear() && !SchedulerBinding.instance.framesEnabled) {
        SchedulerBinding.instance.scheduleForcedFrame();
      }
    }
  }

  void _toggle(String key) {
    if (widget.hideRevealed && _tracker.revealedValue(key) == null) {
      if (_tracker.purgeExpired()) setState(() {});
      return;
    }
    try {
      _tracker.toggle(key, () {
        final grant = widget.onReveal(key);
        return (value: grant.value, deadlineMs: grant.deadlineMs.toInt());
      }, hideRevealed: widget.hideRevealed);
    } on OpenErrorView catch (error) {
      if (mounted) showToast(context, errorText(error), tone: KToastTone.error);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _tracker.handleLifecycleState(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tracker.dispose();
    _localTextCache?.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _tracker.purgeExpired();
    final textCache =
        WorkspaceTextLayoutScope.maybeOf(context) ??
        (_localTextCache ??= WorkspaceTextLayoutCache());
    final visibleFields = widget.fields
        .where(
          (f) =>
              (widget.includeTitle ||
                  f.role != FieldRoleView.title ||
                  f.protected) &&
              (f.protected || (f.value?.isNotEmpty ?? false)),
        )
        .toList();
    if (visibleFields.isEmpty) return const SizedBox.shrink();
    final card = WorkspaceFieldCard(
      rows: [
        for (final f in visibleFields) _field(context, f, textCache: textCache),
      ],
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

  Widget _field(
    BuildContext context,
    FieldViewDto f, {
    required WorkspaceTextLayoutCache textCache,
  }) {
    final ui = KUi.of(context);
    final label = entryFieldLabel(f.role, f.key);
    final revealed = f.protected ? _tracker.revealedValue(f.key) : null;
    final valueRow = _buildValueRow(
      context,
      ui,
      f,
      label,
      revealed: revealed,
      textCache: textCache,
    );
    final labelText = Text(
      label,
      style: ui.style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant),
    );
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return Padding(
      key: Key('field-${f.key}'),
      padding: EdgeInsets.symmetric(vertical: workspaceFieldRowInset(context)),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.xs,
              children: [
                Row(
                  spacing: KSpace.sm,
                  children: [
                    entryFieldBadge(ui, f.role),
                    Expanded(child: labelText),
                  ],
                ),
                valueRow,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                entryFieldBadge(ui, f.role),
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

  Widget _buildValueRow(
    BuildContext context,
    KUi ui,
    FieldViewDto f,
    String label, {
    required String? revealed,
    required WorkspaceTextLayoutCache textCache,
  }) {
    final visible = revealed != null;
    final multiLine =
        f.role == FieldRoleView.notes || f.role == FieldRoleView.url;
    return Row(
      crossAxisAlignment: multiLine
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Expanded(
          child: _buildValueView(
            ui,
            f,
            revealed: revealed,
            textCache: textCache,
          ),
        ),
        if (f.role == FieldRoleView.url && widget.onWebsite != null)
          KIconAction(
            style: KIconActionStyle.round,
            key: const Key('workspace-open-website'),
            label: f.protected && !visible ? '请先显示网址' : '打开网址',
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
        ReaderCopyAction(
          actionKey: Key('copy-${f.key}'),
          label: '复制$label',
          onCopy: () => widget.onCopy(f.key),
        ),
      ],
    );
  }

  Widget _buildValueView(
    KUi ui,
    FieldViewDto f, {
    required String? revealed,
    required WorkspaceTextLayoutCache textCache,
  }) {
    final c = ui.colors;
    if (f.protected) {
      return revealed != null
          ? Text(revealed, style: ui.monospace(ui.type.body))
          : _PasswordMask(
              lineHeight: ui.line(ui.type.body),
              color: c.onSurface,
            );
    }
    final value = f.value ?? '';
    if (f.role == FieldRoleView.notes && !widget.safeNote) {
      return _ReaderNotes(
        text: value,
        expanded: _expandedNotes,
        textCache: textCache,
        onToggle: () => setState(() => _expandedNotes = !_expandedNotes),
      );
    }
    return SelectionArea(
      child: Text(
        value,
        style: ui.style(
          ui.type.body,
          color: f.role == FieldRoleView.url ? c.primary : null,
        ),
      ),
    );
  }
}

/// Copy button with transient check feedback driven by Rust's clipboard event.
class ReaderCopyAction extends StatefulWidget {
  const ReaderCopyAction({
    super.key,
    required this.actionKey,
    required this.label,
    required this.onCopy,
  });

  final Key actionKey;
  final String label;
  final Future<List<EventView>> Function() onCopy;

  @override
  State<ReaderCopyAction> createState() => _ReaderCopyActionState();
}

class _ReaderCopyActionState extends State<ReaderCopyAction> {
  Timer? _feedback;

  Future<void> _copy() async {
    try {
      final events = await widget.onCopy();
      if (!mounted) return;
      _feedback?.cancel();
      setState(() {
        _feedback = events.any((event) => event is EventView_ClipboardCopied)
            ? Timer(KDurations.fieldCopied, () {
                if (mounted) setState(() => _feedback = null);
              })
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

class _ReaderNotes extends StatelessWidget {
  const _ReaderNotes({
    required this.text,
    required this.expanded,
    required this.textCache,
    required this.onToggle,
  });

  static const _previewLines = 3;

  final String text;
  final bool expanded;
  final WorkspaceTextLayoutCache textCache;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final ui = KUi.of(context);
      final style = ui.style(ui.type.body);
      final long = textExceedsMaxLines(
        text: text,
        maxLines: _previewLines,
        maxWidth: box.maxWidth,
        style: style,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
        cache: textCache,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (long && !expanded)
            Text(
              text,
              maxLines: _previewLines,
              overflow: TextOverflow.ellipsis,
              style: style,
            )
          else
            SelectionArea(child: Text(text, style: style)),
          if (long)
            KListAction(
              label: expanded ? '收起备注' : '展开备注',
              onPressed: onToggle,
              child: Align(
                widthFactor: 1,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  expanded ? '收起备注' : '展开备注',
                  style: ui.style(ui.type.control, color: ui.colors.primary),
                ),
              ),
            ),
        ],
      );
    },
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
