#include "VST3Host.h"

#include <algorithm>
#include <climits>
#include <cstdio>
#include <cstring>
#include <map>

#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/vst/ivstattributes.h"
#include "pluginterfaces/vst/ivsthostapplication.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/vstspeaker.h"

using namespace Steinberg;
using namespace Steinberg::Vst;

// MARK: Texts

static std::string UTF8(const TChar *string, size_t capacity) {
    std::string result;
    for (size_t i = 0; i < capacity && string[i]; i++) {
        uint32_t c = (uint16_t)string[i];
        if (c >= 0xD800 && c < 0xDC00 && i + 1 < capacity) {
            uint32_t low = (uint16_t)string[i + 1];
            if (low >= 0xDC00 && low < 0xE000) { c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00); i++; }
        }
        if (c >= 0xD800 && c < 0xE000) c = 0xFFFD;
        if (c < 0x80) result += (char)c;
        else if (c < 0x800) { result += (char)(0xC0 | c >> 6); result += (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { result += (char)(0xE0 | c >> 12); result += (char)(0x80 | (c >> 6 & 0x3F)); result += (char)(0x80 | (c & 0x3F)); }
        else { result += (char)(0xF0 | c >> 18); result += (char)(0x80 | (c >> 12 & 0x3F)); result += (char)(0x80 | (c >> 6 & 0x3F)); result += (char)(0x80 | (c & 0x3F)); }
    }
    return result;
}

static std::string Text(const char8 *string, size_t capacity) {
    size_t length = 0;
    while (length < capacity && string[length]) length++;
    return std::string((const char *)string, length);
}

/// Where each byte of an id, as it's written, is in memory: Windows keeps the first ones as COM does.
static int PlaceInTUID(int i) {
#if COM_COMPATIBLE
    static const int places[] = {3, 2, 1, 0, 5, 4, 7, 6};
    if (i < 8) return places[i];
#endif
    return i;
}

/// The same on every system, as in moduleinfo.json.
static std::string HexFromTUID(const TUID tuid) {
    char hex[33];
    for (int i = 0; i < 16; i++) snprintf(hex + i * 2, 3, "%02X", (uint8_t)tuid[PlaceInTUID(i)]);
    return hex;
}

static bool TUIDFromHex(const std::string &hex, TUID tuid) {
    if (hex.size() != 32) return false;
    for (int i = 0; i < 16; i++) {
        unsigned value = 0;
        if (sscanf(hex.substr(i * 2, 2).c_str(), "%2x", &value) != 1) return false;
        tuid[PlaceInTUID(i)] = (char)value;
    }
    return true;
}

// MARK: Host objects

/// Counted references for the host's own objects.
#define SD_REFCOUNT \
    std::atomic<uint32> references {1}; \
    uint32 PLUGIN_API addRef () override { return ++references; } \
    uint32 PLUGIN_API release () override { uint32 left = --references; if (left == 0) delete this; return left; }

/// Objects that belong to a plugin instance and live as long as it does.
#define SD_OWNED \
    uint32 PLUGIN_API addRef () override { return 1; } \
    uint32 PLUGIN_API release () override { return 1; }

class MemoryStream : public IBStream {
public:
    std::vector<char> data;
    int64 position = 0;

    MemoryStream() = default;
    MemoryStream(const void *bytes, size_t size) : data((const char *)bytes, (const char *)bytes + size) {}
    SD_OWNED

    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IBStream::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API read (void *buffer, int32 numBytes, int32 *numBytesRead) override {
        int64 available = std::max<int64>(0, (int64)data.size() - position);
        int32 count = (int32)std::min<int64>(std::max<int32>(0, numBytes), available);
        if (count > 0) memcpy(buffer, data.data() + position, count);
        position += count;
        if (numBytesRead) *numBytesRead = count;
        return kResultOk;
    }
    tresult PLUGIN_API write (void *buffer, int32 numBytes, int32 *numBytesWritten) override {
        if (numBytes < 0) return kInvalidArgument;
        if ((size_t)(position + numBytes) > data.size()) data.resize(position + numBytes);
        if (numBytes > 0) memcpy(data.data() + position, buffer, numBytes);
        position += numBytes;
        if (numBytesWritten) *numBytesWritten = numBytes;
        return kResultOk;
    }
    tresult PLUGIN_API seek (int64 pos, int32 mode, int64 *result) override {
        int64 base = mode == kIBSeekCur ? position : mode == kIBSeekEnd ? (int64)data.size() : 0;
        int64 next = base + pos;
        if (next < 0) return kInvalidArgument;
        position = next;
        if (result) *result = position;
        return kResultOk;
    }
    tresult PLUGIN_API tell (int64 *pos) override {
        if (pos) *pos = position;
        return kResultOk;
    }
};

class HostAttributes : public IAttributeList {
    std::map<std::string, int64> ints;
    std::map<std::string, double> floats;
    std::map<std::string, std::u16string> strings;
    std::map<std::string, std::vector<char>> binaries;
public:
    SD_REFCOUNT
    virtual ~HostAttributes() = default;
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IAttributeList::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { addRef(); *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API setInt (AttrID id, int64 value) override { if (!id) return kInvalidArgument; ints[id] = value; return kResultOk; }
    tresult PLUGIN_API getInt (AttrID id, int64 &value) override {
        auto found = id ? ints.find(id) : ints.end();
        if (found == ints.end()) return kResultFalse;
        value = found->second;
        return kResultOk;
    }
    tresult PLUGIN_API setFloat (AttrID id, double value) override { if (!id) return kInvalidArgument; floats[id] = value; return kResultOk; }
    tresult PLUGIN_API getFloat (AttrID id, double &value) override {
        auto found = id ? floats.find(id) : floats.end();
        if (found == floats.end()) return kResultFalse;
        value = found->second;
        return kResultOk;
    }
    tresult PLUGIN_API setString (AttrID id, const TChar *string) override {
        if (!id || !string) return kInvalidArgument;
        strings[id] = std::u16string((const char16_t *)string);
        return kResultOk;
    }
    tresult PLUGIN_API getString (AttrID id, TChar *string, uint32 sizeInBytes) override {
        auto found = id ? strings.find(id) : strings.end();
        if (found == strings.end() || sizeInBytes < sizeof(TChar)) return kResultFalse;
        size_t count = std::min<size_t>(found->second.size(), sizeInBytes / sizeof(TChar) - 1);
        memcpy(string, found->second.data(), count * sizeof(TChar));
        string[count] = 0;
        return kResultOk;
    }
    tresult PLUGIN_API setBinary (AttrID id, const void *data, uint32 sizeInBytes) override {
        if (!id) return kInvalidArgument;
        binaries[id] = std::vector<char>((const char *)data, (const char *)data + sizeInBytes);
        return kResultOk;
    }
    tresult PLUGIN_API getBinary (AttrID id, const void *&data, uint32 &sizeInBytes) override {
        auto found = id ? binaries.find(id) : binaries.end();
        if (found == binaries.end()) return kResultFalse;
        data = found->second.data();
        sizeInBytes = (uint32)found->second.size();
        return kResultOk;
    }
};

class HostMessage : public IMessage {
    std::string identifier;
    HostAttributes *attributes = new HostAttributes();
public:
    SD_REFCOUNT
    virtual ~HostMessage() { attributes->release(); }
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IMessage::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { addRef(); *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    FIDString PLUGIN_API getMessageID () override { return identifier.c_str(); }
    void PLUGIN_API setMessageID (FIDString id) override { identifier = id ? id : ""; }
    IAttributeList *PLUGIN_API getAttributes () override { return attributes; }
};

class HostApplication : public IHostApplication {
public:
    SD_OWNED
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IHostApplication::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API getName (String128 name) override {
        const char16_t host[] = u"Soundiver";
        memcpy(name, host, sizeof(host));
        return kResultOk;
    }
    tresult PLUGIN_API createInstance (TUID cid, TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(cid, IMessage::iid) && FUnknownPrivate::iidEqual(iid, IMessage::iid)) {
            *object = static_cast<IMessage *>(new HostMessage());
            return kResultOk;
        }
        if (FUnknownPrivate::iidEqual(cid, IAttributeList::iid) && FUnknownPrivate::iidEqual(iid, IAttributeList::iid)) {
            *object = static_cast<IAttributeList *>(new HostAttributes());
            return kResultOk;
        }
        *object = nullptr;
        return kResultFalse;
    }
};

static HostApplication *SharedHost() {
    static HostApplication *host = new HostApplication();
    return host;
}

/// One parameter's changes in a block. Its room is made beforehand: nothing is allocated while audio is processed.
class ParamQueue : public IParamValueQueue {
public:
    ParamID identifier = 0;
    int32 count = 0;
    int32 offsets[16];
    ParamValue values[16];
    SD_OWNED
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IParamValueQueue::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    ParamID PLUGIN_API getParameterId () override { return identifier; }
    int32 PLUGIN_API getPointCount () override { return count; }
    tresult PLUGIN_API getPoint (int32 index, int32 &sampleOffset, ParamValue &value) override {
        if (index < 0 || index >= count) return kResultFalse;
        sampleOffset = offsets[index];
        value = values[index];
        return kResultOk;
    }
    tresult PLUGIN_API addPoint (int32 sampleOffset, ParamValue value, int32 &index) override {
        if (count >= 16) return kResultFalse;
        offsets[count] = sampleOffset;
        values[count] = value;
        index = count++;
        return kResultOk;
    }
};

class ParamChanges : public IParameterChanges {
public:
    std::vector<ParamQueue> queues = std::vector<ParamQueue>(512);
    int32 used = 0;
    SD_OWNED
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IParameterChanges::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    int32 PLUGIN_API getParameterCount () override { return used; }
    IParamValueQueue *PLUGIN_API getParameterData (int32 index) override { return index >= 0 && index < used ? &queues[index] : nullptr; }
    IParamValueQueue *PLUGIN_API addParameterData (const ParamID &id, int32 &index) override {
        for (int32 i = 0; i < used; i++) if (queues[i].identifier == id) { index = i; return &queues[i]; }
        if (used >= (int32)queues.size()) return nullptr;
        queues[used].identifier = id;
        queues[used].count = 0;
        index = used;
        return &queues[used++];
    }
    void clear() { used = 0; }
};

/// What the window changed, waiting for the next block of audio.
struct PendingEdits {
    std::mutex lock;
    std::vector<std::pair<ParamID, ParamValue>> edits;
    PendingEdits() { edits.reserve(1024); }

    void add(ParamID id, ParamValue value) {
        std::lock_guard<std::mutex> guard(lock);
        for (auto &edit : edits) if (edit.first == id) { edit.second = value; return; }
        if (edits.size() < edits.capacity()) edits.emplace_back(id, value);
    }

    /// Never waits: what can't be taken now goes with the next block.
    void moveInto(ParamChanges &changes) {
        if (!lock.try_lock()) return;
        for (auto &edit : edits) {
            int32 index = 0;
            if (auto *queue = changes.addParameterData(edit.first, index)) queue->addPoint(0, edit.second, index);
        }
        edits.clear();
        lock.unlock();
    }
};

class ComponentHandler : public IComponentHandler {
public:
    PendingEdits *pending;
    std::function<void(uint32_t)> touched;
    const std::thread::id main = std::this_thread::get_id();
    explicit ComponentHandler(PendingEdits *pending) : pending(pending) {}
    SD_OWNED
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IComponentHandler::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API beginEdit (ParamID) override { return kResultOk; }
    tresult PLUGIN_API performEdit (ParamID id, ParamValue value) override {
        pending->add(id, value);
        if (touched && std::this_thread::get_id() == main) touched(id);
        return kResultOk;
    }
    tresult PLUGIN_API endEdit (ParamID) override { return kResultOk; }
    tresult PLUGIN_API restartComponent (int32) override { return kResultOk; }
};

class PlugFrame : public IPlugFrame {
public:
    std::function<void(int width, int height)> resized;
    SD_OWNED
    tresult PLUGIN_API queryInterface (const TUID iid, void **object) override {
        if (FUnknownPrivate::iidEqual(iid, IPlugFrame::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) { *object = this; return kResultOk; }
        *object = nullptr;
        return kNoInterface;
    }
    tresult PLUGIN_API resizeView (IPlugView *view, ViewRect *newSize) override {
        if (!view || !newSize) return kInvalidArgument;
        if (resized) resized(newSize->getWidth(), newSize->getHeight());
        view->onSize(newSize);
        return kResultTrue;
    }
};

// MARK: Factory

void VST3Host::introduce(IPluginFactory *factory) {
    IPluginFactory3 *factory3 = nullptr;
    if (factory->queryInterface(IPluginFactory3::iid, (void **)&factory3) != kResultOk || !factory3) return;
    factory3->setHostContext(SharedHost());
    factory3->release();
}

std::vector<VST3ClassInfo> VST3Host::classes(IPluginFactory *factory) {
    PFactoryInfo factoryInfo;
    std::string factoryVendor = factory->getFactoryInfo(&factoryInfo) == kResultOk ? Text(factoryInfo.vendor, PFactoryInfo::kNameSize) : "";
    IPluginFactory2 *factory2 = nullptr;
    IPluginFactory3 *factory3 = nullptr;
    factory->queryInterface(IPluginFactory2::iid, (void **)&factory2);
    factory->queryInterface(IPluginFactory3::iid, (void **)&factory3);
    std::vector<VST3ClassInfo> classes;
    for (int32 i = 0; i < factory->countClasses(); i++) {
        VST3ClassInfo found;
        PClassInfoW infoW;
        PClassInfo2 info2;
        PClassInfo info;
        if (factory3 && factory3->getClassInfoUnicode(i, &infoW) == kResultOk) {
            found = {HexFromTUID(infoW.cid), UTF8(infoW.name, PClassInfo::kNameSize), UTF8(infoW.vendor, PClassInfo2::kVendorSize),
                     Text(infoW.category, PClassInfo::kCategorySize), Text(infoW.subCategories, PClassInfo2::kSubCategoriesSize)};
        } else if (factory2 && factory2->getClassInfo2(i, &info2) == kResultOk) {
            found = {HexFromTUID(info2.cid), Text(info2.name, PClassInfo::kNameSize), Text(info2.vendor, PClassInfo2::kVendorSize),
                     Text(info2.category, PClassInfo::kCategorySize), Text(info2.subCategories, PClassInfo2::kSubCategoriesSize)};
        } else if (factory->getClassInfo(i, &info) == kResultOk) {
            found = {HexFromTUID(info.cid), Text(info.name, PClassInfo::kNameSize), "", Text(info.category, PClassInfo::kCategorySize), ""};
        } else {
            continue;
        }
        if (found.vendor.empty()) found.vendor = factoryVendor;
        classes.push_back(found);
    }
    if (factory2) factory2->release();
    if (factory3) factory3->release();
    return classes;
}

static SpeakerArrangement ArrangementOf(IAudioProcessor *processor, BusDirection direction, int32 index) {
    SpeakerArrangement arrangement = 0;
    processor->getBusArrangement(direction, index, arrangement);
    return arrangement;
}

/// The same as `VST3Effect.arrangement` in Swift: L R C LFE Ls Rs, quad without the center, 8 as the first 8 speakers.
static SpeakerArrangement ArrangementFor(int channels) {
    switch (channels) {
        case 1: return SpeakerArr::kMono;
        case 2: return SpeakerArr::kStereo;
        case 4: return kSpeakerL | kSpeakerR | kSpeakerLs | kSpeakerRs;
        case 5: return kSpeakerL | kSpeakerR | kSpeakerC | kSpeakerLs | kSpeakerRs;
        default: return channels >= 64 ? ~0ULL : (1ULL << channels) - 1;
    }
}

static int32 ChannelCount(SpeakerArrangement arrangement) {
    int32 count = 0;
    for (; arrangement; arrangement &= arrangement - 1) count++;
    return count;
}

/// Whether the processor takes `arrangement` on its main buses. The others keep theirs.
static bool Accepts(IComponent *component, IAudioProcessor *processor, SpeakerArrangement arrangement) {
    int32 inputCount = component->getBusCount(kAudio, kInput);
    int32 outputCount = component->getBusCount(kAudio, kOutput);
    std::vector<SpeakerArrangement> inputs(inputCount), outputs(outputCount);
    for (int32 i = 0; i < inputCount; i++) inputs[i] = i == 0 ? arrangement : ArrangementOf(processor, kInput, i);
    for (int32 i = 0; i < outputCount; i++) outputs[i] = i == 0 ? arrangement : ArrangementOf(processor, kOutput, i);
    processor->setBusArrangements(inputs.data(), inputCount, outputs.data(), outputCount);
    return ArrangementOf(processor, kInput, 0) == arrangement && ArrangementOf(processor, kOutput, 0) == arrangement;
}

bool VST3Host::channelCounts(IPluginFactory *factory, const std::string &classID, std::vector<int> &counts, std::string &error) {
    TUID cid;
    IComponent *component = nullptr;
    if (!TUIDFromHex(classID, cid) || factory->createInstance(cid, IComponent::iid, (void **)&component) != kResultOk || !component) {
        error = "The plugin couldn't be created.";
        return false;
    }
    if (component->initialize(SharedHost()) == kResultOk) {
        IAudioProcessor *processor = nullptr;
        if (component->queryInterface(IAudioProcessor::iid, (void **)&processor) == kResultOk && processor) {
            if (component->getBusCount(kAudio, kInput) > 0 && component->getBusCount(kAudio, kOutput) > 0) {
                for (int channels : {1, 2, 3, 4, 5, 6, 8}) if (Accepts(component, processor, ArrangementFor(channels))) counts.push_back(channels);
            }
            processor->release();
        }
        component->terminate();
    }
    component->release();
    return true;
}

// MARK: Plugin

struct VST3HostParts {
    IComponent *component = nullptr;
    IAudioProcessor *processor = nullptr;
    IEditController *controller = nullptr;
    bool separateController = false;
    IConnectionPoint *componentConnection = nullptr;
    IConnectionPoint *controllerConnection = nullptr;

    PendingEdits pending;
    ComponentHandler handler {&pending};
    ParamChanges inputChanges;
    ParamChanges outputChanges;
    /// Moved by the audio thread, for the next block. Only that thread uses them, but in `state`, with the lock.
    std::pair<ParamID, ParamValue> moved[64];
    int32 movedCount = 0;
    /// Taken by `process` when it's free, and by everything else that changes the processor.
    std::mutex processLock;
    bool active = false;
    bool processing = false;
    int channels = 0;

    ProcessData data;
    ProcessContext context {};
    std::vector<AudioBusBuffers> inputs;
    std::vector<AudioBusBuffers> outputs;
    /// A copy of the input, for the plugins that read it after they have started writing their output.
    std::vector<std::vector<float>> inputCopy;
    std::vector<float *> inputPointers;
    /// For the buses other than the main ones: silence in, and somewhere to write out.
    std::vector<float> silence;
    std::vector<float> discarded;
    std::vector<std::vector<float *>> auxPointers;

    IPlugView *view = nullptr;
    PlugFrame frame;
    bool attached = false;
};

VST3Host::VST3Host() : parts(std::make_unique<VST3HostParts>()) {}
VST3Host::~VST3Host() { close(); }

bool VST3Host::open(IPluginFactory *factory, const char *wanted, std::string &error) {
    auto &p = *parts;
    TUID cid;
    bool isThere = false;
    for (auto &info : classes(factory)) {
        if (info.category != kVstAudioEffectClass || (wanted && info.classID != wanted)) continue;
        isThere = TUIDFromHex(info.classID, cid);
        name = info.name;
        classID = info.classID;
        break;
    }
    if (!isThere) { error = "This effect isn't in the bundle anymore."; return false; }

    if (factory->createInstance(cid, IComponent::iid, (void **)&p.component) != kResultOk || !p.component) {
        p.component = nullptr;
        error = "The plugin couldn't be created.";
        return false;
    }
    if (p.component->initialize(SharedHost()) != kResultOk) {
        p.component->release();
        p.component = nullptr;
        error = "The plugin couldn't start.";
        return false;
    }
    if (p.component->queryInterface(IAudioProcessor::iid, (void **)&p.processor) != kResultOk || !p.processor) {
        p.processor = nullptr;
        close();
        error = "This plugin doesn't process audio.";
        return false;
    }
    if (p.component->queryInterface(IEditController::iid, (void **)&p.controller) != kResultOk || !p.controller) {
        p.controller = nullptr;
        TUID controllerID;
        if (p.component->getControllerClassId(controllerID) == kResultOk &&
            factory->createInstance(controllerID, IEditController::iid, (void **)&p.controller) == kResultOk && p.controller) {
            if (p.controller->initialize(SharedHost()) == kResultOk) {
                p.separateController = true;
            } else {
                p.controller->release();
                p.controller = nullptr;
            }
        }
    }
    if (p.controller) {
        p.controller->setComponentHandler(&p.handler);
        if (p.separateController) {
            p.component->queryInterface(IConnectionPoint::iid, (void **)&p.componentConnection);
            p.controller->queryInterface(IConnectionPoint::iid, (void **)&p.controllerConnection);
            if (p.componentConnection && p.controllerConnection) {
                p.componentConnection->connect(p.controllerConnection);
                p.controllerConnection->connect(p.componentConnection);
            }
        }
        MemoryStream stream;
        if (p.component->getState(&stream) == kResultOk) {
            stream.seek(0, IBStream::kIBSeekSet, nullptr);
            p.controller->setComponentState(&stream);
        }
    }
    return true;
}

// MARK: Processing

void VST3Host::stopProcessing() {
    auto &p = *parts;
    if (p.processing) p.processor->setProcessing(false);
    p.processing = false;
    if (p.active) p.component->setActive(false);
    p.active = false;
}

bool VST3Host::prepare(double sampleRate, int channels, uint64_t arrangement, int maximumFrames, bool offline, std::string &error) {
    auto &p = *parts;
    if (!p.processor) { error = "The plugin is closed."; return false; }
    std::lock_guard<std::mutex> guard(p.processLock);
    stopProcessing();
    int32 inputCount = p.component->getBusCount(kAudio, kInput);
    int32 outputCount = p.component->getBusCount(kAudio, kOutput);
    if (inputCount < 1 || outputCount < 1) { error = "This plugin has no audio input."; return false; }
    if (p.processor->canProcessSampleSize(kSample32) != kResultTrue) { error = "This plugin doesn't process 32-bit audio."; return false; }
    if (!Accepts(p.component, p.processor, arrangement)) {
        error = "This plugin doesn't take " + (channels == 1 ? std::string("mono") : channels == 2 ? std::string("stereo") : std::to_string(channels) + " channels") + ".";
        return false;
    }
    for (int32 i = 0; i < inputCount; i++) p.component->activateBus(kAudio, kInput, i, i == 0);
    for (int32 i = 0; i < outputCount; i++) p.component->activateBus(kAudio, kOutput, i, i == 0);

    ProcessSetup setup {offline ? kOffline : kRealtime, kSample32, (int32)maximumFrames, sampleRate};
    if (p.processor->setupProcessing(setup) != kResultOk) { error = "The plugin refused this sample rate."; return false; }
    if (p.component->setActive(true) != kResultOk) { error = "The plugin couldn't be turned on."; return false; }
    p.active = true;
    p.processor->setProcessing(true);
    p.processing = true;
    p.channels = channels;

    p.inputCopy.assign(channels, std::vector<float>(maximumFrames));
    p.inputPointers.resize(channels);
    for (int c = 0; c < channels; c++) p.inputPointers[c] = p.inputCopy[c].data();
    p.silence.assign(maximumFrames, 0);
    p.discarded.assign(maximumFrames, 0);
    p.auxPointers.clear();
    p.inputs.assign(inputCount, AudioBusBuffers());
    p.outputs.assign(outputCount, AudioBusBuffers());
    // Every bus gets buffers, even those that are off: some plugins read them anyway.
    auto fill = [&](std::vector<AudioBusBuffers> &buses, BusDirection direction, float *memory) {
        for (int32 i = 1; i < (int32)buses.size(); i++) {
            int32 count = ChannelCount(ArrangementOf(p.processor, direction, i));
            p.auxPointers.emplace_back(std::max(count, 1), memory);
            buses[i].numChannels = count;
            buses[i].channelBuffers32 = p.auxPointers.back().data();
        }
    };
    p.auxPointers.reserve(inputCount + outputCount);
    fill(p.inputs, kInput, p.silence.data());
    fill(p.outputs, kOutput, p.discarded.data());

    p.context = ProcessContext();
    p.context.state = ProcessContext::kPlaying | ProcessContext::kTempoValid | ProcessContext::kTimeSigValid;
    p.context.sampleRate = sampleRate;
    p.context.tempo = 120;
    p.context.timeSigNumerator = 4;
    p.context.timeSigDenominator = 4;
    p.data = ProcessData();
    p.data.processMode = offline ? kOffline : kRealtime;
    p.data.symbolicSampleSize = kSample32;
    p.data.numInputs = inputCount;
    p.data.numOutputs = outputCount;
    p.data.inputs = p.inputs.data();
    p.data.outputs = p.outputs.data();
    p.data.inputParameterChanges = &p.inputChanges;
    p.data.outputParameterChanges = &p.outputChanges;
    p.data.processContext = &p.context;
    return true;
}

/// With `processLock` held.
void VST3Host::runBlock(float **channels, int frames) {
    auto &p = *parts;
    for (int c = 0; c < p.channels; c++) if (frames > 0) memcpy(p.inputPointers[c], channels[c], frames * sizeof(float));
    p.inputs[0].numChannels = p.channels;
    p.inputs[0].silenceFlags = 0;
    p.inputs[0].channelBuffers32 = p.inputPointers.data();
    p.outputs[0].numChannels = p.channels;
    p.outputs[0].silenceFlags = 0;
    p.outputs[0].channelBuffers32 = channels;
    p.inputChanges.clear();
    p.outputChanges.clear();
    p.pending.moveInto(p.inputChanges);
    for (int32 i = 0; i < p.movedCount; i++) {
        int32 index = 0;
        auto *queue = static_cast<ParamQueue *>(p.inputChanges.addParameterData(p.moved[i].first, index));
        if (!queue) continue;
        // In place of what the window asked for.
        queue->count = 0;
        queue->addPoint(0, p.moved[i].second, index);
    }
    p.movedCount = 0;
    p.data.numSamples = frames;
    p.processor->process(p.data);
    p.context.projectTimeSamples += frames;
    p.context.continousTimeSamples += frames;
}

void VST3Host::process(float **channels, int count, int frames) {
    auto &p = *parts;
    if (!p.processLock.try_lock()) return;
    if (p.processing && count == p.channels && frames <= (int)p.silence.size()) runBlock(channels, frames);
    p.processLock.unlock();
}

void VST3Host::reset() {
    auto &p = *parts;
    std::lock_guard<std::mutex> guard(p.processLock);
    if (!p.active) return;
    // Off and on again is how VST3 empties a plugin's delays.
    p.processor->setProcessing(false);
    p.component->setActive(false);
    p.component->setActive(true);
    p.processor->setProcessing(true);
    p.context.projectTimeSamples = 0;
    p.context.continousTimeSamples = 0;
}

int64_t VST3Host::latency() { return parts->processor && parts->active ? parts->processor->getLatencySamples() : 0; }

int64_t VST3Host::tail() {
    if (!parts->processor || !parts->active) return 0;
    uint32 tail = parts->processor->getTailSamples();
    return tail == kInfiniteTail ? INT64_MAX : tail;
}

// MARK: Parameters

void VST3Host::parameters(const std::function<void(uint32_t, const std::string &)> &body) {
    auto *controller = parts->controller;
    if (!controller) return;
    for (int32 i = 0, count = controller->getParameterCount(); i < count; i++) {
        ParameterInfo info = {};
        if (controller->getParameterInfo(i, info) != kResultOk) continue;
        if (!(info.flags & ParameterInfo::kCanAutomate) || (info.flags & (ParameterInfo::kIsReadOnly | ParameterInfo::kIsHidden))) continue;
        std::string name = UTF8(info.title, 128);
        body(info.id, name.empty() ? "Parameter " + std::to_string(i + 1) : name);
    }
}

double VST3Host::value(uint32_t parameter) { return parts->controller ? parts->controller->getParamNormalized(parameter) : 0; }

void VST3Host::setValue(uint32_t parameter, double value) {
    showValue(parameter, value);
    parts->pending.add(parameter, value);
}

void VST3Host::showValue(uint32_t parameter, double value) { if (parts->controller) parts->controller->setParamNormalized(parameter, value); }

void VST3Host::moveParameter(uint32_t parameter, double value) {
    auto &p = *parts;
    for (int32 i = 0; i < p.movedCount; i++) if (p.moved[i].first == parameter) { p.moved[i].second = value; return; }
    if (p.movedCount < 64) p.moved[p.movedCount++] = {parameter, value};
}

void VST3Host::setTouched(std::function<void(uint32_t)> touched) { parts->handler.touched = std::move(touched); }

// MARK: State

/// "SDV3", then the processor's state and the controller's, each after its length.
bool VST3Host::state(std::vector<char> &data) {
    auto &p = *parts;
    if (!p.component) return false;
    std::lock_guard<std::mutex> guard(p.processLock);
    // The changes made in the window that no block of audio has taken yet.
    if (p.processing) {
        float *none[64] = {};
        std::vector<float> empty(1);
        for (int c = 0; c < std::min(p.channels, 64); c++) none[c] = empty.data();
        runBlock(none, 0);
    }
    MemoryStream component, controller;
    if (p.component->getState(&component) != kResultOk) component.data.clear();
    if (p.controller && p.controller->getState(&controller) != kResultOk) controller.data.clear();
    data.assign({'S', 'D', 'V', '3'});
    for (MemoryStream *stream : {&component, &controller}) {
        uint64_t length = stream->data.size();
        data.insert(data.end(), (const char *)&length, (const char *)&length + sizeof(length));
        data.insert(data.end(), stream->data.begin(), stream->data.end());
    }
    return true;
}

bool VST3Host::restore(const char *bytes, size_t size, std::string &error) {
    auto &p = *parts;
    if (size < 4 || memcmp(bytes, "SDV3", 4) != 0) { error = "This preset isn't for a VST3 plugin."; return false; }
    if (!p.component) { error = "The plugin is closed."; return false; }
    size_t offset = 4;
    std::vector<std::vector<char>> states;
    for (int i = 0; i < 2; i++) {
        uint64_t length = 0;
        if (sizeof(length) > size - offset) break;
        memcpy(&length, bytes + offset, sizeof(length));
        offset += sizeof(length);
        if (length > size - offset) break;
        states.emplace_back(bytes + offset, bytes + offset + length);
        offset += length;
    }
    if (states.size() != 2) { error = "This preset is damaged."; return false; }
    std::lock_guard<std::mutex> guard(p.processLock);
    if (!states[0].empty()) {
        MemoryStream component(states[0].data(), states[0].size());
        p.component->setState(&component);
        if (p.controller) {
            component.seek(0, IBStream::kIBSeekSet, nullptr);
            p.controller->setComponentState(&component);
        }
    }
    if (p.controller && !states[1].empty()) {
        MemoryStream controller(states[1].data(), states[1].size());
        p.controller->setState(&controller);
    }
    return true;
}

// MARK: Its window

IPlugView *VST3Host::makeView(const char *type, int &width, int &height, double scale) {
    auto &p = *parts;
    if (p.view) closeView();
    IPlugView *view = p.controller ? p.controller->createView(ViewType::kEditor) : nullptr;
    if (!view) return nullptr;
    if (view->isPlatformTypeSupported(type) != kResultTrue) { view->release(); return nullptr; }
    p.view = view;
    if (scale > 0) setViewScale(scale);
    ViewRect rect;
    if (view->getSize(&rect) != kResultOk || rect.getWidth() <= 0 || rect.getHeight() <= 0) rect = ViewRect(0, 0, 400, 300);
    width = rect.getWidth();
    height = rect.getHeight();
    return view;
}

bool VST3Host::setViewScale(double scale) {
    IPlugViewContentScaleSupport *support = nullptr;
    if (!parts->view || parts->view->queryInterface(IPlugViewContentScaleSupport::iid, (void **)&support) != kResultOk || !support) return false;
    bool follows = support->setContentScaleFactor((float)scale) == kResultTrue;
    support->release();
    return follows;
}

bool VST3Host::attachView(void *parent, const char *type, std::function<void(int, int)> resized) {
    auto &p = *parts;
    if (!p.view) return false;
    p.frame.resized = std::move(resized);
    p.view->setFrame(&p.frame);
    p.attached = p.view->attached(parent, type) == kResultOk;
    if (!p.attached) closeView();
    return p.attached;
}

bool VST3Host::viewCanResize() { return parts->view && parts->view->canResize() == kResultTrue; }

void VST3Host::acceptedViewSize(int &width, int &height) {
    if (!parts->view) return;
    ViewRect rect(0, 0, width, height);
    parts->view->checkSizeConstraint(&rect);
    width = rect.getWidth();
    height = rect.getHeight();
}

void VST3Host::setViewSize(int width, int height) {
    if (!parts->view) return;
    ViewRect rect(0, 0, width, height);
    parts->view->onSize(&rect);
}

void VST3Host::closeView() {
    auto &p = *parts;
    if (!p.view) return;
    if (p.attached) p.view->removed();
    p.attached = false;
    p.view->setFrame(nullptr);
    p.view->release();
    p.view = nullptr;
    p.frame.resized = nullptr;
}

void VST3Host::close() {
    auto &p = *parts;
    closeView();
    {
        std::lock_guard<std::mutex> guard(p.processLock);
        if (p.component) stopProcessing();
    }
    if (p.componentConnection && p.controllerConnection) {
        p.componentConnection->disconnect(p.controllerConnection);
        p.controllerConnection->disconnect(p.componentConnection);
    }
    if (p.componentConnection) p.componentConnection->release();
    if (p.controllerConnection) p.controllerConnection->release();
    p.componentConnection = p.controllerConnection = nullptr;
    if (p.controller) {
        p.controller->setComponentHandler(nullptr);
        if (p.separateController) p.controller->terminate();
        p.controller->release();
        p.controller = nullptr;
    }
    if (p.processor) p.processor->release();
    p.processor = nullptr;
    if (p.component) {
        p.component->terminate();
        p.component->release();
        p.component = nullptr;
    }
}
