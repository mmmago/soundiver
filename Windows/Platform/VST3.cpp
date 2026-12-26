// VST3 effects: what loads their bundles on Windows. Their host is the one of the Mac (macOS/Sources/Effects/VST3/VST3Host.cpp).
#include "Internal.h"
#include "VST3Host.h"
#include "VST3Bundle.h"

using namespace Steinberg;

struct SDPluginHost { VST3Host host; };

static char *copyOf(const std::string &text) {
    auto copy = (char *)malloc(text.size() + 1);
    memcpy(copy, text.c_str(), text.size() + 1);
    return copy;
}
static void tell(char **error, const std::string &message) { if (error) *error = copyOf(message.empty() ? "The plugin failed." : message); }

bool sd_vst3_is_loadable(const uint16_t *path) { return !vst3Code((LPCWSTR)path).empty(); }

SDPluginHost *sd_vst3_open(const uint16_t *path, const char *classID, char **error) {
    std::string problem;
    auto factory = vst3Factory((LPCWSTR)path, problem);
    if (!factory) { tell(error, problem); return nullptr; }
    auto host = new SDPluginHost();
    if (host->host.open(factory, classID, problem)) return host;
    tell(error, problem);
    delete host;
    return nullptr;
}
void sd_vst3_close(SDPluginHost *h) { h->host.close(); }
void sd_vst3_release(SDPluginHost *h) { h->host.close(); delete h; }
const char *sd_vst3_name(SDPluginHost *h) { return h->host.name.c_str(); }
const char *sd_vst3_class(SDPluginHost *h) { return h->host.classID.c_str(); }

bool sd_vst3_prepare(SDPluginHost *h, double sampleRate, int32_t channels, uint64_t arrangement, int32_t maximumFrames, bool offline, char **error) {
    std::string problem;
    if (h->host.prepare(sampleRate, channels, arrangement, maximumFrames, offline, problem)) return true;
    tell(error, problem);
    return false;
}
void sd_vst3_process(SDPluginHost *h, float **channels, int32_t count, int32_t frames) { h->host.process(channels, count, frames); }
void sd_vst3_reset(SDPluginHost *h) { h->host.reset(); }
int64_t sd_vst3_latency(SDPluginHost *h) { return h->host.latency(); }
int64_t sd_vst3_tail(SDPluginHost *h) { return h->host.tail(); }

void sd_vst3_parameters(SDPluginHost *h, void *user, void (*each)(void *, uint32_t, const char *)) {
    h->host.parameters([&](uint32_t parameter, const std::string &name) { each(user, parameter, name.c_str()); });
}
double sd_vst3_value(SDPluginHost *h, uint32_t parameter) { return h->host.value(parameter); }
void sd_vst3_set_value(SDPluginHost *h, uint32_t parameter, double value) { h->host.setValue(parameter, value); }
void sd_vst3_show_value(SDPluginHost *h, uint32_t parameter, double value) { h->host.showValue(parameter, value); }
void sd_vst3_move(SDPluginHost *h, uint32_t parameter, double value) { h->host.moveParameter(parameter, value); }
void sd_vst3_watch(SDPluginHost *h, void *user, void (*touched)(void *, uint32_t)) {
    if (touched) h->host.setTouched([=](uint32_t parameter) { touched(user, parameter); }); else h->host.setTouched(nullptr);
}

void *sd_vst3_state(SDPluginHost *h, int64_t *length) {
    std::vector<char> data;
    if (!h->host.state(data)) return nullptr;
    auto copy = malloc(std::max<size_t>(1, data.size()));
    memcpy(copy, data.data(), data.size());
    *length = (int64_t)data.size();
    return copy;
}
bool sd_vst3_restore(SDPluginHost *h, const void *bytes, int64_t length, char **error) {
    std::string problem;
    if (h->host.restore((const char *)bytes, (size_t)length, problem)) return true;
    tell(error, problem);
    return false;
}

bool sd_vst3_make_view(SDPluginHost *h, double scale, int32_t *width, int32_t *height) {
    int w = 0, t = 0;
    if (!h->host.makeView(kPlatformTypeHWND, w, t, scale)) return false;
    *width = w; *height = t;
    return true;
}
bool sd_vst3_attach_view(SDPluginHost *h, void *parent, void *user, void (*resized)(void *, int32_t, int32_t)) {
    return h->host.attachView(parent, kPlatformTypeHWND, [=](int width, int height) { resized(user, width, height); });
}
bool sd_vst3_view_can_resize(SDPluginHost *h) { return h->host.viewCanResize(); }
void sd_vst3_accepted_size(SDPluginHost *h, int32_t *width, int32_t *height) {
    int w = *width, t = *height;
    h->host.acceptedViewSize(w, t);
    *width = w; *height = t;
}
void sd_vst3_set_view_size(SDPluginHost *h, int32_t width, int32_t height) { h->host.setViewSize(width, height); }
void sd_vst3_set_view_scale(SDPluginHost *h, double scale) { h->host.setViewScale(scale); }
void sd_vst3_close_view(SDPluginHost *h) { h->host.closeView(); }
