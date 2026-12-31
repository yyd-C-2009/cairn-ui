// R5 worksheet block rendering: editors, right-side gray hints, MathJax
// formula previews, real chart_adapter scenes, sidebar details and status bar.

///|
fn r5_count_newlines_before(source : String, offset : Int32) -> Int {
  if offset <= 0 {
    return 0
  }
  let end = if offset > source.length() { source.length() } else { offset }
  let mut n = 0
  let mut i = 0
  for c in source.to_array() {
    let units = if c.to_int() > 0xFFFF { 2 } else { 1 }
    if i >= end {
      break
    }
    if c == '\n' {
      n = n + 1
    }
    i = i + units
  }
  n
}

///|
fn r5_strip_newlines(s : String) -> String {
  let sb = StringBuilder::new()
  for c in s.to_array() {
    if c != '\n' && c != '\r' {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn r5_append_text(
  ops : Array[@c.DrawOp],
  text : String,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  size : Double,
  color : UInt32,
) -> Unit {
  if text.length() == 0 || w <= 1.0 || h <= 1.0 {
    return
  }
  ops.push(@c.DrawOp::Text(text, { x, y, w, h }, size, color))
}

///|
fn AppRuntime::render_editor_rows(
  self : AppRuntime,
  id : String,
  ed : @runtime.R4EditorSession,
  source : String,
  rect : @c.Rect,
  font_size : Double,
  color : UInt32,
  dark : Bool,
  focused : Bool,
  ops : Array[@c.DrawOp],
) -> (Map[Int, Double], Double?) {
  let view : @runtime.EditorViewport = { bounds: rect }
  let local_top = ed.line_y(0) - ed.scroll_offset()
  let engine = self.host.text_engine()
  let ascent = match engine.try_measure("Ag", font_size, 0.0) {
    Ok(l) => if l.baseline > 0.0 { l.baseline } else { font_size * 1.05 }
    Err(_) => font_size * 1.05
  }
  let line_h = ed.line_height().max(font_size * 1.15)
  let baselines : Map[Int, Double] = Map([])
  let mut first_nonempty : Double? = None
  let rows = match view.visible_rows(ed, source, font_size, local_top) {
    Ok(r) => r
    Err(_) => []
  }
  let parsed : Array[(String, Double, Int)] = []
  let mut consumed = 0
  let mut min_line = 1
  let mut max_line = 1
  let mut first = true
  for row in rows {
    let start_off = consumed
    consumed = consumed + row.text.length()
    let line_no = r5_count_newlines_before(source, start_off) + 1
    let display = r5_strip_newlines(row.text)
    parsed.push((display, row.baseline, line_no))
    if first {
      min_line = line_no
      max_line = line_no
      first = false
    } else {
      if line_no < min_line {
        min_line = line_no
      }
      if line_no > max_line {
        max_line = line_no
      }
    }
    if !baselines.contains(line_no) {
      baselines.set(line_no, row.baseline)
    }
    if first_nonempty is None && display.trim().to_owned() != "" {
      first_nonempty = Some(row.baseline)
    }
  }
  // Selection rects behind text.
  let sel_color = if dark { 0x335B9DFFU } else { 0x332563EBU }
  if focused {
    let mut line = min_line
    while line <= max_line {
      for r in ed.selection_rects_line(line) {
        ops.push(@c.DrawOp::Fill(view.client_rect(r), sel_color))
      }
      line = line + 1
    }
  }
  for item in parsed {
    let text = item.0
    let baseline = item.1
    if text.length() > 0 {
      ops.push(
        @c.DrawOp::Text(
          text,
          {
            x: rect.x + 2.0,
            y: baseline - ascent,
            w: (rect.w - 4.0).max(4.0),
            h: line_h,
          },
          font_size,
          color,
        ),
      )
    }
  }
  let _ = id
  if focused {
    let cur = ed.cursor_rect()
    let preedit = ed.preedit()
    if preedit.length() > 0 {
      let (pw, ph) = ed.preedit_layout_metrics()
      let pr : @c.Rect = {
        x: rect.x + cur.x,
        y: rect.y + cur.y,
        w: pw.max(2.0),
        h: ph.max(cur.h).max(12.0),
      }
      ops.push(@c.DrawOp::Fill(pr, if dark { 0x335B9DFFU } else { 0x332563EBU }))
      r5_append_text(ops, preedit, pr.x, pr.y, pr.w + 20.0, pr.h, font_size, color)
      ops.push(
        @c.DrawOp::Line(pr.x, pr.y + pr.h, pr.x + pr.w, pr.y + pr.h, 1.0, 0xFF5B9DFFU),
      )
    }
    let caret : @c.Rect = {
      x: rect.x + cur.x,
      y: rect.y + cur.y,
      w: 2.0,
      h: cur.h.max(12.0),
    }
    ops.push(@c.DrawOp::Fill(caret, 0xFF5B9DFFU))
  }
  (baselines, first_nonempty)
}

///|
fn r5_draw_hints(
  rt : AppRuntime,
  cell_id : String,
  rt_cell : CellRuntime,
  hint_rect : @c.Rect,
  baselines : Map[Int, Double],
  first_nonempty : Double?,
  hint_size : Double,
  colors : AppColors,
  stacked : Bool,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !rt.model.settings.show_line_hints {
    return
  }
  let engine = rt.host.text_engine()
  let hint_ascent = match engine.try_measure("Ag", hint_size, 0.0) {
    Ok(l) => if l.baseline > 0.0 { l.baseline } else { hint_size * 1.05 }
    Err(_) => hint_size * 1.05
  }
  let fallback_baseline = hint_rect.y + hint_ascent + 2.0
  if stacked {
    let mut y = hint_rect.y + 2.0
    let lines : Array[(String, UInt32)] = []
    if rt_cell.status == CELL_STATUS_ERROR {
      for e in rt_cell.errors {
        lines.push((e.format(), colors.error))
      }
      if rt_cell.result_text != "" {
        lines.push(("旧值: " + rt_cell.result_text, colors.muted))
      }
    } else {
      let hint = rt_cell.result_hint()
      if hint != "" {
        lines.push((hint, colors.muted))
      }
    }
    ops.push(@c.DrawOp::PushClip(hint_rect))
    for pair in lines {
      if y + hint_size > hint_rect.y + hint_rect.h + 1.0 {
        break
      }
      r5_append_text(
        ops,
        r5_fit_text(pair.0, hint_rect.w - 4.0, hint_size),
        hint_rect.x + 2.0,
        y,
        (hint_rect.w - 4.0).max(4.0),
        hint_size * 1.25,
        hint_size,
        pair.1,
      )
      y = y + 17.0
    }
    ops.push(@c.DrawOp::PopClip)
    if rt_cell.status == CELL_STATUS_ERROR && rt_cell.errors.length() > 0 {
      hits.push({ rect: hint_rect, action: "diag_locate", param: cell_id })
    }
    return
  }
  ops.push(@c.DrawOp::PushClip(hint_rect))
  let draw_at = fn(text : String, baseline : Double, color : UInt32) {
    r5_append_text(
      ops,
      r5_fit_text(text, hint_rect.w - 4.0, hint_size),
      hint_rect.x + 2.0,
      baseline - hint_ascent,
      (hint_rect.w - 4.0).max(4.0),
      hint_size * 1.3,
      hint_size,
      color,
    )
  }
  let first_base = match first_nonempty {
    Some(b) => b
    None => match baselines.get(1) {
      Some(b) => b
      None => fallback_baseline
    }
  }
  if rt_cell.status == CELL_STATUS_ERROR {
    for e in rt_cell.errors {
      let base = match baselines.get(e.line) {
        Some(b) => b
        None => first_base
      }
      draw_at(e.format(), base, colors.error)
    }
    if rt_cell.result_text != "" {
      let base = first_base + hint_size * 1.3
      draw_at("旧值: " + rt_cell.result_text, base, colors.muted)
    }
  } else {
    let hint = rt_cell.result_hint()
    if hint != "" {
      draw_at(hint, first_base, colors.muted)
    }
  }
  ops.push(@c.DrawOp::PopClip)
  if rt_cell.status == CELL_STATUS_ERROR && rt_cell.errors.length() > 0 {
    hits.push({ rect: hint_rect, action: "diag_locate", param: cell_id })
  }
}

///|
fn r5_chart_doc_with_hidden(
  doc : @chart_adapter.ChartDocument,
  hidden : Map[String, Bool],
) -> @chart_adapter.ChartDocument {
  let series : Array[@chart_adapter.ChartSeries] = []
  for s in doc.series {
    let h = match hidden.get(s.id) {
      Some(v) => v
      None => s.hidden
    }
    series.push({ ..s, hidden: h })
  }
  let scatter = match doc.scatter {
    Some(sc) => {
      let h = match hidden.get(sc.id) {
        Some(v) => v
        None => sc.hidden
      }
      Some({ ..sc, hidden: h })
    }
    None => None
  }
  { ..doc, series, scatter }
}

///|
fn AppRuntime::render_chart(
  self : AppRuntime,
  id : String,
  rect : @c.Rect,
  measure : &@c.Measure,
  colors : AppColors,
  dark : Bool,
  ops : Array[@c.DrawOp],
  vectors : Array[@vg.VectorDrawRequest],
  hits : Array[HitTarget],
) -> Unit {
  let rt = match self.model.cells.get(id) {
    Some(r) => r
    None => return
  }
  let raw = match rt.raw_result {
    Some(r) => r
    None => return
  }
  if rt.chart_doc is None {
    match @chart_adapter.chart_document_from_json(raw.stringify()) {
      Ok(doc) => {
        rt.chart_doc = Some(doc)
        rt.chart_domain = Some(doc.resolved_domain())
      }
      Err(diags) => {
        let msg = diags.map(fn(d) { d.to_string() }).join("; ")
        r5_append_text(ops, "图表解析失败: " + msg, rect.x + 8.0, rect.y + 8.0, rect.w - 16.0, 20.0, 12.0, colors.error)
        return
      }
    }
  }
  let doc = match rt.chart_doc {
    Some(d) => d
    None => return
  }
  let doc2 = r5_chart_doc_with_hidden(doc, rt.chart_hidden)
  let theme = if dark {
    @vg.VectorThemeColors::dark()
  } else {
    @vg.VectorThemeColors::light()
  }
  let base = @chart_adapter.ChartSceneOptions::default()
  let opts = {
    ..base,
    width: rect.w.max(80.0),
    height: (rect.h - R5_CHART_CTRL_H).max(80.0),
    theme,
    show_axes: true,
    show_grid: true,
    show_legend: true,
    show_residual: rt.chart_show_residual,
    font_size: 12.0,
    domain_override: rt.chart_domain,
  }
  match doc2.build_scene(opts, measure) {
    Err(e) => {
      r5_append_text(ops, "图表生成失败: " + e, rect.x + 8.0, rect.y + 8.0, rect.w - 16.0, 20.0, 12.0, colors.error)
    }
    Ok(scene_res) => {
      let flat = scene_res.scene.flatten(theme)
      vectors.push(
        @vg.VectorDrawRequest::new(
          flat,
          @vg.VectorTransform::translate(rect.x, rect.y),
          Some(@vg.VectorBounds::from_rect(rect.x, rect.y, rect.w, rect.h)),
        ),
      )
      let stats = scene_res.stats
      let legend = "图表 " +
        stats.series_count.to_string() +
        " 系列/" +
        stats.scatter_points.to_string() +
        " 点/" +
        stats.drawn_segments.to_string() +
        " 段"
      r5_append_text(ops, legend, rect.x + 8.0, rect.y + 2.0, rect.w - 16.0, 16.0, 11.0, colors.muted)
     self.render_chart_controls(id, rect, doc, rt, dark, colors, ops, hits)
    }
  }
}

///|
fn AppRuntime::render_block(
  self : AppRuntime,
  index : Int32,
  row_rect : @c.Rect,
  measure : &@c.Measure,
  colors : AppColors,
  dark : Bool,
  seq_op : Array[@c.DrawOp],
  vectors : Array[@vg.VectorDrawRequest],
  hits : Array[HitTarget],
) -> Result[Unit, String] {
  let cell = self.model.doc.cells[index]
  let id = cell.id
  let rt = match self.model.cells.get(id) {
    Some(r) => r
    None => return Ok(())
  }
  let bx = self.layout.content_x + 12.0
  let by = self.layout.content_y + row_rect.y + R5_BLOCK_MARGIN
  let bw = (self.layout.content_w - 24.0).max(60.0)
  let bh = (row_rect.h - R5_BLOCK_MARGIN * 2.0).max(R5_BLOCK_HEADER_H)
  let block_rect : @c.Rect = { x: bx, y: by, w: bw, h: bh }
  seq_op.push(@c.DrawOp::Fill(block_rect, colors.panel))
  seq_op.push(
    @c.DrawOp::Line(bx, by + bh, bx + bw, by + bh, 1.0, colors.border),
  )
  let focused = self.model.focus_id is Some(fid) && fid == id
  if focused && !cell.collapsed {
    seq_op.push(
      @c.DrawOp::Line(bx, by, bx + bw, by, 1.0, colors.accent),
    )
  }
  let kind_label = match cell.kind {
    CodeBlock => "代码"
    TextBlock => "文本"
    FormulaBlock => "公式"
  }
  let collapsed_label = if cell.collapsed { "+" } else { "-" }
  let header_rect : @c.Rect = { x: bx, y: by, w: bw, h: R5_BLOCK_HEADER_H }
  seq_op.push(@c.DrawOp::Fill(header_rect, if dark { 0xFF141A22U } else { 0xFFF0F3F7U }))
  r5_append_text(
    seq_op,
    collapsed_label + " " + kind_label + " · " + id,
    bx + 8.0,
    by + 4.0,
    (bw - 260.0).max(60.0),
    18.0,
    12.0,
    if focused { colors.accent } else { colors.muted },
  )
  // Header action buttons right aligned.
  let actions : Array[(String, String)] = if cell.kind is CodeBlock {
    let list = [
      ("run_cell", "运行"),
      ("collapse", if cell.collapsed { "展开" } else { "折叠" }),
      ("move_up", "上移"),
      ("move_down", "下移"),
      ("duplicate_block", "复制"),
      ("delete_block", "删除"),
    ]
    if rt.result_kind == "table" && rt.raw_result is Some(_) {
      list.push(("table_preview", "表格"))
    }
    list
  } else {
    [
      ("collapse", if cell.collapsed { "展开" } else { "折叠" }),
      ("move_up", "上移"),
      ("move_down", "下移"),
      ("duplicate_block", "复制"),
      ("delete_block", "删除"),
    ]
  }
  let mut ax = bx + bw - 4.0
  let action_rects : Array[(@c.Rect, String, String)] = []
  for pair in actions {
    let aw = (r5_estimate_text_width(pair.1, 11.0) + 12.0).max(30.0)
    ax = ax - aw
    let ar : @c.Rect = { x: ax, y: by + 3.0, w: aw, h: 18.0 }
    action_rects.push((ar, pair.0, pair.1))
    ax = ax - 4.0
  }
  for item in action_rects {
    let ar = item.0
    seq_op.push(
      @c.DrawOp::Fill(ar, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }),
    )
    r5_append_text(seq_op, item.2, ar.x + 4.0, ar.y + 1.0, ar.w - 4.0, 16.0, 11.0, colors.text)
    hits.push({ rect: ar, action: "cmd_cell", param: item.1 + ":" + id })
  }
  if cell.collapsed {
    return Ok(())
  }
  seq_op.push(@c.DrawOp::PushClip(block_rect))
  let body_y = by + R5_BLOCK_HEADER_H
  let inner_x = bx + 8.0
  let inner_w = self.block_inner_width()
  let font_size = self.model.settings.editor_font_size
  let ed = match self.ensure_editor(id) {
    Ok(e) => e
    Err(e) => {
      r5_append_text(seq_op, "编辑器错误: " + e, inner_x, body_y + 8.0, inner_w, 20.0, 12.0, colors.error)
      seq_op.push(@c.DrawOp::PopClip)
      return Ok(())
    }
  }
  match cell.kind {
    TextBlock => {
      let source_h = self.measured_height(cell.source, font_size, inner_w)
      let text_h = (source_h + R5_EDITOR_PAD * 2.0).max(font_size * 1.6)
      let text_rect : @c.Rect = {
        x: inner_x,
        y: body_y + R5_EDITOR_PAD,
        w: inner_w,
        h: (text_h - R5_EDITOR_PAD * 2.0).max(font_size * 1.2),
      }
      ignore(ed.set_viewport(inner_w, self.layout.dpi, text_rect.h))
      seq_op.push(@c.DrawOp::Fill(
        { x: inner_x, y: body_y + 2.0, w: inner_w, h: (text_h - 4.0).max(10.0) },
        if dark { 0xFF121820U } else { 0xFFFCFDFE },
      ))
      seq_op.push(@c.DrawOp::PushClip(
        { x: inner_x, y: body_y + 2.0, w: inner_w, h: (text_h - 4.0).max(10.0) },
      ))
      let (_, _) = self.render_editor_rows(
        id, ed, cell.source, text_rect, font_size, colors.text, dark, focused, seq_op,
      )
      if cell.source == "" {
        r5_append_text(seq_op, "文本块（点击输入）", text_rect.x + 2.0, text_rect.y + 2.0, text_rect.w, text_rect.h, font_size, colors.muted)
      }
      seq_op.push(@c.DrawOp::PopClip)
      hits.push({ rect: text_rect, action: "editor", param: id })
      if focused {
        let cur = ed.cursor_rect()
        let caret : @c.Rect = {
          x: text_rect.x + cur.x,
          y: text_rect.y + cur.y,
          w: cur.w.max(2.0),
          h: cur.h.max(12.0),
        }
        self.focused_editor_screen = Some(caret)
      }
    }
    FormulaBlock => {
      let source_h = self.measured_height(cell.source, font_size, inner_w)
      let src_h = (source_h + R5_EDITOR_PAD * 2.0).max(font_size * 1.6)
      let text_rect : @c.Rect = {
        x: inner_x,
        y: body_y + R5_EDITOR_PAD,
        w: inner_w,
        h: (src_h - R5_EDITOR_PAD * 2.0).max(font_size * 1.2),
      }
      ignore(ed.set_viewport(inner_w, self.layout.dpi, text_rect.h))
      seq_op.push(@c.DrawOp::Fill(
        { x: inner_x, y: body_y + 2.0, w: inner_w, h: (src_h - 4.0).max(10.0) },
        if dark { 0xFF121820U } else { 0xFFFCFDFE },
      ))
      seq_op.push(@c.DrawOp::PushClip(
        { x: inner_x, y: body_y + 2.0, w: inner_w, h: (src_h - 4.0).max(10.0) },
      ))
      let (_, _) = self.render_editor_rows(
        id, ed, cell.source, text_rect, font_size, colors.text, dark, focused, seq_op,
      )
      if cell.source == "" {
        r5_append_text(seq_op, "LaTeX 公式（点击输入，例如 \\frac{a}{b}）", text_rect.x + 2.0, text_rect.y + 2.0, text_rect.w, text_rect.h, 13.0, colors.muted)
      }
      seq_op.push(@c.DrawOp::PopClip)
      hits.push({ rect: text_rect, action: "editor", param: id })
      if focused {
        let cur = ed.cursor_rect()
        let caret : @c.Rect = {
          x: text_rect.x + cur.x,
          y: text_rect.y + cur.y,
          w: cur.w.max(2.0),
          h: cur.h.max(12.0),
        }
        self.focused_editor_screen = Some(caret)
      }
      let preview_y = body_y + src_h + 6.0
      let preview_rect : @c.Rect = {
        x: inner_x,
        y: preview_y,
        w: inner_w,
        h: self.formula_preview_height(cell).max(20.0),
      }
      seq_op.push(@c.DrawOp::Fill(preview_rect, if dark { 0xFF121820U } else { 0xFFF8FAFC }))
      seq_op.push(@c.DrawOp::PushClip(preview_rect))
      let status_badge = if rt.formula_stale && !rt.formula_ok {
        "旧预览"
      } else if !rt.formula_ok && rt.formula_error != "" {
        "公式错误"
      } else if self.math_pending.get(id).unwrap_or(false) {
        "排版中…"
      } else if self.model.math_fallback {
        "原生降级"
      } else if !self.model.math_engine_ok {
        "原生公式"
      } else {
        "MathJax"
      }
      r5_append_text(
        seq_op,
        status_badge,
        preview_rect.x + 4.0,
        preview_rect.y + preview_rect.h - 16.0,
        160.0,
        14.0,
        10.0,
        if self.model.math_fallback { colors.error } else { colors.muted },
      )
      match self.math_layouts.get(id) {
        Some(layout) => {
          if layout.vector_scene.items.length() > 0 {
            let theme = if dark {
              @vg.VectorThemeColors::dark()
            } else {
              @vg.VectorThemeColors::light()
            }
            let flat = layout.vector_scene.flatten(theme)
            vectors.push(
              @vg.VectorDrawRequest::new(
                flat,
                @vg.VectorTransform::translate(preview_rect.x + 8.0, preview_rect.y + 6.0),
                Some(@vg.VectorBounds::from_rect(preview_rect.x, preview_rect.y, preview_rect.w, preview_rect.h)),
              ),
            )
          }
          if !rt.formula_ok && rt.formula_error != "" {
            r5_append_text(
              seq_op,
              r5_fit_text(rt.formula_error, preview_rect.w - 16.0, 11.0),
              preview_rect.x + 8.0,
              preview_rect.y + 2.0,
              preview_rect.w - 12.0,
              16.0,
              11.0,
              colors.error,
            )
          }
        }
        None => {
          let msg = if rt.formula_error != "" {
            rt.formula_error
          } else if self.math_pending.get(id).unwrap_or(false) {
            "公式排版中…"
          } else {
            "输入公式以预览"
          }
          r5_append_text(
            seq_op,
            r5_fit_text(msg, preview_rect.w - 16.0, 12.0),
            preview_rect.x + 8.0,
            preview_rect.y + 8.0,
            preview_rect.w - 16.0,
            preview_rect.h - 20.0,
            12.0,
            if rt.formula_error != "" { colors.error } else { colors.muted },
          )
        }
      }
      seq_op.push(@c.DrawOp::PopClip)
    }
    CodeBlock => {
      let source_w = self.source_col_width(CodeBlock)
      let body_h = self.code_body_height(cell, rt)
      let stacked = self.narrow_hint_lines(rt) > 0.0
      let source_area_h = if stacked {
        (body_h - self.narrow_hint_lines(rt)).max(font_size * 1.6)
      } else {
        body_h
      }
      let text_rect : @c.Rect = {
        x: inner_x,
        y: body_y + R5_EDITOR_PAD,
        w: source_w,
        h: (source_area_h - R5_EDITOR_PAD * 2.0).max(font_size * 1.2),
      }
      ignore(ed.set_viewport(source_w, self.layout.dpi, text_rect.h))
      seq_op.push(@c.DrawOp::Fill(
        { x: inner_x, y: body_y + 2.0, w: source_w, h: (source_area_h - 4.0).max(10.0) },
        if dark { 0xFF121820U } else { 0xFFFCFDFE },
      ))
      seq_op.push(@c.DrawOp::PushClip(
        { x: inner_x, y: body_y + 2.0, w: source_w, h: (source_area_h - 4.0).max(10.0) },
      ))
      let (baselines, first_nonempty) = self.render_editor_rows(
        id, ed, cell.source, text_rect, font_size, colors.text, dark, focused, seq_op,
      )
      if cell.source == "" {
        r5_append_text(
          seq_op,
          "输入语句，例如 m = 81 +/- 0.3 g（Enter 运行，Shift+Enter 换行）",
          text_rect.x + 2.0,
          text_rect.y + 2.0,
          text_rect.w,
          text_rect.h,
          font_size,
          colors.muted,
        )
      }
      seq_op.push(@c.DrawOp::PopClip)
      hits.push({ rect: text_rect, action: "editor", param: id })
      if focused {
        let cur = ed.cursor_rect()
        let caret : @c.Rect = {
          x: text_rect.x + cur.x,
          y: text_rect.y + cur.y,
          w: cur.w.max(2.0),
          h: cur.h.max(12.0),
        }
        self.focused_editor_screen = Some(caret)
      }
      let hint_size = 13.0
      if stacked {
        let hint_rect : @c.Rect = {
          x: inner_x,
          y: body_y + source_area_h + 2.0,
          w: inner_w,
          h: (body_h - source_area_h - 2.0).max(16.0),
        }
        r5_draw_hints(
          self, id, rt, hint_rect, baselines, first_nonempty, hint_size, colors, true, seq_op, hits,
        )
      } else {
        let hint_x = inner_x + source_w + R5_HINT_GAP
        let hint_w = (inner_x + inner_w - hint_x).max(20.0)
        let hint_rect : @c.Rect = {
          x: hint_x,
          y: body_y + 2.0,
          w: hint_w,
          h: (source_area_h - 4.0).max(20.0),
        }
        seq_op.push(@c.DrawOp::Line(hint_x - R5_HINT_GAP * 0.5, body_y + 4.0, hint_x - R5_HINT_GAP * 0.5, body_y + source_area_h - 4.0, 1.0, colors.border))
        r5_draw_hints(
          self, id, rt, hint_rect, baselines, first_nonempty, hint_size, colors, false, seq_op, hits,
        )
      }
      // Embedded chart for scatter results.
      if rt.result_kind == "scatter" && rt.raw_result is Some(_) {
        let chart_rect : @c.Rect = {
          x: inner_x,
          y: body_y + body_h + 4.0,
          w: inner_w,
          h: (R5_CHART_H - 4.0 + R5_CHART_CTRL_H).max(80.0),
        }
        seq_op.push(@c.DrawOp::Fill(chart_rect, if dark { 0xFF121820U } else { 0xFFF8FAFC }))
        seq_op.push(@c.DrawOp::PushClip(chart_rect))
        hits.push({ rect: chart_rect, action: "chart_area", param: id })
        self.render_chart(id, chart_rect, measure, colors, dark, seq_op, vectors, hits)
        seq_op.push(@c.DrawOp::PopClip)
        self.chart_rects.set(id, chart_rect)
      }
      // Embedded table result.
      if rt.result_kind == "table" && rt.raw_result is Some(_) {
        let display = match rt.table_view {
          Some(d) => d
          None =>
            match rt.raw_result {
              Some(raw) => {
                let d = r5_table_view_for(self.model.doc, id, raw)
                rt.table_view = Some(d)
                d
              }
              None => {
                let empty : TableDisplay = {
                  cell_id: id,
                  title: "",
                  domain: "",
                  row_keys: [],
                  row_count: 0,
                  columns: [],
                  hidden_column_count: 0,
                  total_column_count: 0,
                }
                empty
              }
            }
        }
        let table_rect : @c.Rect = {
          x: inner_x,
          y: body_y + body_h + 4.0,
          w: inner_w,
          h: (self.table_embed_height(rt) - 6.0).max(52.0),
        }
        self.render_table_embedded(
          id, display, table_rect, colors, dark, seq_op, hits,
        )
      }
    }
  }
  seq_op.push(@c.DrawOp::PopClip)
  Ok(())
}

///|
fn AppRuntime::sidebar_lines(self : AppRuntime) -> Array[String] {
  let lines : Array[String] = []
  let id = match self.model.selected_id {
    Some(v) => v
    None => return ["未选择块"]
  }
  let cell = match self.model.doc.find_cell(id) {
    Some(c) => c
    None => return ["块不存在"]
  }
  let rt = match self.model.cells.get(id) {
    Some(r) => r
    None => return ["无状态"]
  }
  lines.push("详情 · " + cell.kind.label() + " · " + id)
  lines.push("状态: " + rt.status)
  if rt.result_text != "" {
    lines.push("结果: " + rt.result_text)
  }
  for e in rt.errors {
    lines.push("错误: " + e.format())
  }
  match rt.raw_result {
    Some(raw) => {
      match raw {
        @json.Json::Object(m) => {
          let kind = json_str_or(m, "kind", "")
          if kind == "scatter" {
            let counts = match rt.chart_doc {
              Some(d) =>
                "系列 " +
                d.series.length().to_string() +
                "，散点 " +
                d.error_bars.length().to_string() +
                " 误差异常条"
              None => "图表载荷"
            }
            lines.push("图表: " + counts)
            match rt.chart_doc {
              Some(d) => {
                lines.push("叠加曲线: " + d.series.length().to_string() + " 条")
                for s in d.series {
                  let hid = match rt.chart_hidden.get(s.id) {
                    Some(v) => v
                    None => s.hidden
                  }
                  lines.push(
                    "系列 " +
                    s.id +
                    ": " +
                    s.name +
                    " [" +
                    s.style +
                    "] 段=" +
                    s.segments.length().to_string() +
                    (if hid { " (隐藏)" } else { "" }),
                  )
                }
              }
              None => ()
            }
            match json_get_object(m, "fitnl") {
              Some(fm) => {
                let init = r5_fit_initial_from_source(cell.source)
                lines.append(fit_summary_lines_with_init(fm, init))
              }
              None => ()
            }
            match json_get_object(m, "spectrum") {
              Some(sp) => {
                let init = r5_peakfit_initial_from_source(cell.source)
                lines.append(spectrum_summary_lines_with_init(sp, init))
              }
              None => ()
            }
          } else if kind == "table" {
            let rows = match json_get_array(m, "rowKeys") {
              Some(a) => a.length()
              None => 0
            }
            let cols = match json_get_array(m, "columns") {
              Some(a) => a.length()
              None => 0
            }
            lines.push("表格: " + rows.to_string() + " 行 × " + cols.to_string() + " 列")
          } else if kind == "solution" {
            lines.push("求解: " + json_str_or(m, "summary", json_str_or(m, "status", "")))
          }
        }
        _ => ()
      }
      let raw_text = raw.stringify()
      let chunks = r5_wrap_text(raw_text, 60)
      lines.push("原始 JSON:")
      for i = 0; i < chunks.length() && i < 60; i = i + 1 {
        lines.push(chunks[i])
      }
    }
    None => ()
  }
  lines
}

///|
fn r5_wrap_text(text : String, width : Int) -> Array[String] {
  let out : Array[String] = []
  let chars = text.to_array()
  let mut sb = StringBuilder::new()
  let mut count = 0
  for c in chars {
    sb.write_char(c)
    count = count + 1
    if count >= width || c == '\n' {
      out.push(sb.to_string())
      sb = StringBuilder::new()
      count = 0
    }
  }
  if sb.to_string() != "" {
    out.push(sb.to_string())
  }
  out
}
///|
fn AppRuntime::render_chart_controls(
  self : AppRuntime,
  id : String,
  rect : @c.Rect,
  doc : @chart_adapter.ChartDocument,
  rt : CellRuntime,
  dark : Bool,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  let strip_y = rect.y + rect.h - R5_CHART_CTRL_H
  let strip : @c.Rect = {
    x: rect.x,
    y: strip_y,
    w: rect.w,
    h: R5_CHART_CTRL_H,
  }
  let box_fill = if dark { 0xFF222C38U } else { 0xFFE5E7EBU }
  ops.push(@c.DrawOp::Fill(strip, if dark { 0xFF141B24U } else { 0xFFF1F5F9U }))
  ops.push(@c.DrawOp::Line(strip.x, strip_y, strip.x + strip.w, strip_y, 1.0, colors.border))
  ops.push(@c.DrawOp::PushClip(strip))
  let mut cx = strip.x + 4.0
  let limit_x = strip.x + strip.w - 178.0
  for s in doc.series {
    let hidden = match rt.chart_hidden.get(s.id) {
      Some(v) => v
      None => s.hidden
    }
    let label = if s.legend != "" {
      s.legend
    } else if s.name != "" {
      s.name
    } else {
      s.id
    }
    let chip_w = (24.0 + label.length().to_double() * 7.0).min(130.0).max(52.0)
    if cx + chip_w > limit_x {
      break
    }
    let chip : @c.Rect = { x: cx, y: strip_y + 2.0, w: chip_w, h: 18.0 }
    ops.push(@c.DrawOp::Fill(chip, box_fill))
    let mark = if hidden { "○ " } else { "● " }
    r5_append_text(ops, r5_fit_text(mark + label, chip.w - 6.0, 10.5), chip.x + 3.0, chip.y + 2.0, chip.w - 6.0, 14.0, 10.5, if hidden { colors.muted } else { colors.text })
    hits.push({ rect: chip, action: "chart_ctrl", param: "series|" + id + "|" + s.id })
    cx = cx + chip_w + 4.0
  }
  match doc.scatter {
    Some(sc) => {
      let hidden = match rt.chart_hidden.get(sc.id) {
        Some(v) => v
        None => sc.hidden
      }
      let label = if sc.legend != "" { sc.legend } else { sc.name }
      let chip_w = (24.0 + label.length().to_double() * 7.0).min(130.0).max(52.0)
      if cx + chip_w <= limit_x {
        let chip : @c.Rect = { x: cx, y: strip_y + 2.0, w: chip_w, h: 18.0 }
        ops.push(@c.DrawOp::Fill(chip, box_fill))
        let mark = if hidden { "○ " } else { "● " }
        r5_append_text(ops, r5_fit_text(mark + label, chip.w - 6.0, 10.5), chip.x + 3.0, chip.y + 2.0, chip.w - 6.0, 14.0, 10.5, if hidden { colors.muted } else { colors.text })
        hits.push({ rect: chip, action: "chart_ctrl", param: "series|" + id + "|" + sc.id })
        cx = cx + chip_w + 4.0
      }
    }
    None => ()
  }
  if doc.residuals is Some(_) {
    let btn : @c.Rect = { x: cx, y: strip_y + 2.0, w: 52.0, h: 18.0 }
    let active = rt.chart_show_residual
    ops.push(@c.DrawOp::Fill(btn, if active { colors.accent } else { box_fill }))
    r5_append_text(ops, "残差", btn.x + 12.0, btn.y + 2.0, 40.0, 14.0, 10.5, if active { 0xFFFFFFFFU } else { colors.text })
    hits.push({ rect: btn, action: "chart_ctrl", param: "residual|" + id + "|0" })
    cx = cx + 56.0
  }
  let reset : @c.Rect = { x: cx, y: strip_y + 2.0, w: 48.0, h: 18.0 }
  ops.push(@c.DrawOp::Fill(reset, box_fill))
  r5_append_text(ops, "复位", reset.x + 10.0, reset.y + 2.0, 36.0, 14.0, 10.5, colors.text)
  hits.push({ rect: reset, action: "chart_ctrl", param: "reset|" + id + "|0" })
  r5_append_text(
    ops,
    r5_fit_text("Ctrl+滚轮缩放 · 拖动平移 · 双击复位", 170.0, 10.0),
    strip.x + strip.w - 174.0,
    strip_y + 4.0,
    170.0,
    14.0,
    10.0,
    colors.muted,
  )
  ops.push(@c.DrawOp::PopClip)
}
