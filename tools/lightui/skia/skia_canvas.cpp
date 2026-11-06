#include "skia_canvas.h"
#include "include/core/SkFont.h"
#include "include/core/SkPaint.h"
#include "include/core/SkRect.h"
namespace lightui {
void SkiaCanvas::clear(uint32_t color){canvas_.clear(color);}
void SkiaCanvas::pushClip(Rect r){canvas_.save();canvas_.clipRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h));}
void SkiaCanvas::popClip(){canvas_.restore();}
void SkiaCanvas::rect(Rect r,uint32_t color){SkPaint p;p.setColor(color);canvas_.drawRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h),p);}
void SkiaCanvas::roundRect(Rect r,float radius,uint32_t color){SkPaint p;p.setAntiAlias(true);p.setColor(color);canvas_.drawRoundRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h),radius,radius,p);}
void SkiaCanvas::text(const std::string& value,float x,float baseline,float size,uint32_t color){SkFont font(face_,size);font.setEdging(SkFont::Edging::kAntiAlias);SkPaint p;p.setAntiAlias(true);p.setColor(color);canvas_.drawString(value.c_str(),x,baseline,font,p);}
}
