// D05 compositor native host: independent offscreen D3D11 textures.
//
// This stub owns a D3D11 device (hardware or WARP), plain offscreen
// DXGI_FORMAT_B8G8R8A8_UNORM textures, GPU texture-region copies, region
// uploads (exposed strips) and CPU readback through a staging texture. It does
// not create windows, swapchains or popups and never resets/forces the system
// GPU. Only fixed-width integers and opaque UInt64 handles cross the FFI
// boundary; pixel buffers cross as borrowed UTF-8/byte arrays and readback
// buffers are allocated with moonbit_make_bytes on the calling thread. No
// MoonBit GC pointer is stored across calls or passed to another thread.
//
// Ownership:
//   - cairn_comp_create_device returns an owned CompDevice* owning one
//     ID3D11Device reference and one immediate-context reference.
//   - cairn_comp_create_texture returns an owned ID3D11Texture2D* with one COM
//     reference, accounted against its device.
//   - cairn_comp_release_texture releases that reference; a device refuses to
//     release while textures are still alive (paired release check).
//   - Each readback creates a temporary staging texture and releases it before
//     returning; staging_created == staging_released is observable.
//
// Error reporting: last HRESULT and stage code are thread-local and read by
// cairn_comp_last_hresult / cairn_comp_last_stage; stages are mapped to text on
// the MoonBit side.

#include <moonbit.h>

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>

#include <climits>
#include <cstdint>
#include <cstring>
#include <new>
#include <string>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")

namespace {

enum CompStage : int32_t {
  STAGE_NONE = 0,
  STAGE_CREATE_HARDWARE = 1,
  STAGE_CREATE_WARP = 2,
  STAGE_ADAPTER_QUERY = 3,
  STAGE_CREATE_TEXTURE = 4,
  STAGE_UPLOAD_FULL = 5,
  STAGE_COPY_REGION = 6,
  STAGE_UPDATE_REGION = 7,
  STAGE_CREATE_STAGING = 8,
  STAGE_READBACK = 9,
  STAGE_RELEASE_DEVICE = 10,
  STAGE_INVALID_ARGUMENT = 11,
  STAGE_GET_DESC = 12,
  STAGE_RELEASE_TEXTURE = 13,
};

thread_local int32_t g_last_hresult = 0;
thread_local int32_t g_last_stage = STAGE_NONE;
volatile LONG g_live_devices = 0;
volatile LONG g_live_textures = 0;

void set_error(HRESULT hr, int32_t stage) {
  g_last_hresult = static_cast<int32_t>(hr);
  g_last_stage = stage;
}

void clear_error(int32_t stage) {
  g_last_hresult = 0;
  g_last_stage = stage;
}

std::string wide_to_utf8(const wchar_t *w) {
  if (!w) {
    return std::string();
  }
  int len = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) {
    return std::string();
  }
  std::string s(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], len, nullptr, nullptr);
  s.resize(static_cast<size_t>(len - 1));
  return s;
}

moonbit_bytes_t bytes_from_string(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes(static_cast<int32_t>(s.size()), 0);
  if (out && !s.empty()) {
    std::memcpy(out, s.data(), s.size());
  }
  return out;
}

struct CompDevice {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  int32_t kind = 0;
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  uint64_t dedicated_video_memory = 0;
  int32_t feature_level = 0;
  std::string adapter_name;
  int32_t live_textures = 0;
  int32_t upload_calls = 0;
  int64_t upload_pixels = 0;
  int32_t copy_calls = 0;
  int64_t copy_pixels = 0;
  int32_t update_calls = 0;
  int64_t update_pixels = 0;
  int32_t readback_calls = 0;
  int32_t staging_created = 0;
  int32_t staging_released = 0;
};

CompDevice *as_device(uint64_t handle) {
  if (handle == 0) {
    return nullptr;
  }
  return reinterpret_cast<CompDevice *>(static_cast<uintptr_t>(handle));
}

ID3D11Texture2D *as_texture(uint64_t handle) {
  if (handle == 0) {
    return nullptr;
  }
  return reinterpret_cast<ID3D11Texture2D *>(static_cast<uintptr_t>(handle));
}

constexpr int32_t kBytesPerPixel = 4;
constexpr int32_t kMaxTextureDimension = 16384;

struct PackedLayout {
  int32_t width = 0;
  int32_t height = 0;
  int32_t pixels = 0;
  int32_t row_bytes = 0;
  int32_t bytes = 0;
};

// Pure checked layout: positive dimensions, device dimension cap, division
// upper bound before each wide multiply, then Int32/size_t target checks.
bool checked_packed_layout(int32_t width, int32_t height, PackedLayout *out) {
  if (width <= 0 || height <= 0) {
    return false;
  }
  if (width > kMaxTextureDimension || height > kMaxTextureDimension) {
    return false;
  }
  if (width > INT32_MAX / height) {
    return false;
  }
  const int64_t pixels64 = static_cast<int64_t>(width) * height;
  if (pixels64 <= 0 || pixels64 > INT32_MAX) {
    return false;
  }
  if (width > INT32_MAX / kBytesPerPixel) {
    return false;
  }
  const int64_t row64 = static_cast<int64_t>(width) * kBytesPerPixel;
  if (row64 <= 0 || row64 > INT32_MAX || row64 > SIZE_MAX) {
    return false;
  }
  const int32_t pixels = static_cast<int32_t>(pixels64);
  if (pixels > INT32_MAX / kBytesPerPixel) {
    return false;
  }
  const int64_t bytes64 = static_cast<int64_t>(pixels) * kBytesPerPixel;
  if (bytes64 <= 0 || bytes64 > INT32_MAX || bytes64 > SIZE_MAX) {
    return false;
  }
  if (out) {
    out->width = width;
    out->height = height;
    out->pixels = pixels;
    out->row_bytes = static_cast<int32_t>(row64);
    out->bytes = static_cast<int32_t>(bytes64);
  }
  return true;
}

uint64_t create_device(int32_t kind) {
  if (kind != 0 && kind != 1) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  const int32_t stage =
      kind == 0 ? STAGE_CREATE_HARDWARE : STAGE_CREATE_WARP;
  static const D3D_FEATURE_LEVEL levels[] = {
      D3D_FEATURE_LEVEL_11_0,
      D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0,
  };
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  D3D_FEATURE_LEVEL obtained = static_cast<D3D_FEATURE_LEVEL>(0);
  const D3D_DRIVER_TYPE driver =
      kind == 0 ? D3D_DRIVER_TYPE_HARDWARE : D3D_DRIVER_TYPE_WARP;
  HRESULT hr = D3D11CreateDevice(
      nullptr, driver, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels,
      static_cast<UINT>(sizeof(levels) / sizeof(levels[0])),
      D3D11_SDK_VERSION, &device, &obtained, &context);
  if (FAILED(hr) || !device || !context) {
    set_error(FAILED(hr) ? hr : E_FAIL, stage);
    if (context) {
      context->Release();
    }
    if (device) {
      device->Release();
    }
    return 0;
  }
  CompDevice *d = new (std::nothrow) CompDevice();
  if (!d) {
    set_error(E_OUTOFMEMORY, stage);
    context->Release();
    device->Release();
    return 0;
  }
  d->device = device;
  d->context = context;
  d->kind = kind;
  d->feature_level = static_cast<int32_t>(obtained);
  IDXGIDevice *dxgi = nullptr;
  HRESULT qhr = device->QueryInterface(__uuidof(IDXGIDevice),
                                       reinterpret_cast<void **>(&dxgi));
  if (SUCCEEDED(qhr) && dxgi) {
    IDXGIAdapter *adapter = nullptr;
    if (SUCCEEDED(dxgi->GetAdapter(&adapter)) && adapter) {
      DXGI_ADAPTER_DESC desc = {};
      if (SUCCEEDED(adapter->GetDesc(&desc))) {
        d->vendor_id = desc.VendorId;
        d->device_id = desc.DeviceId;
        d->dedicated_video_memory =
            static_cast<uint64_t>(desc.DedicatedVideoMemory);
        d->adapter_name = wide_to_utf8(desc.Description);
      }
      adapter->Release();
    }
    dxgi->Release();
  }
  if (d->adapter_name.empty()) {
    d->adapter_name = kind == 0 ? "D3D11 HARDWARE" : "D3D11 WARP";
  }
  InterlockedIncrement(&g_live_devices);
  clear_error(stage);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(d));
}

} // namespace

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_last_hresult() {
  return g_last_hresult;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_last_stage() {
  return g_last_stage;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_global_live_devices() {
  return static_cast<int32_t>(InterlockedCompareExchange(&g_live_devices, 0, 0));
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_global_live_textures() {
  return static_cast<int32_t>(
      InterlockedCompareExchange(&g_live_textures, 0, 0));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_device(int32_t kind) {
  return create_device(kind);
}

// Attached compositor wrapper: shares the application's render ID3D11Device and
// immediate context (both AddRef'ed). Texture copies, region uploads and
// readbacks therefore execute on the same GPU timeline as the renderer and are
// covered by the attached timestamp ring. Release drops only these references.
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_device_attached(
    uint64_t device_ptr) {
  ID3D11Device *incoming =
      reinterpret_cast<ID3D11Device *>(static_cast<uintptr_t>(device_ptr));
  if (!incoming) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  ID3D11Device *device = nullptr;
  HRESULT hr =
      incoming->QueryInterface(__uuidof(ID3D11Device), (void **)&device);
  if (FAILED(hr) || !device) {
    set_error(FAILED(hr) ? hr : E_FAIL, STAGE_ADAPTER_QUERY);
    return 0;
  }
  ID3D11DeviceContext *context = nullptr;
  device->GetImmediateContext(&context);
  if (!context) {
    device->Release();
    set_error(E_FAIL, STAGE_ADAPTER_QUERY);
    return 0;
  }
  CompDevice *d = new (std::nothrow) CompDevice();
  if (!d) {
    context->Release();
    device->Release();
    set_error(E_OUTOFMEMORY, STAGE_ADAPTER_QUERY);
    return 0;
  }
  d->device = device;
  d->context = context;
  d->kind = 0;
  d->feature_level = static_cast<int32_t>(device->GetFeatureLevel());
  IDXGIDevice *dxgi = nullptr;
  HRESULT qhr = device->QueryInterface(__uuidof(IDXGIDevice),
                                      reinterpret_cast<void **>(&dxgi));
  if (SUCCEEDED(qhr) && dxgi) {
    IDXGIAdapter *adapter = nullptr;
    if (SUCCEEDED(dxgi->GetAdapter(&adapter)) && adapter) {
      DXGI_ADAPTER_DESC desc = {};
      if (SUCCEEDED(adapter->GetDesc(&desc))) {
        d->vendor_id = desc.VendorId;
        d->device_id = desc.DeviceId;
        d->dedicated_video_memory =
            static_cast<uint64_t>(desc.DedicatedVideoMemory);
        d->adapter_name = wide_to_utf8(desc.Description);
        d->kind = desc.VendorId == 0x1414 ? 1 : 0;
      }
      adapter->Release();
    }
    dxgi->Release();
  }
  if (d->adapter_name.empty()) {
    d->adapter_name = "D3D11 ATTACHED";
  }
  InterlockedIncrement(&g_live_devices);
  clear_error(STAGE_NONE);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(d));
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_release_device(uint64_t handle) {
  CompDevice *d = as_device(handle);
  if (!d) {
    set_error(E_INVALIDARG, STAGE_RELEASE_DEVICE);
    return 0;
  }
  if (d->live_textures > 0) {
    set_error(E_UNEXPECTED, STAGE_RELEASE_DEVICE);
    return 0;
  }
  if (d->context) {
    d->context->Release();
    d->context = nullptr;
  }
  if (d->device) {
    d->device->Release();
    d->device = nullptr;
  }
  InterlockedDecrement(&g_live_devices);
  delete d;
  clear_error(STAGE_RELEASE_DEVICE);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_comp_device_vendor_id(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->vendor_id : 0u;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_comp_device_device_id(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->device_id : 0u;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_device_dedicated_video_memory(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->dedicated_video_memory : 0u;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_feature_level(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->feature_level : 0;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_comp_device_adapter_name(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return bytes_from_string(d ? d->adapter_name : std::string());
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_removed_reason(uint64_t handle) {
  CompDevice *d = as_device(handle);
  if (!d || !d->device) {
    return static_cast<int32_t>(E_INVALIDARG);
  }
  return static_cast<int32_t>(d->device->GetDeviceRemovedReason());
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_live_textures(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->live_textures : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_upload_calls(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->upload_calls : 0;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_upload_pixels(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->upload_pixels : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_copy_calls(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->copy_calls : 0;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_copy_pixels(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->copy_pixels : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_update_calls(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->update_calls : 0;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_update_pixels(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->update_pixels : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_readback_calls(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->readback_calls : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_staging_created(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->staging_created : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_staging_released(uint64_t handle) {
  CompDevice *d = as_device(handle);
  return d ? d->staging_released : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_texture(
    uint64_t device_handle, int32_t width, int32_t height) {
  CompDevice *d = as_device(device_handle);
  PackedLayout layout{};
  if (!d || !d->device || !checked_packed_layout(width, height, &layout)) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  D3D11_TEXTURE2D_DESC desc = {};
  desc.Width = static_cast<UINT>(layout.width);
  desc.Height = static_cast<UINT>(layout.height);
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.SampleDesc.Quality = 0;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = 0;
  desc.CPUAccessFlags = 0;
  desc.MiscFlags = 0;
  ID3D11Texture2D *texture = nullptr;
  HRESULT hr = d->device->CreateTexture2D(&desc, nullptr, &texture);
  if (FAILED(hr) || !texture) {
    set_error(FAILED(hr) ? hr : E_FAIL, STAGE_CREATE_TEXTURE);
    if (texture) {
      texture->Release();
    }
    return 0;
  }
  d->live_textures = d->live_textures + 1;
  InterlockedIncrement(&g_live_textures);
  clear_error(STAGE_CREATE_TEXTURE);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(texture));
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_release_texture(
    uint64_t device_handle, uint64_t texture_handle) {
  CompDevice *d = as_device(device_handle);
  ID3D11Texture2D *texture = as_texture(texture_handle);
  if (!d || !texture) {
    set_error(E_INVALIDARG, STAGE_RELEASE_TEXTURE);
    return 0;
  }
  texture->Release();
  if (d->live_textures > 0) {
    d->live_textures = d->live_textures - 1;
  }
  InterlockedDecrement(&g_live_textures);
  clear_error(STAGE_RELEASE_TEXTURE);
  return 1;
}

namespace {

bool get_texture_desc(uint64_t texture_handle, D3D11_TEXTURE2D_DESC *desc,
                      int32_t stage) {
  ID3D11Texture2D *texture = as_texture(texture_handle);
  if (!texture) {
    set_error(E_INVALIDARG, stage);
    return false;
  }
  *desc = {};
  texture->GetDesc(desc);
  if (desc->Width == 0 || desc->Height == 0) {
    set_error(E_FAIL, STAGE_GET_DESC);
    return false;
  }
  return true;
}

} // namespace

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_upload_full(
    uint64_t device_handle, uint64_t texture_handle, moonbit_bytes_t data,
    int32_t data_len) {
  CompDevice *d = as_device(device_handle);
  if (!d || !d->context || !data || data_len <= 0) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  D3D11_TEXTURE2D_DESC desc = {};
  if (!get_texture_desc(texture_handle, &desc, STAGE_UPLOAD_FULL)) {
    return 0;
  }
  PackedLayout layout{};
  if (desc.Width > static_cast<UINT>(kMaxTextureDimension) ||
      desc.Height > static_cast<UINT>(kMaxTextureDimension) ||
      !checked_packed_layout(static_cast<int32_t>(desc.Width),
                             static_cast<int32_t>(desc.Height), &layout) ||
      data_len != layout.bytes ||
      layout.bytes > Moonbit_array_length(data)) {
    set_error(E_INVALIDARG, STAGE_UPLOAD_FULL);
    return 0;
  }
  ID3D11Texture2D *texture = as_texture(texture_handle);
  d->context->UpdateSubresource(
      texture, 0, nullptr, reinterpret_cast<const void *>(data),
      static_cast<UINT>(layout.row_bytes), 0);
  d->upload_calls = d->upload_calls + 1;
  d->upload_pixels = d->upload_pixels + static_cast<int64_t>(layout.pixels);
  clear_error(STAGE_UPLOAD_FULL);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_copy_region(
    uint64_t device_handle, uint64_t src_handle, uint64_t dst_handle,
    int32_t src_x, int32_t src_y, int32_t dst_x, int32_t dst_y, int32_t width,
    int32_t height) {
  CompDevice *d = as_device(device_handle);
  if (!d || !d->context || width <= 0 || height <= 0 || src_x < 0 ||
      src_y < 0 || dst_x < 0 || dst_y < 0) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  D3D11_TEXTURE2D_DESC src_desc = {};
  D3D11_TEXTURE2D_DESC dst_desc = {};
  if (!get_texture_desc(src_handle, &src_desc, STAGE_COPY_REGION) ||
      !get_texture_desc(dst_handle, &dst_desc, STAGE_COPY_REGION)) {
    return 0;
  }
  if (static_cast<int64_t>(src_x) + width > src_desc.Width ||
      static_cast<int64_t>(src_y) + height > src_desc.Height ||
      static_cast<int64_t>(dst_x) + width > dst_desc.Width ||
      static_cast<int64_t>(dst_y) + height > dst_desc.Height) {
    set_error(E_INVALIDARG, STAGE_COPY_REGION);
    return 0;
  }
  D3D11_BOX box = {};
  box.left = static_cast<UINT>(src_x);
  box.top = static_cast<UINT>(src_y);
  box.front = 0;
  box.right = static_cast<UINT>(src_x + width);
  box.bottom = static_cast<UINT>(src_y + height);
  box.back = 1;
  d->context->CopySubresourceRegion(
      as_texture(dst_handle), 0, static_cast<UINT>(dst_x),
      static_cast<UINT>(dst_y), 0, as_texture(src_handle), 0, &box);
  d->copy_calls = d->copy_calls + 1;
  d->copy_pixels = d->copy_pixels + static_cast<int64_t>(width) * height;
  clear_error(STAGE_COPY_REGION);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_update_region(
    uint64_t device_handle, uint64_t texture_handle, int32_t x, int32_t y,
    int32_t width, int32_t height, moonbit_bytes_t data, int32_t data_len) {
  CompDevice *d = as_device(device_handle);
  if (!d || !d->context || !data || x < 0 || y < 0 || width <= 0 ||
      height <= 0) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return 0;
  }
  D3D11_TEXTURE2D_DESC desc = {};
  if (!get_texture_desc(texture_handle, &desc, STAGE_UPDATE_REGION)) {
    return 0;
  }
  if (desc.Width > static_cast<UINT>(kMaxTextureDimension) ||
      desc.Height > static_cast<UINT>(kMaxTextureDimension) ||
      static_cast<int64_t>(x) + width > desc.Width ||
      static_cast<int64_t>(y) + height > desc.Height) {
    set_error(E_INVALIDARG, STAGE_UPDATE_REGION);
    return 0;
  }
  PackedLayout layout{};
  if (!checked_packed_layout(width, height, &layout) ||
      data_len != layout.bytes ||
      layout.bytes > Moonbit_array_length(data)) {
    set_error(E_INVALIDARG, STAGE_UPDATE_REGION);
    return 0;
  }
  D3D11_BOX box = {};
  box.left = static_cast<UINT>(x);
  box.top = static_cast<UINT>(y);
  box.front = 0;
  box.right = static_cast<UINT>(x + width);
  box.bottom = static_cast<UINT>(y + height);
  box.back = 1;
  d->context->UpdateSubresource(
      as_texture(texture_handle), 0, &box,
      reinterpret_cast<const void *>(data),
      static_cast<UINT>(layout.row_bytes), 0);
  d->update_calls = d->update_calls + 1;
  d->update_pixels = d->update_pixels + static_cast<int64_t>(layout.pixels);
  clear_error(STAGE_UPDATE_REGION);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_comp_readback(
    uint64_t device_handle, uint64_t texture_handle) {
  CompDevice *d = as_device(device_handle);
  ID3D11Texture2D *texture = as_texture(texture_handle);
  if (!d || !d->device || !d->context || !texture) {
    set_error(E_INVALIDARG, STAGE_INVALID_ARGUMENT);
    return moonbit_make_bytes(0, 0);
  }
  D3D11_TEXTURE2D_DESC desc = {};
  texture->GetDesc(&desc);
  if (desc.Width == 0 || desc.Height == 0) {
    set_error(E_FAIL, STAGE_GET_DESC);
    return moonbit_make_bytes(0, 0);
  }
  PackedLayout layout{};
  if (desc.Width > static_cast<UINT>(kMaxTextureDimension) ||
      desc.Height > static_cast<UINT>(kMaxTextureDimension) ||
      !checked_packed_layout(static_cast<int32_t>(desc.Width),
                             static_cast<int32_t>(desc.Height), &layout)) {
    set_error(E_FAIL, STAGE_GET_DESC);
    return moonbit_make_bytes(0, 0);
  }
  D3D11_TEXTURE2D_DESC staging_desc = desc;
  staging_desc.Usage = D3D11_USAGE_STAGING;
  staging_desc.BindFlags = 0;
  staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  staging_desc.MiscFlags = 0;
  ID3D11Texture2D *staging = nullptr;
  HRESULT hr =
      d->device->CreateTexture2D(&staging_desc, nullptr, &staging);
  if (FAILED(hr) || !staging) {
    set_error(FAILED(hr) ? hr : E_FAIL, STAGE_CREATE_STAGING);
    if (staging) {
      staging->Release();
    }
    return moonbit_make_bytes(0, 0);
  }
  d->staging_created = d->staging_created + 1;
  d->context->CopyResource(staging, texture);
  D3D11_MAPPED_SUBRESOURCE mapped = {};
  hr = d->context->Map(staging, 0, D3D11_MAP_READ, 0, &mapped);
  if (FAILED(hr) || !mapped.pData) {
    set_error(FAILED(hr) ? hr : E_FAIL, STAGE_READBACK);
    d->context->Unmap(staging, 0);
    staging->Release();
    d->staging_released = d->staging_released + 1;
    return moonbit_make_bytes(0, 0);
  }
  const uint64_t row_bytes = static_cast<uint64_t>(layout.row_bytes);
  const uint64_t row_pitch = static_cast<uint64_t>(mapped.RowPitch);
  if (row_pitch < row_bytes ||
      row_pitch > static_cast<uint64_t>(SIZE_MAX) /
                     static_cast<uint64_t>(layout.height)) {
    set_error(E_FAIL, STAGE_READBACK);
    d->context->Unmap(staging, 0);
    staging->Release();
    d->staging_released = d->staging_released + 1;
    return moonbit_make_bytes(0, 0);
  }
  moonbit_bytes_t out = moonbit_make_bytes(layout.bytes, 0);
  if (!out) {
    set_error(E_OUTOFMEMORY, STAGE_READBACK);
    d->context->Unmap(staging, 0);
    staging->Release();
    d->staging_released = d->staging_released + 1;
    return moonbit_make_bytes(0, 0);
  }
  uint8_t *dst = reinterpret_cast<uint8_t *>(out);
  const uint8_t *src = reinterpret_cast<const uint8_t *>(mapped.pData);
  const size_t packed_row = static_cast<size_t>(layout.row_bytes);
  const size_t stride = static_cast<size_t>(row_pitch);
  for (UINT row = 0; row < static_cast<UINT>(layout.height); ++row) {
    std::memcpy(dst + static_cast<size_t>(row) * packed_row,
                src + static_cast<size_t>(row) * stride, packed_row);
  }
  d->context->Unmap(staging, 0);
  staging->Release();
  d->staging_released = d->staging_released + 1;
  d->readback_calls = d->readback_calls + 1;
  clear_error(STAGE_READBACK);
  return out;
}

#else

// Non-Windows builds keep link-compatible symbols; every real-device call
// reports E_NOTIMPL so tests can mark GPU/WARP evidence BLOCKED honestly.
namespace {
moonbit_bytes_t empty_bytes() {
  return moonbit_make_bytes(0, 0);
}
} // namespace

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_last_hresult() {
  return static_cast<int32_t>(0x80004001u);
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_last_stage() { return 1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_global_live_devices() { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_global_live_textures() { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_device(int32_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_device_attached(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_release_device(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_comp_device_vendor_id(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_comp_device_device_id(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_device_dedicated_video_memory(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_feature_level(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_comp_device_adapter_name(uint64_t) {
  return empty_bytes();
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_removed_reason(uint64_t) {
  return static_cast<int32_t>(0x80004001u);
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_live_textures(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_upload_calls(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_upload_pixels(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_copy_calls(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_copy_pixels(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_update_calls(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int64_t cairn_comp_device_update_pixels(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_readback_calls(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_staging_created(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_device_staging_released(uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_comp_create_texture(uint64_t, int32_t, int32_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_release_texture(uint64_t, uint64_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_upload_full(uint64_t, uint64_t, moonbit_bytes_t, int32_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_copy_region(uint64_t, uint64_t, uint64_t, int32_t, int32_t, int32_t, int32_t, int32_t, int32_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_comp_update_region(uint64_t, uint64_t, int32_t, int32_t, int32_t, int32_t, moonbit_bytes_t, int32_t) { return 0; }
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_comp_readback(uint64_t, uint64_t) {
  return empty_bytes();
}

#endif
