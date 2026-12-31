// Unified command executor used by toolbar buttons, menus and keyboard
// shortcuts. Availability is checked per command; focus scope determines
// whether clipboard/undo belongs to the editor or the worksheet.

///|
fn AppRuntime::trigger_run(self : AppRuntime, only_cell : String?) -> Unit {
  match only_cell {
    Some(id) => {
      self.set_status("运行单元格 " + id)
    }
    None => ()
  }
  self.pending_run_ms = 0L
  self.run_compute(r5_now_ms())
}

///|
fn AppRuntime::editor_key_command(
  self : AppRuntime,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Bool {
  let pair = match self.focused_editor() {
    Some(p) => p
    None => return false
  }
  let (ed, _id) = pair
  let out = ed.key_with_mods(code, ctrl, shift, alt, now_us)
  if out.changed {
    ignore(self.sync_focused_editor_to_model(true))
    self.schedule_run(r5_now_ms())
    self.close_completion()
    self.dirty = true
  }
  out.changed
}

///|
fn AppRuntime::execute_command(self : AppRuntime, cmd : String) -> Unit {
  let now_ms = r5_now_ms()
  self.model.menu_open = ""
  match cmd {
    "new" => self.new_document()
    "open" => ignore(self.open_dialog())
    "save" => ignore(self.save_current())
    "save_as" => ignore(self.save_dialog_as())
    "copy_details" => self.copy_cell_details()
    "export_svg" => self.export_with_dialog("svg")
    "export_tikz" => self.export_with_dialog("tikz")
    "export_report" => self.export_with_dialog("report")
   "table_preview" => self.open_table_preview("")
   "table_close" => self.close_table_preview()
   "table_export" => self.export_with_dialog("table")
   "table_copy_latex" => self.copy_table_latex()
    "import" => self.open_import_dialog()
    "import_cancel" => self.handle_import_action("cancel")
    "import_apply" => self.handle_import_action("apply")
    "import_delim_comma" => self.handle_import_action("delimiter:,")
    "import_delim_semicolon" => self.handle_import_action("delimiter:;")
    "import_delim_tab" => self.handle_import_action("delimiter:tab")
    "import_toggle_header" => self.handle_import_action("toggle_header")
    "chart_residual" => {
      match self.model.focus_id {
        Some(cid) => self.handle_chart_ctrl("residual|" + cid + "|0")
        None => ()
      }
    }
    "chart_reset" => {
      match self.model.focus_id {
        Some(cid) => self.handle_chart_ctrl("reset|" + cid + "|0")
        None => ()
      }
    }
    "close" => self.request_close_protected()
    "close_help" => {
      self.model.help_open = false
      self.dirty = true
    }
    "run" => self.trigger_run(None)
    "run_cell" => {
      let id = self.model.focus_id
      self.trigger_run(id)
    }
    "undo" => {
      let focused = self.model.focus_id is Some(_)
      let handled = if focused {
        self.editor_key_command(90, true, false, false, @tracing.qpc_now_us())
      } else {
        false
      }
      if !handled {
        if self.model.undo() {
          self.rebuild_editors()
          self.run_compute(now_ms)
        }
      }
      self.dirty = true
    }
    "redo" => {
      let focused = self.model.focus_id is Some(_)
      let handled = if focused {
        self.editor_key_command(89, true, false, false, @tracing.qpc_now_us())
      } else {
        false
      }
      if !handled {
        if self.model.redo() {
          self.rebuild_editors()
          self.run_compute(now_ms)
        }
      }
      self.dirty = true
    }
    "cut" | "copy" | "paste" => {
      let pair = match self.focused_editor() {
        Some(p) => p
        None => {
          self.set_status("没有聚焦的编辑块")
          return
        }
      }
      let (ed, _id) = pair
      if cmd == "copy" || cmd == "cut" {
        let sel = ed.selection_text()
        if sel == "" {
          self.set_status("没有选区，剪贴板保持不变")
          return
        }
        let clip : &@c.Clipboard = self.clipboard
        match clip.set_text(sel) {
          Ok(_) =>
            self.set_status(if cmd == "cut" { "已剪切选区" } else { "已复制选区" })
          Err(e) => self.set_status("剪贴板错误: " + e)
        }
        if cmd == "cut" {
          let out = ed.key_with_mods(88, true, false, false, @tracing.qpc_now_us())
          if out.changed {
            ignore(self.sync_focused_editor_to_model(true))
            self.schedule_run(now_ms)
          }
        }
      } else {
        ignore(self.editor_key_command(86, true, false, false, @tracing.qpc_now_us()))
      }
      self.dirty = true
    }
    "find" => {
      self.model.find_open = !self.model.find_open
      self.model.find_query = ""
      self.dirty = true
    }
    "theme" => {
      self.model.settings.dark = !self.model.settings.dark
      self.save_settings()
      self.set_status(if self.model.settings.dark { "主题：深色" } else { "主题：浅色" })
      self.dirty = true
    }
    "toggle_sidebar" => {
      self.model.settings.sidebar_visible = !self.model.settings.sidebar_visible
      self.save_settings()
      self.compute_layout()
      self.dirty = true
    }
    "font_plus" => {
      self.model.settings.editor_font_size = (self.model.settings.editor_font_size + 1.0).min(34.0)
      self.save_settings()
      self.rebuild_editors()
      self.dirty = true
    }
    "font_minus" => {
      self.model.settings.editor_font_size = (self.model.settings.editor_font_size - 1.0).max(9.0)
      self.save_settings()
      self.rebuild_editors()
      self.dirty = true
    }
    "toggle_diagnostics" => {
      self.model.settings.diagnostics_enabled = !self.model.settings.diagnostics_enabled
      self.save_settings()
      self.dirty = true
    }
    "add_code" => {
      let id = self.model.add_block_after_focused(CodeBlock, "")
      self.set_status("新增代码块 " + id)
      self.focus_block_editor(id)
      self.dirty = true
    }
    "add_text" => {
      let id = self.model.add_block_after_focused(TextBlock, "")
      self.set_status("新增文本块 " + id)
      self.focus_block_editor(id)
      self.dirty = true
    }
    "add_formula" => {
      let id = self.model.add_block_after_focused(FormulaBlock, "")
      self.set_status("新增公式块 " + id)
      self.focus_block_editor(id)
      self.dirty = true
    }
    "delete_block" => {
      let id = match self.model.focus_id {
        Some(v) => v
        None => return
      }
      if self.model.delete_block(id) {
        match self.editors.get(id) {
          Some(ed) => {
            ed.dispose()
            ignore(self.editors.remove(id))
          }
          None => ()
        }
        ignore(self.math_layouts.remove(id))
        ignore(self.math_errors.remove(id))
        ignore(self.math_pending.remove(id))
        ignore(self.math_requested.remove(id))
        self.dirty = true
      }
    }
    "duplicate_block" => {
      let id = match self.model.focus_id {
        Some(v) => v
        None => return
      }
      ignore(self.model.duplicate_block(id))
      self.dirty = true
    }
    "move_up" => {
      let id = match self.model.focus_id {
        Some(v) => v
        None => return
      }
      if self.model.move_block(id, -1) {
        self.dirty = true
      }
    }
    "move_down" => {
      let id = match self.model.focus_id {
        Some(v) => v
        None => return
      }
      if self.model.move_block(id, 1) {
        self.dirty = true
      }
    }
    "collapse_focused" => {
      let id = match self.model.focus_id {
        Some(v) => v
        None => return
      }
      self.model.toggle_collapsed(id)
      self.dirty = true
    }
    "complete" => self.manual_completion()
    "help" => {
      self.close_completion()
      self.model.help_open = true
      self.help_query = ""
      self.model.help_selected = 0
      self.help_scroll = 0
      self.help_detail_key = ""
      match self.help_detail_box {
        Some(box) => ignore(box.set_scroll(0.0))
        None => ()
      }
      self.compute_layout()
      self.dirty = true
    }
    "settings" => {
      self.save_settings()
      self.set_status("设置已保存: " + self.settings_path)
    }
    _ => self.execute_import_automation(cmd)
  }
}

///|
fn AppRuntime::focus_block_editor(self : AppRuntime, id : String) -> Unit {
  self.close_completion()
  self.model.focus_cell(id)
  self.model.selected_id = Some(id)
  ignore(self.ensure_editor(id))
  self.pending_focus_scroll = id
  self.ensure_block_visible(id)
}

///|
fn AppRuntime::ensure_block_visible(self : AppRuntime, id : String) -> Unit {
  let idx = self.model.doc.find_index(id)
  if idx < 0 {
    return
  }
  let key = (idx + 1).to_int64()
  let viewport_h = self.layout.content_h.max(80.0)
  match self.view.row_rect(key) {
    Some(row) => {
      let offset = self.view.scroll_offset()
      if row.y < 0.0 {
        ignore(self.view.jump_to_offset((offset + row.y).max(0.0)))
      } else if row.y + row.h > viewport_h {
        ignore(
          self.view.jump_to_offset(offset + (row.y + row.h - viewport_h)),
        )
      }
    }
    None => ignore(self.view.jump_to_key(key, false))
  }
}

///|
fn AppRuntime::move_block_focus(self : AppRuntime, delta : Int) -> Unit {
  let cells = self.model.doc.cells
  if cells.length() == 0 {
    return
  }
  let cur = match self.model.focus_id {
    Some(id) => self.model.doc.find_index(id)
    None => -1
  }
  let target = if cur < 0 {
    0
  } else {
    (cur + delta).max(0).min(cells.length() - 1)
  }
  if target != cur {
    let id = cells[target].id
    self.focus_block_editor(id)
    self.set_status("焦点块 " + id)
    self.dirty = true
  }
}

///|
fn AppRuntime::execute_cell_action(self : AppRuntime, cmd : String, id : String) -> Unit {
  match cmd {
    "run_cell" => {
      self.model.focus_cell(id)
      self.trigger_run(Some(id))
    }
    "collapse" => {
      self.model.focus_cell(id)
      self.model.toggle_collapsed(id)
      self.dirty = true
    }
    "move_up" => {
      self.model.focus_cell(id)
      self.execute_command("move_up")
    }
    "move_down" => {
      self.model.focus_cell(id)
      self.execute_command("move_down")
    }
    "duplicate_block" => {
      self.model.focus_cell(id)
      self.execute_command("duplicate_block")
    }
    "delete_block" => {
      self.model.focus_cell(id)
      self.execute_command("delete_block")
    }
    "table_preview" => self.open_table_preview(id)
    _ => ()
  }
}

///|
fn AppRuntime::open_import_dialog(self : AppRuntime) -> Unit {
  let path = if self.suppress_dialogs {
    match self.test_open_path {
      Some(p) => p
      None => {
        self.set_status("导入已取消")
        return
      }
    }
  } else {
    let req : @system_services.FileDialogRequest = {
      title: "导入 CSV/TSV 数据集",
      filters: ["*.csv", "*.tsv", "*.txt", "*.*"],
      multiple: false,
    }
    match self.host.open_files(req) {
      Ok(res) =>
        if res.cancelled || res.paths.length() == 0 {
          self.set_status("导入已取消")
          return
        } else {
          res.paths[0]
        }
      Err(e) => {
        self.set_status("导入失败: " + e)
        return
      }
    }
  }
  let file = match @runtime.r4_read_document_file(path) {
    Ok(f) => f
    Err(e) => {
      self.last_import_error = "读取失败: " + e
      self.set_banner(self.last_import_error)
      self.model.import_open = true
      self.model.import_preview = None
      self.dirty = true
      return
    }
  }
  self.model.import_text = file.text
  self.model.import_name = r5_path_stem(path)
  self.model.import_has_header = true
  self.model.import_missing_text = ""
  self.model.import_mapping = []
  self.model.import_preview = None
  self.model.import_delimiter = ""
  self.model.import_sel_row = -1
  self.model.import_sel_col = -1
  self.model.import_open = true
  self.import_scroll = 0.0
  self.import_map_scroll = 0.0
  self.import_edit_field = ""
  self.import_edit_col = -1
  self.last_import_error = ""
  self.last_import_preview_text = file.text
  self.last_import_delimiter = ""
  self.last_import_header = true
  let format = r5_import_format_for_path(path)
  self.refresh_import_preview_from_kernel(format, "", [])
  self.set_status("导入预览: " + path)
  self.dirty = true
}

///|
fn r5_path_stem(path : String) -> String {
  let norm = path.replace_all(old="\\", new="/")
  let parts = norm.split("/").to_array()
  if parts.length() == 0 {
    return "dataset"
  }
  let last = parts[parts.length() - 1].to_string()
  match string_rfind(last, ".") {
    Some(idx) =>
      if idx > 0 {
        last.substring(start=0, end=idx).to_string()
      } else {
        last
      }
    None => last
  }
}

///|
fn r5_import_format_for_path(path : String) -> String {
  let low = path.to_lower()
  if low.has_suffix(".tsv") || low.has_suffix(".tab") {
    "tsv"
  } else if low.has_suffix(".csv") {
    "csv"
  } else {
    "auto"
  }
}

///|
fn r5_parse_i32(s : String) -> Int {
  @string.parse_int(s) catch { _ => 0 }
}

///|
fn import_find_old_col(
  cols : Array[@json.Json],
  source : String,
  name : String,
) -> Map[String, @json.Json]? {
  for c in cols {
    match c {
      @json.Json::Object(cm) => {
        let cs = json_str_or(cm, "source", "")
        if (source != "" && cs == source) || cs == name {
          return Some(cm)
        }
      }
      _ => ()
    }
  }
  None
}

///|
fn import_first_invalid_cell(preview : CsvPreview) -> String {
  for c in 0..<preview.numeric.length() {
    if !preview.numeric[c] {
      continue
    }
    for r in 0..<preview.rows.length() {
      if import_invalid_cell_location(preview, c, r) is Some(msg) {
        return msg
      }
    }
  }
  ""
}

///|
fn import_preserve_mapping(
  fresh : Array[ImportColumnMapping],
  old : Array[ImportColumnMapping],
) -> Unit {
  if old.length() == 0 {
    return
  }
  for i in 0..<fresh.length() {
    let d = fresh[i]
    let mut found : ImportColumnMapping? = None
    for o in old {
      if (d.source != "" && o.source == d.source) ||
        (d.source_key != "" && o.source_key == d.source_key) {
        found = Some(o)
        break
      }
    }
    if found is None && i < old.length() {
      found = Some(old[i])
    }
    match found {
      Some(o) => {
        d.include = o.include
        d.name = o.name
        d.unit = o.unit
        d.error_of = o.error_of
      }
      None => ()
    }
  }
}

///|
fn AppRuntime::merge_existing_import_mapping(
  self : AppRuntime,
  preview : CsvPreview,
) -> Unit {
  let name = self.model.import_name.trim().to_owned()
  if name == "" {
    return
  }
  let datasets = match self.model.doc.settings_map().get("datasets") {
    Some(@json.Json::Object(m)) => m
    _ => return
  }
  let old = match datasets.get(name) {
    Some(@json.Json::Object(m)) => m
    _ => return
  }
  let cols = match json_get_array(old, "columns") {
    Some(a) => a
    None => return
  }
  if cols.length() == 0 {
    return
  }
  for i in 0..<self.model.import_mapping.length() {
    let m = self.model.import_mapping[i]
    let pc_source = if i < preview.headers.length() {
      preview.headers[i]
    } else {
      ""
    }
    let pc_name = if i < preview.header_names.length() {
      preview.header_names[i]
    } else {
      ""
    }
    match import_find_old_col(cols, pc_source, pc_name) {
      Some(oc) => {
        m.include = !json_bool_or(oc, "ignore", false)
        let nm = json_str_or(oc, "name", "")
        if nm != "" {
          m.name = nm
        }
        m.unit = json_str_or(oc, "unit", "")
        m.error_of = json_str_or(oc, "errorOf", "")
      }
      None => ()
    }
  }
}

///|
fn AppRuntime::refresh_import_preview_from_kernel(
  self : AppRuntime,
  format : String,
  delimiter : String,
  preserve : Array[ImportColumnMapping],
) -> Unit {
  if self.model.import_text == "" {
    return
  }
  let missing = import_parse_missing_tokens(self.model.import_missing_text)
  let req = build_import_preview_request_full(
    self.model.import_text,
    format,
    delimiter,
    self.model.import_has_header,
    missing,
    200,
  )
  let resp = kernel_request(req)
  match parse_kernel_import_preview(resp) {
    Ok(pv) => {
      self.model.import_preview = Some(pv)
      self.model.import_delimiter = pv.delimiter
      self.import_kernel_used = true
      let fresh = import_default_mapping(pv)
      if preserve.length() > 0 {
        import_preserve_mapping(fresh, preserve)
      } else {
        self.model.import_mapping = fresh
        self.merge_existing_import_mapping(pv)
      }
      if preserve.length() > 0 {
        self.model.import_mapping = fresh
      }
      self.model.import_sel_row = -1
      self.model.import_sel_col = -1
      self.recompute_import_error_from_preview(pv)
      self.last_import_preview_text = self.model.import_text
      self.last_import_delimiter = self.model.import_delimiter
      self.last_import_header = self.model.import_has_header
    }
    Err(e) => {
      self.model.import_preview = None
      self.model.import_mapping = []
      self.import_kernel_used = false
      self.last_import_error = "内核预览失败: " + e
    }
  }
  self.import_scroll = 0.0
  self.import_map_scroll = 0.0
  self.dirty = true
}

///|
fn AppRuntime::recompute_import_error_from_preview(
  self : AppRuntime,
  preview : CsvPreview,
) -> Unit {
  self.last_import_error = import_first_invalid_cell(preview)
}

///|
fn AppRuntime::start_import_edit(
  self : AppRuntime,
  field : String,
  col : Int32,
) -> Unit {
  self.commit_import_edit()
  let idx = col.to_int()
  let value = if field == "dataset" {
    self.model.import_name
  } else if field == "missing" {
    self.model.import_missing_text
  } else if (field == "name" || field == "unit") &&
    idx >= 0 && idx < self.model.import_mapping.length() {
    let m = self.model.import_mapping[idx]
    if field == "name" {
      m.name
    } else {
      m.unit
    }
  } else {
    ""
  }
  self.import_edit_field = field
  self.import_edit_col = col
  self.import_edit_buffer = value
  self.import_edit_replace = true
  self.dirty = true
}

///|
fn AppRuntime::cancel_import_edit(self : AppRuntime) -> Unit {
  self.import_edit_field = ""
  self.import_edit_col = -1
  self.import_edit_buffer = ""
  self.import_edit_replace = false
  self.dirty = true
}

///|
fn AppRuntime::commit_import_edit(self : AppRuntime) -> Unit {
  let field = self.import_edit_field
  if field == "" {
    return
  }
  let idx = self.import_edit_col.to_int()
  let value = self.import_edit_buffer
  self.import_edit_field = ""
  self.import_edit_col = -1
  self.import_edit_buffer = ""
  self.import_edit_replace = false
  if field == "dataset" {
    let v = value.trim().to_owned()
    if v != "" {
      self.model.import_name = v
    }
  } else if field == "missing" {
    let old = self.model.import_missing_text
    self.model.import_missing_text = value.trim().to_owned()
    if old != self.model.import_missing_text {
      let preserve = self.model.import_mapping.copy()
      self.refresh_import_preview_from_kernel(
        "auto", self.model.import_delimiter, preserve,
      )
    }
  } else if field == "name" || field == "unit" {
    if idx >= 0 && idx < self.model.import_mapping.length() {
      let m = self.model.import_mapping[idx]
      if field == "name" {
        m.name = value.trim().to_owned()
      } else {
        m.unit = value.trim().to_owned()
      }
    }
  }
  self.dirty = true
}

///|
fn AppRuntime::handle_import_action(self : AppRuntime, param : String) -> Unit {
  match param {
    "cancel" => {
      self.import_edit_field = ""
      self.import_edit_col = -1
      self.model.import_open = false
      self.set_status("已取消导入")
      self.dirty = true
    }
    "delimiter:," => {
      self.commit_import_edit()
      self.rebuild_import_preview(",")
    }
    "delimiter:;" => {
      self.commit_import_edit()
      self.rebuild_import_preview(";")
    }
    "delimiter:tab" => {
      self.commit_import_edit()
      self.rebuild_import_preview("\t")
    }
    "toggle_header" => {
      self.commit_import_edit()
      self.model.import_has_header = !self.model.import_has_header
      self.rebuild_import_preview(self.model.import_delimiter)
    }
    "apply" => {
      self.commit_import_edit()
      self.apply_import()
    }
    _ => {
      if param.has_prefix("include:") {
        let idx = r5_parse_i32(param[8:].to_owned())
        if idx >= 0 && idx < self.model.import_mapping.length() {
          let m = self.model.import_mapping[idx]
          m.include = !m.include
          self.dirty = true
        }
      } else if param.has_prefix("error_cycle:") {
        let idx = r5_parse_i32(param[12:].to_owned())
        if idx >= 0 && idx < self.model.import_mapping.length() {
          let candidates : Array[String] = [""]
          for j in 0..<self.model.import_mapping.length() {
            let mj = self.model.import_mapping[j]
            if j != idx && mj.include {
              candidates.push(mj.name.trim().to_owned())
            }
          }
          let cur = self.model.import_mapping[idx].error_of
          let mut pos = 0
          for j in 0..<candidates.length() {
            if candidates[j] == cur {
              pos = j
              break
            }
          }
          let next = candidates[(pos + 1) % candidates.length()]
          self.model.import_mapping[idx].error_of = next
          self.dirty = true
        }
      } else if param.has_prefix("edit:") {
        let parts = param.split(":").to_array()
        if parts.length() >= 3 {
          let field = parts[1].to_owned()
          let col = r5_parse_i32(parts[2].to_owned())
          self.start_import_edit(field, col)
        }
      } else if param.has_prefix("select:") {
        let parts = param.split(":").to_array()
        if parts.length() >= 3 {
          self.commit_import_edit()
          self.model.import_sel_row = r5_parse_i32(parts[1].to_owned())
          self.model.import_sel_col = r5_parse_i32(parts[2].to_owned())
          self.dirty = true
        }
      }
    }
  }
}

///|
fn AppRuntime::rebuild_import_preview(self : AppRuntime, delim : String) -> Unit {
  if self.model.import_text == "" {
    return
  }
  self.model.import_delimiter = delim
  let preserve = self.model.import_mapping.copy()
  self.refresh_import_preview_from_kernel("auto", delim, preserve)
  self.last_import_delimiter = delim
  self.last_import_header = self.model.import_has_header
  self.import_scroll = 0.0
}

///|
fn AppRuntime::apply_import(self : AppRuntime) -> Unit {
  self.commit_import_edit()
  let preview = match self.model.import_preview {
    Some(p) => p
    None => {
      if self.last_import_error == "" {
        self.last_import_error = "没有可应用的导入预览"
      }
      self.dirty = true
      return
    }
  }
  let name = self.model.import_name.trim().to_owned()
  let validation = import_validate_mapping(
    preview, self.model.import_mapping, name,
  )
  if validation != "" {
    self.last_import_error = validation
    self.dirty = true
    return
  }
  let invalid = import_first_invalid_cell(preview)
  if invalid != "" {
    self.last_import_error = invalid
    self.dirty = true
    return
  }
  self.push_undo_doc()
  let text = self.model.import_text
  let missing = import_parse_missing_tokens(self.model.import_missing_text)
  let spec = build_dataset_spec_mapped(
    preview, name, self.model.import_mapping, text, missing,
  )
  self.model.doc.set_setting(
    "datasets", merge_dataset_into_settings(self.model.doc, name, spec),
  )
  self.model.import_open = false
  self.set_status(
    "已导入数据集 " +
    name +
    "（" +
    preview.total_rows.to_string() +
    " 行）",
  )
  self.dirty = true
  self.pending_run_ms = r5_now_ms()
}

///|
fn AppRuntime::copy_import_selection(self : AppRuntime) -> Unit {
  let preview = match self.model.import_preview {
    Some(p) => p
    None => {
      self.set_status("没有选区，剪贴板保持不变")
      return
    }
  }
  let r = self.model.import_sel_row.to_int()
  let c = self.model.import_sel_col.to_int()
  if r < 0 || r >= preview.rows.length() {
    self.set_status("没有选区，剪贴板保持不变")
    return
  }
  let row = preview.rows[r]
  let text = if c < 0 {
    row.join("\t")
  } else if c < row.length() {
    row[c]
  } else {
    ""
  }
  let clip : &@c.Clipboard = self.clipboard
  match clip.set_text(text) {
    Ok(_) =>
      self.set_status(
        if c < 0 { "已复制预览行 " + (r + 1).to_string() } else { "已复制预览单元格" },
      )
    Err(e) => self.set_status("剪贴板错误: " + e)
  }
  self.dirty = true
}

///|
/// Command-line automation bridge for import mapping scenarios; the same
/// mutations are performed by the overlay's click/edit handlers.
fn AppRuntime::execute_import_automation(self : AppRuntime, cmd : String) -> Unit {
  if cmd.has_prefix("char:") {
    let code = r5_parse_i32(cmd[5:].to_owned())
    self.on_text_char_impl(code, @tracing.qpc_now_us(), true)
    return
  }
  if cmd.has_prefix("type:") {
    let text = cmd[5:].to_owned()
    for c in text {
      self.on_text_char_impl(c.to_int(), @tracing.qpc_now_us(), true)
    }
    return
  }
  if cmd.has_prefix("key:") {
    let parts = cmd.split(":").to_array()
    if parts.length() >= 5 {
      let code = r5_parse_i32(parts[1].to_owned())
      let ctrl = r5_parse_i32(parts[2].to_owned()) != 0
      let shift = r5_parse_i32(parts[3].to_owned()) != 0
      let alt = r5_parse_i32(parts[4].to_owned()) != 0
      self.on_key_down(code, ctrl, shift, alt, @tracing.qpc_now_us())
    }
    return
  }
  if cmd.has_prefix("caret:") {
    let off = r5_parse_i32(cmd[6:].to_owned())
    match self.focused_editor() {
      Some((ed, _)) => ignore(ed.set_caret_offset_for_test(off))
      None => ()
    }
    self.dirty = true
    return
  }
  if cmd.has_prefix("table_scroll:") {
    let parts = cmd.split(":").to_array()
    if parts.length() >= 3 {
      let dx = @string.parse_double(parts[1].to_owned()) catch { _ => 0.0 }
      let dy = @string.parse_double(parts[2].to_owned()) catch { _ => 0.0 }
      self.table_scroll_by(dx, dy)
    }
    return
  }
  if cmd.has_prefix("scroll:") {
    let n = r5_parse_i32(cmd[7:].to_owned())
    ignore(self.view.wheel(n.to_double(), @tracing.qpc_now_us()))
    self.dirty = true
    return
  }
  if cmd.has_prefix("chart|") {
    let parts = cmd.split("|").to_array()
    if parts.length() >= 4 {
      let cid = parts[2].to_owned()
      let arg = parts[3].to_owned()
      self.handle_chart_ctrl(parts[1].to_owned() + "|" + cid + "|" + arg)
    }
    return
  }
  if !cmd.has_prefix("import:") {
    return
  }
  let parts = cmd.split(":").to_array()
  if parts.length() < 3 {
    return
  }
  let op = parts[1].to_owned()
  if op == "include" {
    self.handle_import_action("include:" + parts[2].to_owned())
  } else if op == "dataset" {
    self.model.import_name = parts[2].to_owned()
    self.dirty = true
  } else if op == "missing" {
    self.model.import_missing_text = parts[2].to_owned()
    let preserve = self.model.import_mapping.copy()
    self.refresh_import_preview_from_kernel(
      "auto", self.model.import_delimiter, preserve,
    )
  } else if op == "name" || op == "unit" || op == "error" {
    if parts.length() < 4 {
      return
    }
    let idx = r5_parse_i32(parts[2].to_owned())
    if idx < 0 || idx >= self.model.import_mapping.length() {
      return
    }
    let m = self.model.import_mapping[idx]
    let v = parts[3].to_owned()
    if op == "name" {
      m.name = v
    } else if op == "unit" {
      m.unit = v
    } else {
      m.error_of = if v == "none" { "" } else { v }
    }
    self.dirty = true
  }
}

///|
fn AppRuntime::push_undo_doc(self : AppRuntime) -> Unit {
  self.model.push_undo_snapshot()
}

///|
fn merge_dataset_into_settings(
  doc : DocModel,
  name : String,
  spec : @json.Json,
) -> @json.Json {
  let datasets = match doc.settings_map().get("datasets") {
    Some(@json.Json::Object(m)) => json_copy_map(m)
    _ => Map([])
  }
  datasets.set(name, spec)
  @json.Json::object(datasets)
}

///|
fn AppRuntime::request_close_protected(self : AppRuntime) -> Unit {
  if self.model.doc.is_dirty() {
    if !self.confirm_discard() {
      self.set_status("已取消关闭（保留未保存修改）")
      return
    }
  }
  self.host.request_close()
}

///|
fn AppRuntime::on_text_char(self : AppRuntime, code : Int32, now_us : Int64) -> Unit {
  self.on_text_char_impl(code, now_us, false)
}

///|
fn AppRuntime::on_text_char_impl(
  self : AppRuntime,
  code : Int32,
  now_us : Int64,
  bypass_ime_filter : Bool,
) -> Unit {
  if code == 0 {
    return
  }
  if self.model.help_open {
    if code >= 32 && code != 127 {
      match code.to_char() {
        Some(c) => {
          self.help_query = self.help_query + c.to_string()
          self.help_scroll = 0
          self.model.help_selected = 0
          self.dirty = true
        }
        None => ()
      }
    }
    return
  }
  if self.model.find_open {
    if code >= 32 && code != 127 {
      match code.to_char() {
        Some(c) => {
          self.model.find_query = self.model.find_query + c.to_string()
          self.dirty = true
        }
        None => ()
      }
    }
    return
  }
  if self.model.import_open {
    if self.import_edit_field == "" {
      return
    }
    if code < 32 || code == 127 {
      return
    }
    match code.to_char() {
      Some(c) => {
        let s = c.to_string()
        if self.import_edit_replace {
          self.import_edit_buffer = s
          self.import_edit_replace = false
        } else {
          self.import_edit_buffer = self.import_edit_buffer + s
        }
        self.dirty = true
      }
      None => ()
    }
    return
  }
  if code < 32 || code == 127 {
    return
  }
  let ch = match code.to_char() {
    Some(c) => c
    None => return
  }
  let text = ch.to_string()
  let filtered = if bypass_ime_filter {
    text
  } else {
    self.host.ime_external_char(text)
  }
  if filtered == "" {
    return
  }
  let pair = match self.focused_editor() {
    Some(p) => p
    None => return
  }
  let (ed, _id) = pair
  if ed.is_composing() || self.host.ime_is_composing() {
    return
  }
  let before_caret = ed.caret()
  let before_utf16 = ed.utf16_len()
  let before_sel = ed.selection()
  let out = ed.text_input(filtered, now_us)
  if out.changed {
    let after_utf16 = ed.utf16_len()
    let after_caret = ed.caret()
    let skipped_pair_close = before_sel.is_empty() &&
      after_utf16 == before_utf16 && after_caret == before_caret + 1
    ignore(self.sync_focused_editor_to_model(true))
    if skipped_pair_close {
      self.close_completion()
    } else {
      self.schedule_run(r5_now_ms())
      self.update_completion_auto()
    }
    self.dirty = true
  }
}

///|
fn AppRuntime::on_key_down(
  self : AppRuntime,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Unit {
  if self.table_preview_open {
    if code == 27 {
      self.close_table_preview()
    } else if code == 33 {
      self.handle_table_action("page_up")
    } else if code == 34 {
      self.handle_table_action("page_down")
    } else if code == 37 {
      self.handle_table_action("left")
    } else if code == 39 {
      self.handle_table_action("right")
    } else if code == 36 {
      self.handle_table_action("home")
    } else if code == 35 {
      self.handle_table_action("end")
    } else if ctrl && code == 67 {
      self.copy_table_latex()
    }
    return
  }
  if self.model.help_open {
    let results = self.catalog.search(self.help_query)
    let zoom_shortcut = ctrl && !alt &&
      (code == 187 || code == 107 || code == 189 || code == 109 || code == 48)
    match code {
      27 => {
        self.model.help_open = false
        self.dirty = true
      }
      38 => {
        self.model.help_selected = (self.model.help_selected - 1).max(0)
        self.dirty = true
      }
      40 => {
        self.model.help_selected = (self.model.help_selected + 1).min((results.length() - 1).max(0))
        self.dirty = true
      }
      8 => {
        if self.help_query.length() > 0 {
          self.help_query = self.help_query.substring(start=0, end=self.help_query.length() - 1).to_string()
          self.help_scroll = 0
          self.model.help_selected = 0
          self.dirty = true
        }
      }
      33 => {
        match self.help_detail_box {
          Some(box) => ignore(box.scroll_by(-self.help_detail_screen.h.max(80.0) * 0.8))
          None => ()
        }
        self.dirty = true
      }
      34 => {
        match self.help_detail_box {
          Some(box) => ignore(box.scroll_by(self.help_detail_screen.h.max(80.0) * 0.8))
          None => ()
        }
        self.dirty = true
      }
      13 => {
        if results.length() > 0 && results[self.model.help_selected].insert != "" {
          let ins = results[self.model.help_selected].insert
          self.model.help_open = false
          match self.focused_editor() {
            Some((ed, _)) => {
              let caret = ed.caret()
              ignore(ed.replace_range(caret, caret, ins))
              ignore(self.sync_focused_editor_to_model(true))
              self.schedule_run(r5_now_ms())
            }
            None => ()
          }
        }
        self.dirty = true
      }
      _ => ()
    }
    if !zoom_shortcut {
      return
    }
  }
  if self.model.import_open {
    if self.import_edit_field != "" {
      match code {
        27 => self.cancel_import_edit()
        13 => self.commit_import_edit()
        8 => {
          if self.import_edit_replace {
            self.import_edit_buffer = ""
            self.import_edit_replace = false
          } else if self.import_edit_buffer.length() > 0 {
            self.import_edit_buffer = self.import_edit_buffer.substring(
              start=0, end=self.import_edit_buffer.length() - 1,
            )
          }
          self.dirty = true
        }
        _ => {
          if ctrl && code == 67 {
            self.copy_import_selection()
          }
        }
      }
      return
    }
    match code {
      27 => self.handle_import_action("cancel")
      13 => {
        self.handle_import_action("apply")
        return
      }
      33 => {
        self.import_scroll = (self.import_scroll - 8.0).max(0.0)
        self.dirty = true
      }
      34 => {
        self.import_scroll = self.import_scroll + 8.0
        self.dirty = true
      }
      _ =>
        if ctrl && code == 67 {
          self.copy_import_selection()
        }
    }
    return
  }
  if self.model.find_open {
    if code == 27 {
      self.model.find_open = false
      self.dirty = true
      return
    }
    if code == 13 {
      self.find_next()
      return
    }
    if code == 8 {
      if self.model.find_query.length() > 0 {
        self.model.find_query = self.model.find_query.substring(start=0, end=self.model.find_query.length() - 1).to_string()
        self.dirty = true
      }
      return
    }
  }
  if alt && !ctrl {
    if code == 13 {
      self.execute_command("add_code")
      return
    }
    if code == 38 {
      self.move_block_focus(-1)
      return
    }
    if code == 40 {
      self.move_block_focus(1)
      return
    }
  }
  let comp = self.model.completion
  if comp.visible {
    match code {
      27 => {
        self.close_completion()
        self.dirty = true
        return
      }
      37 | 38 | 39 | 40 => {
        // Cursor movement closes the automatic completion popup; fall through
        // to the editor so the caret still moves normally.
        self.close_completion()
        self.dirty = true
      }
      9 | 13 =>
        if !ctrl && !alt {
          let pick = comp.active
          self.accept_completion(pick)
          return
        }
      _ => ()
    }
  }
  if ctrl && !alt {
    if code == 32 {
      self.manual_completion()
      return
    }
    let handled = match code {
      78 => {
        self.execute_command("new")
        true
      }
      79 => {
        self.execute_command("open")
        true
      }
      83 => {
        if shift {
          self.execute_command("save_as")
        } else {
          self.execute_command("save")
        }
        true
      }
      70 => {
        self.execute_command("find")
        true
      }
      84 => {
        self.execute_command("theme")
        true
      }
      13 => {
        self.execute_command("run")
        true
      }
      68 => {
        if shift {
          self.execute_command("add_code")
        } else {
          let mut opened = false
          match self.model.focus_id {
            Some(cid) =>
              match self.model.cells.get(cid) {
                Some(rt) => {
                  rt.details_open = !rt.details_open
                  opened = rt.details_open
                }
                None => ()
              }
            None => ()
          }
          self.model.settings.sidebar_visible = opened
          self.compute_layout()
          self.set_status(if opened { "已展开当前块详情" } else { "已收起详情" })
          self.dirty = true
        }
        true
      }
      187 | 107 => {
        self.execute_command("font_plus")
        true
      }
      189 | 109 => {
        self.execute_command("font_minus")
        true
      }
      48 => {
        self.model.settings.editor_font_size = 15.0
        self.save_settings()
        self.rebuild_editors()
        self.dirty = true
        true
      }
      81 => {
        self.execute_command("close")
        true
      }
      _ => false
    }
    if handled {
      return
    }
  }
  if code == 9 && !ctrl && !alt {
    let cells = self.model.doc.cells
    if cells.length() > 0 {
      let cur = match self.model.focus_id {
        Some(id) => self.model.doc.find_index(id)
        None => -1
      }
      let delta = if shift { -1 } else { 1 }
      let next = if cur < 0 {
        0
      } else {
        (cur + delta + cells.length()) % cells.length()
      }
      self.focus_block_editor(cells[next].id)
    }
    return
  }
  let pair = match self.focused_editor() {
    Some(p) => p
    None => return
  }
  let (ed, id) = pair
  let out = ed.key_with_mods(code, ctrl, shift, alt, now_us)
  if out.changed {
    ignore(self.sync_focused_editor_to_model(true))
    self.schedule_run(r5_now_ms())
    // Only refresh an already visible popup (e.g. backspace edit); never
    // reopen it due to caret movement, layout or compute updates.
    if self.model.completion.visible {
      self.update_completion_auto()
    }
    self.dirty = true
  }
  let _ = id
}

///|
fn AppRuntime::on_pointer_down(
  self : AppRuntime,
  x : Double,
  y : Double,
  now_us : Int64,
) -> Unit {
  self.drag_last_x = x
  self.drag_last_y = y
  let mut hit_idx = -1
  let mut i = self.hits.length() - 1
  while i >= 0 {
    if r5_rect_contains(self.hits[i].rect, x, y) {
      hit_idx = i
      break
    }
    i = i - 1
  }
  if hit_idx < 0 {
    if self.model.menu_open != "" {
      self.model.menu_open = ""
      self.dirty = true
    }
    self.close_completion()
    return
  }
  let hit = self.hits[hit_idx]
  let double_click = self.last_click_action == hit.action && now_us - self.last_click_us < 400_000L
  self.last_click_us = now_us
  self.last_click_action = hit.action
  match hit.action {
    "cmd" => self.execute_command(hit.param)
    "menu" => {
      self.model.menu_open = if self.model.menu_open == hit.param {
        ""
      } else {
        hit.param
      }
      self.dirty = true
    }
    "cmd_cell" => {
      let (cmd, id) = r5_cell_action_parts(hit.param)
      self.execute_cell_action(cmd, id)
    }
    "editor" => {
      let id = hit.param
      self.focus_block_editor(id)
      match self.editors.get(id) {
        Some(ed) => {
          ed.pointer_down(x - hit.rect.x, y - hit.rect.y)
          self.model.focus_cell(id)
          self.last_focus_id = Some(id)
          self.dirty = true
        }
        None => ()
      }
    }
    "chart_area" => {
      let id = hit.param
      self.model.focus_cell(id)
      if double_click {
        self.reset_chart(id)
        self.dragging_chart = None
      } else {
        self.dragging_chart = Some(id)
      }
      self.dirty = true
    }
    "complete_pick" => {
      let idx = @string.parse_int(hit.param) catch { _ => 0 }
      self.accept_completion(idx)
    }
    "help_item" => {
      let idx = @string.parse_int(hit.param) catch { _ => 0 }
      self.model.help_selected = idx
      self.dirty = true
    }
    "diag_locate" => {
      let id = hit.param
      match self.model.cells.get(id) {
        Some(rt) =>
          if rt.errors.length() > 0 {
            let e = rt.errors[0]
            self.locate_cell_offset(id, e.line, e.col_start)
          }
        None => ()
      }
    }
    "chart_ctrl" => self.handle_chart_ctrl(hit.param)
    "table_open" => self.open_table_preview(hit.param)
    "cmd_table" => self.handle_table_action(hit.param)
    "table_scroll_to" => {
      self.table_drag_axis = hit.param
      self.table_drag_track = hit.rect
      self.handle_table_scroll_click(hit.param, x, y, hit.rect)
    }
    "table_noop" => ()
    "help_noop" => ()
    "cmd_import" => self.handle_import_action(hit.param)
    "find_focus" => {
      self.model.find_open = true
      self.dirty = true
    }
    _ => ()
  }
}

///|
fn AppRuntime::on_pointer_move(self : AppRuntime, x : Double, y : Double) -> Unit {
  if self.table_drag_axis != "" {
    self.handle_table_scroll_click(
      self.table_drag_axis, x, y, self.table_drag_track,
    )
    return
  }
  let dx = x - self.drag_last_x
  let dy = y - self.drag_last_y
  let dragging = self.dragging_chart
  self.drag_last_x = x
  self.drag_last_y = y
  match dragging {
    Some(id) => {
      self.pan_chart_pixels(id, dx, dy)
      return
    }
    None => ()
  }
  match self.last_focus_id {
    Some(id) =>
      match self.last_editor_rect(id) {
        Some(rect) =>
          match self.editors.get(id) {
            Some(ed) => {
              ed.pointer_move(x - rect.x, y - rect.y)
              self.dirty = true
            }
            None => ()
          }
        None => ()
      }
    None => ()
  }
  if self.model.menu_open != "" {
    self.dirty = true
  }
}

///|
fn AppRuntime::on_pointer_up(self : AppRuntime, x : Double, y : Double) -> Unit {
  self.dragging_chart = None
  self.table_drag_axis = ""
  match self.last_focus_id {
    Some(id) =>
      match self.last_editor_rect(id) {
        Some(rect) =>
          match self.editors.get(id) {
            Some(ed) => {
              ed.pointer_up(x - rect.x, y - rect.y)
              self.last_focus_id = None
              ignore(self.sync_focused_editor_to_model(true))
              self.close_completion()
            }
            None => ()
          }
        None => ()
      }
    None => ()
  }
  self.dirty = true
}

///|
fn AppRuntime::last_editor_rect(self : AppRuntime, id : String) -> @c.Rect? {
  let mut i = self.hits.length() - 1
  while i >= 0 {
    let h = self.hits[i]
    if h.action == "editor" && h.param == id {
      return Some(h.rect)
    }
    i = i - 1
  }
  None
}

///|
fn AppRuntime::on_wheel(
  self : AppRuntime,
  delta_notches : Double,
  x : Double,
  y : Double,
  ctrl : Bool,
  now_us : Int64,
) -> Unit {
  if self.table_preview_open {
    if ctrl {
      self.table_scroll_by(-delta_notches * 64.0, 0.0)
    } else {
      self.table_scroll_by(0.0, -delta_notches * 48.0)
    }
    return
  }
  if self.layout.sidebar_visible && r5_rect_contains(self.layout.sidebar, x, y) {
    let delta = self.sidebar_scroll - delta_notches * 48.0
    self.sidebar_scroll = delta.max(0.0)
    self.dirty = true
    return
  }
  if self.model.import_open {
    if r5_rect_contains(self.import_map_screen, x, y) {
      let rows = self.model.import_mapping.length()
      let max_scroll = (rows - 5).to_double().max(0.0)
      self.import_map_scroll = (self.import_map_scroll - delta_notches * 1.0)
        .max(0.0)
        .min(max_scroll)
    } else {
      let max_scroll = match self.model.import_preview {
        Some(pv) => (pv.rows.length() - 8).to_double().max(0.0)
        None => 0.0
      }
      self.import_scroll = (self.import_scroll - delta_notches * 3.0)
        .max(0.0)
        .min(max_scroll)
    }
    self.dirty = true
    return
  }
  if self.model.help_open {
    if r5_rect_contains(self.help_detail_screen, x, y) {
      match self.help_detail_box {
        Some(box) =>
          match box.wheel(delta_notches, now_us) {
            Ok(_) => ()
            Err(_) => ignore(box.scroll_by(-delta_notches * 48.0))
          }
        None => ()
      }
    } else if r5_rect_contains(self.help_list_screen, x, y) {
      let step = 3.0
      self.help_scroll = (self.help_scroll.to_double() - delta_notches * step)
        .max(0.0)
        .round()
        .to_int()
    }
    self.dirty = true
    return
  }
  if ctrl {
    let mut i = self.hits.length() - 1
    while i >= 0 {
      let h = self.hits[i]
      if h.action == "chart_area" && r5_rect_contains(h.rect, x, y) {
        let factor = (1.0 + delta_notches * 0.12).max(0.2).min(5.0)
        self.zoom_chart_at(h.param, x, y, factor)
        return
      }
      i = i - 1
    }
  }
  ignore(self.view.wheel(delta_notches, now_us))
  self.dirty = true
}

///|
fn AppRuntime::on_capture_lost(self : AppRuntime) -> Unit {
  self.dragging_chart = None
  self.table_drag_axis = ""
  match self.last_focus_id {
    Some(id) =>
      match self.editors.get(id) {
        Some(ed) => ed.cancel_pointer_drag()
        None => ()
      }
    None => ()
  }
  self.dirty = true
}
///|
/// Command availability used by menu/toolbar rendering. Keyboard and click
/// dispatch still route through the same execute_command guards.
pub fn AppRuntime::command_available(self : AppRuntime, cmd : String) -> Bool {
  match cmd {
    "undo" =>
      match self.focused_editor() {
        Some(_) => true
        None => !self.model.undo_stack.is_empty()
      }
    "redo" =>
      match self.focused_editor() {
        Some(_) => true
        None => !self.model.redo_stack.is_empty()
      }
    "cut" | "copy" =>
      match self.focused_editor() {
        Some((ed, _)) => ed.selection_text() != ""
        None => false
      }
    "paste" => self.focused_editor() is Some(_)
    "delete_block" => self.model.doc.cells.length() > 1
    "move_up" => {
      match self.model.focus_id {
        Some(id) => self.model.doc.find_index(id) > 0
        None => false
      }
    }
    "move_down" => {
      match self.model.focus_id {
        Some(id) =>
          if self.model.doc.find_index(id) is i && i >= 0 &&
            i < self.model.doc.cells.length() - 1 {
            true
          } else {
            false
          }
        None => false
      }
    }
    "export_svg" | "export_tikz" => self.primary_chart_cell() is Some(_)
    "table_preview" | "table_export" =>
      self.table_preview_open || self.primary_table_cell() is Some(_)
    "table_close" | "table_copy_latex" => self.table_preview_open
    _ => true
  }
}///|
pub fn AppRuntime::copy_cell_details(self : AppRuntime) -> Unit {
  let id = match self.model.selected_id {
    Some(v) => v
    None =>
      match self.model.focus_id {
        Some(v) => v
        None => {
          self.set_status("没有可复制的详情")
          return
        }
      }
  }
  let cell = match self.model.doc.find_cell(id) {
    Some(c) => c
    None => {
      self.set_status("块不存在: " + id)
      return
    }
  }
  let rt = self.model.cells.get(id)
  let sb = StringBuilder()
  sb.write_string("块 " + id + " (" + cell.kind.label() + ")\n")
  sb.write_string("源码:\n" + cell.source + "\n")
  match rt {
    Some(r) => {
      sb.write_string("状态: " + r.status + "\n")
      if r.result_text != "" {
        sb.write_string("结果: " + r.result_text + "\n")
      }
      if r.errors.is_empty() {
        sb.write_string("诊断: 无\n")
      } else {
        for e in r.errors {
          sb.write_string("诊断: " + e.format() + "\n")
        }
      }
    }
    None => sb.write_string("状态: 无状态\n")
  }
  let clip : &@c.Clipboard = self.clipboard
  match clip.set_text(sb.to_string()) {
    Ok(_) => self.set_status("已复制诊断/详情 " + id)
    Err(e) => self.set_status("剪贴板错误: " + e)
  }
  self.dirty = true
}
