#include <windows.h>

#include "SDVST3View.h"
#include "pluginterfaces/gui/iplugview.h"

extern "C" void SDPluginStart(void);
extern "C" void SDPluginStop(void);

const char *const systemViewType = Steinberg::kPlatformTypeHWND;

extern "C" bool SDPluginIsMainThread(void);
bool isMainThread() { return SDPluginIsMainThread(); }
void startSystem() { SDPluginStart(); }
void stopSystem() { SDPluginStop(); }

double viewScale(void *parent) { return GetDpiForWindow((HWND)parent) / 96.0; }
void *openView(void *plugin, void *parent, double scale) { return SDPluginOpenView(plugin, parent, scale); }
void setViewSize(void *view, SDSize size, double scale) { SDPluginSetViewSize(view, size, scale); }
void closeView(void *view) { SDPluginCloseView(view); }
