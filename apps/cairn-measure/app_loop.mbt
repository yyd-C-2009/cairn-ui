// R5 UI loop, OS input dispatch and headless automation helpers.

///|
fn AppRuntime::step(
  self : AppRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[(Int64, Bool), String] {
  let now_ms = now_us / 1000L
  let _ = self.poll_async_compute(now_ms)
  if self.pending_run_ms > 0L && now_ms >= self.pending_run_ms {
    self.run_compute(now_ms)
  }
  let _ = self.pump_formula_previews()
  if self.model.last_edit_ms > 0L && self.pending_run_ms > 0L && now_ms >= self.pending_run_ms {
    self.run_compute(now_ms)
  }
  let events = match self.pump_os_events(now_us) {
    Err(e) => return Err(e)
    Ok(n) => n
  }
  let rendered = match self.render_if_needed(now_us, sync_interval) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok((events, rendered))
}

///|
fn AppRuntime::pump_os_events(self : AppRuntime, now_us : Int64) -> Result[Int64, String] {
  let mut count = 0L
  let mut done = false
  while !done {
    match self.host.poll_input_message() {
      None => done = true
      Some(msg) => {
        let t0 = @tracing.qpc_now_us()
        let changed = self.dispatch_input_message(msg, now_us)
        let t1 = @tracing.qpc_now_us()
        self.host.note_input_cost(t1 - t0)
        self.host.note_state_change(if msg.time_us > 0L { msg.time_us } else { now_us }, t1, "os")
        if changed {
          self.dirty = true
        }
        count = count + 1L
      }
    }
  }
  // IME focus transitions.
  let cur_focus = self.model.focus_id
  let changed_focus = match (cur_focus, self.last_ime_focus) {
    (None, None) => false
    (Some(a), Some(b)) => a != b
    _ => true
  }
  if changed_focus {
    self.last_ime_focus = cur_focus
    self.host.ime_notify_focus(cur_focus is Some(_))
  }
  for ev in self.host.poll_ime_events() {
    self.apply_ime_to_focused(ev, now_us)
  }
  self.refresh_ime_candidate()
  // Explorer HDROP.
  let drops = self.host.poll_drops()
  if drops.length() > 0 {
    let res = self.request_open_with_protection(drops[0])
    match res {
      Ok(_) => self.set_status("已拖放打开 " + drops[0])
      Err(e) => self.set_status(e)
    }
    self.dirty = true
  }
  // UI Automation actions: map action ids back to toolbar commands.
  let uia_actions = self.host.poll_uia_actions()
  if uia_actions.length() > 0 {
    let specs = toolbar_specs()
    for action_id in uia_actions {
      let idx = action_id - 1
      if idx >= 0 && idx < specs.length() {
        self.execute_command(specs[idx].command)
      }
    }
  }
  Ok(count)
}

///|
fn AppRuntime::dispatch_input_message(
  self : AppRuntime,
  msg : @win32_window.Win32InputMessage,
  now_us : Int64,
) -> Bool {
  let x = msg.x_dip()
  let y = msg.y_dip()
  match msg.kind {
    0 => {
      self.on_pointer_move(x, y)
      true
    }
    1 => {
      if msg.code == 1 {
        self.on_pointer_down(x, y, now_us)
        true
      } else {
        false
      }
    }
    2 => {
      if msg.code == 1 {
        self.on_pointer_up(x, y)
        true
      } else {
        false
      }
    }
    3 => {
      let delta = @win32_window.wheel_delta_notches(msg.delta_raw)
      self.on_wheel(delta, x, y, msg.ctrl(), now_us)
      true
    }
    4 => {
      self.on_key_down(msg.code, msg.ctrl(), msg.shift(), msg.alt(), now_us)
      true
    }
    5 => false
    6 => false
    7 => false
    8 => {
      self.on_text_char(msg.utf16, now_us)
      true
    }
    9 => {
      self.on_capture_lost()
      true
    }
    _ => false
  }
}

///|
fn AppRuntime::render_if_needed(
  self : AppRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[Bool, String] {
  if self.closed || self.host.is_closed() {
    return Ok(false)
  }
  let dirty = self.dirty
  if !self.host.needs_redraw(dirty) {
    return Ok(false)
  }
  let changed = match self.host.sync_window() {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  self.compute_layout()
  if changed {
    self.dirty = true
  }
  let t_layout0 = @tracing.qpc_now_us()
  match self.sync_block_heights() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.pending_focus_scroll != "" {
    let target = self.pending_focus_scroll
    self.pending_focus_scroll = ""
    self.ensure_block_visible(target)
    // The jump invalidates the visible range computed before the focus change.
    match self.view.sync() {
      Err(e) => return Err("virtual list: " + e)
      Ok(rep) => {
        self.last_visible_first = rep.first
        self.last_visible_last = rep.last_exclusive
      }
    }
    self.dirty = true
  }
  let t_layout1 = @tracing.qpc_now_us()
  let layout_us = (t_layout1 - t_layout0).max(0L)
  let seq = self.last_frame_count + 1L
  let scale = self.host.scale()
  let measure = self.host.as_measure()
  let (snapshot, vectors) = match
    self.build_frame_snapshot(seq, scale, measure, now_us) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  match
    self.host.render_and_present(
      snapshot, vectors, layout_us, now_us, sync_interval,
    ) {
    Err(e) => return Err(e)
    Ok(rendered) => {
      if rendered {
        self.last_frame_count = seq
        self.dirty = false
      }
      Ok(rendered)
    }
  }
}

///|
fn AppRuntime::has_pending_work(self : AppRuntime) -> Bool {
  if self.dirty || self.pending_run_ms > 0L || self.compute_handle != 0L || self.model.running {
    return true
  }
  if self.math.has_pending_async() {
    return true
  }
  for _, v in self.math_pending {
    if v {
      return true
    }
  }
  false
}

///|
fn AppRuntime::close(self : AppRuntime) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.shutdown_async_compute()
  self.dispose_editors()
  self.math.close()
  self.save_settings()
  self.host.close()
}

///|
pub fn AppRuntime::set_suppress_dialogs(self : AppRuntime, v : Bool) -> Unit {
  self.suppress_dialogs = v
}

///|
pub fn AppRuntime::resize_for_test(
  self : AppRuntime,
  w : Double,
  h : Double,
) -> Result[Unit, String] {
  self.host.resize_window(w, h)
}

///|
pub fn AppRuntime::focus_cell_for_test(self : AppRuntime, id : String) -> Unit {
  self.model.focus_cell(id)
  self.pending_focus_scroll = id
  self.dirty = true
}

///|
pub fn AppRuntime::schedule_command_at(
  self : AppRuntime,
  ms : Int64,
  cmd : String,
) -> Unit {
  self.scheduled_commands.push((ms, cmd))
}

///|
pub fn AppRuntime::schedule_edit_at(
  self : AppRuntime,
  ms : Int64,
  id : String,
  source : String,
) -> Unit {
  self.scheduled_edits.push((ms, id, source))
}

///|
/// Live edit path used by scheduled automation: updates the document source
/// without rebuilding editors or clearing existing formula previews, matching
/// normal typing through the editor buffer.
pub fn AppRuntime::live_set_cell_source_for_test(
  self : AppRuntime,
  id : String,
  source : String,
) -> Bool {
  let ok = self.model.set_cell_source(id, source, true)
  if ok {
    self.model.last_edit_ms = r5_now_ms()
    self.schedule_run(self.model.last_edit_ms)
  }
  ok
}

///|
fn AppRuntime::has_pending_formula(self : AppRuntime) -> Bool {
  for _, v in self.math_pending {
    if v {
      return true
    }
  }
  false
}

///|
pub fn AppRuntime::test_set_open_path(self : AppRuntime, p : String?) -> Unit {
  self.test_open_path = p
}

///|
pub fn AppRuntime::test_set_save_path(self : AppRuntime, p : String?) -> Unit {
  self.test_save_path = p
}

///|
pub fn AppRuntime::set_cell_source_for_test(self : AppRuntime, id : String, source : String) -> Bool {
  let ok = self.model.set_cell_source(id, source, true)
  if ok {
    self.rebuild_editors()
    self.dirty = true
    self.pending_run_ms = r5_now_ms()
  }
  ok
}

///|
pub fn AppRuntime::run_sync_for_test(self : AppRuntime) -> Unit {
  self.pending_run_ms = 0L
  self.run_compute(r5_now_ms())
}

///|
pub fn AppRuntime::open_for_test(self : AppRuntime, path : String) -> Result[Unit, String] {
  self.open_document_path(path)
}

///|
pub fn AppRuntime::save_copy_for_test(self : AppRuntime, path : String) -> Result[Unit, String] {
  self.save_document_to(path)
}

///|
pub fn AppRuntime::document_snapshot_json(self : AppRuntime) -> String {
  let root : Map[String, @json.Json] = Map([])
  root["path"] = @json.Json::string(self.model.doc.path)
  root["id"] = @json.Json::string(self.model.doc.id)
  root["title"] = @json.Json::string(self.model.doc.title)
  root["dirty"] = @json.Json::boolean(self.model.doc.is_dirty())
  root["version"] = @json.Json::number(self.model.doc.version.to_double())
  root["status"] = @json.Json::string(self.model.status)
  root["banner"] = @json.Json::string(self.model.banner)
  root["math_engine"] = @json.Json::string(self.model.math_engine_line)
  root["math_engine_ok"] = @json.Json::boolean(self.model.math_engine_ok)
  root["math_fallback"] = @json.Json::boolean(self.model.math_fallback)
  root["ime"] = @json.Json::string(self.host.ime_path())
  root["ime_error"] = @json.Json::string(self.host.ime_error())
  root["dpi"] = @json.Json::number(self.host.dpi().to_double())
  root["frames"] = @json.Json::number(self.host.frames_rendered().to_double())
  let ms = self.math.cache_stats()
  root["math_worker_requests"] = @json.Json::number(ms.worker_requests.to_double())
  root["math_l1_hits"] = @json.Json::number(ms.l1_hits.to_double())
  root["math_l1_misses"] = @json.Json::number(ms.l1_misses.to_double())
  root["math_l2_hits"] = @json.Json::number(ms.l2_hits.to_double())
  root["math_l2_misses"] = @json.Json::number(ms.l2_misses.to_double())
  root["math_l1_entries"] = @json.Json::number(ms.l1_entries.to_double())
  root["math_l2_entries"] = @json.Json::number(ms.l2_entries.to_double())
  root["math_diagnostic"] = @json.Json::string(self.math.diagnostic())
  root["catalog_ok"] = @json.Json::boolean(self.catalog.ok)
  root["catalog_items"] = @json.Json::number(self.catalog.items.length().to_double())
  root["catalog_diagnostic"] = @json.Json::string(self.catalog.diagnostics_line())
  root["dark"] = @json.Json::boolean(self.model.settings.dark)
  root["sidebar_visible"] = @json.Json::boolean(
    self.layout.sidebar_visible,
  )
  root["width"] = @json.Json::number(self.layout.width)
  root["height"] = @json.Json::number(self.layout.height)
  root["toolbar_h"] = @json.Json::number(self.layout.toolbar_h)
  root["banner_h"] = @json.Json::number(self.layout.banner_h)
  root["first_row"] = @json.Json::number(self.last_visible_first.to_double())
  root["last_row"] = @json.Json::number(self.last_visible_last.to_double())
  // Read the composed frame only for diagnostic dumps, never on the live path.
  let scale = self.host.scale()
  let measure = self.host.as_measure()
  match self.build_frame_snapshot(self.last_frame_count + 1L, scale, measure, @tracing.qpc_now_us()) {
    Ok((snapshot, vectors)) => {
      match self.host.render_offscreen(snapshot, vectors, 0L) {
        Ok(_) => {
          let panel = r5_theme_colors(self.model.settings.dark).panel
          let x = self.layout.width - 5.0
          let y = self.layout.height - 5.0
          match self.host.read_pixel_at_dip(x, y) {
            Ok(pixel) => root["status_pixel_ok"] = @json.Json::boolean(pixel == panel)
            Err(_) => ()
          }
          if self.model.help_open {
            match self.host.read_pixel_at_dip(self.layout.width * 0.05, self.layout.height * 0.05 + 6.0) {
              Ok(pixel) => root["help_pixel_ok"] = @json.Json::boolean(pixel == panel)
              Err(_) => ()
            }
          }
        }
        Err(_) => ()
      }
    }
    Err(_) => ()
  }
  root["status_h"] = @json.Json::number(self.layout.status_h)
  root["content_y"] = @json.Json::number(self.layout.content_y)
  root["content_w"] = @json.Json::number(self.layout.content_w)
  root["content_h"] = @json.Json::number(self.layout.content_h)
  root["sidebar_w"] = @json.Json::number(self.layout.sidebar_w)
  root["async_compute"] = @json.Json::boolean(self.async_compute)
  root["compute_serial"] = @json.Json::number(self.compute_serial.to_double())
  root["compute_active"] = @json.Json::boolean(self.compute_handle != 0L)
  root["import_open"] = @json.Json::boolean(self.model.import_open)
  root["import_error"] = @json.Json::string(self.last_import_error)
  root["import_kernel"] = @json.Json::boolean(self.import_kernel_used)
  root["import_dataset_name"] = @json.Json::string(self.model.import_name)
  root["import_mapping_count"] = @json.Json::number(
    self.model.import_mapping.length().to_double(),
  )
  root["selected_id"] = @json.Json::string(
    self.model.selected_id.unwrap_or(""),
  )
  root["table_preview_open"] = @json.Json::boolean(self.table_preview_open)
  root["table_preview_cell"] = @json.Json::string(self.table_preview_cell)
  root["table_preview_latex_chars"] = @json.Json::number(
    self.table_preview_latex.length().to_double(),
  )
  root["table_preview_latex"] = @json.Json::string(self.table_preview_latex)
  root["table_preview_error"] = @json.Json::string(self.table_preview_error)
  root["table_scroll_x"] = @json.Json::number(self.table_preview_scroll_x)
  root["table_scroll_y"] = @json.Json::number(self.table_preview_scroll_y)
  root["table_max_scroll_x"] = @json.Json::number(self.table_max_scroll_x)
  root["table_max_scroll_y"] = @json.Json::number(self.table_max_scroll_y)
  root["focus_id"] = @json.Json::string(self.model.focus_id.unwrap_or(""))
  root["scroll_offset"] = @json.Json::number(self.view.scroll_offset())
  let mut focus_caret = 0
  let mut focus_sel_start = 0
  let mut focus_sel_end = 0
  let mut focus_utf16_len = 0
  match self.model.focus_id {
    Some(fid) =>
      match self.editors.get(fid) {
        Some(ed) => {
          let sel = ed.selection()
          focus_caret = ed.caret()
          focus_sel_start = sel.start_utf16
          focus_sel_end = sel.end_utf16
          focus_utf16_len = ed.utf16_len()
        }
        None => ()
      }
    None => ()
  }
  root["focus_caret"] = @json.Json::number(focus_caret.to_double())
  root["focus_sel_start"] = @json.Json::number(focus_sel_start.to_double())
  root["focus_sel_end"] = @json.Json::number(focus_sel_end.to_double())
  root["focus_utf16_len"] = @json.Json::number(focus_utf16_len.to_double())
  root["completion_visible"] = @json.Json::boolean(self.model.completion.visible)
  root["completion_prefix"] = @json.Json::string(self.model.completion.prefix)
  root["completion_mode"] = @json.Json::string(self.model.completion.mode)
  root["completion_count"] = @json.Json::number(
    self.model.completion.items.length().to_double(),
  )
  root["completion_active"] = @json.Json::number(
    self.model.completion.active.to_double(),
  )
  root["help_open"] = @json.Json::boolean(self.model.help_open)
  root["help_query"] = @json.Json::string(self.help_query)
  root["help_selected"] = @json.Json::number(
    self.model.help_selected.to_double(),
  )
  root["help_scroll"] = @json.Json::number(self.help_scroll.to_double())
  root["help_visible_rows"] = @json.Json::number(
    self.help_visible_rows.to_double(),
  )
  root["help_detail_scroll"] = match self.help_detail_box {
    Some(box) => @json.Json::number(box.scroll_offset())
    None => @json.Json::number(0.0)
  }
  root["help_detail_max_scroll"] = match self.help_detail_box {
    Some(box) => @json.Json::number(box.max_scroll())
    None => @json.Json::number(0.0)
  }
  let slines : Array[@json.Json] = []
  for line in self.sidebar_lines() {
    if slines.length() >= 30 {
      break
    }
    slines.push(@json.Json::string(line))
  }
  root["sidebar_lines"] = @json.Json::array(slines)
  match self.model.import_preview {
    Some(pv) => {
      let ip : Map[String, @json.Json] = Map([])
      ip["format"] = @json.Json::string(pv.format)
      ip["delimiter"] = @json.Json::string(pv.delimiter)
      ip["total_rows"] = @json.Json::number(pv.total_rows.to_double())
      ip["shown_rows"] = @json.Json::number(pv.rows.length().to_double())
      ip["cols"] = @json.Json::number(pv.header_names.length().to_double())
      let hdrs : Array[@json.Json] = []
      for h in pv.headers {
        hdrs.push(@json.Json::string(h))
      }
      ip["headers"] = @json.Json::array(hdrs)
      let miss : Array[@json.Json] = []
      for m in pv.missing_counts {
        miss.push(@json.Json::number(m.to_double()))
      }
      ip["missing_counts"] = @json.Json::array(miss)
      let warns : Array[@json.Json] = []
      for w in pv.warnings {
        warns.push(@json.Json::string(w))
      }
      ip["warnings"] = @json.Json::array(warns)
      let lns : Array[@json.Json] = []
      for i in 0..<pv.lines.length().min(5) {
        lns.push(@json.Json::number(pv.lines[i].to_double()))
      }
      ip["first_lines"] = @json.Json::array(lns)
      let map : Array[@json.Json] = []
      for m in self.model.import_mapping {
        let mm : Map[String, @json.Json] = Map([])
        mm["include"] = @json.Json::boolean(m.include)
        mm["source"] = @json.Json::string(m.source)
        mm["name"] = @json.Json::string(m.name)
        mm["unit"] = @json.Json::string(m.unit)
        mm["error_of"] = @json.Json::string(m.error_of)
        map.push(@json.Json::object(mm))
      }
      ip["mapping"] = @json.Json::array(map)
      root["import_preview"] = @json.Json::object(ip)
    }
    None => ()
  }
  let cells_json : Array[@json.Json] = []
  for cell in self.model.doc.cells {
    let cm : Map[String, @json.Json] = Map([])
    cm["id"] = @json.Json::string(cell.id)
    cm["kind"] = @json.Json::string(cell.kind.label())
    cm["source"] = @json.Json::string(cell.source)
    match self.model.cells.get(cell.id) {
      Some(rt) => {
        cm["result"] = @json.Json::string(rt.result_text)
        cm["status"] = @json.Json::string(rt.status)
        let errs : Array[@json.Json] = []
        for e in rt.errors {
          let em : Map[String, @json.Json] = Map([])
          em["code"] = @json.Json::string(e.code)
          em["message"] = @json.Json::string(e.message)
          em["line"] = @json.Json::number(e.line.to_double())
          em["col_start"] = @json.Json::number(e.col_start.to_double())
          em["col_end"] = @json.Json::number(e.col_end.to_double())
          errs.push(@json.Json::object(em))
        }
        cm["errors"] = @json.Json::array(errs)
       if rt.chart_doc is Some(cdoc) {
         let cj : Map[String, @json.Json] = Map([])
         cj["series_count"] = @json.Json::number(cdoc.series.length().to_double())
         let segs = 0
         let hidden : Array[@json.Json] = []
         for s in cdoc.series {
           let h = match rt.chart_hidden.get(s.id) {
             Some(v) => v
             None => s.hidden
           }
           if h {
             hidden.push(@json.Json::string(s.id))
           }
           let _ = segs
         }
         match cdoc.scatter {
           Some(sc) => {
             let h = match rt.chart_hidden.get(sc.id) {
               Some(v) => v
               None => sc.hidden
             }
             if h {
               hidden.push(@json.Json::string(sc.id))
             }
           }
           None => ()
         }
         cj["hidden"] = @json.Json::array(hidden)
         cj["show_residual"] = @json.Json::boolean(rt.chart_show_residual)
         cj["zoom_count"] = @json.Json::number(rt.chart_zoom_count.to_double())
         match rt.chart_domain {
           Some(d) => {
             cj["xmin"] = @json.Json::number(d.xmin)
             cj["xmax"] = @json.Json::number(d.xmax)
             cj["ymin"] = @json.Json::number(d.ymin)
             cj["ymax"] = @json.Json::number(d.ymax)
           }
           None => ()
         }
         let seg_counts : Array[@json.Json] = []
         for s in cdoc.series {
           seg_counts.push(@json.Json::number(s.segments.length().to_double()))
         }
         cj["series_segment_counts"] = @json.Json::array(seg_counts)
         cj["residuals_available"] = @json.Json::boolean(cdoc.residuals is Some(_))
         cj["error_bars"] = @json.Json::number(cdoc.error_bars.length().to_double())
         cm["chart"] = @json.Json::object(cj)
       }
       if cell.kind is FormulaBlock {
         cm["formula_ok"] = @json.Json::boolean(rt.formula_ok)
         cm["formula_error"] = @json.Json::string(rt.formula_error)
         cm["formula_stale"] = @json.Json::boolean(rt.formula_stale)
         cm["formula_has_preview"] = @json.Json::boolean(
           self.math_layouts.contains(cell.id),
         )
         let (tex, display) = formula_source_mode(cell)
         cm["formula_tex"] = @json.Json::string(tex)
         cm["formula_display"] = @json.Json::boolean(display)
       }
       match rt.table_view {
        Some(tv) => {
          let tj : Map[String, @json.Json] = Map([])
          tj["title"] = @json.Json::string(tv.title)
          tj["row_count"] = @json.Json::number(tv.row_count.to_double())
          tj["visible_columns"] = @json.Json::number(tv.columns.length().to_double())
          tj["total_columns"] = @json.Json::number(
            tv.total_column_count.to_double(),
          )
          tj["hidden_columns"] = @json.Json::number(
            tv.hidden_column_count.to_double(),
          )
          let hs : Array[@json.Json] = []
          for i = 0; i < tv.columns.length(); i = i + 1 {
            hs.push(@json.Json::string(tv.header_text(i)))
          }
          tj["headers"] = @json.Json::array(hs)
          let rows_arr : Array[@json.Json] = []
          let row_limit = if tv.row_count <= 12 { tv.row_count } else { 5 }
          for r = 0; r < row_limit; r = r + 1 {
            let row : Array[@json.Json] = []
            for col in tv.columns {
              let txt = if r < col.cells.length() { col.cells[r].text } else { "" }
              row.push(@json.Json::string(txt))
            }
            rows_arr.push(@json.Json::array(row))
          }
          tj["rows"] = @json.Json::array(rows_arr)
          cm["table"] = @json.Json::object(tj)
        }
        None => ()
      }
       match rt.raw_result {
          Some(raw) => cm["raw"] = raw
          None => ()
        }
      }
      None => ()
    }
    cells_json.push(@json.Json::object(cm))
  }
  root["cells"] = @json.Json::array(cells_json)
  @json.Json::object(root).stringify()
}

///|
fn AppRuntime::write_dump(self : AppRuntime, path : String) -> Result[Unit, String] {
  let json = self.document_snapshot_json()
  @runtime.r4_write_document_file(path, json, false, false)
}

///|
fn AppRuntime::test_save_and_dump(
  self : AppRuntime,
  save_as : String,
  dump_path : String,
) -> Unit {
  if save_as != "" {
    match self.save_document_to(save_as) {
      Ok(_) => println("R5_AUTO_SAVE_OK " + save_as)
      Err(e) => println("R5_AUTO_SAVE_ERR " + e)
    }
  }
  if dump_path != "" {
    match self.write_dump(dump_path) {
      Ok(_) => println("R5_AUTO_DUMP_OK " + dump_path)
      Err(e) => println("R5_AUTO_DUMP_ERR " + e)
    }
  }
}

///|
pub fn AppRuntime::run_loop(
  self : AppRuntime,
  quit_ms : Int64,
  dump_path : String,
  save_as : String,
) -> Result[Unit, String] {
  let start_ms = r5_now_ms()
  let mut auto_done = false
  while !self.closed && !self.host.should_close() {
    let now_us = @tracing.qpc_now_us()
    match self.step(now_us, 1) {
      Err(e) => {
        self.set_banner("运行时错误: " + e)
        self.dirty = true
        r5_sleep_ms(16)
      }
      Ok(_) => ()
    }
    let elapsed = r5_now_ms() - start_ms
    while !self.scheduled_edits.is_empty() &&
      elapsed >= self.scheduled_edits[0].0 {
      let (_, id, src) = self.scheduled_edits.remove(0)
      if !self.live_set_cell_source_for_test(id, src) {
        self.set_banner("自动化编辑失败：找不到或内容未变 " + id)
      }
    }
    while !self.scheduled_commands.is_empty() &&
      elapsed >= self.scheduled_commands[0].0 {
      let (_, cmd) = self.scheduled_commands.remove(0)
      self.execute_command(cmd)
    }
    let automation_quiet = self.scheduled_commands.is_empty() &&
      self.scheduled_edits.is_empty() && !self.has_pending_formula() &&
      !self.math.has_pending_async()
    if !auto_done && elapsed >= 450L && !self.model.running && automation_quiet {
      self.test_save_and_dump(save_as, dump_path)
      auto_done = true
    }
    if quit_ms > 0L && elapsed >= quit_ms {
      if !auto_done {
        self.test_save_and_dump(save_as, dump_path)
        auto_done = true
      }
      self.host.request_close()
      break
    }
    let timer_pending = quit_ms > 0L || !auto_done
    if self.has_pending_work() || timer_pending {
      r5_sleep_ms(8)
    } else if !self.host.should_close() {
      self.host.wait_for_message()
    }
  }
  self.close()
  Ok(())
}
