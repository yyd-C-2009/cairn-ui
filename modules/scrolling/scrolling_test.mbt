// Independent tests for C04 scrolling with a fake monotonic clock.

///|
fn approx_sc(a : Double, b : Double) -> Bool {
  (a - b).abs() <= 0.0001
}

///|
fn apply(
  state : ScrollState,
  delta : Double,
  time_us : Int64,
  config : ScrollConfig,
) -> ScrollOutput raise {
  match state.apply_wheel(delta, time_us, config) {
    Ok(o) => o
    Err(e) => fail("apply_wheel failed: " + e)
  }
}

///|
test "direct wheel default 48, legacy 24, quarter ticks, reversal and bounds" {
  let cfg = match ScrollConfig::default() {
    Ok(c) => c
    Err(e) => fail("default config failed: " + e)
  }
  if cfg.wheel_step_dip != 48.0 || cfg.smooth || cfg.inertia {
    fail("default config must be direct 48 DIP")
  }
  let state = match ScrollState::new(200.0, 1000.0) {
    Ok(s) => s
    Err(e) => fail("state create failed: " + e)
  }
  let out = apply(state, -1.0, 100L, cfg)
  if !approx_sc(out.offset, 48.0) || !approx_sc(out.consumed_dip, 48.0) ||
    out.needs_next_frame {
    fail("one notch down did not scroll 48 DIP")
  }
  let s2 = match ScrollState::new(200.0, 1000.0) {
    Ok(s) => s
    Err(_) => fail("state2 failed")
  }
  for i in 0..<4 {
    ignore(apply(s2, -0.25, 100L + i.to_int64(), cfg))
  }
  if !approx_sc(s2.offset(), 48.0) {
    fail("four quarter ticks did not sum to one notch: \{s2.offset()}")
  }
  let up = apply(state, 3.0, 200L, cfg)
  if !approx_sc(up.offset, 0.0) || !approx_sc(up.consumed_dip, -48.0) ||
    !approx_sc(up.residual_dip, -96.0) {
    fail("top boundary clamp residual wrong: \{up.residual_dip}")
  }
  let multi = apply(state, -4.0, 300L, cfg)
  if !approx_sc(multi.offset, 192.0) {
    fail("multi-notch scroll wrong")
  }
  let legacy = match ScrollConfig::legacy_24() {
    Ok(c) => c
    Err(e) => fail("legacy config failed: " + e)
  }
  if legacy.wheel_step_dip != 24.0 {
    fail("legacy step not 24")
  }
  let s3 = match ScrollState::new(200.0, 1000.0) {
    Ok(s) => s
    Err(_) => fail("state3 failed")
  }
  ignore(apply(s3, -1.0, 100L, legacy))
  if !approx_sc(s3.offset(), 24.0) {
    fail("legacy step did not apply 24")
  }
  if ScrollConfig::direct(0.0) is Ok(_) || ScrollConfig::direct(-2.0) is Ok(_) {
    fail("non-positive wheel step accepted")
  }
  let nan : Double = 0.0 / 0.0
  let inf : Double = 1.0 / 0.0
  if ScrollConfig::direct(nan) is Ok(_) || ScrollConfig::direct(inf) is Ok(_) {
    fail("non-finite wheel step accepted")
  }
}

///|
test "nested child to parent residual conservation" {
  let cfg = match ScrollConfig::default() {
    Ok(c) => c
    Err(_) => fail("config failed")
  }
  let child = match ScrollState::new(200.0, 300.0) {
    Ok(s) => s
    Err(_) => fail("child failed")
  }
  let parent = match ScrollState::new(400.0, 2000.0) {
    Ok(s) => s
    Err(_) => fail("parent failed")
  }
  match child.set_offset(80.0) {
    Ok(_) => ()
    Err(_) => fail("set offset failed")
  }
  let (outs, leftover) = match apply_wheel_chain([child, parent], -1.0, 100L, cfg) {
    Ok(v) => v
    Err(e) => fail("chain failed: " + e)
  }
  if !approx_sc(outs[0].consumed_dip, 20.0) || !approx_sc(outs[1].consumed_dip, 28.0) {
    fail("residual split wrong: \{outs[0].consumed_dip}, \{outs[1].consumed_dip}")
  }
  if !approx_sc(leftover, 0.0) || !approx_sc(child.offset(), 100.0) ||
    !approx_sc(parent.offset(), 28.0) {
    fail("nested conservation failed: leftover=\{leftover}")
  }
  let (outs2, leftover2) = match apply_wheel_chain([child, parent], -100.0, 200L, cfg) {
    Ok(v) => v
    Err(_) => fail("chain2 failed")
  }
  ignore(outs2)
  if leftover2 <= 0.0001 {
    fail("overscroll should leave positive residual down: \{leftover2}")
  }
}

///|
test "smooth scrolling, inertia stop and reverse interrupt with fake clock" {
  let cfg = match ScrollConfig::default() {
    Ok(c) => c
    Err(_) => fail("config failed")
  }
  let smooth_cfg = cfg.with_smooth(true)
  let state = match ScrollState::new(200.0, 2000.0) {
    Ok(s) => s
    Err(_) => fail("state failed")
  }
  let out = apply(state, -2.0, 1_000_000L, smooth_cfg)
  if out.needs_next_frame != true || state.offset() != 0.0 {
    fail("smooth wheel should target without teleporting")
  }
  if !approx_sc(state.target_offset(), 96.0) {
    fail("smooth target wrong: \{state.target_offset()}")
  }
  let tick1 = match state.tick(1_016_000L, smooth_cfg) {
    Ok(t) => t
    Err(e) => fail("tick failed: " + e)
  }
  if !tick1.needs_next_frame || tick1.offset <= 0.0 || tick1.offset >= 96.0 {
    fail("smooth first tick did not advance partially: \{tick1.offset}")
  }
  let back = apply(state, 1.0, 1_020_000L, smooth_cfg)
  if !approx_sc(state.target_offset(), 48.0) || !back.needs_next_frame {
    fail("reverse input did not retarget")
  }
  let mut now = 1_020_000L
  let mut iter = 0
  let mut last = tick1
  while iter < 100 {
    now = now + 16_000L
    last = match state.tick(now, smooth_cfg) {
      Ok(t) => t
      Err(_) => fail("settle tick failed")
    }
    if !last.needs_next_frame {
      break
    }
    iter = iter + 1
  }
  if last.needs_next_frame || !approx_sc(state.offset(), 48.0) {
    fail("smooth scroll did not settle: offset=\{state.offset()}")
  }
  let idle = match state.tick(now + 16_000L, smooth_cfg) {
    Ok(t) => t
    Err(_) => fail("idle tick failed")
  }
  if idle.needs_next_frame {
    fail("settled scroller requested frames")
  }
  let inertia_cfg = cfg.with_inertia(true)
  let st = match ScrollState::new(100.0, 5000.0) {
    Ok(s) => s
    Err(_) => fail("inertia state failed")
  }
  let first = apply(st, -3.0, 10_000_000L, inertia_cfg)
  if !first.needs_next_frame || !approx_sc(first.offset, 144.0) {
    fail("inertia wheel immediate displacement wrong")
  }
  let mut tnow = 10_000_000L
  let mut advanced = false
  let mut frames = 0
  while frames < 200 {
    tnow = tnow + 16_000L
    let tick = match st.tick(tnow, inertia_cfg) {
      Ok(t) => t
      Err(_) => fail("inertia tick failed")
    }
    if tick.offset > first.offset + 0.001 {
      advanced = true
    }
    frames = frames + 1
    if !tick.needs_next_frame {
      break
    }
  }
  if !advanced || st.needs_animation() {
    fail("inertia did not advance and stop")
  }
  let stopped = match st.tick(tnow + 16_000L, inertia_cfg) {
    Ok(t) => t
    Err(_) => fail("inertia idle failed")
  }
  if stopped.needs_next_frame {
    fail("stopped inertia requested a frame")
  }
  let reg = match st.tick(tnow - 32_000L, inertia_cfg) {
    Ok(t) => t
    Err(_) => fail("regression tick failed")
  }
  if !reg.clock_regressed {
    fail("clock regression not flagged")
  }
}
