#include "Internal.h"

using namespace D2D1;

static D2D1_COLOR_F colorOf(SDColor c) { return ColorF(c.r, c.g, c.b, c.a); }
static D2D1_RECT_F rectOf(SDRect r) { return RectF((float)r.x, (float)r.y, (float)(r.x + r.width), (float)(r.y + r.height)); }
static D2D1_POINT_2F pointOf(SDPoint p) { return Point2F((float)p.x, (float)p.y); }

/// The thread that starts the app, whose windows, dialogs and drags need COM's single-threaded kind, whatever asks for COM first.
static const DWORD mainThread = GetCurrentThreadId();

void useCOM() {
    thread_local struct Use {
        HRESULT result = GetCurrentThreadId() == mainThread ? OleInitialize(nullptr) : CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        // The main thread's stays until the app is over.
        ~Use() { if (SUCCEEDED(result) && GetCurrentThreadId() != mainThread) CoUninitialize(); }
    } use;
}

Graphics &graphics() {
    static Graphics shared = [] {
        useCOM();
        Graphics g;
        D2D1_FACTORY_OPTIONS options = {};
        D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, __uuidof(ID2D1Factory1), &options, (void **)g.factory.GetAddressOf());
        UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        g.isSoftware = GetEnvironmentVariableW(L"SOUNDIVER_SOFTWARE", nullptr, 0) > 0;
        for (auto type : {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP}) {
            if (type == D3D_DRIVER_TYPE_HARDWARE && g.isSoftware) continue;
            if (FAILED(D3D11CreateDevice(nullptr, type, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION, &g.d3d, nullptr, nullptr))) continue;
            ComPtr<IDXGIDevice> dxgi;
            g.d3d.As(&dxgi);
            if (SUCCEEDED(g.factory->CreateDevice(dxgi.Get(), &g.device))) break;
            g.d3d.Reset();
        }
        if (g.device) g.device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &g.recorder);
        DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory5), (IUnknown **)g.write.GetAddressOf());
        CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&g.wic));
        return g;
    }();
    return shared;
}

// MARK: Contexts

SDContext *makeContext(ComPtr<ID2D1DeviceContext> dc) {
    auto context = new SDContext();
    dc->SetUnitMode(D2D1_UNIT_MODE_DIPS);
    dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    dc->CreateSolidColorBrush(ColorF(0, 0, 0, 1), &context->brush);
    Surface surface;
    surface.dc = dc;
    context->surfaces.push_back(surface);
    context->states.push_back(State());
    return context;
}

static void push(ID2D1DeviceContext *dc, const Clip &clip) {
    if (clip.isRect) {
        dc->SetTransform(clip.transform);
        dc->PushAxisAlignedClip(clip.rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    } else {
        dc->SetTransform(Matrix3x2F::Identity());
        dc->PushLayer(LayerParameters1(InfiniteRect(), clip.path.Get(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, clip.transform, 1, nullptr, D2D1_LAYER_OPTIONS1_NONE), nullptr);
    }
}

static void pop(ID2D1DeviceContext *dc, const Clip &clip) {
    if (clip.isRect) dc->PopAxisAlignedClip(); else dc->PopLayer();
}

static void applyState(SDContext *context) {
    auto dc = context->dc();
    dc->SetTransform(context->state().transform);
    int blend = context->state().blend;
    dc->SetPrimitiveBlend(blend == 1 ? D2D1_PRIMITIVE_BLEND_ADD : blend == 2 ? D2D1_PRIMITIVE_BLEND_COPY : D2D1_PRIMITIVE_BLEND_SOURCE_OVER);
}

SDContext *sd_bitmap_context_create(void *pixels, int32_t width, int32_t height, int32_t stride) {
    useCOM();
    auto &g = graphics();
    ComPtr<IWICBitmap> bitmap;
    if (FAILED(g.wic->CreateBitmap(width, height, GUID_WICPixelFormat32bppPBGRA, WICBitmapCacheOnLoad, &bitmap))) return nullptr;
    {
        ComPtr<IWICBitmapLock> lock;
        WICRect all = {0, 0, width, height};
        bitmap->Lock(&all, WICBitmapLockWrite, &lock);
        UINT size = 0, row = 0;
        BYTE *data = nullptr;
        lock->GetStride(&row);
        lock->GetDataPointer(&size, &data);
        for (int y = 0; y < height; y++) memcpy(data + y * row, (uint8_t *)pixels + y * stride, width * 4);
    }
    ComPtr<ID2D1RenderTarget> target;
    auto properties = RenderTargetProperties(D2D1_RENDER_TARGET_TYPE_SOFTWARE, PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    if (FAILED(g.factory->CreateWicBitmapRenderTarget(bitmap.Get(), properties, &target))) return nullptr;
    ComPtr<ID2D1DeviceContext> dc;
    if (FAILED(target.As(&dc))) return nullptr;
    dc->BeginDraw();
    auto context = makeContext(dc);
    context->bitmapTarget = target;
    context->bitmap = bitmap;
    context->pixels = pixels;
    context->width = width;
    context->height = height;
    context->stride = stride;
    context->isBitmap = true;
    return context;
}

void sd_context_flush(SDContext *context) {
    if (!context->isBitmap || !context->isTouched || context->surfaces.size() != 1) return;
    auto dc = context->dc();
    // Its clips go while the pixels are read, then come back.
    for (size_t s = context->states.size(); s-- > 0;)
        for (size_t c = context->states[s].clips.size(); c-- > 0;) pop(dc, context->states[s].clips[c]);
    dc->EndDraw();
    {
        ComPtr<IWICBitmapLock> lock;
        WICRect all = {0, 0, context->width, context->height};
        if (SUCCEEDED(context->bitmap->Lock(&all, WICBitmapLockRead, &lock))) {
            UINT size = 0, row = 0;
            BYTE *data = nullptr;
            lock->GetStride(&row);
            lock->GetDataPointer(&size, &data);
            for (int y = 0; y < context->height; y++) memcpy((uint8_t *)context->pixels + y * context->stride, data + y * row, context->width * 4);
        }
    }
    dc->BeginDraw();
    for (auto &state : context->states)
        for (auto &clip : state.clips) push(dc, clip);
    applyState(context);
    context->isTouched = false;
}

void sd_context_release(SDContext *context) {
    if (!context) return;
    while (context->surfaces.size() > 1) sd_context_end_layer(context);
    auto dc = context->dc();
    for (size_t s = context->states.size(); s-- > 0;)
        for (size_t c = context->states[s].clips.size(); c-- > 0;) pop(dc, context->states[s].clips[c]);
    if (context->isBitmap) dc->EndDraw();
    delete context;
}

SDContext *sd_picture_begin(void) {
    auto &g = graphics();
    ComPtr<ID2D1DeviceContext> dc;
    if (FAILED(g.device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &dc))) return nullptr;
    ComPtr<ID2D1CommandList> list;
    dc->CreateCommandList(&list);
    dc->SetTarget(list.Get());
    dc->BeginDraw();
    auto context = makeContext(dc);
    context->surfaces[0].list = list;
    return context;
}

SDPicture *sd_picture_end(SDContext *context) {
    auto dc = context->surfaces[0].dc;
    auto list = context->surfaces[0].list;
    sd_context_release(context);
    dc->EndDraw();
    dc->SetTarget(nullptr);
    list->Close();
    return new SDPicture{list};
}

void sd_picture_release(SDPicture *picture) { delete picture; }

void sd_context_save(SDContext *context) {
    State next = context->state();
    next.clips.clear();
    context->states.push_back(next);
}

void sd_context_restore(SDContext *context) {
    if (context->states.size() <= 1 || context->states.size() <= context->surfaces.back().firstState) return;
    auto dc = context->dc();
    for (size_t c = context->state().clips.size(); c-- > 0;) pop(dc, context->state().clips[c]);
    context->states.pop_back();
    applyState(context);
}

SDTransform sd_context_transform(SDContext *context) {
    auto &t = context->state().transform;
    return {t._11, t._12, t._21, t._22, t._31, t._32};
}

void sd_context_set_transform(SDContext *context, SDTransform t) {
    context->state().transform = Matrix3x2F((float)t.a, (float)t.b, (float)t.c, (float)t.d, (float)t.tx, (float)t.ty);
    context->dc()->SetTransform(context->state().transform);
}

static ComPtr<ID2D1Geometry> geometryOf(const SDPathElement *path, int32_t count, bool evenOdd) {
    ComPtr<ID2D1PathGeometry> geometry;
    graphics().factory->CreatePathGeometry(&geometry);
    ComPtr<ID2D1GeometrySink> sink;
    geometry->Open(&sink);
    sink->SetFillMode(evenOdd ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
    bool isOpen = false;
    D2D1_POINT_2F start = {0, 0};
    for (int i = 0; i < count; i++) {
        auto &e = path[i];
        if (e.verb == 0) {
            if (isOpen) sink->EndFigure(D2D1_FIGURE_END_OPEN);
            start = pointOf(e.points[0]);
            sink->BeginFigure(start, D2D1_FIGURE_BEGIN_FILLED);
            isOpen = true;
        } else if (e.verb == 3) {
            if (isOpen) sink->EndFigure(D2D1_FIGURE_END_CLOSED);
            isOpen = false;
        } else {
            if (!isOpen) { sink->BeginFigure(start, D2D1_FIGURE_BEGIN_FILLED); isOpen = true; }
            if (e.verb == 1) sink->AddLine(pointOf(e.points[0]));
            else sink->AddBezier(BezierSegment(pointOf(e.points[0]), pointOf(e.points[1]), pointOf(e.points[2])));
        }
    }
    if (isOpen) sink->EndFigure(D2D1_FIGURE_END_OPEN);
    sink->Close();
    return geometry;
}

void sd_context_clip_rect(SDContext *context, SDRect rect) {
    auto t = context->state().transform;
    Clip clip;
    clip.transform = t;
    clip.isRect = (t._12 == 0 && t._21 == 0) || (t._11 == 0 && t._22 == 0);
    clip.rect = rectOf(rect);
    if (!clip.isRect) {
        ComPtr<ID2D1RectangleGeometry> geometry;
        graphics().factory->CreateRectangleGeometry(clip.rect, &geometry);
        clip.path = geometry;
    }
    push(context->dc(), clip);
    context->state().clips.push_back(clip);
    applyState(context);
}

void sd_context_clip_path(SDContext *context, const SDPathElement *path, int32_t count, bool evenOdd) {
    Clip clip;
    clip.isRect = false;
    clip.transform = context->state().transform;
    clip.path = geometryOf(path, count, evenOdd);
    push(context->dc(), clip);
    context->state().clips.push_back(clip);
    applyState(context);
}

static ComPtr<ID2D1DeviceContext> sideContext(SDContext *context, ComPtr<ID2D1CommandList> &list) {
    ComPtr<ID2D1Device> device;
    context->dc()->GetDevice(&device);
    ComPtr<ID2D1DeviceContext> dc;
    device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &dc);
    dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    dc->CreateCommandList(&list);
    dc->SetTarget(list.Get());
    dc->BeginDraw();
    return dc;
}

static D2D1_COMPOSITE_MODE compositeOf(int blend) {
    return blend == 1 ? D2D1_COMPOSITE_MODE_PLUS : blend == 2 ? D2D1_COMPOSITE_MODE_SOURCE_COPY : blend == 3 ? D2D1_COMPOSITE_MODE_DESTINATION_OUT : D2D1_COMPOSITE_MODE_SOURCE_OVER;
}

/// What the shadow of an image is, drawn under it.
static void drawShadow(SDContext *context, ID2D1Image *image) {
    auto &state = context->state();
    auto dc = context->dc();
    ComPtr<ID2D1Effect> effect;
    if (FAILED(dc->CreateEffect(CLSID_D2D1Shadow, &effect))) return;
    effect->SetInput(0, image);
    effect->SetValue(D2D1_SHADOW_PROP_BLUR_STANDARD_DEVIATION, std::max(0.0f, state.shadowBlur / 2));
    effect->SetValue(D2D1_SHADOW_PROP_COLOR, Vector4F(state.shadow.r, state.shadow.g, state.shadow.b, state.shadow.a));
    dc->SetTransform(Matrix3x2F::Identity());
    dc->DrawImage(effect.Get(), state.shadowOffset);
    dc->SetTransform(state.transform);
}

/// Draws with the blend and the shadow of the state.
template <typename Draw> static void drawing(SDContext *context, Draw draw) {
    auto &state = context->state();
    bool hasShadow = state.shadow.a > 0, erases = state.blend == 3;
    if (!hasShadow && !erases) {
        draw(context->dc(), context->brush.Get());
        return;
    }
    ComPtr<ID2D1CommandList> list;
    auto side = sideContext(context, list);
    side->SetTransform(state.transform);
    ComPtr<ID2D1SolidColorBrush> brush;
    side->CreateSolidColorBrush(ColorF(0, 0, 0, 1), &brush);
    draw(side.Get(), brush.Get());
    side->EndDraw();
    side->SetTarget(nullptr);
    list->Close();
    if (hasShadow) drawShadow(context, list.Get());
    if (erases) {
        auto dc = context->dc();
        dc->SetTransform(Matrix3x2F::Identity());
        dc->DrawImage(list.Get(), D2D1_INTERPOLATION_MODE_LINEAR, compositeOf(3));
        dc->SetTransform(state.transform);
    } else {
        draw(context->dc(), context->brush.Get());
    }
}

void sd_context_begin_layer(SDContext *context, float alpha, int32_t blend) {
    Surface surface;
    surface.blend = blend;
    surface.alpha = alpha;
    // Its shadow is that of the whole layer: what is in it has none.
    bool hasShadow = context->state().shadow.a > 0;
    sd_context_save(context);
    surface.firstState = context->states.size();
    if (blend == 0 && !hasShadow) {
        surface.dc = context->surfaces.back().dc;
        surface.isPushed = true;
        surface.dc->SetTransform(Matrix3x2F::Identity());
        surface.dc->PushLayer(LayerParameters1(InfiniteRect(), nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, IdentityMatrix(), alpha, nullptr, D2D1_LAYER_OPTIONS1_NONE), nullptr);
    } else {
        surface.dc = sideContext(context, surface.list);
    }
    context->surfaces.push_back(surface);
    context->state().blend = 0;
    context->state().shadow.a = 0;
    applyState(context);
}

void sd_context_end_layer(SDContext *context) {
    if (context->surfaces.size() <= 1) return;
    while (context->states.size() > context->surfaces.back().firstState) sd_context_restore(context);
    Surface surface = context->surfaces.back();
    // The state of the layer itself.
    for (size_t c = context->state().clips.size(); c-- > 0;) pop(surface.dc.Get(), context->state().clips[c]);
    context->states.pop_back();
    context->surfaces.pop_back();
    if (surface.isPushed) {
        surface.dc->PopLayer();
    } else {
        surface.dc->EndDraw();
        surface.dc->SetTarget(nullptr);
        surface.list->Close();
        auto dc = context->dc();
        dc->SetTransform(Matrix3x2F::Identity());
        if (surface.alpha < 1) dc->PushLayer(LayerParameters1(InfiniteRect(), nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, IdentityMatrix(), surface.alpha, nullptr, D2D1_LAYER_OPTIONS1_NONE), nullptr);
        if (context->state().shadow.a > 0) drawShadow(context, surface.list.Get());
        dc->SetTransform(Matrix3x2F::Identity());
        dc->DrawImage(surface.list.Get(), D2D1_INTERPOLATION_MODE_LINEAR, compositeOf(surface.blend));
        if (surface.alpha < 1) dc->PopLayer();
    }
    applyState(context);
}

void sd_context_set_blend(SDContext *context, int32_t blend) {
    context->state().blend = blend;
    applyState(context);
}

void sd_context_set_shadow(SDContext *context, double dx, double dy, double blur, SDColor color) {
    auto &state = context->state();
    state.shadowOffset = Point2F((float)dx, (float)dy);
    state.shadowBlur = (float)blur;
    state.shadow = color;
}

void sd_context_clear(SDContext *context, SDRect rect) {
    auto dc = context->dc();
    dc->PushAxisAlignedClip(rectOf(rect), D2D1_ANTIALIAS_MODE_ALIASED);
    dc->Clear(ColorF(0, 0, 0, 0));
    dc->PopAxisAlignedClip();
}

void sd_context_set_antialias(SDContext *context, bool on) {
    context->dc()->SetAntialiasMode(on ? D2D1_ANTIALIAS_MODE_PER_PRIMITIVE : D2D1_ANTIALIAS_MODE_ALIASED);
}

// MARK: Shapes

void sd_fill_rect(SDContext *context, SDRect rect, SDColor color) { sd_fill_rects(context, &rect, 1, color); }

void sd_fill_rects(SDContext *context, const SDRect *rects, int32_t count, SDColor color) {
    if (count == 0) return;
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *brush) {
        brush->SetColor(colorOf(color));
        for (int i = 0; i < count; i++) dc->FillRectangle(rectOf(rects[i]), brush);
    });
}

void sd_fill_path(SDContext *context, const SDPathElement *path, int32_t count, bool evenOdd, SDColor color) {
    if (count == 0) return;
    auto geometry = geometryOf(path, count, evenOdd);
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *brush) {
        brush->SetColor(colorOf(color));
        dc->FillGeometry(geometry.Get(), brush);
    });
}

void sd_stroke_path(SDContext *context, const SDPathElement *path, int32_t count, double width, int32_t cap, int32_t join, const double *dashes, int32_t dashCount, double phase, SDColor color) {
    if (count == 0) return;
    auto geometry = geometryOf(path, count, false);
    ComPtr<ID2D1StrokeStyle> style;
    if (cap || join || dashCount) {
        auto caps = cap == 1 ? D2D1_CAP_STYLE_ROUND : cap == 2 ? D2D1_CAP_STYLE_SQUARE : D2D1_CAP_STYLE_FLAT;
        auto joins = join == 1 ? D2D1_LINE_JOIN_ROUND : join == 2 ? D2D1_LINE_JOIN_BEVEL : D2D1_LINE_JOIN_MITER;
        std::vector<float> lengths;
        // Direct2D counts them in widths of the line.
        for (int i = 0; i < dashCount; i++) lengths.push_back((float)(dashes[i] / std::max(width, 0.001)));
        if (lengths.size() % 2) { auto again = lengths; lengths.insert(lengths.end(), again.begin(), again.end()); }
        graphics().factory->CreateStrokeStyle(StrokeStyleProperties(caps, caps, caps, joins, 10, lengths.empty() ? D2D1_DASH_STYLE_SOLID : D2D1_DASH_STYLE_CUSTOM, (float)(phase / std::max(width, 0.001))),
                                              lengths.data(), (UINT32)lengths.size(), &style);
    }
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *brush) {
        brush->SetColor(colorOf(color));
        dc->DrawGeometry(geometry.Get(), brush, (float)width, style.Get());
    });
}

static ComPtr<ID2D1GradientStopCollection> stopsOf(ID2D1DeviceContext *dc, const SDStop *stops, int32_t count) {
    std::vector<D2D1_GRADIENT_STOP> list;
    for (int i = 0; i < count; i++) list.push_back({stops[i].place, colorOf(stops[i].color)});
    ComPtr<ID2D1GradientStopCollection> collection;
    dc->CreateGradientStopCollection(list.data(), (UINT32)list.size(), D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP, &collection);
    return collection;
}

static void fillWith(ID2D1DeviceContext *dc, ID2D1Brush *brush, ID2D1Geometry *geometry) {
    if (geometry) { dc->FillGeometry(geometry, brush); return; }
    D2D1_MATRIX_3X2_F t;
    dc->GetTransform(&t);
    dc->FillRectangle(RectF(-20000, -20000, 20000, 20000), brush);
}

void sd_fill_linear(SDContext *context, const SDPathElement *path, int32_t count, SDPoint from, SDPoint to, const SDStop *stops, int32_t stopCount) {
    auto geometry = path ? geometryOf(path, count, false) : nullptr;
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *) {
        ComPtr<ID2D1LinearGradientBrush> brush;
        dc->CreateLinearGradientBrush(LinearGradientBrushProperties(pointOf(from), pointOf(to)), stopsOf(dc, stops, stopCount).Get(), &brush);
        if (brush) fillWith(dc, brush.Get(), geometry.Get());
    });
}

void sd_fill_radial(SDContext *context, const SDPathElement *path, int32_t count, SDPoint center, double radius, const SDStop *stops, int32_t stopCount) {
    auto geometry = path ? geometryOf(path, count, false) : nullptr;
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *) {
        ComPtr<ID2D1RadialGradientBrush> brush;
        dc->CreateRadialGradientBrush(RadialGradientBrushProperties(pointOf(center), Point2F(0, 0), (float)radius, (float)radius), stopsOf(dc, stops, stopCount).Get(), &brush);
        if (brush) fillWith(dc, brush.Get(), geometry.Get());
    });
}

// MARK: Images

static ComPtr<ID2D1Bitmap1> bitmapOf(SDImage *image, SDContext *context, ID2D1DeviceContext *dc) {
    std::lock_guard<std::mutex> guard(image->lock);
    if (!context->isBitmap && image->bitmap) return image->bitmap;
    ComPtr<ID2D1Bitmap1> bitmap;
    dc->CreateBitmap(SizeU(image->width, image->height), image->pixels.data(), image->width * 4,
                     BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE, PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96), &bitmap);
    if (!context->isBitmap) image->bitmap = bitmap;
    return bitmap;
}

void sd_draw_image(SDContext *context, SDImage *image, SDRect source, SDRect target, float alpha, int32_t interpolation) {
    if (!image || image->width == 0) return;
    drawing(context, [&](ID2D1DeviceContext *dc, ID2D1SolidColorBrush *) {
        auto bitmap = bitmapOf(image, context, dc);
        if (!bitmap) return;
        auto to = rectOf(target), from = rectOf(source);
        dc->DrawBitmap(bitmap.Get(), &to, alpha, interpolation == 0 ? D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR : interpolation == 1 ? D2D1_INTERPOLATION_MODE_LINEAR : D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC, &from, nullptr);
    });
}

void sd_draw_picture(SDContext *context, SDPicture *picture) {
    if (picture) context->dc()->DrawImage(picture->list.Get(), D2D1_INTERPOLATION_MODE_LINEAR);
}

SDImage *sd_image_create(const void *pixels, int32_t width, int32_t height, int32_t stride) {
    auto image = new SDImage();
    image->width = width;
    image->height = height;
    image->pixels.resize((size_t)width * height * 4);
    if (pixels) for (int y = 0; y < height; y++) memcpy(image->pixels.data() + (size_t)y * width * 4, (const uint8_t *)pixels + (size_t)y * stride, (size_t)width * 4);
    return image;
}

SDImage *sd_image_create_rgba(const void *pixels, int32_t width, int32_t height, int32_t stride) {
    auto image = new SDImage();
    image->width = width;
    image->height = height;
    image->pixels.resize((size_t)width * height * 4);
    for (int y = 0; y < height; y++) {
        auto from = (const uint32_t *)((const uint8_t *)pixels + (size_t)y * stride);
        auto to = (uint32_t *)(image->pixels.data() + (size_t)y * width * 4);
        for (int x = 0; x < width; x++) to[x] = (from[x] & 0xFF00FF00) | (from[x] & 0xFF) << 16 | (from[x] >> 16 & 0xFF);
    }
    return image;
}

SDImage *sd_image_decode(const void *bytes, int64_t length) {
    useCOM();
    auto &g = graphics();
    ComPtr<IWICStream> stream;
    if (FAILED(g.wic->CreateStream(&stream)) || FAILED(stream->InitializeFromMemory((BYTE *)bytes, (DWORD)length))) return nullptr;
    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(g.wic->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder))) return nullptr;
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(decoder->GetFrame(0, &frame))) return nullptr;
    ComPtr<IWICBitmapSource> source;
    if (FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppPBGRA, frame.Get(), &source))) return nullptr;
    UINT width = 0, height = 0;
    source->GetSize(&width, &height);
    auto image = sd_image_create(nullptr, width, height, width * 4);
    source->CopyPixels(nullptr, width * 4, (UINT)image->pixels.size(), image->pixels.data());
    return image;
}

void sd_image_size(SDImage *image, int32_t *width, int32_t *height) { *width = image->width; *height = image->height; }
const void *sd_image_pixels(SDImage *image, int32_t *stride) { *stride = image->width * 4; return image->pixels.data(); }
void sd_image_retain(SDImage *image) { InterlockedIncrement(&image->count); }
void sd_image_release(SDImage *image) { if (image && InterlockedDecrement(&image->count) == 0) delete image; }

bool sd_image_write_png(SDImage *image, const uint16_t *path) {
    useCOM();
    auto &g = graphics();
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    g.wic->CreateStream(&stream);
    if (FAILED(stream->InitializeFromFilename((LPCWSTR)path, GENERIC_WRITE))) return false;
    g.wic->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder);
    encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache);
    encoder->CreateNewFrame(&frame, nullptr);
    frame->Initialize(nullptr);
    ComPtr<IWICBitmap> bitmap;
    g.wic->CreateBitmapFromMemory(image->width, image->height, GUID_WICPixelFormat32bppPBGRA, image->width * 4, (UINT)image->pixels.size(), image->pixels.data(), &bitmap);
    return SUCCEEDED(frame->WriteSource(bitmap.Get(), nullptr)) && SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
}

SDRect sd_visible_rect(SDContext *context) {
    auto inverse = *D2D1::Matrix3x2F::ReinterpretBaseType(&context->state().transform);
    D2D1_RECT_F seen;
    // In pixels, whatever the transform: brought back to its space.
    auto dc = context->dc();
    D2D1_MATRIX_3X2_F now;
    dc->GetTransform(&now);
    dc->SetTransform(D2D1::Matrix3x2F::Identity());
    auto size = dc->GetSize();
    seen = D2D1::RectF(0, 0, size.width, size.height);
    dc->SetTransform(now);
    for (auto &clip : context->state().clips) {
        if (!clip.isRect) continue;
        auto t = D2D1::Matrix3x2F::ReinterpretBaseType(&clip.transform);
        auto a = t->TransformPoint({clip.rect.left, clip.rect.top}), b = t->TransformPoint({clip.rect.right, clip.rect.bottom});
        seen.left = std::max(seen.left, std::min(a.x, b.x)); seen.right = std::min(seen.right, std::max(a.x, b.x));
        seen.top = std::max(seen.top, std::min(a.y, b.y)); seen.bottom = std::min(seen.bottom, std::max(a.y, b.y));
    }
    if (!inverse.Invert()) return {0, 0, 0, 0};
    D2D1_POINT_2F corners[4] = {{seen.left, seen.top}, {seen.right, seen.top}, {seen.left, seen.bottom}, {seen.right, seen.bottom}};
    float x0 = 1e9f, y0 = 1e9f, x1 = -1e9f, y1 = -1e9f;
    for (auto &c : corners) { auto p = inverse.TransformPoint(c); x0 = std::min(x0, p.x); x1 = std::max(x1, p.x); y0 = std::min(y0, p.y); y1 = std::max(y1, p.y); }
    return {x0, y0, std::max(0.0, double(x1 - x0)), std::max(0.0, double(y1 - y0))};
}
