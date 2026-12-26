// The host of a VST3 effect: its processor, its controller and what they ask of a host. The same on every system: what loads a bundle, and the view its
// window is in, are each system's own (`SDVST3Plugin.mm`, and Windows' Platform/VST3.cpp).
#pragma once

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "pluginterfaces/base/ipluginbase.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/gui/iplugviewcontentscalesupport.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivstcomponent.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstmessage.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"

/// One class of a bundle's factory. All of it in UTF-8.
struct VST3ClassInfo {
    /// 32 hex digits.
    std::string classID;
    std::string name, vendor, category;
    /// "Fx|Reverb".
    std::string subCategories;
};

struct VST3HostParts;

/// Made, prepared, saved and closed on the main thread. `process` is for the audio thread.
class VST3Host {
public:
    /// Tells the factory of a bundle just loaded who its host is.
    static void introduce(Steinberg::IPluginFactory *factory);
    static std::vector<VST3ClassInfo> classes(Steinberg::IPluginFactory *factory);
    /// The numbers of channels (1 to 6, and 8) an effect takes, in and out alike: what its processor accepts, without its window.
    static bool channelCounts(Steinberg::IPluginFactory *factory, const std::string &classID, std::vector<int> &counts, std::string &error);

    VST3Host();
    ~VST3Host();
    VST3Host(const VST3Host &) = delete;

    /// nullptr takes the first effect of the bundle.
    bool open(Steinberg::IPluginFactory *factory, const char *classID, std::string &error);
    std::string name, classID;

    bool prepare(double sampleRate, int channels, uint64_t arrangement, int maximumFrames, bool offline, std::string &error);
    void process(float **channels, int count, int frames);
    void reset();
    int64_t latency();
    /// INT64_MAX when it can sound forever.
    int64_t tail();

    void parameters(const std::function<void(uint32_t parameter, const std::string &name)> &body);
    double value(uint32_t parameter);
    void setValue(uint32_t parameter, double value);
    void showValue(uint32_t parameter, double value);
    void moveParameter(uint32_t parameter, double value);
    /// Told on the main thread each parameter changed in the plugin's window.
    void setTouched(std::function<void(uint32_t parameter)> touched);

    bool state(std::vector<char> &data);
    bool restore(const char *bytes, size_t length, std::string &error);

    /// Its view and the size it asks for, not in a window yet. nullptr when it has none of this kind.
    /// `scale`: how many pixels a point has, where sizes are in pixels (Windows); 0 where they aren't.
    Steinberg::IPlugView *makeView(const char *platformType, int &width, int &height, double scale = 0);
    /// Its window is on another screen. false when it doesn't follow it.
    bool setViewScale(double scale);
    /// In a view of the system's. `resized` is told the new size when the plugin changes it.
    bool attachView(void *parent, const char *platformType, std::function<void(int width, int height)> resized);
    bool viewCanResize();
    /// The size it accepts, in place of the one asked for: it's only given it with `setViewSize`, once its parent has it.
    void acceptedViewSize(int &width, int &height);
    void setViewSize(int width, int height);
    void closeView();

    /// Stops it and lets it go. Nothing works afterwards.
    void close();

private:
    std::unique_ptr<VST3HostParts> parts;
    void stopProcessing();
    void runBlock(float **channels, int frames);
};
