// Stable public desktop host interface for R5+ applications built on the
// Cairn UI runtime. It owns the Win32 window, DXGI/Direct2D graphics stack,
// system services bridge, IME host, optional UI Automation bridge and the
// frame tracing loop. Applications supply their own document model, layout,
// snapshots and vector draw requests; frame invalidation reuses the runtime's
// internal `frame_changes` predicate so idle applications do not poll frames.

///|
pub(all) struct AppHostWindowInfo {
  width_px : Int32
  height_px : Int32
  width_dip : Double
  height_dip : Double
  dpi : Int32
  scale : Double
  minimized : Bool
  closed : Bool
}

///|
pub struct AppHost {
  priv win : @win32_window.Win32Window
  priv graphics : GraphicsStack
  priv tracer : R4FrameTracer
  priv system_bridge : R4SystemBridge
  priv mut ime_host : @ime.ImeWindowHost?
  priv ime_error : String
  priv ime_path : String
  priv mut uia_bridge : R4UiaBridge?
  priv mut seq : Int64
  priv mut closed : Bool
  priv mut last_dpi : Int32
  priv mut last_candidate : @c.Rect?
  priv mut last_candidate_dpi : Int32
  priv mut input_seq : Int64
  priv mut state_version : Int64
  priv mut last_input_us : Int64
  priv mut pending_input_us : Int64
  priv mut frame_input_received_us : Int64
  priv mut frame_input_applied_us : Int64
  priv mut frame_input_source : String
  priv mut last_frame_us : Int64
  priv mut last_render_stats : @c.RenderStats?
  priv mut dropped_paths : Array[String]
  priv mut drop_error : String
}

///|
/// Creates a visible production host backed by the real native Windows system
/// services provider (clipboard, file dialogs, Explorer HDROP).
pub fn AppHost::create(
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
) -> Result[AppHost, String] {
  AppHost::create_core(true, title, width_dip, height_dip, force_warp)
}

///|
/// Creates a hidden host for automated smoke tests.
pub fn AppHost::create_hidden(
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
) -> Result[AppHost, String] {
  AppHost::create_core(false, title, width_dip, height_dip, force_warp)
}

///|
fn AppHost::create_core(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
) -> Result[AppHost, String] {
  ignore(@win32_window.init_dpi_awareness())
  let win = if visible {
    match @win32_window.create_visible_window(title, width_dip, height_dip) {
      Err(e) => return Err("create_visible_window failed: " + e.message())
      Ok(w) => w
    }
  } else {
    match @win32_window.create_hidden_window(title, width_dip, height_dip) {
      Err(e) => return Err("create_hidden_window failed: " + e.message())
      Ok(w) => w
    }
  }
  let w_px = win.width_px()
  let h_px = win.height_px()
  if w_px <= 0 || h_px <= 0 {
    win.close()
    return Err("host window has non-positive client size")
  }
  let graphics = match GraphicsStack::create(win.hwnd(), w_px, h_px, force_warp) {
    Err(e) => {
      win.close()
      return Err(e)
    }
    Ok(g) => g
  }
  let system_bridge = match R4SystemBridge::new(win.hwnd()) {
    Err(e) => {
      graphics.close()
      win.close()
      return Err("system services: " + e)
    }
    Ok(b) => b
  }
  let tracer = R4FrameTracer::new(true)
  ignore(tracer.enable_gpu_ring_attached(graphics.borrowed_id3d11_device_ptr()))
  let mut ime_error = ""
  let ime_host = match @ime.ImeWindowHost::open_attached(win.hwnd(), true, None) {
    Ok(h) => Some(h)
    Err(e) => match
      @ime.ImeWindowHost::open_attached(win.hwnd(), false, Some(@ime.ImeBackend::Imm32)) {
      Ok(h) => Some(h)
      Err(e2) => {
        ime_error = e.message() + "; fallback: " + e2.message()
        None
      }
    }
  }
  let ime_path = match ime_host {
    Some(h) =>
      match h.actual_path() {
        @ime.ImeBackend::Tsf => "tsf"
        @ime.ImeBackend::Imm32 => "imm32"
        @ime.ImeBackend::None => "none"
      }
    None => "unavailable"
  }
  let uia_bridge = match R4UiaBridge::new(w_px, h_px, "Cairn Measure") {
    Err(_) => None
    Ok(b) => Some(b)
  }
  let host : AppHost = {
    win,
    graphics,
    tracer,
    system_bridge,
    ime_host,
    ime_error,
    ime_path,
    uia_bridge,
    seq: 0L,
    closed: false,
    last_dpi: win.dpi(),
    last_candidate: None,
    last_candidate_dpi: 0,
    input_seq: 0L,
    state_version: 0L,
    last_input_us: 0L,
    pending_input_us: 0L,
    frame_input_received_us: 0L,
    frame_input_applied_us: 0L,
    frame_input_source: "none",
    last_frame_us: 0L,
    last_render_stats: None,
    dropped_paths: [],
    drop_error: "",
  }
  Ok(host)
}
///|
pub fn AppHost::is_closed(self : AppHost) -> Bool {
  self.closed
}

///|
pub fn AppHost::hwnd(self : AppHost) -> UInt64 {
  self.win.hwnd()
}

///|
pub fn AppHost::window_info(self : AppHost) -> AppHostWindowInfo {
  {
    width_px: self.win.width_px(),
    height_px: self.win.height_px(),
    width_dip: self.win.width_dip(),
    height_dip: self.win.height_dip(),
    dpi: self.win.dpi(),
    scale: self.win.scale(),
    minimized: self.win.is_minimized(),
    closed: self.win.should_close(),
  }
}

///|
pub fn AppHost::width_dip(self : AppHost) -> Double {
  self.win.width_dip()
}

///|
pub fn AppHost::height_dip(self : AppHost) -> Double {
  self.win.height_dip()
}

///|
pub fn AppHost::width_px(self : AppHost) -> Int32 {
  self.win.width_px()
}

///|
pub fn AppHost::height_px(self : AppHost) -> Int32 {
  self.win.height_px()
}

///|
pub fn AppHost::dpi(self : AppHost) -> Int32 {
  self.win.dpi()
}

///|
pub fn AppHost::scale(self : AppHost) -> Double {
  self.win.scale()
}

///|
pub fn AppHost::is_warp(self : AppHost) -> Bool {
  self.graphics.is_warp()
}

///|
pub fn AppHost::device_info(self : AppHost) -> @dxgi_device.DeviceInfo {
  self.graphics.device_info()
}

///|
pub fn AppHost::frames_rendered(self : AppHost) -> Int64 {
  self.graphics.frames_rendered()
}

///|
pub fn AppHost::ime_path(self : AppHost) -> String {
  self.ime_path
}

///|
pub fn AppHost::ime_error(self : AppHost) -> String {
  self.ime_error
}

///|
pub fn AppHost::has_ime(self : AppHost) -> Bool {
  self.ime_host is Some(_)
}

///|
pub fn AppHost::text_engine(self : AppHost) -> @directwrite.TextEngine {
  self.graphics.r4_text_engine()
}

///|
pub fn AppHost::as_measure(self : AppHost) -> &@c.Measure {
  self.graphics.as_measure()
}

///|
pub fn AppHost::system_provider(self : AppHost) -> &@system_services.SystemProvider {
  self.system_bridge.as_provider()
}

///|
pub fn AppHost::clipboard_get(self : AppHost) -> Result[String, String] {
  self.system_bridge.clipboard_get()
}

///|
pub fn AppHost::clipboard_set(self : AppHost, text : String) -> Result[Unit, String] {
  self.system_bridge.clipboard_set(text)
}

///|
pub fn AppHost::open_files(
  self : AppHost,
  request : @system_services.FileDialogRequest,
) -> Result[@system_services.FileDialogResult, String] {
  self.system_bridge.open_files(request)
}

///|
pub fn AppHost::save_file(
  self : AppHost,
  title : String,
) -> Result[@system_services.FileDialogResult, String] {
  self.system_bridge.save_file(title)
}

///|
/// Polls the window's Explorer HDROP queue and resolves dropped paths through
/// the native system provider. Paths accumulate until consumed.
pub fn AppHost::poll_drops(self : AppHost) -> Array[String] {
  let mut hdrop = self.win.take_drop_hdrop()
  while hdrop != 0UL {
    match self.system_bridge.handle_drop(hdrop) {
      Ok(ev) => {
        for path in ev.paths {
          self.dropped_paths.push(path)
        }
      }
      Err(e) => self.drop_error = e
    }
    hdrop = self.win.take_drop_hdrop()
  }
  let out = self.dropped_paths.copy()
  self.dropped_paths = []
  out
}

///|
pub fn AppHost::drop_error(self : AppHost) -> String {
  self.drop_error
}

///|
pub fn AppHost::add_uia_action(
  self : AppHost,
  name : String,
  role : @accessibility.AriaRole,
  bounds : @c.Rect,
  patterns : Array[String],
  action_id : Int32,
) -> Result[Int32, String] {
  match self.uia_bridge {
    Some(b) => b.add_action_node(name, role, bounds, patterns, action_id)
    None => Err("uia bridge unavailable")
  }
}

///|
pub fn AppHost::publish_uia(self : AppHost) -> Result[Unit, String] {
  match self.uia_bridge {
    Some(b) => b.publish()
    None => Ok(())
  }
}

///|
pub fn AppHost::poll_uia_actions(self : AppHost) -> Array[Int32] {
  match self.uia_bridge {
    Some(b) => b.poll_invoked_actions()
    None => []
  }
}

///|
pub fn AppHost::uia_invoke_by_name(
  self : AppHost,
  name : String,
) -> Result[Array[Int32], String] {
  match self.uia_bridge {
    Some(b) => b.invoke_action_by_name(name)
    None => Err("uia bridge unavailable")
  }
}

///|
/// Pops one window input message (kind/code/coordinates/modifiers/utf16).
pub fn AppHost::poll_input_message(
  self : AppHost,
) -> @win32_window.Win32InputMessage? {
  if self.closed {
    return None
  }
  self.win.poll_input_message()
}

///|
/// Pops one IME event from the host IME window and applies no policy; the
/// application maps it to its focused editor.
pub fn AppHost::poll_ime_events(self : AppHost) -> Array[@ime.ImeWindowEvent] {
  match self.ime_host {
    None => []
    Some(host) => host.poll_events()
  }
}

///|
pub fn AppHost::ime_external_char(self : AppHost, text : String) -> String {
  match self.ime_host {
    Some(host) =>
      match host.handle_external_char(text).action {
        @ime.ImeAction::Commit(t) => t
        _ => ""
      }
    None => text
  }
}

///|
pub fn AppHost::ime_is_composing(self : AppHost) -> Bool {
  match self.ime_host {
    None => false
    Some(host) => host.is_composing()
  }
}

///|
pub fn AppHost::ime_notify_focus(self : AppHost, focused : Bool) -> Unit {
  match self.ime_host {
    None => ()
    Some(host) =>
      if focused {
        ignore(self.win.focus())
        host.notify_focus()
      } else {
        host.notify_blur()
      }
  }
}

///|
pub fn AppHost::ime_set_candidate(self : AppHost, rect : @c.Rect) -> Result[Unit, String] {
  match self.ime_host {
    None => Err("ime host unavailable")
    Some(host) =>
      match host.set_candidate(rect, @ime.ImeCoordSpace::Client, self.win.dpi()) {
        Ok(_) => {
          self.last_candidate = Some(rect)
          self.last_candidate_dpi = self.win.dpi()
          Ok(())
        }
        Err(e) => Err(e.message())
      }
  }
}

///|
pub fn AppHost::last_candidate(self : AppHost) -> @c.Rect? {
  self.last_candidate
}

///|
pub fn AppHost::note_state_change(
  self : AppHost,
  received_us : Int64,
  applied_us : Int64,
  source : String,
) -> Unit {
  self.state_version = self.state_version + 1L
  self.frame_input_applied_us = if self.frame_input_applied_us == 0L {
    applied_us
  } else {
    self.frame_input_applied_us.max(applied_us)
  }
  if self.frame_input_received_us == 0L {
    self.frame_input_received_us = received_us
    self.frame_input_source = source
  }
}

///|
pub fn AppHost::note_input_cost(self : AppHost, cost_us : Int64) -> Unit {
  self.last_input_us = cost_us.max(0L)
  self.input_seq = self.input_seq + 1L
}

///|
/// Answers whether a frame must be produced for the current surface state.
/// Reuses runtime `frame_changes` (sizes, DPI, minimize, dirty flag).
pub fn AppHost::needs_redraw(self : AppHost, dirty : Bool) -> Bool {
  if self.closed {
    return false
  }
  frame_changes(self.win, self.graphics, self.last_dpi, dirty).redraw
}

///|
pub fn AppHost::frame_change_flags(self : AppHost, dirty : Bool) -> (Bool, Bool, Bool) {
  let c = frame_changes(self.win, self.graphics, self.last_dpi, dirty)
  (c.resize, c.reflow, c.redraw)
}

///|
/// Synchronizes graphics surface to current client pixels and tracks DPI
/// changes. Returns true when the application viewport should be refreshed.
pub fn AppHost::sync_window(self : AppHost) -> Result[Bool, String] {
  if self.closed {
    return Ok(false)
  }
  let w_px = self.win.width_px()
  let h_px = self.win.height_px()
  if w_px <= 0 || h_px <= 0 || self.win.is_minimized() {
    return Ok(false)
  }
  let mut changed = false
  if w_px != self.graphics.width_px() || h_px != self.graphics.height_px() {
    match self.graphics.resize(w_px, h_px) {
      Err(e) => return Err("host resize: " + e)
      Ok(_) => ()
    }
    self.last_dpi = self.win.dpi()
    changed = true
  } else if self.win.dpi() != self.last_dpi {
    self.last_dpi = self.win.dpi()
    changed = true
  }
  Ok(changed)
}
///|
/// Renders the supplied snapshot + vector requests on the shared graphics
/// stack, presents it and records a frame trace record. The caller must check
/// `needs_redraw` and call `sync_window` before building the snapshot.
pub fn AppHost::render_and_present(
  self : AppHost,
  snapshot : @c.FrameSnapshot,
  vectors : Array[@vg.VectorDrawRequest],
  layout_us : Int64,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[Bool, String] {
  if self.closed {
    return Ok(false)
  }
  let seq = self.seq + 1L
  let frame_start_us = @tracing.qpc_now_us()
  let _ = now_us
  match
    self.tracer.begin_frame_ex(
      seq,
      self.input_seq,
      self.state_version,
      seq,
      frame_start_us,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.tracer.note_input_timing(
    self.frame_input_received_us,
    self.frame_input_applied_us,
    self.frame_input_source,
  )
  let t_draw0 = @tracing.qpc_now_us()
  ignore(self.tracer.record_phase("input", 0L, self.pending_input_us))
  ignore(self.tracer.record_phase("layout", 0L, layout_us.max(0L)))
  match self.tracer.begin_gpu_range(seq, "render_vectors_d2d") {
    Ok(_) => ()
    Err(_) => ()
  }
  let render_stats = match
    self.graphics.render_to_backbuffer_with_vectors_detailed(
      snapshot, vectors, layout_us,
    ) {
    Err(err) => {
      ignore(self.tracer.end_gpu_range())
      return Err("host render: " + err.to_string())
    }
    Ok(s) => s
  }
  ignore(self.tracer.end_gpu_range())
  let t_draw1 = @tracing.qpc_now_us()
  ignore(self.tracer.record_phase("draw", 0L, (t_draw1 - t_draw0).max(0L)))
  self.tracer.note_snapshot_time(t_draw1)
  let present_begin_us = @tracing.qpc_now_us()
  self.tracer.note_present_begin(present_begin_us)
  let present = match self.graphics.present_detailed(sync_interval) {
    Err(err) => return Err("host present: " + err.to_string())
    Ok(p) => p
  }
  let stats : @c.RenderStats = {
    seq: render_stats.seq,
    layout_us: render_stats.layout_us,
    paint_us: render_stats.paint_us,
    present_us: present.elapsed_us,
  }
  let frame_end_us = @tracing.qpc_now_us()
  self.last_frame_us = (frame_end_us - frame_start_us).max(0L)
  self.last_render_stats = Some(stats)
  self.tracer.note_present(
    self.graphics.borrowed_swapchain_ptr(),
    seq,
    stats.present_us,
  )
  self.tracer.note_queue_sync("synchronous_not_applicable")
  ignore(self.tracer.finish_frame(frame_end_us))
  self.seq = seq
  self.pending_input_us = 0L
  self.frame_input_received_us = 0L
  self.frame_input_applied_us = 0L
  self.frame_input_source = "none"
  Ok(true)
}

///|
pub fn AppHost::render_offscreen(
  self : AppHost,
  snapshot : @c.FrameSnapshot,
  vectors : Array[@vg.VectorDrawRequest],
  layout_us : Int64,
) -> Result[@c.RenderStats, String] {
  match
    self.graphics.render_to_backbuffer_with_vectors_detailed(
      snapshot, vectors, layout_us,
    ) {
    Ok(s) => Ok(s)
    Err(e) => Err(e.to_string())
  }
}
///|
pub fn AppHost::read_pixel_at_dip(
  self : AppHost,
  x : Double,
  y : Double,
) -> Result[UInt32, String] {
  let px = @c.r3_dip_to_px(x, self.win.dpi()).round().to_int()
  let py = @c.r3_dip_to_px(y, self.win.dpi()).round().to_int()
  self.graphics.read_offscreen_pixel(px, py)
}

///|
pub fn AppHost::last_render_stats(self : AppHost) -> @c.RenderStats? {
  self.last_render_stats
}

///|
pub fn AppHost::last_frame_us(self : AppHost) -> Int64 {
  self.last_frame_us
}

///|
pub fn AppHost::last_input_us(self : AppHost) -> Int64 {
  self.last_input_us
}

///|
pub fn AppHost::wait_for_message(self : AppHost) -> Unit {
  if !self.closed {
    self.win.wait_for_message()
  }
}

///|
pub fn AppHost::should_close(self : AppHost) -> Bool {
  self.closed || self.win.should_close()
}

///|
pub fn AppHost::request_close(self : AppHost) -> Unit {
  if !self.closed {
    self.win.request_close()
  }
}

///|
pub fn AppHost::resize_window(self : AppHost, w : Double, h : Double) -> Result[Unit, String] {
  match self.win.resize(w, h) {
    Ok(_) => Ok(())
    Err(e) => Err("resize window: " + e.message())
  }
}

///|
pub fn AppHost::minimize(self : AppHost) -> Result[Unit, String] {
  match self.win.minimize() {
    Ok(_) => Ok(())
    Err(e) => Err("minimize window: " + e.message())
  }
}

///|
pub fn AppHost::restore(self : AppHost) -> Result[Unit, String] {
  match self.win.restore() {
    Ok(_) => Ok(())
    Err(e) => Err("restore window: " + e.message())
  }
}

///|
pub fn AppHost::trace_records(self : AppHost) -> Array[R4FrameRecord] {
  self.tracer.records()
}

///|
pub fn AppHost::trace_jsonl(self : AppHost) -> String {
  self.tracer.export_jsonl()
}

///|
pub fn AppHost::reset_trace_records(self : AppHost) -> Unit {
  self.tracer.reset_records()
}

///|
pub fn AppHost::trace_etw_enabled(self : AppHost) -> Bool {
  self.tracer.etw_enabled()
}

///|
pub fn AppHost::trace_gpu_ring_available(self : AppHost) -> Bool {
  self.tracer.gpu_ring_available()
}

///|
pub fn AppHost::last_record(self : AppHost) -> R4FrameRecord? {
  self.tracer.last_record()
}

///|
pub fn AppHost::close(self : AppHost) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  match self.ime_host {
    Some(host) => host.close()
    None => ()
  }
  self.ime_host = None
  self.system_bridge.release()
  match self.uia_bridge {
    Some(b) => b.close()
    None => ()
  }
  self.uia_bridge = None
  self.tracer.close()
  self.graphics.close()
  self.win.close()
}
