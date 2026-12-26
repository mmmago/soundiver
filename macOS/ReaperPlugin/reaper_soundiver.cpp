// Soundiver's extension for REAPER: listens on 127.0.0.1:31418 and places spotted sounds
// onto the selected tracks at the edit cursor. The same on macOS and Windows. Installed by Soundiver into
// REAPER's UserPlugins folder (~/Library/Application Support/REAPER, or %APPDATA%\REAPER).
// Each request is one line of JSON, and so is each answer.
#ifdef _WIN32
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <cerrno>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "Json.h"

namespace {

constexpr int kVersion = 1;
constexpr uint16_t kPort = 31418;
constexpr int kReaperPluginVersion = 0x20E;

struct ReaProject;
struct MediaTrack;
struct MediaItem;
struct MediaItem_Take;
struct PCM_source;

struct ReaperPluginInfo {
    int caller_version;
    void *hwnd_main;
    int (*Register)(const char *name, void *infostruct);
    void *(*GetFunc)(const char *name);
};

// REAPER API function pointers loaded dynamically in ReaperPluginEntry.
int (*CountSelectedTracks)(ReaProject *proj) = nullptr;
MediaTrack *(*GetSelectedTrack)(ReaProject *proj, int seltrackidx) = nullptr;
int (*CountTracks)(ReaProject *proj) = nullptr;
MediaTrack *(*GetTrack)(ReaProject *proj, int trackidx) = nullptr;
bool (*GetTrackName)(MediaTrack *track, char *bufOut, int bufOut_sz) = nullptr;
double (*GetMediaTrackInfo_Value)(MediaTrack *tr, const char *parmname) = nullptr;
double (*GetCursorPosition)() = nullptr;
double (*GetSetProjectInfo)(ReaProject *project, const char *desc, double value, bool is_set) = nullptr;
PCM_source *(*PCM_Source_CreateFromFile)(const char *filename) = nullptr;
void (*PCM_Source_Destroy)(PCM_source *src) = nullptr;
double (*GetMediaSourceLength)(PCM_source *source, bool *lengthIsQNOut) = nullptr;
double (*TimeMap2_QNToTime)(ReaProject *proj, double qn) = nullptr;
MediaItem *(*AddMediaItemToTrack)(MediaTrack *tr) = nullptr;
MediaItem_Take *(*AddTakeToMediaItem)(MediaItem *item) = nullptr;
bool (*SetMediaItemTake_Source)(MediaItem_Take *take, PCM_source *source) = nullptr;
bool (*SetMediaItemInfo_Value)(MediaItem *item, const char *parmname, double newvalue) = nullptr;
bool (*GetSetMediaItemTakeInfo_String)(MediaItem_Take *take, const char *parmname, char *stringNeedBig, bool setNewValue) = nullptr;
void (*SetMediaItemSelected)(MediaItem *item, bool selected) = nullptr;
void (*UpdateItemInProject)(MediaItem *item) = nullptr;
void (*UpdateArrange)() = nullptr;
void (*Main_OnCommand)(int command, int flag) = nullptr;
void (*Undo_BeginBlock)() = nullptr;
void (*Undo_EndBlock)(const char *descchange, int extraflags) = nullptr;
int (*plugin_register)(const char *name, void *infostruct) = nullptr;

template <typename Fn>
bool loadFunc(ReaperPluginInfo *rec, const char *name, Fn &out) {
    out = reinterpret_cast<Fn>(rec->GetFunc(name));
    return out != nullptr;
}

#ifdef _WIN32
using Socket = SOCKET;
constexpr Socket kNoSocket = INVALID_SOCKET;
void closeSocket(Socket fd) { closesocket(fd); }
bool wouldBlock() { int error = WSAGetLastError(); return error == WSAEWOULDBLOCK || error == WSAEINTR; }
void setNonBlocking(Socket fd, bool nonBlocking) {
    u_long on = nonBlocking;
    ioctlsocket(fd, FIONBIO, &on);
}
void setSendLimit(Socket fd, int seconds) {
    DWORD limit = seconds * 1000;
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char *>(&limit), sizeof(limit));
}
/// The port is ours alone: on Windows, reusing it would let two of them have it at once.
void setServerOptions(Socket fd) {
    BOOL yes = TRUE;
    setsockopt(fd, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, reinterpret_cast<const char *>(&yes), sizeof(yes));
}
void setClientOptions(Socket) {}
#else
using Socket = int;
constexpr Socket kNoSocket = -1;
void closeSocket(Socket fd) { close(fd); }
bool wouldBlock() { return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR; }
void setNonBlocking(Socket fd, bool nonBlocking) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) return;
    if (nonBlocking) flags |= O_NONBLOCK;
    else flags &= ~O_NONBLOCK;
    fcntl(fd, F_SETFL, flags);
}
void setSendLimit(Socket fd, int seconds) {
    timeval limit{};
    limit.tv_sec = seconds;
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
}
void setServerOptions(Socket fd) {
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
}
void setClientOptions(Socket fd) {
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
}
#endif

struct Client {
    Socket fd = kNoSocket;
    std::string buffer;
};

Socket gServerFD = kNoSocket;
int gRetryTicks = 0;
std::vector<Client> gClients;

void startListening() {
    Socket fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd == kNoSocket) return;
    setServerOptions(fd);

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kPort);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    if (bind(fd, reinterpret_cast<sockaddr *>(&addr), sizeof(addr)) != 0 || listen(fd, 4) != 0) {
        closeSocket(fd);
        return;
    }

    setNonBlocking(fd, true);
    gServerFD = fd;
}

void stopListening() {
    for (auto &client : gClients) {
        closeSocket(client.fd);
    }
    gClients.clear();
    if (gServerFD != kNoSocket) {
        closeSocket(gServerFD);
        gServerFD = kNoSocket;
    }
}

std::string trackNameOf(MediaTrack *track) {
    char buf[1024] = {};
    return GetTrackName(track, buf, sizeof(buf)) ? buf : "";
}

Json handleState() {
    Json tracks = Json::array();
    int selectedCount = CountSelectedTracks(nullptr);
    for (int i = 0; i < selectedCount; ++i) {
        MediaTrack *track = GetSelectedTrack(nullptr, i);
        if (!track) continue;
        // IP_TRACKNUMBER is 1-based for normal tracks, -1 for the master track.
        int trackNumber = static_cast<int>(std::llround(GetMediaTrackInfo_Value(track, "IP_TRACKNUMBER")));
        if (trackNumber < 1) continue;
        int channels = std::max(1, static_cast<int>(std::llround(GetMediaTrackInfo_Value(track, "I_NCHAN"))));
        Json entry = Json::object();
        entry.set("index", trackNumber - 1);
        entry.set("name", trackNameOf(track));
        entry.set("channels", channels);
        tracks.add(entry);
    }

    double sampleRate = 0.0;
    if (GetSetProjectInfo(nullptr, "PROJECT_SRATE_USE", 0.0, false) > 0.5) {
        sampleRate = GetSetProjectInfo(nullptr, "PROJECT_SRATE", 0.0, false);
    }

    Json state = Json::object();
    state.set("tracks", tracks);
    state.set("cursor", GetCursorPosition());
    state.set("sampleRate", sampleRate);
    return state;
}

std::string lastComponentOf(const std::string &path) {
    size_t slash = path.find_last_of("/\\");
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

/// Empty `error` when it's done.
Json handlePlace(const Json &request, std::string &error) {
    const Json *positionNumber = request.number("position");
    const Json *parts = request.find("parts", Json::Array);
    if (!positionNumber || !parts || parts->items.empty()) {
        error = "missing position or parts";
        return {};
    }
    double position = positionNumber->value;
    const Json *clear = request.number("clearSelection");
    bool clearSelection = clear && clear->value != 0;

    int totalTracks = CountTracks(nullptr);
    struct ResolvedPart {
        MediaTrack *track;
        std::string path;
        std::string name;
    };
    std::vector<ResolvedPart> resolved;
    resolved.reserve(parts->items.size());

    for (const Json &entry : parts->items) {
        if (entry.kind != Json::Object) {
            error = "invalid part entry";
            return {};
        }
        const Json *trackIndex = entry.number("track");
        const Json *trackName = entry.find("trackName", Json::String);
        const Json *path = entry.find("path", Json::String);
        const Json *name = entry.find("name", Json::String);
        if (!trackIndex || !path || !name) {
            error = "incomplete part entry";
            return {};
        }
        int index = static_cast<int>(trackIndex->value);
        MediaTrack *track = index >= 0 && index < totalTracks ? GetTrack(nullptr, index) : nullptr;
        if (!track || (trackName && trackNameOf(track) != trackName->text)) {
            error = "the tracks changed in REAPER";
            return {};
        }
        resolved.push_back({track, path->text, name->text});
    }

    Undo_BeginBlock();
    if (clearSelection) {
        // 40289: Item: Unselect (clear selection of) all items
        Main_OnCommand(40289, 0);
    }

    double maxLength = 0.0;
    for (const auto &part : resolved) {
        PCM_source *source = PCM_Source_CreateFromFile(part.path.c_str());
        if (!source) {
            Undo_EndBlock("Spot from Soundiver", -1);
            error = "couldn't open " + lastComponentOf(part.path);
            return {};
        }
        bool isQN = false;
        double length = GetMediaSourceLength(source, &isQN);
        if (isQN) length = TimeMap2_QNToTime(nullptr, length);

        MediaItem *item = AddMediaItemToTrack(part.track);
        MediaItem_Take *take = item ? AddTakeToMediaItem(item) : nullptr;
        if (!item || !take || !SetMediaItemTake_Source(take, source)) {
            if (PCM_Source_Destroy) PCM_Source_Destroy(source);
            Undo_EndBlock("Spot from Soundiver", -1);
            error = "couldn't add media item in REAPER";
            return {};
        }

        SetMediaItemInfo_Value(item, "D_POSITION", position);
        SetMediaItemInfo_Value(item, "D_LENGTH", length);
        char nameBuf[1024] = {};
        snprintf(nameBuf, sizeof(nameBuf), "%s", part.name.c_str());
        GetSetMediaItemTakeInfo_String(take, "P_NAME", nameBuf, true);
        SetMediaItemSelected(item, true);
        UpdateItemInProject(item);
        maxLength = std::max(maxLength, length);
    }

    // 40047: Peaks: Build any missing peaks
    Main_OnCommand(40047, 0);
    UpdateArrange();
    Undo_EndBlock("Spot from Soundiver", -1);

    Json placed = Json::object();
    placed.set("start", position);
    placed.set("end", position + maxLength);
    return placed;
}

std::string answerLine(const std::string &line) {
    Json response = Json::object(), request, result;
    std::string error;
    if (!Json::parse(line, request) || request.kind != Json::Object) {
        error = "invalid JSON";
    } else {
        const Json *named = request.find("command", Json::String);
        std::string command = named ? named->text : "";
        if (command == "hello") {
            result = Json::object();
            result.set("version", kVersion);
        } else if (command == "state") {
            result = handleState();
        } else if (command == "place") {
            result = handlePlace(request, error);
        } else {
            error = "unknown command " + command;
        }
    }
    response.set("ok", Json(error.empty()));
    if (error.empty()) response.set("result", result); else response.set("error", error);
    return response.written() + "\n";
}

void sendAll(Socket fd, const std::string &data) {
    setNonBlocking(fd, false);
    setSendLimit(fd, 5);

    const char *bytes = data.data();
    size_t remaining = data.size();
    while (remaining > 0) {
        auto written = send(fd, bytes, static_cast<int>(remaining), 0);
        if (written <= 0) break;
        bytes += written;
        remaining -= static_cast<size_t>(written);
    }
    setNonBlocking(fd, true);
}

void pollServer() {
    if (gServerFD == kNoSocket) {
        // Retry every ~2 seconds if the port is still held by a previous instance.
        if (++gRetryTicks % 60 == 0) startListening();
        return;
    }

    while (true) {
        Socket clientFD = accept(gServerFD, nullptr, nullptr);
        if (clientFD == kNoSocket) break;
        setClientOptions(clientFD);
        setNonBlocking(clientFD, true);
        gClients.push_back({clientFD, {}});
    }

    char chunk[65536];
    for (size_t i = 0; i < gClients.size();) {
        Socket fd = gClients[i].fd;
        auto count = recv(fd, chunk, sizeof(chunk), 0);
        if (count < 0 && wouldBlock()) {
            ++i;
            continue;
        }
        if (count <= 0) {
            closeSocket(fd);
            gClients.erase(gClients.begin() + static_cast<ptrdiff_t>(i));
            continue;
        }

        gClients[i].buffer.append(chunk, static_cast<size_t>(count));
        size_t newlinePos = std::string::npos;
        while ((newlinePos = gClients[i].buffer.find('\n')) != std::string::npos) {
            std::string line = gClients[i].buffer.substr(0, newlinePos);
            gClients[i].buffer.erase(0, newlinePos + 1);
            sendAll(fd, answerLine(line));
        }
        ++i;
    }
}

void timerCallback() { pollServer(); }

} // namespace

#ifdef _WIN32
extern "C" __declspec(dllexport)
#else
extern "C" __attribute__((visibility("default")))
#endif
int ReaperPluginEntry(void * /*hInstance*/, ReaperPluginInfo *rec) {
    if (!rec) {
        if (plugin_register) plugin_register("-timer", reinterpret_cast<void *>(timerCallback));
        stopListening();
        return 0;
    }

    if (rec->caller_version != kReaperPluginVersion || !rec->GetFunc || !rec->Register) {
        return 0;
    }

    bool ok = true;
    ok &= loadFunc(rec, "CountSelectedTracks", CountSelectedTracks);
    ok &= loadFunc(rec, "GetSelectedTrack", GetSelectedTrack);
    ok &= loadFunc(rec, "CountTracks", CountTracks);
    ok &= loadFunc(rec, "GetTrack", GetTrack);
    ok &= loadFunc(rec, "GetTrackName", GetTrackName);
    ok &= loadFunc(rec, "GetMediaTrackInfo_Value", GetMediaTrackInfo_Value);
    ok &= loadFunc(rec, "GetCursorPosition", GetCursorPosition);
    ok &= loadFunc(rec, "GetSetProjectInfo", GetSetProjectInfo);
    ok &= loadFunc(rec, "PCM_Source_CreateFromFile", PCM_Source_CreateFromFile);
    loadFunc(rec, "PCM_Source_Destroy", PCM_Source_Destroy); // optional
    ok &= loadFunc(rec, "GetMediaSourceLength", GetMediaSourceLength);
    ok &= loadFunc(rec, "TimeMap2_QNToTime", TimeMap2_QNToTime);
    ok &= loadFunc(rec, "AddMediaItemToTrack", AddMediaItemToTrack);
    ok &= loadFunc(rec, "AddTakeToMediaItem", AddTakeToMediaItem);
    ok &= loadFunc(rec, "SetMediaItemTake_Source", SetMediaItemTake_Source);
    ok &= loadFunc(rec, "SetMediaItemInfo_Value", SetMediaItemInfo_Value);
    ok &= loadFunc(rec, "GetSetMediaItemTakeInfo_String", GetSetMediaItemTakeInfo_String);
    ok &= loadFunc(rec, "SetMediaItemSelected", SetMediaItemSelected);
    ok &= loadFunc(rec, "UpdateItemInProject", UpdateItemInProject);
    ok &= loadFunc(rec, "UpdateArrange", UpdateArrange);
    ok &= loadFunc(rec, "Main_OnCommand", Main_OnCommand);
    ok &= loadFunc(rec, "Undo_BeginBlock", Undo_BeginBlock);
    ok &= loadFunc(rec, "Undo_EndBlock", Undo_EndBlock);
    plugin_register = rec->Register;
    if (!ok) return 0;

#ifdef _WIN32
    WSADATA data;
    WSAStartup(MAKEWORD(2, 2), &data);
#endif
    startListening();
    plugin_register("timer", reinterpret_cast<void *>(timerCallback));
    return 1;
}
