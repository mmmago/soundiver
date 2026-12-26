#include "Internal.h"
#include <filesystem>

using namespace D2D1;

static const wchar_t *mainFamily = L"Segoe UI";
static double mainScale = 1;

struct FontRange { int start, length; SDFont font; };
struct ColorRange { int start, length; SDColor color; };
struct KernRange { int start, length; double points; };

struct SDTextLayout {
    std::wstring text;
    SDFont font;
    double maxWidth;
    int lines, truncation, alignment;
    std::vector<FontRange> fonts;
    std::vector<ColorRange> colors;
    std::vector<DWRITE_TEXT_RANGE> underlines;
    std::vector<KernRange> kerns;
    ComPtr<IDWriteTextLayout> layout;
    SDTextSize size = {};
};

void sd_fonts_load(const uint16_t *folder) {
    auto &g = graphics();
    ComPtr<IDWriteFontSetBuilder1> builder;
    if (FAILED(g.write->CreateFontSetBuilder(&builder))) return;
    int count = 0;
    std::error_code error;
    for (auto &entry : std::filesystem::directory_iterator((const wchar_t *)folder, error)) {
        auto kind = entry.path().extension().wstring();
        if (_wcsicmp(kind.c_str(), L".ttf") && _wcsicmp(kind.c_str(), L".otf")) continue;
        ComPtr<IDWriteFontFile> file;
        if (SUCCEEDED(g.write->CreateFontFileReference(entry.path().c_str(), nullptr, &file)) && SUCCEEDED(builder->AddFontFile(file.Get()))) count++;
    }
    if (count == 0) return;
    ComPtr<IDWriteFontSet> set;
    builder->CreateFontSet(&set);
    ComPtr<IDWriteFontCollection1> fonts;
    if (FAILED(g.write->CreateFontCollectionFromFontSet(set.Get(), &fonts))) return;
    UINT32 index = 0;
    BOOL exists = FALSE;
    for (auto name : {L"Inter", L"Inter Variable"}) {
        fonts->FindFamilyName(name, &index, &exists);
        if (exists) { g.fonts = fonts; mainFamily = name; break; }
    }
}

static const wchar_t *familyOf(const SDFont &font) { return font.monospaced ? L"Consolas" : mainFamily; }
static IDWriteFontCollection *collectionOf(const SDFont &font) { return font.monospaced ? nullptr : graphics().fonts.Get(); }
static DWRITE_FONT_STRETCH stretchOf(const SDFont &font) { return font.width < 95 ? DWRITE_FONT_STRETCH_CONDENSED : DWRITE_FONT_STRETCH_NORMAL; }

SDFontMetrics sd_font_metrics(SDFont font) {
    auto &g = graphics();
    ComPtr<IDWriteFontCollection> fonts = collectionOf(font);
    if (!fonts) g.write->GetSystemFontCollection(&fonts);
    UINT32 index = 0;
    BOOL exists = FALSE;
    fonts->FindFamilyName(familyOf(font), &index, &exists);
    DWRITE_FONT_METRICS m = {1000, 950, 250, 0, 700, 500};
    ComPtr<IDWriteFontFamily> family;
    ComPtr<IDWriteFont> match;
    if (exists && SUCCEEDED(fonts->GetFontFamily(index, &family)) &&
        SUCCEEDED(family->GetFirstMatchingFont((DWRITE_FONT_WEIGHT)font.weight, stretchOf(font), DWRITE_FONT_STYLE_NORMAL, &match))) match->GetMetrics(&m);
    double unit = font.size / m.designUnitsPerEm;
    return {m.ascent * unit, m.descent * unit, (m.ascent + m.descent + m.lineGap) * unit, m.capHeight * unit, m.xHeight * unit};
}

static void applyFont(IDWriteTextLayout *layout, const SDFont &font, DWRITE_TEXT_RANGE range) {
    layout->SetFontCollection(collectionOf(font), range);
    layout->SetFontFamilyName(familyOf(font), range);
    layout->SetFontSize((float)font.size, range);
    layout->SetFontWeight((DWRITE_FONT_WEIGHT)font.weight, range);
    layout->SetFontStretch(stretchOf(font), range);
    layout->SetFontStyle(font.italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL, range);
    if (font.tabularDigits) {
        ComPtr<IDWriteTypography> typography;
        graphics().write->CreateTypography(&typography);
        typography->AddFontFeature({DWRITE_FONT_FEATURE_TAG_TABULAR_FIGURES, 1});
        layout->SetTypography(typography.Get(), range);
    }
}

static ComPtr<IDWriteTextLayout> make(SDTextLayout *t, const std::wstring &text, bool wraps) {
    auto &g = graphics();
    ComPtr<IDWriteTextFormat> format;
    g.write->CreateTextFormat(familyOf(t->font), collectionOf(t->font), (DWRITE_FONT_WEIGHT)t->font.weight, t->font.italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL,
                              stretchOf(t->font), (float)t->font.size, L"en-us", &format);
    if (!format) return nullptr;
    format->SetWordWrapping(wraps ? DWRITE_WORD_WRAPPING_WRAP : DWRITE_WORD_WRAPPING_NO_WRAP);
    ComPtr<IDWriteTextLayout> layout;
    g.write->CreateTextLayout(text.c_str(), (UINT32)text.size(), format.Get(), wraps ? (float)t->maxWidth : 100000, 100000, &layout);
    if (!layout) return nullptr;
    if (t->font.tabularDigits) applyFont(layout.Get(), t->font, {0, (UINT32)text.size()});
    for (auto &r : t->fonts) if (r.start < (int)text.size()) applyFont(layout.Get(), r.font, {(UINT32)r.start, (UINT32)r.length});
    for (auto &r : t->underlines) if (r.startPosition < text.size()) layout->SetUnderline(TRUE, r);
    ComPtr<IDWriteTextLayout1> spaced;
    if (!t->kerns.empty() && SUCCEEDED(layout.As(&spaced)))
        for (auto &r : t->kerns) spaced->SetCharacterSpacing(0, (float)r.points, 0, {(UINT32)r.start, (UINT32)r.length});
    return layout;
}

static void build(SDTextLayout *t) {
    if (t->layout) return;
    bool isLimited = t->maxWidth > 0 && t->maxWidth < 50000, wraps = isLimited && t->lines != 1;
    t->layout = make(t, t->text, wraps);
    if (!t->layout) return;
    DWRITE_TEXT_METRICS m;
    t->layout->GetMetrics(&m);
    auto fits = [&](const DWRITE_TEXT_METRICS &m) { return m.widthIncludingTrailingWhitespace <= t->maxWidth + 0.01 && (t->lines <= 0 || (int)m.lineCount <= t->lines); };
    if (isLimited && !fits(m) && (t->lines > 0) && t->truncation) {
        // The most of the text that fits with "…".
        int low = 0, high = (int)t->text.size();
        std::wstring best = L"…";
        while (low < high) {
            int kept = (low + high + 1) / 2;
            std::wstring cut;
            if (t->truncation == 1) {
                cut = t->text.substr(0, kept);
                while (!cut.empty() && cut.back() == L' ') cut.pop_back();
                cut += L"…";
            } else if (t->truncation == 3) cut = L"…" + t->text.substr(t->text.size() - kept);
            else cut = t->text.substr(0, (kept + 1) / 2) + L"…" + t->text.substr(t->text.size() - kept / 2);
            auto layout = make(t, cut, wraps);
            layout->GetMetrics(&m);
            if (fits(m)) { low = kept; best = cut; t->layout = layout; } else high = kept - 1;
        }
        if (low == 0) t->layout = make(t, best, wraps);
        t->layout->GetMetrics(&m);
    }
    UINT32 count = 0;
    t->layout->GetLineMetrics(nullptr, 0, &count);
    std::vector<DWRITE_LINE_METRICS> lines(count);
    if (count) t->layout->GetLineMetrics(lines.data(), count, &count);
    double last = 0;
    for (UINT32 i = 0; i + 1 < count; i++) last += lines[i].height;
    t->size = {m.widthIncludingTrailingWhitespace, m.height, count ? lines[0].baseline : 0, count ? last + lines[count - 1].baseline : 0, (int)count};
    if (t->alignment) {
        double width = isLimited && count > 1 ? t->maxWidth : ceil(m.widthIncludingTrailingWhitespace);
        // Aligned in the widest line: whoever draws it places that.
        t->layout->SetMaxWidth((float)std::max(1.0, std::min(width, (double)ceil(m.widthIncludingTrailingWhitespace))));
        t->layout->SetTextAlignment(t->alignment == 1 ? DWRITE_TEXT_ALIGNMENT_CENTER : DWRITE_TEXT_ALIGNMENT_TRAILING);
    }
}

SDTextLayout *sd_text_create(const uint16_t *text, int32_t length, SDFont font, double maxWidth, int32_t lines, int32_t truncation, int32_t alignment) {
    auto t = new SDTextLayout();
    t->text.assign((const wchar_t *)text, length);
    t->font = font;
    t->maxWidth = maxWidth;
    t->lines = lines;
    t->truncation = truncation;
    t->alignment = alignment;
    return t;
}
void sd_text_set_font(SDTextLayout *t, int32_t start, int32_t length, SDFont font) { t->fonts.push_back({start, length, font}); t->layout.Reset(); }
void sd_text_set_color(SDTextLayout *t, int32_t start, int32_t length, SDColor color) { t->colors.push_back({start, length, color}); }
void sd_text_set_underline(SDTextLayout *t, int32_t start, int32_t length) { t->underlines.push_back({(UINT32)start, (UINT32)length}); t->layout.Reset(); }
void sd_text_set_kern(SDTextLayout *t, int32_t start, int32_t length, double points) { t->kerns.push_back({start, length, points}); t->layout.Reset(); }
SDTextSize sd_text_size(SDTextLayout *t) { build(t); return t->size; }

SDRect sd_text_caret(SDTextLayout *t, int32_t index) {
    build(t);
    if (!t->layout) return {};
    FLOAT x = 0, y = 0;
    DWRITE_HIT_TEST_METRICS m = {};
    t->layout->HitTestTextPosition(index, FALSE, &x, &y, &m);
    return {x, y, 0, m.height};
}

int32_t sd_text_index(SDTextLayout *t, double x, double y) {
    build(t);
    if (!t->layout) return 0;
    BOOL trailing = FALSE, inside = FALSE;
    DWRITE_HIT_TEST_METRICS m = {};
    t->layout->HitTestPoint((float)x, (float)y, &trailing, &inside, &m);
    return (int32_t)(m.textPosition + (trailing ? m.length : 0));
}

void sd_text_draw(SDContext *context, SDTextLayout *t, double x, double y, SDColor color) {
    build(t);
    if (!t->layout) return;
    auto &state = context->state();
    auto draw = [&](ID2D1DeviceContext *dc, SDColor base, bool usesColors) {
        ComPtr<ID2D1SolidColorBrush> brush;
        dc->CreateSolidColorBrush(ColorF(base.r, base.g, base.b, base.a), &brush);
        std::vector<ComPtr<ID2D1SolidColorBrush>> brushes;
        for (auto &r : t->colors) {
            ComPtr<ID2D1SolidColorBrush> one;
            if (usesColors) dc->CreateSolidColorBrush(ColorF(r.color.r, r.color.g, r.color.b, r.color.a), &one);
            t->layout->SetDrawingEffect(one.Get(), {(UINT32)r.start, (UINT32)r.length});
            brushes.push_back(one);
        }
        dc->DrawTextLayout(Point2F((float)x, (float)y), t->layout.Get(), brush.Get(), D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
    };
    if (state.shadow.a > 0) {
        // Its shadow, by a layer.
        SDColor shadow = state.shadow;
        sd_context_begin_layer(context, 1, 0);
        draw(context->dc(), color, true);
        sd_context_end_layer(context);
        (void)shadow;
    } else if (state.blend == 3) {
        sd_context_begin_layer(context, 1, 3);
        draw(context->dc(), color, true);
        sd_context_end_layer(context);
    } else draw(context->dc(), color, true);
}

void sd_text_release(SDTextLayout *layout) { delete layout; }
