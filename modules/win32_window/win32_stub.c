/*
 * Cairn UI Win32Window native Win32 window stub.
 *
 * The C side owns the Win32 HWND and a fixed raw event ring. It never stores
 * MoonBit GC pointers; MoonBit only sees fixed-width handles/integers plus a
 * UTF-8 byte buffer borrowed for the duration of the create call.
 */

#include <stdint.h>
#include <string.h>
#include <moonbit.h>

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <windowsx.h>
#include <shellapi.h>

#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "shell32.lib")

#define CAIRN_WINDOW_CLASS_NAME L"CairnWindowWindowClass"
#define CAIRN_WINDOW_MAGIC 0x43414952u
#define CAIRN_WINDOW_QUEUE_CAPACITY 512

enum {
  STAGE_NONE = 0,
  STAGE_ALLOCATE = 1,
  STAGE_REGISTER_CLASS = 2,
  STAGE_DECODE_TITLE = 3,
  STAGE_CREATE_WINDOW = 4,
  STAGE_DPI_AWARENESS = 5,
  STAGE_DESTROY_WINDOW = 6,
  STAGE_INVALIDATE = 7,
  STAGE_INVALID_HANDLE = 8,
  STAGE_PUMP = 9,
  STAGE_WAIT_MESSAGE = 10,
  STAGE_RESIZE = 11,
  STAGE_REQUEST_CLOSE = 12,
  STAGE_MINIMIZE = 13,
  STAGE_RESTORE = 14,
};

#if defined(_MSC_VER)
static __declspec(thread) int32_t g_last_stage = STAGE_NONE;
static __declspec(thread) int32_t g_last_code = 0;
#else
static _Thread_local int32_t g_last_stage = STAGE_NONE;
static _Thread_local int32_t g_last_code = 0;
#endif

static void cairn_window_clear_error(void) {
  g_last_stage = STAGE_NONE;
  g_last_code = 0;
}

static void cairn_window_set_error(int32_t stage, int32_t code) {
  g_last_stage = stage;
  g_last_code = code;
}

typedef struct CairnWindowEvent {
  int32_t kind;
  int32_t code;
  int32_t x_px;
  int32_t y_px;
  int32_t delta_raw;
  int32_t dpi;
  int32_t modifiers;
  int32_t utf16;
  int64_t time_us;
} CairnWindowEvent;

typedef struct CairnWindowWindow {
  uint32_t magic;
  uint32_t reserved;
  HWND hwnd;
  HINSTANCE instance;
  int32_t dpi;
  int32_t width_px;
  int32_t height_px;
  int32_t close_requested;
  int32_t destroyed;
  int32_t visible;
  int32_t dropped;
  int32_t queue_head;
  int32_t queue_count;
  int32_t has_staged;
  int32_t size_move_active;
  int32_t size_move_enters;
  int32_t size_move_exits;
  int32_t wm_size_count;
  int32_t size_move_pending;
  int32_t size_move_timer_running;
  int32_t size_move_timer_ticks;
  int32_t coalesced_width_px;
  int32_t coalesced_height_px;
  void *pending_drop;
  int32_t drop_count;
  int32_t test_mods_forced;
  CairnWindowEvent staged;
  CairnWindowEvent queue[CAIRN_WINDOW_QUEUE_CAPACITY];
} CairnWindowWindow;

static CairnWindowWindow *cairn_window_get_ctx(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  if (handle_u64 == 0)
    return NULL;
  ctx = (CairnWindowWindow *)(uintptr_t)handle_u64;
  if (ctx->magic != CAIRN_WINDOW_MAGIC)
    return NULL;
  return ctx;
}

static int64_t cairn_window_now_us(void) {
  static LARGE_INTEGER freq = { 0 };
  LARGE_INTEGER counter;
  uint64_t f;
  uint64_t c;
  if (freq.QuadPart == 0)
    QueryPerformanceFrequency(&freq);
  if (freq.QuadPart <= 0)
    return (int64_t)GetTickCount64() * 1000;
  QueryPerformanceCounter(&counter);
  f = (uint64_t)freq.QuadPart;
  c = (uint64_t)counter.QuadPart;
  return (int64_t)((c / f) * 1000000ULL + ((c % f) * 1000000ULL) / f);
}

static uint32_t cairn_window_system_dpi(void) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef UINT (WINAPI *GetDpiForSystemFn)(void);
    GetDpiForSystemFn fn = (GetDpiForSystemFn)(void *)GetProcAddress(
      user32,
      "GetDpiForSystem"
    );
    if (fn) {
      UINT d = fn();
      if (d >= 48 && d <= 1000)
        return (uint32_t)d;
    }
  }
  {
    HDC dc = GetDC(NULL);
    if (dc) {
      int d = GetDeviceCaps(dc, LOGPIXELSX);
      ReleaseDC(NULL, dc);
      if (d > 0)
        return (uint32_t)d;
    }
  }
  return 96;
}

static uint32_t cairn_window_dpi_for_window(HWND hwnd) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef UINT (WINAPI *GetDpiForWindowFn)(HWND);
    GetDpiForWindowFn fn = (GetDpiForWindowFn)(void *)GetProcAddress(
      user32,
      "GetDpiForWindow"
    );
    if (fn) {
      UINT d = fn(hwnd);
      if (d >= 48 && d <= 1000)
        return (uint32_t)d;
    }
  }
  return cairn_window_system_dpi();
}

static int32_t cairn_window_init_dpi_impl(int32_t *out_code) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef BOOL (WINAPI *SetProcessDpiAwarenessContextFn)(HANDLE);
    SetProcessDpiAwarenessContextFn set_ctx =
      (SetProcessDpiAwarenessContextFn)(void *)GetProcAddress(
        user32,
        "SetProcessDpiAwarenessContext"
      );
    if (set_ctx) {
      if (set_ctx((HANDLE)(intptr_t)-4)) {
        *out_code = 0;
        return 1;
      }
      {
        DWORD err = GetLastError();
        if (err == ERROR_ACCESS_DENIED) {
          *out_code = 0;
          return 1;
        }
        *out_code = (int32_t)err;
      }
    }
    {
      typedef BOOL (WINAPI *SetProcessDPIAwareFn)(void);
      SetProcessDPIAwareFn set_aware =
        (SetProcessDPIAwareFn)(void *)GetProcAddress(
          user32,
          "SetProcessDPIAware"
        );
      if (set_aware) {
        if (set_aware()) {
          *out_code = 0;
          return 1;
        }
        {
          DWORD err = GetLastError();
          if (err == ERROR_ACCESS_DENIED) {
            *out_code = 0;
            return 1;
          }
          *out_code = (int32_t)err;
          return 0;
        }
      }
    }
  }
  *out_code = ERROR_CALL_NOT_IMPLEMENTED;
  return 0;
}

static int32_t cairn_window_dip_to_px(double dip, uint32_t dpi) {
  double scale;
  double px;
  if (!(dip > 0.0))
    return 0;
  scale = (dpi > 0 ? (double)dpi : 96.0) / 96.0;
  px = dip * scale;
  if (px >= 1000000.0)
    return 1000000;
  if (px <= 0.0)
    return 0;
  return (int32_t)(px + 0.5);
}

static BOOL cairn_window_adjust_rect(
  RECT *rect,
  DWORD style,
  DWORD exstyle,
  BOOL menu,
  UINT dpi
) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef BOOL (WINAPI *AdjustWindowRectExForDpiFn)(
      LPRECT,
      DWORD,
      BOOL,
      DWORD,
      UINT
    );
    AdjustWindowRectExForDpiFn fn =
      (AdjustWindowRectExForDpiFn)(void *)GetProcAddress(
        user32,
        "AdjustWindowRectExForDpi"
      );
    if (fn)
      return fn(rect, style, menu, exstyle, dpi);
  }
  return AdjustWindowRectEx(rect, style, menu, exstyle);
}

static void cairn_window_push_event(
  CairnWindowWindow *ctx,
  int32_t kind,
  int32_t code,
  int32_t x_px,
  int32_t y_px,
  int32_t delta_raw
) {
  int32_t index;
  CairnWindowEvent *ev;
  if (!ctx)
    return;
  if (ctx->queue_count >= CAIRN_WINDOW_QUEUE_CAPACITY) {
    ctx->dropped += 1;
    return;
  }
  index = (ctx->queue_head + ctx->queue_count) % CAIRN_WINDOW_QUEUE_CAPACITY;
  ev = &ctx->queue[index];
  ev->kind = kind;
  ev->code = code;
  ev->x_px = x_px;
  ev->y_px = y_px;
  ev->delta_raw = delta_raw;
  ev->dpi = ctx->dpi > 0 ? ctx->dpi : 96;
  ev->modifiers = 0;
  if (ctx->test_mods_forced >= 0) {
    ev->modifiers = ctx->test_mods_forced;
  } else {
    if (GetKeyState(VK_CONTROL) < 0)
      ev->modifiers |= 1;
    if (GetKeyState(VK_SHIFT) < 0)
      ev->modifiers |= 2;
    if (GetKeyState(VK_MENU) < 0)
      ev->modifiers |= 4;
  }
  ev->utf16 = 0;
  ev->time_us = cairn_window_now_us();
  ctx->queue_count += 1;
}

static void cairn_window_push_text_event(
  CairnWindowWindow *ctx,
  int32_t kind,
  int32_t code_utf16
) {
  int32_t index;
  CairnWindowEvent *ev;
  if (!ctx)
    return;
  if (ctx->queue_count >= CAIRN_WINDOW_QUEUE_CAPACITY) {
    ctx->dropped += 1;
    return;
  }
  index = (ctx->queue_head + ctx->queue_count) % CAIRN_WINDOW_QUEUE_CAPACITY;
  ev = &ctx->queue[index];
  ev->kind = kind;
  ev->code = code_utf16;
  ev->x_px = 0;
  ev->y_px = 0;
  ev->delta_raw = 0;
  ev->dpi = ctx->dpi > 0 ? ctx->dpi : 96;
  ev->modifiers = 0;
  if (ctx->test_mods_forced >= 0) {
    ev->modifiers = ctx->test_mods_forced;
  } else {
    if (GetKeyState(VK_CONTROL) < 0)
      ev->modifiers |= 1;
    if (GetKeyState(VK_SHIFT) < 0)
      ev->modifiers |= 2;
    if (GetKeyState(VK_MENU) < 0)
      ev->modifiers |= 4;
  }
  ev->utf16 = code_utf16;
  ev->time_us = cairn_window_now_us();
  ctx->queue_count += 1;
}

static LRESULT CALLBACK cairn_window_wnd_proc(
  HWND hwnd,
  UINT msg,
  WPARAM wparam,
  LPARAM lparam
) {
  CairnWindowWindow *ctx;
  if (msg == WM_NCCREATE) {
    CREATESTRUCTW *cs = (CREATESTRUCTW *)lparam;
    ctx = cs ? (CairnWindowWindow *)cs->lpCreateParams : NULL;
    if (ctx) {
      ctx->hwnd = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)ctx);
    }
    return TRUE;
  }
  ctx = (CairnWindowWindow *)(intptr_t)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
  if (!ctx)
    return DefWindowProcW(hwnd, msg, wparam, lparam);
  switch (msg) {
    case WM_ENTERSIZEMOVE:
      ctx->size_move_active = 1;
      ctx->size_move_enters += 1;
      ctx->size_move_pending = 0;
      if (!ctx->size_move_timer_running) {
        SetTimer(hwnd, 1, 16, NULL);
        ctx->size_move_timer_running = 1;
      }
      return 0;
    case WM_EXITSIZEMOVE:
      ctx->size_move_active = 0;
      ctx->size_move_exits += 1;
      ctx->size_move_pending = 0;
      if (ctx->size_move_timer_running) {
        KillTimer(hwnd, 1);
        ctx->size_move_timer_running = 0;
      }
      return 0;
    case WM_TIMER:
      if (wparam == 1 && ctx->size_move_active) {
        if (ctx->size_move_pending) {
          ctx->size_move_pending = 0;
          ctx->size_move_timer_ticks += 1;
        }
      }
      return 0;
    case WM_SIZE: {
      int32_t w = (int32_t)LOWORD(lparam);
      int32_t h = (int32_t)HIWORD(lparam);
      ctx->width_px = w;
      ctx->height_px = h;
      if (ctx->size_move_active) {
        ctx->wm_size_count += 1;
        if (w > 0 && h > 0) {
          ctx->coalesced_width_px = w;
          ctx->coalesced_height_px = h;
          ctx->size_move_pending = 1;
        }
      }
      return 0;
    }
    case WM_DPICHANGED: {
      int32_t new_dpi = (int32_t)HIWORD(wparam);
      RECT *suggested = (RECT *)lparam;
      if (new_dpi <= 0)
        new_dpi = 96;
      ctx->dpi = new_dpi;
      if (suggested) {
        if (SetWindowPos(
              hwnd,
              NULL,
              suggested->left,
              suggested->top,
              suggested->right - suggested->left,
              suggested->bottom - suggested->top,
              SWP_NOZORDER | SWP_NOACTIVATE
            )) {
          RECT client;
          if (GetClientRect(hwnd, &client)) {
            ctx->width_px = client.right - client.left;
            ctx->height_px = client.bottom - client.top;
          }
        }
      }
      return 0;
    }
    case WM_CLOSE:
      ctx->close_requested = 1;
      return 0;
    case WM_DESTROY:
      if (ctx->size_move_timer_running) {
        KillTimer(hwnd, 1);
        ctx->size_move_timer_running = 0;
      }
      ctx->size_move_active = 0;
      ctx->size_move_pending = 0;
      ctx->destroyed = 1;
      ctx->close_requested = 1;
      ctx->hwnd = NULL;
      return 0;
    case WM_MOUSEMOVE:
      cairn_window_push_event(
        ctx,
        0,
        0,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_LBUTTONDOWN:
      SetCapture(hwnd);
      cairn_window_push_event(
        ctx,
        1,
        1,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_LBUTTONUP:
      if (GetCapture() == hwnd)
        ReleaseCapture();
      cairn_window_push_event(
        ctx,
        2,
        1,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_CAPTURECHANGED:
      cairn_window_push_event(ctx, 9, 0, 0, 0, 0);
      return 0;
    case WM_CHAR:
    case WM_IME_CHAR:
      cairn_window_push_text_event(ctx, 8, (int32_t)(wparam & 0xFFFFu));
      return 0;
    case WM_DROPFILES:
      ctx->pending_drop = (void *)(uintptr_t)wparam;
      ctx->drop_count += 1;
      return 0;
    case WM_RBUTTONDOWN:
      cairn_window_push_event(
        ctx,
        1,
        2,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_RBUTTONUP:
      cairn_window_push_event(
        ctx,
        2,
        2,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_MBUTTONDOWN:
      cairn_window_push_event(
        ctx,
        1,
        3,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_MBUTTONUP:
      cairn_window_push_event(
        ctx,
        2,
        3,
        GET_X_LPARAM(lparam),
        GET_Y_LPARAM(lparam),
        0
      );
      return 0;
    case WM_MOUSEWHEEL: {
      POINT pt;
      int32_t delta;
      pt.x = GET_X_LPARAM(lparam);
      pt.y = GET_Y_LPARAM(lparam);
      ScreenToClient(hwnd, &pt);
      delta = (int32_t)(int16_t)HIWORD(wparam);
      cairn_window_push_event(ctx, 3, 0, pt.x, pt.y, delta);
      return 0;
    }
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
      cairn_window_push_event(ctx, 4, (int32_t)wparam, 0, 0, 0);
      return 0;
    case WM_KEYUP:
    case WM_SYSKEYUP:
      cairn_window_push_event(ctx, 5, (int32_t)wparam, 0, 0, 0);
      return 0;
    case WM_SETFOCUS:
      cairn_window_push_event(ctx, 6, 0, 0, 0, 0);
      return 0;
    case WM_KILLFOCUS:
      cairn_window_push_event(ctx, 7, 0, 0, 0, 0);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      BeginPaint(hwnd, &ps);
      EndPaint(hwnd, &ps);
      return 0;
    }
    default:
      return DefWindowProcW(hwnd, msg, wparam, lparam);
  }
}

static int32_t cairn_window_ensure_class(HINSTANCE instance) {
  WNDCLASSEXW wc;
  ZeroMemory(&wc, sizeof(wc));
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = cairn_window_wnd_proc;
  wc.hInstance = instance;
  wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
  wc.hbrBackground = NULL;
  wc.lpszClassName = CAIRN_WINDOW_CLASS_NAME;
  if (RegisterClassExW(&wc) == 0) {
    DWORD err = GetLastError();
    if (err != ERROR_CLASS_ALREADY_EXISTS) {
      cairn_window_set_error(STAGE_REGISTER_CLASS, (int32_t)err);
      return 0;
    }
  }
  return 1;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_window_create_window(
  moonbit_bytes_t title,
  int32_t title_len,
  double width_dip,
  double height_dip,
  int32_t visible
) {
  CairnWindowWindow *ctx;
  WCHAR *wtitle = NULL;
  HINSTANCE instance;
  const WCHAR *window_title = L"Cairn UI";
  DWORD style = WS_OVERLAPPEDWINDOW;
  uint32_t dpi;
  int32_t target_w;
  int32_t target_h;
  RECT rect;
  HWND hwnd;
  int32_t init_code = 0;

  cairn_window_clear_error();
  ctx = (CairnWindowWindow *)HeapAlloc(
    GetProcessHeap(),
    HEAP_ZERO_MEMORY,
    sizeof(CairnWindowWindow)
  );
  if (!ctx) {
    cairn_window_set_error(STAGE_ALLOCATE, ERROR_NOT_ENOUGH_MEMORY);
    return 0;
  }
  ctx->magic = CAIRN_WINDOW_MAGIC;
  ctx->test_mods_forced = -1;
  ctx->visible = visible ? 1 : 0;
  instance = GetModuleHandleW(NULL);

  if (title && title_len > 0) {
    int needed = MultiByteToWideChar(
      CP_UTF8,
      MB_ERR_INVALID_CHARS,
      (const char *)title,
      title_len,
      NULL,
      0
    );
    if (needed <= 0) {
      DWORD err = GetLastError();
      if (err == 0)
        err = ERROR_NO_UNICODE_TRANSLATION;
      cairn_window_set_error(STAGE_DECODE_TITLE, (int32_t)err);
      goto fail;
    }
    wtitle = (WCHAR *)HeapAlloc(
      GetProcessHeap(),
      0,
      ((SIZE_T)needed + 1) * sizeof(WCHAR)
    );
    if (!wtitle) {
      cairn_window_set_error(STAGE_ALLOCATE, ERROR_NOT_ENOUGH_MEMORY);
      goto fail;
    }
    if (MultiByteToWideChar(
          CP_UTF8,
          MB_ERR_INVALID_CHARS,
          (const char *)title,
          title_len,
          wtitle,
          needed
        )
        <= 0) {
      DWORD err = GetLastError();
      if (err == 0)
        err = ERROR_NO_UNICODE_TRANSLATION;
      cairn_window_set_error(STAGE_DECODE_TITLE, (int32_t)err);
      goto fail;
    }
    wtitle[needed] = L'\0';
    window_title = wtitle;
  }

  /* Best effort on first create; explicit callers can request strict errors
   * through cairn_window_init_dpi_awareness. */
  cairn_window_init_dpi_impl(&init_code);
  if (!cairn_window_ensure_class(instance))
    goto fail;

  dpi = cairn_window_system_dpi();
  target_w = cairn_window_dip_to_px(width_dip, dpi);
  target_h = cairn_window_dip_to_px(height_dip, dpi);
  if (target_w < 1)
    target_w = 1;
  if (target_h < 1)
    target_h = 1;
  rect.left = 0;
  rect.top = 0;
  rect.right = target_w;
  rect.bottom = target_h;
  if (!cairn_window_adjust_rect(&rect, style, 0, FALSE, dpi)) {
    cairn_window_set_error(STAGE_CREATE_WINDOW, (int32_t)GetLastError());
    goto fail;
  }
  ctx->dpi = (int32_t)dpi;
  hwnd = CreateWindowExW(
    0,
    CAIRN_WINDOW_CLASS_NAME,
    window_title,
    style,
    CW_USEDEFAULT,
    CW_USEDEFAULT,
    rect.right - rect.left,
    rect.bottom - rect.top,
    NULL,
    NULL,
    instance,
    ctx
  );
  if (!hwnd) {
    cairn_window_set_error(STAGE_CREATE_WINDOW, (int32_t)GetLastError());
    goto fail;
  }
  ctx->hwnd = hwnd;
  ctx->dpi = (int32_t)cairn_window_dpi_for_window(hwnd);
  if (ctx->dpi <= 0)
    ctx->dpi = (int32_t)dpi;
  {
    RECT client;
    if (GetClientRect(hwnd, &client)) {
      ctx->width_px = client.right - client.left;
      ctx->height_px = client.bottom - client.top;
    } else {
      ctx->width_px = target_w;
      ctx->height_px = target_h;
    }
  }
  if (wtitle) {
    HeapFree(GetProcessHeap(), 0, wtitle);
    wtitle = NULL;
  }
  if (visible) {
    DragAcceptFiles(hwnd, TRUE);
    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);
  }
  return (uint64_t)(uintptr_t)ctx;

fail:
  if (wtitle)
    HeapFree(GetProcessHeap(), 0, wtitle);
  if (ctx) {
    ctx->magic = 0;
    HeapFree(GetProcessHeap(), 0, ctx);
  }
  return 0;
}

MOONBIT_FFI_EXPORT
void cairn_window_destroy(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  HWND hwnd;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx) {
    if (handle_u64 != 0)
      cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return;
  }
  hwnd = ctx->hwnd;
  if (hwnd && IsWindow(hwnd)) {
    if (!DestroyWindow(hwnd))
      cairn_window_set_error(STAGE_DESTROY_WINDOW, (int32_t)GetLastError());
  }
  ctx->magic = 0;
  ctx->hwnd = NULL;
  HeapFree(GetProcessHeap(), 0, ctx);
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_init_dpi_awareness(void) {
  int32_t code = 0;
  cairn_window_clear_error();
  if (cairn_window_init_dpi_impl(&code))
    return 1;
  cairn_window_set_error(STAGE_DPI_AWARENESS, code);
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_last_error_stage(void) {
  return g_last_stage;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_last_error_code(void) {
  return g_last_code;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_pump(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  MSG msg;
  int32_t count = 0;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return -1;
  }
  if (!ctx->hwnd)
    return 0;
  while (PeekMessageW(&msg, ctx->hwnd, 0, 0, PM_REMOVE)) {
    if (msg.message == WM_QUIT) {
      ctx->close_requested = 1;
      break;
    }
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
    count += 1;
    if (count >= 10000)
      break;
  }
  return count;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_wait_message(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!WaitMessage()) {
    cairn_window_set_error(STAGE_WAIT_MESSAGE, (int32_t)GetLastError());
    return 0;
  }
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_focus(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  cairn_window_clear_error();
  if (!ctx || !ctx->hwnd)
    return 0;
  if (!IsWindowVisible(ctx->hwnd))
    return 0;
  if (GetFocus() == ctx->hwnd)
    return 1;
  SetFocus(ctx->hwnd);
  return GetFocus() == ctx->hwnd ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_request_close(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!PostMessageW(ctx->hwnd, WM_CLOSE, 0, 0)) {
    cairn_window_set_error(STAGE_REQUEST_CLOSE, (int32_t)GetLastError());
    return 0;
  }
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_resize_client(
  uint64_t handle_u64,
  double width_dip,
  double height_dip
) {
  CairnWindowWindow *ctx;
  uint32_t dpi;
  int32_t target_w;
  int32_t target_h;
  RECT rect;
  DWORD style;
  DWORD exstyle;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  dpi = ctx->dpi > 0 ? (uint32_t)ctx->dpi : cairn_window_system_dpi();
  target_w = cairn_window_dip_to_px(width_dip, dpi);
  target_h = cairn_window_dip_to_px(height_dip, dpi);
  if (target_w < 1)
    target_w = 1;
  if (target_h < 1)
    target_h = 1;
  rect.left = 0;
  rect.top = 0;
  rect.right = target_w;
  rect.bottom = target_h;
  style = (DWORD)(uintptr_t)GetWindowLongPtrW(ctx->hwnd, GWL_STYLE);
  exstyle = (DWORD)(uintptr_t)GetWindowLongPtrW(ctx->hwnd, GWL_EXSTYLE);
  if (!cairn_window_adjust_rect(&rect, style, exstyle, FALSE, dpi)) {
    cairn_window_set_error(STAGE_RESIZE, (int32_t)GetLastError());
    return 0;
  }
  if (!SetWindowPos(
        ctx->hwnd,
        NULL,
        0,
        0,
        rect.right - rect.left,
        rect.bottom - rect.top,
        SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE
      )) {
    cairn_window_set_error(STAGE_RESIZE, (int32_t)GetLastError());
    return 0;
  }
  {
    RECT client;
    if (GetClientRect(ctx->hwnd, &client)) {
      ctx->width_px = client.right - client.left;
      ctx->height_px = client.bottom - client.top;
    }
  }
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_invalidate(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  if (!InvalidateRect(ctx->hwnd, NULL, FALSE)) {
    cairn_window_set_error(STAGE_INVALIDATE, (int32_t)GetLastError());
    return 0;
  }
  return 1;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_window_hwnd(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? (uint64_t)(uintptr_t)ctx->hwnd : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_dpi(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->dpi : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_width_px(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->width_px : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_height_px(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->height_px : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_should_close(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && (ctx->close_requested || ctx->destroyed) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_is_destroyed(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->destroyed ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_is_minimized(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) return 0;
  return IsIconic(ctx->hwnd) ? 1 : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_minimize(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  ShowWindow(ctx->hwnd, SW_MINIMIZE);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_restore(uint64_t handle_u64) {
  CairnWindowWindow *ctx;
  cairn_window_clear_error();
  ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    cairn_window_set_error(STAGE_INVALID_HANDLE, ERROR_INVALID_WINDOW_HANDLE);
    return 0;
  }
  ShowWindow(ctx->hwnd, SW_RESTORE);
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_dropped_events(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->dropped : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_pop_event(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx)
    return -1;
  ctx->has_staged = 0;
  if (ctx->queue_count <= 0)
    return 0;
  ctx->staged = ctx->queue[ctx->queue_head];
  ctx->queue_head = (ctx->queue_head + 1) % CAIRN_WINDOW_QUEUE_CAPACITY;
  ctx->queue_count -= 1;
  ctx->has_staged = 1;
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_kind(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.kind : -1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_code(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.code : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_x_px(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.x_px : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_y_px(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.y_px : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_delta_raw(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.delta_raw : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_dpi(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.dpi : 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_window_event_time_us(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx && ctx->has_staged ? ctx->staged.time_us : 0;
}

/* Extended message poll: fills kind/code/x/y/delta/dpi/modifiers/utf16 in
 * out_i[0..7] and time_us in out_t[0]. Returns 1 when a message was popped. */
MOONBIT_FFI_EXPORT
void cairn_window_test_set_modifiers(uint64_t handle_u64, int32_t mods) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (ctx) {
    ctx->test_mods_forced = mods;
  }
}

/* Test hook: sends a real Win32 message through the window procedure. kind:
 * 0 char, 1 lbutton down, 2 mouse move, 3 lbutton up, 4 key down, 5 key up,
 * 6 wheel (a,b client px, c raw delta), 7 focus, 8 blur, 9 ime char. */
MOONBIT_FFI_EXPORT
int32_t cairn_window_test_send_message(
  uint64_t handle_u64,
  int32_t kind,
  int32_t a,
  int32_t b,
  int32_t c
) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd) {
    return 0;
  }
  switch (kind) {
    case 0:
      SendMessageW(ctx->hwnd, WM_CHAR, (WPARAM)(a & 0xFFFF), 0);
      return 1;
    case 1:
      SendMessageW(
        ctx->hwnd, WM_LBUTTONDOWN, MK_LBUTTON,
        MAKELPARAM((short)a, (short)b));
      return 1;
    case 2:
      SendMessageW(
        ctx->hwnd, WM_MOUSEMOVE, MK_LBUTTON,
        MAKELPARAM((short)a, (short)b));
      return 1;
    case 3:
      SendMessageW(
        ctx->hwnd, WM_LBUTTONUP, 0,
        MAKELPARAM((short)a, (short)b));
      return 1;
    case 4:
      SendMessageW(ctx->hwnd, WM_KEYDOWN, (WPARAM)a, 0);
      return 1;
    case 5:
      SendMessageW(ctx->hwnd, WM_KEYUP, (WPARAM)a, 0);
      return 1;
    case 6: {
      POINT pt;
      pt.x = a;
      pt.y = b;
      ClientToScreen(ctx->hwnd, &pt);
      SendMessageW(
        ctx->hwnd, WM_MOUSEWHEEL,
        MAKEWPARAM(0, (short)c),
        MAKELPARAM((short)pt.x, (short)pt.y));
      return 1;
    }
    case 7:
      SendMessageW(ctx->hwnd, WM_SETFOCUS, 0, 0);
      return 1;
    case 8:
      SendMessageW(ctx->hwnd, WM_KILLFOCUS, 0, 0);
      return 1;
    case 9:
      SendMessageW(ctx->hwnd, WM_IME_CHAR, (WPARAM)(a & 0xFFFF), 0);
      return 1;
    case 10:
      SendMessageW(ctx->hwnd, WM_CAPTURECHANGED, 0, 0);
      return 1;
    default:
      return 0;
  }
}

MOONBIT_FFI_EXPORT
uint64_t cairn_window_take_drop(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  void *drop;
  if (!ctx) {
    return 0;
  }
  drop = ctx->pending_drop;
  ctx->pending_drop = NULL;
  return (uint64_t)(uintptr_t)drop;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_poll_message(
  uint64_t handle_u64,
  int32_t *out_i,
  int64_t *out_t
) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !out_i || !out_t)
    return 0;
  ctx->has_staged = 0;
  if (ctx->queue_count <= 0)
    return 0;
  ctx->staged = ctx->queue[ctx->queue_head];
  ctx->queue_head = (ctx->queue_head + 1) % CAIRN_WINDOW_QUEUE_CAPACITY;
  ctx->queue_count -= 1;
  ctx->has_staged = 1;
  out_i[0] = ctx->staged.kind;
  out_i[1] = ctx->staged.code;
  out_i[2] = ctx->staged.x_px;
  out_i[3] = ctx->staged.y_px;
  out_i[4] = ctx->staged.delta_raw;
  out_i[5] = ctx->staged.dpi;
  out_i[6] = ctx->staged.modifiers;
  out_i[7] = ctx->staged.utf16;
  out_t[0] = ctx->staged.time_us;
  return 1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_active(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_active : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_enters(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_enters : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_exits(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_exits : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_wm_size_count(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->wm_size_count : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_pending(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_pending : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_timer_running(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_timer_running : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_timer_ticks(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->size_move_timer_ticks : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_coalesced_width(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->coalesced_width_px : 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_coalesced_height(uint64_t handle_u64) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  return ctx ? ctx->coalesced_height_px : 0;
}
MOONBIT_FFI_EXPORT
void cairn_window_test_size_move_send(uint64_t handle_u64, int32_t kind, int32_t w, int32_t h) {
  CairnWindowWindow *ctx = cairn_window_get_ctx(handle_u64);
  if (!ctx || !ctx->hwnd)
    return;
  if (kind == 0) {
    SendMessageW(ctx->hwnd, WM_ENTERSIZEMOVE, 0, 0);
  } else if (kind == 1) {
    LPARAM lp = (LPARAM)((((uint32_t)(uint16_t)h) << 16) | ((uint32_t)(uint16_t)w));
    SendMessageW(ctx->hwnd, WM_SIZE, SIZE_RESTORED, lp);
  } else if (kind == 2) {
    SendMessageW(ctx->hwnd, WM_TIMER, 1, 0);
  } else if (kind == 3) {
    SendMessageW(ctx->hwnd, WM_EXITSIZEMOVE, 0, 0);
  }
}

#else /* !_WIN32 */

static int32_t g_last_stage = STAGE_CREATE_WINDOW;
static int32_t g_last_code = 120;

MOONBIT_FFI_EXPORT
uint64_t cairn_window_create_window(
  moonbit_bytes_t title,
  int32_t title_len,
  double width_dip,
  double height_dip,
  int32_t visible
) {
  (void)title;
  (void)title_len;
  (void)width_dip;
  (void)height_dip;
  (void)visible;
  return 0;
}

MOONBIT_FFI_EXPORT
void cairn_window_destroy(uint64_t handle_u64) {
  (void)handle_u64;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_init_dpi_awareness(void) {
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_last_error_stage(void) {
  return g_last_stage;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_last_error_code(void) {
  return g_last_code;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_pump(uint64_t handle_u64) {
  (void)handle_u64;
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_wait_message(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_request_close(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_resize_client(
  uint64_t handle_u64,
  double width_dip,
  double height_dip
) {
  (void)handle_u64;
  (void)width_dip;
  (void)height_dip;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_invalidate(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_window_hwnd(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_dpi(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_width_px(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_height_px(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_should_close(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_is_destroyed(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_is_minimized(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_minimize(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_restore(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_dropped_events(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_pop_event(uint64_t handle_u64) {
  (void)handle_u64;
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_kind(uint64_t handle_u64) {
  (void)handle_u64;
  return -1;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_code(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_x_px(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_y_px(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_delta_raw(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_window_event_dpi(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_window_event_time_us(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}
MOONBIT_FFI_EXPORT
void cairn_window_test_set_modifiers(uint64_t handle_u64, int32_t mods) {
  (void)handle_u64;
  (void)mods;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_test_send_message(
  uint64_t handle_u64, int32_t kind, int32_t a, int32_t b, int32_t c) {
  (void)handle_u64; (void)kind; (void)a; (void)b; (void)c;
  return 0;
}
MOONBIT_FFI_EXPORT
uint64_t cairn_window_take_drop(uint64_t handle_u64) {
  (void)handle_u64;
  return 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_poll_message(
  uint64_t handle_u64,
  int32_t *out_i,
  int64_t *out_t
) {
  (void)handle_u64;
  (void)out_i;
  (void)out_t;
  return 0;
}
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_active(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_enters(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_exits(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_wm_size_count(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_pending(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_timer_running(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_timer_ticks(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_coalesced_width(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
int32_t cairn_window_size_move_coalesced_height(uint64_t handle_u64) { (void)handle_u64; return 0; }
MOONBIT_FFI_EXPORT
void cairn_window_test_size_move_send(uint64_t handle_u64, int32_t kind, int32_t w, int32_t h) {
  (void)handle_u64; (void)kind; (void)w; (void)h;
}

#endif
