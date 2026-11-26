import 'package:keeplune_ui/keeplune_ui.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'src/rust/api.dart'
    show passwordGeneratorLimits, validPasswordExclusions;

class GeneratedPassword {
  const GeneratedPassword(this.value, this.entropyBits);
  final String value;
  final int entropyBits;
}

/// A password preview shared by the standalone tool and the entry editor.
class PasswordGenerator extends StatefulWidget {
  const PasswordGenerator({
    super.key,
    required this.generate,
    required this.onGenerated,
    required this.onBusyChanged,
    this.enabled = true,
    this.inline = false,
    this.showUseAction = true,
    this.onClose,
    this.copy,
  });
  final Future<GeneratedPassword?> Function(Map<String, dynamic>) generate;
  final ValueChanged<String> onGenerated;
  final ValueChanged<bool> onBusyChanged;
  final bool enabled, inline, showUseAction;
  final VoidCallback? onClose;
  final Future<bool> Function(String, bool Function())? copy;

  @override
  State<PasswordGenerator> createState() => _PasswordGeneratorState();
}

class _PasswordGeneratorState extends State<PasswordGenerator> {
  final OverlayPortalController portal = OverlayPortalController();
  final FocusNode popoverFocus = FocusNode(debugLabel: 'password generator');
  final FocusNode triggerFocus = FocusNode(
    debugLabel: 'password generator trigger',
  );
  final TextEditingController excludedController = TextEditingController();
  final ExpansibleController exclusions = ExpansibleController();
  late final limits = passwordGeneratorLimits();
  late int length = 24.clamp(limits.minLength, limits.maxLength).toInt();
  late int words = limits.minWords;
  int classes = 15, request = 0;
  String separator = '-';
  bool excludeSimilar = true, busy = false, phraseMode = false;
  GeneratedPassword? preview;
  String? error;
  bool copiedPreview = false, lengthChanging = false;
  Timer? regeneration;
  bool get validExclusion =>
      validPasswordExclusions(excluded: excludedController.text);

  @override
  void didUpdateWidget(covariant PasswordGenerator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && portal.isShowing)
      closePreview();
  }

  @override
  void dispose() {
    regeneration?.cancel();
    request++;
    preview = null;
    popoverFocus.dispose();
    triggerFocus.dispose();
    excludedController.dispose();
    exclusions.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.inline)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) generatePreview();
      });
  }

  void openPreview() {
    if (portal.isShowing) {
      closePreview();
      return;
    }
    portal.show();
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (widget.inline || portal.isShowing)) {
        popoverFocus.requestFocus();
        unawaited(generatePreview());
      }
    });
  }

  void closePreview() {
    regeneration?.cancel();
    request++;
    preview = null;
    error = null;
    lengthChanging = false;
    if (busy) {
      busy = false;
      widget.onBusyChanged(false);
    }
    if (portal.isShowing) portal.hide();
    widget.onClose?.call();
    if (mounted) setState(() {});
  }

  void updateOptions(VoidCallback update) {
    regeneration?.cancel();
    setState(() {
      update();
      preview = null;
      copiedPreview = false;
      error = null;
    });
    regeneration = Timer(const Duration(milliseconds: 250), () {
      if (mounted && (widget.inline || portal.isShowing) && widget.enabled) {
        unawaited(generatePreview());
      }
    });
  }

  Future<void> generatePreview() async {
    regeneration?.cancel();
    if (busy ||
        lengthChanging ||
        (!phraseMode && (classes == 0 || !validExclusion)) ||
        !widget.enabled)
      return;
    final current = ++request;
    setState(() {
      busy = true;
      preview = null;
      copiedPreview = false;
      error = null;
    });
    widget.onBusyChanged(true);
    try {
      final value = await widget.generate(
        phraseMode
            ? {
                'mode': 'phrase',
                'words': words,
                if (!widget.showUseAction) 'separator': separator,
              }
            : {
                'mode': 'random',
                'length': length,
                'classes': classes,
                'excludeSimilar': excludeSimilar,
                'excluded': excludedController.text,
              },
      );
      if (!mounted ||
          current != request ||
          (!widget.inline && !portal.isShowing) ||
          !widget.enabled) {
        return;
      }
      setState(() {
        preview = value;
        if (value == null) error = '暂时无法生成密码，请重试';
      });
    } on PlatformException catch (failure) {
      if (mounted &&
          current == request &&
          (widget.inline || portal.isShowing)) {
        setState(
          () => error = failure.code == 'core_1'
              ? (phraseMode
                    ? '请选择 ${limits.minWords} 至 ${limits.maxWords} 个单词'
                    : '排除字符后没有可用的字符，请调整选项')
              : '暂时无法生成密码，请重试',
        );
      }
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (mounted &&
          current == request &&
          (widget.inline || portal.isShowing)) {
        setState(() => error = '暂时无法生成密码，请重试');
      }
    } finally {
      if (mounted && current == request) {
        setState(() => busy = false);
        widget.onBusyChanged(false);
      }
    }
  }

  Future<void> copyPreview() async {
    final value = preview;
    final write = widget.copy;
    if (value == null || write == null) return;
    bool current() =>
        mounted &&
        widget.enabled &&
        (widget.inline || portal.isShowing) &&
        identical(preview, value);
    if (!current()) return;
    try {
      final copied = await write(value.value, current);
      if (current())
        setState(() {
          copiedPreview = copied;
          error = copied ? null : '未能复制候选密码，请重试。';
        });
    } on Exception {
      if (current()) {
        setState(() {
          copiedPreview = false;
          error = '未能复制候选密码，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.inline
      ? _panel(context)
      : OverlayPortal.overlayChildLayoutBuilder(
          controller: portal,
          overlayChildBuilder: (overlayContext, layout) {
            // The surrounding Scaffold already consumed the keyboard inset.
            // The overlay still occupies the full Flutter view.
            final media = MediaQueryData.fromView(View.of(overlayContext));
            const margin = 14.0;
            final left = media.padding.left + margin;
            final right =
                layout.overlaySize.width - media.padding.right - margin;
            final top = media.padding.top + margin;
            final bottom =
                math.min(
                  layout.overlaySize.height,
                  media.size.height -
                      math.max(media.padding.bottom, media.viewInsets.bottom),
                ) -
                margin;
            final width = math.min(416.0, right - left);
            final viewportHeight = bottom - top;
            if (width <= 0 || viewportHeight <= 0) {
              return const SizedBox.shrink();
            }
            return Focus(
              focusNode: popoverFocus,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  closePreview();
                  triggerFocus.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: closePreview,
                      child: ColoredBox(
                        color: KDesign.of(overlayContext).text
                            .withValues(alpha: .20),
                      ),
                    ),
                  ),
                  Positioned(
                    left: left,
                    right: layout.overlaySize.width - right,
                    top: top,
                    bottom: layout.overlaySize.height - bottom,
                    child: Center(
                      child: Material(
                        key: const Key('generator-popover'),
                        elevation: 8,
                        color: KDesign.of(overlayContext).surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(KRadius.dialog),
                          side: BorderSide(
                            color: KDesign.of(overlayContext).separator,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: width,
                            maxHeight: viewportHeight,
                          ),
                          child: _panel(overlayContext),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            child: KIconButton(
              key: const Key('open-password-generator'),
              focusNode: triggerFocus,
              tooltip: '生成密码',
              onPressed: widget.enabled ? openPreview : null,
              style: kFieldIconStyle(
                context,
                generator: true,
                expanded: portal.isShowing,
              ),
              icon: const KEntryGlyphIcon(
                glyph: KEntryGlyph.login,
                passwordGenerator: true,
                size: 18,
              ),
            ),
          ),
        );

  Widget _exclusionOptions() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      KCheckRow(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('排除易混淆字符'),
        value: excludeSimilar,
        onChanged: busy || !widget.enabled
            ? null
            : (value) => updateOptions(() => excludeSimilar = value!),
      ),
      const Text('排除指定字符'),
      KTextInput(
        key: const Key('generator-excluded'),
        controller: excludedController,
        maxLength: limits.maxExclusions,
        enabled: !busy && widget.enabled,
        decoration: const InputDecoration(hintText: '例如 @#%', counterText: ''),
        onChanged: (_) => updateOptions(() {}),
      ),
    ],
  );

  Widget _candidate(BuildContext context) {
    final design = KDesign.of(context);
    final value = preview;
    final scale = MediaQuery.textScalerOf(context);
    final status =
        error ??
        (busy
            ? '正在生成…'
            : !phraseMode && classes == 0
            ? '请至少选择一种字符类型'
            : !phraseMode && !validExclusion
            ? '请使用英文键盘字符'
            : value == null
            ? ' '
            : value.entropyBits < 50
            ? '随机性下界：${value.entropyBits} 位。建议增加长度或可选范围。'
            : '随机性下界：${value.entropyBits} 位');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: design.background,
        borderRadius: BorderRadius.circular(KRadius.control),
        border: Border.all(color: design.separator),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('候选密码', style: design.typography.caption),
          const SizedBox(height: 4),
          SizedBox(
            key: const Key('generator-candidate-viewport'),
            height: scale.scale(58),
            child: value == null
                ? null
                : SingleChildScrollView(
                    key: ObjectKey(value),
                    primary: false,
                    child: SelectableText(
                      value.value,
                      key: const Key('generated-preview'),
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: scale.scale(36),
            child: SingleChildScrollView(
              primary: false,
              child: Semantics(
                key: const Key('generated-entropy-hint'),
                liveRegion: true,
                child: Text(
                  status,
                  style: design.typography.caption.copyWith(
                    color: error != null
                        ? Theme.of(context).colorScheme.error
                        : design.secondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _changeLength(double value) {
    final next = value.round();
    if (next == length) return;
    regeneration?.cancel();
    setState(() {
      length = next;
      lengthChanging = true;
      preview = null;
      copiedPreview = false;
      error = null;
    });
  }

  Widget _randomOptions(BuildContext context, bool canChange) {
    final design = KDesign.of(context);
    final palette = design.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          children: [
            Text('密码长度', style: design.typography.control),
            Text(
              '$length 个字符',
              key: const Key('generator-length-count'),
              style: design.typography.control.copyWith(
                color: design.onNavigationSelection,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        Semantics(
          label: '密码长度',
          child: KSlider(
            key: const Key('generator-length'),
            value: length.toDouble(),
            min: limits.minLength.toDouble(),
            max: limits.maxLength.toDouble(),
            divisions: limits.maxLength - limits.minLength,
            semanticFormatterCallback: (value) => '${value.round()} 个字符',
            onChanged: canChange ? _changeLength : null,
            onChangeEnd: canChange
                ? (_) {
                    if (lengthChanging)
                      updateOptions(() => lengthChanging = false);
                  }
                : null,
          ),
        ),
        for (final row in [
          const [(1, '大写字母'), (2, '小写字母')],
          const [(4, '数字'), (8, '符号')],
        ]) ...[
          Row(
            children: [
              for (final (flag, label) in row) ...[
                if (flag == 2 || flag == 8) const SizedBox(width: 6),
                Expanded(
                  child: KCheckRow(
                    key: ValueKey(('generator-class', flag)),
                    title: Text(label, style: design.typography.control),
                    value: classes & flag != 0,
                    activeColor: palette[KColorRole.onWorkspaceMint],
                    checkColor: design.dark
                        ? design.background
                        : design.surface,
                    selected: classes & flag != 0,
                    selectedTileColor: palette[KColorRole.workspaceMint],
                    tileColor: design.background,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    horizontalTitleGap: 0,
                    minTileHeight: design.profile.touch ? 44 : 36,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    onChanged: canChange
                        ? (selected) => updateOptions(() {
                            classes = selected!
                                ? classes | flag
                                : classes & ~flag;
                          })
                        : null,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
        ],
        Divider(height: 1, color: design.separator),
        KDisclosure(
          key: const Key('generator-exclusion-options'),
          controller: exclusions,
          title: Text('字符排除', style: design.typography.control),
          tilePadding: EdgeInsets.zero,
          dense: true,
          children: [_exclusionOptions()],
        ),
      ],
    );
  }

  Widget _phraseOptions(BuildContext context, bool canChange) {
    final design = KDesign.of(context);
    Widget choice(String label, Widget control) => Row(
      children: [
        Expanded(child: Text(label, style: design.typography.control)),
        const SizedBox(width: KSpace.sm),
        Expanded(child: control),
      ],
    );
    return Column(
      children: [
        choice(
          '单词数量',
          KChoice<int>(
            key: const Key('generator-words'),
            isExpanded: true,
            value: words,
            items: [
              for (var n = limits.minWords; n <= limits.maxWords; n++)
                DropdownMenuItem(value: n, child: Text('$n 个单词')),
            ],
            onChanged: canChange
                ? (value) => updateOptions(() => words = value!)
                : null,
          ),
        ),
        if (!widget.showUseAction) ...[
          const SizedBox(height: KSpace.sm),
          choice(
            '分隔符',
            KChoice<String>(
              key: const Key('generator-separator'),
              isExpanded: true,
              value: separator,
              items: const [
                DropdownMenuItem(value: '-', child: Text('连字符 -')),
                DropdownMenuItem(value: '.', child: Text('圆点 .')),
                DropdownMenuItem(value: ' ', child: Text('空格')),
              ],
              onChanged: canChange
                  ? (value) => updateOptions(() => separator = value!)
                  : null,
            ),
          ),
        ],
      ],
    );
  }

  Widget _panel(BuildContext context) {
    final design = KDesign.of(context);
    final palette = design.palette;
    final blue = palette[KColorRole.onWorkspaceSky];
    final mint = palette[KColorRole.workspaceMint];
    final mintInk = palette[KColorRole.onWorkspaceMint];
    final canChange = widget.enabled && !busy;
    final candidateReady = canChange && preview != null;
    final primaryStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.disabled) ? design.navigation : blue,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? design.disabled
            : (design.dark ? design.background : design.surface),
      ),
    );
    final copyLabel = Text(copiedPreview ? '已复制' : '复制密码');
    const copyKey = Key('copy-generated-password');
    const copyIcon = Icon(Icons.copy_outlined, size: 16);
    return SizedBox(
      key: const Key('generator-panel'),
      width: 416,
      height: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: mint,
                  foregroundColor: mintInk,
                  child: KEntryGlyphIcon(
                    glyph: KEntryGlyph.login,
                    passwordGenerator: true,
                    color: mintInk,
                    size: 17,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      '生成密码',
                      style: design.typography.section.copyWith(fontSize: 18),
                    ),
                  ),
                ),
                KIconButton(
                  key: const Key('cancel-generated-password'),
                  tooltip: '关闭密码生成器',
                  onPressed: closePreview,
                  icon: const Icon(Icons.close, size: 17),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KSegmentedChoice<bool>(
                    key: const Key('generator-mode'),
                    expandedInsets: EdgeInsets.zero,
                    style: ButtonStyle(
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? design.surface
                            : Colors.transparent,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? design.onNavigationSelection
                            : design.secondary,
                      ),
                    ),
                    segments: const [
                      ButtonSegment(value: false, label: Text('随机密码')),
                      ButtonSegment(value: true, label: Text('易记密码短语')),
                    ],
                    selected: {phraseMode},
                    onSelectionChanged: canChange && !lengthChanging
                        ? (selection) =>
                              updateOptions(() => phraseMode = selection.single)
                        : null,
                  ),
                  const SizedBox(height: 12),
                  _candidate(context),
                  const SizedBox(height: 14),
                  if (phraseMode)
                    _phraseOptions(context, canChange)
                  else
                    _randomOptions(context, canChange),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: design.separator),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final count =
                    1 +
                    (widget.copy == null ? 0 : 1) +
                    (widget.showUseAction ? 1 : 0);
                const gap = 7.0;
                final scale = MediaQuery.textScalerOf(context);
                final preferredWidth = scale.scale(120);
                final columns =
                    ((bounds.maxWidth + gap) / (preferredWidth + gap))
                        .floor()
                        .clamp(1, count);
                final width = math.min(
                  preferredWidth,
                  (bounds.maxWidth - (columns - 1) * gap) / columns,
                );
                final height = math.max(
                  design.profile.touch ? 44.0 : 36.0,
                  scale.scale(20) + 16,
                );
                final actions = <Widget>[
                  KTextAction.icon(
                    key: const Key('generate-password'),
                    style: kTonalActionStyle(
                      context,
                      design.navigationSelection,
                      design.onNavigationSelection,
                    ),
                    onPressed:
                        canChange &&
                            !lengthChanging &&
                            (phraseMode || (classes != 0 && validExclusion))
                        ? generatePreview
                        : null,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('重新生成'),
                  ),
                  if (widget.copy != null)
                    widget.showUseAction
                        ? KTextAction.icon(
                            key: copyKey,
                            style: kTonalActionStyle(context, mint, mintInk),
                            onPressed: candidateReady ? copyPreview : null,
                            icon: copyIcon,
                            label: copyLabel,
                          )
                        : KPrimaryAction.icon(
                            key: copyKey,
                            style: primaryStyle,
                            onPressed: candidateReady ? copyPreview : null,
                            icon: copyIcon,
                            label: copyLabel,
                          ),
                  if (widget.showUseAction)
                    KPrimaryAction(
                      key: const Key('use-generated-password'),
                      style: primaryStyle,
                      onPressed: candidateReady
                          ? () {
                              widget.onGenerated(preview!.value);
                              closePreview();
                            }
                          : null,
                      child: const Text('填入密码字段'),
                    ),
                ];
                return Wrap(
                  alignment: WrapAlignment.end,
                  spacing: gap,
                  runSpacing: 6,
                  children: [
                    for (final action in actions)
                      SizedBox(width: width, height: height, child: action),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
