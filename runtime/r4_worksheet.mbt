// R4.5 mixed virtualized worksheet + window runtime: text, editable editor,
// formula and interactive chart blocks share the virtual list, node pool,
// DisplayList/FrameSnapshot, graphics render/present and frame tracing paths.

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
  priv editor : R4EditorSession
  priv clipboard_mock : @system_services.MockSystemProvider
  priv clipboard : R4ClipboardAdapter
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
  priv mut zoom_level : Double
  priv editor_scroll_line : Int32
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
fn r4_worksheet_height(kind : R4BlockKind) -> Double {
  match kind {
    TextBlock => 58.0
    FormulaBlock => 76.0
    ChartBlock => 214.0
    EditorBlock => 132.0
  }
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
pub fn R4Worksheet::new(
  engine : @directwrite.TextEngine,
  width : Double,
  height : Double,
  block_count : Int32,
  chart_points : Int32,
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
  let mock = @system_services.MockSystemProvider::new()
  let adapter = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = adapter
  let editor = match
    R4EditorSession::new(
      "Cairn R4 worksheet editor\nsecond line of editable text\nthird line with 中文 and emoji\nfourth line for selection and undo",
      engine,
      clip_iface,
      16.0,
      120.0,
      width - 32.0,
      96,
    ) {
    Err(e) => return Err("worksheet editor: " + e)
    Ok(s) => s
  }
  Ok({
    view,
    blocks,
    heights,
    chart,
    math,
    editor,
    clipboard_mock: mock,
    clipboard: adapter,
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
    zoom_level: 1.0,
    editor_scroll_line: 0,
  })
}

///|
pub fn R4Worksheet::is_dirty(self : R4Worksheet) -> Bool {
  self.dirty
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
  self.view.jump_to_offset(offset)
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
  if code == 9 && !ctrl && !shift {
    self.editor_focused = !self.editor_focused
    self.editor.focus(self.editor_focused)
    self.dirty = true
    return
  }
  if self.editor_focused {
    ignore(self.editor.key(code, ctrl, shift, now_us))
  } else {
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
  self.dirty = true
}

///|
pub fn R4Worksheet::text_input(self : R4Worksheet, text : String, now_us : Int64) -> Unit {
  if self.editor_focused {
    ignore(self.editor.text_input(text, now_us))
  }
  self.dirty = true
}

///|
pub fn R4Worksheet::toggle_theme(self : R4Worksheet) -> Unit {
  self.dark = !self.dark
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
  match self.editor.set_viewport((width - 32.0).max(80.0), dpi, (132.0 - 16.0).max(40.0)) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.chart.set_viewport({
    x: 0.0,
    y: 0.0,
    w: (width - 32.0).max(80.0),
    h: 190.0,
  })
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
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.width, h: self.height }
  ops.push(@c.DrawOp::Fill(viewport, bg))
  ops.push(@c.DrawOp::PushClip(viewport))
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
        if rect.y + rect.h > 0.0 && rect.y < self.height {
          visible = visible + 1
          let bx = 12.0
          let by = rect.y + 4.0
          let bw = (self.width - 24.0).max(40.0)
          let bh = (rect.h - 8.0).max(10.0)
          let inner : @c.Rect = { x: bx, y: by, w: bw, h: bh }
          ops.push(@c.DrawOp::Fill(inner, panel))
          ops.push(@c.DrawOp::Line(bx, by + bh, bx + bw, by + bh, 1.0, muted))
          let kind = self.blocks[i]
          match kind {
            TextBlock => {
              let base_line = i * 3
              for l in 0..<3 {
                let text = "Paragraph \{i} line \{l}: Cairn R4 mixed worksheet content block \{base_line + l} scrolling with virtual reuse and theme tokens."
                let tr : @c.Rect = {
                  x: bx + 10.0,
                  y: by + 6.0 + l.to_double() * 18.0,
                  w: bw - 20.0,
                  h: 18.0,
                }
                ops.push(@c.DrawOp::Text(text, tr, 14.0, text_color))
              }
            }
            FormulaBlock => {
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
              let label : @c.Rect = { x: bx + 10.0, y: by + bh - 18.0, w: 120.0, h: 16.0 }
              ops.push(@c.DrawOp::Text("formula block \{i}", label, 12.0, muted))
            }
            ChartBlock => {
              let chart_ops = match self.chart.build(measure, 12.0) {
                Err(e) => return Err("worksheet chart: " + e)
                Ok(o) => o
              }
              ops.push(@c.DrawOp::PushOffset(bx + 8.0, by + 8.0))
              for op in chart_ops {
                ops.push(op)
              }
              ops.push(@c.DrawOp::PopOffset)
              let label : @c.Rect = { x: bx + 10.0, y: by + 4.0, w: 200.0, h: 14.0 }
              ops.push(@c.DrawOp::Text("chart block \{i} zoom=\{self.zoom_level}", label, 12.0, accent))
            }
            EditorBlock => {
              let line_count = self.editor.line_count().min(4)
              for l in 0..<line_count {
                let text = match self.editor.read_line((self.editor_scroll_line + l).min(line_count - 1)) {
                  Ok(t) => t
                  Err(_) => ""
                }
                let tr : @c.Rect = {
                  x: bx + 10.0,
                  y: by + 8.0 + l.to_double() * 20.0,
                  w: bw - 20.0,
                  h: 20.0,
                }
                ops.push(@c.DrawOp::Text(text, tr, 15.0, text_color))
              }
              let cur = self.editor.cursor_rect()
              let caret : @c.Rect = {
                x: bx + 10.0 + cur.x,
                y: by + 8.0 + cur.y,
                w: 2.0,
                h: cur.h.max(12.0),
              }
              ops.push(@c.DrawOp::Fill(caret, accent))
              let label : @c.Rect = { x: bx + 10.0, y: by + bh - 16.0, w: 220.0, h: 14.0 }
              let label_text = if self.editor_focused {
                "editor block \{i} (focused)"
              } else {
                "editor block \{i} (Tab to edit)"
              }
              ops.push(@c.DrawOp::Text(label_text, label, 12.0, muted))
            }
          }
        }
    }
    i = i + 1
  }
  ops.push(@c.DrawOp::PopClip)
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
  self.editor.dispose()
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
}

///|
pub fn R4WorksheetRuntime::create(
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  block_count : Int32,
  chart_points : Int32,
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
  let ws = match
    R4Worksheet::new(engine, win.width_dip(), win.height_dip(), block_count, chart_points) {
    Err(e) => {
      graphics.close()
      win.close()
      return Err(e)
    }
    Ok(w) => w
  }
  if ws.set_viewport(win.width_dip(), win.height_dip(), win.dpi()) is Err(e) {
    graphics.close()
    win.close()
    return Err(e)
  }
  let tracer = R4FrameTracer::new(true)
  ignore(tracer.enable_gpu_ring(force_warp))
  Ok({
    win,
    graphics,
    ws,
    tracer,
    seq: 0L,
    closed: false,
    input_seq: 0L,
    last_input_us: 0L,
    last_dpi: win.dpi(),
  })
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
  } else if self.win.dpi() != self.last_dpi {
    self.last_dpi = self.win.dpi()
    match self.ws.set_viewport(self.win.width_dip(), self.win.height_dip(), self.last_dpi) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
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
    match self.win.poll_event() {
      None => done = true
      Some(ev) => {
        let t0 = @tracing.qpc_now_us()
        match ev.kind {
          @c.EventKind::Wheel => {
            match self.ws.wheel(ev.delta, now_us) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
          }
          @c.EventKind::KeyDown => self.ws.key_event(ev.code, false, false, now_us)
          _ => ()
        }
        let t1 = @tracing.qpc_now_us()
        self.last_input_us = (t1 - t0).max(0L)
        self.input_seq = self.input_seq + 1L
        count = count + 1L
      }
    }
  }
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
  let residual = match self.ws.wheel(delta_notches, now_us) {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  let t1 = @tracing.qpc_now_us()
  self.last_input_us = (t1 - t0).max(0L)
  self.input_seq = self.input_seq + 1L
  Ok(residual)
}

///|
pub fn R4WorksheetRuntime::inject_key(
  self : R4WorksheetRuntime,
  code : Int32,
  now_us : Int64,
) -> Unit {
  let t0 = @tracing.qpc_now_us()
  self.ws.key_event(code, false, false, now_us)
  let t1 = @tracing.qpc_now_us()
  self.last_input_us = (t1 - t0).max(0L)
  self.input_seq = self.input_seq + 1L
}

///|
pub fn R4WorksheetRuntime::inject_text(
  self : R4WorksheetRuntime,
  text : String,
  now_us : Int64,
) -> Unit {
  self.ws.text_input(text, now_us)
  self.input_seq = self.input_seq + 1L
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
  match self.tracer.begin_frame(seq, self.input_seq, seq, now_us) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let t_layout0 = @tracing.qpc_now_us()
  match self.ws.layout_pass() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let t_layout1 = @tracing.qpc_now_us()
  let layout_us = (t_layout1 - t_layout0).max(0L)
  let t_draw0 = @tracing.qpc_now_us()
  let measure = self.graphics.as_measure()
  let frame = match self.ws.build_snapshot(seq, scale, measure, now_us) {
    Err(e) => return Err(e)
    Ok(f) => f
  }
  let t_draw1 = @tracing.qpc_now_us()
  let draw_us = (t_draw1 - t_draw0).max(0L)
  ignore(self.tracer.record_phase("input", 0L, self.last_input_us))
  ignore(self.tracer.record_phase("state", 0L, self.ws.last_state_us()))
  ignore(self.tracer.record_phase("layout", 0L, layout_us))
  ignore(self.tracer.record_phase("draw", 0L, draw_us))
  let stats = match self.graphics.render_and_present_detailed(frame, layout_us, sync_interval) {
    Err(err) => return Err("worksheet render/present: " + err.to_string())
    Ok(s) => s
  }
  let frame_end_us = @tracing.qpc_now_us()
  ignore(self.tracer.record_phase("draw", 0L, stats.paint_us))
  self.tracer.note_present(self.graphics.borrowed_swapchain_ptr(), seq, stats.present_us)
  self.tracer.note_queue(0L, 0L, 0L, 0L, 0L, 0L, 0L, 0L)
  ignore(self.tracer.finish_frame(frame_end_us))
  self.seq = seq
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
  self.tracer.close()
  self.ws.dispose()
  self.graphics.close()
  self.win.close()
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
  self.ws.toggle_theme()
  self.ws.toggle_theme()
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
