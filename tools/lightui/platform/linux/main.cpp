#include <gtk/gtk.h>
#include <epoxy/gl.h>
#include <memory>
#include <cstdio>
#include <cstdlib>
#include "../../core/ui.h"
#include "../../skia/skia_canvas.h"
#include "include/core/SkSurface.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFontMgr.h"
#include "include/ports/SkFontMgr_fontconfig.h"
#include "include/ports/SkFontScanner_FreeType.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/gl/GrGLDirectContext.h"
#include "include/gpu/ganesh/gl/GrGLInterface.h"
#include "include/gpu/ganesh/gl/egl/GrGLMakeEGLInterface.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/gl/GrGLInterface.h"
#include "include/gpu/ganesh/gl/GrGLBackendSurface.h"

struct State { lightui::App app; GtkWidget* area=nullptr; GtkWidget* input=nullptr; GtkWidget* semantic[4]={}; GtkSettings* settings=nullptr;gulong themeHandler=0;sk_sp<GrDirectContext> context; sk_sp<SkTypeface> face; float scale=1; };
static void redraw(State* s){gtk_gl_area_queue_render(GTK_GL_AREA(s->area));}
static void relayout(State* s){
  int w=gtk_widget_get_width(s->area),h=gtk_widget_get_height(s->area);
  if(w<=0||h<=0)return;
  const auto& snapshot=s->app.layout({float(w),float(h),float(gtk_widget_get_scale_factor(s->area)),1,{}});
  if(auto* box=snapshot.find(4)) {
    gtk_widget_set_margin_start(s->input,box->rect.x+4);
    gtk_widget_set_margin_top(s->input,box->rect.y+4);
    gtk_widget_set_size_request(s->input,box->rect.w-8,box->rect.h-8);
  }
  const uint64_t ids[]={10,11,20,21};
  for(size_t i=0;i<4;++i){auto* widget=s->semantic[i];if(!widget)continue;if(auto* box=snapshot.find(ids[i])){gtk_widget_set_margin_start(widget,int(box->rect.x));gtk_widget_set_margin_top(widget,int(box->rect.y));gtk_widget_set_size_request(widget,int(box->rect.w),int(box->rect.h));gtk_widget_set_visible(widget,TRUE);}else gtk_widget_set_visible(widget,FALSE);}
  redraw(s);
}
static gboolean render(GtkGLArea* area,GdkGLContext*,gpointer data){
  auto* s=static_cast<State*>(data);gtk_gl_area_make_current(area);
  if(auto* error=gtk_gl_area_get_error(area)){std::fprintf(stderr,"LightUI Linux GL error: %s\n",error->message);return FALSE;}
  if(!s->context){auto iface=GrGLInterfaces::MakeEGL();if(!iface)iface=GrGLMakeNativeInterface();s->context=GrDirectContexts::MakeGL(iface);}
  if(!s->context){std::fprintf(stderr,"LightUI Linux Skia context unavailable\n");return FALSE;}
  GLint fbo=0;glGetIntegerv(GL_FRAMEBUFFER_BINDING,&fbo);
  int scale=gtk_widget_get_scale_factor(GTK_WIDGET(area));
  int w=gtk_widget_get_width(GTK_WIDGET(area))*scale,h=gtk_widget_get_height(GTK_WIDGET(area))*scale;
  GrGLFramebufferInfo info{GLuint(fbo),GL_RGBA8};
  auto target=GrBackendRenderTargets::MakeGL(w,h,0,0,info);
  auto surface=SkSurfaces::WrapBackendRenderTarget(s->context.get(),target,kBottomLeft_GrSurfaceOrigin,kRGBA_8888_SkColorType,nullptr,nullptr);
  if(!surface){std::fprintf(stderr,"LightUI Linux Skia surface unavailable\n");return FALSE;}
  if(!s->face){auto fonts=SkFontMgr_New_FontConfig(nullptr,SkFontScanner_Make_FreeType());s->face=fonts->makeFromFile("assets/fonts/HarmonyOS_SansSC_Regular.ttf");if(!s->face)s->face=fonts->matchFamilyStyle(nullptr,SkFontStyle::Normal());}
  surface->getCanvas()->scale(scale,scale);lightui::SkiaCanvas canvas(*surface->getCanvas(),s->face);s->app.paint(canvas);
  static bool first=true;if(first){std::fprintf(stderr,"LightUI Linux GL frame rendered: %dx%d\n",w,h);first=false;}
  s->context->flushAndSubmit();s->app.markClean();return TRUE;
}
static void click(GtkGestureClick*,int,double x,double y,gpointer data){auto* s=static_cast<State*>(data);s->app.dispatch({lightui::EventType::PointerDown,float(x),float(y)});s->app.dispatch({lightui::EventType::PointerUp,float(x),float(y)});redraw(s);}
static gboolean scroll(GtkEventControllerScroll*,double,double dy,gpointer data){auto* s=static_cast<State*>(data);s->app.dispatch({lightui::EventType::Scroll,0,0,float(dy*40)});relayout(s);return TRUE;}
static void motion(GtkEventControllerMotion*,double x,double y,gpointer data){auto* s=static_cast<State*>(data);if(s->app.dispatch({lightui::EventType::PointerMove,float(x),float(y)}))redraw(s);}
static gboolean key(GtkEventControllerKey*,guint keyval,guint,GdkModifierType,gpointer data){auto* s=static_cast<State*>(data);int key=keyval==GDK_KEY_Tab?9:keyval==GDK_KEY_ISO_Left_Tab?1009:keyval==GDK_KEY_Return?13:keyval==GDK_KEY_space?32:0;if(!key)return FALSE;s->app.dispatch({lightui::EventType::Key,0,0,0,key});redraw(s);return TRUE;}
static void semanticClick(GtkButton* button,gpointer data){auto* s=static_cast<State*>(data);uint64_t id=GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(button),"lightui-id"));if(auto* box=s->app.layout({float(gtk_widget_get_width(s->area)),float(gtk_widget_get_height(s->area)),float(gtk_widget_get_scale_factor(s->area)),1,{}}).find(id)){float x=box->rect.x+box->rect.w/2,y=box->rect.y+box->rect.h/2;s->app.dispatch({lightui::EventType::PointerDown,x,y});s->app.dispatch({lightui::EventType::PointerUp,x,y});redraw(s);}}
static void syncTheme(GObject* settings,GParamSpec*,gpointer data){auto* s=static_cast<State*>(data);gboolean dark=FALSE;g_object_get(settings,"gtk-application-prefer-dark-theme",&dark,nullptr);s->app.setTheme(dark?lightui::Theme::dark():lightui::Theme{});redraw(s);}
static void activate(GtkApplication* app,gpointer){
  auto* s=new State;s->app.setRoot(lightui::welcomeTree());
  GtkWidget* win=gtk_application_window_new(app);gtk_window_set_title(GTK_WINDOW(win),"Keelune");gtk_window_set_default_size(GTK_WINDOW(win),720,680);
  GtkWidget* overlay=gtk_overlay_new();gtk_window_set_child(GTK_WINDOW(win),overlay);
  s->area=gtk_gl_area_new();gtk_widget_set_hexpand(s->area,TRUE);gtk_widget_set_vexpand(s->area,TRUE);gtk_widget_set_size_request(s->area,400,300);gtk_gl_area_set_required_version(GTK_GL_AREA(s->area),3,2);gtk_overlay_set_child(GTK_OVERLAY(overlay),s->area);
  s->settings=gtk_settings_get_default();syncTheme(G_OBJECT(s->settings),nullptr,s);s->themeHandler=g_signal_connect(s->settings,"notify::gtk-application-prefer-dark-theme",G_CALLBACK(syncTheme),s);
  s->input=gtk_entry_new();gtk_entry_set_placeholder_text(GTK_ENTRY(s->input),"Native input");gtk_widget_set_halign(s->input,GTK_ALIGN_START);gtk_widget_set_valign(s->input,GTK_ALIGN_START);gtk_overlay_add_overlay(GTK_OVERLAY(overlay),s->input);gtk_widget_set_visible(s->input,FALSE);
  const char* names[]={"Keeplune","你的密码，安心收好","打开密码库","新建密码库"};const unsigned ids[]={10,11,20,21};
  for(size_t i=0;i<4;++i){GtkWidget* widget=i<2?gtk_label_new(names[i]):gtk_button_new_with_label(names[i]);s->semantic[i]=widget;gtk_widget_set_halign(widget,GTK_ALIGN_START);gtk_widget_set_valign(widget,GTK_ALIGN_START);gtk_widget_set_opacity(widget,0);gtk_overlay_add_overlay(GTK_OVERLAY(overlay),widget);gtk_widget_set_visible(widget,FALSE);if(i>=2){g_object_set_data(G_OBJECT(widget),"lightui-id",GUINT_TO_POINTER(ids[i]));g_signal_connect(widget,"clicked",G_CALLBACK(semanticClick),s);}}
  g_signal_connect(s->area,"render",G_CALLBACK(render),s);
  g_signal_connect_swapped(s->area,"resize",G_CALLBACK(relayout),s);
  GtkGesture* gesture=gtk_gesture_click_new();g_signal_connect(gesture,"pressed",G_CALLBACK(click),s);gtk_widget_add_controller(s->area,GTK_EVENT_CONTROLLER(gesture));
  auto* sc=gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_VERTICAL);g_signal_connect(sc,"scroll",G_CALLBACK(scroll),s);gtk_widget_add_controller(s->area,GTK_EVENT_CONTROLLER(sc));
  auto* hover=gtk_event_controller_motion_new();g_signal_connect(hover,"motion",G_CALLBACK(motion),s);gtk_widget_add_controller(s->area,GTK_EVENT_CONTROLLER(hover));
  auto* keys=gtk_event_controller_key_new();g_signal_connect(keys,"key-pressed",G_CALLBACK(key),s);gtk_widget_add_controller(s->area,GTK_EVENT_CONTROLLER(keys));
  g_object_set_data_full(G_OBJECT(win),"lightui-state",s,[](gpointer p){auto* state=static_cast<State*>(p);if(state->settings&&state->themeHandler)g_signal_handler_disconnect(state->settings,state->themeHandler);delete state;});
  gtk_window_present(GTK_WINDOW(win));
  if(std::getenv("LIGHTUI_SMOKE"))g_timeout_add_seconds(3,[](gpointer p)->gboolean{auto* state=static_cast<State*>(p);std::fprintf(stderr,"LightUI Linux welcome action allocation: %dx%d\n",gtk_widget_get_width(state->semantic[2]),gtk_widget_get_height(state->semantic[2]));g_application_quit(g_application_get_default());return G_SOURCE_REMOVE;},s);
}
int main(int argc,char** argv){GtkApplication* app=gtk_application_new("dev.lightui.core",G_APPLICATION_DEFAULT_FLAGS);g_signal_connect(app,"activate",G_CALLBACK(activate),nullptr);int status=g_application_run(G_APPLICATION(app),argc,argv);g_object_unref(app);return status;}
