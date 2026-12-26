// Files taken from the Internet: the list of the releases, and what the user asks for.
#include "Internal.h"
#include <winhttp.h>
#include <bcrypt.h>
#include <memory>

namespace {
struct Handle {
    HINTERNET value;
    Handle(HINTERNET value) : value(value) {}
    ~Handle() { if (value) WinHttpCloseHandle(value); }
    operator HINTERNET() const { return value; }
};
struct Output {
    HANDLE value;
    ~Output() { if (value != INVALID_HANDLE_VALUE) CloseHandle(value); }
};
}
static char *said(const char *text) { return _strdup(text); }

char *sd_download(const uint16_t *url, const uint16_t *path, int64_t length, void *user, bool (*progress)(void *user, int64_t bytes)) {
    const char *offline = "The server can't be reached. Check the Internet connection.", *unwritten = "The file can't be written. Check the room left on the disk.";
    URL_COMPONENTS parts = { sizeof parts };
    parts.dwHostNameLength = parts.dwUrlPathLength = parts.dwExtraInfoLength = (DWORD)-1;
    if (!WinHttpCrackUrl((LPCWSTR)url, 0, 0, &parts)) return said("The address isn't one.");
    std::wstring host(parts.lpszHostName, parts.dwHostNameLength), object(parts.lpszUrlPath, parts.dwUrlPathLength + parts.dwExtraInfoLength);

    Output file{ CreateFileW((LPCWSTR)path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ, nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr) };
    LARGE_INTEGER have = {}, zero = {};
    if (file.value == INVALID_HANDLE_VALUE || !GetFileSizeEx(file.value, &have)) return said(unwritten);
    if (length >= 0 && have.QuadPart == length) return nullptr;
    if (have.QuadPart > length) { SetFilePointerEx(file.value, zero, nullptr, FILE_BEGIN); SetEndOfFile(file.value); have = {}; }

    Handle session = WinHttpOpen(L"Mozilla/5.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!session) return said(offline);
    WinHttpSetTimeouts(session, 15000, 15000, 30000, 30000);
    Handle connection = WinHttpConnect(session, host.c_str(), parts.nPort, 0);
    Handle request = connection ? WinHttpOpenRequest(connection, L"GET", object.c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, parts.nScheme == INTERNET_SCHEME_HTTP ? 0 : WINHTTP_FLAG_SECURE) : nullptr;
    if (!request) return said(offline);
    if (have.QuadPart > 0) WinHttpAddRequestHeaders(request, (L"Range: bytes=" + std::to_wstring(have.QuadPart) + L"-").c_str(), (DWORD)-1, WINHTTP_ADDREQ_FLAG_ADD);
    if (!WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, nullptr, 0, 0, 0) || !WinHttpReceiveResponse(request, nullptr)) return said(offline);
    DWORD status = 0, size = sizeof status;
    WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX);
    if (status != 200 && status != 206) return said(("The server answered with an error (" + std::to_string(status) + ").").c_str());
    // It doesn't always go on from where the file is.
    if (status == 200) have = {};
    SetFilePointerEx(file.value, have, nullptr, FILE_BEGIN);
    SetEndOfFile(file.value);

    int64_t done = have.QuadPart;
    std::vector<uint8_t> block(1 << 18);
    while (length < 0 || done < length) {
        if (progress && !progress(user, done)) return said("Stopped.");
        DWORD count = 0, written = 0;
        if (!WinHttpReadData(request, block.data(), (DWORD)block.size(), &count)) return said("The connection was lost. What is already there is kept: try again.");
        if (!count) break;
        if (!WriteFile(file.value, block.data(), count, &written, nullptr) || written != count) return said(unwritten);
        done += count;
    }
    if (progress) progress(user, done);
    return length < 0 || done == length ? nullptr : said("The connection was lost. What is already there is kept: try again.");
}

bool sd_sha256(const uint16_t *path, char *text) {
    Output file{ CreateFileW((LPCWSTR)path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr) };
    if (file.value == INVALID_HANDLE_VALUE) return false;
    BCRYPT_HASH_HANDLE hash = nullptr;
    if (BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr, 0, 0) < 0) return false;
    std::vector<uint8_t> block(1 << 20);
    DWORD count = 0;
    bool isRead;
    while ((isRead = ReadFile(file.value, block.data(), (DWORD)block.size(), &count, nullptr)) && count) BCryptHashData(hash, block.data(), count, 0);
    uint8_t bytes[32];
    bool isDone = isRead && BCryptFinishHash(hash, bytes, sizeof bytes, 0) >= 0;
    BCryptDestroyHash(hash);
    for (int i = 0; isDone && i < 32; i++) snprintf(text + i * 2, 3, "%02x", bytes[i]);
    return isDone;
}
