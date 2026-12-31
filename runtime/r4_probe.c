/* R4 native probes: current thread id, DWM composition timing feedback and
 * DXGI swapchain frame statistics. These are read-only queries used by the
 * frame tracer; they never force GPU synchronization or present. */
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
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
#define CAIRN_SLOT_GET_LAST_PRESENT_COUNT 17u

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
  out[4] = (int64_t)stats.SyncGPUTime.QuadPart;
  return 0;
}

typedef HRESULT(STDMETHODCALLTYPE *cairn_get_last_present_count_fn)(
    void *self, UINT *last_present_count);

/* IDXGISwapChain::GetLastPresentCount (vtable slot 17). Returns the count in
 * out_count and the HRESULT; -1 when unavailable. This API confirms that a
 * Present call was accepted by DXGI; it is not display feedback. */
MOONBIT_FFI_EXPORT
int32_t cairn_r4_swapchain_last_present_count(void *swapchain, int64_t *out_count) {
  void **vtbl;
  cairn_get_last_present_count_fn fn;
  UINT count = 0;
  HRESULT hr;
  if (out_count == NULL) {
    return -2147467261;
  }
  *out_count = -1;
  if (swapchain == NULL) {
    return -2147024809;
  }
  vtbl = *(void ***)swapchain;
  fn = (cairn_get_last_present_count_fn)vtbl[CAIRN_SLOT_GET_LAST_PRESENT_COUNT];
  if (fn == NULL) {
    return -2147467263;
  }
  hr = fn(swapchain, &count);
  if (FAILED(hr)) {
    return (int32_t)hr;
  }
  *out_count = (int64_t)count;
  return 0;
}

static wchar_t *cairn_r4_utf8_path_wide(const uint8_t *path, int32_t path_len) {
  int needed;
  wchar_t *wide;
  if (!path || path_len <= 0) {
    return NULL;
  }
  needed = MultiByteToWideChar(CP_UTF8, 0, (LPCCH)path, path_len, NULL, 0);
  if (needed <= 0) {
    return NULL;
  }
  wide = (wchar_t *)malloc(((size_t)needed + 1) * sizeof(wchar_t));
  if (!wide) {
    return NULL;
  }
  if (MultiByteToWideChar(CP_UTF8, 0, (LPCCH)path, path_len, wide, needed) <=
      0) {
    free(wide);
    return NULL;
  }
  wide[needed] = 0;
  return wide;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r4_read_file_utf8(
    moonbit_bytes_t path,
    int32_t path_len,
    int32_t max_bytes,
    int32_t *out_ok) {
  wchar_t *wide;
  FILE *fp;
  long size;
  uint8_t *buf;
  moonbit_bytes_t out;
  if (out_ok) {
    *out_ok = 0;
  }
  if (max_bytes <= 0) {
    max_bytes = 8 * 1024 * 1024;
  }
  wide = cairn_r4_utf8_path_wide(path, path_len);
  if (!wide) {
    return moonbit_make_bytes(0, 0);
  }
  fp = _wfopen(wide, L"rb");
  free(wide);
  if (!fp) {
    return moonbit_make_bytes(0, 0);
  }
  if (fseek(fp, 0, SEEK_END) != 0) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  size = ftell(fp);
  if (size < 0 || size > max_bytes) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  rewind(fp);
  buf = (uint8_t *)malloc((size_t)(size > 0 ? size : 1));
  if (!buf) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  if (size > 0 && fread(buf, 1, (size_t)size, fp) != (size_t)size) {
    free(buf);
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  fclose(fp);
  out = moonbit_make_bytes((int32_t)size, 0);
  if (size > 0) {
    memcpy(out, buf, (size_t)size);
  }
  free(buf);
  if (out_ok) {
    *out_ok = 1;
  }
  return out;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_write_file_utf8(
    moonbit_bytes_t path,
    int32_t path_len,
    moonbit_bytes_t data,
    int32_t data_len) {
  wchar_t *wide;
  FILE *fp;
  size_t written = 0;
  if (!data || data_len < 0) {
    return 0;
  }
  wide = cairn_r4_utf8_path_wide(path, path_len);
  if (!wide) {
    return 0;
  }
  fp = _wfopen(wide, L"wb");
  free(wide);
  if (!fp) {
    return 0;
  }
  if (data_len > 0) {
    written = fwrite(data, 1, (size_t)data_len, fp);
  }
  fclose(fp);
  return written == (size_t)data_len ? 1 : 0;
}

#else

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r4_read_file_utf8(
    moonbit_bytes_t path, int32_t path_len, int32_t max_bytes, int32_t *out_ok) {
  (void)path; (void)path_len; (void)max_bytes;
  if (out_ok) { *out_ok = 0; }
  return moonbit_make_bytes(0, 0);
}
MOONBIT_FFI_EXPORT
int32_t cairn_r4_write_file_utf8(
    moonbit_bytes_t path, int32_t path_len, moonbit_bytes_t data, int32_t data_len) {
  (void)path; (void)path_len; (void)data; (void)data_len;
  return 0;
}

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
MOONBIT_FFI_EXPORT
int32_t cairn_r4_swapchain_last_present_count(void *swapchain, int64_t *out_count) {
  (void)swapchain;
  if (out_count != NULL) {
    *out_count = -1;
  }
  return -2147467263;
}

#endif
