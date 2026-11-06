#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

#include <cmath>

#include "page.h"
#include "include/core/SkImageInfo.h"
#include "include/core/SkPixmap.h"
#include "include/core/SkSurface.h"

using keeplune::gallery::Layout;
using keeplune::gallery::Page;

@interface GalleryView : NSView
@end

@implementation GalleryView {
  Page _page;
  NSTextField *_search;
  NSSecureTextField *_password;
}

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _search = [[NSTextField alloc] initWithFrame:NSZeroRect];
    _search.placeholderString = @"搜索条目";
    _search.accessibilityLabel = @"搜索条目";
    _search.bordered = NO;
    _search.bezeled = NO;
    _search.drawsBackground = NO;
    _search.focusRingType = NSFocusRingTypeDefault;
    [self addSubview:_search];

    _password = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    _password.placeholderString = @"仅预览输入控件";
    _password.accessibilityLabel = @"样板密码输入";
    _password.bordered = NO;
    _password.bezeled = NO;
    _password.drawsBackground = NO;
    _password.focusRingType = NSFocusRingTypeDefault;
    [self addSubview:_password];
    [self positionFields];
  }
  return self;
}

- (void)dealloc { _password.stringValue = @""; }

- (void)positionFields {
  const Layout l = keeplune::gallery::layout(self.bounds.size.width);
  const CGFloat fieldWidth = std::fmin(l.contentWidth, 520.f);
  _search.frame = NSMakeRect(l.contentX + 47, l.searchY + 9, fieldWidth - 60, 24);
  _password.frame = NSMakeRect(l.contentX + 14, l.passwordY + 9, fieldWidth - 28, 24);
}

- (void)setFrameSize:(NSSize)newSize {
  [super setFrameSize:newSize];
  [self positionFields];
  self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
  const CGFloat scale = self.window.backingScaleFactor ?: 1;
  const int width = std::max(1, int(std::ceil(self.bounds.size.width * scale)));
  const int height = std::max(1, int(std::ceil(self.bounds.size.height * scale)));
  auto surface = SkSurfaces::Raster(SkImageInfo::Make(width, height, kBGRA_8888_SkColorType,
                                                      kPremul_SkAlphaType));
  if (!surface) return;
  SkCanvas *canvas = surface->getCanvas();
  canvas->scale(scale, scale);
  _page.draw(*canvas, self.bounds.size.width, self.bounds.size.height);
  SkPixmap pixels;
  if (!surface->peekPixels(&pixels)) return;
  CGDataProviderRef provider = CGDataProviderCreateWithData(nullptr, pixels.addr(),
      pixels.rowBytes() * pixels.height(), nullptr);
  CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(width, height, 8, 32, pixels.rowBytes(),
      colorSpace,
      CGBitmapInfo(uint32_t(kCGBitmapByteOrder32Little) |
                   uint32_t(kCGImageAlphaPremultipliedFirst)),
      provider, nullptr, false, kCGRenderingIntentDefault);
  NSImage *display = [[NSImage alloc] initWithCGImage:image size:self.bounds.size];
  [display drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositingOperationCopy
             fraction:1 respectFlipped:YES hints:nil];
  CGImageRelease(image);
  CGColorSpaceRelease(colorSpace);
  CGDataProviderRelease(provider);
}

- (void)mouseDown:(NSEvent *)event {
  NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
  const bool wasDark = _page.state().dark;
  _page.click(point.x, point.y, self.bounds.size.width);
  if (_page.state().dark != wasDark)
    self.window.appearance = [NSAppearance appearanceNamed:_page.state().dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
  self.needsDisplay = YES;
}

@end

@interface GalleryDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSWindow *window;
@end

@implementation GalleryDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
  NSRect frame = NSMakeRect(0, 0, 920, 800);
  self.window = [[NSWindow alloc] initWithContentRect:frame
      styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
      backing:NSBackingStoreBuffered defer:NO];
  self.window.title = @"Keeplune Skia 组件实验";
  self.window.minSize = NSMakeSize(560, 760);
  self.window.contentView = [[GalleryView alloc] initWithFrame:frame];
  [self.window center];
  [self.window makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { return YES; }
@end

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    NSApplication *app = [NSApplication sharedApplication];
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    NSMenu *mainMenu = [NSMenu new];
    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"Keeplune Skia Gallery"
        action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Keeplune Skia Gallery"];
    [appMenu addItem:[[NSMenuItem alloc] initWithTitle:@"退出组件实验"
        action:@selector(terminate:) keyEquivalent:@"q"]];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];
    app.mainMenu = mainMenu;
    GalleryDelegate *delegate = [GalleryDelegate new];
    app.delegate = delegate;
    [app run];
  }
  return 0;
}
