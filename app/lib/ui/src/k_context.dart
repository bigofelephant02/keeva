import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// 输入方式：决定控件高度、命中区与字号，与窗口宽度无关。
enum KInput { pointer, touch }

/// 组件读取 token 的唯一入口。
class KUi {
  KUi._(this.context, this._input, this._theme, this._tokens);

  factory KUi.of(BuildContext context) {
    final theme = Theme.of(context);
    final input = switch (theme.platform) {
      TargetPlatform.iOS ||
      TargetPlatform.android ||
      TargetPlatform.fuchsia => KInput.touch,
      _ => KInput.pointer,
    };
    return KUi._(context, input, theme, theme.extension<KeevaTokens>()!);
  }

  final BuildContext context;
  final KInput _input;
  final ThemeData _theme;
  final KeevaTokens _tokens;

  KColors get colors => _tokens.colors;
  KIconPack get iconPack => _tokens.iconPack;
  bool get liquid => _tokens.surfaceMaterial == KSurfaceMaterial.liquid;
  bool get dark => _theme.brightness == Brightness.dark;
  Color buttonShadow(Color accent) => dark ? colors.shadowNeutral : accent;
  KLiquidTone get liquidTone => _theme.brightness == Brightness.light
      ? KLiquidTone.light
      : KLiquidTone.dark;
  Color get liquidRim =>
      colors.highlight.withValues(alpha: liquidTone.rimAlpha);
  Color get liquidSheen =>
      colors.highlight.withValues(alpha: liquidTone.sheenAlpha);
  Color get liquidRimBottom =>
      colors.highlight.withValues(alpha: liquidTone.rimBottomAlpha);
  Color get liquidCardBottomSheen =>
      colors.highlight.withValues(alpha: liquidTone.cardBottomSheenAlpha);

  Color _workspaceHighlight(double alpha) =>
      colors.workspaceHighlight.withValues(alpha: alpha);
  Color get workspaceRim => _workspaceHighlight(liquidTone.workspaceRimAlpha);
  Color get workspaceRimBottom =>
      _workspaceHighlight(liquidTone.rimBottomAlpha);
  Color get workspaceSheen =>
      _workspaceHighlight(liquidTone.workspaceSheenAlpha);

  bool get touch => _input == KInput.touch;
  KControlMetrics get metrics =>
      touch ? KControlMetrics.touch : KControlMetrics.pointer;
  KTypeScale get type => touch ? KTypeScale.touch : KTypeScale.pointer;
  KTypeRole get settingsRowTitle => touch
      ? KTypeRole(
          type.rowTitle.size,
          type.rowTitle.line,
          KTypeTokens.settingsRowTitle.weight,
        )
      : KTypeTokens.settingsRowTitle;

  TextStyle style(KTypeRole role, {Color? color}) {
    final base = _theme.textTheme.bodyMedium;
    return TextStyle(
      fontFamily: base?.fontFamily,
      fontFamilyFallback: base?.fontFamilyFallback,
      fontSize: role.size,
      height: role.line / role.size,
      fontWeight: role.weight,
      leadingDistribution: TextLeadingDistribution.even,
      color: color ?? colors.onSurface,
    );
  }

  /// 让密码和纯文本附件保持等宽，缺少字体时回到应用正文。
  TextStyle monospace(KTypeRole role) {
    final base = _theme.textTheme.bodyMedium;
    final family = switch (_theme.platform) {
      TargetPlatform.macOS || TargetPlatform.iOS => 'Menlo',
      TargetPlatform.windows => 'Consolas',
      _ => 'monospace',
    };
    return TextStyle(
      fontFamily: family,
      fontFamilyFallback: [?base?.fontFamily, ...?base?.fontFamilyFallback],
      fontSize: role.size,
      height: role.line / role.size,
      fontWeight: role.weight,
      leadingDistribution: TextLeadingDistribution.even,
      color: colors.onSurface,
    );
  }

  double line(KTypeRole role) =>
      MediaQuery.textScalerOf(context).scale(role.size) * role.line / role.size;

  /// 字段高度：输入框与表单主按钮共用，任何缩放下等高。
  double get fieldExtent {
    final content =
        line(type.body) + 2 * metrics.fieldPadV + 2 * KStroke.border;
    return content > metrics.field ? content : metrics.field;
  }

  /// 行内、工具栏、弹窗按钮的高度。
  double get actionExtent {
    final content = line(type.control) + 2 * metrics.buttonPadV;
    return content > metrics.target ? content : metrics.target;
  }

  EdgeInsets get settingsRowPadding => EdgeInsets.symmetric(
    horizontal: touch ? KSpace.lg : KSpace.md,
    vertical: touch ? KSpace.sm : KSpace.xs,
  );

  Color get disabled =>
      Color.lerp(colors.surface, colors.onSurface, KStateOpacity.disabled)!;

  Color overlay(
    Color base,
    Color foreground, {
    required bool hovered,
    required bool pressed,
  }) {
    final alpha = pressed
        ? KStateOpacity.pressed
        : hovered
        ? (dark ? KStateOpacity.hoverDark : KStateOpacity.hover)
        : 0.0;
    if (alpha == 0) return base;
    return Color.alphaBlend(foreground.withValues(alpha: alpha), base);
  }
}
