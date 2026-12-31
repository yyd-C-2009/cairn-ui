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
  }
  Ok(())
}

///|
fn Editor::editor_line_height(self : Editor) -> Double {
  if self.cached_line_height > 0.0 {
    return self.cached_line_height
  }
  let m = self.measure.measure("Ag", self.font_size, 0.0)
  let h = if m.height > 0.0 { m.height } else { self.font_size * 1.25 }
  self.cached_line_height = h
  h
}

///|
fn Editor::sync_line_cache(self : Editor) -> Unit {
  let rev = self.store.revision()
  if rev != self.cache_revision || self.font_size != self.cache_font_size {
    self.line_cache.clear()
    self.cache_revision = rev
    self.cache_font_size = self.font_size
  }
}

///|
fn Editor::invalidate_all_lines(self : Editor) -> Unit {
  self.line_cache.clear()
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
  } else {
    for l in affected_start_line..=affected_end_line {
      self.line_cache.remove(l)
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
  let col = (self.focus - cur_start).max(0).min(cur_end - cur_start)
  let (tgt_start, tgt_end) = self.line_bounds(target_line)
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
  let line_h = self.editor_line_height()
  let y = line.to_double() * line_h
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
    y: line.to_double() * line_h - self.scroll_y,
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
