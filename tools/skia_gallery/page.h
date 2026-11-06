#pragma once

#include "include/core/SkCanvas.h"

namespace keeplune::gallery {

struct State {
  bool dark = false;
  bool saved = false;
  int selected = 0;
  int category = 0;
};

struct Layout {
  float contentX;
  float contentWidth;
  float searchY;
  float passwordY;
  float listY;
};

Layout layout(float width);

class Page {
public:
  const State& state() const { return state_; }
  void draw(SkCanvas& canvas, float width, float height) const;
  bool click(float x, float y, float width);
private:
  State state_;
};

} // namespace keeplune::gallery
