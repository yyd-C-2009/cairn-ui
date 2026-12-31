// R5 Cairn Measure application runtime. Owns the document worksheet UI,
// event/command dispatch, file lifecycle, MathJax async pump and kernel
// computation. Runs on top of the public Cairn UI `AppHost` interface.

///|
pub const R5_MENU_H : Double = 22.0

///|
pub const R5_STATUS_H : Double = 22.0

///|
pub const R5_BLOCK_MARGIN : Double = 4.0

///|
pub const R5_BLOCK_HEADER_H : Double = 24.0

///|
pub const R5_EDITOR_PAD : Double = 6.0

///|
pub const R5_HINT_GAP : Double = 14.0

///|
pub const R5_CHART_H : Double = 232.0

///|
pub const R5_CHART_CTRL_H : Double = 22.0

///|
pub const R5_TOOLBAR_BTN_H : Double = 26.0

///|
pub struct HitTarget {
  pub rect : @c.Rect
  pub action : String
  pub param : String
}

///|
pub struct AppLayout {
  pub width : Double
  pub height : Double
  pub dpi : Int32
  pub scale : Double
  pub menu_h : Double
  pub toolbar_h : Double
  pub banner_h : Double
  pub status_h : Double
  pub content_x : Double
  pub content_y : Double
  pub content_w : Double
  pub content_h : Double
  pub sidebar : @c.Rect
  pub sidebar_visible : Bool
  pub sidebar_w : Double
  pub toolbar_hits : Array[HitTarget]
  pub menu_hits : Array[HitTarget]
}

///|
struct ToolbarSpec {
  label : String
  command : String
}

///|
fn toolbar_specs() -> Array[ToolbarSpec] {
  [
    { label: "新建", command: "new" },
    { label: "打开", command: "open" },
    { label: "保存", command: "save" },
    { label: "运行", command: "run" },
    { label: "代码", command: "add_code" },
    { label: "文本", command: "add_text" },
    { label: "公式", command: "add_formula" },
    { label: "导入", command: "import" },
    { label: "查找", command: "find" },
    { label: "主题", command: "theme" },
    { label: "侧栏", command: "toggle_sidebar" },
    { label: "帮助", command: "help" },
  ]
}

///|
fn menu_specs() -> Array[(String, Array[ToolbarSpec])] {
  [
    (
      "文件",
      [
        { label: "新建", command: "new" },
        { label: "打开…", command: "open" },
        { label: "保存", command: "save" },
        { label: "另存为…", command: "save_as" },
        { label: "导入 CSV/TSV…", command: "import" },
       { label: "导出图表 SVG…", command: "export_svg" },
       { label: "导出图表 TikZ…", command: "export_tikz" },
       { label: "导出表格 LaTeX…", command: "table_export" },
       { label: "导出 LaTeX 报告…", command: "export_report" },
        { label: "退出", command: "close" },
      ],
    ),
    (
      "编辑",
      [
        { label: "撤销", command: "undo" },
        { label: "重做", command: "redo" },
        { label: "剪切", command: "cut" },
        { label: "复制", command: "copy" },
        { label: "粘贴", command: "paste" },
        { label: "查找", command: "find" },
       { label: "手动补全 (Ctrl+Space)", command: "complete" },
        { label: "删除块", command: "delete_block" },
        { label: "复制块", command: "duplicate_block" },
       { label: "复制诊断/详情", command: "copy_details" },
        { label: "上移块", command: "move_up" },
        { label: "下移块", command: "move_down" },
      ],
    ),
    (
      "视图",
      [
        { label: "切换主题", command: "theme" },
        { label: "表格预览…", command: "table_preview" },
        { label: "切换侧栏", command: "toggle_sidebar" },
        { label: "字号增大", command: "font_plus" },
        { label: "字号减小", command: "font_minus" },
        { label: "诊断开关", command: "toggle_diagnostics" },
      ],
    ),
    (
      "运行",
      [
        { label: "运行全部", command: "run" },
        { label: "运行当前块", command: "run_cell" },
      ],
    ),
    (
      "帮助",
      [
        { label: "补全/帮助", command: "help" },
        { label: "设置", command: "settings" },
      ],
    ),
  ]
}

///|
pub struct AppRuntime {
  priv host : @runtime.AppHost
  priv model : AppModel
  priv view : @runtime.R4VirtualView
  priv mut editors : Map[String, @runtime.R4EditorSession]
  priv clipboard_mock : @system_services.MockSystemProvider?
  priv clipboard : @runtime.R4ClipboardAdapter
  priv math : @mathjax.MathTypesetService
  priv catalog : Catalog
  priv mut closed : Bool
  priv mut dirty : Bool
  priv mut hits : Array[HitTarget]
  priv mut layout : AppLayout
  priv mut math_layouts : Map[String, @math_typeset.MathLayout]
  priv mut math_errors : Map[String, String]
  priv mut math_pending : Map[String, Bool]
  priv mut math_requested : Map[String, String]
  priv mut suppress_dialogs : Bool
  priv mut test_open_path : String?
  priv mut test_save_path : String?
  priv mut last_click_us : Int64
  priv mut last_click_action : String
  priv mut dragging_chart : String?
  priv mut drag_last_x : Double
  priv mut drag_last_y : Double
  priv mut last_focus_id : String?
  priv mut ime_composing_focus : Bool
  priv mut sidebar_scroll : Double
  priv settings_path : String
  priv mut last_frame_count : Int64
  priv mut pending_run_ms : Int64
  priv mut last_run_request_ms : Int64
  priv mut last_run_done_ms : Int64
  priv mut last_import_error : String
  priv mut help_query : String
  priv mut close_after_save : Bool
  priv mut last_repaint_height_cache : Array[Double]
  priv mut last_height_key : String
  priv mut last_visible_first : Int32
  priv mut last_visible_last : Int32
  priv mut last_math_requests : Int64
  priv mut last_import_preview_text : String
  priv mut last_import_delimiter : String
  priv mut last_import_header : Bool
  priv mut last_import_checksum : Int64
  priv mut import_scroll : Double
  priv mut import_map_scroll : Double
  priv mut import_edit_field : String
  priv mut import_edit_col : Int32
  priv mut import_edit_buffer : String
  priv mut import_edit_replace : Bool
  priv mut import_map_screen : @c.Rect
  priv mut import_preview_screen : @c.Rect
  priv mut import_kernel_used : Bool
  priv mut focused_editor_screen : @c.Rect?
  priv mut chart_rects : Map[String, @c.Rect]
  priv mut table_preview_open : Bool
  priv mut table_preview_cell : String
  priv mut table_preview_scroll_x : Double
  priv mut table_preview_scroll_y : Double
  priv mut table_preview_latex : String
  priv mut table_preview_error : String
  priv mut table_preview_screen : @c.Rect
  priv mut table_grid_screen : @c.Rect
  priv mut table_max_scroll_x : Double
  priv mut table_max_scroll_y : Double
  priv mut table_drag_axis : String
  priv mut table_drag_track : @c.Rect
  priv mut help_scroll : Int32
  priv mut help_visible_rows : Int32
  priv mut help_list_screen : @c.Rect
  priv mut help_detail_screen : @c.Rect
  priv mut help_detail_key : String
  priv mut help_detail_box : @adaptive_text.AdaptiveTextBox?
  priv mut pending_focus_scroll : String
  priv mut last_ime_focus : String?
  priv scheduled_commands : Array[(Int64, String)]
  priv scheduled_edits : Array[(Int64, String, String)]
  priv mut async_compute : Bool
  priv mut compute_handle : Int64
  priv mut compute_gen : Int64
  priv mut compute_req_path : String
  priv mut compute_resp_path : String
  priv mut compute_doc_id : String
  priv mut compute_version : Int64
  priv mut compute_serial : Int64
}

///|
fn AppLayout::empty() -> AppLayout {
  {
    width: 0.0,
    height: 0.0,
    dpi: 96,
    scale: 1.0,
    menu_h: R5_MENU_H,
    toolbar_h: 34.0,
    banner_h: 0.0,
    status_h: R5_STATUS_H,
    content_x: 0.0,
    content_y: 56.0,
    content_w: 0.0,
    content_h: 0.0,
    sidebar: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    sidebar_visible: false,
    sidebar_w: 0.0,
    toolbar_hits: [],
    menu_hits: [],
  }
}

///|
fn r5_rect_contains(r : @c.Rect, x : Double, y : Double) -> Bool {
  x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h
}

///|
struct AppColors {
  bg : UInt32
  panel : UInt32
  text : UInt32
  muted : UInt32
  accent : UInt32
  error : UInt32
  border : UInt32
}

///|
fn r5_theme_colors(dark : Bool) -> AppColors {
  if dark {
    {
      bg: 0xFF101418U,
      panel: 0xFF1A2028U,
      text: 0xFFE6EDF3U,
      muted: 0xFF9AA7B8U,
      accent: 0xFF5B9DFFU,
      error: 0xFFF87171U,
      border: 0xFF2B3644U,
    }
  } else {
    {
      bg: 0xFFF7F9FBU,
      panel: 0xFFFFFFFFU,
      text: 0xFF1F2937U,
      muted: 0xFF6B7280U,
      accent: 0xFF2563EBU,
      error: 0xFFDC2626U,
      border: 0xFFD1D5DBU,
    }
  }
}

///|
fn r5_now_ms() -> Int64 {
  @tracing.qpc_now_us() / 1000L
}

///|
fn AppRuntime::create(
  visible : Bool,
  title : String,
  width : Double,
  height : Double,
  force_warp : Bool,
  isolated : Bool,
  prefer_mathjax : Bool,
) -> Result[AppRuntime, String] {
  let host = if visible {
    match @runtime.AppHost::create(title, width, height, force_warp) {
      Err(e) => return Err(e)
      Ok(h) => h
    }
  } else {
    match @runtime.AppHost::create_hidden(title, width, height, force_warp) {
      Err(e) => return Err(e)
      Ok(h) => h
    }
  }
  let mock = if isolated {
    Some(@system_services.MockSystemProvider::new())
  } else {
    None
  }
  let clipboard = match mock {
    Some(m) => @runtime.R4ClipboardAdapter::new(m)
    None => @runtime.R4ClipboardAdapter::new(host.system_provider())
  }
  let data_dir = if isolated { "" } else { r5_app_data_dir() }
  let settings_path = if data_dir == "" {
    ""
  } else if data_dir.has_suffix("\\") || data_dir.has_suffix("/") {
    data_dir + "settings.json"
  } else {
    data_dir + "\\settings.json"
  }
  let settings = if settings_path != "" {
    match @runtime.r4_read_document_file(settings_path) {
      Ok(f) => AppSettings::parse(f.text)
      Err(_) => AppSettings::default()
    }
  } else {
    AppSettings::default()
  }
  let model = AppModel::new(settings)
  let view = match
    @runtime.R4VirtualView::new(70.0, 3, width.max(120.0), height.max(80.0), @c.R3_DEFAULT_WHEEL_STEP_DIP) {
    Err(e) => {
      host.close()
      return Err("virtual list: " + e)
    }
    Ok(v) => v
  }
  view.set_count(model.doc.cells.length())
  let math = @mathjax.MathTypesetService::create(prefer_mathjax)
  let catalog = load_language_catalog()
  let rt : AppRuntime = {
    host,
    model,
    view,
    editors: Map([]),
    clipboard_mock: mock,
    clipboard,
    math,
    catalog,
    closed: false,
    dirty: true,
    hits: [],
    layout: AppLayout::empty(),
    math_layouts: Map([]),
    math_errors: Map([]),
    math_pending: Map([]),
    math_requested: Map([]),
    suppress_dialogs: false,
    test_open_path: None,
    test_save_path: None,
    last_click_us: 0L,
    last_click_action: "",
    dragging_chart: None,
    drag_last_x: 0.0,
    drag_last_y: 0.0,
    last_focus_id: None,
    ime_composing_focus: false,
    sidebar_scroll: 0.0,
    settings_path,
    last_frame_count: 0L,
    pending_run_ms: 0L,
    last_run_request_ms: 0L,
    last_run_done_ms: 0L,
    last_import_error: "",
    help_query: "",
    close_after_save: false,
    last_repaint_height_cache: [],
    last_height_key: "",
    last_visible_first: 0,
    last_visible_last: 0,
    last_math_requests: 0L,
    last_import_preview_text: "",
    last_import_delimiter: "",
    last_import_header: true,
    last_import_checksum: 0L,
    import_scroll: 0.0,
   import_map_scroll: 0.0,
   import_edit_field: "",
   import_edit_col: -1,
   import_edit_buffer: "",
   import_edit_replace: false,
   import_map_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
   import_preview_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
   import_kernel_used: false,
    focused_editor_screen: None,
    chart_rects: Map([]),
    table_preview_open: false,
    table_preview_cell: "",
    table_preview_scroll_x: 0.0,
    table_preview_scroll_y: 0.0,
    table_preview_latex: "",
    table_preview_error: "",
    table_preview_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    table_grid_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    table_max_scroll_x: 0.0,
    table_max_scroll_y: 0.0,
    table_drag_axis: "",
    table_drag_track: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    help_scroll: 0,
    help_visible_rows: 0,
    help_list_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    help_detail_screen: { x: 0.0, y: 0.0, w: 0.0, h: 0.0 },
    help_detail_key: "",
    help_detail_box: None,
    pending_focus_scroll: "",
    last_ime_focus: None,
   scheduled_commands: [],
   scheduled_edits: [],
   async_compute: true,
   compute_handle: 0L,
   compute_gen: 0L,
   compute_req_path: "",
   compute_resp_path: "",
   compute_doc_id: "",
   compute_version: 0L,
   compute_serial: 0L,
  }
  rt.refresh_math_engine_status()
  rt.model.recent_files = rt.model.settings.recent_files.copy()
  if !isolated && visible && rt.settings_path != "" {
    let hwnd = rt.host.hwnd()
    if rt.model.settings.maximized {
      r5_set_window_pos(hwnd, 0, 0, 0, 0, true)
    } else if rt.model.settings.window_x != -2147483648 ||
      rt.model.settings.window_y != -2147483648 {
      let w = rt.model.settings.window_w.round().to_int()
      let h = rt.model.settings.window_h.round().to_int()
      if w >= 200 && h >= 120 {
        r5_set_window_pos(
          hwnd,
          rt.model.settings.window_x,
          rt.model.settings.window_y,
          w,
          h,
          false,
        )
      }
    }
  }
  Ok(rt)
}

///|
fn load_language_catalog() -> Catalog {
  let candidates = [
    "cairn-measure/src/web/config/language-catalog.json",
    "../../cairn-measure/src/web/config/language-catalog.json",
    "../cairn-measure/src/web/config/language-catalog.json",
  ]
  for rel in candidates {
    let path = r5_find_resource(rel)
    if path != "" {
      match @runtime.r4_read_document_file(path) {
        Ok(f) => {
          let c = Catalog::parse(f.text)
          if c.ok {
            return c
          }
        }
        Err(_) => ()
      }
    }
  }
  Catalog::empty_with_diagnostic(
    "language catalog not found or malformed; tried " + candidates.join(", "),
  )
}

///|
fn AppRuntime::refresh_math_engine_status(self : AppRuntime) -> Unit {
  self.model.math_engine_line = self.math.engine_status_line()
  self.model.math_engine_ok = self.math.is_mathjax_ready() && !self.math.fallback()
  self.model.math_fallback = self.math.fallback()
  self.model.formula_service_ready = true
}

///|
fn AppRuntime::set_status(self : AppRuntime, msg : String) -> Unit {
  self.model.status = msg
  self.dirty = true
}

///|
fn AppRuntime::set_banner(self : AppRuntime, msg : String) -> Unit {
  self.model.banner = msg
  self.dirty = true
}

///|
fn AppRuntime::save_settings(self : AppRuntime) -> Unit {
  if self.settings_path == "" {
    return
  }
  let hwnd = self.host.hwnd()
  if hwnd != 0 {
    let maxed = r5_is_maximized(hwnd)
    self.model.settings.maximized = maxed
    if !maxed {
      match r5_window_rect(hwnd) {
        Some((x, y, w, h)) =>
          if w >= 200 && h >= 120 {
            self.model.settings.window_x = x
            self.model.settings.window_y = y
            self.model.settings.window_w = w.to_double()
            self.model.settings.window_h = h.to_double()
          }
        None => ()
      }
    }
  }
  self.model.settings.last_dpi = self.host.dpi()
  let json = self.model.settings.to_json()
  ignore(@runtime.r4_write_document_file(self.settings_path, json, false, false))
}

///|
fn AppRuntime::dispose_editors(self : AppRuntime) -> Unit {
  for _, ed in self.editors {
    ed.dispose()
  }
  self.editors = Map([])
}

///|
fn AppRuntime::rebuild_editors(self : AppRuntime) -> Unit {
  self.dispose_editors()
  self.last_focus_id = None
  self.math_layouts = Map([])
  self.math_errors = Map([])
  self.math_pending = Map([])
  self.math_requested = Map([])
}

///|
fn AppRuntime::editor_source_width(self : AppRuntime, kind : BlockKind, content_w : Double) -> Double {
  let inner_w = (content_w - 16.0).max(60.0)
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
fn AppRuntime::ensure_editor(self : AppRuntime, id : String) -> Result[@runtime.R4EditorSession, String] {
  match self.editors.get(id) {
    Some(ed) => Ok(ed)
    None => {
      let cell = match self.model.doc.find_cell(id) {
        Some(c) => c
        None => return Err("missing cell " + id)
      }
      let font_size = self.model.settings.editor_font_size
      let w = self.editor_source_width(cell.kind, self.layout.content_w)
      let h = if cell.kind is CodeBlock {
        70.0
      } else {
        48.0
      }
      let clip_iface : &@c.Clipboard = self.clipboard
      let engine = self.host.text_engine()
      let ed = match
        @runtime.R4EditorSession::new(
          cell.source,
          engine,
          clip_iface,
          font_size,
          h,
          w,
          self.host.dpi(),
        ) {
        Err(e) => return Err("editor " + id + ": " + e)
        Ok(s) => s
      }
      match ed.set_viewport(w, self.host.dpi(), h) {
        Err(e) => {
          ed.dispose()
          return Err(e)
        }
        Ok(_) => ()
      }
      self.editors.set(id, ed)
      Ok(ed)
    }
  }
}

///|
fn AppRuntime::open_document_path(self : AppRuntime, path : String) -> Result[Unit, String] {
  let file = match @runtime.r4_read_document_file(path) {
    Ok(f) => f
    Err(e) => return Err("打开失败: " + e)
  }
  let doc = match DocModel::parse(file.text, path) {
    Ok(d) => d
    Err(e) => return Err("无法打开 \"" + path + "\": " + e)
  }
  self.model.load_document(doc, path)
  self.model.settings.note_recent(path)
  self.model.recent_files = self.model.settings.recent_files.copy()
  self.save_settings()
  self.rebuild_editors()
  self.view.set_count(self.model.doc.cells.length())
  ignore(self.view.jump_to_offset(0.0))
  self.dirty = true
  self.run_compute(r5_now_ms())
  self.dirty = true
  Ok(())
}

///|
fn AppRuntime::save_document_to(self : AppRuntime, path : String) -> Result[Unit, String] {
  if path == "" {
    return Err("保存失败: 空路径")
  }
  if self.model.doc.is_dirty() {
    self.pending_run_ms = 0L
  }
  // Validate serialized JSON before touching the target file, then write
  // atomically through the runtime temp+replace helper.
  let text = self.model.doc.serialize()
  let _ = @json.parse(text) catch {
    e => return Err("保存失败: 序列化结果不是合法 JSON: " + e.to_string())
  }
  let version_at_save = self.model.doc.version
  match @runtime.r4_write_document_file(path, text, false, false) {
    Err(e) => {
      self.set_banner("保存失败：" + e)
      self.set_status("保存失败（原文件保持不动，更改仍未保存）")
      Err(e)
    }
    Ok(_) => {
      self.model.doc.mark_saved(path, version_at_save)
      // Edits made while the write was in progress keep the document dirty.
      self.model.settings.note_recent(path)
      self.model.recent_files = self.model.settings.recent_files.copy()
      self.save_settings()
      self.set_banner("")
      self.set_status("已保存到 " + path)
      self.dirty = true
      Ok(())
    }
  }
}

///|
fn AppRuntime::confirm_discard(self : AppRuntime) -> Bool {
  if self.suppress_dialogs {
    return true
  }
  confirm_message(
    "Cairn Measure",
    "当前文档有未保存的更改，确定放弃并继续吗？",
  )
}

///|
fn AppRuntime::request_open_with_protection(self : AppRuntime, path : String) -> Result[Unit, String] {
  if self.model.doc.is_dirty() && !self.confirm_discard() {
    return Err("已取消打开（保留未保存修改）")
  }
  self.open_document_path(path)
}

///|
fn AppRuntime::open_dialog(self : AppRuntime) -> Result[Unit, String] {
  if self.suppress_dialogs {
    match self.test_open_path {
      Some(p) => {
        let res = self.request_open_with_protection(p)
        match res {
          Ok(_) => ()
          Err(e) => self.set_status(e)
        }
        return Ok(())
      }
      None => {
        self.set_status("打开已取消")
        return Ok(())
      }
    }
  }
  let req : @system_services.FileDialogRequest = {
    title: "打开 Cairn Measure 文档",
    filters: ["*.cmeasure", "*.*"],
    multiple: false,
  }
  match self.host.open_files(req) {
    Ok(res) =>
      if res.cancelled || res.paths.length() == 0 {
        self.set_status("打开已取消")
        Ok(())
      } else {
        let res2 = self.request_open_with_protection(res.paths[0])
        match res2 {
          Ok(_) => Ok(())
          Err(e) => {
            self.set_status(e)
            Ok(())
          }
        }
      }
    Err(e) => {
      self.set_status("打开失败: " + e)
      Ok(())
    }
  }
}

///|
fn AppRuntime::save_dialog_as(self : AppRuntime) -> Result[Unit, String] {
  let path = if self.suppress_dialogs {
    match self.test_save_path {
      Some(p) => p
      None => {
        self.set_status("保存已取消")
        return Ok(())
      }
    }
  } else {
    match self.host.save_file("另存为 .cmeasure") {
      Ok(res) =>
        if res.cancelled || res.paths.length() == 0 {
          self.set_status("保存已取消")
          return Ok(())
        } else {
          res.paths[0]
        }
      Err(e) => {
        self.set_status("保存失败: " + e)
        return Ok(())
      }
    }
  }
  let res = self.save_document_to(path)
  match res {
    Ok(_) => {
      self.close_after_save = false
      Ok(())
    }
    Err(e) => Err(e)
  }
}

///|
fn AppRuntime::save_current(self : AppRuntime) -> Result[Unit, String] {
  if self.model.doc.path == "" {
    self.save_dialog_as()
  } else {
    let p = self.model.doc.path
    self.save_document_to(p)
  }
}

///|
fn AppRuntime::new_document(self : AppRuntime) -> Unit {
  if self.model.doc.is_dirty() && !self.confirm_discard() {
    self.set_status("已取消新建（保留未保存修改）")
    return
  }
  let doc = DocModel::new_document()
  self.model.load_document(doc, "")
  self.rebuild_editors()
  self.view.set_count(self.model.doc.cells.length())
  self.dirty = true
  self.set_status("新建空白文档")
}
