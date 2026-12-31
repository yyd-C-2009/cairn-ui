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
    rec.presented_seq != 42L {
    fail("frame/input/snapshot/present id correlation mismatch")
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
  if rec.display_source != "dwm_vblank" && rec.display_source != "dxgi_frame_statistics" &&
    rec.display_source != "unavailable" {
    fail("unexpected display source: " + rec.display_source)
  }
  if rec.display_source == "unavailable" && rec.display_missing == "" {
    fail("unavailable display feedback must state the missing reason")
  }
  if rec.gpu_status != "ready" && rec.gpu_status != "pending_async" &&
    rec.gpu_status != "not_ready" {
    fail("unexpected gpu status: " + rec.gpu_status)
  }
  let jsonl = tr.export_jsonl()
  for needle in [
    "\"frame_seq\":1",
    "\"input_seq\":7",
    "\"snapshot_seq\":42",
    "\"presented_seq\":42",
    "\"phase_layout_us\":500",
    "\"gpu_status\":\"",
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
