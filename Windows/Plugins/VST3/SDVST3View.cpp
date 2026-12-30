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

// Never unloaded, from the moment a DAW loads it, even one that only looks at what it has (Cubase, as it starts). Foundation frees what it keeps
// for each thread as it's unloaded, and Windows calls it for that again and again, for ever: the DAW says that the plug-in doesn't answer.
static const bool staysLoaded = [] {
    HMODULE module;
    return GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)&systemViewType, &module) != 0;
}();

double viewScale(void *parent) { return GetDpiForWindow((HWND)parent) / 96.0; }
void *openView(void *plugin, void *parent, double scale) { return SDPluginOpenView(plugin, parent, scale); }
void setViewSize(void *view, SDSize size, double scale) { SDPluginSetViewSize(view, size, scale); }
void closeView(void *view) { SDPluginCloseView(view); }
