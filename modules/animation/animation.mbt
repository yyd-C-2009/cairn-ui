///|
/// Easing curve applied to normalized progress in [0, 1].
///
/// Built-in curves map 0 -> 0 and 1 -> 1 exactly. Custom curves are called
/// with the input clamped to [0, 1].
pub(all) enum Easing {
  Linear
  EaseIn
  EaseOut
  EaseInOut
  CubicIn
  CubicOut
  CubicInOut
  Custom((Double) -> Double)
}

///|
fn clamp_unit(t : Double) -> Double {
  if t <= 0.0 {
    0.0
  } else if t >= 1.0 {
    1.0
  } else {
    t
  }
}

///|
pub fn ease_linear(t : Double) -> Double {
  clamp_unit(t)
}

///|
pub fn ease_in_quad(t : Double) -> Double {
  let x = clamp_unit(t)
  x * x
}

///|
pub fn ease_out_quad(t : Double) -> Double {
  let x = clamp_unit(t)
  let inv = 1.0 - x
  1.0 - inv * inv
}

///|
pub fn ease_in_out_quad(t : Double) -> Double {
  let x = clamp_unit(t)
  if x < 0.5 {
    2.0 * x * x
  } else {
    let inv = -2.0 * x + 2.0
    1.0 - inv * inv / 2.0
  }
}

///|
pub fn ease_in_cubic(t : Double) -> Double {
  let x = clamp_unit(t)
  x * x * x
}

///|
pub fn ease_out_cubic(t : Double) -> Double {
  let x = clamp_unit(t)
  let inv = 1.0 - x
  1.0 - inv * inv * inv
}

///|
pub fn ease_in_out_cubic(t : Double) -> Double {
  let x = clamp_unit(t)
  if x < 0.5 {
    4.0 * x * x * x
  } else {
    let inv = -2.0 * x + 2.0
    1.0 - inv * inv * inv / 2.0
  }
}

///|
pub fn Easing::eval(self : Easing, t : Double) -> Double {
  let x = clamp_unit(t)
  match self {
    Linear => x
    EaseIn => ease_in_quad(x)
    EaseOut => ease_out_quad(x)
    EaseInOut => ease_in_out_quad(x)
    CubicIn => ease_in_cubic(x)
    CubicOut => ease_out_cubic(x)
    CubicInOut => ease_in_out_cubic(x)
    Custom(f) => f(x)
  }
}

///|
/// Positive track identifier. 0 is reserved as "no track" by convention.
#derive(Eq, Debug)
pub(all) struct TrackId {
  value : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum TrackPhase {
  Pending
  Running
  Paused
  Completed
  Cancelled
}

///|
/// Value sampled for one live track at a frame timestamp.
#derive(Debug)
pub(all) struct TrackSample {
  id : TrackId
  phase : TrackPhase
  progress : Double
  value : Double
  completed : Bool
}

///|
/// Result of a single Timeline::sample call.
#derive(Debug)
pub(all) struct FrameUpdate {
  seq : Int64
  now_us : Int64
  samples : Array[TrackSample]
  completed : Array[TrackId]
  needs_more : Bool
  callback_invocations : Int32
}

///|
struct Track {
  id : Int32
  start_us : Int64
  duration_us : Int64
  from : Double
  to : Double
  easing : Easing
  mut paused : Bool
  mut paused_at_us : Int64
  mut paused_total_us : Int64
  mut last_progress : Double
  mut last_value : Double
  mut on_complete : ((TrackId, Double) -> Unit)?
}

///|
priv struct PendingCallback {
  callback : (TrackId, Double) -> Unit
  id : TrackId
  value : Double
}

///|
/// Effective wall time after subtracting time spent paused. A track's paused
/// time shifts its start forward, so pausing before start also delays it.
fn Track::effective_time(self : Track, now_us : Int64) -> Int64 {
  now_us - self.paused_total_us
}

///|
fn Track::progress_at(self : Track, now_us : Int64) -> Double {
  let effective_now = self.effective_time(now_us)
  if effective_now < self.start_us {
    0.0
  } else if self.duration_us <= 0L {
    1.0
  } else {
    let elapsed = effective_now - self.start_us
    if elapsed >= self.duration_us {
      1.0
    } else {
      elapsed.to_double() / self.duration_us.to_double()
    }
  }
}

///|
fn Track::is_started_at(self : Track, now_us : Int64) -> Bool {
  self.effective_time(now_us) >= self.start_us
}

///|
fn Track::is_finished_at(self : Track, now_us : Int64) -> Bool {
  let effective_now = self.effective_time(now_us)
  if effective_now < self.start_us {
    false
  } else if self.duration_us <= 0L {
    true
  } else {
    effective_now - self.start_us >= self.duration_us
  }
}

///|
fn Track::value_for_progress(self : Track, progress : Double) -> Double {
  if progress <= 0.0 {
    self.from
  } else if progress >= 1.0 {
    self.to
  } else {
    let eased = self.easing.eval(progress)
    self.from + (self.to - self.from) * eased
  }
}

///|
/// Injectable manual microsecond clock for tests and deterministic playback.
/// Backward movement is refused and counted as a rollback attempt.
pub struct ManualClock {
  mut current_us : Int64
  mut rollback_attempts : Int32
}

///|
pub fn ManualClock::new(start_us : Int64) -> ManualClock {
  { current_us: start_us, rollback_attempts: 0, }
}

///|
pub fn ManualClock::now(self : ManualClock) -> Int64 {
  self.current_us
}

///|
/// Advance by a non-negative delta. Negative deltas are ignored and counted.
pub fn ManualClock::advance(self : ManualClock, delta_us : Int64) -> Int64 {
  if delta_us < 0L {
    self.rollback_attempts += 1
  } else {
    self.current_us += delta_us
  }
  self.current_us
}

///|
/// Set absolute time. Backward values are clamped to the current time and
/// counted as rollback attempts.
pub fn ManualClock::set(self : ManualClock, now_us : Int64) -> Int64 {
  if now_us < self.current_us {
    self.rollback_attempts += 1
  } else {
    self.current_us = now_us
  }
  self.current_us
}

///|
pub fn ManualClock::rollback_attempts(self : ManualClock) -> Int32 {
  self.rollback_attempts
}

///|
/// Any clock exposing monotonic microseconds can drive a Timeline by passing
/// its timestamp to Timeline::sample, or via Timeline::sample_with_clock.
pub(open) trait MicrosecondClock {
  fn now_us(Self) -> Int64
}

///|
pub impl MicrosecondClock for ManualClock with fn now_us(self) {
  self.current_us
}

///|
/// Timeline of animation tracks driven by injected microsecond timestamps.
///
/// Time policy: the timeline tracks the maximum timestamp seen in
/// sample/pause/resume (last_time_us). A smaller timestamp is clamped to that
/// maximum and counted in rollback_count, so sampled values never move
/// backwards and completion can never fire twice because of a clock rollback.
pub struct Timeline {
  mut next_id : Int32
  mut tracks : Array[Track]
  mut frame_seq : Int64
  mut last_time_us : Int64?
  mut rollback_count : Int32
  mut wake_request_count : Int32
  mut completed_count : Int32
  mut cancelled_count : Int32
  mut live_callback_count : Int32
  mut released_callback_count : Int32
  mut callback_invocation_count : Int32
}

///|
pub fn Timeline::new() -> Timeline {
  {
    next_id: 1,
    tracks: [],
    frame_seq: 0L,
    last_time_us: None,
    rollback_count: 0,
    wake_request_count: 0,
    completed_count: 0,
    cancelled_count: 0,
    live_callback_count: 0,
    released_callback_count: 0,
    callback_invocation_count: 0,
  }
}

///|
/// Clamp an injected timestamp to the timeline's running maximum and count
/// rollback attempts. All time-consuming APIs go through this helper.
fn Timeline::normalize_time(self : Timeline, now_us : Int64) -> Int64 {
  match self.last_time_us {
    None => {
      self.last_time_us = Some(now_us)
      now_us
    }
    Some(prev) =>
      if now_us < prev {
        self.rollback_count += 1
        prev
      } else {
        self.last_time_us = Some(now_us)
        now_us
      }
  }
}

///|
/// Add a track with an absolute start time and duration in microseconds.
/// Negative durations are clamped to zero. A zero-duration track completes on
/// the first sample at or after its start time without dividing by zero.
pub fn Timeline::add_track(
  self : Timeline,
  start_us : Int64,
  duration_us : Int64,
  from : Double,
  to : Double,
  easing : Easing,
  on_complete : ((TrackId, Double) -> Unit)?,
) -> TrackId {
  let id = self.next_id
  self.next_id += 1
  let dur = if duration_us < 0L { 0L } else { duration_us }
  match on_complete {
    Some(_) => self.live_callback_count += 1
    None => ()
  }
  self.tracks.push({
    id,
    start_us,
    duration_us: dur,
    from,
    to,
    easing,
    paused: false,
    paused_at_us: 0L,
    paused_total_us: 0L,
    last_progress: 0.0,
    last_value: from,
    on_complete,
  })
  { value: id, }
}

///|
/// Convenience wrapper for registering a track with a required callback.
pub fn Timeline::add_track_with_callback(
  self : Timeline,
  start_us : Int64,
  duration_us : Int64,
  from : Double,
  to : Double,
  easing : Easing,
  on_complete : (TrackId, Double) -> Unit,
) -> TrackId {
  self.add_track(start_us, duration_us, from, to, easing, Some(on_complete))
}

///|
/// Add a track whose start is delayed by delay_us from now_us.
pub fn Timeline::add_track_now(
  self : Timeline,
  now_us : Int64,
  delay_us : Int64,
  duration_us : Int64,
  from : Double,
  to : Double,
  easing : Easing,
  on_complete : ((TrackId, Double) -> Unit)?,
) -> TrackId {
  let delay = if delay_us < 0L { 0L } else { delay_us }
  self.add_track(now_us + delay, duration_us, from, to, easing, on_complete)
}

///|
fn Timeline::find_track_index(self : Timeline, id : TrackId) -> Int32 {
  let n = self.tracks.length()
  let mut i = 0
  while i < n {
    if self.tracks[i].id == id.value {
      return i
    }
    i += 1
  }
  -1
}

///|
fn Timeline::release_track_callback(self : Timeline, track : Track) -> Unit {
  match track.on_complete {
    Some(_) => {
      track.on_complete = None
      self.live_callback_count -= 1
      self.released_callback_count += 1
    }
    None => ()
  }
}

///|
/// Sample all tracks at now_us. Values are stable for repeated calls at the
/// same timestamp. Completed tracks are removed and their callbacks invoked
/// exactly once after all track state is updated.
pub fn Timeline::sample(self : Timeline, now_us : Int64) -> FrameUpdate {
  let t = self.normalize_time(now_us)
  self.frame_seq += 1L
  let samples : Array[TrackSample] = []
  let completed_ids : Array[TrackId] = []
  let pending_callbacks : Array[PendingCallback] = []
  let remaining : Array[Track] = []
  let tracks = self.tracks
  let n = tracks.length()
  let mut i = 0
  while i < n {
    let track = tracks[i]
    i += 1
    let id = { value: track.id, }
    if track.paused {
      samples.push({
        id,
        phase: Paused,
        progress: track.last_progress,
        value: track.last_value,
        completed: false,
      })
      remaining.push(track)
    } else if track.is_finished_at(t) {
      track.last_progress = 1.0
      track.last_value = track.to
      samples.push({
        id,
        phase: Completed,
        progress: 1.0,
        value: track.to,
        completed: true,
      })
      completed_ids.push(id)
      self.completed_count += 1
      match track.on_complete {
        Some(cb) => {
          track.on_complete = None
          self.live_callback_count -= 1
          self.released_callback_count += 1
          pending_callbacks.push({ callback: cb, id, value: track.to, })
        }
        None => ()
      }
    } else {
      let progress = track.progress_at(t)
      let value = track.value_for_progress(progress)
      track.last_progress = progress
      track.last_value = value
      let phase = if track.is_started_at(t) { Running } else { Pending }
      samples.push({ id, phase, progress, value, completed: false, })
      remaining.push(track)
    }
  }
  self.tracks = remaining
  let cb_count = pending_callbacks.length()
  let mut j = 0
  while j < cb_count {
    let pending = pending_callbacks[j]
    j += 1
    self.callback_invocation_count += 1
    (pending.callback)(pending.id, pending.value)
  }
  let needs_more = self.has_pending_work()
  {
    seq: self.frame_seq,
    now_us: t,
    samples,
    completed: completed_ids,
    needs_more,
    callback_invocations: cb_count,
  }
}

///|
/// Pause a track at now_us, freezing its current value. Returns false if the
/// track does not exist or is already paused.
pub fn Timeline::pause_track(
  self : Timeline,
  id : TrackId,
  now_us : Int64,
) -> Bool {
  let t = self.normalize_time(now_us)
  let idx = self.find_track_index(id)
  if idx < 0 {
    return false
  }
  let track = self.tracks[idx]
  if track.paused {
    return false
  }
  let progress = track.progress_at(t)
  track.last_progress = progress
  track.last_value = track.value_for_progress(progress)
  track.paused = true
  track.paused_at_us = t
  true
}

///|
/// Resume a paused track at now_us. Paused wall time is excluded from
/// progress. Returns false if the track does not exist or is not paused.
pub fn Timeline::resume_track(
  self : Timeline,
  id : TrackId,
  now_us : Int64,
) -> Bool {
  let t = self.normalize_time(now_us)
  let idx = self.find_track_index(id)
  if idx < 0 {
    return false
  }
  let track = self.tracks[idx]
  if !track.paused {
    return false
  }
  let delta = if t > track.paused_at_us { t - track.paused_at_us } else { 0L }
  track.paused_total_us += delta
  track.paused = false
  track.paused_at_us = 0L
  true
}

///|
pub fn Timeline::pause_all(self : Timeline, now_us : Int64) -> Int32 {
  let t = self.normalize_time(now_us)
  let mut count = 0
  for track in self.tracks {
    if !track.paused {
      let progress = track.progress_at(t)
      track.last_progress = progress
      track.last_value = track.value_for_progress(progress)
      track.paused = true
      track.paused_at_us = t
      count += 1
    }
  }
  count
}

///|
pub fn Timeline::resume_all(self : Timeline, now_us : Int64) -> Int32 {
  let t = self.normalize_time(now_us)
  let mut count = 0
  for track in self.tracks {
    if track.paused {
      let delta = if t > track.paused_at_us {
        t - track.paused_at_us
      } else {
        0L
      }
      track.paused_total_us += delta
      track.paused = false
      track.paused_at_us = 0L
      count += 1
    }
  }
  count
}

///|
/// Cancel a track. Its callback is cleared without being invoked and the
/// track is removed, so no future sample or scheduling sees it.
pub fn Timeline::cancel(self : Timeline, id : TrackId) -> Bool {
  let idx = self.find_track_index(id)
  if idx < 0 {
    return false
  }
  let track = self.tracks[idx]
  self.release_track_callback(track)
  let remaining : Array[Track] = []
  let n = self.tracks.length()
  let mut i = 0
  while i < n {
    if i != idx {
      remaining.push(self.tracks[i])
    }
    i += 1
  }
  self.tracks = remaining
  self.cancelled_count += 1
  true
}

///|
/// Cancel all live tracks, releasing every pending callback without invoking
/// it. Returns the number of cancelled tracks.
pub fn Timeline::cancel_all(self : Timeline) -> Int32 {
  let count = self.tracks.length()
  for track in self.tracks {
    self.release_track_callback(track)
  }
  self.tracks = []
  self.cancelled_count += count
  count
}

///|
/// Number of live tracks (pending, running or paused).
pub fn Timeline::track_count(self : Timeline) -> Int32 {
  self.tracks.length()
}

///|
/// True when no live tracks remain.
pub fn Timeline::is_idle(self : Timeline) -> Bool {
  self.tracks.length() == 0
}

///|
/// Number of live tracks that still need future frames (not paused).
pub fn Timeline::pending_work_count(self : Timeline) -> Int32 {
  let mut count = 0
  for track in self.tracks {
    if !track.paused {
      count += 1
    }
  }
  count
}

///|
/// True when at least one non-paused track needs sampling.
pub fn Timeline::has_pending_work(self : Timeline) -> Bool {
  let mut found = false
  for track in self.tracks {
    if !track.paused {
      found = true
    }
  }
  found
}

///|
/// Ask the host scheduler for a frame. Returns true and increments
/// wake_request_count only when there is pending work; idle or paused-only
/// timelines return false and leave the counter untouched.
pub fn Timeline::request_frame(self : Timeline) -> Bool {
  if self.has_pending_work() {
    self.wake_request_count += 1
    true
  } else {
    false
  }
}

///|
pub fn Timeline::contains(self : Timeline, id : TrackId) -> Bool {
  self.find_track_index(id) >= 0
}

///|
pub fn Timeline::is_paused(self : Timeline, id : TrackId) -> Bool {
  let idx = self.find_track_index(id)
  if idx < 0 {
    false
  } else {
    self.tracks[idx].paused
  }
}

///|
/// Last sampled (or frozen-at-pause) value of a live track.
pub fn Timeline::track_value(self : Timeline, id : TrackId) -> Double? {
  let idx = self.find_track_index(id)
  if idx < 0 {
    None
  } else {
    Some(self.tracks[idx].last_value)
  }
}

///|
/// Last sampled progress of a live track.
pub fn Timeline::track_progress(self : Timeline, id : TrackId) -> Double? {
  let idx = self.find_track_index(id)
  if idx < 0 {
    None
  } else {
    Some(self.tracks[idx].last_progress)
  }
}

///|
pub fn Timeline::frame_seq(self : Timeline) -> Int64 {
  self.frame_seq
}

///|
pub fn Timeline::rollback_count(self : Timeline) -> Int32 {
  self.rollback_count
}

///|
pub fn Timeline::wake_request_count(self : Timeline) -> Int32 {
  self.wake_request_count
}

///|
pub fn Timeline::completed_count(self : Timeline) -> Int32 {
  self.completed_count
}

///|
pub fn Timeline::cancelled_count(self : Timeline) -> Int32 {
  self.cancelled_count
}

///|
/// Callbacks registered on live tracks. Drops to 0 on completion or cancel.
pub fn Timeline::live_callback_count(self : Timeline) -> Int32 {
  self.live_callback_count
}

///|
/// Callbacks cleared because their track completed or was cancelled.
pub fn Timeline::released_callback_count(self : Timeline) -> Int32 {
  self.released_callback_count
}

///|
pub fn Timeline::callback_invocation_count(self : Timeline) -> Int32 {
  self.callback_invocation_count
}

///|
/// Sample the timeline using any MicrosecondClock implementation.
pub fn[T : MicrosecondClock] Timeline::sample_with_clock(
  self : Timeline,
  clock : T,
) -> FrameUpdate {
  self.sample(clock.now_us())
}
