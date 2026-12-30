// Contract tests for the shared mocks: normal, boundary and failure paths.
// Every consumer package runs against these mock providers first.

///|
test "mock text store contract normal, boundary and failure" {
  let s = MockTextStore::new("a😀中")
  let store : &@c.TextStore = s
  if store.revision() != 1L || store.utf16_len() != 4 {
    fail("initial mock store metadata wrong")
  }
  // Replace the emoji by UTF-16 range [1, 3).
  match store.replace(1, 3, "b") {
    Ok(ch) =>
      if ch.start_utf16 != 1 || ch.end_utf16 != 3 || ch.removed_utf16 != 2 ||
        ch.inserted_utf16 != 1 || ch.new_caret() != 2 {
        fail("text change metadata wrong")
      }
    Err(_) => fail("valid replace failed")
  }
  if store.text() != "ab中" {
    fail("replace result wrong: " + store.text())
  }
  let s2 = MockTextStore::new("😀")
  let t : &@c.TextStore = s2
  match t.replace(1, 2, "x") {
    Err(@c.TextError::SurrogateBoundary) => ()
    Err(_) => fail("wrong error for surrogate boundary")
    Ok(_) => fail("surrogate-splitting replace accepted")
  }
  match t.replace(0, 5, "x") {
    Err(@c.TextError::OutOfRange) => ()
    Err(_) => fail("wrong error for out-of-range replace")
    Ok(_) => fail("out-of-range replace accepted")
  }
  s2.set_fail_next(true)
  match t.replace(0, 0, "y") {
    Err(@c.TextError::NotEditable) => ()
    Err(_) => fail("wrong injected text failure")
    Ok(_) => fail("injected failure ignored")
  }
  // Undo/redo roundtrip.
  match store.undo() {
    Ok(_) => ()
    Err(_) => fail("undo failed")
  }
  if store.text() != "a😀中" {
    fail("undo did not restore original text")
  }
  match store.redo() {
    Ok(_) => ()
    Err(_) => fail("redo failed")
  }
  if store.text() != "ab中" {
    fail("redo did not restore edited text")
  }
}

///|
test "mock clipboard and theme contract" {
  let cb = MockClipboard::new()
  let clip : &@c.Clipboard = cb
  match clip.get_text() {
    Ok(t) =>
      if t != "" {
        fail("empty mock clipboard")
      }
    Err(_) => fail("empty mock clipboard read failed")
  }
  match clip.set_text("中文😀") {
    Ok(_) => ()
    Err(_) => fail("mock clipboard set failed")
  }
  match clip.get_text() {
    Ok(t) =>
      if t != "中文😀" {
        fail("clipboard roundtrip mismatch")
      }
    Err(_) => fail("mock clipboard get failed")
  }
  cb.set_fail(true)
  match clip.set_text("x") {
    Err(_) => ()
    Ok(_) => fail("clipboard failure not surfaced")
  }
  let light = mock_theme(false)
  let dark = mock_theme(true)
  if light.dark || !dark.dark || light.font_size != 16.0 || dark.font_size != 16.0 {
    fail("theme mock mismatch")
  }
  if light.primary == dark.primary {
    fail("light/dark primary colors should differ")
  }
  let fm = FixedMeasure::default()
  let measure : &@c.Measure = fm
  let layout = measure.measure("😀", 16.0, 0.0)
  if layout.width != 16.0 || layout.height < 20.0 {
    fail("fixed measure mismatch: \{layout.width}x\{layout.height}")
  }
}

///|
test "contract text utilities cover utf16 and grapheme boundaries" {
  let s = "a😀中"
  if @c.r3_utf16_len(s) != 4 || @c.r3_codepoint_count(s) != 3 {
    fail("length helpers mismatch")
  }
  if @c.r3_is_utf16_boundary(s, 2) {
    fail("offset inside surrogate pair reported as boundary")
  }
  match @c.r3_slice_utf16(s, 1, 3) {
    Some(t) =>
      if t != "😀" {
        fail("utf16 slice mismatch")
      }
    None => fail("valid surrogate slice failed")
  }
  if @c.r3_slice_utf16(s, 2, 4) is Some(_) {
    fail("splitting surrogate pair was accepted")
  }
  let combining = "e\u{0301}x"
  if @c.r3_next_grapheme_boundary(combining, 0) != 2 ||
    @c.r3_prev_grapheme_boundary(combining, 2) != 0 {
    fail("combining mark grapheme boundary wrong")
  }
  if !(@c.r3_positive_finite(48.0, "step") is Ok(_)) ||
    @c.r3_positive_finite(0.0, "step") is Ok(_) ||
    @c.r3_positive_finite(-1.0, "step") is Ok(_) {
    fail("positive finite validation wrong")
  }
  let nan_val : Double = 0.0 / 0.0
  if @c.r3_positive_finite(nan_val, "step") is Ok(_) {
    fail("non-finite value accepted")
  }
}
