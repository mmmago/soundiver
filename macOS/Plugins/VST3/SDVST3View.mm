#import <AppKit/AppKit.h>

#include "SDVST3View.h"
#include "pluginterfaces/gui/iplugview.h"

const char *const systemViewType = Steinberg::kPlatformTypeNSView;
bool isMainThread() { return NSThread.isMainThread; }
// The DAW's loop is that of every app.
void startSystem() {}
void stopSystem() {}
double viewScale(void *) { return 1; }

void *openView(void *plugin, void *parent, double) {
    NSView *view = (__bridge_transfer NSView *)SDPluginMakeView(plugin);
    [(__bridge NSView *)parent addSubview:view];
    return (__bridge_retained void *)view;
}

void setViewSize(void *view, SDSize size, double) { [(__bridge NSView *)view setFrameSize:NSMakeSize(size.width, size.height)]; }

void closeView(void *view) { [(__bridge_transfer NSView *)view removeFromSuperview]; }
