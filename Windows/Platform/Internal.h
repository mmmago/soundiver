#pragma once
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <windowsx.h>
#include <d2d1_3.h>
#include <d2d1effects.h>
#include <d3d11.h>
#include <dwrite_3.h>
#include <dxgi1_3.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <algorithm>
#include <cmath>
#include <map>
#include <mutex>
#include <string>
#include <vector>
#include "include/SDPlatform.h"

using Microsoft::WRL::ComPtr;

/// What draws, for the whole app: made once.
struct Graphics {
    ComPtr<ID2D1Factory1> factory;
    ComPtr<ID3D11Device> d3d;
    ComPtr<ID2D1Device> device;
    ComPtr<IDWriteFactory5> write;
    ComPtr<IDWriteFontCollection> fonts;
    ComPtr<IWICImagingFactory> wic;
    /// Made for pictures and for what is measured.
    ComPtr<ID2D1DeviceContext> recorder;
    /// Drawn by the processor, and shown without any 3D driver: for those that don't work.
    bool isSoftware = false;
};
Graphics &graphics();
/// COM, on this thread.
void useCOM();

struct SDImage {
    LONG count = 1;
    int width = 0, height = 0;
    std::vector<uint8_t> pixels;
    std::mutex lock;
    /// On the graphics card, for the windows.
    ComPtr<ID2D1Bitmap1> bitmap;
};

struct SDPicture { ComPtr<ID2D1CommandList> list; };

struct Clip {
    bool isRect;
    D2D1_RECT_F rect;
    ComPtr<ID2D1Geometry> path;
    D2D1_MATRIX_3X2_F transform;
};

struct State {
    D2D1_MATRIX_3X2_F transform = D2D1::Matrix3x2F::Identity();
    std::vector<Clip> clips;
    int blend = 0;
    D2D1_POINT_2F shadowOffset = {0, 0};
    float shadowBlur = 0;
    SDColor shadow = {0, 0, 0, 0};
};

/// What is drawn on: the context's own target, or a layer to be blended into the one under it.
struct Surface {
    ComPtr<ID2D1DeviceContext> dc;
    ComPtr<ID2D1CommandList> list;
    int blend = 0;
    float alpha = 1;
    size_t states = 0;
    /// Where the clips of this surface start.
    size_t firstState = 0;
    bool isPushed = false;
};

struct SDContext {
    std::vector<Surface> surfaces;
    std::vector<State> states;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IWICBitmap> bitmap;
    void *pixels = nullptr;
    int width = 0, height = 0, stride = 0;
    bool isBitmap = false;
    /// Something may have been drawn since `pixels` were last read. Otherwise they may be the app's own, written straight there: they stay.
    bool isTouched = false;
    ComPtr<ID2D1RenderTarget> bitmapTarget;

    ID2D1DeviceContext *dc() { isTouched = true; return surfaces.back().dc.Get(); }
    State &state() { return states.back(); }
};
SDContext *makeContext(ComPtr<ID2D1DeviceContext> dc);
