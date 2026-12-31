// R4.1 frame tracing wiring: correlates input, frame, snapshot and present
// identifiers, records monotonic time, thread, queue wait/replaced/cancelled/
// failed counters, asynchronous GPU timestamps (poll-only, never blocking) and
// observed display feedback (DXGI frame statistics or DWM vblank timing).
// Missing fields are reported explicitly instead of being fabricated.

///|
extern "C" fn r4_current_thread_id_ffi() -> Int32 = "cairn_r4_current_thread_id"

///|
#borrow(out)
extern "C" fn r4_dwm_timing_ffi(out : FixedArray[Int64]) -> Int32 = "cairn_r4_dwm_timing"

///|
#borrow(out)
extern "C" fn r4_swapchain_frame_stats_ffi(
  swapchain : UInt64,
  out : FixedArray[Int64],
) -> Int32 = "cairn_r4_swapchain_frame_stats"

///|
pub fn r4_current_thread_id() -> Int32 {
  r4_current_thread_id_ffi()
}

///|
/// One exported frame trace row. CPU phase durations are microseconds from
/// the QPC monotonic clock; GPU duration is in microseconds converted from the
/// asynchronous timestamp ring; display fields come from the stated source.
pub(all) struct R4FrameRecord {
  frame_seq : Int64
  input_seq : Int64
  snapshot_seq : Int64
  presented_seq : Int64
  thread_id : Int32
  clock_us : Int64
  phase_input_us : Int64
  phase_state_us : Int64
  phase_layout_us : Int64
  phase_draw_us : Int64
  phase_gpu_us : Int64
  phase_present_us : Int64
  frame_total_us : Int64
  queue_submitted : Int64
  queue_completed : Int64
  queue_replaced : Int64
  queue_cancelled : Int64
  queue_failed : Int64
  queue_pending : Int64
  queue_validation_errors : Int64
  queue_wait_us : Int64
  present_returned : Bool
  display_source : String
  display_qpc_us : Int64
  display_refresh_count : Int64
  display_missing : String
  gpu_status : String
  gpu_device_generation : Int32
  etw_enabled : Bool
}

///|
pub struct R4FrameTracer {
  priv tracer : @tracing.Tracer
  priv records : Array[R4FrameRecord]
  priv mut gpu_ring : @tracing.GpuTimestampRing?
  priv gpu_us : Map[Int64, Int64]
  priv gpu_status : Map[Int64, String]
  priv mut current_seq : Int64
  priv mut current_input_seq : Int64
  priv mut current_snapshot_seq : Int64
  priv mut current_presented_seq : Int64
  priv mut current_thread_id : Int32
  priv mut current_clock_us : Int64
  priv mut p_input : Int64
  priv mut p_state : Int64
  priv mut p_layout : Int64
  priv mut p_draw : Int64
  priv mut p_present : Int64
  priv mut queue_submitted : Int64
  priv mut queue_completed : Int64
  priv mut queue_replaced : Int64
  priv mut queue_cancelled : Int64
  priv mut queue_failed : Int64
  priv mut queue_pending : Int64
  priv mut queue_validation_errors : Int64
  priv mut queue_wait_us : Int64
  priv mut present_returned : Bool
  priv mut display_source : String
  priv mut display_qpc_us : Int64
  priv mut display_refresh_count : Int64
  priv mut display_missing : String
  priv mut frame_active : Bool
  priv mut gpu_begin_error : String
  priv etw_ok : Bool
}

///|
pub fn R4FrameTracer::new(enable_etw : Bool) -> R4FrameTracer {
  let tracer = @tracing.Tracer::new()
  let mut etw_ok = false
  if enable_etw {
    match tracer.etw_enable() {
      Ok(_) => etw_ok = true
      Err(_) => etw_ok = false
    }
  }
  {
    tracer,
    records: [],
    gpu_ring: None,
    gpu_us: {},
    gpu_status: {},
    current_seq: 0L,
    current_input_seq: 0L,
    current_snapshot_seq: 0L,
    current_presented_seq: 0L,
    current_thread_id: 0,
    current_clock_us: 0L,
    p_input: 0L,
    p_state: 0L,
    p_layout: 0L,
    p_draw: 0L,
    p_present: 0L,
    queue_submitted: 0L,
    queue_completed: 0L,
    queue_replaced: 0L,
    queue_cancelled: 0L,
    queue_failed: 0L,
    queue_pending: 0L,
    queue_validation_errors: 0L,
    queue_wait_us: 0L,
    present_returned: false,
    display_source: "not_recorded",
    display_qpc_us: 0L,
    display_refresh_count: 0L,
    display_missing: "",
    frame_active: false,
    gpu_begin_error: "",
    etw_ok,
  }
}

///|
/// Enables the asynchronous GPU timestamp ring on its own D3D11 device. The
/// ring is polled once per frame and never waits for a query.
pub fn R4FrameTracer::enable_gpu_ring(
  self : R4FrameTracer,
  force_warp : Bool,
) -> Result[Unit, String] {
  match @tracing.GpuTimestampRing::create(force_warp) {
    Err(e) => Err(e)
    Ok(ring) => {
      self.gpu_ring = Some(ring)
      Ok(())
    }
  }
}

///|
pub fn R4FrameTracer::gpu_ring_available(self : R4FrameTracer) -> Bool {
  match self.gpu_ring {
    Some(_) => true
    None => false
  }
}

///|
pub fn R4FrameTracer::etw_enabled(self : R4FrameTracer) -> Bool {
  self.etw_ok && self.tracer.etw_enabled()
}

///|
pub fn R4FrameTracer::begin_frame(
  self : R4FrameTracer,
  frame_seq : Int64,
  input_seq : Int64,
  snapshot_seq : Int64,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.tracer.begin_frame(frame_seq) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.current_seq = frame_seq
  self.current_input_seq = input_seq
  self.current_snapshot_seq = snapshot_seq
  self.current_presented_seq = 0L
  self.current_thread_id = r4_current_thread_id()
  self.current_clock_us = now_us
  self.p_input = 0L
  self.p_state = 0L
  self.p_layout = 0L
  self.p_draw = 0L
  self.p_present = 0L
  self.queue_submitted = 0L
  self.queue_completed = 0L
  self.queue_replaced = 0L
  self.queue_cancelled = 0L
  self.queue_failed = 0L
  self.queue_pending = 0L
  self.queue_validation_errors = 0L
  self.queue_wait_us = 0L
  self.present_returned = false
  self.display_source = "not_recorded"
  self.display_qpc_us = 0L
  self.display_refresh_count = 0L
  self.display_missing = ""
  self.gpu_begin_error = ""
  self.frame_active = true
  match self.gpu_ring {
    Some(ring) =>
      match ring.begin(frame_seq, "gpu_execution", self.tracer.device_generation()) {
        Ok(_) => ()
        Err(e) => self.gpu_begin_error = e
      }
    None => self.gpu_begin_error = "gpu_ring_unavailable"
  }
  Ok(())
}

///|
/// Records a named CPU phase in microseconds. Known names also fill the
/// deterministic per-frame fields exported in JSONL.
pub fn R4FrameTracer::record_phase(
  self : R4FrameTracer,
  name : String,
  start_us : Int64,
  end_us : Int64,
) -> Result[Unit, String] {
  let dur = if end_us >= start_us {
    end_us - start_us
  } else {
    0L
  }
  if name == "input" {
    self.p_input = self.p_input + dur
  } else if name == "state" {
    self.p_state = self.p_state + dur
  } else if name == "layout" {
    self.p_layout = self.p_layout + dur
  } else if name == "draw" {
    self.p_draw = self.p_draw + dur
  } else if name == "present" {
    self.p_present = self.p_present + dur
  }
  self.tracer.record_cpu_phase(self.current_seq, name, start_us, end_us)
}

///|
pub fn R4FrameTracer::note_queue(
  self : R4FrameTracer,
  submitted : Int64,
  completed : Int64,
  replaced : Int64,
  cancelled : Int64,
  failed : Int64,
  pending : Int64,
  validation_errors : Int64,
  wait_us : Int64,
) -> Unit {
  self.queue_submitted = submitted
  self.queue_completed = completed
  self.queue_replaced = replaced
  self.queue_cancelled = cancelled
  self.queue_failed = failed
  self.queue_pending = pending
  self.queue_validation_errors = validation_errors
  self.queue_wait_us = wait_us
}

///|
/// Polls the asynchronous GPU timestamp ring and ingests ready completions.
/// Non-blocking: unfinished queries stay pending in the ring.
pub fn R4FrameTracer::poll_gpu(self : R4FrameTracer) -> Int32 {
  match self.gpu_ring {
    None => 0
    Some(ring) => {
      ignore(ring.poll())
      let ready = ring.take_ready()
      for comp in ready {
        ignore(self.tracer.record_gpu_completion(comp))
        let us = if comp.duration_ns >= 0L {
          comp.duration_ns / 1000L
        } else {
          0L
        }
        self.gpu_us.set(comp.frame_seq, us)
        let status = if comp.status == 1 {
          "invalid_frequency"
        } else if comp.status == 0 && comp.valid {
          "ready"
        } else if comp.status == 2 {
          "not_ready"
        } else {
          "error:\{comp.status}"
        }
        self.gpu_status.set(comp.frame_seq, status)
      }
      ready.length()
    }
  }
}

///|
/// Notes a device generation change. Pending GPU queries are dropped (never
/// waited on) and the tracer generation advances.
pub fn R4FrameTracer::note_device_lost(self : R4FrameTracer) -> Int32 {
  self.tracer.device_lost()
}

///|
fn r4_ticks_to_us(ticks : Int64, freq : Int64) -> Int64 {
  if freq <= 0L || ticks <= 0L {
    0L
  } else {
    (ticks / freq) * 1000000L + (ticks % freq) * 1000000L / freq
  }
}

///|
/// Records presentation feedback. `swapchain_ptr` is the borrowed
/// IDXGISwapChain1 pointer (0 when unavailable). DXGI frame statistics are
/// queried first; when the driver does not return them, DWM composition timing
/// provides the observed vblank clock. Fields that cannot be obtained are
/// recorded as missing with the HRESULT.
pub fn R4FrameTracer::note_present(
  self : R4FrameTracer,
  swapchain_ptr : UInt64,
  presented_seq : Int64,
  present_elapsed_us : Int64,
) -> Unit {
  self.current_presented_seq = presented_seq
  self.present_returned = true
  self.p_present = present_elapsed_us
  let freq = @tracing.qpc_frequency()
  let stats : FixedArray[Int64] = FixedArray::make(5, 0L)
  let hr = r4_swapchain_frame_stats_ffi(swapchain_ptr, stats)
  let now_ticks = @tracing.qpc_now_ticks()
  let dwm : FixedArray[Int64] = FixedArray::make(4, 0L)
  let hr_dwm = r4_dwm_timing_ffi(dwm)
  let dwm_sane = hr_dwm == 0 && freq > 0L && dwm[1] > 0L &&
    dwm[1] <= now_ticks + freq / 2L && now_ticks - dwm[1] < freq * 5L
  if dwm_sane {
    // DWM composition timing gives the current vblank clock per frame; on this
    // windowed flip swapchain GetFrameStatistics kept SyncQPCTime/SyncRefresh
    // constant across frames, so it is not used as a per-frame display clock.
    self.display_source = "dwm_vblank"
    self.display_refresh_count = dwm[0]
    self.display_qpc_us = r4_ticks_to_us(dwm[1], freq)
    self.display_missing = "SyncDisplayTime unavailable; dxgi_frame_statistics per-frame sync not used"
  } else {
    let dxgi_sane = hr == 0 && freq > 0L && stats[2] > 0L && stats[3] > 0L &&
      stats[3] <= now_ticks + freq / 2L && now_ticks - stats[3] < freq * 5L
    if dxgi_sane {
      self.display_source = "dxgi_frame_statistics"
      self.display_refresh_count = stats[2]
      self.display_qpc_us = r4_ticks_to_us(stats[3], freq)
      self.display_missing = "SyncDisplayTime=0; dwm_timing hr=\{hr_dwm}"
    } else {
      self.display_source = "unavailable"
      self.display_missing = "dxgi_frame_statistics hr=\{hr}; dwm_timing hr=\{hr_dwm}"
      self.display_qpc_us = 0L
    }
  }
}

///|
/// Finalizes and stores the current frame record. Returns None if no frame is
/// active.
pub fn R4FrameTracer::finish_frame(
  self : R4FrameTracer,
  end_us : Int64,
) -> R4FrameRecord? {
  if !self.frame_active {
    return None
  }
  ignore(self.poll_gpu())
  let seq = self.current_seq
  let gpu_us = match self.gpu_us.get(seq) {
    Some(v) => v
    None => 0L
  }
  let gpu_status = match self.gpu_status.get(seq) {
    Some(s) => s
    None =>
      if self.gpu_begin_error != "" {
        self.gpu_begin_error
      } else if !self.gpu_ring_available() {
        "gpu_ring_unavailable"
      } else {
        "pending_async"
      }
  }
  let total = if end_us >= self.current_clock_us {
    end_us - self.current_clock_us
  } else {
    0L
  }
  let rec : R4FrameRecord = {
    frame_seq: seq,
    input_seq: self.current_input_seq,
    snapshot_seq: self.current_snapshot_seq,
    presented_seq: self.current_presented_seq,
    thread_id: self.current_thread_id,
    clock_us: self.current_clock_us,
    phase_input_us: self.p_input,
    phase_state_us: self.p_state,
    phase_layout_us: self.p_layout,
    phase_draw_us: self.p_draw,
    phase_gpu_us: gpu_us,
    phase_present_us: self.p_present,
    frame_total_us: total,
    queue_submitted: self.queue_submitted,
    queue_completed: self.queue_completed,
    queue_replaced: self.queue_replaced,
    queue_cancelled: self.queue_cancelled,
    queue_failed: self.queue_failed,
    queue_pending: self.queue_pending,
    queue_validation_errors: self.queue_validation_errors,
    queue_wait_us: self.queue_wait_us,
    present_returned: self.present_returned,
    display_source: self.display_source,
    display_qpc_us: self.display_qpc_us,
    display_refresh_count: self.display_refresh_count,
    display_missing: self.display_missing,
    gpu_status,
    gpu_device_generation: self.tracer.device_generation(),
    etw_enabled: self.etw_enabled(),
  }
  self.records.push(rec)
  self.frame_active = false
  Some(rec)
}

///|
pub fn R4FrameTracer::reset_records(self : R4FrameTracer) -> Unit {
  self.records.clear()
}

///|
pub fn R4FrameTracer::records(self : R4FrameTracer) -> Array[R4FrameRecord] {
  self.records.copy()
}

///|
pub fn R4FrameTracer::trace_counters(self : R4FrameTracer) -> @tracing.TraceCounters {
  self.tracer.counters()
}

///|
pub fn R4FrameTracer::gpu_ring_counters(self : R4FrameTracer) -> @tracing.GpuRingCounters? {
  match self.gpu_ring {
    Some(ring) => Some(ring.counters())
    None => None
  }
}

///|
fn r4_json_bool(value : Bool) -> String {
  if value {
    "true"
  } else {
    "false"
  }
}

///|
/// Exports all records as JSONL (one JSON object per line).
pub fn R4FrameTracer::export_jsonl(self : R4FrameTracer) -> String {
  let sb = StringBuilder::new()
  for r in self.records {
    sb.write_string("{\"frame_seq\":\{r.frame_seq}")
    sb.write_string(",\"input_seq\":\{r.input_seq}")
    sb.write_string(",\"snapshot_seq\":\{r.snapshot_seq}")
    sb.write_string(",\"presented_seq\":\{r.presented_seq}")
    sb.write_string(",\"thread_id\":\{r.thread_id}")
    sb.write_string(",\"clock_us\":\{r.clock_us}")
    sb.write_string(",\"phase_input_us\":\{r.phase_input_us}")
    sb.write_string(",\"phase_state_us\":\{r.phase_state_us}")
    sb.write_string(",\"phase_layout_us\":\{r.phase_layout_us}")
    sb.write_string(",\"phase_draw_us\":\{r.phase_draw_us}")
    sb.write_string(",\"phase_gpu_us\":\{r.phase_gpu_us}")
    sb.write_string(",\"phase_present_us\":\{r.phase_present_us}")
    sb.write_string(",\"frame_total_us\":\{r.frame_total_us}")
    sb.write_string(",\"queue_submitted\":\{r.queue_submitted}")
    sb.write_string(",\"queue_completed\":\{r.queue_completed}")
    sb.write_string(",\"queue_replaced\":\{r.queue_replaced}")
    sb.write_string(",\"queue_cancelled\":\{r.queue_cancelled}")
    sb.write_string(",\"queue_failed\":\{r.queue_failed}")
    sb.write_string(",\"queue_pending\":\{r.queue_pending}")
    sb.write_string(",\"queue_validation_errors\":\{r.queue_validation_errors}")
    sb.write_string(",\"queue_wait_us\":\{r.queue_wait_us}")
    sb.write_string(",\"present_returned\":\{r4_json_bool(r.present_returned)}")
    sb.write_string(",\"display_source\":\"\{r.display_source}\"")
    sb.write_string(",\"display_qpc_us\":\{r.display_qpc_us}")
    sb.write_string(",\"display_refresh_count\":\{r.display_refresh_count}")
    sb.write_string(",\"display_missing\":\"\{r.display_missing}\"")
    sb.write_string(",\"gpu_status\":\"\{r.gpu_status}\"")
    sb.write_string(",\"gpu_device_generation\":\{r.gpu_device_generation}")
    sb.write_string(",\"etw_enabled\":\{r4_json_bool(r.etw_enabled)}}")
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
/// Releases the async GPU ring and closes the underlying tracer/ETW provider.
pub fn R4FrameTracer::close(self : R4FrameTracer) -> Unit {
  match self.gpu_ring {
    Some(ring) => {
      ring.release()
      self.gpu_ring = None
    }
    None => ()
  }
  self.tracer.close()
}

///|
/// Ordinary smoke accounting: submitted must equal completed, completed must
/// equal rendered frames, and replaced/cancelled/failed/pending/validation must
/// all be zero. Rejects the 8/7 counterexample.
pub fn r4_check_ordinary_queue(
  submitted : Int64,
  completed : Int64,
  frames : Int64,
  pending : Int64,
  failed : Int64,
  cancelled : Int64,
  replaced : Int64,
  validation_errors : Int64,
) -> Result[Unit, String] {
  validate_queue_final(
    submitted,
    completed,
    frames,
    pending,
    failed,
    cancelled,
    replaced,
    validation_errors,
  )
}

///|
/// Latest-frame accounting permits replaced frames as a legal terminal state:
/// completed + replaced + cancelled + failed must equal submitted and no work
/// may remain pending. It is accepted only where replacement is expected.
pub fn r4_check_replacement_queue(
  submitted : Int64,
  completed : Int64,
  replaced : Int64,
  cancelled : Int64,
  failed : Int64,
  pending : Int64,
) -> Result[Unit, String] {
  if pending != 0L {
    return Err("latest-frame accounting left \{pending} pending tasks")
  }
  let sum = completed + replaced + cancelled + failed
  if sum != submitted {
    return Err(
      "latest-frame terminal conservation mismatch: submitted=\{submitted} terminal=\{sum} completed=\{completed} replaced=\{replaced} cancelled=\{cancelled} failed=\{failed}",
    )
  }
  Ok(())
}

///|
#borrow(out)
extern "C" fn r4_screen_metrics_ffi(out : FixedArray[Int64]) -> Int32 = "cairn_r4_screen_metrics"

///|
/// Primary display native resolution and system DPI.
pub fn r4_screen_metrics() -> (Int32, Int32, Int32) {
  let out : FixedArray[Int64] = FixedArray::make(3, 0L)
  let hr = r4_screen_metrics_ffi(out)
  if hr == 0 && out[0] > 0L && out[1] > 0L && out[2] > 0L {
    (out[0].to_int(), out[1].to_int(), out[2].to_int())
  } else {
    (0, 0, 0)
  }
}

///|
/// Observed display refresh period in microseconds from DWM composition
/// timing (0 when unavailable).
pub fn r4_display_refresh_period_us() -> Int64 {
  let out : FixedArray[Int64] = FixedArray::make(4, 0L)
  let hr = r4_dwm_timing_ffi(out)
  if hr != 0 || out[2] <= 0L {
    return 0L
  }
  let freq = @tracing.qpc_frequency()
  if freq <= 0L {
    return 0L
  }
  out[2] * 1000000L / freq
}

///|
pub fn R4FrameTracer::last_record(self : R4FrameTracer) -> R4FrameRecord? {
  let n = self.records.length()
  if n == 0 {
    None
  } else {
    Some(self.records[n - 1])
  }
}
