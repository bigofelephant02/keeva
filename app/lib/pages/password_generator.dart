import 'dart:async';
import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/generator.dart';
import '../src/rust/api/session.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';

/// Password generator task panel. Generation and clipboard authorization belong to Rust.
class PasswordGeneratorPanel extends StatefulWidget {
  const PasswordGeneratorPanel({
    super.key,
    required String session,
    required this.host,
    required this.compact,
    required this.onClose,
    this.onUse,
  }) : session = onUse == null ? null : session;

  const PasswordGeneratorPanel.standalone({
    super.key,
    required this.host,
    required this.compact,
    required this.onClose,
  }) : session = null,
       onUse = null;

  final String? session;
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
  Timer? _copiedTimer;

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
    _copiedTimer?.cancel();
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
      _status = '';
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
    GeneratorErrorView.staleSession =>
      widget.session == null ? '生成器已关闭。' : '密码库已锁定。',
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
    if (candidate == null || _copying || _dragging) return;
    _copiedTimer?.cancel();
    setState(() {
      _copying = true;
      _status = '';
    });
    try {
      final events = await widget.host.run(
        generatorCopy(session: widget.session, id: candidate.id),
      );
      if (!mounted || !identical(candidate, _candidate)) return;
      if (events.any((event) => event is EventView_ClipboardCopyFailed)) {
        setState(() {
          _invalid = true;
          _status = '复制失败';
        });
      } else if (events.any((event) => event is EventView_ClipboardCopied)) {
        setState(() {
          _invalid = false;
          _status = '已复制';
        });
        _copiedTimer = Timer(
          KDurations.copied,
          () => setState(() => _status = ''),
        );
      }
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
    _copiedTimer?.cancel();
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
    final use = widget.onUse;
    final candidate = _candidate;
    return KDialogShell(
      key: const Key('password-generator'),
      title: '生成密码',
      compact: widget.compact,
      expandBody: true,
      maxWidth: widget.compact ? double.infinity : KGenerator.desktopWidth,
      maxHeight: widget.compact
          ? KGenerator.compactHeight
          : KGenerator.desktopHeight,
      closeKey: const Key('generator-close'),
      closeLabel: '关闭密码生成器',
      focusClose: true,
      onClose: widget.onClose,
      leading: Container(
        width: KIconSize.entrySlot,
        height: KIconSize.entrySlot,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ui.colors.tealC,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: IdentityGlyphIcon(
          IdentityGlyph.passwordGenerate,
          size: KIconSize.md,
          color: ui.colors.onTealC,
        ),
      ),
      footer: use == null
          ? null
          : KButton(
              '填入密码',
              key: const Key('generator-use'),
              kind: KButtonKind.primary,
              capsule: true,
              onPressed: candidate == null || _dragging
                  ? null
                  : () => use(candidate.id),
            ),
      child: _body(ui),
    );
  }

  Widget _body(KUi ui) => Column(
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
      if (_mode == _Mode.random) _randomOptions(ui) else _phraseOptions(ui),
    ],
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
    final output = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: candidateMin,
        maxHeight: candidateMax,
      ),
      child: SingleChildScrollView(
        primary: false,
        child: Text(
          _candidate?.value ?? '—',
          textDirection: TextDirection.ltr,
          style: ui.monospace(ui.type.body),
        ),
      ),
    );
    final canCopy = _candidate != null && !_dragging && !_copying;
    final radius = BorderRadius.circular(KRadius.control);
    return Container(
      decoration: BoxDecoration(
        color: ui.liquid
            ? c.surface.withValues(alpha: ui.liquidTone.workspaceCard)
            : c.container,
        borderRadius: radius,
        border: Border.all(color: ui.liquid ? ui.workspaceRim : c.outline),
      ),
      foregroundDecoration: ui.liquid
          ? BoxDecoration(
              borderRadius: radius,
              border: Border(top: BorderSide(color: ui.workspaceSheen)),
            )
          : null,
      padding: const EdgeInsets.all(KSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.xs,
        children: [
          Row(
            spacing: KSpace.xs,
            children: [
              Expanded(
                child: Text(
                  '候选密码',
                  style: ui.style(
                    ui.type.fieldLabel,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
              KIconAction(
                key: const Key('generator-regenerate'),
                label: '重新生成',
                glyph: Glyph.generateAction,
                style: KIconActionStyle.round,
                onPressed: () => setState(_generate),
              ),
              KIconAction(
                key: const Key('generator-copy'),
                label: '复制候选密码',
                glyph: Glyph.copy,
                style: KIconActionStyle.round,
                onPressed: canCopy ? _copy : null,
              ),
            ],
          ),
          if (canCopy)
            KListAction(
              key: const Key('generator-candidate'),
              label: '复制候选密码',
              onPressed: _copy,
              child: output,
            )
          else
            output,
          if (_status.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                _status,
                style: ui.style(
                  ui.type.caption,
                  color: _invalid ? c.error : c.primary,
                ),
              ),
            ),
        ],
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
                  child: Text(
                    '密码长度',
                    style: ui.style(
                      ui.type.fieldLabel,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
                Text(
                  _lengthLabel(_length),
                  style: ui
                      .style(ui.type.fieldLabel, color: c.primary)
                      .copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        fontWeight: FontWeight.w600,
                      ),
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
            padding: ui.settingsRowPadding.copyWith(left: 0, right: 0),
            fill: Colors.transparent,
            title: '排除易混淆字符',
            value: _excludeSimilar,
            onChanged: (value) => _change(() => _excludeSimilar = value),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.labelField,
            children: [
              Text(
                '排除指定字符',
                style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
              ),
              KInputSurface(
                key: const Key('generator-excluded'),
                controller: _excluded,
                semanticLabel: '排除指定字符',
                hint: '例如 @#%',
                onChanged: (_) => setState(_generate),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _phraseOptions(KUi ui) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.md,
    children: [
      KSelectRow(
        key: const Key('generator-words'),
        padding: ui.settingsRowPadding.copyWith(left: 0, right: 0),
        fill: Colors.transparent,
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
        padding: ui.settingsRowPadding.copyWith(left: 0, right: 0),
        fill: Colors.transparent,
        title: '分隔符',
        value: _separator,
        options: _separators,
        onChanged: (value) => _change(() => _separator = value),
      ),
    ],
  );
}
