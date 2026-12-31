// R5 rendering and layout: responsive toolbar/menu, virtualized worksheet
// blocks, code/text/formula content, right-side gray hints, charts, details
// sidebar, status bar and transient overlays. All coordinates are client DIP.

///|
fn r5_estimate_text_width(text : String, size : Double) -> Double {
  let mut w = 0.0
  for c in text.to_array() {
    w = w + (if c.to_int() > 127 { size } else { size * 0.58 })
  }
  w
}

///|
fn r5_fit_text(text : String, max_w : Double, size : Double) -> String {
  if r5_estimate_text_width(text, size) <= max_w {
    return text
  }
  let chars = text.to_array()
  let sb = StringBuilder::new()
  let mut w = 0.0
  let limit = (max_w - size * 1.2).max(0.0)
  for c in chars {
    let cw = if c.to_int() > 127 { size } else { size * 0.58 }
    if w + cw > limit {
      break
    }
    sb.write_char(c)
    w = w + cw
  }
  sb.write_char('…')
  sb.to_string()
}

///|
fn r5_layout_toolbar(
  width : Double,
  start_y : Double,
) -> (Double, Array[HitTarget]) {
  let hits : Array[HitTarget] = []
  let specs = toolbar_specs()
  let gap = 6.0
  let pad = 8.0
  let mut x = pad
  let mut y = start_y + 4.0
  let mut row_count = 1
  for spec in specs {
    let w = (r5_estimate_text_width(spec.label, 12.5) + 18.0).max(40.0)
    if x + w > width - pad && x > pad {
      x = pad
      y = y + R5_TOOLBAR_BTN_H + 4.0
      row_count = row_count + 1
    }
    let rect : @c.Rect = { x, y, w, h: R5_TOOLBAR_BTN_H }
    hits.push({ rect, action: "cmd", param: spec.command })
    x = x + w + gap
  }
  let h = row_count.to_double() * (R5_TOOLBAR_BTN_H + 4.0) + 4.0
  (h, hits)
}

///|
fn r5_layout_menu(width : Double) -> Array[HitTarget] {
  let hits : Array[HitTarget] = []
  let specs = menu_specs()
  let mut x = 8.0
  for pair in specs {
    let label = pair.0
    let w = (r5_estimate_text_width(label, 12.0) + 16.0).max(36.0)
    let rect : @c.Rect = { x, y: 0.0, w, h: R5_MENU_H }
    hits.push({ rect, action: "menu", param: label })
    x = x + w
    if x > width - 8.0 {
      break
    }
  }
  hits
}

///|
fn AppRuntime::content_width_for(self : AppRuntime, width : Double) -> Double {
  let sidebar = self.model.settings.sidebar_visible && width >= 760.0
  let sidebar_w = if sidebar { (width * 0.32).min(380.0).max(220.0) } else { 0.0 }
  (width - sidebar_w).max(200.0)
}

///|
fn AppRuntime::compute_layout(self : AppRuntime) -> Unit {
  let info = self.host.window_info()
  let width = info.width_dip.max(200.0)
  let height = info.height_dip.max(120.0)
  let menu_h = R5_MENU_H
  let (toolbar_h, toolbar_hits) = r5_layout_toolbar(width, menu_h)
  let banner_h = if self.model.banner != "" {
    let lines = self.model.banner.split("\n").to_array()
    (lines.length().max(1).to_double() * 18.0 + 10.0).min(96.0)
  } else {
    0.0
  }
  let status_h = R5_STATUS_H
  let sidebar_visible = self.model.settings.sidebar_visible && width >= 760.0
  let sidebar_w = if sidebar_visible {
    (width * 0.32).min(380.0).max(220.0)
  } else {
    0.0
  }
  let content_x = 0.0
  let content_y = menu_h + toolbar_h + banner_h
  let content_w = (width - sidebar_w).max(200.0)
  let content_h = (height - content_y - status_h).max(40.0)
  self.layout = {
    width,
    height,
    dpi: info.dpi,
    scale: info.scale,
    menu_h,
    toolbar_h,
    banner_h,
    status_h,
    content_x,
    content_y,
    content_w,
    content_h,
    sidebar: {
      x: content_x + content_w,
      y: content_y,
      w: sidebar_w,
      h: content_h,
    },
    sidebar_visible,
    sidebar_w,
    toolbar_hits,
    menu_hits: r5_layout_menu(width),
  }
}

///|
fn AppRuntime::block_inner_width(self : AppRuntime) -> Double {
  (self.layout.content_w - 24.0 - 16.0).max(60.0)
}

///|
fn AppRuntime::source_col_width(self : AppRuntime, kind : BlockKind) -> Double {
  let inner_w = self.block_inner_width()
  match kind {
    CodeBlock =>
      if inner_w >= 460.0 {
        ((inner_w - R5_HINT_GAP) * 0.58).max(160.0)
      } else {
        inner_w
      }
    _ => inner_w
  }
}

///|
fn AppRuntime::measured_height(self : AppRuntime, text : String, font_size : Double, max_w : Double) -> Double {
  if text == "" {
    return font_size * 1.35
  }
  let engine = self.host.text_engine()
  match engine.try_measure(text, font_size, max_w) {
    Ok(layout) => if layout.height > 0.0 { layout.height } else { font_size * 1.35 }
    Err(_) => {
      let lines = text.split("\n").to_array()
      lines.length().to_double().max(1.0) * font_size * 1.35
    }
  }
}

///|
fn AppRuntime::narrow_hint_lines(self : AppRuntime, rt : CellRuntime) -> Double {
  if rt.kind != CodeBlock {
    return 0.0
  }
  if self.source_col_width(CodeBlock) < self.block_inner_width() - 0.5 {
    return 0.0
  }
  let mut n = 0
  if rt.status == CELL_STATUS_ERROR {
    n = rt.errors.length().max(1)
    if rt.result_text != "" {
      n = n + 1
    }
  } else if rt.result_hint() != "" {
    n = 1
  }
  n.to_double() * 17.0
}

///|
fn AppRuntime::code_body_height(self : AppRuntime, cell : DocCell, rt : CellRuntime) -> Double {
  let font_size = self.model.settings.editor_font_size
  let source_w = self.source_col_width(CodeBlock)
  let source_h = self.measured_height(cell.source, font_size, source_w)
  let stacked = self.narrow_hint_lines(rt)
  (source_h + R5_EDITOR_PAD * 2.0).max(stacked + 8.0).max(font_size * 1.6)
}

///|
/// Extracts the TeX source and display/inline mode from a formula block.
/// `$...$` and `\(...\)` render inline; `$$...$$`, `\[...\]` and bare TeX
/// render as display math. Optional cell field `formulaDisplay`
/// ("inline"/"display") overrides the delimiter heuristic.
pub fn formula_source_mode(cell : DocCell) -> (String, Bool) {
  let raw = cell.source.trim().to_owned()
  let from_field = match cell.fields.get("formulaDisplay") {
    Some(@json.Json::String(s)) if s == "inline" => Some(false)
    Some(@json.Json::String(s)) if s == "display" => Some(true)
    _ => None
  }
  let (tex, by_delim) = if raw.length() >= 4 && raw.has_prefix("$$") && raw.has_suffix("$$") {
    (raw[2:raw.length() - 2].trim().to_owned(), true)
  } else if raw.length() >= 4 && raw.has_prefix("\\[") && raw.has_suffix("\\]") {
    (raw[2:raw.length() - 2].trim().to_owned(), true)
  } else if raw.length() >= 2 && raw.has_prefix("$") && raw.has_suffix("$") {
    (raw[1:raw.length() - 1].trim().to_owned(), false)
  } else if raw.length() >= 4 && raw.has_prefix("\\(") && raw.has_suffix("\\)") {
    (raw[2:raw.length() - 2].trim().to_owned(), false)
  } else {
    (raw, true)
  }
  let display = match from_field {
    Some(v) => v
    None => by_delim
  }
  (tex, display)
}

///|
fn AppRuntime::formula_preview_height(self : AppRuntime, cell : DocCell) -> Double {
  match self.math_layouts.get(cell.id) {
    Some(layout) => (layout.height + 18.0).max(44.0)
    None => 48.0
  }
}

///|
fn AppRuntime::block_height(self : AppRuntime, cell : DocCell, rt : CellRuntime) -> Double {
  if cell.collapsed {
    return R5_BLOCK_HEADER_H + R5_BLOCK_MARGIN * 2.0
  }
  let font_size = self.model.settings.editor_font_size
  let inner_w = self.block_inner_width()
  let body = match cell.kind {
    CodeBlock => {
      let base = self.code_body_height(cell, rt)
      let chart_h = match rt.raw_result {
        Some(raw) if rt.result_kind == "scatter" => R5_CHART_H + 8.0 + R5_CHART_CTRL_H
        _ => 0.0
      }
      let table_h = if rt.result_kind == "table" && rt.raw_result is Some(_) {
        self.table_embed_height(rt) + 6.0
      } else {
        0.0
      }
      base + chart_h + table_h
    }
    TextBlock => {
      let h = self.measured_height(cell.source, font_size, inner_w)
      (h + R5_EDITOR_PAD * 2.0).max(font_size * 1.6)
    }
    FormulaBlock => {
      let source_h = self.measured_height(cell.source, font_size, inner_w)
      let src = (source_h + R5_EDITOR_PAD * 2.0).max(font_size * 1.6)
      src + 6.0 + self.formula_preview_height(cell)
    }
  }
  R5_BLOCK_HEADER_H + body + R5_BLOCK_MARGIN * 2.0
}

///|
fn AppRuntime::ensure_formula_requests(self : AppRuntime) -> Bool {
  let mut any_pending = false
  for cell in self.model.doc.cells {
    if cell.kind != FormulaBlock {
      continue
    }
    let (tex, display) = formula_source_mode(cell)
    let key = (if display { "D:" } else { "I:" }) + tex
    let trimmed = tex
    let expected = match self.math_requested.get(cell.id) {
      Some(prev) => prev
      None => ""
    }
    if tex == "" {
      if expected != key {
        self.math_requested.set(cell.id, key)
      }
      self.math_pending.set(cell.id, false)
      continue
    }
    if expected != key {
      self.math_requested.set(cell.id, key)
      self.math_pending.set(cell.id, true)
      let ok = self.math.prefetch_async(tex, display, cell.source.length().to_int64())
      if !ok {
        self.math_pending.set(cell.id, false)
      }
      any_pending = true
    }
    if self.math_pending.get(cell.id).unwrap_or(false) {
      any_pending = true
    }
  }
  any_pending
}

///|
fn AppRuntime::pump_formula_previews(self : AppRuntime) -> Bool {
  let pending = self.ensure_formula_requests()
  let pumped = self.math.pump_async()
  if pumped > 0L {
    self.dirty = true
  }
  let mut still_pending = false
  for cell in self.model.doc.cells {
    if cell.kind != FormulaBlock {
      continue
    }
    let (trimmed, display) = formula_source_mode(cell)
    let rt = match self.model.cells.get(cell.id) {
      Some(r) => r
      None => continue
    }
    if trimmed == "" {
      rt.formula_ok = false
      rt.formula_error = ""
      rt.formula_stale = false
      self.math_pending.set(cell.id, false)
      self.math_layouts.remove(cell.id)
      self.math_errors.remove(cell.id)
      continue
    }
    let opts = {
      ..@math_typeset.MathRenderOptions::default(display),
      font_size_dip: 18.0,
      color: @vg.ThemeForeground,
    }.with_width((self.block_inner_width() - 16.0).max(40.0))
    let measure = self.host.as_measure()
    match
      self.math.layout_latex_cached(
        trimmed, opts, measure, cell.source.length().to_int64(),
      ) {
      Some(res) => {
        self.math_pending.set(cell.id, false)
        if !res.layout.has_errors() && res.layout.height > 0.0 {
          self.math_layouts.set(cell.id, res.layout)
          self.math_errors.remove(cell.id)
          rt.formula_ok = true
          rt.formula_error = ""
          rt.formula_stale = false
          rt.formula_source_version = cell.source.length().to_int64()
        } else {
          let msg = res.layout.diagnostics.map(fn(d) { d.message }).join("; ")
          let diag = if res.diagnostic != "" {
            res.diagnostic + " " + msg
          } else if msg != "" {
            msg
          } else {
            "公式排版错误"
          }
          self.math_errors.set(cell.id, diag)
          rt.formula_ok = false
          rt.formula_error = diag
          rt.formula_stale = self.math_layouts.contains(cell.id)
          rt.formula_source_version = cell.source.length().to_int64()
        }
        if res.fallback {
          self.model.math_fallback = true
          self.model.math_engine_ok = false
        } else if self.math.is_mathjax_ready() {
          self.model.math_fallback = false
          self.model.math_engine_ok = true
        }
      }
      None => {
        if self.math_pending.get(cell.id).unwrap_or(false) {
          still_pending = true
          if self.math_layouts.contains(cell.id) {
            rt.formula_stale = true
          }
        } else {
          // Worker not ready / fallback: produce explicit result via cached path.
          let res = self.math.layout_latex(
            trimmed, opts, measure, cell.source.length().to_int64(),
          )
          if !res.layout.has_errors() && res.layout.height > 0.0 {
            self.math_layouts.set(cell.id, res.layout)
            rt.formula_ok = true
            rt.formula_error = ""
            rt.formula_stale = false
           if res.fallback {
             self.model.math_fallback = true
             self.model.math_engine_ok = false
           } else if self.math.is_mathjax_ready() {
             self.model.math_fallback = false
             self.model.math_engine_ok = true
           }
          } else {
            let msg = res.layout.diagnostics.map(fn(d) { d.message }).join("; ")
            let diag = if res.diagnostic != "" {
              res.diagnostic
            } else if msg != "" {
              msg
            } else {
              "公式排版错误"
            }
            self.math_errors.set(cell.id, diag)
            rt.formula_ok = false
            rt.formula_error = diag
            rt.formula_stale = self.math_layouts.contains(cell.id)
           if res.fallback {
             self.model.math_fallback = true
             self.model.math_engine_ok = false
           } else if self.math.is_mathjax_ready() {
             self.model.math_fallback = false
             self.model.math_engine_ok = true
           }
          }
        }
      }
    }
  }
  if pending && still_pending {
    self.dirty = true
  }
  still_pending || self.math.has_pending_async()
}

///|
fn AppRuntime::sync_block_heights(self : AppRuntime) -> Result[Unit, String] {
  let cells = self.model.doc.cells
  let n = cells.length()
  let heights : Array[Double] = []
  for i in 0..<n {
    let cell = cells[i]
    let rt = match self.model.cells.get(cell.id) {
      Some(r) => r
      None => {
        let r = CellRuntime::make(cell.id, cell.kind)
        self.model.cells[cell.id] = r
        r
      }
    }
    heights.push(self.block_height(cell, rt))
  }
  if self.last_repaint_height_cache.length() != n {
    self.view.set_count(n)
    for i in 0..<n {
      ignore(self.view.set_row_height_raw(i, heights[i]))
    }
  } else {
    for i in 0..<n {
      let old = self.last_repaint_height_cache[i]
      if (old - heights[i]).abs() > 0.5 {
        ignore(self.view.set_row_height_raw(i, heights[i]))
      }
    }
  }
  self.last_repaint_height_cache = heights
  match self.view.set_viewport(self.layout.content_w, self.layout.content_h) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.view.set_dpi(self.layout.dpi) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let rep = match self.view.sync() {
    Err(e) => return Err("virtual list: " + e)
    Ok(r) => r
  }
  self.last_visible_first = rep.first
  self.last_visible_last = rep.last_exclusive
  Ok(())
}
