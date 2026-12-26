// The AAX plug-ins, for Pro Tools (Vendor/AAXSDK). In real time: the Sampler as an instrument, the Host as an effect on any track. In the AudioSuite menu, the Sampler too: "Import", beside "Render",
// puts the selected clip on the selected track of the sampler; "Render" writes the last key played, held as long as the selection.

#import <AppKit/AppKit.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <vector>

#include "AAX.h"
#include "AAX_CBinaryDisplayDelegate.h"
#include "AAX_CBinaryTaperDelegate.h"
#include "AAX_CEffectGUI.h"
#include "AAX_CEffectParameters.h"
#include "AAX_CHostProcessor.h"
#include "AAX_CParameter.h"
#include "AAX_Errors.h"
#include "AAX_ICollection.h"
#include "AAX_IComponentDescriptor.h"
#include "AAX_IController.h"
#include "AAX_IEffectDescriptor.h"
#include "AAX_IMIDINode.h"
#include "AAX_IPropertyMap.h"
#include "AAX_IViewContainer.h"

#include "PluginCore.h"

namespace {

constexpr int32_t mostChannels = 64;
constexpr AAX_CTypeID manufacturerID = 'Sndv', stateID = 'SDst';
// Pro Tools shows the longest of the names, control surfaces one that fits.
#if SD_IS_HOST
constexpr AAX_CTypeID productID = 'SdHo';
constexpr const char *effectID = "mago.Soundiver.Host", *effectName = "Host";
constexpr const char *names[] = {effectName};
#else
constexpr AAX_CTypeID productID = 'SdSa';
constexpr const char *effectID = "mago.Soundiver.Sampler", *effectName = "Sampler";
constexpr const char *names[] = {effectName, "SdSmpl"};
constexpr const char *offlineID = "mago.Soundiver.Sampler.AudioSuite";
#endif

/// The channels of Pro Tools are in the order of film.
struct Stem {
    AAX_EStemFormat format;
    std::vector<int32_t> speakers;
};
#define SD_71 SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight, SDSpeakerLeftSide, SDSpeakerRightSide, SDSpeakerLeftRear, SDSpeakerRightRear
const std::vector<Stem> stems = {
    {AAX_eStemFormat_Mono, {SDSpeakerMono}},
    {AAX_eStemFormat_Stereo, {SDSpeakerLeft, SDSpeakerRight}},
    {AAX_eStemFormat_LCR, {SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight}},
    {AAX_eStemFormat_LCRS, {SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight, SDSpeakerCenterSurround}},
    {AAX_eStemFormat_Quad, {SDSpeakerLeft, SDSpeakerRight, SDSpeakerLeftSurround, SDSpeakerRightSurround}},
    {AAX_eStemFormat_5_0, {SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight, SDSpeakerLeftSurround, SDSpeakerRightSurround}},
    {AAX_eStemFormat_5_1, {SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight, SDSpeakerLeftSurround, SDSpeakerRightSurround, SDSpeakerLFE}},
    {AAX_eStemFormat_6_1, {SDSpeakerLeft, SDSpeakerCenter, SDSpeakerRight, SDSpeakerLeftSurround, SDSpeakerCenterSurround, SDSpeakerRightSurround, SDSpeakerLFE}},
    {AAX_eStemFormat_7_0_DTS, {SD_71}},
    {AAX_eStemFormat_7_1_DTS, {SD_71, SDSpeakerLFE}},
    {AAX_eStemFormat_7_0_2, {SD_71, SDSpeakerTopSideLeft, SDSpeakerTopSideRight}},
    {AAX_eStemFormat_7_1_2, {SD_71, SDSpeakerLFE, SDSpeakerTopSideLeft, SDSpeakerTopSideRight}},
    {AAX_eStemFormat_7_0_4, {SD_71, SDSpeakerTopFrontLeft, SDSpeakerTopFrontRight, SDSpeakerTopRearLeft, SDSpeakerTopRearRight}},
    {AAX_eStemFormat_7_1_4, {SD_71, SDSpeakerLFE, SDSpeakerTopFrontLeft, SDSpeakerTopFrontRight, SDSpeakerTopRearLeft, SDSpeakerTopRearRight}},
};

#if !SD_IS_HOST
/// AudioSuite only says how many channels there are: the usual format of that width.
std::vector<int32_t> speakers(int32_t channels) {
    AAX_EStemFormat format = AAX_eStemFormat_None;
    switch (channels) {
        case 1: format = AAX_eStemFormat_Mono; break;
        case 2: format = AAX_eStemFormat_Stereo; break;
        case 3: format = AAX_eStemFormat_LCR; break;
        case 4: format = AAX_eStemFormat_Quad; break;
        case 5: format = AAX_eStemFormat_5_0; break;
        case 6: format = AAX_eStemFormat_5_1; break;
        case 7: format = AAX_eStemFormat_7_0_DTS; break;
        case 8: format = AAX_eStemFormat_7_1_DTS; break;
        default: break;
    }
    for (auto &stem : stems)
        if (stem.format == format) return stem.speakers;
    return std::vector<int32_t>(size_t(std::max(0, channels)), SDSpeakerOther);
}
#endif

class Parameters;

/// What the audio thread gets. Without gaps: Pro Tools fills every field.
struct Context {
    float **inputs;
    float **outputs;
    int32_t *frames;
    int32_t *isBypassed;
    Parameters **parameters;
#if !SD_IS_HOST
    AAX_IMIDINode *midi;
#endif
};
constexpr AAX_CFieldIndex inputsField = AAX_FIELD_INDEX(Context, inputs), outputsField = AAX_FIELD_INDEX(Context, outputs), framesField = AAX_FIELD_INDEX(Context, frames),
                          bypassField = AAX_FIELD_INDEX(Context, isBypassed), parametersField = AAX_FIELD_INDEX(Context, parameters);
#if !SD_IS_HOST
constexpr AAX_CFieldIndex midiField = AAX_FIELD_INDEX(Context, midi);
#endif

class GUI;

class Parameters final : public AAX_CEffectParameters {
public:
    static AAX_CEffectParameters *AAX_CALLBACK Create() { return new Parameters(false); }
    static AAX_CEffectParameters *AAX_CALLBACK CreateOffline() { return new Parameters(true); }

    explicit Parameters(bool isOffline) : isOffline(isOffline) {
        plugin = SDPluginCreate(isOffline);
        messages.reserve(4096);
        SDPluginSetCallbacks(plugin, {
            .context = this,
            // Pro Tools asks how many there were.
            .edited = [](void *self) { static_cast<Parameters *>(self)->mNumPlugInChanges++; },
            .latencyChanged = [](void *self) { static_cast<Parameters *>(self)->sendLatency(); },
            .resize = resize,
        });
    }
    ~Parameters() override { SDPluginDestroy(plugin); }

    AAX_Result EffectInit() override {
        AAX_CString id;
        GetMasterBypassParameter(&id);
        auto *bypass = new AAX_CParameter<bool>(id.CString(), AAX_CString("Master Bypass"), false, AAX_CBinaryTaperDelegate<bool>(), AAX_CBinaryDisplayDelegate<bool>("bypass", "on"), true);
        bypass->SetNumberOfSteps(2);
        bypass->SetType(AAX_eParameterType_Discrete);
        mParameterManager.AddParameter(bypass);
        if (isOffline) return AAX_SUCCESS;
        mPacketDispatcher.RegisterPacket(id.CString(), bypassField);
        AAX_CSampleRate rate = 48000;
        AAX_EStemFormat format = AAX_eStemFormat_Stereo;
        Controller()->GetSampleRate(&rate);
        Controller()->GetOutputStemFormat(&format);
        for (auto &stem : stems)
            if (stem.format == format) SDPluginPrepare(plugin, rate, stem.speakers.data(), int32_t(stem.speakers.size()));
        sendLatency();
        return AAX_SUCCESS;
    }

    /// The audio thread finds the plug-in in its private data.
    AAX_Result ResetFieldData(AAX_CFieldIndex field, void *data, uint32_t size) const override {
        if (field != parametersField || isOffline) return AAX_CEffectParameters::ResetFieldData(field, data, size);
        auto *pointers = static_cast<const Parameters **>(data);
        for (uint32_t i = 0; i < size / sizeof(void *); i++) pointers[i] = this;
        return AAX_SUCCESS;
    }

    AAX_Result NotificationReceived(AAX_CTypeID type, const void *data, uint32_t size) override {
        // A bounce faster than it's heard.
        if (type == AAX_eNotificationEvent_EnteringOfflineMode) SDPluginSetOffline(plugin, true);
        else if (type == AAX_eNotificationEvent_ExitingOfflineMode) SDPluginSetOffline(plugin, false);
        return AAX_CEffectParameters::NotificationReceived(type, data, size);
    }

    // MARK: Session

    AAX_Result GetNumberOfChunks(int32_t *count) const override {
        AAX_CEffectParameters::GetNumberOfChunks(count);
        *count += 1;
        return AAX_SUCCESS;
    }
    AAX_Result GetChunkIDFromIndex(int32_t index, AAX_CTypeID *id) const override {
        int32_t others = 0;
        AAX_CEffectParameters::GetNumberOfChunks(&others);
        if (index != others) return AAX_CEffectParameters::GetChunkIDFromIndex(index, id);
        *id = stateID;
        return AAX_SUCCESS;
    }
    AAX_Result GetChunkSize(AAX_CTypeID id, uint32_t *size) const override {
        if (id != stateID) return AAX_CEffectParameters::GetChunkSize(id, size);
        state.clear();
        SDPluginGetState(plugin, &state, [](void *state, const void *bytes, int64_t count) {
            static_cast<std::vector<char> *>(state)->assign(static_cast<const char *>(bytes), static_cast<const char *>(bytes) + count);
        });
        *size = uint32_t(state.size());
        return AAX_SUCCESS;
    }
    /// Right after `GetChunkSize`: what was measured is what is given.
    AAX_Result GetChunk(AAX_CTypeID id, AAX_SPlugInChunk *chunk) const override {
        if (id != stateID) return AAX_CEffectParameters::GetChunk(id, chunk);
        if (state.empty()) return AAX_ERROR_INVALID_CHUNK_ID;
        chunk->fSize = int32_t(state.size());
        chunk->fVersion = 1;
        std::memcpy(chunk->fData, state.data(), state.size());
        state.clear();
        return AAX_SUCCESS;
    }
    AAX_Result SetChunk(AAX_CTypeID id, const AAX_SPlugInChunk *chunk) override {
        if (id != stateID) return AAX_CEffectParameters::SetChunk(id, chunk);
        return SDPluginSetState(plugin, chunk->fData, std::max(0, chunk->fSize)) ? AAX_SUCCESS : AAX_ERROR_INVALID_CHUNK_ID;
    }
    AAX_Result CompareActiveChunk(const AAX_SPlugInChunk *chunk, AAX_CBoolean *isEqual) const override {
        if (chunk->fChunkID != stateID) return AAX_CEffectParameters::CompareActiveChunk(chunk, isEqual);
        *isEqual = true;
        return AAX_SUCCESS;
    }

    // MARK: Sound

    void process(const Context &context, int32_t channels) {
        int32_t frames = *context.frames;
        size_t bytes = size_t(frames) * sizeof(float);
        channels = std::min(channels, mostChannels);
        for (int32_t i = 0; i < channels; i++) {
#if SD_IS_HOST
            if (context.inputs[i] != context.outputs[i]) std::memmove(context.outputs[i], context.inputs[i], bytes);
#else
            std::memset(context.outputs[i], 0, bytes);
#endif
        }
        // Not read any more: the app is heard by itself, as when the plug-in is taken out.
        if (*context.isBypassed && SD_IS_HOST) return;
        messages.clear();
#if !SD_IS_HOST
        if (context.midi) {
            auto *stream = context.midi->GetNodeBuffer();
            for (uint32_t i = 0; stream && i < stream->mBufferSize && messages.size() < messages.capacity(); i++) {
                auto &packet = stream->mBuffer[i];
                if (packet.mLength == 0 || packet.mLength > 3 || packet.mData[0] < 0x80 || packet.mData[0] >= 0xF0) continue;
                messages.push_back({std::min(int64_t(packet.mTimestamp), int64_t(frames - 1)), packet.mData[0], packet.mLength > 1 ? packet.mData[1] : uint8_t(0), packet.mLength > 2 ? packet.mData[2] : uint8_t(0)});
            }
        }
#endif
        SDPluginRender(plugin, context.outputs, channels, frames, messages.data(), int32_t(messages.size()));
        // Its notes go on meanwhile.
        if (*context.isBypassed)
            for (int32_t i = 0; i < channels; i++) std::memset(context.outputs[i], 0, bytes);
    }

    void *plugin = nullptr;
    const bool isOffline;
    GUI *gui = nullptr;

private:
    std::vector<SDMessage> messages;
    mutable std::vector<char> state;

    void sendLatency() { if (!isOffline && Controller()) Controller()->SetSignalLatency(SDPluginLatency(plugin)); }
    static bool resize(void *self, double width, double height);
};

/// `channels` is only known when it's described: one function for each width.
template <int32_t channels>
void AAX_CALLBACK processAudio(Context *const begin[], const void *end) {
    for (auto *each = begin; each < end; ++each) {
        Context &context = **each;
        if (context.parameters && *context.parameters) (*context.parameters)->process(context, channels);
    }
}

class GUI final : public AAX_CEffectGUI {
public:
    static AAX_IEffectGUI *AAX_CALLBACK Create() { return new GUI(); }
    ~GUI() override { close(); }

    AAX_Result GetViewSize(AAX_Point *size) const override {
        SDSize now = view ? SDSize{view.frame.size.width, view.frame.size.height} : parameters() ? SDPluginViewSize(parameters()->plugin) : SDSize{400, 200};
        size->horz = float(std::ceil(now.width));
        size->vert = float(std::ceil(now.height));
        return AAX_SUCCESS;
    }
    AAX_Result GetMinimumViewSize(AAX_Point *size) const override {
        if (!parameters()) return AAX_ERROR_NULL_OBJECT;
        SDSize least = SDPluginLeastViewSize(parameters()->plugin);
        size->horz = float(std::ceil(least.width));
        size->vert = float(std::ceil(least.height));
        return AAX_SUCCESS;
    }
    AAX_Result GetCustomLabel(AAX_EPlugInStrings which, AAX_IString *text) const override {
        if (which != AAX_ePlugInStrings_Analysis || !parameters() || !parameters()->isOffline) return AAX_CEffectGUI::GetCustomLabel(which, text);
        text->Set("Import");
        return AAX_SUCCESS;
    }

    bool resize(double width, double height) {
        auto *container = GetViewContainer();
        AAX_Point size(static_cast<float>(height), static_cast<float>(width));
        return container && container->SetViewSize(size) == AAX_SUCCESS;
    }

protected:
    void CreateViewContents() override {}
    void CreateViewContainer() override {
        if (GetViewContainerType() != AAX_eViewContainer_Type_NSView || !parameters()) return;
        NSView *parent = (__bridge NSView *)GetViewContainerPtr();
        parameters()->gui = this;
        view = (__bridge_transfer NSView *)SDPluginMakeView(parameters()->plugin);
        [parent addSubview:view];
    }
    void DeleteViewContainer() override { close(); }

private:
    NSView *view = nil;

    Parameters *parameters() const { return static_cast<Parameters *>(const_cast<GUI *>(this)->GetEffectParameters()); }
    void close() {
        [view removeFromSuperview];
        view = nil;
        if (auto *owner = parameters(); owner && owner->gui == this) owner->gui = nullptr;
    }
};

bool Parameters::resize(void *self, double width, double height) {
    auto *gui = static_cast<Parameters *>(self)->gui;
    return gui && gui->resize(width, height);
}

#if !SD_IS_HOST
/// AudioSuite.
class Processor final : public AAX_CHostProcessor {
public:
    static AAX_IHostProcessor *AAX_CALLBACK Create() { return new Processor(); }

    // MARK: Import

    AAX_Result PreAnalyze(int32_t channels, int32_t) override {
        clip.assign(size_t(std::clamp(channels, 0, mostChannels)), {});
        for (auto &channel : clip) channel.reserve(size_t(std::max<int64_t>(0, GetInputRange())));
        return AAX_SUCCESS;
    }
    AAX_Result AnalyzeAudio(const float *const inputs[], int32_t channels, int32_t *frames) override {
        int64_t count = *frames;
        // Past the end of the selection, what comes isn't its own.
        if (GetInputRange() > 0) count = std::clamp<int64_t>(GetSrcEnd() - GetLocation(), 0, count);
        for (int32_t i = 0; i < std::min(channels, int32_t(clip.size())); i++) clip[size_t(i)].insert(clip[size_t(i)].end(), inputs[i], inputs[i] + count);
        return AAX_SUCCESS;
    }
    AAX_Result PostAnalyze() override {
        auto *owner = parameters();
        if (!owner || clip.empty() || clip[0].empty()) return AAX_SUCCESS;
        std::vector<const float *> pointers;
        for (auto &channel : clip) pointers.push_back(channel.data());
        auto list = speakers(int32_t(clip.size()));
        AAX_CSampleRate rate = 48000;
        Controller()->GetSampleRate(&rate);
        SDPluginImportAudio(owner->plugin, pointers.data(), int32_t(clip.size()), int64_t(clip[0].size()), rate, clip.size() == 4 ? nullptr : list.data(), "Pro Tools Clip");
        clip = {};
        return AAX_SUCCESS;
    }

    // MARK: Render

    AAX_Result PreRender(int32_t, int32_t channels, int32_t) override {
        auto *owner = parameters();
        if (!owner) return AAX_ERROR_NULL_OBJECT;
        AAX_CSampleRate rate = 48000;
        Controller()->GetSampleRate(&rate);
        auto list = speakers(channels);
        SDPluginBeginBounce(owner->plugin, rate, list.data(), channels);
        return AAX_SUCCESS;
    }
    AAX_Result RenderAudio(const float *const[], int32_t, float *const outputs[], int32_t channels, int32_t *frames) override {
        auto *owner = parameters();
        if (!owner) return AAX_ERROR_NULL_OBJECT;
        channels = std::min(channels, mostChannels);
        for (int32_t i = 0; i < channels; i++) std::memset(outputs[i], 0, size_t(*frames) * sizeof(float));
        SDPluginRender(owner->plugin, outputs, channels, *frames, nullptr, 0);
        return AAX_SUCCESS;
    }
    AAX_Result PostRender() override {
        if (auto *owner = parameters()) SDPluginEndBounce(owner->plugin);
        return AAX_SUCCESS;
    }
    AAX_Result GetClipNameSuffix(int32_t length, AAX_IString *suffix) const override {
        suffix->Set(length >= 7 ? "Sampler" : "Smp");
        return AAX_SUCCESS;
    }

private:
    std::vector<std::vector<float>> clip;

    Parameters *parameters() { return static_cast<Parameters *>(GetEffectParameters()); }
};
#endif

template <int32_t channels>
AAX_Result addStem(AAX_IEffectDescriptor *effect, const Stem &stem, int index) {
    auto *component = effect->NewComponentDescriptor();
    if (!component) return AAX_ERROR_NULL_OBJECT;
    component->AddAudioIn(inputsField);
    component->AddAudioOut(outputsField);
    component->AddAudioBufferLength(framesField);
    component->AddDataInPort(bypassField, sizeof(int32_t));
    component->AddPrivateData(parametersField, sizeof(void *));
#if !SD_IS_HOST
    component->AddMIDINode(midiField, AAX_eMIDINodeType_LocalInput, effectName, 0xFFFF);
#endif
    auto *properties = component->NewPropertyMap();
    properties->AddProperty(AAX_eProperty_ManufacturerID, AAX_CPropertyValue(manufacturerID));
    properties->AddProperty(AAX_eProperty_ProductID, AAX_CPropertyValue(productID));
    properties->AddProperty(AAX_eProperty_PlugInID_Native, AAX_CPropertyValue('SdN@' + index));
    properties->AddProperty(AAX_eProperty_CanBypass, true);
    properties->AddProperty(AAX_eProperty_InputStemFormat, AAX_CPropertyValue(stem.format));
    properties->AddProperty(AAX_eProperty_OutputStemFormat, AAX_CPropertyValue(stem.format));
    properties->AddProperty(AAX_eProperty_UsesClientGUI, false);
    // The channels of a track are heard together.
    properties->AddProperty(AAX_eProperty_Constraint_MultiMonoSupport, false);
    // It plays without anything on the track.
    properties->AddProperty(AAX_eProperty_Constraint_AlwaysProcess, true);
    component->AddProcessProc_Native(processAudio<channels>, properties);
    return effect->AddComponent(component);
}

AAX_Result addStem(AAX_IEffectDescriptor *effect, const Stem &stem, int index) {
    switch (stem.speakers.size()) {
        case 1: return addStem<1>(effect, stem, index);
        case 2: return addStem<2>(effect, stem, index);
        case 3: return addStem<3>(effect, stem, index);
        case 4: return addStem<4>(effect, stem, index);
        case 5: return addStem<5>(effect, stem, index);
        case 6: return addStem<6>(effect, stem, index);
        case 7: return addStem<7>(effect, stem, index);
        case 8: return addStem<8>(effect, stem, index);
        case 9: return addStem<9>(effect, stem, index);
        case 10: return addStem<10>(effect, stem, index);
        case 11: return addStem<11>(effect, stem, index);
        case 12: return addStem<12>(effect, stem, index);
        default: return AAX_ERROR_INVALID_ARGUMENT;
    }
}

} // namespace

AAX_Result GetEffectDescriptions(AAX_ICollection *collection) {
    collection->SetManufacturerName("Soundiver");
    for (auto name : names) collection->AddPackageName(name);
    collection->SetPackageVersion(1);

    auto *effect = collection->NewDescriptor();
    if (!effect) return AAX_ERROR_NULL_OBJECT;
    for (auto name : names) effect->AddName(name);
    effect->AddCategory(AAX_ePlugInCategory_SWGenerators);
    effect->AddProcPtr(reinterpret_cast<void *>(Parameters::Create), kAAX_ProcPtrID_Create_EffectParameters);
    effect->AddProcPtr(reinterpret_cast<void *>(GUI::Create), kAAX_ProcPtrID_Create_EffectGUI);
    int index = 0;
    for (auto &stem : stems) {
        AAX_Result result = addStem(effect, stem, ++index);
        if (result != AAX_SUCCESS) return result;
    }
    AAX_Result result = collection->AddEffect(effectID, effect);
#if !SD_IS_HOST
    if (result != AAX_SUCCESS) return result;
    auto *offline = collection->NewDescriptor();
    if (!offline) return AAX_ERROR_NULL_OBJECT;
    for (auto name : names) offline->AddName(name);
    offline->AddCategory(AAX_ePlugInCategory_SWGenerators);
    offline->AddProcPtr(reinterpret_cast<void *>(Parameters::CreateOffline), kAAX_ProcPtrID_Create_EffectParameters);
    offline->AddProcPtr(reinterpret_cast<void *>(GUI::Create), kAAX_ProcPtrID_Create_EffectGUI);
    offline->AddProcPtr(reinterpret_cast<void *>(Processor::Create), kAAX_ProcPtrID_Create_HostProcessor);
    auto *properties = offline->NewPropertyMap();
    properties->AddProperty(AAX_eProperty_ManufacturerID, AAX_CPropertyValue(manufacturerID));
    properties->AddProperty(AAX_eProperty_ProductID, AAX_CPropertyValue('SdSo'));
    properties->AddProperty(AAX_eProperty_PlugInID_AudioSuite, AAX_CPropertyValue('SdAS'));
    properties->AddProperty(AAX_eProperty_NumberOfInputs, 8);
    properties->AddProperty(AAX_eProperty_NumberOfOutputs, 8);
    // "Import" is that one: it only runs when it's clicked.
    properties->AddProperty(AAX_eProperty_OptionalAnalysis, true);
    // A stereo clip comes as one, not as two sounds.
    properties->AddProperty(AAX_eProperty_MultiInputModeOnly, true);
    properties->AddProperty(AAX_eProperty_ContinuousOnly, true);
    properties->AddProperty(AAX_eProperty_DisablePreview, true);
    properties->AddProperty(AAX_eProperty_DisableHandles, true);
    offline->SetProperties(properties);
    result = collection->AddEffect(offlineID, offline);
#endif
    return result;
}
