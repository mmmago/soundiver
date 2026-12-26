#include <winsock2.h>
#include <ws2tcpip.h>
#include <mstcpip.h>
#include "Internal.h"
#include <mmeapi.h>
#include <bcrypt.h>
#include <algorithm>
#include <string>

// MARK: Folders

bool sd_walk(const uint16_t *root, void *user, SDFolderVisit folder, SDFileVisit file, bool *complete) {
    std::wstring base = L"\\\\?\\";
    std::wstring start = (const wchar_t *)root;
    for (auto &c : start) if (c == L'/') c = L'\\';
    while (!start.empty() && start.back() == L'\\') start.pop_back();
    // A share: \\?\UNC\server\folder.
    if (start.rfind(L"\\\\", 0) == 0) base += L"UNC\\" + start.substr(2); else base += start;
    *complete = true;
    // What is left to read, from the root, the last one first.
    std::vector<std::wstring> left = { L"" };
    bool isRoot = true;
    while (!left.empty()) {
        std::wstring at = left.back();
        left.pop_back();
        std::wstring path = base;
        if (!at.empty()) { path += L"\\" + at; for (auto &c : path) if (c == L'/') c = L'\\'; }
        WIN32_FIND_DATAW found;
        HANDLE search = FindFirstFileExW((path + L"\\*").c_str(), FindExInfoBasic, &found, FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
        if (search == INVALID_HANDLE_VALUE) {
            // An empty disk has nothing at all, not even ".".
            if (GetLastError() != ERROR_FILE_NOT_FOUND) { if (isRoot) return false; *complete = false; }
            isRoot = false;
            continue;
        }
        isRoot = false;
        std::vector<std::wstring> folders;
        do {
            std::wstring name = found.cFileName;
            if (name == L"." || name == L"..") continue;
            std::wstring inside = at.empty() ? name : at + L"/" + name;
            DWORD attributes = found.dwFileAttributes;
            if (attributes & FILE_ATTRIBUTE_DIRECTORY) {
                // Not the links to elsewhere, nor Windows' own folders (the trash of each disk).
                if ((attributes & FILE_ATTRIBUTE_REPARSE_POINT && IsReparseTagNameSurrogate(found.dwReserved0)) || (attributes & FILE_ATTRIBUTE_HIDDEN && attributes & FILE_ATTRIBUTE_SYSTEM)) continue;
                if (folder(user, (const uint16_t *)inside.c_str(), (const uint16_t *)name.c_str())) folders.push_back(inside);
            } else {
                // Only in the cloud: reading it would download it.
                if (attributes & (FILE_ATTRIBUTE_OFFLINE | FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS | FILE_ATTRIBUTE_RECALL_ON_OPEN)) continue;
                if (attributes & FILE_ATTRIBUTE_REPARSE_POINT && IsReparseTagNameSurrogate(found.dwReserved0)) continue;
                int64_t size = (int64_t)found.nFileSizeHigh << 32 | found.nFileSizeLow;
                int64_t time = (int64_t)found.ftLastWriteTime.dwHighDateTime << 32 | found.ftLastWriteTime.dwLowDateTime;
                file(user, (const uint16_t *)inside.c_str(), (const uint16_t *)name.c_str(), size, (time - 116444736000000000LL) / 1e7);
            }
        } while (FindNextFileW(search, &found));
        if (GetLastError() != ERROR_NO_MORE_FILES) *complete = false;
        FindClose(search);
        for (size_t i = folders.size(); i > 0; i--) left.push_back(folders[i - 1]);
    }
    return true;
}

// MARK: Nameless files

void *sd_nameless_file(void) {
    wchar_t folder[MAX_PATH + 1], path[MAX_PATH + 1];
    if (!GetTempPathW(MAX_PATH, folder) || !GetTempFileNameW(folder, L"snd", 0, path)) return nullptr;
    HANDLE file = CreateFileW(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_DELETE, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, nullptr);
    return file == INVALID_HANDLE_VALUE ? nullptr : file;
}
void sd_nameless_file_close(void *file) { CloseHandle(file); }
static OVERLAPPED placeOf(int64_t offset) {
    OVERLAPPED place = {};
    place.Offset = (DWORD)offset;
    place.OffsetHigh = (DWORD)(offset >> 32);
    return place;
}
bool sd_nameless_file_write(void *file, const void *bytes, int64_t size, int64_t offset) {
    auto place = placeOf(offset);
    DWORD done = 0;
    return WriteFile(file, bytes, (DWORD)size, &done, &place) && done == size;
}
bool sd_nameless_file_read(void *file, void *bytes, int64_t size, int64_t offset) {
    auto place = placeOf(offset);
    DWORD done = 0;
    return ReadFile(file, bytes, (DWORD)size, &done, &place) && done == size;
}

// MARK: Shared memory

void *sd_shared_memory(const uint16_t *name, int64_t bytes, void **memory) {
    std::wstring full = L"Local\\";
    // Only the first \ has a meaning there.
    for (auto c = (const wchar_t *)name; *c; c++) full += *c == L'\\' || *c == L'/' ? L'.' : *c;
    HANDLE mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, (DWORD)(bytes >> 32), (DWORD)bytes, full.c_str());
    if (!mapping) return nullptr;
    // Fails when it's there already, and smaller.
    *memory = MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, (SIZE_T)bytes);
    if (*memory) return mapping;
    CloseHandle(mapping);
    return nullptr;
}
void sd_shared_memory_close(void *mapping, void *memory) { UnmapViewOfFile(memory); CloseHandle(mapping); }
uint64_t sd_ticks(void) { LARGE_INTEGER now; QueryPerformanceCounter(&now); return now.QuadPart; }
double sd_ticks_per_second(void) { LARGE_INTEGER rate; QueryPerformanceFrequency(&rate); return (double)rate.QuadPart; }

// MARK: Connections

struct SDSocket { SOCKET socket; };

SDSocket *sd_socket_open(int32_t port) {
    static const bool isReady = [] { WSADATA data; return WSAStartup(MAKEWORD(2, 2), &data) == 0; }();
    if (!isReady) return nullptr;
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) return nullptr;
    // Without it, Windows tries again for 2 seconds when nothing listens there.
    TCP_INITIAL_RTO_PARAMETERS tries = { TCP_INITIAL_RTO_UNSPECIFIED_RTT, TCP_INITIAL_RTO_NO_SYN_RETRANSMISSIONS };
    DWORD ignored;
    WSAIoctl(s, SIO_TCP_INITIAL_RTO, &tries, sizeof tries, nullptr, 0, &ignored, nullptr, nullptr);
    BOOL atOnce = TRUE;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char *)&atOnce, sizeof atOnce);
    sockaddr_in address = {};
    address.sin_family = AF_INET;
    address.sin_port = htons((u_short)port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(s, (sockaddr *)&address, sizeof address) != 0) { closesocket(s); return nullptr; }
    return new SDSocket { s };
}
void sd_socket_close(SDSocket *socket) { closesocket(socket->socket); delete socket; }
bool sd_socket_write(SDSocket *socket, const void *bytes, int32_t count) {
    for (int sent = 0; sent < count;) {
        int done = send(socket->socket, (const char *)bytes + sent, count - sent, 0);
        if (done <= 0) return false;
        sent += done;
    }
    return true;
}
int32_t sd_socket_read(SDSocket *socket, void *bytes, int32_t capacity, int32_t milliseconds) {
    DWORD limit = milliseconds;
    setsockopt(socket->socket, SOL_SOCKET, SO_RCVTIMEO, (char *)&limit, sizeof limit);
    int count = recv(socket->socket, (char *)bytes, capacity, 0);
    if (count >= 0) return count;
    return WSAGetLastError() == WSAETIMEDOUT ? -1 : 0;
}

// MARK: Processes

void sd_kill(int32_t process) {
    if (HANDLE handle = OpenProcess(PROCESS_TERMINATE, FALSE, process)) { TerminateProcess(handle, 9); CloseHandle(handle); }
}

bool sd_environment_set(const uint16_t *name, const uint16_t *value) {
    HKEY key;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Environment", 0, KEY_SET_VALUE, &key) != ERROR_SUCCESS) return false;
    LSTATUS status = value ? RegSetValueExW(key, (LPCWSTR)name, 0, REG_SZ, (const BYTE *)value, (DWORD)(wcslen((LPCWSTR)value) + 1) * 2) : RegDeleteValueW(key, (LPCWSTR)name);
    RegCloseKey(key);
    // The Explorer, which opens the apps, reads them again.
    DWORD_PTR result;
    SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0, (LPARAM)L"Environment", SMTO_ABORTIFHUNG, 500, &result);
    return status == ERROR_SUCCESS;
}

// MARK: MIDI

uint16_t *sd_midi_inputs(void) {
    std::wstring names;
    for (UINT i = 0, count = midiInGetNumDevs(); i < count; i++) {
        MIDIINCAPSW caps = {};
        if (i > 0) names += L"\n";
        if (midiInGetDevCapsW(i, &caps, sizeof caps) == MMSYSERR_NOERROR) names += caps.szPname;
    }
    auto copy = (uint16_t *)malloc((names.size() + 1) * 2);
    memcpy(copy, names.c_str(), (names.size() + 1) * 2);
    return copy;
}

struct SDMIDIInput { HMIDIIN handle; void *user; void (*received)(void *, uint32_t); };

static void CALLBACK midiCame(HMIDIIN, UINT message, DWORD_PTR user, DWORD_PTR first, DWORD_PTR) {
    auto input = (SDMIDIInput *)user;
    if (message == MIM_DATA) input->received(input->user, (uint32_t)first);
}

SDMIDIInput *sd_midi_open(int32_t index, void *user, void (*received)(void *user, uint32_t message)) {
    auto input = new SDMIDIInput { nullptr, user, received };
    if (midiInOpen(&input->handle, index, (DWORD_PTR)midiCame, (DWORD_PTR)input, CALLBACK_FUNCTION) != MMSYSERR_NOERROR) { delete input; return nullptr; }
    midiInStart(input->handle);
    return input;
}
void sd_midi_close(SDMIDIInput *input) {
    midiInStop(input->handle);
    midiInReset(input->handle);
    midiInClose(input->handle);
    delete input;
}

void *sd_sha256_start(void) {
    BCRYPT_HASH_HANDLE hash = nullptr;
    return BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr, 0, 0) < 0 ? nullptr : hash;
}

void sd_sha256_add(void *hash, const void *bytes, int64_t count) {
    for (auto at = (const uint8_t *)bytes; count > 0; at += 1 << 30, count -= 1 << 30) BCryptHashData(hash, (PUCHAR)at, (ULONG)std::min<int64_t>(count, 1 << 30), 0);
}

void sd_sha256_end(void *hash, uint8_t *digest) {
    if (digest) BCryptFinishHash(hash, digest, 32, 0);
    BCryptDestroyHash(hash);
}
