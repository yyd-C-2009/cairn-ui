// R5 phase 2 native table rendering, preview overlay and standalone export.

///|
pub const R5_TABLE_HEADER_H : Double = 28.0

///|
pub const R5_TABLE_ROW_H : Double = 24.0

///|
pub const R5_TABLE_CELL_SIZE : Double = 11.5

///|
fn AppRuntime::r5_table_measure_w(
  self : AppRuntime,
  text : String,
  size : Double,
) -> Double {
  let flat = r5_strip_newlines(text)
  if flat == "" {
    return 0.0
  }
  match self.host.text_engine().try_measure(flat, size, 0.0) {
    Ok(l) => if l.width > 0.0 { l.width } else { r5_estimate_text_width(flat, size) }
    Err(_) => r5_estimate_text_width(flat, size)
  }
}

///|
fn AppRuntime::table_column_widths(
  self : AppRuntime,
  display : TableDisplay,
) -> (Array[Double], Double) {
  let widths : Array[Double] = []
  let mut total = 0.0
  let sample_rows = display.row_count.min(300)
  for c in display.columns {
    let mut w = self.r5_table_measure_w(c.title, 11.0) + 18.0
    if c.unit != "" {
      w = self.r5_table_measure_w(c.title + " (" + c.unit + ")", 11.0) + 18.0
    }
    for r = 0; r < sample_rows; r = r + 1 {
      if r < c.cells.length() {
        let t = c.cells[r].text
        if t != "" {
          let cw = self.r5_table_measure_w(t, R5_TABLE_CELL_SIZE) + 18.0
          if cw > w {
            w = cw
          }
        }
      }
    }
    let clamped = w.max(56.0).min(300.0)
    widths.push(clamped)
    total = total + clamped
  }
  (widths, total)
}

///|
fn r5_table_looks_numeric(text : String) -> Bool {
  let t = text.trim().to_owned()
  if t == "" || t == "—" {
    return false
  }
  let mut digits = 0
  for c in t {
    let code = c.to_int()
    let ok = (code >= 48 && code <= 57) || c == '.' || c == '+' ||
      c == '-' || c == '±' || c == '×' || c == '^' || c == '(' || c == ')' ||
      c == ' ' || c == 'e' || c == 'E' || c == '%'
    if !ok {
      return false
    }
    if code >= 48 && code <= 57 {
      digits = digits + 1
    }
  }
  digits > 0
}

///|
fn r5_table_align_for(col : TableDisplayColumn) -> String {
  if col.align == "left" || col.align == "right" || col.align == "center" {
    return col.align
  }
  let mut any = false
  let mut all_num = true
  for cell in col.cells {
    if cell.text != "" && cell.text != "—" {
      any = true
      if !r5_table_looks_numeric(cell.text) {
        all_num = false
        break
      }
    }
  }
  if any && all_num {
    "right"
  } else {
    "left"
  }
}

///|
fn r5_table_header_label(display : TableDisplay, col_idx : Int) -> String {
  display.header_text(col_idx)
}

///|
fn r5_table_draw_grid_region(
  self : AppRuntime,
  display : TableDisplay,
  widths : Array[Double],
  grid : @c.Rect,
  header_h : Double,
  row_h : Double,
  scroll_x : Double,
  scroll_y : Double,
  colors : AppColors,
  dark : Bool,
  ops : Array[@c.DrawOp],
) -> Unit {
  if display.columns.length() == 0 {
    return
  }
  let total_w : Double = {
    let mut s = 0.0
    for w in widths {
      s = s + w
    }
    s
  }
  let body_h = (grid.h - header_h).max(0.0)
  let header_rect : @c.Rect = {
    x: grid.x,
    y: grid.y,
    w: grid.w,
    h: header_h,
  }
  ops.push(@c.DrawOp::Fill(header_rect, if dark { 0xFF1F2937U } else { 0xFFEFF3F8U }))
  ops.push(@c.DrawOp::PushClip(grid))
  // Header row (fixed vertically, scrolls horizontally).
  let mut hx = grid.x - scroll_x
  for i = 0; i < display.columns.length(); i = i + 1 {
    let w = widths[i]
    let hr : @c.Rect = { x: hx, y: grid.y, w, h: header_h }
    if hx + w >= grid.x - 1.0 && hx <= grid.x + grid.w + 1.0 {
      ops.push(@c.DrawOp::Fill(hr, if dark { 0xFF1F2937U } else { 0xFFEFF3F8U }))
      let label = r5_fit_text(r5_table_header_label(display, i), w - 10.0, 11.0)
      r5_append_text(ops, label, hx + 5.0, grid.y + 5.0, w - 10.0, 18.0, 11.0, colors.text)
      ops.push(@c.DrawOp::Line(hx + w, grid.y + 2.0, hx + w, grid.y + header_h - 2.0, 1.0, colors.border))
    }
    hx = hx + w
  }
  ops.push(@c.DrawOp::Line(grid.x, grid.y + header_h, grid.x + grid.w, grid.y + header_h, 1.0, colors.border))
  // Body rows.
  let body : @c.Rect = {
    x: grid.x,
    y: grid.y + header_h,
    w: grid.w,
    h: body_h,
  }
  if body_h > 1.0 {
    ops.push(@c.DrawOp::PushClip(body))
    let row_pitch = row_h.max(12.0)
    let first = ((scroll_y / row_pitch).floor().to_int()).max(0)
    let mut r = first
    while r < display.row_count {
      let ry = body.y + r.to_double() * row_pitch - scroll_y
      if ry > body.y + body.h + 1.0 {
        break
      }
      if ry + row_pitch >= body.y - 1.0 {
        if r % 2 == 1 {
          ops.push(@c.DrawOp::Fill(
            { x: grid.x, y: ry, w: grid.w, h: row_pitch },
            if dark { 0xFF151C25U } else { 0xFFF8FAFCU },
          ))
        }
        let mut cx = grid.x - scroll_x
        for i = 0; i < display.columns.length(); i = i + 1 {
          let w = widths[i]
          if cx + w >= grid.x - 1.0 && cx <= grid.x + grid.w + 1.0 {
            let col = display.columns[i]
            let cell = if r < col.cells.length() {
              col.cells[r]
            } else {
              { text: "—", state: "missing" }
            }
            let align = r5_table_align_for(col)
            let avail = (w - 10.0).max(8.0)
            let disp = r5_fit_text(cell.text, avail, R5_TABLE_CELL_SIZE)
            let color = if cell.state == "missing" {
              colors.muted
            } else if cell.state == "unselected" {
              colors.error
            } else if cell.state == "hidden" {
              colors.muted
            } else {
              colors.text
            }
            let tw = self.r5_table_measure_w(disp, R5_TABLE_CELL_SIZE)
            let tx = if align == "right" {
              cx + w - 5.0 - tw.min(avail)
            } else if align == "center" {
              cx + 5.0 + ((avail - tw) * 0.5).max(0.0)
            } else {
              cx + 5.0
            }
            r5_append_text(ops, disp, tx, ry + 3.0, w - 10.0, row_pitch - 4.0, R5_TABLE_CELL_SIZE, color)
            ops.push(@c.DrawOp::Line(cx + w, ry + 2.0, cx + w, ry + row_pitch - 2.0, 1.0, colors.border))
          }
          cx = cx + w
        }
      }
      r = r + 1
    }
    ops.push(@c.DrawOp::PopClip)
  }
  let _ = total_w
  ops.push(@c.DrawOp::PopClip)
}

///|
pub fn AppRuntime::table_embed_height(self : AppRuntime, rt : CellRuntime) -> Double {
  let display = match rt.table_view {
    Some(d) => d
    None => return 0.0
  }
  let rows = display.row_count.min(8)
  R5_TABLE_HEADER_H + rows.to_double() * R5_TABLE_ROW_H + 24.0
}

///|
pub fn AppRuntime::render_table_embedded(
  self : AppRuntime,
  id : String,
  display : TableDisplay,
  rect : @c.Rect,
  colors : AppColors,
  dark : Bool,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  ops.push(@c.DrawOp::Fill(rect, if dark { 0xFF121820U } else { 0xFFF8FAFCU }))
  ops.push(@c.DrawOp::PushClip(rect))
  ops.push(@c.DrawOp::Line(rect.x, rect.y, rect.x + rect.w, rect.y, 1.0, colors.border))
  if display.columns.length() == 0 {
    let msg = if display.total_column_count > 0 && display.hidden_column_count > 0 {
      "所有列已隐藏（共 " +
      display.total_column_count.to_string() +
      " 列，隐藏 " +
      display.hidden_column_count.to_string() +
      " 列）"
    } else {
      "空表格（无可见列）"
    }
    r5_append_text(ops, msg, rect.x + 8.0, rect.y + 8.0, rect.w - 16.0, 20.0, 12.0, colors.muted)
  } else if display.row_count == 0 {
    let names = display.columns.map(fn(c) { c.title }).join("  |  ")
    r5_append_text(ops, "表头: " + names, rect.x + 8.0, rect.y + 8.0, rect.w - 16.0, 18.0, 11.0, colors.muted)
    r5_append_text(ops, "空表格（0 行数据）", rect.x + 8.0, rect.y + 30.0, rect.w - 16.0, 20.0, 12.0, colors.muted)
  } else {
    let (widths, _total) = self.table_column_widths(display)
    let grid_rect : @c.Rect = {
      x: rect.x,
      y: rect.y,
      w: rect.w,
      h: (rect.h - 22.0).max(20.0),
    }
    r5_table_draw_grid_region(
      self, display, widths, grid_rect, R5_TABLE_HEADER_H, R5_TABLE_ROW_H, 0.0,
      0.0, colors, dark, ops,
    )
  }
  let footer = if display.columns.length() == 0 {
    "点击查看表格预览"
  } else {
    "表格 " +
    display.row_count.to_string() +
    " 行 × " +
    display.columns.length().to_string() +
    " 列" +
    (if display.hidden_column_count > 0 {
      "（隐藏 " + display.hidden_column_count.to_string() + " 列）"
    } else {
      ""
    }) +
    " · 点击打开预览 / 滚动 / 导出"
  }
  r5_append_text(
    ops,
    r5_fit_text(footer, rect.w - 16.0, 10.5),
    rect.x + 8.0,
    rect.y + rect.h - 19.0,
    rect.w - 16.0,
    16.0,
    10.5,
    colors.muted,
  )
  ops.push(@c.DrawOp::PopClip)
  hits.push({ rect, action: "table_open", param: id })
}

///|
pub fn AppRuntime::primary_table_cell(self : AppRuntime) -> String? {
  match self.model.focus_id {
    Some(fid) =>
      match self.model.cells.get(fid) {
        Some(rt) =>
          if rt.result_kind == "table" && rt.raw_result is Some(_) {
            return Some(fid)
          }
        None => ()
      }
    None => ()
  }
  for cell in self.model.doc.cells {
    match self.model.cells.get(cell.id) {
      Some(rt) =>
        if rt.result_kind == "table" && rt.raw_result is Some(_) {
          return Some(cell.id)
        }
      None => ()
    }
  }
  None
}

///|
pub fn AppRuntime::refresh_table_preview_latex(self : AppRuntime) -> Unit {
  if !self.table_preview_open || self.table_preview_cell == "" {
    return
  }
  let cid = self.table_preview_cell
  let rt = match self.model.cells.get(cid) {
    Some(r) => r
    None => {
      self.table_preview_latex = ""
      self.table_preview_error = "表格块不存在: " + cid
      return
    }
  }
  let raw = match rt.raw_result {
    Some(r) => r
    None => {
      self.table_preview_latex = ""
      self.table_preview_error = "单元 " + cid + " 没有表格结果"
      return
    }
  }
  rt.table_view = Some(r5_table_view_for(self.model.doc, cid, raw))
  match r5_table_latex_for(self.model.doc, cid, raw) {
    Ok(latex) => {
      self.table_preview_latex = latex
      self.table_preview_error = ""
    }
    Err(e) => {
      self.table_preview_latex = ""
      self.table_preview_error = e
    }
  }
}

///|
pub fn AppRuntime::open_table_preview(self : AppRuntime, cell_id : String) -> Unit {
  let cid = if cell_id != "" {
    cell_id
  } else {
    match self.primary_table_cell() {
      Some(v) => v
      None => {
        self.set_status("没有可预览的表格块")
        return
      }
    }
  }
  self.model.help_open = false
  self.model.import_open = false
  self.model.find_open = false
  self.close_completion()
  self.table_preview_open = true
  self.table_preview_cell = cid
  self.table_preview_scroll_x = 0.0
  self.table_preview_scroll_y = 0.0
  self.refresh_table_preview_latex()
  self.model.focus_cell(cid)
  self.dirty = true
}

///|
pub fn AppRuntime::close_table_preview(self : AppRuntime) -> Unit {
  self.table_preview_open = false
  self.table_preview_scroll_x = 0.0
  self.table_preview_scroll_y = 0.0
  self.dirty = true
}

///|
pub fn AppRuntime::copy_table_latex(self : AppRuntime) -> Unit {
  if self.table_preview_latex == "" {
    self.set_status("没有可复制的表格 LaTeX")
    return
  }
  let clip : &@c.Clipboard = self.clipboard
  match clip.set_text(self.table_preview_latex) {
    Ok(_) => self.set_status("已复制表格 LaTeX（" + self.table_preview_latex.length().to_string() + " 字符）")
    Err(e) => self.set_status("复制表格 LaTeX 失败: " + e)
  }
  self.dirty = true
}

///|
pub fn AppRuntime::table_scroll_by(self : AppRuntime, dx : Double, dy : Double) -> Unit {
  if !self.table_preview_open {
    return
  }
  self.table_preview_scroll_x = (self.table_preview_scroll_x + dx)
    .max(0.0)
    .min(self.table_max_scroll_x.max(0.0))
  self.table_preview_scroll_y = (self.table_preview_scroll_y + dy)
    .max(0.0)
    .min(self.table_max_scroll_y.max(0.0))
  self.dirty = true
}

///|
pub fn AppRuntime::handle_table_scroll_click(
  self : AppRuntime,
  axis : String,
  x : Double,
  y : Double,
  track : @c.Rect,
) -> Unit {
  if !self.table_preview_open {
    return
  }
  if axis == "v" {
    let frac = if track.h > 1.0 {
      ((y - track.y) / track.h).max(0.0).min(1.0)
    } else {
      0.0
    }
    self.table_preview_scroll_y = frac * self.table_max_scroll_y.max(0.0)
  } else {
    let frac = if track.w > 1.0 {
      ((x - track.x) / track.w).max(0.0).min(1.0)
    } else {
      0.0
    }
    self.table_preview_scroll_x = frac * self.table_max_scroll_x.max(0.0)
  }
  self.dirty = true
}

///|
pub fn AppRuntime::handle_table_action(self : AppRuntime, param : String) -> Unit {
  match param {
    "close" => self.close_table_preview()
    "export" => self.export_with_dialog("table")
    "copy_latex" => self.copy_table_latex()
    "left" => self.table_scroll_by(-120.0, 0.0)
    "right" => self.table_scroll_by(120.0, 0.0)
    "up" => self.table_scroll_by(0.0, -R5_TABLE_ROW_H * 3.0)
    "down" => self.table_scroll_by(0.0, R5_TABLE_ROW_H * 3.0)
    "page_up" => {
      let h = self.table_grid_screen.h.max(80.0)
      self.table_scroll_by(0.0, -h * 0.8)
    }
    "page_down" => {
      let h = self.table_grid_screen.h.max(80.0)
      self.table_scroll_by(0.0, h * 0.8)
    }
    "home" => {
      self.table_preview_scroll_x = 0.0
      self.table_preview_scroll_y = 0.0
      self.dirty = true
    }
    "end" => {
      self.table_preview_scroll_x = self.table_max_scroll_x.max(0.0)
      self.table_preview_scroll_y = self.table_max_scroll_y.max(0.0)
      self.dirty = true
    }
    _ => ()
  }
}

///|
fn r5_kernel_report_latex(
  report : Map[String, @json.Json],
) -> Result[String, String] {
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("report_latex")
  req["language"] = @json.Json::string("0.1")
  req["report"] = @json.Json::object(report)
  let resp = kernel_request(@json.Json::object(req).stringify())
  let parsed = @json.parse(resp) catch {
    _ => return Err("report_latex 响应不是合法 JSON")
  }
  let rm = match parsed {
    @json.Json::Object(m) => m
    _ => return Err("report_latex 响应不是对象")
  }
  if !json_bool_or(rm, "ok", false) {
    let msg = match json_get_array(rm, "errors") {
      Some(arr) =>
        arr.map(fn(e) {
          match e {
            @json.Json::Object(em) => json_str_or(em, "message", "")
            _ => ""
          }
        }).join("; ")
      None => ""
    }
    return Err("report_latex 失败: " + msg)
  }
  let tex = json_str_or(rm, "tex", "")
  if !tex.contains("\\begin{document}") || !tex.contains("\\end{document}") {
    return Err("report_latex 输出缺少 document 环境")
  }
  Ok(tex)
}

///|
pub fn AppRuntime::table_report_block(
  self : AppRuntime,
  cell_id : String,
  raw : @json.Json,
  refs_global : @json.Json?,
) -> Result[Map[String, @json.Json], String] {
  let tabular = match r5_table_latex_for(self.model.doc, cell_id, raw) {
    Ok(latex) => latex
    Err(e) => return Err("表格 " + cell_id + " 的 LaTeX 生成失败: " + e)
  }
  let (caption, label_id, label_name) = r5_export_cell_meta(
    self.model.doc, cell_id,
  )
  let bm : Map[String, @json.Json] = Map([])
  bm["type"] = @json.Json::string("table")
  bm["caption"] = @json.Json::string(caption)
  bm["cellId"] = @json.Json::string(cell_id)
  bm["labelId"] = @json.Json::string(if label_id != "" { label_id } else { cell_id })
  if label_name != "" {
    bm["labelName"] = @json.Json::string(label_name)
  }
  bm["tabular"] = @json.Json::string(tabular)
  match refs_global {
    Some(r) => bm["refs"] = r
    None => ()
  }
  Ok(bm)
}

///|
pub fn AppRuntime::export_table_latex_to(
  self : AppRuntime,
  cell_id : String,
  path : String,
) -> Result[String, String] {
  let cid = if cell_id != "" {
    cell_id
  } else if self.table_preview_open && self.table_preview_cell != "" {
    self.table_preview_cell
  } else {
    match self.primary_table_cell() {
      Some(v) => v
      None => return Err("没有可导出的表格单元格")
    }
  }
  let rt = match self.model.cells.get(cid) {
    Some(r) => r
    None => return Err("缺少单元状态: " + cid)
  }
  let raw = match rt.raw_result {
    Some(r) =>
      if rt.result_kind == "table" {
        r
      } else {
        return Err("单元 " + cid + " 不是表格结果")
      }
    None => return Err("单元 " + cid + " 没有表格结果")
  }
  let refs_global = r5_export_refs(self.model.doc)
  let block = match self.table_report_block(cid, raw, refs_global) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  let blocks : Array[@json.Json] = [@json.Json::object(block)]
  let report : Map[String, @json.Json] = Map([])
  let title = if self.model.doc.title != "" {
    self.model.doc.title
  } else {
    "Cairn Measure Table " + cid
  }
  report["title"] = @json.Json::string(title)
  report["toc"] = @json.Json::boolean(false)
  report["blocks"] = @json.Json::array(blocks)
  match refs_global {
    Some(r) => report["refs"] = r
    None => ()
  }
  let tex = match r5_kernel_report_latex(report) {
    Ok(t) => t
    Err(e) => return Err("生成独立表格 LaTeX 失败: " + e)
  }
  if !tex.contains("\\begin{tabular}") && !tex.contains("% 所有列均已隐藏") {
    return Err("表格 LaTeX 输出缺少 tabular 环境")
  }
  match @runtime.r4_write_document_file(path, tex, false, false) {
    Err(e) => Err("写入表格 LaTeX 失败: " + e)
    Ok(_) => Ok("table latex " + tex.length().to_string() + " 字节")
  }
}

///|
pub fn AppRuntime::render_table_overlay(
  self : AppRuntime,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !self.table_preview_open {
    return
  }
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.layout.width, h: self.layout.height }
  ops.push(@c.DrawOp::Fill(viewport, 0x99000000U))
  hits.push({ rect: viewport, action: "table_noop", param: "" })
  let w = 980.0.min((self.layout.width - 16.0).max(260.0))
  let h = 640.0.min((self.layout.height - 16.0).max(220.0))
  let x = ((self.layout.width - w) * 0.5).max(8.0)
  let y = ((self.layout.height - h) * 0.5).max(8.0)
  let panel : @c.Rect = { x, y, w, h }
  self.table_preview_screen = panel
  let dark = self.model.settings.dark
  ops.push(@c.DrawOp::Fill(panel, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + h, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + w, y, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::PushClip(panel))
  let cid = self.table_preview_cell
  let empty : TableDisplay = {
    cell_id: cid,
    title: "",
    domain: "",
    row_keys: [],
    row_count: 0,
    columns: [],
    hidden_column_count: 0,
    total_column_count: 0,
  }
  let display = match self.model.cells.get(cid) {
    Some(rt) =>
      match rt.table_view {
        Some(d) => d
        None => empty
      }
    None => empty
  }
  let title = if display.title != "" {
    display.title
  } else {
    "表格预览 · " + cid
  }
  r5_append_text(ops, r5_fit_text(title, w - 28.0, 15.0), x + 14.0, y + 8.0, w - 28.0, 22.0, 15.0, colors.text)
  let meta = "单元格 " +
    cid +
    " · " +
    display.row_count.to_string() +
    " 行 × " +
    display.columns.length().to_string() +
    " 列" +
    (if display.hidden_column_count > 0 {
      "（隐藏 " + display.hidden_column_count.to_string() + " 列）"
    } else {
      ""
    }) +
    (if self.table_preview_latex != "" {
      " · LaTeX " + self.table_preview_latex.length().to_string() + " 字符"
    } else if self.table_preview_error != "" {
      " · LaTeX 生成失败"
    } else {
      ""
    })
  r5_append_text(ops, r5_fit_text(meta, w - 28.0, 11.0), x + 14.0, y + 32.0, w - 28.0, 16.0, 11.0, colors.muted)
  let grid_rect : @c.Rect = {
    x: x + 12.0,
    y: y + 54.0,
    w: w - 24.0,
    h: (h - 54.0 - 56.0).max(80.0),
  }
  self.table_grid_screen = grid_rect
  let scrollbar_gutter = 12.0
  let data_w = (grid_rect.w - scrollbar_gutter).max(40.0)
  ops.push(@c.DrawOp::Fill(
    { x: grid_rect.x, y: grid_rect.y, w: data_w, h: grid_rect.h },
    if dark { 0xFF121820U } else { 0xFFFCFDFEU },
  ))
  if display.columns.length() == 0 {
    let msg = if display.total_column_count > 0 && display.hidden_column_count > 0 {
      "所有列已隐藏（共 " +
      display.total_column_count.to_string() +
      " 列，隐藏 " +
      display.hidden_column_count.to_string() +
      " 列）"
    } else {
      "空表格：没有可显示的列"
    }
    r5_append_text(ops, msg, grid_rect.x + 12.0, grid_rect.y + 12.0, data_w - 24.0, 22.0, 12.0, colors.muted)
    self.table_max_scroll_x = 0.0
    self.table_max_scroll_y = 0.0
    self.table_preview_scroll_x = 0.0
    self.table_preview_scroll_y = 0.0
  } else {
    let (widths, total_w) = self.table_column_widths(display)
    let body_h = (grid_rect.h - R5_TABLE_HEADER_H).max(10.0)
    let max_x = (total_w - data_w).max(0.0)
    let max_y = (display.row_count.to_double() * R5_TABLE_ROW_H - body_h).max(0.0)
    self.table_max_scroll_x = max_x
    self.table_max_scroll_y = max_y
    self.table_preview_scroll_x = self.table_preview_scroll_x.max(0.0).min(max_x)
    self.table_preview_scroll_y = self.table_preview_scroll_y.max(0.0).min(max_y)
    let grid_view : @c.Rect = {
      x: grid_rect.x,
      y: grid_rect.y,
      w: data_w,
      h: grid_rect.h,
    }
    r5_table_draw_grid_region(
      self, display, widths, grid_view, R5_TABLE_HEADER_H, R5_TABLE_ROW_H,
      self.table_preview_scroll_x, self.table_preview_scroll_y, colors, dark,
      ops,
    )
    // Vertical scrollbar.
    let v_track : @c.Rect = {
      x: grid_rect.x + data_w + 3.0,
      y: grid_rect.y + R5_TABLE_HEADER_H,
      w: 8.0,
      h: body_h,
    }
    ops.push(@c.DrawOp::Fill(v_track, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
    if max_y > 0.0 {
      let ratio = (body_h / (display.row_count.to_double() * R5_TABLE_ROW_H)).max(0.05).min(1.0)
      let thumb_h = (v_track.h * ratio).max(24.0).min(v_track.h)
      let thumb_y = v_track.y +
        (if max_y > 0.0 {
          (v_track.h - thumb_h) * (self.table_preview_scroll_y / max_y)
        } else {
          0.0
        })
      ops.push(@c.DrawOp::Fill(
        { x: v_track.x, y: thumb_y, w: v_track.w, h: thumb_h },
        colors.accent,
      ))
      hits.push({ rect: v_track, action: "table_scroll_to", param: "v" })
    }
    // Horizontal scrollbar.
    let h_track : @c.Rect = {
      x: grid_rect.x,
      y: grid_rect.y + grid_rect.h - 9.0,
      w: data_w,
      h: 8.0,
    }
    ops.push(@c.DrawOp::Fill(h_track, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
    if max_x > 0.0 {
      let ratio = (data_w / total_w).max(0.05).min(1.0)
      let thumb_w = (h_track.w * ratio).max(28.0).min(h_track.w)
      let thumb_x = h_track.x +
        (if max_x > 0.0 {
          (h_track.w - thumb_w) * (self.table_preview_scroll_x / max_x)
        } else {
          0.0
        })
      ops.push(@c.DrawOp::Fill(
        { x: thumb_x, y: h_track.y, w: thumb_w, h: h_track.h },
        colors.accent,
      ))
      hits.push({ rect: h_track, action: "table_scroll_to", param: "h" })
    }
    // Keyboard-accessible scroll buttons + trackpad hint.
    let btn_y = grid_rect.y + grid_rect.h + 4.0
    let btn_specs : Array[(String, String, Double)] = [
      ("left", "←", 34.0),
      ("right", "→", 34.0),
      ("page_up", "上页", 46.0),
      ("page_down", "下页", 46.0),
    ]
    let mut bx = grid_rect.x
    for spec in btn_specs {
      let br : @c.Rect = { x: bx, y: btn_y, w: spec.2, h: 20.0 }
      ops.push(@c.DrawOp::Fill(br, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
      r5_append_text(ops, spec.1, br.x + 5.0, br.y + 2.0, br.w - 6.0, 16.0, 10.5, colors.text)
      hits.push({ rect: br, action: "cmd_table", param: spec.0 })
      bx = bx + br.w + 4.0
    }
    r5_append_text(
      ops,
      "滚轮纵向 · Ctrl+滚轮横向 · 拖动/点击滚动条",
      bx + 6.0,
      btn_y + 2.0,
      (grid_rect.x + grid_rect.w - bx - 6.0).max(20.0),
      16.0,
      10.5,
      colors.muted,
    )
  }
  // Error / footer buttons.
  if self.table_preview_error != "" {
    r5_append_text(
      ops,
      r5_fit_text("表格 LaTeX 错误: " + self.table_preview_error, (w - 300.0).max(60.0), 11.0),
      x + 14.0,
      y + h - 34.0,
      (w - 300.0).max(60.0),
      18.0,
      11.0,
      colors.error,
    )
  } else {
    r5_append_text(
      ops,
      "LaTeX 已通过内核 table_latex 生成",
      x + 14.0,
      y + h - 32.0,
      (w - 300.0).max(60.0),
      16.0,
      10.5,
      colors.muted,
    )
  }
  let close_rect : @c.Rect = { x: x + w - 116.0, y: y + h - 38.0, w: 104.0, h: 26.0 }
  let export_rect : @c.Rect = { x: close_rect.x - 132.0, y: close_rect.y, w: 124.0, h: 26.0 }
  let copy_rect : @c.Rect = { x: export_rect.x - 116.0, y: close_rect.y, w: 108.0, h: 26.0 }
  let btn_fill = if dark { 0xFF222C38U } else { 0xFFE5E7EBU }
  ops.push(@c.DrawOp::Fill(copy_rect, btn_fill))
  r5_append_text(ops, "复制 LaTeX", copy_rect.x + 10.0, copy_rect.y + 4.0, copy_rect.w - 12.0, 18.0, 11.5, colors.text)
  hits.push({ rect: copy_rect, action: "cmd_table", param: "copy_latex" })
  ops.push(@c.DrawOp::Fill(export_rect, btn_fill))
  r5_append_text(ops, "导出表格 LaTeX…", export_rect.x + 8.0, export_rect.y + 4.0, export_rect.w - 10.0, 18.0, 11.5, colors.text)
  hits.push({ rect: export_rect, action: "cmd_table", param: "export" })
  ops.push(@c.DrawOp::Fill(close_rect, btn_fill))
  r5_append_text(ops, "关闭 (Esc)", close_rect.x + 10.0, close_rect.y + 4.0, close_rect.w - 12.0, 18.0, 11.5, colors.text)
  hits.push({ rect: close_rect, action: "cmd_table", param: "close" })
  ops.push(@c.DrawOp::PopClip)
}
