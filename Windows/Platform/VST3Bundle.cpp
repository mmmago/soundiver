#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <map>
#include "VST3Bundle.h"
#include "VST3Host.h"

using namespace Steinberg;

#if defined(_M_ARM64)
static const WORD thisMachine = IMAGE_FILE_MACHINE_ARM64;
static const wchar_t *const folderOfThis = L"arm64-win";
#else
static const WORD thisMachine = IMAGE_FILE_MACHINE_AMD64;
static const wchar_t *const folderOfThis = L"x86_64-win";
#endif

std::string utf8(const std::wstring &text) {
    int length = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), (int)text.size(), nullptr, 0, nullptr, nullptr);
    std::string result(length, 0);
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), (int)text.size(), result.data(), length, nullptr, nullptr);
    return result;
}

/// The processor that a file was made for, 0 when it isn't code.
static WORD machineOf(const std::wstring &file) {
    HANDLE handle = CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr);
    if (handle == INVALID_HANDLE_VALUE) return 0;
    IMAGE_DOS_HEADER dos = {};
    struct { DWORD signature; IMAGE_FILE_HEADER file; } header = {};
    DWORD read = 0;
    bool isCode = ReadFile(handle, &dos, sizeof dos, &read, nullptr) && read == sizeof dos && dos.e_magic == IMAGE_DOS_SIGNATURE
        && SetFilePointer(handle, dos.e_lfanew, nullptr, FILE_BEGIN) != INVALID_SET_FILE_POINTER
        && ReadFile(handle, &header, sizeof header, &read, nullptr) && read == sizeof header && header.signature == IMAGE_NT_SIGNATURE;
    CloseHandle(handle);
    return isCode ? header.file.Machine : 0;
}

/// As Windows writes it: also for "/C:/…", which is how a URL has it.
static std::wstring normal(std::wstring bundle) {
    for (auto &c : bundle) if (c == L'/') c = L'\\';
    if (bundle.size() > 2 && bundle[0] == L'\\' && bundle[2] == L':') bundle.erase(0, 1);
    while (bundle.size() > 3 && bundle.back() == L'\\') bundle.pop_back();
    return bundle;
}

std::wstring vst3Code(const std::wstring &path) {
    std::wstring bundle = normal(path);
    DWORD attributes = GetFileAttributesW(bundle.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return L"";
    if (!(attributes & FILE_ATTRIBUTE_DIRECTORY)) return machineOf(bundle) == thisMachine ? bundle : L"";
    auto slash = bundle.rfind(L'\\');
    std::wstring name = slash == std::wstring::npos ? bundle : bundle.substr(slash + 1), folder = bundle + L"\\Contents\\" + folderOfThis + L"\\";
    if (machineOf(folder + name) == thisMachine) return folder + name;
    // A bundle that was renamed: whatever is there.
    WIN32_FIND_DATAW found;
    HANDLE search = FindFirstFileW((folder + L"*.vst3").c_str(), &found);
    if (search == INVALID_HANDLE_VALUE) return L"";
    std::wstring file = folder + found.cFileName;
    FindClose(search);
    return machineOf(file) == thisMachine ? file : L"";
}

static std::string lastError() {
    DWORD code = GetLastError();
    wchar_t *text = nullptr;
    DWORD length = FormatMessageW(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, nullptr, code, 0, (LPWSTR)&text, 0, nullptr);
    std::wstring message(text ? text : L"", length);
    LocalFree(text);
    while (!message.empty() && iswspace(message.back())) message.pop_back();
    return message.empty() ? "Its code can't be loaded (" + std::to_string(code) + ")." : utf8(message);
}

IPluginFactory *vst3Factory(const std::wstring &bundle, std::string &error) {
    static std::map<std::wstring, IPluginFactory *> factories;
    std::wstring file = vst3Code(bundle);
    if (file.empty()) {
        error = GetFileAttributesW(normal(bundle).c_str()) == INVALID_FILE_ATTRIBUTES ? "It isn't there any more." : "It has no code for this processor.";
        return nullptr;
    }
    auto found = factories.find(file);
    if (found != factories.end()) return found->second;
    // What it needs may be beside it.
    HMODULE module = LoadLibraryExW(file.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!module) { error = lastError(); return nullptr; }
    auto start = (bool(PLUGIN_API *)())GetProcAddress(module, "InitDll");
    if (start && !start()) { error = "The plugin refused to start."; return nullptr; }
    auto get = (IPluginFactory * (PLUGIN_API *)())GetProcAddress(module, "GetPluginFactory");
    IPluginFactory *factory = get ? get() : nullptr;
    if (!factory) { error = "This bundle has no VST3 factory."; return nullptr; }
    VST3Host::introduce(factory);
    factories[file] = factory;
    return factory;
}
