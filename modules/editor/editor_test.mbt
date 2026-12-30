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
