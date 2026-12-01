import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/generator.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';

/// Password generator task panel. Generation and clipboard authorization belong to Rust.
class PasswordGeneratorPanel extends StatefulWidget {
  const PasswordGeneratorPanel({
    super.key,
    required this.session,
    required this.host,
    required this.compact,
    required this.onClose,
    this.onUse,
  });

  final String session;
  final EffectHost host;
  final bool compact;
  final VoidCallback onClose;
  final ValueChanged<BigInt>? onUse;

  @override
  State<PasswordGeneratorPanel> createState() => _PasswordGeneratorPanelState();
}

enum _Mode { random, phrase }

class _PasswordGeneratorPanelState extends State<PasswordGeneratorPanel> {
  static const _characterTypes = {1: '大写字母', 2: '小写字母', 4: '数字', 8: '符号'};
  static const _separators = {
    GeneratorSeparatorView.hyphen: '连字符 -',
    GeneratorSeparatorView.dot: '圆点 .',
    GeneratorSeparatorView.space: '空格',
  };

  final _excluded = TextEditingController();
  late final GeneratorLimitsView _limits;
  late int _length;
  late int _words;
  late int _classes;
  late bool _excludeSimilar;
  late GeneratorSeparatorView _separator;

  _Mode _mode = _Mode.random;
  GeneratorCandidateView? _candidate;
  String _status = '';
  bool _invalid = false;
  bool _showExclusions = false;
  bool _dragging = false;
  bool _copying = false;

  @override
  void initState() {
    super.initState();
    _limits = generatorLimits();
    _length = _limits.defaultLength;
    _words = _limits.defaultWords;
    _classes = _limits.defaultClasses;
    _excludeSimilar = _limits.defaultExcludeSimilar;
    _separator = _limits.defaultSeparator;
    _generate();
  }

  void _generate() {
    _candidate = null;
    try {
      _candidate = switch (_mode) {
        _Mode.random => generatorGenerateRandom(
          session: widget.session,
          length: _length,
          classes: _classes,
          excludeSimilar: _excludeSimilar,
          excluded: _excluded.text,
        ),
        _Mode.phrase => generatorGeneratePhrase(
          session: widget.session,
          words: _words,
          separator: _separator,
        ),
      };
      _invalid = false;
      _status = switch (_mode) {
        _Mode.random => _lengthLabel(_length),
        _Mode.phrase => _wordLabel(_words),
      };
    } on GeneratorErrorView catch (error) {
      _invalid = true;
      _status = _errorText(error);
    }
  }

  static String _lengthLabel(int length) => '$length 个字符';
  static String _wordLabel(int words) => '$words 个单词';

  String _errorText(GeneratorErrorView error) => switch (error) {
    GeneratorErrorView.invalidOptions =>
      '请保留至少一类可用字符。排除项最多 ${_limits.maxExcludedChars} 个字符。',
    GeneratorErrorView.staleSession => '密码库已锁定。',
    GeneratorErrorView.candidateExpired => '候选密码已失效。请重新生成。',
    GeneratorErrorView.randomUnavailable => '生成失败。请重试。',
  };

  void _change(VoidCallback change) {
    setState(() {
      change();
      _generate();
    });
  }

  void _setLength(int length) {
    setState(() {
      _length = length;
      if (!_dragging) _generate();
    });
  }

  Future<void> _copy() async {
    final candidate = _candidate;
    if (candidate == null || _copying) return;
    setState(() => _copying = true);
    try {
      await widget.host.run(
        generatorCopy(session: widget.session, id: candidate.id),
      );
    } on GeneratorErrorView catch (error) {
      if (mounted && identical(_candidate, candidate)) {
        setState(() {
          _candidate = null;
          _status = _errorText(error);
          _invalid = true;
        });
      }
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  void dispose() {
    final candidate = _candidate;
    if (candidate != null) {
      generatorDiscard(session: widget.session, id: candidate.id);
    }
    _candidate = null;
    _excluded.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final compact = widget.compact;
    final shape = RoundedRectangleBorder(
      side: compact ? BorderSide.none : BorderSide(color: c.outline),
      borderRadius: compact
          ? const BorderRadius.vertical(top: Radius.circular(KRadius.dialog))
          : BorderRadius.circular(KRadius.dialog),
    );

    return Align(
      alignment: compact ? Alignment.bottomCenter : Alignment.center,
      child: Padding(
        padding: compact
            ? const EdgeInsets.only(top: KSpace.md)
            : const EdgeInsets.all(KSpace.lg),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: compact ? double.infinity : KGenerator.desktopWidth,
            maxHeight: compact
                ? KGenerator.compactHeight
                : KGenerator.desktopHeight,
          ),
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: '生成密码',
            child: FocusScope(
              child: Material(
                key: const Key('password-generator'),
                color: c.surface,
                shape: shape,
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: double.infinity,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final scrollAll =
                          box.maxHeight <
                          2 * ui.actionExtent + KSpace.xxl + KSpace.xl;
                      final header = _header(ui);
                      final body = _body(ui);
                      final footer = _footer();
                      return scrollAll
                          ? SingleChildScrollView(
                              primary: false,
                              child: Column(children: [header, body, footer]),
                            )
                          : Column(
                              children: [
                                header,
                                Expanded(
                                  child: SingleChildScrollView(
                                    primary: false,
                                    child: body,
                                  ),
                                ),
                                footer,
                              ],
                            );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(KUi ui) {
    final c = ui.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.md,
        KSpace.sm,
        KSpace.md,
      ),
      child: Row(
        spacing: KSpace.md,
        children: [
          SizedBox.square(
            dimension: KIconSize.entrySlot,
            child: DecoratedBox(
              decoration: BoxDecoration(color: c.tealC, shape: BoxShape.circle),
              child: Center(
                child: IdentityGlyphIcon(
                  IdentityGlyph.passwordGenerate,
                  size: KIconSize.md,
                  color: c.onTealC,
                ),
              ),
            ),
          ),
          Expanded(
            child: ExcludeSemantics(
              child: Text(
                '生成密码',
                style: ui.style(KTypeTokens.workspaceHeading),
              ),
            ),
          ),
          KIconAction(
            key: const Key('generator-close'),
            label: '关闭密码生成器',
            glyph: Glyph.close,
            autofocus: true,
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _body(KUi ui) => Padding(
    padding: const EdgeInsets.fromLTRB(
      KSpace.lg,
      KSpace.xs,
      KSpace.lg,
      KSpace.md,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KSegmentedChoice(
          options: const {_Mode.random: '随机密码', _Mode.phrase: '易记密码短语'},
          selected: _mode,
          onSelected: (mode) {
            if (_mode == mode) return;
            _change(() {
              _dragging = false;
              _mode = mode;
            });
          },
        ),
        const SizedBox(height: KSpace.md),
        _result(ui),
        const SizedBox(height: KSpace.lg),
        if (_mode == _Mode.random) _randomOptions(ui) else _phraseOptions(),
      ],
    ),
  );

  Widget _result(KUi ui) {
    final c = ui.colors;
    final candidateLine = ui.line(ui.type.body);
    final candidateMin = max(KGenerator.candidateHeight, 2 * candidateLine);
    // Reserve two lines and retain an internal scroll area for long candidates.
    final candidateMax = max(
      candidateMin,
      KGenerator.candidateHeight * (candidateLine / ui.type.body.line),
    );
    final feedbackMin = max(
      KGenerator.feedbackHeight,
      2 * ui.line(ui.type.caption),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.container,
        borderRadius: BorderRadius.circular(KRadius.control),
        border: Border.all(color: c.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: KSpace.xs,
          children: [
            Text(
              '候选密码',
              style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: candidateMin,
                maxHeight: candidateMax,
              ),
              child: SingleChildScrollView(
                key: const Key('generator-candidate'),
                primary: false,
                child: Text(
                  _candidate?.value ?? '—',
                  textDirection: TextDirection.ltr,
                  style: ui.monospace(ui.type.body),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: feedbackMin),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _status,
                  style: ui.style(
                    ui.type.caption,
                    color: _invalid ? c.error : c.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _randomOptions(KUi ui) {
    final c = ui.colors;
    final choices = _characterTypes.entries.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        Column(
          children: [
            Row(
              spacing: KSpace.sm,
              children: [
                Expanded(
                  child: Text('密码长度', style: ui.style(ui.type.fieldLabel)),
                ),
                Text(
                  _lengthLabel(_length),
                  style: ui.style(ui.type.fieldLabel, color: c.primary),
                ),
              ],
            ),
            KSlider(
              key: const Key('generator-length'),
              label: '密码长度',
              value: _length,
              min: _limits.minLength,
              max: _limits.maxLength,
              valueText: _lengthLabel,
              onChanged: _setLength,
              onDragStart: () => _dragging = true,
              onDragEnd: (length) => _change(() {
                _dragging = false;
                _length = length;
              }),
            ),
          ],
        ),
        for (var i = 0; i < choices.length; i += 2)
          Row(
            spacing: KSpace.sm,
            children: [
              for (final choice in choices.skip(i).take(2))
                Expanded(
                  child: KToggleChoice(
                    label: choice.value,
                    value: (_classes & choice.key) != 0,
                    onChanged: (selected) => _change(
                      () => _classes = selected
                          ? _classes | choice.key
                          : _classes & ~choice.key,
                    ),
                  ),
                ),
            ],
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.outline)),
          ),
          child: Semantics(
            expanded: _showExclusions,
            child: KListAction(
              key: const Key('generator-character-exclusions'),
              label: '字符排除',
              onPressed: () =>
                  setState(() => _showExclusions = !_showExclusions),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '字符排除',
                      style: ui.style(
                        ui.type.control,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
                  RotatedBox(
                    quarterTurns: _showExclusions ? 2 : 0,
                    child: GlyphIcon(
                      Glyph.chevron,
                      size: KIconSize.md,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_showExclusions) ...[
          KSwitchRow(
            key: const Key('generator-exclude-similar'),
            title: '排除易混淆字符',
            value: _excludeSimilar,
            onChanged: (value) => _change(() => _excludeSimilar = value),
          ),
          Text('排除指定字符', style: ui.style(ui.type.fieldLabel)),
          KInputSurface(
            key: const Key('generator-excluded'),
            controller: _excluded,
            semanticLabel: '排除指定字符',
            hint: '例如 @#%',
            onChanged: (_) => setState(_generate),
          ),
        ],
      ],
    );
  }

  Widget _phraseOptions() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.md,
    children: [
      KSelectRow(
        key: const Key('generator-words'),
        title: '单词数量',
        value: _words,
        options: {
          for (var value = _limits.minWords; value <= _limits.maxWords; value++)
            value: _wordLabel(value),
        },
        onChanged: (value) => _change(() => _words = value),
      ),
      KSelectRow(
        key: const Key('generator-separator'),
        title: '分隔符',
        value: _separator,
        options: _separators,
        onChanged: (value) => _change(() => _separator = value),
      ),
    ],
  );

  Widget _footer() {
    final ui = KUi.of(context);
    final useCandidate = widget.onUse;
    final buttons = [
      KButton(
        '重新生成',
        key: const Key('generator-regenerate'),
        kind: KButtonKind.tonal,
        glyph: Glyph.passwordGenerate,
        onPressed: () => setState(_generate),
      ),
      KButton(
        useCandidate == null ? '复制密码' : '使用密码',
        key: Key(useCandidate == null ? 'generator-copy' : 'generator-use'),
        kind: KButtonKind.primary,
        glyph: useCandidate == null ? Glyph.copy : null,
        onPressed: _candidate == null || _dragging
            ? null
            : useCandidate == null
            ? _copy
            : () => useCandidate(_candidate!.id),
        busy: _copying,
      ),
    ];
    final actions = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          for (final button in buttons)
            Expanded(
              child: widget.compact
                  ? button
                  : ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: KGenerator.actionWidth,
                      ),
                      child: button,
                    ),
            ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ui.colors.outline)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.lg,
          vertical: KSpace.md,
        ),
        child: widget.compact
            ? actions
            : Align(
                alignment: AlignmentDirectional.centerEnd,
                child: IntrinsicWidth(child: actions),
              ),
      ),
    );
  }
}
