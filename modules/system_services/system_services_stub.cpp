// D02 system services native Win32 provider.
//
// Implements Unicode clipboard (CF_UNICODETEXT with explicit ownership
// transfer), IFileOpenDialog/IFileSaveDialog COM file dialogs, and HDROP /
// WM_DROPFILES parsing with DragQueryFileW/DragFinish. All native handles are
// opaque uint64_t values; strings cross the boundary as UTF-8 bytes owned by
// MoonBit and are copied or converted during the call. No MoonBit GC pointer is
// retained across calls or across threads.
//
// Default automated tests enable the provider's test-only clipboard backend
// and test-only dialog Show/result injection: they exercise the production
// ownership, COM object/configuration/release, path extraction and error/cancel
// paths without touching the user's clipboard, files, or showing UI.

#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <moonbit.h>

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <new>
#include <string>
#include <utility>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "uuid.lib")

// ---------------------------------------------------------------------------
// Shared enums / structs
// ---------------------------------------------------------------------------

enum CairnSysStage {
  CAIRN_SYS_STAGE_NONE = 0,
  CAIRN_SYS_STAGE_ALLOCATE = 1,
  CAIRN_SYS_STAGE_CLIPBOARD_OPEN = 2,
  CAIRN_SYS_STAGE_CLIPBOARD_EMPTY = 3,
  CAIRN_SYS_STAGE_CLIPBOARD_ALLOC = 4,
  CAIRN_SYS_STAGE_CLIPBOARD_LOCK = 5,
  CAIRN_SYS_STAGE_CLIPBOARD_SET = 6,
  CAIRN_SYS_STAGE_CLIPBOARD_CLOSE = 7,
  CAIRN_SYS_STAGE_CLIPBOARD_GET = 8,
  CAIRN_SYS_STAGE_CLIPBOARD_DECODE = 9,
  CAIRN_SYS_STAGE_COM_INIT = 10,
  CAIRN_SYS_STAGE_DIALOG_CREATE = 11,
  CAIRN_SYS_STAGE_DIALOG_CONFIGURE = 12,
  CAIRN_SYS_STAGE_DIALOG_SHOW = 13,
  CAIRN_SYS_STAGE_DIALOG_RESULTS = 14,
  CAIRN_SYS_STAGE_DIALOG_PATH = 15,
  CAIRN_SYS_STAGE_DROP_INVALID = 16,
  CAIRN_SYS_STAGE_DROP_QUERY = 17,
  CAIRN_SYS_STAGE_DROP_DECODE = 18,
  CAIRN_SYS_STAGE_DROP_FINISH = 19,
  CAIRN_SYS_STAGE_REAL_CLIP_SNAPSHOT = 20,
  CAIRN_SYS_STAGE_REAL_CLIP_RESTORE = 21,
  CAIRN_SYS_STAGE_REAL_CLIP_OPTIN = 22,
  CAIRN_SYS_STAGE_INVALID_HANDLE = 23,
  CAIRN_SYS_STAGE_INVALID_ARGUMENT = 24,
  CAIRN_SYS_STAGE_RESULT_ALLOC = 25,
};

enum CairnSysStat {
  CAIRN_SYS_STAT_CLIP_OPENS = 0,
  CAIRN_SYS_STAT_CLIP_OPEN_FAILURES = 1,
  CAIRN_SYS_STAT_CLIP_CLOSES = 2,
  CAIRN_SYS_STAT_CLIP_CLOSE_FAILURES = 3,
  CAIRN_SYS_STAT_CLIP_EMPTIES = 4,
  CAIRN_SYS_STAT_CLIP_EMPTY_FAILURES = 5,
  CAIRN_SYS_STAT_CLIP_SETS = 6,
  CAIRN_SYS_STAT_CLIP_SET_FAILURES = 7,
  CAIRN_SYS_STAT_CLIP_SET_TRANSFERS = 8,
  CAIRN_SYS_STAT_CLIP_GETS = 9,
  CAIRN_SYS_STAT_CLIP_GET_FAILURES = 10,
  CAIRN_SYS_STAT_GLOBAL_ALLOCS = 11,
  CAIRN_SYS_STAT_GLOBAL_ALLOC_FAILURES = 12,
  CAIRN_SYS_STAT_GLOBAL_FREES = 13,
  CAIRN_SYS_STAT_GLOBAL_TRANSFERS = 14,
  CAIRN_SYS_STAT_GLOBAL_OWNED_LIVE = 15,
  CAIRN_SYS_STAT_FAKE_CLIP_RELEASES = 16,
  CAIRN_SYS_STAT_FAKE_CLIP_LIVE_HANDLES = 17,
  CAIRN_SYS_STAT_DIALOG_CREATES = 18,
  CAIRN_SYS_STAT_DIALOG_CREATE_FAILURES = 19,
  CAIRN_SYS_STAT_DIALOG_LIVE = 20,
  CAIRN_SYS_STAT_DIALOG_RELEASES = 21,
  CAIRN_SYS_STAT_DIALOG_CONFIGURES = 22,
  CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES = 23,
  CAIRN_SYS_STAT_DIALOG_SHOWS = 24,
  CAIRN_SYS_STAT_DIALOG_CANCELS = 25,
  CAIRN_SYS_STAT_DIALOG_ERRORS = 26,
  CAIRN_SYS_STAT_DIALOG_SUCCESSES = 27,
  CAIRN_SYS_STAT_DIALOG_PATHS = 28,
  CAIRN_SYS_STAT_COM_PATH_ALLOCS = 29,
  CAIRN_SYS_STAT_COM_PATH_FREES = 30,
  CAIRN_SYS_STAT_SHELL_ARRAY_RELEASES = 31,
  CAIRN_SYS_STAT_SHELL_ITEM_RELEASES = 32,
  CAIRN_SYS_STAT_FAKE_ITEM_LIVE = 33,
  CAIRN_SYS_STAT_FAKE_ITEM_ADDREFS = 34,
  CAIRN_SYS_STAT_FAKE_ITEM_RELEASES = 35,
  CAIRN_SYS_STAT_FAKE_ARRAY_LIVE = 36,
  CAIRN_SYS_STAT_FAKE_ARRAY_ADDREFS = 37,
  CAIRN_SYS_STAT_FAKE_ARRAY_RELEASES = 38,
  CAIRN_SYS_STAT_DROP_RECEIVED = 39,
  CAIRN_SYS_STAT_DROP_QUERY_CALLS = 40,
  CAIRN_SYS_STAT_DROP_FINISHES = 41,
  CAIRN_SYS_STAT_DROP_SUCCESSES = 42,
  CAIRN_SYS_STAT_DROP_CANCELS = 43,
  CAIRN_SYS_STAT_DROP_ERRORS = 44,
  CAIRN_SYS_STAT_DROP_CREATED = 45,
  CAIRN_SYS_STAT_RESULT_CREATES = 46,
  CAIRN_SYS_STAT_RESULT_RELEASES = 47,
  CAIRN_SYS_STAT_RESULT_LIVE = 48,
  CAIRN_SYS_STAT_REAL_CLIP_SNAPSHOT_FORMATS = 49,
  CAIRN_SYS_STAT_REAL_CLIP_RESTORE_FORMATS = 50,
  CAIRN_SYS_STAT_REAL_CLIP_ROUNDTRIPS = 51,
  CAIRN_SYS_STAT_REAL_CLIP_SKIPPED = 52,
  CAIRN_SYS_STAT_COUNT = 53,
};

struct CairnSysStats {
  int64_t v[CAIRN_SYS_STAT_COUNT];
  CairnSysStats() { memset(v, 0, sizeof(v)); }
};

static void stat_add(CairnSysStats *stats, int index, int64_t delta) {
  if (stats && index >= 0 && index < CAIRN_SYS_STAT_COUNT) {
    stats->v[index] += delta;
  }
}

static inline int32_t cairn_hr_from_win32(DWORD error) {
  if (error == 0) {
    return static_cast<int32_t>(E_FAIL);
  }
  return static_cast<int32_t>(HRESULT_FROM_WIN32(error));
}

// ---------------------------------------------------------------------------
// UTF-8 / UTF-16 and MoonBit byte helpers
// ---------------------------------------------------------------------------

static moonbit_bytes_t bytes_from_string(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes(static_cast<int32_t>(s.size()), 0);
  if (out && !s.empty()) {
    memcpy(out, s.data(), s.size());
  }
  return out;
}

static bool utf8_to_wide(const uint8_t *data, int32_t len,
                         std::wstring *out) {
  if (!out) {
    return false;
  }
  out->clear();
  if (len < 0 || (len > 0 && data == nullptr)) {
    return false;
  }
  if (len == 0) {
    return true;
  }
  int n = MultiByteToWideChar(CP_UTF8, 0,
                              reinterpret_cast<const char *>(data), len, nullptr,
                              0);
  if (n <= 0) {
    return false;
  }
  out->resize(static_cast<size_t>(n));
  int got = MultiByteToWideChar(CP_UTF8, 0,
                                reinterpret_cast<const char *>(data), len,
                                &(*out)[0], n);
  if (got <= 0) {
    out->clear();
    return false;
  }
  out->resize(static_cast<size_t>(got));
  return true;
}

static bool wide_to_utf8(const wchar_t *data, size_t len, std::string *out) {
  if (!out) {
    return false;
  }
  out->clear();
  if (len == 0) {
    return true;
  }
  if (!data || len > static_cast<size_t>(INT32_MAX)) {
    return false;
  }
  int n = WideCharToMultiByte(CP_UTF8, 0, data, static_cast<int>(len), nullptr,
                              0, nullptr, nullptr);
  if (n <= 0) {
    return false;
  }
  out->resize(static_cast<size_t>(n));
  int got = WideCharToMultiByte(CP_UTF8, 0, data, static_cast<int>(len),
                                &(*out)[0], n, nullptr, nullptr);
  if (got <= 0) {
    out->clear();
    return false;
  }
  out->resize(static_cast<size_t>(got));
  return true;
}

// ---------------------------------------------------------------------------
// Provider, result, global memory tracking
// ---------------------------------------------------------------------------

#define CAIRN_SYS_PROVIDER_MAGIC 0x53595031u
#define CAIRN_SYS_RESULT_MAGIC 0x53595231u

struct CairnSysProvider;

struct CairnSysResult {
  uint32_t magic;
  int32_t ok;
  int32_t cancelled;
  int32_t stage;
  int32_t hresult;
  std::string text;
  std::vector<std::string> paths;
  CairnSysStats *stats;

  CairnSysResult()
      : magic(CAIRN_SYS_RESULT_MAGIC), ok(0), cancelled(0),
        stage(CAIRN_SYS_STAGE_NONE), hresult(0), stats(nullptr) {}
};

struct CairnSysProvider {
  uint32_t magic;
  CairnSysStats stats;
  HWND owner_hwnd;

  int32_t fake_clip_enabled;
  HANDLE fake_clip_handle;
  int32_t fake_fail_open;
  int32_t fake_fail_empty;
  int32_t fake_fail_set;
  int32_t fake_fail_close;
  int32_t fake_fail_get;
  int32_t fake_available_override; // -1 auto, 0 unavailable, 1 available

  int32_t dialog_inject;
  int32_t dialog_inject_show_hr;
  std::string dialog_inject_paths; // NUL-separated UTF-8 paths

  CairnSysProvider()
      : magic(CAIRN_SYS_PROVIDER_MAGIC), owner_hwnd(nullptr),
        fake_clip_enabled(0), fake_clip_handle(nullptr), fake_fail_open(0),
        fake_fail_empty(0), fake_fail_set(0), fake_fail_close(0),
        fake_fail_get(0), fake_available_override(-1), dialog_inject(0),
        dialog_inject_show_hr(0) {}
};

static CairnSysProvider *as_provider(uint64_t handle) {
  if (handle == 0) {
    return nullptr;
  }
  CairnSysProvider *p =
      reinterpret_cast<CairnSysProvider *>(static_cast<uintptr_t>(handle));
  if (p->magic != CAIRN_SYS_PROVIDER_MAGIC) {
    return nullptr;
  }
  return p;
}

static CairnSysResult *as_result(uint64_t handle) {
  if (handle == 0) {
    return nullptr;
  }
  CairnSysResult *r =
      reinterpret_cast<CairnSysResult *>(static_cast<uintptr_t>(handle));
  if (r->magic != CAIRN_SYS_RESULT_MAGIC) {
    return nullptr;
  }
  return r;
}

static CairnSysResult *result_new(CairnSysStats *stats) {
  CairnSysResult *r = new (std::nothrow) CairnSysResult();
  if (!r) {
    return nullptr;
  }
  r->stats = stats;
  if (stats) {
    stat_add(stats, CAIRN_SYS_STAT_RESULT_CREATES, 1);
    stat_add(stats, CAIRN_SYS_STAT_RESULT_LIVE, 1);
  }
  return r;
}

static void result_free_internal(CairnSysResult *r) {
  if (!r) {
    return;
  }
  if (r->stats) {
    stat_add(r->stats, CAIRN_SYS_STAT_RESULT_RELEASES, 1);
    stat_add(r->stats, CAIRN_SYS_STAT_RESULT_LIVE, -1);
  }
  r->magic = 0;
  delete r;
}

static CairnSysResult *result_error_result(const char *detail) {
  CairnSysResult *r = result_new(nullptr);
  if (r) {
    r->stage = CAIRN_SYS_STAGE_INVALID_HANDLE;
    r->hresult = static_cast<int32_t>(E_HANDLE);
    r->text = detail ? detail : "native provider handle is invalid";
  }
  return r;
}

static void set_error(CairnSysResult *res, int32_t stage, int32_t hr,
                      const std::string &detail) {
  if (!res) {
    return;
  }
  res->ok = 0;
  res->cancelled = 0;
  res->stage = stage;
  res->hresult = hr;
  res->text = detail;
}

static void set_error_win32(CairnSysResult *res, int32_t stage, DWORD error,
                            const std::string &detail) {
  set_error(res, stage, cairn_hr_from_win32(error), detail);
}

static HGLOBAL alloc_global_tracked(CairnSysStats *stats, SIZE_T bytes) {
  HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (!h) {
    stat_add(stats, CAIRN_SYS_STAT_GLOBAL_ALLOC_FAILURES, 1);
    return nullptr;
  }
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_ALLOCS, 1);
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_OWNED_LIVE, 1);
  return h;
}

static void free_global_owned(CairnSysStats *stats, HGLOBAL h) {
  if (!h) {
    return;
  }
  GlobalFree(h);
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_FREES, 1);
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_OWNED_LIVE, -1);
}

static void transfer_global_owned(CairnSysStats *stats) {
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_TRANSFERS, 1);
  stat_add(stats, CAIRN_SYS_STAT_GLOBAL_OWNED_LIVE, -1);
}

static void release_fake_clipboard_handle(CairnSysProvider *p) {
  if (p && p->fake_clip_handle) {
    GlobalFree(p->fake_clip_handle);
    p->fake_clip_handle = nullptr;
    stat_add(&p->stats, CAIRN_SYS_STAT_FAKE_CLIP_RELEASES, 1);
    stat_add(&p->stats, CAIRN_SYS_STAT_FAKE_CLIP_LIVE_HANDLES, -1);
  }
}

// ---------------------------------------------------------------------------
// Clipboard backend abstraction and production helpers
// ---------------------------------------------------------------------------

struct CairnClipOps {
  BOOL (*open)(void *ctx);
  BOOL (*empty)(void *ctx);
  BOOL (*close)(void *ctx);
  BOOL (*available)(void *ctx);
  HANDLE (*set)(void *ctx, HANDLE data);
  HANDLE (*get)(void *ctx);
};

static BOOL real_clip_open(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  HWND owner = (p && p->owner_hwnd) ? p->owner_hwnd : nullptr;
  for (int attempt = 0; attempt < 20; ++attempt) {
    if (OpenClipboard(owner)) {
      return TRUE;
    }
    DWORD error = GetLastError();
    if (error == ERROR_ACCESS_DENIED) {
      Sleep(5);
      continue;
    }
    SetLastError(error);
    return FALSE;
  }
  return FALSE;
}

static BOOL real_clip_empty(void *ctx) {
  (void)ctx;
  return EmptyClipboard();
}

static BOOL real_clip_close(void *ctx) {
  (void)ctx;
  return CloseClipboard();
}

static BOOL real_clip_available(void *ctx) {
  (void)ctx;
  return IsClipboardFormatAvailable(CF_UNICODETEXT) ? TRUE : FALSE;
}

static HANDLE real_clip_set(void *ctx, HANDLE data) {
  (void)ctx;
  return SetClipboardData(CF_UNICODETEXT, data);
}

static HANDLE real_clip_get(void *ctx) {
  (void)ctx;
  return GetClipboardData(CF_UNICODETEXT);
}

static const CairnClipOps g_real_clip_ops = {
    real_clip_open, real_clip_empty, real_clip_close, real_clip_available,
    real_clip_set, real_clip_get};

static BOOL fake_clip_open(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_fail_open) {
    SetLastError(ERROR_ACCESS_DENIED);
    return FALSE;
  }
  return TRUE;
}

static BOOL fake_clip_empty(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_fail_empty) {
    SetLastError(ERROR_ACCESS_DENIED);
    return FALSE;
  }
  release_fake_clipboard_handle(p);
  return TRUE;
}

static BOOL fake_clip_close(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_fail_close) {
    SetLastError(ERROR_INVALID_HANDLE);
    return FALSE;
  }
  return TRUE;
}

static BOOL fake_clip_available(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_available_override == 0) {
    return FALSE;
  }
  if (p->fake_available_override == 1) {
    return TRUE;
  }
  return p->fake_clip_handle != nullptr ? TRUE : FALSE;
}

static HANDLE fake_clip_set(void *ctx, HANDLE data) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_fail_set) {
    SetLastError(ERROR_ACCESS_DENIED);
    return nullptr;
  }
  if (p->fake_clip_handle) {
    release_fake_clipboard_handle(p);
  }
  p->fake_clip_handle = data;
  stat_add(&p->stats, CAIRN_SYS_STAT_FAKE_CLIP_LIVE_HANDLES, 1);
  return data;
}

static HANDLE fake_clip_get(void *ctx) {
  CairnSysProvider *p = reinterpret_cast<CairnSysProvider *>(ctx);
  if (p->fake_fail_get) {
    SetLastError(ERROR_ACCESS_DENIED);
    return nullptr;
  }
  if (!p->fake_clip_handle) {
    SetLastError(ERROR_ACCESS_DENIED);
    return nullptr;
  }
  return p->fake_clip_handle;
}

static const CairnClipOps g_fake_clip_ops = {
    fake_clip_open, fake_clip_empty, fake_clip_close, fake_clip_available,
    fake_clip_set, fake_clip_get};

static bool clip_close_call(const CairnClipOps *ops, void *ctx,
                            CairnSysStats *stats) {
  stat_add(stats, CAIRN_SYS_STAT_CLIP_CLOSES, 1);
  if (!ops->close(ctx)) {
    stat_add(stats, CAIRN_SYS_STAT_CLIP_CLOSE_FAILURES, 1);
    return false;
  }
  return true;
}

// SetClipboardData ownership rule:
// - before SetClipboardData succeeds, this function owns the HGLOBAL;
// - on open/empty/set failure the HGLOBAL is GlobalFree'd and CloseClipboard
//   is called whenever the clipboard had been opened;
// - after SetClipboardData returns non-NULL, ownership has transferred to the
//   clipboard/system, so the handle is NEVER GlobalFree'd by this function.
//   CloseClipboard is still called, and a CloseClipboard failure is reported
//   without freeing the transferred handle.
static void clip_set_impl(CairnSysProvider *p, const CairnClipOps *ops,
                          void *ctx, const uint8_t *data, int32_t len,
                          CairnSysResult *res) {
  CairnSysStats *st = &p->stats;
  stat_add(st, CAIRN_SYS_STAT_CLIP_SETS, 1);
  if (len < 0 || (len > 0 && data == nullptr)) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_INVALID_ARGUMENT,
              static_cast<int32_t>(E_INVALIDARG), "invalid UTF-8 text buffer");
    return;
  }
  if (len == 0) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_OPENS, 1);
    if (!ops->open(ctx)) {
      DWORD error = GetLastError();
      stat_add(st, CAIRN_SYS_STAT_CLIP_OPEN_FAILURES, 1);
      stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_OPEN, error,
                      "OpenClipboard");
      return;
    }
    stat_add(st, CAIRN_SYS_STAT_CLIP_EMPTIES, 1);
    if (!ops->empty(ctx)) {
      DWORD error = GetLastError();
      stat_add(st, CAIRN_SYS_STAT_CLIP_EMPTY_FAILURES, 1);
      clip_close_call(ops, ctx, st);
      stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_EMPTY, error,
                      "EmptyClipboard");
      return;
    }
    if (!clip_close_call(ops, ctx, st)) {
      DWORD error = GetLastError();
      stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_CLOSE, error,
                      "CloseClipboard");
      return;
    }
    res->ok = 1;
    return;
  }

  std::wstring wide;
  if (!utf8_to_wide(data, len, &wide)) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_CLIPBOARD_DECODE,
              static_cast<int32_t>(E_INVALIDARG), "UTF-8 to UTF-16 conversion");
    return;
  }
  size_t wchars = wide.size() + 1;
  if (wchars > static_cast<size_t>(SIZE_MAX / sizeof(wchar_t))) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_CLIPBOARD_ALLOC,
              static_cast<int32_t>(E_OUTOFMEMORY), "text too large");
    return;
  }
  SIZE_T byte_size = static_cast<SIZE_T>(wchars * sizeof(wchar_t));
  HGLOBAL h = alloc_global_tracked(st, byte_size);
  if (!h) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_CLIPBOARD_ALLOC,
              static_cast<int32_t>(E_OUTOFMEMORY), "GlobalAlloc");
    return;
  }
  LPVOID mem = GlobalLock(h);
  if (!mem) {
    DWORD error = GetLastError();
    free_global_owned(st, h);
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_LOCK, error, "GlobalLock");
    return;
  }
  memcpy(mem, wide.c_str(), wide.size() * sizeof(wchar_t));
  reinterpret_cast<wchar_t *>(mem)[wide.size()] = L'\0';
  SetLastError(0);
  BOOL unlocked = GlobalUnlock(h);
  if (!unlocked && GetLastError() != NO_ERROR) {
    DWORD error = GetLastError();
    free_global_owned(st, h);
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_LOCK, error,
                    "GlobalUnlock");
    return;
  }

  stat_add(st, CAIRN_SYS_STAT_CLIP_OPENS, 1);
  if (!ops->open(ctx)) {
    DWORD error = GetLastError();
    free_global_owned(st, h);
    stat_add(st, CAIRN_SYS_STAT_CLIP_OPEN_FAILURES, 1);
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_OPEN, error,
                    "OpenClipboard");
    return;
  }
  stat_add(st, CAIRN_SYS_STAT_CLIP_EMPTIES, 1);
  if (!ops->empty(ctx)) {
    DWORD error = GetLastError();
    clip_close_call(ops, ctx, st);
    free_global_owned(st, h);
    stat_add(st, CAIRN_SYS_STAT_CLIP_EMPTY_FAILURES, 1);
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_EMPTY, error,
                    "EmptyClipboard");
    return;
  }
  HANDLE stored = ops->set(ctx, h);
  if (stored == nullptr) {
    DWORD error = GetLastError();
    clip_close_call(ops, ctx, st);
    free_global_owned(st, h);
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_SET, error,
                    "SetClipboardData");
    return;
  }
  // Ownership has transferred to the clipboard. Never GlobalFree h now.
  transfer_global_owned(st);
  stat_add(st, CAIRN_SYS_STAT_CLIP_SET_TRANSFERS, 1);
  if (!clip_close_call(ops, ctx, st)) {
    DWORD error = GetLastError();
    stat_add(st, CAIRN_SYS_STAT_CLIP_SET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_CLOSE, error,
                    "CloseClipboard after SetClipboardData");
    return;
  }
  res->ok = 1;
}

static void clip_get_impl(CairnSysProvider *p, const CairnClipOps *ops,
                          void *ctx, CairnSysResult *res) {
  CairnSysStats *st = &p->stats;
  stat_add(st, CAIRN_SYS_STAT_CLIP_GETS, 1);
  stat_add(st, CAIRN_SYS_STAT_CLIP_OPENS, 1);
  if (!ops->open(ctx)) {
    DWORD error = GetLastError();
    stat_add(st, CAIRN_SYS_STAT_CLIP_OPEN_FAILURES, 1);
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_OPEN, error,
                    "OpenClipboard");
    return;
  }
  if (!ops->available(ctx)) {
    if (!clip_close_call(ops, ctx, st)) {
      DWORD error = GetLastError();
      stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_CLOSE, error,
                      "CloseClipboard");
      return;
    }
    res->ok = 1;
    res->text.clear();
    return;
  }
  HANDLE h = ops->get(ctx);
  if (!h) {
    DWORD error = GetLastError();
    clip_close_call(ops, ctx, st);
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_GET, error,
                    "GetClipboardData");
    return;
  }
  LPVOID mem = GlobalLock(h);
  if (!mem) {
    DWORD error = GetLastError();
    clip_close_call(ops, ctx, st);
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_LOCK, error, "GlobalLock");
    return;
  }
  SIZE_T byte_size = GlobalSize(h);
  if (byte_size < sizeof(wchar_t) ||
      (byte_size % sizeof(wchar_t)) != 0) {
    SetLastError(0);
    BOOL unlocked = GlobalUnlock(h);
    DWORD unlock_error = GetLastError();
    bool close_ok = clip_close_call(ops, ctx, st);
    DWORD close_error = GetLastError();
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    if (!unlocked && unlock_error != NO_ERROR) {
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_LOCK, unlock_error,
                      "GlobalUnlock");
    } else if (!close_ok) {
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_CLOSE, close_error,
                      "CloseClipboard");
    } else {
      set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_GET, ERROR_INVALID_DATA,
                      "GlobalSize of CF_UNICODETEXT");
    }
    return;
  }
  size_t units = static_cast<size_t>(byte_size / sizeof(wchar_t));
  const wchar_t *wptr = reinterpret_cast<const wchar_t *>(mem);
  size_t text_units = 0;
  while (text_units < units && wptr[text_units] != L'\0') {
    ++text_units;
  }
  std::wstring wide(wptr, text_units);
  SetLastError(0);
  BOOL unlocked = GlobalUnlock(h);
  DWORD unlock_error = GetLastError();
  bool close_ok = clip_close_call(ops, ctx, st);
  DWORD close_error = GetLastError();
  if (!unlocked && unlock_error != NO_ERROR) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_LOCK, unlock_error,
                    "GlobalUnlock");
    return;
  }
  if (!close_ok) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error_win32(res, CAIRN_SYS_STAGE_CLIPBOARD_CLOSE, close_error,
                    "CloseClipboard");
    return;
  }
  std::string out;
  if (!wide_to_utf8(wide.data(), wide.size(), &out)) {
    stat_add(st, CAIRN_SYS_STAT_CLIP_GET_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_CLIPBOARD_DECODE,
              static_cast<int32_t>(E_FAIL), "UTF-16 to UTF-8 conversion");
    return;
  }
  res->text = out;
  res->ok = 1;
}

// ---------------------------------------------------------------------------
// HDROP / WM_DROPFILES helper
// ---------------------------------------------------------------------------

static bool parse_nul_separated_utf8(const uint8_t *data, int32_t len,
                                     std::vector<std::string> *out) {
  if (!out) {
    return false;
  }
  out->clear();
  if (len < 0 || (len > 0 && data == nullptr)) {
    return false;
  }
  int32_t start = 0;
  for (int32_t i = 0; i <= len; ++i) {
    if (i == len || data[i] == 0) {
      if (i > start) {
        out->push_back(std::string(reinterpret_cast<const char *>(data + start),
                                   static_cast<size_t>(i - start)));
      }
      start = i + 1;
    }
  }
  return true;
}

// Builds a real HDROP (HGLOBAL containing DROPFILES + UTF-16 file list).
static HGLOBAL build_hdrop(const std::vector<std::string> &paths) {
  std::vector<std::wstring> wide_paths;
  wide_paths.reserve(paths.size());
  size_t total_wchars = 0;
  for (const std::string &path : paths) {
    std::wstring w;
    if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(path.data()),
                      static_cast<int32_t>(path.size()), &w)) {
      return nullptr;
    }
    total_wchars += w.size() + 1;
    wide_paths.push_back(std::move(w));
  }
  // Double NUL terminator for the list (an empty list still has one NUL).
  total_wchars += 1;
  size_t total_bytes = sizeof(DROPFILES) + total_wchars * sizeof(wchar_t);
  HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, total_bytes);
  if (!h) {
    return nullptr;
  }
  LPVOID mem = GlobalLock(h);
  if (!mem) {
    GlobalFree(h);
    return nullptr;
  }
  DROPFILES *df = reinterpret_cast<DROPFILES *>(mem);
  df->pFiles = static_cast<DWORD>(sizeof(DROPFILES));
  df->pt.x = 0;
  df->pt.y = 0;
  df->fNC = FALSE;
  df->fWide = TRUE;
  wchar_t *list =
      reinterpret_cast<wchar_t *>(reinterpret_cast<BYTE *>(mem) +
                                  sizeof(DROPFILES));
  size_t pos = 0;
  for (const std::wstring &w : wide_paths) {
    if (!w.empty()) {
      memcpy(list + pos, w.data(), w.size() * sizeof(wchar_t));
      pos += w.size();
    }
    list[pos++] = L'\0';
  }
  list[pos++] = L'\0';
  GlobalUnlock(h);
  return h;
}

static bool collect_hdrop_paths(HDROP hdrop, CairnSysStats *stats,
                                std::vector<std::string> *paths,
                                CairnSysResult *res) {
  if (!paths) {
    return false;
  }
  paths->clear();
  stat_add(stats, CAIRN_SYS_STAT_DROP_QUERY_CALLS, 1);
  UINT count = DragQueryFileW(hdrop, 0xFFFFFFFFu, nullptr, 0);
  if (count == 0) {
    return true;
  }
  for (UINT i = 0; i < count; ++i) {
    stat_add(stats, CAIRN_SYS_STAT_DROP_QUERY_CALLS, 1);
    UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
    if (len == 0) {
      set_error(res, CAIRN_SYS_STAGE_DROP_QUERY,
                static_cast<int32_t>(E_FAIL), "DragQueryFileW length");
      return false;
    }
    std::wstring w(static_cast<size_t>(len) + 1, L'\0');
    stat_add(stats, CAIRN_SYS_STAT_DROP_QUERY_CALLS, 1);
    UINT got = DragQueryFileW(hdrop, i, &w[0], len + 1);
    if (got != len) {
      set_error(res, CAIRN_SYS_STAGE_DROP_QUERY,
                static_cast<int32_t>(E_FAIL), "DragQueryFileW path");
      return false;
    }
    w.resize(static_cast<size_t>(got));
    std::string utf8;
    if (!wide_to_utf8(w.data(), w.size(), &utf8)) {
      set_error(res, CAIRN_SYS_STAGE_DROP_DECODE,
                static_cast<int32_t>(E_FAIL), "UTF-16 to UTF-8 path conversion");
      return false;
    }
    paths->push_back(std::move(utf8));
  }
  return true;
}

static void handle_drop_impl(CairnSysProvider *p, uint64_t hdrop_u64,
                             CairnSysResult *res) {
  CairnSysStats *st = &p->stats;
  stat_add(st, CAIRN_SYS_STAT_DROP_RECEIVED, 1);
  if (hdrop_u64 == 0) {
    stat_add(st, CAIRN_SYS_STAT_DROP_ERRORS, 1);
    set_error(res, CAIRN_SYS_STAGE_DROP_INVALID,
              static_cast<int32_t>(E_HANDLE), "HDROP is null");
    return;
  }
  HDROP hdrop = reinterpret_cast<HDROP>(static_cast<uintptr_t>(hdrop_u64));
  std::vector<std::string> paths;
  bool ok = collect_hdrop_paths(hdrop, st, &paths, res);
  // WM_DROPFILES/wParam ownership: always DragFinish exactly once, including
  // error paths, to release the shell-global-memory HDROP.
  DragFinish(hdrop);
  stat_add(st, CAIRN_SYS_STAT_DROP_FINISHES, 1);
  if (!ok) {
    stat_add(st, CAIRN_SYS_STAT_DROP_ERRORS, 1);
    return;
  }
  if (paths.empty()) {
    stat_add(st, CAIRN_SYS_STAT_DROP_CANCELS, 1);
    res->ok = 1;
    res->cancelled = 1;
    res->paths.clear();
    return;
  }
  stat_add(st, CAIRN_SYS_STAT_DROP_SUCCESSES, 1);
  res->ok = 1;
  res->cancelled = 0;
  res->paths = std::move(paths);
}

// ---------------------------------------------------------------------------
// Dialog COM objects, path extraction, and configuration
// ---------------------------------------------------------------------------

static void release_shell_item(IShellItem *item, CairnSysStats *stats) {
  if (item) {
    item->Release();
    stat_add(stats, CAIRN_SYS_STAT_SHELL_ITEM_RELEASES, 1);
  }
}

static void release_shell_array(IShellItemArray *array, CairnSysStats *stats) {
  if (array) {
    array->Release();
    stat_add(stats, CAIRN_SYS_STAT_SHELL_ARRAY_RELEASES, 1);
  }
}

// Test-only COM doubles implementing the real IShellItem/IShellItemArray
// vtables. They hand out CoTaskMemAlloc'd display names so the production
// extraction path exercises CoTaskMemFree, AddRef/GetItemAt/Release and array
// ownership without touching any user filesystem path.
class CairnFakeShellItem : public IShellItem {
 public:
  CairnFakeShellItem(std::wstring path, CairnSysStats *stats)
      : ref_(1), path_(std::move(path)), stats_(stats) {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ITEM_LIVE, 1);
    }
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IShellItem)) {
      *ppvObject = static_cast<IShellItem *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ITEM_ADDREFS, 1);
    }
    return static_cast<ULONG>(InterlockedIncrement(&ref_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ITEM_RELEASES, 1);
    }
    LONG ref = InterlockedDecrement(&ref_);
    if (ref == 0) {
      delete this;
      return 0;
    }
    return static_cast<ULONG>(ref);
  }

  HRESULT STDMETHODCALLTYPE BindToHandler(IBindCtx *, REFGUID, REFIID,
                                          void **ppv) override {
    if (ppv) {
      *ppv = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetParent(IShellItem **ppsi) override {
    if (ppsi) {
      *ppsi = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetDisplayName(SIGDN sigdnName,
                                           LPWSTR *ppszName) override {
    if (!ppszName) {
      return E_POINTER;
    }
    *ppszName = nullptr;
    if (sigdnName != SIGDN_FILESYSPATH && sigdnName != SIGDN_NORMALDISPLAY) {
      return E_INVALIDARG;
    }
    size_t bytes = (path_.size() + 1) * sizeof(wchar_t);
    LPWSTR out = static_cast<LPWSTR>(CoTaskMemAlloc(bytes));
    if (!out) {
      return E_OUTOFMEMORY;
    }
    memcpy(out, path_.c_str(), bytes);
    *ppszName = out;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetAttributes(SFGAOF, SFGAOF *attribs) override {
    if (attribs) {
      *attribs = 0;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE Compare(IShellItem *, SICHINTF,
                                    int *piOrder) override {
    if (piOrder) {
      *piOrder = 0;
    }
    return E_NOTIMPL;
  }

 private:
  ~CairnFakeShellItem() {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ITEM_LIVE, -1);
    }
  }

  volatile LONG ref_;
  std::wstring path_;
  CairnSysStats *stats_;
};

class CairnFakeShellItemArray : public IShellItemArray {
 public:
  CairnFakeShellItemArray(std::vector<std::wstring> paths,
                          CairnSysStats *stats)
      : ref_(1), stats_(stats) {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ARRAY_LIVE, 1);
    }
    for (std::wstring &path : paths) {
      CairnFakeShellItem *item =
          new (std::nothrow) CairnFakeShellItem(std::move(path), stats_);
      if (item) {
        items_.push_back(item);
      }
    }
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IShellItemArray)) {
      *ppvObject = static_cast<IShellItemArray *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ARRAY_ADDREFS, 1);
    }
    return static_cast<ULONG>(InterlockedIncrement(&ref_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ARRAY_RELEASES, 1);
    }
    LONG ref = InterlockedDecrement(&ref_);
    if (ref == 0) {
      delete this;
      return 0;
    }
    return static_cast<ULONG>(ref);
  }

  HRESULT STDMETHODCALLTYPE BindToHandler(IBindCtx *, REFGUID, REFIID,
                                          void **ppv) override {
    if (ppv) {
      *ppv = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetPropertyStore(GETPROPERTYSTOREFLAGS, REFIID,
                                             void **ppv) override {
    if (ppv) {
      *ppv = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetPropertyDescriptionList(REFPROPERTYKEY, REFIID,
                                                       void **ppv) override {
    if (ppv) {
      *ppv = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetAttributes(SIATTRIBFLAGS, SFGAOF,
                                          SFGAOF *attribs) override {
    if (attribs) {
      *attribs = 0;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetCount(DWORD *pdwNumItems) override {
    if (!pdwNumItems) {
      return E_POINTER;
    }
    *pdwNumItems = static_cast<DWORD>(items_.size());
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetItemAt(DWORD dwIndex,
                                      IShellItem **ppsi) override {
    if (!ppsi) {
      return E_POINTER;
    }
    *ppsi = nullptr;
    if (dwIndex >= items_.size()) {
      return E_INVALIDARG;
    }
    IShellItem *item = items_[dwIndex];
    item->AddRef();
    *ppsi = item;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE EnumItems(IEnumShellItems **ppenum) override {
    if (ppenum) {
      *ppenum = nullptr;
    }
    return E_NOTIMPL;
  }

 private:
  ~CairnFakeShellItemArray() {
    for (CairnFakeShellItem *item : items_) {
      if (item) {
        item->Release();
      }
    }
    if (stats_) {
      stat_add(stats_, CAIRN_SYS_STAT_FAKE_ARRAY_LIVE, -1);
    }
  }

  volatile LONG ref_;
  std::vector<CairnFakeShellItem *> items_;
  CairnSysStats *stats_;
};

static void parse_nul_strings(const std::string &payload,
                              std::vector<std::string> *out) {
  out->clear();
  size_t start = 0;
  while (start < payload.size()) {
    size_t end = payload.find('\0', start);
    if (end == std::string::npos) {
      end = payload.size();
    }
    if (end > start) {
      out->push_back(payload.substr(start, end - start));
    }
    start = end + 1;
  }
}

static IShellItemArray *build_fake_shell_array(const std::string &payload,
                                               CairnSysStats *stats) {
  std::vector<std::string> paths;
  parse_nul_strings(payload, &paths);
  std::vector<std::wstring> wide_paths;
  wide_paths.reserve(paths.size());
  for (const std::string &path : paths) {
    std::wstring w;
    if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(path.data()),
                      static_cast<int32_t>(path.size()), &w)) {
      continue;
    }
    wide_paths.push_back(std::move(w));
  }
  return new (std::nothrow) CairnFakeShellItemArray(std::move(wide_paths),
                                                    stats);
}

static IShellItem *build_fake_shell_item(const std::string &payload,
                                         CairnSysStats *stats) {
  std::vector<std::string> paths;
  parse_nul_strings(payload, &paths);
  if (paths.empty()) {
    return nullptr;
  }
  std::wstring w;
  if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(paths[0].data()),
                    static_cast<int32_t>(paths[0].size()), &w)) {
    return nullptr;
  }
  return new (std::nothrow) CairnFakeShellItem(std::move(w), stats);
}

static bool extract_item_path_and_release(IShellItem *item,
                                          CairnSysStats *stats,
                                          std::vector<std::string> *paths,
                                          CairnSysResult *res) {
  if (!item) {
    set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS,
              static_cast<int32_t>(E_UNEXPECTED), "no shell item result");
    return false;
  }
  LPWSTR name = nullptr;
  HRESULT hr = item->GetDisplayName(SIGDN_FILESYSPATH, &name);
  if (FAILED(hr) || !name) {
    release_shell_item(item, stats);
    set_error(res, CAIRN_SYS_STAGE_DIALOG_PATH, FAILED(hr) ? hr : E_FAIL,
              "IShellItem::GetDisplayName");
    return false;
  }
  stat_add(stats, CAIRN_SYS_STAT_COM_PATH_ALLOCS, 1);
  std::string utf8;
  size_t len = wcslen(name);
  bool converted = wide_to_utf8(name, len, &utf8);
  CoTaskMemFree(name);
  stat_add(stats, CAIRN_SYS_STAT_COM_PATH_FREES, 1);
  release_shell_item(item, stats);
  if (!converted) {
    set_error(res, CAIRN_SYS_STAGE_DIALOG_PATH,
              static_cast<int32_t>(E_FAIL), "path UTF-16 to UTF-8 conversion");
    return false;
  }
  if (utf8.empty()) {
    set_error(res, CAIRN_SYS_STAGE_DIALOG_PATH,
              static_cast<int32_t>(E_FAIL), "empty dialog path");
    return false;
  }
  paths->push_back(std::move(utf8));
  return true;
}

static bool extract_array_paths_and_release(IShellItemArray *array,
                                            CairnSysStats *stats,
                                            std::vector<std::string> *paths,
                                            CairnSysResult *res) {
  if (!array) {
    set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS,
              static_cast<int32_t>(E_UNEXPECTED), "no shell item array result");
    return false;
  }
  DWORD count = 0;
  HRESULT hr = array->GetCount(&count);
  if (FAILED(hr)) {
    release_shell_array(array, stats);
    set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS, hr,
              "IShellItemArray::GetCount");
    return false;
  }
  for (DWORD i = 0; i < count; ++i) {
    IShellItem *item = nullptr;
    hr = array->GetItemAt(i, &item);
    if (FAILED(hr) || !item) {
      release_shell_item(item, stats);
      release_shell_array(array, stats);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS, FAILED(hr) ? hr : E_FAIL,
                "IShellItemArray::GetItemAt");
      return false;
    }
    if (!extract_item_path_and_release(item, stats, paths, res)) {
      release_shell_array(array, stats);
      return false;
    }
  }
  release_shell_array(array, stats);
  return true;
}

static bool parse_filter_specs(const std::string &filters,
                               std::vector<std::wstring> *descriptions,
                               std::vector<std::wstring> *patterns) {
  descriptions->clear();
  patterns->clear();
  if (filters.empty()) {
    return true;
  }
  std::vector<std::string> entries;
  parse_nul_strings(filters, &entries);
  for (const std::string &entry : entries) {
    size_t bar = entry.find('|');
    std::string desc;
    std::string pattern;
    if (bar == std::string::npos) {
      desc = "Files";
      pattern = entry;
    } else {
      desc = entry.substr(0, bar);
      pattern = entry.substr(bar + 1);
    }
    if (desc.empty()) {
      desc = "Files";
    }
    if (pattern.empty()) {
      return false;
    }
    std::wstring wdesc;
    std::wstring wpattern;
    if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(desc.data()),
                      static_cast<int32_t>(desc.size()), &wdesc) ||
        !utf8_to_wide(reinterpret_cast<const uint8_t *>(pattern.data()),
                      static_cast<int32_t>(pattern.size()), &wpattern)) {
      return false;
    }
    descriptions->push_back(std::move(wdesc));
    patterns->push_back(std::move(wpattern));
  }
  return true;
}

struct CairnComDialog {
  IFileDialog *dlg;
  IFileOpenDialog *open;
  IFileSaveDialog *save;
  CairnSysStats *stats;

  CairnComDialog()
      : dlg(nullptr), open(nullptr), save(nullptr), stats(nullptr) {}

  ~CairnComDialog() { release(); }

  void release() {
    if (open) {
      open->Release();
      open = nullptr;
      dlg = nullptr;
      if (stats) {
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_RELEASES, 1);
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_LIVE, -1);
      }
    } else if (save) {
      save->Release();
      save = nullptr;
      dlg = nullptr;
      if (stats) {
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_RELEASES, 1);
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_LIVE, -1);
      }
    } else {
      dlg = nullptr;
    }
  }
};

static bool create_com_dialog(CairnSysProvider *p, bool save_kind,
                              CairnComDialog *out, CairnSysResult *res) {
  HRESULT hr;
  out->stats = &p->stats;
  if (save_kind) {
    IFileSaveDialog *save = nullptr;
    hr = CoCreateInstance(CLSID_FileSaveDialog, nullptr, CLSCTX_INPROC_SERVER,
                          __uuidof(IFileSaveDialog),
                          reinterpret_cast<void **>(&save));
    if (FAILED(hr) || !save) {
      if (save) {
        save->Release();
      }
      stat_add(&p->stats, CAIRN_SYS_STAT_DIALOG_CREATE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CREATE, FAILED(hr) ? hr : E_FAIL,
                "CoCreateInstance(CLSID_FileSaveDialog)");
      return false;
    }
    out->save = save;
    out->dlg = save;
  } else {
    IFileOpenDialog *open = nullptr;
    hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                          __uuidof(IFileOpenDialog),
                          reinterpret_cast<void **>(&open));
    if (FAILED(hr) || !open) {
      if (open) {
        open->Release();
      }
      stat_add(&p->stats, CAIRN_SYS_STAT_DIALOG_CREATE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CREATE, FAILED(hr) ? hr : E_FAIL,
                "CoCreateInstance(CLSID_FileOpenDialog)");
      return false;
    }
    out->open = open;
    out->dlg = open;
  }
  stat_add(&p->stats, CAIRN_SYS_STAT_DIALOG_CREATES, 1);
  stat_add(&p->stats, CAIRN_SYS_STAT_DIALOG_LIVE, 1);
  return true;
}

static bool configure_dialog(IFileDialog *dlg, bool save_kind,
                             const std::string &title,
                             const std::string &filters, bool multiple,
                             const std::string &suggested,
                             CairnSysStats *stats, CairnSysResult *res) {
  HRESULT hr = S_OK;
  if (!title.empty()) {
    std::wstring wtitle;
    if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(title.data()),
                      static_cast<int32_t>(title.size()), &wtitle)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE,
                static_cast<int32_t>(E_INVALIDARG), "dialog title decode");
      return false;
    }
    hr = dlg->SetTitle(wtitle.c_str());
    if (FAILED(hr)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
                "IFileDialog::SetTitle");
      return false;
    }
  }

  if (!filters.empty()) {
    std::vector<std::wstring> descs;
    std::vector<std::wstring> patterns;
    if (!parse_filter_specs(filters, &descs, &patterns)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE,
                static_cast<int32_t>(E_INVALIDARG), "invalid filter spec");
      return false;
    }
    if (!descs.empty()) {
      std::vector<COMDLG_FILTERSPEC> specs(descs.size());
      for (size_t i = 0; i < descs.size(); ++i) {
        specs[i].pszName = descs[i].c_str();
        specs[i].pszSpec = patterns[i].c_str();
      }
      hr = dlg->SetFileTypes(static_cast<UINT>(specs.size()), specs.data());
      if (FAILED(hr)) {
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
        set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
                  "IFileDialog::SetFileTypes");
        return false;
      }
      hr = dlg->SetFileTypeIndex(1);
      if (FAILED(hr)) {
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
        set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
                  "IFileDialog::SetFileTypeIndex");
        return false;
      }
    }
  }

  FILEOPENDIALOGOPTIONS options = 0;
  hr = dlg->GetOptions(&options);
  if (FAILED(hr)) {
    stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
              "IFileDialog::GetOptions");
    return false;
  }
  options |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
  if (save_kind) {
    options &= ~static_cast<FILEOPENDIALOGOPTIONS>(FOS_ALLOWMULTISELECT);
    options |= FOS_OVERWRITEPROMPT;
  } else {
    options |= FOS_FILEMUSTEXIST;
    if (multiple) {
      options |= FOS_ALLOWMULTISELECT;
    } else {
      options &= ~static_cast<FILEOPENDIALOGOPTIONS>(FOS_ALLOWMULTISELECT);
    }
  }
  hr = dlg->SetOptions(options);
  if (FAILED(hr)) {
    stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
    set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
              "IFileDialog::SetOptions");
    return false;
  }

  if (!suggested.empty()) {
    std::wstring wsuggested;
    if (!utf8_to_wide(reinterpret_cast<const uint8_t *>(suggested.data()),
                      static_cast<int32_t>(suggested.size()), &wsuggested)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE,
                static_cast<int32_t>(E_INVALIDARG),
                "suggested file name decode");
      return false;
    }
    hr = dlg->SetFileName(wsuggested.c_str());
    if (FAILED(hr)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURE_FAILURES, 1);
      set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
                "IFileDialog::SetFileName");
      return false;
    }
  }

  stat_add(stats, CAIRN_SYS_STAT_DIALOG_CONFIGURES, 1);
  return true;
}

static void run_dialog_impl(CairnSysProvider *p, bool save_kind,
                            const std::string &title,
                            const std::string &filters, bool multiple,
                            const std::string &suggested,
                            CairnSysResult *res) {
  CairnSysStats *stats = &p->stats;
  HRESULT co_hr =
      CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  bool uninit = SUCCEEDED(co_hr);
  if (FAILED(co_hr)) {
    set_error(res, CAIRN_SYS_STAGE_COM_INIT, co_hr, "CoInitializeEx");
    stat_add(stats, CAIRN_SYS_STAT_DIALOG_ERRORS, 1);
    return;
  }
  {
    CairnComDialog dialog;
    if (create_com_dialog(p, save_kind, &dialog, res) &&
        configure_dialog(dialog.dlg, save_kind, title, filters, multiple,
                         suggested, stats, res)) {
      stat_add(stats, CAIRN_SYS_STAT_DIALOG_SHOWS, 1);
      HRESULT show_hr;
      if (p->dialog_inject) {
        show_hr = static_cast<HRESULT>(p->dialog_inject_show_hr);
      } else {
        show_hr = dialog.dlg->Show(p->owner_hwnd);
      }
      if (show_hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
        stat_add(stats, CAIRN_SYS_STAT_DIALOG_CANCELS, 1);
        res->ok = 1;
        res->cancelled = 1;
        res->paths.clear();
      } else if (FAILED(show_hr)) {
        set_error(res, CAIRN_SYS_STAGE_DIALOG_SHOW, show_hr,
                  "IFileDialog::Show failed");
      } else {
        std::vector<std::string> paths;
        bool extracted = false;
        if (save_kind) {
          IShellItem *item = nullptr;
          HRESULT result_hr = S_OK;
          if (p->dialog_inject) {
            item = build_fake_shell_item(p->dialog_inject_paths, stats);
            if (!item) {
              result_hr = E_UNEXPECTED;
            }
          } else {
            result_hr = dialog.dlg->GetResult(&item);
            if (FAILED(result_hr)) {
              release_shell_item(item, stats);
              item = nullptr;
            }
          }
          if (FAILED(result_hr)) {
            set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS, result_hr,
                      "IFileDialog::GetResult");
          } else {
            extracted =
                extract_item_path_and_release(item, stats, &paths, res);
          }
        } else {
          IShellItemArray *array = nullptr;
          HRESULT result_hr = S_OK;
          if (p->dialog_inject) {
            array = build_fake_shell_array(p->dialog_inject_paths, stats);
            if (!array) {
              result_hr = E_OUTOFMEMORY;
            }
          } else {
            result_hr = dialog.open->GetResults(&array);
            if (FAILED(result_hr)) {
              release_shell_array(array, stats);
              array = nullptr;
            }
          }
          if (FAILED(result_hr)) {
            set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS, result_hr,
                      "IFileOpenDialog::GetResults");
          } else {
            extracted =
                extract_array_paths_and_release(array, stats, &paths, res);
          }
        }
        if (extracted) {
          if (!multiple && !save_kind && paths.size() > 1) {
            paths.resize(1);
          }
          if (paths.empty()) {
            set_error(res, CAIRN_SYS_STAGE_DIALOG_RESULTS,
                      static_cast<int32_t>(E_UNEXPECTED),
                      "dialog returned no paths");
          } else {
            stat_add(stats, CAIRN_SYS_STAT_DIALOG_SUCCESSES, 1);
            stat_add(stats, CAIRN_SYS_STAT_DIALOG_PATHS,
                     static_cast<int64_t>(paths.size()));
            res->ok = 1;
            res->cancelled = 0;
            res->paths = std::move(paths);
          }
        }
      }
    }
  }
  if (!res->ok) {
    stat_add(stats, CAIRN_SYS_STAT_DIALOG_ERRORS, 1);
  }
  if (uninit) {
    CoUninitialize();
  }
}

// ---------------------------------------------------------------------------
// Opt-in isolated real clipboard test helper (snapshot/restore)
// ---------------------------------------------------------------------------

static bool real_clipboard_env_opted_in() {
  wchar_t buf[16];
  SetLastError(0);
  DWORD n = GetEnvironmentVariableW(L"CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD", buf,
                                    static_cast<DWORD>(sizeof(buf) / sizeof(buf[0])));
  return n == 1 && buf[0] == L'1';
}

struct CairnClipSnapshotItem {
  UINT format;
  std::vector<uint8_t> bytes;
};

static bool snapshot_clipboard(std::vector<CairnClipSnapshotItem> *items,
                               std::string *err) {
  items->clear();
  if (!real_clip_open(nullptr)) {
    *err = "OpenClipboard failed while snapshotting";
    return false;
  }
  UINT format = 0;
  bool ok = true;
  while ((format = EnumClipboardFormats(format)) != 0) {
    if (format == CF_BITMAP || format == CF_METAFILEPICT ||
        format == CF_PALETTE || format == CF_ENHMETAFILE ||
        format == CF_OWNERDISPLAY ||
        (format >= CF_DSPBITMAP && format <= CF_DSPENHMETAFILE) ||
        (format >= CF_PRIVATEFIRST && format <= CF_PRIVATELAST) ||
        (format >= CF_GDIOBJFIRST && format <= CF_GDIOBJLAST)) {
      *err = "clipboard contains a non-HGLOBAL/unsupported format; refusing to modify";
      ok = false;
      break;
    }
    HANDLE h = GetClipboardData(format);
    if (!h) {
      *err = "GetClipboardData failed during snapshot";
      ok = false;
      break;
    }
    SIZE_T size = GlobalSize(h);
    if (size == 0) {
      *err = "GlobalSize failed or returned 0 during snapshot";
      ok = false;
      break;
    }
    LPVOID mem = GlobalLock(h);
    if (!mem) {
      *err = "GlobalLock failed during snapshot";
      ok = false;
      break;
    }
    CairnClipSnapshotItem item;
    item.format = format;
    item.bytes.resize(static_cast<size_t>(size));
    memcpy(item.bytes.data(), mem, static_cast<size_t>(size));
    GlobalUnlock(h);
    items->push_back(std::move(item));
  }
  DWORD close_err = 0;
  if (!CloseClipboard()) {
    close_err = GetLastError();
    if (ok) {
      *err = "CloseClipboard failed after snapshot";
    }
    ok = false;
  }
  (void)close_err;
  if (!ok) {
    items->clear();
  }
  return ok;
}

static bool restore_clipboard(const std::vector<CairnClipSnapshotItem> &items,
                              CairnSysStats *stats, int32_t *restored_out,
                              std::string *err) {
  if (restored_out) {
    *restored_out = 0;
  }
  if (!real_clip_open(nullptr)) {
    *err = "OpenClipboard failed while restoring";
    return false;
  }
  if (!EmptyClipboard()) {
    DWORD e = GetLastError();
    CloseClipboard();
    *err = "EmptyClipboard failed while restoring (error " +
           std::to_string(static_cast<unsigned long>(e)) + ")";
    return false;
  }
  bool ok = true;
  int32_t restored = 0;
  for (const CairnClipSnapshotItem &item : items) {
    SIZE_T size = item.bytes.empty() ? 1 : item.bytes.size();
    HGLOBAL h = alloc_global_tracked(stats, size);
    if (!h) {
      if (ok) {
        *err = "GlobalAlloc failed while restoring clipboard";
      }
      ok = false;
      continue;
    }
    LPVOID mem = GlobalLock(h);
    if (!mem) {
      DWORD e = GetLastError();
      free_global_owned(stats, h);
      if (ok) {
        *err = "GlobalLock failed while restoring (error " +
               std::to_string(static_cast<unsigned long>(e)) + ")";
      }
      ok = false;
      continue;
    }
    if (!item.bytes.empty()) {
      memcpy(mem, item.bytes.data(), item.bytes.size());
    }
    GlobalUnlock(h);
    if (!SetClipboardData(item.format, h)) {
      DWORD e = GetLastError();
      free_global_owned(stats, h);
      if (ok) {
        *err = "SetClipboardData failed while restoring format " +
               std::to_string(static_cast<unsigned long>(item.format)) +
               " (error " + std::to_string(static_cast<unsigned long>(e)) +
               ")";
      }
      ok = false;
      continue;
    }
    // Ownership transferred to the system clipboard; never free h.
    transfer_global_owned(stats);
    restored += 1;
  }
  if (restored_out) {
    *restored_out = restored;
  }
  if (!CloseClipboard()) {
    DWORD e = GetLastError();
    if (ok) {
      *err = "CloseClipboard failed after restore (error " +
             std::to_string(static_cast<unsigned long>(e)) + ")";
    }
    ok = false;
  }
  return ok;
}

static void real_clipboard_roundtrip_impl(CairnSysProvider *p,
                                          const uint8_t *text, int32_t len,
                                          CairnSysResult *res) {
  CairnSysStats *stats = &p->stats;
  if (!real_clipboard_env_opted_in()) {
    stat_add(stats, CAIRN_SYS_STAT_REAL_CLIP_SKIPPED, 1);
    set_error(res, CAIRN_SYS_STAGE_REAL_CLIP_OPTIN,
              static_cast<int32_t>(E_ACCESSDENIED),
              "set CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD=1 to opt in");
    return;
  }
  if (len < 0 || (len > 0 && text == nullptr)) {
    set_error(res, CAIRN_SYS_STAGE_INVALID_ARGUMENT,
              static_cast<int32_t>(E_INVALIDARG), "invalid text buffer");
    return;
  }
  std::vector<CairnClipSnapshotItem> snapshot;
  std::string err;
  if (!snapshot_clipboard(&snapshot, &err)) {
    set_error(res, CAIRN_SYS_STAGE_REAL_CLIP_SNAPSHOT,
              static_cast<int32_t>(E_FAIL), err);
    return;
  }
  stat_add(stats, CAIRN_SYS_STAT_REAL_CLIP_SNAPSHOT_FORMATS,
           static_cast<int64_t>(snapshot.size()));

  bool ok = true;
  int32_t fail_stage = CAIRN_SYS_STAGE_NONE;
  int32_t fail_hr = 0;
  std::string fail_detail;
  int32_t roundtrips = 0;
  const std::string expected(reinterpret_cast<const char *>(text),
                             static_cast<size_t>(len));

  auto run_set = [&](const uint8_t *data, int32_t data_len) -> bool {
    CairnSysResult *op = result_new(stats);
    if (!op) {
      if (ok) {
        fail_stage = CAIRN_SYS_STAGE_RESULT_ALLOC;
        fail_hr = static_cast<int32_t>(E_OUTOFMEMORY);
        fail_detail = "result allocation failed";
      }
      ok = false;
      return false;
    }
    clip_set_impl(p, &g_real_clip_ops, p, data, data_len, op);
    bool result_ok = op->ok != 0;
    if (!result_ok && ok) {
      fail_stage = op->stage;
      fail_hr = op->hresult;
      fail_detail = op->text;
    }
    if (!result_ok) {
      ok = false;
    }
    result_free_internal(op);
    return result_ok;
  };
  auto run_get = [&](const std::string &expect, bool expect_empty) -> bool {
    CairnSysResult *op = result_new(stats);
    if (!op) {
      if (ok) {
        fail_stage = CAIRN_SYS_STAGE_RESULT_ALLOC;
        fail_hr = static_cast<int32_t>(E_OUTOFMEMORY);
        fail_detail = "result allocation failed";
      }
      ok = false;
      return false;
    }
    clip_get_impl(p, &g_real_clip_ops, p, op);
    bool result_ok = op->ok != 0;
    if (result_ok) {
      if (expect_empty) {
        if (!op->text.empty()) {
          result_ok = false;
          if (ok) {
            fail_stage = CAIRN_SYS_STAGE_CLIPBOARD_GET;
            fail_hr = static_cast<int32_t>(E_FAIL);
            fail_detail = "clipboard_get after empty set was not empty";
          }
        }
      } else if (op->text != expect) {
        result_ok = false;
        if (ok) {
          fail_stage = CAIRN_SYS_STAGE_CLIPBOARD_GET;
          fail_hr = static_cast<int32_t>(E_FAIL);
          fail_detail = "clipboard roundtrip text mismatch";
        }
      }
    } else if (ok) {
      fail_stage = op->stage;
      fail_hr = op->hresult;
      fail_detail = op->text;
    }
    if (!result_ok) {
      ok = false;
    }
    result_free_internal(op);
    return result_ok;
  };

  if (run_set(text, len) && run_get(expected, false)) {
    roundtrips += 1;
  }
  if (run_set(nullptr, 0) && run_get(expected, true)) {
    roundtrips += 1;
  }
  stat_add(stats, CAIRN_SYS_STAT_REAL_CLIP_ROUNDTRIPS, roundtrips);

  int32_t restored = 0;
  std::string restore_err;
  bool restore_ok = restore_clipboard(snapshot, stats, &restored, &restore_err);
  stat_add(stats, CAIRN_SYS_STAT_REAL_CLIP_RESTORE_FORMATS, restored);
  if (!restore_ok) {
    set_error(res, CAIRN_SYS_STAGE_REAL_CLIP_RESTORE,
              static_cast<int32_t>(E_FAIL), restore_err);
    return;
  }
  if (!ok) {
    set_error(res, fail_stage, fail_hr, fail_detail);
    return;
  }
  if (roundtrips != 2) {
    set_error(res, CAIRN_SYS_STAGE_CLIPBOARD_GET,
              static_cast<int32_t>(E_FAIL), "roundtrip count mismatch");
    return;
  }
  res->ok = 1;
  res->text = "prior_formats=" + std::to_string(snapshot.size()) +
              " restored=" + std::to_string(restored) +
              " roundtrips=" + std::to_string(roundtrips);
}

// ---------------------------------------------------------------------------
// Exported FFI
// ---------------------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_sys_provider_create(void) {
  CairnSysProvider *p = new (std::nothrow) CairnSysProvider();
  if (!p) {
    return 0;
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(p));
}

extern "C" MOONBIT_FFI_EXPORT void cairn_sys_provider_destroy(uint64_t handle) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return;
  }
  release_fake_clipboard_handle(p);
  p->magic = 0;
  delete p;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_provider_set_owner(uint64_t handle, uint64_t hwnd_u64) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return 0;
  }
  HWND hwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(hwnd_u64));
  if (hwnd != nullptr && !IsWindow(hwnd)) {
    return 0;
  }
  p->owner_hwnd = hwnd;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int64_t cairn_sys_provider_stat(
    uint64_t handle, int32_t index) {
  if (index < 0 || index >= CAIRN_SYS_STAT_COUNT) {
    return 0;
  }
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return 0;
  }
  return p->stats.v[index];
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_sys_clipboard_set(
    uint64_t handle, moonbit_bytes_t text, int32_t len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  const CairnClipOps *ops =
      p->fake_clip_enabled ? &g_fake_clip_ops : &g_real_clip_ops;
  clip_set_impl(p, ops, p, text, len, res);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t
cairn_sys_clipboard_get(uint64_t handle) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  const CairnClipOps *ops =
      p->fake_clip_enabled ? &g_fake_clip_ops : &g_real_clip_ops;
  clip_get_impl(p, ops, p, res);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

static std::string bytes_string(const uint8_t *data, int32_t len) {
  if (len <= 0 || !data) {
    return std::string();
  }
  return std::string(reinterpret_cast<const char *>(data),
                     static_cast<size_t>(len));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_sys_open_files(
    uint64_t handle, moonbit_bytes_t title, int32_t title_len,
    moonbit_bytes_t filters, int32_t filters_len, int32_t multiple) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  if (title_len < 0 || filters_len < 0) {
    set_error(res, CAIRN_SYS_STAGE_INVALID_ARGUMENT,
              static_cast<int32_t>(E_INVALIDARG), "negative string length");
  } else {
    run_dialog_impl(p, false, bytes_string(title, title_len),
                    bytes_string(filters, filters_len), multiple != 0,
                    std::string(), res);
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_sys_save_file(
    uint64_t handle, moonbit_bytes_t suggested, int32_t suggested_len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  if (suggested_len < 0) {
    set_error(res, CAIRN_SYS_STAGE_INVALID_ARGUMENT,
              static_cast<int32_t>(E_INVALIDARG), "negative string length");
  } else {
    run_dialog_impl(p, true, "Save File", std::string(), false,
                    bytes_string(suggested, suggested_len), res);
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t
cairn_sys_handle_drop(uint64_t handle, uint64_t hdrop) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  handle_drop_impl(p, hdrop, res);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_sys_result_ok(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return r ? r->ok : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_result_cancelled(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return r ? r->cancelled : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_sys_result_stage(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return r ? r->stage : CAIRN_SYS_STAGE_INVALID_HANDLE;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_result_hresult(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return r ? r->hresult : static_cast<int32_t>(E_HANDLE);
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t
cairn_sys_result_text(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return bytes_from_string(r ? r->text : std::string());
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_result_path_count(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  return r ? static_cast<int32_t>(r->paths.size()) : 0;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t
cairn_sys_result_path(uint64_t handle, int32_t index) {
  CairnSysResult *r = as_result(handle);
  if (!r || index < 0 || static_cast<size_t>(index) >= r->paths.size()) {
    return bytes_from_string(std::string());
  }
  return bytes_from_string(r->paths[static_cast<size_t>(index)]);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_sys_result_release(uint64_t handle) {
  CairnSysResult *r = as_result(handle);
  if (!r) {
    return;
  }
  result_free_internal(r);
}

// ---------------------------------------------------------------------------
// Native test hooks (exported C symbols, used only by native_wbtest.mbt)
// ---------------------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_test_provider_set_clipboard_fake(uint64_t handle, int32_t enable) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return 0;
  }
  if (!enable) {
    release_fake_clipboard_handle(p);
  }
  p->fake_clip_enabled = enable ? 1 : 0;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_test_provider_clipboard_config(uint64_t handle, int32_t fail_open,
                                         int32_t fail_empty, int32_t fail_set,
                                         int32_t fail_close, int32_t fail_get,
                                         int32_t available_mode) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return 0;
  }
  p->fake_fail_open = fail_open ? 1 : 0;
  p->fake_fail_empty = fail_empty ? 1 : 0;
  p->fake_fail_set = fail_set ? 1 : 0;
  p->fake_fail_close = fail_close ? 1 : 0;
  p->fake_fail_get = fail_get ? 1 : 0;
  p->fake_available_override =
      available_mode < 0 ? -1 : (available_mode > 0 ? 1 : 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_test_provider_clipboard_release(uint64_t handle) {
  CairnSysProvider *p = as_provider(handle);
  if (!p || !p->fake_clip_handle) {
    return 0;
  }
  release_fake_clipboard_handle(p);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_sys_test_provider_dialog_inject(
    uint64_t handle, int32_t enable, int32_t show_hr, moonbit_bytes_t paths,
    int32_t paths_len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return 0;
  }
  if (paths_len < 0 || (paths_len > 0 && paths == nullptr)) {
    return 0;
  }
  p->dialog_inject = enable ? 1 : 0;
  p->dialog_inject_show_hr = show_hr;
  p->dialog_inject_paths = bytes_string(paths, paths_len);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t
cairn_sys_test_provider_configure_probe(uint64_t handle, int32_t save_kind,
                                        moonbit_bytes_t title,
                                        int32_t title_len,
                                        moonbit_bytes_t filters,
                                        int32_t filters_len,
                                        int32_t multiple,
                                        moonbit_bytes_t suggested,
                                        int32_t suggested_len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  if (title_len < 0 || filters_len < 0 || suggested_len < 0) {
    set_error(res, CAIRN_SYS_STAGE_INVALID_ARGUMENT,
              static_cast<int32_t>(E_INVALIDARG), "negative string length");
    return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
  }
  std::string title_s = bytes_string(title, title_len);
  std::string filters_s = bytes_string(filters, filters_len);
  std::string suggested_s = bytes_string(suggested, suggested_len);
  HRESULT co_hr =
      CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  bool uninit = SUCCEEDED(co_hr);
  if (FAILED(co_hr)) {
    set_error(res, CAIRN_SYS_STAGE_COM_INIT, co_hr, "CoInitializeEx");
    return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
  }
  {
    CairnComDialog dialog;
    bool ok = create_com_dialog(p, save_kind != 0, &dialog, res) &&
              configure_dialog(dialog.dlg, save_kind != 0, title_s, filters_s,
                               multiple != 0, suggested_s, &p->stats, res);
    if (ok) {
      FILEOPENDIALOGOPTIONS opts = 0;
      HRESULT hr = dialog.dlg->GetOptions(&opts);
      if (FAILED(hr)) {
        set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE, hr,
                  "probe GetOptions failed");
        ok = false;
      } else {
        bool expect_multiple = (save_kind == 0) && (multiple != 0);
        if ((opts & FOS_FORCEFILESYSTEM) == 0 ||
            (opts & FOS_PATHMUSTEXIST) == 0 ||
            (((opts & FOS_ALLOWMULTISELECT) != 0) != expect_multiple) ||
            (save_kind != 0 && (opts & FOS_OVERWRITEPROMPT) == 0) ||
            (save_kind == 0 && (opts & FOS_FILEMUSTEXIST) == 0)) {
          set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE,
                    static_cast<int32_t>(E_FAIL),
                    "probe options bit mismatch");
          ok = false;
        }
      }
      if (ok && save_kind == 0 && !filters_s.empty()) {
        UINT index = 0;
        hr = dialog.dlg->GetFileTypeIndex(&index);
        if (FAILED(hr) || index == 0) {
          char detail[128];
          snprintf(detail, sizeof(detail),
                   "probe GetFileTypeIndex failed hr=0x%08lx index=%u",
                   static_cast<unsigned long>(hr), static_cast<unsigned>(index));
          set_error(res, CAIRN_SYS_STAGE_DIALOG_CONFIGURE,
                    FAILED(hr) ? hr : static_cast<int32_t>(E_FAIL), detail);
          ok = false;
        }
      }
      if (ok) {
        res->ok = 1;
        res->text = "configured";
      }
    }
  }
  if (uninit) {
    CoUninitialize();
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t
cairn_sys_test_make_hdrop(uint64_t handle, moonbit_bytes_t paths,
                          int32_t paths_len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p || paths_len < 0 || (paths_len > 0 && paths == nullptr)) {
    return 0;
  }
  std::vector<std::string> parsed;
  if (!parse_nul_separated_utf8(paths, paths_len, &parsed)) {
    return 0;
  }
  HGLOBAL h = build_hdrop(parsed);
  if (!h) {
    return 0;
  }
  stat_add(&p->stats, CAIRN_SYS_STAT_DROP_CREATED, 1);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(h));
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_sys_test_real_clipboard_enabled(void) {
  return real_clipboard_env_opted_in() ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t
cairn_sys_test_real_clipboard_roundtrip(uint64_t handle,
                                        moonbit_bytes_t text, int32_t len) {
  CairnSysProvider *p = as_provider(handle);
  if (!p) {
    return static_cast<uint64_t>(
        reinterpret_cast<uintptr_t>(result_error_result(nullptr)));
  }
  CairnSysResult *res = result_new(&p->stats);
  if (!res) {
    return 0;
  }
  real_clipboard_roundtrip_impl(p, text, len, res);
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(res));
}
