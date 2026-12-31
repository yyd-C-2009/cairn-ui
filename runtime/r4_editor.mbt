// R4.4 wiring: TextBuffer TextStore + Editor with a DirectWrite-backed line
// hit tester, clipboard adapter, viewport/DPI layout metrics, and the native
// IME window host attached to the real editor with DIP->client-pixel candidate
// placement. Full-text export is counted explicitly and never called on the
// input path.

///|
/// DirectWrite line hit tester. It shapes each grapheme-boundary prefix with
/// the real DirectWrite engine and snaps to the nearest legal grapheme
/// boundary, preferring the earlier boundary on ties. (Uses
/// IDWriteTextFormat/CreateTextLayout measurement; a direct
/// IDWriteTextLayout::HitTest FFI is not present in the frozen dwrite stub.)
pub struct R4DwriteHitTester {
  priv engine : @directwrite.TextEngine
}

///|
pub fn R4DwriteHitTester::new(engine : @directwrite.TextEngine) -> R4DwriteHitTester {
  { engine, }
}

///|
pub impl @c.LineHitTester for R4DwriteHitTester with fn hit_line(
  self,
  text : String,
  font_size : Double,
  x : Double,
) -> Result[Int32, String] {
  if text.length() == 0 {
    return Ok(0)
  }
  // Native IDWriteTextLayout::HitTestPoint. The line is laid out with the
  // same DirectWrite engine/format used for measurement; complex shaping,
  // ligatures, fallback fonts and bidi runs therefore participate in the hit
  // result instead of prefix-width summation.
  let line_h = match self.engine.try_measure("Ag", font_size, 0.0) {
    Ok(m) => if m.height > 0.0 { m.height } else { font_size * 1.25 }
    Err(_) => font_size * 1.25
  }
  let hit = match
    self.engine.hit_test_point(text, font_size, 0.0, x, line_h * 0.5) {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  let raw = if hit.is_trailing_hit {
    hit.text_position + hit.length
  } else {
    hit.text_position
  }
  // Convert the DirectWrite UTF-16 cluster position onto a legal grapheme
  // boundary (combining marks, ZWJ, surrogate pairs stay intact).
  let bounds = @c.r3_grapheme_boundaries(text)
  let mut best = 0
  let mut best_dist = (raw - bounds[0]).abs()
  for b in bounds {
    let dist = (raw - b).abs()
    if dist < best_dist || (dist == best_dist && b < best) {
      best_dist = dist
      best = b
    }
  }
  Ok(best)
}

///|
/// Clipboard adapter forwarding the editor clipboard trait to a system
/// services provider (native Win32 clipboard or isolated mock).
pub struct R4ClipboardAdapter {
  priv provider : &@system_services.SystemProvider
}

///|
pub fn R4ClipboardAdapter::new(
  provider : &@system_services.SystemProvider,
) -> R4ClipboardAdapter {
  { provider, }
}

///|
pub impl @c.Clipboard for R4ClipboardAdapter with fn get_text(self) {
  self.provider.clipboard_get()
}

///|
pub impl @c.Clipboard for R4ClipboardAdapter with fn set_text(self, text) {
  self.provider.clipboard_set(text)
}

///|
struct R4CountMeasure {
  engine : @directwrite.TextEngine
  calls : Ref[Int32]
}

///|
pub impl @c.Measure for R4CountMeasure with fn measure(
  self,
  text,
  font_size,
  max_width,
) -> @c.TextLayout {
  self.calls.val = self.calls.val + 1
  match self.engine.try_measure(text, font_size, max_width) {
    Ok(l) => l
    Err(_) => { width: 0.0, height: 0.0, baseline: 0.0, lines: 0 }
  }
}

///|
pub struct R4EditorSession {
  priv buffer : @text_buffer.TextBuffer
  priv editor : @ed.Editor
  priv mut full_exports : Int32
  priv mut last_export_chars : Int32
  priv mut last_export_nodes : Int32
  priv mut ime_host : @ime.ImeWindowHost?
  priv mut dpi : Int32
  priv mut width : Double
  priv mut height : Double
  priv mut ime_events : Int32
  priv mut candidate_updates : Int32
  priv mut geometry_invalidations : Int32
  priv mut last_width : Double
  priv mut last_dpi : Int32
  priv measure_calls : Ref[Int32]
  priv mut candidate_offset_x : Double
  priv mut candidate_offset_y : Double
  priv mut last_candidate_px : Int32
  priv mut last_candidate_result : String
}

///|
pub fn R4EditorSession::new(
  initial_text : String,
  engine : @directwrite.TextEngine,
  clipboard : &@c.Clipboard,
  font_size : Double,
  viewport_h : Double,
  width : Double,
  dpi : Int32,
) -> Result[R4EditorSession, String] {
  let buffer = @text_buffer.TextBuffer::new(initial_text)
  let calls : Ref[Int32] = { val: 0 }
  let counter = R4CountMeasure::{ engine, calls }
  let measure : &@c.Measure = counter
  let hit = R4DwriteHitTester::new(engine)
  let hit_ref : &@c.LineHitTester = hit
  let editor = match
    @ed.Editor::new_with_hit_tester(buffer, clipboard, measure, hit_ref, font_size, viewport_h) {
    Err(e) => return Err("editor create: " + e)
    Ok(ed) => ed
  }
  match editor.set_layout_metrics(width, dpi) {
    Err(e) => return Err("editor metrics: " + e)
    Ok(_) => ()
  }
  Ok({
    buffer,
    editor,
    full_exports: 0,
    last_export_chars: 0,
    last_export_nodes: 0,
    ime_host: None,
    dpi,
    width,
    height: viewport_h,
    ime_events: 0,
    candidate_updates: 0,
    geometry_invalidations: 0,
    last_width: width,
    last_dpi: dpi,
    measure_calls: calls,
    candidate_offset_x: 0.0,
    candidate_offset_y: 0.0,
    last_candidate_px: dpi,
    last_candidate_result: "",
  })
}

///|
fn R4EditorSession::now_default() -> Int64 {
  @tracing.qpc_now_us()
}

///|
pub fn R4EditorSession::focus(self : R4EditorSession, focused : Bool) -> Unit {
  ignore(self.editor.handle_event(if focused { Focus(true) } else { Blur }, 0L))
}

///|
pub fn R4EditorSession::key(
  self : R4EditorSession,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  now_us : Int64,
) -> @ed.EditorOutcome {
  self.key_with_mods(code, ctrl, shift, false, now_us)
}

///|
pub fn R4EditorSession::key_with_mods(
  self : R4EditorSession,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> @ed.EditorOutcome {
  self.editor.handle_event(
    @ed.EditorEvent::Key(code, @ed.KeyMods::{ ctrl, shift, alt }),
    now_us,
  )
}

///|
pub fn R4EditorSession::text_input(
  self : R4EditorSession,
  text : String,
  now_us : Int64,
) -> @ed.EditorOutcome {
  self.editor.handle_event(@ed.EditorEvent::TextInput(text), now_us)
}

///|
pub fn R4EditorSession::pointer_down(self : R4EditorSession, x : Double, y : Double) -> Unit {
  ignore(self.editor.handle_event(@ed.EditorEvent::PointerDown(x, y), 0L))
}

///|
pub fn R4EditorSession::pointer_move(self : R4EditorSession, x : Double, y : Double) -> Unit {
  ignore(self.editor.handle_event(@ed.EditorEvent::PointerMove(x, y), 0L))
}

///|
pub fn R4EditorSession::pointer_up(self : R4EditorSession, x : Double, y : Double) -> Unit {
  ignore(self.editor.handle_event(@ed.EditorEvent::PointerUp(x, y), 0L))
}

///|
pub fn R4EditorSession::selection(self : R4EditorSession) -> @c.TextRange {
  self.editor.selection()
}

///|
pub fn R4EditorSession::line_height(self : R4EditorSession) -> Double {
  self.editor.line_height()
}

///|
pub fn R4EditorSession::line_of_offset(self : R4EditorSession, offset : Int32) -> Int32 {
  self.buffer.line_of_offset(offset)
}

///|
pub fn R4EditorSession::set_candidate_offset(
  self : R4EditorSession,
  x : Double,
  y : Double,
) -> Unit {
  self.candidate_offset_x = x
  self.candidate_offset_y = y
}

///|
pub fn R4EditorSession::refresh_candidate(self : R4EditorSession) -> Unit {
  match self.ime_host {
    Some(host) => {
      let cur = self.editor.cursor_rect()
      let cand : @c.Rect = {
        x: cur.x + self.candidate_offset_x,
        y: cur.y + cur.h + self.candidate_offset_y,
        w: 2.0,
        h: cur.h,
      }
      match host.set_candidate(cand, @ime.ImeCoordSpace::Client, self.dpi) {
        Ok(_) => {
          self.candidate_updates = self.candidate_updates + 1
          self.last_candidate_px = self.dpi
          self.last_candidate_result = "ok"
        }
        Err(e) => {
          self.last_candidate_result = e.message()
        }
      }
    }
    None => ()
  }
}

///|
pub fn R4EditorSession::last_candidate_result(self : R4EditorSession) -> String {
  self.last_candidate_result
}

///|
/// Changes viewport width / DPI and clears line geometry caches through
/// `Editor::set_layout_metrics`.
pub fn R4EditorSession::set_viewport(
  self : R4EditorSession,
  width : Double,
  dpi : Int32,
  viewport_h : Double,
) -> Result[Unit, String] {
  match self.editor.set_layout_metrics(width, dpi) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.editor.set_viewport_height(viewport_h) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if width != self.last_width || dpi != self.last_dpi {
    self.geometry_invalidations = self.geometry_invalidations + 1
  }
  self.width = width
  self.height = viewport_h
  self.dpi = dpi
  self.last_width = width
  self.last_dpi = dpi
  Ok(())
}

///|
pub fn R4EditorSession::caret(self : R4EditorSession) -> Int32 {
  self.editor.caret()
}

///|
pub fn R4EditorSession::selection_text(self : R4EditorSession) -> String {
  self.editor.selection_text()
}

///|
pub fn R4EditorSession::cursor_rect(self : R4EditorSession) -> @c.Rect {
  self.editor.cursor_rect()
}

///|
pub fn R4EditorSession::ime_event(
  self : R4EditorSession,
  ev : @c.ImeEvent,
) -> @ed.EditorOutcome {
  self.editor.handle_event(@ed.EditorEvent::Ime(ev), 0L)
}

///|
pub fn R4EditorSession::cancel_pointer_drag(self : R4EditorSession) -> Unit {
  self.editor.cancel_pointer_drag()
}

///|
pub fn R4EditorSession::preedit(self : R4EditorSession) -> String {
  self.editor.preedit()
}

///|
pub fn R4EditorSession::is_composing(self : R4EditorSession) -> Bool {
  self.editor.is_composing()
}

///|
/// Explicit full-text export. Counts every call; input/geometry paths never
/// call this.
pub fn R4EditorSession::text(self : R4EditorSession) -> String {
  self.full_exports = self.full_exports + 1
  let t = self.editor.text()
  let ex = self.buffer.last_export_stats()
  self.last_export_chars = ex.chars_exported
  self.last_export_nodes = ex.node_visits
  t
}

///|
pub fn R4EditorSession::full_export_count(self : R4EditorSession) -> Int32 {
  self.full_exports
}

///|
pub fn R4EditorSession::last_export_chars(self : R4EditorSession) -> Int32 {
  self.last_export_chars
}

///|
pub fn R4EditorSession::last_export_nodes(self : R4EditorSession) -> Int32 {
  self.last_export_nodes
}

///|
pub fn R4EditorSession::line_count(self : R4EditorSession) -> Int32 {
  self.buffer.line_count()
}

///|
pub fn R4EditorSession::utf16_len(self : R4EditorSession) -> Int32 {
  self.buffer.utf16_len()
}

///|
pub fn R4EditorSession::read_line(self : R4EditorSession, line : Int32) -> Result[String, @c.TextError] {
  self.buffer.read_line(line)
}

///|
pub fn R4EditorSession::read_range(
  self : R4EditorSession,
  start : Int32,
  end : Int32,
) -> Result[String, @c.TextError] {
  self.buffer.read_range(start, end)
}

///|
pub fn R4EditorSession::replace_range(
  self : R4EditorSession,
  start : Int32,
  end : Int32,
  text : String,
) -> Result[Int32, String] {
  match self.buffer.replace(start, end, text) {
    Err(_) => Err("replace failed")
    Ok(ch) => Ok(ch.new_caret())
  }
}

///|
pub fn R4EditorSession::set_caret_offset_for_test(
  self : R4EditorSession,
  offset : Int32,
) -> Result[Unit, String] {
  ignore(self.key(36, true, false, 0L))
  let mut i = 0
  while i < offset {
    ignore(self.key(39, false, false, 0L))
    i = i + 1
  }
  Ok(())
}

// --- IME host integration -------------------------------------------------

///|
pub fn R4EditorSession::open_ime_host(
  self : R4EditorSession,
  title : String,
  width : Double,
  height : Double,
  prefer_tsf : Bool,
) -> Result[Unit, String] {
  let host = match
    @ime.ImeWindowHost::open_hidden_auto(title, width, height, prefer_tsf) {
    Err(e) => return Err("ime host open failed: " + e.message())
    Ok(h) => h
  }
  self.ime_host = Some(host)
  Ok(())
}

///|
pub fn R4EditorSession::has_ime_host(self : R4EditorSession) -> Bool {
  match self.ime_host {
    Some(_) => true
    None => false
  }
}

///|
/// Reads all queued IME host events, maps them to editor events and updates the
/// candidate rectangle from the editor's `cursor_rect` (DIP -> client px via
/// the host's single DPI conversion) after processing.
pub fn R4EditorSession::pump_ime(self : R4EditorSession) -> Result[Int32, String] {
  let host = match self.ime_host {
    Some(h) => h
    None => return Err("ime host not open")
  }
  let events = host.poll_events()
  let now = R4EditorSession::now_default()
  for ev in events {
    self.ime_events = self.ime_events + 1
    match ev.kind {
      @ime.ImeWindowEventKind::Start | @ime.ImeWindowEventKind::Update => {
        let phase = if ev.kind is @ime.ImeWindowEventKind::Start {
          @c.ImePhase::Start
        } else {
          @c.ImePhase::Update
        }
        let ie : @c.ImeEvent = {
          phase,
          text: ev.text,
          cursor_utf16: ev.cursor_utf16,
          anchor_utf16: ev.cursor_utf16,
          candidate: ev.candidate,
        }
        ignore(self.editor.handle_event(@ed.EditorEvent::Ime(ie), now))
      }
      @ime.ImeWindowEventKind::Commit =>
        match ev.outcome.action {
          @ime.ImeAction::Commit(t) =>
            ignore(
              self.editor.handle_event(
                @ed.EditorEvent::Ime(@c.ImeEvent::simple(@c.ImePhase::Commit, t)),
                now,
              ),
            )
          _ => ()
        }
      @ime.ImeWindowEventKind::Cancel =>
        ignore(
          self.editor.handle_event(
            @ed.EditorEvent::Ime(@c.ImeEvent::simple(@c.ImePhase::Cancel, "")),
            now,
          ),
        )
      @ime.ImeWindowEventKind::Char =>
        match ev.outcome.action {
          @ime.ImeAction::Commit(t) =>
            ignore(
              self.editor.handle_event(
                @ed.EditorEvent::Ime(@c.ImeEvent::simple(@c.ImePhase::Commit, t)),
                now,
              ),
            )
          _ => ()
        }
      @ime.ImeWindowEventKind::Focus =>
        ignore(self.editor.handle_event(@ed.EditorEvent::Focus(true), now))
      @ime.ImeWindowEventKind::Blur =>
        ignore(self.editor.handle_event(@ed.EditorEvent::Blur, now))
      @ime.ImeWindowEventKind::Key =>
        if !ev.outcome.consumed {
          ignore(
            self.editor.handle_event(
              @ed.EditorEvent::Key(ev.code, @ed.KeyMods::none()),
              now,
            )
          )
        }
      @ime.ImeWindowEventKind::Destroy | @ime.ImeWindowEventKind::Unknown => ()
    }
  }
  self.refresh_candidate()
  Ok(events.length())
}

///|
fn R4EditorSession::ime_host_required(
  self : R4EditorSession,
) -> Result[@ime.ImeWindowHost, String] {
  match self.ime_host {
    Some(h) => Ok(h)
    None => Err("ime host not open")
  }
}

///|
pub fn R4EditorSession::ime_backend_name(self : R4EditorSession) -> String {
  match self.ime_host {
    Some(h) =>
      match h.actual_path() {
        @ime.ImeBackend::Tsf => "tsf"
        @ime.ImeBackend::Imm32 => "imm32"
        @ime.ImeBackend::None => "none"
      }
    None => "none"
  }
}

///|
pub fn R4EditorSession::ime_test_start(self : R4EditorSession) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_start() {
    Err(e) => return Err("ime start: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_update(
  self : R4EditorSession,
  text : String,
  cursor : Int32,
) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_update(text, cursor) {
    Err(e) => return Err("ime update: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_commit(self : R4EditorSession, text : String) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_commit(text) {
    Err(e) => return Err("ime commit: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_cancel(self : R4EditorSession) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_cancel() {
    Err(e) => return Err("ime cancel: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_key(self : R4EditorSession, code : Int32) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_key(code) {
    Err(e) => return Err("ime key: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_char(
  self : R4EditorSession,
  code : Int32,
  repeated : Bool,
) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_char_code(code, repeated) {
    Err(e) => return Err("ime char: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_focus(self : R4EditorSession) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_focus() {
    Err(e) => return Err("ime focus: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_blur(self : R4EditorSession) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_blur() {
    Err(e) => return Err("ime blur: " + e.message())
    Ok(_) => ()
  }
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_test_dpi_change(
  self : R4EditorSession,
  dpi : Int32,
) -> Result[Unit, String] {
  let h = match self.ime_host_required() {
    Err(e) => return Err(e)
    Ok(h) => h
  }
  match h.test_dpi_change(dpi) {
    Err(e) => return Err("ime dpi: " + e.message())
    Ok(_) => ()
  }
  self.dpi = dpi
  self.last_dpi = dpi
  ignore(self.pump_ime())
  Ok(())
}

///|
pub fn R4EditorSession::ime_candidate_dip(self : R4EditorSession) -> @c.Rect? {
  match self.ime_host {
    Some(h) => h.candidate_dip()
    None => None
  }
}

///|
pub fn R4EditorSession::ime_candidate_px(self : R4EditorSession) -> @c.Rect? {
  match self.ime_host {
    Some(h) => h.candidate_px(self.dpi)
    None => None
  }
}

///|
pub fn R4EditorSession::ime_candidate_updates(self : R4EditorSession) -> Int32 {
  self.candidate_updates
}

///|
pub fn R4EditorSession::ime_event_count(self : R4EditorSession) -> Int32 {
  self.ime_events
}

///|
pub fn R4EditorSession::close_ime_host(self : R4EditorSession) -> Unit {
  match self.ime_host {
    Some(h) => {
      h.close()
      self.ime_host = None
    }
    None => ()
  }
}

///|
pub fn R4EditorSession::geometry_invalidations(self : R4EditorSession) -> Int32 {
  self.geometry_invalidations
}

///|
pub fn R4EditorSession::reset_measure_calls(self : R4EditorSession) -> Unit {
  self.measure_calls.val = 0
}

///|
pub fn R4EditorSession::measure_calls(self : R4EditorSession) -> Int32 {
  self.measure_calls.val
}

///|
pub fn R4EditorSession::dispose(self : R4EditorSession) -> Unit {
  self.close_ime_host()
}

///|
pub fn R4EditorSession::line_start(self : R4EditorSession, line : Int32) -> Int32 {
  match self.buffer.line_start(line) {
    Some(v) => v
    None => -1
  }
}

///|
pub fn R4EditorSession::line_end(self : R4EditorSession, line : Int32) -> Int32 {
  match self.buffer.line_end(line) {
    Some(v) => v
    None => -1
  }
}

///|
pub fn R4EditorSession::scroll_offset(self : R4EditorSession) -> Double {
  self.editor.scroll_offset()
}
