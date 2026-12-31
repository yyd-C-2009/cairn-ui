/* Cairn UI R4.4 MathJax worker process host.
 *
 * Spawns the Node.js MathJax worker with a hidden console (CREATE_NO_WINDOW),
 * captures stdout/stderr continuously on dedicated reader threads, writes
 * JSONL requests to stdin, and places the child in a kill-on-close Job Object
 * so no orphan worker survives desktop shutdown.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <moonbit.h>
#include <psapi.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#pragma comment(lib, "psapi.lib")

#define CAIRN_PROC_OUT_LIMIT (16u * 1024u * 1024u)
#define CAIRN_PROC_ERR_LIMIT (128u * 1024u)

static volatile LONG cairn_math_active_procs = 0;

typedef struct CairnProc {
  CRITICAL_SECTION cs;
  CONDITION_VARIABLE cv;
  char *out;
  size_t out_len;
  size_t out_cap;
  int out_overflow;
  char *err;
  size_t err_len;
  size_t err_cap;
  HANDLE process;
  HANDLE job;
  HANDLE stdin_w;
  HANDLE stdout_r;
  HANDLE stderr_r;
  HANDLE stdout_thread;
  HANDLE stderr_thread;
  int stdout_eof;
  int stderr_eof;
  int closed;
  int exit_code;
} CairnProc;

static void proc_append(char **buf, size_t *len, size_t *cap, const char *data,
                        size_t n, size_t limit) {
  if (n == 0) return;
  if (*len + n > limit) {
    /* Keep the newest bytes for diagnostics/output. */
    if (n >= limit) {
      data += n - limit;
      n = limit;
      *len = 0;
    }
    size_t drop = (*len + n) - limit;
    if (drop > *len) drop = *len;
    if (drop > 0) {
      memmove(*buf, *buf + drop, *len - drop);
      *len -= drop;
    }
  }
  if (*len + n > *cap) {
    size_t new_cap = *cap ? *cap : 8192;
    while (new_cap < *len + n) new_cap *= 2;
    if (new_cap > limit + 4096) new_cap = limit + 4096;
    char *nb = (char *)realloc(*buf, new_cap);
    if (!nb) return;
    *buf = nb;
    *cap = new_cap;
  }
  memcpy(*buf + *len, data, n);
  *len += n;
}

typedef struct ReaderArg {
  CairnProc *p;
  int is_stderr;
} ReaderArg;

static DWORD WINAPI proc_reader_thread(LPVOID param) {
  ReaderArg *arg = (ReaderArg *)param;
  CairnProc *p = arg->p;
  int is_stderr = arg->is_stderr;
  free(arg);
  char tmp[8192];
  HANDLE h = is_stderr ? p->stderr_r : p->stdout_r;
  for (;;) {
    DWORD n = 0;
    BOOL ok = ReadFile(h, tmp, (DWORD)sizeof(tmp), &n, NULL);
    if (!ok || n == 0) break;
    EnterCriticalSection(&p->cs);
    if (is_stderr) {
      proc_append(&p->err, &p->err_len, &p->err_cap, tmp, (size_t)n,
                  CAIRN_PROC_ERR_LIMIT);
    } else {
      if (p->out_len + n > CAIRN_PROC_OUT_LIMIT) {
        p->out_overflow = 1;
      } else {
        proc_append(&p->out, &p->out_len, &p->out_cap, tmp, (size_t)n,
                    CAIRN_PROC_OUT_LIMIT);
      }
    }
    WakeAllConditionVariable(&p->cv);
    LeaveCriticalSection(&p->cs);
  }
  EnterCriticalSection(&p->cs);
  if (is_stderr) {
    p->stderr_eof = 1;
  } else {
    p->stdout_eof = 1;
  }
  WakeAllConditionVariable(&p->cv);
  LeaveCriticalSection(&p->cs);
  return 0;
}

static wchar_t *utf8_to_wide(const uint8_t *s, int32_t len) {
  if (!s || len <= 0) return NULL;
  int needed = MultiByteToWideChar(CP_UTF8, 0, (LPCCH)s, len, NULL, 0);
  if (needed <= 0) return NULL;
  wchar_t *w = (wchar_t *)malloc(((size_t)needed + 1u) * sizeof(wchar_t));
  if (!w) return NULL;
  if (MultiByteToWideChar(CP_UTF8, 0, (LPCCH)s, len, w, needed) <= 0) {
    free(w);
    return NULL;
  }
  w[needed] = 0;
  return w;
}

static moonbit_bytes_t wide_to_utf8(const wchar_t *w) {
  if (!w) return moonbit_make_bytes(0, 0);
  int needed = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
  if (needed <= 1) return moonbit_make_bytes(0, 0);
  needed -= 1;
  moonbit_bytes_t out = moonbit_make_bytes(needed, 0);
  WideCharToMultiByte(CP_UTF8, 0, w, -1, (LPSTR)out, needed, NULL, NULL);
  return out;
}

static int file_exists_w(const wchar_t *path) {
  DWORD attr = GetFileAttributesW(path);
  return attr != INVALID_FILE_ATTRIBUTES && !(attr & FILE_ATTRIBUTE_DIRECTORY);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_mathjax_resolve_node(void) {
  wchar_t buf[2048];
  DWORD n = GetEnvironmentVariableW(L"CAIRN_NODE", buf, 2048);
  if (n > 0 && n < 2048 && file_exists_w(buf)) return wide_to_utf8(buf);
  n = SearchPathW(NULL, L"node.exe", NULL, 2048, buf, NULL);
  if (n > 0 && n < 2048) return wide_to_utf8(buf);
  const wchar_t *fallbacks[] = {
      L"C:\\nvm4w\\nodejs\\node.exe",
      L"C:\\Program Files\\nodejs\\node.exe",
      L"C:\\Program Files (x86)\\nodejs\\node.exe",
  };
  for (int i = 0; i < 3; i++) {
    if (file_exists_w(fallbacks[i])) return wide_to_utf8(fallbacks[i]);
  }
  return moonbit_make_bytes(0, 0);
}

static int try_worker_in(const wchar_t *dir, wchar_t *out, size_t cap) {
  if (!dir || !dir[0]) return 0;
  size_t len = wcslen(dir);
  const wchar_t *suffix = L"\\tools\\mathjax\\worker.mjs";
  size_t slen = wcslen(suffix);
  if (len + slen + 1 >= cap) return 0;
  wcscpy(out, dir);
  wcscat(out, suffix);
  return file_exists_w(out);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_mathjax_resolve_worker(void) {
  wchar_t buf[2048];
  DWORD n = GetEnvironmentVariableW(L"CAIRN_MATHJAX_WORKER", buf, 2048);
  if (n > 0 && n < 2048 && file_exists_w(buf)) return wide_to_utf8(buf);

  /* 1. Walk upward from the executable directory. */
  wchar_t exe[2048];
  DWORD exe_len = GetModuleFileNameW(NULL, exe, 2048);
  if (exe_len > 0 && exe_len < 2048) {
    wchar_t dir[2048];
    wcscpy(dir, exe);
    for (int level = 0; level < 10; level++) {
      wchar_t *slash = wcsrchr(dir, L'\\');
      if (!slash) break;
      *slash = 0;
      if (try_worker_in(dir, buf, 2048)) return wide_to_utf8(buf);
    }
  }
  /* 2. Walk upward from the current working directory. */
  wchar_t cwd[2048];
  DWORD cwd_len = GetCurrentDirectoryW(2048, cwd);
  if (cwd_len > 0 && cwd_len < 2048) {
    wchar_t dir[2048];
    wcscpy(dir, cwd);
    for (int level = 0; level < 10; level++) {
      if (try_worker_in(dir, buf, 2048)) return wide_to_utf8(buf);
      wchar_t *slash = wcsrchr(dir, L'\\');
      if (!slash) break;
      if (slash == dir + 2 && dir[1] == L':') {
        slash[1] = 0;
      } else {
        *slash = 0;
      }
      if (wcslen(dir) <= 3) break;
    }
  }
  return moonbit_make_bytes(0, 0);
}

/* Returns 0 on failure, otherwise opaque ProcState* as UInt64. */
MOONBIT_FFI_EXPORT
uint64_t cairn_math_proc_start(moonbit_bytes_t node_path, int32_t node_len,
                               moonbit_bytes_t worker_path, int32_t worker_len) {
  wchar_t *node_w = utf8_to_wide((const uint8_t *)node_path, node_len);
  wchar_t *worker_w = utf8_to_wide((const uint8_t *)worker_path, worker_len);
  if (!node_w || !worker_w) {
    free(node_w);
    free(worker_w);
    return 0;
  }
  SECURITY_ATTRIBUTES sa;
  memset(&sa, 0, sizeof(sa));
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE in_r = NULL, in_w = NULL, out_r = NULL, out_w = NULL, err_r = NULL,
         err_w = NULL;
  if (!CreatePipe(&in_r, &in_w, &sa, 0) ||
      !CreatePipe(&out_r, &out_w, &sa, 0) ||
      !CreatePipe(&err_r, &err_w, &sa, 0)) {
    if (in_r) CloseHandle(in_r);
    if (in_w) CloseHandle(in_w);
    if (out_r) CloseHandle(out_r);
    if (out_w) CloseHandle(out_w);
    if (err_r) CloseHandle(err_r);
    if (err_w) CloseHandle(err_w);
    free(node_w);
    free(worker_w);
    return 0;
  }
  SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(err_r, HANDLE_FLAG_INHERIT, 0);

  size_t cmd_len = wcslen(node_w) + wcslen(worker_w) + 32;
  wchar_t *cmd = (wchar_t *)malloc(cmd_len * sizeof(wchar_t));
  if (!cmd) {
    CloseHandle(in_r);
    CloseHandle(in_w);
    CloseHandle(out_r);
    CloseHandle(out_w);
    CloseHandle(err_r);
    CloseHandle(err_w);
    free(node_w);
    free(worker_w);
    return 0;
  }
  swprintf(cmd, cmd_len, L"\"%ls\" \"%ls\"", node_w, worker_w);

  /* Worker directory as current directory for deterministic relative loads. */
  wchar_t workdir[2048];
  wcscpy(workdir, worker_w);
  wchar_t *last_slash = wcsrchr(workdir, L'\\');
  if (last_slash) *last_slash = 0;

  STARTUPINFOW si;
  PROCESS_INFORMATION pi;
  memset(&si, 0, sizeof(si));
  memset(&pi, 0, sizeof(pi));
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = in_r;
  si.hStdOutput = out_w;
  si.hStdError = err_w;

  BOOL ok = CreateProcessW(node_w, cmd, NULL, NULL, TRUE,
                           CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP, NULL,
                           workdir[0] ? workdir : NULL, &si, &pi);
  free(cmd);
  free(node_w);
  free(worker_w);
  CloseHandle(in_r);
  CloseHandle(out_w);
  CloseHandle(err_w);
  if (!ok) {
    CloseHandle(in_w);
    CloseHandle(out_r);
    CloseHandle(err_r);
    return 0;
  }

  CairnProc *p = (CairnProc *)calloc(1, sizeof(CairnProc));
  if (!p) {
    TerminateProcess(pi.hProcess, 1);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    CloseHandle(in_w);
    CloseHandle(out_r);
    CloseHandle(err_r);
    return 0;
  }
  InitializeCriticalSection(&p->cs);
  InitializeConditionVariable(&p->cv);
  p->process = pi.hProcess;
  p->stdin_w = in_w;
  p->stdout_r = out_r;
  p->stderr_r = err_r;
  p->exit_code = -1;
  CloseHandle(pi.hThread);

  p->job = CreateJobObjectW(NULL, NULL);
  if (p->job) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION info;
    memset(&info, 0, sizeof(info));
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(p->job, JobObjectExtendedLimitInformation,
                                 &info, sizeof(info))) {
      CloseHandle(p->job);
      p->job = NULL;
    } else if (!AssignProcessToJobObject(p->job, p->process)) {
      CloseHandle(p->job);
      p->job = NULL;
    }
  }

  ReaderArg *a1 = (ReaderArg *)malloc(sizeof(ReaderArg));
  ReaderArg *a2 = (ReaderArg *)malloc(sizeof(ReaderArg));
  if (a1 && a2) {
    a1->p = p;
    a1->is_stderr = 0;
    a2->p = p;
    a2->is_stderr = 1;
    p->stdout_thread = CreateThread(NULL, 0, proc_reader_thread, a1, 0, NULL);
    p->stderr_thread = CreateThread(NULL, 0, proc_reader_thread, a2, 0, NULL);
  }
  if (!a1 || !a2 || !p->stdout_thread || !p->stderr_thread) {
    if (p->stdout_thread) CloseHandle(p->stdout_thread);
    if (p->stderr_thread) CloseHandle(p->stderr_thread);
    if (p->job) CloseHandle(p->job);
    TerminateProcess(p->process, 1);
    CloseHandle(p->process);
    CloseHandle(p->stdin_w);
    CloseHandle(p->stdout_r);
    CloseHandle(p->stderr_r);
    free(a1);
    free(a2);
    free(p->out);
    free(p->err);
    DeleteCriticalSection(&p->cs);
    free(p);
    return 0;
  }
  InterlockedIncrement(&cairn_math_active_procs);
  return (uint64_t)(uintptr_t)p;
}

static CairnProc *as_proc(uint64_t h) { return (CairnProc *)(uintptr_t)h; }

MOONBIT_FFI_EXPORT
int32_t cairn_math_proc_write(uint64_t handle, moonbit_bytes_t data,
                              int32_t len) {
  CairnProc *p = as_proc(handle);
  if (!p || p->closed || !p->stdin_w || len < 0) return -1;
  const uint8_t *ptr = (const uint8_t *)data;
  int32_t written = 0;
  while (written < len) {
    DWORD n = 0;
    DWORD chunk = (DWORD)(len - written);
    if (!WriteFile(p->stdin_w, ptr + written, chunk, &n, NULL)) return -1;
    if (n == 0) return -1;
    written += (int32_t)n;
  }
  return written;
}

/* status[0]: 1 = line returned, 0 = no complete line yet, -1 = stream closed
 * and no pending data, -2 = output overflow. */
MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_math_proc_take_line(uint64_t handle,
                                          int32_t *status) {
  CairnProc *p = as_proc(handle);
  if (status) *status = -1;
  if (!p) return moonbit_make_bytes(0, 0);
  EnterCriticalSection(&p->cs);
  if (p->out_overflow) {
    p->out_overflow = 0;
    if (status) *status = -2;
    LeaveCriticalSection(&p->cs);
    return moonbit_make_bytes(0, 0);
  }
  char *buf = p->out;
  size_t len = p->out_len;
  size_t nl = (size_t)-1;
  for (size_t i = 0; i < len; i++) {
    if (buf[i] == '\n') {
      nl = i;
      break;
    }
  }
  if (nl != (size_t)-1) {
    size_t line_len = nl;
    if (line_len > 0 && buf[line_len - 1] == '\r') line_len--;
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)line_len, 0);
    if (line_len > 0) memcpy(out, buf, line_len);
    memmove(buf, buf + nl + 1, len - (nl + 1));
    p->out_len = len - (nl + 1);
    if (status) *status = 1;
    LeaveCriticalSection(&p->cs);
    return out;
  }
  int closed = p->closed;
  if (closed && len == 0) {
    if (status) *status = -1;
    LeaveCriticalSection(&p->cs);
    return moonbit_make_bytes(0, 0);
  }
  if (len > 0 && p->stdout_eof) {
    size_t line_len = len;
    if (line_len > 0 && buf[line_len - 1] == '\r') line_len--;
    moonbit_bytes_t out = moonbit_make_bytes((int32_t)line_len, 0);
    if (line_len > 0) memcpy(out, buf, line_len);
    p->out_len = 0;
    if (status) *status = 1;
    LeaveCriticalSection(&p->cs);
    return out;
  }
  if (status) *status = 0;
  LeaveCriticalSection(&p->cs);
  return moonbit_make_bytes(0, 0);
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_math_proc_take_stderr(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p) return moonbit_make_bytes(0, 0);
  EnterCriticalSection(&p->cs);
  size_t len = p->err_len;
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)len, 0);
  if (len > 0) {
    memcpy(out, p->err, len);
    p->err_len = 0;
  }
  LeaveCriticalSection(&p->cs);
  return out;
}

MOONBIT_FFI_EXPORT
int32_t cairn_math_proc_alive(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p || p->closed) return 0;
  DWORD r = WaitForSingleObject(p->process, 0);
  if (r == WAIT_TIMEOUT) return 1;
  DWORD code = 0;
  if (GetExitCodeProcess(p->process, &code)) p->exit_code = (int)code;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_math_proc_exit_code(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p) return -1;
  DWORD code = 0;
  if (WaitForSingleObject(p->process, 0) != WAIT_TIMEOUT &&
      GetExitCodeProcess(p->process, &code)) {
    p->exit_code = (int)code;
  }
  return p->exit_code;
}

MOONBIT_FFI_EXPORT
int64_t cairn_math_proc_working_set(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p) return 0;
  PROCESS_MEMORY_COUNTERS pmc;
  memset(&pmc, 0, sizeof(pmc));
  if (GetProcessMemoryInfo(p->process, &pmc, sizeof(pmc))) {
    return (int64_t)pmc.WorkingSetSize;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_math_current_working_set(void) {
  PROCESS_MEMORY_COUNTERS pmc;
  memset(&pmc, 0, sizeof(pmc));
  if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc))) {
    return (int64_t)pmc.WorkingSetSize;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
void cairn_math_proc_terminate(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p || p->closed) return;
  if (p->job) {
    TerminateJobObject(p->job, 1);
  } else if (p->process) {
    TerminateProcess(p->process, 1);
  }
}

MOONBIT_FFI_EXPORT
void cairn_math_proc_close(uint64_t handle) {
  CairnProc *p = as_proc(handle);
  if (!p) return;
  EnterCriticalSection(&p->cs);
  p->closed = 1;
  WakeAllConditionVariable(&p->cv);
  LeaveCriticalSection(&p->cs);

  if (p->stdin_w) CloseHandle(p->stdin_w);
  if (p->job) {
    TerminateJobObject(p->job, 1);
  } else if (p->process) {
    TerminateProcess(p->process, 1);
  }
  if (p->process) WaitForSingleObject(p->process, 3000);
  if (p->stdout_thread) {
    WaitForSingleObject(p->stdout_thread, 2000);
    CloseHandle(p->stdout_thread);
  }
  if (p->stderr_thread) {
    WaitForSingleObject(p->stderr_thread, 2000);
    CloseHandle(p->stderr_thread);
  }
  if (p->job) CloseHandle(p->job);
  if (p->stdout_r) CloseHandle(p->stdout_r);
  if (p->stderr_r) CloseHandle(p->stderr_r);
  if (p->process) CloseHandle(p->process);
  free(p->out);
  free(p->err);
  DeleteCriticalSection(&p->cs);
  free(p);
  InterlockedDecrement(&cairn_math_active_procs);
}

MOONBIT_FFI_EXPORT
void cairn_math_sleep_ms(int32_t ms) {
  if (ms > 0) Sleep((DWORD)ms);
}

MOONBIT_FFI_EXPORT
int64_t cairn_math_now_ms(void) {
  return (int64_t)GetTickCount64();
}

MOONBIT_FFI_EXPORT
int32_t cairn_math_active_process_count(void) {
  return (int32_t)InterlockedCompareExchange(&cairn_math_active_procs, 0, 0);
}

MOONBIT_FFI_EXPORT
int64_t cairn_math_now_us(void) {
  static LARGE_INTEGER freq;
  static volatile LONG init = 0;
  LARGE_INTEGER now;
  if (InterlockedCompareExchange(&init, 1, 0) == 0) {
    QueryPerformanceFrequency(&freq);
  } else {
    while (freq.QuadPart == 0) Sleep(0);
  }
  QueryPerformanceCounter(&now);
  if (freq.QuadPart <= 0) return 0;
  return (int64_t)((now.QuadPart * 1000000LL) / freq.QuadPart);
}
