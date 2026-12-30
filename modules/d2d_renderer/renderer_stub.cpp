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
#include <d2d1_1.h>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d2d1.lib")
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
  int32_t width = 0;
  int32_t height = 0;
};

struct FixtureState {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *immediate = nullptr;
};

void release_renderer_state(RendererState *st) {
  if (!st) return;
  if (st->d2d_context) {
    st->d2d_context->SetTarget(nullptr);
    st->d2d_context->Release();
    st->d2d_context = nullptr;
  }
  if (st->brush) {
    st->brush->Release();
    st->brush = nullptr;
  }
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

extern "C" MOONBIT_FFI_EXPORT void cairn_d2d_fixture_free(uint64_t handle) {
  FixtureState *fx = as_fixture(handle);
  if (!fx) return;
  if (fx->immediate) fx->immediate->Release();
  if (fx->device) fx->device->Release();
  delete fx;
}
