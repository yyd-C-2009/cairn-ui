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
  Focus(Bool)
  Blur
}

///|
pub(all) struct EditorOutcome {
  changed : Bool
  error : String?
}

///|
pub struct Editor {
  priv store : &@c.TextStore
  priv clipboard : &@c.Clipboard
  priv measure : &@c.Measure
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
}

///|
pub fn Editor::new(
  store : &@c.TextStore,
  clipboard : &@c.Clipboard,
  measure : &@c.Measure,
  font_size : Double,
  viewport_h : Double,
) -> Result[Editor, String] {
  if !@c.r3_is_finite(font_size) || font_size <= 0.0 {
    return Err("editor font_size must be positive and finite")
  }
  if !@c.r3_is_finite(viewport_h) || viewport_h <= 0.0 {
    return Err("editor viewport height must be positive and finite")
  }
  Ok({
    store,
    clipboard,
    measure,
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
  })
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
  match @c.r3_slice_utf16(self.text(), range.start_utf16, range.end_utf16) {
    Some(s) => s
    None => ""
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
fn Editor::editor_line_height(self : Editor) -> Double {
  let m = self.measure.measure("Ag", self.font_size, 0.0)
  if m.height > 0.0 {
    m.height
  } else {
    self.font_size * 1.25
  }
}

///|
fn editor_line_starts(text : String) -> Array[Int32] {
  let starts : Array[Int32] = [0]
  let mut pos = 0
  for c in text {
    let units = if c.to_int() > 0xFFFF { 2 } else { 1 }
    pos = pos + units
    if c.to_int() == 10 {
      starts.push(pos)
    }
  }
  starts
}

///|
fn editor_line_index(starts : Array[Int32], offset : Int32) -> Int32 {
  let mut line = 0
  for i in 0..<starts.length() {
    if starts[i] <= offset {
      line = i
    }
  }
  line
}

///|
fn editor_line_range(starts : Array[Int32], text_len : Int32, line : Int32) -> (Int32, Int32) {
  let start = starts[line]
  let end = if line + 1 < starts.length() {
    starts[line + 1] - 1
  } else {
    text_len
  }
  (start, end.max(start))
}

///|
fn Editor::set_caret(self : Editor, offset : Int32, extended : Bool) -> Unit {
  let total = self.store.utf16_len()
  let clamped = @c.r3_round_utf16_boundary(self.text(), offset, offset >= self.focus)
    .max(0)
    .min(total)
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
  match self.store.replace(start, end, insert) {
    Err(e) => Err("editor replace failed: " + editor_text_error_name(e))
    Ok(ch) => {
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
fn Editor::move_vertical(self : Editor, text : String, dir : Int32, extended : Bool) -> Unit {
  let starts = editor_line_starts(text)
  let line = editor_line_index(starts, self.focus)
  let target_line = (line + dir).max(0).min(starts.length() - 1)
  let (cur_start, _) = editor_line_range(starts, @c.r3_utf16_len(text), line)
  let (tgt_start, tgt_end) = editor_line_range(starts, @c.r3_utf16_len(text), target_line)
  let col = @c.r3_slice_utf16(text, cur_start, self.focus)
  let col_len = match col {
    Some(s) => @c.r3_utf16_len(s)
    None => 0
  }
  self.set_caret((tgt_start + col_len).min(tgt_end), extended)
}

///|
fn Editor::handle_key(self : Editor, code : Int32, mods : KeyMods) -> Result[Bool, String] {
  let text = self.text()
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
        let target = @c.r3_prev_grapheme_boundary(text, self.focus)
        self.set_caret(target, extended)
      }
      Ok(true)
    }
    39 => {
      let range = self.selection()
      if !range.is_empty() && !extended {
        self.set_caret(range.end_utf16, false)
      } else {
        let target = @c.r3_next_grapheme_boundary(text, self.focus)
        self.set_caret(target, extended)
      }
      Ok(true)
    }
    38 => {
      self.move_vertical(text, -1, extended)
      Ok(true)
    }
    40 => {
      self.move_vertical(text, 1, extended)
      Ok(true)
    }
    36 => {
      let starts = editor_line_starts(text)
      let line = editor_line_index(starts, self.focus)
      self.set_caret(starts[line], extended)
      Ok(true)
    }
    35 => {
      let starts = editor_line_starts(text)
      let line = editor_line_index(starts, self.focus)
      let (_s, e) = editor_line_range(starts, total, line)
      self.set_caret(e, extended)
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
      let prev = @c.r3_prev_grapheme_boundary(text, self.focus)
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
      let next = @c.r3_next_grapheme_boundary(text, self.focus)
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
fn Editor::handle_pointer(self : Editor, x : Double, y : Double) -> Unit {
  let text = self.text()
  let total = @c.r3_utf16_len(text)
  let starts = editor_line_starts(text)
  let line_h = self.editor_line_height()
  let content_y = y + self.scroll_y
  let line = ((content_y / line_h).floor().to_int()).max(0).min(starts.length() - 1)
  let (start, end) = editor_line_range(starts, total, line)
  let line_text = match @c.r3_slice_utf16(text, start, end) {
    Some(s) => s
    None => ""
  }
  let mut best = start
  let mut best_dist = x.abs()
  let mut pos = 0
  let line_len = @c.r3_utf16_len(line_text)
  let candidates : Array[Int32] = [0]
  for c in line_text {
    pos = pos + (if c.to_int() > 0xFFFF { 2 } else { 1 })
    candidates.push(pos)
  }
  if pos != line_len {
    candidates.push(line_len)
  }
  let mut i = 0
  while i < candidates.length() {
    let off = candidates[i]
    let prefix = match @c.r3_slice_utf16(line_text, 0, off) {
      Some(s) => s
      None => ""
    }
    let w = self.measure.measure(prefix, self.font_size, 0.0).width
    let dist = (w - x).abs()
    if i == 0 || dist < best_dist {
      best_dist = dist
      best = start + off
    }
    i = i + 1
  }
  self.anchor = best
  self.focus = best
  self.ensure_cursor_visible()
}

///|
fn Editor::ensure_cursor_visible(self : Editor) -> Unit {
  let text = self.text()
  let starts = editor_line_starts(text)
  let line = editor_line_index(starts, self.focus)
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
  let text = self.text()
  let starts = editor_line_starts(text)
  let line = editor_line_index(starts, self.focus)
  let (start, _) = editor_line_range(starts, @c.r3_utf16_len(text), line)
  let prefix = match @c.r3_slice_utf16(text, start, self.focus) {
    Some(s) => s
    None => ""
  }
  let x = self.measure.measure(prefix, self.font_size, 0.0).width
  let line_h = self.editor_line_height()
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
    Focus(v) => {
      if v {
        Ok(false)
      } else {
        self.cancel_composition()
        Ok(false)
      }
    }
    Blur => {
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
