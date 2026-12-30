// C04 scrolling system: normalized wheel deltas, direct/smooth/inertia behavior,
// boundary clamping, residual pass-through to parent scrollers and monotonic
// frame demand. R2.1 default is direct scrolling at 48 DIP/notch (24 legacy).

///|
pub(all) struct ScrollConfig {
  wheel_step_dip : Double
  smooth : Bool
  inertia : Bool
  friction_per_sec : Double
  min_velocity : Double
  max_velocity : Double
  smooth_speed_dip_per_s : Double
}

///|
pub fn ScrollConfig::direct(wheel_step_dip : Double) -> Result[ScrollConfig, String] {
  let step = match @c.r3_positive_finite(wheel_step_dip, "wheel_step_dip") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok({
    wheel_step_dip: step,
    smooth: false,
    inertia: false,
    friction_per_sec: 6.0,
    min_velocity: 20.0,
    max_velocity: 6000.0,
    smooth_speed_dip_per_s: 2400.0,
  })
}

///|
pub fn ScrollConfig::default() -> Result[ScrollConfig, String] {
  ScrollConfig::direct(@c.R3_DEFAULT_WHEEL_STEP_DIP)
}

///|
pub fn ScrollConfig::legacy_24() -> Result[ScrollConfig, String] {
  ScrollConfig::direct(@c.R3_LEGACY_WHEEL_STEP_DIP)
}

///|
pub fn ScrollConfig::with_smooth(self : ScrollConfig, smooth : Bool) -> ScrollConfig {
  { ..self, smooth, }
}

///|
pub fn ScrollConfig::with_inertia(self : ScrollConfig, inertia : Bool) -> ScrollConfig {
  { ..self, inertia, }
}

///|
pub fn ScrollConfig::with_friction(self : ScrollConfig, friction : Double) -> Result[ScrollConfig, String] {
  match @c.r3_positive_finite(friction, "friction_per_sec") {
    Err(e) => Err(e)
    Ok(v) => Ok({ ..self, friction_per_sec: v, })
  }
}

///|
pub fn ScrollConfig::validate(self : ScrollConfig) -> Result[Unit, String] {
  match @c.r3_positive_finite(self.wheel_step_dip, "wheel_step_dip") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.friction_per_sec < 0.0 || !@c.r3_is_finite(self.friction_per_sec) {
    return Err("friction_per_sec must be finite and non-negative")
  }
  if !@c.r3_is_finite(self.min_velocity) || self.min_velocity < 0.0 ||
    !@c.r3_is_finite(self.max_velocity) ||
    self.max_velocity < self.min_velocity {
    return Err("invalid velocity limits")
  }
  match @c.r3_positive_finite(self.smooth_speed_dip_per_s, "smooth_speed_dip_per_s") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(())
}

///|
pub(all) struct ScrollOutput {
  offset : Double
  consumed_dip : Double
  residual_dip : Double
  needs_next_frame : Bool
}

///|
pub(all) struct ScrollTick {
  offset : Double
  velocity_dip_per_s : Double
  needs_next_frame : Bool
  clock_regressed : Bool
}

///|
pub struct ScrollState {
  mut offset : Double
  mut viewport_extent : Double
  mut content_extent : Double
  mut target_offset : Double
  mut velocity : Double
  mut last_time_us : Int64
}

///|
pub fn ScrollState::new(
  viewport_extent : Double,
  content_extent : Double,
) -> Result[ScrollState, String] {
  if !@c.r3_is_finite(viewport_extent) || viewport_extent <= 0.0 {
    return Err("viewport_extent must be positive and finite")
  }
  if !@c.r3_is_finite(content_extent) || content_extent < 0.0 {
    return Err("content_extent must be finite and non-negative")
  }
  Ok({
    offset: 0.0,
    viewport_extent,
    content_extent,
    target_offset: 0.0,
    velocity: 0.0,
    last_time_us: 0L,
  })
}

///|
pub fn ScrollState::offset(self : ScrollState) -> Double {
  self.offset
}

///|
pub fn ScrollState::max_offset(self : ScrollState) -> Double {
  (self.content_extent - self.viewport_extent).max(0.0)
}

///|
pub fn ScrollState::target_offset(self : ScrollState) -> Double {
  self.target_offset
}

///|
pub fn ScrollState::velocity(self : ScrollState) -> Double {
  self.velocity
}

///|
pub fn ScrollState::needs_animation(self : ScrollState) -> Bool {
  self.velocity.abs() > 0.0 || (self.target_offset - self.offset).abs() > 0.0001
}

///|
pub fn ScrollState::set_bounds(
  self : ScrollState,
  viewport_extent : Double,
  content_extent : Double,
) -> Result[Unit, String] {
  if !@c.r3_is_finite(viewport_extent) || viewport_extent <= 0.0 {
    return Err("viewport_extent must be positive and finite")
  }
  if !@c.r3_is_finite(content_extent) || content_extent < 0.0 {
    return Err("content_extent must be finite and non-negative")
  }
  self.viewport_extent = viewport_extent
  self.content_extent = content_extent
  let max_off = self.max_offset()
  self.offset = self.offset.max(0.0).min(max_off)
  self.target_offset = self.target_offset.max(0.0).min(max_off)
  Ok(())
}

///|
pub fn ScrollState::set_offset(self : ScrollState, offset : Double) -> Result[Unit, String] {
  if !@c.r3_is_finite(offset) {
    return Err("offset must be finite")
  }
  let clamped = offset.max(0.0).min(self.max_offset())
  self.offset = clamped
  self.target_offset = clamped
  self.velocity = 0.0
  Ok(())
}

///|
/// Apply one normalized wheel delta (positive wheel-up moves content down, i.e.
/// decreases scroll offset). Returns the consumed displacement and the residual
/// passed to the parent scroller. Direct mode matches R2.1 semantics exactly.
pub fn ScrollState::apply_wheel(
  self : ScrollState,
  delta_notches : Double,
  time_us : Int64,
  config : ScrollConfig,
) -> Result[ScrollOutput, String] {
  match config.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !@c.r3_is_finite(delta_notches) {
    return Err("delta_notches must be finite")
  }
  let requested = -delta_notches * config.wheel_step_dip
  let max_off = self.max_offset()
  if config.smooth {
    let old_target = self.target_offset
    let new_target = (old_target + requested).max(0.0).min(max_off)
    let consumed = new_target - old_target
    self.target_offset = new_target
    self.velocity = 0.0
    if self.last_time_us == 0L {
      self.last_time_us = time_us
    }
    return Ok({
      offset: self.offset,
      consumed_dip: consumed,
      residual_dip: requested - consumed,
      needs_next_frame: (self.target_offset - self.offset).abs() > 0.0001,
    })
  }
  let old_offset = self.offset
  let new_offset = (old_offset + requested).max(0.0).min(max_off)
  let consumed = new_offset - old_offset
  self.offset = new_offset
  self.target_offset = new_offset
  if config.inertia {
    let impulse = requested * 12.0
    let next_v = (self.velocity + impulse)
      .max(-config.max_velocity)
      .min(config.max_velocity)
    self.velocity = next_v
    if self.last_time_us == 0L {
      self.last_time_us = time_us
    }
  } else {
    self.velocity = 0.0
  }
  Ok({
    offset: self.offset,
    consumed_dip: consumed,
    residual_dip: requested - consumed,
    needs_next_frame: config.inertia && self.velocity.abs() > config.min_velocity,
  })
}

///|
/// Advance smooth/inertia scrolling using a monotonic microsecond timestamp.
pub fn ScrollState::tick(
  self : ScrollState,
  now_us : Int64,
  config : ScrollConfig,
) -> Result[ScrollTick, String] {
  match config.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let mut regressed = false
  let mut dt = 0.0
  if self.last_time_us == 0L {
    self.last_time_us = now_us
  } else if now_us < self.last_time_us {
    regressed = true
    self.last_time_us = now_us
  } else {
    dt = (now_us - self.last_time_us).to_double() / 1_000_000.0
    self.last_time_us = now_us
  }
  if dt > 0.1 {
    dt = 0.1
  }
  let max_off = self.max_offset()
  let mut needs = false
  if config.smooth && (self.target_offset - self.offset).abs() > 0.0001 {
    let diff = self.target_offset - self.offset
    let max_step = config.smooth_speed_dip_per_s * dt
    if diff.abs() <= max_step || dt <= 0.0 {
      if dt > 0.0 {
        self.offset = self.target_offset
      }
    } else {
      let delta = if diff > 0.0 { max_step } else { -max_step }
      self.offset = self.offset + delta
    }
    self.offset = self.offset.max(0.0).min(max_off)
    needs = (self.target_offset - self.offset).abs() > 0.0001
  }
  if config.inertia && self.velocity.abs() > config.min_velocity {
    if dt > 0.0 {
      let next = self.offset + self.velocity * dt
      if next <= 0.0 {
        self.offset = 0.0
        self.velocity = 0.0
        self.target_offset = 0.0
      } else if next >= max_off {
        self.offset = max_off
        self.velocity = 0.0
        self.target_offset = max_off
      } else {
        self.offset = next
        let decay = 1.0 / (1.0 + config.friction_per_sec * dt)
        self.velocity = self.velocity * decay
        if self.velocity.abs() <= config.min_velocity {
          self.velocity = 0.0
        }
      }
    }
    self.target_offset = self.offset
    needs = needs || self.velocity.abs() > 0.0
  } else if config.inertia {
    self.velocity = 0.0
  }
  Ok({
    offset: self.offset,
    velocity_dip_per_s: self.velocity,
    needs_next_frame: needs || self.needs_animation(),
    clock_regressed: regressed,
  })
}

///|
pub fn ScrollState::stop(self : ScrollState) -> Unit {
  self.velocity = 0.0
  self.target_offset = self.offset
}

///|
/// Convenience for nested scrollers: feed a wheel delta through a chain of
/// scrollers (child first). Residual is passed to the next scroller until it is
/// consumed or the chain ends.
pub fn apply_wheel_chain(
  states : Array[ScrollState],
  delta_notches : Double,
  time_us : Int64,
  config : ScrollConfig,
) -> Result[(Array[ScrollOutput], Double), String] {
  let outputs : Array[ScrollOutput] = []
  let mut remaining = delta_notches
  for state in states {
    if remaining == 0.0 {
      outputs.push({
        offset: state.offset,
        consumed_dip: 0.0,
        residual_dip: 0.0,
        needs_next_frame: state.needs_animation(),
      })
    } else {
      let out = match state.apply_wheel(remaining, time_us, config) {
        Err(e) => return Err(e)
        Ok(o) => o
      }
      outputs.push(out)
      remaining = -out.residual_dip / config.wheel_step_dip
    }
  }
  let residual_dip = -remaining * config.wheel_step_dip
  Ok((outputs, residual_dip))
}
