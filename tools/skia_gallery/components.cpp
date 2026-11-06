#include "components.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <string>

#include "include/core/SkFont.h"
#include "include/core/SkFontMgr.h"
#include "include/core/SkPaint.h"
#include "include/core/SkPath.h"
#include "include/core/SkRRect.h"
#include "include/ports/SkFontMgr_mac_ct.h"

namespace keeplune::gallery::ui {

constexpr Color rgb(unsigned value) { return SkColorSetRGB((value >> 16) & 255, (value >> 8) & 255, value & 255); }

Palette palette(bool dark) {
  if (dark) return {rgb(0x181818), rgb(0x222222), rgb(0xe7e7e7), rgb(0xb0b0b0),
                    rgb(0x424242), rgb(0xb8cde3), rgb(0x172b40), rgb(0xa6cebf),
                    rgb(0x193a31), rgb(0xedbc99), rgb(0x482a17), rgb(0x30465c),
                    rgb(0x294b41), rgb(0xdcece5), rgb(0xffb4ab)};
  return {rgb(0xf5f6f8), SK_ColorWHITE, rgb(0x242424), rgb(0x666666),
          rgb(0xe3e3e3), rgb(0x354c63), SK_ColorWHITE, rgb(0x346157),
          SK_ColorWHITE, rgb(0x805437), SK_ColorWHITE, rgb(0xd9e8fa),
          rgb(0xdcece5), rgb(0x244d42), rgb(0x93000a)};
}

void box(SkCanvas& c, SkRect r, float radius, Color color) {
  SkPaint p; p.setColor(color); p.setAntiAlias(true);
  c.drawRRect(SkRRect::MakeRectXY(r, radius, radius), p);
}

void stroke(SkCanvas& c, SkRect r, float radius, Color color) {
  SkPaint p; p.setColor(color); p.setAntiAlias(true); p.setStyle(SkPaint::kStroke_Style); p.setStrokeWidth(1);
  c.drawRRect(SkRRect::MakeRectXY(r, radius, radius), p);
}

void label(SkCanvas& c, const char* value, float x, float baseline, float size, Color color, bool bold) {
  static auto manager = SkFontMgr_New_CoreText(nullptr);
  auto face = manager->matchFamilyStyle("PingFang SC", bold ? SkFontStyle::Bold() : SkFontStyle::Normal());
  SkFont font(face, size);
  font.setEdging(SkFont::Edging::kAntiAlias);
  SkPaint p; p.setColor(color); p.setAntiAlias(true);
  c.drawString(value, x, baseline, font, p);
}

void centeredLabel(SkCanvas& c, const char* value, float centerX, float baseline, float size,
                   Color color, bool bold) {
  static auto manager = SkFontMgr_New_CoreText(nullptr);
  auto face = manager->matchFamilyStyle("PingFang SC", bold ? SkFontStyle::Bold() : SkFontStyle::Normal());
  SkFont font(face, size);
  const float width = font.measureText(value, std::strlen(value), SkTextEncoding::kUTF8);
  label(c, value, centerX - width / 2, baseline, size, color, bold);
}

void circle(SkCanvas& c, float x, float y, float radius, Color color) {
  SkPaint p; p.setColor(color); p.setAntiAlias(true);
  c.drawCircle(x, y, radius, p);
}

void line(SkCanvas& c, float x1, float y1, float x2, float y2, Color color, float width) {
  SkPaint p; p.setColor(color); p.setAntiAlias(true); p.setStrokeWidth(width); p.setStrokeCap(SkPaint::kRound_Cap);
  c.drawLine(x1, y1, x2, y2, p);
}

void categoryGlyph(SkCanvas& c, int kind, float x, float y, Color ink) {
  if (kind == 0) { // filled folder
    box(c, SkRect::MakeXYWH(x - 12, y - 7, 24, 16), 3, ink);
    box(c, SkRect::MakeXYWH(x - 11, y - 11, 10, 6), 2, ink);
  } else if (kind == 1) { // filled key
    circle(c, x - 6, y - 4, 6, ink);
    circle(c, x - 6, y - 4, 2, kind == 1 ? (ink == SK_ColorWHITE ? rgb(0x346157) : rgb(0x193a31)) : ink);
    line(c, x - 1, y, x + 10, y + 11, ink, 5);
    line(c, x + 7, y + 8, x + 12, y + 4, ink, 4);
  } else { // filled settings mark
    circle(c, x, y, 10, ink);
    circle(c, x, y, 3, ink == SK_ColorWHITE ? rgb(0x805437) : rgb(0x482a17));
  }
}

void button(SkCanvas& c, SkRect r, const char* title, Color fill, Color foreground, bool outline) {
  box(c, r, 10, fill);
  if (outline) stroke(c, r, 10, foreground);
  centeredLabel(c, title, r.centerX(), r.centerY() + 5, 14, foreground, true);
}

void avatar(SkCanvas& c, float x, float y, const char* initials, const Palette& p, float size) {
  box(c, SkRect::MakeXYWH(x, y, size, size), size * .25f, p.avatar);
  label(c, initials, x + 9, y + size * .65f, size * .34f, p.onAvatar, true);
}

} // namespace keeplune::gallery::ui
