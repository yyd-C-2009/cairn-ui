// R5 native helper: settings/resource path resolution and window placement.
// Paths are returned as UTF-8 Bytes allocated by the MoonBit runtime.

#include <moonbit.h>
#include <windows.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>

static moonbit_bytes_t bytes_from_wide(const wchar_t* w) {
  if (!w) return moonbit_make_bytes(0, 0);
  int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
  if (n <= 1) return moonbit_make_bytes(0, 0);
  moonbit_bytes_t out = moonbit_make_bytes(n - 1, 0);
  WideCharToMultiByte(CP_UTF8, 0, w, -1, (char*)out, n - 1, NULL, NULL);
  return out;
}

static int utf8_to_wide(const char* s, int len, wchar_t* out, int cap) {
  if (!s || len <= 0 || !out || cap <= 0) {
    if (out && cap > 0) out[0] = 0;
    return 0;
  }
  int n = MultiByteToWideChar(CP_UTF8, 0, s, len, out, cap - 1);
  if (n <= 0 || n >= cap) {
    out[0] = 0;
    return 0;
  }
  out[n] = 0;
  return n;
}

static int dir_exists(const wchar_t* p) {
  DWORD a = GetFileAttributesW(p);
  return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY);
}

static int file_exists(const wchar_t* p) {
  DWORD a = GetFileAttributesW(p);
  return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
}

static int get_exe_dir_w(wchar_t* out, int cap) {
  wchar_t buf[2048];
  DWORD n = GetModuleFileNameW(NULL, buf, 2048);
  if (n == 0 || n >= 2048) return 0;
  wchar_t* slash = wcsrchr(buf, L'\\');
  if (slash) *slash = 0;
  if (wcslen(buf) + 1 > (size_t)cap) return 0;
  wcscpy(out, buf);
  return 1;
}

static int get_cwd_w(wchar_t* out, int cap) {
  DWORD n = GetCurrentDirectoryW(cap, out);
  return n > 0 && n < (DWORD)cap;
}

static int find_upward_from(const wchar_t* start, const wchar_t* rel, wchar_t* out, int cap) {
  wchar_t dir[2048];
  if (wcslen(start) + 1 > 2048) return 0;
  wcscpy(dir, start);
  for (int depth = 0; depth < 10; depth++) {
    wchar_t cand[4096];
    _snwprintf(cand, 4095, L"%s\\%s", dir, rel);
    cand[4095] = 0;
    if (file_exists(cand) || dir_exists(cand)) {
      if (wcslen(cand) + 1 > (size_t)cap) return 0;
      wcscpy(out, cand);
      return 1;
    }
    wchar_t* slash = wcsrchr(dir, L'\\');
    if (!slash) break;
    if (slash == dir) break;
    if (slash - dir == 2 && dir[1] == L':') {
      dir[3] = 0;
      return 0;
    }
    *slash = 0;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r5_exe_dir(void) {
  wchar_t w[2048];
  if (!get_exe_dir_w(w, 2048)) return moonbit_make_bytes(0, 0);
  return bytes_from_wide(w);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r5_app_data_dir(void) {
  wchar_t base[2048];
  DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", base, 2048);
  if (n == 0 || n >= 2048) {
    if (!get_exe_dir_w(base, 2048)) return moonbit_make_bytes(0, 0);
  }
  wchar_t dir[2048];
  _snwprintf(dir, 2047, L"%s\\CairnMeasureR5", base);
  dir[2047] = 0;
  CreateDirectoryW(dir, NULL);
  return bytes_from_wide(dir);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r5_find_resource(moonbit_bytes_t rel, int32_t rel_len) {
  wchar_t wrel[1024];
  if (!utf8_to_wide((const char*)rel, rel_len, wrel, 1024)) return moonbit_make_bytes(0, 0);
  wchar_t exe_dir[2048];
  wchar_t found[4096];
  if (get_exe_dir_w(exe_dir, 2048) && find_upward_from(exe_dir, wrel, found, 4096)) {
    return bytes_from_wide(found);
  }
  wchar_t cwd[2048];
  if (get_cwd_w(cwd, 2048) && find_upward_from(cwd, wrel, found, 4096)) {
    return bytes_from_wide(found);
  }
  return moonbit_make_bytes(0, 0);
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_window_rect(int64_t hwnd, int64_t* out4) {
  if (!hwnd || !out4) return 0;
  RECT r;
  if (!GetWindowRect((HWND)(uintptr_t)hwnd, &r)) return 0;
  out4[0] = (int64_t)r.left;
  out4[1] = (int64_t)r.top;
  out4[2] = (int64_t)(r.right - r.left);
  out4[3] = (int64_t)(r.bottom - r.top);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_set_window_pos(int64_t hwnd, int32_t x, int32_t y, int32_t w, int32_t h, int32_t maximized) {
  if (!hwnd) return 0;
  if (maximized) {
    ShowWindow((HWND)(uintptr_t)hwnd, SW_MAXIMIZE);
    return 1;
  }
  ShowWindow((HWND)(uintptr_t)hwnd, SW_RESTORE);
  return SetWindowPos((HWND)(uintptr_t)hwnd, NULL, x, y, w, h, SWP_NOZORDER | SWP_NOACTIVATE) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_is_maximized(int64_t hwnd) {
  if (!hwnd) return 0;
  return IsZoomed((HWND)(uintptr_t)hwnd) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
void cairn_r5_debug_log(moonbit_bytes_t msg, int32_t len) {
  // Diagnostics are opt-in only; never write logs during normal runs.
  wchar_t enabled[16];
  if (GetEnvironmentVariableW(L"CAIRN_R5_DEBUG", enabled, 16) == 0) return;
  wchar_t base[2048];
  DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", base, 2048);
  if (n == 0 || n >= 2048) return;
  wchar_t dir[2048];
  _snwprintf(dir, 2047, L"%s\\CairnMeasureR5", base);
  CreateDirectoryW(dir, NULL);
  wchar_t path[2200];
  _snwprintf(path, 2199, L"%s\\r5-debug.log", dir);
  FILE* f = _wfopen(path, L"ab");
  if (!f) return;
  if (len > 0) fwrite((const char*)msg, 1, (size_t)len, f);
  fwrite("\n", 1, 1, f);
  fclose(f);
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_confirm(moonbit_bytes_t title, int32_t title_len,
                         moonbit_bytes_t text, int32_t text_len) {
  wchar_t wtitle[256];
  wchar_t wtext[1024];
  if (!utf8_to_wide((const char*)title, title_len, wtitle, 256)) wtitle[0] = 0;
  if (!utf8_to_wide((const char*)text, text_len, wtext, 1024)) wtext[0] = 0;
  int r = MessageBoxW(NULL, wtext, wtitle, MB_OKCANCEL | MB_ICONWARNING | MB_SETFOREGROUND);
  return (r == IDOK) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
void cairn_r5_sleep_ms(int32_t ms) {
  if (ms > 0) Sleep((DWORD)ms);
}
MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_r5_temp_dir(void) {
  wchar_t base[2048];
  DWORD n = GetTempPathW(2048, base);
  if (n == 0 || n >= 2048) {
    if (!get_exe_dir_w(base, 2048)) return moonbit_make_bytes(0, 0);
    wcscat(base, L"\\");
  }
  wchar_t dir[2048];
  _snwprintf(dir, 2047, L"%sCairnMeasureR5", base);
  dir[2047] = 0;
  CreateDirectoryW(dir, NULL);
  return bytes_from_wide(dir);
}

MOONBIT_FFI_EXPORT
int64_t cairn_r5_spawn_worker(moonbit_bytes_t req, int32_t req_len,
                              moonbit_bytes_t resp, int32_t resp_len) {
  wchar_t wreq[2048];
  wchar_t wresp[2048];
  wchar_t exe[2048];
  if (!utf8_to_wide((const char*)req, req_len, wreq, 2048)) return 0;
  if (!utf8_to_wide((const char*)resp, resp_len, wresp, 2048)) return 0;
  DWORD exe_len = GetModuleFileNameW(NULL, exe, 2048);
  if (exe_len == 0 || exe_len >= 2048) return 0;
  wchar_t cmd[6144];
  _snwprintf(cmd, 6143, L"\"%s\" --kernel-worker \"%s\" \"%s\"", exe, wreq, wresp);
  cmd[6143] = 0;
  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  ZeroMemory(&si, sizeof(si));
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  ZeroMemory(&pi, sizeof(pi));
  BOOL ok = CreateProcessW(exe, cmd, NULL, NULL, FALSE,
                           CREATE_NO_WINDOW, NULL, NULL, &si, &pi);
  if (!ok) return 0;
  CloseHandle(pi.hThread);
  return (int64_t)(intptr_t)pi.hProcess;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_poll_worker(int64_t handle) {
  if (!handle) return 2;
  HANDLE h = (HANDLE)(uintptr_t)handle;
  DWORD w = WaitForSingleObject(h, 0);
  if (w == WAIT_TIMEOUT) return 0;
  if (w == WAIT_OBJECT_0) {
    DWORD code = 1;
    if (GetExitCodeProcess(h, &code) && code == 0) return 1;
    return 2;
  }
  return 2;
}

MOONBIT_FFI_EXPORT
void cairn_r5_close_worker(int64_t handle) {
  if (!handle) return;
  CloseHandle((HANDLE)(uintptr_t)handle);
}

MOONBIT_FFI_EXPORT
void cairn_r5_terminate_worker(int64_t handle) {
  if (!handle) return;
  TerminateProcess((HANDLE)(uintptr_t)handle, 1);
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_remove_file(moonbit_bytes_t path, int32_t len) {
  wchar_t w[2048];
  if (!utf8_to_wide((const char*)path, len, w, 2048)) return 0;
  return DeleteFileW(w) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_mkdir(moonbit_bytes_t path, int32_t len) {
  wchar_t w[2048];
  if (!utf8_to_wide((const char*)path, len, w, 2048)) return 0;
  if (CreateDirectoryW(w, NULL)) return 1;
  return GetLastError() == ERROR_ALREADY_EXISTS ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_r5_file_size(moonbit_bytes_t path, int32_t len) {
  wchar_t w[2048];
  if (!utf8_to_wide((const char*)path, len, w, 2048)) return -1;
  WIN32_FILE_ATTRIBUTE_DATA data;
  if (!GetFileAttributesExW(w, GetFileExInfoStandard, &data)) return -1;
  if (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) return -1;
  return ((int64_t)data.nFileSizeHigh << 32) | (int64_t)data.nFileSizeLow;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_write_bytes(moonbit_bytes_t path, int32_t plen,
                             moonbit_bytes_t data, int32_t dlen) {
  wchar_t w[2048];
  if (!utf8_to_wide((const char*)path, plen, w, 2048)) return 0;
  FILE* f = _wfopen(w, L"wb");
  if (!f) return 0;
  size_t written = dlen > 0 ? fwrite((const void*)data, 1, (size_t)dlen, f) : 0;
  fclose(f);
  return written == (size_t)(dlen > 0 ? dlen : 0) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_r5_run_program(moonbit_bytes_t prog, int32_t plen,
                             moonbit_bytes_t args, int32_t alen,
                             moonbit_bytes_t cwd, int32_t clen,
                             int32_t timeout_ms) {
  wchar_t wprog[1024];
  wchar_t wargs[8192];
  wchar_t wcwd[2048];
  if (!utf8_to_wide((const char*)prog, plen, wprog, 1024)) return -1;
  if (alen > 0) {
    if (!utf8_to_wide((const char*)args, alen, wargs, 8192)) return -1;
  } else {
    wargs[0] = 0;
  }
  int has_cwd = 0;
  if (clen > 0) {
    if (utf8_to_wide((const char*)cwd, clen, wcwd, 2048)) has_cwd = 1;
  }
  wchar_t cmd[12288];
  if (wargs[0]) {
    _snwprintf(cmd, 12287, L"\"%s\" %s", wprog, wargs);
  } else {
    _snwprintf(cmd, 12287, L"\"%s\"", wprog);
  }
  cmd[12287] = 0;
  HANDLE nul = CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  ZeroMemory(&si, sizeof(si));
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW | STARTF_USESTDHANDLES;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = nul;
  si.hStdOutput = nul;
  si.hStdError = nul;
  ZeroMemory(&pi, sizeof(pi));
  BOOL ok = CreateProcessW(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                           NULL, has_cwd ? wcwd : NULL, &si, &pi);
  if (nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
  if (!ok) return -1;
  DWORD wait_ms = timeout_ms > 0 ? (DWORD)timeout_ms : 300000;
  DWORD w = WaitForSingleObject(pi.hProcess, wait_ms);
  if (w == WAIT_TIMEOUT) {
    TerminateProcess(pi.hProcess, 1);
    WaitForSingleObject(pi.hProcess, 2000);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return -2;
  }
  DWORD code = 1;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return (int32_t)code;
}
