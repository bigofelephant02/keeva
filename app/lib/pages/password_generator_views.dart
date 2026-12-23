import 'package:material_ui/material_ui.dart';

import '../src/rust/api/generator.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';

class GeneratorResultCard extends StatelessWidget {
  const GeneratorResultCard({
    super.key,
    required this.candidate,
    required this.dragging,
    required this.copying,
    required this.status,
    required this.invalid,
    required this.onRegenerate,
    required this.onCopy,
  });

  final GeneratorCandidateView? candidate;
  final bool dragging;
  final bool copying;
  final String status;
  final bool invalid;
  final VoidCallback onRegenerate;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final output = ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: KGenerator.candidateMinHeight,
        maxHeight: KGenerator.candidateMaxHeight,
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.xs,
          vertical: KSpace.xs,
        ),
        child: Text(
          candidate?.value ?? '—',
          textDirection: TextDirection.ltr,
          style: ui.monospace(ui.type.body),
        ),
      ),
    );
    final canCopy = candidate != null && !dragging && !copying;
    final radius = BorderRadius.circular(KRadius.control);
    return Container(
      decoration: BoxDecoration(
        color: ui.liquid
            ? c.surface.withValues(alpha: ui.liquidTone.workspaceCard)
            : c.containerHigh,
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
          _headerRow(ui, canCopy),
          if (canCopy)
            KListAction(
              key: const Key('generator-candidate'),
              label: '复制候选密码',
              onPressed: onCopy,
              child: output,
            )
          else
            output,
          if (status.isNotEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                status,
                style: ui.style(
                  ui.type.caption,
                  color: invalid ? c.error : c.primary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _headerRow(KUi ui, bool canCopy) {
    final c = ui.colors;
    return Row(
      spacing: KSpace.xs,
      children: [
        Expanded(
          child: Text(
            '候选密码',
            style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
          ),
        ),
        KIconAction(
          key: const Key('generator-regenerate'),
          label: '重新生成',
          glyph: Glyph.generateAction,
          style: KIconActionStyle.generatorResult,
          onPressed: onRegenerate,
        ),
        KIconAction(
          key: const Key('generator-copy'),
          label: '复制候选密码',
          glyph: Glyph.copy,
          style: KIconActionStyle.generatorResult,
          onPressed: canCopy ? onCopy : null,
        ),
      ],
    );
  }
}

class GeneratorRandomOptions extends StatelessWidget {
  const GeneratorRandomOptions({
    super.key,
    required this.limits,
    required this.length,
    required this.classes,
    required this.showExclusions,
    required this.excludeSimilar,
    required this.excludedController,
    required this.onLengthChanged,
    required this.onDragStart,
    required this.onDragEnd,
    required this.onToggleClass,
    required this.onToggleExclusions,
    required this.onExcludeSimilarChanged,
    required this.onExcludedChanged,
  });

  static const _characterTypes = {
    CharacterClassView.uppercase: '大写字母',
    CharacterClassView.lowercase: '小写字母',
    CharacterClassView.digits: '数字',
    CharacterClassView.symbols: '符号',
  };

  final GeneratorLimitsView limits;
  final int length;
  final CharacterClassesView classes;
  final bool showExclusions;
  final bool excludeSimilar;
  final TextEditingController excludedController;
  final ValueChanged<int> onLengthChanged;
  final VoidCallback onDragStart;
  final ValueChanged<int> onDragEnd;
  final void Function(CharacterClassView charClass, bool selected)
  onToggleClass;
  final VoidCallback onToggleExclusions;
  final ValueChanged<bool> onExcludeSimilarChanged;
  final VoidCallback onExcludedChanged;

  static String _lengthLabel(int length) => '$length 个字符';

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final choices = _characterTypes.entries.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.md,
      children: [
        _lengthSection(ui),
        for (var i = 0; i < choices.length; i += 2)
          Row(
            spacing: KSpace.sm,
            children: [
              for (final choice in choices.skip(i).take(2))
                Expanded(
                  child: KToggleChoice(
                    label: choice.value,
                    value: generatorCharacterClassesContains(
                      classes: classes,
                      class_: choice.key,
                    ),
                    onChanged: (selected) =>
                        onToggleClass(choice.key, selected),
                  ),
                ),
            ],
          ),
        _exclusionsHeader(ui, c),
        if (showExclusions) ..._exclusionFields(ui, c),
      ],
    );
  }

  Widget _lengthSection(KUi ui) {
    final c = ui.colors;
    return Column(
      children: [
        Row(
          spacing: KSpace.sm,
          children: [
            Expanded(
              child: Text(
                '密码长度',
                style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
              ),
            ),
            Text(
              _lengthLabel(length),
              style: ui
                  .style(ui.type.fieldLabel, color: c.primary)
                  .copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: KTypeTokens.semibold,
                  ),
            ),
          ],
        ),
        KSlider(
          key: const Key('generator-length'),
          label: '密码长度',
          value: length,
          min: limits.minLength,
          max: limits.maxLength,
          valueText: _lengthLabel,
          onChanged: onLengthChanged,
          onDragStart: onDragStart,
          onDragEnd: onDragEnd,
        ),
      ],
    );
  }

  Widget _exclusionsHeader(KUi ui, KColors c) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: c.outline)),
    ),
    child: Semantics(
      expanded: showExclusions,
      child: KListAction(
        key: const Key('generator-character-exclusions'),
        label: '字符排除',
        onPressed: onToggleExclusions,
        child: Row(
          children: [
            Expanded(
              child: Text(
                '字符排除',
                style: ui.style(ui.type.control, color: c.onSurfaceVariant),
              ),
            ),
            RotatedBox(
              quarterTurns: showExclusions ? 2 : 0,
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
  );

  List<Widget> _exclusionFields(KUi ui, KColors c) => [
    KSwitchRow(
      key: const Key('generator-exclude-similar'),
      compact: true,
      fill: Colors.transparent,
      title: '排除易混淆字符',
      subtitle: '排除 I、l、O、o、0、1',
      value: excludeSimilar,
      onChanged: onExcludeSimilarChanged,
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
          controller: excludedController,
          semanticLabel: '排除指定字符',
          hint: '仅限半角 ASCII，例如 @#%',
          onChanged: (_) => onExcludedChanged(),
        ),
      ],
    ),
  ];
}

class GeneratorPhraseOptions extends StatelessWidget {
  const GeneratorPhraseOptions({
    super.key,
    required this.limits,
    required this.words,
    required this.separator,
    required this.onWordsChanged,
    required this.onSeparatorChanged,
  });

  static const _separators = {
    GeneratorSeparatorView.hyphen: '连字符 -',
    GeneratorSeparatorView.dot: '圆点 .',
    GeneratorSeparatorView.space: '空格',
  };

  final GeneratorLimitsView limits;
  final int words;
  final GeneratorSeparatorView separator;
  final ValueChanged<int> onWordsChanged;
  final ValueChanged<GeneratorSeparatorView> onSeparatorChanged;

  static String _wordLabel(int words) => '$words 个单词';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.md,
    children: [
      KSelectRow(
        key: const Key('generator-words'),
        compact: true,
        fill: Colors.transparent,
        title: '单词数量',
        value: words,
        options: {
          for (var value = limits.minWords; value <= limits.maxWords; value++)
            value: _wordLabel(value),
        },
        onChanged: onWordsChanged,
      ),
      KSelectRow(
        key: const Key('generator-separator'),
        compact: true,
        fill: Colors.transparent,
        title: '分隔符',
        value: separator,
        options: _separators,
        onChanged: onSeparatorChanged,
      ),
    ],
  );
}
