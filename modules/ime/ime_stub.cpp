// D01 Windows IME native host stub.
//
// Owns one hidden/visible Win32 window that can run either a TSF-backed path
// (ITfThreadMgr + ITfDocumentMgr + context/sink, loaded dynamically from
// msctf.dll) or the IMM32 fallback path (HIMC + WM_IME_* + ImmSet*Window),
// records the actual path and queues fixed-size events for MoonBit.
//
// FFI rules: all handles are opaque UInt64 pointers validated by magic; strings
// cross the boundary as UTF-8 Bytes+len borrowed for the call (or allocated via
// moonbit_make_bytes on return); no MoonBit GC pointer is stored in native
// memory or passed across threads. Create/release and get/release context are
// paired and counted.

#include <moonbit.h>
#include <math.h>
#include <new>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <imm.h>
#include <msctf.h>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "imm32.lib")
#pragma comment(lib, "ole32.lib")

enum {
  CAIRN_IME_STAGE_NONE = 0,
  CAIRN_IME_STAGE_ALLOCATE = 1,
  CAIRN_IME_STAGE_REGISTER_CLASS = 2,
  CAIRN_IME_STAGE_DECODE_TITLE = 3,
  CAIRN_IME_STAGE_CREATE_WINDOW = 4,
  CAIRN_IME_STAGE_DPI_AWARENESS = 5,
  CAIRN_IME_STAGE_TSF_CREATE = 6,
  CAIRN_IME_STAGE_TSF_ACTIVATE = 7,
  CAIRN_IME_STAGE_TSF_DOCMGR = 8,
  CAIRN_IME_STAGE_TSF_CONTEXT = 9,
  CAIRN_IME_STAGE_TSF_ADVISE = 10,
  CAIRN_IME_STAGE_IMM_CONTEXT = 11,
  CAIRN_IME_STAGE_CANDIDATE_APPLY = 12,
  CAIRN_IME_STAGE_COMPOSITION_APPLY = 13,
  CAIRN_IME_STAGE_INVALID_HANDLE = 14,
  CAIRN_IME_STAGE_PUMP = 15,
  CAIRN_IME_STAGE_DESTROY = 16,
  CAIRN_IME_STAGE_CONVERT = 17,
  CAIRN_IME_STAGE_INVALID_ARGUMENT = 18,
  CAIRN_IME_STAGE_MOVE_WINDOW = 19,
  CAIRN_IME_STAGE_TSF_TEXTSTORE = 20,
  CAIRN_IME_STAGE_UNKNOWN = 99,
};

enum {
  CAIRN_IME_PATH_NONE = 0,
  CAIRN_IME_PATH_TSF = 1,
  CAIRN_IME_PATH_IMM32 = 2,
};

enum {
  CAIRN_IME_FORCE_AUTO = 0,
  CAIRN_IME_FORCE_TSF = 1,
  CAIRN_IME_FORCE_IMM32 = 2,
};

enum {
  CAIRN_IME_SRC_TSF = 0,
  CAIRN_IME_SRC_IMM32 = 1,
  CAIRN_IME_SRC_CHAR = 2,
};

enum {
  CAIRN_IME_SPACE_CLIENT = 0,
  CAIRN_IME_SPACE_SCREEN = 1,
};

enum {
  CAIRN_IME_HIMC_NONE = 0,
  CAIRN_IME_HIMC_BORROWED = 1,
  CAIRN_IME_HIMC_PRIVATE = 2,
};

enum {
  CAIRN_IME_AUTO_NONE = 0,
  CAIRN_IME_AUTO_IMM32_ONLY = 1,
  CAIRN_IME_AUTO_TSF_NOT_COMPOSABLE = 2,
  CAIRN_IME_AUTO_TSF_UNAVAILABLE = 3,
  CAIRN_IME_AUTO_TSF_COMPOSABLE = 4,
};

/* E_NOTIMPL: forced TSF has no text store / TIP pipeline, so it cannot
 * complete a composition and must not be reported as a working path. */
#define CAIRN_IME_CODE_TSF_NO_TEXT_STORE (static_cast<int32_t>(0x80004001u))

enum {
  CAIRN_IME_EV_START = 0,
  CAIRN_IME_EV_UPDATE = 1,
  CAIRN_IME_EV_COMMIT = 2,
  CAIRN_IME_EV_CANCEL = 3,
  CAIRN_IME_EV_CHAR = 4,
  CAIRN_IME_EV_FOCUS = 5,
  CAIRN_IME_EV_BLUR = 6,
  CAIRN_IME_EV_DESTROY = 7,
  CAIRN_IME_EV_KEY = 8,
};

#define CAIRN_IME_MAGIC 0x494D4531u
#define CAIRN_IME_EVENT_CAP 256
#define CAIRN_IME_TEXT_CAP 1024
#define CAIRN_IME_WCHAR_CAP 1024

static const GUID CAIRN_IID_ITF_SOURCE = {
    0x4ea48a35u, 0x60aeu, 0x446fu,
    {0x8fu, 0xd6u, 0xe6u, 0xa8u, 0xd8u, 0x24u, 0x59u, 0xf7u}};
static const GUID CAIRN_IID_ITF_THREADMGR_EVENTSINK = {
    0xaa80e80eu, 0x2021u, 0x11d2u,
    {0x93u, 0xe0u, 0x00u, 0x60u, 0xb0u, 0x67u, 0xb8u, 0x6eu}};
static const GUID CAIRN_IID_IUNKNOWN = {
    0x00000000u, 0x0000u, 0x0000u,
    {0xc0u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u, 0x46u}};

/* Live native resource counters are shared by every host in the process and
 * may be inspected while another test thread creates/closes a host, so every
 * update is an interlocked operation. */
static volatile LONG g_live_hosts = 0;
static volatile LONG g_live_windows = 0;
static volatile LONG g_live_himc = 0;
static volatile LONG g_live_tsf_thread_mgrs = 0;
static volatile LONG g_live_tsf_doc_mgrs = 0;
static volatile LONG g_live_tsf_contexts = 0;
static volatile LONG g_live_tsf_sinks = 0;
static volatile LONG g_live_com_inits = 0;

static void cairn_ime_live_inc(volatile LONG *counter) {
  InterlockedIncrement(counter);
}

static void cairn_ime_live_dec(volatile LONG *counter) {
  if (InterlockedDecrement(counter) < 0) {
    InterlockedIncrement(counter);
  }
}

static volatile LONG g_class_registered = 0;
static SRWLOCK g_class_register_lock = SRWLOCK_INIT;

#if defined(_MSC_VER)
static __declspec(thread) int32_t g_last_stage = CAIRN_IME_STAGE_NONE;
static __declspec(thread) int32_t g_last_code = 0;
#else
static _Thread_local int32_t g_last_stage = CAIRN_IME_STAGE_NONE;
static _Thread_local int32_t g_last_code = 0;
#endif

static void cairn_ime_clear_error(void) {
  g_last_stage = CAIRN_IME_STAGE_NONE;
  g_last_code = 0;
}

static void cairn_ime_set_error(int32_t stage, int32_t code) {
  g_last_stage = stage;
  g_last_code = code;
}

struct CairnImeEvent {
  int32_t kind;
  int32_t source;
  int32_t space;
  int32_t cursor_utf16;
  int32_t anchor_utf16;
  int32_t code;
  int32_t has_candidate;
  double cand_x_dip;
  double cand_y_dip;
  double cand_w_dip;
  double cand_h_dip;
  int32_t text_len;
  uint8_t text[CAIRN_IME_TEXT_CAP];
};

struct CairnImeHost;
class CairnTsfSink;
struct CairnAttachedWindow {
  HWND hwnd;
  CairnImeHost *host;
  WNDPROC old_proc;
};
#define CAIRN_IME_ATTACHED_CAP 16
static CairnAttachedWindow g_attached_windows[CAIRN_IME_ATTACHED_CAP];
static SRWLOCK g_attached_lock = SRWLOCK_INIT;

struct CairnImeHost {
  uint32_t magic;
  HWND hwnd;
  HINSTANCE instance;
  int32_t dpi;
  int32_t width_px;
  int32_t height_px;
  int32_t visible;
  int32_t prefer_tsf;
  int32_t force_backend;
  int32_t actual_path;
  int32_t destroyed;
  int32_t owns_window;
  int32_t attached;
  WNDPROC attached_old_proc;
  int32_t focused;
  int32_t composing;
  int32_t preedit_utf16_len;
  wchar_t preedit[CAIRN_IME_WCHAR_CAP];
  int32_t pending_high_surrogate;
  int32_t test_payload_active;
  wchar_t test_comp[CAIRN_IME_WCHAR_CAP];
  int32_t test_comp_len;
  int32_t test_comp_cursor;
  wchar_t test_result[CAIRN_IME_WCHAR_CAP];
  int32_t test_result_len;
  wchar_t display_text[CAIRN_IME_WCHAR_CAP];
  int32_t display_text_len;
  wchar_t display_preedit[CAIRN_IME_WCHAR_CAP];
  int32_t display_preedit_len;
  int32_t has_candidate;
  int32_t candidate_space;
  int32_t candidate_converted;
  int32_t candidate_apply_space;
  int32_t candidate_apply_dpi;
  double candidate_dip_x;
  double candidate_dip_y;
  double candidate_dip_w;
  double candidate_dip_h;
  double candidate_client_x;
  double candidate_client_y;
  double candidate_client_w;
  double candidate_client_h;
  double candidate_screen_x;
  double candidate_screen_y;
  double candidate_screen_w;
  double candidate_screen_h;
  int32_t client_origin_valid;
  double client_origin_x;
  double client_origin_y;
  int32_t queue_head;
  int32_t queue_count;
  int32_t queue_dropped;
  int32_t wm_ime_start_count;
  int32_t wm_ime_composition_count;
  int32_t wm_ime_end_count;
  int32_t wm_ime_char_count;
  int32_t wm_char_count;
  int32_t wm_ime_setcontext_count;
  int32_t wm_ime_notify_count;
  int32_t wm_keydown_count;
  int32_t wm_focus_count;
  int32_t wm_blur_count;
  int32_t wm_destroy_count;
  int32_t imm_get_ok;
  int32_t imm_get_fail;
  int32_t imm_release_ok;
  int32_t imm_release_fail;
  int32_t imm_set_candidate_ok;
  int32_t imm_set_candidate_fail;
  int32_t imm_set_composition_ok;
  int32_t imm_set_composition_fail;
  int32_t last_imm_error;
  HIMC himc;
  int32_t tsf_create_hr;
  int32_t tsf_activate_hr;
  int32_t tsf_docmgr_hr;
  int32_t tsf_context_hr;
  int32_t tsf_advise_ok;
  int32_t tsf_context_created;
  int32_t tsf_released;
  int32_t tsf_attempted;
  int32_t tsf_sink_focus_events;
  int32_t tsf_context_pushed;
  int32_t com_init;
  HMODULE msctf_module;
  ITfThreadMgr *tf_thread_mgr;
  ITfDocumentMgr *tf_doc_mgr;
  ITfContext *tf_context;
  ITfSource *tf_source;
  DWORD tf_cookie;
  TfClientId tf_tid;
  CairnTsfSink *tf_sink;
  /* --- creation-thread diagnostics (recorded once, never guessed) --- */
  int32_t window_thread_id;
  int32_t calling_thread_id;
  int32_t same_thread;
  int32_t class_name_ok;
  int32_t is_window_ok;
  int32_t dpi_awareness_result;
  int32_t class_registered_ok;
  int32_t desktop_visible;
  int32_t winsta_visible;
  int32_t input_desktop_ok;
  int32_t session_id;
  int32_t remote_session;
  int32_t user_lcid;
  int32_t system_lcid;
  int32_t user_uilang;
  int32_t keyboard_layout_lo;
  int32_t layout_langid;
  int32_t layout_primary_lang;
  int32_t imm_is_ime_ret;
  int32_t imm_is_ime_error;
  int32_t default_ime_wnd;
  int32_t default_ime_wnd_is_window;
  int32_t default_ime_wnd_error;
  int32_t host_himc_before_tsf;
  int32_t host_himc_before_tsf_error;
  int32_t host_himc_before_tsf_release_ok;
  int32_t host_himc_after_tsf;
  int32_t host_himc_after_tsf_error;
  int32_t host_himc_after_tsf_release_ok;
  int32_t host_himc_after_tsf_probed;
  int32_t host_himc_changed_by_tsf;
  /* --- separate path reports: TSF activation / text store / events / IMM32 --- */
  int32_t tsf_activated;
  int32_t tsf_text_store_available;
  int32_t tsf_composition_events;
  int32_t tsf_candidate_positioning;
  int32_t imm32_fallback_used;
  int32_t auto_select_reason;
  int32_t imm32_composable;
  /* --- HIMC acquisition trail (borrow first, private once, restore on destroy) --- */
  int32_t himc_borrow_attempts;
  int32_t himc_borrow_ok;
  int32_t himc_borrow_last_error;
  int32_t himc_private_attempts;
  int32_t himc_private_ok;
  int32_t himc_private_last_error;
  int32_t himc_private_created_count;
  int32_t himc_private_create_error;
  int32_t himc_associate_calls;
  int32_t himc_associate_ok;
  int32_t himc_associate_prev_nonnull;
  int32_t himc_reget_ok;
  int32_t himc_reget_matched;
  int32_t himc_reentrant_blocked;
  int32_t himc_source;
  int32_t himc_private_allowed;
  int32_t himc_private_destroy_calls;
  int32_t himc_private_destroy_ok;
  int32_t himc_private_destroy_error;
  int32_t himc_restore_calls;
  int32_t himc_restore_ok;
  int32_t himc_restore_prev_nonnull;
  int32_t imm_get_last_error;
  int32_t imm_release_last_error;
  int32_t imm_set_candidate_last_error;
  int32_t imm_set_composition_last_error;
  HIMC himc_prev_association;
  HIMC himc_private;
  int32_t himc_owns_private;
  int32_t himc_private_associated;
  int32_t himc_create_in_progress;
  int32_t himc_borrow_injected;
  int32_t inject_borrow_unavailable;
  int32_t himc_acquire_calls;
  int32_t himc_last_acquire_ok;
  int32_t init_order_mask;
  /* --- same-thread minimal control window probe --- */
  int32_t ctrl_probe_ran;
  int32_t ctrl_created;
  int32_t ctrl_create_error;
  int32_t ctrl_is_window;
  int32_t ctrl_same_thread;
  int32_t ctrl_himc_nonnull;
  int32_t ctrl_himc_error;
  int32_t ctrl_release_ok;
  int32_t ctrl_private_attempted;
  int32_t ctrl_private_ok;
  int32_t ctrl_private_error;
  int32_t ctrl_destroyed;
  /* --- structures really passed to ImmSetCompositionWindow/ImmSetCandidateWindow --- */
  int32_t comp_form_called;
  int32_t comp_form_style;
  int32_t comp_form_x;
  int32_t comp_form_y;
  int32_t comp_form_ret;
  int32_t cand_form_called;
  int32_t cand_form_style;
  int32_t cand_form_x;
  int32_t cand_form_y;
  int32_t cand_form_index;
  int32_t cand_form_ret;
  int32_t has_staged;
  CairnImeEvent staged;
  CairnImeEvent events[CAIRN_IME_EVENT_CAP];
};

class CairnTsfSink : public ITfThreadMgrEventSink {
 public:
  LONG ref_count;
  CairnImeHost *host;

  explicit CairnTsfSink(CairnImeHost *h) : ref_count(1), host(h) {
    cairn_ime_live_inc(&g_live_tsf_sinks);
  }

  ~CairnTsfSink() { cairn_ime_live_dec(&g_live_tsf_sinks); }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    if (IsEqualGUID(riid, CAIRN_IID_ITF_THREADMGR_EVENTSINK) ||
        IsEqualGUID(riid, CAIRN_IID_IUNKNOWN)) {
      *ppv = static_cast<ITfThreadMgrEventSink *>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(InterlockedIncrement(&ref_count));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    LONG r = InterlockedDecrement(&ref_count);
    if (r == 0) {
      delete this;
    }
    return static_cast<ULONG>(r);
  }

  HRESULT STDMETHODCALLTYPE OnInitDocumentMgr(ITfDocumentMgr *) override {
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnUninitDocumentMgr(ITfDocumentMgr *) override {
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnSetFocus(
      ITfDocumentMgr *,
      ITfDocumentMgr *) override {
    if (host) {
      host->tsf_sink_focus_events += 1;
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnPushContext(ITfContext *) override {
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE OnPopContext(ITfContext *) override {
    return S_OK;
  }
};

static CairnImeHost *cairn_ime_get(uint64_t handle) {
  CairnImeHost *h;
  if (handle == 0) {
    return nullptr;
  }
  h = reinterpret_cast<CairnImeHost *>(static_cast<uintptr_t>(handle));
  if (h->magic != CAIRN_IME_MAGIC) {
    return nullptr;
  }
  return h;
}

static int32_t cairn_ime_double_ok(double v) {
  return (v - v == 0.0) && v > -1000000000.0 && v < 1000000000.0;
}

static double cairn_ime_dip_to_px_once(double dip, int32_t dpi) {
  double d = dpi > 0 ? static_cast<double>(dpi) : 96.0;
  return dip * d / 96.0;
}

static LONG cairn_ime_round_long(double v) {
  if (v >= 2000000000.0) {
    return 2000000000L;
  }
  if (v <= -2000000000.0) {
    return -2000000000L;
  }
  return static_cast<LONG>(v >= 0.0 ? v + 0.5 : v - 0.5);
}

static int32_t cairn_ime_utf8_to_wide(
    const uint8_t *src,
    int32_t len,
    wchar_t *dst,
    int32_t cap,
    int32_t *out_len) {
  int needed;
  int copied;
  if (!dst || cap <= 0 || !out_len) {
    return 0;
  }
  dst[0] = 0;
  *out_len = 0;
  if (len < 0 || (len > 0 && !src)) {
    return 0;
  }
  if (len == 0) {
    return 1;
  }
  needed = MultiByteToWideChar(
      CP_UTF8, 0, reinterpret_cast<LPCCH>(src), len, nullptr, 0);
  if (needed <= 0) {
    return 0;
  }
  if (needed > cap - 1) {
    needed = cap - 1;
  }
  copied = MultiByteToWideChar(
      CP_UTF8,
      0,
      reinterpret_cast<LPCCH>(src),
      len,
      dst,
      needed);
  if (copied < 0) {
    copied = 0;
  }
  dst[copied] = 0;
  *out_len = copied;
  return 1;
}

static int32_t cairn_ime_wide_to_utf8(
    const wchar_t *src,
    int32_t len,
    uint8_t *dst,
    int32_t cap,
    int32_t *out_len) {
  int needed;
  int copied;
  if (!dst || cap <= 0 || !out_len) {
    return 0;
  }
  dst[0] = 0;
  *out_len = 0;
  if (len <= 0 || !src) {
    return 1;
  }
  needed = WideCharToMultiByte(CP_UTF8, 0, src, len, nullptr, 0, nullptr, nullptr);
  if (needed <= 0) {
    return 0;
  }
  if (needed > cap - 1) {
    needed = cap - 1;
  }
  copied = WideCharToMultiByte(
      CP_UTF8,
      0,
      src,
      len,
      reinterpret_cast<LPSTR>(dst),
      needed,
      nullptr,
      nullptr);
  if (copied < 0) {
    copied = 0;
  }
  dst[copied] = 0;
  *out_len = copied;
  return 1;
}

static int32_t cairn_ime_path_source(CairnImeHost *h) {
  return h && h->actual_path == CAIRN_IME_PATH_TSF ? CAIRN_IME_SRC_TSF
                                                   : CAIRN_IME_SRC_IMM32;
}

static void cairn_ime_push_event(
    CairnImeHost *h,
    int32_t kind,
    int32_t source,
    const wchar_t *text,
    int32_t text_len,
    int32_t cursor_utf16,
    int32_t code,
    int32_t include_candidate) {
  CairnImeEvent *ev;
  int32_t index;
  if (!h) {
    return;
  }
  if (h->queue_count >= CAIRN_IME_EVENT_CAP) {
    h->queue_dropped += 1;
    return;
  }
  index = (h->queue_head + h->queue_count) % CAIRN_IME_EVENT_CAP;
  ev = &h->events[index];
  memset(ev, 0, sizeof(*ev));
  ev->kind = kind;
  ev->source = source;
  ev->space = CAIRN_IME_SPACE_CLIENT;
  ev->cursor_utf16 = cursor_utf16;
  ev->anchor_utf16 = 0;
  ev->code = code;
  if (include_candidate && h->has_candidate) {
    ev->has_candidate = 1;
    ev->space = h->candidate_space;
    ev->cand_x_dip = h->candidate_dip_x;
    ev->cand_y_dip = h->candidate_dip_y;
    ev->cand_w_dip = h->candidate_dip_w;
    ev->cand_h_dip = h->candidate_dip_h;
  }
  if (text && text_len > 0) {
    int32_t out_len = 0;
    if (cairn_ime_wide_to_utf8(text, text_len, ev->text, CAIRN_IME_TEXT_CAP, &out_len)) {
      ev->text_len = out_len;
    }
  }
  h->queue_count += 1;
}

static void cairn_ime_clear_candidate(CairnImeHost *h) {
  if (!h) {
    return;
  }
  h->has_candidate = 0;
  h->candidate_space = CAIRN_IME_SPACE_CLIENT;
  h->candidate_converted = 0;
  h->candidate_apply_space = 0;
  h->candidate_apply_dpi = 0;
  h->candidate_dip_x = 0.0;
  h->candidate_dip_y = 0.0;
  h->candidate_dip_w = 0.0;
  h->candidate_dip_h = 0.0;
  h->candidate_client_x = 0.0;
  h->candidate_client_y = 0.0;
  h->candidate_client_w = 0.0;
  h->candidate_client_h = 0.0;
  h->candidate_screen_x = 0.0;
  h->candidate_screen_y = 0.0;
  h->candidate_screen_w = 0.0;
  h->candidate_screen_h = 0.0;
  h->client_origin_valid = 0;
  h->client_origin_x = 0.0;
  h->client_origin_y = 0.0;
}

// Probes the window's default input context without keeping it. Every API
// decision in this file is taken from the returned handle / BOOL, never from
// GetLastError alone; the error code is recorded for diagnosis only.
static void cairn_ime_probe_default_himc(
    HWND hwnd,
    int32_t *out_nonnull,
    int32_t *out_error,
    int32_t *out_release_ok) {
  HIMC c;
  DWORD err = 0;
  BOOL rel = FALSE;
  if (out_nonnull) {
    *out_nonnull = 0;
  }
  if (out_error) {
    *out_error = 0;
  }
  if (out_release_ok) {
    *out_release_ok = 0;
  }
  if (!hwnd) {
    if (out_error) {
      *out_error = ERROR_INVALID_WINDOW_HANDLE;
    }
    return;
  }
  SetLastError(0);
  c = ImmGetContext(hwnd);
  err = GetLastError();
  if (!c) {
    if (out_error) {
      *out_error = static_cast<int32_t>(err);
    }
    return;
  }
  if (out_nonnull) {
    *out_nonnull = 1;
  }
  SetLastError(0);
  rel = ImmReleaseContext(hwnd, c);
  err = GetLastError();
  if (out_release_ok) {
    *out_release_ok = rel ? 1 : 0;
  }
  if (!rel && out_error) {
    *out_error = static_cast<int32_t>(err);
  }
}

// Releases a held context (paired ImmReleaseContext) without touching the
// private association. Returns 1 when nothing was held or the release
// succeeded.
static int32_t cairn_ime_release_himc(CairnImeHost *h) {
  BOOL ok;
  DWORD err = 0;
  if (!h || !h->himc) {
    return 1;
  }
  if (h->hwnd) {
    SetLastError(0);
    ok = ImmReleaseContext(h->hwnd, h->himc);
    err = GetLastError();
  } else {
    ok = FALSE;
    err = ERROR_INVALID_WINDOW_HANDLE;
  }
  if (ok) {
    h->imm_release_ok += 1;
  } else {
    h->imm_release_fail += 1;
    h->imm_release_last_error = static_cast<int32_t>(err);
    h->last_imm_error = static_cast<int32_t>(err);
  }
  h->himc = nullptr;
  cairn_ime_live_dec(&g_live_himc);
  return ok ? 1 : 0;
}

// Step 1: borrow the window's default HIMC (paired with ImmReleaseContext).
// Step 2: only for a standalone host with no default context, create one
// private context once, associate it, re-acquire and verify it, and remember
// the previous association so destroy can restore it. Re-entrant calls (a
// message pumped from inside an IMM call) never create a second context.
static int32_t cairn_ime_acquire_himc(CairnImeHost *h) {
  HIMC c = nullptr;
  HIMC priv = nullptr;
  HIMC prev = nullptr;
  HIMC check = nullptr;
  DWORD err = 0;
  if (!h) {
    return 0;
  }
  if (h->himc) {
    return 1;
  }
  if (h->himc_create_in_progress) {
    h->himc_reentrant_blocked += 1;
    h->himc_last_acquire_ok = 0;
    return 0;
  }
  if (!h->hwnd) {
    h->imm_get_fail += 1;
    h->imm_get_last_error = ERROR_INVALID_WINDOW_HANDLE;
    h->last_imm_error = ERROR_INVALID_WINDOW_HANDLE;
    h->himc_acquire_calls += 1;
    h->himc_last_acquire_ok = 0;
    return 0;
  }
  h->himc_create_in_progress = 1;
  h->himc_acquire_calls += 1;
  h->himc_borrow_attempts += 1;
  // The injected fault only models "the window has no default input context".
  // Once a private context has been associated the window does have one (ours),
  // so the real ImmGetContext runs again and must return it.
  if (h->inject_borrow_unavailable && !h->himc_private_associated) {
    // Injected fault (test hook only): skip the borrow so the private-context
    // branch is exercised with real ImmCreateContext/ImmAssociateContext calls.
    h->himc_borrow_injected += 1;
    h->himc_borrow_last_error = ERROR_INVALID_HANDLE;
    h->imm_get_last_error = ERROR_INVALID_HANDLE;
    h->last_imm_error = ERROR_INVALID_HANDLE;
  } else {
    SetLastError(0);
    c = ImmGetContext(h->hwnd);
    err = GetLastError();
    if (c) {
      h->imm_get_ok += 1;
      h->himc_borrow_ok += 1;
      h->himc = c;
      // Re-acquiring our own associated context is still reported as private.
      h->himc_source =
          (h->himc_private_associated && h->himc_private == c)
              ? CAIRN_IME_HIMC_PRIVATE
              : CAIRN_IME_HIMC_BORROWED;
      cairn_ime_live_inc(&g_live_himc);
      h->himc_last_acquire_ok = 1;
      h->himc_create_in_progress = 0;
      return 1;
    }
    h->imm_get_fail += 1;
    h->himc_borrow_last_error = static_cast<int32_t>(err);
    h->imm_get_last_error = static_cast<int32_t>(err);
    h->last_imm_error = static_cast<int32_t>(err);
  }
  if (!h->himc_private_allowed || h->himc_private_associated ||
      h->himc_private_created_count > 0) {
    h->himc_last_acquire_ok = 0;
    h->himc_create_in_progress = 0;
    return 0;
  }
  h->himc_private_attempts += 1;
  SetLastError(0);
  priv = ImmCreateContext();
  err = GetLastError();
  if (!priv) {
    h->himc_private_last_error = static_cast<int32_t>(err);
    h->himc_private_create_error = static_cast<int32_t>(err);
    h->last_imm_error = static_cast<int32_t>(err);
    h->himc_last_acquire_ok = 0;
    h->himc_create_in_progress = 0;
    return 0;
  }
  h->himc_private_created_count += 1;
  h->himc_private = priv;
  h->himc_associate_calls += 1;
  SetLastError(0);
  prev = ImmAssociateContext(h->hwnd, priv);
  err = GetLastError();
  h->himc_prev_association = prev;
  h->himc_associate_prev_nonnull = prev ? 1 : 0;
  h->himc_private_associated = 1;
  // ImmAssociateContext returns the replaced context, and NULL is also the
  // legitimate "there was none" value, so the association is verified by
  // re-acquiring instead of trusting the return code or GetLastError.
  SetLastError(0);
  check = ImmGetContext(h->hwnd);
  err = GetLastError();
  if (!check) {
    h->himc_reget_ok = 0;
    h->himc_private_last_error = static_cast<int32_t>(err);
    h->last_imm_error = static_cast<int32_t>(err);
    SetLastError(0);
    ImmAssociateContext(h->hwnd, prev);
    h->himc_private_associated = 0;
    h->himc_private_destroy_calls += 1;
    SetLastError(0);
    if (ImmDestroyContext(priv)) {
      h->himc_private_destroy_ok += 1;
    } else {
      h->himc_private_destroy_error = static_cast<int32_t>(GetLastError());
    }
    h->himc_private = nullptr;
    h->himc_last_acquire_ok = 0;
    h->himc_create_in_progress = 0;
    return 0;
  }
  h->himc_reget_ok = 1;
  h->himc_reget_matched = (check == priv) ? 1 : 0;
  h->himc_private_ok = 1;
  h->himc_associate_ok = 1;
  h->imm_get_ok += 1;
  h->himc = check;
  h->himc_source = CAIRN_IME_HIMC_PRIVATE;
  h->himc_owns_private = 1;
  h->himc_last_acquire_ok = 1;
  cairn_ime_live_inc(&g_live_himc);
  h->himc_create_in_progress = 0;
  return 1;
}

// Release any borrowed handle, restore the original association, then destroy
// only a context this host created itself. Safe to call more than once.
static void cairn_ime_release_himc_ownership(CairnImeHost *h) {
  if (!h) {
    return;
  }
  cairn_ime_release_himc(h);
  if (!h->himc_private_associated && !h->himc_private) {
    return;
  }
  if (h->himc_private_associated && h->hwnd) {
    HIMC now = nullptr;
    DWORD verr = 0;
    h->himc_restore_calls += 1;
    h->himc_restore_prev_nonnull = h->himc_prev_association ? 1 : 0;
    SetLastError(0);
    ImmAssociateContext(h->hwnd, h->himc_prev_association);
    SetLastError(0);
    now = ImmGetContext(h->hwnd);
    verr = GetLastError();
    if (h->himc_prev_association) {
      if (now && now == h->himc_prev_association) {
        h->himc_restore_ok = 1;
        if (now) {
          SetLastError(0);
          if (ImmReleaseContext(h->hwnd, now)) {
            h->imm_release_ok += 1;
          } else {
            h->imm_release_fail += 1;
            h->imm_release_last_error = static_cast<int32_t>(GetLastError());
          }
        }
      } else if (now) {
        // Something else is associated: release the probe handle and keep the
        // failure visible instead of pretending the restore worked.
        SetLastError(0);
        if (ImmReleaseContext(h->hwnd, now)) {
          h->imm_release_ok += 1;
        } else {
          h->imm_release_fail += 1;
          h->imm_release_last_error = static_cast<int32_t>(GetLastError());
        }
        h->himc_restore_ok = 0;
      } else {
        h->himc_restore_ok = 0;
        h->imm_get_last_error = static_cast<int32_t>(verr);
      }
    } else {
      // Original association was "none": restore succeeded when the window no
      // longer reports a context. Any other handle is returned to the system.
      if (!now) {
        h->himc_restore_ok = 1;
      } else {
        SetLastError(0);
        if (ImmReleaseContext(h->hwnd, now)) {
          h->imm_release_ok += 1;
        } else {
          h->imm_release_fail += 1;
          h->imm_release_last_error = static_cast<int32_t>(GetLastError());
        }
        h->himc_restore_ok = 0;
      }
    }
    h->himc_private_associated = 0;
  }
  if (h->himc_private) {
    h->himc_private_destroy_calls += 1;
    SetLastError(0);
    if (ImmDestroyContext(h->himc_private)) {
      h->himc_private_destroy_ok += 1;
    } else {
      h->himc_private_destroy_error = static_cast<int32_t>(GetLastError());
    }
    h->himc_private = nullptr;
    h->himc_owns_private = 0;
  }
}

// --- same-thread minimal Win32 control window (reference probe) -------------

static LRESULT CALLBACK cairn_ime_control_wndproc(
    HWND hwnd,
    UINT msg,
    WPARAM wparam,
    LPARAM lparam) {
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

// Independent, minimal, same-thread window used only to probe whether this
// session can obtain a default HIMC at all. Result layout (12 int32 values):
// 0 created, 1 create_error, 2 is_window, 3 same_thread, 4 himc_nonnull,
// 5 himc_error, 6 release_ok, 7 private_attempted, 8 private_ok,
// 9 private_error, 10 destroyed, 11 reserved.
static void cairn_ime_run_control_probe(int32_t *out) {
  WNDCLASSEXW wc;
  HWND hwnd = nullptr;
  DWORD err = 0;
  HIMC priv = nullptr;
  int32_t nonnull = 0;
  int32_t probe_error = 0;
  int32_t release_ok = 0;
  if (!out) {
    return;
  }
  memset(out, 0, sizeof(int32_t) * 12);
  memset(&wc, 0, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = cairn_ime_control_wndproc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"CairnImeControlWindow";
  SetLastError(0);
  if (!RegisterClassExW(&wc)) {
    err = GetLastError();
    if (err != ERROR_CLASS_ALREADY_EXISTS) {
      out[1] = static_cast<int32_t>(err);
      return;
    }
  }
  SetLastError(0);
  hwnd = CreateWindowExW(
      0,
      L"CairnImeControlWindow",
      L"Cairn IME control probe",
      WS_OVERLAPPEDWINDOW,
      CW_USEDEFAULT,
      CW_USEDEFAULT,
      64,
      48,
      nullptr,
      nullptr,
      wc.hInstance,
      nullptr);
  err = GetLastError();
  if (!hwnd) {
    out[1] = static_cast<int32_t>(err);
    return;
  }
  out[0] = 1;
  out[2] = IsWindow(hwnd) ? 1 : 0;
  {
    DWORD wtid = GetWindowThreadProcessId(hwnd, nullptr);
    out[3] = (wtid != 0 && wtid == GetCurrentThreadId()) ? 1 : 0;
  }
  cairn_ime_probe_default_himc(hwnd, &nonnull, &probe_error, &release_ok);
  out[4] = nonnull;
  out[5] = probe_error;
  out[6] = release_ok;
  if (!nonnull) {
    out[7] = 1;
    SetLastError(0);
    priv = ImmCreateContext();
    err = GetLastError();
    if (priv) {
      out[8] = 1;
      SetLastError(0);
      if (!ImmDestroyContext(priv)) {
        out[9] = static_cast<int32_t>(GetLastError());
      }
    } else {
      out[9] = static_cast<int32_t>(err);
    }
  }
  SetLastError(0);
  out[10] = DestroyWindow(hwnd) ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_probe_control_window(int32_t *out) {
  cairn_ime_run_control_probe(out);
  return 1;
}

static void cairn_ime_clear_staged(CairnImeHost *h) {
  if (!h) {
    return;
  }
  h->composing = 0;
  h->preedit_utf16_len = 0;
  h->preedit[0] = 0;
  h->pending_high_surrogate = 0;
  h->test_payload_active = 0;
  cairn_ime_clear_candidate(h);
}

static int32_t cairn_ime_get_composition_string(
    CairnImeHost *h,
    DWORD index,
    wchar_t *out,
    int32_t cap) {
  LONG bytes;
  LONG copied;
  int32_t units;
  if (!h || !out || cap <= 0) {
    return 0;
  }
  out[0] = 0;
  if (!h->himc) {
    return 0;
  }
  bytes = ImmGetCompositionStringW(h->himc, index, nullptr, 0);
  if (bytes < 0) {
    return 0;
  }
  units = static_cast<int32_t>(bytes / static_cast<LONG>(sizeof(wchar_t)));
  if (units > cap - 1) {
    units = cap - 1;
  }
  if (units <= 0) {
    return 0;
  }
  copied = ImmGetCompositionStringW(
      h->himc, index, out, static_cast<DWORD>(units * sizeof(wchar_t)));
  if (copied < 0) {
    out[0] = 0;
    return 0;
  }
  units = static_cast<int32_t>(copied / static_cast<LONG>(sizeof(wchar_t)));
  out[units] = 0;
  return units;
}

static void cairn_ime_handle_char_code(CairnImeHost *h, int32_t code) {
  wchar_t buf[3];
  int32_t len = 0;
  if (!h) {
    return;
  }
  if (code >= 0xD800 && code <= 0xDBFF) {
    h->pending_high_surrogate = code;
    return;
  }
  if (code >= 0xDC00 && code <= 0xDFFF) {
    if (h->pending_high_surrogate != 0) {
      buf[0] = static_cast<wchar_t>(h->pending_high_surrogate);
      buf[1] = static_cast<wchar_t>(code);
      len = 2;
      h->pending_high_surrogate = 0;
    } else {
      buf[0] = 0xFFFD;
      len = 1;
    }
  } else {
    h->pending_high_surrogate = 0;
    buf[0] = static_cast<wchar_t>(code);
    len = 1;
  }
  cairn_ime_push_event(
      h,
      CAIRN_IME_EV_CHAR,
      CAIRN_IME_SRC_CHAR,
      buf,
      len,
      len,
      code,
      0);
}

static void cairn_ime_destroy_tsf(CairnImeHost *h) {
  if (!h) {
    return;
  }
  if (h->tf_source) {
    if (h->tf_cookie != 0) {
      h->tf_source->UnadviseSink(h->tf_cookie);
      h->tf_cookie = 0;
    }
    h->tf_source->Release();
    h->tf_source = nullptr;
  }
  if (h->tf_sink) {
    h->tf_sink->host = nullptr;
    h->tf_sink->Release();
    h->tf_sink = nullptr;
  }
  if (h->tf_doc_mgr) {
    if (h->tsf_context_pushed) {
      h->tf_doc_mgr->Pop(TF_POPF_ALL);
      h->tsf_context_pushed = 0;
    }
    if (h->tf_context) {
      h->tf_context->Release();
      h->tf_context = nullptr;
      cairn_ime_live_dec(&g_live_tsf_contexts);
    }
    h->tf_doc_mgr->Release();
    h->tf_doc_mgr = nullptr;
    cairn_ime_live_dec(&g_live_tsf_doc_mgrs);
  } else if (h->tf_context) {
    h->tf_context->Release();
    h->tf_context = nullptr;
    cairn_ime_live_dec(&g_live_tsf_contexts);
  }
  if (h->tf_thread_mgr) {
    h->tf_thread_mgr->SetFocus(nullptr);
    h->tf_thread_mgr->Deactivate();
    h->tf_thread_mgr->Release();
    h->tf_thread_mgr = nullptr;
    cairn_ime_live_dec(&g_live_tsf_thread_mgrs);
  }
  if (h->msctf_module) {
    FreeLibrary(h->msctf_module);
    h->msctf_module = nullptr;
  }
  if (h->com_init) {
    CoUninitialize();
    h->com_init = 0;
    cairn_ime_live_dec(&g_live_com_inits);
  }
  h->tsf_released = h->tsf_attempted ? 1 : 0;
}

typedef HRESULT(WINAPI *CairnTfCreateThreadMgrFn)(ITfThreadMgr **);

// Returns the failing stage code (0 on success) and sets *out_code to the
// preserved HRESULT / Win32 error.
static int32_t cairn_ime_init_tsf(CairnImeHost *h, int32_t *out_code) {
  HMODULE mod;
  CairnTfCreateThreadMgrFn create_fn;
  ITfThreadMgr *tm = nullptr;
  ITfDocumentMgr *dm = nullptr;
  ITfContext *ctx = nullptr;
  TfEditCookie ec = 0;
  TfClientId tid = 0;
  HRESULT hr = S_OK;
  ITfDocumentMgr *prev = nullptr;
  CairnTsfSink *sink = nullptr;
  if (!h || !h->hwnd) {
    if (out_code) {
      *out_code = ERROR_INVALID_WINDOW_HANDLE;
    }
    return CAIRN_IME_STAGE_TSF_CREATE;
  }
  h->tsf_attempted = 1;
  {
    HRESULT co_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (co_hr == S_OK || co_hr == S_FALSE) {
      h->com_init = 1;
      cairn_ime_live_inc(&g_live_com_inits);
    }
  }
  mod = LoadLibraryW(L"msctf.dll");
  if (!mod) {
    h->tsf_create_hr = static_cast<int32_t>(HRESULT_FROM_WIN32(GetLastError()));
    if (out_code) {
      *out_code = h->tsf_create_hr;
    }
    return CAIRN_IME_STAGE_TSF_CREATE;
  }
  h->msctf_module = mod;
  create_fn = reinterpret_cast<CairnTfCreateThreadMgrFn>(
      reinterpret_cast<void *>(GetProcAddress(mod, "TF_CreateThreadMgr")));
  if (!create_fn) {
    h->tsf_create_hr =
        static_cast<int32_t>(HRESULT_FROM_WIN32(ERROR_PROC_NOT_FOUND));
    if (out_code) {
      *out_code = h->tsf_create_hr;
    }
    return CAIRN_IME_STAGE_TSF_CREATE;
  }
  hr = create_fn(&tm);
  h->tsf_create_hr = static_cast<int32_t>(hr);
  if (FAILED(hr) || !tm) {
    h->tsf_create_hr = FAILED(hr) ? static_cast<int32_t>(hr)
                                  : static_cast<int32_t>(E_FAIL);
    if (out_code) {
      *out_code = h->tsf_create_hr;
    }
    return CAIRN_IME_STAGE_TSF_CREATE;
  }
  h->tf_thread_mgr = tm;
  cairn_ime_live_inc(&g_live_tsf_thread_mgrs);
  hr = tm->Activate(&tid);
  h->tsf_activate_hr = static_cast<int32_t>(hr);
  if (SUCCEEDED(hr)) {
    h->tsf_activated = 1;
  }
  if (FAILED(hr)) {
    if (out_code) {
      *out_code = h->tsf_activate_hr;
    }
    return CAIRN_IME_STAGE_TSF_ACTIVATE;
  }
  h->tf_tid = tid;
  hr = tm->CreateDocumentMgr(&dm);
  h->tsf_docmgr_hr = static_cast<int32_t>(hr);
  if (FAILED(hr) || !dm) {
    h->tsf_docmgr_hr = FAILED(hr) ? static_cast<int32_t>(hr)
                                  : static_cast<int32_t>(E_FAIL);
    if (out_code) {
      *out_code = h->tsf_docmgr_hr;
    }
    return CAIRN_IME_STAGE_TSF_DOCMGR;
  }
  h->tf_doc_mgr = dm;
  cairn_ime_live_inc(&g_live_tsf_doc_mgrs);
  hr = dm->CreateContext(tid, 0, nullptr, &ctx, &ec);
  h->tsf_context_hr = static_cast<int32_t>(hr);
  if (SUCCEEDED(hr) && ctx) {
    h->tf_context = ctx;
    h->tsf_context_created = 1;
    cairn_ime_live_inc(&g_live_tsf_contexts);
    hr = dm->Push(ctx);
    if (SUCCEEDED(hr)) {
      h->tsf_context_pushed = 1;
    }
  }
  sink = new (std::nothrow) CairnTsfSink(h);
  if (sink) {
    ITfSource *source = nullptr;
    h->tf_sink = sink;
    hr = tm->QueryInterface(CAIRN_IID_ITF_SOURCE, reinterpret_cast<void **>(&source));
    if (SUCCEEDED(hr) && source) {
      h->tf_source = source;
      DWORD cookie = 0;
      hr = source->AdviseSink(CAIRN_IID_ITF_THREADMGR_EVENTSINK, sink, &cookie);
      if (SUCCEEDED(hr)) {
        h->tf_cookie = cookie;
        h->tsf_advise_ok = 1;
      } else {
        h->tsf_advise_ok = 0;
      }
    }
  }
  hr = tm->AssociateFocus(h->hwnd, dm, &prev);
  if (prev) {
    prev->Release();
  }
  hr = tm->SetFocus(dm);
  return 0;
}

static void cairn_ime_paint(CairnImeHost *h) {
  PAINTSTRUCT ps;
  HDC hdc;
  RECT rc;
  HBRUSH brush;
  HFONT font;
  HGDIOBJ old_font;
  int y = 8;
  if (!h || !h->hwnd) {
    return;
  }
  hdc = BeginPaint(h->hwnd, &ps);
  if (!hdc) {
    return;
  }
  GetClientRect(h->hwnd, &rc);
  brush = CreateSolidBrush(RGB(255, 255, 255));
  FillRect(hdc, &rc, brush);
  DeleteObject(brush);
  SetBkMode(hdc, TRANSPARENT);
  font = static_cast<HFONT>(GetStockObject(DEFAULT_GUI_FONT));
  old_font = SelectObject(hdc, font);
  SetTextColor(hdc, RGB(0, 0, 0));
  if (h->display_text_len > 0) {
    RECT tr;
    tr.left = 8;
    tr.top = y;
    tr.right = rc.right - 8;
    tr.bottom = y + 24;
    DrawTextW(
        hdc,
        h->display_text,
        h->display_text_len,
        &tr,
        DT_LEFT | DT_TOP | DT_SINGLELINE | DT_NOPREFIX);
    y += 24;
  }
  if (h->display_preedit_len > 0) {
    RECT tr;
    SetTextColor(hdc, RGB(0, 80, 200));
    tr.left = 8;
    tr.top = y;
    tr.right = rc.right - 8;
    tr.bottom = y + 24;
    DrawTextW(
        hdc,
        h->display_preedit,
        h->display_preedit_len,
        &tr,
        DT_LEFT | DT_TOP | DT_SINGLELINE | DT_NOPREFIX);
    y += 24;
    SetTextColor(hdc, RGB(0, 0, 0));
  }
  if (h->has_candidate) {
    HPEN pen = CreatePen(PS_SOLID, 1, RGB(0, 120, 215));
    HGDIOBJ old_pen = SelectObject(hdc, pen);
    HGDIOBJ old_brush = SelectObject(hdc, GetStockObject(NULL_BRUSH));
    int cx = static_cast<int>(h->candidate_client_x);
    int cy = static_cast<int>(h->candidate_client_y);
    int cw = static_cast<int>(h->candidate_client_w);
    int ch = static_cast<int>(h->candidate_client_h);
    if (cw < 1) {
      cw = 1;
    }
    if (ch < 1) {
      ch = 1;
    }
    Rectangle(hdc, cx, cy, cx + cw, cy + ch);
    SelectObject(hdc, old_brush);
    SelectObject(hdc, old_pen);
    DeleteObject(pen);
  }
  SelectObject(hdc, old_font);
  EndPaint(h->hwnd, &ps);
}

static LRESULT CALLBACK cairn_ime_wndproc(
    HWND hwnd,
    UINT msg,
    WPARAM wparam,
    LPARAM lparam) {
  CairnImeHost *h;
  if (msg == WM_NCCREATE) {
    CREATESTRUCTW *cs = reinterpret_cast<CREATESTRUCTW *>(lparam);
    h = cs ? static_cast<CairnImeHost *>(cs->lpCreateParams) : nullptr;
    if (h) {
      h->hwnd = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(h));
    }
    return TRUE;
  }
  h = reinterpret_cast<CairnImeHost *>(
      static_cast<intptr_t>(GetWindowLongPtrW(hwnd, GWLP_USERDATA)));
  if (!h) {
    return DefWindowProcW(hwnd, msg, wparam, lparam);
  }
  switch (msg) {
    case WM_IME_SETCONTEXT: {
      h->wm_ime_setcontext_count += 1;
      if (wparam) {
        cairn_ime_acquire_himc(h);
      }
      return DefWindowProcW(hwnd, msg, wparam, lparam);
    }
    case WM_IME_STARTCOMPOSITION: {
      h->wm_ime_start_count += 1;
      h->composing = 1;
      h->preedit_utf16_len = 0;
      h->preedit[0] = 0;
      h->pending_high_surrogate = 0;
      cairn_ime_acquire_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_START,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          1);
      return 0;
    }
    case WM_IME_COMPOSITION: {
      DWORD flags = static_cast<DWORD>(lparam);
      h->wm_ime_composition_count += 1;
      cairn_ime_acquire_himc(h);
      if (flags & GCS_COMPSTR) {
        wchar_t comp[CAIRN_IME_WCHAR_CAP];
        int32_t comp_len = 0;
        int32_t cursor = 0;
        if (h->test_payload_active) {
          comp_len = h->test_comp_len;
          if (comp_len > CAIRN_IME_WCHAR_CAP - 1) {
            comp_len = CAIRN_IME_WCHAR_CAP - 1;
          }
          if (comp_len > 0) {
            memcpy(comp, h->test_comp, sizeof(wchar_t) * static_cast<size_t>(comp_len));
          }
          comp[comp_len] = 0;
          cursor = h->test_comp_cursor;
        } else {
          comp_len =
              cairn_ime_get_composition_string(h, GCS_COMPSTR, comp, CAIRN_IME_WCHAR_CAP);
          {
            LONG pos = h->himc
                           ? ImmGetCompositionStringW(h->himc, GCS_CURSORPOS, nullptr, 0)
                           : -1;
            if (pos >= 0 && pos <= comp_len) {
              cursor = static_cast<int32_t>(pos);
            } else {
              cursor = comp_len;
            }
          }
        }
        h->composing = 1;
        h->preedit_utf16_len = comp_len;
        if (comp_len > 0) {
          memcpy(h->preedit, comp, sizeof(wchar_t) * static_cast<size_t>(comp_len));
        }
        h->preedit[comp_len] = 0;
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_UPDATE,
            cairn_ime_path_source(h),
            comp_len > 0 ? comp : nullptr,
            comp_len,
            cursor,
            0,
            1);
      }
      if (flags & GCS_RESULTSTR) {
        wchar_t result[CAIRN_IME_WCHAR_CAP];
        int32_t result_len = 0;
        if (h->test_payload_active) {
          result_len = h->test_result_len;
          if (result_len > CAIRN_IME_WCHAR_CAP - 1) {
            result_len = CAIRN_IME_WCHAR_CAP - 1;
          }
          if (result_len > 0) {
            memcpy(
                result,
                h->test_result,
                sizeof(wchar_t) * static_cast<size_t>(result_len));
          }
          result[result_len] = 0;
        } else {
          result_len = cairn_ime_get_composition_string(
              h, GCS_RESULTSTR, result, CAIRN_IME_WCHAR_CAP);
        }
        h->composing = 0;
        h->preedit_utf16_len = 0;
        h->preedit[0] = 0;
        h->pending_high_surrogate = 0;
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_COMMIT,
            cairn_ime_path_source(h),
            result_len > 0 ? result : nullptr,
            result_len,
            result_len,
            0,
            0);
        cairn_ime_clear_candidate(h);
      }
      if (flags == 0) {
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_UPDATE,
            cairn_ime_path_source(h),
            h->preedit_utf16_len > 0 ? h->preedit : nullptr,
            h->preedit_utf16_len,
            0,
            0,
            1);
      }
      h->test_payload_active = 0;
      return 0;
    }
    case WM_IME_ENDCOMPOSITION: {
      h->wm_ime_end_count += 1;
      cairn_ime_clear_staged(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_CANCEL,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_IME_NOTIFY: {
      h->wm_ime_notify_count += 1;
      return 0;
    }
    case WM_IME_CHAR: {
      h->wm_ime_char_count += 1;
      cairn_ime_handle_char_code(h, static_cast<int32_t>(wparam & 0xFFFFu));
      return 0;
    }
    case WM_CHAR: {
      h->wm_char_count += 1;
      cairn_ime_handle_char_code(h, static_cast<int32_t>(wparam & 0xFFFFu));
      return 0;
    }
    case WM_KEYDOWN: {
      h->wm_keydown_count += 1;
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_KEY,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          static_cast<int32_t>(wparam),
          0);
      return 0;
    }
    case WM_SETFOCUS: {
      h->wm_focus_count += 1;
      h->focused = 1;
      cairn_ime_acquire_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_FOCUS,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_KILLFOCUS: {
      h->wm_blur_count += 1;
      h->focused = 0;
      cairn_ime_clear_staged(h);
      cairn_ime_release_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_BLUR,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_DESTROY: {
      h->wm_destroy_count += 1;
      h->focused = 0;
      cairn_ime_clear_staged(h);
      cairn_ime_release_himc_ownership(h);
      cairn_ime_destroy_tsf(h);
      h->destroyed = 1;
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_DESTROY,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_DPICHANGED: {
      int32_t new_dpi = static_cast<int32_t>(HIWORD(wparam));
      RECT *suggested = reinterpret_cast<RECT *>(lparam);
      if (new_dpi <= 0) {
        new_dpi = 96;
      }
      h->dpi = new_dpi;
      if (suggested) {
        SetWindowPos(
            hwnd,
            nullptr,
            suggested->left,
            suggested->top,
            suggested->right - suggested->left,
            suggested->bottom - suggested->top,
            SWP_NOZORDER | SWP_NOACTIVATE);
      }
      return 0;
    }
    case WM_PAINT: {
      cairn_ime_paint(h);
      return 0;
    }
    case WM_ERASEBKGND: {
      return 1;
    }
    default:
      return DefWindowProcW(hwnd, msg, wparam, lparam);
  }
}

static LRESULT CALLBACK cairn_ime_attached_wndproc(
    HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam);

static CairnImeHost *cairn_ime_find_attached(HWND hwnd, WNDPROC *out_old) {
  int32_t i;
  CairnImeHost *found = nullptr;
  if (out_old) {
    *out_old = nullptr;
  }
  AcquireSRWLockShared(&g_attached_lock);
  for (i = 0; i < CAIRN_IME_ATTACHED_CAP; ++i) {
    if (g_attached_windows[i].hwnd == hwnd && g_attached_windows[i].host) {
      found = g_attached_windows[i].host;
      if (out_old) {
        *out_old = g_attached_windows[i].old_proc;
      }
      break;
    }
  }
  ReleaseSRWLockShared(&g_attached_lock);
  return found;
}

static int32_t cairn_ime_attach_subclass(CairnImeHost *h, HWND hwnd) {
  int32_t i;
  int32_t free_slot = -1;
  LONG_PTR old;
  if (!h || !hwnd) {
    return 0;
  }
  AcquireSRWLockExclusive(&g_attached_lock);
  for (i = 0; i < CAIRN_IME_ATTACHED_CAP; ++i) {
    if (g_attached_windows[i].hwnd == hwnd) {
      ReleaseSRWLockExclusive(&g_attached_lock);
      return 0;
    }
    if (!g_attached_windows[i].host && free_slot < 0) {
      free_slot = i;
    }
  }
  if (free_slot < 0) {
    ReleaseSRWLockExclusive(&g_attached_lock);
    return 0;
  }
  SetLastError(0);
  old = SetWindowLongPtrW(
      hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(cairn_ime_attached_wndproc));
  if (old == 0 && GetLastError() != 0) {
    ReleaseSRWLockExclusive(&g_attached_lock);
    return 0;
  }
  g_attached_windows[free_slot].hwnd = hwnd;
  g_attached_windows[free_slot].host = h;
  g_attached_windows[free_slot].old_proc = reinterpret_cast<WNDPROC>(old);
  h->attached_old_proc = reinterpret_cast<WNDPROC>(old);
  h->attached = 1;
  ReleaseSRWLockExclusive(&g_attached_lock);
  return 1;
}

static void cairn_ime_detach_subclass(CairnImeHost *h) {
  int32_t i;
  HWND hwnd = nullptr;
  WNDPROC old = nullptr;
  if (!h) {
    return;
  }
  AcquireSRWLockExclusive(&g_attached_lock);
  for (i = 0; i < CAIRN_IME_ATTACHED_CAP; ++i) {
    if (g_attached_windows[i].host == h) {
      hwnd = g_attached_windows[i].hwnd;
      old = g_attached_windows[i].old_proc;
      g_attached_windows[i].hwnd = nullptr;
      g_attached_windows[i].host = nullptr;
      g_attached_windows[i].old_proc = nullptr;
      break;
    }
  }
  ReleaseSRWLockExclusive(&g_attached_lock);
  if (hwnd && old && IsWindow(hwnd)) {
    SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(old));
  }
  h->attached = 0;
  h->attached_old_proc = nullptr;
}

static void cairn_ime_collect_diagnostics(CairnImeHost *h);

static LRESULT cairn_ime_attached_process(
    CairnImeHost *h,
    HWND hwnd,
    UINT msg,
    WPARAM wparam,
    LPARAM lparam,
    int32_t *handled) {
  *handled = 0;
  switch (msg) {
    case WM_IME_SETCONTEXT: {
      h->wm_ime_setcontext_count += 1;
      if (wparam) {
        cairn_ime_acquire_himc(h);
      }
      // Let the original window proc / DefWindowProc handle the lParam bits.
      return 0;
    }
    case WM_IME_NOTIFY: {
      h->wm_ime_notify_count += 1;
      // Forward to the original window proc for default IME notifications.
      return 0;
    }
    case WM_IME_REQUEST: {
      return 0;
    }
    case WM_INPUTLANGCHANGE: {
      cairn_ime_release_himc(h);
      cairn_ime_acquire_himc(h);
      cairn_ime_collect_diagnostics(h);
      return 0;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN: {
      h->wm_keydown_count += 1;
      return 0;
    }
    case WM_IME_STARTCOMPOSITION: {
      h->wm_ime_start_count += 1;
      h->composing = 1;
      h->preedit_utf16_len = 0;
      h->preedit[0] = 0;
      h->pending_high_surrogate = 0;
      cairn_ime_acquire_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_START,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          1);
      *handled = 1;
      return 0;
    }
    case WM_IME_COMPOSITION: {
      DWORD flags = static_cast<DWORD>(lparam);
      h->wm_ime_composition_count += 1;
      cairn_ime_acquire_himc(h);
      if (flags & GCS_COMPSTR) {
        wchar_t comp[CAIRN_IME_WCHAR_CAP];
        int32_t comp_len = 0;
        int32_t cursor = 0;
        if (h->test_payload_active) {
          comp_len = h->test_comp_len;
          if (comp_len > CAIRN_IME_WCHAR_CAP - 1) {
            comp_len = CAIRN_IME_WCHAR_CAP - 1;
          }
          if (comp_len > 0) {
            memcpy(comp, h->test_comp, sizeof(wchar_t) * static_cast<size_t>(comp_len));
          }
          comp[comp_len] = 0;
          cursor = h->test_comp_cursor;
        } else {
          comp_len = cairn_ime_get_composition_string(
              h, GCS_COMPSTR, comp, CAIRN_IME_WCHAR_CAP);
          {
            LONG pos = h->himc
                           ? ImmGetCompositionStringW(h->himc, GCS_CURSORPOS, nullptr, 0)
                           : -1;
            if (pos >= 0 && pos <= comp_len) {
              cursor = static_cast<int32_t>(pos);
            } else {
              cursor = comp_len;
            }
          }
        }
        h->composing = 1;
        h->preedit_utf16_len = comp_len;
        if (comp_len > 0) {
          memcpy(h->preedit, comp, sizeof(wchar_t) * static_cast<size_t>(comp_len));
        }
        h->preedit[comp_len] = 0;
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_UPDATE,
            cairn_ime_path_source(h),
            comp_len > 0 ? comp : nullptr,
            comp_len,
            cursor,
            0,
            1);
      }
      if (flags & GCS_RESULTSTR) {
        wchar_t result[CAIRN_IME_WCHAR_CAP];
        int32_t result_len = 0;
        if (h->test_payload_active) {
          result_len = h->test_result_len;
          if (result_len > CAIRN_IME_WCHAR_CAP - 1) {
            result_len = CAIRN_IME_WCHAR_CAP - 1;
          }
          if (result_len > 0) {
            memcpy(
                result,
                h->test_result,
                sizeof(wchar_t) * static_cast<size_t>(result_len));
          }
          result[result_len] = 0;
        } else {
          result_len = cairn_ime_get_composition_string(
              h, GCS_RESULTSTR, result, CAIRN_IME_WCHAR_CAP);
        }
        h->composing = 0;
        h->preedit_utf16_len = 0;
        h->preedit[0] = 0;
        h->pending_high_surrogate = 0;
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_COMMIT,
            cairn_ime_path_source(h),
            result_len > 0 ? result : nullptr,
            result_len,
            result_len,
            0,
            0);
        cairn_ime_clear_candidate(h);
      }
      if (flags == 0) {
        cairn_ime_push_event(
            h,
            CAIRN_IME_EV_UPDATE,
            cairn_ime_path_source(h),
            h->preedit_utf16_len > 0 ? h->preedit : nullptr,
            h->preedit_utf16_len,
            0,
            0,
            1);
      }
      h->test_payload_active = 0;
      *handled = 1;
      return 0;
    }
    case WM_IME_ENDCOMPOSITION: {
      h->wm_ime_end_count += 1;
      cairn_ime_clear_staged(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_CANCEL,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      *handled = 1;
      return 0;
    }
    case WM_IME_CHAR: {
      h->wm_ime_char_count += 1;
      cairn_ime_handle_char_code(h, static_cast<int32_t>(wparam & 0xFFFFu));
      *handled = 1;
      return 0;
    }
    case WM_SETFOCUS: {
      h->wm_focus_count += 1;
      h->focused = 1;
      cairn_ime_acquire_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_FOCUS,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_KILLFOCUS: {
      h->wm_blur_count += 1;
      h->focused = 0;
      cairn_ime_clear_staged(h);
      cairn_ime_release_himc(h);
      cairn_ime_push_event(
          h,
          CAIRN_IME_EV_BLUR,
          cairn_ime_path_source(h),
          nullptr,
          0,
          0,
          0,
          0);
      return 0;
    }
    case WM_DPICHANGED: {
      int32_t new_dpi = static_cast<int32_t>(HIWORD(wparam));
      if (new_dpi > 0) {
        h->dpi = new_dpi;
      }
      return 0;
    }
    case WM_MOVE:
    case WM_SIZE:
      return 0;
    default:
      return 0;
  }
}

static LRESULT CALLBACK cairn_ime_attached_wndproc(
    HWND hwnd,
    UINT msg,
    WPARAM wparam,
    LPARAM lparam) {
  CairnImeHost *h;
  WNDPROC old = nullptr;
  int32_t handled = 0;
  LRESULT result = 0;
  h = cairn_ime_find_attached(hwnd, &old);
  if (h && !h->destroyed) {
    result = cairn_ime_attached_process(h, hwnd, msg, wparam, lparam, &handled);
    if (handled) {
      return result;
    }
  }
  if (msg == WM_NCDESTROY && h) {
    cairn_ime_detach_subclass(h);
  }
  if (old) {
    return CallWindowProcW(old, hwnd, msg, wparam, lparam);
  }
  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

static int32_t cairn_ime_system_dpi(void) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef UINT(WINAPI *GetDpiForSystemFn)(void);
    GetDpiForSystemFn fn = reinterpret_cast<GetDpiForSystemFn>(
        reinterpret_cast<void *>(GetProcAddress(user32, "GetDpiForSystem")));
    if (fn) {
      UINT d = fn();
      if (d >= 48 && d <= 1000) {
        return static_cast<int32_t>(d);
      }
    }
  }
  {
    HDC dc = GetDC(nullptr);
    if (dc) {
      int d = GetDeviceCaps(dc, LOGPIXELSX);
      ReleaseDC(nullptr, dc);
      if (d > 0) {
        return static_cast<int32_t>(d);
      }
    }
  }
  return 96;
}

static int32_t cairn_ime_dpi_for_window(HWND hwnd) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef UINT(WINAPI *GetDpiForWindowFn)(HWND);
    GetDpiForWindowFn fn = reinterpret_cast<GetDpiForWindowFn>(
        reinterpret_cast<void *>(GetProcAddress(user32, "GetDpiForWindow")));
    if (fn) {
      UINT d = fn(hwnd);
      if (d >= 48 && d <= 1000) {
        return static_cast<int32_t>(d);
      }
    }
  }
  return cairn_ime_system_dpi();
}

static int32_t cairn_ime_init_dpi_awareness(void) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef BOOL(WINAPI *SetProcessDpiAwarenessContextFn)(HANDLE);
    SetProcessDpiAwarenessContextFn set_ctx =
        reinterpret_cast<SetProcessDpiAwarenessContextFn>(
            reinterpret_cast<void *>(GetProcAddress(user32, "SetProcessDpiAwarenessContext")));
    if (set_ctx) {
      if (set_ctx(reinterpret_cast<HANDLE>(static_cast<intptr_t>(-4)))) {
        return 1;
      }
      if (GetLastError() == ERROR_ACCESS_DENIED) {
        return 1;
      }
    }
    {
      typedef BOOL(WINAPI *SetProcessDPIAwareFn)(void);
      SetProcessDPIAwareFn set_aware =
          reinterpret_cast<SetProcessDPIAwareFn>(
              reinterpret_cast<void *>(GetProcAddress(user32, "SetProcessDPIAware")));
      if (set_aware) {
        if (set_aware()) {
          return 1;
        }
        if (GetLastError() == ERROR_ACCESS_DENIED) {
          return 1;
        }
      }
    }
  }
  return 0;
}

static int32_t cairn_ime_register_class(HINSTANCE instance) {
  WNDCLASSEXW wc;
  AcquireSRWLockExclusive(&g_class_register_lock);
  if (InterlockedCompareExchange(&g_class_registered, 1, 1) == 1) {
    ReleaseSRWLockExclusive(&g_class_register_lock);
    return 1;
  }
  memset(&wc, 0, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = cairn_ime_wndproc;
  wc.hInstance = instance;
  wc.hCursor = LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_ARROW));
  wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH));
  wc.lpszClassName = L"CairnImeHostWindow";
  if (!RegisterClassExW(&wc)) {
    if (GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
      cairn_ime_set_error(
          CAIRN_IME_STAGE_REGISTER_CLASS, static_cast<int32_t>(GetLastError()));
      ReleaseSRWLockExclusive(&g_class_register_lock);
      return 0;
    }
  }
  InterlockedExchange(&g_class_registered, 1);
  ReleaseSRWLockExclusive(&g_class_register_lock);
  return 1;
}

static int32_t cairn_ime_apply_candidate(
    CairnImeHost *h,
    double x_dip,
    double y_dip,
    double w_dip,
    double h_dip,
    int32_t space,
    int32_t dpi_override,
    int32_t *out_dpi) {
  int32_t dpi;
  double px_x;
  double px_y;
  double px_w;
  double px_h;
  POINT origin;
  BOOL origin_ok;
  int32_t owned_himc;
  COMPOSITIONFORM comp_form;
  CANDIDATEFORM cand_form;
  BOOL comp_ok;
  BOOL cand_ok;
  double client_x;
  double client_y;
  double client_w;
  double client_h;
  double screen_x;
  double screen_y;
  double screen_w;
  double screen_h;
  int32_t apply_space;
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (space != CAIRN_IME_SPACE_CLIENT && space != CAIRN_IME_SPACE_SCREEN) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  if (!cairn_ime_double_ok(x_dip) || !cairn_ime_double_ok(y_dip) ||
      !cairn_ime_double_ok(w_dip) || !cairn_ime_double_ok(h_dip) ||
      w_dip < 0.0 || h_dip < 0.0) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  dpi = dpi_override > 0 ? dpi_override : (h->dpi > 0 ? h->dpi : 96);
  // The DIP -> physical pixel conversion happens exactly once here.
  px_x = cairn_ime_dip_to_px_once(x_dip, dpi);
  px_y = cairn_ime_dip_to_px_once(y_dip, dpi);
  px_w = cairn_ime_dip_to_px_once(w_dip, dpi);
  px_h = cairn_ime_dip_to_px_once(h_dip, dpi);
  origin.x = 0;
  origin.y = 0;
  origin_ok = ClientToScreen(h->hwnd, &origin);
  if (!origin_ok) {
    cairn_ime_set_error(CAIRN_IME_STAGE_CONVERT, static_cast<int32_t>(GetLastError()));
    return 0;
  }
  if (space == CAIRN_IME_SPACE_CLIENT) {
    client_x = px_x;
    client_y = px_y;
    client_w = px_w;
    client_h = px_h;
    // Screen rectangle adds the client origin in pixels; no second DPI scale.
    screen_x = static_cast<double>(origin.x) + px_x;
    screen_y = static_cast<double>(origin.y) + px_y;
    screen_w = px_w;
    screen_h = px_h;
    apply_space = 1;
  } else {
    screen_x = px_x;
    screen_y = px_y;
    screen_w = px_w;
    screen_h = px_h;
    // Screen rectangle is translated back to client pixels once, unscaled.
    client_x = px_x - static_cast<double>(origin.x);
    client_y = px_y - static_cast<double>(origin.y);
    client_w = px_w;
    client_h = px_h;
    apply_space = 2;
  }
  owned_himc = h->himc == nullptr;
  if (!cairn_ime_acquire_himc(h)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_IMM_CONTEXT, h->last_imm_error);
    return 0;
  }
  // One coordinate basis for both IMM structures: client-area physical pixels.
  // The screen-space input was translated above without rescaling, and the DIP
  // value was scaled exactly once, so both structures receive the same client
  // pixel point. The composition window always uses CFS_POINT (client), the
  // candidate window always uses CFS_CANDIDATEPOS (never mixed with the
  // composition style, and never fed the screen rectangle).
  memset(&comp_form, 0, sizeof(comp_form));
  memset(&cand_form, 0, sizeof(cand_form));
  comp_form.dwStyle = CFS_POINT;
  comp_form.ptCurrentPos.x = cairn_ime_round_long(client_x);
  comp_form.ptCurrentPos.y = cairn_ime_round_long(client_y);
  // Capture the structure that is really handed to the API (for assertion).
  h->comp_form_called = 1;
  h->comp_form_style = static_cast<int32_t>(comp_form.dwStyle);
  h->comp_form_x = static_cast<int32_t>(comp_form.ptCurrentPos.x);
  h->comp_form_y = static_cast<int32_t>(comp_form.ptCurrentPos.y);
  SetLastError(0);
  comp_ok = ImmSetCompositionWindow(h->himc, &comp_form);
  h->comp_form_ret = comp_ok ? 1 : 0;
  if (comp_ok) {
    h->imm_set_composition_ok += 1;
  } else {
    h->imm_set_composition_fail += 1;
    h->imm_set_composition_last_error = static_cast<int32_t>(GetLastError());
    h->last_imm_error = h->imm_set_composition_last_error;
  }
  cand_form.dwIndex = 0;
  cand_form.dwStyle = CFS_CANDIDATEPOS;
  cand_form.ptCurrentPos.x = cairn_ime_round_long(client_x);
  cand_form.ptCurrentPos.y = cairn_ime_round_long(client_y);
  cand_form.rcArea.left = 0;
  cand_form.rcArea.top = 0;
  cand_form.rcArea.right = 0;
  cand_form.rcArea.bottom = 0;
  h->cand_form_called = 1;
  h->cand_form_style = static_cast<int32_t>(cand_form.dwStyle);
  h->cand_form_x = static_cast<int32_t>(cand_form.ptCurrentPos.x);
  h->cand_form_y = static_cast<int32_t>(cand_form.ptCurrentPos.y);
  h->cand_form_index = static_cast<int32_t>(cand_form.dwIndex);
  SetLastError(0);
  cand_ok = ImmSetCandidateWindow(h->himc, &cand_form);
  h->cand_form_ret = cand_ok ? 1 : 0;
  if (cand_ok) {
    h->imm_set_candidate_ok += 1;
  } else {
    h->imm_set_candidate_fail += 1;
    h->imm_set_candidate_last_error = static_cast<int32_t>(GetLastError());
    h->last_imm_error = h->imm_set_candidate_last_error;
  }
  if (owned_himc) {
    int32_t rel_ok = cairn_ime_release_himc(h);
    if (!rel_ok && comp_ok && cand_ok) {
      cairn_ime_set_error(CAIRN_IME_STAGE_IMM_CONTEXT, h->last_imm_error);
      return 0;
    }
  }
  if (!comp_ok) {
    cairn_ime_set_error(CAIRN_IME_STAGE_COMPOSITION_APPLY, h->last_imm_error);
    return 0;
  }
  if (!cand_ok) {
    cairn_ime_set_error(CAIRN_IME_STAGE_CANDIDATE_APPLY, h->last_imm_error);
    return 0;
  }
  h->has_candidate = 1;
  h->candidate_space = space;
  h->candidate_converted = 1;
  h->candidate_apply_space = apply_space;
  h->candidate_apply_dpi = dpi;
  h->candidate_dip_x = x_dip;
  h->candidate_dip_y = y_dip;
  h->candidate_dip_w = w_dip;
  h->candidate_dip_h = h_dip;
  h->candidate_client_x = client_x;
  h->candidate_client_y = client_y;
  h->candidate_client_w = client_w;
  h->candidate_client_h = client_h;
  h->candidate_screen_x = screen_x;
  h->candidate_screen_y = screen_y;
  h->candidate_screen_w = screen_w;
  h->candidate_screen_h = screen_h;
  h->client_origin_valid = 1;
  h->client_origin_x = static_cast<double>(origin.x);
  h->client_origin_y = static_cast<double>(origin.y);
  if (out_dpi) {
    *out_dpi = dpi;
  }
  if (h->visible) {
    InvalidateRect(h->hwnd, nullptr, FALSE);
  }
  return 1;
}

static int32_t cairn_ime_destroy_host_window(CairnImeHost *h) {
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!h->owns_window) {
    cairn_ime_detach_subclass(h);
    h->destroyed = 1;
    h->hwnd = nullptr;
    return 1;
  }
  if (!DestroyWindow(h->hwnd)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_DESTROY, static_cast<int32_t>(GetLastError()));
    return 0;
  }
  h->hwnd = nullptr;
  cairn_ime_live_dec(&g_live_windows);
  return 1;
}

static int32_t cairn_ime_user_object_visible(HANDLE obj) {
  USEROBJECTFLAGS flags;
  DWORD needed = 0;
  if (!obj) {
    return -1;
  }
  memset(&flags, 0, sizeof(flags));
  if (!GetUserObjectInformationW(
          obj, UOI_FLAGS, &flags, sizeof(flags), &needed)) {
    return -1;
  }
  return (flags.dwFlags & WSF_VISIBLE) ? 1 : 0;
}

// Records identity, input locale, desktop/session and default-IME-window data
// for the window on its creating thread.
static void cairn_ime_collect_diagnostics(CairnImeHost *h) {
  DWORD wtid = 0;
  wchar_t cls[64];
  int n = 0;
  HKL hkl;
  HWND ime_wnd;
  HDESK in_desktop;
  DWORD session = 0;
  if (!h || !h->hwnd) {
    return;
  }
  wtid = GetWindowThreadProcessId(h->hwnd, nullptr);
  h->window_thread_id = static_cast<int32_t>(wtid);
  h->calling_thread_id = static_cast<int32_t>(GetCurrentThreadId());
  h->same_thread = (wtid != 0 && wtid == GetCurrentThreadId()) ? 1 : 0;
  h->is_window_ok = IsWindow(h->hwnd) ? 1 : 0;
  cls[0] = 0;
  n = GetClassNameW(h->hwnd, cls, 64);
  h->class_name_ok = (n == 18 && wcscmp(cls, L"CairnImeHostWindow") == 0) ? 1 : 0;
  h->desktop_visible =
      cairn_ime_user_object_visible(GetThreadDesktop(GetCurrentThreadId()));
  h->winsta_visible = cairn_ime_user_object_visible(GetProcessWindowStation());
  SetLastError(0);
  in_desktop = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
  h->input_desktop_ok = in_desktop ? 1 : 0;
  if (in_desktop) {
    CloseDesktop(in_desktop);
  }
  if (ProcessIdToSessionId(GetCurrentProcessId(), &session)) {
    h->session_id = static_cast<int32_t>(session);
  } else {
    h->session_id = -1;
  }
  h->remote_session = GetSystemMetrics(SM_REMOTESESSION) ? 1 : 0;
  h->user_lcid = static_cast<int32_t>(GetUserDefaultLCID());
  h->system_lcid = static_cast<int32_t>(GetSystemDefaultLCID());
  h->user_uilang = static_cast<int32_t>(GetUserDefaultUILanguage());
  hkl = GetKeyboardLayout(0);
  h->keyboard_layout_lo =
      static_cast<int32_t>(reinterpret_cast<uintptr_t>(hkl) & 0xFFFFFFFFu);
  h->layout_langid =
      static_cast<int32_t>(reinterpret_cast<uintptr_t>(hkl) & 0xFFFFu);
  h->layout_primary_lang =
      static_cast<int32_t>(PRIMARYLANGID(h->layout_langid));
  SetLastError(0);
  h->imm_is_ime_ret = ImmIsIME(hkl) ? 1 : 0;
  h->imm_is_ime_error = static_cast<int32_t>(GetLastError());
  SetLastError(0);
  ime_wnd = ImmGetDefaultIMEWnd(h->hwnd);
  h->default_ime_wnd = static_cast<int32_t>(reinterpret_cast<intptr_t>(ime_wnd));
  h->default_ime_wnd_is_window = (ime_wnd && IsWindow(ime_wnd)) ? 1 : 0;
  h->default_ime_wnd_error = static_cast<int32_t>(GetLastError());
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_last_error_stage(void) {
  return g_last_stage;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_last_error_code(void) {
  return g_last_code;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_create(
    moonbit_bytes_t title,
    int32_t title_len,
    double width_dip,
    double height_dip,
    int32_t visible,
    int32_t prefer_tsf,
    int32_t force_backend,
    int32_t allow_private) {
  CairnImeHost *h;
  HINSTANCE instance;
  wchar_t title_w[512];
  int32_t title_w_len = 0;
  int32_t sys_dpi;
  int32_t width_px;
  int32_t height_px;
  RECT client;
  int32_t tsf_stage = 0;
  int32_t tsf_code = 0;
  int32_t dpi_aware = 0;
  int32_t probe[12];
  cairn_ime_clear_error();
  if (force_backend < CAIRN_IME_FORCE_AUTO || force_backend > CAIRN_IME_FORCE_IMM32) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  if (!cairn_ime_double_ok(width_dip) || !cairn_ime_double_ok(height_dip) ||
      width_dip <= 0.0 || height_dip <= 0.0) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  if (!cairn_ime_utf8_to_wide(
          title, title_len, title_w, 512, &title_w_len)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_DECODE_TITLE, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  dpi_aware = cairn_ime_init_dpi_awareness();
  h = static_cast<CairnImeHost *>(calloc(1, sizeof(CairnImeHost)));
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_ALLOCATE, static_cast<int32_t>(E_OUTOFMEMORY));
    return 0;
  }
  h->magic = CAIRN_IME_MAGIC;
  instance = GetModuleHandleW(nullptr);
  h->instance = instance;
  h->owns_window = 1;
  h->visible = visible ? 1 : 0;
  h->prefer_tsf = prefer_tsf ? 1 : 0;
  h->force_backend = force_backend;
  h->dpi = cairn_ime_system_dpi();
  // Private-context policy is fixed before the window/context are created so
  // tests never mutate it after creation and then claim lifetime zero tries.
  h->himc_private_allowed = allow_private ? 1 : 0;
  h->dpi_awareness_result = dpi_aware;
  // Initialisation order bitmask: 1 DPI awareness, 2 class registered,
  // 4 window created, 8 diagnostics collected, 16 control probe ran,
  // 32 backend/path selected, 64 input context acquired and released.
  h->init_order_mask = dpi_aware ? 1 : 0;
  cairn_ime_live_inc(&g_live_hosts);
  if (!cairn_ime_register_class(instance)) {
    h->magic = 0;
    cairn_ime_live_dec(&g_live_hosts);
    free(h);
    return 0;
  }
  h->class_registered_ok = 1;
  h->init_order_mask |= 2;
  sys_dpi = h->dpi > 0 ? h->dpi : 96;
  width_px = cairn_ime_round_long(cairn_ime_dip_to_px_once(width_dip, sys_dpi));
  height_px = cairn_ime_round_long(cairn_ime_dip_to_px_once(height_dip, sys_dpi));
  if (width_px < 1) {
    width_px = 1;
  }
  if (height_px < 1) {
    height_px = 1;
  }
  h->width_px = width_px;
  h->height_px = height_px;
  h->hwnd = CreateWindowExW(
      0,
      L"CairnImeHostWindow",
      title_w_len > 0 ? title_w : L"Cairn UI IME Host",
      WS_OVERLAPPEDWINDOW,
      CW_USEDEFAULT,
      CW_USEDEFAULT,
      width_px,
      height_px,
      nullptr,
      nullptr,
      instance,
      h);
  if (!h->hwnd) {
    cairn_ime_set_error(CAIRN_IME_STAGE_CREATE_WINDOW, static_cast<int32_t>(GetLastError()));
    h->magic = 0;
    cairn_ime_live_dec(&g_live_hosts);
    free(h);
    return 0;
  }
  cairn_ime_live_inc(&g_live_windows);
  h->init_order_mask |= 4;
  if (GetClientRect(h->hwnd, &client)) {
    h->width_px = client.right - client.left;
    h->height_px = client.bottom - client.top;
  }
  {
    int32_t wdpi = cairn_ime_dpi_for_window(h->hwnd);
    if (wdpi > 0) {
      h->dpi = wdpi;
    }
  }
  // Identity / locale / desktop diagnostics on the creating thread, then the
  // default-HIMC probe of this host window and of a separate minimal
  // same-thread control window, all before any backend is touched.
  cairn_ime_collect_diagnostics(h);
  h->init_order_mask |= 8;
  cairn_ime_probe_default_himc(
      h->hwnd,
      &h->host_himc_before_tsf,
      &h->host_himc_before_tsf_error,
      &h->host_himc_before_tsf_release_ok);
  memset(probe, 0, sizeof(probe));
  cairn_ime_run_control_probe(probe);
  h->ctrl_probe_ran = 1;
  h->init_order_mask |= 16;
  h->ctrl_created = probe[0];
  h->ctrl_create_error = probe[1];
  h->ctrl_is_window = probe[2];
  h->ctrl_same_thread = probe[3];
  h->ctrl_himc_nonnull = probe[4];
  h->ctrl_himc_error = probe[5];
  h->ctrl_release_ok = probe[6];
  h->ctrl_private_attempted = probe[7];
  h->ctrl_private_ok = probe[8];
  h->ctrl_private_error = probe[9];
  h->ctrl_destroyed = probe[10];
  if (force_backend == CAIRN_IME_FORCE_IMM32) {
    h->auto_select_reason = CAIRN_IME_AUTO_IMM32_ONLY;
    h->actual_path = CAIRN_IME_PATH_IMM32;
  } else if (force_backend == CAIRN_IME_FORCE_TSF) {
    tsf_stage = cairn_ime_init_tsf(h, &tsf_code);
    if (tsf_stage == 0) {
      cairn_ime_probe_default_himc(
          h->hwnd,
          &h->host_himc_after_tsf,
          &h->host_himc_after_tsf_error,
          &h->host_himc_after_tsf_release_ok);
      h->host_himc_after_tsf_probed = 1;
      h->host_himc_changed_by_tsf =
          (h->host_himc_before_tsf != h->host_himc_after_tsf) ? 1 : 0;
      // A live thread manager is not an input pipeline: this host implements
      // no ITfTextStoreACP / TIP document, so no text store, no composition
      // event and no TSF candidate positioning can arrive. Forced TSF is
      // therefore reported as unsupported instead of borrowing IMM32.
      h->tsf_text_store_available = 0;
      h->tsf_composition_events = 0;
      h->tsf_candidate_positioning = 0;
      tsf_stage = CAIRN_IME_STAGE_TSF_TEXTSTORE;
      tsf_code = CAIRN_IME_CODE_TSF_NO_TEXT_STORE;
    }
    cairn_ime_set_error(tsf_stage, tsf_code);
    cairn_ime_release_himc_ownership(h);
    cairn_ime_destroy_tsf(h);
    cairn_ime_destroy_host_window(h);
    h->magic = 0;
    cairn_ime_live_dec(&g_live_hosts);
    free(h);
    return 0;
  } else {
    // auto: only select a path that can really complete a composition.
    if (prefer_tsf) {
      tsf_stage = cairn_ime_init_tsf(h, &tsf_code);
      if (tsf_stage == 0) {
        cairn_ime_probe_default_himc(
            h->hwnd,
            &h->host_himc_after_tsf,
            &h->host_himc_after_tsf_error,
            &h->host_himc_after_tsf_release_ok);
        h->host_himc_after_tsf_probed = 1;
        h->host_himc_changed_by_tsf =
            (h->host_himc_before_tsf != h->host_himc_after_tsf) ? 1 : 0;
        h->tsf_text_store_available = 0;
        h->tsf_composition_events = 0;
        h->tsf_candidate_positioning = 0;
        cairn_ime_destroy_tsf(h);
        h->imm32_fallback_used = 1;
        h->auto_select_reason = CAIRN_IME_AUTO_TSF_NOT_COMPOSABLE;
      } else {
        cairn_ime_destroy_tsf(h);
        h->imm32_fallback_used = 1;
        h->auto_select_reason = CAIRN_IME_AUTO_TSF_UNAVAILABLE;
      }
      h->actual_path = CAIRN_IME_PATH_IMM32;
    } else {
      h->auto_select_reason = CAIRN_IME_AUTO_IMM32_ONLY;
      h->actual_path = CAIRN_IME_PATH_IMM32;
    }
  }
  // Establish the input context the selected path needs (borrow, or create one
  // private context when the session provides none) and release it again, so
  // the host starts without holding a context and the result is recorded.
  h->init_order_mask |= 32;
  if (cairn_ime_acquire_himc(h)) {
    h->imm32_composable = 1;
    cairn_ime_release_himc(h);
  } else {
    h->imm32_composable = 0;
  }
  h->init_order_mask |= 64;
  if (h->visible) {
    ShowWindow(h->hwnd, SW_SHOW);
    UpdateWindow(h->hwnd);
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(h));
}

/* Attaches an IME host to an existing application window (worksheet HWND).
 * The host subclasses the window to observe WM_IME_* messages while the
 * application owns the window and its normal message dispatch. */
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_create_attached(
    uint64_t hwnd_u64,
    int32_t prefer_tsf,
    int32_t force_backend,
    int32_t allow_private) {
  CairnImeHost *h;
  HWND hwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(hwnd_u64));
  int32_t tsf_stage = 0;
  int32_t tsf_code = 0;
  int32_t dpi_aware = 0;
  RECT client;
  cairn_ime_clear_error();
  if (!hwnd || !IsWindow(hwnd)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_CREATE_WINDOW, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (force_backend < CAIRN_IME_FORCE_AUTO || force_backend > CAIRN_IME_FORCE_IMM32) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  dpi_aware = cairn_ime_init_dpi_awareness();
  h = static_cast<CairnImeHost *>(calloc(1, sizeof(CairnImeHost)));
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_ALLOCATE, static_cast<int32_t>(E_OUTOFMEMORY));
    return 0;
  }
  h->magic = CAIRN_IME_MAGIC;
  h->instance = GetModuleHandleW(nullptr);
  h->owns_window = 0;
  h->visible = 1;
  h->prefer_tsf = prefer_tsf ? 1 : 0;
  h->force_backend = force_backend;
  h->hwnd = hwnd;
  h->himc_private_allowed = allow_private ? 1 : 0;
  h->dpi_awareness_result = dpi_aware;
  h->init_order_mask = (dpi_aware ? 1 : 0) | 2 | 4;
  cairn_ime_live_inc(&g_live_hosts);
  h->dpi = cairn_ime_dpi_for_window(hwnd);
  if (h->dpi <= 0) {
    h->dpi = cairn_ime_system_dpi();
  }
  if (GetClientRect(hwnd, &client)) {
    h->width_px = client.right - client.left;
    h->height_px = client.bottom - client.top;
  }
  cairn_ime_collect_diagnostics(h);
  h->init_order_mask |= 8;
  cairn_ime_probe_default_himc(
      h->hwnd,
      &h->host_himc_before_tsf,
      &h->host_himc_before_tsf_error,
      &h->host_himc_before_tsf_release_ok);
  {
    int32_t probe[12];
    memset(probe, 0, sizeof(probe));
    cairn_ime_run_control_probe(probe);
    h->ctrl_probe_ran = 1;
    h->init_order_mask |= 16;
    h->ctrl_created = probe[0];
    h->ctrl_create_error = probe[1];
    h->ctrl_is_window = probe[2];
    h->ctrl_same_thread = probe[3];
    h->ctrl_himc_nonnull = probe[4];
    h->ctrl_himc_error = probe[5];
    h->ctrl_release_ok = probe[6];
    h->ctrl_private_attempted = probe[7];
    h->ctrl_private_ok = probe[8];
    h->ctrl_private_error = probe[9];
    h->ctrl_destroyed = probe[10];
  }
  if (force_backend == CAIRN_IME_FORCE_IMM32) {
    h->auto_select_reason = CAIRN_IME_AUTO_IMM32_ONLY;
    h->actual_path = CAIRN_IME_PATH_IMM32;
  } else if (force_backend == CAIRN_IME_FORCE_TSF) {
    tsf_stage = cairn_ime_init_tsf(h, &tsf_code);
    if (tsf_stage == 0) {
      cairn_ime_probe_default_himc(
          h->hwnd,
          &h->host_himc_after_tsf,
          &h->host_himc_after_tsf_error,
          &h->host_himc_after_tsf_release_ok);
      h->host_himc_after_tsf_probed = 1;
      h->host_himc_changed_by_tsf =
          (h->host_himc_before_tsf != h->host_himc_after_tsf) ? 1 : 0;
      tsf_stage = CAIRN_IME_STAGE_TSF_TEXTSTORE;
      tsf_code = CAIRN_IME_CODE_TSF_NO_TEXT_STORE;
    }
    cairn_ime_set_error(tsf_stage, tsf_code);
    cairn_ime_release_himc_ownership(h);
    cairn_ime_destroy_tsf(h);
    h->magic = 0;
    cairn_ime_live_dec(&g_live_hosts);
    free(h);
    return 0;
  } else {
    if (prefer_tsf) {
      /* Attached production host: it has no TSF text store, and activating
       * then deactivating a TSF thread manager on the application's UI thread
       * would disable TSF-only input methods (e.g. Microsoft Pinyin) for that
       * window. Leave the thread's TSF state untouched and let Windows route
       * IME input through the standard IMM32 compatibility messages. */
      h->imm32_fallback_used = 1;
      h->auto_select_reason = CAIRN_IME_AUTO_TSF_NOT_COMPOSABLE;
      h->actual_path = CAIRN_IME_PATH_IMM32;
    } else {
      h->auto_select_reason = CAIRN_IME_AUTO_IMM32_ONLY;
      h->actual_path = CAIRN_IME_PATH_IMM32;
    }
  }
  h->init_order_mask |= 32;
  if (cairn_ime_acquire_himc(h)) {
    h->imm32_composable = 1;
    cairn_ime_release_himc(h);
  } else {
    h->imm32_composable = 0;
  }
  h->init_order_mask |= 64;
  if (!cairn_ime_attach_subclass(h, hwnd)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    cairn_ime_release_himc_ownership(h);
    cairn_ime_destroy_tsf(h);
    h->magic = 0;
    cairn_ime_live_dec(&g_live_hosts);
    free(h);
    return 0;
  }
  return static_cast<uint64_t>(reinterpret_cast<uintptr_t>(h));
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_hwnd(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->hwnd ? static_cast<uint64_t>(reinterpret_cast<uintptr_t>(h->hwnd)) : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_actual_path(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h ? h->actual_path : CAIRN_IME_PATH_NONE;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_dpi(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h ? h->dpi : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_is_destroyed(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h ? h->destroyed : 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_candidate(
    uint64_t handle,
    double x_dip,
    double y_dip,
    double w_dip,
    double h_dip,
    int32_t space,
    int32_t dpi_override) {
  CairnImeHost *h = cairn_ime_get(handle);
  cairn_ime_clear_error();
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  return cairn_ime_apply_candidate(
      h, x_dip, y_dip, w_dip, h_dip, space, dpi_override, nullptr);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_focus(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(h->hwnd, WM_SETFOCUS, 0, 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_blur(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(h->hwnd, WM_KILLFOCUS, 0, 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_start(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(h->hwnd, WM_IME_STARTCOMPOSITION, 0, 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_update(
    uint64_t handle,
    moonbit_bytes_t text,
    int32_t text_len,
    int32_t cursor_utf16) {
  CairnImeHost *h = cairn_ime_get(handle);
  int32_t wlen = 0;
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!cairn_ime_utf8_to_wide(
          text, text_len, h->test_comp, CAIRN_IME_WCHAR_CAP, &wlen)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  h->test_comp_len = wlen;
  h->test_comp_cursor = cursor_utf16;
  h->test_payload_active = 1;
  SendMessageW(
      h->hwnd,
      WM_IME_COMPOSITION,
      0,
      static_cast<LPARAM>(GCS_COMPSTR | GCS_CURSORPOS));
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_commit(
    uint64_t handle,
    moonbit_bytes_t text,
    int32_t text_len) {
  CairnImeHost *h = cairn_ime_get(handle);
  int32_t wlen = 0;
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!cairn_ime_utf8_to_wide(
          text, text_len, h->test_result, CAIRN_IME_WCHAR_CAP, &wlen)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  h->test_result_len = wlen;
  h->test_payload_active = 1;
  SendMessageW(
      h->hwnd, WM_IME_COMPOSITION, 0, static_cast<LPARAM>(GCS_RESULTSTR));
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_cancel(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(h->hwnd, WM_IME_ENDCOMPOSITION, 0, 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_char(
    uint64_t handle,
    int32_t code_utf16,
    int32_t ime_char) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(
      h->hwnd,
      ime_char ? WM_IME_CHAR : WM_CHAR,
      static_cast<WPARAM>(code_utf16 & 0xFFFF),
      0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_key(
    uint64_t handle,
    int32_t vk) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  SendMessageW(h->hwnd, WM_KEYDOWN, static_cast<WPARAM>(vk), 0);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_move_window(
    uint64_t handle,
    int32_t x_px,
    int32_t y_px) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!SetWindowPos(
          h->hwnd,
          nullptr,
          x_px,
          y_px,
          0,
          0,
          SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)) {
    cairn_ime_set_error(CAIRN_IME_STAGE_MOVE_WINDOW, static_cast<int32_t>(GetLastError()));
    return 0;
  }
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_dpi_change(
    uint64_t handle,
    int32_t dpi) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (dpi < 48 || dpi > 1000) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  SendMessageW(
      h->hwnd,
      WM_DPICHANGED,
      MAKEWPARAM(static_cast<WORD>(dpi), static_cast<WORD>(dpi)),
      0);
  return h->dpi == dpi ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_destroy_window(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  cairn_ime_clear_error();
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  return cairn_ime_destroy_host_window(h);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_pump(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  MSG msg;
  int32_t dispatched = 0;
  if (!h || !h->hwnd || h->destroyed) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return -1;
  }
  while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
    dispatched += 1;
    if (dispatched >= 4096) {
      break;
    }
  }
  return dispatched;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_wait_message(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !h->hwnd || h->destroyed) {
    return 0;
  }
  WaitMessage();
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_pop_event(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h) {
    return -1;
  }
  h->has_staged = 0;
  if (h->queue_count <= 0) {
    return 0;
  }
  h->staged = h->events[h->queue_head];
  h->queue_head = (h->queue_head + 1) % CAIRN_IME_EVENT_CAP;
  h->queue_count -= 1;
  h->has_staged = 1;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_kind(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.kind : -1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_source(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.source : -1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_space(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.space : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_cursor(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.cursor_utf16 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_anchor(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.anchor_utf16 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_code(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.code : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_has_candidate(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.has_candidate : 0;
}

extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_x_dip(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.cand_x_dip : 0.0;
}

extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_y_dip(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.cand_y_dip : 0.0;
}

extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_w_dip(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.cand_w_dip : 0.0;
}

extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_h_dip(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  return h && h->has_staged ? h->staged.cand_h_dip : 0.0;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_ime_host_event_text(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  int32_t len = 0;
  moonbit_bytes_t out;
  if (!h || !h->has_staged || h->staged.text_len <= 0) {
    return moonbit_make_bytes(0, 0);
  }
  len = h->staged.text_len;
  out = moonbit_make_bytes(len, 0);
  if (out) {
    memcpy(out, h->staged.text, static_cast<size_t>(len));
  }
  return out;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_stats(
    uint64_t handle,
    int32_t *out_i,
    double *out_d) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !out_i || !out_d) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  out_i[0] = h->actual_path;
  out_i[1] = h->prefer_tsf;
  out_i[2] = h->force_backend;
  out_i[3] = h->dpi;
  out_i[4] = h->width_px;
  out_i[5] = h->height_px;
  out_i[6] = h->destroyed;
  out_i[7] = h->focused;
  out_i[8] = h->composing;
  out_i[9] = h->preedit_utf16_len;
  out_i[10] = h->has_candidate;
  out_i[11] = h->candidate_space;
  out_i[12] = h->queue_count;
  out_i[13] = h->queue_dropped;
  out_i[14] = h->wm_ime_start_count;
  out_i[15] = h->wm_ime_composition_count;
  out_i[16] = h->wm_ime_end_count;
  out_i[17] = h->wm_ime_char_count;
  out_i[18] = h->wm_char_count;
  out_i[19] = h->wm_ime_setcontext_count;
  out_i[20] = h->wm_ime_notify_count;
  out_i[21] = h->wm_keydown_count;
  out_i[22] = h->wm_focus_count;
  out_i[23] = h->wm_blur_count;
  out_i[24] = h->wm_destroy_count;
  out_i[25] = h->imm_get_ok;
  out_i[26] = h->imm_get_fail;
  out_i[27] = h->imm_release_ok;
  out_i[28] = h->imm_release_fail;
  out_i[29] = h->imm_set_candidate_ok;
  out_i[30] = h->imm_set_candidate_fail;
  out_i[31] = h->imm_set_composition_ok;
  out_i[32] = h->imm_set_composition_fail;
  out_i[33] = h->himc ? 1 : 0;
  out_i[34] = h->last_imm_error;
  out_i[35] = h->tsf_create_hr;
  out_i[36] = h->tsf_activate_hr;
  out_i[37] = h->tsf_docmgr_hr;
  out_i[38] = h->tsf_context_hr;
  out_i[39] = h->tsf_advise_ok;
  out_i[40] = h->tsf_context_created;
  out_i[41] = h->tsf_released;
  out_i[42] = h->tsf_sink_focus_events;
  out_i[43] = h->candidate_converted;
  out_i[44] = h->candidate_apply_space;
  out_i[45] = h->candidate_apply_dpi;
  out_i[46] = h->client_origin_valid;
  out_i[47] = GetSystemMetrics(SM_CMONITORS);
  out_i[48] = GetSystemMetrics(SM_XVIRTUALSCREEN);
  out_i[49] = GetSystemMetrics(SM_YVIRTUALSCREEN);
  out_i[50] = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  out_i[51] = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  out_i[52] = cairn_ime_system_dpi();
  out_i[53] = h->display_text_len;
  out_i[54] = h->display_preedit_len;
  out_i[55] = h->test_payload_active;
  out_d[0] = h->candidate_dip_x;
  out_d[1] = h->candidate_dip_y;
  out_d[2] = h->candidate_dip_w;
  out_d[3] = h->candidate_dip_h;
  out_d[4] = h->candidate_client_x;
  out_d[5] = h->candidate_client_y;
  out_d[6] = h->candidate_client_w;
  out_d[7] = h->candidate_client_h;
  out_d[8] = h->candidate_screen_x;
  out_d[9] = h->candidate_screen_y;
  out_d[10] = h->candidate_screen_w;
  out_d[11] = h->candidate_screen_h;
  out_d[12] = h->client_origin_x;
  out_d[13] = h->client_origin_y;
  out_d[14] = h->candidate_apply_dpi > 0
                  ? static_cast<double>(h->candidate_apply_dpi) / 96.0
                  : 0.0;
  out_d[15] = 0.0;
  return 1;
}

// Full diagnostic record on the creating thread: identity/threads, input
// locale, desktop/session, default-IME window, per-path reports (TSF
// activation / text store / composition events / candidate positioning /
// IMM32 fallback), the HIMC acquisition/verify/restore trail and the exact
// COMPOSITIONFORM/CANDIDATEFORM contents that were passed to the system.
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_diagnostics(
    uint64_t handle,
    int32_t *out,
    int32_t n) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h || !out) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  if (n < 104) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_ARGUMENT, static_cast<int32_t>(E_INVALIDARG));
    return 0;
  }
  memset(out, 0, sizeof(int32_t) * 104);
  out[0] = h->actual_path;
  out[1] = h->window_thread_id;
  out[2] = h->calling_thread_id;
  out[3] = h->same_thread;
  out[4] = h->class_name_ok;
  out[5] = h->is_window_ok;
  out[6] = h->dpi_awareness_result;
  out[7] = h->class_registered_ok;
  out[8] = h->desktop_visible;
  out[9] = h->winsta_visible;
  out[10] = h->input_desktop_ok;
  out[11] = h->session_id;
  out[12] = h->remote_session;
  out[13] = h->user_lcid;
  out[14] = h->system_lcid;
  out[15] = h->user_uilang;
  out[16] = h->keyboard_layout_lo;
  out[17] = h->layout_langid;
  out[18] = h->layout_primary_lang;
  out[19] = h->imm_is_ime_ret;
  out[20] = h->imm_is_ime_error;
  out[21] = h->default_ime_wnd;
  out[22] = h->default_ime_wnd_is_window;
  out[23] = h->default_ime_wnd_error;
  out[24] = h->host_himc_before_tsf;
  out[25] = h->host_himc_before_tsf_error;
  out[26] = h->host_himc_before_tsf_release_ok;
  out[27] = h->host_himc_after_tsf;
  out[28] = h->host_himc_after_tsf_error;
  out[29] = h->host_himc_after_tsf_release_ok;
  out[30] = h->host_himc_after_tsf_probed;
  out[31] = h->host_himc_changed_by_tsf;
  out[32] = h->tsf_attempted;
  out[33] = h->tsf_activated;
  out[34] = h->tsf_text_store_available;
  out[35] = h->tsf_composition_events;
  out[36] = h->tsf_candidate_positioning;
  out[37] = h->imm32_fallback_used;
  out[38] = h->auto_select_reason;
  out[39] = h->imm32_composable;
  out[40] = h->himc_borrow_attempts;
  out[41] = h->himc_borrow_ok;
  out[42] = h->himc_borrow_last_error;
  out[43] = h->himc_private_attempts;
  out[44] = h->himc_private_ok;
  out[45] = h->himc_private_last_error;
  out[46] = h->himc_private_created_count;
  out[47] = h->himc_private_create_error;
  out[48] = h->himc_associate_calls;
  out[49] = h->himc_associate_ok;
  out[50] = h->himc_associate_prev_nonnull;
  out[51] = h->himc_reget_ok;
  out[52] = h->himc_reget_matched;
  out[53] = h->himc_reentrant_blocked;
  out[54] = h->himc_source;
  out[55] = h->himc_private_allowed;
  out[56] = h->himc_private_destroy_calls;
  out[57] = h->himc_private_destroy_ok;
  out[58] = h->himc_private_destroy_error;
  out[59] = h->himc_restore_calls;
  out[60] = h->himc_restore_ok;
  out[61] = h->himc_restore_prev_nonnull;
  out[62] = h->imm_get_last_error;
  out[63] = h->imm_release_last_error;
  out[64] = h->imm_set_candidate_last_error;
  out[65] = h->imm_set_composition_last_error;
  out[66] = h->himc ? 1 : 0;
  out[67] = h->ctrl_probe_ran;
  out[68] = h->ctrl_created;
  out[69] = h->ctrl_create_error;
  out[70] = h->ctrl_is_window;
  out[71] = h->ctrl_same_thread;
  out[72] = h->ctrl_himc_nonnull;
  out[73] = h->ctrl_himc_error;
  out[74] = h->ctrl_release_ok;
  out[75] = h->ctrl_private_attempted;
  out[76] = h->ctrl_private_ok;
  out[77] = h->ctrl_private_error;
  out[78] = h->ctrl_destroyed;
  out[79] = h->comp_form_called;
  out[80] = h->comp_form_style;
  out[81] = h->comp_form_x;
  out[82] = h->comp_form_y;
  out[83] = h->comp_form_ret;
  out[84] = h->cand_form_called;
  out[85] = h->cand_form_style;
  out[86] = h->cand_form_x;
  out[87] = h->cand_form_y;
  out[88] = h->cand_form_index;
  out[89] = h->cand_form_ret;
  out[90] = (h->hwnd && IsWindow(h->hwnd)) ? 1 : 0;
  out[91] = h->himc_owns_private;
  out[92] = h->himc_private_associated;
  out[93] = h->destroyed;
  out[94] = h->last_imm_error;
  out[95] = static_cast<int32_t>(reinterpret_cast<intptr_t>(h->hwnd));
  out[96] = h->himc_borrow_injected;
  out[97] = h->inject_borrow_unavailable;
  out[98] = h->himc_acquire_calls;
  out[99] = h->himc_last_acquire_ok;
  out[100] = h->init_order_mask;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_private_context_allowed(
    uint64_t handle,
    int32_t allow) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  h->himc_private_allowed = allow ? 1 : 0;
  return 1;
}

// Test hook: makes the borrow step report "no default context" so the private
// ImmCreateContext/ImmAssociateContext branch can be exercised with real API
// calls. It never fabricates a handle and does not change any system setting.
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_inject_borrow_unavailable(
    uint64_t handle,
    int32_t inject) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h) {
    cairn_ime_set_error(CAIRN_IME_STAGE_INVALID_HANDLE, ERROR_INVALID_HANDLE);
    return 0;
  }
  h->inject_borrow_unavailable = inject ? 1 : 0;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_ime_host_set_display(
    uint64_t handle,
    moonbit_bytes_t text,
    int32_t text_len,
    moonbit_bytes_t preedit,
    int32_t preedit_len) {
  CairnImeHost *h = cairn_ime_get(handle);
  int32_t wlen = 0;
  if (!h) {
    return;
  }
  if (text && text_len >= 0 &&
      cairn_ime_utf8_to_wide(
          text, text_len, h->display_text, CAIRN_IME_WCHAR_CAP, &wlen)) {
    h->display_text_len = wlen;
  }
  if (preedit && preedit_len >= 0 &&
      cairn_ime_utf8_to_wide(
          preedit, preedit_len, h->display_preedit, CAIRN_IME_WCHAR_CAP, &wlen)) {
    h->display_preedit_len = wlen;
  }
  if (h->hwnd && h->visible) {
    InvalidateRect(h->hwnd, nullptr, FALSE);
  }
}

extern "C" MOONBIT_FFI_EXPORT void cairn_ime_live_counters(int32_t *out) {
  if (!out) {
    return;
  }
  out[0] = g_live_hosts;
  out[1] = g_live_windows;
  out[2] = g_live_himc;
  out[3] = g_live_tsf_thread_mgrs;
  out[4] = g_live_tsf_doc_mgrs;
  out[5] = g_live_tsf_contexts;
  out[6] = g_live_tsf_sinks;
  out[7] = g_live_com_inits;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_ime_host_release(uint64_t handle) {
  CairnImeHost *h = cairn_ime_get(handle);
  if (!h) {
    return;
  }
  if (h->hwnd) {
    cairn_ime_destroy_host_window(h);
  }
  cairn_ime_clear_staged(h);
  cairn_ime_release_himc_ownership(h);
  cairn_ime_destroy_tsf(h);
  h->magic = 0;
  cairn_ime_live_dec(&g_live_hosts);
  free(h);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_environment_probe(int32_t *out) {
  int32_t probe[12];
  int32_t winsta;
  int32_t desktop;
  int32_t input_ok;
  int32_t input_err = 0;
  HDESK in_desktop;
  DWORD session = 0;
  if (!out) {
    return 0;
  }
  memset(out, 0, sizeof(int32_t) * 16);
  winsta = cairn_ime_user_object_visible(GetProcessWindowStation());
  desktop =
      cairn_ime_user_object_visible(GetThreadDesktop(GetCurrentThreadId()));
  SetLastError(0);
  in_desktop = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
  input_ok = in_desktop ? 1 : 0;
  if (!in_desktop) {
    input_err = static_cast<int32_t>(GetLastError());
  } else {
    CloseDesktop(in_desktop);
  }
  memset(probe, 0, sizeof(probe));
  cairn_ime_run_control_probe(probe);
  out[0] = (winsta == 1 && desktop == 1 && input_ok) ? 1 : 0;
  out[1] = winsta;
  out[2] = desktop;
  out[3] = input_ok;
  out[4] = input_err;
  out[5] = ProcessIdToSessionId(GetCurrentProcessId(), &session)
               ? static_cast<int32_t>(session)
               : -1;
  out[6] = GetSystemMetrics(SM_REMOTESESSION) ? 1 : 0;
  out[7] = probe[0];
  out[8] = probe[4];
  out[9] = probe[5];
  out[10] = probe[6];
  out[11] = probe[7];
  out[12] = probe[8];
  out[13] = probe[9];
  out[14] = probe[10];
  return 1;
}

#else /* !_WIN32 */

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_last_error_stage(void) {
  return 99;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_last_error_code(void) {
  return 120;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_create(
    moonbit_bytes_t title, int32_t title_len, double width_dip,
    double height_dip, int32_t visible, int32_t prefer_tsf,
    int32_t force_backend, int32_t allow_private) {
  (void)title; (void)title_len; (void)width_dip; (void)height_dip;
  (void)visible; (void)prefer_tsf; (void)force_backend; (void)allow_private;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_create_attached(
    uint64_t hwnd_u64, int32_t prefer_tsf, int32_t force_backend,
    int32_t allow_private) {
  (void)hwnd_u64; (void)prefer_tsf; (void)force_backend; (void)allow_private;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_ime_host_hwnd(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_actual_path(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_dpi(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_is_destroyed(uint64_t handle) { (void)handle; return 1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_candidate(
    uint64_t handle, double x, double y, double w, double h, int32_t space, int32_t dpi) {
  (void)handle; (void)x; (void)y; (void)w; (void)h; (void)space; (void)dpi; return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_focus(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_blur(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_start(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_update(
    uint64_t handle, moonbit_bytes_t text, int32_t text_len, int32_t cursor) {
  (void)handle; (void)text; (void)text_len; (void)cursor; return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_commit(
    uint64_t handle, moonbit_bytes_t text, int32_t text_len) {
  (void)handle; (void)text; (void)text_len; return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_cancel(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_char(
    uint64_t handle, int32_t code, int32_t ime) { (void)handle; (void)code; (void)ime; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_key(uint64_t handle, int32_t vk) {
  (void)handle; (void)vk; return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_move_window(
    uint64_t handle, int32_t x, int32_t y) { (void)handle; (void)x; (void)y; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_test_dpi_change(
    uint64_t handle, int32_t dpi) { (void)handle; (void)dpi; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_destroy_window(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_pump(uint64_t handle) { (void)handle; return -1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_wait_message(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_pop_event(uint64_t handle) { (void)handle; return -1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_kind(uint64_t handle) { (void)handle; return -1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_source(uint64_t handle) { (void)handle; return -1; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_space(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_cursor(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_anchor(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_code(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_event_has_candidate(uint64_t handle) { (void)handle; return 0; }
extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_x_dip(uint64_t handle) { (void)handle; return 0.0; }
extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_y_dip(uint64_t handle) { (void)handle; return 0.0; }
extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_w_dip(uint64_t handle) { (void)handle; return 0.0; }
extern "C" MOONBIT_FFI_EXPORT double cairn_ime_host_event_cand_h_dip(uint64_t handle) { (void)handle; return 0.0; }
extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_ime_host_event_text(uint64_t handle) {
  (void)handle; return moonbit_make_bytes(0, 0);
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_stats(
    uint64_t handle, int32_t *out_i, double *out_d) {
  (void)handle; (void)out_i; (void)out_d; return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_probe_control_window(int32_t *out) {
  if (out) {
    memset(out, 0, sizeof(int32_t) * 12);
    out[5] = 120;
  }
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_environment_probe(int32_t *out) {
  if (out) {
    memset(out, 0, sizeof(int32_t) * 16);
    out[5] = -1;
    out[9] = 120;
  }
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_diagnostics(
    uint64_t handle, int32_t *out, int32_t n) {
  (void)handle;
  (void)n;
  if (out) {
    memset(out, 0, sizeof(int32_t) * 100);
  }
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_private_context_allowed(
    uint64_t handle, int32_t allow) {
  (void)handle;
  (void)allow;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT int32_t cairn_ime_host_set_inject_borrow_unavailable(
    uint64_t handle, int32_t inject) {
  (void)handle;
  (void)inject;
  return 0;
}
extern "C" MOONBIT_FFI_EXPORT void cairn_ime_host_set_display(
    uint64_t handle, moonbit_bytes_t text, int32_t text_len,
    moonbit_bytes_t preedit, int32_t preedit_len) {
  (void)handle; (void)text; (void)text_len; (void)preedit; (void)preedit_len;
}
extern "C" MOONBIT_FFI_EXPORT void cairn_ime_live_counters(int32_t *out) {
  if (out) { for (int i = 0; i < 8; i++) out[i] = 0; }
}
extern "C" MOONBIT_FFI_EXPORT void cairn_ime_host_release(uint64_t handle) { (void)handle; }

#endif
