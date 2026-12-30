///|
/// Errors returned by queue operations. FFI failures are mapped to this enum
/// at the MoonBit boundary.
#derive(Eq, Debug)
pub(all) enum QueueError {
  InvalidArgument
  CreateFailed
  OutOfMemory
  Closed
  Full
  Timeout
  InvalidFrameSequence
}

///|
/// Completion state of a task that reached the completion queue.
#derive(Eq, Debug)
pub(all) enum CompletionStatus {
  Succeeded
  Cancelled
}

///|
/// Result of asking to cancel a task id.
#derive(Eq, Debug)
pub(all) enum CancelOutcome {
  NotFound
  CancelledPending
  CancelRequestedRunning
}

///|
/// One finished task result. `payload` is an owned MoonBit copy created from
/// the native completion buffer; `checksum` is FNV-1a 64 over `payload`.
pub(all) struct TaskCompletion {
  task_id : Int64
  frame_seq : Int64
  status : CompletionStatus
  payload : Bytes
  checksum : UInt64
  finished_us : Int64
}

///|
/// Snapshot of queue counters. All counts are fixed-width Int64 for a stable
/// FFI boundary. `held_bytes` counts native payload bytes still referenced by
/// the queue (pending, running, or queued completions).
pub(all) struct QueueStats {
  capacity : Int64
  workers : Int64
  pending : Int64
  pending_latest : Int64
  running : Int64
  queued_completions : Int64
  completed : Int64
  cancelled : Int64
  replaced : Int64
  submitted : Int64
  failed : Int64
  full_rejects : Int64
  held_bytes : Int64
}

///|
/// Opaque owner of a native bounded task queue. Call `release` exactly once
/// when finished; all other methods become `Closed`/`NotFound` after release.
pub struct TaskQueue {
  mut handle : Int64
}

// --- Native FFI -----------------------------------------------------------

///|
extern "C" fn monotonic_us_ffi() -> Int64 = "cairn_task_monotonic_us"

///|
extern "C" fn sleep_us_ffi(us : Int64) -> Unit = "cairn_task_sleep_us"

///|
#borrow(data)
extern "C" fn checksum64_ffi(data : Bytes, len : Int32) -> UInt64 = "cairn_task_checksum64"

///|
extern "C" fn queue_new_ffi(capacity : Int32, worker_count : Int32) -> Int64 = "cairn_task_queue_new"

///|
#borrow(payload)
extern "C" fn queue_submit_ffi(
  handle : Int64,
  payload : Bytes,
  len : Int32,
  delay_us : Int64,
) -> Int64 = "cairn_task_queue_submit"

///|
#borrow(payload)
extern "C" fn queue_submit_wait_ffi(
  handle : Int64,
  payload : Bytes,
  len : Int32,
  delay_us : Int64,
  timeout_us : Int64,
) -> Int64 = "cairn_task_queue_submit_wait"

///|
#borrow(payload)
extern "C" fn queue_submit_latest_ffi(
  handle : Int64,
  frame_seq : Int64,
  payload : Bytes,
  len : Int32,
  delay_us : Int64,
) -> Int64 = "cairn_task_queue_submit_latest"

///|
extern "C" fn queue_cancel_ffi(handle : Int64, task_id : Int64) -> Int32 = "cairn_task_queue_cancel"

///|
extern "C" fn queue_pull_completion_ffi(handle : Int64) -> Int64 = "cairn_task_queue_pull_completion"

///|
extern "C" fn queue_wait_completion_ffi(
  handle : Int64,
  timeout_us : Int64,
) -> Int64 = "cairn_task_queue_wait_completion"

///|
extern "C" fn queue_shutdown_ffi(handle : Int64) -> Unit = "cairn_task_queue_shutdown"

///|
extern "C" fn queue_release_ffi(handle : Int64) -> Unit = "cairn_task_queue_release"

///|
extern "C" fn queue_stat_ffi(handle : Int64, which : Int32) -> Int64 = "cairn_task_queue_stat"

///|
extern "C" fn completion_task_id_ffi(handle : Int64) -> Int64 = "cairn_task_completion_task_id"

///|
extern "C" fn completion_frame_seq_ffi(handle : Int64) -> Int64 = "cairn_task_completion_frame_seq"

///|
extern "C" fn completion_status_ffi(handle : Int64) -> Int32 = "cairn_task_completion_status"

///|
extern "C" fn completion_checksum_ffi(handle : Int64) -> UInt64 = "cairn_task_completion_checksum"

///|
extern "C" fn completion_finished_us_ffi(handle : Int64) -> Int64 = "cairn_task_completion_finished_us"

///|
extern "C" fn completion_payload_ffi(handle : Int64) -> Bytes = "cairn_task_completion_payload"

///|
extern "C" fn completion_release_ffi(handle : Int64) -> Unit = "cairn_task_completion_release"

// --- Public API -----------------------------------------------------------

///|
/// Monotonic microsecond clock (QueryPerformanceCounter on Windows).
pub fn monotonic_time_us() -> Int64 {
  monotonic_us_ffi()
}

///|
/// FNV-1a 64-bit checksum over the borrowed bytes. This is the same checksum
/// the native worker computes on its owned payload copy.
pub fn checksum64(data : Bytes) -> UInt64 {
  checksum64_ffi(data, data.length())
}

///|
/// Small test/support sleep helper. Not part of the scheduling contract.
pub fn sleep_us(us : Int64) -> Unit {
  sleep_us_ffi(us)
}

///|
fn map_queue_error(code : Int64) -> QueueError {
  match code {
    -1L => InvalidArgument
    -2L => Closed
    -3L => Full
    -4L => OutOfMemory
    -5L => InvalidFrameSequence
    -6L => Timeout
    _ => InvalidArgument
  }
}

///|
fn build_completion(handle : Int64) -> TaskCompletion {
  let task_id = completion_task_id_ffi(handle)
  let frame_seq = completion_frame_seq_ffi(handle)
  let status = if completion_status_ffi(handle) == 0 {
    Succeeded
  } else {
    Cancelled
  }
  let payload = completion_payload_ffi(handle)
  let checksum = completion_checksum_ffi(handle)
  let finished_us = completion_finished_us_ffi(handle)
  completion_release_ffi(handle)
  { task_id, frame_seq, status, payload, checksum, finished_us, }
}

///|
/// Create a queue with `capacity` bounded pending slots and `worker_count`
/// native worker threads. Completion storage is bounded to
/// `capacity + worker_count` entries.
pub fn TaskQueue::new(
  capacity : Int32,
  worker_count : Int32,
) -> Result[TaskQueue, QueueError] {
  if capacity <= 0 || worker_count <= 0 || worker_count > 64 {
    return Err(InvalidArgument)
  }
  let handle = queue_new_ffi(capacity, worker_count)
  if handle == 0L {
    return Err(CreateFailed)
  }
  Ok({ handle, })
}

///|
/// Try to enqueue a normal task. Copies payload bytes into a native buffer.
/// Returns the positive task id, or Full/Closed/InvalidArgument.
pub fn TaskQueue::submit(
  self : TaskQueue,
  payload : Bytes,
  delay_us : Int64,
) -> Result[Int64, QueueError] {
  if self.handle == 0L {
    return Err(Closed)
  }
  if delay_us < 0L {
    return Err(InvalidArgument)
  }
  let code = queue_submit_ffi(self.handle, payload, payload.length(), delay_us)
  if code > 0L {
    Ok(code)
  } else {
    Err(map_queue_error(code))
  }
}

///|
/// Enqueue a normal task, waiting up to `timeout_us` for a pending slot.
/// A negative timeout waits indefinitely; zero is non-blocking.
pub fn TaskQueue::submit_wait(
  self : TaskQueue,
  payload : Bytes,
  delay_us : Int64,
  timeout_us : Int64,
) -> Result[Int64, QueueError] {
  if self.handle == 0L {
    return Err(Closed)
  }
  if delay_us < 0L {
    return Err(InvalidArgument)
  }
  let code = queue_submit_wait_ffi(
    self.handle,
    payload,
    payload.length(),
    delay_us,
    timeout_us,
  )
  if code > 0L {
    Ok(code)
  } else {
    Err(map_queue_error(code))
  }
}

///|
/// Submit the latest frame payload. `frame_seq` must be strictly greater than
/// every previously accepted latest-frame sequence. Any pending latest frame
/// is dropped and any older in-flight latest frame is cancelled.
pub fn TaskQueue::submit_latest_frame(
  self : TaskQueue,
  frame_seq : Int64,
  payload : Bytes,
  delay_us : Int64,
) -> Result[Int64, QueueError] {
  if self.handle == 0L {
    return Err(Closed)
  }
  if delay_us < 0L {
    return Err(InvalidArgument)
  }
  let code = queue_submit_latest_ffi(
    self.handle,
    frame_seq,
    payload,
    payload.length(),
    delay_us,
  )
  if code > 0L {
    Ok(code)
  } else {
    Err(map_queue_error(code))
  }
}

///|
/// Cancel a task by id. Pending tasks are dropped immediately; a running task
/// is marked cancelled and completes with `CompletionStatus::Cancelled`.
pub fn TaskQueue::cancel(self : TaskQueue, task_id : Int64) -> CancelOutcome {
  if self.handle == 0L || task_id <= 0L {
    return NotFound
  }
  match queue_cancel_ffi(self.handle, task_id) {
    1 => CancelledPending
    2 => CancelRequestedRunning
    _ => NotFound
  }
}

///|
/// Non-blocking completion poll. Transfers the native completion payload into
/// an owned MoonBit `Bytes` and releases the native completion record.
pub fn TaskQueue::pull_completion(self : TaskQueue) -> TaskCompletion? {
  if self.handle == 0L {
    return None
  }
  let handle = queue_pull_completion_ffi(self.handle)
  if handle <= 0L {
    None
  } else {
    Some(build_completion(handle))
  }
}

///|
/// Wait for a completion (negative timeout waits forever). Returns Timeout
/// if no completion arrives before the deadline, Closed after shutdown has
/// drained all queued completions.
pub fn TaskQueue::wait_completion(
  self : TaskQueue,
  timeout_us : Int64,
) -> Result[TaskCompletion, QueueError] {
  if self.handle == 0L {
    return Err(Closed)
  }
  let handle = queue_wait_completion_ffi(self.handle, timeout_us)
  if handle > 0L {
    Ok(build_completion(handle))
  } else if handle == 0L {
    Err(Timeout)
  } else if handle == -2L {
    Err(Closed)
  } else {
    Err(InvalidArgument)
  }
}

///|
/// Snapshot queue counters.
pub fn TaskQueue::stats(self : TaskQueue) -> Result[QueueStats, QueueError] {
  if self.handle == 0L {
    return Err(Closed)
  }
  let h = self.handle
  Ok({
    capacity: queue_stat_ffi(h, 0),
    workers: queue_stat_ffi(h, 1),
    pending: queue_stat_ffi(h, 2),
    pending_latest: queue_stat_ffi(h, 3),
    running: queue_stat_ffi(h, 4),
    queued_completions: queue_stat_ffi(h, 5),
    completed: queue_stat_ffi(h, 6),
    cancelled: queue_stat_ffi(h, 7),
    replaced: queue_stat_ffi(h, 8),
    submitted: queue_stat_ffi(h, 9),
    failed: queue_stat_ffi(h, 12),
    full_rejects: queue_stat_ffi(h, 10),
    held_bytes: queue_stat_ffi(h, 11),
  })
}

///|
/// Stop accepting work, drop pending work, cancel in-flight work, and join
/// all worker threads. Idempotent; queued completions remain readable until
/// `release`.
pub fn TaskQueue::shutdown(self : TaskQueue) -> Unit {
  if self.handle != 0L {
    queue_shutdown_ffi(self.handle)
  }
}

///|
/// Shut down the queue if needed and free all native resources. The wrapper
/// handle is zeroed so repeated release calls are safe no-ops.
pub fn TaskQueue::release(self : TaskQueue) -> Unit {
  if self.handle != 0L {
    queue_release_ffi(self.handle)
    self.handle = 0L
  }
}

///|
/// Whether this wrapper has already been released.
pub fn TaskQueue::is_released(self : TaskQueue) -> Bool {
  self.handle == 0L
}
