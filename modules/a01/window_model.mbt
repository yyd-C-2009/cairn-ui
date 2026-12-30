///|
/// Pure per-window state: client size in physical pixels, DPI, close/destroy
/// flags. This is the deterministic headless core used by both the Win32
/// wrapper and tests.
pub struct WindowState {
  mut dpi : Int32
  mut width_px : Int32
  mut height_px : Int32
  mut close_requested : Bool
  mut destroyed : Bool
}

///|
pub fn WindowState::new(
  dpi : Int32,
  width_px : Int32,
  height_px : Int32,
) -> WindowState {
  {
    dpi: normalize_dpi(dpi),
    width_px: if width_px < 0 {
      0
    } else {
      width_px
    },
    height_px: if height_px < 0 {
      0
    } else {
      height_px
    },
    close_requested: false,
    destroyed: false,
  }
}

///|
pub fn WindowState::dpi(self : WindowState) -> Int32 {
  self.dpi
}

///|
pub fn WindowState::scale(self : WindowState) -> Double {
  scale_for_dpi(self.dpi)
}

///|
pub fn WindowState::width_px(self : WindowState) -> Int32 {
  self.width_px
}

///|
pub fn WindowState::height_px(self : WindowState) -> Int32 {
  self.height_px
}

///|
pub fn WindowState::width_dip(self : WindowState) -> Double {
  px_to_dip(self.width_px, self.dpi)
}

///|
pub fn WindowState::height_dip(self : WindowState) -> Double {
  px_to_dip(self.height_px, self.dpi)
}

///|
pub fn WindowState::set_dpi(self : WindowState, dpi : Int32) -> Unit {
  self.dpi = normalize_dpi(dpi)
}

///|
pub fn WindowState::apply_resize(
  self : WindowState,
  width_px : Int32,
  height_px : Int32,
) -> Unit {
  self.width_px = if width_px < 0 { 0 } else { width_px }
  self.height_px = if height_px < 0 { 0 } else { height_px }
}

///|
pub fn WindowState::apply_dpi_change(
  self : WindowState,
  dpi : Int32,
  width_px : Int32,
  height_px : Int32,
) -> Unit {
  self.set_dpi(dpi)
  self.apply_resize(width_px, height_px)
}

///|
/// Records a close request (WM_CLOSE). The window is not destroyed until the
/// owner calls `close`; this lets an event loop observe `should_close`.
pub fn WindowState::request_close(self : WindowState) -> Unit {
  self.close_requested = true
}

///|
pub fn WindowState::mark_destroyed(self : WindowState) -> Unit {
  self.destroyed = true
  self.close_requested = true
}

///|
pub fn WindowState::should_close(self : WindowState) -> Bool {
  self.close_requested || self.destroyed
}

///|
pub fn WindowState::is_destroyed(self : WindowState) -> Bool {
  self.destroyed
}

///|
/// Pure window model combining state, event queue and accumulated damage.
/// It implements `@c.Window` so tests exercise the same poll/invalidate logic
/// used by `Win32Window` without creating an OS window.
pub struct WindowModel {
  state : WindowState
  queue : EventQueue
  mut damage : Array[@c.Rect]
}

///|
pub fn WindowModel::new(
  dpi : Int32,
  width_px : Int32,
  height_px : Int32,
) -> WindowModel {
  WindowModel::new_with_capacity(dpi, width_px, height_px, 1024)
}

///|
pub fn WindowModel::new_with_capacity(
  dpi : Int32,
  width_px : Int32,
  height_px : Int32,
  capacity : Int32,
) -> WindowModel {
  {
    state: WindowState::new(dpi, width_px, height_px),
    queue: EventQueue::new(capacity),
    damage: [],
  }
}

///|
pub fn WindowModel::dpi(self : WindowModel) -> Int32 {
  self.state.dpi()
}

///|
pub fn WindowModel::scale(self : WindowModel) -> Double {
  self.state.scale()
}

///|
pub fn WindowModel::width_px(self : WindowModel) -> Int32 {
  self.state.width_px()
}

///|
pub fn WindowModel::height_px(self : WindowModel) -> Int32 {
  self.state.height_px()
}

///|
pub fn WindowModel::width_dip(self : WindowModel) -> Double {
  self.state.width_dip()
}

///|
pub fn WindowModel::height_dip(self : WindowModel) -> Double {
  self.state.height_dip()
}

///|
pub fn WindowModel::set_dpi(self : WindowModel, dpi : Int32) -> Unit {
  self.state.set_dpi(dpi)
}

///|
pub fn WindowModel::apply_resize(
  self : WindowModel,
  width_px : Int32,
  height_px : Int32,
) -> Unit {
  self.state.apply_resize(width_px, height_px)
}

///|
pub fn WindowModel::apply_dpi_change(
  self : WindowModel,
  dpi : Int32,
  width_px : Int32,
  height_px : Int32,
) -> Unit {
  self.state.apply_dpi_change(dpi, width_px, height_px)
}

///|
pub fn WindowModel::request_close(self : WindowModel) -> Unit {
  self.state.request_close()
}

///|
pub fn WindowModel::mark_destroyed(self : WindowModel) -> Unit {
  self.state.mark_destroyed()
}

///|
pub fn WindowModel::should_close(self : WindowModel) -> Bool {
  self.state.should_close()
}

///|
pub fn WindowModel::is_destroyed(self : WindowModel) -> Bool {
  self.state.is_destroyed()
}

///|
pub fn WindowModel::enqueue_raw(self : WindowModel, raw : RawEvent) -> Bool {
  let event = input_event_from_raw(raw, self.state.dpi())
  self.queue.push(event)
}

///|
pub fn WindowModel::enqueue(self : WindowModel, event : @c.InputEvent) -> Bool {
  self.queue.push(event)
}

///|
pub fn WindowModel::pop_event(self : WindowModel) -> @c.InputEvent? {
  self.queue.pop()
}

///|
pub fn WindowModel::queue_len(self : WindowModel) -> Int32 {
  self.queue.len()
}

///|
pub fn WindowModel::queue_is_empty(self : WindowModel) -> Bool {
  self.queue.is_empty()
}

///|
pub fn WindowModel::dropped_events(self : WindowModel) -> Int32 {
  self.queue.dropped()
}

///|
pub fn WindowModel::clear_queue(self : WindowModel) -> Unit {
  self.queue.clear()
}

///|
pub fn WindowModel::invalidate_region(
  self : WindowModel,
  damage : @c.DamageRegion,
) -> Unit {
  for rect in damage.rects {
    if rect.w > 0.0 && rect.h > 0.0 {
      self.damage.push({ x: rect.x, y: rect.y, w: rect.w, h: rect.h, })
    }
  }
}

///|
pub fn WindowModel::pending_damage_count(self : WindowModel) -> Int32 {
  self.damage.length()
}

///|
pub fn WindowModel::take_damage(self : WindowModel) -> @c.DamageRegion {
  let rects = self.damage
  self.damage = []
  { rects, }
}

///|
pub fn WindowModel::clear_damage(self : WindowModel) -> Unit {
  self.damage = []
}

///|
pub impl @c.Window for WindowModel with fn poll(self) {
  self.pop_event()
}

///|
pub impl @c.Window for WindowModel with fn invalidate(self, damage) {
  self.invalidate_region(damage)
}
