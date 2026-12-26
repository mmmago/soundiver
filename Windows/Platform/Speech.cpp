// What is said in a sound: NVIDIA's Parakeet, run by sherpa-onnx, and Silero's detector of voices. Its libraries are beside the app, and only loaded once
// they're needed: the app opens without them.
#include "Internal.h"
#include <deque>
#include "sherpa-onnx/c-api/c-api.h"

#define EACH_FUNCTION(X) \
    X(SherpaOnnxCreateOfflineRecognizer) X(SherpaOnnxDestroyOfflineRecognizer) X(SherpaOnnxCreateOfflineStream) X(SherpaOnnxDestroyOfflineStream) \
    X(SherpaOnnxAcceptWaveformOffline) X(SherpaOnnxDecodeOfflineStream) X(SherpaOnnxGetOfflineStreamResult) X(SherpaOnnxDestroyOfflineRecognizerResult) \
    X(SherpaOnnxCreateVoiceActivityDetector) X(SherpaOnnxDestroyVoiceActivityDetector) X(SherpaOnnxVoiceActivityDetectorAcceptWaveform) \
    X(SherpaOnnxVoiceActivityDetectorEmpty) X(SherpaOnnxVoiceActivityDetectorFront) X(SherpaOnnxVoiceActivityDetectorPop) X(SherpaOnnxVoiceActivityDetectorFlush) \
    X(SherpaOnnxDestroySpeechSegment) X(SherpaOnnxCreateLinearResampler) X(SherpaOnnxDestroyLinearResampler) X(SherpaOnnxLinearResamplerResample) \
    X(SherpaOnnxLinearResamplerResampleFree)

struct SpeechLibrary {
#define X(name) decltype(&::name) name = nullptr;
    EACH_FUNCTION(X)
#undef X
    bool isLoaded = false;

    SpeechLibrary() {
        wchar_t path[1024];
        DWORD length = GetModuleFileNameW(nullptr, path, 1024);
        std::wstring folder(path, length);
        folder.resize(folder.rfind(L'\\') + 1);
        // Windows has an onnxruntime.dll of its own, older: this one has to come first.
        HMODULE runtime = LoadLibraryExW((folder + L"onnxruntime.dll").c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
        HMODULE module = runtime ? LoadLibraryExW((folder + L"sherpa-onnx-c-api.dll").c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH) : nullptr;
        if (!module) return;
        isLoaded = true;
#define X(name) name = (decltype(name))GetProcAddress(module, #name); if (!name) isLoaded = false;
        EACH_FUNCTION(X)
#undef X
    }
};
static const SpeechLibrary &library() { static SpeechLibrary value; return value; }

static std::string utf8(const uint16_t *text) {
    int length = WideCharToMultiByte(CP_UTF8, 0, (LPCWSTR)text, -1, nullptr, 0, nullptr, nullptr);
    std::string result(std::max(0, length - 1), 0);
    WideCharToMultiByte(CP_UTF8, 0, (LPCWSTR)text, -1, result.data(), length, nullptr, nullptr);
    return result;
}
static const int speechRate = 16000;

bool sd_speech_is_there(void) { return library().isLoaded; }

// MARK: Words

struct SDRecognizer { const SherpaOnnxOfflineRecognizer *model; std::mutex lock; };

SDRecognizer *sd_recognizer_create(const uint16_t *folder, int32_t threads) {
    auto &l = library();
    if (!l.isLoaded) return nullptr;
    std::string base = utf8(folder) + "\\", encoder = base + "encoder.int8.onnx", decoder = base + "decoder.int8.onnx", joiner = base + "joiner.int8.onnx", tokens = base + "tokens.txt";
    SherpaOnnxOfflineRecognizerConfig config = {};
    config.feat_config.sample_rate = speechRate;
    config.feat_config.feature_dim = 80;
    config.model_config.transducer.encoder = encoder.c_str();
    config.model_config.transducer.decoder = decoder.c_str();
    config.model_config.transducer.joiner = joiner.c_str();
    config.model_config.tokens = tokens.c_str();
    config.model_config.num_threads = threads;
    config.model_config.provider = "cpu";
    config.model_config.model_type = "nemo_transducer";
    config.decoding_method = "greedy_search";
    auto model = l.SherpaOnnxCreateOfflineRecognizer(&config);
    return model ? new SDRecognizer{model} : nullptr;
}
void sd_recognizer_release(SDRecognizer *r) { library().SherpaOnnxDestroyOfflineRecognizer(r->model); delete r; }

char *sd_recognizer_read(SDRecognizer *r, const float *samples, int32_t count, double start) {
    auto &l = library();
    std::lock_guard<std::mutex> guard(r->lock);
    auto stream = l.SherpaOnnxCreateOfflineStream(r->model);
    if (!stream) return nullptr;
    l.SherpaOnnxAcceptWaveformOffline(stream, speechRate, samples, count);
    l.SherpaOnnxDecodeOfflineStream(r->model, stream);
    std::string lines;
    if (auto result = l.SherpaOnnxGetOfflineStreamResult(stream)) {
        double end = start + (double)count / speechRate;
        for (int i = 0; result->timestamps && i < result->count; i++) {
            double from = start + result->timestamps[i], to = i + 1 < result->count ? start + result->timestamps[i + 1] : end;
            if (result->durations && result->durations[i] > 0) to = std::min(to, from + result->durations[i]);
            char times[64];
            snprintf(times, sizeof times, "%d %d ", (int)lround(from * 1000), (int)lround(std::max(from, to) * 1000));
            std::string text = result->tokens_arr[i];
            for (auto &c : text) if (c == '\n') c = ' ';
            lines += times + text + "\n";
        }
        l.SherpaOnnxDestroyOfflineRecognizerResult(result);
    }
    l.SherpaOnnxDestroyOfflineStream(stream);
    return _strdup(lines.c_str());
}

// MARK: Voices

struct SDVoiceDetector {
    const SherpaOnnxVoiceActivityDetector *detector = nullptr;
    const SherpaOnnxLinearResampler *resampler = nullptr;
    /// At 16 kHz: what is still to be given to the detector, a whole number of its windows at a time; then what it may still find speech in.
    std::vector<float> waiting, heard, found;
    int64_t heardFrom = 0;
};
static const int voiceWindow = 512;
/// Around what is found: the detector is late on soft consonants.
static const int voicePadding = speechRate / 5;

SDVoiceDetector *sd_voice_create(const uint16_t *model, double sampleRate, float threshold, float silence, float longest) {
    auto &l = library();
    if (!l.isLoaded) return nullptr;
    std::string path = utf8(model);
    SherpaOnnxVadModelConfig config = {};
    config.silero_vad.model = path.c_str();
    config.silero_vad.threshold = threshold;
    config.silero_vad.min_silence_duration = silence;
    config.silero_vad.min_speech_duration = 0.1f;
    config.silero_vad.window_size = voiceWindow;
    config.silero_vad.max_speech_duration = longest;
    config.sample_rate = speechRate;
    config.num_threads = 1;
    config.provider = "cpu";
    auto v = new SDVoiceDetector();
    v->detector = l.SherpaOnnxCreateVoiceActivityDetector(&config, longest + 30);
    int rate = (int)lround(sampleRate);
    if (rate != speechRate) v->resampler = l.SherpaOnnxCreateLinearResampler(rate, speechRate, 0.99f * 0.5f * std::min(rate, speechRate), 6);
    if (v->detector && (rate == speechRate || v->resampler)) return v;
    sd_voice_release(v);
    return nullptr;
}
void sd_voice_release(SDVoiceDetector *v) {
    if (v->detector) library().SherpaOnnxDestroyVoiceActivityDetector(v->detector);
    if (v->resampler) library().SherpaOnnxDestroyLinearResampler(v->resampler);
    delete v;
}

static void hear(SDVoiceDetector *v, const float *samples, int count) {
    auto &l = library();
    v->waiting.insert(v->waiting.end(), samples, samples + count);
    size_t whole = v->waiting.size() / voiceWindow * voiceWindow;
    if (!whole) return;
    v->heard.insert(v->heard.end(), v->waiting.begin(), v->waiting.begin() + whole);
    // One window at a time: it says once for each call whether there is a voice, and that all of it is.
    for (size_t i = 0; i < whole; i += voiceWindow) l.SherpaOnnxVoiceActivityDetectorAcceptWaveform(v->detector, v->waiting.data() + i, voiceWindow);
    v->waiting.erase(v->waiting.begin(), v->waiting.begin() + whole);
}

void sd_voice_feed(SDVoiceDetector *v, const float *samples, int32_t count) {
    auto &l = library();
    if (!v->resampler) { hear(v, samples, count); return; }
    if (auto out = l.SherpaOnnxLinearResamplerResample(v->resampler, samples, count, 0)) {
        hear(v, out->samples, out->n);
        l.SherpaOnnxLinearResamplerResampleFree(out);
    }
}
void sd_voice_finish(SDVoiceDetector *v) {
    std::vector<float> silence(voiceWindow * 2, 0.0f);
    hear(v, silence.data(), (int)silence.size());
    library().SherpaOnnxVoiceActivityDetectorFlush(v->detector);
}
const float *sd_voice_next(SDVoiceDetector *v, double *start, int32_t *count) {
    auto &l = library();
    if (l.SherpaOnnxVoiceActivityDetectorEmpty(v->detector)) {
        // Only what may still be the beginning of something is kept: the longest that is found, and as much again.
        const size_t kept = (size_t)speechRate * 90;
        if (v->heard.size() > kept * 2) { size_t gone = v->heard.size() - kept; v->heard.erase(v->heard.begin(), v->heard.begin() + gone); v->heardFrom += (int64_t)gone; }
        return nullptr;
    }
    auto segment = l.SherpaOnnxVoiceActivityDetectorFront(v->detector);
    int64_t from = std::max(v->heardFrom, (int64_t)segment->start - voicePadding), to = std::min(v->heardFrom + (int64_t)v->heard.size(), (int64_t)segment->start + segment->n + voicePadding);
    l.SherpaOnnxDestroySpeechSegment(segment);
    l.SherpaOnnxVoiceActivityDetectorPop(v->detector);
    if (to <= from) return sd_voice_next(v, start, count);
    v->found.assign(v->heard.begin() + (from - v->heardFrom), v->heard.begin() + (to - v->heardFrom));
    *start = (double)from / speechRate;
    *count = (int32_t)v->found.size();
    return v->found.data();
}
