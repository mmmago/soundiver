// The effect of the tests, in place of the Audio Unit the Mac's have: a low-pass filter at 6.9 kHz, as a VST3 plug-in in one file. Its window is a gray
// square. The tests turn its frequency as the window would (LowpassTurn), and read what the audio thread has (LowpassFrequency): both are of the last one made.
#define NOMINMAX
#include <windows.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <vector>

#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivstcomponent.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"

using namespace Steinberg;
using namespace Steinberg::Vst;

static const FUID lowpassID(0x5D1E57A0, 0x10BA5517, 0x7E575F0A, 0x50D1BE25);
enum { cutoffID, resonanceID, parameterCount };

/// From 10 Hz to 22050 Hz, evenly in octaves.
static double Hertz(double value) { return 10 * std::pow(2205.0, value); }
static double Place(double hertz) { return std::log(hertz / 10) / std::log(2205.0); }

static void Write(const char16_t *text, char16 *into) {
    size_t i = 0;
    for (; text[i] && i < 127; i++) into[i] = text[i];
    into[i] = 0;
}

template <class Interface> static bool Give(Interface *self, const TUID wanted, void **object) {
    if (!FUnknownPrivate::iidEqual(wanted, Interface::iid)) return false;
    self->addRef();
    *object = self;
    return true;
}

#define COUNTED \
    std::atomic<uint32> references {1}; \
    uint32 PLUGIN_API addRef() override { return ++references; } \
    uint32 PLUGIN_API release() override { uint32 left = --references; if (!left) delete this; return left; }

class Square final : public IPlugView {
    HWND window = nullptr;
public:
    COUNTED
    virtual ~Square() = default;
    tresult PLUGIN_API queryInterface(const TUID wanted, void **object) override {
        if (Give<IPlugView>(this, wanted, object)) return kResultOk;
        if (FUnknownPrivate::iidEqual(wanted, FUnknown::iid)) { addRef(); *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API isPlatformTypeSupported(FIDString type) override { return std::strcmp(type, kPlatformTypeHWND) ? kResultFalse : kResultTrue; }
    tresult PLUGIN_API attached(void *parent, FIDString) override {
        window = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE | SS_GRAYRECT, 0, 0, 240, 160, (HWND)parent, nullptr, nullptr, nullptr);
        return window ? kResultOk : kResultFalse;
    }
    tresult PLUGIN_API removed() override { if (window) DestroyWindow(window); window = nullptr; return kResultOk; }
    tresult PLUGIN_API onWheel(float) override { return kResultFalse; }
    tresult PLUGIN_API onKeyDown(char16, int16, int16) override { return kResultFalse; }
    tresult PLUGIN_API onKeyUp(char16, int16, int16) override { return kResultFalse; }
    tresult PLUGIN_API getSize(ViewRect *size) override { *size = ViewRect(0, 0, 240, 160); return kResultOk; }
    tresult PLUGIN_API onSize(ViewRect *) override { return kResultOk; }
    tresult PLUGIN_API onFocus(TBool) override { return kResultOk; }
    tresult PLUGIN_API setFrame(IPlugFrame *) override { return kResultOk; }
    tresult PLUGIN_API canResize() override { return kResultFalse; }
    tresult PLUGIN_API checkSizeConstraint(ViewRect *) override { return kResultOk; }
};

class Lowpass;
static std::atomic<Lowpass *> latest {nullptr};

class Lowpass final : public IComponent, public IAudioProcessor, public IEditController {
    double shown[parameterCount] = {Place(6900), 0.5};
    std::atomic<double> heard[parameterCount] = {Place(6900), 0.5};
    SpeakerArrangement arrangement = SpeakerArr::kStereo;
    double rate = 48000;
    std::vector<std::array<double, 4>> memory;
    IComponentHandler *handler = nullptr;
public:
    COUNTED
    Lowpass() { latest = this; }
    virtual ~Lowpass() { if (handler) handler->release(); Lowpass *self = this; latest.compare_exchange_strong(self, nullptr); }
    double frequency() const { return Hertz(heard[cutoffID]); }
    void turn(double hertz) {
        // As an Audio Unit has it: at once, also while nothing plays.
        shown[cutoffID] = heard[cutoffID] = Place(hertz);
        if (!handler) return;
        handler->beginEdit(cutoffID);
        handler->performEdit(cutoffID, shown[cutoffID]);
        handler->endEdit(cutoffID);
    }

    tresult PLUGIN_API queryInterface(const TUID wanted, void **object) override {
        if (Give<IComponent>(this, wanted, object) || Give<IAudioProcessor>(this, wanted, object) || Give<IEditController>(this, wanted, object)) return kResultOk;
        if (FUnknownPrivate::iidEqual(wanted, FUnknown::iid) || FUnknownPrivate::iidEqual(wanted, IPluginBase::iid)) { addRef(); *object = static_cast<IComponent *>(this); return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API initialize(FUnknown *) override { return kResultOk; }
    tresult PLUGIN_API terminate() override { return kResultOk; }

    // The component.
    tresult PLUGIN_API getControllerClassId(TUID) override { return kNotImplemented; }
    tresult PLUGIN_API setIoMode(IoMode) override { return kResultOk; }
    int32 PLUGIN_API getBusCount(MediaType type, BusDirection) override { return type == kAudio ? 1 : 0; }
    tresult PLUGIN_API getBusInfo(MediaType type, BusDirection direction, int32 index, BusInfo &bus) override {
        if (type != kAudio || index) return kInvalidArgument;
        bus = {};
        bus.mediaType = type; bus.direction = direction; bus.busType = kMain; bus.flags = BusInfo::kDefaultActive;
        bus.channelCount = SpeakerArr::getChannelCount(arrangement);
        Write(u"Main", bus.name);
        return kResultOk;
    }
    tresult PLUGIN_API getRoutingInfo(RoutingInfo &, RoutingInfo &) override { return kNotImplemented; }
    tresult PLUGIN_API activateBus(MediaType, BusDirection, int32, TBool) override { return kResultOk; }
    tresult PLUGIN_API setActive(TBool) override { memory.assign(SpeakerArr::getChannelCount(arrangement), {}); return kResultOk; }
    tresult PLUGIN_API setState(IBStream *stream) override {
        double values[parameterCount];
        int32 count = 0;
        if (stream->read(values, sizeof values, &count) != kResultOk || count != sizeof values) return kResultFalse;
        for (int i = 0; i < parameterCount; i++) { shown[i] = values[i]; heard[i] = values[i]; }
        return kResultOk;
    }
    tresult PLUGIN_API getState(IBStream *stream) override { return stream->write(shown, sizeof shown, nullptr); }

    // The processor.
    tresult PLUGIN_API setBusArrangements(SpeakerArrangement *inputs, int32 inputCount, SpeakerArrangement *outputs, int32 outputCount) override {
        if (inputCount != 1 || outputCount != 1 || inputs[0] != outputs[0]) return kResultFalse;
        arrangement = inputs[0];
        return kResultTrue;
    }
    tresult PLUGIN_API getBusArrangement(BusDirection, int32, SpeakerArrangement &into) override { into = arrangement; return kResultOk; }
    tresult PLUGIN_API canProcessSampleSize(int32 size) override { return size == kSample32 ? kResultTrue : kResultFalse; }
    uint32 PLUGIN_API getLatencySamples() override { return 0; }
    uint32 PLUGIN_API getTailSamples() override { return kNoTail; }
    tresult PLUGIN_API setupProcessing(ProcessSetup &setup) override { rate = setup.sampleRate; return kResultOk; }
    tresult PLUGIN_API setProcessing(TBool) override { return kResultOk; }
    tresult PLUGIN_API process(ProcessData &data) override {
        if (data.inputParameterChanges) {
            for (int32 i = 0; i < data.inputParameterChanges->getParameterCount(); i++) {
                IParamValueQueue *queue = data.inputParameterChanges->getParameterData(i);
                int32 offset = 0;
                ParamValue value = 0;
                if (queue && queue->getParameterId() < parameterCount && queue->getPointCount() > 0 && queue->getPoint(queue->getPointCount() - 1, offset, value) == kResultOk) heard[queue->getParameterId()] = value;
            }
        }
        if (data.numSamples <= 0 || data.numInputs < 1 || data.numOutputs < 1) return kResultOk;
        const double turn = 2 * 3.14159265358979323846 * std::min(frequency(), rate * 0.45) / rate, alpha = std::sin(turn) / (2 * (0.5 + heard[resonanceID] * 0.5));
        const double a0 = 1 + alpha, b1 = (1 - std::cos(turn)) / a0, b0 = b1 / 2, a1 = -2 * std::cos(turn) / a0, a2 = (1 - alpha) / a0;
        for (int32 channel = 0; channel < data.outputs[0].numChannels && channel < data.inputs[0].numChannels && channel < (int32)memory.size(); channel++) {
            const float *in = data.inputs[0].channelBuffers32[channel];
            float *out = data.outputs[0].channelBuffers32[channel];
            auto &[x1, x2, y1, y2] = memory[channel];
            for (int32 i = 0; i < data.numSamples; i++) {
                const double x = in[i], y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
                x2 = x1; x1 = x; y2 = y1; y1 = y;
                out[i] = (float)y;
            }
        }
        data.outputs[0].silenceFlags = 0;
        return kResultOk;
    }

    // The controller.
    tresult PLUGIN_API setComponentState(IBStream *) override { return kResultOk; }
    int32 PLUGIN_API getParameterCount() override { return parameterCount; }
    tresult PLUGIN_API getParameterInfo(int32 index, ParameterInfo &info) override {
        if (index < 0 || index >= parameterCount) return kInvalidArgument;
        info = {};
        info.id = index;
        info.flags = ParameterInfo::kCanAutomate;
        info.defaultNormalizedValue = index == cutoffID ? Place(6900) : 0.5;
        Write(index == cutoffID ? u"Cutoff" : u"Resonance", info.title);
        return kResultOk;
    }
    tresult PLUGIN_API getParamStringByValue(ParamID, ParamValue, String128) override { return kNotImplemented; }
    tresult PLUGIN_API getParamValueByString(ParamID, TChar *, ParamValue &) override { return kNotImplemented; }
    ParamValue PLUGIN_API normalizedParamToPlain(ParamID, ParamValue value) override { return value; }
    ParamValue PLUGIN_API plainParamToNormalized(ParamID, ParamValue value) override { return value; }
    ParamValue PLUGIN_API getParamNormalized(ParamID id) override { return id < parameterCount ? shown[id] : 0; }
    tresult PLUGIN_API setParamNormalized(ParamID id, ParamValue value) override { if (id >= parameterCount) return kInvalidArgument; shown[id] = value; return kResultOk; }
    tresult PLUGIN_API setComponentHandler(IComponentHandler *given) override {
        if (given) given->addRef();
        if (handler) handler->release();
        handler = given;
        return kResultOk;
    }
    IPlugView *PLUGIN_API createView(FIDString name) override { return std::strcmp(name, ViewType::kEditor) ? nullptr : new Square; }
};

class Factory final : public IPluginFactory2 {
public:
    uint32 PLUGIN_API addRef() override { return 1; }
    uint32 PLUGIN_API release() override { return 1; }
    tresult PLUGIN_API queryInterface(const TUID wanted, void **object) override {
        if (Give<IPluginFactory2>(this, wanted, object) || Give<IPluginFactory>(this, wanted, object)) return kResultOk;
        if (FUnknownPrivate::iidEqual(wanted, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API getFactoryInfo(PFactoryInfo *info) override { *info = PFactoryInfo("Soundiver", "", "", PFactoryInfo::kUnicode); return kResultOk; }
    int32 PLUGIN_API countClasses() override { return 1; }
    tresult PLUGIN_API getClassInfo(int32 index, PClassInfo *info) override {
        if (index) return kInvalidArgument;
        *info = PClassInfo(lowpassID.toTUID(), PClassInfo::kManyInstances, kVstAudioEffectClass, "Lowpass");
        return kResultOk;
    }
    tresult PLUGIN_API getClassInfo2(int32 index, PClassInfo2 *info) override {
        if (index) return kInvalidArgument;
        *info = PClassInfo2(lowpassID.toTUID(), PClassInfo::kManyInstances, kVstAudioEffectClass, "Lowpass", 0, "Fx|Filter", "Soundiver", "1", kVstVersionString);
        return kResultOk;
    }
    tresult PLUGIN_API createInstance(FIDString classID, FIDString wanted, void **object) override {
        *object = nullptr;
        if (!FUnknownPrivate::iidEqual(classID, lowpassID.toTUID())) return kNoInterface;
        Lowpass *made = new Lowpass;
        tresult result = made->queryInterface(wanted, object);
        made->release();
        return result;
    }
};

extern "C" {
__declspec(dllexport) IPluginFactory *PLUGIN_API GetPluginFactory() { static Factory factory; return &factory; }
__declspec(dllexport) bool InitDll() { return true; }
__declspec(dllexport) bool ExitDll() { return true; }
__declspec(dllexport) void LowpassTurn(double hertz) { if (Lowpass *lowpass = latest) lowpass->turn(hertz); }
__declspec(dllexport) double LowpassFrequency() { Lowpass *lowpass = latest; return lowpass ? lowpass->frequency() : 0; }
}
