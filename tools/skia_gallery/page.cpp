#include "page.h"

#include <algorithm>
#include <array>

#include "components.h"

namespace keeplune::gallery {
using namespace ui;

Layout layout(float width) {
  float x = width >= 720 ? 206 : 24;
  return {x, std::max(280.f, width - x - 24), 370, 455, 555};
}

void Page::draw(SkCanvas& c, float width, float height) const {
  const State& state = state_;
  const auto p = palette(state.dark);
  const auto l = layout(width);
  c.clear(p.background);
  if (width >= 720) {
    box(c, SkRect::MakeXYWH(0, 0, 182, height), 0, p.surface);
    label(c, "Keeplune", 24, 43, 18, p.text, true);
    label(c, "Skia 组件实验", 24, 67, 12, p.secondary);
    box(c, SkRect::MakeXYWH(12, 111, 158, 38), 9, p.selected);
    label(c, "组件样板", 28, 136, 14, p.text, true);
    label(c, "独立本地窗口", 28, 184, 12, p.secondary);
  }
  label(c, "组件样板", l.contentX, 53, 25, p.text, true);
  label(c, "布局克制 · 配对色 · 填充分类图形", l.contentX, 78, 13, p.secondary);
  box(c, SkRect::MakeXYWH(width - 120, 25, 96, 34), 9, p.surface);
  label(c, state.dark ? "浅色" : "深色", width - 94, 47, 13, p.text);

  label(c, "分类入口", l.contentX, 120, 15, p.text, true);
  const std::array<const char*, 3> names = {"密码库", "登录信息", "设置"};
  const std::array<Color, 3> fills = {p.primary, p.secondaryFill, p.tertiaryFill};
  const std::array<Color, 3> inks = {p.onPrimary, p.onSecondary, p.onTertiary};
  for (int i = 0; i < 3; ++i) {
    const float x = l.contentX + i * 120;
    if (state.category == i) box(c, SkRect::MakeXYWH(x - 8, 137, 100, 93), 12, p.surface);
    circle(c, x + 20, 170, 22, fills[i]);
    categoryGlyph(c, i, x + 20, 170, inks[i]);
    centeredLabel(c, names[i], x + 20, 215, 13, p.text);
  }

  label(c, "操作层级", l.contentX, 268, 15, p.text, true);
  button(c, SkRect::MakeXYWH(l.contentX, 283, 78, 36), state.saved ? "已保存" : "保存", p.primary, p.onPrimary);
  button(c, SkRect::MakeXYWH(l.contentX + 88, 283, 78, 36), "取消", p.surface, p.text);
  label(c, "永久删除", l.contentX + 186, 306, 14, p.danger);

  label(c, "原生输入 · Skia 边框", l.contentX, l.searchY - 15, 15, p.text, true);
  box(c, SkRect::MakeXYWH(l.contentX, l.searchY, std::min(l.contentWidth, 520.f), 42), 10, p.surface);
  stroke(c, SkRect::MakeXYWH(l.contentX, l.searchY, std::min(l.contentWidth, 520.f), 42), 10, p.secondary);
  circle(c, l.contentX + 21, l.searchY + 20, 6, p.secondary);
  line(c, l.contentX + 26, l.searchY + 25, l.contentX + 32, l.searchY + 31, p.secondary);
  label(c, "密码输入由系统控件负责", l.contentX, l.passwordY - 12, 12, p.secondary);
  box(c, SkRect::MakeXYWH(l.contentX, l.passwordY, std::min(l.contentWidth, 520.f), 42), 10, p.surface);
  stroke(c, SkRect::MakeXYWH(l.contentX, l.passwordY, std::min(l.contentWidth, 520.f), 42), 10, p.secondary);

  label(c, "条目列表", l.contentX, l.listY - 16, 15, p.text, true);
  const std::array<const char*, 3> titles = {"Northwind", "家庭网络", "工作邮箱"};
  const std::array<const char*, 3> accounts = {"design@example.invalid", "home", "work@example.invalid"};
  const std::array<const char*, 3> initials = {"NO", "家庭", "工作"};
  for (int i = 0; i < 3; ++i) {
    const float y = l.listY + i * 62;
    if (y + 60 > height) break;
    box(c, SkRect::MakeXYWH(l.contentX - 8, y, std::min(l.contentWidth, 580.f), 58), 12,
        state.selected == i ? p.selected : p.surface);
    avatar(c, l.contentX + 2, y + 9, initials[i], p);
    label(c, titles[i], l.contentX + 54, y + 26, 15, p.text, true);
    label(c, accounts[i], l.contentX + 54, y + 44, 12, p.secondary);
  }
}

bool Page::click(float x, float y, float width) {
  const Layout l = layout(width);
  if (y >= 25 && y <= 60 && x >= width - 120) {
    state_.dark = !state_.dark;
  } else if (y >= 137 && y <= 230 && x >= l.contentX) {
    const int category = int((x - l.contentX) / 120);
    if (category >= 0 && category < 3) state_.category = category;
  } else if (y >= 283 && y <= 319 && x >= l.contentX && x < l.contentX + 78) {
    state_.saved = !state_.saved;
  } else if (y >= l.listY && y < l.listY + 186 && x >= l.contentX) {
    state_.selected = int((y - l.listY) / 62);
  } else {
    return false;
  }
  return true;
}

} // namespace keeplune::gallery
