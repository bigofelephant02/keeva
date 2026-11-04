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
        textStyle: WidgetStatePropertyAll(
          design.typography.control.copyWith(fontWeight: FontWeight.w500),
        ),
        padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(
            horizontal: design.profile == KProfile.desktop ? 16 : 20,
            vertical: 8,
          ),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
        ),
        foregroundColor: WidgetStatePropertyAll(ink),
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
    final current = KDesign.of(context);
    final design = KDesign(
      profile: current.profile,
      brightness: current.brightness,
      typographyPlatform: current.typographyPlatform,
      highContrast: current.highContrast,
      sourceColor: const Color(0xff52677e),
    );
    return Theme(
      data: design.theme(),
      child: Material(
        color: design.surface,
        child: ListView(
          padding: EdgeInsets.all(design.metrics.pageInset),
          children: [
            Text('石板蓝', style: design.typography.title),
            const SizedBox(height: 8),
            Text(
              '主要操作用深色实底，取消回到中性色。辅助操作和危险操作各有自己的色组。',
              style: design.typography.body.copyWith(color: design.secondary),
            ),
            const SizedBox(height: 28),
            Text('表单操作', style: design.typography.section),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                action(design, '取消', _Role.neutral, onPressed: () {}),
                action(
                  design,
                  '保存修改',
                  _Role.primary,
                  onPressed: save,
                  busy: saving,
                ),
              ],
            ),
            const SizedBox(height: 28),
            Text('辅助与危险操作', style: design.typography.section),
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
                action(design, '暂不可用', _Role.neutral),
                action(design, '选择另一个密码库文件', _Role.neutral, onPressed: () {}),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '点击「保存修改」查看加载状态，按 Tab 查看键盘焦点。',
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
