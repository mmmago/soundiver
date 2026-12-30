#include "Internal.h"
#include <shobjidl.h>
#include <shlobj.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <tlhelp32.h>
#include <commdlg.h>
#include <set>

static uint16_t *copyOf(const std::wstring &text) {
    auto copy = (uint16_t *)malloc((text.size() + 1) * 2);
    memcpy(copy, text.c_str(), (text.size() + 1) * 2);
    return copy;
}
void sd_free(void *pointer) { free(pointer); }

bool sd_clipboard_set(const uint16_t *text) {
    if (!OpenClipboard(nullptr)) return false;
    EmptyClipboard();
    size_t size = (wcslen((wchar_t *)text) + 1) * 2;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
    memcpy(GlobalLock(memory), text, size);
    GlobalUnlock(memory);
    SetClipboardData(CF_UNICODETEXT, memory);
    CloseClipboard();
    return true;
}

uint16_t *sd_clipboard_text(void) {
    if (!OpenClipboard(nullptr)) return nullptr;
    uint16_t *result = nullptr;
    if (HANDLE memory = GetClipboardData(CF_UNICODETEXT)) {
        if (auto text = (wchar_t *)GlobalLock(memory)) { result = copyOf(text); GlobalUnlock(memory); }
    }
    CloseClipboard();
    return result;
}

/// Another app may have it for a moment.
static bool openClipboard() {
    for (int i = 0; i < 20; i++) { if (OpenClipboard(nullptr)) return true; Sleep(10); }
    return false;
}
static void setClipboard(UINT format, const void *bytes, size_t size) {
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, std::max<size_t>(size, 1));
    if (!memory) return;
    memcpy(GlobalLock(memory), bytes, size);
    GlobalUnlock(memory);
    if (!SetClipboardData(format, memory)) GlobalFree(memory);
}

struct SDClipboard { std::vector<std::pair<UINT, std::vector<uint8_t>>> formats; };

SDClipboard *sd_clipboard_keep(void) {
    if (!openClipboard()) return nullptr;
    auto kept = new SDClipboard;
    // OLE's own say which app has the rest, for as long as it does.
    const UINT object = RegisterClipboardFormatW(L"DataObject"), described = RegisterClipboardFormatW(L"Ole Private Data");
    for (UINT format = 0; (format = EnumClipboardFormats(format));) {
        // Those that aren't memory: Windows makes a bitmap again from CF_DIB, which comes with it.
        if (format == CF_BITMAP || format == CF_DSPBITMAP || format == CF_PALETTE || format == CF_METAFILEPICT || format == CF_DSPMETAFILEPICT || format == CF_ENHMETAFILE || format == CF_DSPENHMETAFILE
            || format == CF_OWNERDISPLAY || (format >= CF_PRIVATEFIRST && format <= CF_GDIOBJLAST) || format == object || format == described) continue;
        HANDLE memory = GetClipboardData(format);
        const void *bytes = memory ? GlobalLock(memory) : nullptr;
        if (!bytes) continue;
        kept->formats.emplace_back(format, std::vector<uint8_t>((const uint8_t *)bytes, (const uint8_t *)bytes + GlobalSize(memory)));
        GlobalUnlock(memory);
    }
    CloseClipboard();
    return kept;
}
void sd_clipboard_release(SDClipboard *kept) { delete kept; }

uint32_t sd_clipboard_put_file(const uint16_t *path) {
    if (!openClipboard()) return 0;
    EmptyClipboard();
    std::wstring name = (const wchar_t *)path;
    // Ends with an empty name.
    std::vector<uint8_t> list(sizeof(DROPFILES) + (name.size() + 2) * sizeof(wchar_t));
    auto header = (DROPFILES *)list.data();
    header->pFiles = sizeof(DROPFILES);
    header->fWide = TRUE;
    memcpy(list.data() + sizeof(DROPFILES), name.c_str(), name.size() * sizeof(wchar_t));
    setClipboard(CF_HDROP, list.data(), list.size());
    const DWORD copy = DROPEFFECT_COPY;
    setClipboard(RegisterClipboardFormatW(L"Preferred DropEffect"), &copy, sizeof copy);
    setClipboard(RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing"), &copy, sizeof copy);
    CloseClipboard();
    return GetClipboardSequenceNumber();
}

uint32_t sd_clipboard_put_back(SDClipboard *kept) {
    if (!openClipboard()) return 0;
    EmptyClipboard();
    for (auto &[format, bytes] : kept->formats) setClipboard(format, bytes.data(), bytes.size());
    // It was there already.
    const DWORD no = 0;
    if (!kept->formats.empty()) setClipboard(RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"), &no, sizeof no);
    CloseClipboard();
    return GetClipboardSequenceNumber();
}

uint32_t sd_clipboard_number(void) { return GetClipboardSequenceNumber(); }

// MARK: Dragging files out

struct DropSource : IDropSource {
    LONG count = 1;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
        if (id == IID_IUnknown || id == IID_IDropSource) { *out = this; AddRef(); return S_OK; }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&count); }
    ULONG STDMETHODCALLTYPE Release() override { auto left = InterlockedDecrement(&count); if (!left) delete this; return left; }
    HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escaped, DWORD keys) override {
        return escaped ? DRAGDROP_S_CANCEL : keys & MK_LBUTTON ? S_OK : DRAGDROP_S_DROP;
    }
    HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override { return DRAGDROP_S_USEDEFAULTCURSORS; }
};

bool sd_drag_files(const uint16_t *const *paths, int32_t count, SDImage *image, double x, double y) {
    std::vector<PIDLIST_ABSOLUTE> items;
    for (int i = 0; i < count; i++) if (auto item = ILCreateFromPathW((LPCWSTR)paths[i])) items.push_back(item);
    if (items.empty()) return false;
    ComPtr<IShellItemArray> array;
    ComPtr<IDataObject> data;
    if (SUCCEEDED(SHCreateShellItemArrayFromIDLists((UINT)items.size(), (LPCITEMIDLIST *)items.data(), &array))) array->BindToHandler(nullptr, BHID_DataObject, IID_PPV_ARGS(&data));
    for (auto item : items) ILFree(item);
    if (!data) return false;
    ComPtr<IDragSourceHelper> helper;
    if (image && SUCCEEDED(CoCreateInstance(CLSID_DragDropHelper, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&helper)))) {
        BITMAPINFO info = {{sizeof(BITMAPINFOHEADER), image->width, -image->height, 1, 32, BI_RGB}};
        void *bits = nullptr;
        SHDRAGIMAGE drag = {{image->width, image->height}, {(LONG)x, (LONG)y}, CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0), CLR_NONE};
        if (bits) {
            memcpy(bits, image->pixels.data(), image->pixels.size());
            if (FAILED(helper->InitializeFromBitmap(&drag, data.Get()))) DeleteObject(drag.hbmpDragImage);
        }
    }
    auto source = new DropSource();
    DWORD effect = 0;
    HRESULT result = DoDragDrop(data.Get(), source, DROPEFFECT_COPY, &effect);
    source->Release();
    return result == DRAGDROP_S_DROP && effect != DROPEFFECT_NONE;
}

// MARK: Files

uint16_t *sd_choose_file(SDWindow *owner, int32_t kind, bool several, const uint16_t *title, const uint16_t *button, const uint16_t *name, const uint16_t *folder, const uint16_t *types) {
    ComPtr<IFileDialog> dialog;
    if (FAILED(CoCreateInstance(kind == 2 ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return nullptr;
    DWORD options = 0;
    dialog->GetOptions(&options);
    options |= FOS_FORCEFILESYSTEM;
    if (kind == 1) options |= FOS_PICKFOLDERS;
    if (several) options |= FOS_ALLOWMULTISELECT;
    dialog->SetOptions(options);
    if (title) dialog->SetTitle((LPCWSTR)title);
    if (button) dialog->SetOkButtonLabel((LPCWSTR)button);
    if (name) dialog->SetFileName((LPCWSTR)name);
    if (folder) {
        ComPtr<IShellItem> item;
        if (SUCCEEDED(SHCreateItemFromParsingName((LPCWSTR)folder, nullptr, IID_PPV_ARGS(&item)))) dialog->SetFolder(item.Get());
    }
    std::wstring pattern;
    if (types) {
        std::wstring list = (const wchar_t *)types;
        for (size_t start = 0; start <= list.size();) {
            size_t end = std::min(list.find(L';', start), list.size());
            if (!pattern.empty()) pattern += L";";
            pattern += L"*." + list.substr(start, end - start);
            start = end + 1;
        }
        COMDLG_FILTERSPEC filter = {pattern.c_str(), pattern.c_str()};
        dialog->SetFileTypes(1, &filter);
        if (kind == 2) dialog->SetDefaultExtension(std::wstring(list, 0, list.find(L';')).c_str());
    }
    if (FAILED(dialog->Show(owner ? (HWND)sd_window_handle(owner) : nullptr))) return nullptr;
    std::wstring result;
    auto add = [&](IShellItem *item) {
        LPWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
            if (!result.empty()) result += L"\n";
            result += path;
            CoTaskMemFree(path);
        }
    };
    ComPtr<IFileOpenDialog> open;
    ComPtr<IShellItemArray> items;
    if (SUCCEEDED(dialog.As(&open)) && SUCCEEDED(open->GetResults(&items))) {
        DWORD n = 0;
        items->GetCount(&n);
        for (DWORD i = 0; i < n; i++) { ComPtr<IShellItem> item; if (SUCCEEDED(items->GetItemAt(i, &item))) add(item.Get()); }
    } else {
        ComPtr<IShellItem> item;
        if (SUCCEEDED(dialog->GetResult(&item))) add(item.Get());
    }
    return result.empty() ? nullptr : copyOf(result);
}

void sd_reveal(const uint16_t *const *paths, int32_t count) {
    // By folder: Explorer opens one window for each.
    std::map<std::wstring, std::vector<std::wstring>> folders;
    for (int i = 0; i < count; i++) {
        std::wstring path = (const wchar_t *)paths[i];
        folders[path.substr(0, path.find_last_of(L'\\'))].push_back(path);
    }
    for (auto &[folder, files] : folders) {
        auto parent = ILCreateFromPathW(folder.c_str());
        if (!parent) continue;
        std::vector<LPITEMIDLIST> items;
        for (auto &file : files) if (auto item = ILCreateFromPathW(file.c_str())) items.push_back(item);
        std::vector<LPCITEMIDLIST> children;
        for (auto item : items) children.push_back(ILFindLastID(item));
        SHOpenFolderAndSelectItems(parent, (UINT)children.size(), children.data(), 0);
        for (auto item : items) ILFree(item);
        ILFree(parent);
    }
}

void sd_open(const uint16_t *target) { ShellExecuteW(nullptr, L"open", (LPCWSTR)target, nullptr, nullptr, SW_SHOWNORMAL); }

bool sd_start(const uint16_t *program, const uint16_t *arguments) {
    return (INT_PTR)ShellExecuteW(nullptr, L"open", (LPCWSTR)program, (LPCWSTR)arguments, nullptr, SW_SHOWNORMAL) > 32;
}

bool sd_is_in_use(const uint16_t *path) {
    HANDLE file = CreateFileW((LPCWSTR)path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE) return GetLastError() == ERROR_SHARING_VIOLATION;
    CloseHandle(file);
    return false;
}

bool sd_recycle(const uint16_t *path) {
    std::wstring list = (const wchar_t *)path;
    list.push_back(0);
    SHFILEOPSTRUCTW operation = {};
    operation.wFunc = FO_DELETE;
    operation.pFrom = list.c_str();
    operation.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI;
    return SHFileOperationW(&operation) == 0 && !operation.fAnyOperationsAborted;
}

void sd_beep(void) { MessageBeep(MB_OK); }

// MARK: Keys and apps

uint16_t sd_key_character(int32_t key, int32_t scan, bool shift) {
    BYTE state[256] = {};
    if (shift) state[VK_SHIFT] = 0x80;
    wchar_t text[8] = {};
    // Without changing what a dead key waits for.
    int count = ToUnicodeEx(key, scan, state, text, 8, 4, GetKeyboardLayout(0));
    return count == 0 ? 0 : text[0];
}

int32_t sd_key_for_scan(int32_t scan) { return (int32_t)MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK, GetKeyboardLayout(0)); }

uint16_t *sd_running_apps(void) {
    std::set<std::wstring> names;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    PROCESSENTRY32W entry = {sizeof entry};
    for (BOOL more = Process32FirstW(snapshot, &entry); more; more = Process32NextW(snapshot, &entry)) names.insert(entry.szExeFile);
    CloseHandle(snapshot);
    std::wstring list;
    for (auto &name : names) list += name + L"\n";
    return copyOf(list);
}

uint16_t *sd_running_app_path(const uint16_t *name) {
    uint16_t *found = nullptr;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    PROCESSENTRY32W entry = {sizeof entry};
    for (BOOL more = Process32FirstW(snapshot, &entry); more && !found; more = Process32NextW(snapshot, &entry)) {
        if (_wcsicmp(entry.szExeFile, (const wchar_t *)name)) continue;
        HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
        if (!process) continue;
        wchar_t path[1024];
        DWORD size = 1024;
        if (QueryFullProcessImageNameW(process, 0, path, &size)) found = copyOf(path);
        CloseHandle(process);
    }
    CloseHandle(snapshot);
    return found;
}

uint16_t *sd_app_path(const uint16_t *name) {
    std::wstring key = L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\" + std::wstring((const wchar_t *)name);
    for (HKEY root : {HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE}) {
        wchar_t path[1024];
        DWORD size = sizeof path;
        if (!RegGetValueW(root, key.c_str(), nullptr, RRF_RT_REG_SZ, nullptr, path, &size) && PathFileExistsW(path)) return copyOf(path);
    }
    return nullptr;
}

bool sd_activate_app(const uint16_t *name) {
    struct Search { std::wstring name; HWND found; } search = {(const wchar_t *)name, nullptr};
    EnumWindows([](HWND hwnd, LPARAM lp) -> BOOL {
        auto search = (Search *)lp;
        if (!IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER)) return TRUE;
        DWORD process = 0;
        GetWindowThreadProcessId(hwnd, &process);
        HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
        if (!handle) return TRUE;
        wchar_t path[1024];
        DWORD size = 1024;
        BOOL known = QueryFullProcessImageNameW(handle, 0, path, &size);
        CloseHandle(handle);
        if (known && !_wcsicmp(PathFindFileNameW(path), search->name.c_str())) { search->found = hwnd; return FALSE; }
        return TRUE;
    }, (LPARAM)&search);
    if (!search.found) return false;
    if (IsIconic(search.found)) ShowWindow(search.found, SW_RESTORE);
    return SetForegroundWindow(search.found);
}

bool sd_choose_color(SDWindow *owner, SDColor *color) {
    static COLORREF custom[16] = {};
    auto part = [](double v) { return (BYTE)std::lround(std::clamp(v, 0.0, 1.0) * 255); };
    CHOOSECOLORW c = {sizeof c};
    c.hwndOwner = owner ? (HWND)sd_window_handle(owner) : nullptr;
    c.rgbResult = RGB(part(color->r), part(color->g), part(color->b));
    c.lpCustColors = custom;
    c.Flags = CC_FULLOPEN | CC_RGBINIT | CC_ANYCOLOR;
    if (!ChooseColorW(&c)) return false;
    color->r = GetRValue(c.rgbResult) / 255.0f; color->g = GetGValue(c.rgbResult) / 255.0f; color->b = GetBValue(c.rgbResult) / 255.0f;
    return true;
}

bool sd_registry_set(const uint16_t *key, const uint16_t *name, const uint16_t *value) {
    wchar_t now[256] = {};
    DWORD size = sizeof now - sizeof(wchar_t);
    if (RegGetValueW(HKEY_CURRENT_USER, (LPCWSTR)key, (LPCWSTR)name, RRF_RT_REG_SZ, nullptr, now, &size) == ERROR_SUCCESS && !wcscmp(now, (LPCWSTR)value)) return false;
    return RegSetKeyValueW(HKEY_CURRENT_USER, (LPCWSTR)key, (LPCWSTR)name, REG_SZ, value, (DWORD)((wcslen((LPCWSTR)value) + 1) * sizeof(wchar_t))) == ERROR_SUCCESS;
}
