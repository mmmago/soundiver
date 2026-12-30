#include "Internal.h"
#include <dwmapi.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>
#include <imm.h>
#include <dbt.h>

using namespace D2D1;

struct DropTarget;

struct SDWindow {
    HWND hwnd = nullptr;
    int style = 0;
    void *user = nullptr;
    SDEventHandler handler = nullptr;
    SDHitHandler hit = nullptr;
    ComPtr<IDXGISwapChain1> chain;
    ComPtr<ID2D1DeviceContext> dc;
    ComPtr<ID2D1Bitmap1> target;
    /// What the processor reads, without a chain.
    ComPtr<ID2D1Bitmap1> copy;
    double scale = 1;
    double minWidth = 0, minHeight = 0, maxWidth = 0, maxHeight = 0;
    bool isDirty = true, isTracking = false, isDark = true;
    /// Nothing that can be kept is on its target yet.
    bool isFresh = true;
    /// What is drawn this time, in pixels, and what was drawn on the other buffer of the chain, which hasn't got it.
    std::vector<D2D1_RECT_L> parts, former;
    /// The last click, to count them.
    DWORD clickTime = 0;
    POINT clickPlace = {};
    int clickButton = -1, clicks = 0;
    DropTarget *drop = nullptr;
    /// Above the app's other windows.
    bool floats = false;
};

static std::vector<SDWindow *> windows;
static bool isQuitting = false;
static HCURSOR currentCursor = nullptr;
static LARGE_INTEGER frequency;

/// The module this is in: the app, or a plug-in in a DAW, which must not take the classes of the windows of another one.
static HMODULE self() {
    static HMODULE module = [] {
        HMODULE found = nullptr;
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&windows, &found);
        return found;
    }();
    return module;
}
bool sd_is_hosted(void) { return self() != GetModuleHandleW(nullptr); }
uint16_t *sd_module_path(void) {
    std::wstring path(32768, 0);
    path.resize(GetModuleFileNameW(self(), path.data(), (DWORD)path.size()));
    auto copy = (uint16_t *)malloc((path.size() + 1) * 2);
    memcpy(copy, path.c_str(), (path.size() + 1) * 2);
    return copy;
}

double sd_time(void) {
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    return (double)now.QuadPart / frequency.QuadPart;
}

int32_t sd_modifiers(void) {
    int m = 0;
    if (GetKeyState(VK_SHIFT) < 0) m |= SDShift;
    if (GetKeyState(VK_CONTROL) < 0) m |= SDControl;
    if (GetKeyState(VK_MENU) < 0) m |= SDAlt;
    if (GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0) m |= SDWindowsKey;
    if (GetKeyState(VK_CAPITAL) & 1) m |= SDCapsLock;
    return m;
}

int32_t sd_mouse_buttons(void) {
    int b = 0;
    bool swapped = GetSystemMetrics(SM_SWAPBUTTON);
    if (GetAsyncKeyState(swapped ? VK_RBUTTON : VK_LBUTTON) < 0) b |= 1;
    if (GetAsyncKeyState(swapped ? VK_LBUTTON : VK_RBUTTON) < 0) b |= 2;
    if (GetAsyncKeyState(VK_MBUTTON) < 0) b |= 4;
    return b;
}

SDPoint sd_mouse_location(void) {
    POINT p;
    GetCursorPos(&p);
    return {(double)p.x, (double)p.y};
}

static bool send(SDWindow *w, SDEvent event) {
    event.time = sd_time();
    event.modifiers = sd_modifiers();
    return w->handler ? w->handler(w->user, &event) : false;
}
static bool send(SDWindow *w, int kind) { SDEvent e = {}; e.kind = kind; return send(w, e); }

// MARK: Files dragged over a window

struct DropTarget : IDropTarget {
    SDWindow *window;
    LONG count = 1;
    std::wstring files;
    /// The picture of what is dragged is drawn by the window under the mouse.
    ComPtr<IDropTargetHelper> picture;
    explicit DropTarget(SDWindow *w) : window(w) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void **out) override {
        if (id == IID_IUnknown || id == IID_IDropTarget) { *out = this; AddRef(); return S_OK; }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&count); }
    ULONG STDMETHODCALLTYPE Release() override { auto left = InterlockedDecrement(&count); if (!left) delete this; return left; }

    DWORD tell(int kind, POINTL p) {
        POINT place = {p.x, p.y};
        ScreenToClient(window->hwnd, &place);
        SDEvent e = {};
        e.kind = kind;
        e.x = place.x / window->scale;
        e.y = place.y / window->scale;
        e.text = (const uint16_t *)files.c_str();
        return !files.empty() && send(window, e) ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    }
    HRESULT STDMETHODCALLTYPE DragEnter(IDataObject *data, DWORD, POINTL p, DWORD *effect) override {
        files.clear();
        FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
        STGMEDIUM medium;
        if (SUCCEEDED(data->GetData(&format, &medium))) {
            auto drop = (HDROP)medium.hGlobal;
            UINT n = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
            for (UINT i = 0; i < n; i++) {
                std::wstring path(DragQueryFileW(drop, i, nullptr, 0) + 1, 0);
                DragQueryFileW(drop, i, path.data(), (UINT)path.size());
                path.pop_back();
                if (i) files += L"\n";
                files += path;
            }
            ReleaseStgMedium(&medium);
        }
        *effect = tell(SDEventDragOver, p);
        POINT place = {p.x, p.y};
        if (picture || SUCCEEDED(CoCreateInstance(CLSID_DragDropHelper, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&picture)))) picture->DragEnter(window->hwnd, data, &place, *effect);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL p, DWORD *effect) override {
        *effect = tell(SDEventDragOver, p);
        POINT place = {p.x, p.y};
        if (picture) picture->DragOver(&place, *effect);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE DragLeave() override {
        if (picture) picture->DragLeave();
        send(window, SDEventDragLeave);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Drop(IDataObject *data, DWORD, POINTL p, DWORD *effect) override {
        POINT place = {p.x, p.y};
        if (picture) picture->Drop(data, &place, DROPEFFECT_COPY);
        *effect = tell(SDEventDrop, p);
        return S_OK;
    }
};

// MARK: The main queue

/// Swift's main actor and `DispatchQueue.main` are run by whoever has the main thread's loop: these are what CoreFoundation uses for it.
static HANDLE queue = nullptr;
static void (*drainQueue)(void) = nullptr;
void sd_set_queue(void *handle, void (*drain)(void)) { queue = (HANDLE)handle; drainQueue = drain; }

static void runQueue() {
    static bool isRunning = false;
    // Never in itself: what it runs may wait for events of its own.
    if (!drainQueue || isRunning) return;
    isRunning = true;
    drainQueue();
    isRunning = false;
}

static void (*modalHandler)(void) = nullptr;
void sd_set_modal_handler(void (*handler)(void)) { modalHandler = handler; }

static bool canRender(SDWindow *w) { return w->isDirty && IsWindowVisible(w->hwnd) && !IsIconic(w->hwnd); }
bool sd_needs_render(void) { return std::any_of(windows.begin(), windows.end(), canRender); }

/// Of the screen, in seconds.
static double refreshInterval() {
    static double value = 0, read = -10;
    double now = sd_time();
    if (now - read > 5) {
        read = now;
        DWM_TIMING_INFO info = {sizeof info};
        double rate = SUCCEEDED(DwmGetCompositionTimingInfo(nullptr, &info)) && info.rateRefresh.uiDenominator ? double(info.rateRefresh.uiNumerator) / info.rateRefresh.uiDenominator : 60;
        value = 1 / std::clamp(rate, 30.0, 240.0);
    }
    return value;
}
static double lastRender = -1;
static bool waitsForScreen = true;
/// Never more pictures than the screen shows: how long until the next one.
double sd_render_wait(void) { return std::max(0.0, lastRender + refreshInterval() * 0.9 - sd_time()); }

void sd_render(void) {
    if (!sd_needs_render() || sd_render_wait() > 0.0005) return;
    lastRender = sd_time();
    // The first window waits for the screen, the others go with it.
    waitsForScreen = true;
    for (size_t i = 0; i < windows.size(); i++) {
        auto w = windows[i];
        if (!canRender(w)) continue;
        w->isDirty = false;
        send(w, SDEventRender);
    }
}

// MARK: What a window is drawn on

static void makeTarget(SDWindow *w) {
    auto &g = graphics();
    RECT r;
    w->isFresh = true;
    GetClientRect(w->hwnd, &r);
    UINT width = std::max<LONG>(1, r.right), height = std::max<LONG>(1, r.bottom);
    if (g.isSoftware) {
        if (!w->dc) g.device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &w->dc);
        w->dc->SetTarget(nullptr);
        w->target.Reset(); w->copy.Reset();
        auto format = PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE);
        w->dc->CreateBitmap(SizeU(width, height), nullptr, 0, BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW, format, 96, 96), &w->target);
        w->dc->CreateBitmap(SizeU(width, height), nullptr, 0, BitmapProperties1(D2D1_BITMAP_OPTIONS_CPU_READ | D2D1_BITMAP_OPTIONS_CANNOT_DRAW, format, 96, 96), &w->copy);
        return;
    }
    if (!w->chain) {
        ComPtr<IDXGIDevice1> device;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        g.d3d.As(&device);
        device->SetMaximumFrameLatency(1);
        device->GetAdapter(&adapter);
        adapter->GetParent(IID_PPV_ARGS(&factory));
        DXGI_SWAP_CHAIN_DESC1 d = {};
        d.Width = width;
        d.Height = height;
        d.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        d.SampleDesc.Count = 1;
        d.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        d.BufferCount = 2;
        d.Scaling = DXGI_SCALING_NONE;
        d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
        d.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
        factory->CreateSwapChainForHwnd(g.d3d.Get(), w->hwnd, &d, nullptr, nullptr, &w->chain);
        factory->MakeWindowAssociation(w->hwnd, DXGI_MWA_NO_ALT_ENTER);
        g.device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &w->dc);
    } else {
        w->dc->SetTarget(nullptr);
        w->target.Reset();
        w->chain->ResizeBuffers(0, width, height, DXGI_FORMAT_UNKNOWN, 0);
    }
    ComPtr<IDXGISurface> surface;
    if (!w->chain || FAILED(w->chain->GetBuffer(0, IID_PPV_ARGS(&surface)))) return;
    w->dc->CreateBitmapFromDxgiSurface(surface.Get(), BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW, PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE), 96, 96), &w->target);
}

static double sizeOf(D2D1_RECT_L r) { return double(r.right - r.left) * (r.bottom - r.top); }
static D2D1_RECT_L around(D2D1_RECT_L a, D2D1_RECT_L b) { return {std::min(a.left, b.left), std::min(a.top, b.top), std::max(a.right, b.right), std::max(a.bottom, b.bottom)}; }
/// As few as possible, without drawing much more: each one is all of the window drawn again, as far as the processor is concerned.
static void join(std::vector<D2D1_RECT_L> &parts, D2D1_RECT_L whole) {
    const size_t most = 4;
    while (parts.size() > 1) {
        double least = INFINITY;
        size_t a = 0, b = 0;
        for (size_t i = 0; i < parts.size(); i++) for (size_t j = i + 1; j < parts.size(); j++) {
            double more = sizeOf(around(parts[i], parts[j])) - sizeOf(parts[i]) - sizeOf(parts[j]);
            if (more < least) { least = more; a = i; b = j; }
        }
        if (parts.size() <= most && least > sizeOf(whole) * 0.04) break;
        parts[a] = around(parts[a], parts[b]);
        parts.erase(parts.begin() + b);
    }
    double all = 0;
    for (auto &part : parts) all += sizeOf(part);
    if (all > sizeOf(whole) * 0.8) parts = {whole};
}

SDContext *sd_window_begin(SDWindow *w, const SDRect *areas, int32_t count, int32_t *passes) {
    if (!w->target) makeTarget(w);
    if (!w->target) return nullptr;
    auto size = w->target->GetPixelSize();
    D2D1_RECT_L whole = {0, 0, (LONG)size.width, (LONG)size.height};
    std::vector<D2D1_RECT_L> changed;
    if (count < 0 || w->isFresh) changed = {whole};
    else for (int i = 0; i < count; i++) {
        auto a = areas[i];
        D2D1_RECT_L r = {std::max(0L, (LONG)floor(a.x * w->scale)), std::max(0L, (LONG)floor(a.y * w->scale)), std::min(whole.right, (LONG)ceil((a.x + a.width) * w->scale)), std::min(whole.bottom, (LONG)ceil((a.y + a.height) * w->scale))};
        if (r.right > r.left && r.bottom > r.top) changed.push_back(r);
    }
    if (changed.empty()) return nullptr;
    w->parts = changed;
    if (w->chain) {
        if (w->isFresh) w->former = {whole};
        w->parts.insert(w->parts.end(), w->former.begin(), w->former.end());
        w->former = changed;
    }
    w->isFresh = false;
    join(w->parts, whole);
    *passes = (int32_t)w->parts.size();
    w->dc->SetTarget(w->target.Get());
    w->dc->BeginDraw();
    auto context = makeContext(w->dc);
    sd_context_set_transform(context, {w->scale, 0, 0, w->scale, 0, 0});
    // Until the end.
    SetPropW(w->hwnd, L"SDContext", context);
    return context;
}

SDRect sd_window_pass(SDWindow *w, SDContext *context, int32_t pass, SDColor background) {
    if (pass > 0) w->dc->PopAxisAlignedClip();
    auto &part = w->parts[pass];
    w->dc->SetTransform(Matrix3x2F::Identity());
    w->dc->PushAxisAlignedClip(RectF((float)part.left, (float)part.top, (float)part.right, (float)part.bottom), D2D1_ANTIALIAS_MODE_ALIASED);
    w->dc->Clear(ColorF(background.r, background.g, background.b, 1));
    sd_context_set_transform(context, {w->scale, 0, 0, w->scale, 0, 0});
    return {(double)part.left, (double)part.top, double(part.right - part.left), double(part.bottom - part.top)};
}

void sd_window_end(SDWindow *w) {
    auto context = (SDContext *)GetPropW(w->hwnd, L"SDContext");
    RemovePropW(w->hwnd, L"SDContext");
    sd_context_release(context);
    w->dc->PopAxisAlignedClip();
    HRESULT result = w->dc->EndDraw();
    w->dc->SetTarget(nullptr);
    if (result == D2DERR_RECREATE_TARGET) { w->target.Reset(); w->isDirty = true; return; }
    if (w->copy) {
        D2D1_MAPPED_RECT map;
        for (auto &part : w->parts) {
            D2D1_POINT_2U corner = {(UINT32)part.left, (UINT32)part.top};
            D2D1_RECT_U area = {(UINT32)part.left, (UINT32)part.top, (UINT32)part.right, (UINT32)part.bottom};
            if (FAILED(w->copy->CopyFromBitmap(&corner, w->target.Get(), &area))) { w->isFresh = w->isDirty = true; return; }
        }
        if (FAILED(w->copy->Map(D2D1_MAP_OPTIONS_READ, &map))) { w->isFresh = w->isDirty = true; return; }
        HDC dc = GetDC(w->hwnd);
        for (auto &part : w->parts) {
            int width = part.right - part.left, height = part.bottom - part.top;
            BITMAPINFO info = {};
            info.bmiHeader = {sizeof(BITMAPINFOHEADER), (LONG)(map.pitch / 4), -(LONG)height, 1, 32, BI_RGB};
            SetDIBitsToDevice(dc, part.left, part.top, width, height, part.left, 0, 0, height, map.bits + part.top * map.pitch, &info, DIB_RGB_COLORS);
        }
        ReleaseDC(w->hwnd, dc);
        w->copy->Unmap();
        return;
    }
    // One frame at a time, with the screen.
    std::vector<RECT> changed;
    for (auto &part : w->parts) changed.push_back({part.left, part.top, part.right, part.bottom});
    DXGI_PRESENT_PARAMETERS what = {(UINT)changed.size(), changed.data()};
    w->chain->Present1(waitsForScreen ? 1 : 0, 0, &what);
    waitsForScreen = false;
}

SDContext *sd_offscreen_begin(int32_t width, int32_t height, double scale, SDColor background) {
    ComPtr<ID2D1DeviceContext> dc;
    graphics().device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &dc);
    ComPtr<ID2D1Bitmap1> target;
    dc->CreateBitmap(SizeU(width, height), nullptr, 0, BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET, PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96), &target);
    dc->SetTarget(target.Get());
    dc->BeginDraw();
    dc->Clear(ColorF(background.r, background.g, background.b, background.a));
    auto context = makeContext(dc);
    context->width = width;
    context->height = height;
    sd_context_set_transform(context, {scale, 0, 0, scale, 0, 0});
    return context;
}

SDImage *sd_offscreen_end(SDContext *context) {
    auto dc = context->surfaces[0].dc;
    int width = context->width, height = context->height;
    sd_context_release(context);
    dc->EndDraw();
    ComPtr<ID2D1Image> image;
    dc->GetTarget(&image);
    ComPtr<ID2D1Bitmap1> target, copy;
    image.As(&target);
    dc->CreateBitmap(SizeU(width, height), nullptr, 0, BitmapProperties1(D2D1_BITMAP_OPTIONS_CPU_READ | D2D1_BITMAP_OPTIONS_CANNOT_DRAW, PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96), &copy);
    copy->CopyFromBitmap(nullptr, target.Get(), nullptr);
    D2D1_MAPPED_RECT map;
    copy->Map(D2D1_MAP_OPTIONS_READ, &map);
    auto result = sd_image_create(map.bits, width, height, map.pitch);
    copy->Unmap();
    return result;
}

// MARK: Events

static SDEvent mouseEvent(SDWindow *w, int kind, int x, int y, int button) {
    SDEvent e = {};
    e.kind = kind;
    e.x = x / w->scale;
    e.y = y / w->scale;
    e.button = button;
    e.clicks = w->clicks;
    return e;
}

static void track(SDWindow *w, bool isFrame) {
    TRACKMOUSEEVENT t = {sizeof t, (DWORD)(TME_LEAVE | (isFrame ? TME_NONCLIENT : 0)), w->hwnd, 0};
    TrackMouseEvent(&t);
}

static int buttonOf(UINT message) {
    switch (message) {
    case WM_RBUTTONDOWN: case WM_RBUTTONUP: case WM_RBUTTONDBLCLK: return 1;
    case WM_MBUTTONDOWN: case WM_MBUTTONUP: case WM_MBUTTONDBLCLK: return 2;
    default: return 0;
    }
}

static LRESULT hitTest(SDWindow *w, POINT screen) {
    RECT r;
    GetWindowRect(w->hwnd, &r);
    bool isResizable = (GetWindowLongPtrW(w->hwnd, GWL_STYLE) & WS_THICKFRAME) && !IsZoomed(w->hwnd);
    if (isResizable) {
        int edge = (int)(6 * w->scale), side = (int)(8 * w->scale);
        bool top = screen.y < r.top + edge, bottom = screen.y >= r.bottom - side, left = screen.x < r.left + side, right = screen.x >= r.right - side;
        if (top) return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
        if (bottom) return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
        if (left) return HTLEFT;
        if (right) return HTRIGHT;
    }
    POINT p = screen;
    ScreenToClient(w->hwnd, &p);
    switch (w->hit ? w->hit(w->user, p.x / w->scale, p.y / w->scale) : 0) {
    case 1: return HTCAPTION;
    case 2: return HTMINBUTTON;
    case 3: return HTMAXBUTTON;
    case 4: return HTCLOSE;
    default: return HTCLIENT;
    }
}

static LRESULT CALLBACK procedure(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
    auto w = (SDWindow *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if (message == WM_NCCREATE) {
        w = (SDWindow *)((CREATESTRUCTW *)lp)->lpCreateParams;
        w->hwnd = hwnd;
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)w);
    }
    if (!w || !w->handler) return DefWindowProcW(hwnd, message, wp, lp);
    switch (message) {
    case WM_NCCALCSIZE:
        // No title bar: the app draws up to the top. The borders stay, to resize it.
        if (wp && w->style == 0) {
            auto r = &((NCCALCSIZE_PARAMS *)lp)->rgrc[0];
            LONG top = r->top;
            DefWindowProcW(hwnd, message, wp, lp);
            UINT dpi = GetDpiForWindow(hwnd);
            r->top = top + (IsZoomed(hwnd) ? GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi) : 0);
            return 0;
        }
        if (wp) return 0;
        break;
    case WM_NCHITTEST:
        return hitTest(w, {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)});
    case WM_NCMOUSEMOVE: {
        track(w, true);
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &p);
        send(w, mouseEvent(w, SDEventMouseMove, p.x, p.y, 0));
        break;
    }
    case WM_NCMOUSELEAVE: send(w, SDEventMouseExit); break;
    case WM_NCLBUTTONDOWN:
        if (wp == HTMINBUTTON || wp == HTMAXBUTTON || wp == HTCLOSE) return 0;
        break;
    case WM_NCLBUTTONUP:
        if (wp == HTMINBUTTON) { ShowWindow(hwnd, SW_MINIMIZE); return 0; }
        if (wp == HTMAXBUTTON) { ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE); return 0; }
        if (wp == HTCLOSE) { PostMessageW(hwnd, WM_CLOSE, 0, 0); return 0; }
        break;
    case WM_GETMINMAXINFO: {
        auto info = (MINMAXINFO *)lp;
        // Windows would keep it within the screen, even when what is in it needs more.
        info->ptMaxTrackSize = {30000, 30000};
        if (w->minWidth > 0) {
            RECT outer = {0, 0, (LONG)ceil(w->minWidth * w->scale), (LONG)ceil(w->minHeight * w->scale)};
            RECT window, client;
            GetWindowRect(hwnd, &window);
            GetClientRect(hwnd, &client);
            int dx = (window.right - window.left) - client.right, dy = (window.bottom - window.top) - client.bottom;
            if (IsIconic(hwnd) || IsZoomed(hwnd)) dx = dy = 0;
            info->ptMinTrackSize = {outer.right + dx, outer.bottom + dy};
            if (w->maxWidth > 0) info->ptMaxTrackSize.x = (LONG)ceil(w->maxWidth * w->scale) + dx;
            if (w->maxHeight > 0) info->ptMaxTrackSize.y = (LONG)ceil(w->maxHeight * w->scale) + dy;
        }
        return 0;
    }
    case WM_ERASEBKGND: return 1;
    case WM_PAINT:
        ValidateRect(hwnd, nullptr);
        w->isDirty = w->isFresh = true;
        return 0;
    case WM_SIZE:
        if (wp != SIZE_MINIMIZED) {
            if (w->target) makeTarget(w);
            send(w, SDEventResize);
            // At once: what is shown while it's resized would be stretched.
            w->isDirty = false;
            if (IsWindowVisible(hwnd)) send(w, SDEventRender);
        } else send(w, SDEventResize);
        return 0;
    case WM_MOVE: send(w, SDEventMoved); return 0;
    case WM_DPICHANGED: {
        w->scale = HIWORD(wp) / 96.0;
        auto r = (RECT *)lp;
        send(w, SDEventScale);
        SetWindowPos(hwnd, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOZORDER | SWP_NOACTIVATE);
        return 0;
    }
    case WM_ENTERSIZEMOVE: case WM_ENTERMENULOOP: SetTimer(hwnd, 1, 8, nullptr); return 0;
    case WM_EXITSIZEMOVE: case WM_EXITMENULOOP: KillTimer(hwnd, 1); return 0;
    case WM_TIMER:
        runQueue();
        if (modalHandler) modalHandler(); else sd_render();
        return 0;
    case WM_MOUSEMOVE:
        track(w, false);
        send(w, mouseEvent(w, SDEventMouseMove, GET_X_LPARAM(lp), GET_Y_LPARAM(lp), 0));
        return 0;
    case WM_MOUSELEAVE: send(w, SDEventMouseExit); return 0;
    case WM_LBUTTONDOWN: case WM_RBUTTONDOWN: case WM_MBUTTONDOWN: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        DWORD now = GetMessageTime();
        int button = buttonOf(message);
        bool again = button == w->clickButton && now - w->clickTime <= GetDoubleClickTime() && abs(p.x - w->clickPlace.x) <= 4 * w->scale && abs(p.y - w->clickPlace.y) <= 4 * w->scale;
        w->clicks = again ? w->clicks + 1 : 1;
        w->clickTime = now;
        w->clickPlace = p;
        w->clickButton = button;
        SetCapture(hwnd);
        // Windows only gives the keyboard to the windows of the DAW by itself.
        if (w->style == 4) SetFocus(hwnd);
        send(w, mouseEvent(w, SDEventMouseDown, p.x, p.y, button));
        return 0;
    }
    case WM_LBUTTONUP: case WM_RBUTTONUP: case WM_MBUTTONUP:
        if (!(wp & (MK_LBUTTON | MK_RBUTTON | MK_MBUTTON))) ReleaseCapture();
        send(w, mouseEvent(w, SDEventMouseUp, GET_X_LPARAM(lp), GET_Y_LPARAM(lp), buttonOf(message)));
        return 0;
    case WM_CAPTURECHANGED: if ((HWND)lp != hwnd && lp) send(w, SDEventCaptureLost); return 0;
    case WM_MOUSEWHEEL: case WM_MOUSEHWHEEL: {
        POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &p);
        int delta = GET_WHEEL_DELTA_WPARAM(wp);
        auto e = mouseEvent(w, SDEventScroll, p.x, p.y, 0);
        // A wheel goes by whole notches, a touchpad by less.
        e.precise = delta % WHEEL_DELTA != 0;
        double notches = delta / (double)WHEEL_DELTA;
        if (message == WM_MOUSEWHEEL && (GET_KEYSTATE_WPARAM(wp) & MK_CONTROL) && e.precise) {
            e.kind = SDEventMagnify;
            e.dy = notches * 0.25;
        } else if (message == WM_MOUSEWHEEL) e.dy = notches * 48; else e.dx = -notches * 48;
        send(w, e);
        return 0;
    }
    // In a DAW whose windows are dialogs, Esc, Tab and the arrows would never come here. What isn't used goes on to the DAW, below.
    case WM_GETDLGCODE:
        if (w->style == 4) return DLGC_WANTALLKEYS | DLGC_WANTARROWS | DLGC_WANTTAB | DLGC_WANTCHARS;
        break;
    case WM_KEYDOWN: case WM_SYSKEYDOWN: case WM_KEYUP: case WM_SYSKEYUP: {
        SDEvent e = {};
        bool isDown = message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
        e.kind = isDown ? SDEventKeyDown : SDEventKeyUp;
        e.key = (int)wp;
        e.scan = (lp >> 16) & 0xFF;
        e.extended = (lp >> 24) & 1;
        e.repeats = isDown && (lp >> 30) & 1;
        if (wp == VK_SHIFT || wp == VK_CONTROL || wp == VK_MENU || wp == VK_LWIN || wp == VK_RWIN) {
            e.kind = SDEventModifiers;
            send(w, e);
            // Alt alone would take the keyboard to a menu bar that isn't there.
            return wp == VK_LWIN || wp == VK_RWIN ? DefWindowProcW(hwnd, message, wp, lp) : 0;
        }
        // What it types is already behind it: it comes with the key.
        wchar_t typed[16] = {};
        int length = 0;
        MSG next;
        while (PeekMessageW(&next, hwnd, WM_KEYFIRST, WM_KEYLAST, PM_NOREMOVE) && (next.message == WM_CHAR || next.message == WM_DEADCHAR || next.message == WM_SYSCHAR || next.message == WM_SYSDEADCHAR)) {
            PeekMessageW(&next, hwnd, next.message, next.message, PM_REMOVE);
            wchar_t c = (wchar_t)next.wParam;
            if (next.message == WM_CHAR && c >= 32 && c != 127 && length < 15) typed[length++] = c;
        }
        e.text = (const uint16_t *)typed;
        if (send(w, e)) return 0;
        // Alt+F4 and Alt+Space are Windows'.
        if (message == WM_SYSKEYDOWN && (wp == VK_F4 || wp == VK_SPACE)) break;
        // The DAW's: its shortcuts, its transport.
        if (w->style == 4) PostMessageW(GetParent(hwnd), message, wp, lp);
        return 0;
    }
    case WM_CHAR: case WM_SYSCHAR: {
        static wchar_t high = 0;
        wchar_t c = (wchar_t)wp;
        if (IS_HIGH_SURROGATE(c)) { high = c; return 0; }
        wchar_t text[3] = {c, 0, 0};
        if (IS_LOW_SURROGATE(c)) { text[0] = high; text[1] = c; }
        if (c >= 32 && c != 127 && message == WM_CHAR) {
            SDEvent e = {};
            e.kind = SDEventText;
            e.text = (const uint16_t *)text;
            send(w, e);
        }
        return 0;
    }
    case WM_SETCURSOR:
        if (LOWORD(lp) == HTCLIENT) { SetCursor(currentCursor ? currentCursor : LoadCursorW(nullptr, (LPCWSTR)IDC_ARROW)); return TRUE; }
        break;
    case WM_SETFOCUS: if (w->style == 4) send(w, SDEventFocus); return 0;
    case WM_KILLFOCUS: if (w->style == 4) send(w, SDEventBlur); return 0;
    case WM_ACTIVATE: send(w, LOWORD(wp) == WA_INACTIVE ? SDEventBlur : SDEventFocus); return 0;
    case WM_ACTIVATEAPP:
        // Only over the app's own windows: another app in front comes over it.
        if (w->floats) SetWindowPos(hwnd, wp ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        if (wp && w->floats && !w->style) for (auto other : windows) if (other->floats && other->style && IsWindowVisible(other->hwnd)) SetWindowPos(other->hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        send(w, wp ? SDEventAppActivate : SDEventAppDeactivate);
        return 0;
    case WM_MOUSEACTIVATE: if (w->style == 1) return MA_NOACTIVATE; break;
    case WM_CLOSE: send(w, SDEventClose); return 0;
    case WM_SETTINGCHANGE: if (lp && !wcscmp((wchar_t *)lp, L"ImmersiveColorSet")) send(w, SDEventAppearance); return 0;
    case WM_DEVICECHANGE: if (wp == DBT_DEVICEARRIVAL || wp == DBT_DEVICEREMOVECOMPLETE || wp == DBT_DEVNODES_CHANGED) send(w, SDEventDrives); return TRUE;
    }
    return DefWindowProcW(hwnd, message, wp, lp);
}

// MARK: What is in a window but isn't drawn by the app

static LRESULT CALLBACK childProcedure(HWND hwnd, UINT message, WPARAM wp, LPARAM lp) {
    switch (message) {
    case WM_ERASEBKGND: {
        RECT r;
        GetClientRect(hwnd, &r);
        FillRect((HDC)wp, &r, (HBRUSH)GetStockObject(BLACK_BRUSH));
        return 1;
    }
    // The plugin's own window is as large as this one: what gets the keyboard here is for it.
    case WM_SETFOCUS: if (HWND inner = GetWindow(hwnd, GW_CHILD)) SetFocus(inner); return 0;
    }
    return DefWindowProcW(hwnd, message, wp, lp);
}

void *sd_child_create(SDWindow *w, int32_t x, int32_t y, int32_t width, int32_t height) {
    return CreateWindowExW(0, L"SoundiverChild", L"", WS_CHILD | WS_VISIBLE | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, x, y, width, height, w->hwnd, nullptr, self(), nullptr);
}
void sd_child_place(void *child, int32_t x, int32_t y, int32_t width, int32_t height) { SetWindowPos((HWND)child, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE); }
void sd_child_show(void *child, bool isShown) { ShowWindow((HWND)child, isShown ? SW_SHOWNA : SW_HIDE); }
void sd_child_destroy(void *child) { DestroyWindow((HWND)child); }

/// A key pressed in what a plugin has in a window of the app: the app sees it first. Not while text is typed there.
static bool takesForeignKey(const MSG &message) {
    bool isDown = message.message == WM_KEYDOWN || message.message == WM_SYSKEYDOWN;
    if (!isDown && message.message != WM_KEYUP && message.message != WM_SYSKEYUP) return false;
    HWND root = GetAncestor(message.hwnd, GA_ROOT);
    if (!root || root == message.hwnd) return false;
    auto found = std::find_if(windows.begin(), windows.end(), [&](SDWindow *w) { return w->hwnd == root; });
    if (found == windows.end()) return false;
    GUITHREADINFO info = {sizeof info};
    if (GetGUIThreadInfo(GetCurrentThreadId(), &info) && info.hwndCaret) return false;
    SDEvent e = {};
    e.kind = isDown ? SDEventForeignKeyDown : SDEventForeignKeyUp;
    e.key = (int)message.wParam;
    e.scan = (message.lParam >> 16) & 0xFF;
    e.extended = (message.lParam >> 24) & 1;
    e.repeats = isDown && (message.lParam >> 30) & 1;
    return send(*found, e);
}

// MARK: Windows

void sd_initialize(void) {
    QueryPerformanceFrequency(&frequency);
    if (!sd_is_hosted()) SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    useCOM();
    WNDCLASSEXW c = {sizeof c};
    c.lpfnWndProc = procedure;
    c.hInstance = self();
    c.lpszClassName = L"SoundiverWindow";
    c.hIcon = LoadIconW(c.hInstance, MAKEINTRESOURCEW(1));
    c.hCursor = LoadCursorW(nullptr, (LPCWSTR)IDC_ARROW);
    RegisterClassExW(&c);
    c.lpfnWndProc = childProcedure;
    c.lpszClassName = L"SoundiverChild";
    c.hIcon = nullptr;
    RegisterClassExW(&c);
    graphics();
}

static void (*filesOpened)(const uint16_t *files);

static LRESULT CALLBACK openerProcedure(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
    if (message != WM_COPYDATA) return DefWindowProcW(hwnd, message, w, l);
    auto data = (const COPYDATASTRUCT *)l;
    std::wstring files((const wchar_t *)data->lpData, data->cbData / sizeof(wchar_t));
    // The other one waits for the answer: it gets it at once.
    ReplyMessage(TRUE);
    filesOpened((const uint16_t *)files.c_str());
    return TRUE;
}

bool sd_app_hand_over(const uint16_t *name, const uint16_t *files, void (*opened)(const uint16_t *files)) {
    // Never closed: it goes with the app.
    CreateMutexW(nullptr, FALSE, (LPCWSTR)name);
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        // The first one may only be starting: several files opened together start as many apps.
        for (int i = 0; i < 100; i++, Sleep(50)) {
            HWND other = FindWindowExW(HWND_MESSAGE, nullptr, (LPCWSTR)name, nullptr);
            if (!other) continue;
            DWORD process = 0;
            GetWindowThreadProcessId(other, &process);
            AllowSetForegroundWindow(process);
            COPYDATASTRUCT data = {0, (DWORD)(wcslen((LPCWSTR)files) * sizeof(wchar_t)), (void *)files};
            DWORD_PTR answer = 0;
            return SendMessageTimeoutW(other, WM_COPYDATA, 0, (LPARAM)&data, SMTO_ABORTIFHUNG, 10000, &answer) != 0;
        }
        return false;
    }
    filesOpened = opened;
    WNDCLASSEXW c = {sizeof c};
    c.lpfnWndProc = openerProcedure;
    c.hInstance = self();
    c.lpszClassName = (LPCWSTR)name;
    RegisterClassExW(&c);
    CreateWindowExW(0, c.lpszClassName, nullptr, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, c.hInstance, nullptr);
    return false;
}

SDWindow *sd_window_create(const uint16_t *title, SDRect frame, int32_t style, SDWindow *owner, void *user, SDEventHandler handler, SDHitHandler hit) {
    auto w = new SDWindow();
    w->style = style;
    w->user = user;
    w->hit = hit;
    DWORD kind = style == 0 ? WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN : WS_POPUP, more = style == 1 ? WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST : style ? WS_EX_TOOLWINDOW : 0;
    HWND hwnd = CreateWindowExW(more, L"SoundiverWindow", (LPCWSTR)title, kind, CW_USEDEFAULT, CW_USEDEFAULT, 100, 100, owner ? owner->hwnd : nullptr, nullptr, self(), w);
    w->hwnd = hwnd;
    w->scale = owner ? owner->scale : GetDpiForWindow(hwnd) / 96.0;
    w->handler = handler;
    int corners = 2;
    DwmSetWindowAttribute(hwnd, 33, &corners, sizeof corners);
    // The app draws the border of those itself.
    if (style) { COLORREF none = 0xFFFFFFFE; DwmSetWindowAttribute(hwnd, 34, &none, sizeof none); }
    if (style == 0) {
        // Its shadow, without a title bar.
        MARGINS margins = {0, 0, 1, 0};
        DwmExtendFrameIntoClientArea(hwnd, &margins);
        SetWindowPos(hwnd, nullptr, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        w->drop = new DropTarget(w);
        RegisterDragDrop(hwnd, w->drop);
    }
    windows.push_back(w);
    if (frame.width > 0) sd_window_set_frame(w, frame);
    return w;
}

SDWindow *sd_window_create_inside(void *parent, double scale, void *user, SDEventHandler handler, SDHitHandler hit) {
    auto w = new SDWindow();
    w->style = 4;
    w->user = user;
    w->hit = hit;
    w->scale = scale;
    RECT r;
    GetClientRect((HWND)parent, &r);
    w->hwnd = CreateWindowExW(0, L"SoundiverWindow", L"", WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS | WS_TABSTOP, 0, 0, std::max(1L, r.right), std::max(1L, r.bottom), (HWND)parent, nullptr, self(), w);
    w->handler = handler;
    w->drop = new DropTarget(w);
    RegisterDragDrop(w->hwnd, w->drop);
    windows.push_back(w);
    return w;
}
void sd_window_set_size_inside(SDWindow *w, double width, double height, double scale) {
    if (w->scale != scale) { w->scale = scale; send(w, SDEventScale); }
    SetWindowPos(w->hwnd, nullptr, 0, 0, (int)lround(width * scale), (int)lround(height * scale), SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE);
}

void sd_window_destroy(SDWindow *w) {
    windows.erase(std::remove(windows.begin(), windows.end(), w), windows.end());
    w->handler = nullptr;
    if (w->drop) { RevokeDragDrop(w->hwnd); w->drop->Release(); }
    DestroyWindow(w->hwnd);
    delete w;
}

void sd_window_show(SDWindow *w, bool activate) {
    w->isDirty = false;
    w->isFresh = true;
    send(w, SDEventRender);
    // Over the windows of the plug-ins, which float over the app's.
    if (w->style == 4) { ShowWindow(w->hwnd, SW_SHOW); w->isDirty = w->isFresh = true; return; }
    if (w->style > 1) { w->floats = true; SetWindowPos(w->hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE); }
    ShowWindow(w->hwnd, activate ? SW_SHOW : SW_SHOWNOACTIVATE);
    if (activate) SetForegroundWindow(w->hwnd);
    w->isDirty = w->isFresh = true;
}
/// Before the window in front goes: the one of the app that is right under it comes in front, otherwise Windows may choose another app.
static void giveWay(SDWindow *w) {
    if (GetForegroundWindow() != w->hwnd) return;
    for (HWND next = GetWindow(w->hwnd, GW_HWNDNEXT); next; next = GetWindow(next, GW_HWNDNEXT))
        for (auto other : windows) if (other->hwnd == next && other != w && other->style != 1 && IsWindowVisible(next) && !IsIconic(next)) { SetForegroundWindow(next); return; }
}
void sd_window_hide(SDWindow *w) { if (w->floats) giveWay(w); ShowWindow(w->hwnd, SW_HIDE); }
bool sd_window_is_visible(SDWindow *w) { return IsWindowVisible(w->hwnd); }
bool sd_window_is_minimized(SDWindow *w) { return IsIconic(w->hwnd); }
bool sd_window_is_maximized(SDWindow *w) { return IsZoomed(w->hwnd); }
void sd_window_minimize(SDWindow *w) { ShowWindow(w->hwnd, SW_MINIMIZE); }
void sd_window_toggle_maximized(SDWindow *w) { ShowWindow(w->hwnd, IsZoomed(w->hwnd) ? SW_RESTORE : SW_MAXIMIZE); }
void sd_window_activate(SDWindow *w) {
    if (w->style == 4) { SetFocus(w->hwnd); return; }
    if (IsIconic(w->hwnd)) ShowWindow(w->hwnd, SW_RESTORE);
    ShowWindow(w->hwnd, SW_SHOW);
    SetForegroundWindow(w->hwnd);
}
void sd_window_set_enabled(SDWindow *w, bool enabled) { EnableWindow(w->hwnd, enabled); }

/// What of the window isn't its content, in pixels.
static RECT borders(SDWindow *w) {
    RECT outer, inner;
    GetWindowRect(w->hwnd, &outer);
    GetClientRect(w->hwnd, &inner);
    POINT origin = {0, 0};
    ClientToScreen(w->hwnd, &origin);
    return {origin.x - outer.left, origin.y - outer.top, outer.right - origin.x - inner.right, outer.bottom - origin.y - inner.bottom};
}

SDRect sd_window_frame(SDWindow *w) {
    RECT r;
    GetClientRect(w->hwnd, &r);
    POINT origin = {0, 0};
    ClientToScreen(w->hwnd, &origin);
    return {origin.x / w->scale, origin.y / w->scale, r.right / w->scale, r.bottom / w->scale};
}

void sd_window_set_frame(SDWindow *w, SDRect f) {
    RECT b = IsIconic(w->hwnd) ? RECT{0, 0, 0, 0} : borders(w);
    int width = (int)lround(f.width * w->scale), height = (int)lround(f.height * w->scale);
    SetWindowPos(w->hwnd, nullptr, (int)lround(f.x * w->scale) - b.left, (int)lround(f.y * w->scale) - b.top, width + b.left + b.right, height + b.top + b.bottom, SWP_NOZORDER | SWP_NOACTIVATE);
}

void sd_window_set_minimum(SDWindow *w, double width, double height, double maxWidth, double maxHeight) {
    w->minWidth = width;
    w->minHeight = height;
    w->maxWidth = maxWidth;
    w->maxHeight = maxHeight;
}
void sd_window_set_title(SDWindow *w, const uint16_t *title) { SetWindowTextW(w->hwnd, (LPCWSTR)title); }
void sd_window_set_dark(SDWindow *w, bool dark) {
    BOOL on = dark;
    DwmSetWindowAttribute(w->hwnd, 20, &on, sizeof on);
}
double sd_window_scale(SDWindow *w) { return w->scale; }
void *sd_window_handle(SDWindow *w) { return w->hwnd; }
void sd_window_float(SDWindow *w) {
    w->floats = true;
    // An owner that is never shown: no button in the taskbar. One of the app's windows would come in front with it, over the one it was opened from.
    static HWND owner = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", nullptr, WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, self(), nullptr);
    SetWindowLongPtrW(w->hwnd, GWLP_HWNDPARENT, (LONG_PTR)owner);
    SetWindowPos(w->hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}
void sd_window_invalidate(SDWindow *w) { w->isDirty = true; }
void sd_window_drag(SDWindow *w) { ReleaseCapture(); SendMessageW(w->hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0); }
void sd_window_capture(SDWindow *w, bool on) { if (on) SetCapture(w->hwnd); else ReleaseCapture(); }

void sd_window_caret(SDWindow *w, SDRect caret) {
    if (HIMC context = ImmGetContext(w->hwnd)) {
        COMPOSITIONFORM form = {CFS_POINT, {(LONG)(caret.x * w->scale), (LONG)(caret.y * w->scale)}, {}};
        ImmSetCompositionWindow(context, &form);
        ImmReleaseContext(w->hwnd, context);
    }
}

SDRect sd_screen_frame(SDWindow *w) {
    MONITORINFO info = {sizeof info};
    POINT origin = {0, 0};
    HMONITOR monitor = w ? MonitorFromWindow(w->hwnd, MONITOR_DEFAULTTONEAREST) : MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
    GetMonitorInfoW(monitor, &info);
    double scale = w ? w->scale : GetDpiForSystem() / 96.0;
    auto r = info.rcWork;
    return {r.left / scale, r.top / scale, (r.right - r.left) / scale, (r.bottom - r.top) / scale};
}

void sd_cursor_set(int32_t cursor) {
    static const LPCWSTR names[] = {(LPCWSTR)IDC_ARROW, (LPCWSTR)IDC_IBEAM, (LPCWSTR)IDC_HAND, (LPCWSTR)IDC_SIZEWE, (LPCWSTR)IDC_SIZENS, (LPCWSTR)IDC_CROSS, (LPCWSTR)IDC_HAND, (LPCWSTR)IDC_SIZEALL, (LPCWSTR)IDC_NO, (LPCWSTR)IDC_SIZENWSE};
    currentCursor = LoadCursorW(nullptr, names[cursor]);
    SetCursor(currentCursor);
}

void *sd_cursor_create(SDImage *image, int32_t x, int32_t y) {
    BITMAPV5HEADER header = {sizeof header};
    header.bV5Width = image->width;
    header.bV5Height = -image->height;
    header.bV5Planes = 1;
    header.bV5BitCount = 32;
    header.bV5Compression = BI_BITFIELDS;
    header.bV5RedMask = 0xFF0000; header.bV5GreenMask = 0xFF00; header.bV5BlueMask = 0xFF; header.bV5AlphaMask = 0xFF000000;
    void *pixels = nullptr;
    HDC screen = GetDC(nullptr);
    HBITMAP color = CreateDIBSection(screen, (BITMAPINFO *)&header, DIB_RGB_COLORS, &pixels, nullptr, 0);
    ReleaseDC(nullptr, screen);
    if (!color) return nullptr;
    memcpy(pixels, image->pixels.data(), image->pixels.size());
    // Not used with an alpha, but it has to be there.
    std::vector<uint8_t> none((size_t)((image->width + 15) / 16 * 2) * image->height, 0);
    HBITMAP mask = CreateBitmap(image->width, image->height, 1, 1, none.data());
    ICONINFO info = {FALSE, (DWORD)x, (DWORD)y, mask, color};
    HCURSOR cursor = (HCURSOR)CreateIconIndirect(&info);
    DeleteObject(color);
    DeleteObject(mask);
    return cursor;
}
void sd_cursor_show(void *cursor) { currentCursor = (HCURSOR)cursor; SetCursor(currentCursor); }
double sd_system_scale(void) { return GetDpiForSystem() / 96.0; }

bool sd_run_once(double seconds) {
    DWORD wait = seconds > 3600 ? 3600000 : (DWORD)std::max(0.0, ceil(seconds * 1000));
    MsgWaitForMultipleObjectsEx(queue ? 1 : 0, &queue, wait, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    MSG message;
    // In a DAW, its own windows are served too, as while a menu of Windows is open. Not for ever: the screen has to follow.
    for (int i = 0; i < 64 && PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE); i++) {
        if (message.message == WM_QUIT) {
            isQuitting = true;
            // For the loop of the DAW.
            if (sd_is_hosted()) { PostQuitMessage((int)message.wParam); return false; }
        }
        if (takesForeignKey(message)) continue;
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    runQueue();
    return !isQuitting;
}

void sd_quit(void) { isQuitting = true; if (!sd_is_hosted()) PostQuitMessage(0); }

// MARK: In a DAW, whose loop it is

static HWND pump = nullptr;
static void (*hostedTurn)(void) = nullptr;
static int hostedCount = 0;

static LRESULT CALLBACK pumpProcedure(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
    if (message != WM_TIMER) return DefWindowProcW(hwnd, message, w, l);
    ULONGLONG start = GetTickCount64();
    runQueue();
    hostedTurn();
    // The DAW has at least as long for itself before the next one: a loop of its own that empties its messages would never end if one was always waiting.
    if (hostedCount > 0) SetTimer(pump, 1, (UINT)std::max<ULONGLONG>(USER_TIMER_MINIMUM, GetTickCount64() - start), nullptr);
    return 0;
}

void sd_host_start(void (*turn)(void)) {
    hostedCount++;
    hostedTurn = turn;
    if (!pump) {
        // Never unloaded: Swift's threads may still be there once the DAW has let go of it.
        HMODULE module;
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)&windows, &module);
        WNDCLASSEXW c = {sizeof c};
        c.lpfnWndProc = pumpProcedure;
        c.hInstance = self();
        c.lpszClassName = L"SoundiverPump";
        RegisterClassExW(&c);
        pump = CreateWindowExW(0, c.lpszClassName, nullptr, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, c.hInstance, nullptr);
    }
    SetTimer(pump, 1, USER_TIMER_MINIMUM, nullptr);
}
/// With no plug-in left: slowly, for what still has to be let go of.
void sd_host_stop(void) { if (--hostedCount == 0) SetTimer(pump, 1, 500, nullptr); }
double sd_double_click_time(void) { return GetDoubleClickTime() / 1000.0; }

bool sd_system_is_dark(void) {
    DWORD light = 1, size = sizeof light;
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
    return light == 0;
}
