// R4.4 MathJax engine: TeX source -> worker SVG -> SVG adapter VectorScene ->
// MathLayout metrics in DIP. Bounded L1 (typeset SVG/metrics) and L2
// (parsed vector scene) caches avoid repeated worker calls for scrolling,
// panning, theme changes and uniform scaling.

///|
#derive(Eq, Debug)
pub(all) enum MathBackend {
  MathBackendMathJax
  MathBackendNative
}

///|
pub(all) struct MathCacheStats {
  l1_hits : Int64
  l1_misses : Int64
  l2_hits : Int64
  l2_misses : Int64
  l1_entries : Int32
  l2_entries : Int32
  l1_limit : Int32
  l2_limit : Int32
  worker_requests : Int64
}

///|
pub(all) struct MathTypesetResult {
  layout : @math_typeset.MathLayout
  engine_name : String
  engine_version : String
  font_family : String
  source_version : Int64
  fallback : Bool
  diagnostic : String
  cache_hit : Bool
  svg_cache_hit : Bool
  scene_cache_hit : Bool
}

///|
priv struct MjSvgEntry {
  ok : Bool
  svg : String
  metrics : MathJaxMetrics
  error_code : String
  error_message : String
  diagnostics : Array[String]
}

///|
priv struct MjSceneEntry {
  scene : @vg.VectorScene
  parse_error : String
  metrics : MathJaxMetrics
  diagnostics : Array[String]
}

///|
fn mj_empty_scene() -> @vg.VectorScene {
  @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0))
}

///|
fn mj_error_layout(
  options : @math_typeset.MathRenderOptions,
  code : String,
  message : String,
) -> @math_typeset.MathLayout {
  let eff = if @vg.vg_finite(options.font_size_dip) && @vg.vg_finite(options.layout_scale) {
    options.font_size_dip * options.layout_scale
  } else {
    0.0
  }
  {
    width: 0.0,
    height: 0.0,
    ascent: 0.0,
    descent: 0.0,
    baseline: 0.0,
    math_axis: 0.0,
    ink_bounds: @vg.VectorBounds::empty(),
    logical_bounds: @vg.VectorBounds::empty(),
    vector_scene: mj_empty_scene(),
    diagnostics: [{ code, message, offset: 0 }],
    horizontal_overflow: false,
    effective_font_size: eff,
  }
}

///|
fn mj_join_diags(diags : Array[String], extra : String) -> String {
  let sb = StringBuilder()
  let mut first = true
  for d in diags {
    if !first {
      sb.write_string("; ")
    }
    sb.write_string(d)
    first = false
  }
  if extra.length() > 0 {
    if !first {
      sb.write_string("; ")
    }
    sb.write_string(extra)
  }
  sb.to_string()
}

///|
fn mj_layout_with_font_size(
  scene_units : @vg.VectorScene,
  metrics : MathJaxMetrics,
  fs : Double,
  horizontal_overflow : Bool,
  diagnostics : Array[@math_typeset.MathDiagnostic],
) -> @math_typeset.MathLayout {
  let units = if metrics.units_per_em > 0.0 {
    metrics.units_per_em
  } else {
    1000.0
  }
  let width = metrics.width_em * fs
  let height = metrics.height_em * fs
  let ascent = metrics.ascent_em * fs
  let descent = metrics.depth_em * fs
  let s = fs / units
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(0.0, 0.0, width.max(0.0), height.max(0.0)),
  )
  let items : Array[@vg.VectorItem] = []
  for it in scene_units.items {
    items.push(it)
  }
  // MathJax viewBox has negative ymin (-ascent). Move the top edge to y=0,
  // then scale by font size / units-per-em exactly once.
  let wrap = @vg.VectorTransform::translate(0.0, ascent).mul(
    @vg.VectorTransform::scale(s, s),
  )
  scene.add(@vg.VectorItem::Group(items, wrap, None))
  let ink = scene.ink_bounds()
  let axis = match metrics.axis_em {
    Some(a) => ((metrics.ascent_em - a) * fs).max(0.0)
    None => ascent
  }
  {
    width,
    height,
    ascent,
    descent,
    baseline: ascent,
    math_axis: axis,
    ink_bounds: ink,
    logical_bounds: @vg.VectorBounds::from_rect(
      0.0, 0.0, width.max(0.0), height.max(0.0),
    ),
    vector_scene: scene,
    diagnostics,
    horizontal_overflow,
    effective_font_size: fs,
  }
}

///|
fn mj_validate_options(
  options : @math_typeset.MathRenderOptions,
) -> @math_typeset.MathLayout? {
  if !@vg.vg_finite(options.font_size_dip) || options.font_size_dip <= 0.0 {
    return Some(
      mj_error_layout(
        options,
        "invalid_font_size",
        "font_size_dip must be finite and positive",
      ),
    )
  }
  if !@vg.vg_finite(options.layout_scale) || options.layout_scale <= 0.0 {
    return Some(
      mj_error_layout(
        options,
        "invalid_layout_scale",
        "layout_scale must be finite and positive",
      ),
    )
  }
  match options.available_width_dip {
    Some(w) =>
      if !@vg.vg_finite(w) || w <= 0.0 {
        return Some(
          mj_error_layout(
            options,
            "invalid_available_width",
            "available_width_dip must be finite and positive",
          ),
        )
      }
    None => ()
  }
  None
}

///|
priv struct MjAsyncItem {
  key : String
  source : String
  display : Bool
  document_version : Int64
  font_size_dip : Double
}

///|
pub struct MathJaxEngine {
  priv client : MathJaxClient
  priv mut request_timeout_ms : Int32
  priv mut cache_limit : Int32
  priv l1 : Map[String, MjSvgEntry]
  priv l1_order : Array[String]
  priv l2 : Map[String, MjSceneEntry]
  priv l2_order : Array[String]
  priv mut l1_hits : Int64
  priv mut l1_misses : Int64
  priv mut l2_hits : Int64
  priv mut l2_misses : Int64
  priv mut closed : Bool
  priv mut async_queue : Array[MjAsyncItem]
  priv mut async_inflight_id : Int64
  priv mut async_inflight_key : String
  priv mut async_inflight_item : MjAsyncItem?
  priv mut async_inflight_started_ms : Int64
  priv mut async_completed : Int64
  priv mut async_dropped : Int64
  priv mut async_timeouts : Int64
  priv mut worker_restarts : Int32
  priv max_worker_restarts : Int32
  priv mut last_async_error : String
  priv mut last_ipc_us : Int64
  priv mut last_svg_parse_us : Int64
  priv mut last_vector_build_us : Int64
}

///|
pub(all) struct MathLayoutTimings {
  ipc_us : Int64
  svg_parse_us : Int64
  vector_build_us : Int64
}

///|
pub fn MathJaxEngine::new() -> MathJaxEngine {
  {
    client: MathJaxClient::new(),
    request_timeout_ms: 5000,
    cache_limit: 256,
    l1: Map([]),
    l1_order: [],
    l2: Map([]),
    l2_order: [],
    l1_hits: 0L,
    l1_misses: 0L,
    l2_hits: 0L,
    l2_misses: 0L,
    closed: false,
    async_queue: [],
    async_inflight_id: 0L,
    async_inflight_key: "",
    async_inflight_item: None,
    async_inflight_started_ms: 0L,
    async_completed: 0L,
    async_dropped: 0L,
    async_timeouts: 0L,
    worker_restarts: 0,
    max_worker_restarts: 3,
    last_async_error: "",
    last_ipc_us: 0L,
    last_svg_parse_us: 0L,
    last_vector_build_us: 0L,
  }
}

///|
pub fn MathJaxEngine::last_timings(self : MathJaxEngine) -> MathLayoutTimings {
  {
    ipc_us: self.last_ipc_us,
    svg_parse_us: self.last_svg_parse_us,
    vector_build_us: self.last_vector_build_us,
  }
}

///|
pub fn MathTypesetService::last_timings(
  self : MathTypesetService,
) -> MathLayoutTimings {
  match self.jax {
    Some(j) => j.last_timings()
    None => { ipc_us: 0L, svg_parse_us: 0L, vector_build_us: 0L }
  }
}

///|
pub fn MathTypesetService::typeset_batch(
  self : MathTypesetService,
  sources : Array[String],
  display : Bool,
  document_version : Int64,
  timeout_ms : Int32,
) -> Int32 {
  match self.jax {
    Some(j) =>
      if j.is_ready() {
        j.client.typeset_batch(
          sources, display, document_version, timeout_ms,
        )
      } else {
        0
      }
    None => 0
  }
}

///|
pub fn MathJaxEngine::start(
  self : MathJaxEngine,
  timeout_ms : Int32,
) -> Result[Unit, String] {
  self.client.start(timeout_ms)
}

///|
pub fn MathJaxEngine::is_ready(self : MathJaxEngine) -> Bool {
  !self.closed && self.client.is_ready()
}

///|
pub fn MathJaxEngine::ready_info(self : MathJaxEngine) -> MathJaxReadyInfo {
  self.client.ready_info()
}

///|
pub fn MathJaxEngine::set_request_timeout_ms(
  self : MathJaxEngine,
  ms : Int32,
) -> Unit {
  if ms > 0 {
    self.request_timeout_ms = ms
  }
}

///|
pub fn MathJaxEngine::set_cache_limit(
  self : MathJaxEngine,
  limit : Int32,
) -> Unit {
  if limit > 0 {
    self.cache_limit = limit
  }
}

///|
pub fn MathJaxEngine::worker_requests(self : MathJaxEngine) -> Int64 {
  self.client.requests_sent()
}

///|
pub fn MathJaxEngine::worker_working_set_bytes(self : MathJaxEngine) -> Int64 {
  self.client.working_set_bytes()
}

///|
pub fn MathJaxEngine::cache_stats(self : MathJaxEngine) -> MathCacheStats {
  {
    l1_hits: self.l1_hits,
    l1_misses: self.l1_misses,
    l2_hits: self.l2_hits,
    l2_misses: self.l2_misses,
    l1_entries: self.l1.size(),
    l2_entries: self.l2.size(),
    l1_limit: self.cache_limit,
    l2_limit: self.cache_limit,
    worker_requests: self.client.requests_sent(),
  }
}

///|
fn MathJaxEngine::cache_key(source : String, display : Bool) -> String {
  if display {
    "D|" + source
  } else {
    "I|" + source
  }
}

///|
fn MathJaxEngine::put_l1(
  self : MathJaxEngine,
  key : String,
  entry : MjSvgEntry,
) -> Unit {
  if !self.l1.contains(key) {
    while self.l1_order.length() >= self.cache_limit &&
      self.l1_order.length() > 0 {
      let victim = self.l1_order.remove(0)
      self.l1.remove(victim)
    }
    self.l1_order.push(key)
  }
  self.l1.set(key, entry)
}

///|
fn MathJaxEngine::put_l2(
  self : MathJaxEngine,
  key : String,
  entry : MjSceneEntry,
) -> Unit {
  if !self.l2.contains(key) {
    while self.l2_order.length() >= self.cache_limit &&
      self.l2_order.length() > 0 {
      let victim = self.l2_order.remove(0)
      self.l2.remove(victim)
    }
    self.l2_order.push(key)
  }
  self.l2.set(key, entry)
}

///|
fn MathJaxEngine::fetch_svg_entry(
  self : MathJaxEngine,
  source : String,
  display : Bool,
  document_version : Int64,
) -> (MjSvgEntry, Bool) {
  let key = MathJaxEngine::cache_key(source, display)
  match self.l1.get(key) {
    Some(e) => {
      self.l1_hits = self.l1_hits + 1L
      (e, true)
    }
    None => {
      self.l1_misses = self.l1_misses + 1L
      let r = self.client.typeset(
        source,
        display,
        if display { 20.0 } else { 16.0 },
        document_version,
        self.request_timeout_ms,
      )
      let entry : MjSvgEntry = {
        ok: r.ok,
        svg: r.svg,
        metrics: r.metrics,
        error_code: r.error_code,
        error_message: r.error_message,
        diagnostics: r.diagnostics,
      }
      // Cache deterministic TeX errors too; never cache worker failures.
      if r.ok ||
        r.error_code == "TEX_PARSE_ERROR" ||
        r.error_code == "SOURCE_TOO_LONG" {
        self.put_l1(key, entry)
      }
      (entry, false)
    }
  }
}

///|
fn MathJaxEngine::fetch_scene_entry(
  self : MathJaxEngine,
  key : String,
  svg : String,
  metrics : MathJaxMetrics,
  diagnostics : Array[String],
) -> (MjSceneEntry, Bool) {
  match self.l2.get(key) {
    Some(e) => {
      self.l2_hits = self.l2_hits + 1L
      (e, true)
    }
    None => {
      self.l2_misses = self.l2_misses + 1L
      let (scene, parse_error) = match
        @svg.svg_parse(svg, @svg.SvgLimits::default()) {
        Ok(doc) => (doc.scene, "")
        Err(diags) => {
          let sb = StringBuilder()
          for i, d in diags {
            if i > 0 {
              sb.write_string("; ")
            }
            sb.write_string(d.to_string())
          }
          (mj_empty_scene(), sb.to_string())
        }
      }
      let entry : MjSceneEntry = { scene, parse_error, metrics, diagnostics }
      self.put_l2(key, entry)
      (entry, false)
    }
  }
}

///|
fn mj_result(
  layout : @math_typeset.MathLayout,
  engine_name : String,
  engine_version : String,
  font_family : String,
  source_version : Int64,
  fallback : Bool,
  diagnostic : String,
  cache_hit : Bool,
  svg_cache_hit : Bool,
  scene_cache_hit : Bool,
) -> MathTypesetResult {
  {
    layout,
    engine_name,
    engine_version,
    font_family,
    source_version,
    fallback,
    diagnostic,
    cache_hit,
    svg_cache_hit,
    scene_cache_hit,
  }
}

///|
pub fn MathJaxEngine::layout_latex(
  self : MathJaxEngine,
  source : String,
  options : @math_typeset.MathRenderOptions,
  source_version : Int64,
) -> MathTypesetResult {
  if self.closed {
    return mj_result(
      mj_error_layout(options, "WORKER_CLOSED", "MathJax engine is closed"),
      "MathJax4", "worker-closed", "NewComputerModern", source_version, false,
      "worker=closed", false, false, false,
    )
  }
  match mj_validate_options(options) {
    Some(err_layout) =>
      return mj_result(
        err_layout,
        "MathJax4",
        self.client.ready_info().mathjax_version,
        "NewComputerModern",
        source_version,
        false,
        err_layout.diagnostics_line(),
        false,
        false,
        false,
      )
    None => ()
  }
  if source.trim().length() == 0 {
    return mj_result(
      mj_error_layout(options, "TEX_PARSE_ERROR", "empty TeX source"),
      "MathJax4",
      self.client.ready_info().mathjax_version,
      "NewComputerModern",
      source_version,
      false,
      "empty TeX source",
      false,
      false,
      false,
    )
  }
  let info = self.client.ready_info()
  let display = options.display_style
  let t_ipc0 = mathjax_now_us()
  let (svg_entry, l1_hit) = self.fetch_svg_entry(source, display, source_version)
  self.last_ipc_us = (mathjax_now_us() - t_ipc0).max(0L)
  if !svg_entry.ok {
    let layout = mj_error_layout(
      options,
      svg_entry.error_code,
      svg_entry.error_message,
    )
    return mj_result(
      layout,
      "MathJax4",
      info.mathjax_version,
      "NewComputerModern",
      source_version,
      false,
      svg_entry.error_code + ": " + svg_entry.error_message,
      l1_hit,
      l1_hit,
      false,
    )
  }
  let key = MathJaxEngine::cache_key(source, display)
  let t_parse0 = mathjax_now_us()
  let (scene_entry, l2_hit) = self.fetch_scene_entry(
    key,
    svg_entry.svg,
    svg_entry.metrics,
    svg_entry.diagnostics,
  )
  self.last_svg_parse_us = (mathjax_now_us() - t_parse0).max(0L)
  if scene_entry.parse_error.length() > 0 {
    let layout = mj_error_layout(
      options, "SVG_PARSE_ERROR", scene_entry.parse_error,
    )
    return mj_result(
      layout,
      "MathJax4",
      info.mathjax_version,
      "NewComputerModern",
      source_version,
      false,
      "SVG_PARSE_ERROR: " + scene_entry.parse_error,
      l1_hit,
      l1_hit,
      l2_hit,
    )
  }
  let metrics = scene_entry.metrics
  let fs0 = options.font_size_dip * options.layout_scale
  let natural_w = metrics.width_em * fs0
  let mut fs = fs0
  let mut overflow = false
  match options.available_width_dip {
    Some(avail) =>
      if natural_w > avail {
        match options.shrink_policy {
          HorizontalScroll => overflow = true
          ShrinkToFit => if natural_w > 0.0 {
            fs = fs0 * (avail / natural_w)
          }
        }
      }
    None => ()
  }
  let t_vec0 = mathjax_now_us()
  let layout = mj_layout_with_font_size(
    scene_entry.scene, metrics, fs, overflow, [],
  )
  self.last_vector_build_us = (mathjax_now_us() - t_vec0).max(0L)
  let diag = mj_join_diags(scene_entry.diagnostics, "")
  mj_result(
    layout,
    "MathJax4",
    info.mathjax_version,
    "NewComputerModern",
    source_version,
    false,
    diag,
    l1_hit,
    l1_hit,
    l2_hit,
  )
}

///|
pub fn MathJaxEngine::layout(
  self : MathJaxEngine,
  source : @math_typeset.MathSource,
  options : @math_typeset.MathRenderOptions,
  source_version : Int64,
) -> MathTypesetResult {
  match source {
    @math_typeset.Latex(text) =>
      self.layout_latex(text, options, source_version)
    @math_typeset.Ast(_) => {
      let err = mj_error_layout(
        options,
        "UNSUPPORTED_SOURCE",
        "MathJaxEngine requires TeX source; Ast uses NativeMathEngine",
      )
      mj_result(
        err,
        "MathJax4",
        self.client.ready_info().mathjax_version,
        "NewComputerModern",
        source_version,
        false,
        err.diagnostics_line(),
        false,
        false,
        false,
      )
    }
  }
}

///|
pub fn MathJaxEngine::close(self : MathJaxEngine) -> Unit {
  if !self.closed {
    self.client.shutdown(800)
    self.closed = true
  }
}

///|
pub fn native_math_layout(
  source : String,
  options : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
) -> @math_typeset.MathLayout {
  @math_typeset.math_engine_layout(@math_typeset.Latex(source), options, measure)
}

///|
pub fn native_math_result(
  source : String,
  options : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
  source_version : Int64,
  fallback : Bool,
  diagnostic : String,
) -> MathTypesetResult {
  let layout = native_math_layout(source, options, measure)
  let diag = if layout.has_errors() {
    layout.diagnostics_line()
  } else {
    diagnostic
  }
  mj_result(
    layout,
    "Native430",
    "430",
    options.font_family,
    source_version,
    fallback,
    diag,
    false,
    false,
    false,
  )
}

///|
fn mj_worker_failure_code(code : String) -> Bool {
  code.has_prefix("WORKER_") ||
  code == "INTERNAL_ERROR" ||
  code == "INVALID_REQUEST" ||
  code == "INVALID_JSON" ||
  code == "OUTPUT_TOO_LARGE" ||
  code == "SVG_PARSE_ERROR" ||
  code == "UNSUPPORTED_VERSION" ||
  code == "UNSUPPORTED_OP"
}

///|
fn mj_first_layout_code(layout : @math_typeset.MathLayout) -> String {
  if layout.diagnostics.length() > 0 {
    layout.diagnostics[0].code
  } else {
    ""
  }
}

///|
pub struct MathTypesetService {
  priv mut jax : MathJaxEngine?
  priv preferred_mathjax : Bool
  priv fallback_active : Bool
  priv native_reason : String
  priv mut closed : Bool
}

///|
pub fn MathTypesetService::create(
  prefer_mathjax : Bool,
) -> MathTypesetService {
  if !prefer_mathjax {
    return {
      jax: None,
      preferred_mathjax: false,
      fallback_active: false,
      native_reason: "native engine selected by option",
      closed: false,
    }
  }
  let engine = MathJaxEngine::new()
  match engine.start(8000) {
    Ok(_) => {
      {
        jax: Some(engine),
        preferred_mathjax: true,
        fallback_active: false,
        native_reason: "",
        closed: false,
      }
    }
    Err(e) => {
      engine.close()
      {
        jax: None,
        preferred_mathjax: true,
        fallback_active: true,
        native_reason: "MathJax unavailable: " + e,
        closed: false,
      }
    }
  }
}

///|
pub fn MathTypesetService::is_mathjax_ready(
  self : MathTypesetService,
) -> Bool {
  match self.jax {
    Some(j) => j.is_ready()
    None => false
  }
}

///|
pub fn MathTypesetService::backend(self : MathTypesetService) -> MathBackend {
  match self.jax {
    Some(j) if j.is_ready() => MathBackendMathJax
    _ => MathBackendNative
  }
}

///|
pub fn MathTypesetService::engine_name(self : MathTypesetService) -> String {
  match self.jax {
    Some(_) if self.is_mathjax_ready() => "MathJax4"
    _ => "Native430"
  }
}

///|
pub fn MathTypesetService::engine_version(self : MathTypesetService) -> String {
  match self.jax {
    Some(j) if j.is_ready() => j.ready_info().mathjax_version
    _ => "430"
  }
}

///|
pub fn MathTypesetService::font_family(self : MathTypesetService) -> String {
  match self.jax {
    Some(_) if self.is_mathjax_ready() => "NewComputerModern"
    _ => "Segoe UI"
  }
}

///|
pub fn MathTypesetService::fallback(self : MathTypesetService) -> Bool {
  self.fallback_active || self.preferred_mathjax && !self.is_mathjax_ready()
}

///|
pub fn MathTypesetService::diagnostic(self : MathTypesetService) -> String {
  self.native_reason
}

///|
/// Status line required by R4.4 acceptance:
/// `engine=MathJax4 font=NewComputerModern worker=ready fallback=false`.
pub fn MathTypesetService::engine_status_line(
  self : MathTypesetService,
) -> String {
  match self.jax {
    Some(j) if j.is_ready() => {
      let info = j.ready_info()
      let ex = match info.ex_em {
        Some(v) => v
        None => 0.0
      }
      let axis = match info.axis_em {
        Some(v) => v
        None => 0.0
      }
      "engine=MathJax4 font=NewComputerModern worker=ready fallback=false " +
      "mathjax=\{info.mathjax_version} fontName=\{info.font} " +
      "exEm=\{ex} axisEm=\{axis} initMs=\{info.init_ms}"
    }
    _ => {
      let worker_state = if self.preferred_mathjax {
        "unavailable"
      } else {
        "disabled"
      }
      let fb = if self.fallback() {
        "true"
      } else {
        "false"
      }
      "engine=Native430 font=Segoe UI worker=\{worker_state} fallback=\{fb} " +
      "diag=\{self.native_reason}"
    }
  }
}

///|
pub fn MathTypesetService::cache_stats(
  self : MathTypesetService,
) -> MathCacheStats {
  match self.jax {
    Some(j) => j.cache_stats()
    None => {
      {
        l1_hits: 0L,
        l1_misses: 0L,
        l2_hits: 0L,
        l2_misses: 0L,
        l1_entries: 0,
        l2_entries: 0,
        l1_limit: 0,
        l2_limit: 0,
        worker_requests: 0L,
      }
    }
  }
}

///|
pub fn MathTypesetService::worker_working_set_bytes(
  self : MathTypesetService,
) -> Int64 {
  match self.jax {
    Some(j) => j.worker_working_set_bytes()
    None => 0L
  }
}

///|
/// Production typesetting entry. MathJax is preferred; explicit fallback is
/// recorded with engine_name=Native430 and fallback=true. A TeX syntax error
/// from MathJax is returned as a MathJax error and is never silently retried
/// on the native engine.
pub fn MathTypesetService::layout_latex(
  self : MathTypesetService,
  source : String,
  options : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
  source_version : Int64,
) -> MathTypesetResult {
  match self.jax {
    Some(j) if j.is_ready() => {
      let res = j.layout_latex(source, options, source_version)
      if res.layout.has_errors() {
        let code = mj_first_layout_code(res.layout)
        if mj_worker_failure_code(code) {
          let diag = "MathJax engine failure (" +
            code +
            "); explicit native fallback: " +
            res.diagnostic
          return native_math_result(
            source, options, measure, source_version, true, diag,
          )
        }
      }
      res
    }
    _ =>
      native_math_result(
        source,
        options,
        measure,
        source_version,
        self.fallback(),
        if self.native_reason.length() > 0 {
          self.native_reason
        } else {
          "MathJax worker not ready; native fallback"
        },
      )
  }
}

///|
pub fn MathTypesetService::layout_ast(
  self : MathTypesetService,
  root : @math_typeset.MathExprNode,
  source : String,
  options : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
  source_version : Int64,
) -> MathTypesetResult {
  let layout = @math_typeset.math_engine_layout(
    @math_typeset.Ast(root), options, measure,
  )
  mj_result(
    layout,
    "Native430",
    "430",
    options.font_family,
    source_version,
    self.fallback(),
    "Ast source uses NativeMathEngine",
    false,
    false,
    false,
  )
}

///|
pub fn MathTypesetService::clear_caches(self : MathTypesetService) -> Unit {
  match self.jax {
    Some(j) => {
      j.l1.clear()
      j.l1_order.clear()
      j.l2.clear()
      j.l2_order.clear()
      ignore(j)
    }
    None => ()
  }
}

///|
pub fn MathTypesetService::close(self : MathTypesetService) -> Unit {
  if !self.closed {
    match self.jax {
      Some(j) => j.close()
      None => ()
    }
    self.jax = None
    self.closed = true
  }
}

// --- R4.4-B1 asynchronous versioned request queue -------------------------

///|
fn mj_error_result(code : String, message : String, dv : Int64) -> MathJaxResult {
  {
    ok: false,
    svg: "",
    metrics: MathJaxMetrics::default(),
    error_code: code,
    error_message: message,
    diagnostics: [],
    document_version: dv,
  }
}

///|
fn MathJaxEngine::store_result_l1(
  self : MathJaxEngine,
  key : String,
  r : MathJaxResult,
) -> Unit {
  let entry : MjSvgEntry = {
    ok: r.ok,
    svg: r.svg,
    metrics: r.metrics,
    error_code: r.error_code,
    error_message: r.error_message,
    diagnostics: r.diagnostics,
  }
  self.put_l1(key, entry)
}

///|
pub fn MathJaxEngine::has_l1(
  self : MathJaxEngine,
  source : String,
  display : Bool,
) -> Bool {
  self.l1.contains(MathJaxEngine::cache_key(source, display))
}

///|
/// Queue an asynchronous typesetting request. Identical keys already cached,
/// inflight or queued are coalesced. Returns false when the worker is not
/// ready (caller can use explicit native fallback or retry later).
pub fn MathJaxEngine::submit_async(
  self : MathJaxEngine,
  source : String,
  display : Bool,
  document_version : Int64,
) -> Bool {
  if self.closed || !self.client.is_ready() {
    return false
  }
  let key = MathJaxEngine::cache_key(source, display)
  if self.l1.contains(key) {
    return true
  }
  if self.async_inflight_key == key {
    return true
  }
  for item in self.async_queue {
    if item.key == key {
      return true
    }
  }
  if source.trim().length() == 0 {
    self.store_result_l1(
      key,
      mj_error_result("TEX_PARSE_ERROR", "empty TeX source", document_version),
    )
    return true
  }
  if self.async_queue.length() >= 64 {
    ignore(self.async_queue.remove(0))
    self.async_dropped = self.async_dropped + 1L
  }
  self.async_queue.push({
    key,
    source,
    display,
    document_version,
    font_size_dip: if display {
      20.0
    } else {
      16.0
    },
  })
  true
}

///|
/// Non-blocking scheduler pump. Polls at most one inflight response, handles
/// bounded worker restart on crash, applies timeouts and dispatches queued
/// requests. Never blocks the UI thread on pipe reads.
pub fn MathJaxEngine::pump_async(self : MathJaxEngine) -> Int64 {
  let mut completed = 0L
  if !self.closed && !self.client.is_ready() {
    if self.worker_restarts < self.max_worker_restarts {
      self.worker_restarts = self.worker_restarts + 1
      self.client.close()
      match self.client.start(8000) {
        Ok(_) => self.last_async_error = "worker restarted after exit"
        Err(e) => self.last_async_error = "worker restart failed: " + e
      }
    } else if self.async_inflight_id != 0L || self.async_queue.length() > 0 {
      let msg = "MathJax worker failed and restart limit reached: " +
        self.last_async_error
      let inflight = self.async_inflight_item
      self.async_inflight_id = 0L
      self.async_inflight_key = ""
      self.async_inflight_item = None
      match inflight {
        Some(it) => {
          self.store_result_l1(
            it.key,
            mj_error_result("WORKER_EXITED", msg, it.document_version),
          )
          self.async_completed = self.async_completed + 1L
          completed = completed + 1L
        }
        None => ()
      }
      while self.async_queue.length() > 0 {
        let it = self.async_queue.remove(0)
        self.store_result_l1(
          it.key,
          mj_error_result("WORKER_EXITED", msg, it.document_version),
        )
        self.async_completed = self.async_completed + 1L
        completed = completed + 1L
      }
    }
  }
  let mut steps = 0
  while steps < 8 {
    steps = steps + 1
    let mut progressed = false
    if self.async_inflight_id != 0L {
      let id = self.async_inflight_id
      let dv = match self.async_inflight_item {
        Some(it) => it.document_version
        None => 0L
      }
      match self.client.poll_async(id, dv) {
        Response(r) => {
          let key = self.async_inflight_key
          self.store_result_l1(key, r)
          self.async_inflight_id = 0L
          self.async_inflight_key = ""
          self.async_inflight_item = None
          self.async_completed = self.async_completed + 1L
          completed = completed + 1L
          progressed = true
        }
        Closed(msg) => {
          self.last_async_error = msg
          let item = self.async_inflight_item
          self.async_inflight_id = 0L
          self.async_inflight_key = ""
          self.async_inflight_item = None
          let mut restarted = false
          if self.worker_restarts < self.max_worker_restarts {
            self.worker_restarts = self.worker_restarts + 1
            self.client.close()
            match self.client.start(8000) {
              Ok(_) => restarted = true
              Err(e) => {
                self.last_async_error = msg + "; restart failed: " + e
              }
            }
          }
          match item {
            Some(it) =>
              if restarted {
                // Retry the interrupted request first.
                let q : Array[MjAsyncItem] = [it]
                for old in self.async_queue {
                  q.push(old)
                }
                self.async_queue = q
              } else {
                self.store_result_l1(
                  it.key,
                  mj_error_result(
                    "WORKER_EXITED",
                    self.last_async_error,
                    it.document_version,
                  ),
                )
                self.async_completed = self.async_completed + 1L
                completed = completed + 1L
              }
            None => ()
          }
          progressed = true
        }
        NoResponse => {
          let now = mathjax_now_ms()
          if now - self.async_inflight_started_ms >
            self.request_timeout_ms.to_int64() {
            let item = self.async_inflight_item
            self.async_timeouts = self.async_timeouts + 1L
            self.last_async_error = "typeset request timed out"
            match item {
              Some(it) =>
                self.store_result_l1(
                  it.key,
                  mj_error_result(
                    "WORKER_TIMEOUT",
                    "MathJax typeset request timed out",
                    it.document_version,
                  ),
                )
              None => ()
            }
            self.async_inflight_id = 0L
            self.async_inflight_key = ""
            self.async_inflight_item = None
            self.async_completed = self.async_completed + 1L
            completed = completed + 1L
            progressed = true
          }
        }
      }
    }
    if self.async_inflight_id == 0L && self.client.is_ready() &&
      self.async_queue.length() > 0 {
      let item = self.async_queue.remove(0)
      let (id, err) = self.client.send_typeset_async(
        item.source, item.display, item.font_size_dip, item.document_version,
      )
      if id != 0L {
        self.async_inflight_id = id
        self.async_inflight_key = item.key
        self.async_inflight_item = Some(item)
        self.async_inflight_started_ms = mathjax_now_ms()
      } else {
        self.last_async_error = err
        self.store_result_l1(
          item.key,
          mj_error_result("WORKER_WRITE_FAILED", err, item.document_version),
        )
        self.async_completed = self.async_completed + 1L
        completed = completed + 1L
      }
      progressed = true
    }
    if !progressed {
      break
    }
  }
  completed
}

///|
pub fn MathJaxEngine::async_completed_count(self : MathJaxEngine) -> Int64 {
  self.async_completed
}

///|
pub fn MathJaxEngine::async_dropped_count(self : MathJaxEngine) -> Int64 {
  self.async_dropped
}

///|
pub fn MathJaxEngine::async_timeout_count(self : MathJaxEngine) -> Int64 {
  self.async_timeouts
}

///|
pub fn MathJaxEngine::worker_restart_count(self : MathJaxEngine) -> Int32 {
  self.worker_restarts
}

///|
pub fn MathJaxEngine::last_async_error(self : MathJaxEngine) -> String {
  self.last_async_error
}

///|
pub fn MathTypesetService::prefetch_async(
  self : MathTypesetService,
  source : String,
  display : Bool,
  document_version : Int64,
) -> Bool {
  match self.jax {
    Some(j) if j.is_ready() => j.submit_async(source, display, document_version)
    _ => false
  }
}

///|
pub fn MathTypesetService::pump_async(self : MathTypesetService) -> Int64 {
  match self.jax {
    Some(j) if !self.closed => j.pump_async()
    _ => 0L
  }
}

///|
/// Returns a layout only when it can be produced without blocking on worker
/// IPC (cache hit for MathJax, or native engine). Otherwise returns None and
/// the caller can render the last valid preview while the async request is in
/// flight.
pub fn MathTypesetService::layout_latex_cached(
  self : MathTypesetService,
  source : String,
  options : @math_typeset.MathRenderOptions,
  measure : &@c.Measure,
  source_version : Int64,
) -> MathTypesetResult? {
  match self.jax {
    Some(j) if j.is_ready() =>
      if j.has_l1(source, options.display_style) {
        Some(self.layout_latex(source, options, measure, source_version))
      } else {
        None
      }
    _ => Some(self.layout_latex(source, options, measure, source_version))
  }
}

///|
pub fn MathJaxEngine::has_pending_async(self : MathJaxEngine) -> Bool {
  self.async_inflight_id != 0L || self.async_queue.length() > 0
}

///|
pub fn MathTypesetService::has_pending_async(
  self : MathTypesetService,
) -> Bool {
  match self.jax {
    Some(j) if j.is_ready() => j.has_pending_async()
    _ => false
  }
}

///|
pub fn MathTypesetService::async_dropped_count(
  self : MathTypesetService,
) -> Int64 {
  match self.jax {
    Some(j) => j.async_dropped_count()
    None => 0L
  }
}

///|
pub fn MathTypesetService::async_timeout_count(
  self : MathTypesetService,
) -> Int64 {
  match self.jax {
    Some(j) => j.async_timeout_count()
    None => 0L
  }
}

///|
pub fn MathTypesetService::worker_restart_count(
  self : MathTypesetService,
) -> Int32 {
  match self.jax {
    Some(j) => j.worker_restart_count()
    None => 0
  }
}

///|
pub fn MathTypesetService::simulate_worker_crash_for_test(
  self : MathTypesetService,
) -> Unit {
  match self.jax {
    Some(j) => j.client.kill_process_for_test()
    None => ()
  }
}
