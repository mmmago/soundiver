// Rate, speed and pitch: a windowed sinc whose ratio can change as it goes, and Signalsmith Stretch.
#include "Internal.h"
#include <cmath>
#include <memory>
#pragma warning(push, 0)
#pragma warning(disable : 4244 4305 4267)
#include "../Vendor/Signalsmith/signalsmith-stretch.h"
#pragma warning(pop)

namespace {
constexpr double pi = 3.14159265358979323846;

double bessel(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 40; k++) { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; if (term < sum * 1e-17) break; }
    return sum;
}

/// Half of a sinc in a Kaiser window, `steps` values for each frame.
struct Kernel {
    static constexpr int steps = 512;
    int width;
    /// Of the source's band, what is kept: the rest is where the window falls.
    double band;
    std::vector<float> values;
    explicit Kernel(int w) : width(w), values((size_t)w * steps + 2) {
        double beta = w >= 48 ? 12.5 : 8.5, top = bessel(beta);
        band = 1 - (beta / pi * 1.05) / w;
        for (size_t i = 0; i < values.size(); i++) {
            double x = (double)i / steps, r = x / w;
            double window = r >= 1 ? 0 : bessel(beta * sqrt(1 - r * r)) / top, sinc = x == 0 ? 1 : sin(pi * x * band) / (pi * x * band);
            values[i] = (float)(window * sinc * band);
        }
    }
};
const Kernel &kernelOf(int width) {
    static const Kernel heard(16), kept(64);
    return width >= 48 ? kept : heard;
}
} // namespace

struct SDResampler {
    const Kernel &kernel;
    int channels;
    std::vector<std::vector<float>> source;
    /// The next frame's place in `source`, and how many frames of it are real.
    double place = 0;
    int64_t count = 0, end = -1;
    std::vector<float> weights;
    SDResampler(int c, int width) : kernel(kernelOf(width)), channels(c), source(c) { reset(); }
    void reset() {
        // Silence before the first frame, so that it's the first one heard.
        for (auto &s : source) s.assign(lead, 0);
        place = lead;
        count = lead;
        end = -1;
    }
    /// The most a frame leans on, on each side: 8 times faster at the most, slower ratios are cut there.
    static constexpr int lead = 1024;
    int reach(double ratio) const { return std::min(lead - 2, (int)ceil(kernel.width * std::max(1.0, ratio)) + 1); }
};

SDResampler *sd_resampler_create(int32_t channels, int32_t width) { return new SDResampler(channels, width); }
void sd_resampler_release(SDResampler *r) { delete r; }
void sd_resampler_reset(SDResampler *r) { r->reset(); }

int32_t sd_resampler_needs(SDResampler *r, double ratio, int32_t frames) {
    if (r->end >= 0 || frames <= 0) return 0;
    return (int32_t)std::max<int64_t>(0, (int64_t)ceil(r->place + ratio * (frames - 1)) + r->reach(ratio) + 1 - r->count);
}

void sd_resampler_push(SDResampler *r, const float *const *channels, int32_t frames) {
    // What is behind isn't needed any more.
    int64_t behind = (int64_t)r->place - SDResampler::lead;
    if (behind > 16384) {
        for (auto &s : r->source) { memmove(s.data(), s.data() + behind, (size_t)(r->count - behind) * 4); s.resize((size_t)(r->count - behind)); }
        r->place -= (double)behind;
        r->count -= behind;
    }
    for (int c = 0; c < r->channels; c++) r->source[c].insert(r->source[c].end(), channels[c], channels[c] + frames);
    r->count += frames;
}

void sd_resampler_end(SDResampler *r) {
    if (r->end >= 0) return;
    r->end = r->count;
    for (auto &s : r->source) s.resize(s.size() + SDResampler::lead, 0);
    r->count += SDResampler::lead;
}

int32_t sd_resampler_take(SDResampler *r, double ratio, float *const *channels, int32_t frames) {
    const Kernel &k = r->kernel;
    // Faster, what would fold back is cut: the sinc is wider, and lower.
    double cut = std::min(1.0, 1 / std::max(ratio, 1e-6));
    if (k.width / cut > SDResampler::lead - 2) cut = (double)k.width / (SDResampler::lead - 2);
    int reach = r->reach(ratio);
    double step = cut * Kernel::steps;
    size_t last = k.values.size() - 2;
    if (r->weights.size() < 2 * SDResampler::lead) r->weights.resize(2 * SDResampler::lead);
    for (int32_t i = 0; i < frames; i++) {
        int64_t whole = (int64_t)floor(r->place);
        // The last frame lasts as long as the others.
        if (r->end >= 0 ? r->place >= (double)r->end - 1e-4 : whole + reach >= r->count) return i;
        double part = r->place - (double)whole;
        if (ratio == 1 && part == 0) {
            for (int c = 0; c < r->channels; c++) channels[c][i] = r->source[c][whole];
            r->place += 1;
            continue;
        }
        int64_t from = std::max<int64_t>(0, whole - reach + 1), to = std::min(r->count - 1, whole + reach);
        int n = (int)(to - from + 1);
        float *w = r->weights.data();
        for (int j = 0; j < n; j++) {
            double x = fabs((double)(from + j) - r->place) * step;
            size_t at = (size_t)x;
            w[j] = at >= last ? 0 : (float)((k.values[at] + (k.values[at + 1] - k.values[at]) * (float)(x - (double)at)) * cut);
        }
        for (int c = 0; c < r->channels; c++) {
            const float *s = r->source[c].data() + from;
            float a[4] = {};
            int j = 0;
            for (; j + 4 <= n; j += 4) for (int q = 0; q < 4; q++) a[q] += s[j + q] * w[j + q];
            for (; j < n; j++) a[0] += s[j] * w[j];
            channels[c][i] = a[0] + a[1] + a[2] + a[3];
        }
        r->place += ratio;
    }
    return frames;
}

// ---- Stretch

struct SDStretch {
    signalsmith::stretch::SignalsmithStretch<float> engine{12345};
    double rate;
    double semitones = 0;
};

SDStretch *sd_stretch_create(int32_t channels, double rate) {
    auto s = new SDStretch();
    s->rate = rate;
    s->engine.presetDefault(channels, (float)rate, true);
    return s;
}
void sd_stretch_release(SDStretch *s) { delete s; }
void sd_stretch_reset(SDStretch *s) { s->engine.reset(); }
void sd_stretch_set_semitones(SDStretch *s, double semitones) {
    if (s->semitones == semitones) return;
    s->semitones = semitones;
    s->engine.setTransposeSemitones((float)semitones, (float)(8000 / s->rate));
}
int32_t sd_stretch_lead(SDStretch *s, double speed) { return (int32_t)ceil(s->engine.outputSeekLength((float)speed)); }
void sd_stretch_start(SDStretch *s, const float *const *input, int32_t frames) { s->engine.outputSeek(input, frames); }
void sd_stretch_process(SDStretch *s, const float *const *input, int32_t inputFrames, float *const *output, int32_t outputFrames) {
    s->engine.process(input, inputFrames, output, outputFrames);
}
