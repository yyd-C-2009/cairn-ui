// D06 tracing native host: real ETW provider registration/write, QPC clock and
// D3D11 timestamp/disjoint query ring with asynchronous slot recycling.
// Only fixed-width values, opaque handles and UTF-8 byte buffers cross the FFI.
#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <evntprov.h>
#include <evntrace.h>
#include <moonbit.h>

#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "tdh.lib")
#pragma comment(lib, "user32.lib")

namespace {

static const GUID kCairnTraceProviderGuid = {
  0x9e6a1c2d, 0x4b3f, 0x4d8a, { 0x8c, 0x1e, 0x2a, 0x5f, 0x6b, 0x7c, 0x8d, 0x9e }
};

struct CaptureEvent {
  int64_t frame_seq = 0;
  int32_t device_generation = 0;
  int32_t clock_domain = 0;
  int64_t start = 0;
  int64_t end = 0;
  int64_t duration = 0;
  int32_t valid = 0;
  int32_t write_hresult = 0;
  std::string name;
};

std::mutex g_capture_mutex;
std::vector<CaptureEvent> g_capture;
size_t g_capture_head = 0;
int32_t g_capture_dropped = 0;
CaptureEvent g_last_capture;
bool g_has_last_capture = false;

struct GpuSlot {
  ID3D11Query *disjoint = nullptr;
  ID3D11Query *ts_begin = nullptr;
  ID3D11Query *ts_end = nullptr;
  int32_t state = 0; // 0 free, 1 in-flight, 2 ready
  int64_t frame_seq = 0;
  int32_t device_generation = 0;
  std::string name;
  int64_t begin_ns = 0;
  int64_t end_ns = 0;
  int32_t status = 0;
};

struct GpuResult {
  int32_t slot = -1;
  int64_t frame_seq = 0;
  int32_t device_generation = 0;
  std::string name;
  int64_t begin_ns = 0;
  int64_t end_ns = 0;
  int32_t status = 0;
};

struct GpuRing {
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  ID3D11Texture2D *rt = nullptr;
  ID3D11RenderTargetView *rtv = nullptr;
  bool attached = false;
  int32_t active_slot = -1;
  bool warp = false;
  std::string adapter;
  std::vector<GpuSlot> slots;
  int32_t dropped_no_slot = 0;
  int32_t invalid_frequency = 0;
  int32_t disjoint_invalid = 0;
  int32_t begin_errors = 0;
  int32_t poll_errors = 0;
  int32_t backward_timestamp = 0;
};

const int32_t kRingCapacity = 16;
GpuResult g_last_gpu_result;

static std::string bytes_to_string(moonbit_bytes_t data, int32_t len) {
  if (!data || len <= 0) {
    return std::string();
  }
  return std::string(reinterpret_cast<const char *>(data), (size_t)len);
}

static moonbit_bytes_t string_to_bytes(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)s.size(), 0);
  if (out && !s.empty()) {
    memcpy(out, s.data(), s.size());
  }
  return out;
}

static void release_ring_object(GpuRing *ring) {
  if (!ring) {
    return;
  }
  for (auto &slot : ring->slots) {
    if (slot.disjoint) {
      slot.disjoint->Release();
      slot.disjoint = nullptr;
    }
    if (slot.ts_begin) {
      slot.ts_begin->Release();
      slot.ts_begin = nullptr;
    }
    if (slot.ts_end) {
      slot.ts_end->Release();
      slot.ts_end = nullptr;
    }
  }
  ring->slots.clear();
  if (ring->rtv) {
    ring->rtv->Release();
    ring->rtv = nullptr;
  }
  if (ring->rt) {
    ring->rt->Release();
    ring->rt = nullptr;
  }
  if (ring->context) {
    ring->context->Release();
    ring->context = nullptr;
  }
  if (ring->device) {
    ring->device->Release();
    ring->device = nullptr;
  }
  delete ring;
}

} // namespace

// --- QPC --------------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT void cairn_trace_sleep_ms(int32_t ms) {
  Sleep((DWORD)(ms < 0 ? 0 : ms));
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_qpc_frequency(void) {
  static LARGE_INTEGER freq = { 0 };
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  return (int64_t)freq.QuadPart;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_qpc_now_ticks(void) {
  LARGE_INTEGER counter;
  QueryPerformanceCounter(&counter);
  return (int64_t)counter.QuadPart;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_qpc_now_us(void) {
  static LARGE_INTEGER freq = { 0 };
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
  }
  LARGE_INTEGER counter;
  QueryPerformanceCounter(&counter);
  if (freq.QuadPart <= 0) {
    return (int64_t)GetTickCount64() * 1000;
  }
  uint64_t f = (uint64_t)freq.QuadPart;
  uint64_t c = (uint64_t)counter.QuadPart;
  return (int64_t)((c / f) * 1000000ULL + ((c % f) * 1000000ULL) / f);
}

// --- ETW --------------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_trace_etw_register(void) {
  REGHANDLE reg = 0;
  ULONG status = EventRegister(
    &kCairnTraceProviderGuid,
    nullptr,
    nullptr,
    &reg
  );
  if (status != ERROR_SUCCESS || reg == 0) {
    return 0;
  }
  {
    std::lock_guard<std::mutex> lock(g_capture_mutex);
    g_capture.clear();
    g_capture_head = 0;
    g_capture_dropped = 0;
    g_has_last_capture = false;
  }
  return (uint64_t)reg;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_trace_etw_unregister(uint64_t handle) {
  if (handle == 0) {
    return;
  }
  EventUnregister((REGHANDLE)handle);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_write(
  uint64_t handle,
  int64_t frame_seq,
  int32_t device_generation,
  int32_t clock_domain,
  int64_t start,
  int64_t end,
  int64_t duration,
  int32_t valid,
  moonbit_bytes_t name,
  int32_t name_len
) {
  std::string phase_name = bytes_to_string(name, name_len);
  int32_t write_hr = 0;
  if (handle != 0) {
    EVENT_DESCRIPTOR desc;
    memset(&desc, 0, sizeof(desc));
    desc.Id = 1;
    desc.Version = 0;
    desc.Channel = 0;
    desc.Level = 4;
    desc.Opcode = 0;
    desc.Task = 1;
    desc.Keyword = 0;
    int64_t dur = duration < 0 ? 0 : duration;
    EVENT_DATA_DESCRIPTOR data[8];
    EventDataDescCreate(&data[0], &frame_seq, sizeof(frame_seq));
    EventDataDescCreate(&data[1], &device_generation, sizeof(device_generation));
    EventDataDescCreate(&data[2], &clock_domain, sizeof(clock_domain));
    EventDataDescCreate(&data[3], &start, sizeof(start));
    EventDataDescCreate(&data[4], &end, sizeof(end));
    EventDataDescCreate(&data[5], &dur, sizeof(dur));
    EventDataDescCreate(&data[6], &valid, sizeof(valid));
    if (!phase_name.empty()) {
      EventDataDescCreate(&data[7], (PVOID)phase_name.data(), (ULONG)phase_name.size());
    } else {
      uint8_t empty_byte = 0;
      EventDataDescCreate(&data[7], &empty_byte, 0);
    }
    write_hr = (int32_t)EventWrite((REGHANDLE)handle, &desc, 8, data);
  } else {
    write_hr = (int32_t)ERROR_INVALID_HANDLE;
  }
  {
    std::lock_guard<std::mutex> lock(g_capture_mutex);
    if (g_capture.size() - g_capture_head < 200000) {
      CaptureEvent ev;
      ev.frame_seq = frame_seq;
      ev.device_generation = device_generation;
      ev.clock_domain = clock_domain;
      ev.start = start;
      ev.end = end;
      ev.duration = duration < 0 ? 0 : duration;
      ev.valid = valid;
      ev.write_hresult = write_hr;
      ev.name = phase_name;
      g_capture.push_back(ev);
    } else {
      g_capture_dropped++;
    }
  }
  return write_hr;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_capture_count(void) {
  std::lock_guard<std::mutex> lock(g_capture_mutex);
  return (int32_t)(g_capture.size() - g_capture_head);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_capture_dropped(void) {
  std::lock_guard<std::mutex> lock(g_capture_mutex);
  return g_capture_dropped;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_capture_pop(void) {
  std::lock_guard<std::mutex> lock(g_capture_mutex);
  if (g_capture_head >= g_capture.size()) {
    g_has_last_capture = false;
    return 0;
  }
  g_last_capture = g_capture[g_capture_head];
  g_capture_head++;
  g_has_last_capture = true;
  if (g_capture_head == g_capture.size()) {
    g_capture.clear();
    g_capture_head = 0;
  }
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_etw_last_seq(void) {
  return g_last_capture.frame_seq;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_last_gen(void) {
  return g_last_capture.device_generation;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_last_clock(void) {
  return g_last_capture.clock_domain;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_etw_last_start(void) {
  return g_last_capture.start;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_etw_last_end(void) {
  return g_last_capture.end;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_etw_last_duration(void) {
  return g_last_capture.duration;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_last_valid(void) {
  return g_last_capture.valid;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_last_hresult(void) {
  return g_last_capture.write_hresult;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_trace_etw_last_name(void) {
  return string_to_bytes(g_last_capture.name);
}

// Probe whether a real-time ETW session can be started in this process. On a
// non-elevated session StartTrace returns ERROR_ACCESS_DENIED; callers record
// that as BLOCKED instead of pretending a consumer round-trip succeeded.
static int32_t g_etw_probe_error = 0;

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_probe_error(void) {
  return g_etw_probe_error;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_etw_session_probe(void) {
  g_etw_probe_error = 0;
  const size_t name_chars = 64;
  const size_t props_size =
    sizeof(EVENT_TRACE_PROPERTIES) + name_chars * sizeof(wchar_t) + sizeof(wchar_t);
  std::vector<uint8_t> buffer(props_size, 0);
  EVENT_TRACE_PROPERTIES *props = (EVENT_TRACE_PROPERTIES *)buffer.data();
  props->Wnode.BufferSize = (ULONG)props_size;
  props->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
  props->Wnode.ClientContext = 1; // QPC
  props->Wnode.Guid = kCairnTraceProviderGuid;
  props->LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
  props->FlushTimer = 1;
  props->BufferSize = 4;
  props->MinimumBuffers = 4;
  props->MaximumBuffers = 8;
  props->LoggerNameOffset = (ULONG)sizeof(EVENT_TRACE_PROPERTIES);
  props->LogFileNameOffset = 0;
  TRACEHANDLE session = 0;
  wchar_t session_name[name_chars];
  wsprintfW(session_name, L"CairnUI-TraceProbe-%lu", (unsigned long)GetCurrentProcessId());
  ULONG status = StartTraceW(&session, session_name, props);
  if (status == ERROR_SUCCESS) {
    props->Wnode.BufferSize = (ULONG)props_size;
    ControlTraceW(session, session_name, props, EVENT_TRACE_CONTROL_STOP);
    return 1;
  }
  g_etw_probe_error = (int32_t)status;
  return 0;
}

// --- GPU timestamp/disjoint query ring --------------------------------------

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_trace_gpu_create(int32_t force_warp) {
  D3D_FEATURE_LEVEL levels[] = {
    D3D_FEATURE_LEVEL_11_0,
    D3D_FEATURE_LEVEL_10_1,
    D3D_FEATURE_LEVEL_10_0,
  };
  D3D_DRIVER_TYPE driver =
    force_warp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE;
  ID3D11Device *device = nullptr;
  ID3D11DeviceContext *context = nullptr;
  D3D_FEATURE_LEVEL obtained = (D3D_FEATURE_LEVEL)0;
  HRESULT hr = D3D11CreateDevice(
    nullptr,
    driver,
    nullptr,
    D3D11_CREATE_DEVICE_BGRA_SUPPORT,
    levels,
    (UINT)(sizeof(levels) / sizeof(levels[0])),
    D3D11_SDK_VERSION,
    &device,
    &obtained,
    &context
  );
  if (FAILED(hr) || !device || !context) {
    if (context) {
      context->Release();
    }
    if (device) {
      device->Release();
    }
    return 0;
  }
  GpuRing *ring = new (std::nothrow) GpuRing();
  if (!ring) {
    context->Release();
    device->Release();
    return 0;
  }
  ring->device = device;
  ring->context = context;
  ring->warp = force_warp != 0;
  {
    IDXGIDevice *dxgi = nullptr;
    IDXGIAdapter *adapter = nullptr;
    if (SUCCEEDED(device->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi)) &&
      dxgi) {
      if (SUCCEEDED(dxgi->GetAdapter(&adapter)) && adapter) {
        DXGI_ADAPTER_DESC desc;
        memset(&desc, 0, sizeof(desc));
        if (SUCCEEDED(adapter->GetDesc(&desc))) {
          int len = WideCharToMultiByte(
            CP_UTF8,
            0,
            desc.Description,
            -1,
            nullptr,
            0,
            nullptr,
            nullptr
          );
          if (len > 1) {
            ring->adapter.resize((size_t)len);
            WideCharToMultiByte(
              CP_UTF8,
              0,
              desc.Description,
              -1,
              &ring->adapter[0],
              len,
              nullptr,
              nullptr
            );
            ring->adapter.resize((size_t)len - 1);
          }
        }
        adapter->Release();
      }
      dxgi->Release();
    }
  }
  D3D11_TEXTURE2D_DESC td;
  memset(&td, 0, sizeof(td));
  td.Width = 64;
  td.Height = 64;
  td.MipLevels = 1;
  td.ArraySize = 1;
  td.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  td.SampleDesc.Count = 1;
  td.Usage = D3D11_USAGE_DEFAULT;
  td.BindFlags = D3D11_BIND_RENDER_TARGET;
  hr = device->CreateTexture2D(&td, nullptr, &ring->rt);
  if (FAILED(hr) || !ring->rt) {
    release_ring_object(ring);
    return 0;
  }
  hr = device->CreateRenderTargetView(ring->rt, nullptr, &ring->rtv);
  if (FAILED(hr) || !ring->rtv) {
    release_ring_object(ring);
    return 0;
  }
  ring->slots.resize((size_t)kRingCapacity);
  for (int32_t i = 0; i < kRingCapacity; i++) {
    D3D11_QUERY_DESC qd;
    memset(&qd, 0, sizeof(qd));
    qd.Query = D3D11_QUERY_TIMESTAMP_DISJOINT;
    if (FAILED(device->CreateQuery(&qd, &ring->slots[(size_t)i].disjoint)) ||
      !ring->slots[(size_t)i].disjoint) {
      release_ring_object(ring);
      return 0;
    }
    qd.Query = D3D11_QUERY_TIMESTAMP;
    if (FAILED(device->CreateQuery(&qd, &ring->slots[(size_t)i].ts_begin)) ||
      !ring->slots[(size_t)i].ts_begin) {
      release_ring_object(ring);
      return 0;
    }
    if (FAILED(device->CreateQuery(&qd, &ring->slots[(size_t)i].ts_end)) ||
      !ring->slots[(size_t)i].ts_end) {
      release_ring_object(ring);
      return 0;
    }
  }
  return (uint64_t)(uintptr_t)ring;
}

/* Attaches a timestamp ring to the caller's real ID3D11Device immediate
 * context (the device used by D2D renderer / blit). No independent device or
 * render target is created; query markers are issued in-order on the same
 * command stream as the measured render work. */
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_trace_gpu_create_attached(
  uint64_t device_ptr,
  int32_t force_warp) {
  ID3D11Device *device = (ID3D11Device *)(uintptr_t)device_ptr;
  ID3D11DeviceContext *context = nullptr;
  if (!device) {
    return 0;
  }
  device->AddRef();
  device->GetImmediateContext(&context);
  if (!context) {
    device->Release();
    return 0;
  }
  GpuRing *ring = new (std::nothrow) GpuRing();
  if (!ring) {
    context->Release();
    device->Release();
    return 0;
  }
  ring->device = device;
  ring->context = context;
  ring->attached = true;
  ring->warp = force_warp != 0;
  IDXGIDevice *dxgi = nullptr;
  IDXGIAdapter *adapter = nullptr;
  if (SUCCEEDED(device->QueryInterface(__uuidof(IDXGIDevice), (void **)&dxgi)) &&
    dxgi) {
    if (SUCCEEDED(dxgi->GetAdapter(&adapter)) && adapter) {
      DXGI_ADAPTER_DESC desc;
      memset(&desc, 0, sizeof(desc));
      if (SUCCEEDED(adapter->GetDesc(&desc))) {
        ring->warp = desc.VendorId == 0x1414 && desc.DeviceId == 0x8c;
        int len = WideCharToMultiByte(
          CP_UTF8, 0, desc.Description, -1, nullptr, 0, nullptr, nullptr);
        if (len > 1) {
          ring->adapter.resize((size_t)len);
          WideCharToMultiByte(
            CP_UTF8, 0, desc.Description, -1, &ring->adapter[0], len, nullptr,
            nullptr);
          ring->adapter.resize((size_t)len - 1);
        }
      }
      adapter->Release();
    }
    dxgi->Release();
  }
  ring->slots.resize((size_t)kRingCapacity);
  return (uint64_t)(uintptr_t)ring;
}

static GpuRing *as_ring(uint64_t handle) {
  return (GpuRing *)(uintptr_t)handle;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_trace_gpu_release(uint64_t handle) {
  release_ring_object(as_ring(handle));
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_trace_gpu_adapter(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return string_to_bytes("");
  }
  return string_to_bytes(ring->adapter);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_is_warp(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  return ring && ring->warp ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_capacity(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  return ring ? (int32_t)ring->slots.size() : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_begin(
  uint64_t handle,
  int64_t frame_seq,
  moonbit_bytes_t name,
  int32_t name_len,
  int32_t device_generation
) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return -2;
  }
  int32_t slot_index = -1;
  for (int32_t i = 0; i < (int32_t)ring->slots.size(); i++) {
    if (ring->slots[(size_t)i].state == 0) {
      slot_index = i;
      break;
    }
  }
  if (slot_index < 0) {
    ring->dropped_no_slot++;
    return -1;
  }
  GpuSlot &slot = ring->slots[(size_t)slot_index];
  if (slot.disjoint) {
    slot.disjoint->Release();
    slot.disjoint = nullptr;
  }
  if (slot.ts_begin) {
    slot.ts_begin->Release();
    slot.ts_begin = nullptr;
  }
  if (slot.ts_end) {
    slot.ts_end->Release();
    slot.ts_end = nullptr;
  }
  // Queries are not reusable after use; create fresh query objects per slot.
  D3D11_QUERY_DESC qd;
  memset(&qd, 0, sizeof(qd));
  qd.Query = D3D11_QUERY_TIMESTAMP_DISJOINT;
  if (FAILED(ring->device->CreateQuery(&qd, &slot.disjoint)) || !slot.disjoint) {
    ring->begin_errors++;
    return -2;
  }
  qd.Query = D3D11_QUERY_TIMESTAMP;
  if (FAILED(ring->device->CreateQuery(&qd, &slot.ts_begin)) || !slot.ts_begin) {
    ring->begin_errors++;
    return -2;
  }
  if (FAILED(ring->device->CreateQuery(&qd, &slot.ts_end)) || !slot.ts_end) {
    ring->begin_errors++;
    return -2;
  }
  slot.frame_seq = frame_seq;
  slot.device_generation = device_generation;
  slot.name = bytes_to_string(name, name_len);
  slot.begin_ns = 0;
  slot.end_ns = 0;
  slot.status = 0;
  if (ring->attached) {
    ring->context->Begin(slot.disjoint);
    ring->context->End(slot.ts_begin);
    slot.state = 1;
    ring->active_slot = slot_index;
    return slot_index;
  }
  float clear_color[4] = { 0.25f, 0.5f, 0.75f, 1.0f };
  ring->context->Begin(slot.disjoint);
  ring->context->End(slot.ts_begin);
  ring->context->ClearRenderTargetView(ring->rtv, clear_color);
  ring->context->End(slot.ts_end);
  ring->context->End(slot.disjoint);
  ring->context->Flush();
  slot.state = 1;
  return slot_index;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_begin_range(
  uint64_t handle,
  int64_t frame_seq,
  moonbit_bytes_t name,
  int32_t name_len,
  int32_t device_generation) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return -2;
  }
  if (!ring->attached) {
    return -2;
  }
  if (ring->active_slot >= 0) {
    ring->begin_errors++;
    return -3;
  }
  int32_t slot_index = -1;
  for (int32_t i = 0; i < (int32_t)ring->slots.size(); i++) {
    if (ring->slots[(size_t)i].state == 0) {
      slot_index = i;
      break;
    }
  }
  if (slot_index < 0) {
    ring->dropped_no_slot++;
    return -1;
  }
  GpuSlot &slot = ring->slots[(size_t)slot_index];
  if (slot.disjoint) {
    slot.disjoint->Release();
    slot.disjoint = nullptr;
  }
  if (slot.ts_begin) {
    slot.ts_begin->Release();
    slot.ts_begin = nullptr;
  }
  if (slot.ts_end) {
    slot.ts_end->Release();
    slot.ts_end = nullptr;
  }
  D3D11_QUERY_DESC qd;
  memset(&qd, 0, sizeof(qd));
  qd.Query = D3D11_QUERY_TIMESTAMP_DISJOINT;
  if (FAILED(ring->device->CreateQuery(&qd, &slot.disjoint)) || !slot.disjoint) {
    ring->begin_errors++;
    return -2;
  }
  qd.Query = D3D11_QUERY_TIMESTAMP;
  if (FAILED(ring->device->CreateQuery(&qd, &slot.ts_begin)) || !slot.ts_begin) {
    ring->begin_errors++;
    return -2;
  }
  if (FAILED(ring->device->CreateQuery(&qd, &slot.ts_end)) || !slot.ts_end) {
    ring->begin_errors++;
    return -2;
  }
  slot.frame_seq = frame_seq;
  slot.device_generation = device_generation;
  slot.name = bytes_to_string(name, name_len);
  slot.begin_ns = 0;
  slot.end_ns = 0;
  slot.status = 0;
  ring->context->Begin(slot.disjoint);
  ring->context->End(slot.ts_begin);
  slot.state = 1;
  ring->active_slot = slot_index;
  return slot_index;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_end_range(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  if (!ring || !ring->attached) {
    return 0;
  }
  if (ring->active_slot < 0 ||
    ring->active_slot >= (int32_t)ring->slots.size()) {
    return 0;
  }
  GpuSlot &slot = ring->slots[(size_t)ring->active_slot];
  if (slot.state != 1 || !slot.ts_end || !slot.disjoint) {
    ring->active_slot = -1;
    return 0;
  }
  ring->context->End(slot.ts_end);
  ring->context->End(slot.disjoint);
  ring->active_slot = -1;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_poll(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return -1;
  }
  if (!ring->attached) {
    ring->context->Flush();
  }
  int32_t ready = 0;
  for (int32_t i = 0; i < (int32_t)ring->slots.size(); i++) {
    GpuSlot &slot = ring->slots[(size_t)i];
    if (slot.state == 1) {
      D3D11_QUERY_DATA_TIMESTAMP_DISJOINT data;
      memset(&data, 0, sizeof(data));
      HRESULT hr = ring->context->GetData(
        slot.disjoint,
        &data,
        sizeof(data),
        0
      );
      if (hr == S_OK) {
        UINT64 t0 = 0;
        UINT64 t1 = 0;
        HRESULT h0 = ring->context->GetData(slot.ts_begin, &t0, sizeof(t0), 0);
        HRESULT h1 = ring->context->GetData(slot.ts_end, &t1, sizeof(t1), 0);
        if (FAILED(h0) || FAILED(h1)) {
          slot.status = 5;
          ring->poll_errors++;
        } else if (data.Disjoint != FALSE) {
          slot.status = 2;
          ring->disjoint_invalid++;
        } else if (data.Frequency == 0 || data.Frequency > 10000000000ULL) {
          slot.status = 1;
          ring->invalid_frequency++;
        } else if (t1 < t0) {
          slot.status = 4;
          ring->backward_timestamp++;
        } else {
          long double freq = (long double)data.Frequency;
          long double b = (long double)t0 * 1000000000.0L / freq;
          long double e = (long double)t1 * 1000000000.0L / freq;
          slot.begin_ns = (int64_t)b;
          slot.end_ns = (int64_t)e;
          slot.status = 0;
        }
        slot.state = 2;
        ready++;
      } else if (hr != S_FALSE) {
        slot.status = 5;
        slot.state = 2;
        ring->poll_errors++;
        ready++;
      }
    } else if (slot.state == 2) {
      ready++;
    }
  }
  return ready;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_pop_ready(uint64_t handle) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return -1;
  }
  for (int32_t i = 0; i < (int32_t)ring->slots.size(); i++) {
    GpuSlot &slot = ring->slots[(size_t)i];
    if (slot.state == 2) {
      g_last_gpu_result.slot = i;
      g_last_gpu_result.frame_seq = slot.frame_seq;
      g_last_gpu_result.device_generation = slot.device_generation;
      g_last_gpu_result.name = slot.name;
      g_last_gpu_result.begin_ns = slot.begin_ns;
      g_last_gpu_result.end_ns = slot.end_ns;
      g_last_gpu_result.status = slot.status;
      // Copy complete: recycle the ring slot asynchronously (caller no longer
      // needs the native query object).
      slot.state = 0;
      if (slot.disjoint) {
        slot.disjoint->Release();
        slot.disjoint = nullptr;
      }
      if (slot.ts_begin) {
        slot.ts_begin->Release();
        slot.ts_begin = nullptr;
      }
      if (slot.ts_end) {
        slot.ts_end->Release();
        slot.ts_end = nullptr;
      }
      slot.name.clear();
      slot.frame_seq = 0;
      return i;
    }
  }
  return -1;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_gpu_res_seq(void) {
  return g_last_gpu_result.frame_seq;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_gpu_res_begin(void) {
  return g_last_gpu_result.begin_ns;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_trace_gpu_res_end(void) {
  return g_last_gpu_result.end_ns;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_res_status(void) {
  return g_last_gpu_result.status;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_res_gen(void) {
  return g_last_gpu_result.device_generation;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_trace_gpu_res_name(void) {
  return string_to_bytes(g_last_gpu_result.name);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_trace_gpu_counter(uint64_t handle, int32_t which) {
  GpuRing *ring = as_ring(handle);
  if (!ring) {
    return 0;
  }
  int32_t in_flight = 0;
  int32_t ready = 0;
  for (auto &slot : ring->slots) {
    if (slot.state == 1) {
      in_flight++;
    } else if (slot.state == 2) {
      ready++;
    }
  }
  switch (which) {
    case 0:
      return ring->dropped_no_slot;
    case 1:
      return ring->invalid_frequency;
    case 2:
      return ring->disjoint_invalid;
    case 3:
      return ring->begin_errors;
    case 4:
      return ring->poll_errors;
    case 5:
      return in_flight;
    case 6:
      return ready;
    case 7:
      return ring->backward_timestamp;
    case 8:
      return (int32_t)ring->slots.size();
    default:
      return 0;
  }
}
