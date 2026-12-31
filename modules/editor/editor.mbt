// C06 editor logic: UTF-16 selection, grapheme-aware editing, multi-line
// keyboard/pointer/IME composition handling, clipboard, undo/redo and cursor
// geometry via the injected measure. Uses mock/injected providers only.

///|
pub(all) struct KeyMods {
  ctrl : Bool
  shift : Bool
  alt : Bool
}

///|
pub fn KeyMods::none() -> KeyMods {
  { ctrl: false, shift: false, alt: false }
}

///|
pub fn KeyMods::ctrl() -> KeyMods {
  { ctrl: true, shift: false, alt: false }
}

///|
pub fn KeyMods::shift() -> KeyMods {
  { ctrl: false, shift: true, alt: false }
}

///|
pub(all) enum EditorEvent {
  Key(Int32, KeyMods)
  TextInput(String)
  Ime(@c.ImeEvent)
  PointerDown(Double, Double)
  PointerMove(Double, Double)
  PointerUp(Double, Double)
  Focus(Bool)
  Blur
}

///|
pub(all) struct EditorOutcome {
  changed : Bool
  error : String?
}

///|
priv struct NoNativeHit {
  dummy : Int32
}

///|
impl @c.LineHitTester for NoNativeHit with fn hit_line(_, _, _, _) {
  Err("native line hit tester not configured")
}

///|
priv struct NoTextLayout {
  dummy : Int32
}

///|
impl @c.TextLayoutEngine for NoTextLayout with fn layout_metrics(_, _, _, _) {
  Err("text layout engine not configured")
}

///|
impl @c.TextLayoutEngine for NoTextLayout with fn layout_line_metrics(_, _, _, _) {
  Err("text layout engine not configured")
}

///|
impl @c.TextLayoutEngine for NoTextLayout with fn layout_hit_point(_, _, _, _, _, _) {
  Err("text layout engine not configured")
}

///|
impl @c.TextLayoutEngine for NoTextLayout with fn layout_caret(_, _, _, _, _, _) {
  Err("text layout engine not configured")
}

///|
impl @c.TextLayoutEngine for NoTextLayout with fn layout_range(_, _, _, _, _, _) {
  Err("text layout engine not configured")
}

///|
priv struct EditorLineLayout {
  start_utf16 : Int32
  end_utf16 : Int32
  height : Double
  width : Double
  line_count : Int32
}

///|
pub struct Editor {
  priv store : &@c.TextStore
  priv clipboard : &@c.Clipboard
  priv measure : &@c.Measure
  priv hit_tester : &@c.LineHitTester
  priv mut use_native_hit : Bool
  priv font_size : Double
  priv mut anchor : Int32
  priv mut focus : Int32
  priv mut composing : Bool
  priv mut preedit : String
  priv mut preedit_cursor : Int32
  priv mut candidate : @c.Rect?
  priv mut dedupe_commit : String?
  priv mut scroll_y : Double
  priv mut viewport_h : Double
  priv line_cache : Map[Int32, @c.LineGeometry]
  priv mut cache_revision : Int64
  priv mut cache_font_size : Double
  priv mut cache_width : Double
  priv mut cache_dpi : Int32
  priv mut cached_line_height : Double
  priv mut dragging : Bool
  priv layout : &@c.TextLayoutEngine
  priv mut use_layout : Bool
  priv line_layout_cache : Map[Int32, EditorLineLayout]
  priv line_height_override : Map[Int32, Double]
  priv mut cached_default_line_h : Double
}

///|
pub fn Editor::new_with_hit_tester(
  store : &@c.TextStore,
  clipboard : &@c.Clipboard,
  measure : &@c.Measure,
  hit_tester : &@c.LineHitTester,
  font_size : Double,
  viewport_h : Double,
) -> Result[Editor, String] {
  let no_layout = NoTextLayout::{ dummy: 0 }
  let layout : &@c.TextLayoutEngine = no_layout
  match
    Editor::new_with_layout(
      store, clipboard, measure, hit_tester, layout, font_size, viewport_h,
    ) {
    Ok(e) => {
      e.use_layout = false
      Ok(e)
    }
    Err(err) => Err(err)
  }
}

///|
/// Creates an editor backed by a single `TextLayoutEngine` (production uses
/// the real DirectWrite IDWriteTextLayout). All caret, selection and pointer
/// geometry then comes from that same layout source instead of prefix sums.
pub fn Editor::new_with_layout(
  store : &@c.TextStore,
  clipboard : &@c.Clipboard,
  measure : &@c.Measure,
  hit_tester : &@c.LineHitTester,
  layout : &@c.TextLayoutEngine,
  font_size : Double,
  viewport_h : Double,
) -> Result[Editor, String] {
  if !@c.r3_is_finite(font_size) || font_size <= 0.0 {
    return Err("editor font_size must be positive and finite")
  }
  if !@c.r3_is_finite(viewport_h) || viewport_h <= 0.0 {
    return Err("editor viewport height must be positive and finite")
  }
  let initial_rev = store.revision()
  Ok({
    store,
    clipboard,
    measure,
    hit_tester,
    use_native_hit: true,
    font_size,
    anchor: 0,
    focus: 0,
    composing: false,
    preedit: "",
    preedit_cursor: 0,
    candidate: None,
    dedupe_commit: None,
    scroll_y: 0.0,
    viewport_h,
    line_cache: Map([]),
    cache_revision: initial_rev,
    cache_font_size: font_size,
    cache_width: 0.0,
    cache_dpi: 96,
    cached_line_height: 0.0,
    dragging: false,
    layout,
    use_layout: true,
    line_layout_cache: Map([]),
    line_height_override: Map([]),
    cached_default_line_h: 0.0,
  })
}

///|
pub fn Editor::new(
  store : &@c.TextStore,
  clipboard : &@c.Clipboard,
  measure : &@c.Measure,
  font_size : Double,
  viewport_h : Double,
) -> Result[Editor, String] {
  let no_hit = NoNativeHit::{ dummy: 0 }
  let hit : &@c.LineHitTester = no_hit
  match Editor::new_with_hit_tester(store, clipboard, measure, hit, font_size, viewport_h) {
    Ok(e) => {
      e.use_native_hit = false
      Ok(e)
    }
    Err(err) => Err(err)
  }
}

///|
fn editor_snap_offset_to_stops(geom : @c.LineGeometry, raw : Int32) -> Int32 {
  let rel = raw.max(0).min(geom.end_utf16 - geom.start_utf16)
  let mut best = geom.offsets[0]
  let mut best_dist = (best - rel).abs()
  for off in geom.offsets {
    let dist = (off - rel).abs()
    if dist < best_dist || (dist == best_dist && off < best) {
      best_dist = dist
      best = off
    }
  }
  best
}

///|
pub fn Editor::text(self : Editor) -> String {
  self.store.text()
}

///|
pub fn Editor::selection(self : Editor) -> @c.TextRange {
  if self.anchor <= self.focus {
    { start_utf16: self.anchor, end_utf16: self.focus }
  } else {
    { start_utf16: self.focus, end_utf16: self.anchor }
  }
}

///|
pub fn Editor::caret(self : Editor) -> Int32 {
  self.focus
}

///|
pub fn Editor::anchor(self : Editor) -> Int32 {
  self.anchor
}

///|
pub fn Editor::selection_text(self : Editor) -> String {
  let range = self.selection()
  match self.store.read_range(range.start_utf16, range.end_utf16) {
    Ok(s) => s
    Err(_) => ""
  }
}

///|
pub fn Editor::is_composing(self : Editor) -> Bool {
  self.composing
}

///|
pub fn Editor::preedit(self : Editor) -> String {
  self.preedit
}

///|
pub fn Editor::preedit_cursor(self : Editor) -> Int32 {
  self.preedit_cursor
}

///|
pub fn Editor::candidate_rect(self : Editor) -> @c.Rect? {
  self.candidate
}

///|
pub fn Editor::scroll_offset(self : Editor) -> Double {
  self.scroll_y
}

///|
pub fn Editor::set_viewport_height(self : Editor, viewport_h : Double) -> Result[Unit, String] {
  if !@c.r3_is_finite(viewport_h) || viewport_h <= 0.0 {
    return Err("viewport height must be positive and finite")
  }
  self.viewport_h = viewport_h
  Ok(())
}

///|
/// Line cache invalidation keyed by viewport width and DPI as well as the
/// store revision/font size. Changing width or DPI clears measured geometry.
pub fn Editor::set_layout_metrics(
  self : Editor,
  width : Double,
  dpi : Int32,
) -> Result[Unit, String] {
  if !@c.r3_is_finite(width) || width < 0.0 {
    return Err("layout width must be finite and non-negative")
  }
  if dpi <= 0 {
    return Err("layout dpi must be positive")
  }
  if width != self.cache_width || dpi != self.cache_dpi {
    self.cache_width = width
    self.cache_dpi = dpi
    self.line_cache.clear()
    self.line_layout_cache.clear()
    self.line_height_override.clear()
    self.cached_default_line_h = 0.0
  }
  Ok(())
}

///|
fn Editor::layout_max_width(self : Editor) -> Double {
  if self.cache_width > 0.0 {
    self.cache_width
  } else {
    0.0
  }
}

///|
fn Editor::editor_line_height(self : Editor) -> Double {
  if self.use_layout {
    return self.editor_default_line_height()
  }
  if self.cached_line_height > 0.0 {
    return self.cached_line_height
  }
  let m = self.measure.measure("Ag", self.font_size, 0.0)
  let h = if m.height > 0.0 { m.height } else { self.font_size * 1.25 }
  self.cached_line_height = h
  h
}

///|
/// Default line height from the real layout engine line metrics (the layout
/// of a representative line with the same font, size, locale and wrapping).
fn Editor::editor_default_line_height(self : Editor) -> Double {
  if self.cached_default_line_h > 0.0 {
    return self.cached_default_line_h
  }
  let mut h = 0.0
  match
    self.layout.layout_line_metrics("Ag", self.font_size, 0.0) {
    Ok(metrics) =>
      if metrics.length() > 0 && metrics[0].height > 0.0 {
        h = metrics[0].height
      }
    Err(_) => ()
  }
  if h <= 0.0 {
    match self.layout.layout_metrics("Ag", self.font_size, 0.0) {
      Ok(m) => if m.height > 0.0 { h = m.height }
      Err(_) => ()
    }
  }
  if h <= 0.0 {
    h = self.font_size * 1.25
  }
  self.cached_default_line_h = h
  h
}

///|
fn Editor::sync_line_cache(self : Editor) -> Unit {
  let rev = self.store.revision()
  if rev != self.cache_revision || self.font_size != self.cache_font_size {
    self.line_cache.clear()
    self.line_layout_cache.clear()
    self.line_height_override.clear()
    if self.font_size != self.cache_font_size {
      self.cached_default_line_h = 0.0
    }
    self.cache_revision = rev
    self.cache_font_size = self.font_size
  }
}

///|
fn Editor::invalidate_all_lines(self : Editor) -> Unit {
  self.line_cache.clear()
  self.line_layout_cache.clear()
  self.line_height_override.clear()
  self.cache_revision = self.store.revision()
}

///|
fn Editor::invalidate_after_change(
  self : Editor,
  old_line_count : Int32,
  affected_start_line : Int32,
  affected_end_line : Int32,
) -> Unit {
  let new_count = self.store.line_count()
  if new_count != old_line_count {
    self.line_cache.clear()
    self.line_layout_cache.clear()
    self.line_height_override.clear()
  } else {
    for l in affected_start_line..=affected_end_line {
      self.line_cache.remove(l)
      self.line_layout_cache.remove(l)
      self.line_height_override.remove(l)
    }
  }
  self.cache_revision = self.store.revision()
}

///|
fn Editor::line_bounds(self : Editor, line : Int32) -> (Int32, Int32) {
  match (self.store.line_start(line), self.store.line_end(line)) {
    (Some(s), Some(e)) => (s, e.max(s))
    _ => (0, 0)
  }
}

///|
fn Editor::read_line_string(self : Editor, line : Int32) -> String {
  match self.store.read_line(line) {
    Ok(s) => s
    Err(_) => ""
  }
}

///|
/// Snap an absolute offset on `line` to the nearest legal grapheme boundary
/// inside the line content, preferring the earlier boundary on ties.
fn Editor::snap_grapheme_offset(self : Editor, line : Int32, desired : Int32) -> Int32 {
  let (start, end) = self.line_bounds(line)
  let d = desired.max(start).min(end)
  let text = self.read_line_string(line)
  let boundaries = @c.r3_grapheme_boundaries(text)
  let rel = d - start
  let mut best_rel = 0
  let mut best_dist = rel.abs()
  for p in boundaries {
    let dist = (p - rel).abs()
    if dist < best_dist || (dist == best_dist && p < best_rel) {
      best_dist = dist
      best_rel = p
    }
  }
  start + best_rel
}

///|
/// Snap an absolute offset to a valid UTF-16 boundary without exporting the
/// full text. Uses the containing line (or line terminator region).
fn Editor::snap_utf16_offset(self : Editor, offset : Int32, up : Bool) -> Int32 {
  let total = self.store.utf16_len()
  let clamped = offset.max(0).min(total)
  if clamped == 0 || clamped == total {
    return clamped
  }
  let line = self.store.line_of_offset(clamped)
  let (start, end) = self.line_bounds(line)
  if clamped >= start && clamped <= end {
    let text = self.read_line_string(line)
    let rel = @c.r3_round_utf16_boundary(text, clamped - start, up)
    start + rel
  } else if up {
    match self.store.line_start(line + 1) {
      Some(v) => v
      None => total
    }
  } else {
    end
  }
}

///|
/// Next legal grapheme boundary after `offset`, including line terminators
/// (CRLF/LF/CR land on the next line start in one step). No full text export.
fn Editor::next_boundary(self : Editor, offset : Int32) -> Int32 {
  let total = self.store.utf16_len()
  if offset >= total {
    return total
  }
  let o = offset.max(0)
  let line = self.store.line_of_offset(o)
  let (start, end) = self.line_bounds(line)
  if o >= end {
    if line + 1 < self.store.line_count() {
      match self.store.line_start(line + 1) {
        Some(v) => v
        None => total
      }
    } else {
      total
    }
  } else {
    let text = self.read_line_string(line)
    let boundaries = @c.r3_grapheme_boundaries(text)
    let rel = o - start
    for p in boundaries {
      if p > rel {
        return start + p
      }
    }
    end
  }
}

///|
/// Previous legal grapheme boundary before `offset`, including line
/// terminators. No full text export.
fn Editor::prev_boundary(self : Editor, offset : Int32) -> Int32 {
  if offset <= 0 {
    return 0
  }
  let total = self.store.utf16_len()
  let o = offset.min(total)
  let line = self.store.line_of_offset(o)
  let (start, end) = self.line_bounds(line)
  if o > end {
    // Between CR and LF inside a CRLF terminator.
    end
  } else if o == start {
    if line > 0 {
      let (_, pe) = self.line_bounds(line - 1)
      pe
    } else {
      0
    }
  } else {
    let text = self.read_line_string(line)
    let boundaries = @c.r3_grapheme_boundaries(text)
    let rel = o - start
    let mut best = 0
    for p in boundaries {
      if p < rel {
        best = p
      }
    }
    start + best
  }
}

///|
/// Cached legal-stop geometry for one line. Cache is invalidated by affected
/// line edits, store revision changes, font size, width and DPI. Reuse also
/// validates stored start/end offsets.
fn Editor::line_geometry_cached(
  self : Editor,
  line : Int32,
) -> Result[@c.LineGeometry, String] {
  self.sync_line_cache()
  let (start, end) = self.line_bounds(line)
  match self.line_cache.get(line) {
    Some(g) =>
      if g.start_utf16 == start && g.end_utf16 == end {
        return Ok(g)
      }
    None => ()
  }
  let text = match self.store.read_line(line) {
    Ok(s) => s
    Err(_) => return Err("editor line out of range")
  }
  let geom = @c.r3_measure_line_geometry(
    line, start, end, text, self.measure, self.font_size,
  )
  self.line_cache.set(line, geom)
  Ok(geom)
}

///|
/// Real layout metrics for one logical line (including wrapped visual lines).
/// Cached per line and invalidated on line edits / metric changes.
fn Editor::line_layout_info(
  self : Editor,
  line : Int32,
) -> Result[EditorLineLayout, String] {
  let (start, end) = self.line_bounds(line)
  if !self.use_layout {
    return Ok({
      start_utf16: start,
      end_utf16: end,
      height: self.editor_line_height(),
      width: 0.0,
      line_count: 1,
    })
  }
  self.sync_line_cache()
  match self.line_layout_cache.get(line) {
    Some(info) =>
      if info.start_utf16 == start && info.end_utf16 == end {
        return Ok(info)
      }
    None => ()
  }
  let text = self.read_line_string(line)
  let m = match
    self.layout.layout_metrics(text, self.font_size, self.layout_max_width()) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let def_h = self.editor_default_line_height()
  let h = if m.height > 0.0 { m.height } else { def_h }
  let lc = if m.line_count > 0 { m.line_count } else { 1 }
  let info : EditorLineLayout = {
    start_utf16: start,
    end_utf16: end,
    height: h,
    width: m.width_including_trailing,
    line_count: lc,
  }
  self.line_layout_cache.set(line, info)
  if (h - def_h).abs() > 0.001 {
    self.line_height_override.set(line, h)
  } else {
    self.line_height_override.remove(line)
  }
  Ok(info)
}

///|
/// Content-space top y (DIP, without scroll) of a logical line.
pub fn Editor::line_y(self : Editor, line : Int32) -> Double {
  if !self.use_layout {
    return line.to_double() * self.editor_line_height()
  }
  let def_h = self.editor_default_line_height()
  let mut y = line.to_double() * def_h
  for k, v in self.line_height_override {
    if k < line {
      y = y + (v - def_h)
    }
  }
  y
}

///|
/// Total measured height of one logical line (includes wrapped visual lines).
pub fn Editor::line_height_for(self : Editor, line : Int32) -> Double {
  match self.line_layout_info(line) {
    Ok(info) => info.height
    Err(_) => self.editor_line_height()
  }
}

///|
fn Editor::line_at_y(self : Editor, y : Double, count : Int32) -> Int32 {
  if count <= 1 {
    return 0
  }
  if !self.use_layout {
    let h = self.editor_line_height()
    return (y / h).floor().to_int().max(0).min(count - 1)
  }
  let mut lo = 0
  let mut hi = count - 1
  while lo < hi {
    let mid = lo + (hi - lo + 1) / 2
    if self.line_y(mid) <= y {
      lo = mid
    } else {
      hi = mid - 1
    }
  }
  lo.max(0).min(count - 1)
}

///|
pub fn Editor::line_index_at_y(self : Editor, y : Double) -> Int32 {
  let count = self.store.line_count().max(1)
  self.line_at_y(y, count)
}

///|
/// Caret geometry within a logical line from the single layout source:
/// returns (x, local_y, height) in line-local DIP.
fn Editor::layout_caret_xy(
  self : Editor,
  line : Int32,
  rel : Int32,
) -> Result[(Double, Double, Double), String] {
  if !self.use_layout {
    let geom = match self.line_geometry_cached(line) {
      Err(e) => return Err(e)
      Ok(g) => g
    }
    let r = rel.max(0).min(geom.end_utf16 - geom.start_utf16)
    let mut x = 0.0
    for i in 0..<geom.offsets.length() {
      if geom.offsets[i] <= r {
        x = geom.xs[i]
      }
    }
    let h = if geom.height > 0.0 {
      geom.height
    } else {
      self.editor_line_height()
    }
    return Ok((x, 0.0, h))
  }
  let info = match self.line_layout_info(line) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let text = self.read_line_string(line)
  let line_len = info.end_utf16 - info.start_utf16
  let r = rel.max(0).min(line_len)
  let caret = match
    self.layout.layout_caret(
      text, self.font_size, self.layout_max_width(), r, false,
    ) {
    Err(e) => return Err(e)
    Ok(c) => c
  }
  let def_h = self.editor_default_line_height()
  let h = if caret.rect.h > 0.0 {
    caret.rect.h
  } else if info.height > 0.0 {
    info.height
  } else {
    def_h
  }
  let max_local_y = (info.height - h).max(0.0)
  let local_y = caret.point_y.max(0.0).min(max_local_y)
  Ok((caret.point_x, local_y, h))
}

///|
/// Selection rectangles for one logical line in editor viewport coordinates
/// (including scroll and wrapped visual lines).
pub fn Editor::selection_rects_line(
  self : Editor,
  line : Int32,
) -> Array[@c.Rect] {
  let out : Array[@c.Rect] = []
  let sel = self.selection()
  if sel.is_empty() {
    return out
  }
  let (start, end) = self.line_bounds(line)
  let s = sel.start_utf16.max(start)
  let e = sel.end_utf16.min(end)
  if e <= s {
    return out
  }
  let y_top = self.line_y(line) - self.scroll_y
  if !self.use_layout {
    match self.line_geometry_cached(line) {
      Ok(geom) => {
        let rel_s = s - start
        let rel_e = e - start
        let mut x0 = 0.0
        let mut x1 = 0.0
        for i in 0..<geom.offsets.length() {
          if geom.offsets[i] <= rel_s {
            x0 = geom.xs[i]
          }
          if geom.offsets[i] <= rel_e {
            x1 = geom.xs[i]
          }
        }
        let h = if geom.height > 0.0 {
          geom.height
        } else {
          self.editor_line_height()
        }
        out.push({ x: x0, y: y_top, w: (x1 - x0).max(1.0), h })
      }
      Err(_) => ()
    }
    return out
  }
  let text = self.read_line_string(line)
  let rel_s = s - start
  let rel_e = e - start
  let ranges = match
    self.layout.layout_range(
      text,
      self.font_size,
      self.layout_max_width(),
      rel_s,
      rel_e - rel_s,
    ) {
    Err(_) => []
    Ok(r) => r
  }
  let def_h = self.editor_default_line_height()
  if ranges.length() == 0 {
    out.push({ x: 0.0, y: y_top, w: 1.0, h: def_h })
    return out
  }
  for r in ranges {
    let h = if r.rect.h > 0.0 { r.rect.h } else { def_h }
    out.push({
      x: r.rect.x,
      y: y_top + r.rect.y,
      w: r.rect.w.max(1.0),
      h,
    })
  }
  out
}

///|
/// Layout metrics for the current pre-edit string (width including trailing
/// spaces, height), used to draw composition text consistently.
pub fn Editor::preedit_layout_metrics(self : Editor) -> (Double, Double) {
  if self.preedit.length() == 0 {
    return (0.0, 0.0)
  }
  if !self.use_layout {
    let m = self.measure.measure(self.preedit, self.font_size, 0.0)
    let h = if m.height > 0.0 { m.height } else { self.editor_line_height() }
    return (m.width, h)
  }
  let def_h = self.editor_default_line_height()
  match
    self.layout.layout_metrics(
      self.preedit, self.font_size, self.layout_max_width(),
    ) {
    Ok(m) => {
      let h = if m.height > 0.0 { m.height } else { def_h }
      (m.width_including_trailing, h)
    }
    Err(_) => {
      let units = @c.r3_utf16_len(self.preedit).to_double()
      (units * self.font_size * 0.5, def_h)
    }
  }
}

///|
fn Editor::set_caret(self : Editor, offset : Int32, extended : Bool) -> Unit {
  let clamped = self.snap_utf16_offset(offset, offset >= self.focus)
  if !extended {
    self.anchor = clamped
  }
  self.focus = clamped
  self.ensure_cursor_visible()
}

///|
fn editor_text_error_name(e : @c.TextError) -> String {
  match e {
    OutOfRange => "OutOfRange"
    NotEditable => "NotEditable"
    StaleRevision => "StaleRevision"
    SurrogateBoundary => "SurrogateBoundary"
    NothingToUndo => "NothingToUndo"
    NothingToRedo => "NothingToRedo"
  }
}

///|
fn Editor::selection_replace(self : Editor, insert : String) -> Result[Unit, String] {
  let range = self.selection()
  let start = range.start_utf16
  let end = range.end_utf16
  let old_count = self.store.line_count()
  let affected_start = self.store.line_of_offset(start)
  let affected_end = self.store.line_of_offset(end)
  match self.store.replace(start, end, insert) {
    Err(e) => Err("editor replace failed: " + editor_text_error_name(e))
    Ok(ch) => {
      self.invalidate_after_change(old_count, affected_start, affected_end)
      let caret = ch.new_caret()
      self.anchor = caret
      self.focus = caret
      self.ensure_cursor_visible()
      Ok(())
    }
  }
}

///|
fn Editor::replace_range_at(
  self : Editor,
  start : Int32,
  end : Int32,
  insert : String,
  caret_override : Int32?,
) -> Result[Int32, String] {
  let old_count = self.store.line_count()
  let affected_start = self.store.line_of_offset(start.max(0))
  let affected_end = self.store.line_of_offset(end.max(0))
  match self.store.replace(start, end, insert) {
    Err(e) => Err("editor replace failed: " + editor_text_error_name(e))
    Ok(ch) => {
      self.invalidate_after_change(old_count, affected_start, affected_end)
      let default_caret = ch.new_caret()
      let caret = match caret_override {
        Some(c) => c.max(0).min(self.store.utf16_len())
        None => default_caret
      }
      self.anchor = caret
      self.focus = caret
      self.ensure_cursor_visible()
      Ok(caret)
    }
  }
}

///|
/// Replaces the UTF-16 range `[start, end)` with `text` in a single store
/// edit (one undo entry), moves anchor/focus to the resulting caret,
/// invalidates affected line caches and keeps the cursor visible.
pub fn Editor::replace_range_and_set_caret(
  self : Editor,
  start : Int32,
  end : Int32,
  text : String,
) -> Result[Int32, String] {
  self.replace_range_at(start, end, text, None)
}

///|
fn Editor::delete_selection_or(self : Editor, insert : String) -> Result[Bool, String] {
  let range = self.selection()
  if !range.is_empty() {
    match self.selection_replace(insert) {
      Err(e) => Err(e)
      Ok(_) => Ok(true)
    }
  } else if insert.length() > 0 {
    match self.selection_replace(insert) {
      Err(e) => Err(e)
      Ok(_) => Ok(true)
    }
  } else {
    Ok(false)
  }
}

///|
fn Editor::move_vertical(self : Editor, dir : Int32, extended : Bool) -> Unit {
  let count = self.store.line_count().max(1)
  let line = self.store.line_of_offset(self.focus).max(0).min(count - 1)
  let target_line = (line + dir).max(0).min(count - 1)
  let (cur_start, cur_end) = self.line_bounds(line)
  let (tgt_start, tgt_end) = self.line_bounds(target_line)
  if self.use_layout {
    let rel = (self.focus - cur_start).max(0).min(cur_end - cur_start)
    let x = match self.layout_caret_xy(line, rel) {
      Ok(v) => v.0
      Err(_) => 0.0
    }
    let target_text = self.read_line_string(target_line)
    let line_len = (tgt_end - tgt_start).max(0)
    let raw = match
      self.layout.layout_hit_point(
        target_text, self.font_size, self.layout_max_width(), x, 0.0,
      ) {
      Ok(h) =>
        if h.is_trailing_hit {
          h.text_position + h.length
        } else {
          h.text_position
        }
      Err(_) => 0
    }
    let desired = tgt_start + raw.max(0).min(line_len)
    let snapped = self.snap_grapheme_offset(target_line, desired)
    self.set_caret(snapped, extended)
    return
  }
  let col = (self.focus - cur_start).max(0).min(cur_end - cur_start)
  let desired = (tgt_start + col).min(tgt_end)
  let snapped = self.snap_grapheme_offset(target_line, desired)
  self.set_caret(snapped, extended)
}

///|
fn Editor::handle_key(self : Editor, code : Int32, mods : KeyMods) -> Result[Bool, String] {
  let total = self.store.utf16_len()
  if self.composing {
    if code == 27 {
      self.cancel_composition()
      return Ok(true)
    }
    if code == 13 || code == 32 || code == 8 || code == 46 || code == 37 ||
      code == 39 || code == 38 || code == 40 || code == 36 || code == 35 {
      return Ok(false)
    }
  }
  if mods.ctrl {
    match code {
      65 => {
        self.anchor = 0
        self.focus = total
        self.ensure_cursor_visible()
        return Ok(true)
      }
      67 => {
        let selected = self.selection_text()
        match self.clipboard.set_text(selected) {
          Ok(_) => return Ok(false)
          Err(e) => return Err("copy failed: " + e)
        }
      }
      88 => {
        let selected = self.selection_text()
        match self.clipboard.set_text(selected) {
          Ok(_) => ()
          Err(e) => return Err("cut clipboard failed: " + e)
        }
        return self.delete_selection_or("")
      }
      86 => {
        let pasted = match self.clipboard.get_text() {
          Ok(t) => t
          Err(e) => return Err("paste failed: " + e)
        }
        return self.delete_selection_or(pasted)
      }
      90 => {
        if mods.shift {
          match self.store.redo() {
            Ok(_) => {
              self.invalidate_all_lines()
             self.focus = self.focus.min(self.store.utf16_len())
              self.anchor = self.focus
              self.ensure_cursor_visible()
              return Ok(true)
            }
            Err(_) => return Ok(false)
          }
        } else {
          match self.store.undo() {
            Ok(_) => {
              self.invalidate_all_lines()
             self.focus = self.focus.min(self.store.utf16_len())
              self.anchor = self.focus
              self.ensure_cursor_visible()
              return Ok(true)
            }
            Err(_) => return Ok(false)
          }
        }
      }
      89 => {
        match self.store.redo() {
          Ok(_) => {
            self.invalidate_all_lines()
           self.focus = self.focus.min(self.store.utf16_len())
            self.anchor = self.focus
            self.ensure_cursor_visible()
            return Ok(true)
          }
          Err(_) => return Ok(false)
        }
      }
      _ => ()
    }
  }
  let extended = mods.shift
  match code {
    37 => {
      let range = self.selection()
      if !range.is_empty() && !extended {
        self.set_caret(range.start_utf16, false)
      } else {
        let target = self.prev_boundary(self.focus)
        self.set_caret(target, extended)
      }
      Ok(true)
    }
    39 => {
      let range = self.selection()
      if !range.is_empty() && !extended {
        self.set_caret(range.end_utf16, false)
      } else {
        let target = self.next_boundary(self.focus)
        self.set_caret(target, extended)
      }
      Ok(true)
    }
    38 => {
      self.move_vertical(-1, extended)
      Ok(true)
    }
    40 => {
      self.move_vertical(1, extended)
      Ok(true)
    }
    36 => {
      let line = self.store.line_of_offset(self.focus)
     let target = match self.store.line_start(line) {
       Some(v) => v
       None => 0
     }
     self.set_caret(target, extended)
      Ok(true)
    }
    35 => {
      let line = self.store.line_of_offset(self.focus)
     let target = match self.store.line_end(line) {
       Some(v) => v
       None => total
     }
     self.set_caret(target, extended)
      Ok(true)
    }
    8 => {
      let range = self.selection()
      if !range.is_empty() {
        return self.delete_selection_or("")
      }
      if self.focus <= 0 {
        return Ok(false)
      }
     let (line_text, rel) = self.caret_line_context()
     let mut paired_delete = false
     if rel > 0 && rel < @c.r3_utf16_len(line_text) {
       let prev_cp = editor_cp_before_unit(line_text, rel)
       let next_cp = editor_cp_at_unit(line_text, rel)
       paired_delete = (prev_cp == 40 && next_cp == 41) ||
         (prev_cp == 123 && next_cp == 125) ||
         (prev_cp == 91 && next_cp == 93) ||
         (prev_cp == 34 && next_cp == 34)
     }
     if paired_delete {
       match self.replace_range_at(self.focus - 1, self.focus + 1, "", None) {
         Err(e) => return Err(e)
         Ok(_) => return Ok(true)
       }
     }
      let old_focus = self.focus
      let prev = self.prev_boundary(self.focus)
      self.anchor = prev
      self.focus = old_focus
      match self.delete_selection_or("") {
        Err(e) => Err(e)
        Ok(changed) => {
          self.anchor = prev
          self.focus = prev
          Ok(changed)
        }
      }
    }
    46 => {
      let range = self.selection()
      if !range.is_empty() {
        return self.delete_selection_or("")
      }
      if self.focus >= total {
        return Ok(false)
      }
      let old_focus = self.focus
      let next = self.next_boundary(self.focus)
      self.anchor = old_focus
      self.focus = next
      match self.delete_selection_or("") {
        Err(e) => Err(e)
        Ok(changed) => {
          self.anchor = old_focus
          self.focus = old_focus
          Ok(changed)
        }
      }
    }
    13 => {
      match self.delete_selection_or("\n") {
        Err(e) => Err(e)
        Ok(_) => Ok(true)
      }
    }
    _ => Ok(false)
  }
}

///|
fn Editor::cancel_composition(self : Editor) -> Unit {
  self.composing = false
  self.preedit = ""
  self.preedit_cursor = 0
  self.candidate = None
}

///|
fn editor_single_ascii_cp(input : String) -> Int {
  let mut cp = -1
  let mut count = 0
  for c in input {
    count = count + 1
    if count == 1 {
      cp = c.to_int()
    }
  }
  if count == 1 && cp >= 0 && cp < 128 {
    cp
  } else {
    -1
  }
}

///|
fn editor_cp_at_unit(text : String, rel : Int32) -> Int {
  if rel < 0 {
    return -1
  }
  let mut pos = 0
  for c in text {
    let cp = c.to_int()
    let units = if cp > 0xFFFF {
      2
    } else {
      1
    }
    if pos == rel {
      return cp
    }
    if pos < rel && rel < pos + units {
      return -1
    }
    pos = pos + units
  }
  -1
}

///|
fn editor_cp_before_unit(text : String, rel : Int32) -> Int {
  if rel <= 0 {
    return -1
  }
  let mut pos = 0
  for c in text {
    let cp = c.to_int()
    let units = if cp > 0xFFFF {
      2
    } else {
      1
    }
    if pos >= rel {
      return -1
    }
    if pos + units == rel {
      return cp
    }
    if pos + units > rel {
      return -1
    }
    pos = pos + units
  }
  -1
}

///|
/// Scans `text` before UTF-16 offset `rel`: returns whether the caret is
/// inside a double-quoted string literal and whether the prefix ends with an
/// odd number of backslashes. Escaped quotes follow backslash parity.
fn editor_scan_prefix_state(text : String, rel : Int32) -> (Bool, Bool) {
  let mut in_string = false
  let mut backslashes = 0
  let mut pos = 0
  for c in text {
    if pos >= rel {
      break
    }
    let cp = c.to_int()
    if cp == 92 {
      backslashes = backslashes + 1
    } else {
      if cp == 34 && backslashes % 2 == 0 {
        in_string = !in_string
      }
      backslashes = 0
    }
    pos = pos + (if cp > 0xFFFF {
      2
    } else {
      1
    })
  }
  (in_string, backslashes % 2 == 1)
}

///|
/// True when the prefix ends with an unmatched `opener_cp` outside string
/// literals (escaped quotes ignored with backslash parity).
fn editor_prefix_has_unmatched_opener(
  text : String,
  rel : Int32,
  opener_cp : Int,
  closer_cp : Int,
) -> Bool {
  let mut in_string = false
  let mut backslashes = 0
  let mut depth = 0
  let mut pos = 0
  for c in text {
    if pos >= rel {
      break
    }
    let cp = c.to_int()
    if cp == 92 {
      backslashes = backslashes + 1
    } else {
      if cp == 34 && backslashes % 2 == 0 {
        in_string = !in_string
      } else if !in_string && cp == opener_cp {
        depth = depth + 1
      } else if !in_string && cp == closer_cp {
        if depth > 0 {
          depth = depth - 1
        }
      }
      backslashes = 0
    }
    pos = pos + (if cp > 0xFFFF {
      2
    } else {
      1
    })
  }
  depth > 0
}

///|
/// Current line content and caret offset relative to the line's UTF-16
/// start, without exporting the full document.
fn Editor::caret_line_context(self : Editor) -> (String, Int32) {
  let total = self.store.utf16_len()
  let focus = self.focus.max(0).min(total)
  let line = self.store.line_of_offset(focus)
  let (start, _end) = self.line_bounds(line)
  let text = self.read_line_string(line)
  let line_len = @c.r3_utf16_len(text)
  let rel = (focus - start).max(0).min(line_len)
  (text, rel)
}

///|
fn Editor::handle_text_input(self : Editor, input : String) -> Result[Bool, String] {
  if self.composing {
    return Ok(false)
  }
  match self.dedupe_commit {
    Some(prev) => {
      self.dedupe_commit = None
      if prev == input {
        return Ok(false)
      }
    }
    None => ()
  }
  if input.length() == 0 {
    return Ok(false)
  }
  // Reject shortcut control characters (Ctrl+C/V/X etc. may also arrive as
  // WM_CHAR) while allowing tabs and newlines from paste/multi-line input.
  let mut plain_control = true
  for ch in input {
    let cp = ch.to_int()
    if cp >= 0x20 || cp == 9 || cp == 10 || cp == 13 {
      plain_control = false
      break
    }
  }
  if plain_control {
    return Ok(false)
  }
  let ascii = editor_single_ascii_cp(input)
  let is_pair_char = ascii == 40 || ascii == 123 || ascii == 91 ||
    ascii == 41 || ascii == 125 || ascii == 93 || ascii == 34
  if is_pair_char && self.selection().is_empty() {
    let (line_text, rel) = self.caret_line_context()
    let (in_string, trailing_bs_odd) = editor_scan_prefix_state(line_text, rel)
    let next_cp = editor_cp_at_unit(line_text, rel)
    if ascii == 40 || ascii == 123 || ascii == 91 {
      if !in_string {
        let (closer_cp, opener_s, closer_s) = match ascii {
          40 => (41, "(", ")")
          123 => (125, "{", "}")
          _ => (93, "[", "]")
        }
        let unmatched = editor_prefix_has_unmatched_opener(
          line_text, rel, ascii, closer_cp,
        )
        if next_cp == closer_cp && !unmatched {
          match self.replace_range_at(self.focus, self.focus, opener_s, None) {
            Err(e) => return Err(e)
            Ok(_) => return Ok(true)
          }
        } else {
          let pair = opener_s + closer_s
          match
            self.replace_range_at(
              self.focus, self.focus, pair, Some(self.focus + 1),
            ) {
            Err(e) => return Err(e)
            Ok(_) => return Ok(true)
          }
        }
      }
    } else if ascii == 41 || ascii == 125 || ascii == 93 {
      if !in_string && next_cp == ascii {
        let target = self.focus + 1
        self.anchor = target
        self.focus = target
        self.ensure_cursor_visible()
        return Ok(true)
      }
    } else if ascii == 34 {
      if !trailing_bs_odd {
        if next_cp == 34 {
          let target = self.focus + 1
          self.anchor = target
          self.focus = target
          self.ensure_cursor_visible()
          return Ok(true)
        }
        if in_string {
          match self.replace_range_at(self.focus, self.focus, "\"", None) {
            Err(e) => return Err(e)
            Ok(_) => return Ok(true)
          }
        } else {
          match
            self.replace_range_at(
              self.focus, self.focus, "\"\"", Some(self.focus + 1),
            ) {
            Err(e) => return Err(e)
            Ok(_) => return Ok(true)
          }
        }
      }
    }
  }
  match self.delete_selection_or(input) {
    Err(e) => Err(e)
    Ok(changed) => Ok(changed)
  }
}

///|
fn Editor::handle_ime(self : Editor, ev : @c.ImeEvent) -> Result[Bool, String] {
  match ev.phase {
    Start | Update => {
      self.composing = true
      self.preedit = ev.text
      let len = @c.r3_utf16_len(ev.text)
      self.preedit_cursor = @c.r3_round_utf16_boundary(ev.text, ev.cursor_utf16.max(0).min(len), false)
      self.candidate = ev.candidate
      Ok(true)
    }
    Commit => {
      let text = if ev.text.length() > 0 { ev.text } else { self.preedit }
      self.composing = false
      self.preedit = ""
      self.preedit_cursor = 0
      self.candidate = None
      if text.length() == 0 {
        return Ok(false)
      }
      match self.delete_selection_or(text) {
        Err(e) => Err(e)
        Ok(changed) => {
          self.dedupe_commit = Some(text)
          Ok(changed)
        }
      }
    }
    Cancel => {
      self.cancel_composition()
      Ok(true)
    }
  }
}

///|
fn Editor::pointer_offset_at(self : Editor, x : Double, y : Double) -> Int32? {
  let count = self.store.line_count().max(1)
  if self.use_layout {
    let content_y = y + self.scroll_y
    let line = self.line_at_y(content_y, count)
    let top = self.line_y(line)
    let local_y = (content_y - top).max(0.0)
    let (start, end) = self.line_bounds(line)
    let text = self.read_line_string(line)
    let hit = match
      self.layout.layout_hit_point(
        text, self.font_size, self.layout_max_width(), x, local_y,
      ) {
      Ok(h) => h
      Err(_) => return None
    }
    let raw = if hit.is_trailing_hit {
      hit.text_position + hit.length
    } else {
      hit.text_position
    }
    let line_len = (end - start).max(0)
    let desired = start + raw.max(0).min(line_len)
    let snapped = self.snap_grapheme_offset(line, desired)
    return Some(snapped.max(start).min(end))
  }
  let line_h = self.editor_line_height()
  let content_y = y + self.scroll_y
  let line = ((content_y / line_h).floor().to_int()).max(0).min(count - 1)
  match self.line_geometry_cached(line) {
    Ok(geom) => {
      let rel = if self.use_native_hit {
        let line_text = self.read_line_string(line)
        match self.hit_tester.hit_line(line_text, self.font_size, x) {
          Ok(raw) => editor_snap_offset_to_stops(geom, raw)
          Err(_) => @c.r3_hit_line_geometry(geom, x)
        }
      } else {
        @c.r3_hit_line_geometry(geom, x)
      }
      Some(
        (geom.start_utf16 + rel)
        .max(geom.start_utf16)
        .min(geom.end_utf16),
      )
    }
    Err(_) => None
  }
}

///|
fn Editor::handle_pointer(self : Editor, x : Double, y : Double) -> Unit {
  match self.pointer_offset_at(x, y) {
    Some(caret) => {
      self.anchor = caret
      self.focus = caret
      self.dragging = true
      self.ensure_cursor_visible()
    }
    None => ()
  }
}

///|
fn Editor::handle_pointer_move(self : Editor, x : Double, y : Double) -> Unit {
  if !self.dragging {
    return
  }
  match self.pointer_offset_at(x, y) {
    Some(caret) => {
      self.focus = caret
      self.ensure_cursor_visible()
    }
    None => ()
  }
}

///|
fn Editor::handle_pointer_up(self : Editor, x : Double, y : Double) -> Unit {
  if self.dragging {
    self.handle_pointer_move(x, y)
    self.dragging = false
  }
}

///|
/// Current line height in DIP, shared with renderers that draw editor lines.
pub fn Editor::line_height(self : Editor) -> Double {
  self.editor_line_height()
}

///|
/// Cancels an in-progress pointer drag (capture lost / window blur).
pub fn Editor::cancel_pointer_drag(self : Editor) -> Unit {
  self.dragging = false
}

///|
fn Editor::ensure_cursor_visible(self : Editor) -> Unit {
  let count = self.store.line_count().max(1)
  let line = self.store.line_of_offset(self.focus).max(0).min(count - 1)
  let y = self.line_y(line)
  let line_h = self.line_height_for(line).max(1.0)
  if y < self.scroll_y {
    self.scroll_y = y
  }
  if y + line_h > self.scroll_y + self.viewport_h {
    self.scroll_y = (y + line_h - self.viewport_h).max(0.0)
  }
  if self.scroll_y < 0.0 {
    self.scroll_y = 0.0
  }
}

///|
pub fn Editor::cursor_rect(self : Editor) -> @c.Rect {
  let count = self.store.line_count().max(1)
  let line = self.store.line_of_offset(self.focus).max(0).min(count - 1)
  let (start, end) = self.line_bounds(line)
  let top = self.line_y(line)
  if self.use_layout {
    let rel = (self.focus - start).max(0).min((end - start).max(0))
    match self.layout_caret_xy(line, rel) {
      Ok(v) =>
        return {
          x: v.0,
          y: top + v.1 - self.scroll_y,
          w: 2.0,
          h: v.2.max(1.0),
        }
      Err(_) => ()
    }
  }
  let line_h = self.editor_line_height()
  let mut x = 0.0
  match self.line_geometry_cached(line) {
    Ok(geom) => {
      let rel = (self.focus - geom.start_utf16)
        .max(0)
        .min(geom.end_utf16 - geom.start_utf16)
      for i in 0..<geom.offsets.length() {
        if geom.offsets[i] <= rel {
          x = geom.xs[i]
        }
      }
    }
    Err(_) => ()
  }
  {
    x,
    y: top - self.scroll_y,
    w: 2.0,
    h: line_h,
  }
}

///|
pub fn Editor::history_tokens(self : Editor) -> Int32 {
  self.store.revision().to_int()
}

///|
pub fn Editor::handle_event(self : Editor, ev : EditorEvent, _now_us : Int64) -> EditorOutcome {
  let result : Result[Bool, String] = match ev {
    Key(code, mods) => {
      self.dedupe_commit = None
      self.handle_key(code, mods)
    }
    TextInput(text) => self.handle_text_input(text)
    Ime(ime) => self.handle_ime(ime)
    PointerDown(x, y) => {
      self.dedupe_commit = None
      self.handle_pointer(x, y)
      Ok(true)
    }
    PointerMove(x, y) => {
      self.handle_pointer_move(x, y)
      Ok(true)
    }
    PointerUp(x, y) => {
      self.handle_pointer_up(x, y)
      Ok(true)
    }
    Focus(v) => {
      if v {
        Ok(false)
      } else {
        self.dragging = false
        self.cancel_composition()
        Ok(false)
      }
    }
    Blur => {
      self.dragging = false
      self.cancel_composition()
      self.dedupe_commit = None
      Ok(false)
    }
  }
  match result {
    Ok(changed) => { changed, error: None }
    Err(e) => { changed: false, error: Some(e) }
  }
}
