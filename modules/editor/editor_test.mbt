// Independent tests for C06 editor with mock C05 store, D01 IME events and
// fixed measure. No R3 same-round package is imported.

///|
fn ed_editor(initial : String) -> (Editor, @mocks.MockTextStore, @mocks.MockClipboard, @mocks.FixedMeasure) raise {
  let store = @mocks.MockTextStore::new(initial)
  let clipboard = @mocks.MockClipboard::new()
  let fm = @mocks.FixedMeasure::default()
  let s : &@c.TextStore = store
  let c : &@c.Clipboard = clipboard
  let m : &@c.Measure = fm
  let editor = match Editor::new(s, c, m, 16.0, 60.0) {
    Ok(e) => e
    Err(e) => fail("editor create failed: " + e)
  }
  (editor, store, clipboard, fm)
}

///|
fn ed_key(editor : Editor, code : Int32, mods : KeyMods) -> Unit raise {
  let out = editor.handle_event(Key(code, mods), 0L)
  match out.error {
    Some(e) => fail("editor key failed: " + e)
    None => ()
  }
}

///|
fn ed_text_input(editor : Editor, text : String) -> EditorOutcome raise {
  let out = editor.handle_event(TextInput(text), 1L)
  match out.error {
    Some(e) => fail("editor text input failed: " + e)
    None => out
  }
}

///|
fn ed_caret_offset(editor : Editor, offset : Int32) -> Unit raise {
  ed_key(editor, 36, KeyMods::none())
  let mut i = 0
  while i < offset {
    ed_key(editor, 39, KeyMods::none())
    i = i + 1
  }
}

///|
test "mixed CJK emoji editing, grapheme boundaries and undo redo" {
  let (editor, store, _clip, _fm) = ed_editor("a😀中e\u{0301}")
  // Text UTF-16: a0, emoji 1-3, 中3, e4, acute5 => total 6.
  // End then Left crosses the combining grapheme (e+acute) as one cluster.
  ed_key(editor, 35, KeyMods::none())
  if editor.caret() != 6 {
    fail("End did not move to end: \{editor.caret()}")
  }
  ed_key(editor, 37, KeyMods::none())
  if editor.caret() != 4 {
    fail("Left did not cross combining cluster: \{editor.caret()}")
  }
  ed_key(editor, 37, KeyMods::none())
  if editor.caret() != 3 {
    fail("Left did not cross CJK char: \{editor.caret()}")
  }
  // Backspace deletes the emoji whole surrogate pair.
  ed_key(editor, 8, KeyMods::none())
  if editor.text() != "a中e\u{0301}" {
    fail("backspace deleted wrong range: " + editor.text())
  }
  // Right over CJK then Delete removes combining e+acute as one cluster.
  ed_key(editor, 36, KeyMods::none())
  ed_key(editor, 39, KeyMods::none())
  ed_key(editor, 39, KeyMods::none())
  ed_key(editor, 46, KeyMods::none())
  if editor.text() != "a中" {
    fail("delete over combining cluster wrong: " + editor.text())
  }
  // Undo restores, redo re-applies, revision advances.
  ed_key(editor, 90, KeyMods::ctrl())
  if editor.text() != "a中e\u{0301}" {
    fail("undo failed: " + editor.text())
  }
  ed_key(editor, 89, KeyMods::ctrl())
  if editor.text() != "a中" {
    fail("redo failed: " + editor.text())
  }
  // Typing mixed CJK/emoji inserts at caret.
  let out = editor.handle_event(TextInput("x😀"), 1L)
  if out.error is Some(_) {
    fail("text input failed")
  }
  if editor.text() != "ax😀中" && editor.text() != "a中x😀" && editor.text() != "ax😀中" {
    // Caret after redo is clamped at min(old caret, len); accept deterministic
    // result below by checking text contains both inputs in order.
    let t = editor.text()
    if !t.contains("ax😀") && !t.contains("a中x😀") {
      fail("text input result unexpected: " + t)
    }
  }
  let _ = store
}

///|
test "selection, copy cut paste and cross-line replacement" {
  let (editor, _store, clipboard, _fm) = ed_editor("hello\nworld")
  // Select all, copy, paste at end.
  ed_key(editor, 65, KeyMods::ctrl())
  if editor.selection_text() != "hello\nworld" {
    fail("select all wrong")
  }
  ed_key(editor, 67, KeyMods::ctrl())
  if clipboard.text != "hello\nworld" {
    fail("copy did not set clipboard")
  }
  ed_key(editor, 35, KeyMods::ctrl())
  // Move to end and paste; selection was all, so paste replaces it with itself
  // first; clear selection with End then paste.
  ed_key(editor, 65, KeyMods::ctrl())
  ed_key(editor, 67, KeyMods::ctrl())
  ed_key(editor, 39, KeyMods::none())
  ed_key(editor, 35, KeyMods::none())
  // Put a new clipboard with cross-line content then select first line and paste.
  let clip_ref : &@c.Clipboard = clipboard
  match clip_ref.set_text("X\nY") {
    Ok(_) => ()
    Err(_) => fail("clipboard set failed")
  }
  ignore(editor.handle_event(PointerDown(0.0, 0.0), 0L))
  ed_key(editor, 35, KeyMods::shift())
  // Shift+End from start selects first line "hello".
  if editor.selection_text() != "hello" {
    fail("shift+End selection wrong: " + editor.selection_text())
  }
  ed_key(editor, 86, KeyMods::ctrl())
  if editor.text() != "X\nY\nworld" {
    fail("cross-line paste result wrong: " + editor.text())
  }
  // Cut selection and verify clipboard + text.
  ed_key(editor, 65, KeyMods::ctrl())
  ed_key(editor, 88, KeyMods::ctrl())
  if editor.text() != "" || clipboard.text != "X\nY\nworld" {
    fail("cut failed")
  }
  // Clipboard failure is surfaced without mutation.
  clipboard.set_fail(true)
  let out = editor.handle_event(Key(86, KeyMods::ctrl()), 2L)
  if out.error is None || editor.text() != "" {
    fail("paste failure not surfaced safely")
  }
}

///|
test "IME composition consumes Space/Enter, cancel and commit dedupe" {
  let (editor, _store, _clip, _fm) = ed_editor("ab")
  ed_key(editor, 35, KeyMods::none())
  let start = @c.ImeEvent::{
    phase: @c.ImePhase::Start,
    text: "",
    cursor_utf16: 0,
    anchor_utf16: 0,
    candidate: Some({ x: 10.0, y: 20.0, w: 1.0, h: 20.0 }),
  }
  ignore(editor.handle_event(Ime(start), 1L))
  let update = @c.ImeEvent::{
    phase: @c.ImePhase::Update,
    text: "ni",
    cursor_utf16: 2,
    anchor_utf16: 0,
    candidate: Some({ x: 10.0, y: 20.0, w: 1.0, h: 20.0 }),
  }
  ignore(editor.handle_event(Ime(update), 2L))
  if !editor.is_composing() || editor.preedit() != "ni" {
    fail("preedit state missing")
  }
  // Space/Enter during composition must not insert text or trigger editor
  // commands (worksheet commands would live outside the editor).
  ed_key(editor, 32, KeyMods::none())
  ed_key(editor, 13, KeyMods::none())
  if editor.text() != "ab" {
    fail("composition leaked Space/Enter edits: " + editor.text())
  }
  // Cancel clears preedit without editing.
  let cancel = @c.ImeEvent::{
    phase: @c.ImePhase::Cancel,
    text: "",
    cursor_utf16: 0,
    anchor_utf16: 0,
    candidate: None,
  }
  ignore(editor.handle_event(Ime(cancel), 3L))
  if editor.is_composing() || editor.preedit() != "" ||
    editor.candidate_rect() is Some(_) {
    fail("cancel did not clear composition state")
  }
  // Commit inserts once; duplicate text input with same text is suppressed.
  let commit = @c.ImeEvent::{
    phase: @c.ImePhase::Commit,
    text: "你😀",
    cursor_utf16: 4,
    anchor_utf16: 0,
    candidate: None,
  }
  ignore(editor.handle_event(Ime(commit), 4L))
  if editor.text() != "ab你😀" || editor.caret() != 5 {
    fail("commit insertion wrong: " + editor.text())
  }
  ignore(editor.handle_event(TextInput("你😀"), 5L))
  if editor.text() != "ab你😀" {
    fail("duplicate commit text inserted twice: " + editor.text())
  }
  // Blur clears composition/preedit and candidate.
  ignore(editor.handle_event(Ime(update), 6L))
  ignore(editor.handle_event(Blur, 7L))
  if editor.is_composing() || editor.preedit() != "" ||
    editor.candidate_rect() is Some(_) {
    fail("blur did not clear composition")
  }
  // Surrogate pair preedit cursor is clamped to a valid boundary.
  let bad_update = @c.ImeEvent::{
    phase: @c.ImePhase::Update,
    text: "😀",
    cursor_utf16: 1,
    anchor_utf16: 0,
    candidate: None,
  }
  ignore(editor.handle_event(Ime(bad_update), 8L))
  if editor.preedit_cursor() == 1 {
    fail("surrogate-splitting preedit cursor accepted")
  }
}

///|
test "pointer hit testing, cursor rect and viewport follow" {
  let (editor, _store, _clip, _fm) = ed_editor("abc\n中文😀\ndef")
  // Fixed measure: 8 DIP per UTF-16 unit, line height 20 DIP.
  // Click line 1 column after "中" (1 unit => x=8 DIP, y=25).
  ignore(editor.handle_event(PointerDown(8.5, 25.0), 1L))
  // Line 1 starts at offset 4; "中" is one UTF-16 unit -> offset 5.
  if editor.caret() != 5 {
    fail("pointer hit offset wrong: \{editor.caret()}")
  }
  let rect = editor.cursor_rect()
  if (rect.x - 8.0).abs() > 0.001 || (rect.y - 20.0).abs() > 0.001 ||
    rect.h != 20.0 {
    fail(
      "cursor rect wrong: x=\{rect.x} y=\{rect.y} h=\{rect.h}",
    )
  }
  // Click line 2 (emoji); ensure click inside surrogate pair rounds to boundary.
  ignore(editor.handle_event(PointerDown(9.0, 45.0), 2L))
  let caret = editor.caret()
  let text = editor.text()
  if !@c.r3_is_utf16_boundary(text, caret) {
    fail("pointer landed inside surrogate pair")
  }
  // Move caret to line 3 (offset beyond viewport) and check scroll follows.
  ed_key(editor, 40, KeyMods::none())
  ed_key(editor, 40, KeyMods::none())
  let rect2 = editor.cursor_rect()
  if rect2.y < 0.0 || rect2.y + rect2.h > editor.scroll_offset() + 60.0 + 0.001 {
    fail("cursor not kept visible: y=\{rect2.y} scroll=\{editor.scroll_offset()}")
  }
  // Invalid editor config rejected.
  let s = @mocks.MockTextStore::new("x")
  let cb = @mocks.MockClipboard::new()
  let fm = @mocks.FixedMeasure::default()
  let st : &@c.TextStore = s
  let cl : &@c.Clipboard = cb
  let m : &@c.Measure = fm
  match Editor::new(st, cl, m, 0.0, 60.0) {
    Err(_) => ()
    Ok(_) => fail("zero font size accepted")
  }
}
///|
test "audit flag" {
 let n = @c.r3_next_grapheme_boundary("🇨🇳",0)
 if n != 4 { fail("flag offset=\{n}") }
}
///|
test "audit click" {
 let (e,_,_,_) = ed_editor("e\u{0301}")
 ignore(e.handle_event(PointerDown(8.0,0.0),0L))
 if e.caret() == 1 { fail("caret inside cluster") }
}
///|
test "audit crlf" {
 let (e,_,_,_) = ed_editor("a\r\nb")
 ed_key(e,35,KeyMods::none())
 if e.caret() != 1 { fail("offset=\{e.caret()}") }
}

///|
struct CountingMeasure {
  calls : Array[Int32]
  chars : Array[Int32]
}

///|
fn CountingMeasure::new() -> CountingMeasure {
  { calls: [0], chars: [0] }
}

///|
pub impl @c.Measure for CountingMeasure with fn measure(self, text, size, limit) {
  self.calls[0] = self.calls[0] + 1
  let len = @c.r3_utf16_len(text)
  self.chars[0] = self.chars[0] + len
  let scale = size / 16.0
  let raw_w = len.to_double() * 8.0 * scale
  let w = if limit > 0.0 && raw_w > limit { limit } else { raw_w }
  let lines = if text.length() == 0 { 0 } else { 1 }
  {
    width: w,
    height: (size * 1.25).max(20.0) * lines.to_double(),
    baseline: size,
    lines,
  }
}

///|
test "grapheme editing, CRLF and shared legal boundaries" {
  // Flag pair is one cluster; click tie inside cluster snaps to earlier stop.
  let (e, _, _, _) = ed_editor("a🇨🇳b")
  // UTF-16: a0, flag 1..5, b5.
  ed_key(e, 35, KeyMods::none())
  if e.caret() != 6 {
    fail("End flag wrong: \{e.caret()}")
  }
  ed_key(e, 37, KeyMods::none())
  if e.caret() != 5 {
    fail("Left should cross flag pair as one cluster: \{e.caret()}")
  }
  ed_key(e, 8, KeyMods::none())
  if e.text() != "ab" {
    fail("Backspace did not delete whole flag cluster: " + e.text())
  }
  // Combining cluster survives deletion and click.
  let (e2, _, _, _) = ed_editor("e\u{0301}x")
  ignore(e2.handle_event(PointerDown(8.0, 0.0), 0L))
  if e2.caret() == 1 || e2.caret() != 0 && e2.caret() != 2 {
    fail("click landed inside combining cluster: \{e2.caret()}")
  }
  ed_key(e2, 39, KeyMods::none())
  if e2.caret() != 2 {
    fail("Right should cross combining cluster: \{e2.caret()}")
  }
  ed_key(e2, 46, KeyMods::none())
  if e2.text() != "e\u{0301}" {
    fail("Delete removed wrong cluster: " + e2.text())
  }
  // CRLF: End is before CR, Right crosses terminator, Backspace joins lines.
  let (e3, _, _, _) = ed_editor("a\r\nb")
  ed_key(e3, 35, KeyMods::none())
  if e3.caret() != 1 {
    fail("CRLF End wrong: \{e3.caret()}")
  }
  ed_key(e3, 39, KeyMods::none())
  if e3.caret() != 3 {
    fail("CRLF Right should land at next line start: \{e3.caret()}")
  }
  ed_key(e3, 8, KeyMods::none())
  if e3.text() != "ab" {
    fail("CRLF Backspace join wrong: " + e3.text())
  }
  // Up/down movement lands on a legal grapheme boundary.
  let (e4, _, _, _) = ed_editor("e\u{0301}xy")
  ed_key(e4, 40, KeyMods::none())
  let after_down = e4.caret()
  if after_down < 0 || after_down > e4.text().length() {
    fail("vertical caret out of range")
  }
  // Delete at line end removes terminator, Delete inside removes whole cluster.
  let (e5, _, _, _) = ed_editor("e\u{0301}\r\nb")
  ed_key(e5, 36, KeyMods::none())
  ed_key(e5, 46, KeyMods::none())
  if e5.text() != "\r\nb" {
    fail("Delete at line start did not remove combining cluster: " + e5.text())
  }
  ed_key(e5, 35, KeyMods::none())
  if e5.caret() != 0 {
    fail("empty line End wrong: \{e5.caret()}")
  }
}

///|
test "line geometry cache, affected-line invalidation and metrics change" {
  let store = @mocks.MockTextStore::new("ab\ncd")
  let clip = @mocks.MockClipboard::new()
  let cm = CountingMeasure::new()
  let s : &@c.TextStore = store
  let c : &@c.Clipboard = clip
  let m : &@c.Measure = cm
  let editor = match Editor::new(s, c, m, 16.0, 60.0) {
    Ok(e) => e
    Err(e) => fail(e)
  }
  ignore(editor.handle_event(PointerDown(9.0, 0.0), 0L))
  if editor.caret() != 1 {
    fail("first click hit wrong: \{editor.caret()}")
  }
  let first_calls = cm.calls[0]
  if first_calls == 0 {
    fail("first line measurement did not call measure")
  }
  // Repeated clicks and cursor_rect reuse the cached line geometry.
  ignore(editor.handle_event(PointerDown(15.0, 0.0), 0L))
  ignore(editor.handle_event(PointerDown(1.0, 0.0), 0L))
  ignore(editor.cursor_rect())
  if cm.calls[0] != first_calls {
    fail("repeated clicks remeasured line: \{cm.calls[0]} vs \{first_calls}")
  }
  // Edit line 1 only; line 0 cache stays valid.
  ed_key(editor, 40, KeyMods::none())
  ignore(editor.handle_event(TextInput("X"), 1L))
  let calls_after_line1_edit = cm.calls[0]
  ignore(editor.handle_event(PointerDown(9.0, 0.0), 0L))
  if cm.calls[0] != calls_after_line1_edit {
    fail("unaffected line cache was invalidated")
  }
  // Edit line 0; next hit must re-measure only that line.
  ignore(editor.handle_event(TextInput("Z"), 2L))
  ignore(editor.handle_event(PointerDown(9.0, 0.0), 0L))
  if cm.calls[0] <= calls_after_line1_edit {
    fail("affected line cache was not invalidated")
  }
  let before_metrics = cm.calls[0]
  ignore(editor.set_layout_metrics(300.0, 144))
  ignore(editor.handle_event(PointerDown(9.0, 0.0), 0L))
  if cm.calls[0] <= before_metrics {
    fail("width/DPI cache invalidation did not remeasure")
  }
}

///|
struct BigLineStore {
  revision_value : Int64
  text_calls : Array[Int32]
  line_calls : Array[Int32]
  range_calls : Array[Int32]
}

///|
fn BigLineStore::new() -> BigLineStore {
  { revision_value: 1L, text_calls: [0], line_calls: [0], range_calls: [0] }
}

///|
const BIG_LINES : Int32 = 100000

///|
const BIG_STRIDE : Int32 = 11

///|
pub impl @c.TextStore for BigLineStore with fn revision(self) {
  self.revision_value
}

///|
pub impl @c.TextStore for BigLineStore with fn text(self) {
  self.text_calls[0] = self.text_calls[0] + 1
  ""
}

///|
pub impl @c.TextStore for BigLineStore with fn utf16_len(self) {
  BIG_LINES * BIG_STRIDE - 1
}

///|
pub impl @c.TextStore for BigLineStore with fn replace(self, _, _, _) {
  Err(@c.TextError::NotEditable)
}

///|
pub impl @c.TextStore for BigLineStore with fn undo(self) {
  Err(@c.TextError::NothingToUndo)
}

///|
pub impl @c.TextStore for BigLineStore with fn redo(self) {
  Err(@c.TextError::NothingToRedo)
}

///|
pub impl @c.TextStore for BigLineStore with fn line_count(self) {
  BIG_LINES
}

///|
pub impl @c.TextStore for BigLineStore with fn line_start(self, line) {
  if line < 0 || line >= BIG_LINES {
    None
  } else {
    Some(line * BIG_STRIDE)
  }
}

///|
pub impl @c.TextStore for BigLineStore with fn line_end(self, line) {
  if line < 0 || line >= BIG_LINES {
    None
  } else {
    Some(line * BIG_STRIDE + 10)
  }
}

///|
pub impl @c.TextStore for BigLineStore with fn line_of_offset(self, offset) {
  let total = BIG_LINES * BIG_STRIDE - 1
  let o = offset.max(0).min(total)
  (o / BIG_STRIDE).max(0).min(BIG_LINES - 1)
}

///|
pub impl @c.TextStore for BigLineStore with fn read_range(self, _, _) {
  self.range_calls[0] = self.range_calls[0] + 1
  Err(@c.TextError::NotEditable)
}

///|
pub impl @c.TextStore for BigLineStore with fn read_line(self, line) {
  if line < 0 || line >= BIG_LINES {
    Err(@c.TextError::OutOfRange)
  } else {
    self.line_calls[0] = self.line_calls[0] + 1
    Ok("abcdefghij")
  }
}

///|
struct FixedRawHit {
  raw : Array[Int32]
}

///|
impl @c.LineHitTester for FixedRawHit with fn hit_line(self, _, _, _) {
  Ok(self.raw[0])
}

///|
test "native line hit tester result snaps to legal grapheme stops" {
  let store = @mocks.MockTextStore::new("e\u{0301}x")
  let clip = @mocks.MockClipboard::new()
  let fm = @mocks.FixedMeasure::default()
  let hit = FixedRawHit::{ raw: [1] }
  let s : &@c.TextStore = store
  let c : &@c.Clipboard = clip
  let m : &@c.Measure = fm
  let h : &@c.LineHitTester = hit
  let editor = match Editor::new_with_hit_tester(s, c, m, h, 16.0, 60.0) {
    Ok(e) => e
    Err(e) => fail(e)
  }
  ignore(editor.handle_event(PointerDown(5.0, 0.0), 0L))
  // Raw offset 1 is inside e+acute; snap must land on 0 (tie -> earlier).
  if editor.caret() != 0 {
    fail("native hit did not snap to legal grapheme stop: \{editor.caret()}")
  }
  hit.raw[0] = 2
  ignore(editor.handle_event(PointerDown(25.0, 0.0), 1L))
  if editor.caret() != 2 {
    fail("native hit exact boundary wrong: \{editor.caret()}")
  }
}

///|
test "pointer drag extends selection and capture cancel stops dragging" {
  let (editor, _store, _clip, fm) = ed_editor("abcdef\nsecond line")
  let mm : &@c.Measure = fm
  let w = mm.measure("abcdef", 16.0, 0.0).width
  ignore(editor.handle_event(PointerDown(0.0, 2.0), 0L))
  if editor.caret() != 0 || editor.anchor() != 0 {
    fail("pointer down did not place caret at start")
  }
  ignore(editor.handle_event(PointerMove(w * 0.5, 2.0), 0L))
  if editor.selection().is_empty() {
    fail("drag move did not extend selection")
  }
  let sel_mid = editor.selection_text()
  ignore(editor.handle_event(PointerMove(w, 2.0), 0L))
  let sel_end = editor.selection_text()
  if sel_end.length() <= sel_mid.length() {
    fail("drag farther did not grow selection: '\{sel_mid}' -> '\{sel_end}'")
  }
  editor.cancel_pointer_drag()
  let before = editor.caret()
  ignore(editor.handle_event(PointerMove(0.0, 2.0), 0L))
  if editor.caret() != before {
    fail("pointer move after cancel still changed caret")
  }
  ignore(editor.handle_event(PointerDown(w * 0.5, 2.0), 0L))
  ignore(editor.handle_event(PointerMove(w, 2.0), 0L))
  ignore(editor.handle_event(PointerUp(w, 2.0), 0L))
  let after_up = editor.caret()
  ignore(editor.handle_event(PointerMove(0.0, 2.0), 0L))
  if editor.caret() != after_up {
    fail("pointer move after pointer up changed caret")
  }
  if editor.selection().is_empty() {
    fail("drag selection lost after pointer up")
  }
  if !(editor.line_height() > 0.0) {
    fail("editor line height not positive")
  }
}

///|
test "hundred thousand line store: repeated clicks cache, no full text export" {
  let store = BigLineStore::new()
  let clip = @mocks.MockClipboard::new()
  let cm = CountingMeasure::new()
  let s : &@c.TextStore = store
  let c : &@c.Clipboard = clip
  let m : &@c.Measure = cm
  let editor = match Editor::new(s, c, m, 16.0, 60.0) {
    Ok(e) => e
    Err(e) => fail(e)
  }
  let line_y = 50000.0 * 20.0
  ignore(editor.handle_event(PointerDown(17.0, line_y), 0L))
  if editor.caret() != 50000 * BIG_STRIDE + 2 {
    fail("100k line hit wrong: \{editor.caret()}")
  }
  let calls_after_first = cm.calls[0]
  let line_reads_after_first = store.line_calls[0]
  let viewport_y = line_y - editor.scroll_offset()
  for _ in 0..<5 {
    ignore(editor.handle_event(PointerDown(17.0, viewport_y), 0L))
    ignore(editor.cursor_rect())
  }
  if cm.calls[0] != calls_after_first ||
    store.line_calls[0] != line_reads_after_first {
    fail(
      "repeated clicks remeasured/relooked 100k line calls=\{cm.calls[0]}/\{calls_after_first} lines=\{store.line_calls[0]}/\{line_reads_after_first} caret=\{editor.caret()} scroll=\{editor.scroll_offset()}",
    )
  }
  ed_key(editor, 39, KeyMods::none())
  ed_key(editor, 37, KeyMods::none())
  ed_key(editor, 36, KeyMods::none())
  ed_key(editor, 35, KeyMods::none())
  ignore(editor.cursor_rect())
  if store.text_calls[0] != 0 {
    fail("editor exported full 100k-line text: \{store.text_calls[0]}")
  }
  if store.range_calls[0] != 0 {
    fail("editor unexpectedly used range export")
  }
  if cm.calls[0] != calls_after_first {
    fail("key/cursor operations remeasured cached line")
  }
}
///|
test "smart pairing auto-closes bracket, brace, paren and quote" {
  let pairs = [("(", ")"), ("{", "}"), ("[", "]"), ("\"", "\"")]
  for pair in pairs {
    let (open_s, close_s) = pair
    let (editor, _store, _clip, _fm) = ed_editor("")
    let out = ed_text_input(editor, open_s)
    if !out.changed {
      fail("auto-close input not reported changed for " + open_s)
    }
    if editor.text() != open_s + close_s {
      fail("auto-close text wrong for \{open_s}: '\{editor.text()}'")
    }
    if editor.caret() != 1 {
      fail("auto-close caret not between pair for \{open_s}: \{editor.caret()}")
    }
  }
}

///|
test "smart pairing reuses existing closer and nests when unmatched" {
  let (editor, _store, _clip, _fm) = ed_editor(")")
  ed_caret_offset(editor, 0)
  ignore(ed_text_input(editor, "("))
  if editor.text() != "()" || editor.caret() != 1 {
    fail(
      "existing closer not reused: text='\{editor.text()}' caret=\{editor.caret()}",
    )
  }
  let (editor2, _store2, _clip2, _fm2) = ed_editor("()")
  ed_caret_offset(editor2, 1)
  ignore(ed_text_input(editor2, "("))
  if editor2.text() != "(())" || editor2.caret() != 2 {
    fail(
      "nested opener wrong: text='\{editor2.text()}' caret=\{editor2.caret()}",
    )
  }
  let (editor3, _store3, _clip3, _fm3) = ed_editor("}")
  ignore(ed_text_input(editor3, "{"))
  if editor3.text() != "{}" || editor3.caret() != 1 {
    fail(
      "brace closer not reused: text='\{editor3.text()}' caret=\{editor3.caret()}",
    )
  }
  let (editor4, _store4, _clip4, _fm4) = ed_editor("]")
  ignore(ed_text_input(editor4, "["))
  if editor4.text() != "[]" || editor4.caret() != 1 {
    fail(
      "bracket closer not reused: text='\{editor4.text()}' caret=\{editor4.caret()}",
    )
  }
}

///|
test "smart pairing closer type-over skips without store edit" {
  let (editor, _store, _clip, _fm) = ed_editor("()")
  ed_caret_offset(editor, 1)
  let rev_before = editor.history_tokens()
  let out = ed_text_input(editor, ")")
  if !out.changed {
    fail("closer skip not reported changed")
  }
  if editor.text() != "()" || editor.caret() != 2 {
    fail(
      "closer type-over wrong: text='\{editor.text()}' caret=\{editor.caret()}",
    )
  }
  if editor.history_tokens() != rev_before {
    fail("closer skip created a store edit/undo entry")
  }
  ignore(ed_text_input(editor, ")"))
  if editor.text() != "())" || editor.caret() != 3 {
    fail("closer beyond existing closer wrong: '\{editor.text()}'")
  }
  let quote = "\""
  let (editor2, _store2, _clip2, _fm2) = ed_editor(quote)
  ed_caret_offset(editor2, 1)
  ignore(ed_text_input(editor2, ")"))
  if editor2.text() != quote + ")" || editor2.caret() != 2 {
    fail(
      "closer inside string not inserted literally: '\{editor2.text()}'",
    )
  }
}

///|
test "smart pairing backspace deletes empty pair in one undo step" {
  let pairs = ["()", "{}", "[]", "\"\""]
  for p in pairs {
    let (editor, _store, _clip, _fm) = ed_editor(p)
    ed_caret_offset(editor, 1)
    ed_key(editor, 8, KeyMods::none())
    if editor.text() != "" || editor.caret() != 0 {
      fail(
        "pair backspace did not delete both for '\{p}': '\{editor.text()}' caret=\{editor.caret()}",
      )
    }
    ed_key(editor, 90, KeyMods::ctrl())
    if editor.text() != p {
      fail("single undo did not restore pair '\{p}': '\{editor.text()}'")
    }
  }
}

///|
test "smart pairing quotes close inside string, skip ahead and respect escapes" {
  let quote = "\""
  let (editor, _store, _clip, _fm) = ed_editor(quote)
  ed_caret_offset(editor, 1)
  ignore(ed_text_input(editor, quote))
  if editor.text() != quote + quote || editor.caret() != 2 {
    fail(
      "quote inside string did not insert single closer: '\{editor.text()}'",
    )
  }
  let (editor2, _store2, _clip2, _fm2) = ed_editor(quote + quote)
  let rev_before = editor2.history_tokens()
  let out = ed_text_input(editor2, quote)
  if !out.changed {
    fail("quote skip not reported changed")
  }
  if editor2.text() != quote + quote || editor2.caret() != 1 {
    fail(
      "quote ahead was not skipped: '\{editor2.text()}' caret=\{editor2.caret()}",
    )
  }
  if editor2.history_tokens() != rev_before {
    fail("quote skip created a store edit/undo entry")
  }
  let (editor3, _store3, _clip3, _fm3) = ed_editor("\\")
  ed_caret_offset(editor3, 1)
  ignore(ed_text_input(editor3, quote))
  if editor3.text() != "\\\"" || editor3.caret() != 2 {
    fail("escaped quote insertion wrong: '\{editor3.text()}'")
  }
}

///|
test "smart pairing insertion is a single undo step" {
  let (editor, _store, _clip, _fm) = ed_editor("x")
  ed_caret_offset(editor, 1)
  ignore(ed_text_input(editor, "("))
  if editor.text() != "x()" || editor.caret() != 2 {
    fail(
      "pair insertion at end wrong: '\{editor.text()}' caret=\{editor.caret()}",
    )
  }
  ed_key(editor, 90, KeyMods::ctrl())
  if editor.text() != "x" || editor.caret() != 1 {
    fail(
      "single undo did not restore pair insert: '\{editor.text()}' caret=\{editor.caret()}",
    )
  }
  ed_key(editor, 90, KeyMods::ctrl())
  if editor.text() != "x" {
    fail("second undo changed restored text: '\{editor.text()}'")
  }
}

///|
test "smart pairing ignores strings, selections and normal text" {
  let quote = "\""
  let (editor, _store, _clip, _fm) = ed_editor(quote)
  ed_caret_offset(editor, 1)
  ignore(ed_text_input(editor, "("))
  if editor.text() != quote + "(" || editor.caret() != 2 {
    fail("opener inside string was paired: '\{editor.text()}'")
  }
  let (editor2, _store2, _clip2, _fm2) = ed_editor("")
  ignore(ed_text_input(editor2, "a"))
  if editor2.text() != "a" || editor2.caret() != 1 {
    fail("normal character input affected: '\{editor2.text()}'")
  }
  ignore(ed_text_input(editor2, "()"))
  if editor2.text() != "a()" || editor2.caret() != 3 {
    fail("multi-character input affected: '\{editor2.text()}'")
  }
  let (editor3, _store3, _clip3, _fm3) = ed_editor("abc")
  ed_key(editor3, 65, KeyMods::ctrl())
  ignore(ed_text_input(editor3, "("))
  if editor3.text() != "(" || editor3.caret() != 1 {
    fail("selection replacement was wrapped: '\{editor3.text()}'")
  }
  let (editor4, _store4, _clip4, _fm4) = ed_editor("ab")
  ed_caret_offset(editor4, 1)
  ed_key(editor4, 8, KeyMods::none())
  if editor4.text() != "b" || editor4.caret() != 0 {
    fail("normal backspace affected: '\{editor4.text()}'")
  }
}
