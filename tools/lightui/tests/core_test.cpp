#include "../core/ui.h"
#include <cassert>
#include <cstdio>
using namespace lightui;
int main(){
  App app;app.setRoot(sampleTree());
  auto& a=app.layout({720,680,2,1,{}});
  float initialTitleHeight=a.find(2)->rect.h;
  assert(a.find(2)&&a.find(3)&&a.find(4)&&a.find(6)&&a.find(7));
  auto* button=a.find(3);assert(button->rect.y>=a.find(2)->rect.y+a.find(2)->rect.h);
  assert(a.hit(button->rect.x+2,button->rect.y+2)->id==3);
  float y=button->rect.y+2,x=button->rect.x+2;
  assert(app.dispatch({EventType::PointerDown,x,y}));
  assert(app.dispatch({EventType::PointerUp,x,y}));
  assert(app.activated()==3&&app.focused()==3);
  auto* toggle=a.find(6);x=toggle->rect.x+2;y=toggle->rect.y+2;
  app.dispatch({EventType::PointerDown,x,y});app.dispatch({EventType::PointerUp,x,y});assert(app.toggled(6));
  auto* slider=a.find(7);app.dispatch({EventType::PointerDown,slider->rect.x+slider->rect.w*.5f,slider->rect.y+2});assert(app.sliderValue(7)==0);
  app.dispatch({EventType::PointerMove,slider->rect.x+slider->rect.w*.95f,slider->rect.y+2});assert(app.sliderValue(7)>0.99f);app.dispatch({EventType::PointerUp,slider->rect.x+slider->rect.w*.95f,slider->rect.y+2});
  float firstRowY=a.find(100)->rect.y;
  app.dispatch({EventType::Scroll,0,0,40});auto& b=app.layout({720,680,2,1,{}});assert(b.find(100)&&b.find(100)->rect.y<firstRowY);
  auto& c=app.layout({400,680,1,1.5,{}});assert(c.find(2)&&c.find(2)->rect.h>initialTitleHeight);
  std::puts("core layout/event checks passed");
}
