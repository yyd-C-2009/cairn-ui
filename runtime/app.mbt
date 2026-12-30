// End-to-end desktop runtime: Win32 window + DXGI swapchain + Direct2D
// renderer + DirectWrite + texture pool + interactive scene + TaskQueue frame
// byte validation + frame statistics. All GPU resources stay on this single
// owner (UI/main) thread; the task queue only handles owned byte payloads.

///|
fn queue_error_to_string(e : @task_queue.QueueError) -> String {
  match e {
    @task_queue.QueueError::InvalidArgument => "invalid queue argument"
    @task_queue.QueueError::CreateFailed => "queue create failed"
    @task_queue.QueueError::OutOfMemory => "queue out of memory"
    @task_queue.QueueError::Closed => "queue is closed"
    @task_queue.QueueError::Full => "queue is full"
    @task_queue.QueueError::Timeout => "queue timeout"
    @task_queue.QueueError::InvalidFrameSequence => "invalid frame sequence"
  }
}

///|
fn demo_image_bytes(width : Int32, height : Int32) -> Bytes {
  let arr : FixedArray[Byte] = FixedArray::make(width * height * 4, b'\x00')
  for y in 0..<height {
    for x in 0..<width {
      let i = (y * width + x) * 4
      let top = y < height / 2
      let left = x < width / 2
      // Pre-multiplied 50% alpha BGRA quadrants: red, green, blue, white.
      if top && left {
        arr[i] = b'\x00'
        arr[i + 1] = b'\x00'
        arr[i + 2] = b'\x80'
        arr[i + 3] = b'\x80'
      } else if top && !left {
        arr[i] = b'\x00'
        arr[i + 1] = b'\x80'
        arr[i + 2] = b'\x00'
        arr[i + 3] = b'\x80'
      } else if !top && left {
        arr[i] = b'\x80'
        arr[i + 1] = b'\x00'
        arr[i + 2] = b'\x00'
        arr[i + 3] = b'\x80'
      } else {
        arr[i] = b'\x80'
        arr[i + 1] = b'\x80'
        arr[i + 2] = b'\x80'
        arr[i + 3] = b'\x80'
      }
    }
  }
  Bytes::from_array(arr[:])
}

///|
/// End-to-end desktop runtime owner. Constructed on the UI main thread.
#warnings("-pub_struct_all_private")
pub struct DesktopRuntime {
  priv win : @win32_window.Win32Window
  priv graphics : GraphicsStack
  priv scene : Scene
  priv metrics : RuntimeMetrics
  priv queue : @task_queue.TaskQueue
  priv mut seq : Int64
  priv mut closed : Bool
  priv mut minimized : Bool
  priv mut paused_anim_on_minimize : Bool
  priv mut last_dpi : Int32
  priv mut queue_submitted : Int64
  priv mut queue_completed : Int64
  priv mut checksum_mismatches : Int64
  priv mut last_payload_bytes : Int32
  priv mut last_render_stats : @c.RenderStats?
  priv mut last_snapshot_seq : Int64
  priv mut last_input_us : Int64
  priv mut last_submit_us : Int64
  priv mut demo_texture_id : @c.ResourceId?
  priv mut pending_recovery : RecoveryCategory?
}

///|
pub fn DesktopRuntime::create(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
) -> Result[DesktopRuntime, String] {
  DesktopRuntime::create_with_wheel_step(
    visible,
    title,
    width_dip,
    height_dip,
    force_warp,
    @c.R3_DEFAULT_WHEEL_STEP_DIP,
  )
}

///|
pub fn DesktopRuntime::create_with_wheel_step(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  wheel_step_dip : Double,
) -> Result[DesktopRuntime, String] {
  match @c.r3_positive_finite(wheel_step_dip, "wheel_step_dip") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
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
    return Err("window has non-positive client size (\{w_px}x\{h_px})")
  }
  let graphics = match GraphicsStack::create(win.hwnd(), w_px, h_px, force_warp) {
    Err(e) => {
      win.close()
      return Err(e)
    }
    Ok(g) => g
  }
  let scene = match Scene::new_with_wheel_step(
    graphics.as_measure(),
    win.width_dip(),
    win.height_dip(),
    wheel_step_dip,
  ) {
    Err(e) => {
      graphics.close()
      win.close()
      return Err(e)
    }
    Ok(s) => s
  }
  let queue = match @task_queue.TaskQueue::new(16, 2) {
    Err(e) => {
      scene.dispose()
      graphics.close()
      win.close()
      return Err("TaskQueue::new failed: " + queue_error_to_string(e))
    }
    Ok(q) => q
  }
  let runtime : DesktopRuntime = {
    win,
    graphics,
    scene,
    metrics: RuntimeMetrics::new(16_667L),
    queue,
    seq: 0L,
    closed: false,
    minimized: false,
    paused_anim_on_minimize: false,
    last_dpi: win.dpi(),
    queue_submitted: 0L,
    queue_completed: 0L,
    checksum_mismatches: 0L,
    last_payload_bytes: 0,
    last_render_stats: None,
    last_snapshot_seq: 0L,
    last_input_us: 0L,
    last_submit_us: 0L,
    demo_texture_id: None,
    pending_recovery: None,
  }
  match runtime.attach_demo_texture() {
    Err(e) => {
      runtime.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  Ok(runtime)
}

///|
fn DesktopRuntime::attach_demo_texture(
  self : DesktopRuntime,
) -> Result[Unit, String] {
  let bytes = demo_image_bytes(32, 32)
  self.scene.set_image_resource(None)
  let id = match
    self.graphics.create_texture(
      32,
      32,
      @texture_pool.TextureFormat::BGRA8,
      bytes,
    ) {
    Err(e) => return Err("demo texture create failed: " + e)
    Ok(id) => id
  }
  self.demo_texture_id = Some(id)
  self.scene.set_image_resource(Some(id))
  Ok(())
}

///|
fn DesktopRuntime::drain_completions(
  self : DesktopRuntime,
) -> Result[Int32, String] {
  let mut drained = 0
  let mut done = false
  while !done {
    match self.queue.pull_completion() {
      None => done = true
      Some(comp) => {
        self.queue_completed = self.queue_completed + 1L
        let calc = @task_queue.checksum64(comp.payload)
        if calc != comp.checksum {
          self.checksum_mismatches = self.checksum_mismatches + 1L
          return Err("queued frame payload checksum mismatch")
        }
        match comp.status {
          @task_queue.CompletionStatus::Succeeded =>
            if comp.frame_seq > 0L {
              match decode_frame_snapshot(comp.payload) {
                Err(e) =>
                  return Err("queued frame payload decode failed: " + e)
                Ok(snap) =>
                  if snap.seq != comp.frame_seq {
                    return Err(
                      "queued frame sequence mismatch: expected \{comp.frame_seq} got \{snap.seq}",
                    )
                  }
              }
            }
          @task_queue.CompletionStatus::Cancelled => ()
        }
        drained = drained + 1
      }
    }
  }
  Ok(drained)
}

///|
fn DesktopRuntime::sync_queue_metrics(self : DesktopRuntime) -> Unit {
  match self.queue.stats() {
    Ok(s) =>
      self.metrics.record_queue(
        s.submitted,
        s.completed,
        s.replaced,
        self.checksum_mismatches,
        self.last_payload_bytes,
      )
    Err(_) =>
      self.metrics.record_queue(
        self.queue_submitted,
        self.queue_completed,
        0L,
        self.checksum_mismatches,
        self.last_payload_bytes,
      )
  }
}

///|
fn DesktopRuntime::sync_window_state(
  self : DesktopRuntime,
  now_us : Int64,
) -> Result[Unit, String] {
  if self.closed {
    return Ok(())
  }
  let w_px = self.win.width_px()
  let h_px = self.win.height_px()
  let minimized_now = self.win.is_minimized() || w_px <= 0 || h_px <= 0
  if minimized_now {
    if !self.minimized {
      self.minimized = true
      if self.scene.has_active_animation() {
        let paused = self.scene.pause_animation(now_us)
        self.paused_anim_on_minimize = paused > 0
      }
    }
    return Ok(())
  }
  match self.pending_recovery {
    Some(cat) => {
      match self.perform_graphics_recovery(cat) {
        Err(e) => return Err("deferred graphics recovery failed: " + e)
        Ok(_) => ()
      }
    }
    None => ()
  }
  if self.minimized {
    self.minimized = false
    if self.paused_anim_on_minimize {
      ignore(self.scene.resume_animation(now_us))
      self.paused_anim_on_minimize = false
    }
    match self.resize_graphics_with_recovery(w_px, h_px) {
      Err(e) => return Err("restore resize failed: " + e)
      Ok(_) => ()
    }
    self.last_dpi = self.win.dpi()
    self.scene.set_viewport_size(self.win.width_dip(), self.win.height_dip())
    self.scene.mark_all_dirty()
    return Ok(())
  }
  let dpi = self.win.dpi()
  let need_resize = w_px != self.graphics.width_px() ||
    h_px != self.graphics.height_px()
  let need_dpi_refresh = dpi != self.last_dpi
  if need_resize || need_dpi_refresh {
    if need_resize {
      match self.resize_graphics_with_recovery(w_px, h_px) {
        Err(e) => return Err("window resize failed: " + e)
        Ok(_) => ()
      }
    }
    self.last_dpi = dpi
    self.scene.set_viewport_size(self.win.width_dip(), self.win.height_dip())
    self.scene.mark_all_dirty()
  }
  Ok(())
}

///|
/// Pump pending OS messages, convert them to contract input events, dispatch
/// through the component tree and measure input handling time.
pub fn DesktopRuntime::pump_and_dispatch(
  self : DesktopRuntime,
  now_us : Int64,
) -> Result[Int64, String] {
  if self.closed {
    return Ok(0L)
  }
  let mut count = 0L
  let mut done = false
  while !done {
    match self.win.poll_event() {
      None => done = true
      Some(ev) => {
        let started = @task_queue.monotonic_time_us()
        ignore(self.scene.dispatch_event(ev, now_us))
        let finished = @task_queue.monotonic_time_us()
        let elapsed = if finished >= started { finished - started } else { 0L }
        self.last_input_us = elapsed
        self.metrics.record_input_us(elapsed)
        count = count + 1L
      }
    }
  }
  match self.sync_window_state(now_us) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(count)
}

///|
/// Dispatch one synthetic or externally sourced contract event through the
/// runtime scene and record input timing.
pub fn DesktopRuntime::inject_event(
  self : DesktopRuntime,
  ev : @c.InputEvent,
  now_us : Int64,
) -> Result[@input.DispatchReport, String] {
  if self.closed {
    return Err("DesktopRuntime::inject_event: runtime is closed")
  }
  let started = @task_queue.monotonic_time_us()
  let report = self.scene.dispatch_event(ev, now_us)
  let finished = @task_queue.monotonic_time_us()
  let elapsed = if finished >= started { finished - started } else { 0L }
  self.last_input_us = elapsed
  self.metrics.record_input_us(elapsed)
  Ok(report)
}

///|
pub fn DesktopRuntime::inject_wheel_at(
  self : DesktopRuntime,
  x_dip : Double,
  y_dip : Double,
  delta : Double,
  now_us : Int64,
) -> Result[@input.DispatchReport, String] {
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Wheel,
    x: x_dip,
    y: y_dip,
    delta,
    code: 0,
    time_us: now_us,
  }
  self.inject_event(ev, now_us)
}

///|
pub fn DesktopRuntime::inject_click_at(
  self : DesktopRuntime,
  x_dip : Double,
  y_dip : Double,
  now_us : Int64,
) -> Result[@input.DispatchReport, String] {
  let down : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Down,
    x: x_dip,
    y: y_dip,
    delta: 0.0,
    code: 0,
    time_us: now_us,
  }
  let report = match self.inject_event(down, now_us) {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  let up : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Up,
    x: x_dip,
    y: y_dip,
    delta: 0.0,
    code: 0,
    time_us: now_us,
  }
  match self.inject_event(up, now_us) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(report)
}

///|
pub fn DesktopRuntime::needs_frame(self : DesktopRuntime) -> Bool {
  if self.closed || self.minimized {
    false
  } else {
    self.scene.is_dirty() || self.scene.has_active_animation()
  }
}

///|
/// Build a snapshot, validate its frame encoding through the TaskQueue, render
/// to the offscreen target, copy to the swapchain back buffer and present once.
/// Returns Ok(false) when nothing needs redrawing (idle/minimized).
pub fn DesktopRuntime::render_if_needed(
  self : DesktopRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[Bool, String] {
  if self.closed {
    return Ok(false)
  }
  match self.sync_window_state(now_us) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.minimized {
    return Ok(false)
  }
  if self.scene.has_active_animation() {
    ignore(self.scene.sample_animation(now_us))
  }
  if !self.scene.is_dirty() {
    return Ok(false)
  }
  let mut attempt = 0
  while attempt < 2 {
    let seq = self.seq + 1L
    let scale = self.win.scale()
    let frame = match self.scene.build_snapshot(seq, scale) {
      Err(e) => return Err("build_snapshot failed: " + e)
      Ok(f) => f
    }
    let layout_us = self.scene.last_layout_us()
    self.metrics.record_scene_build_us(self.scene.last_build_us())
    let submit_start = @task_queue.monotonic_time_us()
    let payload = encode_frame_snapshot(frame)
    self.last_payload_bytes = payload.length()
    match self.queue.submit_latest_frame(seq, payload, 0L) {
      Ok(_) => ()
      Err(@task_queue.QueueError::Full) => {
        match self.drain_completions() {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        match self.queue.submit_latest_frame(seq, payload, 0L) {
          Ok(_) => ()
          Err(e) =>
            return Err("queue submit latest failed: " + queue_error_to_string(e))
        }
      }
      Err(e) =>
        return Err("queue submit latest failed: " + queue_error_to_string(e))
    }
    self.seq = seq
    self.queue_submitted = self.queue_submitted + 1L
    match self.drain_completions() {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    self.sync_queue_metrics()
    let submit_end = @task_queue.monotonic_time_us()
    let submit_us = if submit_end >= submit_start { submit_end - submit_start } else { 0L }
    self.last_submit_us = submit_us
    self.metrics.record_submit_us(submit_us)
    match self.graphics.render_and_present_detailed(frame, layout_us, sync_interval) {
      Ok(stats) => {
        self.last_snapshot_seq = seq
        self.last_render_stats = Some(stats)
        self.metrics.record_frame(stats, now_us)
        return Ok(true)
      }
      Err(err) =>
        if err.is_recoverable() && attempt == 0 {
          match self.perform_graphics_recovery(err.category) {
            Err(e) => {
              self.close()
              return Err("graphics recovery failed: " + e)
            }
            Ok(None) => return Ok(false)
            Ok(Some(_)) => {
              attempt = attempt + 1
              continue
            }
          }
        } else {
          if err.is_recoverable() {
            self.close()
          }
          return Err("render/present failed: " + err.to_string())
        }
    }
  }
  Ok(false)
}

///|
pub fn DesktopRuntime::step(
  self : DesktopRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[(Int64, Bool), String] {
  let events = match self.pump_and_dispatch(now_us) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let rendered = match self.render_if_needed(now_us, sync_interval) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok((events, rendered))
}

///|
/// Controlled device-loss rebuild for tests/smoke: marks the native device
/// lost, recovers the DXGI device, rebinds the texture pool (bumping
/// generations so old ResourceIds are rejected), recreates the renderer and
/// re-uploads the demo image.
pub fn DesktopRuntime::simulate_device_loss_and_rebuild(
  self : DesktopRuntime,
) -> Result[@dxgi_device.DeviceInfo, String] {
  if self.closed {
    return Err("DesktopRuntime: runtime is closed")
  }
  self.graphics.inject_loss_for_test()
  if !self.graphics.is_device_lost() {
    return Err("device did not enter lost state")
  }
  match self.perform_graphics_recovery(DeviceRemoved) {
    Err(e) => Err(e)
    Ok(None) => Err("recovery deferred (minimized/zero size)")
    Ok(Some(info)) => Ok(info)
  }
}

///|
pub fn DesktopRuntime::request_close(self : DesktopRuntime) -> Unit {
  if !self.closed {
    self.win.request_close()
  }
}

///|
pub fn DesktopRuntime::resize_window(
  self : DesktopRuntime,
  width_dip : Double,
  height_dip : Double,
) -> Result[Unit, String] {
  if self.closed {
    return Err("DesktopRuntime::resize_window: runtime is closed")
  }
  match self.win.resize(width_dip, height_dip) {
    Err(e) => return Err("window resize failed: " + e.message())
    Ok(_) => ()
  }
  match self.sync_window_state(0L) {
    Err(e) => Err(e)
    Ok(_) => Ok(())
  }
}

///|
pub fn DesktopRuntime::minimize_window(
  self : DesktopRuntime,
) -> Result[Unit, String] {
  if self.closed {
    return Err("DesktopRuntime::minimize_window: runtime is closed")
  }
  match self.win.minimize() {
    Err(e) => Err("window minimize failed: " + e.message())
    Ok(_) => Ok(())
  }
}

///|
pub fn DesktopRuntime::restore_window(
  self : DesktopRuntime,
) -> Result[Unit, String] {
  if self.closed {
    return Err("DesktopRuntime::restore_window: runtime is closed")
  }
  match self.win.restore() {
    Err(e) => Err("window restore failed: " + e.message())
    Ok(_) => Ok(())
  }
}

///|
pub fn DesktopRuntime::should_close(self : DesktopRuntime) -> Bool {
  self.closed || self.win.should_close()
}

///|
pub fn DesktopRuntime::is_minimized(self : DesktopRuntime) -> Bool {
  self.minimized || self.win.is_minimized()
}

///|
pub fn DesktopRuntime::is_closed(self : DesktopRuntime) -> Bool {
  self.closed
}

///|
pub fn DesktopRuntime::window_dpi(self : DesktopRuntime) -> Int32 {
  self.win.dpi()
}

///|
pub fn DesktopRuntime::window_scale(self : DesktopRuntime) -> Double {
  self.win.scale()
}

///|
pub fn DesktopRuntime::window_width_px(self : DesktopRuntime) -> Int32 {
  self.win.width_px()
}

///|
pub fn DesktopRuntime::window_height_px(self : DesktopRuntime) -> Int32 {
  self.win.height_px()
}

///|
pub fn DesktopRuntime::window_width_dip(self : DesktopRuntime) -> Double {
  self.win.width_dip()
}

///|
pub fn DesktopRuntime::window_height_dip(self : DesktopRuntime) -> Double {
  self.win.height_dip()
}

///|
pub fn DesktopRuntime::window_hwnd(self : DesktopRuntime) -> UInt64 {
  self.win.hwnd()
}

///|
pub fn DesktopRuntime::device_info(self : DesktopRuntime) -> @dxgi_device.DeviceInfo {
  self.graphics.device_info()
}

///|
pub fn DesktopRuntime::is_warp(self : DesktopRuntime) -> Bool {
  self.graphics.is_warp()
}

///|
pub fn DesktopRuntime::recovery_count(self : DesktopRuntime) -> Int32 {
  self.graphics.recovery_count()
}

///|
pub fn DesktopRuntime::frames_rendered(self : DesktopRuntime) -> Int64 {
  self.graphics.frames_rendered()
}

///|
pub fn DesktopRuntime::last_snapshot_seq(self : DesktopRuntime) -> Int64 {
  self.last_snapshot_seq
}

///|
pub fn DesktopRuntime::last_render_stats(self : DesktopRuntime) -> @c.RenderStats? {
  self.last_render_stats
}

///|
pub fn DesktopRuntime::last_input_us(self : DesktopRuntime) -> Int64 {
  self.last_input_us
}

///|
pub fn DesktopRuntime::last_submit_us(self : DesktopRuntime) -> Int64 {
  self.last_submit_us
}

///|
pub fn DesktopRuntime::queue_submitted_count(self : DesktopRuntime) -> Int64 {
  self.queue_submitted
}

///|
pub fn DesktopRuntime::queue_completed_count(self : DesktopRuntime) -> Int64 {
  self.queue_completed
}

///|
pub fn DesktopRuntime::queue_checksum_mismatches(self : DesktopRuntime) -> Int64 {
  self.checksum_mismatches
}

///|
pub fn DesktopRuntime::metrics_json(self : DesktopRuntime) -> String {
  self.metrics.to_json()
}

///|
pub fn DesktopRuntime::render_summary(self : DesktopRuntime) -> @frame_stats.RenderStatsSummary {
  self.metrics.summary()
}

///|
pub fn DesktopRuntime::frame_series_summary(self : DesktopRuntime) -> @frame_stats.FrameSeriesSummary {
  self.metrics.frame_series_summary()
}

///|
pub fn DesktopRuntime::wait_for_message(self : DesktopRuntime) -> Unit {
  if !self.closed {
    self.win.wait_for_message()
  }
}

///|
pub fn DesktopRuntime::render_summary_json(self : DesktopRuntime) -> String {
  self.metrics.render_summary_json()
}

///|
pub fn DesktopRuntime::frame_series_json(self : DesktopRuntime) -> String {
  self.metrics.frame_series_json()
}

///|
pub fn DesktopRuntime::metrics_sample_count(self : DesktopRuntime) -> Int32 {
  self.metrics.sample_count()
}

///|
pub fn DesktopRuntime::button_id(self : DesktopRuntime) -> Int32 {
  self.scene.button_id()
}

///|
pub fn DesktopRuntime::viewport_id(self : DesktopRuntime) -> Int32 {
  self.scene.viewport_id()
}

///|
pub fn DesktopRuntime::removable_id(self : DesktopRuntime) -> Int32 {
  self.scene.removable_id()
}

///|
pub fn DesktopRuntime::button_bounds(self : DesktopRuntime) -> @c.Rect? {
  self.scene.button_bounds()
}

///|
pub fn DesktopRuntime::viewport_bounds(self : DesktopRuntime) -> @c.Rect? {
  self.scene.viewport_bounds()
}

///|
pub fn DesktopRuntime::removable_bounds(self : DesktopRuntime) -> @c.Rect? {
  self.scene.removable_bounds()
}

///|
pub fn DesktopRuntime::widget_bounds(
  self : DesktopRuntime,
  id : Int32,
) -> @c.Rect? {
  self.scene.widget_bounds(id)
}

///|
pub fn DesktopRuntime::click_count(self : DesktopRuntime) -> Int32 {
  self.scene.click_count()
}

///|
pub fn DesktopRuntime::button_color(self : DesktopRuntime) -> UInt32 {
  self.scene.button_color()
}

///|
pub fn DesktopRuntime::button_label_text(self : DesktopRuntime) -> String {
  self.scene.button_label_text()
}

///|
pub fn DesktopRuntime::wheel_step_dip(self : DesktopRuntime) -> Double {
  self.scene.wheel_step_dip()
}

///|
pub fn DesktopRuntime::scroll_y(self : DesktopRuntime) -> Double {
  self.scene.scroll_y()
}

///|
pub fn DesktopRuntime::max_scroll(self : DesktopRuntime) -> Double {
  self.scene.max_scroll()
}

///|
pub fn DesktopRuntime::animation_progress(self : DesktopRuntime) -> Double {
  self.scene.animation_progress()
}

///|
pub fn DesktopRuntime::is_removed(self : DesktopRuntime) -> Bool {
  self.scene.is_removed()
}

///|
pub fn DesktopRuntime::focus_id(self : DesktopRuntime) -> Int32 {
  self.scene.focus_id()
}

///|
pub fn DesktopRuntime::last_layout_stats(self : DesktopRuntime) -> @layout.LayoutStats {
  self.scene.last_layout_stats()
}

///|
/// Read a single pixel from the last rendered offscreen target at a DIP
/// location (validation helper; not used for presentation).
pub fn DesktopRuntime::read_offscreen_pixel_at_dip(
  self : DesktopRuntime,
  x_dip : Double,
  y_dip : Double,
) -> Result[UInt32, String] {
  let scale = self.win.scale()
  let px = (x_dip * scale).to_int()
  let py = (y_dip * scale).to_int()
  self.graphics.read_offscreen_pixel(px, py)
}

///|
/// Stop frame production, shut down and release the task queue, dispose the
/// reactive/UI scene, release GPU resources, then destroy the window.
pub fn DesktopRuntime::close(self : DesktopRuntime) -> Unit {
  if self.closed {
    return
  }
  // 1. Stop production and wake/join queue consumers.
  self.closed = true
  self.queue.shutdown()
  ignore(self.queue.release())
  // 2. Release UI/GPU resources before destroying the owning window.
  self.scene.dispose()
  self.graphics.close()
  // 3. Destroy the window last.
  self.win.close()
}

///|
/// Shared production/test graphics recovery path. Runs on the owner thread:
/// releases old renderer/target refs, recreates device or target at the current
/// valid client size and DPI, re-uploads scene textures, refreshes resource
/// generations and marks the scene for regeneration. Returns None when
/// minimized/zero-size so recovery is deferred.
fn DesktopRuntime::perform_graphics_recovery(
  self : DesktopRuntime,
  category : RecoveryCategory,
) -> Result[@dxgi_device.DeviceInfo?, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  let w_px = self.win.width_px()
  let h_px = self.win.height_px()
  if self.win.is_minimized() || w_px <= 0 || h_px <= 0 {
    self.pending_recovery = Some(category)
    return Ok(None)
  }
  match self.demo_texture_id {
    Some(old) =>
      if self.graphics.is_texture_valid(old) {
        ignore(self.graphics.release_texture(old))
      }
    None => ()
  }
  self.demo_texture_id = None
  self.scene.set_image_resource(None)
  let info = match category {
    TargetRebuild => self.graphics.rebuild_target(w_px, h_px)
    DeviceRemoved | DeviceReset | Ordinary =>
      self.graphics.rebuild_for_target(w_px, h_px)
  }
  match info {
    Err(e) => return Err(e)
    Ok(i) => {
      self.last_dpi = self.win.dpi()
      match self.attach_demo_texture() {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      self.scene.set_viewport_size(self.win.width_dip(), self.win.height_dip())
      self.scene.mark_all_dirty()
      self.pending_recovery = None
      Ok(Some(i))
    }
  }
}

///|
/// Resize with at most one immediate recovery retry for recoverable graphics
/// errors. Persistent failure closes the runtime safely and returns a
/// diagnosable error.
fn DesktopRuntime::resize_graphics_with_recovery(
  self : DesktopRuntime,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, String] {
  match self.graphics.resize_detailed(width_px, height_px) {
    Ok(_) => Ok(())
    Err(err) =>
      if !err.is_recoverable() {
        Err("graphics resize error: " + err.to_string())
      } else {
        match self.perform_graphics_recovery(err.category) {
          Err(e) => {
            self.close()
            Err("graphics recovery during resize failed: " + e)
          }
          Ok(None) => Ok(())
          Ok(Some(_)) =>
            if self.graphics.width_px() == width_px &&
              self.graphics.height_px() == height_px {
              Ok(())
            } else {
              match self.graphics.resize_detailed(width_px, height_px) {
                Ok(_) => Ok(())
                Err(retry_err) => {
                  self.close()
                  Err("resize retry failed: " + retry_err.to_string())
                }
              }
            }
        }
      }
  }
}

///|
pub fn DesktopRuntime::inject_next_fault_for_test(
  self : DesktopRuntime,
  category : RecoveryCategory,
  stage : String,
  count : Int32,
) -> Unit {
  self.graphics.inject_fault_for_test(category, stage, count)
}

///|
pub fn DesktopRuntime::demo_texture_id(self : DesktopRuntime) -> @c.ResourceId? {
  self.demo_texture_id
}

///|
pub fn DesktopRuntime::is_texture_valid(self : DesktopRuntime, id : @c.ResourceId) -> Bool {
  self.graphics.is_texture_valid(id)
}
