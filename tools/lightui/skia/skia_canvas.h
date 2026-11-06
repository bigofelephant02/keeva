#pragma once
#include "../core/ui.h"
#include "include/core/SkCanvas.h"
#include "include/core/SkTypeface.h"
namespace lightui {
class SkiaCanvas final : public Canvas {
public:
  SkiaCanvas(SkCanvas& canvas,sk_sp<SkTypeface> face):canvas_(canvas),face_(std::move(face)){}
  void clear(uint32_t color) override;
  void pushClip(Rect r) override;
  void popClip() override;
  void rect(Rect r,uint32_t color) override;
  void roundRect(Rect r,float radius,uint32_t color) override;
  void text(const std::string& value,float x,float baseline,float size,uint32_t color) override;
private: SkCanvas& canvas_;sk_sp<SkTypeface> face_;
};
}
