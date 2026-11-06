import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

enum _Role { primary, neutral, tonal, quiet, destructive }

class ButtonDraft extends StatefulWidget {
  const ButtonDraft({super.key});

  @override
  State<ButtonDraft> createState() => _ButtonDraftState();
}

class _ButtonDraftState extends State<ButtonDraft> {
  bool saving = false;

  Future<void> save() async {
    setState(() => saving = true);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted) setState(() => saving = false);
  }

  Widget action(
    KDesign design,
    String label,
    _Role role, {
    VoidCallback? onPressed,
    bool busy = false,
  }) {
    final (fill, ink) = switch (role) {
      _Role.primary => (design.actionFill, design.onAccent),
      _Role.neutral => (design.navigation, design.text),
      _Role.tonal => (design.secondaryContainer, design.onSecondaryContainer),
      _Role.quiet => (Colors.transparent, design.accent),
      _Role.destructive => (design.dangerContainer, design.onDangerContainer),
    };
    return KTextAction(
      onPressed: busy ? null : onPressed,
      style: ButtonStyle(
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: WidgetStatePropertyAll(
          Size(design.metrics.buttonMinWidth, design.metrics.target),
        ),
        textStyle: WidgetStatePropertyAll(design.typography.control),
        padding: WidgetStatePropertyAll(design.metrics.buttonPadding),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.control),
          ),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled) && !busy
              ? design.disabled
              : ink,
        ),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled) && !busy) {
            return design.navigation;
          }
          if (states.contains(WidgetState.hovered) && role == _Role.quiet) {
            return design.navigation;
          }
          return fill;
        }),
      ),
      child: Semantics(
        label: busy ? '$label，正在处理' : null,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Visibility(
              visible: !busy,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Text(label, textAlign: TextAlign.center),
            ),
            if (busy)
              ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: ink),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return Theme(
      data: design.theme(),
      child: Material(
        color: design.surface,
        child: ListView(
          padding: EdgeInsets.all(design.metrics.pageInset),
          children: [
            Text('当前共享按钮', style: design.typography.section),
            const SizedBox(height: 8),
            Text(
              '产品页面目前使用的 KButton。',
              style: design.typography.caption.copyWith(
                color: design.secondary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                KButton('取消', onPressed: () {}),
                KButton('保存', kind: KButtonKind.primary, onPressed: () {}),
                KButton('选择文件', kind: KButtonKind.tonal, onPressed: () {}),
                KButton('永久删除', kind: KButtonKind.danger, onPressed: () {}),
              ],
            ),
            const SizedBox(height: 28),
            Text('色彩候选', style: design.typography.section),
            const SizedBox(height: 8),
            Text(
              '沿用上方按钮的最小尺寸、内距和圆角，单独比较配色。',
              style: design.typography.caption.copyWith(
                color: design.secondary,
              ),
            ),
            const SizedBox(height: 24),
            Text('表单操作', style: design.typography.section),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                action(design, '取消', _Role.neutral, onPressed: () {}),
                action(
                  design,
                  '保存',
                  _Role.primary,
                  onPressed: save,
                  busy: saving,
                ),
              ],
            ),
            const SizedBox(height: 28),
            Text('其他操作', style: design.typography.section),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                action(design, '选择文件', _Role.tonal, onPressed: () {}),
                action(design, '查看详情', _Role.quiet, onPressed: () {}),
                action(design, '永久删除', _Role.destructive, onPressed: () {}),
              ],
            ),
            const SizedBox(height: 28),
            Text('状态与长文案', style: design.typography.section),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                action(design, '不可用', _Role.neutral),
                action(design, '选择另一个密码库文件', _Role.neutral, onPressed: () {}),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '点「保存」预览加载。Tab 切换焦点。',
              style: design.typography.caption.copyWith(
                color: design.secondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
