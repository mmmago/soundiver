#include "Internal.h"
#include <sddl.h>
#include <shellapi.h>
#include "../CubasePort/port.h"

struct SDPipe {
    std::wstring name;
    void *user;
    void (*received)(void *user, const uint8_t *bytes, int32_t count);
    HANDLE stopping = CreateEventW(nullptr, TRUE, FALSE, nullptr), thread = nullptr;
    /// While the other end is there.
    std::mutex lock;
    HANDLE connected = INVALID_HANDLE_VALUE;
};

/// Who can open it: the user, also as an administrator (Cubase may be opened as one, or Soundiver), and the system.
static PSECURITY_DESCRIPTOR accessOfUser() {
    HANDLE token = nullptr;
    PSECURITY_DESCRIPTOR access = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return nullptr;
    BYTE bytes[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
    DWORD size = sizeof bytes;
    LPWSTR user = nullptr;
    if (GetTokenInformation(token, TokenUser, bytes, size, &size) && ConvertSidToStringSidW(((TOKEN_USER *)bytes)->User.Sid, &user)) {
        std::wstring text = L"D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GA;;;" + std::wstring(user) + L")";
        ConvertStringSecurityDescriptorToSecurityDescriptorW(text.c_str(), SDDL_REVISION_1, &access, nullptr);
        LocalFree(user);
    }
    CloseHandle(token);
    return access;
}

/// Waits for what was started, unless it's all to be stopped. `isFine`: what the call that started it said.
static bool isDone(HANDLE pipe, OVERLAPPED *overlapped, bool isFine, HANDLE stopping, DWORD *count) {
    if (!isFine) {
        DWORD problem = GetLastError();
        if (problem == ERROR_PIPE_CONNECTED) return true;
        if (problem != ERROR_IO_PENDING) return false;
        HANDLE events[] = {overlapped->hEvent, stopping};
        if (WaitForMultipleObjects(2, events, FALSE, INFINITE) != WAIT_OBJECT_0) {
            CancelIoEx(pipe, overlapped);
            GetOverlappedResult(pipe, overlapped, count, TRUE);
            return false;
        }
    }
    return GetOverlappedResult(pipe, overlapped, count, TRUE);
}

static DWORD WINAPI runPipe(void *context) {
    auto self = (SDPipe *)context;
    SECURITY_ATTRIBUTES security = {sizeof security, accessOfUser(), FALSE};
    HANDLE event = CreateEventW(nullptr, TRUE, FALSE, nullptr), pipe = INVALID_HANDLE_VALUE;
    std::vector<uint8_t> bytes(portMessageSize);
    // Another Soundiver may have it, until it's closed.
    while (security.lpSecurityDescriptor && pipe == INVALID_HANDLE_VALUE) {
        pipe = CreateNamedPipeW(self->name.c_str(), PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE, PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
                                1, portMessageSize, portMessageSize, 0, &security);
        if (pipe == INVALID_HANDLE_VALUE && WaitForSingleObject(self->stopping, 1000) != WAIT_TIMEOUT) break;
    }
    while (pipe != INVALID_HANDLE_VALUE && WaitForSingleObject(self->stopping, 0) == WAIT_TIMEOUT) {
        OVERLAPPED overlapped = {};
        overlapped.hEvent = event;
        DWORD count = 0;
        if (isDone(pipe, &overlapped, ConnectNamedPipe(pipe, &overlapped), self->stopping, &count)) {
            { std::lock_guard locked(self->lock); self->connected = pipe; }
            for (;;) {
                overlapped = {};
                overlapped.hEvent = event;
                if (!isDone(pipe, &overlapped, ReadFile(pipe, bytes.data(), (DWORD)bytes.size(), nullptr, &overlapped), self->stopping, &count)) break;
                self->received(self->user, bytes.data(), (int32_t)count);
            }
            { std::lock_guard locked(self->lock); self->connected = INVALID_HANDLE_VALUE; }
        } else {
            // Not again and again at once, whatever goes wrong.
            WaitForSingleObject(self->stopping, 100);
        }
        DisconnectNamedPipe(pipe);
    }
    if (pipe != INVALID_HANDLE_VALUE) CloseHandle(pipe);
    CloseHandle(event);
    LocalFree(security.lpSecurityDescriptor);
    return 0;
}

SDPipe *sd_pipe_open(const uint16_t *name, void *user, void (*received)(void *user, const uint8_t *bytes, int32_t count)) {
    DWORD session = 0;
    ProcessIdToSessionId(GetCurrentProcessId(), &session);
    auto pipe = new SDPipe{L"\\\\.\\pipe\\" + std::wstring((const wchar_t *)name) + L" " + std::to_wstring(session), user, received};
    pipe->thread = CreateThread(nullptr, 0, runPipe, pipe, 0, nullptr);
    return pipe;
}

bool sd_pipe_send(SDPipe *pipe, const uint8_t *bytes, int32_t count) {
    std::lock_guard locked(pipe->lock);
    if (pipe->connected == INVALID_HANDLE_VALUE) return false;
    OVERLAPPED overlapped = {};
    overlapped.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    DWORD written = 0;
    if (!WriteFile(pipe->connected, bytes, (DWORD)count, nullptr, &overlapped) && GetLastError() == ERROR_IO_PENDING && WaitForSingleObject(overlapped.hEvent, 500) != WAIT_OBJECT_0) CancelIoEx(pipe->connected, &overlapped);
    bool isSent = GetOverlappedResult(pipe->connected, &overlapped, &written, TRUE) && written == (DWORD)count;
    CloseHandle(overlapped.hEvent);
    return isSent;
}

void sd_pipe_close(SDPipe *pipe) {
    SetEvent(pipe->stopping);
    WaitForSingleObject(pipe->thread, INFINITE);
    CloseHandle(pipe->thread);
    CloseHandle(pipe->stopping);
    delete pipe;
}

bool sd_cubase_port_is_there(void) {
    wchar_t folder[MAX_PATH] = {};
    GetSystemWindowsDirectoryW(folder, MAX_PATH);
    std::wstring path = std::wstring(folder) + portFolder L"\\" portFile;
    if (GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES) return false;
    for (int i = 0; i < portEntries; i++) {
        wchar_t value[MAX_PATH] = {};
        DWORD size = sizeof value;
        if (!RegGetValueW(HKEY_LOCAL_MACHINE, portKey, (L"midi" + (i ? std::to_wstring(i) : L"")).c_str(), RRF_RT_REG_SZ, nullptr, value, &size) && !_wcsicmp(value, path.c_str())) return true;
    }
    return false;
}

int32_t sd_run_as_administrator(const uint16_t *program, const uint16_t *arguments) {
    SHELLEXECUTEINFOW info = {sizeof info};
    info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
    info.lpVerb = L"runas";
    info.lpFile = (LPCWSTR)program;
    info.lpParameters = (LPCWSTR)arguments;
    info.nShow = SW_SHOWNORMAL;
    if (!ShellExecuteExW(&info) || !info.hProcess) return GetLastError() == ERROR_CANCELLED ? -1 : 1;
    WaitForSingleObject(info.hProcess, INFINITE);
    DWORD answer = 1;
    GetExitCodeProcess(info.hProcess, &answer);
    CloseHandle(info.hProcess);
    return (int32_t)answer;
}
