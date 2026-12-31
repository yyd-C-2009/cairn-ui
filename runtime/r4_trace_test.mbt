// R4.1 tracing wiring tests: id correlation, JSONL export, async GPU query
// polling, queue conservation including the 8/7 counterexample and legal
// latest-frame replacement.

///|
test "r4 tracing correlates ids, polls async gpu timestamps and exports jsonl" {
  let tr = R4FrameTracer::new(false)
  match tr.enable_gpu_ring(true) {
    Ok(_) => ()
    Err(e) => fail("gpu timestamp ring create failed: " + e)
  }
  if !tr.gpu_ring_available() {
    fail("gpu ring not available after create")
  }
  let t0 = @tracing.qpc_now_us()
  match tr.begin_frame(1L, 7L, 42L, t0) {
    Ok(_) => ()
    Err(e) => fail("begin_frame failed: " + e)
  }
  ignore(tr.record_phase("input", t0, t0 + 100L))
  ignore(tr.record_phase("state", t0 + 100L, t0 + 400L))
  ignore(tr.record_phase("layout", t0 + 400L, t0 + 900L))
  ignore(tr.record_phase("draw", t0 + 900L, t0 + 1600L))
  tr.note_queue(8L, 7L, 0L, 0L, 0L, 1L, 0L, 250L)
  // Poll asynchronously for up to ~40ms without blocking the frame.
  let mut polls = 0
  while polls < 20 {
    ignore(tr.poll_gpu())
    @tracing.sleep_ms(2)
    polls = polls + 1
  }
  tr.note_present(0UL, 42L, 1500L)
  let t1 = @tracing.qpc_now_us()
  let rec = match tr.finish_frame(t1) {
    Some(r) => r
    None => fail("finish_frame returned none")
  }
  if rec.frame_seq != 1L || rec.input_seq != 7L || rec.snapshot_seq != 42L ||
    rec.submission_seq != 42L || rec.presented_seq != 42L {
    fail("frame/input/snapshot/submission id correlation mismatch")
  }
  if rec.present_id >= 0L || rec.displayed_present_id != -1L {
    fail("fake present/display identity recorded without swapchain")
  }
  if rec.display_event_valid || rec.display_qpc_us != 0L || rec.display_observed_us != 0L {
    fail("submission was recorded as confirmed display")
  }
  if rec.state_version != 7L {
    fail("state version compatibility field wrong: \{rec.state_version}")
  }
  if rec.thread_id == 0 {
    fail("thread id was not recorded")
  }
  if rec.phase_input_us != 100L || rec.phase_state_us != 300L ||
    rec.phase_layout_us != 500L || rec.phase_draw_us != 700L {
    fail(
      "phase durations mismatch: \{rec.phase_input_us} \{rec.phase_state_us} \{rec.phase_layout_us} \{rec.phase_draw_us}",
    )
  }
  if rec.queue_submitted != 8L || rec.queue_completed != 7L ||
    rec.queue_pending != 1L || rec.queue_wait_us != 250L {
    fail("queue counters not recorded on frame")
  }
  if !rec.present_returned {
    fail("present feedback not marked returned")
  }
  if rec.display_source != "dwm_vblank_refresh_clock" &&
    rec.display_source != "dxgi_frame_statistics" &&
    rec.display_source != "unavailable" {
    fail("unexpected display source: " + rec.display_source)
  }
  if rec.display_source == "dwm_vblank_refresh_clock" &&
    rec.display_state != "refresh_clock_only" {
    fail("refresh clock must not be marked as displayed frame: " + rec.display_state)
  }
  if rec.display_source == "unavailable" && rec.display_missing == "" {
    fail("unavailable display feedback must state the missing reason")
  }
  if rec.gpu_attached {
    fail("standalone gpu ring must not claim attached device evidence")
  }
  if rec.gpu_status != "ready" && rec.gpu_status != "pending_async" &&
    rec.gpu_status != "not_ready" {
    fail("unexpected gpu status: " + rec.gpu_status)
  }
  let jsonl = tr.export_jsonl()
  for needle in [
    "\"frame_seq\":1",
    "\"input_seq\":7",
    "\"state_version\":7",
    "\"snapshot_seq\":42",
    "\"submission_seq\":42",
    "\"present_id\":-1",
    "\"displayed_present_id\":-1",
    "\"presented_seq\":42",
    "\"display_state\":\"",
    "\"display_event_valid\":false",
    "\"queue_mode\":\"task_queue\"",
    "\"phase_layout_us\":500",
    "\"gpu_status\":\"",
    "\"gpu_attached\":false",
    "\"etw_enabled\":false",
  ] {
    if !jsonl.contains(needle) {
      fail("jsonl missing " + needle)
    }
  }
  let lines = jsonl.split("\n").filter(fn(l) { l.length() > 0 })
  if lines.length() != 1 {
    fail("expected one jsonl line, got \{lines.length()}")
  }
  // Device loss advances the generation and drops pending queries without
  // waiting; the tracer stays usable for subsequent frames.
  let dropped = tr.note_device_lost()
  ignore(dropped)
  if tr.trace_counters().dropped_samples < 0 {
    fail("invalid dropped counter")
  }
  let t2 = @tracing.qpc_now_us()
  ignore(tr.begin_frame(2L, 8L, 43L, t2))
  tr.note_present(0UL, 43L, 400L)
  let rec2 = match tr.finish_frame(@tracing.qpc_now_us()) {
    Some(r) => r
    None => fail("second finish_frame returned none")
  }
  if rec2.frame_seq != 2L || rec2.gpu_device_generation < 2 {
    fail("device generation did not advance after loss")
  }
  tr.close()
}

///|
fn r4_capture_display(
  tr : R4FrameTracer,
  frame_seq : Int64,
  present_id : Int64,
  display_qpc : Int64,
  refresh_count : Int64,
) -> R4FrameRecord raise {
  let t = @tracing.qpc_now_us()
  ignore(tr.begin_frame_ex(frame_seq, frame_seq, frame_seq, frame_seq, t))
  tr.note_input_timing(t - 2000L, t - 1500L, "os")
  tr.note_snapshot_time(t - 500L)
  tr.note_present_begin(t - 100L)
  tr.note_present_identity_for_test(frame_seq, present_id, 100L)
  tr.note_display_feedback_for_test(present_id, display_qpc, refresh_count, "dxgi_frame_statistics")
  match tr.finish_frame(t + 1000L) {
    Some(r) => r
    None => {
      fail("finish_frame returned none")
      abort("unreachable")
    }
  }
}

///|
test "r4 trace display feedback rejects duplicate reused backwards missing and multi-submit" {
  let tr = R4FrameTracer::new(false)
  let f1 = r4_capture_display(tr, 1L, 10L, 1_000_000L, 100L)
  if !f1.display_event_valid || f1.displayed_present_id != 10L ||
    f1.display_observed_us != 1_000_000L || f1.display_state != "display_observed" {
    fail("valid display event not recorded: \{f1.displayed_present_id} \{f1.display_state}")
  }
  if f1.input_received_us == 0L || f1.input_applied_us <= f1.input_received_us ||
    f1.snapshot_created_us <= f1.input_received_us ||
    f1.present_begin_us <= 0L || f1.present_return_us <= f1.present_begin_us {
    fail(
      "input timing chain invalid: recv=\{f1.input_received_us} apply=\{f1.input_applied_us} snap=\{f1.snapshot_created_us} pbegin=\{f1.present_begin_us} pret=\{f1.present_return_us}",
    )
  }
  // Identical display timestamp for a new present is not an independent event.
  let f2 = r4_capture_display(tr, 2L, 11L, 1_000_000L, 100L)
  if f2.display_event_valid || !f2.display_duplicate_ts || f2.displayed_present_id != -1L ||
    f2.display_state != "display_duplicate_timestamp" || f2.display_qpc_us != 0L {
    fail("duplicate display timestamp accepted as new event: \{f2.display_state}")
  }
  // Backwards timestamp is rejected and flagged.
  let f3 = r4_capture_display(tr, 3L, 12L, 900_000L, 98L)
  if f3.display_event_valid || f3.display_state != "display_backwards_timestamp" ||
    f3.display_anomaly != "display_timestamp_backwards" {
    fail("backwards display timestamp not flagged: \{f3.display_state}")
  }
  // Same present feedback queried repeatedly is rejected.
  let f4 = r4_capture_display(tr, 4L, 10L, 2_000_000L, 101L)
  if f4.display_event_valid || f4.display_state != "display_feedback_reused" {
    fail("reused feedback accepted: \{f4.display_state}")
  }
  // Missing feedback is explicit.
  let f5 = r4_capture_display(tr, 5L, 13L, 0L, 0L)
  if f5.display_event_valid || f5.display_state != "display_missing" ||
    f5.display_missing == "" {
    fail("missing feedback not explicit: \{f5.display_state}")
  }
  // Two submissions within one refresh: only the first can claim that refresh.
  let f6 = r4_capture_display(tr, 6L, 20L, 3_000_000L, 110L)
  let f7 = r4_capture_display(tr, 7L, 21L, 3_000_000L, 110L)
  if !f6.display_event_valid || f7.display_event_valid || !f7.display_duplicate_ts {
    fail("multiple submissions in one refresh mishandled")
  }
  let f8 = r4_capture_display(tr, 8L, 20L, 4_000_000L, 111L)
  if f8.display_event_valid || f8.display_state != "display_feedback_reused" {
    fail("repeated query of present 20 accepted")
  }
  let (valid, dup, back, missing) = tr.display_counters()
  if valid != 2L || dup != 4L || back != 1L || missing != 1L {
    fail(
      "display counters wrong: valid=\{valid} dup=\{dup} back=\{back} missing=\{missing}",
    )
  }
  tr.close()
}

///|
test "r4 ordinary smoke rejects 8/7 and latest-frame replacement is legal" {
  match r4_check_ordinary_queue(8L, 7L, 8L, 0L, 0L, 0L, 0L, 0L) {
    Err(_) => ()
    Ok(_) => fail("8/7 counterexample accepted")
  }
  match r4_check_ordinary_queue(8L, 8L, 8L, 0L, 0L, 0L, 0L, 0L) {
    Ok(_) => ()
    Err(e) => fail("valid 8/8 rejected: " + e)
  }
  match r4_check_ordinary_queue(8L, 8L, 8L, 0L, 0L, 0L, 1L, 0L) {
    Err(_) => ()
    Ok(_) => fail("replacement accepted in ordinary smoke")
  }
  match r4_check_replacement_queue(8L, 6L, 2L, 0L, 0L, 0L) {
    Ok(_) => ()
    Err(e) => fail("legal replacement rejected: " + e)
  }
  match r4_check_replacement_queue(8L, 6L, 1L, 0L, 0L, 1L) {
    Err(_) => ()
    Ok(_) => fail("pending leftover accepted")
  }
  // Real latest-frame queue: two pending frames replace, shutdown leaves no
  // pending work and terminal conservation holds.
  let q = match @task_queue.TaskQueue::new(4, 1) {
    Ok(q) => q
    Err(_) => fail("queue create failed")
  }
  for (i, seq) in [(0, 1L), (1, 2L), (2, 3L)] {
    match q.submit_latest_frame(seq, b"frame-\{i}", 1_000_000L) {
      Ok(_) => ()
      Err(_) => fail("submit latest failed")
    }
  }
  q.shutdown()
  let s = match q.stats() {
    Ok(s) => s
    Err(_) => fail("stats after shutdown failed")
  }
  match
    r4_check_replacement_queue(
      s.submitted,
      s.completed,
      s.replaced,
      s.cancelled,
      s.failed,
      s.pending,
    ) {
    Ok(_) => ()
    Err(e) => fail("latest-frame queue accounting invalid: " + e)
  }
  if s.replaced < 1L {
    fail("expected at least one replaced frame in latest-frame queue")
  }
  while q.pull_completion() is Some(_) {
    ()
  }
  q.release()
}
