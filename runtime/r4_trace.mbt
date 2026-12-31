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
#borrow(out)
extern "C" fn r4_swapchain_last_present_count_ffi(
  swapchain : UInt64,
  out : FixedArray[Int64],
) -> Int32 = "cairn_r4_swapchain_last_present_count"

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
  state_version : Int64
  snapshot_seq : Int64
  submission_seq : Int64
  present_id : Int64
  displayed_present_id : Int64
  /// Legacy field kept equal to submission_seq for JSONL compatibility; it is
  /// NEVER proof that the frame was displayed.
  presented_seq : Int64
  thread_id : Int32
  clock_us : Int64
  input_received_us : Int64
  input_applied_us : Int64
  snapshot_created_us : Int64
  present_begin_us : Int64
  present_return_us : Int64
  display_observed_us : Int64
  refresh_clock_qpc_us : Int64
  input_source : String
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
  queue_mode : String
  present_returned : Bool
  display_source : String
  display_state : String
  display_qpc_us : Int64
  display_refresh_count : Int64
  display_event_valid : Bool
  display_duplicate_ts : Bool
  display_anomaly : String
  display_missing : String
  gpu_status : String
  gpu_device_generation : Int32
  gpu_attached : Bool
  etw_enabled : Bool
}

///|
pub struct R4FrameTracer {
  priv tracer : @tracing.Tracer
  priv records : Array[R4FrameRecord]
  priv mut gpu_ring : @tracing.GpuTimestampRing?
  priv mut gpu_attached : Bool
  priv gpu_us : Map[Int64, Int64]
  priv gpu_status : Map[Int64, String]
  priv mut current_seq : Int64
  priv mut current_input_seq : Int64
  priv mut current_state_version : Int64
  priv mut current_snapshot_seq : Int64
  priv mut current_submission_seq : Int64
  priv mut current_present_id : Int64
  priv mut current_displayed_present_id : Int64
  priv mut current_thread_id : Int32
  priv mut current_clock_us : Int64
  priv mut current_input_received_us : Int64
  priv mut current_input_applied_us : Int64
  priv mut current_input_source : String
  priv mut current_snapshot_created_us : Int64
  priv mut current_present_begin_us : Int64
  priv mut current_present_return_us : Int64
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
  priv mut queue_mode : String
  priv mut present_returned : Bool
  priv mut display_source : String
  priv mut display_state : String
  priv mut display_qpc_us : Int64
  priv mut display_observed_us : Int64
  priv mut refresh_clock_qpc_us : Int64
  priv mut display_refresh_count : Int64
  priv mut display_event_valid : Bool
  priv mut display_duplicate_ts : Bool
  priv mut display_anomaly : String
  priv mut display_missing : String
  priv mut frame_active : Bool
  priv mut gpu_begin_error : String
  priv etw_ok : Bool
  // Cross-frame feedback tracking. `last_display_*` tracks confirmed display
  // events; `last_refresh_*` tracks the display refresh clock separately.
  priv mut last_display_qpc : Int64
  priv mut last_display_present_id : Int64
  priv mut last_refresh_qpc : Int64
  priv mut last_present_refresh_count : Int64
  priv mut last_present_count : Int64
  priv mut display_events_valid : Int64
  priv mut display_duplicates : Int64
  priv mut display_backwards : Int64
  priv mut display_missing_count : Int64
  priv mut present_count_missing : Int64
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
    gpu_attached: false,
    gpu_us: {},
    gpu_status: {},
    current_seq: 0L,
    current_input_seq: 0L,
    current_state_version: 0L,
    current_snapshot_seq: 0L,
    current_submission_seq: 0L,
    current_present_id: 0L,
    current_displayed_present_id: -1L,
    current_thread_id: 0,
    current_clock_us: 0L,
    current_input_received_us: 0L,
    current_input_applied_us: 0L,
    current_input_source: "none",
    current_snapshot_created_us: 0L,
    current_present_begin_us: 0L,
    current_present_return_us: 0L,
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
    queue_mode: "unknown",
    present_returned: false,
    display_source: "not_recorded",
    display_state: "not_recorded",
    display_qpc_us: 0L,
    display_observed_us: 0L,
    refresh_clock_qpc_us: 0L,
    display_refresh_count: 0L,
    display_event_valid: false,
    display_duplicate_ts: false,
    display_anomaly: "",
    display_missing: "",
    frame_active: false,
    gpu_begin_error: "",
    etw_ok,
    last_display_qpc: 0L,
    last_display_present_id: -1L,
    last_refresh_qpc: 0L,
    last_present_refresh_count: -1L,
    last_present_count: -1L,
    display_events_valid: 0L,
    display_duplicates: 0L,
    display_backwards: 0L,
    display_missing_count: 0L,
    present_count_missing: 0L,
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
/// Attaches the GPU timestamp ring to the real render device (the same
/// ID3D11Device/immediate context used by the D2D renderer and blit). This is
/// the only path considered production GPU measurement evidence.
pub fn R4FrameTracer::enable_gpu_ring_attached(
  self : R4FrameTracer,
  device_ptr : UInt64,
) -> Result[Unit, String] {
  match @tracing.GpuTimestampRing::create_attached(device_ptr) {
    Err(e) => Err(e)
    Ok(ring) => {
      self.gpu_ring = Some(ring)
      self.gpu_attached = true
      Ok(())
    }
  }
}

///|
pub fn R4FrameTracer::gpu_attached(self : R4FrameTracer) -> Bool {
  self.gpu_attached
}

///|
pub fn R4FrameTracer::device_generation(self : R4FrameTracer) -> Int32 {
  self.tracer.device_generation()
}

///|
/// Issues the begin GPU timestamp marker on the shared render device for the
/// current frame. Non-blocking; no Flush is forced.
pub fn R4FrameTracer::begin_gpu_range(
  self : R4FrameTracer,
  frame_seq : Int64,
  name : String,
) -> Result[Unit, String] {
  match self.gpu_ring {
    None => {
      self.gpu_begin_error = "gpu_ring_unavailable"
      Err("gpu_ring_unavailable")
    }
    Some(ring) =>
      match ring.begin_range(frame_seq, name, self.tracer.device_generation()) {
        Ok(_) => Ok(())
        Err(e) => {
          self.gpu_begin_error = e
          Err(e)
        }
      }
  }
}

///|
pub fn R4FrameTracer::end_gpu_range(self : R4FrameTracer) -> Bool {
  match self.gpu_ring {
    None => false
    Some(ring) => ring.end_range()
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
  self.begin_frame_ex(frame_seq, input_seq, input_seq, snapshot_seq, now_us)
}

///|
pub fn R4FrameTracer::begin_frame_ex(
  self : R4FrameTracer,
  frame_seq : Int64,
  input_seq : Int64,
  state_version : Int64,
  snapshot_seq : Int64,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.tracer.begin_frame(frame_seq) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.current_seq = frame_seq
  self.current_input_seq = input_seq
  self.current_state_version = state_version
  self.current_snapshot_seq = snapshot_seq
  self.current_submission_seq = 0L
  self.current_present_id = -1L
  self.current_displayed_present_id = -1L
  self.current_thread_id = r4_current_thread_id()
  self.current_clock_us = now_us
  self.current_input_received_us = 0L
  self.current_input_applied_us = 0L
  self.current_input_source = "none"
  self.current_snapshot_created_us = 0L
  self.current_present_begin_us = 0L
  self.current_present_return_us = 0L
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
  self.queue_mode = "unknown"
  self.present_returned = false
  self.display_source = "not_recorded"
  self.display_state = "not_recorded"
  self.display_qpc_us = 0L
  self.display_observed_us = 0L
  self.refresh_clock_qpc_us = 0L
  self.display_refresh_count = 0L
  self.display_event_valid = false
  self.display_duplicate_ts = false
  self.display_anomaly = ""
  self.display_missing = ""
  self.gpu_begin_error = ""
  self.frame_active = true
  if self.gpu_attached {
    // Production path: the caller issues begin_gpu_range/end_gpu_range around
    // the real render work on the same immediate context.
    return Ok(())
  }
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
/// Attaches the input event that first changed the state sampled by this frame.
/// `received_us` is the OS/input timestamp, `applied_us` the CPU time after the
/// state update; `source` is "os", "injected" or "internal".
pub fn R4FrameTracer::note_input_timing(
  self : R4FrameTracer,
  received_us : Int64,
  applied_us : Int64,
  source : String,
) -> Unit {
  if self.current_input_received_us == 0L {
    self.current_input_received_us = received_us
    self.current_input_applied_us = applied_us
    self.current_input_source = source
  } else {
    self.current_input_applied_us = applied_us.max(self.current_input_applied_us)
  }
}

///|
pub fn R4FrameTracer::note_snapshot_time(self : R4FrameTracer, snapshot_us : Int64) -> Unit {
  self.current_snapshot_created_us = snapshot_us
}

///|
pub fn R4FrameTracer::note_present_begin(self : R4FrameTracer, begin_us : Int64) -> Unit {
  self.current_present_begin_us = begin_us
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
  self.queue_mode = "task_queue"
}

///|
/// Marks this runtime as synchronous with no frame queue; queue conservation is
/// explicitly not applicable instead of proving itself with fabricated zeros.
pub fn R4FrameTracer::note_queue_sync(self : R4FrameTracer, mode : String) -> Unit {
  self.queue_mode = mode
  self.queue_submitted = 0L
  self.queue_completed = 0L
  self.queue_replaced = 0L
  self.queue_cancelled = 0L
  self.queue_failed = 0L
  self.queue_pending = 0L
  self.queue_validation_errors = 0L
  self.queue_wait_us = 0L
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
        let stale = comp.device_generation != self.tracer.device_generation()
        let us = if stale {
          0L
        } else if comp.duration_ns >= 1000L {
          comp.duration_ns / 1000L
        } else if comp.status == 0 && comp.valid && comp.duration_ns > 0L {
          1L
        } else {
          0L
        }
        let status = if stale {
          "stale_device_generation"
        } else if comp.status == 1 {
          "invalid_frequency"
        } else if comp.status == 2 {
          "disjoint_invalid"
        } else if comp.status == 4 {
          "backward_timestamp"
        } else if comp.status == 5 {
          "poll_error"
        } else if comp.status == 0 && comp.valid {
          "ready"
        } else if comp.status == 3 {
          "pending_async"
        } else {
          "error:\{comp.status}"
        }
        self.gpu_us.set(comp.frame_seq, us)
        self.gpu_status.set(comp.frame_seq, status)
        // Backfill any already-finished record for this frame id.
        for i in 0..<self.records.length() {
          if self.records[i].frame_seq == comp.frame_seq {
            let r = self.records[i]
            self.records[i] = {
              ..r,
              phase_gpu_us: us,
              gpu_status: status,
              gpu_device_generation: comp.device_generation,
            }
          }
        }
      }
      ready.length()
    }
  }
}

///|
/// Notes a device generation change. Pending GPU queries are dropped (never
/// waited on) and the tracer generation advances.
pub fn R4FrameTracer::note_device_lost(self : R4FrameTracer) -> Int32 {
  // Pending queries are tagged with the old generation and rejected on poll.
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
/// Applies one display feedback sample. Only a timestamp that is new, strictly
/// increasing and associated with a present id that has not already been
/// reported becomes a valid display event. Duplicate, reused and backwards
/// feedback are recorded as invalid anomalies (never counted and never
/// silently dropped).
pub fn R4FrameTracer::apply_display_feedback(
  self : R4FrameTracer,
  present_id : Int64,
  display_qpc_us : Int64,
  refresh_count : Int64,
  source : String,
) -> Unit {
  if display_qpc_us <= 0L {
    self.display_source = source
    self.display_state = "display_missing"
    self.display_event_valid = false
    self.current_displayed_present_id = -1L
    self.display_missing_count = self.display_missing_count + 1
    self.display_missing = "display feedback timestamp unavailable (source=\{source})"
    return
  }
  let reused_id = present_id > 0L && present_id == self.last_display_present_id
  let duplicate_ts = self.last_display_qpc > 0L && display_qpc_us == self.last_display_qpc
  let backwards = self.last_display_qpc > 0L && display_qpc_us < self.last_display_qpc
  if reused_id || duplicate_ts || backwards {
    self.display_source = source
    self.display_event_valid = false
    self.display_duplicate_ts = duplicate_ts || reused_id
    self.current_displayed_present_id = -1L
    self.display_qpc_us = 0L
    self.display_observed_us = 0L
    self.display_refresh_count = refresh_count
    if backwards {
      self.display_backwards = self.display_backwards + 1
      self.display_state = "display_backwards_timestamp"
      self.display_anomaly = "display_timestamp_backwards"
      self.display_missing = "display timestamp went backwards; not a valid display event"
    } else if reused_id {
      self.display_duplicates = self.display_duplicates + 1
      self.display_state = "display_feedback_reused"
      self.display_anomaly = "same_present_feedback_reused"
      self.display_missing = "same display feedback queried repeatedly; not counted as a new display event"
    } else {
      self.display_duplicates = self.display_duplicates + 1
      self.display_state = "display_duplicate_timestamp"
      self.display_anomaly = "duplicate_display_timestamp"
      self.display_missing = "display timestamp identical to previous display event; not an independent display event"
    }
    return
  }
  self.display_source = source
  self.display_state = "display_observed"
  self.display_event_valid = true
  self.display_duplicate_ts = false
  self.display_anomaly = ""
  self.current_displayed_present_id = present_id
  self.display_qpc_us = display_qpc_us
  self.display_observed_us = display_qpc_us
  self.refresh_clock_qpc_us = display_qpc_us
  self.display_refresh_count = refresh_count
  self.last_display_qpc = display_qpc_us
  self.last_display_present_id = present_id
  self.display_events_valid = self.display_events_valid + 1
}

///|
/// Test hook: sets the submission/present identity without a swapchain.
pub fn R4FrameTracer::note_present_identity_for_test(
  self : R4FrameTracer,
  submission_seq : Int64,
  present_id : Int64,
  present_elapsed_us : Int64,
) -> Unit {
  self.current_submission_seq = submission_seq
  self.current_present_id = present_id
  self.present_returned = true
  self.p_present = present_elapsed_us
  let now = @tracing.qpc_now_us()
  if self.current_present_begin_us == 0L {
    self.current_present_begin_us = now - present_elapsed_us.max(0L)
  }
  self.current_present_return_us = now
}

///|
/// Test hook: ingests an explicit display feedback sample through the same
/// classifier used by real swapchain queries.
pub fn R4FrameTracer::note_display_feedback_for_test(
  self : R4FrameTracer,
  present_id : Int64,
  display_qpc_us : Int64,
  refresh_count : Int64,
  source : String,
) -> Unit {
  if self.current_present_id < 0L {
    self.current_present_id = present_id
  }
  self.apply_display_feedback(present_id, display_qpc_us, refresh_count, source)
}

///|
pub fn R4FrameTracer::display_counters(self : R4FrameTracer) -> (Int64, Int64, Int64, Int64) {
  (
    self.display_events_valid,
    self.display_duplicates,
    self.display_backwards,
    self.display_missing_count,
  )
}

///|
/// Records presentation feedback. `swapchain_ptr` is the borrowed
/// IDXGISwapChain1 pointer (0 when unavailable); `submitted_seq` is recorded as
/// submission_seq only. GetLastPresentCount gives the OS present identity;
/// GetFrameStatistics is used only when its PresentCount matches that identity,
/// PresentRefreshCount advanced, and SyncRefreshCount equals PresentRefreshCount
/// (so SyncQPCTime actually belongs to that refresh). Otherwise DWM
/// qpcVBlank is recorded only as a refresh clock, never as a displayed frame.
pub fn R4FrameTracer::note_present(
  self : R4FrameTracer,
  swapchain_ptr : UInt64,
  submitted_seq : Int64,
  present_elapsed_us : Int64,
) -> Unit {
  self.current_submission_seq = submitted_seq
  self.present_returned = true
  self.p_present = present_elapsed_us
  let now_us = @tracing.qpc_now_us()
  self.current_present_return_us = now_us
  if self.current_present_begin_us == 0L {
    self.current_present_begin_us = (now_us - present_elapsed_us.max(0L)).max(0L)
  }
  let freq = @tracing.qpc_frequency()
  let stats : FixedArray[Int64] = FixedArray::make(5, 0L)
  let hr = r4_swapchain_frame_stats_ffi(swapchain_ptr, stats)
  let pc : FixedArray[Int64] = FixedArray::make(1, -1L)
  let hr_pc = r4_swapchain_last_present_count_ffi(swapchain_ptr, pc)
  if hr_pc == 0 && pc[0] >= 0L {
    self.current_present_id = pc[0]
    if pc[0] == self.last_present_count && self.last_present_count >= 0L {
      self.present_count_missing = self.present_count_missing + 1
    }
    self.last_present_count = pc[0]
  } else {
    self.current_present_id = -1L
    self.present_count_missing = self.present_count_missing + 1
  }
  let now_ticks = @tracing.qpc_now_ticks()
  let stats_sane = hr == 0 && freq > 0L && stats[0] >= 0L && stats[2] > 0L &&
    stats[3] > 0L && stats[3] <= now_ticks + freq / 2L &&
    now_ticks - stats[3] < freq * 5L
  let same_present = stats_sane && self.current_present_id > 0L &&
    stats[0] == self.current_present_id
  let new_refresh = same_present && stats[1] > 0L &&
    stats[1] != self.last_present_refresh_count
  let sync_is_present_refresh = new_refresh && stats[1] == stats[2]
  if sync_is_present_refresh {
    let display_us = r4_ticks_to_us(stats[3], freq)
    self.apply_display_feedback(
      self.current_present_id,
      display_us,
      stats[1],
      "dxgi_frame_statistics",
    )
    self.last_present_refresh_count = stats[1]
    return
  }
  let dxgi_reason = if swapchain_ptr == 0UL {
    "swapchain_unavailable"
  } else if hr != 0 {
    "dxgi_frame_statistics hr=\{hr}"
  } else if !stats_sane {
    "dxgi_frame_statistics invalid present/refresh timestamps"
  } else if self.current_present_id <= 0L {
    "GetLastPresentCount unavailable hr=\{hr_pc}"
  } else if stats[0] != self.current_present_id {
    "dxgi PresentCount=\{stats[0]} != present_id=\{self.current_present_id}"
  } else if stats[1] == self.last_present_refresh_count {
    "dxgi PresentRefreshCount unchanged (\{stats[1]}); feedback not advanced"
  } else if stats[1] != stats[2] {
    "dxgi SyncRefreshCount=\{stats[2]} != PresentRefreshCount=\{stats[1]} (SyncQPCTime is not display time)"
  } else {
    "dxgi_frame_statistics not usable"
  }
  if stats[0] >= 0L && stats[1] > self.last_present_refresh_count && stats_sane {
    self.last_present_refresh_count = stats[1]
  }
  let dwm : FixedArray[Int64] = FixedArray::make(4, 0L)
  let hr_dwm = r4_dwm_timing_ffi(dwm)
  let dwm_sane = hr_dwm == 0 && freq > 0L && dwm[1] > 0L &&
    dwm[1] <= now_ticks + freq / 2L && now_ticks - dwm[1] < freq * 5L
  if dwm_sane {
    let refresh_us = r4_ticks_to_us(dwm[1], freq)
    self.display_source = "dwm_vblank_refresh_clock"
    self.display_state = "refresh_clock_only"
    self.refresh_clock_qpc_us = refresh_us
    self.display_refresh_count = dwm[0]
    self.display_qpc_us = 0L
    self.display_observed_us = 0L
    self.display_event_valid = false
    self.current_displayed_present_id = -1L
    if refresh_us == self.last_refresh_qpc && refresh_us > 0L {
      self.display_duplicate_ts = true
      self.display_anomaly = "duplicate_refresh_clock_timestamp"
      self.display_missing = "refresh clock duplicated previous sample and is not display evidence; " +
        dxgi_reason
    } else if refresh_us < self.last_refresh_qpc && refresh_us > 0L {
      self.display_backwards = self.display_backwards + 1
      self.display_anomaly = "refresh_clock_backwards"
      self.display_missing = "refresh clock moved backwards; " + dxgi_reason
    } else {
      self.display_missing = dxgi_reason
    }
    if refresh_us > 0L {
      self.last_refresh_qpc = refresh_us
    }
  } else {
    self.display_source = "unavailable"
    self.display_state = "display_missing"
    self.display_missing = dxgi_reason + "; dwm_timing hr=\{hr_dwm}"
    self.display_qpc_us = 0L
    self.display_observed_us = 0L
    self.display_event_valid = false
    self.current_displayed_present_id = -1L
    self.display_missing_count = self.display_missing_count + 1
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
    state_version: self.current_state_version,
    snapshot_seq: self.current_snapshot_seq,
    submission_seq: self.current_submission_seq,
    present_id: self.current_present_id,
    displayed_present_id: if self.display_event_valid {
      self.current_displayed_present_id
    } else {
      -1L
    },
    presented_seq: self.current_submission_seq,
    thread_id: self.current_thread_id,
    clock_us: self.current_clock_us,
    input_received_us: self.current_input_received_us,
    input_applied_us: self.current_input_applied_us,
    snapshot_created_us: self.current_snapshot_created_us,
    present_begin_us: self.current_present_begin_us,
    present_return_us: self.current_present_return_us,
    display_observed_us: if self.display_event_valid {
      self.display_observed_us
    } else {
      0L
    },
    refresh_clock_qpc_us: self.refresh_clock_qpc_us,
    input_source: self.current_input_source,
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
    queue_mode: self.queue_mode,
    present_returned: self.present_returned,
    display_source: self.display_source,
    display_state: self.display_state,
    display_qpc_us: if self.display_event_valid {
      self.display_qpc_us
    } else {
      0L
    },
    display_refresh_count: self.display_refresh_count,
    display_event_valid: self.display_event_valid,
    display_duplicate_ts: self.display_duplicate_ts,
    display_anomaly: self.display_anomaly,
    display_missing: self.display_missing,
    gpu_status,
    gpu_device_generation: self.tracer.device_generation(),
    gpu_attached: self.gpu_attached,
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
    sb.write_string(",\"state_version\":\{r.state_version}")
    sb.write_string(",\"snapshot_seq\":\{r.snapshot_seq}")
    sb.write_string(",\"submission_seq\":\{r.submission_seq}")
    sb.write_string(",\"present_id\":\{r.present_id}")
    sb.write_string(",\"displayed_present_id\":\{r.displayed_present_id}")
    sb.write_string(",\"presented_seq\":\{r.presented_seq}")
    sb.write_string(",\"thread_id\":\{r.thread_id}")
    sb.write_string(",\"clock_us\":\{r.clock_us}")
    sb.write_string(",\"input_received_us\":\{r.input_received_us}")
    sb.write_string(",\"input_applied_us\":\{r.input_applied_us}")
    sb.write_string(",\"snapshot_created_us\":\{r.snapshot_created_us}")
    sb.write_string(",\"present_begin_us\":\{r.present_begin_us}")
    sb.write_string(",\"present_return_us\":\{r.present_return_us}")
    sb.write_string(",\"display_observed_us\":\{r.display_observed_us}")
    sb.write_string(",\"refresh_clock_qpc_us\":\{r.refresh_clock_qpc_us}")
    sb.write_string(",\"input_source\":\"\{r.input_source}\"")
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
    sb.write_string(",\"queue_mode\":\"\{r.queue_mode}\"")
    sb.write_string(",\"present_returned\":\{r4_json_bool(r.present_returned)}")
    sb.write_string(",\"display_source\":\"\{r.display_source}\"")
    sb.write_string(",\"display_state\":\"\{r.display_state}\"")
    sb.write_string(",\"display_qpc_us\":\{r.display_qpc_us}")
    sb.write_string(",\"display_refresh_count\":\{r.display_refresh_count}")
    sb.write_string(",\"display_event_valid\":\{r4_json_bool(r.display_event_valid)}")
    sb.write_string(",\"display_duplicate_ts\":\{r4_json_bool(r.display_duplicate_ts)}")
    sb.write_string(",\"display_anomaly\":\"\{r.display_anomaly}\"")
    sb.write_string(",\"display_missing\":\"\{r.display_missing}\"")
    sb.write_string(",\"gpu_status\":\"\{r.gpu_status}\"")
    sb.write_string(",\"gpu_device_generation\":\{r.gpu_device_generation}")
    sb.write_string(",\"gpu_attached\":\{r4_json_bool(r.gpu_attached)}")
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
