///|
struct Recorder {
  mut calls : Int32
  mut last_id : Int32
  mut last_value : Double
}

///|
fn Recorder::new() -> Recorder {
  { calls: 0, last_id: 0, last_value: 0.0, }
}

///|
fn Recorder::on_complete(
  self : Recorder,
  id : @animation.TrackId,
  value : Double,
) -> Unit {
  self.calls += 1
  self.last_id = id.value
  self.last_value = value
}

///|
fn assert_close(actual : Double, expected : Double) -> Unit raise {
  let diff = if actual > expected {
    actual - expected
  } else {
    expected - actual
  }
  assert_true(diff <= 0.000000001)
}

///|
fn expect_some(v : Double?) -> Double raise {
  match v {
    Some(x) => x
    None => {
      assert_true(false)
      0.0
    }
  }
}

///|
test "easing endpoints and clamping" {
  let easings : Array[@animation.Easing] = [
    Linear,
    EaseIn,
    EaseOut,
    EaseInOut,
    CubicIn,
    CubicOut,
    CubicInOut,
  ]
  for e in easings {
    assert_close(e.eval(0.0), 0.0)
    assert_close(e.eval(1.0), 1.0)
    assert_close(e.eval(-0.5), 0.0)
    assert_close(e.eval(1.5), 1.0)
  }
  assert_close(@animation.ease_linear(-1.0), 0.0)
  assert_close(@animation.ease_linear(2.0), 1.0)
  assert_close(@animation.ease_in_quad(0.0), 0.0)
  assert_close(@animation.ease_out_quad(1.0), 1.0)
  assert_close(@animation.ease_in_out_quad(0.0), 0.0)
  assert_close(@animation.ease_in_out_quad(1.0), 1.0)
  assert_close(@animation.ease_in_cubic(0.0), 0.0)
  assert_close(@animation.ease_out_cubic(1.0), 1.0)
  assert_close(@animation.ease_in_out_cubic(0.0), 0.0)
  assert_close(@animation.ease_in_out_cubic(1.0), 1.0)
}

///|
test "easing midpoints and custom" {
  assert_close(@animation.Easing::Linear.eval(0.5), 0.5)
  assert_close(@animation.Easing::EaseIn.eval(0.5), 0.25)
  assert_close(@animation.Easing::EaseOut.eval(0.5), 0.75)
  assert_close(@animation.Easing::EaseInOut.eval(0.5), 0.5)
  assert_close(@animation.Easing::CubicIn.eval(0.5), 0.125)
  assert_close(@animation.Easing::CubicOut.eval(0.5), 0.875)
  assert_close(@animation.Easing::CubicInOut.eval(0.5), 0.5)
  assert_close(@animation.Easing::EaseInOut.eval(0.25), 0.125)
  assert_close(@animation.Easing::EaseInOut.eval(0.75), 0.875)
  assert_close(@animation.Easing::CubicInOut.eval(0.25), 0.0625)
  assert_close(@animation.Easing::CubicInOut.eval(0.75), 0.9375)
  let custom : @animation.Easing = Custom(fn(x) { x * x })
  assert_close(custom.eval(0.5), 0.25)
  assert_close(custom.eval(0.0), 0.0)
  assert_close(custom.eval(1.0), 1.0)
  assert_close(custom.eval(2.0), 1.0)
}

///|
test "timeline sampling" {
  let tl = @animation.Timeline::new()
  let id = tl.add_track(100L, 1000L, 0.0, 100.0, Linear, None)
  assert_eq(id.value, 1)
  assert_eq(tl.track_count(), 1)
  assert_true(!tl.is_idle())
  let f1 = tl.sample(100L)
  assert_eq(f1.seq, 1L)
  assert_eq(f1.now_us, 100L)
  assert_eq(f1.samples.length(), 1)
  assert_eq(f1.samples[0].phase, Running)
  assert_close(f1.samples[0].progress, 0.0)
  assert_close(f1.samples[0].value, 0.0)
  assert_true(f1.needs_more)
  let f2 = tl.sample(350L)
  assert_eq(f2.samples.length(), 1)
  assert_close(f2.samples[0].progress, 0.25)
  assert_close(f2.samples[0].value, 25.0)
  assert_close(expect_some(tl.track_value(id)), 25.0)
  let f3 = tl.sample(600L)
  assert_close(f3.samples[0].progress, 0.5)
  assert_close(f3.samples[0].value, 50.0)
  assert_close(expect_some(tl.track_progress(id)), 0.5)
  assert_eq(tl.completed_count(), 0)
  let f4 = tl.sample(1100L)
  assert_eq(f4.samples.length(), 1)
  assert_eq(f4.samples[0].phase, Completed)
  assert_true(f4.samples[0].completed)
  assert_close(f4.samples[0].progress, 1.0)
  assert_close(f4.samples[0].value, 100.0)
  assert_eq(f4.completed.length(), 1)
  assert_eq(f4.completed[0].value, 1)
  assert_true(!f4.needs_more)
  assert_eq(tl.completed_count(), 1)
  assert_eq(tl.track_count(), 0)
  assert_true(tl.is_idle())
  assert_true(tl.track_value(id) is None)
}

///|
test "zero duration completes at start without division by zero" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track(
    500L,
    0L,
    10.0,
    20.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  let before = tl.sample(499L)
  assert_eq(before.samples.length(), 1)
  assert_eq(before.samples[0].phase, Pending)
  assert_close(before.samples[0].progress, 0.0)
  assert_close(before.samples[0].value, 10.0)
  assert_true(!before.samples[0].completed)
  assert_eq(rec.calls, 0)
  let at = tl.sample(500L)
  assert_eq(at.samples.length(), 1)
  assert_eq(at.samples[0].phase, Completed)
  assert_true(at.samples[0].completed)
  assert_close(at.samples[0].progress, 1.0)
  assert_close(at.samples[0].value, 20.0)
  assert_eq(rec.calls, 1)
  assert_eq(rec.last_id, id.value)
  assert_close(rec.last_value, 20.0)
  assert_eq(tl.completed_count(), 1)
  assert_true(tl.is_idle())
  let again = tl.sample(500L)
  assert_eq(again.samples.length(), 0)
  assert_eq(rec.calls, 1)
  assert_eq(tl.completed_count(), 1)
  // Negative duration is clamped to zero as well.
  let neg_id = tl.add_track(1000L, -25L, 3.0, 7.0, Linear, None)
  let neg = tl.sample(1000L)
  assert_eq(neg.samples.length(), 1)
  assert_true(neg.samples[0].completed)
  assert_eq(neg.samples[0].id, neg_id)
  assert_close(neg.samples[0].value, 7.0)
}

///|
test "skipped frames reach final value and callback once" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track(
    0L,
    1000L,
    0.0,
    100.0,
    CubicIn,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  let start = tl.sample(0L)
  assert_close(start.samples[0].value, 0.0)
  // Jump far past the end in a single frame.
  let jumped = tl.sample(100000L)
  assert_eq(jumped.samples.length(), 1)
  assert_true(jumped.samples[0].completed)
  assert_close(jumped.samples[0].progress, 1.0)
  assert_close(jumped.samples[0].value, 100.0)
  assert_eq(rec.calls, 1)
  assert_eq(rec.last_id, id.value)
  assert_close(rec.last_value, 100.0)
  assert_eq(tl.completed_count(), 1)
  // Repeated samples after completion never fire the callback again.
  let update1 = tl.sample(100000L)
  let r2 = tl.sample(200000L)
  assert_eq(update1.samples.length(), 0)
  assert_eq(r2.samples.length(), 0)
  assert_eq(rec.calls, 1)
  assert_eq(tl.completed_count(), 1)
  assert_eq(tl.callback_invocation_count(), 1)
  // Track that is skipped from before start to after end.
  let tl2 = @animation.Timeline::new()
  let rec2 = Recorder::new()
  let id2 = tl2.add_track(
    1000L,
    500L,
    5.0,
    9.0,
    EaseOut,
    Some(fn(tid, v) { rec2.on_complete(tid, v) }),
  )
  let pre = tl2.sample(1000L - 1L)
  assert_eq(pre.samples.length(), 1)
  assert_eq(pre.samples[0].phase, Pending)
  assert_close(pre.samples[0].value, 5.0)
  let skip = tl2.sample(100000L)
  assert_eq(skip.samples.length(), 1)
  assert_true(skip.samples[0].completed)
  assert_eq(skip.samples[0].id, id2)
  assert_close(skip.samples[0].value, 9.0)
  assert_eq(rec2.calls, 1)
  assert_close(rec2.last_value, 9.0)
}

///|
test "repeated sampling at same timestamp is stable" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track(
    0L,
    1000L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  let first = tl.sample(400L)
  assert_eq(first.samples.length(), 1)
  assert_close(first.samples[0].progress, 0.4)
  assert_close(first.samples[0].value, 0.4)
  assert_eq(first.samples[0].id, id)
  assert_true(!first.samples[0].completed)
  assert_eq(rec.calls, 0)
  let mut expected_seq = first.seq
  let mut i = 0
  while i < 5 {
    let same = tl.sample(400L)
    expected_seq += 1L
    assert_eq(same.seq, expected_seq)
    assert_eq(same.samples.length(), 1)
    assert_close(same.samples[0].progress, 0.4)
    assert_close(same.samples[0].value, 0.4)
    assert_true(!same.samples[0].completed)
    assert_eq(rec.calls, 0)
    assert_eq(tl.completed_count(), 0)
    i += 1
  }
  let done = tl.sample(1500L)
  assert_true(done.samples[0].completed)
  assert_eq(rec.calls, 1)
  let mut j = 0
  while j < 3 {
    let after = tl.sample(1500L)
    assert_eq(after.samples.length(), 0)
    assert_eq(after.completed.length(), 0)
    assert_eq(rec.calls, 1)
    assert_eq(tl.completed_count(), 1)
    j += 1
  }
}

///|
test "pause and resume freeze and shift progress" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track(
    0L,
    1000L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  let s1 = tl.sample(200L)
  assert_close(s1.samples[0].progress, 0.2)
  assert_true(tl.pause_track(id, 300L))
  assert_true(tl.is_paused(id))
  assert_eq(expect_some(tl.track_progress(id)), 0.3)
  assert_true(!tl.pause_track(id, 350L))
  let paused = tl.sample(400L)
  assert_eq(paused.samples.length(), 1)
  assert_eq(paused.samples[0].phase, Paused)
  assert_close(paused.samples[0].progress, 0.3)
  assert_close(paused.samples[0].value, 0.3)
  assert_true(!paused.samples[0].completed)
  assert_true(!paused.needs_more)
  assert_eq(tl.pending_work_count(), 0)
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 0)
  assert_eq(rec.calls, 0)
  // Freeze for another sample while paused; value does not move.
  let paused2 = tl.sample(800L)
  assert_close(paused2.samples[0].progress, 0.3)
  assert_true(!paused2.samples[0].completed)
  assert_true(tl.resume_track(id, 900L))
  assert_true(!tl.is_paused(id))
  assert_true(!tl.resume_track(id, 900L))
  let resumed = tl.sample(900L)
  assert_close(resumed.samples[0].progress, 0.3)
  assert_eq(resumed.samples[0].phase, Running)
  let s2 = tl.sample(1200L)
  assert_close(s2.samples[0].progress, 0.6)
  assert_close(s2.samples[0].value, 0.6)
  let s3 = tl.sample(1900L)
  assert_true(s3.samples[0].completed)
  assert_close(s3.samples[0].value, 1.0)
  assert_eq(rec.calls, 1)
  assert_eq(tl.completed_count(), 1)
  // Pause before start delays the start by the paused wall time.
  let tl2 = @animation.Timeline::new()
  let id2 = tl2.add_track(1000L, 1000L, 0.0, 10.0, Linear, None)
  assert_true(tl2.pause_track(id2, 100L))
  let pre = tl2.sample(500L)
  assert_eq(pre.samples[0].phase, Paused)
  assert_close(pre.samples[0].progress, 0.0)
  assert_true(tl2.resume_track(id2, 600L))
  let still_pre = tl2.sample(1600L)
  assert_eq(still_pre.samples[0].phase, Running)
  assert_close(still_pre.samples[0].progress, 0.1)
  assert_close(still_pre.samples[0].value, 1.0)
  let missing : @animation.TrackId = { value: 999, }
  assert_true(!tl2.pause_track(missing, 1700L))
  assert_true(!tl2.resume_track(missing, 1700L))
}

///|
test "pause_all and resume_all" {
  let tl = @animation.Timeline::new()
  let a = tl.add_track(0L, 1000L, 0.0, 1.0, Linear, None)
  let b = tl.add_track(0L, 2000L, 0.0, 1.0, Linear, None)
  assert_eq(tl.pending_work_count(), 2)
  let _ = tl.sample(100L)
  assert_eq(tl.pause_all(200L), 2)
  assert_true(tl.is_paused(a))
  assert_true(tl.is_paused(b))
  assert_eq(tl.pending_work_count(), 0)
  assert_true(!tl.request_frame())
  let f = tl.sample(500L)
  assert_eq(f.samples.length(), 2)
  assert_true(!f.needs_more)
  assert_eq(tl.resume_all(700L), 2)
  assert_eq(tl.pending_work_count(), 2)
  assert_true(tl.request_frame())
  let f2 = tl.sample(1200L)
  assert_eq(f2.samples.length(), 2)
  // 500us paused: a ends at wall 1500, b ends at wall 2700.
  assert_close(f2.samples[0].progress, 0.7)
  assert_close(f2.samples[1].progress, 0.35)
}

///|
test "cancel prevents callback and scheduling" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track(
    0L,
    1000L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  assert_eq(tl.live_callback_count(), 1)
  let _ = tl.sample(100L)
  assert_true(tl.cancel(id))
  assert_true(!tl.contains(id))
  assert_true(!tl.is_paused(id))
  assert_true(tl.track_value(id) is None)
  assert_eq(tl.live_callback_count(), 0)
  assert_eq(tl.released_callback_count(), 1)
  assert_eq(tl.cancelled_count(), 1)
  assert_true(tl.is_idle())
  assert_eq(tl.pending_work_count(), 0)
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 0)
  let f = tl.sample(5000L)
  assert_eq(f.samples.length(), 0)
  assert_eq(f.completed.length(), 0)
  assert_eq(f.callback_invocations, 0)
  assert_true(!f.needs_more)
  assert_eq(rec.calls, 0)
  assert_eq(tl.completed_count(), 0)
  assert_true(!tl.cancel(id))
  assert_eq(tl.cancelled_count(), 1)
  // cancel_all releases every callback without invoking any.
  let rec2 = Recorder::new()
  let _ = tl.add_track(
    0L,
    100L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec2.on_complete(tid, v) }),
  )
  let _ = tl.add_track(
    0L,
    100L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec2.on_complete(tid, v) }),
  )
  assert_eq(tl.live_callback_count(), 2)
  assert_eq(tl.cancel_all(), 2)
  assert_eq(tl.live_callback_count(), 0)
  assert_eq(tl.cancelled_count(), 3)
  assert_eq(tl.released_callback_count(), 3)
  assert_true(tl.is_idle())
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 0)
  let f2 = tl.sample(10000L)
  assert_eq(f2.samples.length(), 0)
  assert_eq(rec2.calls, 0)
}

///|
test "completion callback fires exactly once per track" {
  let tl = @animation.Timeline::new()
  let rec_a = Recorder::new()
  let rec_b = Recorder::new()
  let a = tl.add_track(
    0L,
    100L,
    0.0,
    10.0,
    Linear,
    Some(fn(tid, v) { rec_a.on_complete(tid, v) }),
  )
  let b = tl.add_track(
    0L,
    200L,
    0.0,
    20.0,
    Linear,
    Some(fn(tid, v) { rec_b.on_complete(tid, v) }),
  )
  let f1 = tl.sample(50L)
  assert_eq(f1.samples.length(), 2)
  assert_eq(f1.callback_invocations, 0)
  assert_eq(rec_a.calls, 0)
  assert_eq(rec_b.calls, 0)
  // Single jump completes both; both callbacks fire once in order.
  let f2 = tl.sample(1000L)
  assert_eq(f2.samples.length(), 2)
  assert_eq(f2.completed.length(), 2)
  assert_eq(f2.completed[0], a)
  assert_eq(f2.completed[1], b)
  assert_eq(f2.callback_invocations, 2)
  assert_eq(rec_a.calls, 1)
  assert_eq(rec_b.calls, 1)
  assert_eq(rec_a.last_id, a.value)
  assert_eq(rec_b.last_id, b.value)
  assert_close(rec_a.last_value, 10.0)
  assert_close(rec_b.last_value, 20.0)
  assert_eq(tl.callback_invocation_count(), 2)
  assert_eq(tl.completed_count(), 2)
  assert_eq(tl.live_callback_count(), 0)
  assert_eq(tl.released_callback_count(), 2)
  let f3 = tl.sample(1000L)
  assert_eq(f3.callback_invocations, 0)
  assert_eq(rec_a.calls, 1)
  assert_eq(rec_b.calls, 1)
  assert_eq(tl.callback_invocation_count(), 2)
}

///|
test "callback reentrancy is safe" {
  // Callback cancels another live track.
  let tl = @animation.Timeline::new()
  let rec_a = Recorder::new()
  let rec_b = Recorder::new()
  let tl_ref = tl
  let b_id = tl.add_track(
    0L,
    200L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) { rec_b.on_complete(tid, v) }),
  )
  let _ = tl.add_track(
    0L,
    100L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) {
      rec_a.on_complete(tid, v)
      let _ = tl_ref.cancel(b_id)
    }),
  )
  let f = tl.sample(150L)
  assert_eq(f.samples.length(), 2)
  assert_eq(rec_a.calls, 1)
  assert_eq(rec_b.calls, 0)
  assert_true(!tl.contains(b_id))
  assert_eq(tl.cancelled_count(), 1)
  assert_eq(tl.completed_count(), 1)
  assert_eq(tl.live_callback_count(), 0)
  assert_eq(tl.released_callback_count(), 2)
  let after = tl.sample(500L)
  assert_eq(after.samples.length(), 0)
  assert_eq(rec_b.calls, 0)
  // Callback adds a new track during dispatch.
  let tl2 = @animation.Timeline::new()
  let rec = Recorder::new()
  let mut added = false
  let tl2_ref = tl2
  let _ = tl2.add_track(
    0L,
    100L,
    0.0,
    1.0,
    Linear,
    Some(fn(tid, v) {
      rec.on_complete(tid, v)
      if !added {
        added = true
        let _ = tl2_ref.add_track(100L, 100L, 0.0, 1.0, Linear, None)
      }
    }),
  )
  let f2 = tl2.sample(100L)
  assert_eq(f2.samples.length(), 1)
  assert_true(f2.samples[0].completed)
  assert_eq(rec.calls, 1)
  assert_true(f2.needs_more)
  assert_eq(tl2.track_count(), 1)
  let f3 = tl2.sample(200L)
  assert_eq(f3.samples.length(), 1)
  assert_true(f3.samples[0].completed)
  assert_true(tl2.is_idle())
}

///|
test "idle timeline has zero scheduling work" {
  let tl = @animation.Timeline::new()
  assert_true(tl.is_idle())
  assert_eq(tl.track_count(), 0)
  assert_eq(tl.pending_work_count(), 0)
  assert_eq(tl.wake_request_count(), 0)
  assert_eq(tl.live_callback_count(), 0)
  assert_true(!tl.has_pending_work())
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 0)
  let f = tl.sample(123L)
  assert_eq(f.samples.length(), 0)
  assert_eq(f.completed.length(), 0)
  assert_eq(f.callback_invocations, 0)
  assert_true(!f.needs_more)
  assert_eq(f.seq, 1L)
  assert_eq(f.now_us, 123L)
  assert_eq(tl.frame_seq(), 1L)
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 0)
  assert_eq(tl.completed_count(), 0)
  // Active track requests a frame; after completion no more requests.
  let id = tl.add_track(0L, 100L, 0.0, 1.0, Linear, None)
  assert_true(tl.request_frame())
  assert_eq(tl.wake_request_count(), 1)
  let done = tl.sample(100L)
  assert_true(done.samples[0].completed)
  assert_true(tl.is_idle())
  assert_true(!tl.request_frame())
  assert_eq(tl.wake_request_count(), 1)
  // Paused-only timeline also refuses scheduling.
  let tl2 = @animation.Timeline::new()
  let _ = tl2.add_track(0L, 100L, 0.0, 1.0, Linear, None)
  let _ = tl2.sample(10L)
  let _ = tl2.pause_all(20L)
  assert_true(!tl2.request_frame())
  assert_eq(tl2.wake_request_count(), 0)
  assert_true(tl2.contains(id))
}

///|
test "manual clock is monotonic and counts rollbacks" {
  let clock = @animation.ManualClock::new(0L)
  assert_eq(clock.now(), 0L)
  assert_eq(clock.advance(16667L), 16667L)
  assert_eq(clock.advance(-5L), 16667L)
  assert_eq(clock.rollback_attempts(), 1)
  assert_eq(clock.set(100L), 16667L)
  assert_eq(clock.rollback_attempts(), 2)
  assert_eq(clock.set(20000L), 20000L)
  assert_eq(clock.set(20000L), 20000L)
  assert_eq(clock.rollback_attempts(), 2)
}

///|
test "timeline clock rollback clamps time" {
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let _ = tl.add_track(
    0L,
    1000L,
    0.0,
    100.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  let f1 = tl.sample(600L)
  assert_close(f1.samples[0].value, 60.0)
  let back = tl.sample(500L)
  assert_eq(back.now_us, 600L)
  assert_close(back.samples[0].progress, 0.6)
  assert_close(back.samples[0].value, 60.0)
  assert_true(!back.samples[0].completed)
  assert_eq(tl.rollback_count(), 1)
  assert_eq(rec.calls, 0)
  let done = tl.sample(1100L)
  assert_true(done.samples[0].completed)
  assert_close(done.samples[0].value, 100.0)
  assert_eq(rec.calls, 1)
  // Rollback after completion cannot re-trigger completion/callback.
  let after = tl.sample(500L)
  assert_eq(after.now_us, 1100L)
  assert_eq(after.samples.length(), 0)
  assert_eq(rec.calls, 1)
  assert_eq(tl.completed_count(), 1)
  assert_eq(tl.rollback_count(), 2)
}

///|
test "sample with injected clock and add_track_now" {
  let clock = @animation.ManualClock::new(0L)
  let tl = @animation.Timeline::new()
  let rec = Recorder::new()
  let id = tl.add_track_now(
    clock.now(),
    500L,
    1000L,
    2.0,
    12.0,
    Linear,
    Some(fn(tid, v) { rec.on_complete(tid, v) }),
  )
  assert_eq(clock.advance(250L), 250L)
  let early = tl.sample_with_clock(clock)
  assert_eq(early.now_us, 250L)
  assert_eq(early.samples[0].phase, Pending)
  assert_close(early.samples[0].value, 2.0)
  assert_eq(clock.advance(500L), 750L)
  let mid = tl.sample_with_clock(clock)
  assert_eq(mid.samples[0].phase, Running)
  assert_close(mid.samples[0].progress, 0.25)
  assert_close(mid.samples[0].value, 4.5)
  assert_eq(clock.advance(1000L), 1750L)
  let done = tl.sample_with_clock(clock)
  assert_true(done.samples[0].completed)
  assert_close(done.samples[0].value, 12.0)
  assert_eq(rec.calls, 1)
  assert_eq(rec.last_id, id.value)
  assert_true(tl.is_idle())
  assert_eq(tl.frame_seq(), 3L)
  // Negative delay clamps to zero.
  let id2 = tl.add_track_now(1750L, -100L, 0L, 0.0, 1.0, Linear, None)
  let instant = tl.sample(1750L)
  assert_eq(instant.samples[0].id, id2)
  assert_true(instant.samples[0].completed)
  assert_close(instant.samples[0].value, 1.0)
}
