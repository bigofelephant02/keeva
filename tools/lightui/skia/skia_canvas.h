#pragma once
#include "../core/ui.h"
#include "include/core/SkCanvas.h"
#include "include/core/SkTypeface.h"
namespace lightui {
class SkiaCanvas final : public Canvas {
public:
  SkiaCanvas(SkCanvas& canvas,sk_sp<SkTypeface> face,std::string assets="assets"):canvas_(canvas),face_(std::move(face)),assets_(std::move(assets)){}
  void clear(uint32_t color) override;
  void pushClip(Rect r) override;
  void popClip() override;
  void rect(Rect r,uint32_t color) override;
  void roundRect(Rect r,float radius,uint32_t color) override;
  float measureText(const std::string& value,float size) override;
  void image(const std::string& name,Rect r) override;
  void text(const std::string& value,float x,float baseline,float size,uint32_t color) override;
private: SkCanvas& canvas_;sk_sp<SkTypeface> face_;std::string assets_;
};
}
