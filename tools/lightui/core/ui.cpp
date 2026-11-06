#include "ui.h"
#include <algorithm>
#include <cmath>

namespace lightui {
Theme Theme::dark(){Theme t;t.background=0xff151c29;t.ink=0xffedf2f8;t.muted=0xffb1bed0;t.primary=0xffa8cef6;t.onPrimary=0xff172b43;t.primaryPressed=0xffc0dcf9;t.primaryHover=0xffb5d6f8;t.secondary=0xff344459;t.onSecondary=0xffedf2f8;t.secondaryPressed=0xff465a73;t.secondaryHover=0xff3d5068;t.disabledFill=0xff2a3443;t.disabledInk=0xff8290a3;t.focus=0xffc4ddf8;return t;}
static Rect intersect(Rect a,Rect b) { float x=std::max(a.x,b.x),y=std::max(a.y,b.y); return {x,y,std::max(0.f,std::min(a.x+a.w,b.x+b.w)-x),std::max(0.f,std::min(a.y+a.h,b.y+b.h)-y)}; }
static float fontSize(Role role,float scale){return (role==Role::BrandTitle?28.f:role==Role::SupportingText?15.f:16.f)*scale;}
static float lineHeight(Role role,float scale){return (role==Role::BrandTitle?34.f:role==Role::SupportingText?22.f:22.f)*scale;}
static std::vector<std::string> wrapText(const std::string& value,float width,float size){
  std::vector<std::string> lines;std::string line;float used=0;
  for(size_t i=0;i<value.size();){unsigned char first=static_cast<unsigned char>(value[i]);size_t len=first<0x80?1:first<0xe0?2:first<0xf0?3:4;len=std::min(len,value.size()-i);
    std::string glyph=value.substr(i,len);float advance=(first<0x80?(glyph==" "?.35f:.75f):1.1f)*size;
    if(!line.empty()&&used+advance>width){lines.push_back(line);line.clear();used=0;}
    line+=glyph;used+=advance;i+=len;
  }
  if(!line.empty()||lines.empty())lines.push_back(line);return lines;
}
const Box* Snapshot::find(uint64_t id) const { for(auto& b:boxes) if(b.id==id) return &b; return nullptr; }
const Box* Snapshot::hit(float x,float y) const { for(auto i=boxes.rbegin();i!=boxes.rend();++i) if(i->rect.contains(x,y)&&i->clip.contains(x,y)&&i->focusable&&i->enabled) return &*i; return nullptr; }
std::vector<Semantics> Snapshot::semantics() const {std::vector<Semantics> out;for(const auto& b:boxes)if((b.kind==Kind::Button||b.kind==Kind::Text)&&b.clip.w>0&&b.clip.h>0)out.push_back({b.id,b.text,b.rect,b.kind==Kind::Button,b.enabled});return out;}
void App::setRoot(Node root) { root_=std::move(root);focused_=pressed_=hovered_=activated_=0;scroll_=0;actions_.clear();dirty_=true; }
uint64_t App::takeActivated(){if(actions_.empty())return 0;uint64_t id=actions_.front();actions_.erase(actions_.begin());if(actions_.empty())activated_=0;return id;}
float App::measure(const Node& n,float width,float scale) const {
  if(n.kind==Kind::Text) return std::max(n.minHeight,lineHeight(n.role,scale)*wrapText(n.text,std::max(1.f,width-16),fontSize(n.role,scale)).size()+n.padding*2);
  if(n.kind==Kind::Image) return n.minHeight;
  if(n.kind==Kind::Button) {float size=fontSize(n.role,scale),lh=lineHeight(n.role,scale);if(width-40>n.text.size()*size*1.1f)return std::max(n.minHeight,lh+20);return std::max(n.minHeight,lh*wrapText(n.text,std::max(1.f,width-40),size).size()+20);}
  if(n.kind==Kind::Input||n.kind==Kind::Toggle||n.kind==Kind::Slider) return std::max(n.minHeight,40*scale+n.padding*2);
  if(n.kind==Kind::Spacer) return n.minHeight;
  if(n.kind==Kind::Center) return n.children.empty()?0:measure(n.children.front(),n.maxWidth>0?std::min(width,n.maxWidth):width,scale);
  if(n.kind==Kind::Scroll) return n.minHeight;
  float used=n.padding*2;
  for(size_t i=0;i<n.children.size();++i) {
    float v=measure(n.children[i],std::max(0.f,width-n.padding*2),scale);
    if(n.kind==Kind::Column) used+=v; else used=std::max(used,v+n.padding*2);
  }
  if(n.kind==Kind::Column&&n.children.size()>1) used+=n.gap*(n.children.size()-1);
  return std::max(n.minHeight,used);
}
float App::arrange(const Node& n,Rect a,Rect clip) {
  snapshot_.boxes.push_back({n.id,n.kind,a,intersect(a,clip),n.text,n.focusable,n.role,n.enabled});
  if(n.kind==Kind::Center && !n.children.empty()) {
    const auto& child=n.children.front();
    float width=n.maxWidth>0?std::min(a.w,n.maxWidth):a.w;
    float height=measure(child,width,snapshot_.viewport.textScale);
    arrange(child,{a.x+(a.w-width)/2,a.y+std::max(0.f,(a.h-height)/2),width,height},clip);
  } else if(n.kind==Kind::Scroll) {
    Rect childClip=intersect(a,clip);
    float y=a.y-scroll_;
    for(auto& child:n.children) { float h=measure(child,a.w,snapshot_.viewport.textScale); if(child.kind==Kind::Center) h=std::max(h,a.h); if(y+h>=a.y&&y<=a.y+a.h) arrange(child,{a.x,y,a.w,h},childClip); y+=h+n.gap; }
  } else if(n.kind==Kind::Column) {
    float y=a.y+n.padding;
    float inner=std::max(0.f,a.w-2*n.padding);
    float fixed=0,flex=0;
    for(auto& child:n.children){if(child.flex>0)flex+=child.flex;else fixed+=measure(child,inner,snapshot_.viewport.textScale);}
    float gaps=n.gap*std::max(0,int(n.children.size())-1);
    float available=std::max(0.f,a.h-2*n.padding-gaps-fixed);
    for(auto& child:n.children) { float h=child.flex>0&&flex>0?available*child.flex/flex:measure(child,inner,snapshot_.viewport.textScale);arrange(child,{a.x+n.padding,y,inner,h},clip);y+=h+n.gap; }
  } else if(n.kind==Kind::Row) {
    float inner=std::max(0.f,a.w-2*n.padding-n.gap*std::max(0,int(n.children.size())-1));
    float fixed=0,flex=0;
    for(auto& c:n.children) { if(c.flex>0) flex+=c.flex; else fixed+=c.minWidth; }
    float x=a.x+n.padding;
    for(auto& c:n.children) { float w=c.flex>0&&flex>0?std::max(0.f,inner-fixed)*c.flex/flex:c.minWidth; arrange(c,{x,a.y+n.padding,w,std::max(0.f,a.h-2*n.padding)},clip); x+=w+n.gap; }
  }
  return a.h;
}
const Snapshot& App::layout(Viewport v) {
  snapshot_.viewport=v; snapshot_.boxes.clear(); ++snapshot_.revision;
  Rect area{v.safe.left,v.safe.top,std::max(0.f,v.width-v.safe.left-v.safe.right),std::max(0.f,v.height-v.safe.top-v.safe.bottom)};
  arrange(root_,area,area); dirty_=true; return snapshot_;
}
void App::paint(Canvas& c) const {
  const Theme& theme=theme_; c.clear(theme.background);
  for(auto& b:snapshot_.boxes) {
    if(b.clip.w<=0||b.clip.h<=0) continue;
    c.pushClip(b.clip);
    if(b.kind==Kind::Image) c.image(b.text,b.rect);
    if(b.kind==Kind::Button||b.kind==Kind::Input) { bool primary=b.role==Role::PrimaryAction; auto fill=!b.enabled?theme.disabledFill:primary?(b.id==pressed_?theme.primaryPressed:b.id==hovered_?theme.primaryHover:theme.primary):(b.id==pressed_?theme.secondaryPressed:b.id==hovered_?theme.secondaryHover:theme.secondary); if(b.id==focused_ && b.enabled) c.roundRect({b.rect.x-3,b.rect.y-3,b.rect.w+6,b.rect.h+6},12,theme.focus); c.roundRect(b.rect,10,fill); }
    if(b.kind==Kind::Toggle){c.rect({b.rect.x,b.rect.y+9,22,22},toggled(b.id)?0xff3566cc:0xffbbbbbb);c.text(b.text,b.rect.x+32,b.rect.y+b.rect.h/2+6,16*snapshot_.viewport.textScale,0xff202020);}
    if(b.kind==Kind::Slider){c.text(b.text,b.rect.x+8,b.rect.y+b.rect.h/2+6,16*snapshot_.viewport.textScale,0xff202020);c.rect({b.rect.x+b.rect.w*.5f,b.rect.y+19,b.rect.w*.45f,3},0xffaaaaaa);c.rect({b.rect.x+b.rect.w*(.5f+.45f*sliderValue(b.id)),b.rect.y+11,14,20},0xff3566cc);}
    if(b.kind==Kind::Text||b.kind==Kind::Button) {float size=fontSize(b.role,snapshot_.viewport.textScale),lh=lineHeight(b.role,snapshot_.viewport.textScale);uint32_t color=!b.enabled?theme.disabledInk:b.role==Role::PrimaryAction?theme.onPrimary:b.role==Role::SecondaryAction?theme.onSecondary:b.role==Role::SupportingText?theme.muted:theme.ink;auto lines=wrapText(b.text,std::max(1.f,b.rect.w-(b.kind==Kind::Button?40.f:16.f)),size);float baseline=b.rect.y+(b.rect.h-lh*lines.size())/2+size;for(const auto& line:lines){float width=c.measureText(line,size);float x=b.role==Role::Standard?b.rect.x+8:b.rect.x+std::max(8.f,(b.rect.w-width)/2);c.text(line,x,baseline,size,color);baseline+=lh;}}
    c.popClip();
  }
}
bool App::toggled(uint64_t id) const { return std::find(toggles_.begin(),toggles_.end(),id)!=toggles_.end(); }
float App::sliderValue(uint64_t id) const { for(auto& v:sliders_) if(v.first==id)return v.second;return .5f; }
bool App::dispatch(const Event& e) {
  if(e.type==EventType::Scroll) { float limit=0;auto scrollLimit=[&](const Node& n){float total=0;for(auto& row:n.children)total+=measure(row,snapshot_.viewport.width,snapshot_.viewport.textScale)+n.gap;auto* box=snapshot_.find(n.id);return std::max(0.f,total-(box?box->rect.h:0));};if(root_.kind==Kind::Scroll)limit=scrollLimit(root_);else for(auto& n:root_.children)if(n.kind==Kind::Scroll){limit=scrollLimit(n);break;}scroll_=std::clamp(scroll_+e.dy,0.f,limit);layout(snapshot_.viewport);return true; }
  if(e.type==EventType::PointerCancel) { pressed_=0;dirty_=true;return true; }
  if(e.type==EventType::PointerDown) { auto* b=snapshot_.hit(e.x,e.y); pressed_=b?b->id:0;focused_=0;pressX_=e.x;pressY_=e.y;if(b&&b->kind==Kind::Slider){float value=std::clamp((e.x-b->rect.x-b->rect.w*.5f)/(b->rect.w*.45f),0.f,1.f);auto it=std::find_if(sliders_.begin(),sliders_.end(),[&](auto& p){return p.first==b->id;});if(it==sliders_.end())sliders_.push_back({b->id,value});else it->second=value;}dirty_=true;return pressed_!=0; }
  if(e.type==EventType::PointerMove){auto* over=snapshot_.hit(e.x,e.y);uint64_t id=over?over->id:0;if(hovered_!=id){hovered_=id;dirty_=true;}if(pressed_){auto* b=snapshot_.find(pressed_);if(b&&b->kind!=Kind::Slider&&std::hypot(e.x-pressX_,e.y-pressY_)>10){pressed_=0;dirty_=true;return true;}if(b&&b->kind==Kind::Slider){float value=std::clamp((e.x-b->rect.x-b->rect.w*.5f)/(b->rect.w*.45f),0.f,1.f);auto it=std::find_if(sliders_.begin(),sliders_.end(),[&](auto& p){return p.first==b->id;});if(it!=sliders_.end())it->second=value;dirty_=true;return true;}}return dirty_;}
  if(e.type==EventType::PointerUp) { auto* b=snapshot_.hit(e.x,e.y); if(b&&b->id==pressed_){activated_=b->id;actions_.push_back(b->id);if(b->kind==Kind::Toggle){auto it=std::find(toggles_.begin(),toggles_.end(),b->id);if(it==toggles_.end())toggles_.push_back(b->id);else toggles_.erase(it);}} pressed_=0;dirty_=true;return b!=nullptr; }
  if(e.type==EventType::Key) {
    if(e.key==9||e.key==1009) { std::vector<uint64_t> ids; for(auto& b:snapshot_.boxes) if(b.focusable&&b.enabled) ids.push_back(b.id); if(!ids.empty()){auto it=std::find(ids.begin(),ids.end(),focused_);if(e.key==1009)focused_=it==ids.end()||it==ids.begin()?ids.back():*std::prev(it);else focused_=it==ids.end()||++it==ids.end()?ids.front():*it;dirty_=true;return true;} }
    if((e.key==13||e.key==32)&&focused_) {auto* b=snapshot_.find(focused_);if(!b||!b->enabled)return false;activated_=focused_;actions_.push_back(focused_);if(b->kind==Kind::Toggle){auto it=std::find(toggles_.begin(),toggles_.end(),b->id);if(it==toggles_.end())toggles_.push_back(b->id);else toggles_.erase(it);}dirty_=true;return true;}
  }
  return false;
}
Node sampleTree() {
  Node root{1,Kind::Column};root.padding=16;root.gap=12;
  root.children.push_back(Node{2,Kind::Text,"Light UI core",0,28});
  Node button{3,Kind::Button,"Action",0,44};button.focusable=true;root.children.push_back(button);
  Node input{4,Kind::Input,"Native input",0,44};input.focusable=true;root.children.push_back(input);
  Node toggle{6,Kind::Toggle,"Toggle",0,40};toggle.focusable=true;root.children.push_back(toggle);
  Node slider{7,Kind::Slider,"Slider",0,40};slider.focusable=true;root.children.push_back(slider);
  Node list{5,Kind::Scroll,"",0,0};list.gap=2;list.flex=1;
  for(int i=0;i<1000;i++){Node row{uint64_t(100+i),Kind::Button,"Item "+std::to_string(i+1),0,40};row.focusable=true;list.children.push_back(std::move(row));}
  root.children.push_back(std::move(list));return root;
}
}

namespace lightui {
Node welcomeTree() {
  Node root{10000,Kind::Scroll};
  Node center{10002,Kind::Center};center.maxWidth=400;
  Node body{10001,Kind::Column};body.padding=24;body.gap=12;
  Node mark{10003,Kind::Image,"keeplune-mark.png",0,64};body.children.push_back(mark);
  Node title{10,Kind::Text,"Keeplune",0,54};title.role=Role::BrandTitle;body.children.push_back(title);
  Node subtitle{11,Kind::Text,"你的密码，安心收好",0,36};subtitle.role=Role::SupportingText;body.children.push_back(subtitle);
  body.children.push_back(Node{12,Kind::Spacer,"",0,16});
  Node open{20,Kind::Button,"打开密码库",0,52};open.focusable=true;open.role=Role::PrimaryAction;body.children.push_back(open);
  Node create{21,Kind::Button,"新建密码库",0,52};create.focusable=true;create.role=Role::SecondaryAction;body.children.push_back(create);
  center.children.push_back(std::move(body));root.children.push_back(std::move(center));return root;
}
}
