// Sound files. PCM (WAV, RF64, W64, AIFF, CAF) is read here, to the frame; FLAC and MP3 by dr_libs; the rest (AAC, Apple Lossless…) by Windows.
#include "Internal.h"
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <propsys.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shobjidl.h>
#include <mutex>

#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_OGG
#include "../Vendor/dr_libs/dr_flac.h"
#define DR_MP3_IMPLEMENTATION
#include "../Vendor/dr_libs/dr_mp3.h"

struct SDSoundFile {
    SDSoundInfo info = {};
    virtual ~SDSoundFile() {}
    virtual int64_t read(int64_t frame, float *const *channels, int64_t count) = 0;
};

namespace {

constexpr uint32_t code(const char (&t)[5]) { return (uint32_t)(uint8_t)t[0] << 24 | (uint32_t)(uint8_t)t[1] << 16 | (uint32_t)(uint8_t)t[2] << 8 | (uint32_t)(uint8_t)t[3]; }

// ---- PCM

struct Disk {
    HANDLE handle = INVALID_HANDLE_VALUE;
    int64_t size = 0;
    ~Disk() { if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle); }
    bool open(const wchar_t *path) {
        handle = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        LARGE_INTEGER s = {};
        if (handle == INVALID_HANDLE_VALUE || !GetFileSizeEx(handle, &s)) return false;
        size = s.QuadPart;
        return true;
    }
    /// Returns how many bytes there were, or -1.
    int64_t read(int64_t at, void *to, int64_t count) {
        int64_t done = 0;
        while (done < count) {
            OVERLAPPED where = {};
            where.Offset = (DWORD)(at + done);
            where.OffsetHigh = (DWORD)((at + done) >> 32);
            DWORD got = 0;
            if (!ReadFile(handle, (char *)to + done, (DWORD)std::min<int64_t>(count - done, 1 << 24), &got, &where)) return GetLastError() == ERROR_HANDLE_EOF ? done : -1;
            if (!got) break;
            done += got;
        }
        return done;
    }
};

uint16_t l16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
uint32_t l32(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }
uint64_t l64(const uint8_t *p) { return l32(p) | (uint64_t)l32(p + 4) << 32; }
uint16_t b16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }
uint32_t b32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
uint64_t b64(const uint8_t *p) { return (uint64_t)b32(p) << 32 | b32(p + 4); }

enum class Sample { u8, s8, s16, s24, s32, f32, f64, ulaw, alaw };

float ulaw(uint8_t v) {
    v = ~v;
    int t = ((v & 0xF) << 3) + 0x84;
    t <<= (v & 0x70) >> 4;
    return (float)(v & 0x80 ? 0x84 - t : t - 0x84) / 32768;
}
float alaw(uint8_t v) {
    v ^= 0x55;
    int t = (v & 0xF) << 4, segment = (v & 0x70) >> 4;
    t += segment ? 0x108 : 8;
    if (segment > 1) t <<= segment - 1;
    return (float)(v & 0x80 ? t : -t) / 32768;
}

struct PCMFile : SDSoundFile {
    Disk disk;
    int64_t start = 0;
    int frameBytes = 0, sampleBytes = 0;
    Sample kind = Sample::s16;
    bool isBig = false;
    std::vector<uint8_t> block;

    bool set(int bits, bool isFloat, int containerBytes) {
        sampleBytes = containerBytes;
        if (isFloat) kind = containerBytes == 8 ? Sample::f64 : Sample::f32;
        else switch (containerBytes) { case 1: kind = Sample::u8; break; case 2: kind = Sample::s16; break; case 3: kind = Sample::s24; break; case 4: kind = Sample::s32; break; default: return false; }
        if (isFloat && containerBytes != 4 && containerBytes != 8) return false;
        info.bits = bits;
        info.isFloat = isFloat;
        info.codec = code("lpcm");
        return true;
    }
    void setLaw(bool isMu) { kind = isMu ? Sample::ulaw : Sample::alaw; sampleBytes = 1; info.bits = 8; info.codec = code(isMu ? "ulaw" : "alaw"); }

    bool finish(int64_t bytes) {
        if (start <= 0 || info.channels < 1 || info.channels > 1024 || !(info.rate > 0) || !sampleBytes) return false;
        frameBytes = sampleBytes * info.channels;
        bytes = std::max<int64_t>(0, std::min(bytes, disk.size - start));
        info.frames = bytes / frameBytes;
        return true;
    }

    template <int N, bool Big> static uint32_t raw(const uint8_t *p) {
        uint32_t v = 0;
        for (int i = 0; i < N; i++) v |= (uint32_t)p[Big ? i : N - 1 - i] << (24 - 8 * i);
        return v;
    }
    template <int N, bool Big> static void integers(const uint8_t *p, int step, float *to, int64_t count) {
        constexpr float scale = 1.0f / 2147483648.0f;
        for (int64_t i = 0; i < count; i++, p += step) to[i] = (float)(int32_t)raw<N, Big>(p) * scale;
    }
    void convert(const uint8_t *p, float *to, int64_t count) {
        switch (kind) {
        case Sample::u8: for (int64_t i = 0; i < count; i++, p += frameBytes) to[i] = ((int)*p - 128) / 128.0f; break;
        case Sample::s8: for (int64_t i = 0; i < count; i++, p += frameBytes) to[i] = (int8_t)*p / 128.0f; break;
        case Sample::s16: isBig ? integers<2, true>(p, frameBytes, to, count) : integers<2, false>(p, frameBytes, to, count); break;
        case Sample::s24: isBig ? integers<3, true>(p, frameBytes, to, count) : integers<3, false>(p, frameBytes, to, count); break;
        case Sample::s32: isBig ? integers<4, true>(p, frameBytes, to, count) : integers<4, false>(p, frameBytes, to, count); break;
        case Sample::f32: for (int64_t i = 0; i < count; i++, p += frameBytes) { uint32_t v = isBig ? b32(p) : l32(p); memcpy(to + i, &v, 4); } break;
        case Sample::f64: for (int64_t i = 0; i < count; i++, p += frameBytes) { uint64_t v = isBig ? b64(p) : l64(p); double d; memcpy(&d, &v, 8); to[i] = (float)d; } break;
        case Sample::ulaw: for (int64_t i = 0; i < count; i++, p += frameBytes) to[i] = ulaw(*p); break;
        case Sample::alaw: for (int64_t i = 0; i < count; i++, p += frameBytes) to[i] = alaw(*p); break;
        }
    }
    int64_t read(int64_t frame, float *const *channels, int64_t count) override {
        if (frame < 0 || frame >= info.frames) return 0;
        count = std::min(count, info.frames - frame);
        int64_t done = 0, most = std::max<int64_t>(1, (1 << 18) / frameBytes);
        block.resize((size_t)(std::min(most, count) * frameBytes));
        while (done < count) {
            int64_t wanted = std::min(most, count - done), got = disk.read(start + (frame + done) * frameBytes, block.data(), wanted * frameBytes);
            if (got < 0) return done ? done : -1;
            got /= frameBytes;
            for (int c = 0; c < info.channels; c++) if (channels[c]) convert(block.data() + c * sampleBytes, channels[c] + done, got);
            done += got;
            if (got < wanted) break;
        }
        return done;
    }

    /// The "fmt " of WAV and W64. False for what isn't PCM.
    bool format(const uint8_t *f, int length) {
        if (length < 16) return false;
        int tag = l16(f), bits = l16(f + 14), align = l16(f + 12);
        info.channels = l16(f + 2);
        info.rate = l32(f + 4);
        if (tag == 0xFFFE && length >= 40) {
            int valid = l16(f + 18);
            uint32_t mask = l32(f + 20);
            tag = l16(f + 24);
            if (mask) { info.layoutTag = 0x10000; info.layoutBitmap = mask; }
            if (valid > 0 && valid < bits) bits = valid;
        }
        if (info.channels < 1) return false;
        int bytes = align / info.channels;
        if (bytes < 1 || align % info.channels) bytes = (bits + 7) / 8;
        if (tag == 1) return set(bits, false, bytes);
        if (tag == 3) return set(bits, true, bytes);
        if (tag == 6 || tag == 7) { setLaw(tag == 7); return true; }
        return false;
    }

    bool wave() {
        uint8_t h[40];
        if (disk.read(0, h, 12) < 12 || memcmp(h + 8, "WAVE", 4) || (memcmp(h, "RIFF", 4) && memcmp(h, "RF64", 4) && memcmp(h, "BW64", 4))) return false;
        bool is64 = h[1] != 'I', hasFormat = false;
        uint64_t data64 = 0;
        for (int64_t at = 12; at + 8 <= disk.size;) {
            if (disk.read(at, h, 8) < 8) break;
            int64_t size = l32(h + 4);
            if (!memcmp(h, "ds64", 4)) {
                uint8_t d[24];
                if (disk.read(at + 8, d, 24) == 24) data64 = l64(d + 8);
            } else if (!memcmp(h, "fmt ", 4)) {
                uint8_t f[40] = {};
                int got = (int)disk.read(at + 8, f, std::min<int64_t>(40, size));
                if (!format(f, got)) return false;
                hasFormat = true;
            } else if (!memcmp(h, "data", 4)) {
                if (is64 && size == 0xFFFFFFFF && data64) size = (int64_t)data64;
                // Never finished by its recorder: to the end of the file.
                else if (size == 0xFFFFFFFF || (size == 0 && at + 8 < disk.size && at + 8 + 1024 < disk.size && !hasChunk(at + 8))) size = disk.size;
                if (hasFormat) { start = at + 8; return finish(size); }
                // Its format comes after it.
                start = at + 8;
                int64_t kept = size;
                for (int64_t next = at + 8 + size + (size & 1); next + 8 <= disk.size;) {
                    if (disk.read(next, h, 8) < 8) break;
                    int64_t s = l32(h + 4);
                    if (!memcmp(h, "fmt ", 4)) { uint8_t f[40] = {}; int got = (int)disk.read(next + 8, f, std::min<int64_t>(40, s)); return format(f, got) && finish(kept); }
                    next += 8 + s + (s & 1);
                }
                return false;
            }
            at += 8 + size + (size & 1);
        }
        return false;
    }
    /// Whether what is there looks like the start of a chunk.
    bool hasChunk(int64_t at) {
        uint8_t h[8];
        if (disk.read(at, h, 8) < 8) return false;
        for (int i = 0; i < 4; i++) if (h[i] < 32 || h[i] > 126) return false;
        return at + 8 + (int64_t)l32(h + 4) <= disk.size;
    }

    bool wave64() {
        static const uint8_t riff[4] = {'r', 'i', 'f', 'f'};
        uint8_t h[40];
        if (disk.read(0, h, 40) < 40 || memcmp(h, riff, 4) || memcmp(h + 24, "wave", 4)) return false;
        bool hasFormat = false;
        for (int64_t at = 40; at + 24 <= disk.size;) {
            if (disk.read(at, h, 24) < 24) break;
            int64_t size = (int64_t)l64(h + 16);
            if (size < 24) return false;
            if (!memcmp(h, "fmt ", 4)) { uint8_t f[40] = {}; if (!format(f, (int)disk.read(at + 24, f, std::min<int64_t>(40, size - 24)))) return false; hasFormat = true; }
            else if (!memcmp(h, "data", 4)) { start = at + 24; return hasFormat && finish(size - 24); }
            at += (size + 7) & ~7LL;
        }
        return false;
    }

    void layout(const uint8_t *p, int64_t length) {
        if (length < 12) return;
        info.layoutTag = b32(p);
        info.layoutBitmap = b32(p + 4);
        int64_t count = b32(p + 8);
        info.labelCount = (int)std::min<int64_t>({count, 64, (length - 12) / 20});
        for (int i = 0; i < info.labelCount; i++) info.labels[i] = b32(p + 12 + 20 * i);
    }

    bool aiff() {
        uint8_t h[32];
        if (disk.read(0, h, 12) < 12 || memcmp(h, "FORM", 4) || (memcmp(h + 8, "AIFF", 4) && memcmp(h + 8, "AIFC", 4))) return false;
        bool hasFormat = false;
        int64_t bytes = 0, frames = 0;
        isBig = true;
        for (int64_t at = 12; at + 8 <= disk.size;) {
            if (disk.read(at, h, 8) < 8) break;
            int64_t size = b32(h + 4);
            if (!memcmp(h, "COMM", 4)) {
                uint8_t c[24] = {};
                int64_t got = disk.read(at + 8, c, std::min<int64_t>(24, size));
                if (got < 18) return false;
                info.channels = b16(c);
                frames = b32(c + 2);
                int bits = b16(c + 6), exponent = (b16(c + 8) & 0x7FFF) - 16383 - 63;
                info.rate = ldexp((double)b64(c + 10), exponent);
                uint32_t kind = got >= 22 ? b32(c + 18) : code("NONE");
                if (kind == code("NONE") || kind == code("twos") || kind == code("in24") || kind == code("in32")) { if (!set(bits, false, (bits + 7) / 8)) return false; }
                else if (kind == code("sowt")) { isBig = false; if (!set(bits, false, (bits + 7) / 8)) return false; }
                else if (kind == code("fl32") || kind == code("FL32")) set(32, true, 4);
                else if (kind == code("fl64") || kind == code("FL64")) set(64, true, 8);
                else if (kind == code("ulaw") || kind == code("ULAW")) setLaw(true);
                else if (kind == code("alaw") || kind == code("ALAW")) setLaw(false);
                else return false;
                if (this->kind == Sample::u8) this->kind = Sample::s8;
                hasFormat = true;
            } else if (!memcmp(h, "CHAN", 4)) {
                std::vector<uint8_t> c((size_t)std::min<int64_t>(size, 12 + 20 * 64));
                layout(c.data(), disk.read(at + 8, c.data(), c.size()));
            } else if (!memcmp(h, "SSND", 4)) {
                uint8_t o[8];
                if (disk.read(at + 8, o, 8) < 8) return false;
                start = at + 16 + b32(o);
                bytes = size - 8 - b32(o);
            }
            at += 8 + size + (size & 1);
        }
        if (!hasFormat || !finish(bytes)) return false;
        if (frames > 0) info.frames = std::min(info.frames, frames);
        return true;
    }

    bool caf() {
        uint8_t h[32];
        if (disk.read(0, h, 8) < 8 || memcmp(h, "caff", 4)) return false;
        bool hasFormat = false;
        int64_t bytes = 0;
        for (int64_t at = 8; at + 12 <= disk.size;) {
            if (disk.read(at, h, 12) < 12) break;
            int64_t size = (int64_t)b64(h + 4);
            if (!memcmp(h, "desc", 4)) {
                uint8_t d[32];
                if (disk.read(at + 12, d, 32) < 32) return false;
                uint64_t rate = b64(d);
                memcpy(&info.rate, &rate, 8);
                uint32_t id = b32(d + 8), flags = b32(d + 12), packet = b32(d + 16);
                info.channels = b32(d + 24);
                int bits = b32(d + 28);
                if (info.channels < 1) return false;
                if (id == code("lpcm")) {
                    isBig = !(flags & 2);
                    if (!set(bits, flags & 1, packet / info.channels)) return false;
                    if (kind == Sample::u8) kind = Sample::s8;
                } else if (id == code("ulaw") || id == code("alaw")) setLaw(id == code("ulaw"));
                else return false;
                hasFormat = true;
            } else if (!memcmp(h, "chan", 4)) {
                std::vector<uint8_t> c((size_t)std::min<int64_t>(std::max<int64_t>(size, 0), 12 + 20 * 64));
                layout(c.data(), disk.read(at + 12, c.data(), c.size()));
            } else if (!memcmp(h, "data", 4)) {
                start = at + 16;
                bytes = size < 0 ? disk.size : size - 4;
                if (size < 0) break;
            }
            if (size < 0) return false;
            at += 12 + size;
        }
        return hasFormat && finish(bytes);
    }
};

// ---- FLAC and MP3

struct FLACFile : SDSoundFile {
    drflac *flac = nullptr;
    std::vector<float> block;
    int64_t place = 0;
    ~FLACFile() { drflac_close(flac); }
    bool open(const wchar_t *path) {
        flac = drflac_open_file_w(path, nullptr);
        if (!flac) return false;
        info.rate = flac->sampleRate;
        info.channels = flac->channels;
        info.frames = (int64_t)flac->totalPCMFrameCount;
        info.codec = code("flac");
        // Its order of channels is that of a WAV.
        static const uint32_t masks[] = {0, 0, 0, 0x7, 0x33, 0x37, 0x3F, 0x70F, 0x63F};
        if (info.channels > 2 && info.channels <= 8) { info.layoutTag = 0x10000; info.layoutBitmap = masks[info.channels]; }
        return true;
    }
    int64_t read(int64_t frame, float *const *channels, int64_t count) override {
        if (frame != place && !drflac_seek_to_pcm_frame(flac, frame)) return -1;
        place = frame;
        int64_t done = 0;
        block.resize((size_t)(4096 * info.channels));
        while (done < count) {
            int64_t got = (int64_t)drflac_read_pcm_frames_f32(flac, std::min<int64_t>(4096, count - done), block.data());
            if (got <= 0) break;
            for (int c = 0; c < info.channels; c++) if (channels[c]) for (int64_t i = 0; i < got; i++) channels[c][done + i] = block[i * info.channels + c];
            done += got;
        }
        place += done;
        return done;
    }
};

struct MP3File : SDSoundFile {
    drmp3 mp3 = {};
    bool isOpen = false, canSeek = false;
    std::vector<drmp3_seek_point> points;
    std::vector<float> block;
    int64_t place = 0;
    ~MP3File() { if (isOpen) drmp3_uninit(&mp3); }
    bool open(const wchar_t *path) {
        if (!drmp3_init_file_w(&mp3, path, nullptr)) return false;
        isOpen = true;
        info.rate = mp3.sampleRate;
        info.channels = mp3.channels;
        info.frames = (int64_t)drmp3_get_pcm_frame_count(&mp3);
        info.codec = code(".mp3");
        return info.frames > 0;
    }
    int64_t read(int64_t frame, float *const *channels, int64_t count) override {
        if (frame != place) {
            // Once, the first time it doesn't go straight on: from the start of the file otherwise.
            if (!canSeek) {
                canSeek = true;
                drmp3_uint32 wanted = (drmp3_uint32)std::clamp<int64_t>(info.frames / (int64_t)info.rate, 1, 4096);
                points.resize(wanted);
                if (drmp3_calculate_seek_points(&mp3, &wanted, points.data())) drmp3_bind_seek_table(&mp3, wanted, points.data());
            }
            if (!drmp3_seek_to_pcm_frame(&mp3, frame)) return -1;
            place = frame;
        }
        int64_t done = 0;
        block.resize((size_t)(4096 * info.channels));
        while (done < count) {
            int64_t got = (int64_t)drmp3_read_pcm_frames_f32(&mp3, std::min<int64_t>(4096, count - done), block.data());
            if (got <= 0) break;
            for (int c = 0; c < info.channels; c++) if (channels[c]) for (int64_t i = 0; i < got; i++) channels[c][done + i] = block[i * info.channels + c];
            done += got;
        }
        place += done;
        return done;
    }
};

// ---- Media Foundation

/// COM on this thread, as whoever was there first set it.
void joinCOM() {
    useCOM();
}

/// What of an MPEG-4 file is to be heard, in frames of what is decoded: an encoder puts some silence before the sound, which Windows leaves there.
struct Edit {
    int64_t skipped = 0, frames = -1;
    bool find(const wchar_t *path, double rate) {
        Disk disk;
        uint8_t h[16];
        if (!disk.open(path) || disk.read(4, h, 4) < 4 || memcmp(h, "ftyp", 4)) return false;
        std::vector<uint8_t> moov;
        for (int64_t at = 0; at + 8 <= disk.size;) {
            if (disk.read(at, h, 16) < 8) return false;
            int64_t size = b32(h), head = 8;
            if (size == 1) { size = (int64_t)b64(h + 8); head = 16; }
            if (size == 0) size = disk.size - at;
            if (size < head) return false;
            if (!memcmp(h + 4, "moov", 4)) {
                if (size > 1 << 28) return false;
                moov.resize((size_t)(size - head));
                if (disk.read(at + head, moov.data(), size - head) < size - head) return false;
                break;
            }
            at += size;
        }
        double movie = 0;
        bool isFound = false;
        boxes(moov.data(), moov.data() + moov.size(), [&](const char *kind, const uint8_t *p, const uint8_t *end) {
            if (!memcmp(kind, "mvhd", 4) && end - p >= 24) movie = p[0] == 1 ? b32(p + 20) : b32(p + 12);
            if (memcmp(kind, "trak", 4) || isFound) return;
            double media = 0;
            bool isSound = false;
            const uint8_t *list = nullptr, *listEnd = nullptr;
            boxes(p, end, [&](const char *kind, const uint8_t *p, const uint8_t *end) {
                if (!memcmp(kind, "edts", 4)) boxes(p, end, [&](const char *kind, const uint8_t *p, const uint8_t *end) { if (!memcmp(kind, "elst", 4)) { list = p; listEnd = end; } });
                if (!memcmp(kind, "mdia", 4)) boxes(p, end, [&](const char *kind, const uint8_t *p, const uint8_t *end) {
                    if (!memcmp(kind, "mdhd", 4) && end - p >= 24) media = p[0] == 1 ? b32(p + 20) : b32(p + 12);
                    if (!memcmp(kind, "hdlr", 4) && end - p >= 12) isSound = !memcmp(p + 8, "soun", 4);
                });
            });
            if (!isSound || !list || listEnd - list < 8 || media <= 0 || movie <= 0) return;
            bool isLong = list[0] == 1;
            int64_t count = b32(list + 4), each = isLong ? 20 : 12;
            for (int64_t i = 0; i < count && list + 8 + each * (i + 1) <= listEnd; i++) {
                const uint8_t *e = list + 8 + each * i;
                int64_t length = isLong ? (int64_t)b64(e) : b32(e), start = isLong ? (int64_t)b64(e + 8) : (int32_t)b32(e + 4);
                if (start < 0) continue;
                skipped = (int64_t)llround(start * rate / media);
                if (length > 0) frames = (int64_t)llround(length * rate / movie);
                isFound = true;
                break;
            }
        });
        if (isFound && skipped > 0) return true;
        // Or in the words of iTunes: " 00000000 00000840 000001CA 00000000003F31F6".
        static const char name[] = "iTunSMPB";
        auto at = std::search(moov.begin(), moov.end(), name, name + 8);
        if (at == moov.end() || moov.end() - at < 80) return isFound;
        std::string text(at + 8, at + 80);
        size_t data = text.find("data");
        unsigned zero = 0, before = 0, after = 0;
        unsigned long long length = 0;
        if (data == std::string::npos || data + 12 >= text.size() || sscanf_s(text.c_str() + data + 12, " %x %x %x %llx", &zero, &before, &after, &length) != 4 || !length) return isFound;
        skipped = before;
        frames = (int64_t)length;
        return true;
    }
    template <class Each> static void boxes(const uint8_t *p, const uint8_t *end, Each each) {
        while (end - p >= 8) {
            int64_t size = b32(p), head = 8;
            if (size == 1 && end - p >= 16) { size = (int64_t)b64(p + 8); head = 16; }
            if (size == 0) size = end - p;
            if (size < head || size > end - p) return;
            each((const char *)p + 4, p + head, p + size);
            p += size;
        }
    }
};

/// How many frames an AAC file without a container has: Windows only guesses. 0 for anything else.
int64_t framesOfADTS(const wchar_t *path) {
    Disk disk;
    uint8_t h[10];
    if (!disk.open(path) || disk.read(0, h, 10) < 10) return 0;
    int64_t at = 0, blocks = 0;
    if (!memcmp(h, "ID3", 3)) at = 10 + ((h[6] & 127) << 21 | (h[7] & 127) << 14 | (h[8] & 127) << 7 | (h[9] & 127));
    std::vector<uint8_t> block(1 << 20);
    int64_t from = at, held = 0;
    while (true) {
        if (at + 7 > from + held) { from = at; held = disk.read(from, block.data(), block.size()); if (held < 7) break; }
        const uint8_t *p = block.data() + (at - from);
        if (p[0] != 0xFF || (p[1] & 0xF6) != 0xF0) break;
        int length = (p[3] & 3) << 11 | p[4] << 3 | p[5] >> 5;
        if (length < 7) break;
        blocks += 1 + (p[6] & 3);
        at += length;
    }
    return blocks * 1024;
}

struct WindowsFile : SDSoundFile {
    ComPtr<IMFSourceReader> reader;
    std::vector<float> kept;
    /// The frame `kept` starts at, and the next one Windows gives.
    int64_t keptAt = 0, next = 0;
    bool ended = false;
    /// Before what is heard, in what is decoded.
    int64_t skipped = 0, decoded = 0;
    /// Its times can't be relied on: always read from its start.
    bool isLoose = false;
    static constexpr DWORD stream = (DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM;

    bool open(const wchar_t *path) {
        static std::once_flag once;
        joinCOM();
        std::call_once(once, [] { MFStartup(MF_VERSION, MFSTARTUP_LITE); });
        if (FAILED(MFCreateSourceReaderFromURL(path, nullptr, &reader))) return false;
        reader->SetStreamSelection((DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
        reader->SetStreamSelection(stream, TRUE);
        ComPtr<IMFMediaType> native, wanted, given;
        if (FAILED(reader->GetNativeMediaType(stream, 0, &native))) return false;
        GUID kind = {};
        native->GetGUID(MF_MT_SUBTYPE, &kind);
        MFCreateMediaType(&wanted);
        wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        wanted->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_Float);
        if (FAILED(reader->SetCurrentMediaType(stream, nullptr, wanted.Get())) || FAILED(reader->GetCurrentMediaType(stream, &given))) return false;
        UINT32 rate = 0, channels = 0, mask = 0;
        given->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, &rate);
        given->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS, &channels);
        given->GetUINT32(MF_MT_AUDIO_CHANNEL_MASK, &mask);
        if (!rate || !channels) return false;
        info.rate = rate;
        info.channels = channels;
        if (channels > 2 && mask) { info.layoutTag = 0x10000; info.layoutBitmap = mask; }
        info.codec = kind == MFAudioFormat_AAC || kind == MFAudioFormat_ADTS ? code("aac ") : kind == MFAudioFormat_ALAC || kind.Data1 == 0x616C6163 ? code("alac") : kind == MFAudioFormat_Opus ? code("opus")
            : kind == MFAudioFormat_MP3 ? code(".mp3") : kind == MFAudioFormat_FLAC ? code("flac") : (kind.Data1 == 2 || kind.Data1 == 0x11) ? code("adpc") : _byteswap_ulong(kind.Data1);
        PROPVARIANT length;
        PropVariantInit(&length);
        if (FAILED(reader->GetPresentationAttribute((DWORD)MF_SOURCE_READER_MEDIASOURCE, MF_PD_DURATION, &length))) return false;
        info.frames = (int64_t)llround((double)length.uhVal.QuadPart * rate / 1e7);
        PropVariantClear(&length);
        decoded = info.frames;
        Edit edit;
        if (int64_t counted = framesOfADTS(path)) {
            isLoose = true;
            // Of a rate twice as high (HE-AAC), each block gives twice as many.
            double shares = (double)info.frames / (double)counted;
            decoded = info.frames = counted * (shares > 1.6 ? 2 : 1);
        } else if (edit.find(path, rate) && edit.skipped < decoded) {
            skipped = edit.skipped;
            info.frames = edit.frames > 0 ? std::min(edit.frames, decoded - skipped) : decoded - skipped;
        }
        return info.frames > 0;
    }
    /// The next block Windows decodes, in place of `kept`.
    bool decode() {
        while (!ended) {
            DWORD flags = 0;
            LONGLONG time = 0;
            ComPtr<IMFSample> sample;
            if (FAILED(reader->ReadSample(stream, 0, nullptr, &flags, &time, &sample))) return false;
            if (flags & MF_SOURCE_READERF_ENDOFSTREAM) ended = true;
            if (!sample) continue;
            ComPtr<IMFMediaBuffer> buffer;
            BYTE *data = nullptr;
            DWORD bytes = 0;
            if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || FAILED(buffer->Lock(&data, nullptr, &bytes))) return false;
            kept.assign((float *)data, (float *)data + bytes / 4);
            buffer->Unlock();
            int64_t at = (int64_t)llround((double)time * info.rate / 1e7);
            // Its times are rounded: blocks that follow each other do so to the frame.
            keptAt = next >= 0 && (isLoose || llabs(at - next) < 64) ? next : at;
            next = keptAt + (int64_t)kept.size() / info.channels;
            return true;
        }
        kept.clear();
        return false;
    }
    int64_t read(int64_t frame, float *const *channels, int64_t count) override {
        joinCOM();
        if (frame < 0 || frame >= info.frames) return 0;
        count = std::min(count, info.frames - frame);
        frame += skipped;
        int64_t keptEnd = keptAt + (int64_t)kept.size() / info.channels;
        if (frame < keptAt || (!isLoose && frame > keptEnd + (int64_t)info.rate)) {
            PROPVARIANT to;
            // A little before: the first blocks of AAC lean on those before them.
            InitPropVariantFromInt64(isLoose ? 0 : (LONGLONG)(std::max<int64_t>(0, frame - 4096) * 1e7 / info.rate), &to);
            if (FAILED(reader->SetCurrentPosition(GUID_NULL, to))) return -1;
            kept.clear();
            keptAt = 0;
            next = isLoose || frame <= 4096 ? 0 : -1;
            ended = false;
            keptEnd = -1;
        }
        int64_t done = 0;
        while (done < count) {
            int64_t held = (int64_t)kept.size() / info.channels, at = frame + done;
            if (held && at < keptAt) {
                // A hole in the file: silence.
                int64_t n = std::min(count - done, keptAt - at);
                for (int c = 0; c < info.channels; c++) if (channels[c]) memset(channels[c] + done, 0, (size_t)n * 4);
                done += n;
            } else if (at < keptAt + held) {
                int64_t from = at - keptAt, n = std::min(count - done, held - from);
                for (int c = 0; c < info.channels; c++) if (channels[c]) for (int64_t i = 0; i < n; i++) channels[c][done + i] = kept[(from + i) * info.channels + c];
                done += n;
            } else if (!decode()) {
                // The length Windows gives can be a little over what there is.
                if (ended && count - done < 8192) { for (int c = 0; c < info.channels; c++) if (channels[c]) memset(channels[c] + done, 0, (size_t)(count - done) * 4); done = count; }
                break;
            }
        }
        return done;
    }
};

template <class File> SDSoundFile *opened(const wchar_t *path) {
    auto file = new File();
    if (file->open(path)) return file;
    delete file;
    return nullptr;
}

} // namespace

SDSoundFile *sd_sound_open(const uint16_t *name) {
    auto path = (const wchar_t *)name;
    auto pcm = new PCMFile();
    if (pcm->disk.open(path)) {
        uint8_t h[4] = {};
        pcm->disk.read(0, h, 4);
        if (pcm->wave() || pcm->wave64() || pcm->aiff() || pcm->caf()) return pcm;
        delete pcm;
        if (!memcmp(h, "fLaC", 4)) if (auto file = opened<FLACFile>(path)) return file;
        const wchar_t *kind = wcsrchr(path, L'.');
        if (!memcmp(h, "ID3", 3) || (kind && !_wcsicmp(kind, L".mp3"))) {
            if (kind && !_wcsicmp(kind, L".flac")) if (auto file = opened<FLACFile>(path)) return file;
            if (!kind || _wcsicmp(kind, L".aac")) if (auto file = opened<MP3File>(path)) return file;
        }
        return opened<WindowsFile>(path);
    }
    delete pcm;
    return nullptr;
}
void sd_sound_close(SDSoundFile *file) { delete file; }
SDSoundInfo sd_sound_info(SDSoundFile *file) { return file->info; }
int64_t sd_sound_read(SDSoundFile *file, int64_t frame, float *const *channels, int64_t count) { return count <= 0 ? 0 : file->read(frame, channels, count); }

// ---- Tags

static ComPtr<IPropertyStore> propertiesOf(const uint16_t *path) {
    joinCOM();
    ComPtr<IPropertyStore> store;
    SHGetPropertyStoreFromParsingName((LPCWSTR)path, nullptr, GPS_DEFAULT, IID_PPV_ARGS(&store));
    return store;
}

uint16_t *sd_sound_tags(const uint16_t *path) {
    auto store = propertiesOf(path);
    std::wstring text;
    if (store) {
        const std::pair<const wchar_t *, PROPERTYKEY> keys[] = {
            {L"title", PKEY_Title}, {L"comments", PKEY_Comment}, {L"album", PKEY_Music_AlbumTitle}, {L"artist", PKEY_Music_Artist}, {L"genre", PKEY_Music_Genre}, {L"year", PKEY_Media_Year},
            {L"track number", PKEY_Music_TrackNumber}, {L"composer", PKEY_Music_Composer}, {L"copyright", PKEY_Copyright}, {L"encoding application", PKEY_Media_EncodedBy},
            {L"tempo", PKEY_Music_BeatsPerMinute}, {L"key signature", PKEY_Music_InitialKey}, {L"lyricist", PKEY_Media_Writer},
        };
        for (auto &[name, key] : keys) {
            PROPVARIANT value;
            PropVariantInit(&value);
            PWSTR said = nullptr;
            if (SUCCEEDED(store->GetValue(key, &value)) && value.vt != VT_EMPTY && SUCCEEDED(PropVariantToStringAlloc(value, &said)) && said && *said) {
                std::wstring line = said;
                for (auto &c : line) if (c == L'\n' || c == L'\r' || c == L'\t') c = L' ';
                text += std::wstring(name) + L"\t" + line + L"\n";
            }
            CoTaskMemFree(said);
            PropVariantClear(&value);
        }
    }
    auto copy = (uint16_t *)malloc((text.size() + 1) * 2);
    memcpy(copy, text.c_str(), (text.size() + 1) * 2);
    return copy;
}

void *sd_sound_artwork(const uint16_t *path, int64_t *length) {
    *length = 0;
    auto store = propertiesOf(path);
    if (!store) return nullptr;
    PROPVARIANT value;
    PropVariantInit(&value);
    void *bytes = nullptr;
    if (SUCCEEDED(store->GetValue(PKEY_ThumbnailStream, &value)) && value.vt == VT_STREAM && value.pStream) {
        STATSTG what = {};
        if (SUCCEEDED(value.pStream->Stat(&what, STATFLAG_NONAME)) && what.cbSize.QuadPart > 0 && what.cbSize.QuadPart < 1 << 26) {
            ULONG got = 0;
            bytes = malloc((size_t)what.cbSize.QuadPart);
            value.pStream->Read(bytes, (ULONG)what.cbSize.QuadPart, &got);
            *length = got;
        }
    }
    PropVariantClear(&value);
    return bytes;
}
