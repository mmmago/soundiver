// Sound outputs, with WASAPI in shared mode.
#include "Internal.h"
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#include <avrt.h>
#include <atomic>
#include <mutex>
#include <thread>

namespace {

void joinCOM() {
    useCOM();
}

ComPtr<IMMDeviceEnumerator> enumerator() {
    joinCOM();
    ComPtr<IMMDeviceEnumerator> e;
    CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&e));
    return e;
}

std::mutex lock;
/// The ids of the devices seen: a device keeps its number, from 1.
std::vector<std::wstring> known;
struct Watcher { void *user; void (*changed)(void *); };
std::vector<Watcher> watchers;

uint32_t numberOf(const std::wstring &uid) {
    std::lock_guard g(lock);
    for (size_t i = 0; i < known.size(); i++) if (known[i] == uid) return (uint32_t)i + 1;
    known.push_back(uid);
    return (uint32_t)known.size();
}

bool describe(IMMDevice *device, SDDevice *d) {
    *d = {};
    LPWSTR id = nullptr;
    if (FAILED(device->GetId(&id))) return false;
    wcsncpy_s((wchar_t *)d->uid, 200, id, _TRUNCATE);
    d->id = numberOf(id);
    CoTaskMemFree(id);
    ComPtr<IPropertyStore> store;
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &store))) {
        PROPVARIANT name;
        PropVariantInit(&name);
        if (SUCCEEDED(store->GetValue(PKEY_Device_FriendlyName, &name)) && name.vt == VT_LPWSTR) wcsncpy_s((wchar_t *)d->name, 128, name.pwszVal, _TRUNCATE);
        PropVariantClear(&name);
    }
    ComPtr<IAudioClient> client;
    WAVEFORMATEX *format = nullptr;
    if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client)) || FAILED(client->GetMixFormat(&format))) return false;
    d->channels = format->nChannels;
    d->rate = format->nSamplesPerSec;
    if (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE) d->mask = ((WAVEFORMATEXTENSIBLE *)format)->dwChannelMask;
    CoTaskMemFree(format);
    return true;
}

ComPtr<IMMDevice> deviceOf(uint32_t id) {
    std::wstring uid;
    {
        std::lock_guard g(lock);
        if (id < 1 || id > known.size()) return nullptr;
        uid = known[id - 1];
    }
    ComPtr<IMMDevice> device;
    DWORD state = 0;
    auto e = enumerator();
    if (!e || FAILED(e->GetDevice(uid.c_str(), &device)) || FAILED(device->GetState(&state)) || state != DEVICE_STATE_ACTIVE) return nullptr;
    return device;
}

struct Notifier : IMMNotificationClient {
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **to) override {
        if (id == __uuidof(IUnknown) || id == __uuidof(IMMNotificationClient)) { *to = this; return S_OK; }
        *to = nullptr;
        return E_NOINTERFACE;
    }
    void tell() {
        std::vector<Watcher> all;
        { std::lock_guard g(lock); all = watchers; }
        for (auto &w : all) w.changed(w.user);
    }
    HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { tell(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { tell(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { tell(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR) override { if (flow == eRender && role == eConsole) tell(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY key) override {
        // PKEY_AudioEngine_DeviceFormat: another rate, or other speakers.
        static const GUID format = {0xf19f064d, 0x082c, 0x4e27, {0xbc, 0x73, 0x68, 0x82, 0xa1, 0xbb, 0x8e, 0x4c}};
        if (key.fmtid == format && key.pid == 0) tell();
        return S_OK;
    }
};

} // namespace

int32_t sd_devices(SDDevice *devices, int32_t capacity) {
    auto e = enumerator();
    ComPtr<IMMDeviceCollection> all;
    UINT count = 0;
    if (!e || FAILED(e->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &all)) || FAILED(all->GetCount(&count))) return 0;
    int32_t found = 0;
    for (UINT i = 0; i < count && found < capacity; i++) {
        ComPtr<IMMDevice> device;
        if (SUCCEEDED(all->Item(i, &device)) && describe(device.Get(), devices + found)) found++;
    }
    return found;
}
bool sd_device(uint32_t id, SDDevice *d) { auto device = deviceOf(id); return device && describe(device.Get(), d); }
uint32_t sd_device_default(void) {
    auto e = enumerator();
    ComPtr<IMMDevice> device;
    LPWSTR id = nullptr;
    if (!e || FAILED(e->GetDefaultAudioEndpoint(eRender, eConsole, &device)) || FAILED(device->GetId(&id))) return 0;
    uint32_t number = numberOf(id);
    CoTaskMemFree(id);
    return number;
}
uint32_t sd_device_with_uid(const uint16_t *uid) {
    uint32_t number = numberOf((const wchar_t *)uid);
    return deviceOf(number) ? number : 0;
}
void sd_devices_watch(void *user, void (*changed)(void *user)) {
    static Notifier notifier;
    static ComPtr<IMMDeviceEnumerator> watched;
    bool isFirst;
    { std::lock_guard g(lock); watchers.push_back({user, changed}); isFirst = watchers.size() == 1; }
    if (isFirst && (watched = enumerator())) watched->RegisterEndpointNotificationCallback(&notifier);
}

// ---- Output

struct SDOutput {
    ComPtr<IAudioClient> client;
    ComPtr<IAudioRenderClient> renderer;
    HANDLE wake = nullptr;
    UINT32 size = 0;
    int channels = 0;
    double rate = 0, latency = 0;
    void *user = nullptr;
    SDRender render = nullptr;
    void (*lost)(void *) = nullptr;
    std::atomic<bool> stops{false};
    /// Stopped by its own thread, which then lets go of it.
    bool endsItself = false;
    std::thread thread;
    std::vector<float> samples;
    std::vector<float *> buffers;

    bool fill() {
        UINT32 waiting = 0;
        HRESULT r = client->GetCurrentPadding(&waiting);
        if (FAILED(r)) return false;
        UINT32 room = size - waiting;
        if (!room) return true;
        BYTE *to = nullptr;
        if (FAILED(renderer->GetBuffer(room, &to))) return false;
        render(user, buffers.data(), channels, (int32_t)room);
        auto out = (float *)to;
        for (int c = 0; c < channels; c++) { const float *in = buffers[c]; for (UINT32 i = 0; i < room; i++) out[i * channels + c] = in[i]; }
        return SUCCEEDED(renderer->ReleaseBuffer(room, 0));
    }
    void run() {
        joinCOM();
        DWORD task = 0;
        HANDLE priority = AvSetMmThreadCharacteristicsW(L"Pro Audio", &task);
        // Numbers too small to be heard cost a lot otherwise.
#if defined(_M_ARM64)
        _WriteStatusReg(ARM64_FPCR, _ReadStatusReg(ARM64_FPCR) | (1 << 24));
#else
        _mm_setcsr(_mm_getcsr() | 0x8040);
#endif
        bool isFine = fill() && SUCCEEDED(client->Start());
        while (isFine && !stops) {
            DWORD r = WaitForSingleObject(wake, 2000);
            if (stops) break;
            isFine = r == WAIT_OBJECT_0 && fill();
        }
        client->Stop();
        if (priority) AvRevertMmThreadCharacteristics(priority);
        if (!isFine && !stops && lost) lost(user);
    }
};

SDOutput *sd_output_start(uint32_t id, void *user, SDRender render, void (*lost)(void *user)) {
    auto device = deviceOf(id);
    if (!device) return nullptr;
    auto o = std::make_unique<SDOutput>();
    WAVEFORMATEX *format = nullptr;
    if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &o->client)) || FAILED(o->client->GetMixFormat(&format))) return nullptr;
    o->channels = format->nChannels;
    o->rate = format->nSamplesPerSec;
    // Windows' mixer is always in 32-bit float.
    bool isFloat = format->wBitsPerSample == 32 && (format->wFormatTag == WAVE_FORMAT_IEEE_FLOAT || (format->wFormatTag == WAVE_FORMAT_EXTENSIBLE && ((WAVEFORMATEXTENSIBLE *)format)->SubFormat.Data1 == WAVE_FORMAT_IEEE_FLOAT));
    HRESULT r = isFloat ? o->client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_NOPERSIST, 0, 0, format, nullptr) : E_FAIL;
    CoTaskMemFree(format);
    if (FAILED(r)) return nullptr;
    o->wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    REFERENCE_TIME delay = 0;
    if (FAILED(o->client->SetEventHandle(o->wake)) || FAILED(o->client->GetBufferSize(&o->size)) || FAILED(o->client->GetService(IID_PPV_ARGS(&o->renderer)))) { CloseHandle(o->wake); return nullptr; }
    o->client->GetStreamLatency(&delay);
    o->latency = delay / 1e7 + o->size / o->rate;
    o->samples.resize((size_t)o->size * o->channels);
    for (int c = 0; c < o->channels; c++) o->buffers.push_back(o->samples.data() + (size_t)c * o->size);
    o->user = user;
    o->render = render;
    o->lost = lost;
    auto output = o.release();
    output->thread = std::thread([output] {
        output->run();
        if (output->endsItself) { CloseHandle(output->wake); delete output; }
    });
    return output;
}
void sd_output_stop(SDOutput *o) {
    o->stops = true;
    SetEvent(o->wake);
    // `render` holds the engine for as long as it runs: when everything else let go of it meanwhile, it ends here, on the thread of the sound.
    if (o->thread.get_id() == std::this_thread::get_id()) {
        o->endsItself = true;
        o->thread.detach();
        return;
    }
    if (o->thread.joinable()) o->thread.join();
    CloseHandle(o->wake);
    delete o;
}
double sd_output_latency(SDOutput *o) { return o->latency; }
