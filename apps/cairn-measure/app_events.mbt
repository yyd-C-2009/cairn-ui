// R5 input/command dispatch: unified menu/button/keyboard commands, editor
// focus scoping, IME/clipboard routing, completion, find, chart pan/zoom and
// document lifecycle actions.

///|
fn r5_cell_action_parts(param : String) -> (String, String) {
  match string_rfind(param, ":") {
    Some(idx) => (
      param.substring(start=0, end=idx).to_string(),
      param.substring(start=idx + 1, end=param.length()).to_string(),
    )
    None => (param, "")
  }
}

///|
fn AppRuntime::sync_focused_editor_to_model(self : AppRuntime, record_run : Bool) -> Bool {
  let id = match self.model.focus_id {
    Some(v) => v
    None => return false
  }
  let ed = match self.editors.get(id) {
    Some(e) => e
    None => return false
  }
  let text = ed.text()
  let changed = self.model.set_cell_source(id, text, false)
  if changed {
    self.model.last_edit_ms = r5_now_ms()
    if record_run {
      self.pending_run_ms = self.model.last_edit_ms + 260L
    }
    self.dirty = true
  }
  changed
}

///|
fn AppRuntime::schedule_run(self : AppRuntime, now_ms : Int64) -> Unit {
  self.pending_run_ms = now_ms + 260L
  self.dirty = true
}

///|
fn AppRuntime::refresh_chart_cache(self : AppRuntime) -> Unit {
  for cell in self.model.doc.cells {
    match self.model.cells.get(cell.id) {
      Some(rt) => {
        match rt.raw_result {
          Some(raw) if rt.result_kind == "scatter" => {
            match @chart_adapter.chart_document_from_json(raw.stringify()) {
              Ok(doc) => {
                rt.chart_doc = Some(doc)
                rt.chart_domain = Some(doc.resolved_domain())
              }
              Err(_) => ()
            }
          }
          _ => ()
        }
        if rt.result_kind == "table" {
          match rt.raw_result {
            Some(raw) =>
              rt.table_view = Some(
                r5_table_view_for(self.model.doc, cell.id, raw),
              )
            None => rt.table_view = None
          }
        } else {
          rt.table_view = None
        }
      }
      None => ()
    }
  }
}

///|
fn AppRuntime::finish_compute(
  self : AppRuntime,
  outcome : KernelOutcome,
  gen : Int64,
) -> Unit {
  self.last_run_done_ms = r5_now_ms()
  self.model.last_run_ms = (self.last_run_done_ms - self.last_run_request_ms).max(0L)
  let msg = self.model.apply_kernel_outcome(outcome, gen)
  self.model.status = msg
  self.refresh_chart_cache()
  if self.table_preview_open {
    self.refresh_table_preview_latex()
  }
  self.dirty = true
}

///|
fn AppRuntime::run_compute(self : AppRuntime, now_ms : Int64) -> Unit {
  self.pending_run_ms = 0L
  if self.async_compute && self.compute_handle != 0L {
    // A background kernel worker is already busy; retry after it finishes.
    self.pending_run_ms = now_ms + 25L
    self.model.running = true
    self.dirty = true
    return
  }
  self.last_run_request_ms = now_ms
  self.model.request_generation = self.model.request_generation + 1L
  let gen = self.model.request_generation
  self.model.last_run_ms = 0L
  self.model.running = true
  self.dirty = true
  if self.async_compute && self.start_async_compute(gen) {
    return
  }
  match run_kernel_direct(self.model.doc) {
    Ok(outcome) => self.finish_compute(outcome, gen)
    Err(e) => {
      self.last_run_done_ms = r5_now_ms()
      self.model.last_run_ms = (self.last_run_done_ms - self.last_run_request_ms).max(0L)
      self.model.running = false
      self.model.banner = "计算失败: " + e
      self.model.status = "计算失败"
      self.dirty = true
    }
  }
}

///|
fn AppRuntime::focused_editor(self : AppRuntime) -> (@runtime.R4EditorSession, String)? {
  match self.model.focus_id {
    Some(id) =>
      match self.editors.get(id) {
        Some(ed) => Some((ed, id))
        None =>
          match self.ensure_editor(id) {
            Ok(ed) => Some((ed, id))
            Err(_) => None
          }
      }
    None => None
  }
}

///|
fn AppRuntime::update_completion_mode(
  self : AppRuntime,
  auto_open : Bool,
) -> Unit {
  let pair = match self.focused_editor() {
    Some(p) => p
    None => {
      self.model.completion.visible = false
      return
    }
  }
  let (ed, id) = pair
  let cell = match self.model.doc.find_cell(id) {
    Some(c) => c
    None => return
  }
  if cell.kind != CodeBlock {
    self.model.completion.visible = false
    return
  }
  if auto_open &&
    (ed.is_composing() || self.host.ime_is_composing()) {
    self.model.completion.visible = false
    return
  }
  let source = cell.source
  let caret = ed.caret()
  let labels : Array[String] = []
  match self.model.doc.raw_get("labels") {
    Some(@json.Json::Array(arr)) =>
      for item in arr {
        match item {
          @json.Json::Object(lm) => {
            let name = json_str_or(lm, "name", "")
            if name != "" {
              labels.push(name)
            }
          }
          _ => ()
        }
      }
    _ => ()
  }
  let (prefix, start, mode) = completion_prefix_at(source, caret)
  // Automatic popup requires at least one real prefix character. Manual
  // invocation (Ctrl+Space / "complete") may open in ref/param/normal context.
  if auto_open && prefix == "" {
    self.model.completion.visible = false
    return
  }
  if !auto_open && prefix == "" && mode != "ref" && mode != "param" {
    // Manual completion at an empty identifier still offers symbols.
    let items_all = completion_candidates(
      self.catalog, self.model.doc.cells, source, caret, labels,
    )
    if items_all.is_empty() {
      self.model.completion.visible = false
      return
    }
    self.model.completion.visible = true
    self.model.completion.items = items_all
    self.model.completion.active = 0
    self.model.completion.prefix = prefix
    self.model.completion.prefix_start = start
    self.model.completion.mode = mode
    self.model.completion.context_cell = id
    self.dirty = true
    return
  }
  let items = completion_candidates(
    self.catalog, self.model.doc.cells, source, caret, labels,
  )
  if items.is_empty() {
    self.model.completion.visible = false
    return
  }
  self.model.completion.visible = true
  self.model.completion.items = items
  self.model.completion.active = 0
  self.model.completion.prefix = prefix
  self.model.completion.prefix_start = start
  self.model.completion.mode = mode
  self.model.completion.context_cell = id
  self.dirty = true
}

///|
fn AppRuntime::update_completion_auto(self : AppRuntime) -> Unit {
  self.update_completion_mode(true)
}

///|
fn AppRuntime::update_completion_manual(self : AppRuntime) -> Unit {
  self.update_completion_mode(false)
}

///|
fn AppRuntime::manual_completion(self : AppRuntime) -> Unit {
  if self.model.help_open || self.model.import_open || self.table_preview_open {
    return
  }
  let pair = match self.focused_editor() {
    Some(p) => p
    None => {
      self.set_status("没有聚焦的代码块")
      return
    }
  }
  let (ed, id) = pair
  let is_code = match self.model.doc.find_cell(id) {
    Some(c) => c.kind is CodeBlock
    None => false
  }
  if !is_code {
    self.set_status("当前块不是计算块，无补全")
    return
  }
  if ed.is_composing() || self.host.ime_is_composing() {
    self.set_status("输入法组合中，暂不补全")
    return
  }
  self.update_completion_manual()
  if self.model.completion.visible {
    self.set_status(
      "补全候选 " + self.model.completion.items.length().to_string() + " 项",
    )
  } else {
    self.set_status("没有可补全项")
  }
  self.dirty = true
}

///|
fn AppRuntime::close_completion(self : AppRuntime) -> Unit {
  self.model.completion.visible = false
  self.model.completion.items = []
  self.model.completion.active = 0
  self.model.completion.prefix = ""
  self.model.completion.mode = "name"
}

///|
fn AppRuntime::accept_completion(self : AppRuntime, pick : Int32) -> Unit {
  let comp = self.model.completion
  if !comp.visible || pick < 0 || pick >= comp.items.length() {
    return
  }
  let id = match self.model.focus_id {
    Some(v) => v
    None => return
  }
  let ed = match self.editors.get(id) {
    Some(e) => e
    None => return
  }
  let item = comp.items[pick]
  let caret = ed.caret()
  let start = comp.prefix_start.max(0).min(caret)
  match ed.replace_range(start, caret, item.insert) {
    Ok(_) => {
      ignore(self.sync_focused_editor_to_model(true))
      self.schedule_run(r5_now_ms())
    }
    Err(e) => self.set_status("补全插入失败: " + e)
  }
  self.close_completion()
  self.dirty = true
}

///|
fn AppRuntime::locate_cell_offset(
  self : AppRuntime,
  id : String,
  line : Int,
  col : Int,
) -> Unit {
  self.model.focus_cell(id)
  let loc_idx = self.model.doc.find_index(id)
  if loc_idx >= 0 {
    ignore(self.view.jump_to_key((loc_idx + 1).to_int64(), false))
  }
  ignore(self.ensure_editor(id))
  match self.editors.get(id) {
    Some(ed) => {
      let cell = match self.model.doc.find_cell(id) {
        Some(c) => c
        None => return
      }
      let lines = cell.source.split("\n").to_array()
      let mut offset = 0
      let target_line = line.max(1)
      let mut i = 0
      while i < target_line - 1 && i < lines.length() {
        offset = offset + lines[i].length() + 1
        i = i + 1
      }
      offset = offset + (col.max(1) - 1)
      ignore(ed.set_caret_offset_for_test(offset))
      self.last_focus_id = None
      self.dirty = true
    }
    None => ()
  }
  self.set_status("已定位到 " + id + " 第 " + line.to_string() + " 行")
}

///|
fn AppRuntime::find_next(self : AppRuntime) -> Unit {
  let q = self.model.find_query.trim().to_owned()
  if q == "" {
    return
  }
  let low = q.to_lower()
  let cells = self.model.doc.cells
  if cells.length() == 0 {
    return
  }
  let start = match self.model.focus_id {
    Some(id) => self.model.doc.find_index(id) + 1
    None => 0
  }
  let n = cells.length()
  let mut found_id = ""
  let mut found_pos = -1
  for step in 0..<n {
    let idx = (start + step) % n
    let src = cells[idx].source
    let src_low = src.to_lower()
    match src_low.find(low) {
      Some(pos) => {
        found_id = cells[idx].id
        found_pos = pos
        break
      }
      None => ()
    }
  }
  if found_id != "" {
    self.locate_cell_offset(found_id, 1 + r5_count_newlines_before(self.model.doc.find_cell(found_id).unwrap().source, found_pos), 1)
    match self.editors.get(found_id) {
      Some(ed) => ignore(ed.set_caret_offset_for_test(found_pos))
      None => ()
    }
    self.set_status("查找: " + q + " → " + found_id)
  } else {
    self.set_status("查找无匹配: " + q)
  }
}

///|
fn AppRuntime::toggle_chart_series(self : AppRuntime, cell_id : String, series_id : String) -> Unit {
  match self.model.cells.get(cell_id) {
    Some(rt) => {
      let prev = rt.chart_hidden.get(series_id).unwrap_or(false)
      rt.chart_hidden.set(series_id, !prev)
      self.dirty = true
    }
    None => ()
  }
}

///|
fn AppRuntime::chart_plot_rect(self : AppRuntime, id : String) -> (@c.Rect, @c.Rect)? {
  match self.chart_rects.get(id) {
    Some(rect) => {
      let plot : @c.Rect = {
        x: rect.x + 64.0,
        y: rect.y + 34.0,
        w: (rect.w - 64.0 - 22.0).max(20.0),
        h: (rect.h - R5_CHART_CTRL_H - 34.0 - 48.0).max(20.0),
      }
      Some((rect, plot))
    }
    None => None
  }
}

///|
fn AppRuntime::zoom_chart_at(
  self : AppRuntime,
  id : String,
  x : Double,
  y : Double,
  factor : Double,
) -> Unit {
  let rt = match self.model.cells.get(id) {
    Some(r) => r
    None => return
  }
  let doc = match rt.chart_doc {
    Some(d) => d
    None => return
  }
  let (rect, plot) = match self.chart_plot_rect(id) {
    Some(v) => v
    None => return
  }
  let base = match rt.chart_domain {
    Some(d) => d
    None => doc.resolved_domain()
  }
  let fx = ((x - plot.x) / plot.w).max(0.0).min(1.0)
  let fy = ((y - plot.y) / plot.h).max(0.0).min(1.0)
  let xrange = base.xmax - base.xmin
  let yrange = base.ymax - base.ymin
  if xrange <= 0.0 || yrange <= 0.0 {
    return
  }
  let px = base.xmin + fx * xrange
  let py = base.ymax - fy * yrange
  let f = factor.max(0.05).min(20.0)
  let n : @chart_adapter.ChartDomain = {
    xmin: px - (px - base.xmin) / f,
    xmax: px + (base.xmax - px) / f,
    ymin: py - (py - base.ymin) / f,
    ymax: py + (base.ymax - py) / f,
  }
  rt.chart_domain = Some(n)
  rt.chart_zoom_count = rt.chart_zoom_count + 1
  self.dirty = true
  let _ = rect
}

///|
fn AppRuntime::pan_chart_pixels(self : AppRuntime, id : String, dx : Double, dy : Double) -> Unit {
  let rt = match self.model.cells.get(id) {
    Some(r) => r
    None => return
  }
  let doc = match rt.chart_doc {
    Some(d) => d
    None => return
  }
  let (_, plot) = match self.chart_plot_rect(id) {
    Some(v) => v
    None => return
  }
  let base = match rt.chart_domain {
    Some(d) => d
    None => doc.resolved_domain()
  }
  let xrange = base.xmax - base.xmin
  let yrange = base.ymax - base.ymin
  let dx_data = dx / plot.w * xrange
  let dy_data = dy / plot.h * yrange
  let moved : @chart_adapter.ChartDomain = {
    xmin: base.xmin - dx_data,
    xmax: base.xmax - dx_data,
    ymin: base.ymin + dy_data,
    ymax: base.ymax + dy_data,
  }
  rt.chart_domain = Some(moved)
  rt.chart_zoom_count = rt.chart_zoom_count + 1
  self.dirty = true
}

///|
fn AppRuntime::handle_chart_ctrl(self : AppRuntime, param : String) -> Unit {
  let parts = param.split("|").to_array()
  if parts.length() < 2 {
    return
  }
  let op = parts[0].to_owned()
  let cell_id = parts[1].to_owned()
  if op == "series" && parts.length() >= 3 {
    self.toggle_chart_series(cell_id, parts[2].to_owned())
  } else if op == "residual" {
    match self.model.cells.get(cell_id) {
      Some(rt) => {
        rt.chart_show_residual = !rt.chart_show_residual
        self.dirty = true
      }
      None => ()
    }
  } else if op == "reset" {
    self.reset_chart(cell_id)
  }
}

///|
fn AppRuntime::reset_chart(self : AppRuntime, id : String) -> Unit {
  match self.model.cells.get(id) {
    Some(rt) =>
      match rt.chart_doc {
        Some(doc) => {
          rt.chart_domain = Some(doc.resolved_domain())
          rt.chart_zoom_count = rt.chart_zoom_count + 1
          self.dirty = true
        }
        None => ()
      }
    None => ()
  }
}

///|
fn AppRuntime::apply_ime_to_focused(self : AppRuntime, ev : @ime.ImeWindowEvent, now_us : Int64) -> Unit {
  let pair = match self.focused_editor() {
    Some(p) => p
    None => return
  }
  let (ed, id) = pair
  let mut visual_changed = false
  let mut text_changed = false
  let mut submitted_text = false
  let mut key_code = -1
  match ev.kind {
    @ime.ImeWindowEventKind::Start | @ime.ImeWindowEventKind::Update => {
      let phase = if ev.kind is @ime.ImeWindowEventKind::Start {
        @c.ImePhase::Start
      } else {
        @c.ImePhase::Update
      }
      ignore(
        ed.ime_event({
          phase,
          text: ev.text,
          cursor_utf16: ev.cursor_utf16,
          anchor_utf16: ev.cursor_utf16,
          candidate: ev.candidate,
        }),
      )
      // Uncommitted composition text must not trigger run/completion.
      visual_changed = true
    }
    @ime.ImeWindowEventKind::Commit =>
      match ev.outcome.action {
        @ime.ImeAction::Commit(t) => {
          let out = ed.ime_event(
            @c.ImeEvent::simple(@c.ImePhase::Commit, t),
          )
          visual_changed = true
          text_changed = out.changed
          submitted_text = out.changed
        }
        _ => ()
      }
    @ime.ImeWindowEventKind::Cancel => {
      ignore(ed.ime_event(@c.ImeEvent::simple(@c.ImePhase::Cancel, "")))
      visual_changed = true
    }
    @ime.ImeWindowEventKind::Char =>
      match ev.outcome.action {
        @ime.ImeAction::Commit(t) => {
          let out = ed.text_input(t, now_us)
          visual_changed = out.changed
          text_changed = out.changed
          submitted_text = out.changed
        }
        _ => ()
      }
    @ime.ImeWindowEventKind::Key =>
      if !ev.outcome.consumed {
        key_code = ev.code
        let out = ed.key_with_mods(ev.code, false, false, false, now_us)
        visual_changed = out.changed
        text_changed = out.changed
      }
    @ime.ImeWindowEventKind::Focus => ed.focus(true)
    @ime.ImeWindowEventKind::Blur => ed.focus(false)
    _ => ()
  }
  let _ = id
  if text_changed {
    ignore(self.sync_focused_editor_to_model(true))
    self.schedule_run(r5_now_ms())
    if submitted_text {
      self.update_completion_auto()
    } else {
      // Key event during composition: navigation keys close the popup and
      // never re-open it until the next real text input.
      self.close_completion()
    }
  } else if key_code == 37 || key_code == 38 || key_code == 39 ||
    key_code == 40 {
    self.close_completion()
  }
  if visual_changed || text_changed {
    self.dirty = true
  }
  self.refresh_ime_candidate()
}

///|
fn AppRuntime::refresh_ime_candidate(self : AppRuntime) -> Unit {
  let pair = match self.focused_editor() {
    Some(p) => p
    None => return
  }
  let (ed, _id) = pair
  if !ed.is_composing() && !self.host.ime_is_composing() {
    return
  }
  match self.focused_editor_screen {
    Some(caret) => {
      let rect : @c.Rect = { x: caret.x, y: caret.y + caret.h, w: 2.0, h: caret.h.max(12.0) }
      ignore(self.host.ime_set_candidate(rect))
    }
    None => ()
  }
}
