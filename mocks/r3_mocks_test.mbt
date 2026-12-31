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

///|
test "grapheme single-pass flags 1..6, ZWJ, modifiers, CRLF and traversal" {
  let ri = "🇨"
  for n in 1..=6 {
    let mut s = ""
    for _ in 0..<n {
      s += ri
    }
    let total = n * 2
    let expected : Array[Int32] = [0]
    let mut p = 4
    while p < total {
      expected.push(p)
      p = p + 4
    }
    if expected[expected.length() - 1] != total {
      expected.push(total)
    }
    let got = @c.r3_grapheme_boundaries(s)
    if got != expected {
      fail("RI n=\{n} boundaries=\{got} expected=\{expected}")
    }
    if @c.r3_next_grapheme_boundary(s, 0) != (if total >= 4 { 4 } else { total }) {
      fail("RI n=\{n} next from 0 wrong")
    }
    let prev_expected = 4 * ((n - 1) / 2)
    if @c.r3_prev_grapheme_boundary(s, total) != prev_expected {
      fail("RI n=\{n} prev from end wrong")
    }
    // Forward/backward traversal visits the same boundaries.
    let forward : Array[Int32] = [0]
    let mut cur = 0
    while cur < total {
      cur = @c.r3_next_grapheme_boundary(s, cur)
      forward.push(cur)
    }
    let back : Array[Int32] = []
    cur = total
    while cur > 0 {
      back.push(cur)
      cur = @c.r3_prev_grapheme_boundary(s, cur)
    }
    back.push(0)
    back.rev_inplace()
    if forward != back || forward != got {
      fail("RI n=\{n} forward/backward mismatch")
    }
  }
  let family = "👨‍👩‍👧‍👦"
  if @c.r3_grapheme_boundaries(family) != [0, @c.r3_utf16_len(family)] {
    fail("ZWJ family should be one cluster")
  }
  let thumb = "👍🏽"
  if @c.r3_grapheme_boundaries(thumb) != [0, @c.r3_utf16_len(thumb)] {
    fail("skin tone modifier should stay with base")
  }
  let heart = "❤️"
  if @c.r3_grapheme_boundaries(heart) != [0, @c.r3_utf16_len(heart)] {
    fail("variation selector should stay with base")
  }
  let crlf = "a\r\nb"
  if @c.r3_grapheme_boundaries(crlf) != [0, 1, 3, 4] {
    fail("CRLF boundaries wrong")
  }
  if @c.r3_next_grapheme_boundary(crlf, 1) != 3 ||
    @c.r3_prev_grapheme_boundary(crlf, 3) != 1 {
    fail("CRLF traversal wrong")
  }
  // Long string remains a single O(n) scan with paired boundaries.
  let mut long = ""
  for _ in 0..<5000 {
    long += ri
  }
  let lb = @c.r3_grapheme_boundaries(long)
  if lb.length() != 2501 || lb[0] != 0 || lb[2500] != 10000 {
    fail("long RI boundaries wrong: len=\{lb.length()}")
  }
}

///|
test "non-monotonic line geometry does not assume sorted x" {
  let geom : @c.LineGeometry = {
    line: 0,
    start_utf16: 0,
    end_utf16: 3,
    offsets: [0, 1, 2, 3],
    xs: [0.0, 20.0, 5.0, 25.0],
    width: 25.0,
    height: 20.0,
    baseline: 16.0,
    monotonic: false,
  }
  if @c.r3_hit_line_geometry(geom, 6.0) != 2 {
    fail("non-monotonic nearest stop wrong at x=6")
  }
  if @c.r3_hit_line_geometry(geom, 12.5) != 1 {
    fail("non-monotonic tie should pick earlier stop")
  }
  if @c.r3_hit_line_geometry(geom, 13.0) != 1 {
    fail("non-monotonic nearest stop wrong at x=13")
  }
}

///|
test "line geometry stops, tie-break and mock line range reads" {
  let fm = FixedMeasure::default()
  let m : &@c.Measure = fm
  let g1 = @c.r3_measure_line_geometry(0, 0, 2, "e\u{0301}", m, 16.0)
  if g1.offsets != [0, 2] || g1.xs.length() != 2 || !g1.monotonic {
    fail("combining line geometry wrong")
  }
  // x=8 is equidistant; earlier stop wins.
  if @c.r3_hit_line_geometry(g1, 8.0) != 0 {
    fail("tie should pick earlier grapheme stop")
  }
  if @c.r3_hit_line_geometry(g1, 9.0) != 2 {
    fail("nearest stop after midpoint wrong")
  }
  let g2 = @c.r3_measure_line_geometry(0, 0, 2, "ab", m, 16.0)
  if g2.offsets != [0, 1, 2] || g2.xs != [0.0, 8.0, 16.0] {
    fail("fixed line stops wrong")
  }
  if @c.r3_hit_line_geometry(g2, 4.0) != 0 ||
    @c.r3_hit_line_geometry(g2, 12.0) != 1 {
    fail("tie/near hit wrong")
  }
  let store = MockTextStore::new("a\r\nb\rc\nd")
  let s : &@c.TextStore = store
  if s.line_count() != 4 || s.line_of_offset(2) != 0 || s.line_of_offset(3) != 1 {
    fail("mock line index wrong")
  }
  let expected_starts = [0, 3, 5, 7]
  let expected_ends = [1, 4, 6, 8]
  for line in 0..<4 {
    if s.line_start(line) != Some(expected_starts[line]) ||
      s.line_end(line) != Some(expected_ends[line]) {
      fail("mock line bounds wrong at \{line}")
    }
    match s.read_line(line) {
      Ok(t) =>
        if @c.r3_utf16_len(t) != expected_ends[line] - expected_starts[line] {
          fail("mock read_line wrong at \{line}")
        }
      Err(_) => fail("mock read_line failed")
    }
  }
  match s.read_range(0, 4) {
    Ok(t) =>
      if t != "a\r\nb" {
        fail("mock read_range wrong: \{t}")
      }
    Err(_) => fail("mock read_range failed")
  }
  match s.read_range(0, 99) {
    Err(@c.TextError::OutOfRange) => ()
    _ => fail("mock read_range out of range accepted")
  }
  match s.read_line(9) {
    Err(@c.TextError::OutOfRange) => ()
    _ => fail("mock read_line out of range accepted")
  }
  if store.text_reads() != 0 || store.line_reads() != 4 || store.range_reads() != 1 {
    fail("mock read counters wrong")
  }
}
