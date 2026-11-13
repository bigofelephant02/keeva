import 'package:keeplune_ui/keeplune_ui.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  int length = 24, classes = 15, words = 6, request = 0;
  String separator = '-';
  bool excludeSimilar = true, busy = false, phraseMode = false;
  GeneratedPassword? preview;
  String? error;
  bool copiedPreview = false;
  Timer? regeneration;
  bool get validExclusion => excludedController.text.runes.every(
    (rune) => rune >= 0x20 && rune <= 0x7e,
  );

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
              ? (phraseMode ? '请选择 6 至 12 个单词' : '排除字符后没有可用的字符，请调整选项')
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
      ? SingleChildScrollView(primary: false, child: _panel(context))
      : OverlayPortal.overlayChildLayoutBuilder(
          controller: portal,
          overlayChildBuilder: (overlayContext, layout) {
            // The surrounding Scaffold already consumed the keyboard inset.
            // The overlay still occupies the full Flutter view.
            final media = MediaQueryData.fromView(View.of(overlayContext));
            final anchor = MatrixUtils.transformRect(
              layout.childPaintTransform,
              Offset.zero & layout.childSize,
            );
            const margin = 8.0;
            final left = media.padding.left + margin;
            final right =
                layout.overlaySize.width - media.padding.right - margin;
            final top = media.padding.top + margin;
            final bottom =
                layout.overlaySize.height -
                math.max(media.padding.bottom, media.viewInsets.bottom) -
                margin;
            final width = math.min(340.0, right - left);
            final viewportHeight = bottom - top;
            if (width <= 0 || viewportHeight <= 0) {
              return const SizedBox.shrink();
            }
            final aboveEdge = (anchor.top - margin).clamp(top, bottom);
            final belowEdge = (anchor.bottom + margin).clamp(top, bottom);
            final below = bottom - belowEdge;
            final above = aboveEdge - top;
            final detached = math.max(above, below) < 180;
            final showAbove = !detached && below < 330 && above > below;
            final height = math.min(
              440.0,
              detached ? viewportHeight : (showAbove ? above : below),
            );
            final panelLeft = anchor.left.clamp(left, right - width);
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
                    ),
                  ),
                  Positioned(
                    left: panelLeft,
                    top: detached
                        ? top
                        : showAbove
                        ? null
                        : belowEdge,
                    bottom: showAbove
                        ? layout.overlaySize.height - aboveEdge
                        : null,
                    child: Material(
                      key: const Key('generator-popover'),
                      elevation: 8,
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: width,
                          maxHeight: height,
                        ),
                        child: SingleChildScrollView(
                          primary: false,
                          child: _panel(context),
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
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.disabled)
                      ? null
                      : KDesign.of(context).palette[KColorRole.workspaceMint],
                ),
                foregroundColor: WidgetStatePropertyAll(
                  KDesign.of(context).palette[KColorRole.onWorkspaceMint],
                ),
              ),
              icon: const KEntryGlyphIcon(
                glyph: KEntryGlyph.login,
                withPlus: true,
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
        maxLength: 96,
        enabled: !busy && widget.enabled,
        decoration: const InputDecoration(hintText: '例如 @#%', counterText: ''),
        onChanged: (_) => updateOptions(() {}),
      ),
    ],
  );

  List<Widget> _candidate(BuildContext context) => [
    if (preview case final value?) ...[
      const SizedBox(height: 8),
      const Text('候选密码'),
      const SizedBox(height: 4),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 100),
        child: SingleChildScrollView(
          primary: false,
          child: Container(
            width: double.infinity,
            decoration: widget.showUseAction
                ? null
                : BoxDecoration(
                    color: KDesign.of(context).background,
                    borderRadius: BorderRadius.circular(KRadius.control),
                    border: Border.all(color: KDesign.of(context).separator),
                  ),
            padding: widget.showUseAction
                ? null
                : const EdgeInsets.all(KSpace.sm),
            child: SelectableText(
              value.value,
              key: const Key('generated-preview'),
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Semantics(
        liveRegion: true,
        child: Text(
          value.entropyBits < 50
              ? '随机性下界：${value.entropyBits} 位。建议增加长度或可选范围；修改后估计不适用。'
              : '随机性下界：${value.entropyBits} 位。按当前生成设置估算，修改后不适用。',
          key: const Key('generated-entropy-hint'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  ];

  Widget _panel(BuildContext context) {
    final design = KDesign.of(context);
    final blue = design.palette[KColorRole.onWorkspaceSky];
    final onBlue = design.dark ? design.background : design.surface;
    final primaryStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.disabled) ? design.navigation : blue,
      ),
      foregroundColor: WidgetStatePropertyAll(onBlue),
    );
    return SizedBox(
      width: 340,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '生成密码',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (!widget.showUseAction)
                  KIconButton(
                    key: const Key('cancel-generated-password'),
                    tooltip: '关闭密码生成器',
                    onPressed: closePreview,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            KSegmentedChoice<bool>(
              key: const Key('generator-mode'),
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? design.navigationSelection
                      : design.navigation,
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
              onSelectionChanged: busy || !widget.enabled
                  ? null
                  : (selection) => updateOptions(() {
                      phraseMode = selection.single;
                      preview = null;
                      error = null;
                    }),
            ),
            const SizedBox(height: 12),
            if (!widget.showUseAction) ..._candidate(context),
            if (phraseMode)
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('单词数量'),
                  KChoice<int>(
                    key: const Key('generator-words'),
                    value: words,
                    items: [
                      for (var n = 6; n <= 12; n++)
                        DropdownMenuItem(value: n, child: Text('$n 个单词')),
                    ],
                    onChanged: busy || !widget.enabled
                        ? null
                        : (value) => updateOptions(() {
                            words = value!;
                            preview = null;
                          }),
                  ),
                  if (!widget.showUseAction) ...[
                    const Text('分隔符'),
                    KChoice<String>(
                      key: const Key('generator-separator'),
                      value: separator,
                      items: const [
                        DropdownMenuItem(value: '-', child: Text('连字符 -')),
                        DropdownMenuItem(value: '.', child: Text('圆点 .')),
                        DropdownMenuItem(value: ' ', child: Text('空格')),
                      ],
                      onChanged: busy || !widget.enabled
                          ? null
                          : (value) => updateOptions(() => separator = value!),
                    ),
                  ],
                ],
              ),
            if (!phraseMode) ...[
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('长度'),
                  KChoice<int>(
                    key: const Key('generator-length'),
                    value: length,
                    items: [
                      for (var n = 8; n <= 128; n++)
                        DropdownMenuItem(value: n, child: Text('$n 个字符')),
                    ],
                    onChanged: busy || !widget.enabled
                        ? null
                        : (value) => updateOptions(() {
                            length = value!;
                            preview = null;
                          }),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final option in {
                    1: '大写字母',
                    2: '小写字母',
                    4: '数字',
                    8: '符号',
                  }.entries)
                    FilterChip(
                      label: Text(option.value),
                      selectedColor: design.navigationSelection,
                      backgroundColor: design.navigation,
                      disabledColor: design.navigation,
                      checkmarkColor: design.onNavigationSelection,
                      labelStyle: design.typography.control.copyWith(
                        color: design.text,
                      ),
                      selected: classes & option.key != 0,
                      onSelected: busy || !widget.enabled
                          ? null
                          : (selected) => updateOptions(() {
                              classes = selected
                                  ? classes | option.key
                                  : classes & ~option.key;
                              preview = null;
                              error = null;
                            }),
                    ),
                ],
              ),
              if (widget.showUseAction)
                _exclusionOptions()
              else
                KDisclosure(
                  key: const Key('generator-exclusion-options'),
                  controller: exclusions,
                  title: const Text('字符排除'),
                  tilePadding: EdgeInsets.zero,
                  dense: true,
                  children: [_exclusionOptions()],
                ),
            ],
            if (!phraseMode && classes == 0) const Text('请至少选择一种字符类型'),
            if (!phraseMode && !validExclusion) const Text('请使用英文键盘字符'),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (busy) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (widget.showUseAction) ..._candidate(context),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (widget.showUseAction)
                  KTextAction(
                    key: const Key('cancel-generated-password'),
                    onPressed: closePreview,
                    child: const Text('取消'),
                  ),
                KTextAction.icon(
                  key: const Key('generate-password'),
                  style: kTonalActionStyle(
                    context,
                    KDesign.of(context).navigationSelection,
                    KDesign.of(context).onNavigationSelection,
                  ),
                  onPressed:
                      busy ||
                          !widget.enabled ||
                          (!phraseMode && (classes == 0 || !validExclusion))
                      ? null
                      : generatePreview,
                  icon: const Icon(Icons.refresh),
                  label: Text(preview == null ? '生成' : '重新生成'),
                ),
                if (!widget.showUseAction && widget.copy != null)
                  KPrimaryAction(
                    key: const Key('copy-generated-password'),
                    style: primaryStyle,
                    onPressed: widget.enabled && !busy && preview != null
                        ? copyPreview
                        : null,
                    child: Text(copiedPreview ? '已复制' : '复制密码'),
                  )
                else if (preview != null && widget.copy != null)
                  KTextAction(
                    key: const Key('copy-generated-password'),
                    style: kTonalActionStyle(
                      context,
                      KDesign.of(context).palette[KColorRole.workspaceMint],
                      KDesign.of(context).palette[KColorRole.onWorkspaceMint],
                    ),
                    onPressed: widget.enabled && !busy ? copyPreview : null,
                    child: Text(copiedPreview ? '已复制' : '复制密码'),
                  ),
                if (widget.showUseAction)
                  KPrimaryAction(
                    key: const Key('use-generated-password'),
                    style: primaryStyle,
                    onPressed: preview == null || busy || !widget.enabled
                        ? null
                        : () {
                            final value = preview!.value;
                            widget.onGenerated(value);
                            preview = null;
                            closePreview();
                          },
                    child: const Text('使用此密码'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
