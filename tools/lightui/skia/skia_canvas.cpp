#include "skia_canvas.h"
#include "include/core/SkFont.h"
#include "include/core/SkPaint.h"
#include "include/core/SkRect.h"
#include "include/core/SkImage.h"
#include "include/core/SkData.h"
#include <unordered_map>
namespace lightui {
void SkiaCanvas::clear(uint32_t color){canvas_.clear(color);}
void SkiaCanvas::pushClip(Rect r){canvas_.save();canvas_.clipRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h));}
void SkiaCanvas::popClip(){canvas_.restore();}
void SkiaCanvas::rect(Rect r,uint32_t color){SkPaint p;p.setColor(color);canvas_.drawRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h),p);}
void SkiaCanvas::roundRect(Rect r,float radius,uint32_t color){SkPaint p;p.setAntiAlias(true);p.setColor(color);canvas_.drawRoundRect(SkRect::MakeXYWH(r.x,r.y,r.w,r.h),radius,radius,p);}
float SkiaCanvas::measureText(const std::string& value,float size){SkFont font(face_,size);return font.measureText(value.data(),value.size(),SkTextEncoding::kUTF8);}
void SkiaCanvas::image(const std::string& name,Rect r){static std::unordered_map<std::string,sk_sp<SkImage>> cache;auto path=assets_+"/"+name;auto it=cache.find(path);if(it==cache.end()){auto data=SkData::MakeFromFileName(path.c_str());it=cache.emplace(path,data?SkImages::DeferredFromEncodedData(data):nullptr).first;}if(!it->second)return;float side=std::min(r.w,r.h);SkRect dst=SkRect::MakeXYWH(r.x+(r.w-side)/2,r.y+(r.h-side)/2,side,side);SkPaint p;p.setAntiAlias(true);canvas_.drawImageRect(it->second,dst,SkSamplingOptions(SkFilterMode::kLinear,SkMipmapMode::kLinear),&p);}
void SkiaCanvas::text(const std::string& value,float x,float baseline,float size,uint32_t color){SkFont font(face_,size);font.setEdging(SkFont::Edging::kAntiAlias);SkPaint p;p.setAntiAlias(true);p.setColor(color);canvas_.drawString(value.c_str(),x,baseline,font,p);}
}
