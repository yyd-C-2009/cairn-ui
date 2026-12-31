// Direct2D renderer FFI backend for Cairn UI.
//
// Owns a D2D1 device/context layered on a borrowed ID3D11Device* supplied by
// the caller (DXGI device in integration). The borrowed device handle is AddRef'd on
// renderer creation and Release'd on renderer destruction. Rendering targets an
// offscreen DXGI_FORMAT_B8G8R8A8_UNORM texture with premultiplied alpha; pixels
// can be read back through a staging texture for headless tests.

#include <moonbit.h>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <dxgi1_2.h>
#include <d2d1_1.h>
#include <dwrite.h>
#include <vector>
#include <unordered_map>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d2d1.lib")
#pragma comment(lib, "dwrite.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "ole32.lib")

namespace {

enum ErrorPhase : int32_t {
  PHASE_NONE = 0,
  PHASE_NULL_DEVICE = 1,
  PHASE_INVALID_SIZE = 2,
  PHASE_DEVICE_NO_BGRA = 3,
  PHASE_GET_IMMEDIATE_CONTEXT = 4,
  PHASE_QUERY_DXGI_DEVICE = 5,
  PHASE_D2D_CREATE_FACTORY = 6,
  PHASE_D2D_CREATE_DEVICE = 7,
  PHASE_D2D_CREATE_CONTEXT = 8,
  PHASE_D3D_CREATE_TARGET_TEXTURE = 9,
  PHASE_QUERY_TARGET_SURFACE = 10,
  PHASE_D2D_CREATE_BITMAP = 11,
  PHASE_D2D_CREATE_BRUSH = 12,
  PHASE_D3D_CREATE_STAGING_TEXTURE = 13,
  PHASE_INVALID_HANDLE = 14,
  PHASE_D2D_END_DRAW = 15,
  PHASE_READBACK_COPY = 16,
  PHASE_READBACK_MAP = 17,
  PHASE_READBACK_BOUNDS = 18,
  PHASE_FIXTURE_CREATE_DEVICE = 19,
  PHASE_DWRITE_CREATE_FACTORY = 20,
  PHASE_DWRITE_CREATE_FORMAT = 21,
  PHASE_DWRITE_CREATE_LAYOUT = 22,
  PHASE_D2D_DRAW_TEXT = 23,
  PHASE_D2D_IMAGE_SURFACE = 24,
  PHASE_D2D_IMAGE_BITMAP = 25,
  PHASE_SWAPCHAIN_MISSING = 26,
  PHASE_SWAPCHAIN_GET_BUFFER = 27,
  PHASE_SWAPCHAIN_COPY_BACKBUFFER = 28,
  PHASE_SWAPCHAIN_READBACK = 29,
  PHASE_VECTOR_GEOMETRY_CREATE = 30,
  PHASE_VECTOR_GEOMETRY_DECODE = 31,
  PHASE_VECTOR_STROKE_STYLE = 32,
  PHASE_VECTOR_LAYER_PUSH = 33,
  PHASE_VECTOR_MISSING = 34,
};

thread_local int32_t g_error_phase = PHASE_NONE;
thread_local int32_t g_error_hr = 0;
thread_local uint32_t g_last_pixel = 0;

void clear_error() {
  g_error_phase = PHASE_NONE;
  g_error_hr = 0;
}

void set_error(int32_t phase, HRESULT hr) {
  g_error_phase = phase;
  g_error_hr = static_cast<int32_t>(hr);
}

struct RendererState {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *immediate = nullptr;
  IDXGIDevice *dxgi_device = nullptr;
  ID2D1Factory1 *d2d_factory = nullptr;
  ID2D1Device *d2d_device = nullptr;
  ID2D1DeviceContext *d2d_context = nullptr;
  ID2D1SolidColorBrush *brush = nullptr;
  ID3D11Texture2D *target_texture = nullptr;
  ID2D1Bitmap1 *target_bitmap = nullptr;
  ID3D11Texture2D *staging_texture = nullptr;
  IDXGISwapChain1 *swapchain = nullptr;
  IDWriteFactory *dwrite_factory = nullptr;
  int32_t width = 0;
  int32_t height = 0;
  std::unordered_map<uint64_t, ID2D1PathGeometry *> geometries;
  std::unordered_map<uint64_t, ID2D1StrokeStyle *> stroke_styles;
  std::vector<ID2D1Layer *> layer_stack;
  int32_t vector_uploads = 0;
  int32_t vector_hits = 0;
  int32_t vector_draws = 0;
};

struct FixtureState {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *immediate = nullptr;
};

void release_target_resources(RendererState *st) {
  if (!st) return;
  if (st->d2d_context) st->d2d_context->SetTarget(nullptr);
  if (st->target_bitmap) {
    st->target_bitmap->Release();
    st->target_bitmap = nullptr;
  }
  if (st->staging_texture) {
    st->staging_texture->Release();
    st->staging_texture = nullptr;
  }
  if (st->target_texture) {
    st->target_texture->Release();
    st->target_texture = nullptr;
  }
}

int32_t create_target_resources(RendererState *st, int32_t width, int32_t height) {
  if (!st || !st->device || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  D3D11_TEXTURE2D_DESC target_desc = {};
  target_desc.Width = static_cast<UINT>(width);
  target_desc.Height = static_cast<UINT>(height);
  target_desc.MipLevels = 1;
  target_desc.ArraySize = 1;
  target_desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  target_desc.SampleDesc.Count = 1;
  target_desc.SampleDesc.Quality = 0;
  target_desc.Usage = D3D11_USAGE_DEFAULT;
  target_desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  target_desc.CPUAccessFlags = 0;
  target_desc.MiscFlags = 0;
  HRESULT hr = st->device->CreateTexture2D(&target_desc, nullptr, &st->target_texture);
  if (FAILED(hr) || !st->target_texture) {
    set_error(PHASE_D3D_CREATE_TARGET_TEXTURE, FAILED(hr) ? hr : E_FAIL);
    release_target_resources(st);
    return 1;
  }
  IDXGISurface *surface = nullptr;
  hr = st->target_texture->QueryInterface(
      __uuidof(IDXGISurface), reinterpret_cast<void **>(&surface));
  if (FAILED(hr) || !surface) {
    set_error(PHASE_QUERY_TARGET_SURFACE, FAILED(hr) ? hr : E_NOINTERFACE);
    release_target_resources(st);
    return 1;
  }
  D2D1_BITMAP_PROPERTIES1 bitmap_props = {};
  bitmap_props.pixelFormat.format = DXGI_FORMAT_B8G8R8A8_UNORM;
  bitmap_props.pixelFormat.alphaMode = D2D1_ALPHA_MODE_PREMULTIPLIED;
  bitmap_props.dpiX = 96.0f;
  bitmap_props.dpiY = 96.0f;
  bitmap_props.bitmapOptions =
      D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW;
  bitmap_props.colorContext = nullptr;
  hr = st->d2d_context->CreateBitmapFromDxgiSurface(surface, &bitmap_props,
                                                    &st->target_bitmap);
  surface->Release();
  if (FAILED(hr) || !st->target_bitmap) {
    set_error(PHASE_D2D_CREATE_BITMAP, FAILED(hr) ? hr : E_FAIL);
    release_target_resources(st);
    return 1;
  }
  D3D11_TEXTURE2D_DESC staging_desc = target_desc;
  staging_desc.Usage = D3D11_USAGE_STAGING;
  staging_desc.BindFlags = 0;
  staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  staging_desc.MiscFlags = 0;
  hr = st->device->CreateTexture2D(&staging_desc, nullptr, &st->staging_texture);
  if (FAILED(hr) || !st->staging_texture) {
    set_error(PHASE_D3D_CREATE_STAGING_TEXTURE, FAILED(hr) ? hr : E_FAIL);
    release_target_resources(st);
    return 1;
  }
  st->d2d_context->SetTarget(st->target_bitmap);
  return 0;
}

void release_renderer_state(RendererState *st) {
  if (!st) return;
  release_target_resources(st);
  while (!st->layer_stack.empty()) {
    ID2D1Layer *layer = st->layer_stack.back();
    st->layer_stack.pop_back();
    if (st->d2d_context) st->d2d_context->PopLayer();
    if (layer) layer->Release();
  }
  for (auto &kv : st->geometries) {
    if (kv.second) kv.second->Release();
  }
  st->geometries.clear();
  for (auto &kv : st->stroke_styles) {
    if (kv.second) kv.second->Release();
  }
  st->stroke_styles.clear();
  if (st->swapchain) {
    st->swapchain->Release();
    st->swapchain = nullptr;
  }
  if (st->dwrite_factory) {
    st->dwrite_factory->Release();
    st->dwrite_factory = nullptr;
  }
  if (st->d2d_context) {
    st->d2d_context->Release();
    st->d2d_context = nullptr;
  }
  if (st->brush) {
    st->brush->Release();
    st->brush = nullptr;
  }
  if (st->d2d_device) {
    st->d2d_device->Release();
    st->d2d_device = nullptr;
  }
  if (st->d2d_factory) {
    st->d2d_factory->Release();
    st->d2d_factory = nullptr;
  }
  if (st->dxgi_device) {
    st->dxgi_device->Release();
    st->dxgi_device = nullptr;
  }
  if (st->immediate) {
    st->immediate->Release();
    st->immediate = nullptr;
  }
  if (st->device) {
    st->device->Release();
    st->device = nullptr;
  }
}

void fill_color(uint32_t argb, D2D1_COLOR_F *out) {
  uint32_t a = (argb >> 24) & 0xFFu;
  uint32_t r = (argb >> 16) & 0xFFu;
  uint32_t g = (argb >> 8) & 0xFFu;
  uint32_t b = argb & 0xFFu;
  out->r = static_cast<float>(r) / 255.0f;
  out->g = static_cast<float>(g) / 255.0f;
  out->b = static_cast<float>(b) / 255.0f;
  out->a = static_cast<float>(a) / 255.0f;
}

RendererState *as_renderer(uint64_t handle) {
  if (handle == 0) return nullptr;
  return reinterpret_cast<RendererState *>(static_cast<uintptr_t>(handle));
}

FixtureState *as_fixture(uint64_t handle) {
  if (handle == 0) return nullptr;
  return reinterpret_cast<FixtureState *>(static_cast<uintptr_t>(handle));
}

std::vector<uint16_t> decode_utf8_for_dwrite(const uint8_t *src, int32_t len) {
  std::vector<uint16_t> dst;
  if (len < 0 || (len > 0 && src == nullptr)) return dst;
  dst.reserve(static_cast<size_t>(len) + 1u);
  int32_t i = 0;
  while (i < len) {
    uint8_t b0 = src[i];
    uint32_t cp = 0xFFFDu;
    int32_t step = 1;
    if (b0 < 0x80u) {
      cp = static_cast<uint32_t>(b0);
      step = 1;
    } else if ((b0 & 0xE0u) == 0xC0u && i + 1 < len &&
               (src[i + 1] & 0xC0u) == 0x80u) {
      uint32_t c = (static_cast<uint32_t>(b0 & 0x1Fu) << 6) |
                   static_cast<uint32_t>(src[i + 1] & 0x3Fu);
      if (c >= 0x80u) {
        cp = c;
        step = 2;
      }
    } else if ((b0 & 0xF0u) == 0xE0u && i + 2 < len &&
               (src[i + 1] & 0xC0u) == 0x80u &&
               (src[i + 2] & 0xC0u) == 0x80u) {
      uint32_t c = (static_cast<uint32_t>(b0 & 0x0Fu) << 12) |
                   (static_cast<uint32_t>(src[i + 1] & 0x3Fu) << 6) |
                   static_cast<uint32_t>(src[i + 2] & 0x3Fu);
      if (c >= 0x800u && !(c >= 0xD800u && c <= 0xDFFFu)) {
        cp = c;
        step = 3;
      }
    } else if ((b0 & 0xF8u) == 0xF0u && i + 3 < len &&
               (src[i + 1] & 0xC0u) == 0x80u &&
               (src[i + 2] & 0xC0u) == 0x80u &&
               (src[i + 3] & 0xC0u) == 0x80u) {
      uint32_t c = (static_cast<uint32_t>(b0 & 0x07u) << 18) |
                   (static_cast<uint32_t>(src[i + 1] & 0x3Fu) << 12) |
                   (static_cast<uint32_t>(src[i + 2] & 0x3Fu) << 6) |
                   static_cast<uint32_t>(src[i + 3] & 0x3Fu);
      if (c >= 0x10000u && c <= 0x10FFFFu) {
        cp = c;
        step = 4;
      }
    }
    i += step;
    if (cp <= 0xFFFFu) {
      dst.push_back(static_cast<uint16_t>(cp));
    } else {
      uint32_t v = cp - 0x10000u;
      dst.push_back(static_cast<uint16_t>(0xD800u + (v >> 10)));
      dst.push_back(static_cast<uint16_t>(0xDC00u + (v & 0x3FFu)));
    }
  }
  return dst;
}

} // namespace

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_last_error_phase() {
  return g_error_phase;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_last_error_hr() {
  return g_error_hr;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_d2d_last_pixel() {
  return g_last_pixel;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_d2d_now_us() {
  static LARGE_INTEGER freq = {};
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  LARGE_INTEGER counter = {};
  QueryPerformanceCounter(&counter);
  if (freq.QuadPart <= 0) return 0;
  int64_t whole = counter.QuadPart / freq.QuadPart;
  int64_t rem = counter.QuadPart % freq.QuadPart;
  return whole * 1000000LL + (rem * 1000000LL) / freq.QuadPart;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_d2d_renderer_create(
    uint64_t device_handle, int32_t width, int32_t height) {
  clear_error();
  if (device_handle == 0) {
    set_error(PHASE_NULL_DEVICE, E_INVALIDARG);
    return 0;
  }
  if (width <= 0 || height <= 0) {
    set_error(PHASE_INVALID_SIZE, E_INVALIDARG);
    return 0;
  }

  ID3D11Device *device =
      reinterpret_cast<ID3D11Device *>(static_cast<uintptr_t>(device_handle));
  UINT creation_flags = device->GetCreationFlags();
  if ((creation_flags & D3D11_CREATE_DEVICE_BGRA_SUPPORT) == 0) {
    set_error(PHASE_DEVICE_NO_BGRA, E_INVALIDARG);
    return 0;
  }

  RendererState *st = new RendererState();
  if (!st) {
    set_error(PHASE_INVALID_SIZE, E_OUTOFMEMORY);
    return 0;
  }
  st->width = width;
  st->height = height;

  // Take ownership of one reference on the borrowed device handle.
  device->AddRef();
  st->device = device;

  device->GetImmediateContext(&st->immediate);
  if (!st->immediate) {
    set_error(PHASE_GET_IMMEDIATE_CONTEXT, E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  HRESULT hr = device->QueryInterface(__uuidof(IDXGIDevice),
                                      reinterpret_cast<void **>(&st->dxgi_device));
  if (FAILED(hr) || !st->dxgi_device) {
    set_error(PHASE_QUERY_DXGI_DEVICE, FAILED(hr) ? hr : E_NOINTERFACE);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  D2D1_FACTORY_OPTIONS factory_options = {};
  hr = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,
                         __uuidof(ID2D1Factory1), &factory_options,
                         reinterpret_cast<void **>(&st->d2d_factory));
  if (FAILED(hr) || !st->d2d_factory) {
    set_error(PHASE_D2D_CREATE_FACTORY, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  hr = st->d2d_factory->CreateDevice(st->dxgi_device, &st->d2d_device);
  if (FAILED(hr) || !st->d2d_device) {
    set_error(PHASE_D2D_CREATE_DEVICE, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  hr = st->d2d_device->CreateDeviceContext(
      D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &st->d2d_context);
  if (FAILED(hr) || !st->d2d_context) {
    set_error(PHASE_D2D_CREATE_CONTEXT, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }
  st->d2d_context->SetDpi(96.0f, 96.0f);

  hr = DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown **>(&st->dwrite_factory));
  if (FAILED(hr) || !st->dwrite_factory) {
    set_error(PHASE_DWRITE_CREATE_FACTORY, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  D3D11_TEXTURE2D_DESC target_desc = {};
  target_desc.Width = static_cast<UINT>(width);
  target_desc.Height = static_cast<UINT>(height);
  target_desc.MipLevels = 1;
  target_desc.ArraySize = 1;
  target_desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  target_desc.SampleDesc.Count = 1;
  target_desc.SampleDesc.Quality = 0;
  target_desc.Usage = D3D11_USAGE_DEFAULT;
  target_desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  target_desc.CPUAccessFlags = 0;
  target_desc.MiscFlags = 0;
  hr = device->CreateTexture2D(&target_desc, nullptr, &st->target_texture);
  if (FAILED(hr) || !st->target_texture) {
    set_error(PHASE_D3D_CREATE_TARGET_TEXTURE, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  IDXGISurface *surface = nullptr;
  hr = st->target_texture->QueryInterface(
      __uuidof(IDXGISurface), reinterpret_cast<void **>(&surface));
  if (FAILED(hr) || !surface) {
    set_error(PHASE_QUERY_TARGET_SURFACE, FAILED(hr) ? hr : E_NOINTERFACE);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  D2D1_BITMAP_PROPERTIES1 bitmap_props = {};
  bitmap_props.pixelFormat.format = DXGI_FORMAT_B8G8R8A8_UNORM;
  bitmap_props.pixelFormat.alphaMode = D2D1_ALPHA_MODE_PREMULTIPLIED;
  bitmap_props.dpiX = 96.0f;
  bitmap_props.dpiY = 96.0f;
  bitmap_props.bitmapOptions =
      D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW;
  bitmap_props.colorContext = nullptr;
  hr = st->d2d_context->CreateBitmapFromDxgiSurface(surface, &bitmap_props,
                                                    &st->target_bitmap);
  surface->Release();
  if (FAILED(hr) || !st->target_bitmap) {
    set_error(PHASE_D2D_CREATE_BITMAP, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  st->d2d_context->SetTarget(st->target_bitmap);

  D2D1_COLOR_F brush_color = {0.0f, 0.0f, 0.0f, 0.0f};
  D2D1_BRUSH_PROPERTIES brush_props = {};
  brush_props.opacity = 1.0f;
  brush_props.transform = D2D1_MATRIX_3X2_F{1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f};
  hr = st->d2d_context->CreateSolidColorBrush(&brush_color, &brush_props,
                                              &st->brush);
  if (FAILED(hr) || !st->brush) {
    set_error(PHASE_D2D_CREATE_BRUSH, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  D3D11_TEXTURE2D_DESC staging_desc = target_desc;
  staging_desc.Usage = D3D11_USAGE_STAGING;
  staging_desc.BindFlags = 0;
  staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  staging_desc.MiscFlags = 0;
  hr = device->CreateTexture2D(&staging_desc, nullptr, &st->staging_texture);
  if (FAILED(hr) || !st->staging_texture) {
    set_error(PHASE_D3D_CREATE_STAGING_TEXTURE, FAILED(hr) ? hr : E_FAIL);
    release_renderer_state(st);
    delete st;
    return 0;
  }

  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(st));
}

extern "C" MOONBIT_FFI_EXPORT void cairn_d2d_renderer_destroy(uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st) return;
  release_renderer_state(st);
  delete st;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_begin(uint64_t handle,
                                                        double scale) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  float s = static_cast<float>(scale);
  D2D1_MATRIX_3X2_F transform = {s, 0.0f, 0.0f, s, 0.0f, 0.0f};
  st->d2d_context->SetTransform(transform);
  st->d2d_context->BeginDraw();
  D2D1_COLOR_F clear_color = {0.0f, 0.0f, 0.0f, 0.0f};
  st->d2d_context->Clear(&clear_color);
  return 0;
}

static int32_t prepare_draw(RendererState *st, uint32_t argb,
                            double clip_left, double clip_top, double clip_right,
                            double clip_bottom, D2D1_RECT_F *clip_out) {
  if (!st || !st->d2d_context || !st->brush) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (!(clip_left < clip_right) || !(clip_top < clip_bottom)) {
    return 0;
  }
  clip_out->left = static_cast<float>(clip_left);
  clip_out->top = static_cast<float>(clip_top);
  clip_out->right = static_cast<float>(clip_right);
  clip_out->bottom = static_cast<float>(clip_bottom);
  D2D1_COLOR_F color = {};
  fill_color(argb, &color);
  st->brush->SetColor(color);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_fill(
    uint64_t handle, double left, double top, double right, double bottom,
    uint32_t argb, double clip_left, double clip_top, double clip_right,
    double clip_bottom) {
  RendererState *st = as_renderer(handle);
  D2D1_RECT_F clip = {};
  int32_t prep = prepare_draw(st, argb, clip_left, clip_top, clip_right,
                              clip_bottom, &clip);
  if (prep != 0) return prep;
  if (!(clip_left < clip_right) || !(clip_top < clip_bottom)) return 0;
  if (!(left < right) || !(top < bottom)) return 0;
  st->d2d_context->PushAxisAlignedClip(&clip, D2D1_ANTIALIAS_MODE_ALIASED);
  D2D1_RECT_F rect = {static_cast<float>(left), static_cast<float>(top),
                      static_cast<float>(right), static_cast<float>(bottom)};
  st->d2d_context->FillRectangle(&rect, st->brush);
  st->d2d_context->PopAxisAlignedClip();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_line(
    uint64_t handle, double x1, double y1, double x2, double y2, double width,
    uint32_t argb, double clip_left, double clip_top, double clip_right,
    double clip_bottom) {
  RendererState *st = as_renderer(handle);
  D2D1_RECT_F clip = {};
  int32_t prep = prepare_draw(st, argb, clip_left, clip_top, clip_right,
                              clip_bottom, &clip);
  if (prep != 0) return prep;
  if (!(clip_left < clip_right) || !(clip_top < clip_bottom)) return 0;
  if (!(width > 0.0)) return 0;
  st->d2d_context->PushAxisAlignedClip(&clip, D2D1_ANTIALIAS_MODE_ALIASED);
  D2D1_POINT_2F p0 = {static_cast<float>(x1), static_cast<float>(y1)};
  D2D1_POINT_2F p1 = {static_cast<float>(x2), static_cast<float>(y2)};
  st->d2d_context->DrawLine(p0, p1, st->brush, static_cast<float>(width),
                            nullptr);
  st->d2d_context->PopAxisAlignedClip();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_end(uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  HRESULT hr = st->d2d_context->EndDraw();
  if (FAILED(hr)) {
    set_error(PHASE_D2D_END_DRAW, hr);
    return 1;
  }
  if (st->immediate) {
    st->immediate->Flush();
  }
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_read_pixel(uint64_t handle,
                                                              int32_t x,
                                                              int32_t y) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->immediate || !st->target_texture || !st->staging_texture) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (x < 0 || y < 0 || x >= st->width || y >= st->height) {
    set_error(PHASE_READBACK_BOUNDS, E_INVALIDARG);
    return 1;
  }
  st->immediate->CopyResource(st->staging_texture, st->target_texture);
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  HRESULT hr = st->immediate->Map(st->staging_texture, 0, D3D11_MAP_READ, 0,
                                  &mapped);
  if (FAILED(hr) || !mapped.pData) {
    set_error(PHASE_READBACK_MAP, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  const uint8_t *row =
      static_cast<const uint8_t *>(mapped.pData) + y * mapped.RowPitch;
  const uint8_t *px = row + x * 4;
  // Memory order is premultiplied BGRA; packing little-endian yields
  // 0xAARRGGBB with premultiplied R/G/B channels.
  g_last_pixel = static_cast<uint32_t>(px[0]) |
                 (static_cast<uint32_t>(px[1]) << 8) |
                 (static_cast<uint32_t>(px[2]) << 16) |
                 (static_cast<uint32_t>(px[3]) << 24);
  st->immediate->Unmap(st->staging_texture, 0);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_bind_swapchain(
    uint64_t handle, uint64_t swapchain_handle) {
  RendererState *st = as_renderer(handle);
  if (!st) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  if (swapchain_handle == 0) {
    set_error(PHASE_SWAPCHAIN_MISSING, E_INVALIDARG);
    return 1;
  }
  clear_error();
  IDXGISwapChain1 *swapchain = reinterpret_cast<IDXGISwapChain1 *>(
      static_cast<uintptr_t>(swapchain_handle));
  swapchain->AddRef();
  if (st->swapchain) st->swapchain->Release();
  st->swapchain = swapchain;
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_resize(
    uint64_t handle, int32_t width, int32_t height) {
  RendererState *st = as_renderer(handle);
  if (!st) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  if (width <= 0 || height <= 0) {
    set_error(PHASE_INVALID_SIZE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  release_target_resources(st);
  if (create_target_resources(st, width, height) != 0) return 1;
  st->width = width;
  st->height = height;
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_blit(uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->immediate || !st->target_texture) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  if (!st->swapchain) {
    set_error(PHASE_SWAPCHAIN_MISSING, E_FAIL);
    return 1;
  }
  clear_error();
  ID3D11Texture2D *backbuffer = nullptr;
  HRESULT hr = st->swapchain->GetBuffer(
      0, __uuidof(ID3D11Texture2D), reinterpret_cast<void **>(&backbuffer));
  if (FAILED(hr) || !backbuffer) {
    set_error(PHASE_SWAPCHAIN_GET_BUFFER, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  D3D11_TEXTURE2D_DESC bbdesc = {};
  backbuffer->GetDesc(&bbdesc);
  if (bbdesc.Width != static_cast<UINT>(st->width) ||
      bbdesc.Height != static_cast<UINT>(st->height) ||
      bbdesc.Format != DXGI_FORMAT_B8G8R8A8_UNORM) {
    set_error(PHASE_SWAPCHAIN_GET_BUFFER, E_INVALIDARG);
    backbuffer->Release();
    return 1;
  }
  st->immediate->CopyResource(backbuffer, st->target_texture);
  backbuffer->Release();
  st->immediate->Flush();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_read_backbuffer_pixel(
    uint64_t handle, int32_t x, int32_t y) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->immediate || !st->staging_texture || !st->swapchain) {
    set_error(PHASE_SWAPCHAIN_MISSING, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (x < 0 || y < 0 || x >= st->width || y >= st->height) {
    set_error(PHASE_READBACK_BOUNDS, E_INVALIDARG);
    return 1;
  }
  ID3D11Texture2D *backbuffer = nullptr;
  HRESULT hr = st->swapchain->GetBuffer(
      0, __uuidof(ID3D11Texture2D), reinterpret_cast<void **>(&backbuffer));
  if (FAILED(hr) || !backbuffer) {
    set_error(PHASE_SWAPCHAIN_GET_BUFFER, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  st->immediate->CopyResource(st->staging_texture, backbuffer);
  backbuffer->Release();
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  hr = st->immediate->Map(st->staging_texture, 0, D3D11_MAP_READ, 0, &mapped);
  if (FAILED(hr) || !mapped.pData) {
    set_error(PHASE_SWAPCHAIN_READBACK, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  const uint8_t *row =
      static_cast<const uint8_t *>(mapped.pData) + y * mapped.RowPitch;
  const uint8_t *px = row + x * 4;
  g_last_pixel = static_cast<uint32_t>(px[0]) |
                 (static_cast<uint32_t>(px[1]) << 8) |
                 (static_cast<uint32_t>(px[2]) << 16) |
                 (static_cast<uint32_t>(px[3]) << 24);
  st->immediate->Unmap(st->staging_texture, 0);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_text(
    uint64_t handle, moonbit_bytes_t text, int32_t text_len, double left,
    double top, double right, double bottom, double font_size, uint32_t argb,
    double clip_left, double clip_top, double clip_right, double clip_bottom) {
  RendererState *st = as_renderer(handle);
  D2D1_RECT_F clip = {};
  int32_t prep = prepare_draw(st, argb, clip_left, clip_top, clip_right,
                              clip_bottom, &clip);
  if (prep != 0) return prep;
  if (!(clip_left < clip_right) || !(clip_top < clip_bottom)) return 0;
  if (!(left < right) || !(top < bottom)) return 0;
  if (!st->dwrite_factory) {
    set_error(PHASE_DWRITE_CREATE_FACTORY, E_FAIL);
    return 1;
  }
  if (!(font_size > 0.0) || !(font_size <= 100000.0)) {
    set_error(PHASE_DWRITE_CREATE_FORMAT, E_INVALIDARG);
    return 1;
  }
  if (text_len < 0) {
    set_error(PHASE_DWRITE_CREATE_LAYOUT, E_INVALIDARG);
    return 1;
  }
  std::vector<uint16_t> wtext =
      decode_utf8_for_dwrite(reinterpret_cast<const uint8_t *>(text), text_len);
  if (wtext.empty()) return 0;
  IDWriteTextFormat *format = nullptr;
  HRESULT hr = st->dwrite_factory->CreateTextFormat(
      L"Segoe UI", nullptr, DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL, static_cast<FLOAT>(font_size), L"en-US",
      &format);
  if (FAILED(hr) || !format) {
    set_error(PHASE_DWRITE_CREATE_FORMAT, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  float width_dip = static_cast<float>(right - left);
  bool constrained = width_dip > 0.0f && width_dip < 10000000.0f;
  hr = format->SetWordWrapping(constrained
                                   ? DWRITE_WORD_WRAPPING_EMERGENCY_BREAK
                                   : DWRITE_WORD_WRAPPING_NO_WRAP);
  if (FAILED(hr)) {
    format->Release();
    set_error(PHASE_DWRITE_CREATE_FORMAT, hr);
    return 1;
  }
  float max_width = constrained ? width_dip : 10000000.0f;
  IDWriteTextLayout *layout = nullptr;
  hr = st->dwrite_factory->CreateTextLayout(
      reinterpret_cast<const WCHAR *>(wtext.data()),
      static_cast<UINT32>(wtext.size()), format, max_width, 10000000.0f,
      &layout);
  format->Release();
  if (FAILED(hr) || !layout) {
    set_error(PHASE_DWRITE_CREATE_LAYOUT, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  D2D1_RECT_F text_clip = {};
  text_clip.left = static_cast<float>(left);
  text_clip.top = static_cast<float>(top);
  text_clip.right = static_cast<float>(right);
  text_clip.bottom = static_cast<float>(bottom);
  if (text_clip.left < clip.left) text_clip.left = clip.left;
  if (text_clip.top < clip.top) text_clip.top = clip.top;
  if (text_clip.right > clip.right) text_clip.right = clip.right;
  if (text_clip.bottom > clip.bottom) text_clip.bottom = clip.bottom;
  if (!(text_clip.left < text_clip.right) ||
      !(text_clip.top < text_clip.bottom)) {
    layout->Release();
    return 0;
  }
  st->d2d_context->PushAxisAlignedClip(&text_clip,
                                       D2D1_ANTIALIAS_MODE_ALIASED);
  D2D1_POINT_2F origin = {static_cast<float>(left), static_cast<float>(top)};
  st->d2d_context->DrawTextLayout(origin, layout, st->brush,
                                  D2D1_DRAW_TEXT_OPTIONS_CLIP);
  st->d2d_context->PopAxisAlignedClip();
  layout->Release();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_image(
    uint64_t handle, uint64_t texture_handle, double left, double top,
    double right, double bottom, double clip_left, double clip_top,
    double clip_right, double clip_bottom) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context || !st->brush) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (!(clip_left < clip_right) || !(clip_top < clip_bottom)) return 0;
  if (!(left < right) || !(top < bottom)) return 0;
  if (texture_handle == 0) {
    set_error(PHASE_D2D_IMAGE_SURFACE, E_INVALIDARG);
    return 1;
  }
  ID3D11Texture2D *texture = reinterpret_cast<ID3D11Texture2D *>(
      static_cast<uintptr_t>(texture_handle));
  D3D11_TEXTURE2D_DESC desc = {};
  texture->GetDesc(&desc);
  if (desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM &&
      desc.Format != DXGI_FORMAT_R8G8B8A8_UNORM) {
    set_error(PHASE_D2D_IMAGE_BITMAP, E_INVALIDARG);
    return 1;
  }
  IDXGISurface *surface = nullptr;
  HRESULT hr = texture->QueryInterface(
      __uuidof(IDXGISurface), reinterpret_cast<void **>(&surface));
  if (FAILED(hr) || !surface) {
    set_error(PHASE_D2D_IMAGE_SURFACE, FAILED(hr) ? hr : E_NOINTERFACE);
    return 1;
  }
  D2D1_BITMAP_PROPERTIES1 props = {};
  props.pixelFormat.format = desc.Format;
  props.pixelFormat.alphaMode = D2D1_ALPHA_MODE_PREMULTIPLIED;
  props.dpiX = 96.0f;
  props.dpiY = 96.0f;
  props.bitmapOptions = D2D1_BITMAP_OPTIONS_NONE;
  ID2D1Bitmap1 *bitmap = nullptr;
  hr = st->d2d_context->CreateBitmapFromDxgiSurface(surface, &props, &bitmap);
  surface->Release();
  if (FAILED(hr) || !bitmap) {
    set_error(PHASE_D2D_IMAGE_BITMAP, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  D2D1_RECT_F clip = {};
  clip.left = static_cast<float>(clip_left);
  clip.top = static_cast<float>(clip_top);
  clip.right = static_cast<float>(clip_right);
  clip.bottom = static_cast<float>(clip_bottom);
  st->d2d_context->PushAxisAlignedClip(&clip, D2D1_ANTIALIAS_MODE_ALIASED);
  D2D1_RECT_F dest = {};
  dest.left = static_cast<float>(left);
  dest.top = static_cast<float>(top);
  dest.right = static_cast<float>(right);
  dest.bottom = static_cast<float>(bottom);
  st->d2d_context->DrawBitmap(bitmap, &dest, 1.0f,
                              D2D1_INTERPOLATION_MODE_LINEAR, nullptr);
  st->d2d_context->PopAxisAlignedClip();
  bitmap->Release();
  return 0;
}

// ---------------------------------------------------------------------------
// R4.3 vector path rendering: ID2D1PathGeometry cache, stroke style cache,
// nested clip layers and styled baseline text. Geometry is uploaded once per
// cache key (content hash) and reused across frames; colors update per draw.
// ---------------------------------------------------------------------------

static uint64_t vector_hash_mix(uint64_t h, uint64_t v) {
  h ^= v;
  h *= 1099511628211ULL;
  return h;
}

static uint64_t vector_hash_double(uint64_t h, double d) {
  uint64_t bits = 0;
  memcpy(&bits, &d, sizeof(bits));
  return vector_hash_mix(h, bits);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_register_geometry(
    uint64_t handle, uint64_t key, double *commands, int32_t command_count,
    int32_t fill_rule) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context || !st->d2d_factory) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (commands == nullptr || command_count < 0) {
    set_error(PHASE_VECTOR_GEOMETRY_DECODE, E_INVALIDARG);
    return 1;
  }
  auto found = st->geometries.find(key);
  if (found != st->geometries.end()) {
    st->vector_hits += 1;
    return 0;
  }
  ID2D1PathGeometry *geom = nullptr;
  HRESULT hr = st->d2d_factory->CreatePathGeometry(&geom);
  if (FAILED(hr) || !geom) {
    set_error(PHASE_VECTOR_GEOMETRY_CREATE, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  ID2D1GeometrySink *sink = nullptr;
  hr = geom->Open(&sink);
  if (FAILED(hr) || !sink) {
    geom->Release();
    set_error(PHASE_VECTOR_GEOMETRY_CREATE, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  sink->SetFillMode(fill_rule == 1 ? D2D1_FILL_MODE_ALTERNATE
                                   : D2D1_FILL_MODE_WINDING);
  bool figure_open = false;
  bool have_current = false;
  D2D1_POINT_2F cur = {0.0f, 0.0f};
  for (int32_t i = 0; i < command_count; ++i) {
    const double *c = commands + static_cast<size_t>(i) * 7u;
    int32_t op = static_cast<int32_t>(c[0]);
    if (op == 0) {
      if (figure_open) {
        sink->EndFigure(D2D1_FIGURE_END_OPEN);
        figure_open = false;
      }
      cur.x = static_cast<float>(c[1]);
      cur.y = static_cast<float>(c[2]);
      sink->BeginFigure(cur, D2D1_FIGURE_BEGIN_FILLED);
      figure_open = true;
      have_current = true;
    } else if (op == 1) {
      D2D1_POINT_2F p = {static_cast<float>(c[1]),
                         static_cast<float>(c[2])};
      if (!figure_open) {
        sink->BeginFigure(have_current ? cur : p, D2D1_FIGURE_BEGIN_FILLED);
        figure_open = true;
      }
      sink->AddLine(p);
      cur = p;
    } else if (op == 2) {
      D2D1_QUADRATIC_BEZIER_SEGMENT seg = {};
      seg.point1 = {static_cast<float>(c[1]), static_cast<float>(c[2])};
      seg.point2 = {static_cast<float>(c[3]), static_cast<float>(c[4])};
      if (!figure_open) {
        sink->BeginFigure(cur, D2D1_FIGURE_BEGIN_FILLED);
        figure_open = true;
      }
      sink->AddQuadraticBezier(seg);
      cur = seg.point2;
    } else if (op == 3) {
      D2D1_BEZIER_SEGMENT seg = {};
      seg.point1 = {static_cast<float>(c[1]), static_cast<float>(c[2])};
      seg.point2 = {static_cast<float>(c[3]), static_cast<float>(c[4])};
      seg.point3 = {static_cast<float>(c[5]), static_cast<float>(c[6])};
      if (!figure_open) {
        sink->BeginFigure(cur, D2D1_FIGURE_BEGIN_FILLED);
        figure_open = true;
      }
      sink->AddBezier(seg);
      cur = seg.point3;
    } else if (op == 4) {
      if (figure_open) {
        sink->EndFigure(D2D1_FIGURE_END_CLOSED);
        figure_open = false;
      }
    }
  }
  if (figure_open) sink->EndFigure(D2D1_FIGURE_END_OPEN);
  hr = sink->Close();
  sink->Release();
  if (FAILED(hr)) {
    geom->Release();
    set_error(PHASE_VECTOR_GEOMETRY_CREATE, hr);
    return 1;
  }
  st->geometries[key] = geom;
  st->vector_uploads += 1;
  return 0;
}

static ID2D1StrokeStyle *vector_get_stroke_style(
    RendererState *st, double width, int32_t cap_n, int32_t join_n,
    double miter, double *dash, int32_t dash_count) {
  uint64_t h = 1469598103934665603ULL;
  h = vector_hash_double(h, width);
  h = vector_hash_mix(h, static_cast<uint64_t>(cap_n & 0xFF));
  h = vector_hash_mix(h, static_cast<uint64_t>(join_n & 0xFF));
  h = vector_hash_double(h, miter);
  h = vector_hash_mix(h, static_cast<uint64_t>(dash_count));
  for (int32_t i = 0; i < dash_count; ++i) {
    h = vector_hash_double(h, dash[i]);
  }
  auto found = st->stroke_styles.find(h);
  if (found != st->stroke_styles.end()) return found->second;
  D2D1_CAP_STYLE cap = D2D1_CAP_STYLE_FLAT;
  if (cap_n == 1) cap = D2D1_CAP_STYLE_ROUND;
  else if (cap_n == 2) cap = D2D1_CAP_STYLE_SQUARE;
  D2D1_LINE_JOIN join = D2D1_LINE_JOIN_MITER;
  if (join_n == 1) join = D2D1_LINE_JOIN_ROUND;
  else if (join_n == 2) join = D2D1_LINE_JOIN_BEVEL;
  D2D1_STROKE_STYLE_PROPERTIES props = {};
  props.startCap = cap;
  props.endCap = cap;
  props.dashCap = D2D1_CAP_STYLE_FLAT;
  props.lineJoin = join;
  props.miterLimit = static_cast<float>(miter);
  props.dashStyle = dash_count > 0 ? D2D1_DASH_STYLE_CUSTOM
                                   : D2D1_DASH_STYLE_SOLID;
  props.dashOffset = 0.0f;
  std::vector<FLOAT> dashes;
  for (int32_t i = 0; i < dash_count; ++i) {
    double w = width > 1.0e-9 ? width : 1.0;
    dashes.push_back(static_cast<float>(dash[i] / w));
  }
  ID2D1StrokeStyle *style = nullptr;
  HRESULT hr = st->d2d_factory->CreateStrokeStyle(
      &props, dashes.empty() ? nullptr : dashes.data(),
      static_cast<UINT32>(dashes.size()), &style);
  if (FAILED(hr) || !style) {
    set_error(PHASE_VECTOR_STROKE_STYLE, FAILED(hr) ? hr : E_FAIL);
    return nullptr;
  }
  st->stroke_styles[h] = style;
  return style;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_draw_geometry(
    uint64_t handle, uint64_t key, double a, double b, double c, double d,
    double e, double f, double frame_scale, uint32_t fill_argb,
    int32_t has_fill, uint32_t stroke_argb, int32_t has_stroke,
    double stroke_width, int32_t cap, int32_t join, double miter_limit,
    double *dash, int32_t dash_count) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context || !st->brush) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  auto found = st->geometries.find(key);
  if (found == st->geometries.end() || !found->second) {
    set_error(PHASE_VECTOR_MISSING, E_INVALIDARG);
    return 1;
  }
  clear_error();
  ID2D1PathGeometry *geom = found->second;
  double s = frame_scale > 0.0 ? frame_scale : 1.0;
  D2D1_MATRIX_3X2_F m = {static_cast<float>(a * s),
                         static_cast<float>(b * s),
                         static_cast<float>(c * s),
                         static_cast<float>(d * s),
                         static_cast<float>(e * s),
                         static_cast<float>(f * s)};
  st->d2d_context->SetTransform(&m);
  if (has_fill) {
    D2D1_COLOR_F color = {};
    fill_color(fill_argb, &color);
    st->brush->SetColor(color);
    st->d2d_context->FillGeometry(geom, st->brush);
  }
  if (has_stroke && stroke_width > 0.0) {
    ID2D1StrokeStyle *style = vector_get_stroke_style(
        st, stroke_width, cap, join, miter_limit, dash, dash_count);
    if (!style && g_error_phase != PHASE_NONE) return 1;
    D2D1_COLOR_F color = {};
    fill_color(stroke_argb, &color);
    st->brush->SetColor(color);
    st->d2d_context->DrawGeometry(geom, st->brush,
                                  static_cast<float>(stroke_width), style);
  }
  st->vector_draws += 1;
  return 0;
}

// Vector primitives leave their object transform on the shared device context.
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_restore_frame(
    uint64_t handle, double scale) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  const float s = static_cast<float>(scale);
  const D2D1_MATRIX_3X2_F frame = {s, 0, 0, s, 0, 0};
  st->d2d_context->SetTransform(frame);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_push_clip_rect(
    uint64_t handle, double left, double top, double right, double bottom,
    double frame_scale) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  double s = frame_scale > 0.0 ? frame_scale : 1.0;
  D2D1_MATRIX_3X2_F scale_m = {static_cast<float>(s), 0.0f, 0.0f,
                               static_cast<float>(s), 0.0f, 0.0f};
  st->d2d_context->SetTransform(&scale_m);
  D2D1_RECT_F clip = {static_cast<float>(left), static_cast<float>(top),
                      static_cast<float>(right), static_cast<float>(bottom)};
  st->d2d_context->PushAxisAlignedClip(&clip,
                                       D2D1_ANTIALIAS_MODE_ALIASED);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_pop_clip_rect(
    uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  st->d2d_context->PopAxisAlignedClip();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_push_clip_geometry(
    uint64_t handle, uint64_t key, double a, double b, double c, double d,
    double e, double f, double frame_scale) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  auto found = st->geometries.find(key);
  if (found == st->geometries.end() || !found->second) {
    set_error(PHASE_VECTOR_MISSING, E_INVALIDARG);
    return 1;
  }
  clear_error();
  double s = frame_scale > 0.0 ? frame_scale : 1.0;
  ID2D1Layer *layer = nullptr;
  HRESULT hr = st->d2d_context->CreateLayer(nullptr, &layer);
  if (FAILED(hr) || !layer) {
    set_error(PHASE_VECTOR_LAYER_PUSH, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  D2D1_LAYER_PARAMETERS1 params = {};
  params.contentBounds.left = -1.0e7f;
  params.contentBounds.top = -1.0e7f;
  params.contentBounds.right = 1.0e7f;
  params.contentBounds.bottom = 1.0e7f;
  params.geometricMask = found->second;
  params.maskAntialiasMode = D2D1_ANTIALIAS_MODE_PER_PRIMITIVE;
  params.maskTransform = D2D1_MATRIX_3X2_F{
      static_cast<float>(a * s), static_cast<float>(b * s),
      static_cast<float>(c * s), static_cast<float>(d * s),
      static_cast<float>(e * s), static_cast<float>(f * s)};
  params.opacity = 1.0f;
  params.layerOptions = D2D1_LAYER_OPTIONS1_NONE;
  // maskTransform already maps local coordinates to device pixels.
  // PushLayer also applies the context transform left by the previous draw.
  const D2D1_MATRIX_3X2_F identity = {1, 0, 0, 1, 0, 0};
  st->d2d_context->SetTransform(&identity);
  st->d2d_context->PushLayer(&params, layer);
  st->layer_stack.push_back(layer);
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_pop_clip_geometry(
    uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  if (st->layer_stack.empty()) {
    set_error(PHASE_VECTOR_LAYER_PUSH, E_FAIL);
    return 1;
  }
  ID2D1Layer *layer = st->layer_stack.back();
  st->layer_stack.pop_back();
  st->d2d_context->PopLayer();
  if (layer) layer->Release();
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_draw_text_styled(
    uint64_t handle, moonbit_bytes_t text, int32_t text_len,
    moonbit_bytes_t family, int32_t family_len, double x, double baseline_y,
    double font_size, int32_t bold, int32_t italic, int32_t anchor,
    uint32_t argb, double a, double b, double c, double d, double e,
    double f, double frame_scale) {
  RendererState *st = as_renderer(handle);
  if (!st || !st->d2d_context || !st->brush) {
    set_error(PHASE_INVALID_HANDLE, E_INVALIDARG);
    return 1;
  }
  clear_error();
  if (!st->dwrite_factory) {
    set_error(PHASE_DWRITE_CREATE_FACTORY, E_FAIL);
    return 1;
  }
  if (!(font_size > 0.0) || !(font_size <= 100000.0) || text_len < 0) {
    set_error(PHASE_DWRITE_CREATE_LAYOUT, E_INVALIDARG);
    return 1;
  }
  std::vector<uint16_t> wtext =
      decode_utf8_for_dwrite(reinterpret_cast<const uint8_t *>(text), text_len);
  if (wtext.empty()) return 0;
  std::vector<uint16_t> wfamily = decode_utf8_for_dwrite(
      reinterpret_cast<const uint8_t *>(family), family_len);
  if (wfamily.empty()) {
    const char *def = "Segoe UI";
    while (*def) wfamily.push_back(static_cast<uint16_t>(*def++));
  }
  wfamily.push_back(0);
  IDWriteTextFormat *format = nullptr;
  HRESULT hr = st->dwrite_factory->CreateTextFormat(
      reinterpret_cast<const WCHAR *>(wfamily.data()), nullptr,
      bold ? DWRITE_FONT_WEIGHT_BOLD : DWRITE_FONT_WEIGHT_NORMAL,
      italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL, static_cast<FLOAT>(font_size), L"en-US",
      &format);
  if (FAILED(hr) || !format) {
    set_error(PHASE_DWRITE_CREATE_FORMAT, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
  IDWriteTextLayout *layout = nullptr;
  hr = st->dwrite_factory->CreateTextLayout(
      reinterpret_cast<const WCHAR *>(wtext.data()),
      static_cast<UINT32>(wtext.size()), format, 10000000.0f, 10000000.0f,
      &layout);
  format->Release();
  if (FAILED(hr) || !layout) {
    set_error(PHASE_DWRITE_CREATE_LAYOUT, FAILED(hr) ? hr : E_FAIL);
    return 1;
  }
  DWRITE_TEXT_METRICS tm = {};
  layout->GetMetrics(&tm);
  DWRITE_LINE_METRICS line = {};
  UINT32 line_count = 0;
  layout->GetLineMetrics(&line, 1, &line_count);
  float ascent = line_count > 0 ? line.baseline
                                : static_cast<float>(font_size * 0.8);
  float width = tm.widthIncludingTrailingWhitespace;
  float x0 = static_cast<float>(x);
  if (anchor == 1) x0 -= width * 0.5f;
  else if (anchor == 2) x0 -= width;
  double s = frame_scale > 0.0 ? frame_scale : 1.0;
  D2D1_MATRIX_3X2_F m = {static_cast<float>(a * s),
                         static_cast<float>(b * s),
                         static_cast<float>(c * s),
                         static_cast<float>(d * s),
                         static_cast<float>(e * s),
                         static_cast<float>(f * s)};
  st->d2d_context->SetTransform(&m);
  D2D1_COLOR_F color = {};
  fill_color(argb, &color);
  st->brush->SetColor(color);
  D2D1_POINT_2F origin = {x0,
                          static_cast<float>(baseline_y) - ascent};
  st->d2d_context->DrawTextLayout(origin, layout, st->brush,
                                  D2D1_DRAW_TEXT_OPTIONS_CLIP);
  layout->Release();
  st->vector_draws += 1;
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_vector_cache_stats(
    uint64_t handle, int32_t *out) {
  RendererState *st = as_renderer(handle);
  if (!st || out == nullptr) return 1;
  out[0] = st->vector_uploads;
  out[1] = st->vector_hits;
  out[2] = static_cast<int32_t>(st->geometries.size());
  out[3] = static_cast<int32_t>(st->stroke_styles.size());
  out[4] = st->vector_draws;
  out[5] = static_cast<int32_t>(st->layer_stack.size());
  return 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_renderer_clear_vector_cache(
    uint64_t handle) {
  RendererState *st = as_renderer(handle);
  if (!st) return 1;
  clear_error();
  if (!st->layer_stack.empty()) {
    set_error(PHASE_VECTOR_LAYER_PUSH, E_INVALIDARG);
    return 1;
  }
  for (auto &kv : st->geometries) {
    if (kv.second) kv.second->Release();
  }
  st->geometries.clear();
  for (auto &kv : st->stroke_styles) {
    if (kv.second) kv.second->Release();
  }
  st->stroke_styles.clear();
  st->vector_uploads = 0;
  st->vector_hits = 0;
  st->vector_draws = 0;
  return 0;
}

// ---------------------------------------------------------------------------
// Test fixture helpers. These are package-private and used only by
// renderer_wbtest.mbt to create a headless WARP D3D11 device.
// ---------------------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_d2d_fixture_create(uint32_t flags) {
  clear_error();
  FixtureState *fx = new FixtureState();
  if (!fx) {
    set_error(PHASE_FIXTURE_CREATE_DEVICE, E_OUTOFMEMORY);
    return 0;
  }
  D3D_FEATURE_LEVEL fl = D3D_FEATURE_LEVEL_11_0;
  HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags,
                                 nullptr, 0, D3D11_SDK_VERSION, &fx->device, &fl,
                                 &fx->immediate);
  if (FAILED(hr) || !fx->device || !fx->immediate) {
    set_error(PHASE_FIXTURE_CREATE_DEVICE, FAILED(hr) ? hr : E_FAIL);
    if (fx->immediate) fx->immediate->Release();
    if (fx->device) fx->device->Release();
    delete fx;
    return 0;
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(fx));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_d2d_fixture_device(uint64_t handle) {
  FixtureState *fx = as_fixture(handle);
  if (!fx || !fx->device) return 0;
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(fx->device));
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_d2d_fixture_refcount(uint64_t handle) {
  FixtureState *fx = as_fixture(handle);
  if (!fx || !fx->device) return -1;
  ULONG after_add = fx->device->AddRef();
  fx->device->Release();
  return static_cast<int32_t>(after_add) - 1;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_d2d_fixture_create_texture(
    uint64_t handle, int32_t width, int32_t height, uint32_t argb) {
  FixtureState *fx = as_fixture(handle);
  if (!fx || !fx->device || width <= 0 || height <= 0) return 0;
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = static_cast<UINT>(width);
  desc.Height = static_cast<UINT>(height);
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.SampleDesc.Quality = 0;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  desc.CPUAccessFlags = 0;
  desc.MiscFlags = 0;
  std::vector<uint32_t> pixels(
      static_cast<size_t>(width) * static_cast<size_t>(height), argb);
  D3D11_SUBRESOURCE_DATA init = {};
  init.pSysMem = pixels.data();
  init.SysMemPitch = static_cast<UINT>(width * 4);
  ID3D11Texture2D *texture = nullptr;
  HRESULT hr = fx->device->CreateTexture2D(&desc, &init, &texture);
  if (FAILED(hr) || !texture) return 0;
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(texture));
}

extern "C" MOONBIT_FFI_EXPORT void cairn_d2d_fixture_release_texture(
    uint64_t texture_handle) {
  if (texture_handle == 0) return;
  ID3D11Texture2D *texture = reinterpret_cast<ID3D11Texture2D *>(
      static_cast<uintptr_t>(texture_handle));
  texture->Release();
}

extern "C" MOONBIT_FFI_EXPORT void cairn_d2d_fixture_free(uint64_t handle) {
  FixtureState *fx = as_fixture(handle);
  if (!fx) return;
  if (fx->immediate) fx->immediate->Release();
  if (fx->device) fx->device->Release();
  delete fx;
}
