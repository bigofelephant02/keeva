part of 'app_shell.dart';

class _WorkspaceTotp extends StatefulWidget {
  const _WorkspaceTotp({
    super.key,
    required this.session,
    required this.entryId,
    required this.host,
  });

  final String session;
  final String entryId;
  final EffectHost host;

  @override
  State<_WorkspaceTotp> createState() => _WorkspaceTotpState();
}

class _WorkspaceTotpState extends State<_WorkspaceTotp>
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

  Future<void> _copy() async {
    try {
      await widget.host.run(
        workspaceCopyTotp(session: widget.session, id: widget.entryId),
      );
    } on OpenErrorView catch (error) {
      if (mounted) showToast(context, errorText(error));
    }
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
    if (value == null) return const SizedBox.shrink();

    final ui = KUi.of(context);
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
    final codeStyle = ui.style(ui.type.section).copyWith(fontFeatures: tabular);

    return Padding(
      padding: const EdgeInsets.only(top: KSpace.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outline),
          borderRadius: BorderRadius.circular(KRadius.row),
        ),
        child: Padding(
          padding: const EdgeInsets.all(KSpace.md),
          child: Row(
            children: [
              _WorkspaceBadge(
                icon: const GlyphIcon(Glyph.timer),
                fill: colors.tealC,
                ink: colors.onTealC,
              ),
              const SizedBox(width: KSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('一次性验证码', style: labelStyle),
                    Text(display, style: codeStyle),
                  ],
                ),
              ),
              const SizedBox(width: KSpace.xs),
              Stack(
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
              KIconAction(
                key: const Key('workspace-copy-totp'),
                label: '复制验证码',
                glyph: Glyph.copy,
                preventRepeat: true,
                onPressed: _copy,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
