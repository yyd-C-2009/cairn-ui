///|
/// Error stages reported across the native FFI boundary. Numeric values match
/// `CairnWindowStage` in `win32_stub.c`.
pub(all) enum ErrorStage {
  None
  Allocate
  RegisterClass
  DecodeTitle
  CreateWindow
  DpiAwareness
  DestroyWindow
  Invalidate
  InvalidHandle
  Pump
  WaitMessage
  Resize
  RequestClose
  Minimize
  Restore
  Unknown
}

///|
pub fn ErrorStage::from_code(code : Int32) -> ErrorStage {
  match code {
    0 => None
    1 => Allocate
    2 => RegisterClass
    3 => DecodeTitle
    4 => CreateWindow
    5 => DpiAwareness
    6 => DestroyWindow
    7 => Invalidate
    8 => InvalidHandle
    9 => Pump
    10 => WaitMessage
    11 => Resize
    12 => RequestClose
    13 => Minimize
    14 => Restore
    _ => Unknown
  }
}

///|
pub fn ErrorStage::to_code(self : ErrorStage) -> Int32 {
  match self {
    None => 0
    Allocate => 1
    RegisterClass => 2
    DecodeTitle => 3
    CreateWindow => 4
    DpiAwareness => 5
    DestroyWindow => 6
    Invalidate => 7
    InvalidHandle => 8
    Pump => 9
    WaitMessage => 10
    Resize => 11
    RequestClose => 12
    Minimize => 13
    Restore => 14
    Unknown => 99
  }
}

///|
/// Preserves the failing stage and the native error code (Win32
/// `GetLastError()` or synthetic code). Never hides which step failed.
pub(all) struct WindowError {
  stage : ErrorStage
  code : Int32
}

///|
pub fn WindowError::new(stage : ErrorStage, code : Int32) -> WindowError {
  { stage, code, }
}

///|
pub fn WindowError::message(self : WindowError) -> String {
  let stage_name = match self.stage {
    None => "none"
    Allocate => "allocate"
    RegisterClass => "RegisterClassExW"
    DecodeTitle => "decode title"
    CreateWindow => "CreateWindowExW"
    DpiAwareness => "DPI awareness"
    DestroyWindow => "DestroyWindow"
    Invalidate => "InvalidateRect"
    InvalidHandle => "invalid window handle"
    Pump => "message pump"
    WaitMessage => "WaitMessage"
    Resize => "SetWindowPos"
    RequestClose => "PostMessage(WM_CLOSE)"
    Minimize => "ShowWindow(SW_MINIMIZE)"
    Restore => "ShowWindow(SW_RESTORE)"
    Unknown => "unknown"
  }
  stage_name + " failed (code " + self.code.to_string() + ")"
}

///|
/// Native error code used when the Win32 API is unavailable (for example on a
/// non-Windows build of the stub).
pub const ERROR_NOT_IMPLEMENTED : Int32 = 120

// --- Raw C FFI declarations -------------------------------------------------

///|
#borrow(title)
extern "C" fn c_create_window(
  title : Bytes,
  title_len : Int32,
  width_dip : Double,
  height_dip : Double,
  visible : Int32,
) -> UInt64 = "cairn_window_create_window"

///|
extern "C" fn c_destroy_window(handle : UInt64) -> Unit = "cairn_window_destroy"

///|
extern "C" fn c_pump_events(handle : UInt64) -> Int32 = "cairn_window_pump"

///|
extern "C" fn c_wait_message(handle : UInt64) -> Int32 = "cairn_window_wait_message"

///|
extern "C" fn c_request_close(handle : UInt64) -> Int32 = "cairn_window_request_close"

///|
extern "C" fn c_resize_client(
  handle : UInt64,
  width_dip : Double,
  height_dip : Double,
) -> Int32 = "cairn_window_resize_client"

///|
extern "C" fn c_invalidate(handle : UInt64) -> Int32 = "cairn_window_invalidate"

///|
extern "C" fn c_window_hwnd(handle : UInt64) -> UInt64 = "cairn_window_hwnd"

///|
extern "C" fn c_window_dpi(handle : UInt64) -> Int32 = "cairn_window_dpi"

///|
extern "C" fn c_window_width_px(handle : UInt64) -> Int32 = "cairn_window_width_px"

///|
extern "C" fn c_window_height_px(handle : UInt64) -> Int32 = "cairn_window_height_px"

///|
extern "C" fn c_window_should_close(handle : UInt64) -> Int32 = "cairn_window_should_close"

///|
extern "C" fn c_window_is_destroyed(handle : UInt64) -> Int32 = "cairn_window_is_destroyed"

///|
extern "C" fn c_window_focus(handle : UInt64) -> Int32 = "cairn_window_focus"

///|
extern "C" fn c_window_is_minimized(handle : UInt64) -> Int32 = "cairn_window_is_minimized"

///|
extern "C" fn c_window_minimize(handle : UInt64) -> Int32 = "cairn_window_minimize"

///|
extern "C" fn c_window_restore(handle : UInt64) -> Int32 = "cairn_window_restore"

///|
extern "C" fn c_window_dropped(handle : UInt64) -> Int32 = "cairn_window_dropped_events"

///|
extern "C" fn c_pop_raw_event(handle : UInt64) -> Int32 = "cairn_window_pop_event"

///|
extern "C" fn c_event_kind(handle : UInt64) -> Int32 = "cairn_window_event_kind"

///|
extern "C" fn c_event_code(handle : UInt64) -> Int32 = "cairn_window_event_code"

///|
extern "C" fn c_event_x_px(handle : UInt64) -> Int32 = "cairn_window_event_x_px"

///|
extern "C" fn c_event_y_px(handle : UInt64) -> Int32 = "cairn_window_event_y_px"

///|
extern "C" fn c_event_delta_raw(handle : UInt64) -> Int32 = "cairn_window_event_delta_raw"

///|
extern "C" fn c_event_dpi(handle : UInt64) -> Int32 = "cairn_window_event_dpi"

///|
extern "C" fn c_event_time_us(handle : UInt64) -> Int64 = "cairn_window_event_time_us"

///|
extern "C" fn c_window_take_drop(handle : UInt64) -> UInt64 = "cairn_window_take_drop"

///|
extern "C" fn c_window_test_set_modifiers(handle : UInt64, mods : Int32) -> Unit = "cairn_window_test_set_modifiers"

///|
extern "C" fn c_window_test_send_message(
  handle : UInt64,
  kind : Int32,
  a : Int32,
  b : Int32,
  c : Int32,
) -> Int32 = "cairn_window_test_send_message"

///|
#borrow(out_i, out_t)
extern "C" fn c_window_poll_message(
  handle : UInt64,
  out_i : FixedArray[Int32],
  out_t : FixedArray[Int64],
) -> Int32 = "cairn_window_poll_message"

///|
extern "C" fn c_init_dpi_awareness() -> Int32 = "cairn_window_init_dpi_awareness"

///|
extern "C" fn c_last_error_stage() -> Int32 = "cairn_window_last_error_stage"

///|
extern "C" fn c_last_error_code() -> Int32 = "cairn_window_last_error_code"

///|
fn last_window_error() -> WindowError {
  WindowError::new(
    ErrorStage::from_code(c_last_error_stage()),
    c_last_error_code(),
  )
}

///|
fn raw_event_from_ffi(handle : UInt64) -> RawEvent? {
  match RawEventKind::from_code(c_event_kind(handle)) {
    None => None
    Some(kind) =>
      Some({
        kind,
        code: c_event_code(handle),
        x_px: c_event_x_px(handle),
        y_px: c_event_y_px(handle),
        delta_raw: c_event_delta_raw(handle),
        dpi: c_event_dpi(handle),
        time_us: c_event_time_us(handle),
      })
  }
}

///|
extern "C" fn c_size_move_active(handle : UInt64) -> Int32 = "cairn_window_size_move_active"

///|
extern "C" fn c_size_move_enters(handle : UInt64) -> Int32 = "cairn_window_size_move_enters"

///|
extern "C" fn c_size_move_exits(handle : UInt64) -> Int32 = "cairn_window_size_move_exits"

///|
extern "C" fn c_size_move_wm_size_count(handle : UInt64) -> Int32 = "cairn_window_size_move_wm_size_count"

///|
extern "C" fn c_size_move_pending(handle : UInt64) -> Int32 = "cairn_window_size_move_pending"

///|
extern "C" fn c_size_move_timer_running(handle : UInt64) -> Int32 = "cairn_window_size_move_timer_running"

///|
extern "C" fn c_size_move_timer_ticks(handle : UInt64) -> Int32 = "cairn_window_size_move_timer_ticks"

///|
extern "C" fn c_size_move_coalesced_width(handle : UInt64) -> Int32 = "cairn_window_size_move_coalesced_width"

///|
extern "C" fn c_size_move_coalesced_height(handle : UInt64) -> Int32 = "cairn_window_size_move_coalesced_height"

///|
extern "C" fn c_test_size_move_send(handle : UInt64, kind : Int32, w : Int32, h : Int32) = "cairn_window_test_size_move_send"
