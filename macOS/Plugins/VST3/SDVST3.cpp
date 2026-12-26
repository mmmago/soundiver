// The VST3 plug-ins, on Steinberg's interfaces only (Vendor/VST3SDK): the Sampler, and the Host as an instrument and as an effect. One object is both the component and its controller.

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/base/ipluginbase.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/gui/iplugviewcontentscalesupport.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivstcomponent.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivsthostapplication.h"
#include "pluginterfaces/vst/ivstmidicontrollers.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "pluginterfaces/vst/ivstunits.h"
#include "pluginterfaces/vst/vstspeaker.h"
// The component and the controller both have a state: with the same names, one would be written and read twice. As in Steinberg's own SingleComponentEffect.
#define getState getEditorState
#define setState setEditorState
#include "pluginterfaces/vst/ivsteditcontroller.h"
#undef getState
#undef setState

#include "PluginCore.h"
#include "SDVST3View.h"

using namespace Steinberg;

#define SD_VERSION_TEXT_(version) #version
#define SD_VERSION_TEXT(version) SD_VERSION_TEXT_(version)

/// REAPER's own, from the host context (reaper_vst3_interfaces.h).
class IReaperHostApplication : public FUnknown {
public:
    virtual void *PLUGIN_API getReaperApi(CStringA name) = 0;
    virtual void *PLUGIN_API getReaperParent(uint32 which) = 0;
    virtual void *PLUGIN_API reaperExtended(uint32 call, void *first, void *second, void *third) = 0;
};

namespace {

constexpr int32 mostChannels = 64;
/// The controllers of MIDI come as parameters: from here on, by number, then the pressure and the bend.
constexpr Vst::ParamID firstController = 1000;
constexpr int32 controllerCount = Vst::kPitchBend + 1;
const TUID reaperID = INLINE_UID(0x79655E36, 0x77EE4267, 0xA573FEF7, 0x4912C27C);
const char stateMark[4] = {'S', 'D', 'P', '1'};

struct Kind {
    TUID id;
    const char *name, *category;
    bool isEffect;
};
/// Never to be changed: projects refer to them.
const Kind kinds[] = {
#if SD_IS_HOST
    {INLINE_UID(0x534F554E, 0x44495645, 0x52484F53, 0x54494E31), "Host", "Instrument|External", false},
    {INLINE_UID(0x534F554E, 0x44495645, 0x52484F53, 0x54465831), "Host", "Fx|External", true},
#else
    {INLINE_UID(0x534F554E, 0x44495645, 0x5253414D, 0x504C5231), "Sampler", "Instrument|Sampler", false},
#endif
};

void copy(const char *text, Vst::TChar *result, size_t count = 128) {
    size_t i = 0;
    for (; text[i] && i + 1 < count; i++) result[i] = Vst::TChar(text[i]);
    result[i] = 0;
}

bool isSame(const TUID a, const TUID b) { return std::memcmp(a, b, sizeof(TUID)) == 0; }

/// The channels are in the order of the bits.
std::vector<int32_t> speakers(Vst::SpeakerArrangement arrangement) {
    bool hasSides = arrangement & Vst::kSpeakerSl;
    std::vector<int32_t> list;
    for (int bit = 0; bit < 64; bit++) {
        Vst::Speaker speaker = Vst::Speaker(1) << bit;
        if (!(arrangement & speaker)) continue;
        int32_t result = SDSpeakerOther;
        switch (speaker) {
            case Vst::kSpeakerM: result = SDSpeakerMono; break;
            case Vst::kSpeakerL: result = SDSpeakerLeft; break;
            case Vst::kSpeakerR: result = SDSpeakerRight; break;
            case Vst::kSpeakerC: result = SDSpeakerCenter; break;
            case Vst::kSpeakerLfe: result = SDSpeakerLFE; break;
            case Vst::kSpeakerLfe2: result = SDSpeakerLFE2; break;
            // With side ones, those are at the rear.
            case Vst::kSpeakerLs: result = hasSides ? SDSpeakerLeftRear : SDSpeakerLeftSurround; break;
            case Vst::kSpeakerRs: result = hasSides ? SDSpeakerRightRear : SDSpeakerRightSurround; break;
            case Vst::kSpeakerSl: result = SDSpeakerLeftSide; break;
            case Vst::kSpeakerSr: result = SDSpeakerRightSide; break;
            case Vst::kSpeakerCs: result = SDSpeakerCenterSurround; break;
            case Vst::kSpeakerLc: result = SDSpeakerLeftCenter; break;
            case Vst::kSpeakerRc: result = SDSpeakerRightCenter; break;
            case Vst::kSpeakerLw: result = SDSpeakerLeftWide; break;
            case Vst::kSpeakerRw: result = SDSpeakerRightWide; break;
            case Vst::kSpeakerTfl: result = SDSpeakerTopFrontLeft; break;
            case Vst::kSpeakerTfc: result = SDSpeakerTopFrontCenter; break;
            case Vst::kSpeakerTfr: result = SDSpeakerTopFrontRight; break;
            case Vst::kSpeakerTsl: result = SDSpeakerTopSideLeft; break;
            case Vst::kSpeakerTsr: result = SDSpeakerTopSideRight; break;
            case Vst::kSpeakerTc: result = SDSpeakerTopCenter; break;
            case Vst::kSpeakerTrl: result = SDSpeakerTopRearLeft; break;
            case Vst::kSpeakerTrc: result = SDSpeakerTopRearCenter; break;
            case Vst::kSpeakerTrr: result = SDSpeakerTopRearRight; break;
            default: break;
        }
        list.push_back(result);
    }
    return list;
}

class Plugin;

class View final : public IPlugView
#if SMTG_OS_WINDOWS
    , public IPlugViewContentScaleSupport
#endif
{
public:
    explicit View(Plugin *owner);
    virtual ~View();

    tresult PLUGIN_API queryInterface(const TUID id, void **object) override {
        if (isSame(id, FUnknown::iid) || isSame(id, IPlugView::iid)) {
            *object = static_cast<IPlugView *>(this);
            addRef();
            return kResultOk;
        }
#if SMTG_OS_WINDOWS
        if (isSame(id, IPlugViewContentScaleSupport::iid)) {
            *object = static_cast<IPlugViewContentScaleSupport *>(this);
            addRef();
            return kResultOk;
        }
#endif
        *object = nullptr;
        return kNoInterface;
    }
    uint32 PLUGIN_API addRef() override { return ++references; }
    uint32 PLUGIN_API release() override {
        uint32 left = --references;
        if (left == 0) delete this;
        return left;
    }

    tresult PLUGIN_API isPlatformTypeSupported(FIDString type) override { return type && std::strcmp(type, systemViewType) == 0 ? kResultTrue : kResultFalse; }
    tresult PLUGIN_API attached(void *parent, FIDString type) override;
    tresult PLUGIN_API removed() override {
        if (view) closeView(view);
        view = nullptr;
        return kResultOk;
    }
    // The DAW keeps the wheel and the keys: the view sees what it needs by itself.
    tresult PLUGIN_API onWheel(float) override { return kResultFalse; }
    tresult PLUGIN_API onKeyDown(char16, int16, int16) override { return kResultFalse; }
    tresult PLUGIN_API onKeyUp(char16, int16, int16) override { return kResultFalse; }
    tresult PLUGIN_API getSize(ViewRect *size) override;
    tresult PLUGIN_API onSize(ViewRect *size) override {
        if (!size) return kInvalidArgument;
        now = {size->getWidth() / scale, size->getHeight() / scale};
        if (view) setViewSize(view, now, scale);
        return kResultOk;
    }
    tresult PLUGIN_API onFocus(TBool) override { return kResultOk; }
    tresult PLUGIN_API setFrame(IPlugFrame *newFrame) override {
        frame = newFrame;
        return kResultOk;
    }
    tresult PLUGIN_API canResize() override { return SD_IS_HOST ? kResultFalse : kResultTrue; }
    tresult PLUGIN_API checkSizeConstraint(ViewRect *size) override;

    bool resize(double width, double height) {
        if (!frame) return false;
        ViewRect size = rect({width, height});
        return frame->resizeView(this, &size) == kResultTrue;
    }

#if SMTG_OS_WINDOWS
    /// The DAW knows better than its window, which may let Windows stretch it.
    tresult PLUGIN_API setContentScaleFactor(ScaleFactor factor) override {
        if (factor <= 0) return kInvalidArgument;
        isScaleGiven = true;
        scale = factor;
        if (view) setViewSize(view, now, scale);
        return kResultOk;
    }
#endif

private:
    std::atomic<uint32> references{1};
    Plugin *owner;
    IPlugFrame *frame = nullptr;
    void *view = nullptr;
    /// While it's open.
    SDSize now = {};
    /// The DAW's units per point.
    double scale = 1;
    bool isScaleGiven = false;

    ViewRect rect(SDSize size) const { return ViewRect(0, 0, int32(std::ceil(size.width * scale)), int32(std::ceil(size.height * scale))); }
};

class Plugin final : public Vst::IComponent, public Vst::IAudioProcessor, public Vst::IEditController, public Vst::IMidiMapping, public Vst::IProcessContextRequirements {
public:
    explicit Plugin(const Kind &kind) : kind(kind) {
        startSystem();
        plugin = SDPluginCreate(false);
        messages.reserve(4096);
        SDPluginSetCallbacks(plugin, {
            .context = this,
            .edited = [](void *self) {
                FUnknownPtr<Vst::IComponentHandler2> handler(static_cast<Plugin *>(self)->handler);
                if (handler) handler->setDirty(true);
            },
            .latencyChanged = [](void *self) {
                auto *plugin = static_cast<Plugin *>(self);
                plugin->latency = SDPluginLatency(plugin->plugin);
                if (plugin->handler) plugin->handler->restartComponent(Vst::kLatencyChanged);
            },
            .resize = [](void *self, double width, double height) {
                auto *view = static_cast<Plugin *>(self)->view;
                return view && view->resize(width, height);
            },
            .importSelection = [](void *self) { return static_cast<Plugin *>(self)->importSelection(); },
        });
    }

    virtual ~Plugin() {
        SDPluginDestroy(plugin);
        stopSystem();
    }

    // MARK: FUnknown

    tresult PLUGIN_API queryInterface(const TUID id, void **object) override {
        *object = nullptr;
        if (isSame(id, FUnknown::iid) || isSame(id, IPluginBase::iid) || isSame(id, Vst::IComponent::iid)) *object = static_cast<Vst::IComponent *>(this);
        else if (isSame(id, Vst::IAudioProcessor::iid)) *object = static_cast<Vst::IAudioProcessor *>(this);
        else if (isSame(id, Vst::IEditController::iid)) *object = static_cast<Vst::IEditController *>(this);
        else if (isSame(id, Vst::IMidiMapping::iid) && hasMIDI()) *object = static_cast<Vst::IMidiMapping *>(this);
        else if (isSame(id, Vst::IProcessContextRequirements::iid)) *object = static_cast<Vst::IProcessContextRequirements *>(this);
        if (!*object) return kNoInterface;
        addRef();
        return kResultOk;
    }
    uint32 PLUGIN_API addRef() override { return ++references; }
    uint32 PLUGIN_API release() override {
        uint32 left = --references;
        if (left == 0) delete this;
        return left;
    }

    // MARK: IPluginBase

    /// Called twice by some: as the component, then as the controller.
    tresult PLUGIN_API initialize(FUnknown *context) override {
        if (context && !this->context) this->context = context;
        return kResultOk;
    }
    tresult PLUGIN_API terminate() override {
        context = nullptr;
        handler = nullptr;
        return kResultOk;
    }

    // MARK: IComponent

    tresult PLUGIN_API getControllerClassId(TUID) override { return kNotImplemented; }
    tresult PLUGIN_API setIoMode(Vst::IoMode) override { return kNotImplemented; }
    int32 PLUGIN_API getBusCount(Vst::MediaType type, Vst::BusDirection direction) override {
        if (type == Vst::kAudio) return direction == Vst::kOutput || kind.isEffect ? 1 : 0;
        return direction == Vst::kInput && !kind.isEffect ? 1 : 0;
    }
    tresult PLUGIN_API getBusInfo(Vst::MediaType type, Vst::BusDirection direction, int32 index, Vst::BusInfo &bus) override {
        if (index < 0 || index >= getBusCount(type, direction)) return kInvalidArgument;
        bus.mediaType = type;
        bus.direction = direction;
        bus.channelCount = type == Vst::kAudio ? Vst::SpeakerArr::getChannelCount(arrangement) : 16;
        copy(type == Vst::kEvent ? "MIDI" : direction == Vst::kInput ? "Input" : "Output", bus.name);
        bus.busType = Vst::kMain;
        bus.flags = Vst::BusInfo::kDefaultActive;
        return kResultOk;
    }
    tresult PLUGIN_API getRoutingInfo(Vst::RoutingInfo &, Vst::RoutingInfo &) override { return kNotImplemented; }
    tresult PLUGIN_API activateBus(Vst::MediaType type, Vst::BusDirection direction, int32 index, TBool) override {
        return index >= 0 && index < getBusCount(type, direction) ? kResultOk : kInvalidArgument;
    }
    tresult PLUGIN_API setActive(TBool isActive) override {
        if (isActive) {
            auto list = speakers(arrangement);
            SDPluginPrepare(plugin, setup.sampleRate, list.data(), int32_t(list.size()));
            SDPluginSetOffline(plugin, setup.processMode == Vst::kOffline);
            if (isMainThread()) latency = SDPluginLatency(plugin);
        } else {
            SDPluginReset(plugin);
        }
        return kResultOk;
    }
    tresult PLUGIN_API setState(IBStream *stream) override {
        char mark[4];
        uint32 size = 0;
        if (!stream || !readAll(stream, mark, 4) || std::memcmp(mark, stateMark, 4) != 0 || !readAll(stream, &size, 4) || size > (256u << 20)) return kResultFalse;
        std::vector<char> data(size);
        if (!readAll(stream, data.data(), int32(size))) return kResultFalse;
        return SDPluginSetState(plugin, data.data(), size) ? kResultOk : kResultFalse;
    }
    tresult PLUGIN_API getState(IBStream *stream) override {
        if (!stream) return kInvalidArgument;
        std::vector<char> data;
        if (!SDPluginGetState(plugin, &data, [](void *data, const void *bytes, int64_t count) {
            static_cast<std::vector<char> *>(data)->assign(static_cast<const char *>(bytes), static_cast<const char *>(bytes) + count);
        })) return kResultFalse;
        uint32 size = uint32(data.size());
        if (stream->write(const_cast<char *>(stateMark), 4) != kResultOk || stream->write(&size, 4) != kResultOk) return kResultFalse;
        return stream->write(data.data(), int32(size)) == kResultOk ? kResultOk : kResultFalse;
    }

    // MARK: IAudioProcessor

    tresult PLUGIN_API setBusArrangements(Vst::SpeakerArrangement *inputs, int32 inputCount, Vst::SpeakerArrangement *outputs, int32 outputCount) override {
        if (outputCount != 1 || inputCount != (kind.isEffect ? 1 : 0)) return kResultFalse;
        int32 channels = Vst::SpeakerArr::getChannelCount(outputs[0]);
        if (channels < 1 || channels > mostChannels || (kind.isEffect && inputs[0] != outputs[0])) return kResultFalse;
        arrangement = outputs[0];
        return kResultTrue;
    }
    tresult PLUGIN_API getBusArrangement(Vst::BusDirection direction, int32 index, Vst::SpeakerArrangement &result) override {
        if (index < 0 || index >= getBusCount(Vst::kAudio, direction)) return kInvalidArgument;
        result = arrangement;
        return kResultOk;
    }
    tresult PLUGIN_API canProcessSampleSize(int32 size) override { return size == Vst::kSample32 ? kResultTrue : kResultFalse; }
    uint32 PLUGIN_API getLatencySamples() override { return uint32(std::max(0, latency.load())); }
    tresult PLUGIN_API setupProcessing(Vst::ProcessSetup &newSetup) override {
        if (newSetup.symbolicSampleSize != Vst::kSample32) return kResultFalse;
        setup = newSetup;
        return kResultOk;
    }
    tresult PLUGIN_API setProcessing(TBool) override { return kResultOk; }
    /// What it plays doesn't come from the track.
    uint32 PLUGIN_API getTailSamples() override { return Vst::kInfiniteTail; }

    tresult PLUGIN_API process(Vst::ProcessData &data) override {
        messages.clear();
        readEvents(data.inputEvents);
        readControllers(data.inputParameterChanges);
        // Without any sound, only what is above: it isn't lost.
        if (data.numSamples <= 0 || data.numOutputs < 1 || !data.outputs || !data.outputs[0].channelBuffers32) {
            SDPluginRender(plugin, pointers, 0, 0, messages.data(), int32_t(messages.size()));
            return kResultOk;
        }
        for (size_t i = 1; i < messages.size(); i++)
            for (size_t j = i; j > 0 && messages[j].frame < messages[j - 1].frame; j--) std::swap(messages[j], messages[j - 1]);
        auto &output = data.outputs[0];
        int32 channels = std::min(output.numChannels, mostChannels);
        size_t bytes = size_t(data.numSamples) * sizeof(float);
        for (int32 i = 0; i < channels; i++) {
            pointers[i] = output.channelBuffers32[i];
            float *input = kind.isEffect && data.numInputs > 0 && data.inputs[0].channelBuffers32 && i < data.inputs[0].numChannels ? data.inputs[0].channelBuffers32[i] : nullptr;
            if (!input) std::memset(pointers[i], 0, bytes);
            else if (input != pointers[i]) std::memmove(pointers[i], input, bytes);
        }
        SDPluginRender(plugin, pointers, channels, data.numSamples, messages.data(), int32_t(messages.size()));
        output.silenceFlags = 0;
        return kResultOk;
    }

    /// Neither the tempo nor the transport.
    uint32 PLUGIN_API getProcessContextRequirements() override { return 0; }

    // MARK: IEditController

    tresult PLUGIN_API setComponentState(IBStream *) override { return kResultOk; }
    tresult PLUGIN_API setEditorState(IBStream *) override { return kResultOk; }
    tresult PLUGIN_API getEditorState(IBStream *) override { return kResultOk; }
    int32 PLUGIN_API getParameterCount() override { return hasMIDI() ? controllerCount : 0; }
    tresult PLUGIN_API getParameterInfo(int32 index, Vst::ParameterInfo &info) override {
        if (index < 0 || index >= getParameterCount()) return kInvalidArgument;
        info = {};
        info.id = firstController + Vst::ParamID(index);
        std::string title = index == Vst::kAfterTouch ? "MIDI Pressure" : index == Vst::kPitchBend ? "MIDI Pitch Bend" : "MIDI CC " + std::to_string(index);
        copy(title.c_str(), info.title);
        copy(title.c_str(), info.shortTitle);
        info.defaultNormalizedValue = index == Vst::kPitchBend ? 0.5 : 0;
        info.unitId = Vst::kRootUnitId;
        info.flags = Vst::ParameterInfo::kIsHidden;
        return kResultOk;
    }
    tresult PLUGIN_API getParamStringByValue(Vst::ParamID id, Vst::ParamValue value, Vst::String128 text) override {
        if (!isController(id)) return kInvalidArgument;
        copy(std::to_string(int(std::lround(value * 127))).c_str(), text);
        return kResultOk;
    }
    tresult PLUGIN_API getParamValueByString(Vst::ParamID id, Vst::TChar *text, Vst::ParamValue &value) override {
        if (!isController(id) || !text) return kInvalidArgument;
        int number = 0;
        for (; *text >= '0' && *text <= '9' && number < 1000; text++) number = number * 10 + (*text - '0');
        value = std::min(number, 127) / 127.0;
        return kResultOk;
    }
    Vst::ParamValue PLUGIN_API normalizedParamToPlain(Vst::ParamID, Vst::ParamValue value) override { return value; }
    Vst::ParamValue PLUGIN_API plainParamToNormalized(Vst::ParamID, Vst::ParamValue value) override { return value; }
    Vst::ParamValue PLUGIN_API getParamNormalized(Vst::ParamID id) override { return isController(id) ? values[id - firstController].load() : 0; }
    tresult PLUGIN_API setParamNormalized(Vst::ParamID id, Vst::ParamValue value) override {
        if (!isController(id)) return kInvalidArgument;
        values[id - firstController] = value;
        return kResultOk;
    }
    tresult PLUGIN_API setComponentHandler(Vst::IComponentHandler *newHandler) override {
        handler = newHandler;
        return kResultOk;
    }
    IPlugView *PLUGIN_API createView(FIDString name) override {
        if (!name || std::strcmp(name, Vst::ViewType::kEditor) != 0) return nullptr;
        return new View(this);
    }

    // MARK: IMidiMapping

    tresult PLUGIN_API getMidiControllerAssignment(int32 bus, int16, Vst::CtrlNumber controller, Vst::ParamID &id) override {
        if (bus != 0 || controller < 0 || controller >= controllerCount) return kResultFalse;
        id = firstController + Vst::ParamID(controller);
        return kResultTrue;
    }

    void *plugin = nullptr;
    /// The one that is open.
    View *view = nullptr;

private:
    std::atomic<uint32> references{1};
    const Kind &kind;
    IPtr<FUnknown> context;
    IPtr<Vst::IComponentHandler> handler;
    Vst::SpeakerArrangement arrangement = Vst::SpeakerArr::kStereo;
    Vst::ProcessSetup setup{Vst::kRealtime, Vst::kSample32, 1024, 48000};
    std::atomic<int32_t> latency{0};
    std::atomic<double> values[controllerCount] = {};
    std::vector<SDMessage> messages;
    float *pointers[mostChannels] = {};

    /// The Host doesn't play any note.
    bool hasMIDI() const { return !SD_IS_HOST; }
    bool isController(Vst::ParamID id) const { return hasMIDI() && id >= firstController && id < firstController + controllerCount; }

    static bool readAll(IBStream *stream, void *data, int32 size) {
        auto *bytes = static_cast<char *>(data);
        while (size > 0) {
            int32 count = 0;
            if (stream->read(bytes, size, &count) != kResultOk || count <= 0) return false;
            bytes += count;
            size -= count;
        }
        return true;
    }

    void push(int32 frame, int status, int first, int second) {
        if (messages.size() < messages.capacity()) messages.push_back({std::max(0, frame), uint8_t(status), uint8_t(first), uint8_t(second)});
    }

    void readEvents(Vst::IEventList *events) {
        for (int32 i = 0, count = events ? events->getEventCount() : 0; i < count; i++) {
            Vst::Event event;
            if (events->getEvent(i, event) != kResultOk) continue;
            auto byte = [](float value) { return int(std::lround(std::clamp(value, 0.f, 1.f) * 127)); };
            switch (event.type) {
                case Vst::Event::kNoteOnEvent:
                    if (event.noteOn.velocity <= 0) push(event.sampleOffset, 0x80 | (event.noteOn.channel & 15), event.noteOn.pitch & 127, 0);
                    else push(event.sampleOffset, 0x90 | (event.noteOn.channel & 15), event.noteOn.pitch & 127, std::max(1, byte(event.noteOn.velocity)));
                    break;
                case Vst::Event::kNoteOffEvent: push(event.sampleOffset, 0x80 | (event.noteOff.channel & 15), event.noteOff.pitch & 127, 0); break;
                case Vst::Event::kPolyPressureEvent: push(event.sampleOffset, 0xA0 | (event.polyPressure.channel & 15), event.polyPressure.pitch & 127, byte(event.polyPressure.pressure)); break;
                default: break;
            }
        }
    }

    void readControllers(Vst::IParameterChanges *changes) {
        for (int32 i = 0, count = changes ? changes->getParameterCount() : 0; i < count; i++) {
            auto *queue = changes->getParameterData(i);
            if (!queue || !isController(queue->getParameterId())) continue;
            int controller = int(queue->getParameterId() - firstController);
            for (int32 point = 0; point < queue->getPointCount(); point++) {
                int32 frame = 0;
                Vst::ParamValue value = 0;
                if (queue->getPoint(point, frame, value) != kResultTrue) continue;
                values[controller] = value;
                int seven = int(std::lround(value * 127)), fourteen = int(std::lround(value * 16383));
                if (controller == Vst::kAfterTouch) push(frame, 0xD0, seven, 0);
                else if (controller == Vst::kPitchBend) push(frame, 0xE0, fourteen & 127, fourteen >> 7);
                else push(frame, 0xB0, controller, seven);
            }
        }
    }

    /// REAPER only: the item selected, or its part shown in the project. Other DAWs don't say what is selected.
    bool importSelection() {
        IReaperHostApplication *reaper = nullptr;
        if (!context || context->queryInterface(reaperID, reinterpret_cast<void **>(&reaper)) != kResultOk || !reaper) return false;
        auto *item = call<void *>(reaper, "GetSelectedMediaItem", static_cast<void *>(nullptr), 0);
        auto *take = item ? call<void *>(reaper, "GetActiveTake", item) : nullptr;
        auto *source = take ? call<void *>(reaper, "GetMediaItemTake_Source", take) : nullptr;
        // Part of another one, or reversed.
        while (auto *parent = source ? call<void *>(reaper, "GetMediaSourceParent", source) : nullptr) source = parent;
        char path[4096] = {};
        if (source) call<void>(reaper, "GetMediaSourceFileName", source, static_cast<char *>(path), int(sizeof(path)));
        bool isFile = path[0] != 0;
        if (isFile) {
            double rate = call<double>(reaper, "GetMediaItemTakeInfo_Value", take, "D_PLAYRATE"), start = call<double>(reaper, "GetMediaItemTakeInfo_Value", take, "D_STARTOFFS");
            double length = call<double>(reaper, "GetMediaItemInfo_Value", item, "D_LENGTH");
            const char *name = call<const char *>(reaper, "GetTakeName", take);
            SDPluginImportFile(plugin, path, std::max(0.0, start), length * (rate > 0 ? rate : 1), name);
        }
        reaper->release();
        return isFile;
    }

    /// Nothing when this version of REAPER doesn't have it.
    template <class Result, class... Arguments>
    static Result call(IReaperHostApplication *reaper, const char *name, Arguments... arguments) {
        auto function = reinterpret_cast<Result (*)(Arguments...)>(reaper->getReaperApi(name));
        if (!function) return Result();
        return function(arguments...);
    }
};

// Kept alive by its view: some DAWs let go of it first.
View::View(Plugin *owner) : owner(owner) {
    owner->addRef();
    owner->view = this;
}
View::~View() {
    if (owner->view == this) owner->view = nullptr;
    owner->release();
}
tresult View::attached(void *parent, FIDString type) {
    if (!parent || isPlatformTypeSupported(type) != kResultTrue) return kInvalidArgument;
    if (!isScaleGiven) scale = viewScale(parent);
    now = SDPluginViewSize(owner->plugin);
    view = openView(owner->plugin, parent, scale);
    return kResultOk;
}
tresult View::getSize(ViewRect *size) {
    if (!size) return kInvalidArgument;
    *size = rect(view ? now : SDPluginViewSize(owner->plugin));
    return kResultOk;
}
tresult View::checkSizeConstraint(ViewRect *size) {
    if (!size) return kInvalidArgument;
    ViewRect least = rect(SDPluginLeastViewSize(owner->plugin));
    size->right = std::max(size->right, size->left + least.getWidth());
    size->bottom = std::max(size->bottom, size->top + least.getHeight());
    return kResultTrue;
}

class Factory final : public IPluginFactory2 {
public:
    tresult PLUGIN_API queryInterface(const TUID id, void **object) override {
        if (isSame(id, FUnknown::iid) || isSame(id, IPluginFactory::iid) || isSame(id, IPluginFactory2::iid)) {
            *object = static_cast<IPluginFactory2 *>(this);
            return kResultOk;
        }
        *object = nullptr;
        return kNoInterface;
    }
    // One, for as long as the bundle is loaded.
    uint32 PLUGIN_API addRef() override { return 1; }
    uint32 PLUGIN_API release() override { return 1; }

    tresult PLUGIN_API getFactoryInfo(PFactoryInfo *info) override {
        *info = PFactoryInfo("Soundiver", "", "", PFactoryInfo::kUnicode);
        return kResultOk;
    }
    int32 PLUGIN_API countClasses() override { return int32(std::size(kinds)); }
    tresult PLUGIN_API getClassInfo(int32 index, PClassInfo *info) override {
        if (index < 0 || index >= countClasses()) return kInvalidArgument;
        *info = PClassInfo(kinds[index].id, PClassInfo::kManyInstances, kVstAudioEffectClass, kinds[index].name);
        return kResultOk;
    }
    tresult PLUGIN_API getClassInfo2(int32 index, PClassInfo2 *info) override {
        if (index < 0 || index >= countClasses()) return kInvalidArgument;
        *info = PClassInfo2(kinds[index].id, PClassInfo::kManyInstances, kVstAudioEffectClass, kinds[index].name, 0, kinds[index].category, "Soundiver", SD_VERSION_TEXT(SD_VERSION), kVstVersionString);
        return kResultOk;
    }
    tresult PLUGIN_API createInstance(FIDString classID, FIDString interfaceID, void **object) override {
        *object = nullptr;
        for (auto &kind : kinds) {
            if (std::memcmp(classID, kind.id, sizeof(TUID)) != 0) continue;
            auto *plugin = new Plugin(kind);
            TUID wanted;
            std::memcpy(wanted, interfaceID, sizeof(TUID));
            tresult result = plugin->queryInterface(wanted, object);
            plugin->release();
            return result;
        }
        return kNoInterface;
    }
};

} // namespace

#if SMTG_OS_WINDOWS
#define SD_EXPORT __declspec(dllexport)
#else
#define SD_EXPORT __attribute__((visibility("default")))
#endif

extern "C" {
SD_EXPORT IPluginFactory *PLUGIN_API GetPluginFactory() {
    static Factory factory;
    return &factory;
}
#if SMTG_OS_WINDOWS
SD_EXPORT bool InitDll() { return true; }
SD_EXPORT bool ExitDll() { return true; }
#else
struct __CFBundle;
SD_EXPORT bool bundleEntry(__CFBundle *) { return true; }
SD_EXPORT bool bundleExit() { return true; }
#endif
}
