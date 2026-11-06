#pragma once
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace lightui {
struct Rect { float x=0,y=0,w=0,h=0; bool contains(float px,float py) const { return px>=x&&py>=y&&px<x+w&&py<y+h; } };
struct Insets { float left=0,top=0,right=0,bottom=0; };
struct Viewport { float width=0,height=0,scale=1,textScale=1; Insets safe; };
enum class Kind { Column, Row, Text, Button, Scroll, Input, Toggle, Slider, Spacer, Center, Image };
enum class Role { Standard, BrandTitle, SupportingText, PrimaryAction, SecondaryAction };
struct Theme {
  uint32_t background=0xfff8f9fc,ink=0xff233044,muted=0xff627084;
  uint32_t primary=0xff315f95,onPrimary=0xffffffff,primaryPressed=0xff274f80,primaryHover=0xff386aa3;
  uint32_t secondary=0xffe7edf5,onSecondary=0xff233044,secondaryPressed=0xffd9e3ef,secondaryHover=0xffdfe8f2;
  uint32_t disabledFill=0xffe9edf2,disabledInk=0xff8e9aaa,focus=0xff557db6;
  static Theme dark();
};
enum class EventType { PointerDown, PointerUp, PointerCancel, Scroll, Key, TextChange, PointerMove };
struct Event { EventType type; float x=0,y=0,dy=0; int key=0; std::string text; };
struct Node {
  uint64_t id=0;
  Kind kind=Kind::Column;
  std::string text;
  float minWidth=0,minHeight=0,flex=0,padding=0,gap=0;
  bool focusable=false;
  std::vector<Node> children;
  Role role=Role::Standard;
  float maxWidth=0;
  bool enabled=true;
};
struct Box { uint64_t id; Kind kind; Rect rect,clip; std::string text; bool focusable; Role role; bool enabled; };
struct Semantics { uint64_t id; std::string label; Rect rect; bool button=false,enabled=true; };
struct Snapshot { Viewport viewport; std::vector<Box> boxes; uint64_t revision=0; const Box* find(uint64_t id) const; const Box* hit(float x,float y) const; std::vector<Semantics> semantics() const; };
class Canvas {
public:
  virtual ~Canvas()=default;
  virtual void clear(uint32_t color)=0;
  virtual void pushClip(Rect r)=0;
  virtual void popClip()=0;
  virtual void rect(Rect r,uint32_t color)=0;
  virtual void roundRect(Rect r,float radius,uint32_t color)=0;
  virtual float measureText(const std::string& value,float size)=0;
  virtual void image(const std::string& name,Rect r)=0;
  virtual void text(const std::string& value,float x,float baseline,float size,uint32_t color)=0;
};
class App {
public:
  void setRoot(Node root);
  void setTheme(Theme theme) { theme_=theme;dirty_=true; }
  const Snapshot& layout(Viewport viewport);
  void paint(Canvas& canvas) const;
  bool dispatch(const Event& event);
  uint64_t focused() const { return focused_; }
  uint64_t pressed() const { return pressed_; }
  uint64_t hovered() const { return hovered_; }
  uint64_t activated() const { return activated_; }
  uint64_t takeActivated();
  bool toggled(uint64_t id) const;
  float sliderValue(uint64_t id) const;
  bool dirty() const { return dirty_; }
  void markClean() { dirty_=false; }
private:
  Node root_;
  Theme theme_;
  Snapshot snapshot_;
  uint64_t focused_=0,pressed_=0,hovered_=0,activated_=0;
  std::vector<uint64_t> actions_;
  float pressX_=0,pressY_=0;
  bool dirty_=true;
  float scroll_=0;
  std::vector<uint64_t> toggles_;
  std::vector<std::pair<uint64_t,float>> sliders_;
  float measure(const Node& node,float width,float textScale) const;
  float arrange(const Node& node,Rect area,Rect clip);
};
Node sampleTree();
Node welcomeTree();
}
