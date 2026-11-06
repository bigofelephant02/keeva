#include "../core/ui.h"
#include <cassert>
#include <cstdio>
using namespace lightui;
struct ProbeCanvas:Canvas {uint32_t background=0;void clear(uint32_t c)override{background=c;}void pushClip(Rect)override{}void popClip()override{}void rect(Rect,uint32_t)override{}void roundRect(Rect,float,uint32_t)override{}float measureText(const std::string& s,float size)override{return s.size()*size*.5f;}void image(const std::string&,Rect)override{}void text(const std::string&,float,float,float,uint32_t)override{}};
int main(){
  App app;app.setRoot(sampleTree());
  auto& a=app.layout({720,680,2,1,{}});
  float initialTitleHeight=a.find(2)->rect.h;
  assert(a.find(2)&&a.find(3)&&a.find(4)&&a.find(6)&&a.find(7));
  auto* button=a.find(3);assert(button->rect.y>=a.find(2)->rect.y+a.find(2)->rect.h);
  assert(a.hit(button->rect.x+2,button->rect.y+2)->id==3);
  app.dispatch({EventType::PointerMove,button->rect.x+2,button->rect.y+2});assert(app.hovered()==3);
  float y=button->rect.y+2,x=button->rect.x+2;
  assert(app.dispatch({EventType::PointerDown,x,y}));
  assert(app.dispatch({EventType::PointerUp,x,y}));
  assert(app.activated()==3&&app.focused()==0);assert(app.takeActivated()==3&&app.takeActivated()==0);
  app.dispatch({EventType::PointerDown,x,y});app.dispatch({EventType::PointerMove,x+20,y});app.dispatch({EventType::PointerUp,x+20,y});assert(app.takeActivated()==0);
  auto* toggle=a.find(6);x=toggle->rect.x+2;y=toggle->rect.y+2;
  app.dispatch({EventType::PointerDown,x,y});app.dispatch({EventType::PointerUp,x,y});assert(app.toggled(6));
  auto* slider=a.find(7);app.dispatch({EventType::PointerDown,slider->rect.x+slider->rect.w*.5f,slider->rect.y+2});assert(app.sliderValue(7)==0);
  app.dispatch({EventType::PointerMove,slider->rect.x+slider->rect.w*.95f,slider->rect.y+2});assert(app.sliderValue(7)>0.99f);app.dispatch({EventType::PointerUp,slider->rect.x+slider->rect.w*.95f,slider->rect.y+2});
  float firstRowY=a.find(100)->rect.y;
  app.dispatch({EventType::Scroll,0,0,40});auto& b=app.layout({720,680,2,1,{}});assert(b.find(100)&&b.find(100)->rect.y<firstRowY);
  auto& c=app.layout({400,680,1,1.5,{}});assert(c.find(2)&&c.find(2)->rect.h>initialTitleHeight);
  App welcome;welcome.setRoot(welcomeTree());
  const auto& wide=welcome.layout({900,650,2,1,{}});
  assert(wide.find(10)&&wide.find(11)&&wide.find(20)&&wide.find(21));
  assert(wide.find(20)->rect.w==352 && wide.find(20)->rect.x>200);
  assert(wide.find(20)->rect.y+wide.find(20)->rect.h<=wide.find(21)->rect.y);
  auto semantic=wide.semantics();assert(semantic.size()==4&&semantic[2].button&&semantic[2].label=="打开密码库");
  auto open=*wide.find(20);welcome.dispatch({EventType::PointerDown,open.rect.x+8,open.rect.y+8});welcome.dispatch({EventType::PointerUp,open.rect.x+8,open.rect.y+8});assert(welcome.activated()==20);
  welcome.dispatch({EventType::PointerDown,open.rect.x+8,open.rect.y+8});welcome.dispatch({EventType::PointerUp,open.rect.x+8,open.rect.y+8});assert(welcome.takeActivated()==20&&welcome.takeActivated()==20&&welcome.takeActivated()==0);
  welcome.dispatch({EventType::PointerDown,open.rect.x+8,open.rect.y+8});welcome.dispatch({EventType::PointerCancel});welcome.dispatch({EventType::PointerUp,open.rect.x+8,open.rect.y+8});assert(welcome.takeActivated()==0);
  const auto& narrow=welcome.layout({320,600,1,1.4,{}});assert(narrow.find(20)->rect.w==272);
  const auto& largeText=welcome.layout({240,560,1,2,{}});assert(largeText.find(11)->rect.h>36);assert(largeText.find(20)->rect.y>=largeText.find(11)->rect.y+largeText.find(11)->rect.h);
  const auto& shortPage=welcome.layout({320,220,1,1,{}});auto initialY=shortPage.find(20)->rect.y;welcome.dispatch({EventType::Scroll,0,0,100});assert(welcome.layout({320,220,1,1,{}}).find(20)->rect.y<initialY);
  welcome.dispatch({EventType::Key,0,0,0,9});assert(welcome.focused()==20);welcome.dispatch({EventType::Key,0,0,0,13});assert(welcome.takeActivated()==20);
  welcome.dispatch({EventType::Key,0,0,0,1009});assert(welcome.focused()==21);
  auto disabledTree=welcomeTree();disabledTree.children[0].children[0].children[4].enabled=false;welcome.setRoot(std::move(disabledTree));const auto& disabled=welcome.layout({800,600,1,1,{}});auto* disabledButton=disabled.find(20);assert(disabledButton&&!disabled.hit(disabledButton->rect.x+2,disabledButton->rect.y+2));assert(welcome.focused()==0&&welcome.takeActivated()==0);
  ProbeCanvas probe;welcome.setTheme(Theme::dark());welcome.paint(probe);assert(probe.background==Theme::dark().background);
  std::puts("core layout/event checks passed");
}
