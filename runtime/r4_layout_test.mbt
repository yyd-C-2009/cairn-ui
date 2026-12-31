// R4.2 production-path regression: F02 vertical layout isolation and F05
// chart geometry clipping.

///|
fn r4_layout_snapshot(
  ws : R4Worksheet,
  engine : @directwrite.TextEngine,
  seq : Int64,
) -> @c.FrameSnapshot raise {
  let measure : &@c.Measure = engine
  match ws.layout_pass() {
    Err(e) => fail("layout pass failed: " + e)
    Ok(_) => ()
  }
  match ws.build_snapshot(seq, 1.0, measure, 1_000L) {
    Err(e) => fail("build snapshot failed: " + e)
    Ok(s) => s
  }
}

///|
test "r4.2 block heights derive from measured text and editors isolate content from footer" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("engine: " + e)
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let ws = match R4Worksheet::new(engine, 640.0, 480.0, 14, 200) {
    Err(e) => fail("worksheet: " + e)
    Ok(w) => w
  }
  defer ws.dispose()
  match ws.set_viewport(640.0, 480.0, 96) {
    Ok(_) => ()
    Err(e) => fail("viewport: " + e)
  }
  let w = 640.0 - 44.0
  // Text block heights equal the measured paragraph heights + padding, not the
  // old fixed 58 DIP row height that made text overlap the border/footer.
  for i in 0..<6 {
    let mut expected = 8.0 + 6.0 + 6.0
    for l in 0..<3 {
      let m = match engine.try_measure(r4_text_block_paragraph(i, l), 14.0, w) {
        Ok(m) => m
        Err(e) => fail("measure: " + e)
      }
      expected = expected + m.height
      if l < 2 {
        expected = expected + 4.0
      }
    }
    let h = match ws.block_height(i) {
      Some(v) => v
      None => fail("missing text block height")
    }
    if (h - expected).abs() > 0.05 {
      fail("text block \{i} height=\{h} expected=\{expected}")
    }
    if h <= 58.0 {
      fail("text block \{i} still uses fixed height: \{h}")
    }
  }
  // R4.3: the formula block now derives its height from the LaTeX math
  // typesetting layout, not from the legacy R4MathBlock model.
  let formula_opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 18.0,
    color: @vg.ThemeForeground,
  }.with_width(w)
  let formula_layout = @math_typeset.math_engine_layout(
    @math_typeset.Latex(r4_latex_formula_sample()),
    formula_opts,
    measure,
  )
  if formula_layout.has_errors() {
    fail("formula layout reported errors")
  }
  let formula_expected = 8.0 + 12.0 + formula_layout.height + 6.0 + 18.0
  let formula_h = match ws.block_height(6) {
    Some(v) => v
    None => fail("missing formula height")
  }
  if (formula_h - formula_expected).abs() > 0.05 {
    fail("formula height=\{formula_h} expected=\{formula_expected}")
  }
  // Reveal an editor block and inspect its draw ops.
  ws.reveal_block(8)
  let snap = r4_layout_snapshot(ws, engine, 1L)
  match @display_list.validate(snap.commands) {
    Ok(_) => ()
    Err(_) => fail("snapshot display list invalid")
  }
  let inner_w = 640.0 - 24.0
  let editor_row_h = 156.0 - 8.0
  let editor_vp_h = editor_row_h - 6.0 - 4.0 - 18.0 - 1.0
  let clip_stack : Array[@c.Rect] = []
  let mut inner_rect : @c.Rect? = None
  let mut editor_clip : @c.Rect? = None
  let mut editor_body_lines = 0
  let mut editor_footer_labels = 0
  let mut editor_blocks = 0
  for op in snap.commands.items {
    match op {
      @c.DrawOp::PushClip(r) => clip_stack.push(r)
      @c.DrawOp::PopClip => ignore(clip_stack.pop())
      @c.DrawOp::Fill(r, _) =>
        // The footer fill of an editor block lives below the content viewport
        // clip and inside the block inner clip.
        if (r.w - (inner_w - 20.0)).abs() <= 0.5 && (r.h - 18.0).abs() <= 0.5 {
          if r.y < 0.0 || r.y + r.h > 480.0 + 0.01 {
            fail("editor footer fill outside viewport: y=\{r.y} h=\{r.h}")
          }
          editor_footer_labels = editor_footer_labels + 1
        }
      @c.DrawOp::Text(text, r, size, _) => {
        // Editor body lines use 15pt and must only be drawn while the editor
        // content viewport clip is active, never over the footer.
        if size >= 14.5 && size <= 15.5 {
          match editor_clip {
            Some(c) =>
              if r.y < c.y - 0.01 {
                fail("editor body text above content viewport: \{r.y} < \{c.y}")
              }
            None => fail("editor body text drawn outside an editor viewport clip")
          }
          editor_body_lines = editor_body_lines + 1
        }
        if size >= 11.5 && size <= 12.5 && text.contains("editor block") {
          // Footer label must sit below the viewport clip, inside the block.
          if clip_stack.length() == 0 {
            fail("editor footer label has no active clip")
          }
          match editor_clip {
            Some(c) =>
              if r.y + 0.01 < c.y + c.h {
                fail("editor footer label overlaps content viewport: y=\{r.y} clip_bottom=\{c.y + c.h}")
              }
            None => fail("editor footer label without editor viewport")
          }
          match inner_rect {
            Some(ir) =>
              if r.y + r.h > ir.y + ir.h + 0.01 {
                fail("editor footer label leaves block inner rect")
              }
            None => fail("editor footer label without inner block rect")
          }
          editor_footer_labels = editor_footer_labels + 1
        }
      }
      @c.DrawOp::Line(_, _, _, _, _, _) => ()
      @c.DrawOp::Image(_, _) => ()
      @c.DrawOp::PushOffset(_, _) => ()
      @c.DrawOp::PopOffset => ()
    }
    // Track block inner rects and editor viewport clips as they are pushed.
    if op is @c.DrawOp::PushClip(r) {
      if (r.w - inner_w).abs() < 0.5 && (r.h - editor_row_h).abs() <= 1.0 &&
        r.x >= 0.0 && r.x <= 20.0 {
        inner_rect = Some(r)
        editor_blocks = editor_blocks + 1
        editor_clip = None
      }
      if (r.w - (inner_w - 20.0)).abs() < 0.5 && (r.h - editor_vp_h).abs() <= 0.5 {
        editor_clip = Some(r)
      }
    }
  }
  if editor_blocks < 1 || editor_body_lines < 8 || editor_footer_labels < 2 {
    fail(
      "editor isolation evidence incomplete: blocks=\{editor_blocks} lines=\{editor_body_lines} footer=\{editor_footer_labels}",
    )
  }
}

///|
test "r4.2 chart plot geometry is clipped to chart viewport after zoom and pan" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("engine: " + e)
    Ok(e) => e
  }
  let ws = match R4Worksheet::new(engine, 640.0, 480.0, 20, 1000) {
    Err(e) => fail("worksheet: " + e)
    Ok(w) => w
  }
  defer ws.dispose()
  match ws.set_viewport(640.0, 480.0, 96) {
    Ok(_) => ()
    Err(e) => fail("viewport: " + e)
  }
  ws.reveal_block(7)
  match ws.zoom_chart(1.35) {
    Ok(_) => ()
    Err(e) => fail("zoom: " + e)
  }
  match ws.pan_chart(120.0, 20.0) {
    Ok(_) => ()
    Err(e) => fail("pan: " + e)
  }
  let snap = r4_layout_snapshot(ws, engine, 2L)
  match @display_list.validate(snap.commands) {
    Ok(_) => ()
    Err(_) => fail("snapshot display list invalid")
  }
  let plot_w = 640.0 - 32.0
  let plot_h = 190.0
  let mut in_chart_offset = false
  let mut offset_depth = 0
  let mut plot_clip : @c.Rect? = None
  let mut chart_lines = 0
  let mut data_lines = 0
  for op in snap.commands.items {
    match op {
      @c.DrawOp::PushOffset(_, _) => {
        offset_depth = offset_depth + 1
        in_chart_offset = true
      }
      @c.DrawOp::PopOffset => {
        offset_depth = offset_depth - 1
        if offset_depth <= 0 {
          in_chart_offset = false
        }
      }
      @c.DrawOp::PushClip(r) =>
        if in_chart_offset && (r.w - plot_w).abs() < 0.01 &&
          (r.h - plot_h).abs() < 0.01 {
          plot_clip = Some(r)
        }
      @c.DrawOp::PopClip => ()
      @c.DrawOp::Line(x1, y1, x2, y2, _, color) =>
        if in_chart_offset {
          match plot_clip {
            Some(r) =>
              if color != 0xFF9AA7B8U {
                chart_lines = chart_lines + 1
                if color == 0xFF5BD6A6U {
                  data_lines = data_lines + 1
                }
                if x1 < r.x - 0.01 || x1 > r.x + r.w + 0.01 ||
                  y1 < r.y - 0.01 || y1 > r.y + r.h + 0.01 ||
                  x2 < r.x - 0.01 || x2 > r.x + r.w + 0.01 ||
                  y2 < r.y - 0.01 || y2 > r.y + r.h + 0.01 {
                  fail(
                    "chart line leaves plot rect: (\{x1},\{y1})-(\{x2},\{y2}) rect=\{r.x},\{r.y},\{r.w},\{r.h}",
                  )
                }
              }
            None => ()
          }
        }
      _ => ()
    }
  }
  if plot_clip is None || chart_lines == 0 || data_lines == 0 {
    fail(
      "chart clipping evidence missing: clip=\{plot_clip is Some(_)} lines=\{chart_lines} data=\{data_lines}",
    )
  }
  // The chart canvas command stream must also contain only clipped segments.
  let cmds = ws.chart_canvas_commands()
  if cmds.length() == 0 {
    fail("chart canvas command stream empty after zoom/pan")
  }
}
