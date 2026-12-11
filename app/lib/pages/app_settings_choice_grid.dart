import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// Single-pass equal-height row layout for settings option grids without [IntrinsicHeight].
class EqualChoiceRow extends MultiChildRenderObjectWidget {
  const EqualChoiceRow({
    super.key,
    required this.columns,
    required this.spacing,
    required this.textDirection,
    required super.children,
  });

  final int columns;
  final double spacing;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderEqualChoiceRow(columns, spacing, textDirection);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderEqualChoiceRow renderObject,
  ) => renderObject
    ..columns = columns
    ..spacing = spacing
    ..textDirection = textDirection;
}

class _EqualChoiceRowParentData extends ContainerBoxParentData<RenderBox> {}

/// Render box laying out choice grid rows at uniform width and height in one pass.
class RenderEqualChoiceRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _EqualChoiceRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _EqualChoiceRowParentData> {
  RenderEqualChoiceRow(this._columns, this._spacing, this._textDirection);

  int _columns;
  double _spacing;
  TextDirection _textDirection;

  set columns(int v) {
    if (_columns != v) {
      _columns = v;
      markNeedsLayout();
    }
  }

  set spacing(double v) {
    if (_spacing != v) {
      _spacing = v;
      markNeedsLayout();
    }
  }

  set textDirection(TextDirection v) {
    if (_textDirection != v) {
      _textDirection = v;
      markNeedsLayout();
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _EqualChoiceRowParentData) {
      child.parentData = _EqualChoiceRowParentData();
    }
  }

  int get _slotCount => math.max(1, math.max(_columns, childCount));

  double _itemWidthFor(double totalWidth) =>
      math.max(0.0, (totalWidth - _spacing * (_slotCount - 1)) / _slotCount);

  double _maxChild(double Function(RenderBox) measure) {
    var best = 0.0;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      best = math.max(best, measure(c));
    }
    return best;
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _maxChild((c) => c.getMinIntrinsicWidth(height)) * _slotCount +
      _spacing * (_slotCount - 1);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _maxChild((c) => c.getMaxIntrinsicWidth(height)) * _slotCount +
      _spacing * (_slotCount - 1);

  @override
  double computeMinIntrinsicHeight(double width) => _maxChild(
    (c) => c.getMinIntrinsicHeight(
      width.isFinite ? _itemWidthFor(width) : double.infinity,
    ),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _maxChild(
    (c) => c.getMaxIntrinsicHeight(
      width.isFinite ? _itemWidthFor(width) : double.infinity,
    ),
  );

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void performLayout() {
    if (childCount == 0) {
      size = constraints.constrain(Size.zero);
      return;
    }
    final bounded = constraints.hasBoundedWidth;
    final totalWidth = bounded
        ? constraints.maxWidth
        : math.max(
            constraints.minWidth,
            computeMaxIntrinsicWidth(constraints.maxHeight),
          );
    final itemWidth = _itemWidthFor(totalWidth);
    final passOne = BoxConstraints(
      minWidth: itemWidth,
      maxWidth: itemWidth,
      minHeight: constraints.minHeight,
      maxHeight: constraints.maxHeight,
    );
    final maxHeight = _maxChild((c) {
      c.layout(passOne, parentUsesSize: true);
      return c.size.height;
    });
    final rowHeight = constraints.constrainHeight(maxHeight);
    final tight = BoxConstraints.tightFor(width: itemWidth, height: rowHeight);
    for (var c = firstChild; c != null; c = childAfter(c)) {
      if (c.size.height != rowHeight) c.layout(tight, parentUsesSize: true);
    }
    size = Size(constraints.constrainWidth(totalWidth), rowHeight);
    var x = _textDirection == TextDirection.ltr ? 0.0 : size.width;
    for (var c = firstChild; c != null; c = childAfter(c)) {
      final data = c.parentData! as _EqualChoiceRowParentData;
      if (_textDirection == TextDirection.ltr) {
        data.offset = Offset(x, 0);
        x += itemWidth + _spacing;
      } else {
        x -= itemWidth;
        data.offset = Offset(x, 0);
        x -= _spacing;
      }
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

/// Miniature preview artwork for a theme color palette option.
class PaletteChoicePreview extends StatelessWidget {
  const PaletteChoicePreview({
    super.key,
    required this.colors,
    required this.compact,
  });

  final KColors colors;
  final bool compact;

  Widget _mark(Color color, {double height = KSpace.xs}) => SizedBox(
    height: height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(KRadius.check),
      ),
    ),
  );

  Widget _lineMark(double factor) =>
      FractionallySizedBox(widthFactor: factor, child: _mark(colors.outline));

  Widget _sheetContents() => ColoredBox(
    color: colors.surface,
    child: Padding(
      padding: const EdgeInsets.all(KSpace.settingsPaletteInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: KSpace.xs,
        children: [
          _lineMark(KLayout.settingsPaletteLineFraction),
          Row(
            spacing: KSpace.settingsPaletteSwatchGap,
            children: [
              for (final color in [
                colors.blueC,
                colors.tealC,
                colors.roseC,
                colors.orangeC,
              ])
                Expanded(
                  child: _mark(
                    color,
                    height: KLayout.settingsPaletteSwatchHeight,
                  ),
                ),
            ],
          ),
          _lineMark(KLayout.settingsPaletteLineFraction),
        ],
      ),
    ),
  );

  Widget _compactBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ColoredBox(
        color: colors.container,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.sm,
            vertical: KSpace.settingsPaletteInset,
          ),
          child: Row(
            children: [
              SizedBox(
                width: KControlShared.paletteHeaderDot,
                child: _mark(colors.primary),
              ),
              Expanded(
                child: Center(
                  child: _lineMark(KLayout.settingsPaletteHeaderTitleFraction),
                ),
              ),
              SizedBox(
                width: KControlShared.paletteHeaderEnd,
                child: _mark(colors.outline),
              ),
            ],
          ),
        ),
      ),
      Expanded(child: _sheetContents()),
    ],
  );

  Widget _desktopBody(BuildContext context) => _FractionalSplitRow(
    leadingFraction: KLayout.settingsPaletteRailFraction,
    textDirection: Directionality.of(context),
    leading: ColoredBox(
      color: colors.container,
      child: Padding(
        padding: const EdgeInsets.all(KSpace.settingsPaletteInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: KSpace.xs,
          children: [
            _mark(colors.primary),
            _mark(colors.outline),
            _mark(colors.outline),
          ],
        ),
      ),
    ),
    trailing: _sheetContents(),
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    height: compact
        ? KLayout.settingsPalettePreviewCompactHeight
        : KLayout.settingsPalettePreviewHeight,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: colors.outline),
        borderRadius: BorderRadius.circular(KRadius.chip),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KRadius.chip),
        child: compact ? _compactBody() : _desktopBody(context),
      ),
    ),
  );
}

class _FractionalSplitRow extends MultiChildRenderObjectWidget {
  _FractionalSplitRow({
    required this.leadingFraction,
    required this.textDirection,
    required Widget leading,
    required Widget trailing,
  }) : assert(leadingFraction >= 0 && leadingFraction <= 1),
       super(children: [leading, trailing]);

  final double leadingFraction;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFractionalSplitRow(leadingFraction, textDirection);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFractionalSplitRow renderObject,
  ) => renderObject
    ..leadingFraction = leadingFraction
    ..textDirection = textDirection;
}

class _FractionalSplitParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFractionalSplitRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FractionalSplitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FractionalSplitParentData> {
  _RenderFractionalSplitRow(this._leadingFraction, this._textDirection);

  double _leadingFraction;
  TextDirection _textDirection;

  set leadingFraction(double value) {
    if (_leadingFraction != value) {
      _leadingFraction = value;
      markNeedsLayout();
    }
  }

  set textDirection(TextDirection value) {
    if (_textDirection != value) {
      _textDirection = value;
      markNeedsLayout();
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FractionalSplitParentData) {
      child.parentData = _FractionalSplitParentData();
    }
  }

  (double, double) _splitWidths(double totalWidth) {
    final leading = totalWidth * _leadingFraction;
    return (leading, math.max(0.0, totalWidth - leading));
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final leading = firstChild;
    final trailing = leading == null ? null : childAfter(leading);
    return (leading?.getMinIntrinsicWidth(height) ?? 0.0) +
        (trailing?.getMinIntrinsicWidth(height) ?? 0.0);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final leading = firstChild;
    final trailing = leading == null ? null : childAfter(leading);
    return (leading?.getMaxIntrinsicWidth(height) ?? 0.0) +
        (trailing?.getMaxIntrinsicWidth(height) ?? 0.0);
  }

  double _intrinsicHeight(
    double width,
    double Function(RenderBox, double) measure,
  ) {
    final leading = firstChild;
    final trailing = leading == null ? null : childAfter(leading);
    final (lw, rw) = width.isFinite
        ? _splitWidths(width)
        : (double.infinity, double.infinity);
    return math.max(
      leading == null ? 0.0 : measure(leading, lw),
      trailing == null ? 0.0 : measure(trailing, rw),
    );
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (c, w) => c.getMinIntrinsicHeight(w));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _intrinsicHeight(width, (c, w) => c.getMaxIntrinsicHeight(w));

  @override
  void performLayout() {
    final leading = firstChild;
    final trailing = leading == null ? null : childAfter(leading);
    if (leading == null || trailing == null) {
      size = constraints.constrain(Size.zero);
      return;
    }
    final totalWidth = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : constraints.constrainWidth(
            computeMaxIntrinsicWidth(constraints.maxHeight),
          );
    final (leadingWidth, trailingWidth) = _splitWidths(totalWidth);
    leading.layout(
      BoxConstraints(
        minWidth: leadingWidth,
        maxWidth: leadingWidth,
        minHeight: constraints.minHeight,
        maxHeight: constraints.maxHeight,
      ),
      parentUsesSize: true,
    );
    trailing.layout(
      BoxConstraints(
        minWidth: trailingWidth,
        maxWidth: trailingWidth,
        minHeight: constraints.minHeight,
        maxHeight: constraints.maxHeight,
      ),
      parentUsesSize: true,
    );
    final rowHeight = constraints.constrainHeight(
      math.max(leading.size.height, trailing.size.height),
    );
    if (leading.size.height != rowHeight) {
      leading.layout(
        BoxConstraints.tightFor(width: leadingWidth, height: rowHeight),
        parentUsesSize: true,
      );
    }
    if (trailing.size.height != rowHeight) {
      trailing.layout(
        BoxConstraints.tightFor(width: trailingWidth, height: rowHeight),
        parentUsesSize: true,
      );
    }
    size = Size(constraints.constrainWidth(totalWidth), rowHeight);
    final leadingData = leading.parentData! as _FractionalSplitParentData;
    final trailingData = trailing.parentData! as _FractionalSplitParentData;
    if (_textDirection == TextDirection.ltr) {
      leadingData.offset = Offset.zero;
      trailingData.offset = Offset(leadingWidth, 0);
    } else {
      trailingData.offset = Offset.zero;
      leadingData.offset = Offset(trailingWidth, 0);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
