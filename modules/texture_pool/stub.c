/*
 * TexturePool native stub: minimal D3D11 device/texture FFI used by modules/texture_pool.
 *
 * Only Windows API and the system D3D11 runtime are used. d3d11.dll is loaded
 * explicitly with LoadLibraryW/GetProcAddress so no extra import library or
 * third-party dependency is required. All handles crossing the MoonBit FFI
 * boundary are fixed-width opaque 64-bit integers; strings never cross.
 *
 * Ownership:
 *   - cairn_texture_create_hardware / create_warp return an owned ID3D11Device*
 *     with one COM reference (the reference returned by D3D11CreateDevice).
 *   - cairn_texture_device_add_ref / release adjust the COM reference count and
 *     return the new count (release returns the remaining count).
 *   - cairn_texture_create_texture returns an owned ID3D11Texture2D* with one COM
 *     reference. cairn_texture_texture_add_ref / release adjust/report its count.
 *
 * Error reporting: the last HRESULT and a stage code are stored and read back
 * by cairn_texture_last_hresult / cairn_texture_last_stage. Stage codes are mapped to
 * text on the MoonBit side.
 */

#include <stdint.h>
#include <string.h>

#include <moonbit.h>

#ifdef _WIN32

#include <windows.h>
#include <d3d11.h>

typedef HRESULT(WINAPI *CairnTextureD3D11CreateDeviceFn)(
  IDXGIAdapter *pAdapter,
  D3D_DRIVER_TYPE DriverType,
  HMODULE Software,
  UINT Flags,
  const D3D_FEATURE_LEVEL *pFeatureLevels,
  UINT FeatureLevels,
  UINT SDKVersion,
  ID3D11Device **ppDevice,
  D3D_FEATURE_LEVEL *pFeatureLevel,
  ID3D11DeviceContext **ppImmediateContext);

static HMODULE g_d3d11_module = NULL;
static CairnTextureD3D11CreateDeviceFn g_d3d11_create_device = NULL;
static int32_t g_last_hresult = 0;
static int32_t g_last_stage = 0;
static int32_t g_created_textures = 0;
static int32_t g_destroyed_textures = 0;
static int32_t g_live_textures = 0;

static void cairn_texture_set_error(int32_t hresult, int32_t stage) {
  g_last_hresult = hresult;
  g_last_stage = stage;
}

static int32_t cairn_texture_hresult_from_win32(DWORD err) {
  return (int32_t)(0x80070000u | (uint32_t)(err & 0xFFFFu));
}

static int cairn_texture_ensure_d3d11(void) {
  if (g_d3d11_create_device != NULL) {
    return 1;
  }
  if (g_d3d11_module == NULL) {
    g_d3d11_module = LoadLibraryW(L"d3d11.dll");
    if (g_d3d11_module == NULL) {
      cairn_texture_set_error(cairn_texture_hresult_from_win32(GetLastError()), 1);
      return 0;
    }
  }
  g_d3d11_create_device =
    (CairnTextureD3D11CreateDeviceFn)GetProcAddress(g_d3d11_module, "D3D11CreateDevice");
  if (g_d3d11_create_device == NULL) {
    cairn_texture_set_error((int32_t)0x80004005u, 2);
    return 0;
  }
  return 1;
}

static uint64_t cairn_texture_create_device(D3D_DRIVER_TYPE driver_type, int32_t stage) {
  if (!cairn_texture_ensure_d3d11()) {
    return 0;
  }
  static const D3D_FEATURE_LEVEL levels[] = {
    D3D_FEATURE_LEVEL_11_0,
    D3D_FEATURE_LEVEL_10_1,
    D3D_FEATURE_LEVEL_10_0,
  };
  ID3D11Device *device = NULL;
  D3D_FEATURE_LEVEL obtained = (D3D_FEATURE_LEVEL)0;
  UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
  HRESULT hr = g_d3d11_create_device(
    NULL,
    driver_type,
    NULL,
    flags,
    levels,
    (UINT)(sizeof(levels) / sizeof(levels[0])),
    D3D11_SDK_VERSION,
    &device,
    &obtained,
    NULL);
  if (FAILED(hr) || device == NULL) {
    cairn_texture_set_error((int32_t)hr, stage);
    if (device != NULL) {
      device->lpVtbl->Release(device);
    }
    return 0;
  }
  cairn_texture_set_error(0, stage);
  return (uint64_t)(uintptr_t)device;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_hardware(void) {
  return cairn_texture_create_device(D3D_DRIVER_TYPE_HARDWARE, 3);
}

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_warp(void) {
  return cairn_texture_create_device(D3D_DRIVER_TYPE_WARP, 4);
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_add_ref(uint64_t handle) {
  if (handle == 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 6);
    return 0;
  }
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)handle;
  ULONG count = device->lpVtbl->AddRef(device);
  cairn_texture_set_error(0, 6);
  return (int32_t)count;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_release(uint64_t handle) {
  if (handle == 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 7);
    return 0;
  }
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)handle;
  ULONG count = device->lpVtbl->Release(device);
  cairn_texture_set_error(0, 7);
  return (int32_t)count;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_refcount(uint64_t handle) {
  if (handle == 0) {
    return 0;
  }
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)handle;
  ULONG count = device->lpVtbl->AddRef(device);
  device->lpVtbl->Release(device);
  return (int32_t)(count - 1);
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_removed_reason(uint64_t handle) {
  if (handle == 0) {
    return (int32_t)0x80070057u;
  }
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)handle;
  HRESULT hr = device->lpVtbl->GetDeviceRemovedReason(device);
  cairn_texture_set_error((int32_t)hr, 10);
  return (int32_t)hr;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_texture(
  uint64_t device_handle,
  int32_t width,
  int32_t height,
  int32_t format_code) {
  if (device_handle == 0 || width <= 0 || height <= 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 5);
    return 0;
  }
  DXGI_FORMAT format;
  switch (format_code) {
    case 0:
      format = DXGI_FORMAT_R8G8B8A8_UNORM;
      break;
    case 1:
      format = DXGI_FORMAT_B8G8R8A8_UNORM;
      break;
    case 2:
      format = DXGI_FORMAT_R8_UNORM;
      break;
    default:
      cairn_texture_set_error((int32_t)0x80070057u, 5);
      return 0;
  }
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)device_handle;
  D3D11_TEXTURE2D_DESC desc;
  memset(&desc, 0, sizeof(desc));
  desc.Width = (UINT)width;
  desc.Height = (UINT)height;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = format;
  desc.SampleDesc.Count = 1;
  desc.SampleDesc.Quality = 0;
  desc.Usage = D3D11_USAGE_DEFAULT;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  desc.CPUAccessFlags = 0;
  desc.MiscFlags = 0;
  ID3D11Texture2D *texture = NULL;
  HRESULT hr = device->lpVtbl->CreateTexture2D(device, &desc, NULL, &texture);
  if (FAILED(hr) || texture == NULL) {
    cairn_texture_set_error((int32_t)hr, 5);
    if (texture != NULL) {
      texture->lpVtbl->Release(texture);
    }
    return 0;
  }
  cairn_texture_set_error(0, 5);
  g_created_textures = g_created_textures + 1;
  g_live_textures = g_live_textures + 1;
  return (uint64_t)(uintptr_t)texture;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_add_ref(uint64_t handle) {
  if (handle == 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 8);
    return 0;
  }
  ID3D11Texture2D *texture = (ID3D11Texture2D *)(uintptr_t)handle;
  ULONG count = texture->lpVtbl->AddRef(texture);
  cairn_texture_set_error(0, 8);
  return (int32_t)count;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_release(uint64_t handle) {
  if (handle == 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 9);
    return 0;
  }
  ID3D11Texture2D *texture = (ID3D11Texture2D *)(uintptr_t)handle;
  ULONG count = texture->lpVtbl->Release(texture);
  if (count == 0) {
    g_destroyed_textures = g_destroyed_textures + 1;
    g_live_textures = g_live_textures - 1;
  }
  cairn_texture_set_error(0, 9);
  return (int32_t)count;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_refcount(uint64_t handle) {
  if (handle == 0) {
    return 0;
  }
  ID3D11Texture2D *texture = (ID3D11Texture2D *)(uintptr_t)handle;
  ULONG count = texture->lpVtbl->AddRef(texture);
  texture->lpVtbl->Release(texture);
  return (int32_t)(count - 1);
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_update_texture(
  uint64_t texture_handle,
  int32_t width,
  int32_t height,
  int32_t format_code,
  moonbit_bytes_t data,
  int32_t data_len) {
  if (texture_handle == 0 || width <= 0 || height <= 0 || data == NULL) {
    cairn_texture_set_error((int32_t)0x80070057u, 11);
    return 0;
  }
  int32_t bpp = format_code == 2 ? 1
                : (format_code == 0 || format_code == 1) ? 4
                                                          : 0;
  if (bpp == 0) {
    cairn_texture_set_error((int32_t)0x80070057u, 11);
    return 0;
  }
  int64_t expected = (int64_t)width * (int64_t)height * (int64_t)bpp;
  if (data_len < 0 || (int64_t)data_len != expected ||
      data_len > Moonbit_array_length(data)) {
    cairn_texture_set_error((int32_t)0x80070057u, 11);
    return 0;
  }
  ID3D11Texture2D *texture = (ID3D11Texture2D *)(uintptr_t)texture_handle;
  ID3D11Device *device = NULL;
  texture->lpVtbl->GetDevice(texture, &device);
  if (device == NULL) {
    cairn_texture_set_error((int32_t)0x80070057u, 11);
    return 0;
  }
  ID3D11DeviceContext *context = NULL;
  device->lpVtbl->GetImmediateContext(device, &context);
  device->lpVtbl->Release(device);
  if (context == NULL) {
    cairn_texture_set_error((int32_t)0x80004005u, 11);
    return 0;
  }
  context->lpVtbl->UpdateSubresource(
    context,
    texture,
    0,
    NULL,
    (const void *)data,
    (UINT)(width * bpp),
    0);
  context->lpVtbl->Release(context);
  cairn_texture_set_error(0, 11);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_last_hresult(void) {
  return g_last_hresult;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_last_stage(void) {
  return g_last_stage;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_live_texture_count(void) {
  return g_live_textures;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_created_texture_count(void) {
  return g_created_textures;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_destroyed_texture_count(void) {
  return g_destroyed_textures;
}

#else

/* Non-Windows builds get link-time symbols but every real-device call fails. */

static int32_t g_last_hresult = (int32_t)0x80004001u;
static int32_t g_last_stage = 0;

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_hardware(void) {
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 3;
  return 0;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_warp(void) {
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 4;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_add_ref(uint64_t handle) {
  (void)handle;
  g_last_stage = 6;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_release(uint64_t handle) {
  (void)handle;
  g_last_stage = 7;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_refcount(uint64_t handle) {
  (void)handle;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_device_removed_reason(uint64_t handle) {
  (void)handle;
  return (int32_t)0x80004001u;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_texture_create_texture(
  uint64_t device_handle,
  int32_t width,
  int32_t height,
  int32_t format_code) {
  (void)device_handle;
  (void)width;
  (void)height;
  (void)format_code;
  g_last_stage = 5;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_add_ref(uint64_t handle) {
  (void)handle;
  g_last_stage = 8;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_release(uint64_t handle) {
  (void)handle;
  g_last_stage = 9;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_texture_refcount(uint64_t handle) {
  (void)handle;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_update_texture(
  uint64_t texture_handle,
  int32_t width,
  int32_t height,
  int32_t format_code,
  moonbit_bytes_t data,
  int32_t data_len) {
  (void)texture_handle;
  (void)width;
  (void)height;
  (void)format_code;
  (void)data;
  (void)data_len;
  g_last_hresult = (int32_t)0x80004001u;
  g_last_stage = 11;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_last_hresult(void) {
  return g_last_hresult;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_last_stage(void) {
  return g_last_stage;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_live_texture_count(void) {
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_created_texture_count(void) {
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_texture_destroyed_texture_count(void) {
  return 0;
}

#endif
