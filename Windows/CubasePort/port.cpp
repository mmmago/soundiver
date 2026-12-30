// The MIDI port "Soundiver Spot", for Soundiver's script in Cubase: Windows has none that an app can make before its MIDI Services.
// A driver of WinMM's, which runs in the programs that use MIDI, not in the kernel: Windows loads it because "Drivers32" names it (setup.cpp).
// It only says that it has a port in Cubase, so no other app sees it. When it changes, so does the number in portFile. What Cubase sends to it goes to Soundiver by a named pipe, and the reverse:
// the lines of JSON alone, in place of the system exclusive messages (F0 7D … F7) that Cubase sees.
#include <windows.h>
#include <mmsystem.h>
#include <mmddk.h>
#include <mmreg.h>
#include <deque>
#include <string>
#include "port.h"

namespace {
SRWLOCK lock = SRWLOCK_INIT;
struct Locked { Locked() { AcquireSRWLockExclusive(&lock); } ~Locked() { ReleaseSRWLockExclusive(&lock); } };

/// One side of the port, as Cubase opened it.
struct Side {
    HMIDI handle = nullptr;
    DWORD_PTR callback = 0, instance = 0;
    DWORD kind = 0;
    bool isOpen = false;
    void tell(UINT message, DWORD_PTR one, DWORD_PTR two) const { DriverCallback(callback, kind, reinterpret_cast<HDRVR>(handle), message, instance, one, two); }
};
Side input, output;
bool isStarted = false;
DWORD startTime = 0;
std::deque<MIDIHDR *> buffers;
/// What came from Soundiver, waiting for buffers.
std::deque<std::string> received;
/// Of the message that Cubase is sending.
std::string sending;

HANDLE pipe = INVALID_HANDLE_VALUE, thread = nullptr, stopping = nullptr;

bool isInCubase() {
    static const bool answer = [] {
        wchar_t path[MAX_PATH * 2] = {};
        GetModuleFileNameW(nullptr, path, ARRAYSIZE(path) - 1);
        const wchar_t *name = wcsrchr(path, L'\\');
        return _wcsnicmp(name ? name + 1 : path, L"Cubase", 6) == 0;
    }();
    return answer;
}

/// Gives what has come to the buffers there are. Cubase is told without the lock: it gives the buffer back at once.
void deliver() {
    for (;;) {
        MIDIHDR *buffer;
        Side side;
        DWORD time;
        {
            Locked locked;
            if (!input.isOpen || !isStarted || received.empty() || buffers.empty()) return;
            buffer = buffers.front();
            buffers.pop_front();
            std::string &message = received.front();
            const size_t count = min(message.size(), static_cast<size_t>(buffer->dwBufferLength));
            memcpy(buffer->lpData, message.data(), count);
            buffer->dwBytesRecorded = static_cast<DWORD>(count);
            message.erase(0, count);
            if (message.empty()) received.pop_front();
            buffer->dwFlags = (buffer->dwFlags & ~MHDR_INQUEUE) | MHDR_DONE;
            side = input;
            time = timeGetTime() - startTime;
        }
        side.tell(MIM_LONGDATA, reinterpret_cast<DWORD_PTR>(buffer), time);
    }
}

/// Soundiver has the other end of the pipe: looked for again and again, it may be opened later, or again. Its name has the session in it: another
/// user of the PC may have both too.
DWORD WINAPI run(void *) {
    const HANDLE event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    DWORD session = 0;
    ProcessIdToSessionId(GetCurrentProcessId(), &session);
    const std::wstring name = L"\\\\.\\pipe\\" portName L" " + std::to_wstring(session);
    std::string bytes(portMessageSize, 0);
    do {
        const HANDLE opened = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
        if (opened == INVALID_HANDLE_VALUE) continue;
        DWORD mode = PIPE_READMODE_MESSAGE;
        SetNamedPipeHandleState(opened, &mode, nullptr, nullptr);
        { Locked locked; pipe = opened; }
        for (;;) {
            OVERLAPPED overlapped = {};
            overlapped.hEvent = event;
            DWORD count = 0;
            if (!ReadFile(opened, bytes.data(), static_cast<DWORD>(bytes.size()), nullptr, &overlapped)) {
                if (GetLastError() != ERROR_IO_PENDING) break;
                const HANDLE events[] = { event, stopping };
                if (WaitForMultipleObjects(2, events, FALSE, INFINITE) != WAIT_OBJECT_0) {
                    CancelIoEx(opened, &overlapped);
                    GetOverlappedResult(opened, &overlapped, &count, TRUE);
                    break;
                }
            }
            if (!GetOverlappedResult(opened, &overlapped, &count, TRUE)) break;
            { Locked locked; if (isStarted) received.push_back("\xF0\x7D" + bytes.substr(0, count) + "\xF7"); }
            deliver();
        }
        { Locked locked; pipe = INVALID_HANDLE_VALUE; }
        CloseHandle(opened);
    } while (WaitForSingleObject(stopping, 250) == WAIT_TIMEOUT);
    CloseHandle(event);
    return 0;
}

/// Only while a side of the port is open.
void updateThread() {
    HANDLE ending = nullptr;
    {
        Locked locked;
        if ((input.isOpen || output.isOpen) && !thread) {
            stopping = CreateEventW(nullptr, TRUE, FALSE, nullptr);
            thread = CreateThread(nullptr, 0, run, nullptr, 0, nullptr);
        } else if (!input.isOpen && !output.isOpen && thread) {
            ending = thread;
            thread = nullptr;
        }
    }
    if (!ending) return;
    SetEvent(stopping);
    WaitForSingleObject(ending, INFINITE);
    CloseHandle(ending);
    CloseHandle(stopping);
}

void send(const char *bytes, size_t count) {
    Locked locked;
    for (size_t i = 0; i < count; i++) {
        const auto byte = static_cast<unsigned char>(bytes[i]);
        if (byte == 0xF0) sending.clear();
        else if (byte < 0x80) { if (sending.size() < portMessageSize) sending.push_back(bytes[i]); }
        else if (byte == 0xF7) {
            // After the id of the maker, 7D.
            if (sending.size() > 1 && pipe != INVALID_HANDLE_VALUE) {
                OVERLAPPED overlapped = {};
                overlapped.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
                DWORD written = 0;
                if (!WriteFile(pipe, sending.data() + 1, static_cast<DWORD>(sending.size() - 1), nullptr, &overlapped) && GetLastError() == ERROR_IO_PENDING
                    && WaitForSingleObject(overlapped.hEvent, 200) != WAIT_OBJECT_0) CancelIoEx(pipe, &overlapped);
                GetOverlappedResult(pipe, &overlapped, &written, TRUE);
                CloseHandle(overlapped.hEvent);
            }
            sending.clear();
        }
    }
}

template <typename Caps> DWORD describe(DWORD_PTR to, DWORD_PTR size, Caps caps) {
    caps.wMid = MM_UNMAPPED;
    caps.wPid = MM_PID_UNMAPPED;
    caps.vDriverVersion = 0x0100;
    wcscpy_s(caps.szPname, portName);
    memcpy(reinterpret_cast<void *>(to), &caps, min(static_cast<size_t>(size), sizeof caps));
    return MMSYSERR_NOERROR;
}

DWORD open(Side &side, DWORD_PTR user, DWORD_PTR description, DWORD_PTR flags, UINT message) {
    Side opened;
    {
        Locked locked;
        if (side.isOpen) return MMSYSERR_ALLOCATED;
        const auto *how = reinterpret_cast<const MIDIOPENDESC *>(description);
        opened.handle = how->hMidi;
        opened.callback = how->dwCallback;
        opened.instance = how->dwInstance;
        opened.kind = HIWORD(static_cast<DWORD>(flags));
        opened.isOpen = true;
        side = opened;
        *reinterpret_cast<DWORD_PTR *>(user) = 1;
    }
    updateThread();
    opened.tell(message, 0, 0);
    return MMSYSERR_NOERROR;
}

DWORD close(Side &side, UINT message) {
    Side closed;
    { Locked locked; closed = side; side = Side(); }
    updateThread();
    if (closed.isOpen) closed.tell(message, 0, 0);
    return MMSYSERR_NOERROR;
}
}

extern "C" DWORD WINAPI midMessage(UINT device, UINT message, DWORD_PTR user, DWORD_PTR one, DWORD_PTR two) {
    switch (message) {
    case MIDM_GETNUMDEVS: return isInCubase() ? 1 : 0;
    case MIDM_GETDEVCAPS: return device ? MMSYSERR_BADDEVICEID : describe(one, two, MIDIINCAPSW());
    case MIDM_OPEN: return device ? MMSYSERR_BADDEVICEID : open(input, user, one, two, MIM_OPEN);
    case MIDM_CLOSE:
        { Locked locked; if (!buffers.empty()) return MIDIERR_STILLPLAYING; isStarted = false; }
        return close(input, MIM_CLOSE);
    case MIDM_ADDBUFFER: {
        auto *buffer = reinterpret_cast<MIDIHDR *>(one);
        if (!(buffer->dwFlags & MHDR_PREPARED)) return MIDIERR_UNPREPARED;
        { Locked locked; buffer->dwFlags = (buffer->dwFlags & ~MHDR_DONE) | MHDR_INQUEUE; buffer->dwBytesRecorded = 0; buffers.push_back(buffer); }
        // Not from here: Cubase does it as it's told of the one before.
        return MMSYSERR_NOERROR;
    }
    case MIDM_START: { Locked locked; isStarted = true; startTime = timeGetTime(); } return MMSYSERR_NOERROR;
    case MIDM_STOP: { Locked locked; isStarted = false; received.clear(); } return MMSYSERR_NOERROR;
    case MIDM_RESET: {
        std::deque<MIDIHDR *> given;
        Side side;
        { Locked locked; isStarted = false; received.clear(); given.swap(buffers); side = input; }
        for (MIDIHDR *buffer : given) {
            buffer->dwBytesRecorded = 0;
            buffer->dwFlags = (buffer->dwFlags & ~MHDR_INQUEUE) | MHDR_DONE;
            side.tell(MIM_LONGDATA, reinterpret_cast<DWORD_PTR>(buffer), 0);
        }
        return MMSYSERR_NOERROR;
    }
    case DRVM_INIT: case DRVM_EXIT: case DRVM_ENABLE: case DRVM_DISABLE: return MMSYSERR_NOERROR;
    default: return MMSYSERR_NOTSUPPORTED;
    }
}

extern "C" DWORD WINAPI modMessage(UINT device, UINT message, DWORD_PTR user, DWORD_PTR one, DWORD_PTR two) {
    switch (message) {
    case MODM_GETNUMDEVS: return isInCubase() ? 1 : 0;
    case MODM_GETDEVCAPS: {
        if (device) return MMSYSERR_BADDEVICEID;
        MIDIOUTCAPSW caps = {};
        caps.wTechnology = MOD_MIDIPORT;
        caps.wChannelMask = 0xFFFF;
        return describe(one, two, caps);
    }
    case MODM_OPEN: return device ? MMSYSERR_BADDEVICEID : open(output, user, one, two, MOM_OPEN);
    case MODM_CLOSE: return close(output, MOM_CLOSE);
    case MODM_LONGDATA: {
        auto *buffer = reinterpret_cast<MIDIHDR *>(one);
        if (!(buffer->dwFlags & MHDR_PREPARED)) return MIDIERR_UNPREPARED;
        send(buffer->lpData, buffer->dwBufferLength);
        buffer->dwFlags = (buffer->dwFlags & ~MHDR_INQUEUE) | MHDR_DONE;
        Side side;
        { Locked locked; side = output; }
        side.tell(MOM_DONE, one, 0);
        return MMSYSERR_NOERROR;
    }
    case MODM_DATA: case MODM_RESET: return MMSYSERR_NOERROR;
    case DRVM_INIT: case DRVM_EXIT: case DRVM_ENABLE: case DRVM_DISABLE: return MMSYSERR_NOERROR;
    default: return MMSYSERR_NOTSUPPORTED;
    }
}

extern "C" LRESULT WINAPI DriverProc(DWORD_PTR id, HDRVR driver, UINT message, LPARAM one, LPARAM two) {
    switch (message) {
    case DRV_LOAD: case DRV_ENABLE: case DRV_OPEN: case DRV_CLOSE: case DRV_DISABLE: case DRV_FREE: return 1;
    case DRV_QUERYCONFIGURE: return 0;
    case DRV_INSTALL: case DRV_REMOVE: return DRVCNF_OK;
    default: return DefDriverProc(id, driver, message, one, two);
    }
}
