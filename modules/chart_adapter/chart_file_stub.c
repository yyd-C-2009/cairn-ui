/* Bounded UTF-8 file reader for local chart JSON fixtures. */
#include <moonbit.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
static wchar_t *chart_wide_path(const uint8_t *path, int32_t len) {
  int needed;
  wchar_t *wide;
  if (!path || len <= 0) return NULL;
  needed = MultiByteToWideChar(CP_UTF8, 0, (LPCCH)path, len, NULL, 0);
  if (needed <= 0) return NULL;
  wide = (wchar_t *)malloc(((size_t)needed + 1u) * sizeof(wchar_t));
  if (!wide) return NULL;
  if (MultiByteToWideChar(CP_UTF8, 0, (LPCCH)path, len, wide, needed) <= 0) {
    free(wide);
    return NULL;
  }
  wide[needed] = 0;
  return wide;
}
#endif

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_chart_read_file_utf8(moonbit_bytes_t path,
                                           int32_t max_bytes) {
  FILE *fp = NULL;
  long size = 0;
  uint8_t *buf = NULL;
  moonbit_bytes_t out = NULL;
  int32_t path_len = 0;
  if (max_bytes <= 0) max_bytes = 32 * 1024 * 1024;
  if (!path) return moonbit_make_bytes(0, 0);
  path_len = (int32_t)Moonbit_array_length(path);
#ifdef _WIN32
  {
    wchar_t *wide = chart_wide_path((const uint8_t *)path, path_len);
    if (!wide) return moonbit_make_bytes(0, 0);
    fp = _wfopen(wide, L"rb");
    free(wide);
  }
#else
  fp = fopen((const char *)path, "rb");
#endif
  if (!fp) return moonbit_make_bytes(0, 0);
  if (fseek(fp, 0, SEEK_END) != 0) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  size = ftell(fp);
  if (size <= 0 || size > (long)max_bytes) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  if (fseek(fp, 0, SEEK_SET) != 0) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  buf = (uint8_t *)malloc((size_t)size);
  if (!buf) {
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  if (fread(buf, 1, (size_t)size, fp) != (size_t)size) {
    free(buf);
    fclose(fp);
    return moonbit_make_bytes(0, 0);
  }
  fclose(fp);
  out = moonbit_make_bytes((int32_t)size, 0);
  memcpy((void *)out, buf, (size_t)size);
  free(buf);
  return out;
}
