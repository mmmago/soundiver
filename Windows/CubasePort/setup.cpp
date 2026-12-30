// "Soundiver MIDI Port.exe": tells Windows of the port for Cubase (port.cpp), which it has inside, or takes it away with /remove. Windows asks for
// an administrator as it opens. It answers 0 once it's done, 2 when all of Windows' places for MIDI drivers are taken, 1 when it can't.
#include <windows.h>
#include <string>
#include "port.h"

namespace {
std::wstring folder() {
    wchar_t path[MAX_PATH] = {};
    GetSystemWindowsDirectoryW(path, MAX_PATH);
    return std::wstring(path) + portFolder;
}

/// Now, or as Windows starts when an app has it loaded: under another name, since the port may be added again before that.
void discard(const std::wstring &path) {
    if (DeleteFileW(path.c_str())) return;
    const std::wstring former = folder() + L"\\former-" + std::to_wstring(GetTickCount64());
    MoveFileExW((MoveFileW(path.c_str(), former.c_str()) ? former : path).c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT);
}

/// The files of the port, but that one.
void discardFiles(const std::wstring &kept) {
    WIN32_FIND_DATAW found;
    const HANDLE search = FindFirstFileW((folder() + L"\\SoundiverSpot*.dll").c_str(), &found);
    if (search == INVALID_HANDLE_VALUE) return;
    do { if (_wcsicmp(found.cFileName, kept.c_str())) discard(folder() + L"\\" + found.cFileName); } while (FindNextFileW(search, &found));
    FindClose(search);
}

bool write(const std::wstring &path) {
    const HRSRC resource = FindResourceW(nullptr, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(10));
    const void *bytes = LockResource(LoadResource(nullptr, resource));
    const DWORD size = SizeofResource(nullptr, resource);
    if (!bytes || !size) return false;
    const HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr);
    // The same number is the same file: one that is loaded is right.
    if (file == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_SHARING_VIOLATION && GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
    DWORD written = 0;
    const bool isWritten = WriteFile(file, bytes, size, &written, nullptr) && written == size;
    CloseHandle(file);
    return isWritten;
}
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR arguments, int) {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, portKey, 0, KEY_READ | KEY_WRITE | KEY_WOW64_64KEY, &key)) return 1;
    // Ours, and the first free one.
    std::wstring ours, free;
    const std::wstring beginning = folder() + L"\\";
    for (int i = 0; i < portEntries; i++) {
        const std::wstring name = L"midi" + (i ? std::to_wstring(i) : L"");
        wchar_t value[MAX_PATH] = {};
        DWORD size = sizeof value - sizeof(wchar_t);
        const bool isThere = !RegQueryValueExW(key, name.c_str(), nullptr, nullptr, reinterpret_cast<BYTE *>(value), &size) && value[0];
        if (!isThere) { if (free.empty()) free = name; }
        else if (!_wcsnicmp(value, beginning.c_str(), beginning.size())) { if (ours.empty()) ours = name; else RegDeleteValueW(key, name.c_str()); }
    }
    int answer = 0;
    if (wcsstr(arguments, L"/remove")) {
        if (!ours.empty() && RegDeleteValueW(key, ours.c_str())) answer = 1;
        discardFiles(L"");
        if (!RemoveDirectoryW(folder().c_str())) MoveFileExW(folder().c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT);
    } else if (ours.empty() && free.empty()) {
        answer = 2;
    } else {
        // Only administrators write there, as in all of Windows' folder.
        CreateDirectoryW(folder().c_str(), nullptr);
        const std::wstring path = beginning + portFile;
        const std::wstring &entry = ours.empty() ? free : ours;
        if (!write(path) || RegSetValueExW(key, entry.c_str(), 0, REG_SZ, reinterpret_cast<const BYTE *>(path.c_str()), static_cast<DWORD>((path.size() + 1) * sizeof(wchar_t)))) answer = 1;
        else discardFiles(portFile);
    }
    RegCloseKey(key);
    return answer;
}
