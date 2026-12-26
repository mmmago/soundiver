#ifndef SDVST3View_h
#define SDVST3View_h

#include "PluginCore.h"

/// What `SDVST3.cpp` asks of the system. One implementation for the Mac (SDVST3View.mm), one for Windows.

/// What the DAW calls the views it takes: `kPlatformTypeNSView` or `kPlatformTypeHWND`.
extern const char *const systemViewType;
bool isMainThread();
/// Before the first plug-in, and after the last one, as many times as there are.
void startSystem();
void stopSystem();
/// Of the DAW's window, in its units per point: 1 on the Mac, where they are points.
double viewScale(void *parent);
void *openView(void *plugin, void *parent, double scale);
void setViewSize(void *view, SDSize size, double scale);
void closeView(void *view);

#endif
