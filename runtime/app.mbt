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
pub(all) struct FinalQueueStats {
  submitted : Int64
  completed : Int64
  replaced : Int64
  cancelled : Int64
  failed : Int64
  pending : Int64
  validation_errors : Int64
  frames_rendered : Int64
  timed_out : Bool
  finalized : Bool
}

///|
pub fn validate_queue_final(
  submitted : Int64,
  completed : Int64,
  rendered_frames : Int64,
  pending : Int64,
  failed : Int64,
  cancelled : Int64,
  replaced : Int64,
  validation_errors : Int64,
) -> Result[Unit, String] {
  if submitted != completed {
    return Err(
      "queue accounting mismatch: submitted=\{submitted} completed=\{completed}",
    )
  }
  if completed != rendered_frames {
    return Err(
      "queue rendered-frame mismatch: completed=\{completed} frames=\{rendered_frames}",
    )
  }
  if pending != 0L || failed != 0L || cancelled != 0L || replaced != 0L ||
    validation_errors != 0L {
    return Err(
      "queue terminal states not all clear: pending=\{pending} failed=\{failed} cancelled=\{cancelled} replaced=\{replaced} validation_errors=\{validation_errors}",
    )
  }
  Ok(())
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
  priv mut queue_validation_errors : Int64
  priv mut final_queue_stats : FinalQueueStats?
  priv mut r4_tracer : R4FrameTracer
  priv mut r4_trace_active : Bool
  priv mut r4_input_seq : Int64
  priv mut r4_input_time_us : Int64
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
    queue_validation_errors: 0L,
    final_queue_stats: None,
    r4_tracer: R4FrameTracer::new(false),
    r4_trace_active: false,
    r4_input_seq: 0L,
    r4_input_time_us: 0L,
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
fn DesktopRuntime::validate_completion(
  self : DesktopRuntime,
  comp : @task_queue.TaskCompletion,
) -> Result[Unit, String] {
  let calc = @task_queue.checksum64(comp.payload)
  if calc != comp.checksum {
    self.checksum_mismatches = self.checksum_mismatches + 1L
    self.queue_validation_errors = self.queue_validation_errors + 1L
    return Err("queued frame payload checksum mismatch")
  }
  match comp.status {
    @task_queue.CompletionStatus::Succeeded =>
      if comp.frame_seq > 0L {
        match decode_frame_snapshot(comp.payload) {
          Err(e) => {
            self.queue_validation_errors = self.queue_validation_errors + 1L
            return Err("queued frame payload decode failed: " + e)
          }
          Ok(snap) =>
            if snap.seq != comp.frame_seq {
              self.queue_validation_errors = self.queue_validation_errors + 1L
              return Err(
                "queued frame sequence mismatch: expected \{comp.frame_seq} got \{snap.seq}",
              )
            }
        }
      }
    @task_queue.CompletionStatus::Cancelled => ()
  }
  Ok(())
}

///|
fn DesktopRuntime::drain_completions(
  self : DesktopRuntime,
) -> Result[Int32, String] {
  let mut drained = 0
  let mut first_error : String? = None
  let mut done = false
  while !done {
    match self.queue.pull_completion() {
      None => done = true
      Some(comp) => {
        self.queue_completed = self.queue_completed + 1L
        match self.validate_completion(comp) {
          Ok(_) => ()
          Err(e) =>
            match first_error {
              None => first_error = Some(e)
              Some(_) => ()
            }
        }
        drained = drained + 1
      }
    }
  }
  match first_error {
    Some(e) => Err(e)
    None => Ok(drained)
  }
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
        if self.r4_trace_active {
          self.r4_input_seq = self.r4_input_seq + 1L
          self.r4_input_time_us = elapsed
        }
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
    if self.r4_trace_active {
      if attempt == 0 {
        ignore(self.r4_tracer.begin_frame(seq, self.r4_input_seq, seq, now_us))
      }
      let build_us = self.scene.last_build_us()
      let state_us = (build_us - layout_us).max(0L)
      ignore(self.r4_tracer.record_phase("input", 0L, self.r4_input_time_us))
      ignore(self.r4_tracer.record_phase("state", 0L, state_us))
      ignore(self.r4_tracer.record_phase("layout", 0L, layout_us))
    }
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
    if self.r4_trace_active {
      ignore(self.r4_tracer.begin_gpu_range(seq, "render_d2d_blit_present"))
    }
    let render_result = self.graphics.render_and_present_detailed(frame, layout_us, sync_interval)
    if self.r4_trace_active {
      ignore(self.r4_tracer.end_gpu_range())
    }
    match render_result {
      Ok(stats) => {
        self.last_snapshot_seq = seq
        self.last_render_stats = Some(stats)
        if self.r4_trace_active {
          ignore(self.r4_tracer.record_phase("draw", 0L, stats.paint_us))
          self.r4_tracer.note_present(
            self.graphics.borrowed_swapchain_ptr(),
            seq,
            stats.present_us,
          )
          match self.queue.stats() {
            Ok(qs) =>
              self.r4_tracer.note_queue(
                qs.submitted,
                qs.completed,
                qs.replaced,
                qs.cancelled,
                qs.failed,
                qs.pending,
                self.queue_validation_errors,
                self.last_submit_us,
              )
            Err(_) => ()
          }
          ignore(self.r4_tracer.finish_frame(@task_queue.monotonic_time_us()))
        }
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
  // 1. Stop production, bounded-wait/drain completions, capture final stats
  //    before releasing the queue.
  self.closed = true
  self.finalize_queue()
  if self.r4_trace_active {
    self.r4_tracer.close()
    self.r4_trace_active = false
  }
  // 2. Release UI/GPU resources before destroying the owning window.
  self.scene.dispose()
  self.graphics.close()
  // 3. Destroy the window last.
  self.win.close()
}

///|
pub fn DesktopRuntime::final_queue_stats(self : DesktopRuntime) -> FinalQueueStats? {
  self.final_queue_stats
}

///|
pub fn DesktopRuntime::queue_validation_errors(self : DesktopRuntime) -> Int64 {
  self.queue_validation_errors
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

///|
/// Bounded, event-driven queue finalization: stop submitting, drain and wait
/// for workers with a monotonic deadline (no fixed sleeps), shutdown to drop
/// leftovers, consume remaining completions, save final stats, then release.
/// Repeated close is guarded by `closed`.
fn DesktopRuntime::finalize_queue(self : DesktopRuntime) -> Unit {
  let start = @task_queue.monotonic_time_us()
  let deadline = start + 500_000L
  let mut timed_out = false
  let mut first_error : String? = None
  let mut done = false
  while !done {
    match self.drain_completions() {
      Ok(_) => ()
      Err(e) =>
        match first_error {
          None => first_error = Some(e)
          Some(_) => ()
        }
    }
    match self.queue.stats() {
      Err(_) => done = true
      Ok(s) =>
        if s.pending == 0L && s.running == 0L && s.queued_completions == 0L {
          done = true
        } else {
          let now = @task_queue.monotonic_time_us()
          if now >= deadline {
            timed_out = true
            done = true
          } else {
            let rem = (deadline - now).min(50_000L).max(1L)
            match self.queue.wait_completion(rem) {
              Ok(comp) => {
                self.queue_completed = self.queue_completed + 1L
                match self.validate_completion(comp) {
                  Ok(_) => ()
                  Err(e) =>
                    match first_error {
                      None => first_error = Some(e)
                      Some(_) => ()
                    }
                }
              }
              Err(@task_queue.QueueError::Timeout) => ()
              Err(_) => done = true
            }
          }
        }
    }
  }
  self.queue.shutdown()
  match self.drain_completions() {
    Ok(_) => ()
    Err(e) =>
      match first_error {
        None => first_error = Some(e)
        Some(_) => ()
      }
  }
  ignore(first_error)
  match self.queue.stats() {
    Ok(s) => {
      let pending = (s.submitted - s.completed - s.replaced - s.cancelled - s.failed)
        .max(0L)
      let finalized : FinalQueueStats = {
        submitted: s.submitted,
        completed: s.completed,
        replaced: s.replaced,
        cancelled: s.cancelled,
        failed: s.failed,
        pending,
        validation_errors: self.queue_validation_errors,
        frames_rendered: self.graphics.frames_rendered(),
        timed_out,
        finalized: true,
      }
      self.final_queue_stats = Some(finalized)
      self.metrics.record_queue(
        s.submitted,
        s.completed,
        s.replaced,
        self.queue_validation_errors,
        self.last_payload_bytes,
      )
    }
    Err(_) => ()
  }
  ignore(self.queue.release())
}

///|
/// Enables R4 frame tracing on this runtime. ETW provider registration is
/// best-effort (unavailable state is reported by counters); the asynchronous
/// GPU timestamp ring is created on its own device and polled, never waited.
pub fn DesktopRuntime::r4_trace_enable(
  self : DesktopRuntime,
  enable_etw : Bool,
  gpu_warp : Bool,
) -> Result[Unit, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  if self.r4_trace_active {
    self.r4_tracer.close()
  }
  self.r4_tracer = R4FrameTracer::new(enable_etw)
  let _ = gpu_warp
  match self.r4_tracer.enable_gpu_ring_attached(self.graphics.borrowed_id3d11_device_ptr()) {
    Ok(_) => ()
    Err(_) => ()
  }
  self.r4_trace_active = true
  Ok(())
}

///|
pub fn DesktopRuntime::r4_trace_jsonl(self : DesktopRuntime) -> String {
  self.r4_tracer.export_jsonl()
}

///|
pub fn DesktopRuntime::r4_trace_records(self : DesktopRuntime) -> Array[R4FrameRecord] {
  self.r4_tracer.records()
}

///|
pub fn DesktopRuntime::r4_trace_gpu_ring_available(self : DesktopRuntime) -> Bool {
  self.r4_tracer.gpu_ring_available()
}

///|
pub fn DesktopRuntime::r4_trace_etw_enabled(self : DesktopRuntime) -> Bool {
  self.r4_tracer.etw_enabled()
}

///|
/// Summary line used by smoke validation: frame/input/snapshot/present counts,
/// queue conservation and tracing availability/missing fields.
pub fn DesktopRuntime::r4_trace_summary_line(self : DesktopRuntime) -> String {
  let recs = self.r4_tracer.records()
  let mut last_input = 0L
  let mut last_snapshot = 0L
  let mut last_presented = 0L
  let mut display_known = 0
  let mut display_missing = 0
  let mut refresh_clock_known = 0
  let mut gpu_ready = 0
  let mut replaced = 0L
  let mut last_etw = false
  for r in recs {
    last_input = r.input_seq
    last_snapshot = r.snapshot_seq
    last_presented = r.submission_seq
    if r.display_event_valid {
      display_known = display_known + 1
    } else {
      display_missing = display_missing + 1
    }
    if r.refresh_clock_qpc_us > 0L {
      refresh_clock_known = refresh_clock_known + 1
    }
    if r.gpu_status == "ready" {
      gpu_ready = gpu_ready + 1
    }
    replaced = r.queue_replaced
    last_etw = r.etw_enabled
  }
  let gpu_ring_seen = self.r4_tracer.gpu_ring_available() || gpu_ready > 0
  let etw_seen = self.r4_tracer.etw_enabled() || last_etw
  let fq = self.final_queue_stats
  let queue_line = match fq {
    Some(s) =>
      "submitted=\{s.submitted} completed=\{s.completed} replaced=\{s.replaced} cancelled=\{s.cancelled} failed=\{s.failed} pending=\{s.pending} validation_errors=\{s.validation_errors}"
    None => "submitted=\{self.queue_submitted} completed=\{self.queue_completed} replaced=\{replaced} pending=live"
  }
  "R4_TRACE frames=\{recs.length()} last_input=\{last_input} last_snapshot=\{last_snapshot} last_submission=\{last_presented} display_observed=\{display_known} display_missing=\{display_missing} refresh_clock=\{refresh_clock_known} gpu_ready=\{gpu_ready} etw=\{etw_seen} gpu_ring=\{gpu_ring_seen} \{queue_line}"
}

///|
/// Production R4.2 check: builds a real control surface with the window's
/// DirectWrite measure, lays out Row/Column/Stack/Grid panels through the
/// batch container entry and layout tree, dispatches a pointer click through
/// the input dispatcher and verifies the reactive click counter.
pub fn DesktopRuntime::r4_ui_smoke_line(self : DesktopRuntime) -> Result[String, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  let measure = self.graphics.as_measure()
  let surface = match R4UiSurface::new(measure, 420.0, 300.0, @theme.ThemeMode::Light) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  match surface.add_panel(1, @containers.ContainerKind::Column, 8.0, 8.0, 1) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.add_button(1, 101, "R4 OK") {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.add_checkbox(1, 102, "R4 Check", false) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.add_slider(1, 103, 0.0, 100.0, 1.0, 25.0) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.layout(420.0, 300.0) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  let b = match surface.widget_bounds(101) {
    Some(r) => r
    None => {
      surface.dispose()
      return Err("r4 ui button bounds missing")
    }
  }
  let cx = b.x + b.w / 2.0
  let cy = b.y + b.h / 2.0
  ignore(surface.pointer_down(cx, cy, 1_000L))
  ignore(surface.pointer_up(cx, cy, 2_000L))
  let clicks = surface.click_count()
  let ops = surface.draw().length()
  let stats = surface.last_layout_stats()
  surface.dispose()
  if clicks != 1 || ops <= 0 || stats.total_nodes <= 0 {
    return Err(
      "r4 ui self-check failed: clicks=\{clicks} ops=\{ops} nodes=\{stats.total_nodes}",
    )
  }
  Ok(
    "R4_UI controls=3 clicks=\{clicks} ops=\{ops} layout_nodes=\{stats.total_nodes} recomputed=\{stats.recomputed_nodes}",
  )
}

///|
/// Production R4.3 check: variable-height virtual list over the runtime node
/// pool with wheel scrolling, reuse plan, incremental redraw parity against a
/// full reference frame and bounded texture/node resources.
pub fn DesktopRuntime::r4_virtual_smoke_line(self : DesktopRuntime) -> Result[String, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  let view = match R4VirtualView::new(28.0, 4, 320.0, 160.0, @c.R3_DEFAULT_WHEEL_STEP_DIP) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  view.set_count(400)
  for i in 0..<400 {
    ignore(view.correct_row_height(i, 20.0 + (i % 5).to_double() * 4.0))
  }
  view.enable_pixel_parity(true)
  ignore(view.sync())
  ignore(view.jump_to_offset(300.0))
  ignore(view.sync())
  let tex_before = view.texture_allocations()
  let r0 = match view.wheel(-0.5, 10_000L) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let rep = match view.sync() {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  let (identical, mismatches) = view.last_pixel_diff()
  let created = view.created_total()
  let released = view.released_total()
  let active = view.active_node_count()
  let reason = rep.redraw_reason
  let full = rep.redraw_full
  let area = rep.repaint_area
  let live = view.texture_live()
  if full || !identical || mismatches != 0 || active <= 0 ||
    live != active || created - released != active {
    return Err(
      "r4 virtual self-check failed: full=\{full} reason=\{reason} identical=\{identical} mismatches=\{mismatches} active=\{active} live=\{live} created=\{created} released=\{released}",
    )
  }
  let _ = tex_before
  Ok(
    "R4_VIRTUAL active=\{active} created=\{created} released=\{released} reason=\{reason} parity=identical area=\{area} textures_live=\{live}",
  )
}

///|
/// Production R4.4 check: TextBuffer + Editor with DirectWrite-backed hit
/// tester, isolated mock clipboard, undo/redo and the native hidden IME host
/// driving the editor (composition, commit, candidate px, lifecycle pairing).
pub fn DesktopRuntime::r4_editor_smoke_line(self : DesktopRuntime) -> Result[String, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  let engine = self.graphics.r4_text_engine()
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match
    R4EditorSession::new("Cairn R4 editor\nsecond line", engine, clip_iface, 16.0, 140.0, 360.0, self.win.dpi()) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let ime_before = @ime.ime_live_counters()
  match session.open_ime_host("Cairn R4 IME smoke", 320.0, 200.0, true) {
    Err(e) => {
      session.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  let backend = session.ime_backend_name()
  ignore(session.ime_test_focus())
  ignore(session.ime_test_start())
  ignore(session.ime_test_update("zhong", 5))
  let preedit = session.preedit()
  let cand_px = match session.ime_candidate_px() {
    Some(r) => r
    None => {
      session.dispose()
      return Err("ime candidate px missing")
    }
  }
  ignore(session.ime_test_commit("中"))
  ignore(session.ime_test_start())
  ignore(session.ime_test_commit("中"))
  let typed = session.utf16_len()
  session.close_ime_host()
  let ime_after = @ime.ime_live_counters()
  if ime_after.to_string() != ime_before.to_string() {
    session.dispose()
    return Err(
      "IME lifecycle unbalanced: before=\{ime_before.to_string()} after=\{ime_after.to_string()}",
    )
  }
  // Keyboard edit + undo/redo must not export full text.
  ignore(session.key(36, true, false, 1_000L))
  ignore(session.text_input("X", 1_100L))
  let exports_before = session.full_export_count()
  ignore(session.key(90, true, false, 1_200L))
  ignore(session.key(89, true, false, 1_300L))
  let w_e = match engine.try_measure("C", 16.0, 0.0) {
    Ok(m) => m.width
    Err(_) => 9.0
  }
  session.pointer_down(w_e + 2.0, 6.0)
  let caret_hit = session.caret()
  let line_count = session.line_count()
  if preedit != "zhong" || typed < 2 || exports_before != 0 ||
    caret_hit < 0 || line_count < 2 {
    session.dispose()
    return Err(
      "editor smoke failed: preedit=\{preedit} typed=\{typed} exports=\{exports_before} caret=\{caret_hit} lines=\{line_count}",
    )
  }
  let text = session.text()
  let exports = session.full_export_count()
  let exported_chars = session.last_export_chars()
  session.dispose()
  if exports != 1 || exported_chars <= 0 || !text.has_prefix("X中中") {
    return Err(
      "editor export check failed: exports=\{exports} chars=\{exported_chars} text_prefix=\{text[:20]}",
    )
  }
  Ok(
    "R4_EDITOR ime_backend=\{backend} preedit_ok=\{preedit == "zhong"} typed_utf16=\{typed} exports=\{exports} exported_chars=\{exported_chars} lines=\{line_count} cand_px=(\{cand_px.x.to_int()},\{cand_px.y.to_int()})",
  )
}

///|
/// Production R4.4 check: native system services provider lifecycle and UIA
/// bridge exposing a real control surface element to an independent UIA
/// client with Invoke and removal/close invalidation.
pub fn DesktopRuntime::r4_services_smoke_line(self : DesktopRuntime) -> Result[String, String] {
  if self.closed {
    return Err("runtime is closed")
  }
  let sys = match R4SystemBridge::new(self.win.hwnd()) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let sys_line = sys.stats_line()
  sys.release()
  let measure = self.graphics.as_measure()
  let surface = match R4UiSurface::new(measure, 420.0, 260.0, @theme.ThemeMode::Light) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  match surface.add_panel(1, @containers.ContainerKind::Column, 8.0, 8.0, 1) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.add_button(1, 71, "UIA Run") {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match surface.layout(420.0, 260.0) {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  let bridge = match R4UiaBridge::new(420, 260, "Cairn R4 Smoke") {
    Err(e) => {
      surface.dispose()
      return Err(e)
    }
    Ok(b) => b
  }
  match bridge.add_control_node(surface, 71) {
    Err(e) => {
      bridge.close()
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  match bridge.publish() {
    Err(e) => {
      bridge.close()
      surface.dispose()
      return Err(e)
    }
    Ok(_) => ()
  }
  let info = match bridge.query_element("UIA Run") {
    Ok(i) => i
    Err(e) => {
      bridge.close()
      surface.dispose()
      return Err(e)
    }
  }
  let applied = match bridge.invoke_by_name(surface, "UIA Run") {
    Ok(n) => n
    Err(e) => {
      bridge.close()
      surface.dispose()
      return Err(e)
    }
    Ok(n) => n
  }
  let clicks = surface.click_count()
  let uia_stats = bridge.stats_line()
  bridge.close()
  surface.dispose()
  if applied != 1 || clicks != 1 || info.control_type != 50000 ||
    !uia_stats.contains("invoke=") {
    return Err(
      "services smoke failed: applied=\{applied} clicks=\{clicks} type=\{info.control_type} stats=\{uia_stats}",
    )
  }
  Ok(
    "R4_SERVICES \{sys_line} | UIA name=\{info.name} type=\{info.control_type} invoke_applied=\{applied} clicks=\{clicks} closed=true",
  )
}
