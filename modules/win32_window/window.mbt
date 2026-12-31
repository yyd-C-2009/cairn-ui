///|
/// Win32 window wrapper implementing `@c.Window`. It owns one native window
/// context (HWND plus its C-side message/event storage). Call `close` exactly
/// once when done; after `close`, handles become 0 and `poll` returns `None`.
pub struct Win32Window {
  mut handle : UInt64
  model : WindowModel
  priv pending : Array[Win32InputMessage]
  priv mut pending_head : Int32
}

///|
/// Enables per-monitor-v2 DPI awareness for the process (falling back to
/// classic DPI awareness if the newer API is absent). Already-configured
/// processes are treated as success. Best-effort call during window creation.
pub fn init_dpi_awareness() -> Result[Unit, WindowError] {
  if c_init_dpi_awareness() != 0 {
    Ok(())
  } else {
    Err(last_window_error())
  }
}

///|
fn create_window_impl(
  title : String,
  width_dip : Double,
  height_dip : Double,
  visible : Bool,
) -> Result[Win32Window, WindowError] {
  let w = if width_dip > 0.0 { width_dip } else { 1.0 }
  let h = if height_dip > 0.0 { height_dip } else { 1.0 }
  let title_bytes = @utf8.encode(title)
  let handle = c_create_window(
    title_bytes,
    title_bytes.length(),
    w,
    h,
    if visible {
      1
    } else {
      0
    },
  )
  if handle == 0UL {
    return Err(last_window_error())
  }
  let raw_dpi = c_window_dpi(handle)
  let dpi = if raw_dpi > 0 { raw_dpi } else { DEFAULT_DPI }
  let model = WindowModel::new(
    dpi,
    c_window_width_px(handle),
    c_window_height_px(handle),
  )
  if c_window_should_close(handle) != 0 {
    model.request_close()
  }
  if c_window_is_destroyed(handle) != 0 {
    model.mark_destroyed()
  }
  Ok({ handle, model, pending: [], pending_head: 0 })
}

///|
/// Creates a window that is never shown. This is the default constructor used
/// by tests and non-visible setup.
pub fn create_hidden_window(
  title : String,
  width_dip : Double,
  height_dip : Double,
) -> Result[Win32Window, WindowError] {
  create_window_impl(title, width_dip, height_dip, false)
}

///|
/// Creates and shows a window. Only the manual example calls this; automated
/// tests must stay headless.
pub fn create_visible_window(
  title : String,
  width_dip : Double,
  height_dip : Double,
) -> Result[Win32Window, WindowError] {
  create_window_impl(title, width_dip, height_dip, true)
}

///|
/// Returns the borrowed HWND as an integer. Valid only while this wrapper is
/// open and not destroyed; ownership stays with `Win32Window`. Never call
/// `DestroyWindow` on it from outside.
pub fn Win32Window::hwnd(self : Win32Window) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    c_window_hwnd(self.handle)
  }
}

///|
pub fn Win32Window::is_open(self : Win32Window) -> Bool {
  self.handle != 0UL && !self.model.is_destroyed()
}

///|
pub fn Win32Window::is_minimized(self : Win32Window) -> Bool {
  self.handle != 0UL && c_window_is_minimized(self.handle) != 0
}

///|
/// Minimizes the window with ShowWindow(SW_MINIMIZE). The resulting zero
/// client size is observed after pumping messages.
pub fn Win32Window::minimize(self : Win32Window) -> Result[Unit, WindowError] {
  if self.handle == 0UL {
    return Err(WindowError::new(ErrorStage::InvalidHandle, 6))
  }
  if c_window_minimize(self.handle) == 0 {
    return Err(last_window_error())
  }
  self.sync_from_ffi()
  Ok(())
}

///|
/// Restores a minimized window with ShowWindow(SW_RESTORE). The restored
/// client size arrives through the following message pump.
pub fn Win32Window::restore(self : Win32Window) -> Result[Unit, WindowError] {
  if self.handle == 0UL {
    return Err(WindowError::new(ErrorStage::InvalidHandle, 6))
  }
  if c_window_restore(self.handle) == 0 {
    return Err(last_window_error())
  }
  self.sync_from_ffi()
  Ok(())
}

///|
pub fn Win32Window::dpi(self : Win32Window) -> Int32 {
  self.model.dpi()
}

///|
pub fn Win32Window::scale(self : Win32Window) -> Double {
  self.model.scale()
}

///|
pub fn Win32Window::width_px(self : Win32Window) -> Int32 {
  self.model.width_px()
}

///|
pub fn Win32Window::height_px(self : Win32Window) -> Int32 {
  self.model.height_px()
}

///|
pub fn Win32Window::width_dip(self : Win32Window) -> Double {
  self.model.width_dip()
}

///|
pub fn Win32Window::height_dip(self : Win32Window) -> Double {
  self.model.height_dip()
}

///|
pub fn Win32Window::size_px(self : Win32Window) -> (Int32, Int32) {
  (self.model.width_px(), self.model.height_px())
}

///|
pub fn Win32Window::size_dip(self : Win32Window) -> (Double, Double) {
  (self.model.width_dip(), self.model.height_dip())
}

///|
/// Copies the current native window state (DPI, client size, close/destroy
/// flags) into the MoonBit model.
fn Win32Window::sync_from_ffi(self : Win32Window) -> Unit {
  if self.handle == 0UL {
    return
  }
  let dpi = c_window_dpi(self.handle)
  if dpi > 0 && dpi != self.model.dpi() {
    self.model.set_dpi(dpi)
  }
  let w = c_window_width_px(self.handle)
  let h = c_window_height_px(self.handle)
  if w != self.model.width_px() || h != self.model.height_px() {
    self.model.apply_resize(w, h)
  }
  if c_window_should_close(self.handle) != 0 {
    self.model.request_close()
  }
  if c_window_is_destroyed(self.handle) != 0 {
    self.model.mark_destroyed()
  }
}

///|
/// Dispatches all currently queued thread messages to the window procedure,
/// copies native state changes, and converts any raw events into queued
/// contract events. Returns the number of dispatched OS messages.
pub fn Win32Window::pump(self : Win32Window) -> Int32 {
  if self.handle == 0UL {
    return 0
  }
  let dispatched = c_pump_events(self.handle)
  if dispatched < 0 {
    return 0
  }
  self.sync_from_ffi()
  while true {
    let out_i : FixedArray[Int32] = FixedArray::make(8, 0)
    let out_t : FixedArray[Int64] = FixedArray::make(1, 0L)
    if c_window_poll_message(self.handle, out_i, out_t) == 0 {
      break
    }
    let msg : Win32InputMessage = {
      kind: out_i[0],
      code: out_i[1],
      x_px: out_i[2],
      y_px: out_i[3],
      delta_raw: out_i[4],
      dpi: out_i[5],
      modifiers: out_i[6],
      utf16: out_i[7],
      time_us: out_t[0],
    }
    self.pending.push(msg)
    match msg.to_contract_event() {
      Some(ev) => ignore(self.model.enqueue(ev))
      None => ()
    }
  }
  self.sync_from_ffi()
  dispatched
}

///|
/// Pumps OS messages and returns the next extended input message, preserving
/// modifier state, UTF-16 characters from WM_CHAR/WM_IME_CHAR and capture loss.
pub fn Win32Window::poll_input_message(self : Win32Window) -> Win32InputMessage? {
  ignore(self.pump())
  if self.pending_head < self.pending.length() {
    let msg = self.pending[self.pending_head]
    self.pending_head += 1
    Some(msg)
  } else {
    None
  }
}

///|
/// Number of extended messages waiting after the last pump.
pub fn Win32Window::pending_input_messages(self : Win32Window) -> Int32 {
  self.pending.length() - self.pending_head
}

///|
/// Takes the pending WM_DROPFILES HDROP handle (0 when none). Ownership of the
/// HDROP transfers to the caller, which must finish it through the system
/// services provider.
pub fn Win32Window::take_drop_hdrop(self : Win32Window) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    c_window_take_drop(self.handle)
  }
}

///|
/// Test hook: sends a real Win32 message through this window's WndProc.
fn Win32Window::test_send_raw(
  self : Win32Window,
  kind : Int32,
  a : Int32,
  b : Int32,
  c : Int32,
) -> Bool {
  self.handle != 0UL && c_window_test_send_message(self.handle, kind, a, b, c) == 1
}

///|
pub fn Win32Window::test_send_char(self : Win32Window, code_utf16 : Int32) -> Bool {
  self.test_send_raw(0, code_utf16, 0, 0)
}

///|
pub fn Win32Window::test_send_ime_char(self : Win32Window, code_utf16 : Int32) -> Bool {
  self.test_send_raw(9, code_utf16, 0, 0)
}

///|
pub fn Win32Window::test_send_pointer_down(
  self : Win32Window,
  x_px : Int32,
  y_px : Int32,
) -> Bool {
  self.test_send_raw(1, x_px, y_px, 0)
}

///|
pub fn Win32Window::test_send_pointer_move(
  self : Win32Window,
  x_px : Int32,
  y_px : Int32,
) -> Bool {
  self.test_send_raw(2, x_px, y_px, 0)
}

///|
pub fn Win32Window::test_send_pointer_up(
  self : Win32Window,
  x_px : Int32,
  y_px : Int32,
) -> Bool {
  self.test_send_raw(3, x_px, y_px, 0)
}

///|
pub fn Win32Window::test_send_key(self : Win32Window, vk : Int32, down : Bool) -> Bool {
  self.test_send_raw(if down { 4 } else { 5 }, vk, 0, 0)
}

///|
pub fn Win32Window::test_send_wheel(
  self : Win32Window,
  delta_raw : Int32,
  x_px : Int32,
  y_px : Int32,
) -> Bool {
  self.test_send_raw(6, x_px, y_px, delta_raw)
}

///|
pub fn Win32Window::test_send_window_focus(self : Win32Window, focused : Bool) -> Bool {
  self.test_send_raw(if focused { 7 } else { 8 }, 0, 0, 0)
}

///|
pub fn Win32Window::test_send_capture_lost(self : Win32Window) -> Bool {
  self.test_send_raw(10, 0, 0, 0)
}

///|
pub fn Win32Window::test_force_modifiers(self : Win32Window, mods : Int32) -> Unit {
  if self.handle != 0UL {
    c_window_test_set_modifiers(self.handle, mods)
  }
}

///|
/// Pumps pending OS messages and returns the next contract event, if any.
pub fn Win32Window::poll_event(self : Win32Window) -> @c.InputEvent? {
  ignore(self.pump())
  self.model.pop_event()
}

///|
/// Blocks until at least one message is available for this thread/window.
/// Callers should `pump` afterwards (or use the poll loop in the example).
pub fn Win32Window::wait_for_message(self : Win32Window) -> Unit {
  if self.handle != 0UL {
    ignore(c_wait_message(self.handle))
  }
}

///|
/// Gives OS keyboard focus to this window when it is visible. Returns true
/// when the window holds focus afterwards. Used by the IME/editor focus path
/// so IMM32 receives keyboard input on the focused editor surface.
pub fn Win32Window::focus(self : Win32Window) -> Bool {
  self.handle != 0UL && c_window_focus(self.handle) == 1
}

///|
/// Posts WM_CLOSE to the OS window. The request is observed as
/// `should_close()` after pumping; the owner still calls `close` to destroy.
pub fn Win32Window::request_close(self : Win32Window) -> Unit {
  if self.handle != 0UL {
    ignore(c_request_close(self.handle))
  }
}

///|
/// Resizes the client area to the given DIP size using the current DPI and
/// synchronizes the cached pixel/dip state. Call `pump` to process the
/// resulting WM_SIZE if the OS posts it asynchronously.
pub fn Win32Window::resize(
  self : Win32Window,
  width_dip : Double,
  height_dip : Double,
) -> Result[Unit, WindowError] {
  if self.handle == 0UL {
    return Err(WindowError::new(ErrorStage::InvalidHandle, 6))
  }
  if c_resize_client(self.handle, width_dip, height_dip) == 0 {
    return Err(last_window_error())
  }
  self.sync_from_ffi()
  Ok(())
}

///|
/// Records damage rectangles in DIPs and asks Win32 to invalidate the client
/// area so a WM_PAINT message is generated.
pub fn Win32Window::invalidate_region(
  self : Win32Window,
  damage : @c.DamageRegion,
) -> Unit {
  self.model.invalidate_region(damage)
  if self.handle != 0UL && !self.model.is_destroyed() {
    ignore(c_invalidate(self.handle))
  }
}

///|
pub fn Win32Window::take_damage(self : Win32Window) -> @c.DamageRegion {
  self.model.take_damage()
}

///|
pub fn Win32Window::pending_damage_count(self : Win32Window) -> Int32 {
  self.model.pending_damage_count()
}

///|
pub fn Win32Window::should_close(self : Win32Window) -> Bool {
  if self.handle != 0UL {
    if c_window_should_close(self.handle) != 0 {
      self.model.request_close()
    }
    if c_window_is_destroyed(self.handle) != 0 {
      self.model.mark_destroyed()
    }
  }
  self.model.should_close()
}

///|
pub fn Win32Window::dropped_events(self : Win32Window) -> Int32 {
  let native = if self.handle != 0UL {
    let n = c_window_dropped(self.handle)
    if n > 0 {
      n
    } else {
      0
    }
  } else {
    0
  }
  native + self.model.dropped_events()
}

///|
pub fn Win32Window::queue_len(self : Win32Window) -> Int32 {
  self.model.queue_len()
}

///|
pub fn Win32Window::queue_is_empty(self : Win32Window) -> Bool {
  self.model.queue_is_empty()
}

///|
/// Destroys the native window (if alive), frees the C context, clears queued
/// events and pending damage, and invalidates this wrapper's handle. Safe to
/// call more than once on the same wrapper.
pub fn Win32Window::close(self : Win32Window) -> Unit {
  if self.handle != 0UL {
    let handle = self.handle
    self.handle = 0UL
    c_destroy_window(handle)
  }
  self.model.mark_destroyed()
  self.model.clear_queue()
  self.model.clear_damage()
}

///|
pub impl @c.Window for Win32Window with fn poll(self) {
  self.poll_event()
}

///|
pub impl @c.Window for Win32Window with fn invalidate(self, damage) {
  self.invalidate_region(damage)
}

///|
pub(all) struct SizeMoveStats {
  active : Bool
  enters : Int32
  exits : Int32
  wm_size_count : Int32
  pending_resize : Bool
  timer_running : Bool
  timer_ticks : Int32
  coalesced_width_px : Int32
  coalesced_height_px : Int32
}

///|
pub fn Win32Window::size_move_stats(self : Win32Window) -> SizeMoveStats {
  if self.handle == 0UL {
    return {
      active: false,
      enters: 0,
      exits: 0,
      wm_size_count: 0,
      pending_resize: false,
      timer_running: false,
      timer_ticks: 0,
      coalesced_width_px: 0,
      coalesced_height_px: 0,
    }
  }
  {
    active: c_size_move_active(self.handle) != 0,
    enters: c_size_move_enters(self.handle),
    exits: c_size_move_exits(self.handle),
    wm_size_count: c_size_move_wm_size_count(self.handle),
    pending_resize: c_size_move_pending(self.handle) != 0,
    timer_running: c_size_move_timer_running(self.handle) != 0,
    timer_ticks: c_size_move_timer_ticks(self.handle),
    coalesced_width_px: c_size_move_coalesced_width(self.handle),
    coalesced_height_px: c_size_move_coalesced_height(self.handle),
  }
}

///|
/// Send the same WM_ENTERSIZEMOVE/WM_SIZE/WM_TIMER/WM_EXITSIZEMOVE messages
/// through the real wndproc for automated tracking tests (kind 0=enter,
/// 1=size, 2=tick, 3=exit). Test helper only; does not replace manual drag.
pub fn Win32Window::test_size_move_message(
  self : Win32Window,
  kind : Int32,
  width_px : Int32,
  height_px : Int32,
) -> Unit {
  if self.handle != 0UL {
    c_test_size_move_send(self.handle, kind, width_px, height_px)
  }
}
