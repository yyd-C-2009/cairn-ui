// DXGI native stub: DXGI adapter enumeration, D3D11 device + flip swapchain.
// All exported symbols use fixed-width C ABI; handles are opaque pointers as
// uint64_t and strings cross the boundary as UTF-8 moonbit_bytes_t.
#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <moonbit.h>

#include <cstring>
#include <new>
#include <string>
#include <utility>
#include <vector>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "user32.lib")

enum CairnDxgiStage {
  CAIRN_DXGI_STAGE_NONE = 0,
  CAIRN_DXGI_STAGE_DXGI_FACTORY = 1,
  CAIRN_DXGI_STAGE_ENUMERATE_ADAPTERS = 2,
  CAIRN_DXGI_STAGE_ADAPTER_PROBE = 3,
  CAIRN_DXGI_STAGE_D3D11_CREATE_DEVICE = 4,
  CAIRN_DXGI_STAGE_GET_DXGI_DEVICE = 5,
  CAIRN_DXGI_STAGE_GET_ADAPTER = 6,
  CAIRN_DXGI_STAGE_GET_FACTORY2 = 7,
  CAIRN_DXGI_STAGE_WINDOW_CREATE = 8,
  CAIRN_DXGI_STAGE_SWAPCHAIN_CREATE = 9,
  CAIRN_DXGI_STAGE_SWAPCHAIN_RESIZE = 10,
  CAIRN_DXGI_STAGE_PRESENT = 11,
  CAIRN_DXGI_STAGE_DEVICE_STATUS = 12,
  CAIRN_DXGI_STAGE_ALLOCATE = 13,
  CAIRN_DXGI_STAGE_INVALID_ARGUMENT = 14,
  CAIRN_DXGI_STAGE_DEVICE_DISPOSED = 15,
};

static const wchar_t *CAIRN_DXGI_WINDOW_CLASS = L"CairnUiDxgiHiddenWindow";
static bool g_window_class_registered = false;
static int32_t g_live_devices = 0;
static int32_t g_live_windows = 0;

static std::string wide_to_utf8(const wchar_t *w) {
  if (!w)
    return std::string();
  int len = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1)
    return std::string();
  std::string s((size_t)len, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], len, nullptr, nullptr);
  s.resize((size_t)(len - 1));
  return s;
}

static moonbit_bytes_t bytes_from_string(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)s.size(), 0);
  if (out && !s.empty()) {
    memcpy(out, s.data(), s.size());
  }
  return out;
}

static LRESULT CALLBACK cairn_dxgi_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  return DefWindowProcW(hwnd, msg, wp, lp);
}

static HWND create_hidden_window(int32_t width, int32_t height) {
  if (!g_window_class_registered) {
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = cairn_dxgi_wndproc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hCursor = LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_ARROW));
    wc.lpszClassName = CAIRN_DXGI_WINDOW_CLASS;
    if (!RegisterClassExW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      return nullptr;
    }
    g_window_class_registered = true;
  }
  int w = width > 0 ? width : 1;
  int h = height > 0 ? height : 1;
  HWND hwnd = CreateWindowExW(
      0, CAIRN_DXGI_WINDOW_CLASS, L"Cairn UI DXGI Hidden Window", WS_OVERLAPPEDWINDOW,
      CW_USEDEFAULT, CW_USEDEFAULT, w, h, nullptr, nullptr,
      GetModuleHandleW(nullptr), nullptr);
  if (hwnd) {
    g_live_windows++;
  }
  return hwnd;
}

static void destroy_hidden_window(HWND hwnd) {
  if (hwnd) {
    DestroyWindow(hwnd);
    g_live_windows--;
  }
}

struct CairnDxgiAdapterInfo {
  uint32_t index = 0;
  int32_t is_software = 0;
  uint32_t flags = 0;
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  uint32_t subsystem_id = 0;
  uint32_t revision = 0;
  uint32_t luid_low = 0;
  int32_t luid_high = 0;
  uint64_t dedicated_video_memory = 0;
  uint64_t dedicated_system_memory = 0;
  uint64_t shared_system_memory = 0;
  int32_t feature_level = 0;
  int32_t probe_hresult = 0;
  std::string description;
};

struct CairnDxgiAdapterList {
  int32_t enum_hresult = 0;
  int32_t enum_stage = CAIRN_DXGI_STAGE_NONE;
  std::vector<CairnDxgiAdapterInfo> adapters;
};

struct CairnDxgiDevice {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  IDXGISwapChain1 *swapchain = nullptr;
  HWND hwnd = nullptr;
  bool owns_window = false;
  int32_t width = 0;
  int32_t height = 0;
  int32_t feature_level = 0;
  int32_t format = (int32_t)DXGI_FORMAT_B8G8R8A8_UNORM;
  int32_t buffer_count = 2;
  int32_t swap_effect = (int32_t)DXGI_SWAP_EFFECT_FLIP_DISCARD;
  int32_t is_warp = 0;
  int32_t owns_window_flag = 0;
  uint32_t adapter_flags = 0;
  uint32_t luid_low = 0;
  int32_t luid_high = 0;
  uint32_t vendor_id = 0;
  uint32_t device_id = 0;
  uint32_t subsystem_id = 0;
  uint32_t revision = 0;
  uint64_t dedicated_video_memory = 0;
  uint64_t dedicated_system_memory = 0;
  uint64_t shared_system_memory = 0;
  std::string adapter_description;
  bool injected_lost = false;
  bool device_lost = false;
  int32_t last_lost_hresult = 0;
};

struct CairnDxgiResult {
  int32_t ok = 0;
  int32_t hresult = 0;
  int32_t stage = CAIRN_DXGI_STAGE_NONE;
  int32_t code = 0;
  int32_t flip_discard_hresult = 0;
  int32_t flip_fallback_used = 0;
  int32_t swap_effect = 0;
  std::string detail;
  CairnDxgiDevice *device = nullptr;
};

static CairnDxgiAdapterList *as_list(uint64_t handle) {
  return reinterpret_cast<CairnDxgiAdapterList *>((uintptr_t)handle);
}
static CairnDxgiDevice *as_device(uint64_t handle) {
  return reinterpret_cast<CairnDxgiDevice *>((uintptr_t)handle);
}
static CairnDxgiResult *as_result(uint64_t handle) {
  return reinterpret_cast<CairnDxgiResult *>((uintptr_t)handle);
}

static const CairnDxgiAdapterInfo *adapter_at(uint64_t handle, int32_t index) {
  CairnDxgiAdapterList *list = as_list(handle);
  if (!list || index < 0 || (size_t)index >= list->adapters.size())
    return nullptr;
  return &list->adapters[(size_t)index];
}

static uint64_t make_error_result(int32_t hresult, int32_t stage, const char *detail) {
  CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
  if (!res)
    return 0;
  res->ok = 0;
  res->hresult = hresult;
  res->stage = stage;
  res->detail = detail ? detail : "";
  return reinterpret_cast<uint64_t>(res);
}

static uint64_t make_ok_result(int32_t hresult, int32_t code) {
  CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
  if (!res)
    return 0;
  res->ok = 1;
  res->hresult = hresult;
  res->stage = CAIRN_DXGI_STAGE_NONE;
  res->code = code;
  return reinterpret_cast<uint64_t>(res);
}

static void release_device_object(CairnDxgiDevice *dev) {
  if (!dev)
    return;
  if (dev->swapchain) {
    dev->swapchain->Release();
    dev->swapchain = nullptr;
  }
  if (dev->context) {
    dev->context->Release();
    dev->context = nullptr;
  }
  if (dev->device) {
    dev->device->Release();
    dev->device = nullptr;
  }
  if (dev->owns_window && dev->hwnd) {
    destroy_hidden_window(dev->hwnd);
    dev->hwnd = nullptr;
    dev->owns_window = false;
  }
  g_live_devices--;
  delete dev;
}

static void probe_adapter_feature_level(IDXGIAdapter1 *adapter, CairnDxgiAdapterInfo *info) {
  static const D3D_FEATURE_LEVEL levels[] = {
      D3D_FEATURE_LEVEL_11_1,
      D3D_FEATURE_LEVEL_11_0,
      D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0,
      D3D_FEATURE_LEVEL_9_3,
      D3D_FEATURE_LEVEL_9_2,
      D3D_FEATURE_LEVEL_9_1,
  };
  ID3D11Device *dev = nullptr;
  ID3D11DeviceContext *ctx = nullptr;
  D3D_FEATURE_LEVEL fl = (D3D_FEATURE_LEVEL)0;
  UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
  HRESULT hr = D3D11CreateDevice(
      adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, flags, levels,
      (UINT)(sizeof(levels) / sizeof(levels[0])), D3D11_SDK_VERSION, &dev, &fl, &ctx);
  info->probe_hresult = (int32_t)hr;
  info->feature_level = SUCCEEDED(hr) ? (int32_t)fl : 0;
  if (ctx)
    ctx->Release();
  if (dev)
    dev->Release();
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_adapters_enumerate() {
  CairnDxgiAdapterList *list = new (std::nothrow) CairnDxgiAdapterList();
  if (!list)
    return 0;
  IDXGIFactory1 *factory = nullptr;
  HRESULT hr = CreateDXGIFactory1(__uuidof(IDXGIFactory1), (void **)&factory);
  if (FAILED(hr)) {
    list->enum_hresult = (int32_t)hr;
    list->enum_stage = CAIRN_DXGI_STAGE_DXGI_FACTORY;
    return reinterpret_cast<uint64_t>(list);
  }
  for (UINT i = 0;; i++) {
    IDXGIAdapter1 *adapter = nullptr;
    hr = factory->EnumAdapters1(i, &adapter);
    if (hr == DXGI_ERROR_NOT_FOUND)
      break;
    if (FAILED(hr)) {
      list->enum_hresult = (int32_t)hr;
      list->enum_stage = CAIRN_DXGI_STAGE_ENUMERATE_ADAPTERS;
      break;
    }
    DXGI_ADAPTER_DESC1 desc = {};
    HRESULT dhr = adapter->GetDesc1(&desc);
    if (FAILED(dhr)) {
      adapter->Release();
      list->enum_hresult = (int32_t)dhr;
      list->enum_stage = CAIRN_DXGI_STAGE_ENUMERATE_ADAPTERS;
      break;
    }
    CairnDxgiAdapterInfo info;
    info.index = i;
    info.flags = (uint32_t)desc.Flags;
    info.is_software = (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? 1 : 0;
    info.vendor_id = desc.VendorId;
    info.device_id = desc.DeviceId;
    info.subsystem_id = desc.SubSysId;
    info.revision = desc.Revision;
    info.luid_low = desc.AdapterLuid.LowPart;
    info.luid_high = (int32_t)desc.AdapterLuid.HighPart;
    info.dedicated_video_memory = desc.DedicatedVideoMemory;
    info.dedicated_system_memory = desc.DedicatedSystemMemory;
    info.shared_system_memory = desc.SharedSystemMemory;
    info.description = wide_to_utf8(desc.Description);
    probe_adapter_feature_level(adapter, &info);
    list->adapters.push_back(std::move(info));
    adapter->Release();
  }
  factory->Release();
  return reinterpret_cast<uint64_t>(list);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapters_count(uint64_t handle) {
  CairnDxgiAdapterList *list = as_list(handle);
  return list ? (int32_t)list->adapters.size() : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapters_hresult(uint64_t handle) {
  CairnDxgiAdapterList *list = as_list(handle);
  return list ? list->enum_hresult : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapters_stage(uint64_t handle) {
  CairnDxgiAdapterList *list = as_list(handle);
  return list ? list->enum_stage : CAIRN_DXGI_STAGE_NONE;
}
extern "C" MOONBIT_FFI_EXPORT void cairn_dxgi_adapters_release(uint64_t handle) {
  CairnDxgiAdapterList *list = as_list(handle);
  delete list;
}

extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_luid_low(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->luid_low : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapter_luid_high(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->luid_high : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapter_is_software(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->is_software : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_flags(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->flags : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_vendor_id(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->vendor_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_device_id(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->device_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_subsystem_id(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->subsystem_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_adapter_revision(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->revision : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_adapter_dedicated_video_memory(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->dedicated_video_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_adapter_dedicated_system_memory(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->dedicated_system_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_adapter_shared_system_memory(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->shared_system_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapter_feature_level(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->feature_level : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_adapter_probe_hresult(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return a ? a->probe_hresult : 0;
}
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_dxgi_adapter_description(uint64_t h, int32_t i) {
  const CairnDxgiAdapterInfo *a = adapter_at(h, i);
  return bytes_from_string(a ? a->description : std::string());
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_attempt_create(
    int32_t force_warp, uint32_t luid_low, int32_t luid_high,
    int32_t width, int32_t height, uint64_t external_hwnd) {
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384) {
    return make_error_result((int32_t)E_INVALIDARG, CAIRN_DXGI_STAGE_INVALID_ARGUMENT,
                             "swapchain dimensions must be in 1..=16384");
  }
  IDXGIFactory1 *factory = nullptr;
  IDXGIAdapter1 *selected_adapter = nullptr;
  if (!force_warp) {
    HRESULT fhr = CreateDXGIFactory1(__uuidof(IDXGIFactory1), (void **)&factory);
    if (FAILED(fhr)) {
      return make_error_result((int32_t)fhr, CAIRN_DXGI_STAGE_DXGI_FACTORY,
                               "CreateDXGIFactory1 failed");
    }
    HRESULT ehr = S_OK;
    for (UINT i = 0;; i++) {
      IDXGIAdapter1 *adapter = nullptr;
      ehr = factory->EnumAdapters1(i, &adapter);
      if (ehr == DXGI_ERROR_NOT_FOUND)
        break;
      if (FAILED(ehr))
        break;
      DXGI_ADAPTER_DESC1 desc = {};
      HRESULT dhr = adapter->GetDesc1(&desc);
      if (FAILED(dhr)) {
        adapter->Release();
        ehr = dhr;
        break;
      }
      if (desc.AdapterLuid.LowPart == luid_low &&
          (int32_t)desc.AdapterLuid.HighPart == luid_high) {
        selected_adapter = adapter;
        break;
      }
      adapter->Release();
    }
    factory->Release();
    factory = nullptr;
    if (!selected_adapter) {
      int32_t code = FAILED(ehr) ? (int32_t)ehr : (int32_t)DXGI_ERROR_NOT_FOUND;
      return make_error_result(code, CAIRN_DXGI_STAGE_ENUMERATE_ADAPTERS,
                               "selected adapter LUID not found");
    }
  }

  static const D3D_FEATURE_LEVEL levels[] = {
      D3D_FEATURE_LEVEL_11_1,
      D3D_FEATURE_LEVEL_11_0,
      D3D_FEATURE_LEVEL_10_1,
      D3D_FEATURE_LEVEL_10_0,
      D3D_FEATURE_LEVEL_9_3,
      D3D_FEATURE_LEVEL_9_2,
      D3D_FEATURE_LEVEL_9_1,
  };
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  D3D_FEATURE_LEVEL feature_level = (D3D_FEATURE_LEVEL)0;
  HRESULT hr = D3D11CreateDevice(
      selected_adapter,
      force_warp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_UNKNOWN,
      nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels,
      (UINT)(sizeof(levels) / sizeof(levels[0])), D3D11_SDK_VERSION,
      &device, &feature_level, &context);
  if (selected_adapter) {
    selected_adapter->Release();
    selected_adapter = nullptr;
  }
  if (FAILED(hr)) {
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_D3D11_CREATE_DEVICE,
                             "D3D11CreateDevice failed");
  }

  IDXGIDevice *dxgi_device = nullptr;
  hr = device->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi_device);
  if (FAILED(hr)) {
    context->Release();
    device->Release();
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_GET_DXGI_DEVICE,
                             "ID3D11Device::QueryInterface(IDXGIDevice) failed");
  }
  IDXGIAdapter *dxgi_adapter = nullptr;
  hr = dxgi_device->GetAdapter(&dxgi_adapter);
  if (FAILED(hr)) {
    dxgi_device->Release();
    context->Release();
    device->Release();
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_GET_ADAPTER,
                             "IDXGIDevice::GetAdapter failed");
  }
  IDXGIAdapter1 *adapter_1 = nullptr;
  hr = dxgi_adapter->QueryInterface(__uuidof(IDXGIAdapter1), (void **)&adapter_1);
  if (FAILED(hr)) {
    dxgi_adapter->Release();
    dxgi_device->Release();
    context->Release();
    device->Release();
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_GET_ADAPTER,
                             "IDXGIAdapter::QueryInterface(IDXGIAdapter1) failed");
  }
  DXGI_ADAPTER_DESC1 desc = {};
  hr = adapter_1->GetDesc1(&desc);
  if (FAILED(hr)) {
    adapter_1->Release();
    dxgi_adapter->Release();
    dxgi_device->Release();
    context->Release();
    device->Release();
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_GET_ADAPTER,
                             "IDXGIAdapter1::GetDesc1 failed");
  }
  IDXGIFactory2 *factory2 = nullptr;
  hr = dxgi_adapter->GetParent(__uuidof(IDXGIFactory2), (void **)&factory2);
  if (FAILED(hr)) {
    adapter_1->Release();
    dxgi_adapter->Release();
    dxgi_device->Release();
    context->Release();
    device->Release();
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_GET_FACTORY2,
                             "IDXGIAdapter::GetParent(IDXGIFactory2) failed");
  }

  HWND hwnd = nullptr;
  bool owns_window = false;
  if (external_hwnd == 0) {
    hwnd = create_hidden_window(width, height);
    if (!hwnd) {
      DWORD err = GetLastError();
      int32_t code = err ? (int32_t)HRESULT_FROM_WIN32(err) : (int32_t)E_FAIL;
      factory2->Release();
      adapter_1->Release();
      dxgi_adapter->Release();
      dxgi_device->Release();
      context->Release();
      device->Release();
      return make_error_result(code, CAIRN_DXGI_STAGE_WINDOW_CREATE,
                               "CreateWindowExW failed for DXGI hidden window");
    }
    owns_window = true;
  } else {
    hwnd = reinterpret_cast<HWND>((uintptr_t)external_hwnd);
    if (!IsWindow(hwnd)) {
      factory2->Release();
      adapter_1->Release();
      dxgi_adapter->Release();
      dxgi_device->Release();
      context->Release();
      device->Release();
      return make_error_result(
          (int32_t)HRESULT_FROM_WIN32(ERROR_INVALID_WINDOW_HANDLE),
          CAIRN_DXGI_STAGE_WINDOW_CREATE, "external HWND is not a valid window");
    }
  }

  DXGI_SWAP_CHAIN_DESC1 sd = {};
  sd.Width = (UINT)width;
  sd.Height = (UINT)height;
  sd.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  sd.Stereo = FALSE;
  sd.SampleDesc.Count = 1;
  sd.SampleDesc.Quality = 0;
  sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  sd.BufferCount = 2;
  sd.Scaling = DXGI_SCALING_STRETCH;
  sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
  sd.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
  sd.Flags = 0;

  IDXGISwapChain1 *swapchain = nullptr;
  HRESULT hr_discard = factory2->CreateSwapChainForHwnd(
      device, hwnd, &sd, nullptr, nullptr, &swapchain);
  int32_t flip_discard_hresult = (int32_t)hr_discard;
  int32_t flip_fallback_used = 0;
  int32_t chosen_effect = (int32_t)DXGI_SWAP_EFFECT_FLIP_DISCARD;
  if (FAILED(hr_discard)) {
    sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    HRESULT hr_seq = factory2->CreateSwapChainForHwnd(
        device, hwnd, &sd, nullptr, nullptr, &swapchain);
    if (FAILED(hr_seq)) {
      if (owns_window && hwnd)
        destroy_hidden_window(hwnd);
      factory2->Release();
      adapter_1->Release();
      dxgi_adapter->Release();
      dxgi_device->Release();
      context->Release();
      device->Release();
      return make_error_result(
          (int32_t)hr_seq, CAIRN_DXGI_STAGE_SWAPCHAIN_CREATE,
          "CreateSwapChainForHwnd failed for FLIP_DISCARD and FLIP_SEQUENTIAL");
    }
    flip_fallback_used = 1;
    chosen_effect = (int32_t)DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
  }

  CairnDxgiDevice *dev = new (std::nothrow) CairnDxgiDevice();
  if (!dev) {
    if (swapchain)
      swapchain->Release();
    if (owns_window && hwnd)
      destroy_hidden_window(hwnd);
    factory2->Release();
    adapter_1->Release();
    dxgi_adapter->Release();
    dxgi_device->Release();
    context->Release();
    device->Release();
    return make_error_result((int32_t)E_OUTOFMEMORY, CAIRN_DXGI_STAGE_ALLOCATE,
                             "failed to allocate CairnDxgiDevice");
  }
  dev->device = device;
  dev->context = context;
  dev->swapchain = swapchain;
  dev->hwnd = hwnd;
  dev->owns_window = owns_window;
  dev->owns_window_flag = owns_window ? 1 : 0;
  dev->width = width;
  dev->height = height;
  dev->feature_level = (int32_t)feature_level;
  dev->format = (int32_t)DXGI_FORMAT_B8G8R8A8_UNORM;
  dev->buffer_count = 2;
  dev->swap_effect = chosen_effect;
  dev->adapter_flags = (uint32_t)desc.Flags;
  dev->is_warp = (force_warp || (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) ? 1 : 0;
  dev->luid_low = desc.AdapterLuid.LowPart;
  dev->luid_high = (int32_t)desc.AdapterLuid.HighPart;
  dev->vendor_id = desc.VendorId;
  dev->device_id = desc.DeviceId;
  dev->subsystem_id = desc.SubSysId;
  dev->revision = desc.Revision;
  dev->dedicated_video_memory = desc.DedicatedVideoMemory;
  dev->dedicated_system_memory = desc.DedicatedSystemMemory;
  dev->shared_system_memory = desc.SharedSystemMemory;
  dev->adapter_description = wide_to_utf8(desc.Description);
  g_live_devices++;

  factory2->Release();
  adapter_1->Release();
  dxgi_adapter->Release();
  dxgi_device->Release();

  CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
  if (!res) {
    release_device_object(dev);
    return 0;
  }
  res->ok = 1;
  res->hresult = S_OK;
  res->stage = CAIRN_DXGI_STAGE_NONE;
  res->flip_discard_hresult = flip_discard_hresult;
  res->flip_fallback_used = flip_fallback_used;
  res->swap_effect = chosen_effect;
  res->device = dev;
  return reinterpret_cast<uint64_t>(res);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_ok(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->ok : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_hresult(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->hresult : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_stage(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->stage : CAIRN_DXGI_STAGE_NONE;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_code(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->code : 0;
}
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_dxgi_result_detail(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return bytes_from_string(r ? r->detail : std::string());
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_flip_discard_hresult(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->flip_discard_hresult : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_result_flip_fallback_used(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  return r ? r->flip_fallback_used : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_result_take_device(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  if (!r || !r->device)
    return 0;
  CairnDxgiDevice *dev = r->device;
  r->device = nullptr;
  return reinterpret_cast<uint64_t>(dev);
}
extern "C" MOONBIT_FFI_EXPORT void cairn_dxgi_result_release(uint64_t handle) {
  CairnDxgiResult *r = as_result(handle);
  if (!r)
    return;
  if (r->device) {
    release_device_object(r->device);
    r->device = nullptr;
  }
  delete r;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_width(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->width : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_height(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->height : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_feature_level(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->feature_level : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_is_warp(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->is_warp : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_format(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->format : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_buffer_count(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->buffer_count : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_swap_effect(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->swap_effect : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_owns_window(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->owns_window_flag : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_adapter_flags(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->adapter_flags : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_luid_low(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->luid_low : 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_device_luid_high(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->luid_high : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_vendor_id(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->vendor_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_device_id(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->device_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_subsystem_id(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->subsystem_id : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint32_t cairn_dxgi_device_revision(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->revision : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_dedicated_video_memory(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->dedicated_video_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_dedicated_system_memory(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->dedicated_system_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_shared_system_memory(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? d->shared_system_memory : 0;
}
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_dxgi_device_adapter_description(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return bytes_from_string(d ? d->adapter_description : std::string());
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_borrowed_id3d11_device(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? reinterpret_cast<uint64_t>(d->device) : 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_borrowed_idxgi_swapchain1(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  return d ? reinterpret_cast<uint64_t>(d->swapchain) : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_resize(uint64_t h, int32_t width, int32_t height) {
  CairnDxgiDevice *d = as_device(h);
  if (!d) {
    return make_error_result((int32_t)HRESULT_FROM_WIN32(ERROR_INVALID_HANDLE),
                             CAIRN_DXGI_STAGE_DEVICE_DISPOSED, "invalid device handle");
  }
  if (width <= 0 || height <= 0 || width > 16384 || height > 16384) {
    return make_error_result((int32_t)E_INVALIDARG, CAIRN_DXGI_STAGE_INVALID_ARGUMENT,
                             "swapchain dimensions must be in 1..=16384");
  }
  if (d->injected_lost) {
    return make_error_result((int32_t)DXGI_ERROR_DEVICE_REMOVED,
                             CAIRN_DXGI_STAGE_SWAPCHAIN_RESIZE,
                             "device lost (injected test state)");
  }
  HRESULT hr = d->swapchain->ResizeBuffers(
      (UINT)d->buffer_count, (UINT)width, (UINT)height,
      (DXGI_FORMAT)d->format, 0);
  if (FAILED(hr)) {
    if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
      d->device_lost = true;
      d->last_lost_hresult = (int32_t)hr;
    }
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_SWAPCHAIN_RESIZE,
                             "IDXGISwapChain1::ResizeBuffers failed");
  }
  DXGI_SWAP_CHAIN_DESC1 desc = {};
  if (SUCCEEDED(d->swapchain->GetDesc1(&desc))) {
    d->width = (int32_t)desc.Width;
    d->height = (int32_t)desc.Height;
  } else {
    d->width = width;
    d->height = height;
  }
  return make_ok_result(S_OK, 0);
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_present(uint64_t h, int32_t sync_interval) {
  CairnDxgiDevice *d = as_device(h);
  if (!d) {
    return make_error_result((int32_t)HRESULT_FROM_WIN32(ERROR_INVALID_HANDLE),
                             CAIRN_DXGI_STAGE_DEVICE_DISPOSED, "invalid device handle");
  }
  if (sync_interval < 0 || sync_interval > 4) {
    return make_error_result((int32_t)E_INVALIDARG, CAIRN_DXGI_STAGE_INVALID_ARGUMENT,
                             "present sync interval must be in 0..=4");
  }
  if (d->injected_lost) {
    return make_error_result((int32_t)DXGI_ERROR_DEVICE_REMOVED, CAIRN_DXGI_STAGE_PRESENT,
                             "device lost (injected test state)");
  }
  HRESULT hr = d->swapchain->Present((UINT)sync_interval, 0);
  if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
    d->device_lost = true;
    d->last_lost_hresult = (int32_t)hr;
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_PRESENT,
                             "IDXGISwapChain1::Present reported device lost");
  }
  if (FAILED(hr)) {
    return make_error_result((int32_t)hr, CAIRN_DXGI_STAGE_PRESENT,
                             "IDXGISwapChain1::Present failed");
  }
  if (hr == DXGI_STATUS_OCCLUDED) {
    return make_ok_result((int32_t)hr, 1);
  }
  return make_ok_result((int32_t)hr, 0);
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_device_check_status(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  if (!d) {
    return make_error_result((int32_t)HRESULT_FROM_WIN32(ERROR_INVALID_HANDLE),
                             CAIRN_DXGI_STAGE_DEVICE_DISPOSED, "invalid device handle");
  }
  if (d->injected_lost) {
    CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
    if (!res)
      return 0;
    res->ok = 1;
    res->code = 0;
    res->hresult = (int32_t)DXGI_ERROR_DEVICE_REMOVED;
    res->stage = CAIRN_DXGI_STAGE_DEVICE_STATUS;
    res->detail = "device lost (injected test state)";
    return reinterpret_cast<uint64_t>(res);
  }
  HRESULT removed = d->device->GetDeviceRemovedReason();
  if (removed == S_OK && !d->device_lost) {
    CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
    if (!res)
      return 0;
    res->ok = 1;
    res->code = 1;
    res->hresult = S_OK;
    res->stage = CAIRN_DXGI_STAGE_NONE;
    return reinterpret_cast<uint64_t>(res);
  }
  int32_t reason = removed != S_OK ? (int32_t)removed
                                   : (d->last_lost_hresult
                                          ? d->last_lost_hresult
                                          : (int32_t)DXGI_ERROR_DEVICE_REMOVED);
  if (removed != S_OK)
    d->device_lost = true;
  CairnDxgiResult *res = new (std::nothrow) CairnDxgiResult();
  if (!res)
    return 0;
  res->ok = 1;
  res->code = 0;
  res->hresult = reason;
  res->stage = CAIRN_DXGI_STAGE_DEVICE_STATUS;
  res->detail = removed != S_OK
                    ? "ID3D11Device::GetDeviceRemovedReason reported device loss"
                    : "device lost state recorded by Present/ResizeBuffers";
  return reinterpret_cast<uint64_t>(res);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_dxgi_device_release(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  if (d)
    release_device_object(d);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_dxgi_device_test_inject_lost(uint64_t h) {
  CairnDxgiDevice *d = as_device(h);
  if (d) {
    d->injected_lost = true;
    d->last_lost_hresult = (int32_t)DXGI_ERROR_DEVICE_REMOVED;
  }
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_test_addref_release_borrowed(uint64_t device_ptr, uint64_t swapchain_ptr) {
  if (!device_ptr || !swapchain_ptr)
    return 0;
  IUnknown *device = reinterpret_cast<IUnknown *>((uintptr_t)device_ptr);
  IUnknown *swapchain = reinterpret_cast<IUnknown *>((uintptr_t)swapchain_ptr);
  ULONG device_refs = device->AddRef();
  ULONG swapchain_refs = swapchain->AddRef();
  device->Release();
  swapchain->Release();
  return (device_refs >= 2 && swapchain_refs >= 2) ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_test_live_devices() {
  return g_live_devices;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_dxgi_test_live_windows() {
  return g_live_windows;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_dxgi_test_create_hidden_hwnd(int32_t width, int32_t height) {
  return reinterpret_cast<uint64_t>(create_hidden_window(width, height));
}
extern "C" MOONBIT_FFI_EXPORT void cairn_dxgi_test_destroy_hwnd(uint64_t hwnd) {
  if (hwnd)
    destroy_hidden_window(reinterpret_cast<HWND>((uintptr_t)hwnd));
}
