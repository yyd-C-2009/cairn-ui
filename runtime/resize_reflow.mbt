// R2.1 resize reflow coalescer: merges WM_SIZE during WM_ENTERSIZEMOVE into the
// latest valid client size, emits at ~16ms cadence, skips unchanged sizes,
// stops the timer on WM_EXITSIZEMOVE and handles minimize/restore/DPI/close.

///|
pub struct ResizeCoalescer {
  priv interval_us : Int64
  priv mut active : Bool
  priv mut timer_running : Bool
  priv mut minimized : Bool
  priv mut pending : (Int32, Int32)?
  priv mut latest_valid : (Int32, Int32)?
  priv mut last_emitted : (Int32, Int32)?
  priv mut last_emit_us : Int64
  priv mut emissions : Int32
}

///|
pub fn ResizeCoalescer::new(interval_us : Int64) -> Result[ResizeCoalescer, String] {
  if interval_us <= 0L {
    return Err("coalesce interval must be positive")
  }
  Ok({
    interval_us,
    active: false,
    timer_running: false,
    minimized: false,
    pending: None,
    latest_valid: None,
    last_emitted: None,
    last_emit_us: 0L,
    emissions: 0,
  })
}

///|
pub fn ResizeCoalescer::begin(self : ResizeCoalescer, now_us : Int64, width_px : Int32, height_px : Int32) -> Unit {
  self.active = true
  self.minimized = width_px <= 0 || height_px <= 0
  self.timer_running = !self.minimized
  self.last_emit_us = now_us - self.interval_us
  if width_px > 0 && height_px > 0 {
    self.latest_valid = Some((width_px, height_px))
    self.pending = Some((width_px, height_px))
  } else {
    self.pending = None
  }
}

///|
pub fn ResizeCoalescer::on_size(
  self : ResizeCoalescer,
  width_px : Int32,
  height_px : Int32,
) -> Bool {
  if !self.active {
    return false
  }
  if width_px <= 0 || height_px <= 0 {
    self.minimized = true
    self.pending = None
    return false
  }
  self.minimized = false
  self.timer_running = true
  let sz = (width_px, height_px)
  self.latest_valid = Some(sz)
  if self.last_emitted == Some(sz) {
    return false
  }
  match self.pending {
    Some(p) => if p == sz {
      false
    } else {
      self.pending = Some(sz)
      true
    }
    None => {
      self.pending = Some(sz)
      true
    }
  }
}

///|
pub fn ResizeCoalescer::on_minimize(self : ResizeCoalescer) -> Unit {
  self.minimized = true
  self.pending = None
  self.timer_running = false
}

///|
pub fn ResizeCoalescer::on_restore(
  self : ResizeCoalescer,
  width_px : Int32,
  height_px : Int32,
) -> Bool {
  self.minimized = false
  self.timer_running = self.active
  if width_px <= 0 || height_px <= 0 {
    return false
  }
  let sz = (width_px, height_px)
  self.latest_valid = Some(sz)
  if self.last_emitted == Some(sz) {
    return false
  }
  self.pending = Some(sz)
  true
}

///|
pub fn ResizeCoalescer::on_dpi_change(
  self : ResizeCoalescer,
  width_px : Int32,
  height_px : Int32,
) -> Bool {
  if !self.active || width_px <= 0 || height_px <= 0 {
    return false
  }
  let sz = (width_px, height_px)
  self.latest_valid = Some(sz)
  self.pending = Some(sz)
  self.timer_running = true
  true
}

///|
/// ~16ms coalesced emission. Returns the latest merged size when due and
/// changed; unchanged sizes and idle ticks return None.
pub fn ResizeCoalescer::tick(self : ResizeCoalescer, now_us : Int64) -> (Int32, Int32)? {
  if !self.active || self.minimized || !self.timer_running {
    return None
  }
  match self.pending {
    None => None
    Some(sz) =>
      if now_us - self.last_emit_us < self.interval_us {
        None
      } else {
        self.pending = None
        self.last_emitted = Some(sz)
        self.last_emit_us = now_us
        self.emissions = self.emissions + 1
        Some(sz)
      }
  }
}

///|
/// Final size commit at WM_EXITSIZEMOVE: stops timer, returns final valid
/// size (latest pending or last known), and counts one final emission if it
/// differs from the last emitted size.
pub fn ResizeCoalescer::end(self : ResizeCoalescer, now_us : Int64) -> (Int32, Int32)? {
  self.active = false
  self.timer_running = false
  let final_size = match self.pending {
    Some(p) => Some(p)
    None => self.latest_valid
  }
  self.pending = None
  match final_size {
    Some(sz) =>
      if self.last_emitted != Some(sz) {
        self.last_emitted = Some(sz)
        self.emissions = self.emissions + 1
        self.last_emit_us = now_us
      }
    None => ()
  }
  final_size
}

///|
pub fn ResizeCoalescer::close(self : ResizeCoalescer) -> Unit {
  self.active = false
  self.timer_running = false
  self.pending = None
}

///|
pub fn ResizeCoalescer::is_active(self : ResizeCoalescer) -> Bool {
  self.active
}

///|
pub fn ResizeCoalescer::timer_running(self : ResizeCoalescer) -> Bool {
  self.timer_running
}

///|
pub fn ResizeCoalescer::is_minimized(self : ResizeCoalescer) -> Bool {
  self.minimized
}

///|
pub fn ResizeCoalescer::emissions(self : ResizeCoalescer) -> Int32 {
  self.emissions
}

///|
pub fn ResizeCoalescer::has_pending(self : ResizeCoalescer) -> Bool {
  match self.pending {
    Some(_) => true
    None => false
  }
}
