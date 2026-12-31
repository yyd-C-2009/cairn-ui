///|
fn repeat_text(s : String, n : Int32) -> String {
  let mut out = ""
  let mut i = 0
  while i < n {
    out = out + s
    i = i + 1
  }
  out
}

///|
fn check(cond : Bool, message : String) -> Unit raise {
  if !cond {
    fail(message)
  }
}

///|
fn check_close(
  a : Double,
  b : Double,
  tol : Double,
  label : String,
) -> Unit raise {
  let d = if a >= b { a - b } else { b - a }
  if !(d <= tol) {
    fail("\{label}: \{a} not within \{tol} of \{b}")
  }
}

///|
fn[T] is_err(r : Result[T, String]) -> Bool {
  match r {
    Ok(_) => false
    Err(_) => true
  }
}

///|
fn new_engine() -> @directwrite.TextEngine raise {
  match @directwrite.TextEngine::new() {
    Ok(engine) => engine
    Err(message) => {
      fail("TextEngine::new failed: " + message)
      abort("unreachable")
    }
  }
}

///|
fn expect_measure(
  engine : @directwrite.TextEngine,
  text : String,
  size : Double,
  limit : Double,
) -> @c.TextLayout raise {
  match engine.try_measure(text, size, limit) {
    Ok(layout) => layout
    Err(message) => {
      fail("try_measure failed: " + message)
      abort("unreachable")
    }
  }
}

///|
fn measure_via_contract(
  m : &@c.Measure,
  text : String,
  size : Double,
  limit : Double,
) -> @c.TextLayout {
  m.measure(text, size, limit)
}

///|
test "native DirectWrite HitTestPoint, HitTestTextPosition and HitTestTextRange" {
  let engine = new_engine()
  // ASCII hit testing lands on the expected UTF-16 positions.
  let ascii = expect_measure(engine, "abc", 16.0, 0.0)
  let at_start = match engine.hit_test_point("abc", 16.0, 0.0, 0.0, 8.0) {
    Ok(h) => h
    Err(e) => fail("hit_test_point failed: " + e)
  }
  check(at_start.is_inside, "point at origin should be inside text")
  check(
    at_start.text_position == 0,
    "point at origin should hit position 0, got \{at_start.text_position}",
  )
  let at_end = match engine.hit_test_point("abc", 16.0, 0.0, ascii.width + 20.0, 8.0) {
    Ok(h) => h
    Err(e) => fail("hit_test_point end failed: " + e)
  }
  check(!at_end.is_inside, "far right point should be outside text")
  check(
    at_end.text_position + at_end.length >= 3,
    "far right point should clamp to end: pos=\{at_end.text_position} len=\{at_end.length}",
  )
  // Combining mark cluster e+◌́ must not be split by HitTestPoint.
  let combining = "e\u{301}x"
  let e_cluster = expect_measure(engine, "e\u{301}", 16.0, 0.0)
  let mid = match
    engine.hit_test_point(combining, 16.0, 0.0, e_cluster.width * 0.5, 8.0) {
    Ok(h) => h
    Err(e) => fail("hit_test_point combining failed: " + e)
  }
  check(
    mid.text_position == 0 || (mid.text_position == 0 && mid.length == 2),
    "combining cluster split: pos=\{mid.text_position} len=\{mid.length}",
  )
  // Emoji surrogate pair: position after the emoji must be UTF-16 offset 2.
  let emoji = "a😀b"
  let a_w = expect_measure(engine, "a", 16.0, 0.0).width
  let emoji_w = expect_measure(engine, "😀", 16.0, 0.0).width
  let after_emoji = match
    engine.hit_test_point(emoji, 16.0, 0.0, a_w + emoji_w + 2.0, 8.0) {
    Ok(h) => h
    Err(e) => fail("hit_test_point emoji failed: " + e)
  }
  check(
    after_emoji.text_position >= 3,
    "emoji hit position should be after surrogate pair: \{after_emoji.text_position}",
  )
  // CJK hit lands inside the first or second glyph.
  let cjk = expect_measure(engine, "中文", 16.0, 0.0)
  let cjk_hit = match engine.hit_test_point("中文", 16.0, 0.0, cjk.width * 0.75, 8.0) {
    Ok(h) => h
    Err(e) => fail("hit_test_point cjk failed: " + e)
  }
  check(
    cjk_hit.text_position == 1 || cjk_hit.text_position == 0,
    "CJK hit position wrong: \{cjk_hit.text_position}",
  )
  // HitTestTextPosition returns caret coordinates consistent with metrics.
  let caret0 = match engine.hit_test_text_position("abc", 16.0, 0.0, 0, false) {
    Ok(h) => h
    Err(e) => fail("hit_test_text_position failed: " + e)
  }
  let caret3 = match engine.hit_test_text_position("abc", 16.0, 0.0, 3, false) {
    Ok(h) => h
    Err(e) => fail("hit_test_text_position end failed: " + e)
  }
  check_close(caret0.point_x, 0.0, 0.5, "caret at 0 x")
  check(
    caret3.point_x > caret0.point_x,
    "caret at end should be to the right of caret 0",
  )
  check(
    caret0.point_y >= 0.0 && caret0.rect.h > 0.0,
    "caret geometry missing",
  )
  // HitTestTextRange returns multiple line rectangles when wrapped.
  let wrapped = "alpha beta gamma delta epsilon"
  let range = match engine.hit_test_text_range(wrapped, 16.0, 70.0, 0, 30, 0.0, 0.0) {
    Ok(r) => r
    Err(e) => fail("hit_test_text_range failed: " + e)
  }
  check(range.rects.length() >= 2, "wrapped range should span at least two lines")
  check(
    range.actual_count == range.rects.length(),
    "range count mismatch: actual=\{range.actual_count} rects=\{range.rects.length()}",
  )
  check(
    range.text_lengths[0] > 0 && range.text_positions[0] == 0,
    "range first segment metadata wrong",
  )
  // Empty text hit test is safe and returns zero.
  let empty = match engine.hit_test_point("", 16.0, 0.0, 5.0, 5.0) {
    Ok(h) => h
    Err(e) => fail("empty hit test failed: " + e)
  }
  check(empty.text_position == 0 && empty.length == 0, "empty hit test not zero")
  engine.close()
}

///|
test "contract measure English and layout invariants" {
  let engine = new_engine()
  let hello = measure_via_contract(engine, "Hello", 16.0, 0.0)
  println(
    "English Hello: width=\{hello.width} height=\{hello.height} baseline=\{hello.baseline} lines=\{hello.lines}",
  )
  check(hello.width > 0.0, "Hello width should be positive")
  check(hello.height > 0.0, "Hello height should be positive")
  check(hello.baseline > 0.0, "Hello baseline should be positive")
  check(
    hello.baseline <= hello.height + 0.5,
    "baseline should not exceed height",
  )
  check(hello.lines == 1, "single-line English should report 1 line")
  let world = expect_measure(engine, "Hello World", 16.0, 0.0)
  println(
    "English Hello World: width=\{world.width} height=\{world.height} baseline=\{world.baseline} lines=\{world.lines}",
  )
  check(world.width > hello.width, "longer English text should be wider")
  check(world.lines == 1, "unbounded English should be 1 line")
  engine.close()
}

///|
test "Chinese text and font fallback invariants" {
  let engine = new_engine()
  let one = expect_measure(engine, "中", 16.0, 0.0)
  let zh = expect_measure(engine, "中文测试", 16.0, 0.0)
  println(
    "Chinese: one_width=\{one.width} width=\{zh.width} height=\{zh.height} baseline=\{zh.baseline} lines=\{zh.lines}",
  )
  check(one.width > 0.0, "Chinese glyph width should be positive")
  check(zh.width > 0.0, "Chinese text width should be positive")
  check(zh.height > 0.0, "Chinese text height should be positive")
  check(zh.baseline > 0.0, "Chinese text baseline should be positive")
  check(zh.baseline <= zh.height + 0.5, "Chinese baseline <= height")
  check(zh.width > one.width, "four CJK glyphs should be wider than one")
  check(zh.lines == 1, "unbounded Chinese should be 1 line")

  // Segoe UI is a Latin family; positive CJK width proves system fallback.
  let latin = expect_measure(engine, "Hello", 16.0, 0.0)
  let mixed = expect_measure(engine, "Hello 世界", 16.0, 0.0)
  println(
    "Fallback mixed: latin_width=\{latin.width} mixed_width=\{mixed.width} lines=\{mixed.lines}",
  )
  check(mixed.width > latin.width, "CJK fallback glyphs should add width")
  check(mixed.width > zh.width, "mixed text should include Latin width")
  check(mixed.lines == 1, "mixed text should be 1 line unbounded")

  match @directwrite.TextEngine::with_font("Arial", "en-US") {
    Ok(arial) => {
      let arial_zh = expect_measure(arial, "中文", 18.0, 0.0)
      println(
        "Arial fallback Chinese: width=\{arial_zh.width} height=\{arial_zh.height} baseline=\{arial_zh.baseline}",
      )
      check(arial_zh.width > 0.0, "Arial CJK fallback width should be positive")
      check(
        arial_zh.height > 0.0,
        "Arial CJK fallback height should be positive",
      )
      check(
        arial_zh.baseline > 0.0,
        "Arial CJK fallback baseline should be positive",
      )
      arial.close()
    }
    // Arial is optional environment coverage; fallback is already tested above.
    Err(message) => println("Arial fallback check skipped: " + message)
  }
  engine.close()
}

///|
test "line wrapping and newline invariants" {
  let engine = new_engine()
  let paragraph = repeat_text(
    "The quick brown fox jumps over the lazy dog. ", 4,
  )
  let wide = expect_measure(engine, paragraph, 16.0, 100000.0)
  let narrow = expect_measure(engine, paragraph, 16.0, 120.0)
  let narrower = expect_measure(engine, paragraph, 16.0, 64.0)
  println(
    "Wrap: wide(w=\{wide.width},h=\{wide.height},l=\{wide.lines}) narrow120(w=\{narrow.width},h=\{narrow.height},l=\{narrow.lines}) narrow64(w=\{narrower.width},h=\{narrower.height},l=\{narrower.lines})",
  )
  check(wide.lines == 1, "wide paragraph should fit on one line")
  check(narrow.lines > 1, "120 DIP should wrap English paragraph")
  check(
    narrower.lines >= narrow.lines,
    "narrower width should not reduce line count",
  )
  check(narrow.width <= 120.0 + 0.01, "wrapped width must respect max width")
  check(
    narrower.width <= 64.0 + 0.01,
    "narrower wrapped width must respect max width",
  )
  check(
    narrow.height > wide.height,
    "wrapped height should exceed single line height",
  )
  check(narrow.baseline > 0.0, "wrapped baseline should be positive")
  check(narrow.baseline <= narrow.height + 0.5, "wrapped baseline <= height")

  let cjk = expect_measure(engine, repeat_text("汉字", 20), 16.0, 100.0)
  println(
    "Wrap CJK: width=\{cjk.width} height=\{cjk.height} lines=\{cjk.lines}",
  )
  check(cjk.lines > 1, "narrow CJK should wrap across multiple lines")
  check(cjk.width <= 100.0 + 0.01, "wrapped CJK width must respect max width")

  let one_line = expect_measure(engine, "line1", 16.0, 0.0)
  let three_lines = expect_measure(engine, "line1\nline2\nline3", 16.0, 0.0)
  println(
    "Explicit newlines: single_h=\{one_line.height} three_l=\{three_lines.lines} three_h=\{three_lines.height}",
  )
  check(three_lines.lines == 3, "two newlines should produce exactly 3 lines")
  check(
    three_lines.height > one_line.height,
    "3-line height should exceed 1-line height",
  )

  let unbounded = expect_measure(engine, paragraph, 16.0, 0.0)
  let negative = expect_measure(engine, paragraph, 16.0, -1.0)
  check(unbounded.lines == 1, "max_width 0 means unbounded")
  check(negative.lines == 1, "negative max_width means unbounded")
  check(unbounded.width > 0.0, "unbounded width should be positive")
  engine.close()
}

///|
test "empty string invariants" {
  let engine = new_engine()
  for limit in [100.0, 0.0, -5.0] {
    let empty = expect_measure(engine, "", 16.0, limit)
    println(
      "Empty(limit=\{limit}): width=\{empty.width} height=\{empty.height} baseline=\{empty.baseline} lines=\{empty.lines}",
    )
    check(empty.width == 0.0, "empty width must be zero")
    check(empty.height == 0.0, "empty height must be zero")
    check(empty.baseline == 0.0, "empty baseline must be zero")
    check(empty.lines == 0, "empty line count must be zero")
  }
  match engine.create_layout("", 16.0, 100.0) {
    Ok(handle) => {
      match engine.layout_metrics(handle) {
        Ok(metrics) => {
          check(metrics.width == 0.0, "empty layout width zero")
          check(metrics.height == 0.0, "empty layout height zero")
          check(metrics.baseline == 0.0, "empty layout baseline zero")
          check(metrics.lines == 0, "empty layout lines zero")
        }
        Err(message) => fail("empty layout metrics failed: " + message)
      }
      match engine.release_layout(handle) {
        Ok(_) => ()
        Err(message) => fail("empty layout release failed: " + message)
      }
    }
    Err(message) => fail("empty layout create failed: " + message)
  }
  engine.close()
}

///|
test "surrogate pair handling" {
  let engine = new_engine()
  let emoji = "😀"
  check(emoji.length() == 2, "MoonBit String should expose 2 UTF-16 code units")
  let e = expect_measure(engine, emoji, 16.0, 0.0)
  let ab = expect_measure(engine, "AB", 16.0, 0.0)
  let a_emoji_b = expect_measure(engine, "A😀B", 16.0, 0.0)
  println(
    "Surrogate: emoji(w=\{e.width},h=\{e.height},b=\{e.baseline},l=\{e.lines}) AB(w=\{ab.width}) AemojiB(w=\{a_emoji_b.width},l=\{a_emoji_b.lines})",
  )
  check(e.width > 0.0, "emoji width should be positive")
  check(e.height > 0.0, "emoji height should be positive")
  check(e.baseline > 0.0, "emoji baseline should be positive")
  check(e.lines == 1, "emoji should be 1 line")
  check(a_emoji_b.lines == 1, "text with surrogate pair should stay on 1 line")
  check(a_emoji_b.width > ab.width, "emoji should add width to AB")
  engine.close()
}

///|
test "layout handle lifecycle and release" {
  let engine = new_engine()
  let initial = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("initial stats failed: " + message)
      abort("unreachable")
    }
  }
  check(initial.live_layouts == 0, "initial live layouts zero")
  check(initial.created_layouts == 0, "initial created zero")
  check(initial.released_layouts == 0, "initial released zero")

  let h1 = match engine.create_layout("Alpha", 16.0, 0.0) {
    Ok(h) => h
    Err(message) => {
      fail("create h1 failed: " + message)
      abort("unreachable")
    }
  }
  let h2 = match engine.create_layout("Beta", 16.0, 0.0) {
    Ok(h) => h
    Err(message) => {
      fail("create h2 failed: " + message)
      abort("unreachable")
    }
  }
  let h3 = match engine.create_layout("中文", 16.0, 120.0) {
    Ok(h) => h
    Err(message) => {
      fail("create h3 failed: " + message)
      abort("unreachable")
    }
  }
  let stats3 = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("stats3 failed: " + message)
      abort("unreachable")
    }
  }
  check(stats3.live_layouts == 3, "three live layouts expected")
  check(stats3.created_layouts == 3, "three created layouts expected")
  check(stats3.released_layouts == 0, "no released layouts yet")
  check(
    h1.slot != h2.slot && h2.slot != h3.slot,
    "live handles use distinct slots",
  )

  let m1 = match engine.layout_metrics(h1) {
    Ok(m) => m
    Err(message) => {
      fail("metrics h1 failed: " + message)
      abort("unreachable")
    }
  }
  let measured = expect_measure(engine, "Alpha", 16.0, 0.0)
  println(
    "Handle metrics Alpha: width=\{m1.width} height=\{m1.height} baseline=\{m1.baseline} lines=\{m1.lines}; measured width=\{measured.width}",
  )
  check(m1.width > 0.0, "handle metrics width positive")
  check_close(m1.width, measured.width, 0.01, "handle metrics vs measure width")
  check_close(
    m1.height,
    measured.height,
    0.01,
    "handle metrics vs measure height",
  )
  check_close(
    m1.baseline,
    measured.baseline,
    0.01,
    "handle metrics vs measure baseline",
  )
  check(m1.lines == measured.lines, "handle metrics lines match measure")

  match engine.release_layout(h2) {
    Ok(_) => ()
    Err(message) => fail("release h2 failed: " + message)
  }
  let stats_after_release = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("stats after release failed: " + message)
      abort("unreachable")
    }
  }
  check(stats_after_release.live_layouts == 2, "two live after releasing one")
  check(stats_after_release.released_layouts == 1, "one released layout")
  check(is_err(engine.layout_metrics(h2)), "released handle metrics must fail")
  check(is_err(engine.release_layout(h2)), "double release must fail")
  match engine.layout_metrics(h1) {
    Ok(m) => check(m.width > 0.0, "h1 remains valid after h2 release")
    Err(message) => fail("h1 should remain valid: " + message)
  }
  match engine.layout_metrics(h3) {
    Ok(m) => check(m.width > 0.0, "h3 remains valid after h2 release")
    Err(message) => fail("h3 should remain valid: " + message)
  }

  let h4 = match engine.create_layout("Gamma", 16.0, 0.0) {
    Ok(h) => h
    Err(message) => {
      fail("create h4 failed: " + message)
      abort("unreachable")
    }
  }
  println(
    "Reused handle: old(slot=\{h2.slot},gen=\{h2.generation}) new(slot=\{h4.slot},gen=\{h4.generation})",
  )
  check(h4.slot == h2.slot, "released slot should be reused")
  check(h4.generation > h2.generation, "reused slot should bump generation")
  check(
    is_err(engine.layout_metrics(h2)),
    "stale generation must remain invalid",
  )
  match engine.layout_metrics(h4) {
    Ok(m) => check(m.width > 0.0, "new generation handle valid")
    Err(message) => fail("h4 metrics failed: " + message)
  }
  match engine.release_layout(h1) {
    Ok(_) => ()
    Err(message) => fail("release h1 failed: " + message)
  }
  match engine.release_layout(h3) {
    Ok(_) => ()
    Err(message) => fail("release h3 failed: " + message)
  }
  match engine.release_layout(h4) {
    Ok(_) => ()
    Err(message) => fail("release h4 failed: " + message)
  }
  let stats_end = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("stats end failed: " + message)
      abort("unreachable")
    }
  }
  check(stats_end.live_layouts == 0, "all layouts released")
  check(stats_end.created_layouts == 4, "four created layouts")
  check(stats_end.released_layouts == 4, "four released layouts")

  let bogus = @directwrite.LayoutHandle::{ slot: 9999, generation: 1, }
  check(is_err(engine.layout_metrics(bogus)), "fabricated slot must fail")
  check(
    is_err(engine.release_layout(bogus)),
    "fabricated slot release must fail",
  )
  let negative = @directwrite.LayoutHandle::{ slot: -1, generation: 1, }
  check(is_err(engine.layout_metrics(negative)), "negative slot must fail")

  let before_measure = stats_end
  let _ = measure_via_contract(engine, "Measure without handle", 16.0, 200.0)
  let after_measure = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("stats after measure failed: " + message)
      abort("unreachable")
    }
  }
  check(after_measure.live_layouts == 0, "measure must not leak layout handles")
  check(
    after_measure.measure_calls == before_measure.measure_calls + 1,
    "measure_calls should increment",
  )
  check(
    after_measure.created_layouts == before_measure.created_layouts,
    "measure must not allocate handle table slots",
  )

  let failure_before = after_measure.measure_failures
  check(is_err(engine.try_measure("x", 0.0, 100.0)), "zero font size must fail")
  let zero = measure_via_contract(engine, "x", 0.0, 100.0)
  check(
    zero.width == 0.0 && zero.height == 0.0 && zero.lines == 0,
    "failed measure returns zero layout",
  )
  let after_failure = match engine.stats() {
    Ok(s) => s
    Err(message) => {
      fail("stats after failure failed: " + message)
      abort("unreachable")
    }
  }
  check(
    after_failure.measure_failures == failure_before + 2,
    "two failed measure attempts counted",
  )
  engine.close()
}

///|
test "engine close releases live layouts and invalidates handles" {
  let engine = new_engine()
  let live = match engine.create_layout("Still alive", 16.0, 0.0) {
    Ok(h) => h
    Err(message) => {
      fail("create live failed: " + message)
      abort("unreachable")
    }
  }
  match engine.release_layout(live) {
    Ok(_) => ()
    Err(message) => fail("release live failed: " + message)
  }
  let outstanding = match engine.create_layout("Outstanding", 16.0, 0.0) {
    Ok(h) => h
    Err(message) => {
      fail("create outstanding failed: " + message)
      abort("unreachable")
    }
  }
  match engine.stats() {
    Ok(s) => check(s.live_layouts == 1, "one outstanding layout before close")
    Err(message) => fail("stats before close failed: " + message)
  }
  engine.close()
  check(engine.is_closed(), "engine should report closed")
  engine.close()
  check(engine.is_closed(), "close is idempotent")
  check(is_err(engine.stats()), "stats after close fails")
  check(is_err(engine.layout_metrics(outstanding)), "metrics after close fails")
  check(is_err(engine.release_layout(outstanding)), "release after close fails")
  check(
    is_err(engine.create_layout("x", 16.0, 0.0)),
    "create after close fails",
  )
  check(
    is_err(engine.try_measure("x", 16.0, 0.0)),
    "try_measure after close fails",
  )
  let after = measure_via_contract(engine, "x", 16.0, 0.0)
  check(
    after.width == 0.0 && after.lines == 0,
    "measure after close returns zero layout",
  )
}
