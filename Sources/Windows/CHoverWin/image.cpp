#define NOMINMAX
#include <windows.h>
#include <dwmapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "image.h"

using Microsoft::WRL::ComPtr;

namespace {

struct Com {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  ~Com() {
    if (SUCCEEDED(hr)) CoUninitialize();
  }
};

ComPtr<IWICImagingFactory> factory() {
  ComPtr<IWICImagingFactory> f;
  CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&f));
  return f;
}

/// More than any screen: a small file that claims to be huge is refused.
constexpr UINT kMost = 20000;
constexpr uint64_t kMostPixels = 200'000'000;

}  // namespace

void hv_image_free(void *data) { free(data); }

bool hv_image_decode(const uint8_t *data, int32_t size, int32_t side, uint8_t **pixels, int32_t *width, int32_t *height) {
  *pixels = nullptr;
  if (!data || size <= 0) return false;
  Com com;
  auto f = factory();
  if (!f) return false;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(f->CreateStream(&stream)) || FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(data), size)) ||
      FAILED(f->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) || FAILED(decoder->GetFrame(0, &frame)))
    return false;
  UINT w, h;
  if (FAILED(frame->GetSize(&w, &h)) || !w || !h || w > kMost || h > kMost || (uint64_t)w * h > kMostPixels) return false;
  ComPtr<IWICBitmapSource> source = frame;
  if (side > 0 && (UINT)side < std::max(w, h)) {
    double scale = (double)side / std::max(w, h);
    UINT sw = std::max(1u, (UINT)std::lround(w * scale)), sh = std::max(1u, (UINT)std::lround(h * scale));
    ComPtr<IWICBitmapScaler> scaler;
    if (FAILED(f->CreateBitmapScaler(&scaler)) || FAILED(scaler->Initialize(frame.Get(), sw, sh, WICBitmapInterpolationModeFant))) return false;
    source = scaler, w = sw, h = sh;
  }
  ComPtr<IWICFormatConverter> converter;
  if (FAILED(f->CreateFormatConverter(&converter)) ||
      FAILED(converter->Initialize(source.Get(), GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0, WICBitmapPaletteTypeCustom)))
    return false;
  auto *out = (uint8_t *)malloc((size_t)w * h * 4);
  if (!out) return false;
  if (FAILED(converter->CopyPixels(nullptr, w * 4, w * h * 4, out))) {
    free(out);
    return false;
  }
  *pixels = out, *width = w, *height = h;
  return true;
}

bool hv_image_encode(const uint8_t *pixels, int32_t width, int32_t height, int32_t format, float quality, uint8_t **data, int32_t *size) {
  *data = nullptr;
  if (width <= 0 || height <= 0) return false;
  Com com;
  auto f = factory();
  if (!f) return false;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IPropertyBag2> options;
  ComPtr<IWICBitmap> bitmap;
  const GUID kinds[] = {GUID_ContainerFormatJpeg, GUID_ContainerFormatPng, GUID_ContainerFormatTiff};
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) || FAILED(f->CreateEncoder(kinds[format], nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) || FAILED(encoder->CreateNewFrame(&frame, &options)))
    return false;
  if (format == 0) {
    PROPBAG2 name = {};
    name.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
    VARIANT v;
    VariantInit(&v);
    v.vt = VT_R4, v.fltVal = quality;
    options->Write(1, &name, &v);
  }
  WICPixelFormatGUID wanted = format == 0 ? GUID_WICPixelFormat24bppBGR : GUID_WICPixelFormat32bppBGRA;
  if (FAILED(frame->Initialize(options.Get())) || FAILED(frame->SetSize(width, height)) || FAILED(frame->SetPixelFormat(&wanted)) ||
      FAILED(f->CreateBitmapFromMemory(width, height, format == 0 ? GUID_WICPixelFormat32bppBGR : GUID_WICPixelFormat32bppBGRA, width * 4,
                                       width * height * 4, const_cast<BYTE *>(pixels), &bitmap)) ||
      FAILED(frame->WriteSource(bitmap.Get(), nullptr)) || FAILED(frame->Commit()) || FAILED(encoder->Commit()))
    return false;
  STATSTG stat = {};
  HGLOBAL memory;
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) || FAILED(GetHGlobalFromStream(stream.Get(), &memory))) return false;
  size_t n = (size_t)stat.cbSize.QuadPart;
  void *from = GlobalLock(memory);
  auto *out = from ? (uint8_t *)malloc(n) : nullptr;
  if (out) memcpy(out, from, n);
  if (from) GlobalUnlock(memory);
  *data = out, *size = (int32_t)n;
  return out != nullptr;
}

namespace {

/// A picture GDI can draw in.
struct Canvas {
  HDC dc = nullptr;
  HBITMAP bitmap = nullptr;
  HGDIOBJ before = nullptr;
  uint8_t *pixels = nullptr;
  Canvas(int w, int h) {
    BITMAPINFO info = {};
    info.bmiHeader = {sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB};
    dc = CreateCompatibleDC(nullptr);
    if (dc) bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, (void **)&pixels, nullptr, 0);
    if (bitmap) before = SelectObject(dc, bitmap);
  }
  ~Canvas() {
    if (before) SelectObject(dc, before);
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
  }
  explicit operator bool() const { return bitmap && pixels; }
};

void opaque(uint8_t *p, size_t pixels) {
  auto *q = (uint32_t *)p;
  for (size_t i = 0; i < pixels; i++) q[i] |= 0xFF000000u;
}

struct Aware {
  // Desktop pixels, whatever the program that calls says about itself.
  DPI_AWARENESS_CONTEXT before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  ~Aware() { SetThreadDpiAwarenessContext(before); }
};

}  // namespace

int32_t hv_image_text(uint8_t *pixels, int32_t w, int32_t h, const wchar_t *text, int32_t x, int32_t y, int32_t size, bool bold, uint32_t rgb) {
  Canvas c(w, h);
  if (!c) return 0;
  if (pixels) memcpy(c.pixels, pixels, (size_t)w * h * 4);
  HFONT font = CreateFontW(-size, 0, 0, 0, bold ? FW_BOLD : FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, ANTIALIASED_QUALITY, 0, L"Segoe UI");
  HGDIOBJ old = SelectObject(c.dc, font);
  SetBkMode(c.dc, TRANSPARENT);
  SetTextColor(c.dc, RGB(rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255));
  SIZE room{};
  GetTextExtentPoint32W(c.dc, text, (int)wcslen(text), &room);
  TextOutW(c.dc, x, y, text, (int)wcslen(text));
  GdiFlush();
  SelectObject(c.dc, old);
  DeleteObject(font);
  opaque(c.pixels, (size_t)w * h);
  if (pixels) memcpy(pixels, c.pixels, (size_t)w * h * 4);
  return room.cx;
}

bool hv_capture_desktop(HVRect part, int32_t width, int32_t height, bool pointer, const HVRect *masked, int32_t count, uint8_t *pixels) {
  if (part.width <= 0 || part.height <= 0 || width <= 0 || height <= 0) return false;
  Aware aware;
  Canvas c(part.width, part.height);
  HDC screen = c ? GetDC(nullptr) : nullptr;
  if (!screen) return false;
  // Fails on the secure desktop (Ctrl+Alt+Del, an administrator prompt) and when the session is locked.
  BOOL ok = BitBlt(c.dc, 0, 0, part.width, part.height, screen, part.x, part.y, SRCCOPY | CAPTUREBLT);
  ReleaseDC(nullptr, screen);
  if (!ok) return false;
  HBRUSH cover = CreateSolidBrush(RGB(64, 64, 64));
  for (int i = 0; i < count; i++) {
    RECT r = {masked[i].x - part.x, masked[i].y - part.y, masked[i].x - part.x + masked[i].width, masked[i].y - part.y + masked[i].height};
    FillRect(c.dc, &r, cover);
  }
  DeleteObject(cover);
  if (pointer) {
    CURSORINFO info = {sizeof info};
    ICONINFO icon;
    if (GetCursorInfo(&info) && (info.flags & CURSOR_SHOWING) && info.hCursor && GetIconInfo(info.hCursor, &icon)) {
      DrawIconEx(c.dc, info.ptScreenPos.x - part.x - icon.xHotspot, info.ptScreenPos.y - part.y - icon.yHotspot, info.hCursor, 0, 0, 0, nullptr,
                 DI_NORMAL);
      if (icon.hbmColor) DeleteObject(icon.hbmColor);
      if (icon.hbmMask) DeleteObject(icon.hbmMask);
    }
  }
  GdiFlush();
  opaque(c.pixels, (size_t)part.width * part.height);
  hv_image_scale(c.pixels, part.width, part.height, part.width * 4, pixels, width, height, width * 4);
  return true;
}

bool hv_capture_window(int64_t window, HVRect frame, uint8_t *pixels) {
  HWND hwnd = (HWND)(intptr_t)window;
  if (!IsWindow(hwnd) || IsIconic(hwnd) || frame.width <= 0 || frame.height <= 0) return false;
  Aware aware;
  RECT outer;
  if (!GetWindowRect(hwnd, &outer)) return false;
  int w = outer.right - outer.left, h = outer.bottom - outer.top;
  if (w <= 0 || h <= 0 || w > 32000 || h > 32000) return false;
  Canvas c(w, h);
  if (!c) return false;
  // An app that hangs would hold this call: it is not asked.
  if (IsHungAppWindow(hwnd) || !PrintWindow(hwnd, c.dc, PW_RENDERFULLCONTENT)) return false;
  GdiFlush();
  auto *all = (uint32_t *)c.pixels;
  size_t n = (size_t)w * h;
  if (std::all_of(all, all + n, [](uint32_t p) { return (p & 0xFFFFFF) == 0; })) return false;
  opaque(c.pixels, n);
  // `frame` leaves out the invisible borders.
  memset(pixels, 0, (size_t)frame.width * frame.height * 4);
  opaque(pixels, (size_t)frame.width * frame.height);
  int dx = frame.x - outer.left, dy = frame.y - outer.top;
  int left = std::max(0, -dx), wide = std::min(frame.width, w - dx) - left;
  for (int y = 0; y < frame.height && wide > 0; y++) {
    int sy = y + dy;
    if (sy < 0 || sy >= h) continue;
    memcpy(pixels + ((size_t)y * frame.width + left) * 4, all + (size_t)sy * w + left + dx, (size_t)wide * 4);
  }
  return true;
}

