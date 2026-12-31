/* R4 native probes: current thread id, DWM composition timing feedback and
 * DXGI swapchain frame statistics. These are read-only queries used by the
 * frame tracer; they never force GPU synchronization or present. */
#include <moonbit.h>
#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#include <dwmapi.h>
#include <dxgi.h>
#pragma comment(lib, "dwmapi.lib")

MOONBIT_FFI_EXPORT
int32_t cairn_r4_current_thread_id(void) {
  return (int32_t)GetCurrentThreadId();
}

/* out[0]=cRefresh, out[1]=qpcVBlank, out[2]=qpcRefreshPeriod,
 * out[3]=rateRefresh. Returns HRESULT (0 success). */
/* out[0]=screen width px, out[1]=screen height px, out[2]=system dpi. */
MOONBIT_FFI_EXPORT
int32_t cairn_r4_screen_metrics(int64_t *out) {
  if (out == NULL) {
    return -2147467261;
  }
  out[0] = (int64_t)GetSystemMetrics(SM_CXSCREEN);
  out[1] = (int64_t)GetSystemMetrics(SM_CYSCREEN);
  out[2] = (int64_t)GetDpiForSystem();
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_dwm_timing(int64_t *out) {
  if (out == NULL) {
    return -2147467261; /* E_POINTER */
  }
  out[0] = 0;
  out[1] = 0;
  out[2] = 0;
  out[3] = 0;
  DWM_TIMING_INFO info;
  memset(&info, 0, sizeof(info));
  info.cbSize = sizeof(info);
  HRESULT hr = DwmGetCompositionTimingInfo(NULL, &info);
  if (FAILED(hr)) {
    return (int32_t)hr;
  }
  out[0] = (int64_t)info.cRefresh;
  out[1] = (int64_t)info.qpcVBlank;
  out[2] = (int64_t)info.qpcRefreshPeriod;
  out[3] = (int64_t)info.rateRefresh.uiNumerator;
  return 0;
}

typedef HRESULT(STDMETHODCALLTYPE *cairn_get_frame_statistics_fn)(
    void *self, DXGI_FRAME_STATISTICS *stats);

/* IDXGISwapChain::GetFrameStatistics is vtable slot 16 for the DXGI ABI used
 * by the SDK (IUnknown 3 + IDXGIObject 4 + IDXGIDeviceSubObject 1 +
 * Present/GetBuffer/SetFullscreenState/GetFullscreenState/GetDesc/
 * ResizeBuffers/ResizeTarget/GetContainingOutput = 8). */
#define CAIRN_SLOT_GET_FRAME_STATISTICS 16u

/* out[0]=PresentCount, out[1]=PresentRefreshCount, out[2]=SyncRefreshCount,
 * out[3]=SyncQPCTime, out[4]=SyncDisplayTime. Returns HRESULT. */
MOONBIT_FFI_EXPORT
int32_t cairn_r4_swapchain_frame_stats(void *swapchain, int64_t *out) {
  if (out == NULL) {
    return -2147467261;
  }
  for (int i = 0; i < 5; i++) {
    out[i] = 0;
  }
  if (swapchain == NULL) {
    return -2147024809; /* E_INVALIDARG */
  }
  void **vtbl = *(void ***)swapchain;
  cairn_get_frame_statistics_fn fn =
      (cairn_get_frame_statistics_fn)vtbl[CAIRN_SLOT_GET_FRAME_STATISTICS];
  if (fn == NULL) {
    return -2147467263; /* E_NOTIMPL */
  }
  DXGI_FRAME_STATISTICS stats;
  memset(&stats, 0, sizeof(stats));
  HRESULT hr = fn(swapchain, &stats);
  if (FAILED(hr)) {
    return (int32_t)hr;
  }
  out[0] = (int64_t)stats.PresentCount;
  out[1] = (int64_t)stats.PresentRefreshCount;
  out[2] = (int64_t)stats.SyncRefreshCount;
  out[3] = (int64_t)stats.SyncQPCTime.QuadPart;
  out[4] = 0; /* SyncDisplayTime is not exposed by DXGI_FRAME_STATISTICS */
  return 0;
}

#else

MOONBIT_FFI_EXPORT
int32_t cairn_r4_current_thread_id(void) { return 0; }

MOONBIT_FFI_EXPORT
int32_t cairn_r4_screen_metrics(int64_t *out) {
  if (out != NULL) {
    for (int i = 0; i < 3; i++) {
      out[i] = 0;
    }
  }
  return -2147467263;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_dwm_timing(int64_t *out) {
  if (out != NULL) {
    for (int i = 0; i < 4; i++) {
      out[i] = 0;
    }
  }
  return -2147467263;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_swapchain_frame_stats(void *swapchain, int64_t *out) {
  (void)swapchain;
  if (out != NULL) {
    for (int i = 0; i < 5; i++) {
      out[i] = 0;
    }
  }
  return -2147467263;
}

#endif
