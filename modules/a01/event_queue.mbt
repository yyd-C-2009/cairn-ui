///|
/// Event kinds carried by the raw backend queue. The numeric codes must match
/// the C side (`win32_stub.c`).
pub(all) enum RawEventKind {
  Move
  Down
  Up
  Wheel
  KeyDown
  KeyUp
  Focus
  Blur
}

///|
pub fn RawEventKind::to_code(self : RawEventKind) -> Int32 {
  match self {
    Move => 0
    Down => 1
    Up => 2
    Wheel => 3
    KeyDown => 4
    KeyUp => 5
    Focus => 6
    Blur => 7
  }
}

///|
pub fn RawEventKind::from_code(code : Int32) -> RawEventKind? {
  match code {
    0 => Some(Move)
    1 => Some(Down)
    2 => Some(Up)
    3 => Some(Wheel)
    4 => Some(KeyDown)
    5 => Some(KeyUp)
    6 => Some(Focus)
    7 => Some(Blur)
    _ => None
  }
}

///|
/// A backend event in physical client pixels and raw wheel units. Conversion
/// into contract DIPs happens in `input_event_from_raw`.
pub(all) struct RawEvent {
  kind : RawEventKind
  code : Int32
  x_px : Int32
  y_px : Int32
  delta_raw : Int32
  dpi : Int32
  time_us : Int64
}

///|
/// One wheel notch in Windows wheel units. CONTRACTS.md specifies 120 units
/// per notch and wheel-up as positive.
pub const WHEEL_UNITS_PER_NOTCH : Int32 = 120

///|
/// Converts a raw Windows wheel delta into notches. `WM_MOUSEWHEEL` already
/// reports positive values for wheel-up, matching the contract sign.
pub fn wheel_delta_notches(raw_delta : Int32) -> Double {
  raw_delta.to_double() / WHEEL_UNITS_PER_NOTCH.to_double()
}

///|
pub fn event_kind_of_raw(kind : RawEventKind) -> @c.EventKind {
  match kind {
    Move => @c.EventKind::Move
    Down => @c.EventKind::Down
    Up => @c.EventKind::Up
    Wheel => @c.EventKind::Wheel
    KeyDown => @c.EventKind::KeyDown
    KeyUp => @c.EventKind::KeyUp
    Focus => @c.EventKind::Focus
    Blur => @c.EventKind::Blur
  }
}

///|
/// Converts a raw backend event to the immutable contract event. Coordinates
/// become DIPs; only Wheel events carry a non-zero delta in notches. `target`
/// stays 0 (no target) because hit testing belongs to later modules.
pub fn input_event_from_raw(
  raw : RawEvent,
  fallback_dpi : Int32,
) -> @c.InputEvent {
  let dpi = if raw.dpi > 0 { raw.dpi } else { fallback_dpi }
  let scale = scale_for_dpi(dpi)
  let delta = match raw.kind {
    Wheel => wheel_delta_notches(raw.delta_raw)
    _ => 0.0
  }
  {
    target: { value: 0, },
    kind: event_kind_of_raw(raw.kind),
    x: raw.x_px.to_double() / scale,
    y: raw.y_px.to_double() / scale,
    delta,
    code: raw.code,
    time_us: raw.time_us,
  }
}

///|
/// FIFO event queue with a fixed logical capacity. When full, the newest event
/// is dropped and the drop counter increments; queued events are never lost.
pub struct EventQueue {
  mut buf : Array[@c.InputEvent]
  mut head : Int32
  mut len : Int32
  capacity : Int32
  mut dropped : Int32
}

///|
pub fn EventQueue::new(capacity : Int32) -> EventQueue {
  let cap = if capacity <= 0 { 1 } else { capacity }
  { buf: [], head: 0, len: 0, capacity: cap, dropped: 0, }
}

///|
pub fn EventQueue::capacity(self : EventQueue) -> Int32 {
  self.capacity
}

///|
pub fn EventQueue::len(self : EventQueue) -> Int32 {
  self.len
}

///|
pub fn EventQueue::is_empty(self : EventQueue) -> Bool {
  self.len == 0
}

///|
pub fn EventQueue::dropped(self : EventQueue) -> Int32 {
  self.dropped
}

///|
pub fn EventQueue::push(self : EventQueue, event : @c.InputEvent) -> Bool {
  if self.len >= self.capacity {
    self.dropped += 1
    return false
  }
  self.buf.push(event)
  self.len += 1
  true
}

///|
pub fn EventQueue::pop(self : EventQueue) -> @c.InputEvent? {
  if self.len <= 0 {
    return None
  }
  let event = self.buf[self.head]
  self.head += 1
  self.len -= 1
  if self.len == 0 {
    self.buf = []
    self.head = 0
  }
  Some(event)
}

///|
pub fn EventQueue::clear(self : EventQueue) -> Unit {
  self.buf = []
  self.head = 0
  self.len = 0
}
