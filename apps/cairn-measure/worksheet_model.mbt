// R5 worksheet model: per-block result/diagnostic state, document undo/redo,
// stale result protection, command availability and diagnostics association.

///|
pub const CELL_STATUS_EMPTY : String = "empty"

///|
pub const CELL_STATUS_OK : String = "ok"

///|
pub const CELL_STATUS_ERROR : String = "error"

///|
pub const CELL_STATUS_STALE : String = "stale"

///|
pub const CELL_STATUS_PENDING : String = "pending"

///|
pub struct CellRuntime {
  pub id : String
  pub mut kind : BlockKind
  pub mut result_text : String
  pub mut result_kind : String
  pub mut raw_result : @json.Json?
  pub mut errors : Array[KernelCellError]
  pub mut status : String
  pub mut result_version : Int64
  pub mut result_source : String
  pub mut result_doc_id : String
  pub mut collapsed : Bool
  // chart interaction state
  pub mut table_view : TableDisplay?
  pub mut chart_doc : @chart_adapter.ChartDocument?
  pub mut chart_domain : @chart_adapter.ChartDomain?
  pub chart_hidden : Map[String, Bool]
  pub mut chart_show_residual : Bool
  pub mut chart_zoom_count : Int32
  // formula preview state
  pub mut formula_ok : Bool
  pub mut formula_error : String
  pub mut formula_stale : Bool
  pub mut formula_source_version : Int64
  pub formula_preview_text : String
  // fit / spectrum detail selection
  pub mut details_open : Bool
}

///|
pub fn CellRuntime::make(id : String, kind : BlockKind) -> CellRuntime {
  {
    id,
    kind,
    result_text: "",
    result_kind: "",
    raw_result: None,
    errors: [],
    status: CELL_STATUS_EMPTY,
    result_version: -1L,
    result_source: "",
    result_doc_id: "",
    collapsed: false,
    table_view: None,
    chart_doc: None,
    chart_domain: None,
    chart_hidden: Map([]),
    chart_show_residual: false,
    chart_zoom_count: 0,
    formula_ok: false,
    formula_error: "",
    formula_stale: false,
    formula_source_version: -1L,
    formula_preview_text: "",
    details_open: false,
  }
}

///|
pub fn CellRuntime::has_stale_result(self : CellRuntime) -> Bool {
  self.result_text != "" && (self.status == CELL_STATUS_STALE || self.status == CELL_STATUS_ERROR)
}

///|
pub fn CellRuntime::error_at_line(self : CellRuntime, line : Int) -> KernelCellError? {
  for e in self.errors {
    if e.line == line {
      return Some(e)
    }
  }
  None
}

///|
pub fn CellRuntime::result_hint(self : CellRuntime) -> String {
  match self.status {
    CELL_STATUS_OK => self.result_text
    CELL_STATUS_STALE =>
      if self.result_text != "" {
        self.result_text + "（旧值）"
      } else {
        "待计算"
      }
    CELL_STATUS_ERROR =>
      if self.errors.length() > 0 {
        self.errors[0].format()
      } else {
        "错误"
      }
    CELL_STATUS_PENDING => "计算中…"
    _ => ""
  }
}

///|
pub struct AppModel {
  pub mut doc : DocModel
  pub mut cells : Map[String, CellRuntime]
  pub mut focus_id : String?
  pub mut selected_id : String?
  pub mut status : String
  pub mut banner : String
  pub mut running : Bool
  pub mut request_generation : Int64
  pub mut applied_generation : Int64
  pub mut last_run_ms : Int64
  pub mut last_edit_ms : Int64
  pub undo_stack : Array[String]
  pub redo_stack : Array[String]
  pub completion : CompletionState
  pub mut recent_files : Array[String]
  pub mut math_engine_line : String
  pub mut math_engine_ok : Bool
  pub mut math_fallback : Bool
  pub settings : AppSettings
  pub clipboard_status : String
  pub mut import_open : Bool
  pub mut import_text : String
  pub mut import_preview : CsvPreview?
  pub mut import_name : String
  pub mut import_delimiter : String
  pub mut import_has_header : Bool
  pub mut import_mapping : Array[ImportColumnMapping]
  pub mut import_missing_text : String
  pub mut import_sel_row : Int32
  pub mut import_sel_col : Int32
  pub mut find_open : Bool
  pub mut find_query : String
  pub mut menu_open : String
  pub mut help_open : Bool
  pub mut help_selected : Int32
  pub mut formula_service_ready : Bool
}

///|
pub fn AppModel::new(settings : AppSettings) -> AppModel {
  let doc = DocModel::new_document()
  let m : Map[String, CellRuntime] = Map([])
  m["c1"] = CellRuntime::make("c1", CodeBlock)
  {
    doc,
    cells: m,
    focus_id: Some("c1"),
    selected_id: Some("c1"),
    status: "就绪",
    banner: "",
    running: false,
    request_generation: 0L,
    applied_generation: 0L,
    last_run_ms: 0L,
    last_edit_ms: 0L,
    undo_stack: [],
    redo_stack: [],
    completion: CompletionState::empty(),
    recent_files: [],
    math_engine_line: "",
    math_engine_ok: false,
    math_fallback: true,
    settings,
    clipboard_status: "",
    import_open: false,
    import_text: "",
    import_preview: None,
    import_name: "",
    import_delimiter: ",",
    import_has_header: true,
   import_mapping: [],
   import_missing_text: "",
   import_sel_row: -1,
   import_sel_col: -1,
    find_open: false,
    find_query: "",
    menu_open: "",
    help_open: false,
    help_selected: 0,
    formula_service_ready: false,
  }
}

///|
pub fn AppModel::sync_cells(self : AppModel) -> Unit {
  let seen : Map[String, Bool] = Map([])
  for c in self.doc.cells {
    seen[c.id] = true
    match self.cells.get(c.id) {
      Some(rt) => {
        rt.kind = c.kind
        rt.collapsed = c.collapsed
      }
      None => {
        let rt = CellRuntime::make(c.id, c.kind)
        rt.collapsed = c.collapsed
        self.cells[c.id] = rt
      }
    }
  }
  let stale : Array[String] = []
  for id, _ in self.cells {
    if !seen.contains(id) {
      stale.push(id)
    }
  }
  for id in stale {
    self.cells.remove(id)
  }
  if self.focus_id is Some(fid) && !seen.contains(fid) {
    self.focus_id = if self.doc.cells.length() > 0 {
      Some(self.doc.cells[0].id)
    } else {
      None
    }
  }
}

///|
pub fn AppModel::focus_cell(self : AppModel, id : String) -> Unit {
  if self.doc.find_index(id) >= 0 {
    self.focus_id = Some(id)
    self.selected_id = Some(id)
  }
}

///|
pub fn AppModel::push_undo_snapshot(self : AppModel) -> Unit {
  self.undo_stack.push(self.doc.serialize())
  if self.undo_stack.length() > 100 {
    ignore(self.undo_stack.remove(0))
  }
  self.redo_stack.clear()
}

///|
pub fn AppModel::undo(self : AppModel) -> Bool {
  if self.undo_stack.is_empty() {
    return false
  }
  let snap = match self.undo_stack.pop() {
    Some(s) => s
    None => return false
  }
  self.redo_stack.push(self.doc.serialize())
  self.restore_snapshot(snap)
  true
}

///|
pub fn AppModel::redo(self : AppModel) -> Bool {
  if self.redo_stack.is_empty() {
    return false
  }
  let snap = match self.redo_stack.pop() {
    Some(s) => s
    None => return false
  }
  self.undo_stack.push(self.doc.serialize())
  self.restore_snapshot(snap)
  true
}

///|
fn AppModel::restore_snapshot(self : AppModel, snap : String) -> Unit {
  let path = self.doc.path
  let parsed = DocModel::parse(snap, path)
  match parsed {
    Ok(doc) => {
      let old_ver = self.doc.version
      self.doc = doc
      self.doc.version = old_ver + 1L
      self.sync_cells()
      self.mark_all_pending()
      self.status = "已撤销/重做，待重新计算"
    }
    Err(e) => self.banner = "撤销失败: " + e
  }
}

///|
pub fn AppModel::mark_all_pending(self : AppModel) -> Unit {
  for c in self.doc.cells {
    if c.kind is CodeBlock {
      match self.cells.get(c.id) {
        Some(rt) =>
          if rt.result_text != "" {
            rt.status = CELL_STATUS_STALE
          } else if c.source.trim().to_owned() != "" {
            rt.status = CELL_STATUS_PENDING
          }
        None => ()
      }
    }
  }
}

///|
pub fn AppModel::load_document(self : AppModel, doc : DocModel, path : String) -> Unit {
  self.doc = doc
  self.doc.path = path
  self.cells = Map([])
  self.sync_cells()
  self.undo_stack.clear()
  self.redo_stack.clear()
  self.focus_id = if self.doc.cells.length() > 0 {
    Some(self.doc.cells[0].id)
  } else {
    None
  }
  self.selected_id = self.focus_id
  self.banner = ""
  self.status = "已打开 " + path
  self.completion.visible = false
}

///|
pub fn AppModel::set_cell_source(
  self : AppModel,
  id : String,
  source : String,
  record_undo : Bool,
) -> Bool {
  let idx = self.doc.find_index(id)
  if idx < 0 {
    return false
  }
  if self.doc.cells[idx].source == source {
    return false
  }
  if record_undo {
    self.push_undo_snapshot()
  }
  ignore(self.doc.set_source(id, source))
  match self.cells.get(id) {
    Some(rt) => {
      if rt.result_text != "" {
        rt.status = CELL_STATUS_STALE
      } else {
        rt.status = if source.trim().to_owned() == "" {
          CELL_STATUS_EMPTY
        } else {
          CELL_STATUS_PENDING
        }
      }
      rt.errors = []
    }
    None => ()
  }
  true
}

///|
pub fn AppModel::add_block(
  self : AppModel,
  anchor_id : String,
  kind : BlockKind,
  source : String,
) -> String {
  self.push_undo_snapshot()
  let id = self.doc.add_cell_after(anchor_id, kind, source)
  self.sync_cells()
  self.focus_id = Some(id)
  self.selected_id = Some(id)
  self.status = "新增" + kind.label() + "块 " + id
  id
}

///|
pub fn AppModel::add_block_after_focused(
  self : AppModel,
  kind : BlockKind,
  source : String,
) -> String {
  let anchor = match self.focus_id {
    Some(id) => id
    None =>
      if self.doc.cells.length() == 0 {
        ""
      } else {
        self.doc.cells[self.doc.cells.length() - 1].id
      }
  }
  self.add_block(anchor, kind, source)
}

///|
pub fn AppModel::delete_block(self : AppModel, id : String) -> Bool {
  if self.doc.cells.length() <= 1 {
    self.status = "至少保留一个块"
    return false
  }
  self.push_undo_snapshot()
  let idx = self.doc.find_index(id)
  let ok = self.doc.remove_cell(id)
  if ok {
    self.sync_cells()
    if idx >= 0 {
      let next_idx = if idx >= self.doc.cells.length() {
        self.doc.cells.length() - 1
      } else {
        idx
      }
      if next_idx >= 0 && next_idx < self.doc.cells.length() {
        self.focus_id = Some(self.doc.cells[next_idx].id)
      } else {
        self.focus_id = None
      }
    }
    self.status = "已删除块 " + id
  }
  ok
}

///|
pub fn AppModel::duplicate_block(self : AppModel, id : String) -> Bool {
  self.push_undo_snapshot()
  match self.doc.duplicate_cell(id) {
    Some(new_id) => {
      self.sync_cells()
      self.focus_id = Some(new_id)
      self.selected_id = Some(new_id)
      self.status = "已复制块为 " + new_id
      true
    }
    None => false
  }
}

///|
pub fn AppModel::move_block(self : AppModel, id : String, delta : Int) -> Bool {
  self.push_undo_snapshot()
  let ok = self.doc.move_cell(id, delta)
  if !ok {
    ignore(self.undo_stack.pop())
  }
  ok
}

///|
pub fn AppModel::toggle_collapsed(self : AppModel, id : String) -> Unit {
  let idx = self.doc.find_index(id)
  if idx < 0 {
    return
  }
  let v = !self.doc.cells[idx].collapsed
  self.doc.cells[idx].collapsed = v
  match self.cells.get(id) {
    Some(rt) => rt.collapsed = v
    None => ()
  }
}

///|
pub fn AppModel::apply_kernel_outcome(
  self : AppModel,
  outcome : KernelOutcome,
  generation : Int64,
) -> String {
  if generation != self.request_generation {
    return "丢弃过期计算响应（generation）"
  }
  if outcome.request_doc_id != self.doc.id {
    self.running = false
    return "丢弃旧文档计算结果"
  }
  if outcome.request_version != self.doc.version {
    self.running = false
    self.status = "丢弃过期计算响应（文档已修改）"
    return self.status
  }
  let current_ids : Map[String, Bool] = Map([])
  for c in self.doc.cells {
    current_ids[c.id] = true
  }
  let mut ignored_ids = 0
  for id, _ in outcome.results {
    if !current_ids.contains(id) {
      ignored_ids = ignored_ids + 1
    }
  }
  let mut n_ok = 0
  let mut n_err = 0
  for c in self.doc.cells {
    let rt = match self.cells.get(c.id) {
      Some(r) => r
      None => {
        let r = CellRuntime::make(c.id, c.kind)
        self.cells[c.id] = r
        r
      }
    }
    if c.kind != CodeBlock {
      continue
    }
    if c.source.trim().to_owned() == "" {
      rt.status = CELL_STATUS_EMPTY
      rt.errors = []
      rt.result_text = ""
      rt.raw_result = None
      rt.result_kind = ""
      rt.result_version = self.doc.version
      rt.result_source = c.source
      rt.result_doc_id = self.doc.id
      continue
    }
    let errs : Array[KernelCellError] = match outcome.errors.get(c.id) {
      Some(list) => list
      None => []
    }
    if errs.length() > 0 {
      n_err = n_err + 1
      rt.errors = errs
      rt.status = CELL_STATUS_ERROR
      if rt.result_text != "" {
        rt.result_version = -1L
      }
      rt.result_doc_id = self.doc.id
      rt.result_source = c.source
    } else {
      rt.errors = []
      match outcome.results.get(c.id) {
        Some(text) => {
          n_ok = n_ok + 1
          rt.result_text = text
          rt.result_kind = match outcome.kinds.get(c.id) {
            Some(k) => k
            None => ""
          }
          rt.raw_result = outcome.raw.get(c.id)
          rt.status = CELL_STATUS_OK
          rt.result_version = self.doc.version
          rt.result_source = c.source
          rt.result_doc_id = self.doc.id
        }
        None => {
          rt.status = if !outcome.ok && rt.result_text != "" { CELL_STATUS_STALE } else { CELL_STATUS_EMPTY }
         if rt.status == CELL_STATUS_STALE {
           rt.result_version = -1L
         }
          if rt.status != CELL_STATUS_STALE { rt.result_text = "" }
          if rt.status != CELL_STATUS_STALE { rt.raw_result = None }
          if rt.status != CELL_STATUS_STALE { rt.result_kind = "" }
        }
      }
    }
  }
  self.running = false
  self.applied_generation = generation
  let file_err_text = if outcome.file_errors.length() > 0 {
    outcome.file_errors.map(fn(e) { e.format() }).join("\n")
  } else {
    ""
  }
  if file_err_text != "" {
    self.banner = file_err_text
  } else if self.banner.has_prefix("计算") || self.banner.has_prefix("内核") {
    self.banner = ""
  }
  let err_part = if n_err > 0 {
    "，" + n_err.to_string() + " 项错误"
  } else {
    ""
  }
  let ignored_part = if ignored_ids > 0 {
    "，忽略 " + ignored_ids.to_string() + " 条未知单元结果"
  } else {
    ""
  }
  self.status =
    "计算完成：" +
    n_ok.to_string() +
    " 项成功" +
    err_part +
    ignored_part +
    " · " +
    self.last_run_ms.to_string() +
    " ms"
  self.status
}

///|
pub fn AppModel::run_sync(self : AppModel, _now_ms : Int64) -> Result[Unit, String] {
  self.request_generation = self.request_generation + 1L
  let gen = self.request_generation
  let t0 = r5_now_ms()
  self.running = true
  match run_kernel_direct(self.doc) {
    Ok(outcome) => {
      self.last_run_ms = (r5_now_ms() - t0).max(0L)
      let msg = self.apply_kernel_outcome(outcome, gen)
      self.status = msg
      Ok(())
    }
    Err(e) => {
      self.last_run_ms = (r5_now_ms() - t0).max(0L)
      self.running = false
      self.banner = "计算失败: " + e
      Err(e)
    }
  }
}

///|
pub fn AppModel::cell_ids(self : AppModel) -> Array[String] {
  let out : Array[String] = []
  for c in self.doc.cells {
    out.push(c.id)
  }
  out
}

///|
pub fn AppModel::has_blocking_error(self : AppModel) -> Bool {
  for _, rt in self.cells {
    if rt.status == CELL_STATUS_ERROR && !rt.errors.is_empty() {
      return true
    }
  }
  false
}
