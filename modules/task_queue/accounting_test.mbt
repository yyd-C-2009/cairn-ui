// R2.1 queue terminal-state accounting tests: each submitted task ends in
// exactly one terminal state; shutdown drops are counted as failed; replaced
// latest frames are not double-counted as cancelled.

///|
fn acct_terminal_sum(s : @task_queue.QueueStats) -> Int64 {
  s.completed + s.replaced + s.cancelled + s.failed
}

///|
test "latest-frame replacement and shutdown keep terminal conservation" {
  let q = match @task_queue.TaskQueue::new(4, 1) {
    Ok(q) => q
    Err(_) => fail("queue create failed")
  }
  let _a = match q.submit_latest_frame(1L, b"a", 1_000_000L) {
    Ok(id) => id
    Err(_) => fail("submit latest 1 failed")
  }
  let _b = match q.submit_latest_frame(2L, b"b", 1_000_000L) {
    Ok(id) => id
    Err(_) => fail("submit latest 2 failed")
  }
  let _c = match q.submit_latest_frame(3L, b"c", 1_000_000L) {
    Ok(id) => id
    Err(_) => fail("submit latest 3 failed")
  }
  // Shutdown while work is pending/running.
  q.shutdown()
  let s = match q.stats() {
    Ok(s) => s
    Err(_) => fail("stats after shutdown failed")
  }
  if s.submitted != 3L {
    fail("submitted count wrong: \{s.submitted}")
  }
  if s.pending != 0L || s.running != 0L {
    fail("pending work remains after shutdown")
  }
  if acct_terminal_sum(s) != s.submitted - s.pending {
    fail(
      "terminal conservation failed: submitted=\{s.submitted} completed=\{s.completed} replaced=\{s.replaced} cancelled=\{s.cancelled} failed=\{s.failed}",
    )
  }
  if s.replaced < 1L || s.cancelled > 1L {
    fail(
      "replacement/cancel double-count: replaced=\{s.replaced} cancelled=\{s.cancelled}",
    )
  }
  // Drain readable completions after shutdown, then release repeatedly.
  let mut drained = 0
  while q.pull_completion() is Some(_) {
    drained = drained + 1
  }
  if drained > 2 {
    fail("unexpected extra cancelled completions: \{drained}")
  }
  q.release()
  q.release()
  match q.stats() {
    Ok(_) => fail("stats available after release")
    Err(_) => ()
  }
}

///|
test "normal tasks and explicit cancels keep terminal conservation" {
  let q = match @task_queue.TaskQueue::new(4, 1) {
    Ok(q) => q
    Err(_) => fail("queue create failed")
  }
  let blocker = match q.submit(b"delay", 1_000_000L) {
    Ok(id) => id
    Err(_) => fail("blocker submit failed")
  }
  // Wait until running.
  let start = @task_queue.monotonic_time_us()
  while @task_queue.monotonic_time_us() - start < 500_000L {
    match q.stats() {
      Ok(s) => if s.running >= 1L {
        break
      }
      Err(_) => fail("stats failed")
    }
    @task_queue.sleep_us(1000L)
  }
  let p1 = match q.submit(b"p1", 0L) {
    Ok(id) => id
    Err(_) => fail("p1 submit failed")
  }
  let p2 = match q.submit(b"p2", 0L) {
    Ok(id) => id
    Err(_) => fail("p2 submit failed")
  }
  match q.cancel(p1) {
    @task_queue.CancelOutcome::CancelledPending => ()
    _ => fail("pending cancel failed")
  }
  match q.cancel(blocker) {
    @task_queue.CancelOutcome::CancelRequestedRunning => ()
    _ => fail("running cancel failed")
  }
  // Drain until all terminal.
  let mut guard_counter = 0
  while guard_counter < 10 {
    while q.pull_completion() is Some(_) {
      ignore(0)
    }
    match q.stats() {
      Ok(s) =>
        if s.pending == 0L && s.running == 0L && s.queued_completions == 0L {
          if acct_terminal_sum(s) != s.submitted {
            fail("terminal conservation wrong")
          }
          if s.cancelled != 2L || s.completed != 1L || s.failed != 0L ||
            s.replaced != 0L {
            fail(
              "cancel/completed counters wrong: cancelled=\{s.cancelled} completed=\{s.completed} failed=\{s.failed}",
            )
          }
          break
        }
      Err(_) => fail("stats failed")
    }
    @task_queue.sleep_us(1000L)
    guard_counter = guard_counter + 1
  }
  ignore(p2)
  q.release()
}
