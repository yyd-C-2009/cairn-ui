// R4.3 manual showcase runtime: --math-test, --vector-test and
// --measure-chart-test. Reuses the production GraphicsStack (Direct2D
// Renderer + vector cache), VectorScene flattening, math typesetter, SVG
// importer/VectorView and chart adapter. No separate rendering path exists.

///|
#derive(Eq, Debug)
pub(all) enum R4ShowcaseMode {
  ShowcaseMath
  ShowcaseVector
  ShowcaseMeasureChart
}

///|
pub struct R4ShowcaseRuntime {
  priv win : @win32_window.Win32Window
  priv graphics : GraphicsStack
  priv mode : R4ShowcaseMode
  priv mut closed : Bool
  priv mut dirty : Bool
  priv mut last_dpi : Int32
  priv mut seq : Int64
  priv mut dark : Bool
  priv mut font_size : Double
  priv mut math_source : String
  priv mut math_last_layout_text : String
  priv mut show_baseline : Bool
  priv mut show_math_axis : Bool
  priv mut show_ink_bounds : Bool
  priv mut show_logical_bounds : Bool
  priv mut vector_view : @svg.VectorView
  priv vector_samples : Array[String]
  priv mut vector_sample_index : Int32
  priv mut vector_title : String
  priv mut vector_status : String
  priv chart_docs : Array[@chart_adapter.ChartDocument]
  priv mut chart_index : Int32
  priv mut chart_domain : @chart_adapter.ChartDomain?
  priv mut chart_show_residual : Bool
  priv chart_status : String
  priv mut system_bridge : R4SystemBridge?
  priv mut dragging : Bool
  priv mut drag_last_x : Double
  priv mut drag_last_y : Double
  priv mut last_click_us : Int64
  priv mut last_click_x : Double
  priv mut last_click_y : Double
  priv mut frames : Int64
  priv mut content_rect : @c.Rect
  priv mut status_text : String
  priv math_service : @mathjax.MathTypesetService
  priv mut math_editor : R4EditorSession?
  priv math_editor_error : String
  priv mut clipboard_status : String
  priv mut math_source_version : Int64
  priv mut math_last_good_layout : @math_typeset.MathLayout?
  priv mut math_last_good_source : String
  priv mut math_error_text : String
  priv mut math_preview_stale : Bool
  priv mut math_preview_ok : Bool
  priv mut math_scroll_y : Double
  priv mut math_selecting : Bool
  priv mut math_editor_rect : @c.Rect
  priv clipboard : R4ClipboardAdapter
  priv clipboard_mock : @system_services.MockSystemProvider?
}

///|
const SHOWCASE_MATH_MAX_SOURCE : Int32 = 4000

///|
fn showcase_math_samples() -> Array[String] {
  [
    "y=\\frac{x^2}{a_n}",
    "x_i^2+y_i^2=z^2",
    "\\frac{1}{1+\\frac{1}{x}}",
    "\\sqrt{x^2+y^2}",
    "\\sqrt[n]{x}",
    "\\sum_{i=1}^{n}i^2",
    "\\prod_{k=1}^{n}k",
    "\\int_0^\\infty e^{-x^2}\\,dx",
    "\\lim_{x\\to0}\\frac{\\sin x}{x}",
    "\\left(\\frac{x+1}{x-1}\\right)^2",
    "\\alpha+\\beta=\\gamma",
    "\\mathbf{A}\\mathbf{x}=\\mathbf{b}",
    "\\mathbb{R}^{n\\times n}",
    "\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}",
    "\\begin{cases}x^2&x\\geq0\\\\-x&x<0\\end{cases}",
    "\\begin{aligned}a&=b+c\\\\d&=e+f\\end{aligned}",
    "\\bar{x}=\\frac{1}{n}\\sum_{i=1}^{n}x_i",
    "u_A=\\sqrt{\\frac{\\sum_{i=1}^{n}(x_i-\\bar{x})^2}{n(n-1)}}",
    "u_c^2=\\sum_{i,j}\\frac{\\partial f}{\\partial x_i}\\frac{\\partial f}{\\partial x_j}\\operatorname{cov}(x_i,x_j)",
    "y=(1.234\\pm0.005)\\,\\mathrm{m}",
  ]
}

///|
fn showcase_vector_samples() -> Array[String] {
  [
    "<svg viewBox=\"0 0 400 280\">" +
    "<rect x=\"20\" y=\"20\" width=\"140\" height=\"90\" rx=\"14\" fill=\"#2563eb\" fill-opacity=\"0.85\"/>" +
    "<circle cx=\"300\" cy=\"70\" r=\"42\" fill=\"none\" stroke=\"#059669\" stroke-width=\"4\"/>" +
    "<path d=\"M30 240 C 90 140, 170 320, 230 220 S 330 140, 380 240\" fill=\"none\" stroke=\"#d97706\" stroke-width=\"3\" stroke-linecap=\"round\"/>" +
    "<polygon points=\"250,170 310,170 280,220\" fill=\"#7c3aed\"/>" +
    "</svg>",
    "<svg viewBox=\"0 0 400 280\">" +
    "<defs><clipPath id=\"clip\"><rect x=\"40\" y=\"40\" width=\"320\" height=\"200\" rx=\"20\"/></clipPath></defs>" +
    "<g clip-path=\"url(#clip)\">" +
    "<g transform=\"translate(200 140)\"><g transform=\"rotate(-12)\">" +
    "<path fill-rule=\"evenodd\" fill=\"#0ea5e9\" d=\"M-150 -90 H150 V90 H-150 Z M-60 -40 H60 V40 H-60 Z\"/>" +
    "<path d=\"M-180 -120 L180 120\" stroke=\"#f59e0b\" stroke-width=\"5\"/>" +
    "</g></g></g></svg>",
    "<svg viewBox=\"0 0 400 280\" color=\"#2563eb\">" +
    "<defs><path id=\"glyph\" d=\"M0 0 H22 V10 H0 Z\"/></defs>" +
    "<rect x=\"20\" y=\"20\" width=\"360\" height=\"240\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"/>" +
    "<use href=\"#glyph\" x=\"40\" y=\"60\" fill=\"currentColor\"/>" +
    "<use href=\"#glyph\" x=\"80\" y=\"60\" fill=\"currentColor\"/>" +
    "<use href=\"#glyph\" x=\"120\" y=\"60\" fill=\"#e11d48\"/>" +
    "<text x=\"200\" y=\"80\" font-size=\"26\" fill=\"currentColor\" font-family=\"Segoe UI\">Cairn</text>" +
    "<text x=\"40\" y=\"150\" font-size=\"18\" fill=\"#111827\">SVG defs/use + currentColor</text>" +
    "</svg>",
    "<svg viewBox=\"0 0 400 280\">" +
    "<path d=\"M20 240 L20 20 M20 240 L380 240\" fill=\"none\" stroke=\"#64748b\" stroke-width=\"1.5\"/>" +
    "<path d=\"M20 230 Q 70 40 120 230 T 220 230 T 320 230 T 380 230\" fill=\"none\" stroke=\"#2563eb\" stroke-width=\"2.5\" stroke-dasharray=\"8 4\"/>" +
    "<polyline points=\"40,200 80,140 120,110 160,150 200,210\" fill=\"none\" stroke=\"#059669\" stroke-width=\"3\"/>" +
    "</svg>",
  ]
}

///|
fn showcase_chart_paths() -> Array[String] {
  [
    "fixtures/measure_p_x2.json",
    "fixtures/measure_p_inv.json",
    "fixtures/measure_scatter_lin_fit.json",
    "fixtures/measure_scatter_err.json",
    "fixtures/measure_fit_nonlinear.json",
    "fixtures/measure_scatter_units.json",
    "fixtures/measure_scatter_missing.json",
    "fixtures/measure_p_multi.json",
  ]
}

///|
pub fn R4ShowcaseRuntime::create(
  mode : R4ShowcaseMode,
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
) -> Result[R4ShowcaseRuntime, String] {
  R4ShowcaseRuntime::create_with_options(
    mode, visible, title, width_dip, height_dip, force_warp, "mathjax",
  )
}

///|
pub fn R4ShowcaseRuntime::create_with_options(
  mode : R4ShowcaseMode,
  visible : Bool,
  title : String,
  width_dip : Double,
  height_dip : Double,
  force_warp : Bool,
  math_engine : String,
) -> Result[R4ShowcaseRuntime, String] {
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
    return Err("showcase window has non-positive client size")
  }
  let graphics = match GraphicsStack::create(win.hwnd(), w_px, h_px, force_warp) {
    Err(e) => {
      win.close()
      return Err(e)
    }
    Ok(g) => g
  }
  let (system_bridge, clipboard_mock, clipboard) = match
    R4SystemBridge::new(win.hwnd()) {
    Ok(b) => {
      let adapter = R4ClipboardAdapter::new(b.as_provider())
      (Some(b), None, adapter)
    }
    Err(_) => {
      let mock = @system_services.MockSystemProvider::new()
      let adapter = R4ClipboardAdapter::new(mock)
      (None, Some(mock), adapter)
    }
  }
  let prefer_jax = mode is ShowcaseMath && math_engine != "native"
  let math_service = @mathjax.MathTypesetService::create(prefer_jax)
  let initial_source = "y=\\frac{x^2}{a_n}"
  let mut math_editor : R4EditorSession? = None
  let mut math_editor_error = ""
  if mode is ShowcaseMath {
    let clip_iface : &@c.Clipboard = clipboard
    match
      R4EditorSession::new(
        initial_source,
        graphics.r4_text_engine(),
        clip_iface,
        15.0,
        120.0,
        (width_dip - 48.0).max(120.0) * 0.48,
        win.dpi(),
      ) {
      Ok(ed) => {
        ed.focus(true)
        ignore(ed.key(65, true, false, 0L))
        ignore(ed.key(39, false, false, 0L))
        match ed.open_ime_host("Cairn Math IME", 320.0, 200.0, true) {
          Ok(_) => ()
          Err(_) => ()
        }
        math_editor = Some(ed)
      }
      Err(e) => math_editor_error = e
    }
  }
  let vector_samples = showcase_vector_samples()
  let vector_view = match
    @svg.VectorView::from_svg(vector_samples[0], @svg.SvgLimits::default()) {
    Ok(v) => v
    Err(_) => @svg.VectorView::from_scene(
      @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0)),
    )
  }
  let chart_docs : Array[@chart_adapter.ChartDocument] = []
  let mut chart_error = ""
  for path in showcase_chart_paths() {
    match @chart_adapter.ChartDocument::from_file(path) {
      Ok(doc) => chart_docs.push(doc)
      Err(diags) => {
        if chart_error == "" {
          chart_error = "load " + path + " failed"
          for d in diags {
            chart_error = chart_error + " " + d.to_string()
          }
        }
      }
    }
  }
  let rt : R4ShowcaseRuntime = {
    win,
    graphics,
    mode,
    closed: false,
    dirty: true,
    last_dpi: win.dpi(),
    seq: 0L,
    dark: false,
    font_size: 16.0,
    math_source: "y=\\frac{x^2}{a_n}",
    math_last_layout_text: "",
    show_baseline: false,
    show_math_axis: false,
    show_ink_bounds: false,
    show_logical_bounds: false,
    vector_view,
    vector_samples,
    vector_sample_index: 0,
    vector_title: "Sample 1/4",
    vector_status: "Ctrl+wheel zoom, drag pan, double-click/R reset, N next, O open, E export",
    chart_docs,
    chart_index: 0,
    chart_domain: None,
    chart_show_residual: false,
    chart_status: if chart_error != "" {
      chart_error
    } else {
      "N next, G residual, Ctrl+wheel zoom, drag pan, double-click/R reset"
    },
    system_bridge,
    dragging: false,
    drag_last_x: 0.0,
    drag_last_y: 0.0,
    last_click_us: 0L,
    last_click_x: 0.0,
    last_click_y: 0.0,
    frames: 0L,
    content_rect: {
      x: 16.0,
      y: 48.0,
      w: (width_dip - 32.0).max(40.0),
      h: (height_dip - 86.0).max(40.0),
    },
    status_text: "",
    math_service,
    math_editor,
    math_editor_error,
    clipboard_status: if clipboard_mock is Some(_) { "System clipboard unavailable" } else { "" },
    math_source_version: 1L,
    math_last_good_layout: None,
    math_last_good_source: "",
    math_error_text: "",
    math_preview_stale: false,
    math_preview_ok: false,
    math_scroll_y: 0.0,
    math_selecting: false,
    math_editor_rect: {
      x: 22.0,
      y: (height_dip - 220.0).max(48.0),
      w: (width_dip - 44.0).max(40.0) * 0.48,
      h: 150.0,
    },
    clipboard,
    clipboard_mock,
  }
  if rt.chart_docs.length() > 0 {
    rt.chart_show_residual = rt.chart_docs[0].residuals is Some(_)
  }
  if mode is ShowcaseMath {
    let measure = rt.graphics.as_measure()
    rt.prewarm_math_cache(measure)
  }
  rt.update_content_rect(win.width_dip(), win.height_dip())
  Ok(rt)
}

///|
fn R4ShowcaseRuntime::update_content_rect(
  self : R4ShowcaseRuntime,
  width : Double,
  height : Double,
) -> Unit {
  self.content_rect = {
    x: 16.0,
    y: 48.0,
    w: (width - 32.0).max(40.0),
    h: (height - 86.0).max(40.0),
  }
  match self.mode {
    ShowcaseVector =>
      self.vector_view.set_viewport(
        self.content_rect.x, self.content_rect.y, self.content_rect.w,
        self.content_rect.h,
      )
    _ => ()
  }
}

///|
pub fn R4ShowcaseRuntime::window_width_px(self : R4ShowcaseRuntime) -> Int32 {
  self.win.width_px()
}

///|
pub fn R4ShowcaseRuntime::window_height_px(self : R4ShowcaseRuntime) -> Int32 {
  self.win.height_px()
}

///|
pub fn R4ShowcaseRuntime::is_warp(self : R4ShowcaseRuntime) -> Bool {
  self.graphics.is_warp()
}

///|
pub fn R4ShowcaseRuntime::device_info(self : R4ShowcaseRuntime) -> @dxgi_device.DeviceInfo {
  self.graphics.device_info()
}

///|
pub fn R4ShowcaseRuntime::should_close(self : R4ShowcaseRuntime) -> Bool {
  self.closed || self.win.should_close()
}

///|
pub fn R4ShowcaseRuntime::request_close(self : R4ShowcaseRuntime) -> Unit {
  if !self.closed {
    self.win.request_close()
  }
}

///|
pub fn R4ShowcaseRuntime::wait_for_message(self : R4ShowcaseRuntime) -> Unit {
  if !self.closed {
    self.win.wait_for_message()
  }
}

///|
pub fn R4ShowcaseRuntime::close(self : R4ShowcaseRuntime) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  match self.math_editor {
    Some(ed) => ed.dispose()
    None => ()
  }
  self.math_editor = None
  self.math_service.close()
  match self.system_bridge {
    Some(b) => b.release()
    None => ()
  }
  self.system_bridge = None
  self.graphics.close()
  self.win.close()
}

///|
pub fn R4ShowcaseRuntime::frames_rendered(self : R4ShowcaseRuntime) -> Int64 {
  self.frames
}

///|
pub fn R4ShowcaseRuntime::status_line(self : R4ShowcaseRuntime) -> String {
  self.status_text
}

///|
pub fn R4ShowcaseRuntime::engine_status_line(
  self : R4ShowcaseRuntime,
) -> String {
  self.math_service.engine_status_line()
}

///|
fn showcase_theme(dark : Bool) -> @vg.VectorThemeColors {
  if dark {
    @vg.VectorThemeColors::dark()
  } else {
    @vg.VectorThemeColors::light()
  }
}

///|
fn showcase_panel_color(dark : Bool) -> UInt32 {
  if dark {
    0xFF1A2028U
  } else {
    0xFFFFFFFFU
  }
}

///|
fn showcase_bg_color(dark : Bool) -> UInt32 {
  if dark {
    0xFF101418U
  } else {
    0xFFF7F9FBU
  }
}

///|
fn showcase_text_color(dark : Bool) -> UInt32 {
  if dark {
    0xFFE6EDF3U
  } else {
    0xFF1F2937U
  }
}

///|
fn showcase_muted_color(dark : Bool) -> UInt32 {
  if dark {
    0xFF9AA7B8U
  } else {
    0xFF556070U
  }
}

///|
fn showcase_accent_color(dark : Bool) -> UInt32 {
  if dark {
    0xFF5B9DFFU
  } else {
    0xFF2563EBU
  }
}

///|
fn showcase_fill_rect(
  scene : @vg.VectorScene,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  brush : @vg.VectorBrush,
) -> Unit {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  scene.add_shape(
    p, @vg.VectorStyle::fill_only(brush), @vg.VectorTransform::identity(),
  )
}

///|
fn showcase_stroke_rect(
  scene : @vg.VectorScene,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  brush : @vg.VectorBrush,
  width : Double,
) -> Unit {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  scene.add_shape(
    p, @vg.VectorStyle::stroke_only(brush, width),
    @vg.VectorTransform::identity(),
  )
}

///|
fn showcase_line(
  scene : @vg.VectorScene,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  brush : @vg.VectorBrush,
  width : Double,
) -> Unit {
  let p = @vg.VectorPath::new()
  p.move_to(x1, y1)
  p.line_to(x2, y2)
  scene.add_shape(
    p, @vg.VectorStyle::stroke_only(brush, width),
    @vg.VectorTransform::identity(),
  )
}

///|
fn showcase_add_math_layout(
  scene : @vg.VectorScene,
  layout : @math_typeset.MathLayout,
  x : Double,
  y_top : Double,
  debug_baseline : Bool,
  debug_axis : Bool,
  debug_ink : Bool,
  debug_logical : Bool,
) -> Unit {
  let items : Array[@vg.VectorItem] = []
  for it in layout.vector_scene.items {
    items.push(it)
  }
  scene.add(
    @vg.VectorItem::Group(
      items,
      @vg.VectorTransform::translate(x, y_top),
      None,
    ),
  )
  if debug_baseline {
    showcase_line(
      scene, x, y_top + layout.baseline, x + layout.width,
      y_top + layout.baseline, @vg.ExplicitColor(0xFF16A34AU), 1.0,
    )
  }
  if debug_axis {
    showcase_line(
      scene, x, y_top + layout.math_axis, x + layout.width,
      y_top + layout.math_axis, @vg.ExplicitColor(0xFFDC2626U), 1.0,
    )
  }
  if debug_ink && !layout.ink_bounds.is_empty() {
    showcase_stroke_rect(
      scene, x + layout.ink_bounds.x, y_top + layout.ink_bounds.y,
      layout.ink_bounds.w, layout.ink_bounds.h,
      @vg.ExplicitColor(0xFF7C3AEDU), 1.0,
    )
  }
  if debug_logical && !layout.logical_bounds.is_empty() {
    showcase_stroke_rect(
      scene, x + layout.logical_bounds.x, y_top + layout.logical_bounds.y,
      layout.logical_bounds.w, layout.logical_bounds.h,
      @vg.ExplicitColor(0xFF0891B2U), 1.0,
    )
  }
}

///|
fn showcase_build_math_scene_legacy(
  self : R4ShowcaseRuntime,
  measure : &@c.Measure,
) -> @vg.VectorScene {
  let cr = self.content_rect
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(0.0, 0.0, cr.x * 2.0 + cr.w, cr.y + cr.h + 16.0),
  )
  let fs = self.font_size
  let margin = 10.0
  let text_before = "Normal text + inline math: "
  let inline_src = "x_i^2 + y_i^2 = z^2"
  let t_metrics = measure.measure(
    text_before, fs,
    fs * (text_before.length().to_double() * 2.0 + 4.0),
  )
  let inline_opts = {
    ..@math_typeset.MathRenderOptions::default(false),
    font_size_dip: fs,
    color: @vg.ThemeForeground,
  }
  let inline_layout = @math_typeset.math_engine_layout(
    @math_typeset.Latex(inline_src), inline_opts, measure,
  )
  let line_ascent = t_metrics.baseline.max(inline_layout.ascent).max(fs * 0.8)
  let line_descent = (t_metrics.height - t_metrics.baseline)
    .max(inline_layout.descent)
    .max(fs * 0.2)
  let baseline_y = cr.y + line_ascent + 2.0
  let vt = @vg.VectorText::new(text_before, cr.x + margin, baseline_y, fs)
  scene.add_text(vt, @vg.ThemeForeground, @vg.VectorTransform::identity())
  let math_x = cr.x + margin + t_metrics.width
  showcase_add_math_layout(
    scene, inline_layout, math_x, baseline_y - inline_layout.baseline,
    self.show_baseline, self.show_math_axis, self.show_ink_bounds,
    self.show_logical_bounds,
  )
  let tail_x = math_x + inline_layout.width + fs * 0.35
  let tail = @vg.VectorText::new(" (baseline aligned)", tail_x, baseline_y, fs * 0.85)
  scene.add_text(
    { ..tail, italic: true }, @vg.ThemeSecondary,
    @vg.VectorTransform::identity(),
  )
  if self.show_baseline {
    showcase_line(
      scene, cr.x + 4.0, baseline_y, cr.x + cr.w - 4.0, baseline_y,
      @vg.ExplicitColor(0x8016A34AU), 1.0,
    )
  }
  let line_bottom = baseline_y + line_descent + 14.0
  let col_w = ((cr.w - margin * 3.0) / 2.0).max(80.0)
  let samples = showcase_math_samples()
  let col0_x = cr.x + margin
  let col1_x = cr.x + margin * 2.0 + col_w
  let col0_ys : Array[Double] = []
  let col1_ys : Array[Double] = []
  for i, src in samples {
    let col = i % 2
    let base_x = if col == 0 {
      col0_x
    } else {
      col1_x
    }
    let base_y = if col == 0 {
      match col0_ys.last() {
        Some(v) => v
        None => line_bottom
      }
    } else {
      match col1_ys.last() {
        Some(v) => v
        None => line_bottom
      }
    }
    let opts = {
      ..@math_typeset.MathRenderOptions::default(true),
      font_size_dip: fs,
      color: @vg.ThemeForeground,
    }.with_width(col_w)
    let layout = @math_typeset.math_engine_layout(
      @math_typeset.Latex(src), opts, measure,
    )
    if !layout.has_errors() && layout.width > 0.0 {
      showcase_add_math_layout(
        scene, layout, base_x, base_y, self.show_baseline,
        self.show_math_axis, self.show_ink_bounds, self.show_logical_bounds,
      )
      let next_y = base_y + layout.height + 12.0
      if col == 0 {
        col0_ys.push(next_y)
      } else {
        col1_ys.push(next_y)
      }
    } else {
      let err = @vg.VectorText::new(
        "error: " + layout.diagnostics_line(), base_x, base_y + fs, fs * 0.8,
      )
      scene.add_text(
        err, @vg.ThemeSecondary, @vg.VectorTransform::identity(),
      )
      let next_y = base_y + fs * 1.6 + 8.0
      if col == 0 {
        col0_ys.push(next_y)
      } else {
        col1_ys.push(next_y)
      }
    }
  }
  let columns_bottom = match (col0_ys.last(), col1_ys.last()) {
    (Some(a), Some(b)) => a.max(b)
    (Some(a), None) => a
    (None, Some(b)) => b
    _ => line_bottom
  }
  let editor_h = 96.0
  let editor_y = (cr.y + cr.h - editor_h).max(columns_bottom + 4.0)
  showcase_fill_rect(
    scene, cr.x + 6.0, editor_y, cr.w - 12.0, editor_h,
    @vg.ExplicitColor(showcase_panel_color(self.dark)),
  )
  showcase_stroke_rect(
    scene, cr.x + 6.0, editor_y, cr.w - 12.0, editor_h,
    @vg.ThemeSecondary, 1.0,
  )
  let label = @vg.VectorText::new(
    "Editable LaTeX source (type, Backspace, T theme, -/= font, B/A/I/L debug):",
    cr.x + 14.0, editor_y + 18.0, 12.0,
  )
  scene.add_text(label, @vg.ThemeSecondary, @vg.VectorTransform::identity())
  let src_text = if self.math_source.length() == 0 {
    "<empty>"
  } else {
    self.math_source
  }
  let src_vt = @vg.VectorText::new(src_text, cr.x + 14.0, editor_y + 44.0, 15.0)
  scene.add_text(
    { ..src_vt, font_family: "Consolas" }, @vg.ThemeForeground,
    @vg.VectorTransform::identity(),
  )
  let state = @math_typeset.MathBlockState::new(self.math_source)
  let opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 16.0,
    color: @vg.ThemeForeground,
  }.with_width((cr.w * 0.45).max(80.0))
  let preview = state.update(opts, measure)
  let preview_x = cr.x + cr.w * 0.52
  showcase_line(
    scene, preview_x - 8.0, editor_y + 8.0, preview_x - 8.0,
    editor_y + editor_h - 8.0, @vg.ThemeSecondary, 1.0,
  )
  match preview {
    Ok(layout) => {
      showcase_add_math_layout(
        scene, layout, preview_x, editor_y + 24.0, self.show_baseline,
        self.show_math_axis, self.show_ink_bounds, self.show_logical_bounds,
      )
      self.math_last_layout_text = "ok"
    }
    Err(diags) => {
      let msg = @vg.VectorText::new(
        "error: " + @math_typeset.math_diagnostics_to_string(diags),
        preview_x, editor_y + 30.0, 12.0,
      )
      scene.add_text(
        msg, @vg.ExplicitColor(0xFFDC2626U), @vg.VectorTransform::identity(),
      )
      self.math_last_layout_text = "error"
    }
  }
  let theme_name = if self.dark {
    "dark"
  } else {
    "light"
  }
  self.status_text = "MATH_TEST theme=\{theme_name} font=\{self.font_size} " +
    "source_len=\{self.math_source.length()} preview=\{self.math_last_layout_text} " +
    "debug[B=\{self.show_baseline} A=\{self.show_math_axis} I=\{self.show_ink_bounds} L=\{self.show_logical_bounds}]"
  scene
}

///|
fn showcase_rect_path_vg(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  p
}

///|
fn showcase_build_vector_scene(
  self : R4ShowcaseRuntime,
) -> @vg.VectorScene {
  self.vector_view.set_viewport(
    self.content_rect.x, self.content_rect.y, self.content_rect.w,
    self.content_rect.h,
  )
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(
      0.0, 0.0, self.content_rect.x * 2.0 + self.content_rect.w,
      self.content_rect.y + self.content_rect.h + 16.0,
    ),
  )
  let items : Array[@vg.VectorItem] = []
  for it in self.vector_view.scene.items {
    items.push(it)
  }
  scene.add(
    @vg.VectorItem::Group(
      items,
      self.vector_view.transform(),
      Some(
        @vg.VectorClip::new(
          showcase_rect_path_vg(
            self.content_rect.x, self.content_rect.y, self.content_rect.w,
            self.content_rect.h,
          ),
          @vg.NonZero,
        ),
      ),
    ),
  )
  showcase_stroke_rect(
    scene, self.content_rect.x, self.content_rect.y, self.content_rect.w,
    self.content_rect.h, @vg.ThemeSecondary, 1.0,
  )
  self.status_text = "VECTOR_TEST \{self.vector_title} zoom=\{self.vector_view.zoom} " +
    "pan=(\{self.vector_view.pan_x},\{self.vector_view.pan_y}) \{self.vector_status}"
  scene
}

///|
fn showcase_load_vector_sample(self : R4ShowcaseRuntime, index : Int32) -> Unit {
  let n = self.vector_samples.length()
  if n == 0 {
    return
  }
  let idx = ((index % n) + n) % n
  self.vector_sample_index = idx
  match
    @svg.VectorView::from_svg(
      self.vector_samples[idx], @svg.SvgLimits::default(),
    ) {
    Ok(v) => {
      self.vector_view = v
      self.vector_title = "Sample \{idx + 1}/\{n}"
      self.vector_status = "loaded sample"
    }
    Err(diags) => {
      self.vector_status = "parse error: " + showcase_svg_diags_line(diags)
    }
  }
  self.dirty = true
}

///|
fn showcase_build_chart_scene(
  self : R4ShowcaseRuntime,
  measure : &@c.Measure,
) -> @vg.VectorScene {
  let cr = self.content_rect
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(
      0.0, 0.0, cr.x * 2.0 + cr.w, cr.y + cr.h + 16.0,
    ),
  )
  if self.chart_docs.length() == 0 {
    self.status_text = "MEASURE_CHART_TEST \{self.chart_status}"
    return scene
  }
  let idx = ((self.chart_index % self.chart_docs.length()) +
    self.chart_docs.length()) % self.chart_docs.length()
  let doc = self.chart_docs[idx]
  let theme = showcase_theme(self.dark)
  let x_tex = match idx {
    0 => "$t$"
    1 => "$t$"
    2 => "$t$"
    3 => "$i$"
    4 => "$t$"
    5 => "$i$"
    6 => "$t$"
    _ => "$t$"
  }
  let y_tex = match idx {
    0 => "$y=t^2$"
    1 => "$y=1/t$"
    2 => "$y$"
    3 => "$y$"
    4 => "$F(t)$"
    5 => "$d$"
    6 => "$y$"
    _ => "$y$"
  }
  let opts = {
    ..@chart_adapter.ChartSceneOptions::default(),
    width: cr.w,
    height: cr.h,
    theme,
    show_residual: self.chart_show_residual,
    domain_override: self.chart_domain,
    x_label_tex: Some(x_tex),
    y_label_tex: Some(y_tex),
  }
  match doc.build_scene(opts, measure) {
    Err(e) => {
      self.status_text = "MEASURE_CHART_TEST build failed: " + e
      return scene
    }
    Ok(result) => {
      let items : Array[@vg.VectorItem] = []
      for it in result.scene.items {
        items.push(it)
      }
      scene.add(
        @vg.VectorItem::Group(
          items,
          @vg.VectorTransform::translate(cr.x, cr.y),
          Some(
            @vg.VectorClip::new(
              showcase_rect_path_vg(cr.x, cr.y, cr.w, cr.h),
              @vg.NonZero,
            ),
          ),
        ),
      )
      showcase_stroke_rect(
        scene, cr.x, cr.y, cr.w, cr.h, @vg.ThemeSecondary, 1.0,
      )
      let dom = match self.chart_domain {
        Some(d) => d
        None => doc.resolved_domain()
      }
      let residual_on = if self.chart_show_residual {
        "on"
      } else {
        "off"
      }
      self.status_text = "MEASURE_CHART_TEST index=\{idx + 1}/\{self.chart_docs.length()} " +
        "\{doc.id} kind=\{doc.chart_kind} series=\{result.stats.series_count} " +
        "segments=\{result.stats.drawn_segments} points=\{result.stats.drawn_points} " +
        "scatter=\{result.stats.scatter_points} " +
        "bars=\{result.stats.error_bar_count} residual=\{result.stats.residual_points} " +
        "math_labels=\{result.stats.math_label_count} " +
        "domain=x[\{dom.xmin},\{dom.xmax}] y[\{dom.ymin},\{dom.ymax}] " +
        "residual_panel=\{residual_on} \{self.chart_status}"
    }
  }
  scene
}

///|
fn R4ShowcaseRuntime::build_scene(self : R4ShowcaseRuntime) -> @vg.VectorScene {
  let measure = self.graphics.as_measure()
  match self.mode {
    ShowcaseMath => showcase_build_math_scene(self, measure)
    ShowcaseVector => showcase_build_vector_scene(self)
    ShowcaseMeasureChart => showcase_build_chart_scene(self, measure)
  }
}

///|
fn showcase_frame(
  self : R4ShowcaseRuntime,
  seq : Int64,
  scale : Double,
  width : Double,
  height : Double,
) -> @c.FrameSnapshot {
  let bg = showcase_bg_color(self.dark)
  let panel = showcase_panel_color(self.dark)
  let text_color = showcase_text_color(self.dark)
  let muted = showcase_muted_color(self.dark)
  let accent = showcase_accent_color(self.dark)
  let ops : Array[@c.DrawOp] = []
  let full : @c.Rect = { x: 0.0, y: 0.0, w: width, h: height }
  ops.push(@c.DrawOp::Fill(full, bg))
  let header : @c.Rect = { x: 0.0, y: 0.0, w: width, h: 40.0 }
  ops.push(@c.DrawOp::Fill(header, panel))
  ops.push(@c.DrawOp::Line(0.0, 40.0, width, 40.0, 1.0, muted))
  let title = match self.mode {
    ShowcaseMath =>
      "Cairn Math Test    |    Ctrl+T theme    Ctrl+- / Ctrl+= font size    Ctrl+0 reset size"
    ShowcaseVector =>
      "Cairn R4.3 Vector Test (SVG -> VectorScene -> Direct2D). N next, O open, E export, R reset, Ctrl+wheel zoom, drag pan, double-click reset"
    ShowcaseMeasureChart =>
      "Cairn R4.3 Measure Chart Test (Cairn-Measure JSON -> ChartDocument -> VectorScene). N next, G residual, R reset, Ctrl+wheel zoom, drag pan"
  }
  ops.push(
    @c.DrawOp::Text(
      title, { x: 12.0, y: 11.0, w: width - 24.0, h: 20.0 }, 13.0,
      text_color,
    ),
  )
  let footer : @c.Rect = { x: 0.0, y: height - 26.0, w: width, h: 26.0 }
  ops.push(@c.DrawOp::Fill(footer, panel))
  ops.push(@c.DrawOp::Line(0.0, height - 26.0, width, height - 26.0, 1.0, muted))
  ops.push(
    @c.DrawOp::Text(
      self.status_text, { x: 10.0, y: height - 21.0, w: width - 20.0, h: 18.0 },
      11.0, accent,
    ),
  )
  { seq, scale, commands: { items: ops }, damage: { rects: [full] } }
}

///|
pub fn R4ShowcaseRuntime::render_frame(
  self : R4ShowcaseRuntime,
  now_us : Int64,
  sync_interval : Int32,
) -> Result[Bool, String] {
  if self.mode is ShowcaseMath && !self.closed {
    if self.math_service.pump_async() > 0L {
      self.dirty = true
    }
  }
  if self.closed {
    return Ok(false)
  }
  let changes = frame_changes(self.win, self.graphics, self.last_dpi, self.dirty)
  if !changes.redraw {
    return Ok(false)
  }
  if changes.resize {
    let (w_px, h_px) = self.win.size_px()
    match self.graphics.resize(w_px, h_px) {
      Err(e) => return Err("showcase resize: " + e)
      Ok(_) => ()
    }
  }
  if changes.reflow {
    self.last_dpi = self.win.dpi()
    self.update_content_rect(self.win.width_dip(), self.win.height_dip())
  }
  let seq = self.seq + 1L
  let scale = self.win.scale()
  let width = self.win.width_dip()
  let height = self.win.height_dip()
  let scene = self.build_scene()
  let frame = showcase_frame(self, seq, scale, width, height)
  let theme = showcase_theme(self.dark)
  let flat = scene.flatten(theme)
  let requests = [
    @vg.VectorDrawRequest::new(
      flat,
      @vg.VectorTransform::identity(),
      Some(
        @vg.VectorBounds::from_rect(
          0.0, 40.0, width, (height - 66.0).max(1.0),
        ),
      ),
    ),
  ]
  let _ = now_us
  match
    self.graphics.render_to_backbuffer_with_vectors_detailed(
      frame, requests, 0L,
    ) {
    Err(err) => return Err("showcase render: " + err.to_string())
    Ok(_) => ()
  }
  match self.graphics.present_detailed(sync_interval) {
    Err(err) => return Err("showcase present: " + err.to_string())
    Ok(_) => ()
  }
  self.seq = seq
  self.frames = self.frames + 1L
  self.dirty = false
  Ok(true)
}

///|
fn R4ShowcaseRuntime::math_input_char(
  self : R4ShowcaseRuntime,
  text : String,
) -> Unit {
  self.math_input_editor_text(text)
}

///|
fn R4ShowcaseRuntime::math_backspace(self : R4ShowcaseRuntime) -> Unit {
  if !(self.mode is ShowcaseMath) {
    return
  }
  match self.math_editor {
    Some(ed) => {
      let out = ed.key(8, false, false, @task_queue.monotonic_time_us())
      if out.changed {
        self.sync_math_source()
      }
      self.dirty = true
    }
    None =>
      if self.math_source.length() > 0 {
        let n = self.math_source.length()
        self.math_source = self.math_source[:n - 1].to_string()
        self.math_source_version = self.math_source_version + 1L
        self.dirty = true
      }
  }
}

///|
fn R4ShowcaseRuntime::zoom_content_at(
  self : R4ShowcaseRuntime,
  factor : Double,
  x : Double,
  y : Double,
) -> Unit {
  match self.mode {
    ShowcaseMath => ()
    ShowcaseVector => {
      self.vector_view.zoom_at(factor, x, y)
      self.dirty = true
    }
    ShowcaseMeasureChart => {
      if self.chart_docs.length() == 0 {
        return
      }
      let doc = self.chart_docs[self.chart_index % self.chart_docs.length()]
      let base = match self.chart_domain {
        Some(d) => d
        None => doc.resolved_domain()
      }
      let cr = self.content_rect
      let opts = {
        ..@chart_adapter.ChartSceneOptions::default(),
        width: cr.w,
        height: cr.h,
        theme: showcase_theme(self.dark),
        domain_override: None,
      }
      let measure = self.graphics.as_measure()
      match doc.build_scene(opts, measure) {
        Err(_) => ()
        Ok(result) => {
          let lx = x - cr.x
          let ly = y - cr.y
          let (ax, ay) = result.screen_to_data(lx, ly)
          let new_xspan = (base.xmax - base.xmin) / factor
          let new_yspan = (base.ymax - base.ymin) / factor
          let plot_w = (cr.w - 64.0 - 22.0).max(10.0)
          let plot_h = (cr.h - 34.0 - 48.0).max(10.0)
          let tx = ((lx - 64.0) / plot_w).max(0.0).min(1.0)
          let ty = ((34.0 + plot_h - ly) / plot_h).max(0.0).min(1.0)
          let xmin = ax - tx * new_xspan
          let ymin = ay - ty * new_yspan
          self.chart_domain = Some({
            xmin,
            xmax: xmin + new_xspan,
            ymin,
            ymax: ymin + new_yspan,
          })
          self.dirty = true
        }
      }
    }
  }
}

///|
fn R4ShowcaseRuntime::pan_content(
  self : R4ShowcaseRuntime,
  dx : Double,
  dy : Double,
) -> Unit {
  match self.mode {
    ShowcaseMath => ()
    ShowcaseVector => {
      self.vector_view.pan(dx, dy)
      self.dirty = true
    }
    ShowcaseMeasureChart => {
      if self.chart_docs.length() == 0 {
        return
      }
      let doc = self.chart_docs[self.chart_index % self.chart_docs.length()]
      let base = match self.chart_domain {
        Some(d) => d
        None => doc.resolved_domain()
      }
      let cr = self.content_rect
      let span_x = base.xmax - base.xmin
      let span_y = base.ymax - base.ymin
      let plot_w = (cr.w - 64.0 - 22.0).max(10.0)
      let plot_h = (cr.h - 34.0 - 48.0).max(10.0)
      let ddx = dx * span_x / plot_w
      let ddy = dy * span_y / plot_h
      self.chart_domain = Some({
        xmin: base.xmin - ddx,
        xmax: base.xmax - ddx,
        ymin: base.ymin + ddy,
        ymax: base.ymax + ddy,
      })
      self.dirty = true
    }
  }
}

///|
fn R4ShowcaseRuntime::reset_content(self : R4ShowcaseRuntime) -> Unit {
  match self.mode {
    ShowcaseMath => {
      self.set_math_source("y=\\frac{x^2}{a_n}")
      self.dirty = true
    }
    ShowcaseVector => {
      self.vector_view.reset_view()
      self.dirty = true
    }
    ShowcaseMeasureChart => {
      self.chart_domain = None
      self.dirty = true
    }
  }
}

///|
fn showcase_svg_diags_line(diags : Array[@svg.SvgDiagnostic]) -> String {
  let sb = StringBuilder()
  for i, d in diags {
    if i > 0 {
      sb.write_string("; ")
    }
    sb.write_string(d.to_string())
  }
  sb.to_string()
}

///|
fn R4ShowcaseRuntime::open_vector_file(self : R4ShowcaseRuntime) -> Unit {
  match self.system_bridge {
    None => self.vector_status = "no system dialog available"
    Some(bridge) => {
      let req : @system_services.FileDialogRequest = {
        title: "Open SVG",
        filters: ["*.svg"],
        multiple: false,
      }
      match bridge.open_files(req) {
        Err(e) => self.vector_status = "open failed: " + e
        Ok(res) =>
          if res.cancelled || res.paths.length() == 0 {
            self.vector_status = "open cancelled"
          } else {
            let path = res.paths[0]
            match @svg.VectorView::from_file(path, @svg.SvgLimits::default()) {
              Err(diags) => {
                self.vector_status = "SVG error: " + showcase_svg_diags_line(diags)
              }
              Ok(v) => {
                self.vector_view = v
                self.vector_title = path
                self.vector_status = "opened " + path
              }
            }
          }
      }
    }
  }
  self.dirty = true
}

///|
fn R4ShowcaseRuntime::export_vector_svg(self : R4ShowcaseRuntime) -> Unit {
  match self.system_bridge {
    None => self.vector_status = "no system dialog available"
    Some(bridge) =>
      match bridge.save_file("Export SVG") {
        Err(e) => self.vector_status = "export failed: " + e
        Ok(res) =>
          if res.cancelled || res.paths.length() == 0 {
            self.vector_status = "export cancelled"
          } else {
            let path = res.paths[0]
            let svg = self.vector_view.to_svg(@vg.VectorSvgOptions::default())
            match r4_write_document_file(path, svg, false, false) {
              Ok(_) => self.vector_status = "exported " + path
              Err(e) => self.vector_status = "export failed: " + e
            }
          }
      }
  }
  self.dirty = true
}

///|
fn R4ShowcaseRuntime::cycle_chart(self : R4ShowcaseRuntime, delta : Int32) -> Unit {
  if self.chart_docs.length() == 0 {
    return
  }
  let n = self.chart_docs.length()
  self.chart_index = ((self.chart_index + delta) % n + n) % n
  self.chart_domain = None
  self.chart_show_residual = self.chart_docs[self.chart_index].residuals is Some(_)
  self.dirty = true
}

///|
fn R4ShowcaseRuntime::handle_key(
  self : R4ShowcaseRuntime,
  code : Int32,
  ctrl : Bool,
  now_us : Int64,
) -> Unit {
  ignore(ctrl)
  ignore(now_us)
  match code {
    84 => {
      self.dark = !self.dark
      self.dirty = true
    }
    8 =>
      if self.mode is ShowcaseMath {
        self.math_backspace()
      }
    189 => {
      self.font_size = (self.font_size - 2.0).max(8.0)
      self.dirty = true
    }
    187 => {
      self.font_size = (self.font_size + 2.0).min(48.0)
      self.dirty = true
    }
    66 =>
      if self.mode is ShowcaseMath {
        self.show_baseline = !self.show_baseline
        self.dirty = true
      }
    65 =>
      if self.mode is ShowcaseMath {
        self.show_math_axis = !self.show_math_axis
        self.dirty = true
      }
    73 =>
      if self.mode is ShowcaseMath {
        self.show_ink_bounds = !self.show_ink_bounds
        self.dirty = true
      }
    76 =>
      if self.mode is ShowcaseMath {
        self.show_logical_bounds = !self.show_logical_bounds
        self.dirty = true
      }
    78 => match self.mode {
      ShowcaseVector =>
        showcase_load_vector_sample(self, self.vector_sample_index + 1)
      ShowcaseMeasureChart => self.cycle_chart(1)
      _ => ()
    }
    80 => match self.mode {
      ShowcaseVector =>
        showcase_load_vector_sample(self, self.vector_sample_index - 1)
      ShowcaseMeasureChart => self.cycle_chart(-1)
      _ => ()
    }
    79 =>
      if self.mode is ShowcaseVector {
        self.open_vector_file()
      }
    69 =>
      if self.mode is ShowcaseVector {
        self.export_vector_svg()
      }
    82 => self.reset_content()
    71 =>
      if self.mode is ShowcaseMeasureChart {
        self.chart_show_residual = !self.chart_show_residual
        self.dirty = true
      }
    _ => ()
  }
}

///|
fn R4ShowcaseRuntime::dispatch_message(
  self : R4ShowcaseRuntime,
  msg : @win32_window.Win32InputMessage,
  now_us : Int64,
) -> Unit {
  match msg.kind {
    0 => {
      if self.math_pointer_move(msg.x_dip(), msg.y_dip()) {
        return
      }
      if self.dragging {
        let dx = msg.x_dip() - self.drag_last_x
        let dy = msg.y_dip() - self.drag_last_y
        self.drag_last_x = msg.x_dip()
        self.drag_last_y = msg.y_dip()
        self.pan_content(dx, dy)
      }
    }
    1 =>
      if msg.code == 1 {
        if self.math_pointer_down(msg.x_dip(), msg.y_dip()) {
          return
        }
        self.dragging = true
        self.drag_last_x = msg.x_dip()
        self.drag_last_y = msg.y_dip()
      }
    2 =>
      if msg.code == 1 {
        if self.math_pointer_up(msg.x_dip(), msg.y_dip()) {
          return
        }
        self.dragging = false
        if !(self.mode is ShowcaseMath) &&
          now_us - self.last_click_us <= 350_000L &&
          (msg.x_dip() - self.last_click_x).abs() < 6.0 &&
          (msg.y_dip() - self.last_click_y).abs() < 6.0 {
          self.reset_content()
          self.last_click_us = 0L
        } else {
          self.last_click_us = now_us
          self.last_click_x = msg.x_dip()
          self.last_click_y = msg.y_dip()
        }
      }
    3 => {
      let notches = @win32_window.wheel_delta_notches(msg.delta_raw)
      if self.mode is ShowcaseMath {
        if notches != 0.0 {
          self.math_scroll_y = (self.math_scroll_y - notches * 64.0).max(0.0)
          self.dirty = true
        }
      } else if msg.ctrl() && notches != 0.0 {
        let factor = if notches > 0.0 {
          1.15
        } else {
          1.0 / 1.15
        }
        self.zoom_content_at(factor, msg.x_dip(), msg.y_dip())
      }
    }
    4 =>
      if self.mode is ShowcaseMath {
        ignore(
          self.math_editor_key(
            msg.code, msg.ctrl(), msg.shift(), msg.alt(), now_us,
          ),
        )
      } else {
        self.handle_key(msg.code, msg.ctrl(), now_us)
      }
    8 => {
      let code = msg.utf16
      if self.mode is ShowcaseMath {
        if code >= 0x20 && code != 0x7F {
          match code.to_char() {
            Some(ch) => self.math_input_char(ch.to_string())
            None => ()
          }
        }
      }
    }
    _ => ()
  }
}

///|
pub fn R4ShowcaseRuntime::pump_and_dispatch(
  self : R4ShowcaseRuntime,
  now_us : Int64,
) -> Result[Int64, String] {
  if self.closed {
    return Ok(0L)
  }
  let mut count = 0L
  while true {
    match self.win.poll_input_message() {
      None => break
      Some(msg) => {
        self.dispatch_message(msg, now_us)
        count = count + 1L
      }
    }
  }
  if self.mode is ShowcaseMath {
    match self.math_editor {
      Some(ed) =>
        if ed.has_ime_host() {
          match ed.pump_ime() {
            Ok(n) =>
              if n > 0 {
                self.sync_math_source()
                self.dirty = true
              }
            Err(_) => ()
          }
        }
      None => ()
    }
    let done = self.math_service.pump_async()
    if done > 0L {
      self.dirty = true
      count = count + done
    }
  }
  Ok(count)
}

///|
pub fn R4ShowcaseRuntime::step(
  self : R4ShowcaseRuntime,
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
pub fn R4ShowcaseRuntime::resize_window(
  self : R4ShowcaseRuntime,
  width_dip : Double,
  height_dip : Double,
) -> Result[Unit, String] {
  if self.closed {
    return Err("showcase runtime closed")
  }
  match self.win.resize(width_dip, height_dip) {
    Err(e) => Err("showcase resize failed: " + e.message())
    Ok(_) => {
      self.dirty = true
      Ok(())
    }
  }
}

///|
pub fn R4ShowcaseRuntime::inject_math_char(
  self : R4ShowcaseRuntime,
  text : String,
) -> Unit {
  self.math_input_char(text)
}

///|
pub fn R4ShowcaseRuntime::inject_math_backspace(self : R4ShowcaseRuntime) -> Unit {
  self.math_backspace()
}

///|
pub fn R4ShowcaseRuntime::set_theme_dark(self : R4ShowcaseRuntime, dark : Bool) -> Unit {
  self.dark = dark
  self.dirty = true
}

///|
pub fn R4ShowcaseRuntime::set_font_size(self : R4ShowcaseRuntime, size : Double) -> Unit {
  if @c.r3_is_finite(size) && size >= 6.0 && size <= 96.0 {
    self.font_size = size
    self.dirty = true
  }
}

///|
pub fn R4ShowcaseRuntime::select_chart_index(self : R4ShowcaseRuntime, index : Int32) -> Unit {
  if index >= 0 && index < self.chart_docs.length() {
    self.chart_index = index
    self.chart_domain = None
    self.chart_show_residual = self.chart_docs[index].residuals is Some(_)
    self.dirty = true
  }
}

///|
pub fn R4ShowcaseRuntime::set_chart_residual(self : R4ShowcaseRuntime, show : Bool) -> Unit {
  self.chart_show_residual = show
  self.dirty = true
}

///|
pub fn R4ShowcaseRuntime::select_vector_sample(self : R4ShowcaseRuntime, index : Int32) -> Unit {
  showcase_load_vector_sample(self, index)
}

///|
pub fn R4ShowcaseRuntime::source_text(self : R4ShowcaseRuntime) -> String {
  self.math_source
}

///|
pub fn R4ShowcaseRuntime::chart_count(self : R4ShowcaseRuntime) -> Int32 {
  self.chart_docs.length()
}

///|
pub fn R4ShowcaseRuntime::vector_sample_count(self : R4ShowcaseRuntime) -> Int32 {
  self.vector_samples.length()
}

///|
pub fn R4ShowcaseRuntime::zoom_injected(
  self : R4ShowcaseRuntime,
  factor : Double,
  x : Double,
  y : Double,
) -> Unit {
  self.zoom_content_at(factor, x, y)
}

///|
pub fn R4ShowcaseRuntime::pan_injected(
  self : R4ShowcaseRuntime,
  dx : Double,
  dy : Double,
) -> Unit {
  self.pan_content(dx, dy)
}

///|
pub fn R4ShowcaseRuntime::reset_injected(self : R4ShowcaseRuntime) -> Unit {
  self.reset_content()
}

///|
pub fn R4ShowcaseRuntime::read_pixel_at_dip(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> Result[UInt32, String] {
  let scale = self.win.scale()
  let px = (x * scale).to_int()
  let py = (y * scale).to_int()
  self.graphics.read_offscreen_pixel(px, py)
}

///|
pub fn R4ShowcaseRuntime::content_rect(self : R4ShowcaseRuntime) -> @c.Rect {
  self.content_rect
}

// --- R4.4 MathJax math showcase UI ---------------------------------------

///|
fn showcase_math_trim(s : String, max_len : Int32) -> String {
  if s.length() > max_len {
    s[:max_len].to_string() + "..."
  } else {
    s
  }
}

///|
fn showcase_math_toolbar_rects(
  self : R4ShowcaseRuntime,
) -> Array[(String, @c.Rect)] {
  let cr = self.content_rect
  let labels : Array[String] = [
    "Theme", "Font -", "Font +", "Reset", "Baseline", "Math Axis", "Bounds",
  ]
  let widths : Array[Double] = [68.0, 66.0, 66.0, 64.0, 82.0, 88.0, 74.0]
  let out : Array[(String, @c.Rect)] = []
  let mut x = cr.x + 8.0
  let y = cr.y + 2.0
  for i, label in labels {
    let r : @c.Rect = { x, y, w: widths[i], h: 28.0 }
    out.push((label, r))
    x = x + widths[i] + 6.0
  }
  out
}

///|
fn showcase_math_button_at(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> String? {
  for (label, r) in showcase_math_toolbar_rects(self) {
    if x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h {
      return Some(label)
    }
  }
  None
}

///|
fn showcase_draw_button(
  scene : @vg.VectorScene,
  r : @c.Rect,
  label : String,
  dark : Bool,
  active : Bool,
) -> Unit {
  let fill = if active {
    if dark {
      0xFF1D4ED8U
    } else {
      0xFF2563EBU
    }
  } else if dark {
    0xFF1E293BU
  } else {
    0xFFE8EEF6U
  }
  showcase_fill_rect(scene, r.x, r.y, r.w, r.h, @vg.ExplicitColor(fill))
  showcase_stroke_rect(
    scene, r.x, r.y, r.w, r.h, @vg.ThemeSecondary, 1.0,
  )
  let vt = @vg.VectorText::new(label, r.x + r.w / 2.0, r.y + 19.0, 12.0)
  let vt = { ..vt, anchor: @vg.AnchorMiddle }
  let brush = if active {
    @vg.ExplicitColor(0xFFFFFFFFU)
  } else {
    @vg.ThemeForeground
  }
  scene.add_text(vt, brush, @vg.VectorTransform::identity())
}

///|
fn showcase_math_apply_button(self : R4ShowcaseRuntime, label : String) -> Unit {
  match label {
    "Theme" => self.dark = !self.dark
    "Font -" => self.font_size = (self.font_size - 2.0).max(8.0)
    "Font +" => self.font_size = (self.font_size + 2.0).min(72.0)
    "Reset" => {
      self.font_size = 16.0
      self.show_baseline = false
      self.show_math_axis = false
      self.show_ink_bounds = false
      self.show_logical_bounds = false
      self.math_scroll_y = 0.0
      self.set_math_source("y=\\frac{x^2}{a_n}")
    }
    "Baseline" => self.show_baseline = !self.show_baseline
    "Math Axis" => self.show_math_axis = !self.show_math_axis
    "Bounds" => {
      let v = !self.show_ink_bounds
      self.show_ink_bounds = v
      self.show_logical_bounds = v
    }
    _ => ()
  }
  self.dirty = true
}

///|
fn R4ShowcaseRuntime::set_math_source(
  self : R4ShowcaseRuntime,
  source : String,
) -> Unit {
  match self.math_editor {
    Some(ed) => {
      let n = ed.utf16_len()
      ignore(ed.replace_range(0, n, source))
      ignore(ed.key(65, true, false, 0L))
      ignore(ed.key(39, false, false, 0L))
      self.sync_math_source()
    }
    None => {
      self.math_source = source
      self.math_source_version = self.math_source_version + 1L
    }
  }
  self.dirty = true
}

///|
fn R4ShowcaseRuntime::sync_math_source(self : R4ShowcaseRuntime) -> Unit {
  match self.math_editor {
    None => ()
    Some(ed) => {
      let mut t = ed.text()
      if t.length() > SHOWCASE_MATH_MAX_SOURCE {
        let total = ed.utf16_len()
        ignore(ed.replace_range(SHOWCASE_MATH_MAX_SOURCE, total, ""))
        t = ed.text()
      }
      if t != self.math_source {
        self.math_source = t
        self.math_source_version = self.math_source_version + 1L
        self.dirty = true
      }
    }
  }
}

///|
fn R4ShowcaseRuntime::math_input_editor_text(
  self : R4ShowcaseRuntime,
  text : String,
) -> Unit {
  if !(self.mode is ShowcaseMath) || text.length() == 0 {
    return
  }
  match self.math_editor {
    Some(ed) => {
      if ed.utf16_len() + text.length() <= SHOWCASE_MATH_MAX_SOURCE {
        ignore(ed.text_input(text, @task_queue.monotonic_time_us()))
        ed.refresh_candidate()
        self.sync_math_source()
        self.dirty = true
      } else {
        self.dirty = true
      }
    }
    None =>
      if self.math_source.length() + text.length() <= SHOWCASE_MATH_MAX_SOURCE {
        self.math_source = self.math_source + text
        self.math_source_version = self.math_source_version + 1L
        self.dirty = true
      }
  }
}

///|
fn R4ShowcaseRuntime::math_editor_key(
  self : R4ShowcaseRuntime,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Bool {
  if !(self.mode is ShowcaseMath) {
    return false
  }
  if ctrl {
    match code {
      84 => {
        self.dark = !self.dark
        self.dirty = true
        return true
      }
      187 | 107 => {
        self.font_size = (self.font_size + 2.0).min(72.0)
        self.dirty = true
        return true
      }
      189 | 109 => {
        self.font_size = (self.font_size - 2.0).max(8.0)
        self.dirty = true
        return true
      }
      48 => {
        self.font_size = 16.0
        self.dirty = true
        return true
      }
      _ => ()
    }
  }
  let editing = ctrl ||
    code == 8 ||
    code == 46 ||
    code == 37 ||
    code == 39 ||
    code == 38 ||
    code == 40 ||
    code == 36 ||
    code == 35 ||
    code == 13
  if !editing {
    return false
  }
  match self.math_editor {
    Some(ed) => {
      let clipboard_key = ctrl && (code == 67 || code == 86 || code == 88)
      if clipboard_key {
        let reason = if self.clipboard_mock is Some(_) {
          "System clipboard unavailable"
        } else if code != 86 && ed.selection().is_empty() {
          "Select text before copying or cutting"
        } else {
          ""
        }
        if reason != "" {
          self.clipboard_status = reason
          self.dirty = true
          return true
        }
      }
      let out = ed.key_with_mods(code, ctrl, shift, alt, now_us)
      if clipboard_key {
        self.clipboard_status = match out.error {
          Some(e) => e
          None => match code {
            67 => "Copied"
            88 => "Cut"
            _ => if out.changed { "Pasted" } else { "Paste: no change" }
          }
        }
      } else {
        self.clipboard_status = ""
      }
      ed.refresh_candidate()
      if out.changed {
        self.sync_math_source()
      }
      self.dirty = true
      true
    }
    None => false
  }
}

///|
fn R4ShowcaseRuntime::math_pointer_down(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> Bool {
  if !(self.mode is ShowcaseMath) {
    return false
  }
  match showcase_math_button_at(self, x, y) {
    Some(label) => {
      showcase_math_apply_button(self, label)
      return true
    }
    None => ()
  }
  let view = math_source_viewport(self.math_editor_rect)
  if view.contains(x, y) {
    let (u, v) = view.local_point(x, y)
    self.math_selecting = true
    match self.math_editor {
      Some(ed) => {
        ed.focus(true)
        ed.pointer_down(u, v)
      }
      None => ()
    }
    self.dirty = true
    return true
  }
  false
}

///|
fn R4ShowcaseRuntime::math_pointer_move(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> Bool {
  if self.mode is ShowcaseMath && self.math_selecting {
    let (u, v) = math_source_viewport(self.math_editor_rect).local_point(x, y)
    match self.math_editor {
      Some(ed) => ed.pointer_move(u, v)
      None => ()
    }
    self.dirty = true
    true
  } else {
    false
  }
}

///|
fn R4ShowcaseRuntime::math_pointer_up(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> Bool {
  if self.mode is ShowcaseMath && self.math_selecting {
    let (u, v) = math_source_viewport(self.math_editor_rect).local_point(x, y)
    match self.math_editor {
      Some(ed) => ed.pointer_up(u, v)
      None => ()
    }
    self.math_selecting = false
    self.dirty = true
    true
  } else {
    false
  }
}

///|
fn showcase_panel_title(
  scene : @vg.VectorScene,
  rect : @c.Rect,
  measure : &@c.Measure,
  full : String,
  short : String,
) -> Unit {
  let width = rect.w - 16.0
  for label in [full, short] {
    if measure.measure(label, 11.5, 0.0).width + 2.0 <= width {
      scene.add_text(
        @vg.VectorText::new(label, rect.x + 8.0, rect.y + 16.0, 11.5),
        @vg.ThemeSecondary, @vg.VectorTransform::identity(),
      )
      break
    }
  }
}

///|
fn showcase_draw_math_editor(
  self : R4ShowcaseRuntime,
  scene : @vg.VectorScene,
  rect : @c.Rect,
) -> Unit {
  let view = math_source_viewport(rect)
  let text_x = view.bounds.x
  let text_y0 = view.bounds.y
  let text_w = view.bounds.w
  let text_h = view.bounds.h
  if text_w <= 0.0 || text_h <= 0.0 {
    return
  }
  showcase_panel_title(scene, rect, self.graphics.as_measure(), "LaTeX source (4000 UTF-16 units max)", "Source")
  match self.math_editor {
    None => {
      let msg = if self.math_editor_error.length() > 0 {
        "editor unavailable: " + self.math_editor_error
      } else {
        "editor unavailable"
      }
      scene.add_text(
        @vg.VectorText::new(msg, text_x, text_y0 + 16.0, 12.0),
        @vg.ExplicitColor(0xFFDC2626U),
        @vg.VectorTransform::identity(),
      )
    }
    Some(ed) => {
      ignore(ed.set_viewport(text_w, self.win.dpi(), text_h))
      ed.set_candidate_offset(text_x, text_y0)
      let content = @vg.VectorScene::new(
        @vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0),
      )
      let line_count = ed.line_count()
      let scroll = ed.scroll_offset()
      let mut line = ed.line_at_y(scroll).max(0)
      let mut drawn = 0
      while line < line_count && drawn < 200 {
        let y_local = ed.line_y(line) - scroll
        let lh = ed.line_height_for(line).max(1.0)
        if y_local >= text_h {
          break
        }
        if y_local + lh > 0.0 {
          let text = match ed.read_line(line) {
            Ok(t) => t
            Err(_) => ""
          }
          let abs_x = text_x
          let abs_y = text_y0 + y_local
          for local in ed.selection_rects_line(line) {
            let r = view.client_rect(local)
            content.add_shape(
              showcase_rect_path_vg(r.x, r.y, r.w, r.h),
              @vg.VectorStyle::fill_only(@vg.ExplicitColor(0x332563EBU)),
              @vg.VectorTransform::identity(),
            )
          }
          if text.length() > 0 {
            let rows = match view.visible_rows(ed, text, 15.0, y_local) {
              Ok(v) => v
              Err(_) => [{ text, baseline: abs_y + 15.0 }]
            }
            for row in rows {
              let vt = @vg.VectorText::new(row.text, abs_x, row.baseline, 15.0)
              content.add_text(
                { ..vt, font_family: "Segoe UI" },
                @vg.ThemeForeground, @vg.VectorTransform::identity(),
              )
            }
          }
        }
        line = line + 1
        drawn = drawn + 1
      }
      let cur = ed.cursor_rect()
      let preedit = ed.preedit()
      if preedit.length() > 0 {
        let (pw, ph) = ed.preedit_layout_metrics()
        let prx = text_x + cur.x
        let pry = text_y0 + cur.y
        let pw2 = pw.max(2.0)
        let ph2 = ph.max(cur.h).max(12.0)
        content.add_shape(
          showcase_rect_path_vg(prx, pry, pw2, ph2),
          @vg.VectorStyle::fill_only(@vg.ExplicitColor(0x335B9DFFU)),
          @vg.VectorTransform::identity(),
        )
        content.add_text(
          @vg.VectorText::new(preedit, prx, pry + ph2 * 0.78, 15.0),
          @vg.ThemeForeground,
          @vg.VectorTransform::identity(),
        )
      }
      let caret : @c.Rect = {
        x: text_x + cur.x,
        y: text_y0 + cur.y,
        w: 2.0,
        h: cur.h.max(12.0),
      }
      content.add_shape(
        showcase_rect_path_vg(caret.x, caret.y, caret.w, caret.h),
        @vg.VectorStyle::fill_only(
          @vg.ExplicitColor(showcase_accent_color(self.dark)),
        ),
        @vg.VectorTransform::identity(),
      )
      let clip = @vg.VectorClip::new(
        showcase_rect_path_vg(text_x, text_y0, text_w, text_h),
        @vg.NonZero,
      )
      scene.add(
        @vg.VectorItem::Group(
          content.items,
          @vg.VectorTransform::identity(),
          Some(clip),
        ),
      )
    }
  }
}

///|
fn showcase_build_math_scene(
  self : R4ShowcaseRuntime,
  measure : &@c.Measure,
) -> @vg.VectorScene {
  let cr = self.content_rect
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(0.0, 0.0, cr.x * 2.0 + cr.w, cr.y + cr.h + 16.0),
  )
  let fs = self.font_size
  let margin = 10.0
  let toolbar_h = 34.0
  let inline_h = (fs * 1.7 + 6.0).max(32.0)
  let editor_h = (cr.h * 0.30).max(136.0).min(220.0)
  let editor_y = cr.y + cr.h - editor_h
  let gallery_top = cr.y + toolbar_h + inline_h + 6.0
  let gallery_bottom = editor_y - 8.0
  let gallery_rect : @c.Rect = {
    x: cr.x + 6.0,
    y: gallery_top,
    w: (cr.w - 12.0).max(40.0),
    h: (gallery_bottom - gallery_top).max(40.0),
  }
  let half_w = ((cr.w - 18.0) / 2.0).max(80.0)
  let editor_rect : @c.Rect = {
    x: cr.x + 6.0,
    y: editor_y,
    w: half_w,
    h: editor_h,
  }
  let preview_rect : @c.Rect = {
    x: cr.x + 12.0 + half_w,
    y: editor_y,
    w: (cr.w - 18.0 - half_w).max(80.0),
    h: editor_h,
  }
  self.math_editor_rect = editor_rect
  let buttons = showcase_math_toolbar_rects(self)
  for (label, r) in buttons {
    let active = match label {
      "Baseline" => self.show_baseline
      "Math Axis" => self.show_math_axis
      "Bounds" => self.show_ink_bounds
      "Theme" => self.dark
      _ => false
    }
    showcase_draw_button(scene, r, label, self.dark, active)
  }
  let text_before = "Normal text + inline math: "
  let inline_src = "x_i^2 + y_i^2 = z^2"
  let t_metrics = measure.measure(
    text_before, fs, fs * (text_before.length().to_double() * 2.0 + 4.0),
  )
  let inline_opts = {
    ..@math_typeset.MathRenderOptions::default(false),
    font_size_dip: fs,
    color: @vg.ThemeForeground,
  }
  let inline_cached = self.math_service.layout_latex_cached(
    inline_src, inline_opts, measure, 0L,
  )
  let inline_layout_opt : @math_typeset.MathLayout? = match inline_cached {
    Some(r) =>
      if r.layout.has_errors() {
        None
      } else {
        Some(r.layout)
      }
    None => {
      ignore(self.math_service.prefetch_async(inline_src, false, 0L))
      None
    }
  }
  let layout_ascent = match inline_layout_opt {
    Some(l) => l.ascent
    None => 0.0
  }
  let layout_descent = match inline_layout_opt {
    Some(l) => l.descent
    None => 0.0
  }
  let line_ascent = t_metrics.baseline.max(layout_ascent).max(fs * 0.8)
  let line_descent = (t_metrics.height - t_metrics.baseline)
    .max(layout_descent)
    .max(fs * 0.2)
  let baseline_y = cr.y + toolbar_h + line_ascent + 3.0
  let vt = @vg.VectorText::new(text_before, cr.x + margin, baseline_y, fs)
  scene.add_text(vt, @vg.ThemeForeground, @vg.VectorTransform::identity())
  let math_x = cr.x + margin + t_metrics.width
  match inline_layout_opt {
    Some(inline_layout) =>
      if inline_layout.width > 0.0 {
        showcase_add_math_layout(
          scene, inline_layout, math_x, baseline_y - inline_layout.baseline,
          self.show_baseline, self.show_math_axis, self.show_ink_bounds,
          self.show_logical_bounds,
        )
      }
    None => ()
  }
  let tail_x = math_x +
    (match inline_layout_opt {
      Some(l) => if l.width > 0.0 {
        l.width
      } else {
        0.0
      }
      None => 0.0
    }) +
    fs * 0.35
  let tail = @vg.VectorText::new(
    " (baseline aligned)", tail_x, baseline_y, fs * 0.85,
  )
  scene.add_text(
    { ..tail, italic: true }, @vg.ThemeSecondary,
    @vg.VectorTransform::identity(),
  )
  let _ = line_descent
  let col_gap = 14.0
  let col_w = ((gallery_rect.w - col_gap * 3.0) / 2.0).max(80.0)
  let col0_x = gallery_rect.x + col_gap
  let col1_x = gallery_rect.x + col_gap * 2.0 + col_w
  let samples = showcase_math_samples()
  let gallery_items : Array[@vg.VectorItem] = []
  let col0_ys : Array[Double] = []
  let col1_ys : Array[Double] = []
  let start_y = gallery_rect.y + 6.0
  for i, src in samples {
    let col = i % 2
    let base_x = if col == 0 {
      col0_x
    } else {
      col1_x
    }
    let base_y = if col == 0 {
      match col0_ys.last() {
        Some(v) => v
        None => start_y
      }
    } else {
      match col1_ys.last() {
        Some(v) => v
        None => start_y
      }
    }
    let opts = {
      ..@math_typeset.MathRenderOptions::default(true),
      font_size_dip: fs,
      color: @vg.ThemeForeground,
    }.with_width((col_w - 10.0).max(40.0))
    let cached = self.math_service.layout_latex_cached(src, opts, measure, 0L)
    match cached {
      None => {
        ignore(self.math_service.prefetch_async(src, true, 0L))
        let draw_y = base_y - self.math_scroll_y
        if draw_y + fs * 1.6 >= gallery_rect.y &&
          draw_y <= gallery_rect.y + gallery_rect.h {
          gallery_items.push(
            @vg.VectorItem::Text(
              @vg.VectorText::new(
                "typesetting...", base_x, draw_y + fs, fs * 0.78,
              ),
              @vg.ThemeSecondary,
              @vg.VectorTransform::identity(),
            ),
          )
        }
        let next_y = base_y + fs * 1.6 + 8.0
        if col == 0 {
          col0_ys.push(next_y)
        } else {
          col1_ys.push(next_y)
        }
      }
      Some(res) => {
        let layout = res.layout
        if !layout.has_errors() && layout.width > 0.0 {
          let draw_y = base_y - self.math_scroll_y
          if draw_y + layout.height >= gallery_rect.y &&
            draw_y <= gallery_rect.y + gallery_rect.h {
            let tmp = @vg.VectorScene::new(
              @vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0),
            )
            showcase_add_math_layout(
              tmp, layout, base_x, draw_y, self.show_baseline,
              self.show_math_axis, self.show_ink_bounds,
              self.show_logical_bounds,
            )
            for it in tmp.items {
              gallery_items.push(it)
            }
          }
          let next_y = base_y + layout.height + 14.0
          if col == 0 {
            col0_ys.push(next_y)
          } else {
            col1_ys.push(next_y)
          }
        } else {
          let draw_y = base_y - self.math_scroll_y
          if draw_y + fs * 1.6 >= gallery_rect.y &&
            draw_y <= gallery_rect.y + gallery_rect.h {
            let err = @vg.VectorText::new(
              "error: " + showcase_math_trim(res.diagnostic, 80),
              base_x,
              draw_y + fs,
              fs * 0.78,
            )
            gallery_items.push(
              @vg.VectorItem::Text(
                err, @vg.ThemeSecondary, @vg.VectorTransform::identity(),
              ),
            )
          }
          let next_y = base_y + fs * 1.6 + 8.0
          if col == 0 {
            col0_ys.push(next_y)
          } else {
            col1_ys.push(next_y)
          }
        }
      }
    }
  }
  let columns_bottom = match (col0_ys.last(), col1_ys.last()) {
    (Some(a), Some(b)) => a.max(b)
    (Some(a), None) => a
    (None, Some(b)) => b
    _ => start_y
  }
  let content_h = (columns_bottom - start_y).max(0.0)
  let max_scroll = (content_h - gallery_rect.h + 8.0).max(0.0)
  if self.math_scroll_y > max_scroll {
    self.math_scroll_y = max_scroll
  }
  if gallery_items.length() > 0 {
    let gallery_clip = @vg.VectorClip::new(
      showcase_rect_path_vg(
        gallery_rect.x, gallery_rect.y, gallery_rect.w, gallery_rect.h,
      ),
      @vg.NonZero,
    )
    scene.add(
      @vg.VectorItem::Group(
        gallery_items,
        @vg.VectorTransform::identity(),
        Some(gallery_clip),
      ),
    )
  }
  showcase_stroke_rect(
    scene, gallery_rect.x, gallery_rect.y, gallery_rect.w, gallery_rect.h,
    @vg.ThemeSecondary, 1.0,
  )
  showcase_fill_rect(
    scene, editor_rect.x, editor_rect.y, editor_rect.w, editor_rect.h,
    @vg.ExplicitColor(showcase_panel_color(self.dark)),
  )
  showcase_stroke_rect(
    scene, editor_rect.x, editor_rect.y, editor_rect.w, editor_rect.h,
    @vg.ThemeSecondary, 1.0,
  )
  showcase_draw_math_editor(self, scene, editor_rect)
  showcase_fill_rect(
    scene, preview_rect.x, preview_rect.y, preview_rect.w, preview_rect.h,
    @vg.ExplicitColor(showcase_panel_color(self.dark)),
  )
  showcase_stroke_rect(
    scene, preview_rect.x, preview_rect.y, preview_rect.w, preview_rect.h,
    @vg.ThemeSecondary, 1.0,
  )
  showcase_panel_title(scene, preview_rect, measure, "Live preview (MathJax 4 + New Computer Modern)", "Preview")
  let preview_opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: fs * 1.05,
    color: @vg.ThemeForeground,
  }.with_width((preview_rect.w - 20.0).max(40.0))
  let preview_layout = self.update_math_preview(preview_opts, measure)
  let preview = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0))
  let mut content_y = preview_rect.y + 34.0
  if self.math_error_text.length() > 0 {
    preview.add_text(
      @vg.VectorText::new(
        "error: " + showcase_math_trim(self.math_error_text, 120),
        preview_rect.x + 8.0,
        content_y,
        11.0,
      ),
      @vg.ExplicitColor(0xFFDC2626U),
      @vg.VectorTransform::identity(),
    )
    content_y = content_y + 18.0
  }
  if self.math_last_layout_text == "pending" {
    preview.add_text(
      @vg.VectorText::new(
        "typesetting asynchronously...", preview_rect.x + 8.0, content_y, 10.5,
      ),
      @vg.ExplicitColor(0xFFD97706U),
      @vg.VectorTransform::identity(),
    )
    content_y = content_y + 16.0
  }
  if self.math_preview_stale {
    preview.add_text(
      @vg.VectorText::new(
        "preview not updated - showing last valid: " +
        showcase_math_trim(self.math_last_good_source, 60),
        preview_rect.x + 8.0,
        content_y,
        10.5,
      ),
      @vg.ExplicitColor(0xFFD97706U),
      @vg.VectorTransform::identity(),
    )
    content_y = content_y + 16.0
  }
  match preview_layout {
    Some(layout) =>
      showcase_add_math_layout(
        preview, layout, preview_rect.x + 10.0, content_y,
        self.show_baseline, self.show_math_axis, self.show_ink_bounds,
        self.show_logical_bounds,
      )
    None => ()
  }
  let preview_clip = showcase_rect_path_vg(
    preview_rect.x + 4.0, preview_rect.y + 22.0,
    preview_rect.w - 8.0, preview_rect.h - 26.0,
  )
  scene.add(@vg.VectorItem::Group(
    preview.items, @vg.VectorTransform::identity(),
    Some(@vg.VectorClip::new(preview_clip, @vg.NonZero)),
  ))
  let theme_name = if self.dark {
    "dark"
  } else {
    "light"
  }
  let engine_line = self.math_service.engine_status_line()
  self.status_text = "MATH_TEST theme=\{theme_name} font_size=\{self.font_size} " +
    "source_len=\{self.math_source.length()} preview=\{self.math_last_layout_text} " +
    "stale=\{self.math_preview_stale} \{engine_line} " +
    "debug[B=\{self.show_baseline} A=\{self.show_math_axis} I=\{self.show_ink_bounds} L=\{self.show_logical_bounds}]"
  if self.clipboard_status != "" {
    self.status_text = self.clipboard_status + " | " + self.status_text
  }
  if self.math_editor_error.length() > 0 {
    self.status_text = self.status_text + " editor_error=" + self.math_editor_error
  }
  scene
}

///|
pub fn R4ShowcaseRuntime::debug_scene_line(
  self : R4ShowcaseRuntime,
) -> String {
  let scene = self.build_scene()
  let flat = scene.flatten(showcase_theme(self.dark))
  let mut shapes = 0
  let mut bright = 0
  let mut texts = 0
  let mut clips = 0
  for op in flat.ops {
    match op {
      @vg.FlatShape(_, st, _) => {
        shapes = shapes + 1
        match st.fill {
          Some(c) =>
            if ((c >> 16) & 0xFFU).reinterpret_as_int() > 180 {
              bright = bright + 1
            }
          None => ()
        }
      }
      @vg.FlatText(_, _, _) => texts = texts + 1
      @vg.FlatPushClip(_, _) => clips = clips + 1
      _ => ()
    }
  }
  let ib = scene.ink_bounds()
  let mut in_sample = 0
  for op in flat.ops {
    match op {
      @vg.FlatShape(key, st, t) => {
        let bright_fill = match st.fill {
          Some(c) => ((c >> 16) & 0xFFU).reinterpret_as_int() > 180
          None => false
        }
        if bright_fill {
          for g in flat.geometries {
            if g.key == key {
              let b = t.transform_bounds(@vg.path_geometry_bounds(g.path))
              let cx = b.x + b.w / 2.0
              let cy = b.y + b.h / 2.0
              if cx >= 26.0 && cx <= 1074.0 && cy >= 88.0 && cy <= 562.0 {
                in_sample = in_sample + 1
              }
            }
          }
        }
      }
      _ => ()
    }
  }
  "scene_items=\{scene.items.length()} geometries=\{flat.geometries.length()} " +
  "shapes=\{shapes} bright_shapes=\{bright} in_sample=\{in_sample} " +
  "texts=\{texts} clips=\{clips} ink=[\{ib.x},\{ib.y},\{ib.w},\{ib.h}]"
}

///|
pub fn R4ShowcaseRuntime::inject_key(
  self : R4ShowcaseRuntime,
  code : Int32,
  ctrl : Bool,
  shift : Bool,
  alt : Bool,
  now_us : Int64,
) -> Unit {
  if self.mode is ShowcaseMath {
    ignore(self.math_editor_key(code, ctrl, shift, alt, now_us))
  } else {
    self.handle_key(code, ctrl, now_us)
  }
}

///|
pub fn R4ShowcaseRuntime::inject_click(
  self : R4ShowcaseRuntime,
  x : Double,
  y : Double,
) -> Unit {
  if self.math_pointer_down(x, y) {
    ignore(self.math_pointer_up(x, y))
  }
}

///|
fn R4ShowcaseRuntime::prewarm_math_cache(
  self : R4ShowcaseRuntime,
  measure : &@c.Measure,
) -> Unit {
  let opts_d = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 16.0,
    color: @vg.ThemeForeground,
  }.with_width(400.0)
  for src in showcase_math_samples() {
    ignore(self.math_service.layout_latex(src, opts_d, measure, 0L))
  }
  let opts_i = {
    ..@math_typeset.MathRenderOptions::default(false),
    font_size_dip: 16.0,
    color: @vg.ThemeForeground,
  }
  ignore(
    self.math_service.layout_latex(
      "x_i^2 + y_i^2 = z^2", opts_i, measure, 0L,
    ),
  )
}

///|
fn R4ShowcaseRuntime::update_math_preview(
  self : R4ShowcaseRuntime,
  opts : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
) -> @math_typeset.MathLayout? {
  let cached = self.math_service.layout_latex_cached(
    self.math_source, opts, measure, self.math_source_version,
  )
  match cached {
    None => {
      ignore(
        self.math_service.prefetch_async(
          self.math_source, true, self.math_source_version,
        ),
      )
      self.math_last_layout_text = "pending"
      self.math_error_text = ""
      self.math_preview_ok = false
      match self.math_last_good_layout {
        Some(last) => {
          self.math_preview_stale = self.math_last_good_source != self.math_source
          match
            self.math_service.layout_latex_cached(
              self.math_last_good_source, opts, measure,
              self.math_source_version,
            ) {
            Some(good) =>
              if !good.layout.has_errors() {
                Some(good.layout)
              } else {
                Some(last)
              }
            None => Some(last)
          }
        }
        None => {
          self.math_preview_stale = false
          None
        }
      }
    }
    Some(preview_res) => {
      self.math_last_layout_text = if preview_res.layout.has_errors() {
        "error"
      } else {
        "ok"
      }
      if !preview_res.layout.has_errors() &&
        preview_res.layout.vector_scene.items.length() > 0 {
        self.math_last_good_layout = Some(preview_res.layout)
        self.math_last_good_source = self.math_source
        self.math_error_text = ""
        self.math_preview_stale = false
        self.math_preview_ok = true
        Some(preview_res.layout)
      } else {
        let diag = if preview_res.layout.has_errors() {
          preview_res.layout.diagnostics_line()
        } else {
          preview_res.diagnostic
        }
        self.math_error_text = if diag.length() > 0 {
          diag
        } else {
          "typesetting failed"
        }
        self.math_preview_ok = false
        match self.math_last_good_layout {
          Some(last_layout) =>
            if self.math_last_good_source != self.math_source {
              self.math_preview_stale = true
              match
                self.math_service.layout_latex_cached(
                  self.math_last_good_source, opts, measure,
                  self.math_source_version,
                ) {
                Some(good_res) =>
                  if !good_res.layout.has_errors() {
                    Some(good_res.layout)
                  } else {
                    Some(last_layout)
                  }
                None => Some(last_layout)
              }
            } else {
              self.math_preview_stale = false
              Some(last_layout)
            }
          None => {
            self.math_preview_stale = false
            None
          }
        }
      }
    }
  }
}

///|
pub fn R4ShowcaseRuntime::has_pending_math_async(
  self : R4ShowcaseRuntime,
) -> Bool {
  self.math_service.has_pending_async()
}
