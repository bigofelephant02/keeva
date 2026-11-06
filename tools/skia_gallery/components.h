#pragma once

#include "include/core/SkCanvas.h"
#include "include/core/SkColor.h"
#include "include/core/SkRect.h"

namespace keeplune::gallery::ui {

using Color = SkColor;
struct Palette {
  Color background, surface, text, secondary, line, primary, onPrimary;
  Color secondaryFill, onSecondary, tertiaryFill, onTertiary, selected, avatar, onAvatar, danger;
};
Palette palette(bool dark);
void box(SkCanvas& canvas, SkRect bounds, float radius, Color color);
void stroke(SkCanvas& canvas, SkRect bounds, float radius, Color color);
void label(SkCanvas& canvas, const char* text, float x, float baseline, float size, Color color, bool bold = false);
void centeredLabel(SkCanvas& canvas, const char* text, float centerX, float baseline, float size,
                   Color color, bool bold = false);
void circle(SkCanvas& canvas, float x, float y, float radius, Color color);
void line(SkCanvas& canvas, float x1, float y1, float x2, float y2, Color color, float width = 2);
void categoryGlyph(SkCanvas& canvas, int kind, float x, float y, Color ink);
void button(SkCanvas& canvas, SkRect bounds, const char* title, Color fill, Color foreground, bool outline = false);
void avatar(SkCanvas& canvas, float x, float y, const char* initials, const Palette& palette, float size = 40);

} // namespace keeplune::gallery::ui
