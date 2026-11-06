#include <jni.h>
#include <android/native_window_jni.h>
#include <android/log.h>
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <memory>
#include <string>
#include "../../../../../../core/ui.h"
#include "../../../../../../skia/skia_canvas.h"
#include "include/core/SkSurface.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFontMgr.h"
#include "include/ports/SkFontMgr_android.h"
#include "include/ports/SkFontScanner_FreeType.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/gl/GrGLDirectContext.h"
#include "include/gpu/ganesh/gl/GrGLInterface.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/gl/GrGLBackendSurface.h"
#include "include/gpu/ganesh/gl/egl/GrGLMakeEGLInterface.h"

namespace {
struct State {
  lightui::App app;
  ANativeWindow* window=nullptr;
  EGLDisplay display=EGL_NO_DISPLAY;
  EGLContext context=EGL_NO_CONTEXT;
  EGLSurface surface=EGL_NO_SURFACE;
  EGLConfig config=nullptr;
  sk_sp<GrDirectContext> skia;
  sk_sp<SkTypeface> face;
  int width=0,height=0;float density=1,textScale=1;
};
State state;
std::string fontPath;
void dropSurface(){if(state.display!=EGL_NO_DISPLAY){eglMakeCurrent(state.display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT);if(state.surface!=EGL_NO_SURFACE)eglDestroySurface(state.display,state.surface);}state.surface=EGL_NO_SURFACE;if(state.window)ANativeWindow_release(state.window);state.window=nullptr;}
void init(){if(state.display!=EGL_NO_DISPLAY)return;state.app.setRoot(lightui::welcomeTree());state.display=eglGetDisplay(EGL_DEFAULT_DISPLAY);if(state.display==EGL_NO_DISPLAY||!eglInitialize(state.display,nullptr,nullptr))return;
  EGLint attrs[]={EGL_RENDERABLE_TYPE,EGL_OPENGL_ES3_BIT,EGL_SURFACE_TYPE,EGL_WINDOW_BIT,EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_STENCIL_SIZE,8,EGL_NONE};EGLint count=0;
  if(!eglChooseConfig(state.display,attrs,&state.config,1,&count)||count<1)return;
  EGLint ctx[]={EGL_CONTEXT_CLIENT_VERSION,3,EGL_NONE};state.context=eglCreateContext(state.display,state.config,EGL_NO_CONTEXT,ctx);
}
}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeSurface(JNIEnv* env,jobject,jobject surface,jint width,jint height,jfloat density,jfloat textScale){
  init();dropSurface();if(!surface)return;state.window=ANativeWindow_fromSurface(env,surface);state.surface=eglCreateWindowSurface(state.display,state.config,state.window,nullptr);state.width=width;state.height=height;state.density=density;state.textScale=textScale;
  if(state.surface==EGL_NO_SURFACE)return;eglMakeCurrent(state.display,state.surface,state.surface,state.context);
  if(!state.skia)state.skia=GrDirectContexts::MakeGL(GrGLInterfaces::MakeEGL());else state.skia->resetContext();
  state.app.layout({width/density,height/density,density,textScale,{}});
}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeFrame(JNIEnv*,jobject){
  if(state.surface==EGL_NO_SURFACE||!state.skia)return;eglMakeCurrent(state.display,state.surface,state.surface,state.context);
  GLint fbo=0,stencil=0;glGetIntegerv(GL_FRAMEBUFFER_BINDING,&fbo);glGetIntegerv(GL_STENCIL_BITS,&stencil);
  GrGLFramebufferInfo info{GLuint(fbo),GL_RGBA8};auto target=GrBackendRenderTargets::MakeGL(state.width,state.height,0,stencil,info);
  auto surface=SkSurfaces::WrapBackendRenderTarget(state.skia.get(),target,kBottomLeft_GrSurfaceOrigin,kRGBA_8888_SkColorType,nullptr,nullptr);if(!surface)return;
  if(!state.face){auto fonts=SkFontMgr_New_Android(nullptr,SkFontScanner_Make_FreeType());if(fonts){if(!fontPath.empty())state.face=fonts->makeFromFile(fontPath.c_str());if(!state.face)state.face=fonts->matchFamilyStyle("sans-serif",SkFontStyle::Normal());}if(!state.face)__android_log_print(ANDROID_LOG_ERROR,"LightUI","No Android typeface available");}
  surface->getCanvas()->scale(state.density,state.density);lightui::SkiaCanvas canvas(*surface->getCanvas(),state.face,fontPath.empty()?"assets":fontPath.substr(0,fontPath.find_last_of('/')));state.app.paint(canvas);state.skia->flushAndSubmit();eglSwapBuffers(state.display,state.surface);state.app.markClean();
}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeEvent(JNIEnv*,jobject,jint type,jfloat x,jfloat y,jfloat dy,jint key){state.app.dispatch({lightui::EventType(type),x/state.density,y/state.density,dy,key});}
extern "C" JNIEXPORT jfloatArray JNICALL Java_dev_lightui_sample_MainActivity_nativeInputRect(JNIEnv* env,jobject){auto* b=state.app.layout({state.width/state.density,state.height/state.density,state.density,state.textScale,{}}).find(4);jfloat v[4]={0,0,0,0};if(b){v[0]=b->rect.x;v[1]=b->rect.y;v[2]=b->rect.w;v[3]=b->rect.h;}auto a=env->NewFloatArray(4);env->SetFloatArrayRegion(a,0,4,v);return a;}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeRelease(JNIEnv*,jobject){dropSurface();if(state.skia){state.skia->abandonContext();state.skia.reset();}if(state.display!=EGL_NO_DISPLAY){if(state.context!=EGL_NO_CONTEXT)eglDestroyContext(state.display,state.context);eglTerminate(state.display);}state.display=EGL_NO_DISPLAY;state.context=EGL_NO_CONTEXT;}

extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeBenchmarkMode(JNIEnv*,jobject){init();state.app.setRoot(lightui::sampleTree());}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeFontPath(JNIEnv* env,jobject,jstring path){const char* value=env->GetStringUTFChars(path,nullptr);fontPath=value;env->ReleaseStringUTFChars(path,value);state.face.reset();}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeTheme(JNIEnv*,jobject,jboolean dark){state.app.setTheme(dark?lightui::Theme::dark():lightui::Theme{});}
extern "C" JNIEXPORT jobjectArray JNICALL Java_dev_lightui_sample_MainActivity_nativeSemantics(JNIEnv* env,jobject){
  auto rows=state.app.layout({state.width/state.density,state.height/state.density,state.density,state.textScale,{}}).semantics();
  jclass cls=env->FindClass("dev/lightui/sample/SemanticNode");
  jmethodID ctor=env->GetMethodID(cls,"<init>","(JLjava/lang/String;FFFFZZ)V");
  jobjectArray result=env->NewObjectArray(static_cast<jsize>(rows.size()),cls,nullptr);
  for(size_t i=0;i<rows.size();++i){const auto& row=rows[i];jstring label=env->NewStringUTF(row.label.c_str());jobject node=env->NewObject(cls,ctor,static_cast<jlong>(row.id),label,row.rect.x,row.rect.y,row.rect.w,row.rect.h,static_cast<jboolean>(row.button),static_cast<jboolean>(row.enabled));env->SetObjectArrayElement(result,static_cast<jsize>(i),node);env->DeleteLocalRef(node);env->DeleteLocalRef(label);}
  env->DeleteLocalRef(cls);return result;
}
extern "C" JNIEXPORT void JNICALL Java_dev_lightui_sample_MainActivity_nativeActivate(JNIEnv*,jobject,jlong id){
  if(auto* box=state.app.layout({state.width/state.density,state.height/state.density,state.density,state.textScale,{}}).find(static_cast<uint64_t>(id))){float x=box->rect.x+box->rect.w/2,y=box->rect.y+box->rect.h/2;state.app.dispatch({lightui::EventType::PointerDown,x,y});state.app.dispatch({lightui::EventType::PointerUp,x,y});}
}
