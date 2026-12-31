///|
fn at_new_engine() -> @directwrite.TextEngine raise {
  match @directwrite.TextEngine::new() {
    Ok(e) => e
    Err(e) => {
      fail("TextEngine::new failed: " + e)
      abort("unreachable")
    }
  }
}

///|
fn at_new_box(
  engine : @directwrite.TextEngine,
  wheel_step : Double,
) -> AdaptiveTextBox raise {
  match AdaptiveTextBox::new(engine, wheel_step) {
    Ok(b) => b
    Err(e) => {
      fail("AdaptiveTextBox::new failed: " + e)
      abort("unreachable")
    }
  }
}

///|
fn at_check(cond : Bool, message : String) -> Unit raise {
  if !cond {
    fail(message)
  }
}

///|
fn at_close(a : Double, b : Double, tol : Double, label : String) -> Unit raise {
  let d = if a >= b { a - b } else { b - a }
  if !(d <= tol) {
    fail("\{label}: \{a} not within \{tol} of \{b}")
  }
}

///|
fn at_layout(
  box : AdaptiveTextBox,
  text : String,
  font_size : Double,
  viewport : @c.Rect,
  pad : Double,
) -> TextBoxLayout raise {
  match box.layout(text, font_size, viewport, pad) {
    Ok(l) => l
    Err(e) => {
      fail("layout failed: " + e)
      abort("unreachable")
    }
  }
}

///|
fn at_layout_style(
  box : AdaptiveTextBox,
  text : String,
  style : TextBoxStyle,
  viewport : @c.Rect,
) -> TextBoxLayout raise {
  match box.layout_with_style(text, style, viewport) {
    Ok(l) => l
    Err(e) => {
      fail("layout_with_style failed: " + e)
      abort("unreachable")
    }
  }
}

///|
fn at_text_strings(ops : Array[@c.DrawOp]) -> Array[String] {
  let out : Array[String] = []
  for op in ops {
    match op {
      @c.DrawOp::Text(t, _, _, _) => out.push(t)
      _ => ()
    }
  }
  out
}

///|
fn at_text_count(ops : Array[@c.DrawOp]) -> Int32 {
  let mut n = 0
  for op in ops {
    match op {
      @c.DrawOp::Text(_, _, _, _) => n = n + 1
      _ => ()
    }
  }
  n
}

///|
fn at_fill_count(ops : Array[@c.DrawOp]) -> Int32 {
  let mut n = 0
  for op in ops {
    match op {
      @c.DrawOp::Fill(_, _) => n = n + 1
      _ => ()
    }
  }
  n
}

///|
fn at_count_clip_balance(ops : Array[@c.DrawOp]) -> (Int32, Int32) {
  let mut push = 0
  let mut pop = 0
  for op in ops {
    match op {
      @c.DrawOp::PushClip(_) => push = push + 1
      @c.DrawOp::PopClip => pop = pop + 1
      _ => ()
    }
  }
  (push, pop)
}

///|
fn at_numbered_text(n : Int32) -> String {
  let sb = StringBuilder::new()
  for i in 0..<n {
    if i > 0 {
      sb.write_char('\n')
    }
    sb.write_string("row ")
    sb.write_string(i.to_string())
  }
  sb.to_string()
}

///|
fn at_check_line_coverage(text : String, layout : TextBoxLayout) -> Unit raise {
  let total = @c.r3_utf16_len(text)
  let mut cursor = 0
  let mut prev_top = 0.0
  for i in 0..<layout.lines.length() {
    let line = layout.lines[i]
    at_check(line.index == i, "line index mismatch at \{i}")
    at_check(
      line.start_utf16 == cursor,
      "line start gap at \{i}: \{line.start_utf16} != \{cursor}",
    )
    at_check(
      line.end_utf16 >= line.start_utf16,
      "line end before start at \{i}",
    )
    at_check(
      line.end_utf16 + line.newline_length <= total,
      "line end exceeds text at \{i}",
    )
    at_check(
      @c.r3_is_utf16_boundary(text, line.start_utf16),
      "line start splits surrogate pair at \{i}",
    )
    at_check(
      @c.r3_is_utf16_boundary(text, line.end_utf16),
      "line end splits surrogate pair at \{i}",
    )
    at_check(line.height > 0.0, "line height must be positive at \{i}")
    if i == 0 {
      at_check(line.top == 0.0, "first line top must be 0")
    } else {
      at_close(line.top, prev_top, 0.001, "line top continuity")
    }
    at_check(
      line.ascent > 0.0 && line.ascent <= line.height + 0.001,
      "line ascent out of range at \{i}: \{line.ascent} / \{line.height}",
    )
    at_close(
      line.baseline,
      line.top + line.ascent,
      0.001,
      "baseline = top + ascent",
    )
    at_check(
      line.baseline > line.top &&
      line.baseline <= line.top + line.height + 0.001,
      "baseline not inside line at \{i}",
    )
    prev_top = line.top + line.height
    cursor = line.end_utf16 + line.newline_length
  }
  at_check(
    cursor == total,
    "lines do not cover full text: \{cursor} != \{total}",
  )
}

///|
test "ASCII and CJK wrapping uses real DirectWrite layout" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let ascii = "alpha beta gamma delta epsilon zeta eta theta"
  let wide_vp : @c.Rect = { x: 0.0, y: 0.0, w: 600.0, h: 400.0, }
  let narrow_vp : @c.Rect = { x: 0.0, y: 0.0, w: 140.0, h: 400.0, }
  let wide = at_layout(box, ascii, 16.0, wide_vp, 8.0)
  at_check(
    wide.line_count == 1,
    "wide ASCII should be one line, got \{wide.line_count}",
  )
  at_check(wide.content_width == 584.0, "content width must subtract padding")
  at_check(
    wide.content_rect.x == 8.0 && wide.content_rect.y == 8.0,
    "content rect origin",
  )
  at_check_line_coverage(ascii, wide)
  let narrow = at_layout(box, ascii, 16.0, narrow_vp, 8.0)
  at_check(narrow.content_width == 124.0, "narrow content width")
  at_check(
    narrow.line_count > wide.line_count,
    "narrow ASCII must wrap more lines",
  )
  at_check_line_coverage(ascii, narrow)
  // Wrapping count must equal real DirectWrite layout at the same width.
  let handle = match engine.create_layout(ascii, 16.0, narrow.content_width) {
    Ok(h) => h
    Err(e) => fail("create_layout failed: " + e)
  }
  let ext = match engine.layout_ext_metrics(handle) {
    Ok(v) => v
    Err(e) => fail("layout_ext_metrics failed: " + e)
  }
  let _ = engine.release_layout(handle)
  at_check(
    ext.line_count == narrow.line_count,
    "line count must match DirectWrite",
  )

  let cjk = "中文排版测试，自适应文本框需要正确换行。中文字符宽度较大。"
  let cjk_wide = at_layout(box, cjk, 16.0, wide_vp, 8.0)
  at_check(
    cjk_wide.line_count == 1,
    "wide CJK should be one line, got \{cjk_wide.line_count}",
  )
  at_check_line_coverage(cjk, cjk_wide)
  let cjk_narrow = at_layout(box, cjk, 16.0, narrow_vp, 8.0)
  at_check(cjk_narrow.line_count > cjk_wide.line_count, "narrow CJK must wrap")
  at_check(
    cjk_narrow.line_count >= 4,
    "narrow CJK should wrap into several lines",
  )
  at_check_line_coverage(cjk, cjk_narrow)
  let cjk_handle = match
    engine.create_layout(cjk, 16.0, cjk_narrow.content_width) {
    Ok(h) => h
    Err(e) => fail("create_layout cjk failed: " + e)
  }
  let cjk_ext = match engine.layout_ext_metrics(cjk_handle) {
    Ok(v) => v
    Err(e) => fail("layout_ext_metrics cjk failed: " + e)
  }
  let _ = engine.release_layout(cjk_handle)
  at_check(
    cjk_ext.line_count == cjk_narrow.line_count,
    "CJK line count must match DirectWrite",
  )
  match engine.stats() {
    Ok(s) => at_check(s.live_layouts == 0, "layout handles must not leak")
    Err(e) => fail("stats failed: " + e)
  }
}

///|
test "relayout on width, font, DPI, padding and max size changes with cache reuse" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = "adaptive text box should wrap and relayout when its key changes"
  let vp : @c.Rect = { x: 10.0, y: 20.0, w: 600.0, h: 400.0, }
  let style = TextBoxStyle::new(16.0, 8.0)
  let l1 = at_layout_style(box, text, style, vp)
  let g1 = box.layout_generation()
  let l1b = at_layout_style(box, text, style, vp)
  at_check(box.layout_generation() == g1, "same key must reuse cached layout")
  at_check(l1b.generation == l1.generation, "cached snapshot generation stable")
  at_check(box.snapshot() is Some(_), "snapshot must be present after layout")

  let narrow_vp : @c.Rect = { x: 10.0, y: 20.0, w: 220.0, h: 400.0, }
  let l2 = at_layout_style(box, text, style, narrow_vp)
  let g2 = box.layout_generation()
  at_check(g2 == g1 + 1L, "width change must relayout once")
  at_check(l2.line_count > l1.line_count, "narrower width must add lines")
  let _ = at_layout_style(box, text, style, narrow_vp)
  at_check(box.layout_generation() == g2, "repeat narrow key must not relayout")

  let style_big = TextBoxStyle::new(22.0, 8.0)
  let l3 = at_layout_style(box, text, style_big, narrow_vp)
  let g3 = box.layout_generation()
  at_check(g3 == g2 + 1L, "font size change must relayout")
  at_check(
    l3.line_count >= l2.line_count,
    "larger font should not reduce lines",
  )
  at_check(l3.lines[0].height > l2.lines[0].height, "larger font line taller")

  let style_dpi = style.with_dpi(144)
  let l4 = at_layout_style(box, text, style_dpi, vp)
  let g4 = box.layout_generation()
  at_check(g4 == g3 + 1L, "dpi change must relayout")
  at_close(
    l4.content_height,
    l1.content_height,
    0.001,
    "DIP metrics unaffected by dpi key",
  )

  let style_pad = TextBoxStyle::new(16.0, 16.0)
  let l5 = at_layout_style(box, text, style_pad, vp)
  at_check(box.layout_generation() == g4 + 1L, "padding change must relayout")
  at_check(l5.content_width == 568.0, "padding subtracted from width")
  at_check(
    l5.content_rect.x == 26.0 && l5.content_rect.y == 36.0,
    "padding origin",
  )

  let style_cap = TextBoxStyle::new(16.0, 8.0).with_max_size(200.0, 60.0)
  let short_vp : @c.Rect = { x: 0.0, y: 0.0, w: 600.0, h: 400.0, }
  let l6 = at_layout_style(box, text, style_cap, short_vp)
  at_check(
    l6.box_rect.w == 200.0 && l6.box_rect.h == 60.0,
    "max size caps box rect",
  )
  at_check(
    l6.content_width == 184.0 && l6.content_rect.h == 44.0,
    "max size cap content",
  )
  at_check(
    l6.max_scroll > 0.0 && l6.has_overflow,
    "capped height causes overflow",
  )
  // Text change also relayouts.
  let l7 = at_layout(box, "short", 16.0, vp, 8.0)
  at_check(l7.text == "short" && l7.line_count == 1, "text change relayout")
  at_check(l7.max_scroll == 0.0 && !l7.has_overflow, "short text no overflow")
}

///|
test "empty text, zero-size viewport and validation errors" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let vp : @c.Rect = { x: 0.0, y: 0.0, w: 400.0, h: 300.0, }
  let empty = at_layout(box, "", 16.0, vp, 8.0)
  at_check(empty.line_count == 0, "empty text has no lines")
  at_check(empty.lines.length() == 0, "empty lines array")
  at_check(empty.content_height == 0.0, "empty content height")
  at_check(empty.max_scroll == 0.0 && !empty.has_overflow, "empty no scroll")
  at_check(empty.visible_range() == (0, 0), "empty visible range")
  at_check(empty.text_utf16_len == 0, "empty utf16 len")
  let ops : Array[@c.DrawOp] = []
  match box.draw("", TextBoxStyle::new(16.0, 8.0), vp, 0xFFFFFFFFU, ops) {
    Ok(_) => ()
    Err(e) => fail("draw empty failed: " + e)
  }
  at_check(ops.length() == 2, "empty draw emits balanced clip pair")
  match ops[0] {
    @c.DrawOp::PushClip(r) =>
      at_check(
        r.x == 0.0 && r.y == 0.0 && r.w == 400.0 && r.h == 300.0,
        "empty clip rect",
      )
    _ => fail("first empty op must be PushClip")
  }
  match ops[1] {
    @c.DrawOp::PopClip => ()
    _ => fail("second empty op must be PopClip")
  }
  let zero_vp : @c.Rect = { x: 0.0, y: 0.0, w: 0.0, h: 300.0, }
  let zero = at_layout(box, "some text", 16.0, zero_vp, 8.0)
  at_check(
    zero.line_count == 0 && zero.content_height == 0.0,
    "zero width yields no lines",
  )
  let zero_ops : Array[@c.DrawOp] = []
  match
    box.draw(
      "some text",
      TextBoxStyle::new(16.0, 8.0),
      zero_vp,
      0xFFFFFFFFU,
      zero_ops,
    ) {
    Ok(_) => ()
    Err(e) => fail("draw zero size failed: " + e)
  }
  at_check(zero_ops.length() == 0, "zero-size box emits no ops")

  if AdaptiveTextBox::new(engine, 0.0) is Ok(_) {
    fail("zero wheel step must be rejected")
  }
  if AdaptiveTextBox::new(engine, -4.0) is Ok(_) {
    fail("negative wheel step must be rejected")
  }
  if box.set_wheel_step(0.0) is Ok(_) {
    fail("invalid wheel step setter must fail")
  }
  if box.layout("x", 0.0, vp, 8.0) is Ok(_) {
    fail("zero font size must fail")
  }
  if box.layout("x", 16.0, vp, -1.0) is Ok(_) {
    fail("negative padding must fail")
  }
  if box.layout_with_style(
      "x",
      TextBoxStyle::new(16.0, 8.0).with_max_size(-1.0, 0.0),
      vp,
    )
    is Ok(_) {
    fail("negative max width must fail")
  }
  let bad_vp : @c.Rect = { x: 0.0, y: 0.0, w: -1.0, h: 300.0, }
  if box.layout("x", 16.0, bad_vp, 8.0) is Ok(_) {
    fail("negative viewport must fail")
  }
  let fresh = at_new_box(engine, 48.0)
  if fresh.ensure_visible_line(0) is Ok(_) {
    fail("ensure_visible_line before layout must fail")
  }
  if fresh.set_scroll(10.0) is Ok(_) {
    // set_scroll before layout clamps to zero and is allowed
    match fresh.scroll_offset() {
      0.0 => ()
      v => fail("pre-layout scroll should clamp to 0, got \{v}")
    }
  }
  let _ = at_layout(box, "line0\nline1", 16.0, vp, 8.0)
  if box.ensure_visible_line(-1) is Ok(_) ||
    box.ensure_visible_line(99) is Ok(_) {
    fail("out-of-range ensure_visible_line must fail")
  }
  let nan : Double = 0.0 / 0.0
  if box.set_scroll(nan) is Ok(_) {
    fail("non-finite scroll must fail")
  }
  if box.wheel(nan, 1L) is Ok(_) {
    fail("non-finite wheel delta must fail")
  }
}

///|
test "long text pages past 256 lines, culls and clamps" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = at_numbered_text(320)
  let vp : @c.Rect = { x: 10.0, y: 20.0, w: 300.0, h: 100.0, }
  let layout = at_layout(box, text, 16.0, vp, 4.0)
  at_check(
    layout.line_count == 320,
    "expected 320 visual lines, got \{layout.line_count}",
  )
  at_check(
    layout.lines.length() == 320,
    "lines array must include all paged lines",
  )
  at_check(layout.content_width == 292.0, "content width with pad")
  at_check(layout.content_rect.h == 92.0, "content view height")
  at_check(
    layout.max_scroll > 0.0 && layout.has_overflow,
    "long text must overflow",
  )
  at_close(
    layout.max_scroll,
    layout.content_height - layout.content_rect.h,
    0.001,
    "max_scroll formula",
  )
  at_check_line_coverage(text, layout)
  at_check(layout.visible_start == 0, "initial visible starts at 0")
  at_check(
    layout.visible_end > 0 && layout.visible_end < 20,
    "visible culling should only include a few lines: \{layout.visible_end}",
  )
  at_check(
    layout.visible_end <= layout.line_count,
    "visible end within line count",
  )
  // Draw at top: clipped batch, only visible lines, no leak.
  let ops : Array[@c.DrawOp] = []
  match box.draw(text, TextBoxStyle::new(16.0, 4.0), vp, 0xFF112233U, ops) {
    Ok(_) => ()
    Err(e) => fail("draw long failed: " + e)
  }
  let (cp, cpop) = at_count_clip_balance(ops)
  at_check(cp == 1 && cpop == 1, "draw must emit balanced PushClip/PopClip")
  match ops[0] {
    @c.DrawOp::PushClip(r) =>
      at_check(
        r.x == 10.0 && r.y == 20.0 && r.w == 300.0 && r.h == 100.0,
        "clip equals viewport",
      )
    _ => fail("first op must be PushClip")
  }
  match ops[ops.length() - 1] {
    @c.DrawOp::PopClip => ()
    _ => fail("last op must be PopClip")
  }
  let visible_count = layout.visible_end - layout.visible_start
  at_check(
    at_text_count(ops) == visible_count,
    "draw emits one Text op per visible non-empty line",
  )
  at_check(at_fill_count(ops) == 2, "overflow draws track and thumb")
  // Scroll to middle: visible window moves, still culled.
  match box.set_scroll(layout.max_scroll * 0.5) {
    Ok(_) => ()
    Err(e) => fail("set_scroll mid failed: " + e)
  }
  let mid_ops : Array[@c.DrawOp] = []
  match box.draw(text, TextBoxStyle::new(16.0, 4.0), vp, 0xFF112233U, mid_ops) {
    Ok(_) => ()
    Err(e) => fail("draw mid failed: " + e)
  }
  let mid_snap = match box.snapshot() {
    Some(s) => s
    None => fail("snapshot missing")
  }
  at_check(
    mid_snap.visible_start > 0,
    "middle scroll advances first visible line",
  )
  at_check(
    mid_snap.visible_end <= layout.line_count,
    "middle visible end within range",
  )
  at_check(
    at_text_count(mid_ops) == mid_snap.visible_end - mid_snap.visible_start,
    "middle draw text count matches visible range",
  )
  at_check(at_text_count(mid_ops) < 20, "middle draw remains culled")
  // Scroll to bottom: last line included.
  match box.set_scroll(layout.max_scroll) {
    Ok(_) => ()
    Err(e) => fail("set_scroll bottom failed: " + e)
  }
  let bottom_snap = match box.snapshot() {
    Some(s) => s
    None => fail("bottom snapshot missing")
  }
  at_check(
    bottom_snap.visible_end == layout.line_count,
    "bottom view includes last line",
  )
  at_check(bottom_snap.visible_start > 0, "bottom view starts near end")
  match engine.stats() {
    Ok(s) => at_check(s.live_layouts == 0, "paging must release layout handles")
    Err(e) => fail("stats failed: " + e)
  }
}

///|
test "scrolling clamps, wheel steps and ensure_visible_line/utf16" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = at_numbered_text(60)
  let vp : @c.Rect = { x: 0.0, y: 0.0, w: 300.0, h: 100.0, }
  let layout = at_layout(box, text, 16.0, vp, 4.0)
  at_check(layout.line_count == 60, "60 numbered lines")
  at_check(layout.max_scroll > 100.0, "long enough to scroll")
  // set_scroll clamping.
  match box.set_scroll(-5.0) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  at_close(box.scroll_offset(), 0.0, 0.0001, "negative clamped to zero")
  match box.set_scroll(100000.0) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  at_close(
    box.scroll_offset(),
    layout.max_scroll,
    0.0001,
    "large clamped to max_scroll",
  )
  match box.set_scroll(layout.max_scroll * 0.5) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  at_close(
    box.scroll_offset(),
    layout.max_scroll * 0.5,
    0.0001,
    "exact mid scroll",
  )
  // Wheel direct semantics: positive wheel-up decreases offset.
  let _ = box.set_scroll(0.0)
  let down = match box.wheel(-1.0, 100L) {
    Ok(o) => o
    Err(e) => fail("wheel down failed: " + e)
  }
  at_close(down.offset, 48.0, 0.0001, "one wheel notch scrolls 48 DIP")
  at_check(!down.needs_next_frame, "direct wheel does not animate")
  let up = match box.wheel(1.0, 200L) {
    Ok(o) => o
    Err(e) => fail("wheel up failed: " + e)
  }
  at_close(up.offset, 0.0, 0.0001, "wheel up returns to top")
  let huge_down = match box.wheel(-1000.0, 300L) {
    Ok(o) => o
    Err(e) => fail("wheel clamp down failed: " + e)
  }
  at_close(
    huge_down.offset,
    layout.max_scroll,
    0.0001,
    "wheel clamps at bottom",
  )
  let huge_up = match box.wheel(1000.0, 400L) {
    Ok(o) => o
    Err(e) => fail("wheel clamp up failed: " + e)
  }
  at_close(huge_up.offset, 0.0, 0.0001, "wheel clamps at top")
  // Custom wheel step.
  let box24 = at_new_box(engine, 24.0)
  let layout24 = at_layout(box24, text, 16.0, vp, 4.0)
  let _ = box24.wheel(-1.0, 500L)
  at_close(box24.scroll_offset(), 24.0, 0.0001, "custom wheel step 24")
  at_check(layout24.max_scroll > 24.0, "custom box can scroll one step")

  // ensure_visible_line from top and bottom.
  let _ = box.set_scroll(0.0)
  let last = layout.line_count - 1
  match box.ensure_visible_line(last) {
    Ok(_) => ()
    Err(e) => fail("ensure last failed: " + e)
  }
  let last_line = layout.lines[last]
  let scroll = box.scroll_offset()
  at_check(
    scroll <= last_line.top + 0.001 &&
    last_line.top + last_line.height <= scroll + layout.content_rect.h + 0.001,
    "last line must be fully visible",
  )
  at_close(
    scroll,
    layout.max_scroll,
    0.001,
    "ensuring last line hits max_scroll",
  )
  match box.ensure_visible_line(0) {
    Ok(_) => ()
    Err(e) => fail("ensure first failed: " + e)
  }
  at_close(box.scroll_offset(), 0.0, 0.0001, "ensuring first line returns top")

  let mid = 30
  let _ = box.set_scroll(0.0)
  match box.ensure_visible_line(mid) {
    Ok(_) => ()
    Err(e) => fail("ensure mid from top failed: " + e)
  }
  let mid_line = layout.lines[mid]
  let scroll_top = box.scroll_offset()
  at_check(scroll_top > 0.0, "ensure mid should scroll down")
  at_check(
    scroll_top <= mid_line.top + 0.001 &&
    mid_line.top + mid_line.height <= scroll_top + layout.content_rect.h + 0.001,
    "mid line fully visible from top",
  )
  let _ = box.set_scroll(layout.max_scroll)
  match box.ensure_visible_line(mid) {
    Ok(_) => ()
    Err(e) => fail("ensure mid from bottom failed: " + e)
  }
  let scroll_bottom = box.scroll_offset()
  at_check(
    scroll_bottom < layout.max_scroll,
    "ensure mid scrolls up from bottom",
  )
  at_check(
    scroll_bottom <= mid_line.top + 0.001 &&
    mid_line.top + mid_line.height <=
    scroll_bottom + layout.content_rect.h + 0.001,
    "mid line fully visible from bottom",
  )
  // ensure_visible_utf16 on last line and on a two-line range.
  let _ = box.set_scroll(0.0)
  match box.ensure_visible_utf16(last_line.start_utf16, last_line.end_utf16) {
    Ok(_) => ()
    Err(e) => fail("ensure utf16 last failed: " + e)
  }
  let s2 = box.scroll_offset()
  at_check(
    s2 <= last_line.top + 0.001 &&
    last_line.top + last_line.height <= s2 + layout.content_rect.h + 0.001,
    "utf16 range last line visible",
  )
  let l10 = layout.lines[10]
  let l11 = layout.lines[11]
  let _ = box.set_scroll(0.0)
  match box.ensure_visible_utf16(l10.start_utf16, l11.end_utf16) {
    Ok(_) => ()
    Err(e) => fail("ensure utf16 span failed: " + e)
  }
  let s3 = box.scroll_offset()
  at_check(
    s3 <= l10.top + 0.001 &&
    l11.top + l11.height <= s3 + layout.content_rect.h + 0.001,
    "utf16 two-line range visible",
  )
  // A clamped range taller than the viewport aligns its first line's top.
  match box.ensure_visible_utf16(-50, 999999) {
    Ok(_) => ()
    Err(e) => fail("ensure utf16 clamped failed: " + e)
  }
  at_close(
    box.scroll_offset(),
    0.0,
    0.001,
    "clamped full range aligns first line",
  )
}

///|
test "UTF-16 slicing respects surrogate pairs and drawing covers text" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = "A😀中B😀😀文C🚀D中文😀E\n😀😀中文😀ABC😀🚀\n中😀文😀字😀符😀"
  let vp : @c.Rect = { x: 5.0, y: 6.0, w: 90.0, h: 400.0, }
  let style = TextBoxStyle::new(16.0, 4.0)
  let layout = at_layout_style(box, text, style, vp)
  at_check(
    layout.line_count >= 4,
    "surrogate text should wrap into several lines",
  )
  at_check_line_coverage(text, layout)
  for line in layout.lines {
    at_check(
      @c.r3_is_utf16_boundary(text, line.start_utf16),
      "start splits surrogate pair",
    )
    at_check(
      @c.r3_is_utf16_boundary(text, line.end_utf16),
      "end splits surrogate pair",
    )
  }
  let ops : Array[@c.DrawOp] = []
  match box.draw(text, style, vp, 0xFFFFFFFFU, ops) {
    Ok(_) => ()
    Err(e) => fail("draw surrogate failed: " + e)
  }
  let drawn = at_text_strings(ops)
  at_check(
    drawn.length() == layout.line_count,
    "all visible non-empty lines drawn",
  )
  let mut reconstructed = ""
  for s in drawn {
    at_check(s.length() > 0, "drawn line must not be empty")
    let mut first_cp = -1
    let mut last_cp = -1
    for c in s {
      if first_cp < 0 {
        first_cp = c.to_int()
      }
      last_cp = c.to_int()
    }
    at_check(
      !(first_cp >= 0xDC00 && first_cp <= 0xDFFF),
      "line must not start with low surrogate",
    )
    at_check(
      !(last_cp >= 0xD800 && last_cp <= 0xDBFF),
      "line must not end with high surrogate",
    )
    at_check(s.contains("\n") == false, "newline must not be drawn")
    reconstructed = reconstructed + s
  }
  // Removing line terminators from the source must match drawn text exactly.
  let expected_sb = StringBuilder::new()
  for c in text {
    if c != '\n' && c != '\r' {
      expected_sb.write_char(c)
    }
  }
  at_check(
    reconstructed == expected_sb.to_string(),
    "drawn line slices must reconstruct text without broken surrogate pairs",
  )
}

///|
test "scrollbar geometry, overlay drawing and max_height overflow" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = at_numbered_text(40)
  let vp : @c.Rect = { x: 10.0, y: 20.0, w: 200.0, h: 100.0, }
  let style = TextBoxStyle::new(16.0, 8.0)
  let layout = at_layout_style(box, text, style, vp)
  at_check(layout.has_overflow && layout.max_scroll > 0.0, "content overflows")
  let bar = box.scrollbar_geometry()
  at_check(bar.visible, "overflow shows scrollbar")
  at_check(
    bar.track.x + bar.track.w <= vp.x + vp.w + 0.001 && bar.track.x >= vp.x,
    "track inside right edge",
  )
  at_close(
    bar.track.y,
    layout.content_rect.y,
    0.001,
    "track starts at content top",
  )
  at_close(
    bar.track.h,
    layout.content_rect.h,
    0.001,
    "track covers content height",
  )
  at_check(bar.track.w == TEXTBOX_SCROLLBAR_WIDTH, "track width constant")
  at_check(
    bar.thumb.h >= TEXTBOX_SCROLLBAR_MIN_THUMB.min(bar.track.h) - 0.001 &&
    bar.thumb.h <= bar.track.h + 0.001,
    "thumb height within bounds",
  )
  at_close(bar.thumb.y, bar.track.y, 0.001, "top scroll aligns thumb top")
  let _ = box.set_scroll(layout.max_scroll * 0.5)
  let bar_mid = box.scrollbar_geometry()
  at_check(
    bar_mid.thumb.y > bar.track.y &&
    bar_mid.thumb.y + bar_mid.thumb.h < bar.track.y + bar.track.h + 0.001,
    "middle scroll moves thumb",
  )
  let _ = box.set_scroll(layout.max_scroll)
  let bar_bottom = box.scrollbar_geometry()
  at_close(
    bar_bottom.thumb.y + bar_bottom.thumb.h,
    bar_bottom.track.y + bar_bottom.track.h,
    0.001,
    "bottom scroll aligns thumb bottom",
  )
  // Draw overflow: two fills (track + thumb) inside the clip.
  let ops : Array[@c.DrawOp] = []
  match box.draw(text, style, vp, 0xFFABCDEFU, ops) {
    Ok(_) => ()
    Err(e) => fail("draw scrollbar failed: " + e)
  }
  at_check(at_fill_count(ops) == 2, "scrollbar draws track and thumb fills")
  let (cp, cpop) = at_count_clip_balance(ops)
  at_check(cp == 1 && cpop == 1, "scrollbar draw clip balanced")
  let mut fill_inside = true
  for op in ops {
    match op {
      @c.DrawOp::Fill(r, _) =>
        if r.x < vp.x ||
          r.y < vp.y ||
          r.x + r.w > vp.x + vp.w + 0.001 ||
          r.y + r.h > vp.y + vp.h + 0.001 {
          fill_inside = false
        }
      _ => ()
    }
  }
  at_check(fill_inside, "scrollbar fills stay inside clip")

  // Non-overflow short text: no scrollbar and no fills.
  let short = at_layout(box, "short", 16.0, vp, 8.0)
  at_check(!short.has_overflow, "short text no overflow")
  let short_bar = box.scrollbar_geometry()
  at_check(!short_bar.visible, "no scrollbar without overflow")
  let short_ops : Array[@c.DrawOp] = []
  match box.draw("short", style, vp, 0xFFABCDEFU, short_ops) {
    Ok(_) => ()
    Err(e) => fail("draw short failed: " + e)
  }
  at_check(at_fill_count(short_ops) == 0, "no fills without overflow")

  // max_height cap causes overflow even in a tall viewport.
  let tall_vp : @c.Rect = { x: 0.0, y: 0.0, w: 200.0, h: 600.0, }
  let capped_style = style.with_max_size(200.0, 80.0)
  let capped = at_layout_style(box, text, capped_style, tall_vp)
  at_check(capped.box_rect.h == 80.0, "max_height cap applied")
  at_check(
    capped.has_overflow && capped.max_scroll > 0.0,
    "capped box overflows",
  )
  let capped_bar = box.scrollbar_geometry()
  at_check(capped_bar.visible, "capped overflow shows scrollbar")
  at_close(
    capped_bar.track.h,
    64.0,
    0.001,
    "track height uses capped content view",
  )
}

///|
test "line positioning and DirectWrite hit testing" {
  let engine = at_new_engine()
  defer engine.close()
  let box = at_new_box(engine, 48.0)
  let text = "first line\nsecond line\nthird line"
  let vp : @c.Rect = { x: 0.0, y: 0.0, w: 300.0, h: 200.0, }
  let style = TextBoxStyle::new(16.0, 4.0)
  let layout = at_layout_style(box, text, style, vp)
  at_check(layout.line_count == 3, "three explicit lines")
  at_check(layout.line_at_content_y(0.0) == Some(0), "y=0 hits line 0")
  let line1 = layout.lines[1]
  at_check(
    layout.line_at_content_y(line1.top + line1.height * 0.5) == Some(1),
    "mid line1 hits line 1",
  )
  at_check(layout.line_at_content_y(-1.0) is None, "negative y misses")
  at_check(
    layout.line_at_content_y(layout.content_height) is None,
    "bottom y misses",
  )
  at_check(layout.line_at_utf16(0) == Some(0), "offset 0 is line 0")
  at_check(
    layout.line_at_utf16(line1.start_utf16) == Some(1),
    "second line start",
  )
  at_check(
    layout.line_at_utf16(@c.r3_utf16_len(text)) == Some(2),
    "end of text maps to last line",
  )
  at_check(layout.line_at_utf16(-1) is None, "negative offset misses")
  match layout.line_content_rect(1) {
    Some(r) =>
      at_check(r.y == line1.top && r.h == line1.height, "line content rect")
    None => fail("line_content_rect missing")
  }
  match layout.line_view_rect(1, 0.0) {
    Some(r) => at_check(r.x == 4.0 && r.y == 4.0 + line1.top, "line view rect")
    None => fail("line_view_rect missing")
  }
  // Hit test in viewport-local coordinates.
  match box.hit_test(text, style, vp, 8.0, 8.0) {
    Err(e) => fail("hit_test failed: " + e)
    Ok(hit) => {
      at_check(hit.line_index == 0, "hit first line")
      at_check(hit.text_position <= 2, "hit near start of first line")
      at_check(hit.rect.h > 0.0 && hit.rect.w >= 0.0, "hit rect geometry")
    }
  }
  let second_local_y = 4.0 + line1.top + line1.height * 0.5
  match box.hit_test(text, style, vp, 6.0, second_local_y) {
    Err(e) => fail("hit_test second failed: " + e)
    Ok(hit) => {
      at_check(hit.line_index == 1, "hit second line, got \{hit.line_index}")
      at_check(
        hit.text_position >= line1.start_utf16,
        "hit position in second line",
      )
    }
  }
  if box.hit_test("", style, vp, 4.0, 4.0) is Ok(_) {
    fail("hit_test on empty laid out text must fail")
  }
}
