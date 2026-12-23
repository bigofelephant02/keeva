import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/generator.dart';
import '../src/rust/api/session_views.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'password_generator_views.dart';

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
  final _excluded = TextEditingController();
  late final GeneratorLimitsView _limits;
  late int _length;
  late int _words;
  late CharacterClassesView _classes;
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

  CharacterClassesView _initialClasses(int bits) {
    try {
      return generatorCharacterClassesFromBits(bits: bits);
    } on GeneratorErrorView {
      return generatorCharacterClassesAll();
    }
  }

  @override
  void initState() {
    super.initState();
    _limits = generatorLimits();
    _length = _limits.defaultLength;
    _words = _limits.defaultWords;
    _classes = _initialClasses(_limits.defaultClasses);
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
          classes: generatorCharacterClassesBits(
            classes: generatorCharacterClassesValidate(classes: _classes),
          ),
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

  String _errorText(GeneratorErrorView error) => switch (error) {
    GeneratorErrorView.invalidExcludedChars =>
      '排除字符仅限半角 ASCII，且最多 ${_limits.maxExcludedChars} 个',
    GeneratorErrorView.emptyCharacterClass => '排除规则排空了某类已选字符，请减少排除字符或取消该类',
    GeneratorErrorView.invalidOptions => '请至少保留一类字符，并保持有效长度',
    GeneratorErrorView.staleSession =>
      widget.session == null ? '生成器会话已失效，请重新打开' : '密码库已锁定，请重新解锁',
    GeneratorErrorView.candidateExpired => '候选密码已失效，请重新生成',
    GeneratorErrorView.randomUnavailable => '生成失败，请重试',
  };

  void _change(VoidCallback change) {
    setState(() {
      change();
      _generate();
    });
  }

  void _toggleClass(CharacterClassView charClass, bool selected) {
    setState(() {
      try {
        _classes = generatorCharacterClassesToggle(
          classes: _classes,
          class_: charClass,
          selected: selected,
        );
        _generate();
      } on GeneratorErrorView catch (error) {
        _copiedTimer?.cancel();
        _invalid = true;
        _status = _errorText(error);
      }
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
      if (events.any((event) => event is EventView_ClipboardCopied)) {
        setState(() {
          _invalid = false;
          _status = '已复制';
        });
        _copiedTimer = Timer(KDurations.copied, () {
          if (mounted) setState(() => _status = '');
        });
      } else {
        setState(() {
          _invalid = true;
          _status = '复制失败，请重试';
        });
      }
    } on GeneratorErrorView catch (error) {
      if (mounted && identical(_candidate, candidate)) {
        setState(() {
          _candidate = null;
          _status = _errorText(error);
          _invalid = true;
        });
      }
    } on Object {
      if (mounted && identical(_candidate, candidate)) {
        setState(() {
          _status = '复制失败，请重试';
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
      expandBody: !widget.compact,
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
      footerDivider: use != null,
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
      child: _body(),
    );
  }

  Widget _body() => Column(
    mainAxisSize: MainAxisSize.min,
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
      GeneratorResultCard(
        candidate: _candidate,
        dragging: _dragging,
        copying: _copying,
        status: _status,
        invalid: _invalid,
        onRegenerate: () => setState(_generate),
        onCopy: _copy,
      ),
      const SizedBox(height: KSpace.lg),
      if (_mode == _Mode.random)
        GeneratorRandomOptions(
          limits: _limits,
          length: _length,
          classes: _classes,
          showExclusions: _showExclusions,
          excludeSimilar: _excludeSimilar,
          excludedController: _excluded,
          onLengthChanged: _setLength,
          onDragStart: () => setState(() => _dragging = true),
          onDragEnd: (length) => _change(() {
            _dragging = false;
            _length = length;
          }),
          onToggleClass: _toggleClass,
          onToggleExclusions: () =>
              setState(() => _showExclusions = !_showExclusions),
          onExcludeSimilarChanged: (value) =>
              _change(() => _excludeSimilar = value),
          onExcludedChanged: () => setState(_generate),
        )
      else
        GeneratorPhraseOptions(
          limits: _limits,
          words: _words,
          separator: _separator,
          onWordsChanged: (value) => _change(() => _words = value),
          onSeparatorChanged: (value) => _change(() => _separator = value),
        ),
    ],
  );
}
