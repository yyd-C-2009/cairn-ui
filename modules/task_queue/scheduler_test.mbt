///|
fn expect_queue(
  r : Result[@task_queue.TaskQueue, @task_queue.QueueError],
) -> @task_queue.TaskQueue raise {
  match r {
    Ok(v) => v
    Err(_) => fail("unexpected queue creation error")
  }
}

///|
fn expect_id(r : Result[Int64, @task_queue.QueueError]) -> Int64 raise {
  match r {
    Ok(v) => v
    Err(_) => fail("unexpected queue operation error")
  }
}

///|
fn bytes_equal(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
fn make_payload(n : Int32, seed : Int32) -> Bytes {
  let choices = [b'a', b'b', b'c', b'd', b'e', b'f', b'g', b'h']
  let arr = FixedArray::make(n, b'\x00')
  for i in 0..<n {
    arr[i] = choices[(seed * 31 + i * 17) % 8]
  }
  arr.unsafe_reinterpret_as_bytes()
}

///|
fn wait_until_running(
  q : @task_queue.TaskQueue,
  target : Int64,
  timeout_us : Int64,
) -> Unit raise {
  let start = @task_queue.monotonic_time_us()
  while @task_queue.monotonic_time_us() - start < timeout_us {
    match q.stats() {
      Ok(s) => if s.running >= target { return }
      Err(_) => fail("stats failed while waiting for running")
    }
    @task_queue.sleep_us(1000L)
  }
  fail("timed out waiting for running workers")
}

///|
fn wait_until_completed(
  q : @task_queue.TaskQueue,
  target : Int64,
  timeout_us : Int64,
) -> Unit raise {
  let start = @task_queue.monotonic_time_us()
  while @task_queue.monotonic_time_us() - start < timeout_us {
    match q.stats() {
      Ok(s) => if s.completed >= target { return }
      Err(_) => fail("stats failed while waiting for completions")
    }
    @task_queue.sleep_us(1000L)
  }
  fail("timed out waiting for completed count")
}

///|
fn require_ok_completion(
  q : @task_queue.TaskQueue,
  timeout_us : Int64,
) -> @task_queue.TaskCompletion raise {
  match q.wait_completion(timeout_us) {
    Ok(c) => c
    Err(_) => fail("wait_completion failed or timed out")
  }
}

///|
test "monotonic clock advances in microseconds" {
  let a = @task_queue.monotonic_time_us()
  @task_queue.sleep_us(12_000L)
  let b = @task_queue.monotonic_time_us()
  if a <= 0L || b < a {
    fail("monotonic clock went backwards")
  }
  if b - a < 4_000L {
    fail("monotonic clock did not advance enough")
  }
}

///|
test "bounded queue enforces capacity and blocking timeout" {
  let q = expect_queue(@task_queue.TaskQueue::new(2, 1))
  defer q.release()
  let blocker = expect_id(q.submit(b"blocker", 150_000L))
  wait_until_running(q, 1L, 1_000_000L)
  let t1 = expect_id(q.submit(b"one", 0L))
  let t2 = expect_id(q.submit(b"two", 0L))
  match q.stats() {
    Ok(s) => {
      assert_eq(s.capacity, 2L)
      assert_eq(s.pending, 2L)
      assert_eq(s.pending_latest, 0L)
      assert_eq(s.running, 1L)
    }
    Err(_) => fail("stats failed")
  }
  match q.submit(b"overflow", 0L) {
    Err(Full) => ()
    _ => fail("expected Full for non-blocking submit")
  }
  match q.submit_wait(b"timeout", 0L, 20_000L) {
    Err(Timeout) => ()
    _ => fail("expected Timeout for submit_wait")
  }
  match q.submit_latest_frame(1L, b"frame-full", 0L) {
    Err(Full) => ()
    _ => fail("expected Full for latest frame when queue is full")
  }
  let ids = [blocker, t1, t2]
  for _ in 0..<3 {
    let c = require_ok_completion(q, 2_000_000L)
    let mut found = false
    for id in ids {
      if c.task_id == id {
        found = true
      }
    }
    if !found {
      fail("unexpected completion id")
    }
    match c.status {
      Succeeded => ()
      _ => fail("expected Succeeded completion")
    }
  }
  match q.pull_completion() {
    None => ()
    Some(_) => fail("expected no extra completion")
  }
  match q.stats() {
    Ok(s) => {
      assert_eq(s.pending, 0L)
      assert_eq(s.running, 0L)
      assert_eq(s.queued_completions, 0L)
      assert_eq(s.completed, 3L)
      assert_eq(s.held_bytes, 0L)
      if s.full_rejects < 3L {
        fail("expected full rejects to be counted")
      }
    }
    Err(_) => fail("stats failed")
  }
}

///|
test "submit_wait blocks until a pending slot frees" {
  let q = expect_queue(@task_queue.TaskQueue::new(1, 1))
  defer q.release()
  let blocker = expect_id(q.submit(b"block", 60_000L))
  wait_until_running(q, 1L, 1_000_000L)
  let pending = expect_id(q.submit(b"pending", 0L))
  match q.submit(b"overflow", 0L) {
    Err(Full) => ()
    _ => fail("expected queue to be full")
  }
  let t0 = @task_queue.monotonic_time_us()
  let waited = expect_id(q.submit_wait(b"waited", 0L, 1_000_000L))
  let elapsed = @task_queue.monotonic_time_us() - t0
  if elapsed < 10_000L {
    fail("submit_wait returned without waiting for capacity")
  }
  let c1 = require_ok_completion(q, 2_000_000L)
  let c2 = require_ok_completion(q, 2_000_000L)
  let c3 = require_ok_completion(q, 2_000_000L)
  assert_eq(c1.task_id, blocker)
  assert_eq(c2.task_id, pending)
  assert_eq(c3.task_id, waited)
}

///|
test "out-of-order completion with owned payload copies and monotonic time" {
  let q = expect_queue(@task_queue.TaskQueue::new(8, 2))
  defer q.release()
  let t0 = @task_queue.monotonic_time_us()
  let slow = b"slow-A"
  let fast = b"fast-B"
  let mid = b"mid-C"
  let id_slow = expect_id(q.submit(slow, 120_000L))
  let id_fast = expect_id(q.submit(fast, 5_000L))
  let id_mid = expect_id(q.submit(mid, 45_000L))
  let c1 = require_ok_completion(q, 2_000_000L)
  let c2 = require_ok_completion(q, 2_000_000L)
  let c3 = require_ok_completion(q, 2_000_000L)
  assert_eq(c1.task_id, id_fast)
  assert_eq(c2.task_id, id_mid)
  assert_eq(c3.task_id, id_slow)
  if !bytes_equal(c1.payload, fast) {
    fail("fast payload mismatch")
  }
  if !bytes_equal(c2.payload, mid) {
    fail("mid payload mismatch")
  }
  if !bytes_equal(c3.payload, slow) {
    fail("slow payload mismatch")
  }
  assert_eq(c1.checksum, @task_queue.checksum64(fast))
  assert_eq(c2.checksum, @task_queue.checksum64(mid))
  assert_eq(c3.checksum, @task_queue.checksum64(slow))
  assert_eq(c1.frame_seq, 0L)
  assert_eq(c2.frame_seq, 0L)
  assert_eq(c3.frame_seq, 0L)
  if c1.finished_us < t0 {
    fail("completion timestamp predates submission")
  }
  if c1.finished_us > c2.finished_us || c2.finished_us > c3.finished_us {
    fail("completion timestamps are not monotonic")
  }
  match c1.status {
    Succeeded => ()
    _ => fail("expected succeeded fast completion")
  }
  match c2.status {
    Succeeded => ()
    _ => fail("expected succeeded mid completion")
  }
  match c3.status {
    Succeeded => ()
    _ => fail("expected succeeded slow completion")
  }
}

///|
test "owned byte copies are isolated from caller mutation" {
  let q = expect_queue(@task_queue.TaskQueue::new(2, 1))
  defer q.release()
  let arr = FixedArray::make(4, b'A')
  arr[0] = b'1'
  arr[1] = b'2'
  arr[2] = b'3'
  arr[3] = b'4'
  let payload = arr.unsafe_reinterpret_as_bytes()
  let id = expect_id(q.submit(payload, 30_000L))
  arr[0] = b'X'
  arr[3] = b'Z'
  let c = require_ok_completion(q, 1_000_000L)
  assert_eq(c.task_id, id)
  if !bytes_equal(c.payload, b"1234") {
    fail("native copy was not isolated from caller mutation")
  }
  assert_eq(c.checksum, @task_queue.checksum64(b"1234"))
}

///|
test "latest frame replaces pending and cancels stale running frame" {
  let q = expect_queue(@task_queue.TaskQueue::new(3, 1))
  defer q.release()
  let id1 = expect_id(q.submit_latest_frame(1L, b"frame-1", 1_000_000L))
  wait_until_running(q, 1L, 1_000_000L)
  let id2 = expect_id(q.submit_latest_frame(2L, b"frame-2", 1_000_000L))
  let id3 = expect_id(q.submit_latest_frame(3L, b"frame-3", 5_000L))
  if id1 == id2 || id2 == id3 || id1 == id3 {
    fail("task ids must be unique")
  }
  let mut saw_frame1_cancelled = false
  let mut saw_frame2_cancelled = false
  let mut saw_frame2_succeeded = false
  let mut saw_frame3 = false
  let mut count = 0
  while !saw_frame3 && count < 4 {
    let c = require_ok_completion(q, 3_000_000L)
    count = count + 1
    if c.task_id == id1 {
      assert_eq(c.frame_seq, 1L)
      match c.status {
        Cancelled => saw_frame1_cancelled = true
        _ => fail("expected stale frame 1 to be cancelled")
      }
      if !bytes_equal(c.payload, b"frame-1") {
        fail("cancelled frame payload mismatch")
      }
    } else if c.task_id == id2 {
      assert_eq(c.frame_seq, 2L)
      match c.status {
        Cancelled => saw_frame2_cancelled = true
        Succeeded => saw_frame2_succeeded = true
      }
      if !bytes_equal(c.payload, b"frame-2") {
        fail("frame 2 payload mismatch")
      }
    } else if c.task_id == id3 {
      assert_eq(c.frame_seq, 3L)
      match c.status {
        Succeeded => ()
        _ => fail("expected frame 3 to succeed")
      }
      if !bytes_equal(c.payload, b"frame-3") {
        fail("frame 3 payload mismatch")
      }
      saw_frame3 = true
    } else {
      fail("unexpected task completion")
    }
  }
  if !saw_frame1_cancelled {
    fail("frame 1 should have been cancelled")
  }
  if !saw_frame3 {
    fail("frame 3 did not complete")
  }
  if saw_frame2_succeeded {
    fail("frame 2 must never succeed once superseded")
  }
  let _ = saw_frame2_cancelled
  match q.pull_completion() {
    None => ()
    Some(_) => fail("frame 2 must not leave a stray completion")
  }
  match q.submit_latest_frame(3L, b"bad-seq", 0L) {
    Err(InvalidFrameSequence) => ()
    _ => fail("expected InvalidFrameSequence for repeated sequence")
  }
  match q.submit_latest_frame(0L, b"bad-seq", 0L) {
    Err(InvalidFrameSequence) => ()
    _ => fail("expected InvalidFrameSequence for zero sequence")
  }
  let id4 = expect_id(q.submit_latest_frame(4L, b"frame-4", 0L))
  let c4 = require_ok_completion(q, 1_000_000L)
  assert_eq(c4.task_id, id4)
  assert_eq(c4.frame_seq, 4L)
  match c4.status {
    Succeeded => ()
    _ => fail("expected frame 4 to succeed")
  }
  match q.stats() {
    Ok(s) => {
      assert_eq(s.replaced, 2L)
      assert_eq(s.pending, 0L)
      assert_eq(s.pending_latest, 0L)
      assert_eq(s.running, 0L)
      assert_eq(s.queued_completions, 0L)
      assert_eq(s.held_bytes, 0L)
    }
    Err(_) => fail("stats failed")
  }
}

///|
test "cancel pending task and interrupt running task" {
  let q = expect_queue(@task_queue.TaskQueue::new(4, 1))
  defer q.release()
  let blocker = expect_id(q.submit(b"blocker", 1_000_000L))
  wait_until_running(q, 1L, 1_000_000L)
  let pending_id = expect_id(q.submit(b"pending", 0L))
  match q.cancel(pending_id) {
    CancelledPending => ()
    _ => fail("expected CancelledPending")
  }
  match q.cancel(pending_id) {
    NotFound => ()
    _ => fail("expected NotFound after pending cancel")
  }
  let t0 = @task_queue.monotonic_time_us()
  match q.cancel(blocker) {
    CancelRequestedRunning => ()
    _ => fail("expected CancelRequestedRunning")
  }
  let c = require_ok_completion(q, 500_000L)
  let elapsed = @task_queue.monotonic_time_us() - t0
  assert_eq(c.task_id, blocker)
  match c.status {
    Cancelled => ()
    _ => fail("expected Cancelled completion")
  }
  if elapsed >= 500_000L {
    fail("running cancellation did not interrupt the delay")
  }
  match q.pull_completion() {
    None => ()
    Some(_) => fail("cancelled pending task must not complete")
  }
  match q.stats() {
    Ok(s) => {
      assert_eq(s.cancelled, 2L)
      assert_eq(s.completed, 0L)
      assert_eq(s.pending, 0L)
      assert_eq(s.running, 0L)
      assert_eq(s.held_bytes, 0L)
    }
    Err(_) => fail("stats failed")
  }
}

///|
test "shutdown cancels work, joins workers, and is idempotent" {
  let q = expect_queue(@task_queue.TaskQueue::new(2, 2))
  defer q.release()
  let _a = expect_id(q.submit(b"a", 1_000_000L))
  let _b = expect_id(q.submit(b"b", 1_000_000L))
  wait_until_running(q, 2L, 1_000_000L)
  let _c = expect_id(q.submit(b"c", 1_000_000L))
  let _d = expect_id(q.submit(b"d", 1_000_000L))
  let t0 = @task_queue.monotonic_time_us()
  q.shutdown()
  let elapsed = @task_queue.monotonic_time_us() - t0
  if elapsed >= 500_000L {
    fail("shutdown blocked on worker delays")
  }
  q.shutdown()
  match q.stats() {
    Ok(s) => {
      assert_eq(s.pending, 0L)
      assert_eq(s.running, 0L)
      assert_eq(s.held_bytes, 0L)
    }
    Err(_) => fail("stats after shutdown failed")
  }
  match q.submit(b"after", 0L) {
    Err(Closed) => ()
    _ => fail("expected Closed after shutdown")
  }
  match q.wait_completion(1000L) {
    Err(Closed) => ()
    _ => fail("expected Closed when waiting after shutdown")
  }
  q.release()
  q.release()
  assert_true(q.is_released())
  match q.submit(b"released", 0L) {
    Err(Closed) => ()
    _ => fail("expected Closed after release")
  }
}

///|
test "shutdown does not deadlock when completion buffer is full" {
  let q = expect_queue(@task_queue.TaskQueue::new(1, 1))
  defer q.release()
  let id1 = expect_id(q.submit(b"c1", 0L))
  wait_until_completed(q, 1L, 1_000_000L)
  let id2 = expect_id(q.submit(b"c2", 0L))
  wait_until_completed(q, 2L, 1_000_000L)
  let _id3 = expect_id(q.submit(b"c3", 0L))
  @task_queue.sleep_us(30_000L)
  let t0 = @task_queue.monotonic_time_us()
  q.shutdown()
  let elapsed = @task_queue.monotonic_time_us() - t0
  if elapsed >= 500_000L {
    fail("shutdown deadlocked with full completion buffer")
  }
  let mut first_id = 0L
  match q.pull_completion() {
    Some(c) => first_id = c.task_id
    None => fail("c1 missing")
  }
  let mut second_id = 0L
  match q.pull_completion() {
    Some(c) => second_id = c.task_id
    None => fail("c2 missing")
  }
  if !((first_id == id1 && second_id == id2) ||
    (first_id == id2 && second_id == id1)) {
    fail("unexpected queued completion ids")
  }
  match q.pull_completion() {
    None => ()
    Some(_) => fail("c3 should be dropped by shutdown")
  }
  match q.wait_completion(1000L) {
    Err(Closed) => ()
    _ => fail("expected Closed after draining shutdown completions")
  }
}

///|
test "stress concurrent submit and completion" {
  let total = 240
  let q = expect_queue(@task_queue.TaskQueue::new(16, 4))
  defer q.release()
  let seen = FixedArray::make(total, false)
  let mut next = 0
  let mut done = 0
  let mut id_sum = 0L
  let start = @task_queue.monotonic_time_us()
  while done < total {
    while next < total {
      let payload = make_payload(next % 7 * 8, next)
      let delay = if next % 13 == 0 { 1000L } else { 0L }
      match q.submit(payload, delay) {
        Ok(_) => next += 1
        Err(Full) => break
        Err(_) => fail("unexpected submit error during stress")
      }
    }
    let c = require_ok_completion(q, 3_000_000L)
    let idx = c.task_id.to_int() - 1
    if idx < 0 || idx >= total {
      fail("completion id out of range")
    }
    if seen[idx] {
      fail("duplicate completion id")
    }
    seen[idx] = true
    done += 1
    id_sum += c.task_id
    let expected = make_payload(idx % 7 * 8, idx)
    if !bytes_equal(c.payload, expected) {
      fail("stress payload mismatch")
    }
    assert_eq(c.payload.length(), expected.length())
    assert_eq(c.checksum, @task_queue.checksum64(expected))
    match c.status {
      Succeeded => ()
      _ => fail("stress task was unexpectedly cancelled")
    }
    if c.finished_us < start {
      fail("completion timestamp predates stress start")
    }
  }
  assert_eq(next, total)
  assert_eq(done, total)
  assert_eq(id_sum, total.to_int64() * (total.to_int64() + 1L) / 2L)
  for i in 0..<total {
    if !seen[i] {
      fail("missing stress completion")
    }
  }
  match q.stats() {
    Ok(s) => {
      assert_eq(s.submitted, total.to_int64())
      assert_eq(s.completed, total.to_int64())
      assert_eq(s.cancelled, 0L)
      assert_eq(s.pending, 0L)
      assert_eq(s.running, 0L)
      assert_eq(s.queued_completions, 0L)
      assert_eq(s.held_bytes, 0L)
    }
    Err(_) => fail("stats failed after stress")
  }
}
