// Adaptive text box: real DirectWrite measurement/wrapping, size constraints,
// vertical scrolling/clamping, visible-line culling and DrawOp emission.
//
// All geometry is in DIP. `TextEngine` metrics are DIP; `TextBoxStyle::dpi` is
// retained as part of the layout cache key (callers that pass a DPI-scaled
// viewport in DIP units still get an automatic relayout when the DPI changes)
// and never rescales DIP metrics a second time.

///|
pub const TEXTBOX_SCROLLBAR_WIDTH : Double = 6.0

///|
pub const TEXTBOX_SCROLLBAR_MARGIN : Double = 2.0

///|
pub const TEXTBOX_SCROLLBAR_MIN_THUMB : Double = 24.0

///|
pub(all) struct TextBoxStyle {
  font_size : Double
  pad : Double
  max_width : Double
  max_height : Double
  dpi : Int32
}

///|
pub fn TextBoxStyle::new(font_size : Double, pad : Double) -> TextBoxStyle {
  { font_size, pad, max_width: 0.0, max_height: 0.0, dpi: 96, }
}

///|
/// Caps the effective box width/height in DIP. A non-positive value means no
/// additional cap beyond the viewport.
pub fn TextBoxStyle::with_max_size(
  self : TextBoxStyle,
  max_width : Double,
  max_height : Double,
) -> TextBoxStyle {
  { ..self, max_width, max_height, }
}

///|
pub fn TextBoxStyle::with_dpi(self : TextBoxStyle, dpi : Int32) -> TextBoxStyle {
  { ..self, dpi, }
}

///|
pub fn TextBoxStyle::validate(self : TextBoxStyle) -> Result[Unit, String] {
  if !@c.r3_is_finite(self.font_size) || self.font_size <= 0.0 {
    return Err("font_size must be positive and finite")
  }
  if !@c.r3_is_finite(self.pad) || self.pad < 0.0 {
    return Err("pad must be finite and non-negative")
  }
  if !@c.r3_is_finite(self.max_width) || self.max_width < 0.0 {
    return Err("max_width must be finite and non-negative")
  }
  if !@c.r3_is_finite(self.max_height) || self.max_height < 0.0 {
    return Err("max_height must be finite and non-negative")
  }
  if self.dpi < 0 {
    return Err("dpi must be non-negative")
  }
  Ok(())
}

///|
/// One visual line produced by the real DirectWrite layout.
///
/// `start_utf16`/`end_utf16` are the UTF-16 range of visible text on this line
/// (the newline terminator is excluded); `newline_length` is the length of the
/// trailing newline terminator (0, 1 for LF, 2 for CRLF) that follows
/// `end_utf16`. `top`, `height`, `ascent` and `baseline` are relative to the
/// content origin (top of the first line = 0). `baseline` is absolute content
/// space (`top + ascent`); `ascent` is DirectWrite's line baseline offset.
pub(all) struct TextBoxLine {
  index : Int32
  start_utf16 : Int32
  end_utf16 : Int32
  newline_length : Int32
  trailing_whitespace_length : Int32
  top : Double
  height : Double
  ascent : Double
  baseline : Double
  is_trimmed : Bool
}

///|
pub(all) struct TextBoxScrollbar {
  visible : Bool
  track : @c.Rect
  thumb : @c.Rect
}

///|
/// Snapshot of one adaptive text box layout. Arrays are shared with the box's
/// internal cache; fields are immutable values.
pub(all) struct TextBoxLayout {
  generation : Int64
  text : String
  text_utf16_len : Int32
  style : TextBoxStyle
  viewport : @c.Rect
  box_rect : @c.Rect
  content_rect : @c.Rect
  content_width : Double
  content_height : Double
  line_count : Int32
  lines : Array[TextBoxLine]
  max_scroll : Double
  scroll_offset : Double
  visible_start : Int32
  visible_end : Int32
  has_overflow : Bool
}

///|
pub fn TextBoxLayout::visible_range(self : TextBoxLayout) -> (Int32, Int32) {
  (self.visible_start, self.visible_end)
}

///|
pub fn TextBoxLayout::line_at(
  self : TextBoxLayout,
  index : Int32,
) -> TextBoxLine? {
  if index < 0 || index >= self.lines.length() {
    None
  } else {
    Some(self.lines[index])
  }
}

///|
/// Index of the visual line containing content-space `y`, or None outside
/// `[0, content_height)`.
pub fn TextBoxLayout::line_at_content_y(
  self : TextBoxLayout,
  y : Double,
) -> Int32? {
  if self.lines.length() == 0 ||
    !@c.r3_is_finite(y) ||
    y < 0.0 ||
    y >= self.content_height {
    return None
  }
  let mut lo = 0
  let mut hi = self.lines.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let line = self.lines[mid]
    if y < line.top {
      hi = mid
    } else if y >= line.top + line.height {
      lo = mid + 1
    } else {
      return Some(mid)
    }
  }
  None
}

///|
/// Index of the visual line containing UTF-16 offset `offset`. Offsets at the
/// end of a line/newline map to the following line; `offset == total` maps to
/// the last line (caret at end of text).
pub fn TextBoxLayout::line_at_utf16(
  self : TextBoxLayout,
  offset : Int32,
) -> Int32? {
  if self.lines.length() == 0 || offset < 0 || offset > self.text_utf16_len {
    return None
  }
  for i in 0..<self.lines.length() {
    let line = self.lines[i]
    if offset <= line.end_utf16 {
      return Some(i)
    }
  }
  if offset == self.text_utf16_len {
    return Some(self.lines.length() - 1)
  }
  None
}

///|
/// Content-space rect of line `index` (x = 0, y = `line.top`).
pub fn TextBoxLayout::line_content_rect(
  self : TextBoxLayout,
  index : Int32,
) -> @c.Rect? {
  match self.line_at(index) {
    None => None
    Some(line) =>
      Some({ x: 0.0, y: line.top, w: self.content_width, h: line.height, })
  }
}

///|
/// Viewport-space rect of line `index` at `scroll_offset` (DIP).
pub fn TextBoxLayout::line_view_rect(
  self : TextBoxLayout,
  index : Int32,
  scroll_offset : Double,
) -> @c.Rect? {
  match self.line_at(index) {
    None => None
    Some(line) =>
      Some({
        x: self.content_rect.x,
        y: self.content_rect.y + line.top - scroll_offset,
        w: self.content_width,
        h: line.height,
      })
  }
}

///|
/// Result of hit testing a viewport-local point against the current layout.
/// `rect` is the DirectWrite character/caret rect in viewport DIP coordinates.
pub(all) struct TextBoxHit {
  line_index : Int32
  text_position : Int32
  length : Int32
  is_trailing : Bool
  is_inside : Bool
  rect : @c.Rect
}

///|
/// Stateful adaptive text box owning a DirectWrite text engine handle,
/// a cached layout snapshot (keyed by text/style/viewport) and a clamped
/// vertical scroll state.
pub struct AdaptiveTextBox {
  priv engine : @directwrite.TextEngine
  priv mut wheel_step : Double
  priv scroll_state : @scrolling.ScrollState
  priv mut snapshot : TextBoxLayout?
  priv mut generation : Int64
}

///|
pub fn AdaptiveTextBox::new(
  engine : @directwrite.TextEngine,
  wheel_step : Double,
) -> Result[AdaptiveTextBox, String] {
  let step = match @c.r3_positive_finite(wheel_step, "wheel_step") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  if engine.is_closed() {
    return Err("AdaptiveTextBox: TextEngine is closed")
  }
  let scroll_state = match @scrolling.ScrollState::new(1.0, 1.0) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  Ok({ engine, wheel_step: step, scroll_state, snapshot: None, generation: 0L, })
}

///|
pub fn AdaptiveTextBox::set_wheel_step(
  self : AdaptiveTextBox,
  wheel_step : Double,
) -> Result[Unit, String] {
  let step = match @c.r3_positive_finite(wheel_step, "wheel_step") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  self.wheel_step = step
  Ok(())
}

///|
pub fn AdaptiveTextBox::wheel_step(self : AdaptiveTextBox) -> Double {
  self.wheel_step
}

///|
pub fn AdaptiveTextBox::layout_generation(self : AdaptiveTextBox) -> Int64 {
  self.generation
}

///|
pub fn AdaptiveTextBox::snapshot(self : AdaptiveTextBox) -> TextBoxLayout? {
  self.snapshot
}

///|
pub fn AdaptiveTextBox::scroll_offset(self : AdaptiveTextBox) -> Double {
  self.scroll_state.offset()
}

///|
pub fn AdaptiveTextBox::max_scroll(self : AdaptiveTextBox) -> Double {
  match self.snapshot {
    None => 0.0
    Some(snap) => snap.max_scroll
  }
}

///|
pub fn AdaptiveTextBox::has_overflow(self : AdaptiveTextBox) -> Bool {
  match self.snapshot {
    None => false
    Some(snap) => snap.has_overflow
  }
}

///|
/// Convenience layout using `TextBoxStyle::new(font_size, pad)` (no extra
/// max-size cap, DPI 96).
pub fn AdaptiveTextBox::layout(
  self : AdaptiveTextBox,
  text : String,
  font_size : Double,
  viewport : @c.Rect,
  pad : Double,
) -> Result[TextBoxLayout, String] {
  self.layout_with_style(text, TextBoxStyle::new(font_size, pad), viewport)
}

///|
/// Computes or reuses the cached layout. Re-layout happens when text, font
/// size, padding, max width/height, DPI, viewport origin/size change. On a new
/// layout the previous scroll offset is preserved but clamped to the new
/// `max_scroll`.
pub fn AdaptiveTextBox::layout_with_style(
  self : AdaptiveTextBox,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
) -> Result[TextBoxLayout, String] {
  match style.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match validate_viewport(viewport) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.snapshot {
    Some(existing) =>
      if layout_matches(existing, text, style, viewport) {
        return Ok(existing)
      }
    None => ()
  }
  let next_generation = self.generation + 1L
  let built = match
    build_layout(self.engine, text, style, viewport, next_generation) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let view_height = built.content_rect.h
  let viewport_extent = if view_height > 0.0 && @c.r3_is_finite(view_height) {
    view_height
  } else {
    0.001
  }
  let content_extent = viewport_extent + built.max_scroll
  match self.scroll_state.set_bounds(viewport_extent, content_extent) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let scroll = self.scroll_state.offset()
  let snapshot = apply_scroll_view(built, scroll)
  self.generation = next_generation
  self.snapshot = Some(snapshot)
  Ok(snapshot)
}

///|
/// Sets the vertical scroll offset (DIP), clamped to `[0, max_scroll]`.
pub fn AdaptiveTextBox::set_scroll(
  self : AdaptiveTextBox,
  offset : Double,
) -> Result[Unit, String] {
  if !@c.r3_is_finite(offset) {
    return Err("scroll offset must be finite")
  }
  match self.scroll_state.set_offset(offset) {
    Err(e) => Err(e)
    Ok(_) => {
      self.update_view()
      Ok(())
    }
  }
}

///|
/// Scrolls by `delta_dip` (positive moves content up / scrolls down).
pub fn AdaptiveTextBox::scroll_by(
  self : AdaptiveTextBox,
  delta_dip : Double,
) -> Result[Unit, String] {
  if !@c.r3_is_finite(delta_dip) {
    return Err("scroll delta must be finite")
  }
  self.set_scroll(self.scroll_state.offset() + delta_dip)
}

///|
/// Applies one wheel delta in notches using `@scrolling.ScrollState`
/// semantics (positive wheel-up decreases offset; direct mode, no animation).
pub fn AdaptiveTextBox::wheel(
  self : AdaptiveTextBox,
  delta_notches : Double,
  time_us : Int64,
) -> Result[@scrolling.ScrollOutput, String] {
  let config = match @scrolling.ScrollConfig::direct(self.wheel_step) {
    Err(e) => return Err(e)
    Ok(c) => c
  }
  match self.scroll_state.apply_wheel(delta_notches, time_us, config) {
    Err(e) => Err(e)
    Ok(out) => {
      self.update_view()
      Ok(out)
    }
  }
}

///|
/// Adjusts scroll so line `index` is fully visible inside the content view.
/// When the line is taller than the viewport its top edge is aligned.
pub fn AdaptiveTextBox::ensure_visible_line(
  self : AdaptiveTextBox,
  index : Int32,
) -> Result[Unit, String] {
  let snap = match self.snapshot {
    None => return Err("ensure_visible_line: no layout available")
    Some(s) => s
  }
  if index < 0 || index >= snap.lines.length() {
    return Err("ensure_visible_line: line index out of range")
  }
  let line = snap.lines[index]
  let view_height = snap.content_rect.h
  if view_height <= 0.0 {
    return self.set_scroll(line.top)
  }
  let current = self.scroll_state.offset()
  let top = line.top
  let bottom = line.top + line.height
  let target = if line.height >= view_height {
    top
  } else if top < current {
    top
  } else if bottom > current + view_height {
    bottom - view_height
  } else {
    current
  }
  self.set_scroll(target)
}

///|
/// Convenience alias for `ensure_visible_line`.
pub fn AdaptiveTextBox::ensure_visible(
  self : AdaptiveTextBox,
  index : Int32,
) -> Result[Unit, String] {
  self.ensure_visible_line(index)
}

///|
/// Adjusts scroll so the UTF-16 range `[start_utf16, end_utf16)` is fully
/// visible. If the range spans more than one viewport height, its first line's
/// top is aligned. Offsets are clamped to the text bounds.
pub fn AdaptiveTextBox::ensure_visible_utf16(
  self : AdaptiveTextBox,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> Result[Unit, String] {
  let snap = match self.snapshot {
    None => return Err("ensure_visible_utf16: no layout available")
    Some(s) => s
  }
  if snap.lines.length() == 0 {
    return Ok(())
  }
  let total = snap.text_utf16_len
  let start = start_utf16.max(0).min(total)
  let mut end = end_utf16.max(0).min(total)
  if end < start {
    end = start
  }
  let first_index = match snap.line_at_utf16(start) {
    Some(i) => i
    None => 0
  }
  let last_index = if end > start {
    match snap.line_at_utf16(end - 1) {
      Some(i) => i.max(first_index)
      None => first_index
    }
  } else {
    first_index
  }
  let first_line = snap.lines[first_index]
  let last_line = snap.lines[last_index]
  let top = first_line.top
  let bottom = last_line.top + last_line.height
  let view_height = snap.content_rect.h
  if view_height <= 0.0 {
    return self.set_scroll(top)
  }
  let current = self.scroll_state.offset()
  let range_height = bottom - top
  let target = if range_height >= view_height {
    top
  } else if top < current {
    top
  } else if bottom > current + view_height {
    bottom - view_height
  } else {
    current
  }
  self.set_scroll(target)
}

///|
/// Scrollbar geometry for the current layout and scroll offset. Overlaid on
/// the right edge of the effective box, inside the vertical content area.
pub fn AdaptiveTextBox::scrollbar_geometry(
  self : AdaptiveTextBox,
) -> TextBoxScrollbar {
  match self.snapshot {
    None =>
      {
        visible: false,
        track: { x: 0.0, y: 0.0, w: 0.0, h: 0.0, },
        thumb: { x: 0.0, y: 0.0, w: 0.0, h: 0.0, },
      }
    Some(snap) => compute_scrollbar(snap, self.scroll_state.offset())
  }
}

///|
/// Draws the text box: re-layouts when the text/style/viewport key changes,
/// clips to the effective box rect, emits `DrawOp::Text` for every visible
/// non-empty line (UTF-16 sliced without splitting surrogate pairs), draws a
/// vertical scrollbar overlay when content overflows, and balances clip ops.
pub fn AdaptiveTextBox::draw(
  self : AdaptiveTextBox,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
  color : UInt32,
  ops : Array[@c.DrawOp],
) -> Result[Unit, String] {
  let snap = match self.layout_with_style(text, style, viewport) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let clip = snap.box_rect
  if clip.w <= 0.0 || clip.h <= 0.0 {
    return Ok(())
  }
  let scroll = snap.scroll_offset
  ops.push(@c.DrawOp::PushClip(clip))
  let origin_x = snap.content_rect.x
  let origin_y = snap.content_rect.y - scroll
  let start = snap.visible_start.max(0).min(snap.lines.length())
  let end = snap.visible_end.max(start).min(snap.lines.length())
  for i in start..<end {
    let line = snap.lines[i]
    let s = @c.r3_round_utf16_boundary(snap.text, line.start_utf16, false)
    let e = @c.r3_round_utf16_boundary(snap.text, line.end_utf16, false)
    if e > s {
      match @c.r3_slice_utf16(snap.text, s, e) {
        None => ()
        Some(line_text) =>
          if line_text.length() > 0 {
            let line_rect : @c.Rect = {
              x: origin_x,
              y: origin_y + line.top,
              w: snap.content_width,
              h: line.height,
            }
            ops.push(
              @c.DrawOp::Text(line_text, line_rect, style.font_size, color),
            )
          }
      }
    }
  }
  let bar = compute_scrollbar(snap, scroll)
  if bar.visible && bar.track.w > 0.0 && bar.track.h > 0.0 {
    let rgb = color & 0x00FFFFFFU
    ops.push(@c.DrawOp::Fill(bar.track, rgb | 0x22000000U))
    if bar.thumb.w > 0.0 && bar.thumb.h > 0.0 {
      ops.push(@c.DrawOp::Fill(bar.thumb, rgb | 0x99000000U))
    }
  }
  ops.push(@c.DrawOp::PopClip)
  Ok(())
}

///|
/// Hit tests a point given in viewport-local DIP coordinates (relative to the
/// viewport top-left). Uses DirectWrite's real `HitTestPoint` on the same
/// wrapping width so the result matches the rendered lines.
pub fn AdaptiveTextBox::hit_test(
  self : AdaptiveTextBox,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
  local_x : Double,
  local_y : Double,
) -> Result[TextBoxHit, String] {
  let snap = match self.layout_with_style(text, style, viewport) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  if !@c.r3_is_finite(local_x) || !@c.r3_is_finite(local_y) {
    return Err("hit_test point must be finite")
  }
  if snap.lines.length() == 0 {
    return Err("hit_test: text box has no laid out lines")
  }
  let abs_x = viewport.x + local_x
  let abs_y = viewport.y + local_y
  let content_x = abs_x - snap.content_rect.x
  let content_y = abs_y - snap.content_rect.y + snap.scroll_offset
  let hit = match
    self.engine.hit_test_point(
      snap.text,
      style.font_size,
      snap.content_width,
      content_x,
      content_y,
    ) {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  let line_index = match snap.line_at_utf16(hit.text_position) {
    Some(i) => i
    None =>
      match snap.line_at_content_y(content_y) {
        Some(i) => i
        None => 0
      }
  }
  let rect : @c.Rect = {
    x: snap.content_rect.x + hit.rect.x,
    y: snap.content_rect.y + hit.rect.y - snap.scroll_offset,
    w: hit.rect.w,
    h: hit.rect.h,
  }
  Ok({
    line_index,
    text_position: hit.text_position,
    length: hit.length,
    is_trailing: hit.is_trailing_hit,
    is_inside: hit.is_inside,
    rect,
  })
}

///|
fn validate_viewport(viewport : @c.Rect) -> Result[Unit, String] {
  if !@c.r3_is_finite(viewport.x) ||
    !@c.r3_is_finite(viewport.y) ||
    !@c.r3_is_finite(viewport.w) ||
    !@c.r3_is_finite(viewport.h) {
    return Err("viewport rect must be finite")
  }
  if viewport.w < 0.0 || viewport.h < 0.0 {
    return Err("viewport width/height must be non-negative")
  }
  Ok(())
}

///|
fn style_eq(a : TextBoxStyle, b : TextBoxStyle) -> Bool {
  a.font_size == b.font_size &&
  a.pad == b.pad &&
  a.max_width == b.max_width &&
  a.max_height == b.max_height &&
  a.dpi == b.dpi
}

///|
fn rect_eq(a : @c.Rect, b : @c.Rect) -> Bool {
  a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h
}

///|
fn layout_matches(
  snap : TextBoxLayout,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
) -> Bool {
  snap.text == text &&
  style_eq(snap.style, style) &&
  rect_eq(snap.viewport, viewport)
}

///|
fn apply_scroll_view(snap : TextBoxLayout, scroll : Double) -> TextBoxLayout {
  let clamped = scroll.max(0.0).min(snap.max_scroll)
  let (vs, ve) = compute_visible_range(snap.lines, clamped, snap.content_rect.h)
  { ..snap, scroll_offset: clamped, visible_start: vs, visible_end: ve, }
}

///|
fn compute_visible_range(
  lines : Array[TextBoxLine],
  scroll : Double,
  view_height : Double,
) -> (Int32, Int32) {
  if lines.length() == 0 || view_height <= 0.0 {
    return (0, 0)
  }
  let top_limit = scroll
  let bottom_limit = scroll + view_height
  let mut lo = 0
  let mut hi = lines.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let line = lines[mid]
    if line.top + line.height <= top_limit {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let start = lo
  lo = start
  hi = lines.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    let line = lines[mid]
    if line.top < bottom_limit {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let end = lo.max(start)
  (start, end)
}

///|
fn compute_scrollbar(snap : TextBoxLayout, scroll : Double) -> TextBoxScrollbar {
  let track_h = snap.content_rect.h
  let box_w = snap.box_rect.w
  let track_w = TEXTBOX_SCROLLBAR_WIDTH.min(box_w).max(0.0)
  let track_x = (snap.box_rect.x +
  box_w -
  TEXTBOX_SCROLLBAR_MARGIN -
  TEXTBOX_SCROLLBAR_WIDTH).max(snap.box_rect.x)
  let track : @c.Rect = {
    x: track_x,
    y: snap.content_rect.y,
    w: track_w,
    h: track_h.max(0.0),
  }
  let visible = snap.max_scroll > 0.0 &&
    track_h > 0.0 &&
    track_w > 0.0 &&
    snap.content_height > 0.0
  if !visible {
    return {
      visible: false,
      track,
      thumb: { x: track.x, y: track.y, w: track.w, h: 0.0, },
    }
  }
  let ratio = track_h / snap.content_height
  let mut thumb_h = track_h * ratio
  let min_thumb = TEXTBOX_SCROLLBAR_MIN_THUMB.min(track_h)
  if thumb_h < min_thumb {
    thumb_h = min_thumb
  }
  if thumb_h > track_h {
    thumb_h = track_h
  }
  let scroll = scroll.max(0.0).min(snap.max_scroll)
  let frac = if snap.max_scroll > 0.0 { scroll / snap.max_scroll } else { 0.0 }
  let thumb_y = track.y + frac * (track_h - thumb_h)
  let thumb : @c.Rect = { x: track.x, y: thumb_y, w: track.w, h: thumb_h, }
  { visible: true, track, thumb, }
}

///|
fn read_lines(
  engine : @directwrite.TextEngine,
  handle : @directwrite.LayoutHandle,
  total_utf16 : Int32,
  expected_line_count : Int32,
  font_size : Double,
) -> Result[Array[TextBoxLine], String] {
  let lines : Array[TextBoxLine] = []
  let mut first = 0
  let mut cursor = 0
  let mut top = 0.0
  let mut line_index = 0
  while first < expected_line_count {
    let page = match engine.layout_line_metrics_range(handle, first, 256) {
      Err(e) => return Err(e)
      Ok(p) => p
    }
    if page.length() == 0 {
      break
    }
    for metric in page {
      let start = cursor.max(0).min(total_utf16)
      let raw_len = metric.length.max(0)
      let newline_len = metric.newline_length.max(0).min(raw_len)
      let raw_end = (start + raw_len).min(total_utf16)
      let end = (raw_end - newline_len).max(start).min(raw_end)
      let height = if metric.height > 0.0 {
        metric.height
      } else {
        font_size * 1.25
      }
      let ascent = if metric.baseline > 0.0 {
        metric.baseline
      } else {
        height * 0.8
      }
      lines.push({
        index: line_index,
        start_utf16: start,
        end_utf16: end,
        newline_length: newline_len,
        trailing_whitespace_length: metric.trailing_whitespace_length,
        top,
        height,
        ascent,
        baseline: top + ascent,
        is_trimmed: metric.is_trimmed,
      })
      top = top + height
      cursor = start + raw_len
      line_index = line_index + 1
    }
    first = first + page.length()
    if page.length() < 256 {
      break
    }
  }
  Ok(lines)
}

///|
fn empty_layout(
  text : String,
  text_utf16_len : Int32,
  style : TextBoxStyle,
  viewport : @c.Rect,
  box_rect : @c.Rect,
  content_rect : @c.Rect,
  generation : Int64,
) -> TextBoxLayout {
  {
    generation,
    text,
    text_utf16_len,
    style,
    viewport,
    box_rect,
    content_rect,
    content_width: content_rect.w,
    content_height: 0.0,
    line_count: 0,
    lines: [],
    max_scroll: 0.0,
    scroll_offset: 0.0,
    visible_start: 0,
    visible_end: 0,
    has_overflow: false,
  }
}

///|
fn build_layout(
  engine : @directwrite.TextEngine,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
  generation : Int64,
) -> Result[TextBoxLayout, String] {
  let pad = style.pad
  let mut box_w = viewport.w
  if style.max_width > 0.0 {
    box_w = box_w.min(style.max_width)
  }
  let mut box_h = viewport.h
  if style.max_height > 0.0 {
    box_h = box_h.min(style.max_height)
  }
  let box_rect : @c.Rect = {
    x: viewport.x,
    y: viewport.y,
    w: box_w.max(0.0),
    h: box_h.max(0.0),
  }
  let content_width = (box_rect.w - 2.0 * pad).max(0.0)
  let content_height_avail = (box_rect.h - 2.0 * pad).max(0.0)
  let content_rect : @c.Rect = {
    x: box_rect.x + pad,
    y: box_rect.y + pad,
    w: content_width,
    h: content_height_avail,
  }
  let text_utf16_len = @c.r3_utf16_len(text)
  if text_utf16_len == 0 || content_width <= 0.0 {
    return Ok(
      empty_layout(
        text, text_utf16_len, style, viewport, box_rect, content_rect, generation,
      ),
    )
  }
  let handle = match
    engine.create_layout(text, style.font_size, content_width) {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  let ext = match engine.layout_ext_metrics(handle) {
    Err(e) => {
      let _ = engine.release_layout(handle)
      return Err(e)
    }
    Ok(v) => v
  }
  let lines_result = read_lines(
    engine,
    handle,
    text_utf16_len,
    ext.line_count,
    style.font_size,
  )
  let release_result = engine.release_layout(handle)
  let lines = match lines_result {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  match release_result {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let mut sum_height = 0.0
  for line in lines {
    sum_height = sum_height + line.height
  }
  let content_height = if ext.height > 0.0 { ext.height } else { sum_height }
  let max_scroll = (content_height - content_height_avail).max(0.0)
  Ok({
    generation,
    text,
    text_utf16_len,
    style,
    viewport,
    box_rect,
    content_rect,
    content_width,
    content_height,
    line_count: lines.length(),
    lines,
    max_scroll,
    scroll_offset: 0.0,
    visible_start: 0,
    visible_end: 0,
    has_overflow: max_scroll > 0.0,
  })
}

///|
fn AdaptiveTextBox::update_view(self : AdaptiveTextBox) -> Unit {
  match self.snapshot {
    None => ()
    Some(snap) =>
      self.snapshot = Some(apply_scroll_view(snap, self.scroll_state.offset()))
  }
}
