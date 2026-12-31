// D04 native canvas host stub: independent offscreen D3D11 host.
//
// Creates a D3D11 device with an explicitly requested driver type
// (HARDWARE or WARP, never a silent fallback), queries and records the actual
// DXGI adapter name, owns an offscreen BGRA8/RGBA8 render-target texture plus
// staging readback texture, compiles two minimal HLSL shaders at runtime via
// d3dcompiler_47.dll (loaded dynamically; no extra import lib), keeps one
// cached dynamic vertex buffer keyed by (resource generation, data version,
// content hash), draws axis-aligned blocks/points/lines and clipped line
// geometry as triangles, and reads the full target back using the staging
// RowPitch and the target's channel order. No window, swapchain or popup is
// ever created; the system GPU is never forcibly reset.
//
// FFI boundary: fixed-width integers/doubles, opaque UInt64 host handles,
// UTF-8 moonbit_bytes_t for adapter names, borrowed moonbit_bytes_t command
// stream on upload, owned moonbit_bytes_t readback. No MoonBit GC pointer is
// retained across calls or shared across threads.

#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <moonbit.h>

#ifdef _WIN32

#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <d3dcompiler.h>

#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <new>
#include <string>
#include <vector>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")

namespace {

enum CanvasStage : int32_t {
  STAGE_NONE = 0,
  STAGE_CREATE_DEVICE = 1,
  STAGE_GET_DXGI_DEVICE = 2,
  STAGE_GET_ADAPTER = 3,
  STAGE_GET_ADAPTER_DESC = 4,
  STAGE_CREATE_TARGET_TEXTURE = 5,
  STAGE_CREATE_RTV = 6,
  STAGE_CREATE_STAGING_TEXTURE = 7,
  STAGE_CREATE_VERTEX_SHADER = 8,
  STAGE_CREATE_PIXEL_SHADER = 9,
  STAGE_CREATE_INPUT_LAYOUT = 10,
  STAGE_CREATE_VERTEX_BUFFER = 11,
  STAGE_MAP_VERTEX_BUFFER = 12,
  STAGE_PARSE_COMMAND_STREAM = 13,
  STAGE_DRAW = 14,
  STAGE_READBACK_COPY = 15,
  STAGE_READBACK_MAP = 16,
  STAGE_READBACK_BUFFER = 17,
  STAGE_STALE = 18,
  STAGE_REBUILD = 19,
  STAGE_CREATE_BLEND_STATE = 20,
  STAGE_CREATE_RASTERIZER_STATE = 21,
  STAGE_LOAD_D3DCOMPILER = 22,
  STAGE_D3DCOMPILE = 23,
  STAGE_INVALID_ARGUMENT = 24,
  STAGE_INVALID_HANDLE = 25,
};

// D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION.
constexpr int32_t kCanvasMaxDimension = 16384;

static int32_t g_last_hresult = 0;
static int32_t g_last_stage = STAGE_NONE;

static int32_t g_live_hosts = 0;
static int32_t g_created_hosts = 0;
static int32_t g_destroyed_hosts = 0;
static int32_t g_live_devices = 0;
static int32_t g_live_textures = 0;
static int32_t g_created_textures = 0;
static int32_t g_destroyed_textures = 0;
static int32_t g_live_buffers = 0;
static int32_t g_created_buffers = 0;
static int32_t g_destroyed_buffers = 0;

static void canvas_set_error(int32_t hresult, int32_t stage) {
  g_last_hresult = hresult;
  g_last_stage = stage;
}

static moonbit_bytes_t canvas_bytes_from_string(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)s.size(), 0);
  if (out && !s.empty()) {
    memcpy(out, s.data(), s.size());
  }
  return out;
}

static std::string canvas_wide_to_utf8(const wchar_t *w) {
  if (!w) {
    return std::string();
  }
  int len = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) {
    return std::string();
  }
  std::string s((size_t)len, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], len, nullptr, nullptr);
  s.resize((size_t)(len - 1));
  return s;
}

typedef HRESULT(WINAPI *CairnD3DCompileFn)(
    LPCVOID pSrcData, SIZE_T SrcDataSize, LPCSTR pSourceName,
    const D3D_SHADER_MACRO *pDefines, ID3DInclude *pInclude,
    LPCSTR pEntrypoint, LPCSTR pTarget, UINT Flags1, UINT Flags2,
    ID3DBlob **ppCode, ID3DBlob **ppErrorMsgs);

static HMODULE g_d3dcompiler_module = nullptr;
static CairnD3DCompileFn g_d3dcompile = nullptr;

static bool canvas_ensure_d3dcompiler() {
  if (g_d3dcompile != nullptr) {
    return true;
  }
  if (g_d3dcompiler_module == nullptr) {
    g_d3dcompiler_module = LoadLibraryW(L"d3dcompiler_47.dll");
    if (g_d3dcompiler_module == nullptr) {
      canvas_set_error((int32_t)HRESULT_FROM_WIN32(GetLastError()),
                       STAGE_LOAD_D3DCOMPILER);
      return false;
    }
  }
  g_d3dcompile =
      (CairnD3DCompileFn)GetProcAddress(g_d3dcompiler_module, "D3DCompile");
  if (g_d3dcompile == nullptr) {
    canvas_set_error((int32_t)E_FAIL, STAGE_LOAD_D3DCOMPILER);
    return false;
  }
  return true;
}

struct CanvasVertex {
  float x;
  float y;
  float r;
  float g;
  float b;
  float a;
};

struct CanvasHost {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  // Attached hosts borrow the application's render device/context (AddRef'ed)
  // and must never ClearState/Flush that shared context on release, nor count
  // it as an owned device.
  bool owns_device = true;
  uint64_t attached_device_ptr = 0;
  ID3D11Texture2D *target = nullptr;
  ID3D11RenderTargetView *rtv = nullptr;
  ID3D11Texture2D *staging = nullptr;
  ID3D11VertexShader *vs = nullptr;
  ID3D11PixelShader *ps = nullptr;
  ID3D11InputLayout *layout = nullptr;
  ID3D11Buffer *vb = nullptr;
  UINT vb_capacity = 0;
  UINT vertex_count = 0;
  ID3D11RasterizerState *raster = nullptr;
  ID3D11BlendState *blend = nullptr;
  int32_t kind = 0;
  int32_t format = 0;
  int32_t width = 0;
  int32_t height = 0;
  std::string adapter_name;
  int32_t adapter_is_software = 0;
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  int32_t feature_level = 0;
  uint32_t luid_low = 0;
  int32_t luid_high = 0;
  int32_t resource_generation = 1;
  bool cache_valid = false;
  int32_t cached_generation = 0;
  int64_t cached_data_version = 0;
  uint64_t cached_content_hash = 0;
  int32_t active_handle_token = 0;
  int32_t next_handle_token = 0;
  int32_t last_row_pitch = 0;
  int32_t uploads = 0;
  int32_t cache_hits = 0;
  int32_t rejected = 0;
  int32_t draw_calls = 0;
  int32_t rebuilds = 0;
};

static CanvasHost *as_host(uint64_t handle) {
  if (handle == 0) {
    return nullptr;
  }
  return reinterpret_cast<CanvasHost *>((uintptr_t)handle);
}

static void track_create_texture() {
  g_live_textures++;
  g_created_textures++;
}

static void track_release_texture() {
  g_live_textures--;
  g_destroyed_textures++;
}

static void track_create_buffer() {
  g_live_buffers++;
  g_created_buffers++;
}

static void track_release_buffer() {
  g_live_buffers--;
  g_destroyed_buffers++;
}

static void release_pipeline(CanvasHost *st) {
  if (!st) {
    return;
  }
  if (st->context && st->owns_device) {
    st->context->ClearState();
    st->context->Flush();
  }
  if (st->vb) {
    st->vb->Release();
    st->vb = nullptr;
    st->vb_capacity = 0;
    track_release_buffer();
  }
  st->vertex_count = 0;
  if (st->rtv) {
    st->rtv->Release();
    st->rtv = nullptr;
  }
  if (st->staging) {
    st->staging->Release();
    st->staging = nullptr;
    track_release_texture();
  }
  if (st->target) {
    st->target->Release();
    st->target = nullptr;
    track_release_texture();
  }
  if (st->layout) {
    st->layout->Release();
    st->layout = nullptr;
  }
  if (st->vs) {
    st->vs->Release();
    st->vs = nullptr;
  }
  if (st->ps) {
    st->ps->Release();
    st->ps = nullptr;
  }
  if (st->raster) {
    st->raster->Release();
    st->raster = nullptr;
  }
  if (st->blend) {
    st->blend->Release();
    st->blend = nullptr;
  }
  if (st->context) {
    st->context->Release();
    st->context = nullptr;
  }
  if (st->device) {
    st->device->Release();
    st->device = nullptr;
    if (st->owns_device) {
      g_live_devices--;
    }
  }
}

static const char *kCanvasVS =
    "struct VSIn { float2 pos : POSITION; float4 color : COLOR; };\n"
    "struct PSIn { float4 pos : SV_POSITION; float4 color : COLOR; };\n"
    "PSIn vs_main(VSIn input) {\n"
    "  PSIn o;\n"
    "  o.pos = float4(input.pos, 0.0f, 1.0f);\n"
    "  o.color = input.color;\n"
    "  return o;\n"
    "}\n";

static const char *kCanvasPS =
    "struct PSIn { float4 pos : SV_POSITION; float4 color : COLOR; };\n"
    "float4 ps_main(PSIn input) : SV_Target {\n"
    "  return input.color;\n"
    "}\n";

static bool create_pipeline(CanvasHost *st) {
  DXGI_FORMAT dxgi_format =
      st->format == 1 ? DXGI_FORMAT_R8G8B8A8_UNORM : DXGI_FORMAT_B8G8R8A8_UNORM;
  D3D11_TEXTURE2D_DESC target_desc = {};
  target_desc.Width = (UINT)st->width;
  target_desc.Height = (UINT)st->height;
  target_desc.MipLevels = 1;
  target_desc.ArraySize = 1;
  target_desc.Format = dxgi_format;
  target_desc.SampleDesc.Count = 1;
  target_desc.SampleDesc.Quality = 0;
  target_desc.Usage = D3D11_USAGE_DEFAULT;
  target_desc.BindFlags = D3D11_BIND_RENDER_TARGET;
  target_desc.CPUAccessFlags = 0;
  target_desc.MiscFlags = 0;
  HRESULT hr = st->device->CreateTexture2D(&target_desc, nullptr, &st->target);
  if (FAILED(hr) || !st->target) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_TARGET_TEXTURE);
    return false;
  }
  track_create_texture();
  hr = st->device->CreateRenderTargetView(st->target, nullptr, &st->rtv);
  if (FAILED(hr) || !st->rtv) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_RTV);
    return false;
  }
  D3D11_TEXTURE2D_DESC staging_desc = target_desc;
  staging_desc.Usage = D3D11_USAGE_STAGING;
  staging_desc.BindFlags = 0;
  staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  hr = st->device->CreateTexture2D(&staging_desc, nullptr, &st->staging);
  if (FAILED(hr) || !st->staging) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_STAGING_TEXTURE);
    return false;
  }
  track_create_texture();

  if (!canvas_ensure_d3dcompiler()) {
    return false;
  }
  ID3DBlob *vs_blob = nullptr;
  ID3DBlob *vs_err = nullptr;
  hr = g_d3dcompile(kCanvasVS, strlen(kCanvasVS), "canvas_vs", nullptr, nullptr,
                    "vs_main", "vs_4_0", 0, 0, &vs_blob, &vs_err);
  if (FAILED(hr) || !vs_blob) {
    if (vs_err) vs_err->Release();
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_D3DCOMPILE);
    return false;
  }
  if (vs_err) vs_err->Release();
  hr = st->device->CreateVertexShader(vs_blob->GetBufferPointer(),
                                      vs_blob->GetBufferSize(), nullptr,
                                      &st->vs);
  if (FAILED(hr) || !st->vs) {
    vs_blob->Release();
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_VERTEX_SHADER);
    return false;
  }
  D3D11_INPUT_ELEMENT_DESC elements[2] = {
      {"POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0,
       D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"COLOR", 0, DXGI_FORMAT_R32G32B32A32_FLOAT, 0, 8,
       D3D11_INPUT_PER_VERTEX_DATA, 0},
  };
  hr = st->device->CreateInputLayout(
      elements, 2, vs_blob->GetBufferPointer(), vs_blob->GetBufferSize(),
      &st->layout);
  vs_blob->Release();
  if (FAILED(hr) || !st->layout) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_INPUT_LAYOUT);
    return false;
  }
  ID3DBlob *ps_blob = nullptr;
  ID3DBlob *ps_err = nullptr;
  hr = g_d3dcompile(kCanvasPS, strlen(kCanvasPS), "canvas_ps", nullptr, nullptr,
                    "ps_main", "ps_4_0", 0, 0, &ps_blob, &ps_err);
  if (FAILED(hr) || !ps_blob) {
    if (ps_err) ps_err->Release();
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_D3DCOMPILE);
    return false;
  }
  if (ps_err) ps_err->Release();
  hr = st->device->CreatePixelShader(ps_blob->GetBufferPointer(),
                                     ps_blob->GetBufferSize(), nullptr,
                                     &st->ps);
  ps_blob->Release();
  if (FAILED(hr) || !st->ps) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_PIXEL_SHADER);
    return false;
  }

  D3D11_RASTERIZER_DESC raster_desc = {};
  raster_desc.FillMode = D3D11_FILL_SOLID;
  raster_desc.CullMode = D3D11_CULL_NONE;
  raster_desc.FrontCounterClockwise = FALSE;
  raster_desc.DepthClipEnable = TRUE;
  raster_desc.ScissorEnable = FALSE;
  raster_desc.MultisampleEnable = FALSE;
  raster_desc.AntialiasedLineEnable = FALSE;
  hr = st->device->CreateRasterizerState(&raster_desc, &st->raster);
  if (FAILED(hr) || !st->raster) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_RASTERIZER_STATE);
    return false;
  }
  D3D11_BLEND_DESC blend_desc = {};
  blend_desc.AlphaToCoverageEnable = FALSE;
  blend_desc.IndependentBlendEnable = FALSE;
  blend_desc.RenderTarget[0].BlendEnable = TRUE;
  blend_desc.RenderTarget[0].SrcBlend = D3D11_BLEND_ONE;
  blend_desc.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
  blend_desc.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
  blend_desc.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
  blend_desc.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
  blend_desc.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
  blend_desc.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
  hr = st->device->CreateBlendState(&blend_desc, &st->blend);
  if (FAILED(hr) || !st->blend) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_BLEND_STATE);
    return false;
  }
  // Start with a defined transparent target so readback before draw is stable.
  FLOAT zero[4] = {0.0f, 0.0f, 0.0f, 0.0f};
  st->context->ClearRenderTargetView(st->rtv, zero);
  return true;
}

static bool create_device(CanvasHost *st) {
  static const D3D_FEATURE_LEVEL levels[] = {
      D3D_FEATURE_LEVEL_11_1,
      D3D_FEATURE_LEVEL_11_0,
      D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0,
  };
  D3D_DRIVER_TYPE driver =
      st->kind == 1 ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE;
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  D3D_FEATURE_LEVEL obtained = (D3D_FEATURE_LEVEL)0;
  HRESULT hr = D3D11CreateDevice(
      nullptr, driver, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels,
      (UINT)(sizeof(levels) / sizeof(levels[0])), D3D11_SDK_VERSION, &device,
      &obtained, &context);
  if (FAILED(hr) || !device || !context) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_CREATE_DEVICE);
    if (context) context->Release();
    if (device) device->Release();
    return false;
  }
  st->device = device;
  st->context = context;
  st->feature_level = (int32_t)obtained;
  g_live_devices++;

  IDXGIDevice *dxgi_device = nullptr;
  hr = device->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi_device);
  if (FAILED(hr) || !dxgi_device) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_GET_DXGI_DEVICE);
    release_pipeline(st);
    return false;
  }
  IDXGIAdapter *adapter = nullptr;
  hr = dxgi_device->GetAdapter(&adapter);
  dxgi_device->Release();
  if (FAILED(hr) || !adapter) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_GET_ADAPTER);
    release_pipeline(st);
    return false;
  }
  bool filled = false;
  IDXGIAdapter1 *adapter1 = nullptr;
  hr = adapter->QueryInterface(__uuidof(IDXGIAdapter1), (void **)&adapter1);
  if (SUCCEEDED(hr) && adapter1) {
    DXGI_ADAPTER_DESC1 desc1 = {};
    hr = adapter1->GetDesc1(&desc1);
    if (SUCCEEDED(hr)) {
      st->adapter_name = canvas_wide_to_utf8(desc1.Description);
      st->adapter_is_software =
          (desc1.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? 1 : 0;
      st->vendor_id = desc1.VendorId;
      st->device_id = desc1.DeviceId;
      st->luid_low = desc1.AdapterLuid.LowPart;
      st->luid_high = (int32_t)desc1.AdapterLuid.HighPart;
      filled = true;
    }
    adapter1->Release();
  }
  if (!filled) {
    DXGI_ADAPTER_DESC desc = {};
    hr = adapter->GetDesc(&desc);
    if (FAILED(hr)) {
      adapter->Release();
      canvas_set_error((int32_t)hr, STAGE_GET_ADAPTER_DESC);
      release_pipeline(st);
      return false;
    }
    st->adapter_name = canvas_wide_to_utf8(desc.Description);
    st->adapter_is_software = st->kind == 1 ? 1 : 0;
    st->vendor_id = desc.VendorId;
    st->device_id = desc.DeviceId;
    st->luid_low = desc.AdapterLuid.LowPart;
    st->luid_high = (int32_t)desc.AdapterLuid.HighPart;
  }
  adapter->Release();
  if (!create_pipeline(st)) {
    release_pipeline(st);
    return false;
  }
  return true;
}

static void emit_vertex(std::vector<CanvasVertex> &out, double px, double py,
                        uint32_t argb, int32_t width, int32_t height) {
  CanvasVertex v;
  v.x = (float)((px / (double)width) * 2.0 - 1.0);
  v.y = (float)(1.0 - (py / (double)height) * 2.0);
  uint32_t a8 = (argb >> 24) & 0xFFu;
  uint32_t r8 = (argb >> 16) & 0xFFu;
  uint32_t g8 = (argb >> 8) & 0xFFu;
  uint32_t b8 = argb & 0xFFu;
  float a = (float)a8 / 255.0f;
  v.r = ((float)r8 / 255.0f) * a;
  v.g = ((float)g8 / 255.0f) * a;
  v.b = ((float)b8 / 255.0f) * a;
  v.a = a;
  out.push_back(v);
}

static void emit_rect_raw(std::vector<CanvasVertex> &out, const CanvasHost *st,
                          double l, double t, double r, double b,
                          uint32_t color) {
  const int32_t w = st->width;
  const int32_t h = st->height;
  emit_vertex(out, l, t, color, w, h);
  emit_vertex(out, r, t, color, w, h);
  emit_vertex(out, l, b, color, w, h);
  emit_vertex(out, r, t, color, w, h);
  emit_vertex(out, r, b, color, w, h);
  emit_vertex(out, l, b, color, w, h);
}

struct CanvasClip {
  double l;
  double t;
  double r;
  double b;
};

static bool finite_d(double x) {
  return std::isfinite(x) != 0;
}

static void emit_rect_clipped(std::vector<CanvasVertex> &out,
                              const CanvasHost *st, const CanvasClip &clip,
                              double l, double t, double r, double b,
                              uint32_t color) {
  if (!finite_d(l) || !finite_d(t) || !finite_d(r) || !finite_d(b)) {
    return;
  }
  if (l < clip.l) l = clip.l;
  if (t < clip.t) t = clip.t;
  if (r > clip.r) r = clip.r;
  if (b > clip.b) b = clip.b;
  if (!(l < r) || !(t < b)) {
    return;
  }
  emit_rect_raw(out, st, l, t, r, b, color);
}

static bool clip_segment(double &x0, double &y0, double &x1, double &y1,
                         const CanvasClip &clip) {
  double t0 = 0.0;
  double t1 = 1.0;
  double dx = x1 - x0;
  double dy = y1 - y0;
  double ps[4] = {-dx, dx, -dy, dy};
  double qs[4] = {x0 - clip.l, clip.r - x0, y0 - clip.t, clip.b - y0};
  for (int i = 0; i < 4; i++) {
    if (ps[i] == 0.0) {
      if (qs[i] < 0.0) return false;
    } else {
      double t = qs[i] / ps[i];
      if (ps[i] < 0.0) {
        if (t > t1) return false;
        if (t > t0) t0 = t;
      } else {
        if (t < t0) return false;
        if (t < t1) t1 = t;
      }
    }
  }
  double nx0 = x0 + t0 * dx;
  double ny0 = y0 + t0 * dy;
  double nx1 = x0 + t1 * dx;
  double ny1 = y0 + t1 * dy;
  x0 = nx0;
  y0 = ny0;
  x1 = nx1;
  y1 = ny1;
  return true;
}

static void emit_line_clipped(std::vector<CanvasVertex> &out,
                              const CanvasHost *st, const CanvasClip &clip,
                              double x1, double y1, double x2, double y2,
                              double width, uint32_t color) {
  if (!finite_d(x1) || !finite_d(y1) || !finite_d(x2) || !finite_d(y2) ||
      !finite_d(width) || !(width > 0.0)) {
    return;
  }
  if (x1 == x2) {
    double l = x1 - width * 0.5;
    double r = x1 + width * 0.5;
    double t = y1 < y2 ? y1 : y2;
    double b = y1 > y2 ? y1 : y2;
    emit_rect_clipped(out, st, clip, l, t, r, b, color);
    return;
  }
  if (y1 == y2) {
    double l = x1 < x2 ? x1 : x2;
    double r = x1 > x2 ? x1 : x2;
    double t = y1 - width * 0.5;
    double b = y1 + width * 0.5;
    emit_rect_clipped(out, st, clip, l, t, r, b, color);
    return;
  }
  // General diagonal: clip the centerline, then expand an oriented quad.
  double cx1 = x1;
  double cy1 = y1;
  double cx2 = x2;
  double cy2 = y2;
  if (!clip_segment(cx1, cy1, cx2, cy2, clip)) {
    return;
  }
  double dx = cx2 - cx1;
  double dy = cy2 - cy1;
  double len = sqrt(dx * dx + dy * dy);
  if (!(len > 0.0)) {
    return;
  }
  double nx = -dy / len * width * 0.5;
  double ny = dx / len * width * 0.5;
  const int32_t w = st->width;
  const int32_t h = st->height;
  emit_vertex(out, cx1 + nx, cy1 + ny, color, w, h);
  emit_vertex(out, cx2 + nx, cy2 + ny, color, w, h);
  emit_vertex(out, cx1 - nx, cy1 - ny, color, w, h);
  emit_vertex(out, cx2 + nx, cy2 + ny, color, w, h);
  emit_vertex(out, cx2 - nx, cy2 - ny, color, w, h);
  emit_vertex(out, cx1 - nx, cy1 - ny, color, w, h);
}

struct CanvasReader {
  const uint8_t *data;
  int32_t len;
  int32_t pos = 0;
  bool ok = true;

  bool remaining_at_least(int64_t n) const {
    if (!ok || n < 0) return false;
    int64_t rem = (int64_t)len - (int64_t)pos;
    return rem >= n;
  }
  uint32_t u32() {
    if (!remaining_at_least(4)) {
      ok = false;
      return 0;
    }
    uint32_t v = 0;
    memcpy(&v, data + pos, 4);
    pos += 4;
    return v;
  }
  int32_t i32() {
    uint32_t v = u32();
    int32_t out = 0;
    memcpy(&out, &v, 4);
    return out;
  }
  double f64() {
    if (!remaining_at_least(8)) {
      ok = false;
      return 0.0;
    }
    double v = 0.0;
    memcpy(&v, data + pos, 8);
    pos += 8;
    return v;
  }
};

static uint64_t canvas_fnv1a(const uint8_t *data, int32_t len) {
  uint64_t hash = 1469598103934665603ULL;
  for (int32_t i = 0; i < len; i++) {
    hash ^= (uint64_t)data[i];
    hash *= 1099511628211ULL;
  }
  return hash;
}

static bool parse_commands(CanvasHost *st, const uint8_t *data, int32_t len,
                           std::vector<CanvasVertex> &verts) {
  if (!data || len < 4 || len > (1 << 28)) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
    return false;
  }
  CanvasReader r;
  r.data = data;
  r.len = len;
  uint32_t magic = r.u32();
  if (!r.ok || magic != 0x43414E56u) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
    return false;
  }
  CanvasClip clip;
  clip.l = 0.0;
  clip.t = 0.0;
  clip.r = (double)st->width;
  clip.b = (double)st->height;
  verts.reserve(1024);
  while (r.ok && r.pos < r.len) {
    uint32_t tag = r.u32();
    if (!r.ok) break;
    if (tag == 1) {
      double x = r.f64();
      double y = r.f64();
      double w = r.f64();
      double h = r.f64();
      if (!r.ok || !finite_d(x) || !finite_d(y) || !finite_d(w) ||
          !finite_d(h) || w < 0.0 || h < 0.0) {
        canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
        return false;
      }
      double l = x;
      double t = y;
      double rr = x + w;
      double bb = y + h;
      if (l < 0.0) l = 0.0;
      if (t < 0.0) t = 0.0;
      if (rr > (double)st->width) rr = (double)st->width;
      if (bb > (double)st->height) bb = (double)st->height;
      if (rr < l) rr = l;
      if (bb < t) bb = t;
      clip.l = l;
      clip.t = t;
      clip.r = rr;
      clip.b = bb;
    } else if (tag == 2) {
      int32_t count = r.i32();
      if (!r.ok || count < 0 || !r.remaining_at_least((int64_t)count * 20)) {
        canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
        return false;
      }
      for (int32_t i = 0; i < count; i++) {
        double x = r.f64();
        double y = r.f64();
        uint32_t color = r.u32();
        if (!r.ok) break;
        if (!finite_d(x) || !finite_d(y)) continue;
        emit_rect_clipped(verts, st, clip, x, y, x + 1.0, y + 1.0, color);
      }
    } else if (tag == 3) {
      int32_t count = r.i32();
      if (!r.ok || count < 0 || !r.remaining_at_least((int64_t)count * 48)) {
        canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
        return false;
      }
      for (int32_t i = 0; i < count; i++) {
        double x1 = r.f64();
        double y1 = r.f64();
        double x2 = r.f64();
        double y2 = r.f64();
        double width = r.f64();
        uint32_t color = r.u32();
        (void)r.i32(); // group (planner already preserves run boundaries)
        if (!r.ok) break;
        emit_line_clipped(verts, st, clip, x1, y1, x2, y2, width, color);
      }
    } else if (tag == 4) {
      int32_t count = r.i32();
      if (!r.ok || count < 0 || !r.remaining_at_least((int64_t)count * 36)) {
        canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
        return false;
      }
      for (int32_t i = 0; i < count; i++) {
        double x = r.f64();
        double y = r.f64();
        double w = r.f64();
        double h = r.f64();
        uint32_t color = r.u32();
        if (!r.ok) break;
        if (!finite_d(x) || !finite_d(y) || !finite_d(w) || !finite_d(h) ||
            !(w > 0.0) || !(h > 0.0)) {
          continue;
        }
        emit_rect_clipped(verts, st, clip, x, y, x + w, y + h, color);
      }
    } else {
      canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
      return false;
    }
  }
  if (!r.ok || r.pos != r.len) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_PARSE_COMMAND_STREAM);
    return false;
  }
  return true;
}

} // namespace

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_canvas_host_create(
    int32_t kind, int32_t width, int32_t height, int32_t format) {
  if ((kind != 0 && kind != 1) || (format != 0 && format != 1) || width <= 0 ||
      height <= 0 || width > kCanvasMaxDimension ||
      height > kCanvasMaxDimension) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  // width is bounded by the device limit, so row_bytes cannot overflow; still
  // check the division upper bound before the height multiply.
  const int32_t row_bytes = width * 4;
  if (row_bytes <= 0 || row_bytes > INT32_MAX / height) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  const int64_t total_bytes = (int64_t)row_bytes * (int64_t)height;
  if (total_bytes <= 0 || total_bytes > (int64_t)INT32_MAX ||
      (uint64_t)total_bytes >
          (uint64_t)std::numeric_limits<size_t>::max()) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  if (!canvas_ensure_d3dcompiler()) {
    return 0;
  }
  CanvasHost *st = new (std::nothrow) CanvasHost();
  if (!st) {
    canvas_set_error((int32_t)E_OUTOFMEMORY, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  st->kind = kind;
  st->format = format;
  st->width = width;
  st->height = height;
  st->resource_generation = 1;
  if (!create_device(st)) {
    release_pipeline(st);
    delete st;
    return 0;
  }
  g_live_hosts++;
  g_created_hosts++;
  canvas_set_error(0, STAGE_NONE);
  return (uint64_t)(uintptr_t)st;
}

static bool canvas_acquire_attached(CanvasHost *st, uint64_t device_ptr) {
  ID3D11Device *incoming =
      reinterpret_cast<ID3D11Device *>((uintptr_t)device_ptr);
  if (!incoming) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_HANDLE);
    return false;
  }
  ID3D11Device *device = nullptr;
  HRESULT hr =
      incoming->QueryInterface(__uuidof(ID3D11Device), (void **)&device);
  if (FAILED(hr) || !device) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_INVALID_HANDLE);
    return false;
  }
  ID3D11DeviceContext *context = nullptr;
  device->GetImmediateContext(&context);
  if (!context) {
    device->Release();
    canvas_set_error((int32_t)E_FAIL, STAGE_CREATE_DEVICE);
    return false;
  }
  st->device = device;
  st->context = context;
  st->feature_level = (int32_t)device->GetFeatureLevel();
  IDXGIDevice *dxgi_device = nullptr;
  hr = device->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi_device);
  if (FAILED(hr) || !dxgi_device) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_GET_DXGI_DEVICE);
    return false;
  }
  IDXGIAdapter *adapter = nullptr;
  hr = dxgi_device->GetAdapter(&adapter);
  dxgi_device->Release();
  if (FAILED(hr) || !adapter) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_GET_ADAPTER);
    return false;
  }
  bool filled = false;
  IDXGIAdapter1 *adapter1 = nullptr;
  hr = adapter->QueryInterface(__uuidof(IDXGIAdapter1), (void **)&adapter1);
  if (SUCCEEDED(hr) && adapter1) {
    DXGI_ADAPTER_DESC1 desc1 = {};
    hr = adapter1->GetDesc1(&desc1);
    if (SUCCEEDED(hr)) {
      st->adapter_name = canvas_wide_to_utf8(desc1.Description);
      st->adapter_is_software =
          (desc1.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? 1 : 0;
      st->vendor_id = desc1.VendorId;
      st->device_id = desc1.DeviceId;
      st->luid_low = desc1.AdapterLuid.LowPart;
      st->luid_high = (int32_t)desc1.AdapterLuid.HighPart;
      filled = true;
    }
    adapter1->Release();
  }
  if (!filled) {
    DXGI_ADAPTER_DESC desc = {};
    hr = adapter->GetDesc(&desc);
    if (SUCCEEDED(hr)) {
      st->adapter_name = canvas_wide_to_utf8(desc.Description);
      st->adapter_is_software = (desc.VendorId == 0x1414) ? 1 : 0;
      st->vendor_id = desc.VendorId;
      st->device_id = desc.DeviceId;
      st->luid_low = desc.AdapterLuid.LowPart;
      st->luid_high = (int32_t)desc.AdapterLuid.HighPart;
    }
  }
  adapter->Release();
  st->kind = st->adapter_is_software ? 1 : 0;
  return true;
}

// Attached host: shares the application's render ID3D11Device/immediate
// context. Uploads/draws execute on the same GPU timeline as the renderer
// (covered by the attached timestamp ring); textures/buffers/shaders are still
// owned and released by this host.
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_canvas_host_create_attached(
    uint64_t device_ptr, int32_t width, int32_t height, int32_t format) {
  if ((format != 0 && format != 1) || width <= 0 || height <= 0 ||
      width > kCanvasMaxDimension || height > kCanvasMaxDimension) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  if (!canvas_ensure_d3dcompiler()) {
    return 0;
  }
  CanvasHost *st = new (std::nothrow) CanvasHost();
  if (!st) {
    canvas_set_error((int32_t)E_OUTOFMEMORY, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  st->owns_device = false;
  st->attached_device_ptr = device_ptr;
  st->format = format;
  st->width = width;
  st->height = height;
  st->resource_generation = 1;
  st->kind = 0;
  if (!canvas_acquire_attached(st, device_ptr) || !create_pipeline(st)) {
    release_pipeline(st);
    delete st;
    return 0;
  }
  g_live_hosts++;
  g_created_hosts++;
  canvas_set_error(0, STAGE_NONE);
  return (uint64_t)(uintptr_t)st;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_canvas_host_release(uint64_t handle) {
  CanvasHost *st = as_host(handle);
  if (!st) {
    return;
  }
  release_pipeline(st);
  g_live_hosts--;
  g_destroyed_hosts++;
  delete st;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_hresult(void) {
  return g_last_hresult;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_stage(void) {
  return g_last_stage;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_canvas_host_adapter_name(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return canvas_bytes_from_string(st ? st->adapter_name : std::string());
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_adapter_is_software(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->adapter_is_software : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_vendor_id(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->vendor_id : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_device_id(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->device_id : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_feature_level(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->feature_level : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_luid_low(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->luid_low : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_luid_high(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->luid_high : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_generation(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->resource_generation : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_active_handle(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->active_handle_token : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_vertex_count(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? (int32_t)st->vertex_count : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_row_pitch(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  return st ? st->last_row_pitch : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_upload(
    uint64_t handle, int32_t resource_generation, int64_t data_version,
    moonbit_bytes_t data, int32_t data_len) {
  CanvasHost *st = as_host(handle);
  if (!st || !st->context || !st->device) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_HANDLE);
    return 0;
  }
  if (resource_generation != st->resource_generation) {
    st->rejected++;
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_STALE);
    return 3;
  }
  if (data_len < 0 || (data_len > 0 && data == nullptr)) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  const uint8_t *bytes = reinterpret_cast<const uint8_t *>(data);
  uint64_t hash = canvas_fnv1a(bytes, data_len);
  if (st->cache_valid && st->cached_generation == resource_generation &&
      st->cached_data_version == data_version &&
      st->cached_content_hash == hash) {
    st->cache_hits++;
    canvas_set_error(0, STAGE_NONE);
    return 1;
  }
  std::vector<CanvasVertex> verts;
  if (!parse_commands(st, bytes, data_len, verts)) {
    return 0;
  }
  const UINT vertex_bytes = (UINT)(verts.size() * sizeof(CanvasVertex));
  if (verts.size() > 0) {
    if (!st->vb || vertex_bytes > st->vb_capacity) {
      if (st->vb) {
        st->vb->Release();
        st->vb = nullptr;
        st->vb_capacity = 0;
        track_release_buffer();
      }
      UINT capacity = ((vertex_bytes + 255u) / 256u) * 256u;
      if (capacity < 256u) capacity = 256u;
      D3D11_BUFFER_DESC bd = {};
      bd.ByteWidth = capacity;
      bd.Usage = D3D11_USAGE_DYNAMIC;
      bd.BindFlags = D3D11_BIND_VERTEX_BUFFER;
      bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
      bd.MiscFlags = 0;
      HRESULT hr = st->device->CreateBuffer(&bd, nullptr, &st->vb);
      if (FAILED(hr) || !st->vb) {
        canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                         STAGE_CREATE_VERTEX_BUFFER);
        return 0;
      }
      st->vb_capacity = capacity;
      track_create_buffer();
    }
    D3D11_MAPPED_SUBRESOURCE mapped = {};
    HRESULT hr = st->context->Map(st->vb, 0, D3D11_MAP_WRITE_DISCARD, 0,
                                  &mapped);
    if (FAILED(hr) || !mapped.pData) {
      canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                       STAGE_MAP_VERTEX_BUFFER);
      return 0;
    }
    memcpy(mapped.pData, verts.data(), (size_t)vertex_bytes);
    st->context->Unmap(st->vb, 0);
  }
  st->vertex_count = (UINT)verts.size();
  st->cache_valid = true;
  st->cached_generation = resource_generation;
  st->cached_data_version = data_version;
  st->cached_content_hash = hash;
  st->uploads++;
  st->active_handle_token = ++st->next_handle_token;
  canvas_set_error(0, STAGE_NONE);
  return 2;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_draw(
    uint64_t handle, int32_t resource_generation, int32_t handle_slot,
    int32_t handle_generation, uint32_t clear_argb) {
  CanvasHost *st = as_host(handle);
  if (!st || !st->context || !st->rtv) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_HANDLE);
    return 0;
  }
  if (resource_generation != st->resource_generation || handle_slot != 0 ||
      handle_generation <= 0 || !st->cache_valid ||
      handle_generation != st->active_handle_token) {
    st->rejected++;
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_STALE);
    return 3;
  }
  uint32_t a8 = (clear_argb >> 24) & 0xFFu;
  uint32_t r8 = (clear_argb >> 16) & 0xFFu;
  uint32_t g8 = (clear_argb >> 8) & 0xFFu;
  uint32_t b8 = clear_argb & 0xFFu;
  float a = (float)a8 / 255.0f;
  FLOAT clear[4] = {((float)r8 / 255.0f) * a, ((float)g8 / 255.0f) * a,
                    ((float)b8 / 255.0f) * a, a};
  st->context->ClearRenderTargetView(st->rtv, clear);
  ID3D11RenderTargetView *rtvs[1] = {st->rtv};
  st->context->OMSetRenderTargets(1, rtvs, nullptr);
  D3D11_VIEWPORT vp = {};
  vp.TopLeftX = 0.0f;
  vp.TopLeftY = 0.0f;
  vp.Width = (FLOAT)st->width;
  vp.Height = (FLOAT)st->height;
  vp.MinDepth = 0.0f;
  vp.MaxDepth = 1.0f;
  st->context->RSSetViewports(1, &vp);
  st->context->OMSetBlendState(st->blend, nullptr, 0xFFFFFFFFu);
  st->context->RSSetState(st->raster);
  st->context->IASetInputLayout(st->layout);
  st->context->VSSetShader(st->vs, nullptr, 0);
  st->context->PSSetShader(st->ps, nullptr, 0);
  if (st->vertex_count > 0 && st->vb) {
    UINT stride = (UINT)sizeof(CanvasVertex);
    UINT offset = 0;
    ID3D11Buffer *vbs[1] = {st->vb};
    st->context->IASetVertexBuffers(0, 1, vbs, &stride, &offset);
    st->context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    st->context->Draw(st->vertex_count, 0);
  }
  st->context->Flush();
  st->draw_calls++;
  canvas_set_error(0, STAGE_NONE);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_canvas_host_readback(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  if (!st || !st->context || !st->target || !st->staging) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_HANDLE);
    return moonbit_make_bytes(0, 0);
  }
  st->context->CopyResource(st->staging, st->target);
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  HRESULT hr = st->context->Map(st->staging, 0, D3D11_MAP_READ, 0, &mapped);
  if (FAILED(hr) || !mapped.pData) {
    canvas_set_error(FAILED(hr) ? (int32_t)hr : (int32_t)E_FAIL,
                     STAGE_READBACK_MAP);
    return moonbit_make_bytes(0, 0);
  }
  if (st->width <= 0 || st->height <= 0 ||
      st->width > kCanvasMaxDimension || st->height > kCanvasMaxDimension) {
    st->context->Unmap(st->staging, 0);
    canvas_set_error((int32_t)E_FAIL, STAGE_READBACK_BUFFER);
    return moonbit_make_bytes(0, 0);
  }
  const int64_t row_bytes = (int64_t)st->width * 4;
  const int64_t pitch = (int64_t)mapped.RowPitch;
  if (row_bytes <= 0 || pitch <= 0 || pitch < row_bytes) {
    st->context->Unmap(st->staging, 0);
    canvas_set_error((int32_t)E_FAIL, STAGE_READBACK_BUFFER);
    return moonbit_make_bytes(0, 0);
  }
  // Validate the division upper bound before multiplying: pitch <= INT32_MAX /
  // height guarantees total <= INT32_MAX and no Int64 overflow.
  if (pitch > (int64_t)INT32_MAX / (int64_t)st->height) {
    st->context->Unmap(st->staging, 0);
    canvas_set_error((int32_t)E_FAIL, STAGE_READBACK_BUFFER);
    return moonbit_make_bytes(0, 0);
  }
  const int64_t total = pitch * (int64_t)st->height;
  if (total <= 0 || total > (int64_t)INT32_MAX ||
      (uint64_t)total >
          (uint64_t)std::numeric_limits<size_t>::max()) {
    st->context->Unmap(st->staging, 0);
    canvas_set_error((int32_t)E_FAIL, STAGE_READBACK_BUFFER);
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)total, 0);
  if (!out) {
    st->context->Unmap(st->staging, 0);
    canvas_set_error((int32_t)E_OUTOFMEMORY, STAGE_READBACK_BUFFER);
    return moonbit_make_bytes(0, 0);
  }
  uint8_t *dst = reinterpret_cast<uint8_t *>(out);
  const uint8_t *src = reinterpret_cast<const uint8_t *>(mapped.pData);
  for (int32_t y = 0; y < st->height; y++) {
    memcpy(dst + (size_t)y * (size_t)pitch,
           src + (size_t)y * (size_t)pitch, (size_t)st->width * 4);
  }
  st->context->Unmap(st->staging, 0);
  st->last_row_pitch = (int32_t)pitch;
  canvas_set_error(0, STAGE_NONE);
  return out;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_simulate_rebuild(
    uint64_t handle) {
  CanvasHost *st = as_host(handle);
  if (!st) {
    canvas_set_error((int32_t)E_INVALIDARG, STAGE_INVALID_HANDLE);
    return 0;
  }
  release_pipeline(st);
  if (st->owns_device) {
    if (!create_device(st)) {
      return 0;
    }
  } else {
    if (!canvas_acquire_attached(st, st->attached_device_ptr)) {
      return 0;
    }
    if (!create_pipeline(st)) {
      release_pipeline(st);
      return 0;
    }
  }
  st->resource_generation++;
  st->cache_valid = false;
  st->cached_generation = 0;
  st->cached_data_version = 0;
  st->cached_content_hash = 0;
  st->active_handle_token = 0;
  st->rebuilds++;
  canvas_set_error(0, STAGE_NONE);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_hosts(void) {
  return g_live_hosts;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_devices(void) {
  return g_live_devices;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_textures(void) {
  return g_live_textures;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_buffers(void) {
  return g_live_buffers;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_created_textures(void) {
  return g_created_textures;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_destroyed_textures(void) {
  return g_destroyed_textures;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_created_buffers(void) {
  return g_created_buffers;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_destroyed_buffers(void) {
  return g_destroyed_buffers;
}

#else // !_WIN32

static int32_t g_last_hresult = (int32_t)0x80004001u;
static int32_t g_last_stage = 24;

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_canvas_host_create(
    int32_t kind, int32_t width, int32_t height, int32_t format) {
  (void)kind;
  (void)width;
  (void)height;
  (void)format;
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 1;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_canvas_host_create_attached(
    uint64_t device_ptr, int32_t width, int32_t height, int32_t format) {
  (void)device_ptr;
  (void)width;
  (void)height;
  (void)format;
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 1;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT void cairn_canvas_host_release(uint64_t handle) {
  (void)handle;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_hresult(void) {
  return g_last_hresult;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_stage(void) {
  return g_last_stage;
}
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_canvas_host_adapter_name(
    uint64_t handle) {
  (void)handle;
  return moonbit_make_bytes(0, 0);
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_adapter_is_software(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_vendor_id(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_device_id(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_feature_level(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_canvas_host_luid_low(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_luid_high(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_generation(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_active_handle(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_vertex_count(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_last_row_pitch(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_upload(
    uint64_t handle, int32_t resource_generation, int64_t data_version,
    moonbit_bytes_t data, int32_t data_len) {
  (void)handle;
  (void)resource_generation;
  (void)data_version;
  (void)data;
  (void)data_len;
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 19;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_draw(
    uint64_t handle, int32_t resource_generation, int32_t handle_slot,
    int32_t handle_generation, uint32_t clear_argb) {
  (void)handle;
  (void)resource_generation;
  (void)handle_slot;
  (void)handle_generation;
  (void)clear_argb;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_canvas_host_readback(
    uint64_t handle) {
  (void)handle;
  return moonbit_make_bytes(0, 0);
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_host_simulate_rebuild(
    uint64_t handle) {
  (void)handle;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_hosts(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_devices(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_textures(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_live_buffers(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_created_textures(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_destroyed_textures(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_created_buffers(void) {
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_canvas_native_destroyed_buffers(void) {
  return 0;
}

#endif
