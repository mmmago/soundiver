// The Audio Units, version 2, on Apple's AudioUnitSDK: the instruments (Sampler and Host), and the Host as an effect.

#import <AppKit/AppKit.h>
#import <AudioToolbox/AUCocoaUIView.h>
#import <AudioToolbox/AudioToolbox.h>

#include <AudioUnitSDK/AUBase.h>
#include <AudioUnitSDK/AUPlugInDispatch.h>
#include <AudioUnitSDK/MusicDeviceBase.h>

#include <algorithm>
#include <atomic>
#include <limits>
#include <os/lock.h>
#include <vector>

#include "PluginCore.h"

/// A class of its own in each bundle: a DAW can load several.
@interface SD_VIEW_FACTORY : NSObject <AUCocoaUIBase>
@end

namespace {

/// Ours: the plug-in behind the Audio Unit, for its view.
constexpr AudioUnitPropertyID pluginProperty = 64000;
constexpr UInt32 mostChannels = 64;
#define SD_STATE_KEY CFSTR("Soundiver")

const std::vector<AudioChannelLayoutTag> layoutTags = {
    kAudioChannelLayoutTag_Mono, kAudioChannelLayoutTag_Stereo, kAudioChannelLayoutTag_MPEG_3_0_A, kAudioChannelLayoutTag_MPEG_4_0_A, kAudioChannelLayoutTag_Quadraphonic,
    kAudioChannelLayoutTag_MPEG_5_0_A, kAudioChannelLayoutTag_MPEG_5_0_B, kAudioChannelLayoutTag_MPEG_5_0_C, kAudioChannelLayoutTag_MPEG_5_0_D,
    kAudioChannelLayoutTag_MPEG_5_1_A, kAudioChannelLayoutTag_MPEG_5_1_B, kAudioChannelLayoutTag_MPEG_5_1_C, kAudioChannelLayoutTag_MPEG_5_1_D,
    kAudioChannelLayoutTag_MPEG_6_1_A, kAudioChannelLayoutTag_AudioUnit_7_0, kAudioChannelLayoutTag_MPEG_7_1_C,
    kAudioChannelLayoutTag_Atmos_5_1_2, kAudioChannelLayoutTag_Atmos_5_1_4, kAudioChannelLayoutTag_Atmos_7_1_2, kAudioChannelLayoutTag_Atmos_7_1_4,
};

/// The one for a number of channels, when the DAW doesn't say.
AudioChannelLayoutTag standardTag(UInt32 channels) {
    switch (channels) {
        case 1: return kAudioChannelLayoutTag_Mono;
        case 2: return kAudioChannelLayoutTag_Stereo;
        case 3: return kAudioChannelLayoutTag_MPEG_3_0_A;
        case 4: return kAudioChannelLayoutTag_Quadraphonic;
        case 5: return kAudioChannelLayoutTag_MPEG_5_0_A;
        case 6: return kAudioChannelLayoutTag_MPEG_5_1_A;
        case 7: return kAudioChannelLayoutTag_AudioUnit_7_0;
        case 8: return kAudioChannelLayoutTag_MPEG_7_1_C;
        case 10: return kAudioChannelLayoutTag_Atmos_7_1_2;
        case 12: return kAudioChannelLayoutTag_Atmos_7_1_4;
        default: return kAudioChannelLayoutTag_Unknown;
    }
}

/// `hasRear`: in 7.1, "Ls" is at the side.
int32_t speaker(AudioChannelLabel label, bool hasRear) {
    switch (label) {
        case kAudioChannelLabel_Mono: return SDSpeakerMono;
        case kAudioChannelLabel_Left: return SDSpeakerLeft;
        case kAudioChannelLabel_Right: return SDSpeakerRight;
        case kAudioChannelLabel_Center: return SDSpeakerCenter;
        case kAudioChannelLabel_LFEScreen: return SDSpeakerLFE;
        case kAudioChannelLabel_LFE2: return SDSpeakerLFE2;
        case kAudioChannelLabel_LeftSurround: return hasRear ? SDSpeakerLeftSide : SDSpeakerLeftSurround;
        case kAudioChannelLabel_RightSurround: return hasRear ? SDSpeakerRightSide : SDSpeakerRightSurround;
        case kAudioChannelLabel_LeftSurroundDirect: case kAudioChannelLabel_LeftSideSurround: return SDSpeakerLeftSide;
        case kAudioChannelLabel_RightSurroundDirect: case kAudioChannelLabel_RightSideSurround: return SDSpeakerRightSide;
        case kAudioChannelLabel_RearSurroundLeft: case kAudioChannelLabel_LeftBackSurround: return SDSpeakerLeftRear;
        case kAudioChannelLabel_RearSurroundRight: case kAudioChannelLabel_RightBackSurround: return SDSpeakerRightRear;
        case kAudioChannelLabel_CenterSurround: return SDSpeakerCenterSurround;
        case kAudioChannelLabel_LeftCenter: return SDSpeakerLeftCenter;
        case kAudioChannelLabel_RightCenter: return SDSpeakerRightCenter;
        case kAudioChannelLabel_LeftWide: return SDSpeakerLeftWide;
        case kAudioChannelLabel_RightWide: return SDSpeakerRightWide;
        case kAudioChannelLabel_VerticalHeightLeft: return SDSpeakerTopFrontLeft;
        case kAudioChannelLabel_VerticalHeightCenter: return SDSpeakerTopFrontCenter;
        case kAudioChannelLabel_VerticalHeightRight: return SDSpeakerTopFrontRight;
        case kAudioChannelLabel_LeftTopMiddle: return SDSpeakerTopSideLeft;
        case kAudioChannelLabel_RightTopMiddle: return SDSpeakerTopSideRight;
        case kAudioChannelLabel_TopCenterSurround: return SDSpeakerTopCenter;
        case kAudioChannelLabel_TopBackLeft: case kAudioChannelLabel_LeftTopRear: return SDSpeakerTopRearLeft;
        case kAudioChannelLabel_TopBackCenter: case kAudioChannelLabel_CenterTopRear: return SDSpeakerTopRearCenter;
        case kAudioChannelLabel_TopBackRight: case kAudioChannelLabel_RightTopRear: return SDSpeakerTopRearRight;
        default: return SDSpeakerOther;
    }
}

/// The speaker of each channel, in the order of the layout.
std::vector<int32_t> speakers(const AudioChannelLayout *layout, UInt32 channels) {
    std::vector<int32_t> result(channels, SDSpeakerOther);
    std::vector<uint8_t> described;
    AudioChannelLayoutTag tag = layout ? layout->mChannelLayoutTag : standardTag(channels);
    if (tag != kAudioChannelLayoutTag_UseChannelDescriptions) {
        UInt32 size = 0, bitmap = layout ? layout->mChannelBitmap : 0;
        bool isBitmap = tag == kAudioChannelLayoutTag_UseChannelBitmap;
        AudioFormatPropertyID property = isBitmap ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag;
        const void *key = isBitmap ? (const void *)&bitmap : (const void *)&tag;
        if (AudioFormatGetPropertyInfo(property, 4, key, &size) != noErr || size < sizeof(AudioChannelLayout)) return result;
        described.resize(size);
        if (AudioFormatGetProperty(property, 4, key, &size, described.data()) != noErr) return result;
        layout = reinterpret_cast<const AudioChannelLayout *>(described.data());
    }
    bool hasRear = false;
    UInt32 count = std::min(channels, layout->mNumberChannelDescriptions);
    for (UInt32 i = 0; i < count; i++) {
        AudioChannelLabel label = layout->mChannelDescriptions[i].mChannelLabel;
        if (label == kAudioChannelLabel_RearSurroundLeft || label == kAudioChannelLabel_LeftBackSurround) hasRear = true;
    }
    for (UInt32 i = 0; i < count; i++) result[i] = speaker(layout->mChannelDescriptions[i].mChannelLabel, hasRear);
    return result;
}

/// Over `AUBase`, or `MusicDeviceBase` for an instrument.
template <class Base, bool isEffect>
class SDUnit : public Base {
public:
    template <class... Arguments>
    explicit SDUnit(Arguments... arguments) : Base(arguments...) {
        Base::CreateElements();
        plugin = SDPluginCreate(false);
        pending.reserve(4096);
        messages.reserve(4096);
        SDPluginSetCallbacks(plugin, {
            .context = this,
            .edited = [](void *unit) { static_cast<SDUnit *>(unit)->PropertyChanged(kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0); },
            .latencyChanged = [](void *unit) { static_cast<SDUnit *>(unit)->updateLatency(); },
        });
    }

    ~SDUnit() override { SDPluginDestroy(plugin); }

    // MARK: Channels

    bool StreamFormatWritable(AudioUnitScope, AudioUnitElement) override { return !this->IsInitialized(); }

    UInt32 SupportedNumChannels(const AUChannelInfo **info) override {
        static const AUChannelInfo instrument[] = {{0, 1}, {0, 2}, {0, 3}, {0, 4}, {0, 5}, {0, 6}, {0, 7}, {0, 8}, {0, 10}, {0, 12}};
        static const AUChannelInfo effect[] = {{1, 1}, {2, 2}, {3, 3}, {4, 4}, {5, 5}, {6, 6}, {7, 7}, {8, 8}, {10, 10}, {12, 12}};
        if (info) *info = isEffect ? effect : instrument;
        return 10;
    }

    std::vector<AudioChannelLayoutTag> GetChannelLayoutTags(AudioUnitScope scope, AudioUnitElement) override {
        if (scope == kAudioUnitScope_Input && !isEffect) return {};
        return layoutTags;
    }

    OSStatus SetAudioChannelLayout(AudioUnitScope scope, AudioUnitElement element, const AudioChannelLayout *layout) override {
        OSStatus status = Base::SetAudioChannelLayout(scope, element, layout);
        if (status == noErr && scope == kAudioUnitScope_Output && this->IsInitialized()) prepare();
        return status;
    }

    OSStatus Initialize() override {
        UInt32 channels = this->Output(0).NumberChannels();
        const AUChannelInfo *info;
        UInt32 count = SupportedNumChannels(&info);
        if (std::none_of(info, info + count, [&](const AUChannelInfo &each) { return UInt32(each.outChannels) == channels; })) return kAudioUnitErr_FormatNotSupported;
        if (isEffect && this->Input(0).NumberChannels() != channels) return kAudioUnitErr_FormatNotSupported;
        prepare();
        return noErr;
    }

    OSStatus Reset(AudioUnitScope scope, AudioUnitElement element) override {
        os_unfair_lock_lock(&lock);
        pending.clear();
        os_unfair_lock_unlock(&lock);
        if (this->IsInitialized()) SDPluginReset(plugin);
        return Base::Reset(scope, element);
    }

    // MARK: Properties

    OSStatus GetPropertyInfo(AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, UInt32 &size, bool &isWritable) override {
        if (scope == kAudioUnitScope_Global) {
            switch (property) {
                case kAudioUnitProperty_CocoaUI: size = sizeof(AudioUnitCocoaViewInfo); isWritable = false; return noErr;
                case kAudioUnitProperty_OfflineRender: size = sizeof(UInt32); isWritable = true; return noErr;
                case pluginProperty: size = sizeof(void *); isWritable = false; return noErr;
                case kAudioUnitProperty_BypassEffect:
                    if (!isEffect) break;
                    size = sizeof(UInt32);
                    isWritable = true;
                    return noErr;
                default: break;
            }
        }
        return Base::GetPropertyInfo(property, scope, element, size, isWritable);
    }

    OSStatus GetProperty(AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, void *data) override {
        if (scope == kAudioUnitScope_Global) {
            switch (property) {
                case kAudioUnitProperty_CocoaUI: {
                    auto *info = static_cast<AudioUnitCocoaViewInfo *>(data);
                    NSBundle *bundle = [NSBundle bundleForClass:SD_VIEW_FACTORY.class];
                    info->mCocoaAUViewBundleLocation = (__bridge_retained CFURLRef)bundle.bundleURL;
                    info->mCocoaAUViewClass[0] = (__bridge_retained CFStringRef)NSStringFromClass(SD_VIEW_FACTORY.class);
                    return noErr;
                }
                case kAudioUnitProperty_OfflineRender: *static_cast<UInt32 *>(data) = isOffline; return noErr;
                case pluginProperty: *static_cast<void **>(data) = plugin; return noErr;
                case kAudioUnitProperty_BypassEffect:
                    if (!isEffect) break;
                    *static_cast<UInt32 *>(data) = isBypassed;
                    return noErr;
                default: break;
            }
        }
        return Base::GetProperty(property, scope, element, data);
    }

    OSStatus SetProperty(AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, const void *data, UInt32 size) override {
        if (scope == kAudioUnitScope_Global && property == kAudioUnitProperty_OfflineRender) {
            if (size < sizeof(UInt32)) return kAudioUnitErr_InvalidPropertyValue;
            isOffline = *static_cast<const UInt32 *>(data) != 0;
            SDPluginSetOffline(plugin, isOffline);
            return noErr;
        }
        if (isEffect && scope == kAudioUnitScope_Global && property == kAudioUnitProperty_BypassEffect) {
            if (size < sizeof(UInt32)) return kAudioUnitErr_InvalidPropertyValue;
            isBypassed = *static_cast<const UInt32 *>(data) != 0;
            return noErr;
        }
        return Base::SetProperty(property, scope, element, data, size);
    }

    // MARK: Project

    OSStatus SaveState(CFPropertyListRef *data) override {
        OSStatus status = Base::SaveState(data);
        if (status != noErr) return status;
        CFDataRef state = nullptr;
        SDPluginGetState(plugin, &state, [](void *state, const void *bytes, int64_t count) {
            *static_cast<CFDataRef *>(state) = CFDataCreate(kCFAllocatorDefault, static_cast<const UInt8 *>(bytes), CFIndex(count));
        });
        if (state) {
            CFDictionarySetValue((CFMutableDictionaryRef)*data, SD_STATE_KEY, state);
            CFRelease(state);
        }
        return noErr;
    }

    OSStatus RestoreState(CFPropertyListRef list) override {
        OSStatus status = Base::RestoreState(list);
        if (status != noErr) return status;
        CFTypeRef state = CFDictionaryGetValue((CFDictionaryRef)list, SD_STATE_KEY);
        // Without any, a preset of the DAW made before: left as it is.
        if (state && CFGetTypeID(state) == CFDataGetTypeID() && !SDPluginSetState(plugin, CFDataGetBytePtr((CFDataRef)state), CFDataGetLength((CFDataRef)state))) return kAudioUnitErr_InvalidPropertyValue;
        return noErr;
    }

    // MARK: Sound

    bool CanScheduleParameters() const override { return false; }
    bool SupportsTail() override { return true; }
    /// What it plays doesn't come from the track.
    Float64 GetTailTime() override { return std::numeric_limits<Float64>::infinity(); }
    Float64 GetLatency() override { return sampleRate > 0 ? latency.load() / sampleRate.load() : 0; }

    OSStatus Render(AudioUnitRenderActionFlags &flags, const AudioTimeStamp &time, UInt32 frames) override {
        AudioBufferList &output = this->Output(0).PrepareBuffer(frames);
        UInt32 channels = std::min(output.mNumberBuffers, mostChannels);
        float *pointers[mostChannels];
        for (UInt32 i = 0; i < channels; i++) pointers[i] = static_cast<float *>(output.mBuffers[i].mData);
        if constexpr (isEffect) {
            // Without anything before it, it still plays.
            bool hasInput = this->HasInput(0) && this->Input(0).PullInput(flags, time, 0, frames) == noErr;
            AudioBufferList *input = hasInput ? &this->Input(0).GetBufferList() : nullptr;
            for (UInt32 i = 0; i < channels; i++) {
                if (input && i < input->mNumberBuffers) memcpy(pointers[i], input->mBuffers[i].mData, frames * sizeof(float));
                else memset(pointers[i], 0, frames * sizeof(float));
            }
        } else {
            for (UInt32 i = 0; i < channels; i++) memset(pointers[i], 0, frames * sizeof(float));
        }
        messages.clear();
        if (os_unfair_lock_trylock(&lock)) {
            std::swap(messages, pending);
            os_unfair_lock_unlock(&lock);
        }
        // Few, and nearly always in order: nothing is allocated.
        for (size_t i = 1; i < messages.size(); i++)
            for (size_t j = i; j > 0 && messages[j].frame < messages[j - 1].frame; j--) std::swap(messages[j], messages[j - 1]);
        if (!isBypassed) SDPluginRender(plugin, pointers, int32_t(channels), int32_t(frames), messages.data(), int32_t(messages.size()));
        flags &= ~kAudioUnitRenderAction_OutputIsSilence;
        return noErr;
    }

protected:
    void push(UInt32 status, UInt32 first, UInt32 second, UInt32 frame) {
        os_unfair_lock_lock(&lock);
        // Past its room, it would allocate: never in one block.
        if (pending.size() < pending.capacity()) pending.push_back({int64_t(frame), uint8_t(status), uint8_t(first), uint8_t(second)});
        os_unfair_lock_unlock(&lock);
    }

private:
    void *plugin = nullptr;
    bool isOffline = false;
    std::atomic<bool> isBypassed{false};
    std::atomic<int32_t> latency{0};
    std::atomic<double> sampleRate{0};
    os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    std::vector<SDMessage> pending, messages;

    void prepare() {
        auto &output = this->Output(0);
        UInt32 channels = output.NumberChannels(), size = 0;
        bool isWritable = false;
        std::vector<uint8_t> layout;
        // With a tag alone, it stops before the descriptions.
        if ((size = output.GetAudioChannelLayout(nullptr, isWritable)) >= offsetof(AudioChannelLayout, mChannelDescriptions)) {
            layout.resize(std::max<size_t>(size, sizeof(AudioChannelLayout)));
            output.GetAudioChannelLayout(reinterpret_cast<AudioChannelLayout *>(layout.data()), isWritable);
        }
        auto list = speakers(layout.empty() ? nullptr : reinterpret_cast<AudioChannelLayout *>(layout.data()), channels);
        sampleRate = output.GetStreamFormat().mSampleRate;
        SDPluginPrepare(plugin, sampleRate, list.data(), int32_t(channels));
        // Otherwise told later: the main thread may be waiting for this one.
        if (NSThread.isMainThread) latency = SDPluginLatency(plugin);
    }

    void updateLatency() {
        latency = SDPluginLatency(plugin);
        this->PropertyChanged(kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0);
    }
};

} // namespace

class SDInstrument : public SDUnit<ausdk::MusicDeviceBase, false> {
public:
    explicit SDInstrument(AudioComponentInstance instance) : SDUnit(instance, 0u, 1u, 0u) {}

    OSStatus HandleMIDIEvent(UInt8 status, UInt8 channel, UInt8 first, UInt8 second, UInt32 frame) override {
        if (!IsInitialized()) return kAudioUnitErr_Uninitialized;
        push(status | channel, first, second, frame);
        return noErr;
    }

    OSStatus StartNote(MusicDeviceInstrumentID, MusicDeviceGroupID, NoteInstanceID *note, UInt32 frame, const MusicDeviceNoteParams &params) override {
        auto pitch = UInt32(std::clamp(params.mPitch, 0.f, 127.f));
        push(0x90, pitch, UInt32(std::clamp(params.mVelocity, 1.f, 127.f)), frame);
        if (note) *note = pitch;
        return noErr;
    }

    OSStatus StopNote(MusicDeviceGroupID, NoteInstanceID note, UInt32 frame) override {
        push(0x80, note & 0x7F, 0, frame);
        return noErr;
    }
};
AUSDK_COMPONENT_ENTRY(ausdk::AUMusicDeviceFactory, SDInstrument)

#if SD_HAS_EFFECT
class SDEffect : public SDUnit<ausdk::AUBase, true> {
public:
    explicit SDEffect(AudioComponentInstance instance) : SDUnit(instance, 1u, 1u, 0u) {}
};
AUSDK_COMPONENT_ENTRY(ausdk::AUBaseFactory, SDEffect)
#endif

@implementation SD_VIEW_FACTORY

- (unsigned)interfaceVersion { return 0; }

- (NSView *)uiViewForAudioUnit:(AudioUnit)unit withSize:(NSSize)size {
    void *plugin = nullptr;
    UInt32 bytes = sizeof(plugin);
    if (AudioUnitGetProperty(unit, pluginProperty, kAudioUnitScope_Global, 0, &plugin, &bytes) != noErr || !plugin) return nil;
    return (__bridge_transfer NSView *)SDPluginMakeView(plugin);
}

@end
