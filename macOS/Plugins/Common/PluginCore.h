#ifndef PluginCore_h
#define PluginCore_h

#include <stdbool.h>
#include <stdint.h>

/// What each format (Audio Unit, VST3, AAX) asks of a plug-in, whichever it is: Swift is behind (`PluginEntry.swift`, `PluginCore`). One implementation per bundle.

#ifdef __cplusplus
extern "C" {
#endif

/// In points.
typedef struct { double width, height; } SDSize;

/// A message of a channel of MIDI 1.0. The same fields as Swift's `SamplerHost.Message`.
typedef struct {
    int64_t frame;
    uint8_t status, first, second;
} SDMessage;

/// The speaker of a channel: Swift's `Speaker`, by its number.
enum {
    SDSpeakerMono, SDSpeakerLeft, SDSpeakerRight, SDSpeakerCenter, SDSpeakerLFE, SDSpeakerLeftSurround, SDSpeakerRightSurround,
    SDSpeakerLeftSide, SDSpeakerRightSide, SDSpeakerLeftRear, SDSpeakerRightRear, SDSpeakerCenterSurround,
    SDSpeakerLeftCenter, SDSpeakerRightCenter, SDSpeakerLeftWide, SDSpeakerRightWide, SDSpeakerLFE2,
    SDSpeakerTopFrontLeft, SDSpeakerTopFrontCenter, SDSpeakerTopFrontRight, SDSpeakerTopSideLeft, SDSpeakerTopSideRight, SDSpeakerTopCenter,
    SDSpeakerTopRearLeft, SDSpeakerTopRearCenter, SDSpeakerTopRearRight,
    /// One that has no name here: nothing goes there.
    SDSpeakerOther = -1
};

/// What the plug-in asks of the DAW. Any of them can be missing. Called on the main thread.
typedef struct {
    void *context;
    /// Something that the project keeps has changed.
    void (*edited)(void *context);
    void (*latencyChanged)(void *context);
    /// Its window wants to be that large. false: it stays as it is.
    bool (*resize)(void *context, double width, double height);
    /// Imports what is selected in the DAW, with `SDPluginImportFile`. false: nothing is, or it can't be known.
    bool (*importSelection)(void *context);
} SDCallbacks;

/// `isOffline`: Pro Tools' AudioSuite. The DAW only asks for the sound to render a file: what is played meanwhile is heard on the Mac's output.
void *SDPluginCreate(bool isOffline);
void SDPluginDestroy(void *plugin);
void SDPluginSetCallbacks(void *plugin, SDCallbacks callbacks);

/// On any thread, but not while it renders. `speakers`: of the channels, in their order.
void SDPluginPrepare(void *plugin, double sampleRate, const int32_t *speakers, int32_t channels);
void SDPluginSetOffline(void *plugin, bool isOffline);
void SDPluginReset(void *plugin);
/// On the audio thread. The Sampler, in place of what `channels` has; the Host, on top of it.
void SDPluginRender(void *plugin, float *const *channels, int32_t count, int32_t frames, const SDMessage *messages, int32_t messageCount);
int32_t SDPluginLatency(void *plugin);

/// `take` gets it, before this returns. false: there is none.
bool SDPluginGetState(void *plugin, void *context, void (*take)(void *context, const void *bytes, int64_t count));
bool SDPluginSetState(void *plugin, const void *bytes, int64_t count);

/// On the main thread, as all that follows.
SDSize SDPluginViewSize(void *plugin);
SDSize SDPluginLeastViewSize(void *plugin);
#ifdef _WIN32
/// A window inside `parent` (an `HWND`), in the place of all of it. `scale`: pixels per point.
void *SDPluginOpenView(void *plugin, void *parent, double scale);
void SDPluginSetViewSize(void *view, SDSize size, double scale);
void SDPluginCloseView(void *view);
#else
/// A new `NSView`, retained.
void *SDPluginMakeView(void *plugin);
#endif

/// `length` 0: to its end. In seconds.
void SDPluginImportFile(void *plugin, const char *path, double start, double length, const char *name);
/// Onto the track selected. `speakers` nil: they aren't known.
bool SDPluginImportAudio(void *plugin, const float *const *channels, int32_t count, int64_t frames, double sampleRate, const int32_t *speakers, const char *name);

/// AudioSuite: from here to `SDPluginEndBounce`, `SDPluginRender` gives the last key played, held.
void SDPluginBeginBounce(void *plugin, double sampleRate, const int32_t *speakers, int32_t channels);
void SDPluginEndBounce(void *plugin);

#ifdef __cplusplus
}
#endif

#endif
