// R2.1 queue finalization tests: post-close deterministic accounting, 8/7
// counterexample rejection, repeated close and backlog close bounded wait.

///|
test "validate_queue_final rejects 8/7 and non-zero terminal states" {
  match validate_queue_final(8L, 7L, 8L, 0L, 0L, 0L, 0L, 0L) {
    Err(_) => ()
    Ok(_) => fail("8 submitted / 7 completed was accepted")
  }
  match validate_queue_final(8L, 8L, 8L, 0L, 0L, 0L, 0L, 0L) {
    Ok(_) => ()
    Err(e) => fail("valid 8/8 accounting rejected: " + e)
  }
  match validate_queue_final(8L, 8L, 7L, 0L, 0L, 0L, 0L, 0L) {
    Err(_) => ()
    Ok(_) => fail("rendered frames mismatch accepted")
  }
  for case_ in [
    (8L, 8L, 8L, 1L, 0L, 0L, 0L, 0L),
    (8L, 8L, 8L, 0L, 1L, 0L, 0L, 0L),
    (8L, 8L, 8L, 0L, 0L, 1L, 0L, 0L),
    (8L, 8L, 8L, 0L, 0L, 0L, 1L, 0L),
    (8L, 8L, 8L, 0L, 0L, 0L, 0L, 1L),
  ] {
    let (s, c, f, p, failed_n, canc, rep, val) = case_
    match validate_queue_final(s, c, f, p, failed_n, canc, rep, val) {
      Err(_) => ()
      Ok(_) => fail("non-zero terminal state accepted")
    }
  }
}

///|
test "normal close drains completions and repeated close is safe" {
  let rt = match DesktopRuntime::create(false, "Cairn finalize normal", 240.0, 200.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime create failed: " + e)
  }
  let mut now = 1_000_000L
  match rt.render_if_needed(now, 1) {
    Ok(true) => ()
    Err(e) => fail("first render failed: " + e)
    Ok(false) => fail("first render skipped")
  }
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing")
  }
  ignore(rt.inject_click_at(b.x + 4.0, b.y + 4.0, now))
  now = now + 10_000L
  match rt.render_if_needed(now, 1) {
    Ok(true) => ()
    Err(e) => fail("second render failed: " + e)
    Ok(false) => fail("second render skipped")
  }
  let frames = rt.frames_rendered()
  rt.close()
  let fq = match rt.final_queue_stats() {
    Some(s) => s
    None => fail("final queue stats missing")
  }
  if !fq.finalized || fq.timed_out {
    fail("finalization flags wrong")
  }
  match
    validate_queue_final(
      fq.submitted,
      fq.completed,
      frames,
      fq.pending,
      fq.failed,
      fq.cancelled,
      fq.replaced,
      fq.validation_errors,
    ) {
    Ok(_) => ()
    Err(e) => fail("normal final accounting rejected: " + e)
  }
  if fq.submitted != frames || fq.completed != frames || fq.frames_rendered != frames {
    fail(
      "normal final counts mismatch: submitted=\{fq.submitted} completed=\{fq.completed} frames=\{frames}",
    )
  }
  // Repeated close keeps final stats and does not crash.
  rt.close()
  let fq2 = match rt.final_queue_stats() {
    Some(s) => s
    None => fail("final stats lost after repeated close")
  }
  if fq2.submitted != fq.submitted || fq2.completed != fq.completed ||
    !rt.is_closed() {
    fail("repeated close changed final stats")
  }
}

///|
test "backlog close is bounded and preserves terminal accounting" {
  let rt = match DesktopRuntime::create(false, "Cairn finalize backlog", 240.0, 200.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime create failed: " + e)
  }
  let mut now = 1_000_000L
  match rt.render_if_needed(now, 1) {
    Ok(_) => ()
    Err(e) => fail("initial render failed: " + e)
  }
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing")
  }
  // Rapid frames create queued completions/backlog before close.
  for i in 0..<40 {
    now = now + 1_000L
    ignore(rt.inject_click_at(b.x + 4.0, b.y + 4.0, now))
    match rt.render_if_needed(now, 1) {
      Ok(_) => ()
      Err(e) => fail("rapid frame render failed: " + e)
    }
  }
  let t0 = @task_queue.monotonic_time_us()
  rt.close()
  let elapsed = @task_queue.monotonic_time_us() - t0
  if elapsed > 2_000_000L {
    fail("close exceeded bounded wait: \{elapsed}us")
  }
  let fq = match rt.final_queue_stats() {
    Some(s) => s
    None => fail("final queue stats missing after backlog close")
  }
  let sum = fq.completed + fq.replaced + fq.cancelled + fq.failed
  if fq.finalized != true || fq.pending != 0L || sum != fq.submitted {
    fail(
      "backlog terminal conservation failed: submitted=\{fq.submitted} completed=\{fq.completed} replaced=\{fq.replaced} cancelled=\{fq.cancelled} failed=\{fq.failed} pending=\{fq.pending}",
    )
  }
  rt.close()
  rt.close()
  if !rt.is_closed() {
    fail("runtime did not stay closed")
  }
}
