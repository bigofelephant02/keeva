#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CADisplayLink.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <vector>
#include "../../core/ui.h"
#include "../../skia/skia_canvas.h"
#include "include/core/SkSurface.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFontMgr.h"
#include "include/ports/SkFontMgr_mac_ct.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendContext.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlDirectContext.h"

@interface LightView : NSView <NSTextFieldDelegate>
- (void)activateSemantic:(uint64_t)nodeId;
@end
@implementation LightView {
  lightui::App _app;
  NSTextField *_field;
  NSButton *_openButton,*_createButton;
  NSTextField *_titleLabel,*_subtitleLabel;
  id<MTLDevice> _device;
  id<MTLCommandQueue> _queue;
  sk_sp<GrDirectContext> _context;
  sk_sp<SkTypeface> _face;
  BOOL _queued;
  NSTrackingArea *_tracking;
  std::vector<double> _benchMs;
  std::vector<double> _benchDrawMs;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)updateTrackingAreas { [super updateTrackingAreas];if(_tracking)[self removeTrackingArea:_tracking];_tracking=[[NSTrackingArea alloc]initWithRect:self.bounds options:NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow owner:self userInfo:nil];[self addTrackingArea:_tracking]; }
- (void)mouseMoved:(NSEvent*)e { NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];[self send:{lightui::EventType::PointerMove,float(p.x),float(p.y)}]; }
- (void)mouseExited:(NSEvent*)e { [self send:{lightui::EventType::PointerMove,-1,-1}]; }
- (void)openAction:(id)sender { [self activateSemantic:20]; }
- (void)createAction:(id)sender { [self activateSemantic:21]; }
- (void)activateSemantic:(uint64_t)nodeId { if(auto* box=_app.layout({float(self.bounds.size.width),float(self.bounds.size.height),float(self.window.backingScaleFactor?:1),1,{}}).find(nodeId)){float x=box->rect.x+box->rect.w/2,y=box->rect.y+box->rect.h/2;_app.dispatch({lightui::EventType::PointerDown,x,y});_app.dispatch({lightui::EventType::PointerUp,x,y});[self requestFrame];} }
- (instancetype)initWithFrame:(NSRect)frame {
  if((self=[super initWithFrame:frame])) {
    _app.setRoot(getenv("LIGHTUI_BENCH")?lightui::sampleTree():lightui::welcomeTree());
    _device=MTLCreateSystemDefaultDevice();_queue=[_device newCommandQueue];
    CAMetalLayer *metal=[CAMetalLayer layer];metal.device=_device;metal.pixelFormat=MTLPixelFormatBGRA8Unorm;metal.framebufferOnly=NO;metal.opaque=YES;
    self.wantsLayer=YES;self.layer=metal;
    _openButton=[NSButton buttonWithTitle:@"打开密码库" target:self action:@selector(openAction:)];_openButton.bordered=NO;_openButton.transparent=YES;_openButton.accessibilityLabel=@"打开密码库";[self addSubview:_openButton];
    _createButton=[NSButton buttonWithTitle:@"新建密码库" target:self action:@selector(createAction:)];_createButton.bordered=NO;_createButton.transparent=YES;_createButton.accessibilityLabel=@"新建密码库";[self addSubview:_createButton];
    _titleLabel=[NSTextField labelWithString:@"Keeplune"];_titleLabel.textColor=NSColor.clearColor;[self addSubview:_titleLabel];
    _subtitleLabel=[NSTextField labelWithString:@"你的密码，安心收好"];_subtitleLabel.textColor=NSColor.clearColor;[self addSubview:_subtitleLabel];
    _field=[NSTextField new];_field.placeholderString=@"Native input";_field.delegate=self;_field.hidden=YES;[self addSubview:_field];
    GrMtlBackendContext backend={};backend.fDevice.retain((__bridge void*)_device);backend.fQueue.retain((__bridge void*)_queue);
    _context=GrDirectContexts::MakeMetal(backend);
    auto fonts=SkFontMgr_New_CoreText(nullptr);_face=fonts->matchFamilyStyle("PingFang SC",SkFontStyle::Normal());
  }return self;
}
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow];[self relayout]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance];[self syncTheme];[self requestFrame]; }
- (void)syncTheme { NSString *name=[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];_app.setTheme([name isEqualToString:NSAppearanceNameDarkAqua]?lightui::Theme::dark():lightui::Theme{}); }
- (void)relayout {
  [self syncTheme];
  auto& s=_app.layout({float(self.bounds.size.width),float(self.bounds.size.height),float(self.window.backingScaleFactor?:1),1,{}});
  if(auto* box=s.find(20))_openButton.frame=NSMakeRect(box->rect.x,box->rect.y,box->rect.w,box->rect.h);
  if(auto* box=s.find(21))_createButton.frame=NSMakeRect(box->rect.x,box->rect.y,box->rect.w,box->rect.h);
  if(auto* box=s.find(10))_titleLabel.frame=NSMakeRect(box->rect.x,box->rect.y,box->rect.w,box->rect.h);
  if(auto* box=s.find(11))_subtitleLabel.frame=NSMakeRect(box->rect.x,box->rect.y,box->rect.w,box->rect.h);
  if(auto* box=s.find(4))_field.frame=NSMakeRect(box->rect.x+4,box->rect.y+4,box->rect.w-8,box->rect.h-8);
  [self requestFrame];
}
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size];[self relayout]; }
- (void)viewDidChangeBackingProperties { [super viewDidChangeBackingProperties];[self relayout]; }
- (void)requestFrame {
  if(_queued)return;_queued=YES;
  dispatch_async(dispatch_get_main_queue(),^{self->_queued=NO;[self render];});
}
- (void)render {
  if(!_context||!self.window||self.bounds.size.width<1||self.bounds.size.height<1)return;
  CFTimeInterval started=CACurrentMediaTime();
  CAMetalLayer *metal=(CAMetalLayer*)self.layer;
  CGFloat scale=self.window.backingScaleFactor?:1;
  metal.drawableSize=CGSizeMake(self.bounds.size.width*scale,self.bounds.size.height*scale);
  id<CAMetalDrawable> drawable=[metal nextDrawable];if(!drawable)return;
  CFTimeInterval drawStarted=CACurrentMediaTime();
  GrMtlTextureInfo info;info.fTexture.retain((__bridge const void*)drawable.texture);
  auto target=GrBackendRenderTargets::MakeMtl(int(drawable.texture.width),int(drawable.texture.height),info);
  auto surface=SkSurfaces::WrapBackendRenderTarget(_context.get(),target,kTopLeft_GrSurfaceOrigin,kBGRA_8888_SkColorType,nullptr,nullptr);
  if(!surface)return;
  surface->getCanvas()->scale(scale,scale);lightui::SkiaCanvas canvas(*surface->getCanvas(),_face,[[NSBundle mainBundle].resourcePath UTF8String]);_app.paint(canvas);
  _context->flushAndSubmit();id<MTLCommandBuffer> buffer=[_queue commandBuffer];[buffer presentDrawable:drawable];[buffer commit];_app.markClean();
  if(getenv("LIGHTUI_BENCH")){_benchMs.push_back((CACurrentMediaTime()-started)*1000);_benchDrawMs.push_back((CACurrentMediaTime()-drawStarted)*1000);}
}
- (void)benchmarkTick:(CADisplayLink*)link {
  static int step=0;
  int hz=std::max(60,int(self.window.screen.maximumFramesPerSecond));int total=hz*8;
  if(step>=total){[link invalidate];if(!_benchMs.empty()){std::sort(_benchMs.begin(),_benchMs.end());std::sort(_benchDrawMs.begin(),_benchDrawMs.end());size_t p95=size_t((_benchMs.size()-1)*.95),p99=size_t((_benchMs.size()-1)*.99);fprintf(stdout,"LIGHTUI_NATIVE_BENCH target_hz=%d frames=%zu acquire_through_commit_p95_ms=%.3f acquire_through_commit_p99_ms=%.3f draw_through_commit_p95_ms=%.3f draw_through_commit_p99_ms=%.3f\n",hz,_benchMs.size(),_benchMs[p95],_benchMs[p99],_benchDrawMs[p95],_benchDrawMs[p99]);fflush(stdout);}return;}
  _app.dispatch({lightui::EventType::Scroll,0,0,4000.f/total});[self render];++step;
}
- (void)send:(lightui::Event)e { if(_app.dispatch(e)){if(e.type==lightui::EventType::Scroll)[self relayout];else[self requestFrame];} }
- (void)mouseDown:(NSEvent*)e { NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];[self.window makeFirstResponder:self];[self send:{lightui::EventType::PointerDown,float(p.x),float(p.y)}]; }
- (void)mouseUp:(NSEvent*)e { NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];[self send:{lightui::EventType::PointerUp,float(p.x),float(p.y)}]; }
- (void)mouseDragged:(NSEvent*)e { NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];[self send:{lightui::EventType::PointerMove,float(p.x),float(p.y)}]; }
- (void)scrollWheel:(NSEvent*)e { [self send:{lightui::EventType::Scroll,0,0,float(-e.scrollingDeltaY)}]; }
- (void)keyDown:(NSEvent*)e { int key=e.keyCode==48?((e.modifierFlags&NSEventModifierFlagShift)?1009:9):e.keyCode==36?13:e.keyCode==49?32:0;if(key)[self send:{lightui::EventType::Key,0,0,0,key}];else[super keyDown:e]; }
@end
@interface LightDelegate:NSObject<NSApplicationDelegate>@property(strong) NSWindow* window;@end
@implementation LightDelegate
- (void)applicationDidFinishLaunching:(NSNotification*)note {
  NSRect frame=NSMakeRect(0,0,800,600);
  self.window=[[NSWindow alloc]initWithContentRect:frame styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
  self.window.title=@"Keelune";self.window.contentView=[[LightView alloc]initWithFrame:frame];[self.window center];[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
  if(getenv("LIGHTUI_BENCH")){int hz=std::max(60,int(self.window.screen.maximumFramesPerSecond));CADisplayLink *link=[self.window.screen displayLinkWithTarget:self.window.contentView selector:@selector(benchmarkTick:)];link.preferredFrameRateRange=CAFrameRateRangeMake(60,hz,hz);[link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];}
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app{return YES;}
@end
int main(){@autoreleasepool{NSApplication* app=[NSApplication sharedApplication];app.activationPolicy=NSApplicationActivationPolicyRegular;LightDelegate* d=[LightDelegate new];app.delegate=d;[app run];}return 0;}
