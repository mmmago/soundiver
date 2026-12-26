// Reads a VST3 bundle and writes what it found as JSON, as the Mac's (macOS/Scanner/main.mm). The app runs it in a process of its own for each new
// bundle, so that a plugin that crashes or hangs while it's loaded doesn't take the app with it.
//   PluginScanner <bundle.vst3>                       {"classes": [...]}
//   PluginScanner --channels <classID> <bundle.vst3>  {"channels": [1, 2]}
#include <windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <string>
#include <vector>
#include "VST3Bundle.h"
#include "VST3Host.h"

static std::string quoted(const std::string &text) {
    std::string result = "\"";
    for (unsigned char c : text) {
        if (c == '"' || c == '\\') { result += '\\'; result += (char)c; }
        else if (c < 0x20) { char code[8]; snprintf(code, sizeof code, "\\u%04x", c); result += code; }
        else result += (char)c;
    }
    return result + "\"";
}

static void write(DWORD to, const std::string &text) {
    DWORD written;
    WriteFile(GetStdHandle(to), text.data(), (DWORD)text.size(), &written, nullptr);
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, LPWSTR, int) {
    // Nothing on the screen when it crashes, or when it lacks a file.
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX | SEM_NOOPENFILEERRORBOX);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    OleInitialize(nullptr);
    int count = 0;
    LPWSTR *arguments = CommandLineToArgvW(GetCommandLineW(), &count);
    std::string result, error;
    if (count == 2) {
        if (auto factory = vst3Factory(arguments[1], error)) {
            result = "{\"classes\":[";
            bool isFirst = true;
            for (auto &info : VST3Host::classes(factory)) {
                result += (isFirst ? "{" : ",{") + ("\"classID\":" + quoted(info.classID)) + ",\"name\":" + quoted(info.name) + ",\"vendor\":" + quoted(info.vendor)
                    + ",\"category\":" + quoted(info.category) + ",\"subCategories\":" + quoted(info.subCategories) + "}";
                isFirst = false;
            }
            result += "]}";
        }
    } else if (count == 4 && !wcscmp(arguments[1], L"--channels")) {
        std::vector<int> channels;
        auto factory = vst3Factory(arguments[3], error);
        if (factory && VST3Host::channelCounts(factory, utf8(arguments[2]), channels, error)) {
            result = "{\"channels\":[";
            for (size_t i = 0; i < channels.size(); i++) result += (i ? "," : "") + std::to_string(channels[i]);
            result += "]}";
        }
    } else {
        write(STD_ERROR_HANDLE, "usage: PluginScanner [--channels <classID>] <bundle.vst3>\n");
        return 2;
    }
    write(result.empty() ? STD_ERROR_HANDLE : STD_OUTPUT_HANDLE, result.empty() ? error + "\n" : result);
    // Without the plugin's own cleanup, which some only expect from a host that unloads them.
    TerminateProcess(GetCurrentProcess(), result.empty() ? 1 : 0);
    return 0;
}
