part of 'app_shell.dart';

class _WorkspaceRelatedFields extends StatefulWidget {
  const _WorkspaceRelatedFields({
    super.key,
    required this.session,
    required this.entryId,
    required this.host,
    required this.attachments,
  });

  final String session;
  final String entryId;
  final EffectHost host;
  final List<Widget> attachments;

  @override
  State<_WorkspaceRelatedFields> createState() =>
      _WorkspaceRelatedFieldsState();
}

class _WorkspaceRelatedFieldsState extends State<_WorkspaceRelatedFields>
    with WidgetsBindingObserver {
  TotpCodeView? _value;
  Timer? _timer;

  int get _remainingMs =>
      (_value?.validUntilMs.toInt() ?? 0) -
      DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  void _read() {
    try {
      _value = workspaceReadTotp(session: widget.session, id: widget.entryId);
    } on OpenErrorView {
      _value = null;
    }
    _scheduleTick();
  }

  void _scheduleTick() {
    _timer?.cancel();
    if (_value == null) return;
    final remaining = _remainingMs;
    final milliseconds = remaining <= 0 ? 1000 : (remaining - 1) % 1000 + 1;
    _timer = Timer(Duration(milliseconds: milliseconds), () {
      if (!mounted) return;
      if (_remainingMs <= 0) {
        setState(_read);
      } else {
        setState(() {});
        _scheduleTick();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_read);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _value = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    if (value == null && widget.attachments.isEmpty) {
      return const SizedBox.shrink();
    }
    final ui = KUi.of(context);
    return Padding(
      key: const Key('workspace-related-card'),
      padding: const EdgeInsets.only(bottom: KSpace.md),
      child: _workspaceGlassRows(ui, [
        if (value != null) _codeRow(ui, value),
        ...widget.attachments,
      ]),
    );
  }

  Widget _codeRow(KUi ui, TotpCodeView value) {
    final colors = ui.colors;
    final remaining = _remainingMs;
    final amount = remaining > 0 ? (remaining + 999) ~/ 1000 : 0;
    final half = value.code.length ~/ 2;
    final display = remaining > 0
        ? '${value.code.substring(0, half)} ${value.code.substring(half)}'
        : '—';
    const tabular = [FontFeature.tabularFigures()];
    final labelStyle = ui.style(
      ui.type.fieldLabel,
      color: colors.onSurfaceVariant,
    );
    final timerStyle = labelStyle.copyWith(fontFeatures: tabular);
    final codeStyle = ui
        .style(KTypeTokens.totpCode)
        .copyWith(
          fontFeatures: tabular,
          letterSpacing: KTypeTokens.totpCodeSpacing,
        );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: _workspaceFieldRowInset(context)),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: KSpace.sm,
        runSpacing: KSpace.xs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.sm,
            children: [
              _workspaceFieldBadge(
                context,
                const IdentityGlyphIcon(IdentityGlyph.timer),
                colors.tealC,
                colors.onTealC,
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('一次性验证码', style: labelStyle),
                    Text(display, style: codeStyle),
                  ],
                ),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.sm,
            children: [
              Flexible(
                child: Stack(
                  alignment: AlignmentDirectional.centerEnd,
                  children: [
                    ExcludeSemantics(
                      child: Opacity(
                        opacity: 0,
                        child: Text('剩 000 秒', style: timerStyle),
                      ),
                    ),
                    Text('剩 $amount 秒', style: timerStyle),
                  ],
                ),
              ),
              _ReaderCopyAction(
                actionKey: const Key('workspace-copy-totp'),
                label: '复制验证码',
                onCopy: () => widget.host.run(
                  workspaceCopyTotp(
                    session: widget.session,
                    id: widget.entryId,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
