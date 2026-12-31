// R4.5 mixed virtualized worksheet + window runtime: text, editable editor,
// formula and interactive chart blocks share the virtual list, node pool,
// DisplayList/FrameSnapshot, graphics render/present and frame tracing paths.

///|
#borrow(path, out_ok)
extern "C" fn r4_read_file_ffi(
  path : Bytes,
  path_len : Int32,
  max_bytes : Int32,
  out_ok : FixedArray[Int32],
) -> Bytes = "cairn_r4_read_file_utf8"

///|
#borrow(path, data)
extern "C" fn r4_write_file_ffi(
  path : Bytes,
  path_len : Int32,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_r4_write_file_utf8"

///|
///|
/// Reads a UTF-8 text file (used by benchmark/acceptance entry points to read
/// the shared acceptance configuration and by the file-open UI path).
pub fn r4_read_text_file_public(path : String) -> Result[String, String] {
  r4_read_text_file(path)
}

///|
fn r4_read_text_file(path : String) -> Result[String, String] {
  let p = @utf8.encode(path)
  let ok : FixedArray[Int32] = FixedArray::make(1, 0)
  let data = r4_read_file_ffi(p, p.length(), 8 * 1024 * 1024, ok)
  if ok[0] == 0 {
    Err("read file failed: " + path)
  } else {
    Ok(@utf8.decode_lossy(data))
  }
}

///|
fn r4_write_text_file(path : String, text : String) -> Result[Unit, String] {
  let p = @utf8.encode(path)
  let data = @utf8.encode(text)
  if r4_write_file_ffi(p, p.length(), data, data.length()) == 1 {
    Ok(())
  } else {
    Err("write file failed: " + path)
  }
}

///|
#borrow(title, text)
extern "C" fn r4_confirm_discard_ffi(
  hwnd : UInt64,
  title : Bytes,
  title_len : Int32,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "cairn_r4_confirm_discard"

///|
const R4_MAX_DOCUMENT_BYTES : Int32 = 8 * 1024 * 1024

///|
#borrow(path, out_meta)
extern "C" fn r4_read_file_ex_ffi(
  path : Bytes,
  path_len : Int32,
  max_bytes : Int32,
  out_meta : FixedArray[Int32],
) -> Bytes = "cairn_r4_read_file_utf8_ex"

///|
#borrow(path, data, out_meta)
extern "C" fn r4_write_file_atomic_ffi(
  path : Bytes,
  path_len : Int32,
  data : Bytes,
  data_len : Int32,
  out_meta : FixedArray[Int32],
) -> Int32 = "cairn_r4_write_file_atomic_utf8"

///|
pub(all) struct R4DocumentFile {
  text : String
  has_bom : Bool
  crlf : Bool
}

///|
fn r4_utf8_is_valid(data : Bytes) -> Bool {
  let n = data.length()
  let mut i = 0
  while i < n {
    let b0 = data[i].to_int() & 0xFF
    if b0 < 0x80 {
      i = i + 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      if i + 1 >= n {
        return false
      }
      let b1 = data[i + 1].to_int() & 0xFF
      if (b1 & 0xC0) != 0x80 {
        return false
      }
      i = i + 2
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      if i + 2 >= n {
        return false
      }
      let b1 = data[i + 1].to_int() & 0xFF
      let b2 = data[i + 2].to_int() & 0xFF
      if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 {
        return false
      }
      if b0 == 0xE0 && b1 < 0xA0 {
        return false
      }
      if b0 == 0xED && b1 >= 0xA0 {
        return false
      }
      i = i + 3
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      if i + 3 >= n {
        return false
      }
      let b1 = data[i + 1].to_int() & 0xFF
      let b2 = data[i + 2].to_int() & 0xFF
      let b3 = data[i + 3].to_int() & 0xFF
      if (b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80 {
        return false
      }
      if b0 == 0xF0 && b1 < 0x90 {
        return false
      }
      if b0 == 0xF4 && b1 > 0x8F {
        return false
      }
      i = i + 4
    } else {
      return false
    }
  }
  true
}

///|
fn r4_normalize_newlines(text : String) -> String {
  let sb = StringBuilder::new()
  let mut pending_cr = false
  for c in text {
    let cp = c.to_int()
    if cp == 13 {
      if pending_cr {
        sb.write_char('\n')
      }
      pending_cr = true
    } else if cp == 10 {
      sb.write_char('\n')
      pending_cr = false
    } else {
      if pending_cr {
        sb.write_char('\n')
        pending_cr = false
      }
      sb.write_char(c)
    }
  }
  if pending_cr {
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn r4_apply_crlf(text : String) -> String {
  let sb = StringBuilder::new()
  for c in text {
    let cp = c.to_int()
    if cp == 13 {
      continue
    } else if cp == 10 {
      sb.write_char('\r')
      sb.write_char('\n')
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
/// Strict UTF-8 document read with explicit BOM/line-ending detection and
/// explicit error messages (missing/permission/size limit/invalid encoding).
pub fn r4_read_document_file(path : String) -> Result[R4DocumentFile, String] {
  if path.length() == 0 {
    return Err("read failed: empty path")
  }
  let p = @utf8.encode(path)
  let meta : FixedArray[Int32] = FixedArray::make(4, 0)
  let data = r4_read_file_ex_ffi(p, p.length(), R4_MAX_DOCUMENT_BYTES, meta)
  if meta[0] == -2 {
    return Err(
      "file too large: limit=\{R4_MAX_DOCUMENT_BYTES} bytes, file=\{meta[1]} bytes: " +
      path,
    )
  }
  if meta[0] != 1 {
    return Err(
      "read failed (win32=\{meta[2]}): " + path,
    )
  }
  if !r4_utf8_is_valid(data) {
    return Err("invalid UTF-8 encoding: " + path)
  }
  let decoded = @utf8.decode_lossy(data)
  let has_bom = decoded.length() > 0 && decoded[0].to_int() == 0xFEFF
  let without_bom = if has_bom { decoded[1:].to_string() } else { decoded }
  let mut crlf = false
  let mut i = 0
  let bytes = @utf8.encode(without_bom)
  while i + 1 < bytes.length() {
    if (bytes[i].to_int() & 0xFF) == 13 &&
      (bytes[i + 1].to_int() & 0xFF) == 10 {
      crlf = true
      break
    }
    i = i + 1
  }
  let text = r4_normalize_newlines(without_bom)
  Ok({ text, has_bom, crlf })
}

///|
/// Atomic UTF-8 document write: temp file in the same directory, write all
/// bytes, flush, close, then MoveFileExW replace. On any failure the original
/// file is left untouched and the temp file is removed.
pub fn r4_write_document_file(
  path : String,
  text : String,
  has_bom : Bool,
  crlf : Bool,
) -> Result[Unit, String] {
  if path.length() == 0 {
    return Err("write failed: empty path")
  }
  let normalized = r4_normalize_newlines(text)
  let body_text = if crlf {
    r4_apply_crlf(normalized)
  } else {
    normalized
  }
  let payload_text = if has_bom { "\u{FEFF}" + body_text } else { body_text }
  let data = @utf8.encode(payload_text)
  let p = @utf8.encode(path)
  let meta : FixedArray[Int32] = FixedArray::make(4, 0)
  let ok = r4_write_file_atomic_ffi(
    p, p.length(), data, data.length(), meta,
  )
  if ok == 1 && meta[0] == 1 {
    Ok(())
  } else {
    Err(
      "write failed (win32=\{meta[2]}, written=\{meta[1]}/\{data.length()}): " +
      path,
    )
  }
}

///|
pub(all) enum R4BlockKind {
  TextBlock
  FormulaBlock
  ChartBlock
  EditorBlock
}

///|
pub(all) struct R4WorksheetInfo {
  blocks : Int32
  visible_blocks : Int32
  command_count : Int32
  signature : Int64
  theme_dark : Bool
  scroll_offset : Double
  zoom : Double
  content_updates : Int32
}

///|
pub fn R4BlockKind::label(self : R4BlockKind) -> String {
  match self {
    TextBlock => "text"
    FormulaBlock => "formula"
    ChartBlock => "chart"
    EditorBlock => "editor"
  }
}

///|
pub struct R4Worksheet {
  priv view : R4VirtualView
  priv blocks : Array[R4BlockKind]
  priv heights : Array[Double]
  priv chart : R4ChartModel
  priv math : R4MathBlock
  priv editors : Map[Int32, R4EditorSession]
  priv clipboard_mock : @system_services.MockSystemProvider?
  priv clipboard : R4ClipboardAdapter
  priv clipboard_is_native : Bool
  priv engine : @directwrite.TextEngine
  priv mut dark : Bool
  priv mut width : Double
  priv mut height : Double
  priv mut dpi : Int32
  priv mut last_first : Int32
  priv mut last_last : Int32
  priv mut last_snapshot_seq : Int64
  priv mut last_ops_signature : Int64
  priv mut last_command_count : Int32
  priv mut last_visible_blocks : Int32
  priv mut last_state_us : Int64
  priv mut content_updates : Int32
  priv mut dirty : Bool
  priv mut editor_focused : Bool
  priv mut focused_editor : Int32?
  priv mut zoom_level : Double
  priv mut toolbar_checked : Bool
  priv mut toolbar_slider : Double
  priv mut slider_dragging : Bool
  priv mut panning_chart : Bool
  priv mut pan_last_x : Double
  priv mut pan_last_y : Double
  priv mut pending_high_surrogate : Int32
  priv mut last_wheel_target : String
  priv mut requested_open : Bool
  priv mut requested_save : Bool
  priv mut last_status : String
  priv mut ime_backend_label : String
  priv mut active_editor : Int32?
  priv doc_paths : Map[Int32, String]
  priv doc_versions : Map[Int32, Int64]
  priv doc_dirty : Map[Int32, Bool]
  priv doc_bom : Map[Int32, Bool]
  priv doc_crlf : Map[Int32, Bool]
  priv mut doc_version_counter : Int64
  priv mut vector_requests : Array[@vg.VectorDrawRequest]
  priv mut math_service : @mathjax.MathTypesetService?
}

///|
fn r4_worksheet_kind(index : Int32) -> R4BlockKind {
  match index % 10 {
    0 | 1 | 2 | 3 | 4 | 5 => TextBlock
    6 => FormulaBlock
    7 => ChartBlock
    _ => EditorBlock
  }
}

///|
/// Fixed heights for non-content-driven blocks. Text/Formula blocks derive
/// their height from actual DirectWrite/layout_math metrics below.
fn r4_worksheet_height(kind : R4BlockKind) -> Double {
  match kind {
    TextBlock => 58.0
    FormulaBlock => 76.0
    ChartBlock => 232.0
    EditorBlock => 156.0
  }
}

///|
const R4_BLOCK_MARGIN_V : Double = 8.0

///|
const R4_TEXT_PADDING_TOP : Double = 6.0

///|
const R4_TEXT_PADDING_BOTTOM : Double = 6.0

///|
const R4_TEXT_PARAGRAPH_GAP : Double = 4.0

///|
const R4_EDITOR_PADDING_TOP : Double = 6.0

///|
const R4_EDITOR_PADDING_BOTTOM : Double = 4.0

///|
const R4_EDITOR_FOOTER_H : Double = 18.0

///|
const R4_EDITOR_BORDER_H : Double = 1.0

///|
const R4_EDITOR_BLOCK_ROW_H : Double = 156.0

///|
pub fn r4_text_block_paragraph(idx : Int32, line : Int32) -> String {
  "Paragraph \{idx} line \{line}: Cairn R4 mixed worksheet content block \{idx * 3 + line} scrolling with virtual reuse and theme tokens."
}

///|
fn R4Worksheet::text_block_width(self : R4Worksheet) -> Double {
  (self.width - 44.0).max(20.0)
}

///|
fn R4Worksheet::measured_text_height(
  self : R4Worksheet,
  text : String,
  font_size : Double,
  max_width : Double,
) -> Double {
  match self.engine.try_measure(text, font_size, max_width) {
    Ok(m) => if m.height > 0.0 { m.height } else { font_size * 1.25 }
    Err(_) => font_size * 1.25
  }
}

///|
fn R4Worksheet::compute_block_height(
  self : R4Worksheet,
  idx : Int32,
  kind : R4BlockKind,
) -> Double {
  match kind {
    TextBlock => {
      let w = self.text_block_width()
      let mut sum = 0.0
      for l in 0..<3 {
        sum = sum + self.measured_text_height(r4_text_block_paragraph(idx, l), 14.0, w)
        if l < 2 {
          sum = sum + R4_TEXT_PARAGRAPH_GAP
        }
      }
      R4_BLOCK_MARGIN_V + R4_TEXT_PADDING_TOP + sum + R4_TEXT_PADDING_BOTTOM
    }
    FormulaBlock => {
      let w = self.text_block_width()
      let measure : &@c.Measure = self.engine
      let opts = {
        ..@math_typeset.MathRenderOptions::default(true),
        font_size_dip: 18.0,
        color: @vg.ThemeForeground,
      }.with_width(w)
      let layout = match self.math_service {
        Some(svc) =>
          svc.layout_latex(
            r4_latex_formula_sample(), opts, measure, 1L,
          ).layout
        None =>
          @math_typeset.math_engine_layout(
            @math_typeset.Latex(r4_latex_formula_sample()), opts, measure,
          )
      }
      if !layout.has_errors() && layout.height > 0.0 {
        R4_BLOCK_MARGIN_V + 12.0 + layout.height + 6.0 + R4_EDITOR_FOOTER_H
      } else {
        match self.math.layout_with(18.0, w, measure) {
          Ok(box) => R4_BLOCK_MARGIN_V + 12.0 + box.height + 6.0 + R4_EDITOR_FOOTER_H
          Err(_) => 76.0
        }
      }
    }
    ChartBlock => 232.0
    EditorBlock => R4_EDITOR_BLOCK_ROW_H
  }
}

///|
/// Recomputes all content-driven block heights from actual layout metrics and
/// updates the virtual list height index. With `preserve_anchor` the first
/// visible anchored row keeps its pixel position.
fn R4Worksheet::recompute_block_heights(
  self : R4Worksheet,
  preserve_anchor : Bool,
) -> Result[Unit, String] {
  let mut changed = false
  for i in 0..<self.blocks.length() {
    let h = self.compute_block_height(i, self.blocks[i])
    if (h - self.heights[i]).abs() > 0.01 {
      self.heights[i] = h
      if preserve_anchor {
        match self.view.correct_row_height(i, h) {
          Err(e) => return Err("worksheet row height: " + e)
          Ok(_) => ()
        }
      } else {
        match self.view.set_row_height_raw(i, h) {
          Err(e) => return Err("worksheet row height: " + e)
          Ok(_) => ()
        }
      }
      changed = true
    }
  }
  if changed {
    self.dirty = true
  }
  Ok(())
}

///|
fn r4_worksheet_points(n : Int32) -> Array[@downsampling.Sample] {
  let pts : Array[@downsampling.Sample] = []
  let nan = 0.0 / 0.0
  let mut i = 0
  while i < n {
    let x = i.to_double()
    let mut y = (((i * 37) % 1000).to_double() - 500.0) / 40.0
    if i % 50000 == 0 {
      y = 62.0
    }
    if i % 100000 < 5 {
      y = nan
    }
    pts.push({ x, y })
    i = i + 1
  }
  pts
}

///|
fn r4_ops_signature(ops : Array[@c.DrawOp]) -> Int64 {
  let mut h = 1469598103934665603L
  for op in ops {
    let v : Int64 = match op {
      @c.DrawOp::Fill(r, c) =>
        ((r.x + r.y + r.w + r.h) * 31.0).to_int64() + c.to_int64()
      @c.DrawOp::Line(x1, y1, x2, y2, w, c) =>
        ((x1 + y1 + x2 + y2 + w) * 17.0).to_int64() + c.to_int64()
      @c.DrawOp::Text(t, r, size, c) =>
        (t.length() + (r.y * 13.0).to_int() + (size * 7.0).to_int()).to_int64() +
        c.to_int64()
      @c.DrawOp::Image(id, r) =>
        id.slot.to_int64() * 131L + id.generation.to_int64() * 17L +
        r.y.to_int().to_int64()
      @c.DrawOp::PushClip(r) => (r.x + r.y + r.w + r.h).to_int64()
      @c.DrawOp::PopClip => 7L
      @c.DrawOp::PushOffset(dx, dy) => (dx * 3.0 + dy * 5.0).to_int64()
      @c.DrawOp::PopOffset => 11L
    }
    h = (h ^ v) * 1099511628211L
  }
  h
}

///|
/// Isolated construction for unit tests only: uses an in-memory mock system
/// provider (never the OS clipboard). Production uses `new_with_provider`.
pub fn R4Worksheet::new(
  engine : @directwrite.TextEngine,
  width : Double,
  height : Double,
  block_count : Int32,
  chart_points : Int32,
) -> Result[R4Worksheet, String] {
  let mock = @system_services.MockSystemProvider::new()
  R4Worksheet::new_with_mock(engine, width, height, block_count, chart_points, mock)
}

///|
/// Explicit isolated construction (tests / mock environments only).
pub fn R4Worksheet::new_with_mock(
  engine : @directwrite.TextEngine,
  width : Double,
  height : Double,
  block_count : Int32,
  chart_points : Int32,
  mock : @system_services.MockSystemProvider,
) -> Result[R4Worksheet, String] {
  let adapter = R4ClipboardAdapter::new(mock)
  R4Worksheet::new_core(
    engine, width, height, block_count, chart_points, adapter, Some(mock), false,
  )
}

///|
/// Production construction: every editor block shares the real native Windows
/// clipboard provider passed by the runtime system bridge.
pub fn R4Worksheet::new_with_provider(
  engine : @directwrite.TextEngine,
  width : Double,
  height : Double,
  block_count : Int32,
  chart_points : Int32,
  provider : &@system_services.SystemProvider,
) -> Result[R4Worksheet, String] {
  let adapter = R4ClipboardAdapter::new(provider)
  R4Worksheet::new_core(
    engine, width, height, block_count, chart_points, adapter, None, true,
  )
}

///|
fn R4Worksheet::new_core(
  engine : @directwrite.TextEngine,
  width : Double,
  height : Double,
  block_count : Int32,
  chart_points : Int32,
  clipboard : R4ClipboardAdapter,
  clipboard_mock : @system_services.MockSystemProvider?,
  clipboard_is_native : Bool,
) -> Result[R4Worksheet, String] {
  if block_count <= 0 || chart_points <= 1 {
    return Err("worksheet requires positive block and chart point counts")
  }
  let view = match R4VirtualView::new(58.0, 3, width, height, @c.R3_DEFAULT_WHEEL_STEP_DIP) {
    Err(e) => return Err("worksheet view: " + e)
    Ok(v) => v
  }
  let blocks : Array[R4BlockKind] = []
  let heights : Array[Double] = []
  for i in 0..<block_count {
    let k = r4_worksheet_kind(i)
    blocks.push(k)
    heights.push(r4_worksheet_height(k))
  }
  view.set_count(block_count)
  for i in 0..<block_count {
    ignore(view.set_row_height_raw(i, heights[i]))
  }
  let pts = r4_worksheet_points(chart_points)
  let domain : @charts.ChartDomain = {
    xmin: 0.0,
    xmax: (chart_points - 1).to_double(),
    ymin: -16.0,
    ymax: 70.0,
  }
  let vp : @charts.ChartViewport = { x: 0.0, y: 0.0, w: (width - 32.0).max(80.0), h: 190.0 }
  let chart = match
    R4ChartModel::new(pts, domain, vp, 140, @downsampling.DownsampleStrategy::MinMax) {
    Err(e) => return Err("worksheet chart: " + e)
    Ok(c) => c
  }
  let math = R4MathBlock::new(r4_sample_formula())
  let ws : R4Worksheet = {
    view,
    blocks,
    heights,
    chart,
    math,
    editors: {},
    clipboard_mock,
    clipboard,
    clipboard_is_native,
    engine,
    dark: false,
    width,
    height,
    dpi: 96,
    last_first: 0,
    last_last: 0,
    last_snapshot_seq: 0L,
    last_ops_signature: 0L,
    last_command_count: 0,
    last_visible_blocks: 0,
    last_state_us: 0L,
    content_updates: 0,
    dirty: true,
    editor_focused: false,
    focused_editor: None,
    zoom_level: 1.0,
    toolbar_checked: false,
    toolbar_slider: 0.25,
    slider_dragging: false,
    panning_chart: false,
    pan_last_x: 0.0,
    pan_last_y: 0.0,
    pending_high_surrogate: 0,
    last_wheel_target: "page",
    requested_open: false,
    requested_save: false,
    last_status: "",
    ime_backend_label: "none",
    active_editor: None,
    doc_paths: {},
    doc_versions: {},
    doc_dirty: {},
    doc_bom: {},
    doc_crlf: {},
    doc_version_counter: 0L,
    vector_requests: [],
    math_service: if clipboard_is_native {
      Some(@mathjax.MathTypesetService::create(true))
    } else {
      None
    },
  }
  match ws.recompute_block_heights(false) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok(ws)
}

///|
fn r4_editor_initial_text(block_index : Int32) -> String {
  "Editor block \{block_index}: Cairn mixed worksheet\nsecond line of editable text with 中文 and emoji 😀\nthird line for cursor movement and selection drag\nfourth line: Home End Backspace Delete Enter Tab\nfifth line: Ctrl+A Ctrl+C Ctrl+X Ctrl+V Ctrl+Z Ctrl+Y\nsixth line: keep scrolling and edit beyond first four lines\nseventh line: isolated state for editor block \{block_index}"
}

///|
fn R4Worksheet::editor_viewport_w(self : R4Worksheet) -> Double {
  (self.width - 44.0).max(80.0)
}

///|
fn R4Worksheet::editor_viewport_h(self : R4Worksheet) -> Double {
  let inner_h = (R4_EDITOR_BLOCK_ROW_H - R4_BLOCK_MARGIN_V).max(10.0)
  (inner_h - R4_EDITOR_PADDING_TOP - R4_EDITOR_PADDING_BOTTOM - R4_EDITOR_FOOTER_H - R4_EDITOR_BORDER_H).max(8.0)
}

///|
fn R4Worksheet::ensure_editor(self : R4Worksheet, idx : Int32) -> Result[Unit, String] {
  if self.editors.contains(idx) {
    return Ok(())
  }
  let clip_iface : &@c.Clipboard = self.clipboard
  let session = match
    R4EditorSession::new(
      r4_editor_initial_text(idx),
      self.engine,
      clip_iface,
      15.0,
      self.editor_viewport_h(),
      self.editor_viewport_w(),
      self.dpi,
    ) {
    Err(e) => return Err("worksheet editor \{idx}: " + e)
    Ok(s) => s
  }
  match session.set_viewport(
    self.editor_viewport_w(),
    self.dpi,
    self.editor_viewport_h(),
  ) {
    Err(e) => return Err("worksheet editor viewport: " + e)
    Ok(_) => ()
  }
  self.editors.set(idx, session)
  Ok(())
}

///|
fn R4Worksheet::focus_editor(self : R4Worksheet, idx : Int32) -> Unit {
  if self.focused_editor is Some(prev) && prev == idx {
    return
  }
  if self.focused_editor is Some(prev) {
    match self.editors.get(prev) {
      Some(ed) => {
        ed.focus(false)
        self.editors.set(prev, ed)
      }
      None => ()
    }
  }
  if self.ensure_editor(idx) is Ok(_) {
    match self.editors.get(idx) {
      Some(ed) => {
        ed.focus(true)
        self.editors.set(idx, ed)
      }
      None => ()
    }
    self.focused_editor = Some(idx)
    self.active_editor = Some(idx)
    self.editor_focused = true
    self.dirty = true
  }
}

///|
fn R4Worksheet::blur_editor(self : R4Worksheet) -> Unit {
  if self.focused_editor is Some(prev) {
    match self.editors.get(prev) {
      Some(ed) => {
        ed.focus(false)
        self.editors.set(prev, ed)
      }
      None => ()
    }
  }
  self.focused_editor = None
  self.editor_focused = false
  self.dirty = true
}

///|
fn R4Worksheet::editor_indices(self : R4Worksheet) -> Array[Int32] {
  let out : Array[Int32] = []
  for i in 0..<self.blocks.length() {
    if self.blocks[i] is EditorBlock {
      out.push(i)
    }
  }
  out
}

///|
fn R4Worksheet::focus_next_editor(self : R4Worksheet, backwards : Bool) -> Unit {
  let indices = self.editor_indices()
  if indices.length() == 0 {
    return
  }
  let target = match self.focused_editor {
    None => {
      let mut chosen = indices[0]
      let mut found = false
      let mut i = self.last_first
      while i < self.last_last && !found {
        if self.blocks[i] is EditorBlock {
          chosen = i
          found = true
        }
        i = i + 1
      }
      chosen
    }
    Some(cur) => {
      let mut pos = 0
      let mut found = false
      for i in 0..<indices.length() {
        if indices[i] == cur {
          pos = i
          found = true
        }
      }
      if !found {
        indices[0]
      } else if backwards {
        indices[(pos - 1 + indices.length()) % indices.length()]
      } else {
        indices[(pos + 1) % indices.length()]
      }
    }
  }
  self.focus_editor(target)
}

///|
pub fn R4Worksheet::is_dirty(self : R4Worksheet) -> Bool {
  self.dirty
}

///|
/// Test hook: marks the worksheet dirty without changing any content/version.
pub fn R4Worksheet::force_dirty(self : R4Worksheet) -> Unit {
  self.dirty = true
}

///|
pub fn R4Worksheet::clear_dirty(self : R4Worksheet) -> Unit {
  self.dirty = false
}

///|
pub fn R4Worksheet::last_state_us(self : R4Worksheet) -> Int64 {
  self.last_state_us
}

///|
pub fn R4Worksheet::scroll_offset(self : R4Worksheet) -> Double {
  self.view.scroll_offset()
}

///|
pub fn R4Worksheet::max_scroll_offset(self : R4Worksheet) -> Double {
  self.view.max_scroll_offset()
}

///|
pub fn R4Worksheet::jump_to_offset(self : R4Worksheet, offset : Double) -> Result[Unit, String] {
  let r = self.view.jump_to_offset(offset)
  if r is Ok(_) {
    self.dirty = true
  }
  r
}

///|
pub fn R4Worksheet::wheel(
  self : R4Worksheet,
  delta_notches : Double,
  now_us : Int64,
) -> Result[Double, String] {
  let t0 = @tracing.qpc_now_us()
  let out = match self.view.wheel(delta_notches, now_us) {
    Err(e) => return Err(e)
    Ok(o) => o
  }
  let t1 = @tracing.qpc_now_us()
  self.last_state_us = (t1 - t0).max(0L)
  self.dirty = true
  Ok(out.residual_dip)
}

///|
pub fn R4Worksheet::key_event(
  self : R4Worksheet,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  now_us : Int64,
) -> Unit {
  self.key_event_mods(code, ctrl, shift, false, now_us)
}

///|
pub fn R4Worksheet::key_event_mods(
  self : R4Worksheet,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Unit {
  if code == 9 && !ctrl && !alt {
    if self.focused_editor is Some(_) && shift {
      self.focus_next_editor(true)
    } else {
      self.focus_next_editor(false)
    }
    return
  }
  if ctrl && !alt {
    match code {
      79 => {
        self.requested_open = true
        self.dirty = true
        return
      }
      83 => {
        self.requested_save = true
        self.dirty = true
        return
      }
      84 => {
        self.toggle_theme()
        return
      }
      _ => ()
    }
  }
  let mut edited = false
  if self.focused_editor is Some(idx) {
    match self.editors.get(idx) {
      Some(ed) => {
        let out = ed.key_with_mods(code, ctrl, shift, alt, now_us)
        edited = out.changed
        self.editors.set(idx, ed)
      }
      None => ()
    }
  }
  if !edited && self.focused_editor is None {
    match code {
      33 => {
        let cur = self.view.scroll_offset()
        ignore(self.view.jump_to_offset((cur - self.height).max(0.0)))
      }
      34 => {
        let cur = self.view.scroll_offset()
        ignore(self.view.jump_to_offset(cur + self.height))
      }
      36 => ignore(self.view.jump_to_offset(0.0))
      35 => ignore(self.view.jump_to_end())
      _ => ()
    }
  }
  if edited {
    self.content_updates = self.content_updates + 1
    match self.focused_editor {
      Some(idx) => self.mark_document_dirty(idx)
      None => ()
    }
  }
  self.dirty = true
}

///|
pub fn R4Worksheet::text_input(self : R4Worksheet, text : String, now_us : Int64) -> Unit {
  if self.focused_editor is Some(idx) {
    match self.editors.get(idx) {
      Some(ed) => {
        let out = ed.text_input(text, now_us)
        if out.changed {
          self.content_updates = self.content_updates + 1
          self.mark_document_dirty(idx)
        }
        self.editors.set(idx, ed)
      }
      None => ()
    }
  }
  self.dirty = true
}

///|
/// Routes one UTF-16 code unit from WM_CHAR/WM_IME_CHAR into the focused
/// editor, reassembling surrogate pairs. This path is used when no native IME
/// host is attached; the runtime instead feeds characters through the IME
/// bridge so echo suppression stays active.
pub fn R4Worksheet::text_char_code(self : R4Worksheet, code : Int32, now_us : Int64) -> Unit {
  if self.focused_editor is None {
    return
  }
  if code >= 0xD800 && code <= 0xDBFF {
    self.pending_high_surrogate = code
    return
  }
  if code >= 0xDC00 && code <= 0xDFFF {
    if self.pending_high_surrogate != 0 {
      let hi = self.pending_high_surrogate
      self.pending_high_surrogate = 0
      let cp = 0x10000 + ((hi - 0xD800) << 10) + (code - 0xDC00)
      match cp.to_char() {
        Some(c) => self.text_input(c.to_string(), now_us)
        None => self.text_input("?", now_us)
      }
    }
    return
  }
  self.pending_high_surrogate = 0
  match code.to_char() {
    Some(c) => self.text_input(c.to_string(), now_us)
    None => self.text_input("?", now_us)
  }
}

///|
pub fn R4Worksheet::focused_editor_index(self : R4Worksheet) -> Int32? {
  self.focused_editor
}

///|
pub fn R4Worksheet::focused_editor_text(self : R4Worksheet) -> String {
  match self.focused_editor {
    Some(idx) =>
      match self.editors.get(idx) {
        Some(ed) => ed.text()
        None => ""
      }
    None => ""
  }
}

///|
pub fn R4Worksheet::focused_editor_caret(self : R4Worksheet) -> Int32 {
  match self.focused_editor {
    Some(idx) =>
      match self.editors.get(idx) {
        Some(ed) => ed.caret()
        None => 0
      }
    None => 0
  }
}

///|
pub fn R4Worksheet::focused_editor_selection(self : R4Worksheet) -> @c.TextRange {
  match self.focused_editor {
    Some(idx) =>
      match self.editors.get(idx) {
        Some(ed) => ed.selection()
        None => { start_utf16: 0, end_utf16: 0 }
      }
    None => { start_utf16: 0, end_utf16: 0 }
  }
}

///|
pub fn R4Worksheet::focused_editor_preedit(self : R4Worksheet) -> String {
  match self.focused_editor {
    Some(idx) =>
      match self.editors.get(idx) {
        Some(ed) => ed.preedit()
        None => ""
      }
    None => ""
  }
}

///|
pub fn R4Worksheet::focused_editor_composing(self : R4Worksheet) -> Bool {
  match self.focused_editor {
    Some(idx) =>
      match self.editors.get(idx) {
        Some(ed) => ed.is_composing()
        None => false
      }
    None => false
  }
}

///|
pub fn R4Worksheet::editor_text_for_block(self : R4Worksheet, idx : Int32) -> String {
  match self.editors.get(idx) {
    Some(ed) => ed.text()
    None => ""
  }
}

///|
pub fn R4Worksheet::set_editor_text_for_block(
  self : R4Worksheet,
  idx : Int32,
  text : String,
) -> Result[Unit, String] {
  if self.ensure_editor(idx) is Err(e) {
    return Err(e)
  }
  match self.editors.get(idx) {
    Some(ed) => {
      // Select all through the editor so caret/anchor/undo state stay in sync,
      // then replace the selection with the requested text.
      ignore(ed.key(65, true, false, 0L))
      let out = if text.length() == 0 {
        ed.key(46, false, false, 0L)
      } else {
        ed.text_input(text, 0L)
      }
      self.editors.set(idx, ed)
      match out.error {
        Some(e) => Err(e)
        None => {
          self.content_updates = self.content_updates + 1
          self.mark_document_dirty(idx)
          self.dirty = true
          Ok(())
        }
      }
    }
    None => Err("editor block missing")
  }
}

///|
pub fn R4Worksheet::ime_backend(self : R4Worksheet) -> String {
  self.ime_backend_label
}

///|
pub fn R4Worksheet::set_ime_backend(self : R4Worksheet, label : String) -> Unit {
  self.ime_backend_label = label
}

///|
pub fn R4Worksheet::last_status(self : R4Worksheet) -> String {
  self.last_status
}

///|
pub fn R4Worksheet::set_status(self : R4Worksheet, status : String) -> Unit {
  self.last_status = status
  self.dirty = true
}

///|
pub fn R4Worksheet::take_requested_open(self : R4Worksheet) -> Bool {
  let v = self.requested_open
  self.requested_open = false
  v
}

///|
pub fn R4Worksheet::take_requested_save(self : R4Worksheet) -> Bool {
  let v = self.requested_save
  self.requested_save = false
  v
}

///|
pub fn R4Worksheet::request_open(self : R4Worksheet) -> Unit {
  self.requested_open = true
}

///|
pub fn R4Worksheet::request_save(self : R4Worksheet) -> Unit {
  self.requested_save = true
}

///|
pub fn R4Worksheet::last_wheel_target(self : R4Worksheet) -> String {
  self.last_wheel_target
}

///|
pub fn R4Worksheet::toggle_checkbox(self : R4Worksheet) -> Unit {
  self.toolbar_checked = !self.toolbar_checked
  self.content_updates = self.content_updates + 1
  self.dirty = true
}

///|
pub fn R4Worksheet::set_slider_value(self : R4Worksheet, value : Double) -> Unit {
  let old_zoom = self.zoom_level
  let v = value.max(0.0).min(1.0)
  self.toolbar_slider = v
  let target = 0.5 + v * 2.0
  if old_zoom > 0.0 && target > 0.0 {
    let factor = target / old_zoom
    match self.zoom_chart(factor) {
      Ok(_) => ()
      Err(_) => ()
    }
  }
  self.dirty = true
}

///|
pub fn R4Worksheet::focus_first_editor(self : R4Worksheet) -> Unit {
  let indices = self.editor_indices()
  if indices.length() > 0 {
    self.focus_editor(indices[0])
  }
}

///|
pub fn R4Worksheet::toggle_theme(self : R4Worksheet) -> Unit {
  self.dark = !self.dark
  self.chart.invalidate_canvas()
  self.content_updates = self.content_updates + 1
  self.dirty = true
}

///|
pub fn R4Worksheet::is_dark(self : R4Worksheet) -> Bool {
  self.dark
}

///|
pub fn R4Worksheet::zoom_chart(self : R4Worksheet, factor : Double) -> Result[Unit, String] {
  let px = (self.width - 32.0) / 2.0
  let py = 95.0
  match self.chart.zoom_at(px, py, factor) {
    Err(e) => Err(e)
    Ok(_) => {
      self.zoom_level = self.zoom_level * factor
      self.content_updates = self.content_updates + 1
      self.dirty = true
      Ok(())
    }
  }
}

///|
pub fn R4Worksheet::pan_chart(self : R4Worksheet, dx : Double, dy : Double) -> Result[Unit, String] {
  match self.chart.pan_pixels(dx, dy) {
    Err(e) => Err(e)
    Ok(_) => {
      self.content_updates = self.content_updates + 1
      self.dirty = true
      Ok(())
    }
  }
}

///|
pub fn R4Worksheet::content_updates(self : R4Worksheet) -> Int32 {
  self.content_updates
}

///|
pub fn R4Worksheet::set_viewport(
  self : R4Worksheet,
  width : Double,
  height : Double,
  dpi : Int32,
) -> Result[Unit, String] {
  if width <= 0.0 || height <= 0.0 {
    return Err("worksheet viewport must be positive")
  }
  self.width = width
  self.height = height
  self.dpi = dpi
  match self.view.set_viewport(width, height) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.view.set_dpi(dpi) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let indices = self.editor_indices()
  for idx in indices {
    match self.editors.get(idx) {
      Some(ed) => {
        match
          ed.set_viewport(
            self.editor_viewport_w(),
            dpi,
            self.editor_viewport_h(),
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        match ed.ime_test_dpi_change(dpi) {
          Ok(_) => ()
          Err(_) => ()
        }
        self.editors.set(idx, ed)
      }
      None => ()
    }
  }
  self.chart.set_viewport({
    x: 0.0,
    y: 0.0,
    w: (width - 32.0).max(80.0),
    h: 190.0,
  })
  match self.recompute_block_heights(true) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.dirty = true
  Ok(())
}

///|
/// Layout pass: synchronizes the virtual list / node pool / redraw plan.
pub fn R4Worksheet::layout_pass(self : R4Worksheet) -> Result[Unit, String] {
  let rep = match self.view.sync() {
    Err(e) => return Err("worksheet layout: " + e)
    Ok(r) => r
  }
  self.last_first = rep.first
  self.last_last = rep.last_exclusive
  Ok(())
}

///|
pub fn r4_worksheet_toolbar_height() -> Double {
  34.0
}

///|
fn r4_theme_button_rect() -> @c.Rect {
  { x: 8.0, y: 6.0, w: 88.0, h: 22.0 }
}

///|
fn r4_checkbox_rect() -> @c.Rect {
  { x: 104.0, y: 9.0, w: 16.0, h: 16.0 }
}

///|
fn r4_slider_rect() -> @c.Rect {
  { x: 230.0, y: 6.0, w: 150.0, h: 22.0 }
}

///|
fn r4_open_button_rect() -> @c.Rect {
  { x: 392.0, y: 6.0, w: 64.0, h: 22.0 }
}

///|
fn r4_save_button_rect() -> @c.Rect {
  { x: 464.0, y: 6.0, w: 64.0, h: 22.0 }
}

///|
fn r4_rect_contains(r : @c.Rect, x : Double, y : Double) -> Bool {
  x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h
}

///|
/// Display list generation for the current visible range (after layout_pass).
pub fn R4Worksheet::build_snapshot(
  self : R4Worksheet,
  seq : Int64,
  scale : Double,
  measure : &@c.Measure,
  _now_us : Int64,
) -> Result[@c.FrameSnapshot, String] {
  let bg = if self.dark { 0xFF101418U } else { 0xFFF7F9FBU }
  let panel = if self.dark { 0xFF1A2028U } else { 0xFFFFFFFFU }
  let text_color = if self.dark { 0xFFE6EDF3U } else { 0xFF1F2937U }
  let muted = if self.dark { 0xFF9AA7B8U } else { 0xFF556070U }
  let accent = if self.dark { 0xFF5B9DFFU } else { 0xFF2563EBU }
  let ops : Array[@c.DrawOp] = []
  self.vector_requests = []
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.width, h: self.height }
  ops.push(@c.DrawOp::Fill(viewport, bg))
  let toolbar_h = r4_worksheet_toolbar_height()
  let content_clip : @c.Rect = {
    x: 0.0,
    y: toolbar_h,
    w: self.width,
    h: (self.height - toolbar_h).max(1.0),
  }
  ops.push(@c.DrawOp::PushClip(content_clip))
  let mut visible = 0
  let mut i = self.last_first
  while i < self.last_last {
    let key = (i + 1).to_int64()
    let rect = match self.view.row_rect(key) {
      Some(r) => Some(r)
      None => None
    }
    match rect {
      None => ()
      Some(rect) =>
        if rect.y + toolbar_h + rect.h > toolbar_h &&
          rect.y + toolbar_h < self.height {
          visible = visible + 1
          let bx = 12.0
          let by = rect.y + toolbar_h + 4.0
          let bw = (self.width - 24.0).max(40.0)
          let bh = (rect.h - 8.0).max(10.0)
          let inner : @c.Rect = { x: bx, y: by, w: bw, h: bh }
          ops.push(@c.DrawOp::Fill(inner, panel))
          ops.push(@c.DrawOp::Line(bx, by + bh, bx + bw, by + bh, 1.0, muted))
          let kind = self.blocks[i]
          // Every block's content is clipped to its own inner rect; no child
          // can draw into neighbouring blocks.
          ops.push(@c.DrawOp::PushClip(inner))
          match kind {
            TextBlock => {
              let text_w = (bw - 20.0).max(20.0)
              let mut y = by + R4_TEXT_PADDING_TOP
              for l in 0..<3 {
                let text = r4_text_block_paragraph(i, l)
                let h = self.measured_text_height(text, 14.0, text_w)
                ops.push(
                  @c.DrawOp::Text(
                    text,
                    { x: bx + 10.0, y, w: text_w, h },
                    14.0,
                    text_color,
                  ),
                )
                y = y + h + R4_TEXT_PARAGRAPH_GAP
              }
            }
            FormulaBlock => {
              let opts = {
                ..@math_typeset.MathRenderOptions::default(true),
                font_size_dip: 18.0,
                color: @vg.ThemeForeground,
              }.with_width((bw - 20.0).max(20.0))
              let layout = self.math_formula_layout(
                opts, measure,
              )
              if !layout.has_errors() && layout.vector_scene.items.length() > 0 {
                let theme = if self.dark {
                  @vg.VectorThemeColors::dark()
                } else {
                  @vg.VectorThemeColors::light()
                }
                let flat = layout.vector_scene.flatten(theme)
                self.vector_requests.push(
                  @vg.VectorDrawRequest::new(
                    flat,
                    @vg.VectorTransform::translate(bx + 12.0, by + 12.0),
                    Some(@vg.VectorBounds::from_rect(bx, by, bw, bh)),
                  ),
                )
              } else {
                let tmp : Array[@c.DrawOp] = []
                match self.math.append_ops(18.0, bw - 20.0, measure, tmp) {
                  Err(e) => return Err("worksheet formula: " + e)
                  Ok(_) => ()
                }
                ops.push(@c.DrawOp::PushOffset(bx + 12.0, by + 12.0))
                for op in tmp {
                  ops.push(op)
                }
                ops.push(@c.DrawOp::PopOffset)
              }
              let label : @c.Rect = {
                x: bx + 10.0,
                y: by + bh - R4_EDITOR_FOOTER_H - 2.0,
                w: 160.0,
                h: 16.0,
              }
              ops.push(@c.DrawOp::Text("formula block \{i}", label, 12.0, muted))
            }
            ChartBlock => {
              let chart_ops = match self.chart.build(measure, 12.0) {
                Err(e) => return Err("worksheet chart: " + e)
                Ok(o) => o
              }
              let label : @c.Rect = {
                x: bx + 10.0,
                y: by + 4.0,
                w: (bw - 20.0).max(20.0),
                h: 16.0,
              }
              ops.push(
                @c.DrawOp::Text("chart block \{i} zoom=\{self.zoom_level}", label, 12.0, accent),
              )
              ops.push(@c.DrawOp::PushOffset(bx + 8.0, by + 22.0))
              for op in chart_ops {
                ops.push(op)
              }
              ops.push(@c.DrawOp::PopOffset)
            }
            EditorBlock => {
              ignore(self.ensure_editor(i))
              match self.editors.get(i) {
                None => ()
                Some(ed) => {
                  let text_x = bx + 10.0
                  let text_w = (bw - 20.0).max(20.0)
                  let text_y0 = by + R4_EDITOR_PADDING_TOP
                  let footer_h = R4_EDITOR_FOOTER_H
                  let border_h = R4_EDITOR_BORDER_H
                  let text_vp_h = (bh -
                  R4_EDITOR_PADDING_TOP -
                  R4_EDITOR_PADDING_BOTTOM -
                  footer_h -
                  border_h).max(8.0)
                  match ed.set_viewport(text_w, self.dpi, text_vp_h) {
                    Err(e) => return Err("worksheet editor viewport: " + e)
                    Ok(_) => ()
                  }
                  let text_vp : @c.Rect = {
                    x: text_x,
                    y: text_y0,
                    w: text_w,
                    h: text_vp_h,
                  }
                  ops.push(@c.DrawOp::PushClip(text_vp))
                  let line_count = ed.line_count()
                  let scroll = ed.scroll_offset()
                  let mut line = ed.line_at_y(scroll).max(0)
                  let mut drawn = 0
                  while line < line_count && drawn < 200 {
                    let y_local = ed.line_y(line) - scroll
                    let lh = ed.line_height_for(line).max(1.0)
                    if y_local >= text_vp_h {
                      break
                    }
                    if y_local + lh > 0.0 {
                      let text = match ed.read_line(line) {
                        Ok(t) => t
                        Err(_) => ""
                      }
                      for r in ed.selection_rects_line(line) {
                        ops.push(
                          @c.DrawOp::Fill(
                            {
                              x: text_x + r.x,
                              y: text_y0 + r.y,
                              w: r.w,
                              h: r.h,
                            },
                            0x332563EBU,
                          ),
                        )
                      }
                      ops.push(
                        @c.DrawOp::Text(
                          text,
                          { x: text_x, y: text_y0 + y_local, w: text_w, h: lh },
                          15.0,
                          text_color,
                        ),
                      )
                    }
                    line = line + 1
                    drawn = drawn + 1
                  }
                  let cur = ed.cursor_rect()
                  let preedit = ed.preedit()
                  if preedit.length() > 0 {
                    let (pw, ph) = ed.preedit_layout_metrics()
                    let pr : @c.Rect = {
                      x: text_x + cur.x,
                      y: text_y0 + cur.y,
                      w: pw.max(2.0),
                      h: ph.max(cur.h).max(12.0),
                    }
                    ops.push(@c.DrawOp::Fill(pr, 0x335B9DFFU))
                    ops.push(@c.DrawOp::Text(preedit, pr, 15.0, accent))
                    ops.push(
                      @c.DrawOp::Line(pr.x, pr.y + pr.h, pr.x + pr.w, pr.y + pr.h, 1.0, accent),
                    )
                  }
                  if self.focused_editor is Some(fi) && fi == i {
                    let caret : @c.Rect = {
                      x: text_x + cur.x,
                      y: text_y0 + cur.y,
                      w: 2.0,
                      h: cur.h.max(12.0),
                    }
                    ops.push(@c.DrawOp::Fill(caret, accent))
                  }
                  ops.push(@c.DrawOp::PopClip)
                  let status_y = by + bh - footer_h - border_h
                  let status : @c.Rect = {
                    x: text_x,
                    y: status_y,
                    w: text_w,
                    h: footer_h,
                  }
                  ops.push(
                    @c.DrawOp::Fill(
                      status,
                      if self.dark { 0xFF141A22U } else { 0xFFF0F3F7U },
                    ),
                  )
                  let label_text = if self.focused_editor is Some(fi) && fi == i {
                    "editor block \{i} (focused)"
                  } else {
                    "editor block \{i} (Tab/click to edit)"
                  }
                  let label : @c.Rect = {
                    x: text_x + 2.0,
                    y: status_y + 2.0,
                    w: (text_w - 4.0).max(20.0),
                    h: footer_h - 4.0,
                  }
                  ops.push(@c.DrawOp::Text(label_text, label, 12.0, muted))
                }
              }
            }
          }
          ops.push(@c.DrawOp::PopClip)
        }
    }
    i = i + 1
  }
  ops.push(@c.DrawOp::PopClip)
  let tb : @c.Rect = { x: 0.0, y: 0.0, w: self.width, h: toolbar_h }
  ops.push(@c.DrawOp::Fill(tb, panel))
  ops.push(@c.DrawOp::Line(0.0, toolbar_h, self.width, toolbar_h, 1.0, muted))
  let theme_btn = r4_theme_button_rect()
  ops.push(
    @c.DrawOp::Fill(
      theme_btn,
      if self.dark {
        0xFF2B3644U
      } else {
        0xFFE5E7EBU
      },
    ),
  )
  ops.push(
    @c.DrawOp::Text(
      if self.dark {
        "Theme: Dark"
      } else {
        "Theme: Light"
      },
      {
        x: theme_btn.x + 6.0,
        y: theme_btn.y + 3.0,
        w: theme_btn.w - 8.0,
        h: 16.0,
      },
      12.0,
      text_color,
    ),
  )
  let cb = r4_checkbox_rect()
  ops.push(@c.DrawOp::Fill(cb, if self.toolbar_checked { accent } else { panel }))
  ops.push(@c.DrawOp::Line(cb.x, cb.y, cb.x + cb.w, cb.y, 1.0, text_color))
  ops.push(@c.DrawOp::Line(cb.x, cb.y + cb.h, cb.x + cb.w, cb.y + cb.h, 1.0, text_color))
  ops.push(
    @c.DrawOp::Text(
      if self.toolbar_checked {
        "Grid ON"
      } else {
        "Grid OFF"
      },
      { x: cb.x + 22.0, y: cb.y, w: 84.0, h: 16.0 },
      12.0,
      text_color,
    ),
  )
  let sl = r4_slider_rect()
  ops.push(
    @c.DrawOp::Fill(
      { x: sl.x + 2.0, y: sl.y + 10.0, w: sl.w - 4.0, h: 3.0 },
      muted,
    ),
  )
  let knob_x = sl.x + 2.0 + (sl.w - 8.0) * self.toolbar_slider.max(0.0).min(1.0)
  ops.push(@c.DrawOp::Fill({ x: knob_x, y: sl.y + 5.0, w: 8.0, h: 13.0 }, accent))
  ops.push(
    @c.DrawOp::Text(
      "Zoom",
      { x: sl.x - 36.0, y: sl.y + 3.0, w: 34.0, h: 16.0 },
      12.0,
      text_color,
    ),
  )
  let ob = r4_open_button_rect()
  let sb = r4_save_button_rect()
  ops.push(
    @c.DrawOp::Fill(
      ob,
      if self.dark {
        0xFF2B3644U
      } else {
        0xFFE5E7EBU
      },
    ),
  )
  ops.push(
    @c.DrawOp::Text(
      "Open",
      { x: ob.x + 14.0, y: ob.y + 3.0, w: ob.w - 8.0, h: 16.0 },
      12.0,
      text_color,
    ),
  )
  ops.push(
    @c.DrawOp::Fill(
      sb,
      if self.dark {
        0xFF2B3644U
      } else {
        0xFFE5E7EBU
      },
    ),
  )
  ops.push(
    @c.DrawOp::Text(
      "Save",
      { x: sb.x + 16.0, y: sb.y + 3.0, w: sb.w - 8.0, h: 16.0 },
      12.0,
      text_color,
    ),
  )
  let status_text = if self.last_status.length() > 0 {
    self.last_status
  } else {
    "ime=\{self.ime_backend_label}"
  }
  ops.push(
    @c.DrawOp::Text(
      status_text,
      { x: 540.0, y: 8.0, w: (self.width - 548.0).max(40.0), h: 16.0 },
      11.0,
      muted,
    ),
  )
  let dl : @c.DisplayList = { items: ops }
  match @display_list.validate(dl) {
    Err(e) => return Err("worksheet display list: " + draw_error_to_string(e))
    Ok(_) => ()
  }
  let snapshot = @display_list.publish_snapshot(seq, scale, dl, { rects: [viewport] })
  self.last_snapshot_seq = seq
  self.last_command_count = ops.length()
  self.last_visible_blocks = visible
  self.last_ops_signature = r4_ops_signature(ops)
  Ok(snapshot)
}

///|
pub fn R4Worksheet::info(self : R4Worksheet) -> R4WorksheetInfo {
  {
    blocks: self.blocks.length(),
    visible_blocks: self.last_visible_blocks,
    command_count: self.last_command_count,
    signature: self.last_ops_signature,
    theme_dark: self.dark,
    scroll_offset: self.view.scroll_offset(),
    zoom: self.zoom_level,
    content_updates: self.content_updates,
  }
}

///|
pub fn R4Worksheet::last_signature(self : R4Worksheet) -> Int64 {
  self.last_ops_signature
}

///|
pub fn R4Worksheet::command_count(self : R4Worksheet) -> Int32 {
  self.last_command_count
}

///|
pub fn R4Worksheet::dispose(self : R4Worksheet) -> Unit {
  for i in 0..<self.blocks.length() {
    match self.editors.get(i) {
      Some(ed) => ed.dispose()
      None => ()
    }
  }
  self.editors.clear()
  match self.math_service {
    Some(svc) => svc.close()
    None => ()
  }
  self.math_service = None
}

///|
pub fn R4Worksheet::hit_block_at(
  self : R4Worksheet,
  x : Double,
  y : Double,
) -> (Int32, R4BlockKind, @c.Rect, @c.Rect)? {
  let toolbar_h = r4_worksheet_toolbar_height()
  if y < toolbar_h {
    return None
  }
  let cy = y - toolbar_h
  let mut i = self.last_first
  while i < self.last_last {
    let key = (i + 1).to_int64()
    match self.view.row_rect(key) {
      Some(r) =>
        if cy >= r.y && cy <= r.y + r.h {
          let bx = 12.0
          let by = r.y + toolbar_h + 4.0
          let bw = (self.width - 24.0).max(40.0)
          let bh = (r.h - 8.0).max(10.0)
          if x >= bx && x <= bx + bw {
            return Some((i, self.blocks[i], { x: bx, y: by, w: bw, h: bh }, r))
          }
        }
      None => ()
    }
    i = i + 1
  }
  None
}

///|
fn R4Worksheet::set_slider_from_x(self : R4Worksheet, x : Double) -> Unit {
  let sl = r4_slider_rect()
  let v = ((x - sl.x - 2.0) / (sl.w - 8.0)).max(0.0).min(1.0)
  let old_zoom = self.zoom_level
  self.toolbar_slider = v
  let target = 0.5 + v * 2.0
  if old_zoom > 0.0 && target > 0.0 {
    let factor = target / old_zoom
    match self.zoom_chart(factor) {
      Ok(_) => ()
      Err(_) => ()
    }
  }
  self.dirty = true
}

///|
pub fn R4Worksheet::pointer_down(
  self : R4Worksheet,
  x : Double,
  y : Double,
  now_us : Int64,
) -> Unit {
  ignore(self.layout_pass())
  self.panning_chart = false
  self.slider_dragging = false
  if r4_rect_contains(r4_theme_button_rect(), x, y) {
    self.toggle_theme()
    return
  }
  if r4_rect_contains(r4_checkbox_rect(), x, y) {
    self.toolbar_checked = !self.toolbar_checked
    self.content_updates = self.content_updates + 1
    self.dirty = true
    return
  }
  if r4_rect_contains(r4_slider_rect(), x, y) {
    self.slider_dragging = true
    self.set_slider_from_x(x)
    return
  }
  if r4_rect_contains(r4_open_button_rect(), x, y) {
    self.requested_open = true
    self.dirty = true
    return
  }
  if r4_rect_contains(r4_save_button_rect(), x, y) {
    self.requested_save = true
    self.dirty = true
    return
  }
  match self.hit_block_at(x, y) {
    Some((idx, EditorBlock, inner, _)) => {
      self.focus_editor(idx)
      match self.editors.get(idx) {
        Some(ed) => {
          ed.pointer_down(x - (inner.x + 10.0), y - (inner.y + 6.0))
          self.editors.set(idx, ed)
        }
        None => ()
      }
      let _ = now_us
      self.content_updates = self.content_updates + 1
      self.dirty = true
    }
    Some((_idx, ChartBlock, _inner, _)) => {
      self.panning_chart = true
      self.pan_last_x = x
      self.pan_last_y = y
    }
    _ => ()
  }
}

///|
pub fn R4Worksheet::pointer_move(
  self : R4Worksheet,
  x : Double,
  y : Double,
) -> Unit {
  if self.slider_dragging {
    self.set_slider_from_x(x)
    return
  }
  if self.panning_chart {
    let dx = x - self.pan_last_x
    let dy = y - self.pan_last_y
    self.pan_last_x = x
    self.pan_last_y = y
    match self.pan_chart(dx, dy) {
      Ok(_) => ()
      Err(_) => ()
    }
    return
  }
  if self.focused_editor is Some(idx) {
    match self.hit_block_at(x, y) {
      Some((hit_idx, EditorBlock, inner, _)) if hit_idx == idx =>
        match self.editors.get(idx) {
          Some(ed) => {
            ed.pointer_move(x - (inner.x + 10.0), y - (inner.y + 6.0))
            self.editors.set(idx, ed)
            self.dirty = true
          }
          None => ()
        }
      _ => ()
    }
  }
}

///|
pub fn R4Worksheet::pointer_up(
  self : R4Worksheet,
  x : Double,
  y : Double,
) -> Unit {
  self.slider_dragging = false
  self.panning_chart = false
  if self.focused_editor is Some(idx) {
    match self.hit_block_at(x, y) {
      Some((hit_idx, EditorBlock, inner, _)) if hit_idx == idx =>
        match self.editors.get(idx) {
          Some(ed) => {
            ed.pointer_up(x - (inner.x + 10.0), y - (inner.y + 6.0))
            self.editors.set(idx, ed)
          }
          None => ()
        }
      _ => ()
    }
  }
  self.dirty = true
}

///|
pub fn R4Worksheet::pointer_cancelled(self : R4Worksheet) -> Unit {
  self.slider_dragging = false
  self.panning_chart = false
  if self.focused_editor is Some(idx) {
    match self.editors.get(idx) {
      Some(ed) => {
        ed.cancel_pointer_drag()
        self.editors.set(idx, ed)
      }
      None => ()
    }
  }
}

///|
/// Wheel routing: plain wheel always scrolls the worksheet page. Ctrl+wheel
/// over a chart block is consumed by that chart for zoom; Ctrl+wheel elsewhere
/// still scrolls the page.
pub fn R4Worksheet::wheel_at(
  self : R4Worksheet,
  delta_notches : Double,
  x : Double,
  y : Double,
  ctrl : Bool,
  now_us : Int64,
) -> Result[Double, String] {
  if ctrl {
    ignore(self.layout_pass())
    match self.hit_block_at(x, y) {
      Some((_idx, ChartBlock, inner, _)) => {
        let lx = x - (inner.x + 8.0)
        let ly = y - (inner.y + 8.0)
        let factor = (1.0 + delta_notches * 0.1).max(0.5)
        match self.chart.zoom_at(lx, ly, factor) {
          Err(e) => return Err(e)
          Ok(_) => {
            self.zoom_level = self.zoom_level * factor
            self.content_updates = self.content_updates + 1
            self.last_wheel_target = "chart"
            self.dirty = true
            return Ok(0.0)
          }
        }
      }
      _ => ()
    }
  }
  self.last_wheel_target = "page"
  self.wheel(delta_notches, now_us)
}

///|
pub fn R4Worksheet::focused_candidate_dip(self : R4Worksheet) -> @c.Rect? {
  match self.focused_editor {
    None => None
    Some(idx) =>
      match self.editors.get(idx) {
        None => None
        Some(ed) => {
          let key = (idx + 1).to_int64()
          match self.view.row_rect(key) {
            None => None
            Some(r) => {
              let bx = 12.0
              let by = r.y + r4_worksheet_toolbar_height() + 4.0
              let cur = ed.cursor_rect()
              Some({
                x: bx + 10.0 + cur.x,
                y: by + 6.0 + cur.y + cur.h,
                w: 2.0,
                h: cur.h.max(12.0),
              })
            }
          }
        }
      }
  }
}

///|
pub fn R4Worksheet::apply_ime_event(
  self : R4Worksheet,
  ev : @ime.ImeWindowEvent,
  now_us : Int64,
) -> Unit {
  let idx = match self.focused_editor {
    Some(i) => i
    None => return
  }
  match self.editors.get(idx) {
    None => ()
    Some(ed) => {
      let mut changed = false
      match ev.kind {
        @ime.ImeWindowEventKind::Start
        | @ime.ImeWindowEventKind::Update => {
          let phase = if ev.kind is @ime.ImeWindowEventKind::Start {
            @c.ImePhase::Start
          } else {
            @c.ImePhase::Update
          }
          let ie : @c.ImeEvent = {
            phase,
            text: ev.text,
            cursor_utf16: ev.cursor_utf16,
            anchor_utf16: ev.cursor_utf16,
            candidate: ev.candidate,
          }
          ignore(ed.ime_event(ie))
          changed = true
        }
        @ime.ImeWindowEventKind::Commit => match ev.outcome.action {
          @ime.ImeAction::Commit(t) => {
            ignore(ed.ime_event(@c.ImeEvent::simple(@c.ImePhase::Commit, t)))
            changed = true
          }
          _ => ()
        }
        @ime.ImeWindowEventKind::Cancel => {
          ignore(ed.ime_event(@c.ImeEvent::simple(@c.ImePhase::Cancel, "")))
          changed = true
        }
        @ime.ImeWindowEventKind::Char => match ev.outcome.action {
          @ime.ImeAction::Commit(t) => {
            let out = ed.text_input(t, now_us)
            changed = out.changed
          }
          _ => ()
        }
        @ime.ImeWindowEventKind::Key => if !ev.outcome.consumed {
          let out = ed.key_with_mods(ev.code, false, false, false, now_us)
          changed = out.changed
        }
        @ime.ImeWindowEventKind::Focus => ed.focus(true)
        @ime.ImeWindowEventKind::Blur => ed.focus(false)
        _ => ()
      }
      self.editors.set(idx, ed)
      if changed {
        self.content_updates = self.content_updates + 1
        self.mark_document_dirty(idx)
        self.dirty = true
      }
    }
  }
}

///|
fn R4Worksheet::mark_document_dirty(self : R4Worksheet, idx : Int32) -> Unit {
  self.doc_version_counter = self.doc_version_counter + 1L
  self.doc_versions.set(idx, self.doc_version_counter)
  self.doc_dirty.set(idx, true)
}

///|
/// Selects the document target for Open/HDROP before any dialog runs:
/// focused editor, then last active editor, then a visible editor, then the
/// first editor. Creates the editor session only when needed.
fn R4Worksheet::prepare_open_target(self : R4Worksheet) -> Result[Int32, String] {
  let candidate = match self.focused_editor {
    Some(i) => Some(i)
    None => self.active_editor
  }
  match candidate {
    Some(i) =>
      if i >= 0 && i < self.blocks.length() && self.blocks[i] is EditorBlock {
        match self.ensure_editor(i) {
          Ok(_) => return Ok(i)
          Err(e) => return Err(e)
        }
      }
    None => ()
  }
  let mut i = self.last_first.max(0)
  while i < self.last_last && i < self.blocks.length() {
    if self.blocks[i] is EditorBlock {
      match self.ensure_editor(i) {
        Ok(_) => return Ok(i)
        Err(e) => return Err(e)
      }
    }
    i = i + 1
  }
  let indices = self.editor_indices()
  if indices.length() == 0 {
    return Err("no editor block")
  }
  let idx = indices[0]
  match self.ensure_editor(idx) {
    Ok(_) => Ok(idx)
    Err(e) => Err(e)
  }
}

///|
pub fn R4Worksheet::editor_document_dirty(
  self : R4Worksheet,
  idx : Int32,
) -> Bool {
  match self.doc_dirty.get(idx) {
    Some(v) => v
    None => false
  }
}

///|
pub fn R4Worksheet::editor_document_path(
  self : R4Worksheet,
  idx : Int32,
) -> String {
  match self.doc_paths.get(idx) {
    Some(p) => p
    None => ""
  }
}

///|
pub fn R4Worksheet::reveal_block(self : R4Worksheet, idx : Int32) -> Unit {
  if idx < 0 || idx >= self.heights.length() {
    return
  }
  let mut top = 0.0
  for i in 0..<idx {
    top = top + self.heights[i]
  }
  let bottom = top + self.heights[idx]
  let offset = self.view.scroll_offset()
  let view_h = self.height
  if top < offset || bottom > offset + view_h {
    let target = (top - 8.0).max(0.0)
    ignore(self.jump_to_offset(target))
  }
}

///|
/// Applies a validated file to a specific editor block, reveals it, restores
/// editing focus, and resets the document dirty/version/path metadata.
pub fn R4Worksheet::apply_open_document(
  self : R4Worksheet,
  idx : Int32,
  file : R4DocumentFile,
  path : String,
) -> Result[Unit, String] {
  if idx < 0 || idx >= self.blocks.length() || !(self.blocks[idx] is EditorBlock) {
    return Err("open target is not an editor block")
  }
  match self.set_editor_text_for_block(idx, file.text) {
    Err(e) => Err(e)
    Ok(_) => {
      self.active_editor = Some(idx)
      self.focus_editor(idx)
      self.doc_paths.set(idx, path)
      self.doc_dirty.set(idx, false)
      self.doc_bom.set(idx, file.has_bom)
      self.doc_crlf.set(idx, file.crlf)
      self.doc_version_counter = self.doc_version_counter + 1L
      self.doc_versions.set(idx, self.doc_version_counter)
      self.reveal_block(idx)
      self.last_status = "opened: " + path
      self.dirty = true
      Ok(())
    }
  }
}

///|
/// Explicit document snapshot: None when no active/focused editor exists (a
/// legitimate empty document is Some("")). Never substitutes "" for missing.
pub fn R4Worksheet::document_snapshot(
  self : R4Worksheet,
) -> Result[(Int32, String), String] {
  let idx = match self.focused_editor {
    Some(i) => Some(i)
    None => self.active_editor
  }
  match idx {
    None => Err("no active document")
    Some(i) =>
      if i < 0 || i >= self.blocks.length() || !(self.blocks[i] is EditorBlock) {
        Err("no active document")
      } else {
        match self.editors.get(i) {
          None => Err("active editor session unavailable")
          Some(ed) => Ok((i, ed.text()))
        }
      }
  }
}

///|
pub fn R4Worksheet::mark_document_saved(
  self : R4Worksheet,
  idx : Int32,
  path : String,
) -> Unit {
  self.doc_paths.set(idx, path)
  self.doc_dirty.set(idx, false)
  self.doc_version_counter = self.doc_version_counter + 1L
  self.doc_versions.set(idx, self.doc_version_counter)
  self.dirty = true
}

///|
fn R4Worksheet::document_encoding(self : R4Worksheet, idx : Int32) -> (Bool, Bool) {
  let bom = match self.doc_bom.get(idx) {
    Some(v) => v
    None => false
  }
  let crlf = match self.doc_crlf.get(idx) {
    Some(v) => v
    None => false
  }
  (bom, crlf)
}

///|
pub fn R4Worksheet::active_editor_id(self : R4Worksheet) -> Int32? {
  match self.focused_editor {
    Some(i) => Some(i)
    None => self.active_editor
  }
}

///|
pub fn R4Worksheet::active_document_path(self : R4Worksheet) -> String {
  match self.active_editor_id() {
    Some(i) => self.editor_document_path(i)
    None => ""
  }
}

///|
pub fn R4Worksheet::active_document_dirty(self : R4Worksheet) -> Bool {
  match self.active_editor_id() {
    Some(i) => self.editor_document_dirty(i)
    None => false
  }
}

///|
pub fn R4Worksheet::active_document_version(self : R4Worksheet) -> Int64 {
  match self.active_editor_id() {
    Some(i) =>
      match self.doc_versions.get(i) {
        Some(v) => v
        None => 0L
      }
    None => 0L
  }
}

///|
pub fn R4Worksheet::clipboard_is_native(self : R4Worksheet) -> Bool {
  self.clipboard_is_native
}

///|
pub fn R4Worksheet::open_document(self : R4Worksheet, text : String) -> Result[Unit, String] {
  let idx = match self.prepare_open_target() {
    Err(e) => return Err(e)
    Ok(i) => i
  }
  match self.set_editor_text_for_block(idx, text) {
    Err(e) => Err(e)
    Ok(_) => {
      self.active_editor = Some(idx)
      self.focus_editor(idx)
      self.doc_dirty.set(idx, true)
      self.last_status = "opened \{text.length()} chars"
      self.dirty = true
      Ok(())
    }
  }
}

///|
pub struct R4WorksheetRuntime {
  priv win : @win32_window.Win32Window
  priv graphics : GraphicsStack
  priv ws : R4Worksheet
  priv tracer : R4FrameTracer
  priv mut seq : Int64
  priv mut closed : Bool
  priv mut input_seq : Int64
  priv mut last_input_us : Int64
  priv mut last_dpi : Int32
  priv mut ime_host : @ime.ImeWindowHost?
  priv system_bridge : R4SystemBridge?
  priv mut last_wheel_target : String
  priv mut last_input_kind : String
  priv mut last_input_route : String
  priv mut last_candidate : @c.Rect?
  priv mut last_candidate_dpi : Int32
  priv mut pending_high_surrogate : Int32
  priv mut ime_error : String
  priv mut last_focused_editor : Int32?
  priv mut last_frame_us : Int64
  priv mut diagnostics_enabled : Bool
  priv mut suppress_dialogs : Bool
  priv mut uia_bridge : R4UiaBridge?
  priv mut uia_action_count : Int32
  priv mut state_version : Int64
  priv mut frame_input_received_us : Int64
  priv mut frame_input_applied_us : Int64
  priv mut frame_input_source : String
  priv mut pending_input_us : Int64
  priv mut pending_state_us : Int64
  priv mut gpu_canvas : R4GpuCanvasWiring?
  priv mut gpu_comp : R4GpuCompositionWiring?
  priv mut gpu_device_ptr : UInt64
  priv mut gpu_wiring_error : String
  priv mut canvas_rebuilds : Int32
  priv mut test_open_path : String?
  priv mut test_save_path : String?
  priv mut test_confirm_discard : Bool
}

///|
/// Production runtime: uses the real native Windows clipboard/system
/// provider from `R4SystemBridge`; there is no silent mock fallback.
pub fn R4WorksheetRuntime::create(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  block_count : Int32,
  chart_points : Int32,
) -> Result[R4WorksheetRuntime, String] {
  R4WorksheetRuntime::create_core(
    visible, title, width_dip, height_dip, force_warp, block_count, chart_points,
    None,
  )
}

///|
/// Isolated test constructor: same real window/render/input/IME/services
/// wiring, but editors use an in-memory clipboard provider so automated tests
/// never read or overwrite the user's OS clipboard.
pub fn R4WorksheetRuntime::create_isolated(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  block_count : Int32,
  chart_points : Int32,
) -> Result[R4WorksheetRuntime, String] {
  let mock = @system_services.MockSystemProvider::new()
  R4WorksheetRuntime::create_core(
    visible, title, width_dip, height_dip, force_warp, block_count, chart_points,
    Some(mock),
  )
}

///|
fn R4WorksheetRuntime::create_core(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  block_count : Int32,
  chart_points : Int32,
  test_mock : @system_services.MockSystemProvider?,
) -> Result[R4WorksheetRuntime, String] {
  ignore(@win32_window.init_dpi_awareness())
  let win = if visible {
    match @win32_window.create_visible_window(title, width_dip, height_dip) {
      Err(e) => return Err("create_visible_window failed: " + e.message())
      Ok(w) => w
    }
  } else {
    match @win32_window.create_hidden_window(title, width_dip, height_dip) {
      Err(e) => return Err("create_hidden_window failed: " + e.message())
      Ok(w) => w
    }
  }
  let w_px = win.width_px()
  let h_px = win.height_px()
  if w_px <= 0 || h_px <= 0 {
    win.close()
    return Err("worksheet window has non-positive client size")
  }
  let graphics = match GraphicsStack::create(win.hwnd(), w_px, h_px, force_warp) {
    Err(e) => {
      win.close()
      return Err(e)
    }
    Ok(g) => g
  }
  let engine = graphics.r4_text_engine()
  let system_bridge = match R4SystemBridge::new(win.hwnd()) {
    Err(e) => {
      graphics.close()
      win.close()
      return Err("worksheet system services: " + e)
    }
    Ok(b) => b
  }
  let ws = match test_mock {
    Some(mock) =>
      R4Worksheet::new_with_mock(
        engine, win.width_dip(), win.height_dip(), block_count, chart_points, mock,
      )
    None =>
      R4Worksheet::new_with_provider(
        engine,
        win.width_dip(),
        win.height_dip(),
        block_count,
        chart_points,
        system_bridge.as_provider(),
      )
  }
  let ws = match ws {
    Err(e) => {
      system_bridge.release()
      graphics.close()
      win.close()
      return Err(e)
    }
    Ok(w) => w
  }
  if ws.set_viewport(win.width_dip(), win.height_dip(), win.dpi()) is Err(e) {
    system_bridge.release()
    graphics.close()
    win.close()
    return Err(e)
  }
  let tracer = R4FrameTracer::new(true)
  // GPU timing must be on the real render device, never a separate device.
  ignore(tracer.enable_gpu_ring_attached(graphics.borrowed_id3d11_device_ptr()))
  let mut ime_error = ""
  let ime_host = match @ime.ImeWindowHost::open_attached(win.hwnd(), true, None) {
    Ok(h) => Some(h)
    Err(e) => match
      @ime.ImeWindowHost::open_attached(win.hwnd(), false, Some(@ime.ImeBackend::Imm32)) {
      Ok(h) => Some(h)
      Err(e2) => {
        ime_error = e.message() + "; fallback: " + e2.message()
        ws.set_ime_backend("unavailable: " + ime_error)
        None
      }
    }
  }
  match ime_host {
    Some(h) =>
      match h.actual_path() {
        @ime.ImeBackend::Tsf => ws.set_ime_backend("tsf")
        @ime.ImeBackend::Imm32 => ws.set_ime_backend("imm32")
        @ime.ImeBackend::None => ws.set_ime_backend("none")
      }
    None => ()
  }
  let uia_bridge = match R4UiaBridge::new(w_px, h_px, "Cairn R4 Mixed Worksheet") {
    Err(_) => None
    Ok(bridge) => {
      let scale = win.scale()
      let tb = r4_theme_button_rect()
      let cb = r4_checkbox_rect()
      let sl = r4_slider_rect()
      let ob = r4_open_button_rect()
      let sb = r4_save_button_rect()
      ignore(
        bridge.add_action_node(
          "Theme",
          @accessibility.AriaRole::Button,
          { x: tb.x * scale, y: tb.y * scale, w: tb.w * scale, h: tb.h * scale },
          ["Invoke"],
          1,
        ),
      )
      ignore(
        bridge.add_action_node(
          "Grid",
          @accessibility.AriaRole::CheckBox,
          { x: cb.x * scale, y: cb.y * scale, w: cb.w * scale, h: cb.h * scale },
          ["Toggle"],
          2,
        ),
      )
      ignore(
        bridge.add_action_node(
          "Zoom",
          @accessibility.AriaRole::Slider,
          { x: sl.x * scale, y: sl.y * scale, w: sl.w * scale, h: sl.h * scale },
          ["RangeValue"],
          3,
        ),
      )
      ignore(
        bridge.add_action_node(
          "Open",
          @accessibility.AriaRole::Button,
          { x: ob.x * scale, y: ob.y * scale, w: ob.w * scale, h: ob.h * scale },
          ["Invoke"],
          4,
        ),
      )
      ignore(
        bridge.add_action_node(
          "Save",
          @accessibility.AriaRole::Button,
          { x: sb.x * scale, y: sb.y * scale, w: sb.w * scale, h: sb.h * scale },
          ["Invoke"],
          5,
        ),
      )
      ignore(
        bridge.add_action_node(
          "Worksheet Editor",
          @accessibility.AriaRole::Text,
          { x: 12.0 * scale, y: 40.0 * scale, w: (win.width_dip() - 24.0).max(40.0) * scale, h: (win.height_dip() - 60.0).max(40.0) * scale },
          [],
          6,
        ),
      )
      ignore(bridge.publish())
      Some(bridge)
    }
  }
  let rt : R4WorksheetRuntime = {
    win,
    graphics,
    ws,
    tracer,
    seq: 0L,
    closed: false,
    input_seq: 0L,
    last_input_us: 0L,
    last_dpi: win.dpi(),
    ime_host,
    system_bridge: Some(system_bridge),
    last_wheel_target: "page",
    last_input_kind: "",
    last_input_route: "",
    last_candidate: None,
    last_candidate_dpi: 0,
    pending_high_surrogate: 0,
    ime_error,
    last_focused_editor: None,
    last_frame_us: 0L,
    diagnostics_enabled: false,
    suppress_dialogs: false,
    uia_bridge,
    uia_action_count: 0,
    state_version: 0L,
    frame_input_received_us: 0L,
    frame_input_applied_us: 0L,
    frame_input_source: "none",
    pending_input_us: 0L,
    pending_state_us: 0L,
    gpu_canvas: None,
    gpu_comp: None,
    gpu_device_ptr: 0UL,
    gpu_wiring_error: "",
    canvas_rebuilds: 0,
    test_open_path: None,
    test_save_path: None,
    test_confirm_discard: true,
  }
  rt.attach_gpu_wiring(graphics.borrowed_id3d11_device_ptr())
  Ok(rt)
}

///|
pub fn R4WorksheetRuntime::window_width_px(self : R4WorksheetRuntime) -> Int32 {
  self.win.width_px()
}

///|
pub fn R4WorksheetRuntime::window_height_px(self : R4WorksheetRuntime) -> Int32 {
  self.win.height_px()
}

///|
pub fn R4WorksheetRuntime::is_warp(self : R4WorksheetRuntime) -> Bool {
  self.graphics.is_warp()
}

///|
pub fn R4WorksheetRuntime::device_info(self : R4WorksheetRuntime) -> @dxgi_device.DeviceInfo {
  self.graphics.device_info()
}

///|
pub fn R4WorksheetRuntime::frames_rendered(self : R4WorksheetRuntime) -> Int64 {
  self.graphics.frames_rendered()
}

///|
fn R4WorksheetRuntime::sync_window(self : R4WorksheetRuntime) -> Result[Unit, String] {
  let w_px = self.win.width_px()
  let h_px = self.win.height_px()
  if w_px <= 0 || h_px <= 0 || self.win.is_minimized() {
    return Err("worksheet window minimized/zero size")
  }
  if w_px != self.graphics.width_px() || h_px != self.graphics.height_px() {
    match self.graphics.resize(w_px, h_px) {
      Err(e) => return Err("worksheet resize: " + e)
      Ok(_) => ()
    }
    match self.ws.set_viewport(self.win.width_dip(), self.win.height_dip(), self.win.dpi()) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    self.last_dpi = self.win.dpi()
    self.ws.invalidate_chart_gpu()
  } else if self.win.dpi() != self.last_dpi {
    self.last_dpi = self.win.dpi()
    match self.ws.set_viewport(self.win.width_dip(), self.win.height_dip(), self.last_dpi) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    self.ws.invalidate_chart_gpu()
    // DPI change invalidates GPU canvas resources (generation bump + cache).
    match self.gpu_canvas {
      Some(c) => ignore(c.rebuild())
      None => ()
    }
  }
  Ok(())
}

///|
fn r4_rect_changed(a : @c.Rect?, b : @c.Rect) -> Bool {
  match a {
    None => true
    Some(r) =>
      (r.x - b.x).abs() > 0.01 ||
      (r.y - b.y).abs() > 0.01 ||
      (r.w - b.w).abs() > 0.01 ||
      (r.h - b.h).abs() > 0.01
  }
}

///|
fn R4WorksheetRuntime::note_state_change(
  self : R4WorksheetRuntime,
  received_us : Int64,
  applied_us : Int64,
  source : String,
) -> Unit {
  self.state_version = self.state_version + 1L
  self.frame_input_applied_us = if self.frame_input_applied_us == 0L {
    applied_us
  } else {
    self.frame_input_applied_us.max(applied_us)
  }
  if self.frame_input_received_us == 0L {
    self.frame_input_received_us = received_us
    self.frame_input_source = source
  }
}

///|
fn R4WorksheetRuntime::feed_utf16_code(
  self : R4WorksheetRuntime,
  code : Int32,
  now_us : Int64,
) -> Unit {
  let mut full_code = code
  if code >= 0xD800 && code <= 0xDBFF {
    self.pending_high_surrogate = code
    return
  }
  if code >= 0xDC00 && code <= 0xDFFF {
    if self.pending_high_surrogate == 0 {
      return
    }
    let hi = self.pending_high_surrogate
    self.pending_high_surrogate = 0
    full_code = 0x10000 + ((hi - 0xD800) << 10) + (code - 0xDC00)
  } else {
    self.pending_high_surrogate = 0
    if code < 0x20 || code == 0x7F {
      return
    }
  }
  let text = match full_code.to_char() {
    Some(c) => c.to_string()
    None => return
  }
  match self.ime_host {
    Some(host) => {
      let outcome = host.handle_external_char(text)
      match outcome.action {
        @ime.ImeAction::Commit(t) => self.ws.text_input(t, now_us)
        _ => ()
      }
    }
    None => self.ws.text_input(text, now_us)
  }
}

///|
fn R4WorksheetRuntime::dispatch_input_message(
  self : R4WorksheetRuntime,
  msg : @win32_window.Win32InputMessage,
  now_us : Int64,
) -> Result[Bool, String] {
  let route_to_editor = self.ws.focused_editor_index() is Some(_)
  let mut state_changed = false
  match msg.kind {
    0 => {
      let ts = @tracing.qpc_now_us()
      self.ws.pointer_move(msg.x_dip(), msg.y_dip())
      self.pending_state_us = self.pending_state_us +
        (@tracing.qpc_now_us() - ts).max(0L)
      self.last_input_kind = "move"
      self.last_input_route = "worksheet"
      state_changed = true
    }
    1 => {
      if msg.code == 1 {
        let ts = @tracing.qpc_now_us()
        self.ws.pointer_down(msg.x_dip(), msg.y_dip(), now_us)
        self.pending_state_us = self.pending_state_us +
          (@tracing.qpc_now_us() - ts).max(0L)
        self.last_input_kind = "down"
        self.last_input_route = "worksheet"
        state_changed = true
      }
    }
    2 => {
      if msg.code == 1 {
        let ts = @tracing.qpc_now_us()
        self.ws.pointer_up(msg.x_dip(), msg.y_dip())
        self.pending_state_us = self.pending_state_us +
          (@tracing.qpc_now_us() - ts).max(0L)
        self.last_input_kind = "up"
        self.last_input_route = "worksheet"
        state_changed = true
      }
    }
    3 => {
      let delta = @win32_window.wheel_delta_notches(msg.delta_raw)
      let ts = @tracing.qpc_now_us()
      let residual = match
        self.ws.wheel_at(
          delta,
          msg.x_dip(),
          msg.y_dip(),
          msg.ctrl(),
          now_us,
        ) {
        Err(e) => return Err(e)
        Ok(r) => r
      }
      self.pending_state_us = self.pending_state_us +
        (@tracing.qpc_now_us() - ts).max(0L)
      let _ = residual
      self.last_wheel_target = self.ws.last_wheel_target()
      self.last_input_kind = "wheel"
      self.last_input_route = self.last_wheel_target
      state_changed = true
    }
    4 => {
      let ts = @tracing.qpc_now_us()
      self.ws.key_event_mods(
        msg.code,
        msg.ctrl(),
        msg.shift(),
        msg.alt(),
        now_us,
      )
      self.pending_state_us = self.pending_state_us +
        (@tracing.qpc_now_us() - ts).max(0L)
      self.last_input_kind = "keydown"
      self.last_input_route = if route_to_editor {
        "editor"
      } else {
        "worksheet"
      }
      state_changed = true
    }
    5 => {
      self.last_input_kind = "keyup"
      self.last_input_route = "ignore"
    }
    6 => {
      self.last_input_kind = "focus"
      self.last_input_route = "window"
    }
    7 => {
      self.last_input_kind = "blur"
      self.last_input_route = "window"
    }
    8 => {
      let ts = @tracing.qpc_now_us()
      self.feed_utf16_code(msg.utf16, now_us)
      self.pending_state_us = self.pending_state_us +
        (@tracing.qpc_now_us() - ts).max(0L)
      self.last_input_kind = "char"
      self.last_input_route = if route_to_editor {
        "editor"
      } else {
        "ignore"
      }
      state_changed = true
    }
    9 => {
      let ts = @tracing.qpc_now_us()
      self.ws.pointer_cancelled()
      self.pending_state_us = self.pending_state_us +
        (@tracing.qpc_now_us() - ts).max(0L)
      self.pending_high_surrogate = 0
      self.last_input_kind = "capture_lost"
      self.last_input_route = "worksheet"
      state_changed = true
    }
    _ => ()
  }
  Ok(state_changed)
}

///|
fn R4WorksheetRuntime::sync_ime_focus(self : R4WorksheetRuntime) -> Unit {
  let cur = self.ws.focused_editor_index()
  if cur == self.last_focused_editor {
    return
  }
  self.last_focused_editor = cur
  match self.ime_host {
    Some(host) =>
      match cur {
        Some(_) => {
          // Make sure the OS focus is really on our window, then notify the
          // host's bridge (still needed for hidden/test windows where the
          // native SetFocus cannot take effect).
          ignore(self.win.focus())
          host.notify_focus()
        }
        None => host.notify_blur()
      }
    None => ()
  }
}

///|
fn R4WorksheetRuntime::pump_ime(self : R4WorksheetRuntime, now_us : Int64) -> Int64 {
  match self.ime_host {
    None => 0L
    Some(host) => {
      let events = host.poll_events()
      let n = events.length().to_int64()
      for ev in events {
        self.ws.apply_ime_event(ev, now_us)
      }
      n
    }
  }
}

///|
fn R4WorksheetRuntime::refresh_ime_candidate(self : R4WorksheetRuntime) -> Unit {
  match (self.ime_host, self.ws.focused_candidate_dip()) {
    (Some(host), Some(rect)) => {
      // Position the composition/candidate windows only while an IME
      // composition is active. Calling ImmSetCompositionWindow /
      // ImmSetCandidateWindow while idle is unnecessary and some IMEs reject
      // it, which previously surfaced as a misleading ime_error=present on
      // every editor click while no composition existed.
      if !self.ws.focused_editor_composing() && !host.is_composing() {
        return
      }
      // Re-apply every refresh: the host converts the client point with the
      // current window origin and DPI, so window moves and DPI changes update
      // the candidate even when the local rectangle is unchanged.
      let dpi = self.win.dpi()
      let _ = r4_rect_changed(self.last_candidate, rect)
      match host.set_candidate(rect, @ime.ImeCoordSpace::Client, dpi) {
        Ok(_) => {
          self.last_candidate = Some(rect)
          self.last_candidate_dpi = dpi
          self.ime_error = ""
        }
        Err(e) => self.ime_error = e.message()
      }
    }
    _ => ()
  }
}

///|
fn R4WorksheetRuntime::confirm_discard(self : R4WorksheetRuntime) -> Bool {
  if self.suppress_dialogs {
    return self.test_confirm_discard
  }
  let title = @utf8.encode("Cairn UI")
  let text = @utf8.encode(
    "The active document has unsaved changes. Discard them and open another file?",
  )
  r4_confirm_discard_ffi(
    self.win.hwnd(), title, title.length(), text, text.length(),
  ) == 1
}

///|
/// Shared reliable open path for Open dialog and Explorer HDROP: strict read
/// with encoding validation, unsaved-change protection, apply to the captured
/// target editor, reveal block and restore focus. Errors never overwrite the
/// existing document.
fn R4WorksheetRuntime::open_path_into(
  self : R4WorksheetRuntime,
  target : Int32,
  path : String,
) -> Result[Unit, String] {
  let file = match r4_read_document_file(path) {
    Err(e) => return Err("open failed: " + e)
    Ok(f) => f
  }
  if self.ws.editor_document_dirty(target) && !self.confirm_discard() {
    return Err("open cancelled: unsaved changes kept")
  }
  match self.ws.apply_open_document(target, file, path) {
    Err(e) => Err("open failed: " + e)
    Ok(_) => {
      self.ws.set_status("opened: " + path)
      self.last_focused_editor = None
      Ok(())
    }
  }
}

///|
fn R4WorksheetRuntime::handle_file_requests(
  self : R4WorksheetRuntime,
) -> Result[Unit, String] {
  if self.ws.take_requested_open() {
    let target = match self.ws.prepare_open_target() {
      Err(e) => {
        self.ws.set_status("open failed: " + e)
        return Ok(())
      }
      Ok(i) => i
    }
    if self.suppress_dialogs {
      match self.test_open_path {
        Some(path) =>
          match self.open_path_into(target, path) {
            Err(e) => self.ws.set_status(e)
            Ok(_) => ()
          }
        None => self.ws.set_status("open dialog requested")
      }
    } else {
      match self.system_bridge {
        None => self.ws.set_status("open failed: system services unavailable")
        Some(bridge) => {
          let req : @system_services.FileDialogRequest = {
            title: "Open file",
            filters: ["*.txt", "*.md", "*.mbt", "*.*"],
            multiple: false,
          }
          match bridge.open_files(req) {
            Ok(res) =>
              if res.cancelled || res.paths.length() == 0 {
                self.ws.set_status("open cancelled")
              } else {
                match self.open_path_into(target, res.paths[0]) {
                  Err(e) => self.ws.set_status(e)
                  Ok(_) => ()
                }
              }
            Err(e) => self.ws.set_status("open failed: " + e)
          }
        }
      }
    }
  }
  if self.ws.take_requested_save() {
    let (target, text) = match self.ws.document_snapshot() {
      Err(e) => {
        self.ws.set_status("save failed: " + e)
        return Ok(())
      }
      Ok(v) => v
    }
    if self.suppress_dialogs {
      match self.test_save_path {
        Some(path) => {
          let (bom, crlf) = self.ws.document_encoding(target)
          match r4_write_document_file(path, text, bom, crlf) {
            Err(e) => self.ws.set_status("save failed: " + e)
            Ok(_) => {
              self.ws.mark_document_saved(target, path)
              self.ws.focus_editor(target)
              self.ws.set_status("saved: " + path)
            }
          }
        }
        None => self.ws.set_status("save dialog requested")
      }
    } else {
      match self.system_bridge {
        None => self.ws.set_status("save failed: system services unavailable")
        Some(bridge) => {
          match bridge.save_file("Save file") {
            Ok(res) =>
              if res.cancelled || res.paths.length() == 0 {
                self.ws.set_status("save cancelled")
              } else {
                let path = res.paths[0]
                let (bom, crlf) = self.ws.document_encoding(target)
                match r4_write_document_file(path, text, bom, crlf) {
                  Err(e) => self.ws.set_status("save failed: " + e)
                  Ok(_) => {
                    self.ws.mark_document_saved(target, path)
                    self.ws.focus_editor(target)
                    self.ws.set_status("saved: " + path)
                  }
                }
              }
            Err(e) => self.ws.set_status("save failed: " + e)
          }
        }
      }
    }
  }
  let mut hdrop = self.win.take_drop_hdrop()
  while hdrop != 0UL {
    let target = match self.ws.prepare_open_target() {
      Err(e) => {
        self.ws.set_status("drop failed: " + e)
        hdrop = self.win.take_drop_hdrop()
        continue
      }
      Ok(i) => i
    }
    match self.system_bridge {
      Some(bridge) =>
        match bridge.handle_drop(hdrop) {
          Ok(ev) =>
            if ev.paths.length() > 0 {
              match self.open_path_into(target, ev.paths[0]) {
                Err(e) => self.ws.set_status(e)
                Ok(_) => self.ws.set_status("dropped: " + ev.paths[0])
              }
            } else {
              self.ws.set_status("drop cancelled")
            }
          Err(e) => self.ws.set_status("drop failed: " + e)
        }
      None => ()
    }
    hdrop = self.win.take_drop_hdrop()
  }
  Ok(())
}

///|
pub fn R4WorksheetRuntime::pump_and_dispatch(
  self : R4WorksheetRuntime,
  now_us : Int64,
) -> Result[Int64, String] {
  if self.closed {
    return Ok(0L)
  }
  let mut count = 0L
  let mut done = false
  while !done {
    match self.win.poll_input_message() {
      None => done = true
      Some(msg) => {
        let t0 = @tracing.qpc_now_us()
        let state_before = self.pending_state_us
        let changed = match self.dispatch_input_message(msg, now_us) {
          Err(e) => return Err(e)
          Ok(v) => v
        }
        let t1 = @tracing.qpc_now_us()
        let state_delta = (self.pending_state_us - state_before).max(0L)
        self.pending_input_us = self.pending_input_us +
          ((t1 - t0) - state_delta).max(0L)
        self.last_input_us = (t1 - t0).max(0L)
        self.input_seq = self.input_seq + 1L
        if changed {
          let received = if msg.time_us > 0L {
            msg.time_us
          } else {
            now_us
          }
          self.note_state_change(received, t1, "os")
        }
        count = count + 1L
      }
    }
  }
  self.sync_ime_focus()
  let ime_events = self.pump_ime(now_us)
  self.refresh_ime_candidate()
  self.poll_uia_actions()
  match self.handle_file_requests() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let _ = ime_events
  Ok(count)
}

///|
pub fn R4WorksheetRuntime::inject_wheel(
  self : R4WorksheetRuntime,
  delta_notches : Double,
  now_us : Int64,
) -> Result[Double, String] {
  if self.closed {
    return Err("worksheet runtime closed")
  }
  let t0 = @tracing.qpc_now_us()
  self.pending_input_us = self.pending_input_us + (t0 - now_us).max(0L)
  let ts = @tracing.qpc_now_us()
  let residual = match self.ws.wheel(delta_notches, now_us) {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  let t1 = @tracing.qpc_now_us()
  self.pending_state_us = self.pending_state_us + (t1 - ts).max(0L)
  self.last_input_us = (t1 - t0).max(0L)
  self.input_seq = self.input_seq + 1L
  self.note_state_change(now_us, t1, "injected")
  self.last_input_kind = "injected_wheel"
  self.last_input_route = "page"
  Ok(residual)
}

///|
pub fn R4WorksheetRuntime::inject_key(
  self : R4WorksheetRuntime,
  code : Int32,
  now_us : Int64,
) -> Unit {
  let t0 = @tracing.qpc_now_us()
  self.pending_input_us = self.pending_input_us + (t0 - now_us).max(0L)
  let ts = @tracing.qpc_now_us()
  self.ws.key_event(code, false, false, now_us)
  let t1 = @tracing.qpc_now_us()
  self.pending_state_us = self.pending_state_us + (t1 - ts).max(0L)
  self.last_input_us = (t1 - t0).max(0L)
  self.input_seq = self.input_seq + 1L
  self.note_state_change(now_us, t1, "injected")
  self.last_input_kind = "injected_key"
  self.last_input_route = "worksheet"
}

///|
pub fn R4WorksheetRuntime::inject_text(
  self : R4WorksheetRuntime,
  text : String,
  now_us : Int64,
) -> Unit {
  let t0 = @tracing.qpc_now_us()
  self.pending_input_us = self.pending_input_us + (t0 - now_us).max(0L)
  self.ws.text_input(text, now_us)
  let t1 = @tracing.qpc_now_us()
  self.pending_state_us = self.pending_state_us + (t1 - t0).max(0L)
  self.input_seq = self.input_seq + 1L
  self.note_state_change(now_us, t1, "injected")
  self.last_input_kind = "injected_text"
  self.last_input_route = "editor"
}

///|
pub fn R4WorksheetRuntime::toggle_theme(self : R4WorksheetRuntime) -> Unit {
  self.ws.toggle_theme()
}

///|
pub fn R4WorksheetRuntime::zoom_chart(self : R4WorksheetRuntime, factor : Double) -> Result[Unit, String] {
  self.ws.zoom_chart(factor)
}

///|
pub fn R4WorksheetRuntime::render_frame(
  self : R4WorksheetRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[Bool, String] {
  if self.closed || !self.ws.is_dirty() {
    return Ok(false)
  }
  match self.sync_window() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let seq = self.seq + 1L
  let scale = self.win.scale()
  let frame_start_us = @tracing.qpc_now_us()
  let _ = now_us
  match
    self.tracer.begin_frame_ex(
      seq,
      self.input_seq,
      self.state_version,
      seq,
      frame_start_us,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.tracer.note_input_timing(
    self.frame_input_received_us,
    self.frame_input_applied_us,
    self.frame_input_source,
  )
  let t_layout0 = @tracing.qpc_now_us()
  match self.ws.layout_pass() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let t_layout1 = @tracing.qpc_now_us()
  let layout_us = (t_layout1 - t_layout0).max(0L)
  let t_draw0 = @tracing.qpc_now_us()
  let measure = self.graphics.as_measure()
  let frame = match self.ws.build_snapshot(seq, scale, measure, frame_start_us) {
    Err(e) => return Err(e)
    Ok(f) => f
  }
  let t_draw1 = @tracing.qpc_now_us()
  let draw_us = (t_draw1 - t_draw0).max(0L)
  self.tracer.note_snapshot_time(t_draw1)
  ignore(self.tracer.record_phase("input", 0L, self.pending_input_us))
  ignore(self.tracer.record_phase("state", 0L, self.pending_state_us))
  ignore(self.tracer.record_phase("layout", 0L, layout_us))
  ignore(self.tracer.record_phase("draw", 0L, draw_us))
  // GPU markers wrap the actual D2D render + blit commands on the shared
  // immediate context; no flush/synchronization is forced here.
  match self.tracer.begin_gpu_range(seq, "render_gpu_canvas_compose_d2d_blit") {
    Ok(_) => ()
    Err(_) => ()
  }
  // Real GPU work on the shared render device: chart canvas upload/draw and
  // incremental worksheet composition run inside the same GPU range.
  self.sync_gpu_wiring(scale)
  let render_stats = match
    self.graphics.render_to_backbuffer_with_vectors_detailed(
      frame, self.ws.vector_requests(), layout_us,
    ) {
    Err(err) => {
      ignore(self.tracer.end_gpu_range())
      return Err("worksheet render: " + err.to_string())
    }
    Ok(s) => s
  }
  ignore(self.tracer.end_gpu_range())
  let present_begin_us = @tracing.qpc_now_us()
  self.tracer.note_present_begin(present_begin_us)
  let present = match self.graphics.present_detailed(sync_interval) {
    Err(err) => return Err("worksheet present: " + err.to_string())
    Ok(p) => p
  }
  let stats : @c.RenderStats = {
    seq: render_stats.seq,
    layout_us: render_stats.layout_us,
    paint_us: render_stats.paint_us,
    present_us: present.elapsed_us,
  }
  let frame_end_us = @tracing.qpc_now_us()
  self.last_frame_us = (frame_end_us - frame_start_us).max(0L)
  self.refresh_ime_candidate()
  ignore(self.tracer.record_phase("draw", 0L, stats.paint_us))
  self.tracer.note_present(
    self.graphics.borrowed_swapchain_ptr(),
    seq,
    stats.present_us,
  )
  self.tracer.note_queue_sync("synchronous_not_applicable")
  ignore(self.tracer.finish_frame(frame_end_us))
  self.seq = seq
  self.pending_input_us = 0L
  self.pending_state_us = 0L
  self.frame_input_received_us = 0L
  self.frame_input_applied_us = 0L
  self.frame_input_source = "none"
  self.ws.clear_dirty()
  Ok(true)
}

///|
pub fn R4WorksheetRuntime::step(
  self : R4WorksheetRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[(Int64, Bool), String] {
  let events = match self.pump_and_dispatch(now_us) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let rendered = match self.render_frame(now_us, sync_interval) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok((events, rendered))
}

///|
pub fn R4WorksheetRuntime::wait_for_message(self : R4WorksheetRuntime) -> Unit {
  if !self.closed {
    self.win.wait_for_message()
  }
}

///|
pub fn R4WorksheetRuntime::should_close(self : R4WorksheetRuntime) -> Bool {
  self.closed || self.win.should_close()
}

///|
pub fn R4WorksheetRuntime::request_close(self : R4WorksheetRuntime) -> Unit {
  if !self.closed {
    self.win.request_close()
  }
}

///|
pub fn R4WorksheetRuntime::info(self : R4WorksheetRuntime) -> R4WorksheetInfo {
  self.ws.info()
}

///|
pub fn R4WorksheetRuntime::worksheet_info_line(self : R4WorksheetRuntime) -> String {
  let i = self.ws.info()
  let theme = if i.theme_dark {
    "dark"
  } else {
    "light"
  }
  "R4_WORKSHEET blocks=\{i.blocks} visible=\{i.visible_blocks} commands=\{i.command_count} signature=\{i.signature} theme=\{theme} scroll=\{i.scroll_offset} zoom=\{i.zoom} updates=\{i.content_updates} frames=\{self.frames_rendered()}"
}

///|
pub fn R4WorksheetRuntime::trace_jsonl(self : R4WorksheetRuntime) -> String {
  self.tracer.export_jsonl()
}

///|
pub fn R4WorksheetRuntime::trace_records(self : R4WorksheetRuntime) -> Array[R4FrameRecord] {
  self.tracer.records()
}

///|
pub fn R4WorksheetRuntime::reset_trace_records(self : R4WorksheetRuntime) -> Unit {
  self.tracer.reset_records()
}

///|
pub fn R4WorksheetRuntime::trace_gpu_ring_available(self : R4WorksheetRuntime) -> Bool {
  self.tracer.gpu_ring_available()
}

///|
pub fn R4WorksheetRuntime::trace_etw_enabled(self : R4WorksheetRuntime) -> Bool {
  self.tracer.etw_enabled()
}

///|
pub fn R4WorksheetRuntime::jump_to_offset(
  self : R4WorksheetRuntime,
  offset : Double,
) -> Result[Unit, String] {
  self.ws.jump_to_offset(offset)
}

///|
pub fn R4WorksheetRuntime::close(self : R4WorksheetRuntime) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  match self.ime_host {
    Some(host) => host.close()
    None => ()
  }
  self.ime_host = None
  match self.system_bridge {
    Some(bridge) => bridge.release()
    None => ()
  }
  match self.uia_bridge {
    Some(bridge) => bridge.close()
    None => ()
  }
  self.uia_bridge = None
  self.release_gpu_wiring()
  self.tracer.close()
  self.ws.dispose()
  self.graphics.close()
  self.win.close()
}

///|
pub fn R4Worksheet::vector_requests(self : R4Worksheet) -> Array[@vg.VectorDrawRequest] {
  self.vector_requests
}

///|
pub fn R4WorksheetRuntime::last_signature(self : R4WorksheetRuntime) -> Int64 {
  self.ws.last_signature()
}

///|
pub fn R4WorksheetRuntime::resize_window(
  self : R4WorksheetRuntime,
  width_dip : Double,
  height_dip : Double,
) -> Result[Unit, String] {
  if self.closed {
    return Err("worksheet runtime closed")
  }
  match self.win.resize(width_dip, height_dip) {
    Err(e) => Err("worksheet window resize failed: " + e.message())
    Ok(_) => {
      self.ws.dirty = true
      Ok(())
    }
  }
}

///|
pub fn R4WorksheetRuntime::minimize_for_test(self : R4WorksheetRuntime) -> Unit {
  ignore(self.ws.width)
}

///|
pub fn R4WorksheetRuntime::worksheet_update_sequence(self : R4WorksheetRuntime) -> Int32 {
  self.ws.content_updates()
}

///|
pub fn R4WorksheetRuntime::last_record(self : R4WorksheetRuntime) -> R4FrameRecord? {
  self.tracer.last_record()
}

///|
pub fn R4WorksheetRuntime::info_dirty(self : R4WorksheetRuntime) -> Bool {
  self.ws.is_dirty()
}

///|
pub fn R4WorksheetRuntime::mark_dirty(self : R4WorksheetRuntime) -> Unit {
  self.ws.force_dirty()
}

///|
pub fn R4WorksheetRuntime::scroll_offset(self : R4WorksheetRuntime) -> Double {
  self.ws.scroll_offset()
}

///|
pub fn R4WorksheetRuntime::max_scroll_offset(self : R4WorksheetRuntime) -> Double {
  self.ws.max_scroll_offset()
}

///|
pub fn R4WorksheetRuntime::is_dark(self : R4WorksheetRuntime) -> Bool {
  self.ws.is_dark()
}

///|
/// Resizes the window so its client area is the requested physical pixel size
/// (used by benchmarks to target the native display resolution exactly).
///|
fn R4WorksheetRuntime::poll_uia_actions(self : R4WorksheetRuntime) -> Unit {
  match self.uia_bridge {
    None => ()
    Some(bridge) => {
      let actions = bridge.poll_invoked_actions()
      for action in actions {
        self.uia_action_count = self.uia_action_count + 1
        match action {
          1 => self.ws.toggle_theme()
          2 => self.ws.toggle_checkbox()
          3 => self.ws.set_slider_value(0.85)
          4 => self.ws.request_open()
          5 => self.ws.request_save()
          6 => self.ws.focus_first_editor()
          _ => ()
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::uia_action_count(self : R4WorksheetRuntime) -> Int32 {
  self.uia_action_count
}

///|
pub fn R4WorksheetRuntime::uia_invoke_by_name(
  self : R4WorksheetRuntime,
  name : String,
) -> Result[Array[Int32], String] {
  match self.uia_bridge {
    None => Err("uia bridge unavailable")
    Some(bridge) => {
      match bridge.invoke_action_by_name(name) {
        Err(e) => Err(e)
        Ok(actions) => {
          for action in actions {
            self.uia_action_count = self.uia_action_count + 1
            match action {
              1 => self.ws.toggle_theme()
              2 => self.ws.toggle_checkbox()
              3 => self.ws.set_slider_value(0.85)
              4 => self.ws.request_open()
              5 => self.ws.request_save()
              6 => self.ws.focus_first_editor()
              _ => ()
            }
          }
          Ok(actions)
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::dpi(self : R4WorksheetRuntime) -> Int32 {
  self.win.dpi()
}

///|
pub fn R4WorksheetRuntime::scale(self : R4WorksheetRuntime) -> Double {
  self.win.scale()
}

///|
pub fn R4WorksheetRuntime::set_suppress_dialogs(
  self : R4WorksheetRuntime,
  suppress : Bool,
) -> Unit {
  self.suppress_dialogs = suppress
}

///|
pub fn R4WorksheetRuntime::status(self : R4WorksheetRuntime) -> String {
  self.ws.last_status()
}

///|
pub fn R4WorksheetRuntime::ime_backend_name(self : R4WorksheetRuntime) -> String {
  self.ws.ime_backend()
}

///|
pub fn R4WorksheetRuntime::ime_error(self : R4WorksheetRuntime) -> String {
  self.ime_error
}

///|
pub fn R4WorksheetRuntime::last_wheel_target(self : R4WorksheetRuntime) -> String {
  self.last_wheel_target
}

///|
pub fn R4WorksheetRuntime::last_input_kind(self : R4WorksheetRuntime) -> String {
  self.last_input_kind
}

///|
pub fn R4WorksheetRuntime::last_input_route(self : R4WorksheetRuntime) -> String {
  self.last_input_route
}

///|
pub fn R4WorksheetRuntime::last_candidate_dip(self : R4WorksheetRuntime) -> @c.Rect? {
  self.last_candidate
}

///|
pub fn R4WorksheetRuntime::last_frame_us(self : R4WorksheetRuntime) -> Int64 {
  self.last_frame_us
}

///|
pub fn R4WorksheetRuntime::set_diagnostics_enabled(
  self : R4WorksheetRuntime,
  enabled : Bool,
) -> Unit {
  self.diagnostics_enabled = enabled
}

///|
pub fn R4WorksheetRuntime::diagnostics_enabled(self : R4WorksheetRuntime) -> Bool {
  self.diagnostics_enabled
}

///|
/// Interactive diagnostics line. It never includes raw user text or clipboard
/// contents: only lengths, positions, focus identity and validity flags.
pub fn R4WorksheetRuntime::diagnostics_line(self : R4WorksheetRuntime) -> String {
  let focus = match self.ws.focused_editor_index() {
    Some(idx) => "editor\{idx}"
    None => "none"
  }
  let cursor = self.ws.focused_editor_caret()
  let preedit_len = @c.r3_utf16_len(self.ws.focused_editor_preedit())
  let composing = preedit_len > 0
  let cand = match self.last_candidate {
    Some(r) =>
      "(\{r.x.to_int()},\{r.y.to_int()},\{r.w.to_int()},\{r.h.to_int()})"
    None => "none"
  }
  let (gpu_status, display_source) = match self.tracer.last_record() {
    Some(rec) => (rec.gpu_status, rec.display_source)
    None => ("none", "none")
  }
  let gpu_valid = self.tracer.gpu_attached() && gpu_status == "ready"
  let ime_error_state = if self.ime_error.length() > 0 {
    "present"
  } else {
    "none"
  }
  let ime_detail = match self.ime_host {
    None => " ime_stage=0 ime_code=0"
    Some(host) => {
      let (stage_code, err_code) = host.last_error_codes()
      let head = " ime_stage=\{stage_code} ime_code=\{err_code}"
      match host.stats() {
        Err(_) => head + " ime_stats=unavailable"
        Ok(st) => {
          let (layout, is_ime, tsf_tried, fallback) = match host.diagnostics() {
            Ok(d) =>
              (
                d.keyboard_layout,
                d.imm_is_ime,
                d.tsf_attempted,
                d.imm32_fallback_used,
              )
            Err(_) => (0, false, false, false)
          }
          head +
          " ime_win_focus=\{st.focused} ime_himc=\{st.imm_himc_held} ime_setcontext=\{st.wm_ime_setcontext_count} ime_start=\{st.wm_ime_start_count} ime_comp=\{st.wm_ime_composition_count} ime_end=\{st.wm_ime_end_count} ime_notify=\{st.wm_ime_notify_count} ime_imchars=\{st.wm_ime_char_count} ime_layout=\{layout} ime_isime=\{is_ime} ime_tsf_tried=\{tsf_tried} ime_fallback=\{fallback} ime_cand_ok=\{st.imm_set_candidate_ok} ime_cand_fail=\{st.imm_set_candidate_fail} ime_comp_ok=\{st.imm_set_composition_ok} ime_comp_fail=\{st.imm_set_composition_fail}"
        }
      }
    }
  }
  "R4_DIAG focus=\{focus} dpi=\{self.win.dpi()} input=\{self.last_input_kind} route=\{self.last_input_route} ime_backend=\{self.ws.ime_backend()} ime_error=\{ime_error_state} composing=\{composing} preedit_len=\{preedit_len} cursor_utf16=\{cursor} candidate=\{cand} wheel_target=\{self.last_wheel_target} frame_us=\{self.last_frame_us} gpu_status=\{gpu_status} gpu_valid=\{gpu_valid} display_source=\{display_source} diagnostics=\{self.diagnostics_enabled}\{ime_detail}"
}

///|
///|
pub fn R4WorksheetRuntime::test_send_char(
  self : R4WorksheetRuntime,
  code_utf16 : Int32,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_char(code_utf16))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_ime_char(
  self : R4WorksheetRuntime,
  code_utf16 : Int32,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_ime_char(code_utf16))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_pointer_down(
  self : R4WorksheetRuntime,
  x_px : Int32,
  y_px : Int32,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_pointer_down(x_px, y_px))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_pointer_move(
  self : R4WorksheetRuntime,
  x_px : Int32,
  y_px : Int32,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_pointer_move(x_px, y_px))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_pointer_up(
  self : R4WorksheetRuntime,
  x_px : Int32,
  y_px : Int32,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_pointer_up(x_px, y_px))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_key(
  self : R4WorksheetRuntime,
  vk : Int32,
  down : Bool,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_key(vk, down))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_key_mods(
  self : R4WorksheetRuntime,
  vk : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Result[Int64, String] {
  let mods = (if ctrl { 1 } else { 0 }) +
    (if shift { 2 } else { 0 }) +
    (if alt { 4 } else { 0 })
  self.win.test_force_modifiers(mods)
  ignore(self.win.test_send_key(vk, true))
  ignore(self.win.test_send_key(vk, false))
  let r = self.pump_and_dispatch(now_us)
  self.win.test_force_modifiers(-1)
  r
}

///|
pub fn R4WorksheetRuntime::test_send_capture_lost(
  self : R4WorksheetRuntime,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_capture_lost())
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::test_send_wheel(
  self : R4WorksheetRuntime,
  delta_raw : Int32,
  x_px : Int32,
  y_px : Int32,
  ctrl : Bool,
  now_us : Int64,
) -> Result[Int64, String] {
  if ctrl {
    self.win.test_force_modifiers(1)
  } else {
    self.win.test_force_modifiers(0)
  }
  ignore(self.win.test_send_wheel(delta_raw, x_px, y_px))
  let r = self.pump_and_dispatch(now_us)
  self.win.test_force_modifiers(-1)
  r
}

///|
pub fn R4WorksheetRuntime::test_send_focus(
  self : R4WorksheetRuntime,
  focused : Bool,
  now_us : Int64,
) -> Result[Int64, String] {
  ignore(self.win.test_send_window_focus(focused))
  self.pump_and_dispatch(now_us)
}

///|
pub fn R4WorksheetRuntime::focus_editor_block(
  self : R4WorksheetRuntime,
  idx : Int32,
) -> Unit {
  self.ws.focus_editor(idx)
  self.sync_ime_focus()
  ignore(self.pump_ime(@tracing.qpc_now_us()))
  self.refresh_ime_candidate()
}

///|
pub fn R4WorksheetRuntime::focused_editor_text(self : R4WorksheetRuntime) -> String {
  self.ws.focused_editor_text()
}

///|
pub fn R4WorksheetRuntime::editor_text_block(
  self : R4WorksheetRuntime,
  idx : Int32,
) -> String {
  self.ws.editor_text_for_block(idx)
}

///|
pub fn R4WorksheetRuntime::focused_editor_preedit(self : R4WorksheetRuntime) -> String {
  self.ws.focused_editor_preedit()
}

///|
pub fn R4WorksheetRuntime::set_editor_text_block(
  self : R4WorksheetRuntime,
  idx : Int32,
  text : String,
) -> Result[Unit, String] {
  self.ws.set_editor_text_for_block(idx, text)
}

///|
pub fn R4WorksheetRuntime::toolbar_checked(self : R4WorksheetRuntime) -> Bool {
  self.ws.toolbar_checked
}

///|
pub fn R4WorksheetRuntime::toolbar_slider(self : R4WorksheetRuntime) -> Double {
  self.ws.toolbar_slider
}

///|
/// Scrolls so the block with the given index is fully visible when possible.
pub fn R4WorksheetRuntime::reveal_block(
  self : R4WorksheetRuntime,
  idx : Int32,
) -> Result[Unit, String] {
  if idx < 0 || idx >= self.ws.blocks.length() {
    return Err("reveal block index out of range")
  }
  self.ws.reveal_block(idx)
  Ok(())
}

///|
pub fn R4WorksheetRuntime::reveal_editor_block(
  self : R4WorksheetRuntime,
  idx : Int32,
) -> Result[Unit, String] {
  // Jump so the block's row starts near the top of the content viewport.
  let mut y = 0.0
  let mut i = 0
  while i < idx && i < self.ws.heights.length() {
    y = y + self.ws.heights[i]
    i = i + 1
  }
  self.ws.jump_to_offset(y)
}

///|
pub fn R4WorksheetRuntime::focused_editor_selection(
  self : R4WorksheetRuntime,
) -> @c.TextRange {
  self.ws.focused_editor_selection()
}

///|
pub fn R4WorksheetRuntime::content_updates(self : R4WorksheetRuntime) -> Int32 {
  self.ws.content_updates()
}

///|
/// Test-only: feeds the attached native IME host with a synthetic composition
/// start through its real window message path and pumps the resulting events.
pub fn R4WorksheetRuntime::test_ime_start(
  self : R4WorksheetRuntime,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.ime_host {
    None => Err("ime host unavailable: " + self.ime_error)
    Some(host) => {
      match host.test_start() {
        Err(e) => Err(e.message())
        Ok(_) => {
          ignore(self.pump_ime(now_us))
          self.refresh_ime_candidate()
          Ok(())
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::test_ime_update(
  self : R4WorksheetRuntime,
  text : String,
  cursor : Int32,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.ime_host {
    None => Err("ime host unavailable: " + self.ime_error)
    Some(host) => {
      match host.test_update(text, cursor) {
        Err(e) => Err(e.message())
        Ok(_) => {
          ignore(self.pump_ime(now_us))
          self.refresh_ime_candidate()
          Ok(())
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::test_ime_commit(
  self : R4WorksheetRuntime,
  text : String,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.ime_host {
    None => Err("ime host unavailable: " + self.ime_error)
    Some(host) => {
      match host.test_commit(text) {
        Err(e) => Err(e.message())
        Ok(_) => {
          ignore(self.pump_ime(now_us))
          self.refresh_ime_candidate()
          Ok(())
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::test_ime_cancel(
  self : R4WorksheetRuntime,
  now_us : Int64,
) -> Result[Unit, String] {
  match self.ime_host {
    None => Err("ime host unavailable: " + self.ime_error)
    Some(host) => {
      match host.test_cancel() {
        Err(e) => Err(e.message())
        Ok(_) => {
          ignore(self.pump_ime(now_us))
          self.refresh_ime_candidate()
          Ok(())
        }
      }
    }
  }
}

///|
pub fn R4WorksheetRuntime::request_close_test(self : R4WorksheetRuntime) -> Unit {
  self.request_close()
}

///|
pub fn R4WorksheetRuntime::resize_client_px(
  self : R4WorksheetRuntime,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, String] {
  if self.closed {
    return Err("worksheet runtime closed")
  }
  if width_px <= 0 || height_px <= 0 {
    return Err("client pixel size must be positive")
  }
  let scale = self.win.scale()
  if scale <= 0.0 {
    return Err("invalid window scale")
  }
  let w_dip = width_px.to_double() / scale
  let h_dip = height_px.to_double() / scale
  match self.win.resize(w_dip, h_dip) {
    Err(e) => Err("worksheet client resize failed: " + e.message())
    Ok(_) => {
      self.ws.dirty = true
      Ok(())
    }
  }
}
// ---------------------------------------------------------------------------
// R4.1-D04/D05: real GPU canvas (attached render device) and GPU incremental
// composition wired into the worksheet runtime. All uploads/draws/copies run
// on the application's render ID3D11Device/immediate context, inside the
// attached GPU timestamp range of the frame. Software pixel-parity planning in
// R4VirtualView remains separate and unchanged.
// ---------------------------------------------------------------------------

///|
pub fn R4Worksheet::chart_viewport_dip(self : R4Worksheet) -> @charts.ChartViewport {
  self.chart.viewport()
}

///|
pub fn R4Worksheet::chart_canvas_commands(self : R4Worksheet) -> Array[@canvas.CanvasCommand] {
  self.chart.canvas_commands()
}

///|
pub fn R4Worksheet::chart_canvas_generation(self : R4Worksheet) -> Int32 {
  self.chart.last_stats().resource_generation
}

///|
pub fn R4Worksheet::chart_canvas_data_version(self : R4Worksheet) -> Int64 {
  self.chart.last_stats().data_version
}

///|
pub fn R4Worksheet::chart_planner_cache_hits(self : R4Worksheet) -> Int32 {
  self.chart.last_stats().cache_hits
}

///|
pub fn R4Worksheet::invalidate_chart_gpu(self : R4Worksheet) -> Unit {
  self.chart.invalidate_canvas()
  self.dirty = true
}

///|
pub fn R4Worksheet::gpu_composition_size(
  self : R4Worksheet,
  scale : Double,
  cap : Int32,
) -> (Int32, Int32) {
  let vw = ((self.width * scale).ceil().to_int()).max(1).min(cap)
  let vh = ((self.height * scale).ceil().to_int()).max(1).min(cap)
  (vw, vh)
}

///|
pub fn R4Worksheet::gpu_composition_key(self : R4Worksheet, scale : Double) -> String {
  "d=\{self.dark} z=\{self.zoom_level} w=\{self.width} h=\{self.height} dpi=\{self.dpi} s=\{scale}"
}

///|
fn r4_comp_block_color(kind : R4BlockKind, dark : Bool) -> UInt32 {
  match kind {
    TextBlock => if dark { 0xFF1B2430U } else { 0xFFF3F5F8U }
    FormulaBlock => if dark { 0xFF22303CU } else { 0xFFFFFFFFU }
    ChartBlock => if dark { 0xFF17212BU } else { 0xFFFAFBFDU }
    EditorBlock => if dark { 0xFF1E2A36U } else { 0xFFFFFFFFU }
  }
}

///|
/// Builds the real GPU compositor layer list from the worksheet's visible
/// virtual blocks (world coordinates in pixels). Layer ids are block indices.
pub fn R4Worksheet::gpu_composition_layers(
  self : R4Worksheet,
  scale : Double,
  w : Int32,
  h : Int32,
  generation : Int32,
) -> (Array[@compositor.Layer], Double, Double) {
  let offset = self.view.scroll_offset()
  let sy = offset * scale
  let layers : Array[@compositor.Layer] = []
  let mut top = 0.0
  for i in 0..<self.blocks.length() {
    let bh = self.heights[i] * scale
    let y = top
    let bottom = top + bh
    if bottom > sy - bh && y < sy + h.to_double() + bh {
      layers.push({
        id: i,
        x: 0.0,
        y,
        w: w.to_double(),
        h: bh,
        color: r4_comp_block_color(self.blocks[i], self.dark),
        alpha: 1.0,
        scale: 1.0,
        generation,
        children: [],
      })
    }
    top = bottom
  }
  (layers, 0.0, sy)
}

///|
pub(all) struct R4GpuCanvasMetrics {
  uploads : Int32
  cache_hits : Int32
  draw_calls : Int32
  rejected_stale : Int32
  frames : Int32
  vertices : Int32
  resource_generation : Int32
  rebuilds : Int32
  attached : Bool
  error : String
}

///|
pub(all) struct R4GpuCompositionMetrics {
  full_redraws : Int32
  incremental_redraws : Int32
  invalidations : Int32
  texture_allocations : Int32
  peak_live_textures : Int32
  upload_calls : Int32
  upload_pixels : Int64
  copy_calls : Int32
  copy_pixels : Int64
  update_calls : Int32
  update_pixels : Int64
  parity_checks : Int32
  parity_identical : Bool
  parity_mismatches : Int32
  width : Int32
  height : Int32
  layers : Int32
  attached : Bool
  last_reason : String
  error : String
}

///|
priv struct R4GpuCanvasWiring {
  priv host : @canvas.CanvasGpuHost
  priv mut frames : Int32
  priv mut vertices : Int32
  priv mut last_error : String
  priv attached : Bool
  priv device_ptr : UInt64
}

///|
fn R4GpuCanvasWiring::attach(
  device_ptr : UInt64,
  width : Int32,
  height : Int32,
) -> Result[R4GpuCanvasWiring, String] {
  match
    @canvas.CanvasGpuHost::create_attached(
      device_ptr, width, height, @canvas.CanvasGpuFormat::Bgra8,
    ) {
    Err(e) => Err(e)
    Ok(host) =>
      Ok({
        host,
        frames: 0,
        vertices: 0,
        last_error: "",
        attached: host.is_attached(),
        device_ptr,
      })
  }
}

///|
fn R4GpuCanvasWiring::sync(
  self : R4GpuCanvasWiring,
  commands : Array[@canvas.CanvasCommand],
  data_version : Int64,
) -> Unit {
  self.frames = self.frames + 1
  // The host's resource generation tracks device rebuilds on the shared device.
  match self.host.upload(commands, self.host.generation(), data_version) {
    Err(e) => self.last_error = "upload: " + e
    Ok(up) =>
      match self.host.draw(up.handle, 0xFF101418U) {
        Err(e) => self.last_error = "draw: " + e
        Ok(dr) => self.vertices = dr.vertices
      }
  }
}

///|
fn R4GpuCanvasWiring::metrics(self : R4GpuCanvasWiring) -> R4GpuCanvasMetrics {
  let st = self.host.stats()
  {
    uploads: st.uploads,
    cache_hits: st.cache_hits,
    draw_calls: st.draw_calls,
    rejected_stale: st.rejected_stale,
    frames: self.frames,
    vertices: self.vertices,
    resource_generation: st.resource_generation,
    rebuilds: st.rebuilds,
    attached: self.attached,
    error: self.last_error,
  }
}

///|
fn R4GpuCanvasWiring::rebuild(self : R4GpuCanvasWiring) -> Result[Int32, String] {
  match self.host.simulate_device_rebuild() {
    Ok(g) => Ok(g)
    Err(e) => {
      self.last_error = "rebuild: " + e
      Err(e)
    }
  }
}

///|
fn R4GpuCanvasWiring::close(self : R4GpuCanvasWiring) -> Unit {
  self.host.close()
}

///|
priv struct R4GpuCompositionWiring {
  priv device : @compositor.GpuDevice
  priv mut pool : @compositor.MockTexturePool
  priv mut tex_a : @compositor.GpuTexture?
  priv mut tex_b : @compositor.GpuTexture?
  priv mut latest_a : Bool
  priv mut w : Int32
  priv mut h : Int32
  priv mut prev_valid : Bool
  priv mut prev_sx : Double
  priv mut prev_sy : Double
  priv mut generation : Int32
  priv mut invalidation_key : String
  priv mut pending_reason : String
  priv mut full_redraws : Int32
  priv mut incremental_redraws : Int32
  priv mut invalidations : Int32
  priv mut texture_allocations : Int32
  priv mut peak_live_textures : Int32
  priv mut upload_calls : Int32
  priv mut upload_pixels : Int64
  priv mut copy_calls : Int32
  priv mut copy_pixels : Int64
  priv mut update_calls : Int32
  priv mut update_pixels : Int64
  priv mut parity_checks : Int32
  priv mut parity_identical : Bool
  priv mut parity_mismatches : Int32
  priv mut last_reason : String
  priv mut last_error : String
  priv mut last_layers : Int32
  priv mut last_layer_data : Array[@compositor.Layer]
  priv mut last_sx : Double
  priv mut last_sy : Double
  priv attached : Bool
  priv mut closed : Bool
}

///|
fn R4GpuCompositionWiring::attach(
  device_ptr : UInt64,
) -> Result[R4GpuCompositionWiring, String] {
  match @compositor.GpuDevice::create_attached(device_ptr) {
    Err(e) => Err("gpu compositor device: " + e.to_string())
    Ok(device) =>
      match @compositor.MockTexturePool::new(128, 1) {
        Err(e) => {
          ignore(device.release())
          Err("gpu compositor pool: " + e)
        }
        Ok(pool) =>
          Ok({
            device,
            pool,
            tex_a: None,
            tex_b: None,
            latest_a: true,
            w: 0,
            h: 0,
            prev_valid: false,
            prev_sx: 0.0,
            prev_sy: 0.0,
            generation: 1,
            invalidation_key: "",
            pending_reason: "",
            full_redraws: 0,
            incremental_redraws: 0,
            invalidations: 0,
            texture_allocations: 0,
            peak_live_textures: 0,
            upload_calls: 0,
            upload_pixels: 0L,
            copy_calls: 0,
            copy_pixels: 0L,
            update_calls: 0,
            update_pixels: 0L,
            parity_checks: 0,
            parity_identical: true,
            parity_mismatches: 0,
            last_reason: "",
            last_error: "",
            last_layers: 0,
            last_layer_data: [],
            last_sx: 0.0,
            last_sy: 0.0,
            attached: device.is_attached(),
            closed: false,
          })
      }
  }
}

///|
fn R4GpuCompositionWiring::invalidate_internal(
  self : R4GpuCompositionWiring,
  reason : String,
) -> Unit {
  self.generation = self.generation + 1
  self.prev_valid = false
  self.pending_reason = reason
  self.invalidations = self.invalidations + 1
  match @compositor.MockTexturePool::new(128, self.generation) {
    Ok(p) => self.pool = p
    Err(_) => ()
  }
}

///|
fn R4GpuCompositionWiring::release_textures(
  self : R4GpuCompositionWiring,
) -> Unit {
  match self.tex_a {
    Some(t) => {
      ignore(self.device.release_texture(t))
      self.tex_a = None
    }
    None => ()
  }
  match self.tex_b {
    Some(t) => {
      ignore(self.device.release_texture(t))
      self.tex_b = None
    }
    None => ()
  }
}

///|
fn R4GpuCompositionWiring::ensure_textures(
  self : R4GpuCompositionWiring,
  w : Int32,
  h : Int32,
) -> Result[Unit, String] {
  if self.w == w && self.h == h && self.tex_a is Some(_) && self.tex_b is Some(_) {
    return Ok(())
  }
  self.release_textures()
  let a = match self.device.create_texture(w, h) {
    Ok(t) => t
    Err(e) => {
      self.last_error = "create_texture(a): " + e.to_string()
      return Err(self.last_error)
    }
  }
  let b = match self.device.create_texture(w, h) {
    Ok(t) => t
    Err(e) => {
      ignore(self.device.release_texture(a))
      self.last_error = "create_texture(b): " + e.to_string()
      return Err(self.last_error)
    }
  }
  self.tex_a = Some(a)
  self.tex_b = Some(b)
  self.w = w
  self.h = h
  self.latest_a = true
  self.texture_allocations = self.texture_allocations + 2
  let live = self.device.stats().live_textures
  if live > self.peak_live_textures {
    self.peak_live_textures = live
  }
  Ok(())
}

///|
fn R4GpuCompositionWiring::sync(
  self : R4GpuCompositionWiring,
  ws : R4Worksheet,
  scale : Double,
  key : String,
) -> Unit {
  if self.closed {
    return
  }
  let (vw, vh) = ws.gpu_composition_size(scale, 256)
  if vw != self.w || vh != self.h || self.tex_a is None || self.tex_b is None {
    match self.ensure_textures(vw, vh) {
      Err(_) => return
      Ok(_) => ()
    }
    self.invalidate_internal("size_changed")
  }
  if key != self.invalidation_key {
    self.invalidation_key = key
    self.invalidate_internal("theme_zoom_dpi")
  }
  let (layers, sx, sy) = ws.gpu_composition_layers(scale, vw, vh, self.generation)
  self.last_layers = layers.length()
  self.last_layer_data = layers
  self.last_sx = sx
  self.last_sy = sy
  for layer in layers {
    ignore(self.pool.ensure(layer.id, layer.generation))
  }
  let bg = 0xFF101418U
  let (prev_tex, next_tex) = if self.latest_a {
    match (self.tex_a, self.tex_b) {
      (Some(a), Some(b)) => (a, b)
      _ => return
    }
  } else {
    match (self.tex_a, self.tex_b) {
      (Some(a), Some(b)) => (b, a)
      _ => return
    }
  }
  let before = self.device.stats()
  if !self.prev_valid {
    match
      @compositor.gpu_render_full(
        self.device, next_tex, layers, vw, vh, sx, sy, bg,
      ) {
      Err(e) => {
        self.last_error = "compose full: " + e.to_string()
        return
      }
      Ok(_) => {
        let after = self.device.stats()
        self.upload_calls = self.upload_calls + (after.upload_calls - before.upload_calls)
        self.upload_pixels = self.upload_pixels + (after.upload_pixels - before.upload_pixels)
        self.full_redraws = self.full_redraws + 1
        self.last_reason = if self.pending_reason == "" {
          "initial"
        } else {
          self.pending_reason
        }
        self.pending_reason = ""
      }
    }
  } else {
    let plan = @compositor.plan_frame_scroll(
      layers,
      self.prev_sx,
      self.prev_sy,
      sx,
      sy,
      vw.to_double(),
      vh.to_double(),
      self.pool,
      self.generation,
    )
    match
      @compositor.gpu_render_incremental(
        self.device,
        prev_tex,
        next_tex,
        layers,
        plan,
        vw,
        vh,
        self.prev_sx,
        self.prev_sy,
        sx,
        sy,
        bg,
      ) {
      Err(e) => {
        self.last_error = "compose incremental: " + e.to_string()
        self.prev_valid = false
        self.pending_reason = "incremental_error"
        return
      }
      Ok(rep) => {
        self.upload_calls = self.upload_calls + rep.upload_calls
        self.upload_pixels = self.upload_pixels + rep.upload_pixels
        self.copy_calls = self.copy_calls + rep.copy_calls
        self.copy_pixels = self.copy_pixels + rep.copy_pixels
        self.update_calls = self.update_calls + rep.update_calls
        self.update_pixels = self.update_pixels + rep.update_pixels
        if rep.full_redraw {
          self.full_redraws = self.full_redraws + 1
        } else {
          self.incremental_redraws = self.incremental_redraws + 1
        }
        self.last_reason = rep.reason
      }
    }
  }
  self.latest_a = !self.latest_a
  self.prev_valid = true
  self.prev_sx = sx
  self.prev_sy = sy
  let live = self.device.stats().live_textures
  if live > self.peak_live_textures {
    self.peak_live_textures = live
  }
}

///|
fn R4GpuCompositionWiring::verify_parity(
  self : R4GpuCompositionWiring,
) -> Result[Bool, String] {
  if self.closed {
    return Err("gpu composition closed")
  }
  if !self.prev_valid || self.w <= 0 || self.h <= 0 {
    return Err("no composed frame available for parity check")
  }
  let cur = if self.latest_a { self.tex_a } else { self.tex_b }
  let cur_tex = match cur {
    None => return Err("current composition texture missing")
    Some(t) => t
  }
  let ref_tex = match self.device.create_texture(self.w, self.h) {
    Err(e) => return Err("parity reference texture: " + e.to_string())
    Ok(t) => t
  }
  let res = match
    @compositor.gpu_render_full(
      self.device,
      ref_tex,
      self.last_layer_data,
      self.w,
      self.h,
      self.last_sx,
      self.last_sy,
      0xFF101418U,
    ) {
    Err(e) => Err("parity full render: " + e.to_string())
    Ok(_) =>
      match self.device.readback(cur_tex) {
        Err(e) => Err("parity readback incremental: " + e.to_string())
        Ok(inc) =>
          match self.device.readback(ref_tex) {
            Err(e) => Err("parity readback full: " + e.to_string())
            Ok(full) => {
              let diff = @compositor.compare_pixels(full, inc, self.w)
              self.parity_checks = self.parity_checks + 1
              self.parity_identical = !diff.different
              self.parity_mismatches = self.parity_mismatches + diff.mismatch_count
              Ok(!diff.different)
            }
          }
      }
  }
  ignore(self.device.release_texture(ref_tex))
  res
}

///|
fn R4GpuCompositionWiring::metrics(
  self : R4GpuCompositionWiring,
) -> R4GpuCompositionMetrics {
  {
    full_redraws: self.full_redraws,
    incremental_redraws: self.incremental_redraws,
    invalidations: self.invalidations,
    texture_allocations: self.texture_allocations,
    peak_live_textures: self.peak_live_textures,
    upload_calls: self.upload_calls,
    upload_pixels: self.upload_pixels,
    copy_calls: self.copy_calls,
    copy_pixels: self.copy_pixels,
    update_calls: self.update_calls,
    update_pixels: self.update_pixels,
    parity_checks: self.parity_checks,
    parity_identical: self.parity_identical,
    parity_mismatches: self.parity_mismatches,
    width: self.w,
    height: self.h,
    layers: self.last_layers,
    attached: self.attached,
    last_reason: self.last_reason,
    error: self.last_error,
  }
}

///|
fn R4GpuCompositionWiring::close(self : R4GpuCompositionWiring) -> Unit {
  if self.closed {
    return
  }
  self.release_textures()
  ignore(self.device.release())
  self.closed = true
}

///|
fn R4WorksheetRuntime::attach_gpu_wiring(
  self : R4WorksheetRuntime,
  device_ptr : UInt64,
) -> Unit {
  self.gpu_device_ptr = device_ptr
  self.gpu_wiring_error = ""
  let vp = self.ws.chart_viewport_dip()
  let cw = vp.w.ceil().to_int().max(1)
  let ch = vp.h.ceil().to_int().max(1)
  self.gpu_canvas = match R4GpuCanvasWiring::attach(device_ptr, cw, ch) {
    Ok(c) => Some(c)
    Err(e) => {
      self.gpu_wiring_error = "canvas: " + e
      None
    }
  }
  self.gpu_comp = match R4GpuCompositionWiring::attach(device_ptr) {
    Ok(c) => Some(c)
    Err(e) => {
      self.gpu_wiring_error = self.gpu_wiring_error + " comp: " + e
      None
    }
  }
}

///|
fn R4WorksheetRuntime::release_gpu_wiring(self : R4WorksheetRuntime) -> Unit {
  match self.gpu_canvas {
    Some(c) => {
      c.close()
      self.gpu_canvas = None
    }
    None => ()
  }
  match self.gpu_comp {
    Some(c) => {
      c.close()
      self.gpu_comp = None
    }
    None => ()
  }
  self.gpu_device_ptr = 0UL
}

///|
/// Runs the real GPU canvas upload/draw and GPU incremental composition on the
/// shared render device. Called inside the frame's GPU timestamp range.
fn R4WorksheetRuntime::sync_gpu_wiring(
  self : R4WorksheetRuntime,
  scale : Double,
) -> Unit {
  let device_ptr = self.graphics.borrowed_id3d11_device_ptr()
  if device_ptr != 0UL && device_ptr != self.gpu_device_ptr {
    // Render device was created/rebuilt: re-attach both GPU hosts to it.
    self.release_gpu_wiring()
    self.attach_gpu_wiring(device_ptr)
  }
  match self.gpu_canvas {
    Some(c) => {
      let vp = self.ws.chart_viewport_dip()
      let want_w = vp.w.ceil().to_int().max(1)
      let want_h = vp.h.ceil().to_int().max(1)
      if want_w != c.host.width() || want_h != c.host.height() {
        c.close()
        self.gpu_canvas = match
          R4GpuCanvasWiring::attach(device_ptr, want_w, want_h) {
          Ok(n) => {
            self.canvas_rebuilds = self.canvas_rebuilds + 1
            Some(n)
          }
          Err(e) => {
            self.gpu_wiring_error = "canvas reattach: " + e
            None
          }
        }
      }
      match self.gpu_canvas {
        Some(c2) =>
          c2.sync(
            self.ws.chart_canvas_commands(),
            self.ws.chart_canvas_data_version(),
          )
        None => ()
      }
    }
    None => ()
  }
  let key = self.ws.gpu_composition_key(scale)
  match self.gpu_comp {
    Some(comp) => comp.sync(self.ws, scale, key)
    None => ()
  }
}

///|
pub fn R4WorksheetRuntime::gpu_canvas_metrics(
  self : R4WorksheetRuntime,
) -> R4GpuCanvasMetrics? {
  match self.gpu_canvas {
    Some(c) => Some(c.metrics())
    None => None
  }
}

///|
pub fn R4WorksheetRuntime::gpu_composition_metrics(
  self : R4WorksheetRuntime,
) -> R4GpuCompositionMetrics? {
  match self.gpu_comp {
    Some(c) => Some(c.metrics())
    None => None
  }
}

///|
pub fn R4WorksheetRuntime::gpu_wiring_error(self : R4WorksheetRuntime) -> String {
  self.gpu_wiring_error
}

///|
pub fn R4WorksheetRuntime::gpu_wiring_debug(self : R4WorksheetRuntime) -> String {
  "chart gen=\{self.ws.chart_canvas_generation()} ver=\{self.ws.chart_canvas_data_version()} cmds=\{self.ws.chart_canvas_commands().length()} hits=\{self.ws.chart_planner_cache_hits()} dpi=\{self.last_dpi}/\{self.win.dpi()} gfx=\{self.graphics.width_px()}x\{self.graphics.height_px()} win=\{self.win.width_px()}x\{self.win.height_px()} wire_err=\{self.gpu_wiring_error}"
}

///|
pub fn R4WorksheetRuntime::gpu_canvas_readback(
  self : R4WorksheetRuntime,
) -> Result[@canvas.CanvasReadback, String] {
  match self.gpu_canvas {
    None => Err("gpu canvas host unavailable: " + self.gpu_wiring_error)
    Some(c) => c.host.readback()
  }
}

///|
pub fn R4WorksheetRuntime::verify_gpu_composition_parity(
  self : R4WorksheetRuntime,
) -> Result[Bool, String] {
  match self.gpu_comp {
    None => Err("gpu composition unavailable: " + self.gpu_wiring_error)
    Some(c) => c.verify_parity()
  }
}

///|
pub fn R4WorksheetRuntime::test_invalidate_gpu_composition(
  self : R4WorksheetRuntime,
  reason : String,
) -> Unit {
  match self.gpu_comp {
    Some(c) => c.invalidate_internal(reason)
    None => ()
  }
}

///|
pub fn R4WorksheetRuntime::test_rebuild_gpu_canvas(
  self : R4WorksheetRuntime,
) -> Result[Int32, String] {
  match self.gpu_canvas {
    Some(c) => c.rebuild()
    None => Err("gpu canvas host unavailable: " + self.gpu_wiring_error)
  }
}
///|
pub fn R4WorksheetRuntime::test_set_open_path(
  self : R4WorksheetRuntime,
  path : String?,
) -> Unit {
  self.test_open_path = path
}

///|
pub fn R4WorksheetRuntime::test_set_save_path(
  self : R4WorksheetRuntime,
  path : String?,
) -> Unit {
  self.test_save_path = path
}

///|
pub fn R4WorksheetRuntime::test_set_confirm_discard(
  self : R4WorksheetRuntime,
  allow : Bool,
) -> Unit {
  self.test_confirm_discard = allow
}

///|
pub fn R4WorksheetRuntime::document_path(self : R4WorksheetRuntime) -> String {
  self.ws.active_document_path()
}

///|
pub fn R4WorksheetRuntime::document_dirty(self : R4WorksheetRuntime) -> Bool {
  self.ws.active_document_dirty()
}

///|
pub fn R4WorksheetRuntime::document_version(
  self : R4WorksheetRuntime,
) -> Int64 {
  self.ws.active_document_version()
}

///|
pub fn R4WorksheetRuntime::active_editor_index(
  self : R4WorksheetRuntime,
) -> Int32? {
  self.ws.active_editor_id()
}

///|
pub fn R4WorksheetRuntime::clipboard_is_native(
  self : R4WorksheetRuntime,
) -> Bool {
  self.ws.clipboard_is_native()
}

///|
#borrow(path, data)
extern "C" fn r4_test_write_raw_ffi(
  path : Bytes,
  path_len : Int32,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_r4_test_write_raw"

///|
#borrow(path)
extern "C" fn r4_test_delete_ffi(
  path : Bytes,
  path_len : Int32,
) -> Int32 = "cairn_r4_test_delete"

///|
/// Test-only helper: writes raw file bytes (used to create invalid-UTF-8
/// fixtures). Never used by production document paths.
pub fn r4_test_write_raw_file(path : String, data : Bytes) -> Bool {
  let p = @utf8.encode(path)
  r4_test_write_raw_ffi(p, p.length(), data, data.length()) == 1
}

///|
/// Test-only helper: removes a test fixture file.
pub fn r4_test_delete_file(path : String) -> Bool {
  let p = @utf8.encode(path)
  r4_test_delete_ffi(p, p.length()) == 1
}

///|
/// Top pixel offset of a block in worksheet content coordinates, or None for
/// an out-of-range index.
pub fn R4Worksheet::block_top(self : R4Worksheet, idx : Int32) -> Double? {
  if idx < 0 || idx >= self.heights.length() {
    return None
  }
  let mut top = 0.0
  let mut i = 0
  while i < idx {
    top = top + self.heights[i]
    i = i + 1
  }
  Some(top)
}

///|
/// Current height of a block in worksheet content coordinates.
pub fn R4Worksheet::block_height(self : R4Worksheet, idx : Int32) -> Double? {
  if idx < 0 || idx >= self.heights.length() {
    None
  } else {
    Some(self.heights[idx])
  }
}

///|
/// Current kind of a block, or None for an out-of-range index.
pub fn R4Worksheet::block_kind(self : R4Worksheet, idx : Int32) -> R4BlockKind? {
  if idx < 0 || idx >= self.blocks.length() {
    None
  } else {
    Some(self.blocks[idx])
  }
}

///|
fn R4Worksheet::math_formula_layout(
  self : R4Worksheet,
  opts : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
) -> @math_typeset.MathLayout {
  match self.math_service {
    Some(svc) =>
      svc.layout_latex(r4_latex_formula_sample(), opts, measure, 1L).layout
    None =>
      @math_typeset.math_engine_layout(
        @math_typeset.Latex(r4_latex_formula_sample()), opts, measure,
      )
  }
}
