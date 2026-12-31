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
#include <wchar.h>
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

MOONBIT_FFI_EXPORT
int32_t cairn_r4_confirm_discard(
    uint64_t hwnd_u64,
    moonbit_bytes_t title,
    int32_t title_len,
    moonbit_bytes_t text,
    int32_t text_len) {
  HWND owner = (HWND)(uintptr_t)hwnd_u64;
  wchar_t *wtitle = cairn_r4_utf8_path_wide((const uint8_t *)title, title_len);
  wchar_t *wtext = cairn_r4_utf8_path_wide((const uint8_t *)text, text_len);
  int result = 0;
  if (wtitle && wtext) {
    int box = MessageBoxW(owner, wtext, wtitle,
                          MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2);
    result = box == IDYES ? 1 : 0;
  }
  free(wtitle);
  free(wtext);
  return result;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r4_read_file_utf8_ex(
    moonbit_bytes_t path,
    int32_t path_len,
    int32_t max_bytes,
    int32_t *out_meta) {
  wchar_t *wide;
  HANDLE h;
  LARGE_INTEGER size;
  int32_t total;
  uint8_t *buf;
  int32_t got = 0;
  moonbit_bytes_t out;
  DWORD err = 0;
  if (out_meta) {
    out_meta[0] = 0;
    out_meta[1] = 0;
    out_meta[2] = 0;
  }
  if (!out_meta || max_bytes <= 0) {
    if (out_meta) {
      out_meta[2] = ERROR_INVALID_PARAMETER;
    }
    return moonbit_make_bytes(0, 0);
  }
  wide = cairn_r4_utf8_path_wide(path, path_len);
  if (!wide) {
    out_meta[2] = ERROR_INVALID_PARAMETER;
    return moonbit_make_bytes(0, 0);
  }
  h = CreateFileW(wide, GENERIC_READ,
                  FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL,
                  OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  free(wide);
  if (h == INVALID_HANDLE_VALUE) {
    out_meta[2] = (int32_t)GetLastError();
    return moonbit_make_bytes(0, 0);
  }
  size.QuadPart = 0;
  if (!GetFileSizeEx(h, &size) || size.QuadPart < 0) {
    err = GetLastError();
    CloseHandle(h);
    out_meta[2] = (int32_t)(err ? err : ERROR_READ_FAULT);
    return moonbit_make_bytes(0, 0);
  }
  if (size.QuadPart > (LONGLONG)max_bytes) {
    CloseHandle(h);
    out_meta[0] = -2; /* file too large; limit is explicit */
    out_meta[1] = size.QuadPart > 2147483647LL ? 2147483647
                                               : (int32_t)size.QuadPart;
    return moonbit_make_bytes(0, 0);
  }
  total = (int32_t)size.QuadPart;
  buf = (uint8_t *)malloc((size_t)(total > 0 ? total : 1));
  if (!buf) {
    CloseHandle(h);
    out_meta[2] = ERROR_NOT_ENOUGH_MEMORY;
    return moonbit_make_bytes(0, 0);
  }
  while (got < total) {
    DWORD want = (DWORD)(total - got);
    DWORD read_now = 0;
    if (!ReadFile(h, buf + got, want, &read_now, NULL)) {
      err = GetLastError();
      break;
    }
    if (read_now == 0) {
      err = ERROR_HANDLE_EOF;
      break;
    }
    got += (int32_t)read_now;
  }
  CloseHandle(h);
  if (got != total) {
    free(buf);
    out_meta[2] = (int32_t)(err ? err : ERROR_READ_FAULT);
    return moonbit_make_bytes(0, 0);
  }
  out = moonbit_make_bytes(total, 0);
  if (total > 0 && out) {
    memcpy(out, buf, (size_t)total);
  }
  free(buf);
  out_meta[0] = 1;
  out_meta[1] = total;
  return out;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_write_file_atomic_utf8(
    moonbit_bytes_t path,
    int32_t path_len,
    moonbit_bytes_t data,
    int32_t data_len,
    int32_t *out_meta) {
  wchar_t *wide = NULL;
  wchar_t *temp = NULL;
  HANDLE h = INVALID_HANDLE_VALUE;
  static volatile LONG counter = 0;
  size_t wide_len;
  int32_t total_written = 0;
  DWORD err = 0;
  int created = 0;
  int attempt;
  if (out_meta) {
    out_meta[0] = 0;
    out_meta[1] = 0;
    out_meta[2] = 0;
  }
  if (!out_meta || data_len < 0 || (data_len > 0 && !data)) {
    if (out_meta) {
      out_meta[2] = ERROR_INVALID_PARAMETER;
    }
    return 0;
  }
  wide = cairn_r4_utf8_path_wide(path, path_len);
  if (!wide) {
    out_meta[2] = ERROR_INVALID_PARAMETER;
    return 0;
  }
  wide_len = wcslen(wide);
  temp = (wchar_t *)malloc((wide_len + 64) * sizeof(wchar_t));
  if (!temp) {
    free(wide);
    out_meta[2] = ERROR_NOT_ENOUGH_MEMORY;
    return 0;
  }
  for (attempt = 0; attempt < 100; ++attempt) {
    LONG seq = InterlockedIncrement(&counter);
    swprintf(temp, wide_len + 64, L"%ls.cairn_tmp_%lu_%ld", wide,
             (unsigned long)GetCurrentProcessId(), (long)seq);
    h = CreateFileW(temp, GENERIC_WRITE, 0, NULL, CREATE_NEW,
                    FILE_ATTRIBUTE_NORMAL, NULL);
    if (h != INVALID_HANDLE_VALUE) {
      created = 1;
      break;
    }
    err = GetLastError();
    if (err != ERROR_FILE_EXISTS && err != ERROR_ALREADY_EXISTS) {
      break;
    }
  }
  if (!created || h == INVALID_HANDLE_VALUE) {
    free(temp);
    free(wide);
    out_meta[2] = (int32_t)(err ? err : ERROR_CANNOT_MAKE);
    return 0;
  }
  while (total_written < data_len) {
    DWORD remain = (DWORD)(data_len - total_written);
    DWORD chunk = remain > 1048576u ? 1048576u : remain;
    DWORD wrote = 0;
    if (!WriteFile(h, data + total_written, chunk, &wrote, NULL) ||
        wrote == 0) {
      err = GetLastError();
      break;
    }
    total_written += (int32_t)wrote;
  }
  if (total_written == data_len && !FlushFileBuffers(h)) {
    err = GetLastError();
    total_written = -1;
  }
  if (h != INVALID_HANDLE_VALUE) {
    if (!CloseHandle(h) && total_written == data_len) {
      err = GetLastError();
      total_written = -1;
    }
    h = INVALID_HANDLE_VALUE;
  }
  if (total_written != data_len) {
    DeleteFileW(temp);
    free(temp);
    free(wide);
    out_meta[2] = (int32_t)(err ? err : ERROR_WRITE_FAULT);
    return 0;
  }
  if (!MoveFileExW(temp, wide,
                   MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    err = GetLastError();
    DeleteFileW(temp);
    free(temp);
    free(wide);
    out_meta[2] = (int32_t)(err ? err : ERROR_WRITE_FAULT);
    return 0;
  }
  free(temp);
  free(wide);
  out_meta[0] = 1;
  out_meta[1] = total_written;
  return 1;
}

/* Test-only helpers: write raw bytes (including invalid UTF-8) and delete a file. */
MOONBIT_FFI_EXPORT
int32_t cairn_r4_test_write_raw(
    moonbit_bytes_t path,
    int32_t path_len,
    moonbit_bytes_t data,
    int32_t data_len) {
  wchar_t *wide = cairn_r4_utf8_path_wide(path, path_len);
  HANDLE h;
  DWORD wrote = 0;
  if (!wide) {
    return 0;
  }
  h = CreateFileW(wide, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS,
                  FILE_ATTRIBUTE_NORMAL, NULL);
  free(wide);
  if (h == INVALID_HANDLE_VALUE) {
    return 0;
  }
  if (data_len > 0 &&
      (!WriteFile(h, data, (DWORD)data_len, &wrote, NULL) ||
       (int32_t)wrote != data_len)) {
    CloseHandle(h);
    return 0;
  }
  CloseHandle(h);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_test_delete(moonbit_bytes_t path, int32_t path_len) {
  wchar_t *wide = cairn_r4_utf8_path_wide(path, path_len);
  BOOL ok;
  if (!wide) {
    return 0;
  }
  ok = DeleteFileW(wide);
  free(wide);
  return ok ? 1 : 0;
}

#else

MOONBIT_FFI_EXPORT
int32_t cairn_r4_test_write_raw(
    moonbit_bytes_t path, int32_t path_len, moonbit_bytes_t data,
    int32_t data_len) {
  (void)path; (void)path_len; (void)data; (void)data_len;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_test_delete(moonbit_bytes_t path, int32_t path_len) {
  (void)path; (void)path_len;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r4_confirm_discard(
    uint64_t hwnd_u64, moonbit_bytes_t title, int32_t title_len,
    moonbit_bytes_t text, int32_t text_len) {
  (void)hwnd_u64; (void)title; (void)title_len; (void)text; (void)text_len;
  return 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r4_read_file_utf8_ex(
    moonbit_bytes_t path, int32_t path_len, int32_t max_bytes,
    int32_t *out_meta) {
  (void)path; (void)path_len; (void)max_bytes;
  if (out_meta) { out_meta[0] = 0; out_meta[1] = 0; out_meta[2] = 95; }
  return moonbit_make_bytes(0, 0);
}
MOONBIT_FFI_EXPORT
int32_t cairn_r4_write_file_atomic_utf8(
    moonbit_bytes_t path, int32_t path_len, moonbit_bytes_t data,
    int32_t data_len, int32_t *out_meta) {
  (void)path; (void)path_len; (void)data; (void)data_len;
  if (out_meta) { out_meta[0] = 0; out_meta[1] = 0; out_meta[2] = 95; }
  return 0;
}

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
