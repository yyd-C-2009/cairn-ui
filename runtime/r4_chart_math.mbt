// R4.5 wiring: downsampling (C09) + chart transforms/ticks (C08) + canvas
// batching (D04) into DrawOps, and formula layout (C10) with the real
// DirectWrite measure into the same DisplayList command array.

///|
pub(all) struct R4ChartStats {
  raw_points : Int32
  visible_points : Int32
  sampled_points : Int32
  drawn_points : Int32
  drawn_segments : Int32
  segment_breaks : Int32
  min_index : Int32
  max_index : Int32
  min_y : Double
  max_y : Double
  canvas_batches : Int32
  canvas_lines : Int32
  cache_hits : Int32
  uploads : Int32
  resource_generation : Int32
  data_version : Int64
}

///|
pub struct R4ChartModel {
  priv points : Array[@downsampling.Sample]
  priv mut transform : @charts.ChartTransform
  priv domain : @charts.ChartDomain
  priv mut viewport : @charts.ChartViewport
  priv budget : Int32
  priv strategy : @downsampling.DownsampleStrategy
  priv canvas : @canvas.Canvas
  priv mut data_version : Int64
  priv mut resource_generation : Int32
  priv mut cache_valid : Bool
  priv mut cache_version : Int64
  priv mut cache_gen : Int32
  priv mut cache_domain : @charts.ChartDomain
  priv mut cache_viewport : @charts.ChartViewport
  priv mut cached_ops : Array[@c.DrawOp]
  priv mut cached_stats : R4ChartStats
  priv mut last_ops : Array[@c.DrawOp]
  priv mut last_stats : R4ChartStats
  priv mut last_commands : Array[@canvas.CanvasCommand]
  priv sorted_x : Bool
}

///|
pub fn r4_chart_stats_zero() -> R4ChartStats {
  {
    raw_points: 0,
    visible_points: 0,
    sampled_points: 0,
    drawn_points: 0,
    drawn_segments: 0,
    segment_breaks: 0,
    min_index: -1,
    max_index: -1,
    min_y: 0.0,
    max_y: 0.0,
    canvas_batches: 0,
    canvas_lines: 0,
    cache_hits: 0,
    uploads: 0,
    resource_generation: 1,
    data_version: 0L,
  }
}

///|
pub fn R4ChartModel::new(
  points : Array[@downsampling.Sample],
  domain : @charts.ChartDomain,
  viewport : @charts.ChartViewport,
  budget : Int32,
  strategy : @downsampling.DownsampleStrategy,
) -> Result[R4ChartModel, String] {
  if budget <= 0 {
    return Err("chart budget must be positive")
  }
  let transform = match @charts.ChartTransform::new(domain, viewport) {
    Err(e) => return Err("chart transform: " + e)
    Ok(t) => t
  }
  let canvas = match @canvas.Canvas::new(@canvas.CanvasBatchConfig::default()) {
    Err(e) => return Err("canvas: " + e)
    Ok(c) => c
  }
  // Static-data check done once: finite x, non-decreasing order (time series).
  let mut sorted_x = true
  let mut pi = 0
  while pi < points.length() {
    let px = points[pi].x
    if !@c.r3_is_finite(px) || (pi > 0 && px < points[pi - 1].x) {
      sorted_x = false
      break
    }
    pi = pi + 1
  }
  Ok({
    points,
    transform,
    domain,
    viewport,
    budget,
    strategy,
    canvas,
    data_version: 1L,
    resource_generation: 1,
    cache_valid: false,
    cache_version: 0L,
    cache_gen: 0,
    cache_domain: domain,
    cache_viewport: viewport,
    cached_ops: [],
    cached_stats: r4_chart_stats_zero(),
    last_ops: [],
    last_stats: r4_chart_stats_zero(),
    last_commands: [],
    sorted_x,
  })
}

///|
pub fn R4ChartModel::pan_pixels(self : R4ChartModel, dx : Double, dy : Double) -> Result[Unit, String] {
  let next = match self.transform.pan_pixels(dx, dy) {
    Err(e) => return Err("chart pan: " + e)
    Ok(t) => t
  }
  self.transform = next
  self.data_version = self.data_version + 1L
  Ok(())
}

///|
pub fn R4ChartModel::zoom_at(
  self : R4ChartModel,
  px : Double,
  py : Double,
  factor : Double,
) -> Result[Unit, String] {
  let next = match self.transform.zoom_at(factor, px, py) {
    Err(e) => return Err("chart zoom: " + e)
    Ok(t) => t
  }
  self.transform = next
  self.data_version = self.data_version + 1L
  Ok(())
}

///|
pub fn R4ChartModel::note_device_generation(self : R4ChartModel, generation : Int32) -> Unit {
  ignore(generation)
  self.resource_generation = self.canvas.invalidate_resources(true)
  self.cache_valid = false
}

///|
pub fn R4ChartModel::transform(self : R4ChartModel) -> @charts.ChartTransform {
  self.transform
}

///|
pub fn R4ChartModel::last_stats(self : R4ChartModel) -> R4ChartStats {
  self.last_stats
}

///|
/// Latest batching-planner command stream (for GPU canvas upload).
pub fn R4ChartModel::canvas_commands(self : R4ChartModel) -> Array[@canvas.CanvasCommand] {
  self.last_commands
}

///|
/// Invalidates the planner and GPU canvas data version (theme/zoom invalidation).
pub fn R4ChartModel::invalidate_canvas(self : R4ChartModel) -> Unit {
  self.data_version = self.data_version + 1L
  self.cache_valid = false
}

///|
pub fn R4ChartModel::viewport(self : R4ChartModel) -> @charts.ChartViewport {
  self.viewport
}

///|
pub fn R4ChartModel::last_ops(self : R4ChartModel) -> Array[@c.DrawOp] {
  self.last_ops
}

///|
/// Builds chart DrawOps: axes and ticks, then one polyline run per
/// DownsampleResult segment. Segments are never connected across missing
/// samples or gaps. Cached by (resource_generation, data_version, domain,
/// viewport) so repeated frames do no work; canvas stats report GPU batches.
pub fn R4ChartModel::build(
  self : R4ChartModel,
  measure : &@c.Measure,
  font_size : Double,
) -> Result[Array[@c.DrawOp], String] {
  let domain = self.transform.domain
  if self.cache_valid && self.cache_version == self.data_version &&
    self.cache_gen == self.resource_generation &&
    self.cache_domain.xmin == domain.xmin && self.cache_domain.xmax == domain.xmax &&
    self.cache_domain.ymin == domain.ymin && self.cache_domain.ymax == domain.ymax &&
    self.cache_viewport.x == self.viewport.x && self.cache_viewport.y == self.viewport.y &&
    self.cache_viewport.w == self.viewport.w && self.cache_viewport.h == self.viewport.h {
    let prev = self.cached_stats.cache_hits
    let stats = { ..self.cached_stats, cache_hits: prev + 1, uploads: 0 }
    self.cached_stats = stats
    self.last_stats = stats
    self.last_ops = self.cached_ops
    return Ok(self.cached_ops)
  }
  let ds_result = if self.sorted_x {
    @downsampling.downsample_sorted(
      self.points,
      domain.xmin,
      domain.xmax,
      self.budget,
      self.strategy,
    )
  } else {
    @downsampling.downsample(
      self.points,
      domain.xmin,
      domain.xmax,
      self.budget,
      self.strategy,
    )
  }
  let result = match ds_result {
    Err(e) => return Err("downsample: " + e)
    Ok(r) => r
  }
  let ops : Array[@c.DrawOp] = []
  let label_ops : Array[@c.DrawOp] = []
  let vp = self.viewport
  let axis_color = 0xFF556070U
  let grid_color = 0xFF2A3340U
  let line_color = 0xFF5BD6A6U
  let plot_rect : @c.Rect = { x: vp.x, y: vp.y, w: vp.w, h: vp.h }
  // Grid, axes and data geometry are clipped to the plot rect. Labels are
  // emitted after PopClip so they may live inside the chart outer rect while
  // still never drawing outside the component boundary.
  ops.push(@c.DrawOp::PushClip(plot_rect))
  ops.push(@c.DrawOp::Line(vp.x, vp.y, vp.x, vp.y + vp.h, 1.0, axis_color))
  ops.push(@c.DrawOp::Line(vp.x, vp.y + vp.h, vp.x + vp.w, vp.y + vp.h, 1.0, axis_color))
  for tick in @charts.compute_ticks(self.transform, true, 6, measure, font_size) {
    if tick.label_visible {
      let rx = tick.pixel
      ops.push(@c.DrawOp::Line(rx, vp.y, rx, vp.y + vp.h, 1.0, grid_color))
      let label_rect : @c.Rect = {
        x: rx + 2.0,
        y: vp.y + vp.h - font_size - 2.0,
        w: 60.0,
        h: font_size + 2.0,
      }
      label_ops.push(@c.DrawOp::Text(tick.label, label_rect, font_size, 0xFF9AA7B8U))
    }
  }
  for tick in @charts.compute_ticks(self.transform, false, 8, measure, font_size) {
    if tick.label_visible {
      let ry = tick.pixel
      ops.push(@c.DrawOp::Line(vp.x, ry, vp.x + vp.w, ry, 1.0, grid_color))
      let label_rect : @c.Rect = {
        x: vp.x + 2.0,
        y: ry + 1.0,
        w: 64.0,
        h: font_size + 2.0,
      }
      label_ops.push(@c.DrawOp::Text(tick.label, label_rect, font_size, 0xFF9AA7B8U))
    }
  }
  let mut sampled = 0
  let mut drawn = 0
  let mut segments = 0
  let mut breaks = 0
  let mut min_index = -1
  let mut max_index = -1
  let mut min_y = 0.0
  let mut max_y = 0.0
  let canvas_lines : Array[@canvas.CanvasLine] = []
  let mut visible_count = 0
  let mut i = 0
  while i < self.points.length() {
    let p = self.points[i]
    if p.x >= domain.xmin && p.x <= domain.xmax && p.y == p.y {
      visible_count = visible_count + 1
    }
    i = i + 1
  }
  let mut si = 0
  while si < result.segments.length() {
    let seg = result.segments[si]
    si = si + 1
    if seg.length() == 0 {
      continue
    }
    segments = segments + 1
    if si > 1 {
      breaks = breaks + 1
    }
    let mut prev_x = 0.0
    let mut prev_y = 0.0
    let mut have_prev = false
    for idx in seg {
      sampled = sampled + 1
      let p = self.points[idx]
      if p.y != p.y {
        have_prev = false
        continue
      }
      let mapped = self.transform.map_point({ x: p.x, y: p.y })
      match mapped {
        None => have_prev = false
        Some(mp) => {
          let mx = mp.0
          let my = mp.1
          if min_index < 0 || idx < min_index {
            min_index = idx
          }
          if max_index < 0 || idx > max_index {
            max_index = idx
          }
          if drawn == 0 || p.y < min_y {
            min_y = p.y
          }
          if drawn == 0 || p.y > max_y {
            max_y = p.y
          }
          if have_prev {
            match
              r4_clip_line(
                prev_x, prev_y, mx, my, plot_rect.x, plot_rect.y, plot_rect.w,
                plot_rect.h,
              ) {
              Some((cx1, cy1, cx2, cy2)) => {
                ops.push(
                  @c.DrawOp::Line(cx1, cy1, cx2, cy2, 1.0, line_color),
                )
                canvas_lines.push({
                  x1: cx1,
                  y1: cy1,
                  x2: cx2,
                  y2: cy2,
                  width: 1.0,
                  color: line_color,
                  group: si,
                })
              }
              None => ()
            }
            drawn = drawn + 1
          }
          prev_x = mx
          prev_y = my
          have_prev = true
        }
      }
    }
  }
  ops.push(@c.DrawOp::PopClip)
  for op in label_ops {
    ops.push(op)
  }
  ignore(self.canvas.set_clip(Some({ x: vp.x, y: vp.y, w: vp.w, h: vp.h })))
  let (canvas_commands, canvas_stats) = match
    self.canvas.build_commands_ex([], canvas_lines, [], self.resource_generation, self.data_version) {
    Ok(r) => r
    Err(e) => return Err("canvas build: " + e)
  }
  self.last_commands = canvas_commands
  let stats : R4ChartStats = {
    raw_points: self.points.length(),
    visible_points: visible_count,
    sampled_points: sampled,
    drawn_points: drawn,
    drawn_segments: segments,
    segment_breaks: breaks,
    min_index,
    max_index,
    min_y,
    max_y,
    canvas_batches: canvas_stats.batches,
    canvas_lines: canvas_stats.lines,
    cache_hits: canvas_stats.cache_hits,
    uploads: canvas_stats.uploads,
    resource_generation: canvas_stats.resource_generation,
    data_version: canvas_stats.data_version,
  }
  self.cache_valid = true
  self.cache_version = self.data_version
  self.cache_gen = self.resource_generation
  self.cache_domain = domain
  self.cache_viewport = self.viewport
  self.cached_ops = ops
  self.cached_stats = stats
  self.last_ops = ops
  self.last_stats = stats
  Ok(ops)
}

///|
/// Formula block: layout_math (measure then emit) with the real DirectWrite
/// measure, commands merged into the same DrawOp stream.
pub struct R4MathBlock {
  priv expr : @math_layout.MathExpr
}

///|
pub fn R4MathBlock::new(expr : @math_layout.MathExpr) -> R4MathBlock {
  { expr, }
}

///|
pub fn R4MathBlock::layout_with(
  self : R4MathBlock,
  font_size : Double,
  max_width : Double,
  measure : &@c.Measure,
) -> Result[@math_layout.MathBox, String] {
  if !@c.r3_is_finite(max_width) || max_width <= 0.0 {
    return Err("formula width must be finite and positive")
  }
  // Layout is in DIP. Only shrink formulas that exceed the available width.
  let natural = match @math_layout.layout_math(self.expr, font_size, 1.0, measure) {
    Err(e) => return Err("math layout: " + e)
    Ok(v) => v
  }
  if natural.width <= max_width {
    return Ok(natural)
  }
  let scale = max_width / natural.width
  match @math_layout.layout_math(self.expr, font_size, scale, measure) {
    Err(e) => Err("math layout: " + e)
    Ok(v) => Ok(v)
  }
}

///|
pub fn R4MathBlock::append_ops(
  self : R4MathBlock,
  font_size : Double,
  max_width : Double,
  measure : &@c.Measure,
  out : Array[@c.DrawOp],
) -> Result[@math_layout.MathBox, String] {
  let b = match self.layout_with(font_size, max_width, measure) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  for op in b.commands {
    out.push(op)
  }
  Ok(b)
}

///|
/// LaTeX source for the worksheet formula block (R4.3 math typesetter).
pub fn r4_latex_formula_sample() -> String {
  "y=\\frac{x^2}{a_n}"
}

///|
/// A recursive mixed formula exercising rows, fractions and scripts.
pub fn r4_sample_formula() -> @math_layout.MathExpr {
  @math_layout.MathExpr::Row([
    @math_layout.MathExpr::Glyph("y"),
    @math_layout.MathExpr::Glyph("="),
    @math_layout.MathExpr::Fraction(
      @math_layout.MathExpr::Sup(
        @math_layout.MathExpr::Glyph("x"),
        @math_layout.MathExpr::Glyph("2"),
      ),
      @math_layout.MathExpr::Sub(
        @math_layout.MathExpr::Glyph("a"),
        @math_layout.MathExpr::Glyph("n"),
      ),
    ),
  ])
}

///|
pub fn R4ChartModel::set_viewport(self : R4ChartModel, viewport : @charts.ChartViewport) -> Unit {
  let changed = self.viewport.x != viewport.x || self.viewport.y != viewport.y ||
    self.viewport.w != viewport.w || self.viewport.h != viewport.h
  if changed {
    match @charts.ChartTransform::new(self.transform.domain, viewport) {
      Err(_) => return
      Ok(next) => self.transform = next
    }
  }
  self.viewport = viewport
  self.cache_valid = false
  if changed {
    // Viewport change invalidates the cached command stream/GPU upload key.
    self.data_version = self.data_version + 1L
  }
}
///|
/// Liang–Barsky segment clipping against an axis-aligned rectangle. Returns
/// the clipped endpoints when the segment intersects the rectangle (including
/// segments that cross it with both endpoints outside), None when entirely
/// outside. Never clamps endpoints independently.
fn r4_clip_line(
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  rx : Double,
  ry : Double,
  rw : Double,
  rh : Double,
) -> (Double, Double, Double, Double)? {
  let xmin = rx
  let xmax = rx + rw
  let ymin = ry
  let ymax = ry + rh
  let dx = x2 - x1
  let dy = y2 - y1
  let p = [-dx, dx, -dy, dy]
  let q = [x1 - xmin, xmax - x1, y1 - ymin, ymax - y1]
  let mut t0 = 0.0
  let mut t1 = 1.0
  for i in 0..<4 {
    let pi = p[i]
    let qi = q[i]
    if pi == 0.0 {
      if qi < 0.0 {
        return None
      }
    } else {
      let r = qi / pi
      if pi < 0.0 {
        if r > t1 {
          return None
        }
        if r > t0 {
          t0 = r
        }
      } else {
        if r < t0 {
          return None
        }
        if r < t1 {
          t1 = r
        }
      }
    }
  }
  if t0 > t1 {
    return None
  }
  let cx1 = x1 + t0 * dx
  let cy1 = y1 + t0 * dy
  let cx2 = x1 + t1 * dx
  let cy2 = y1 + t1 * dy
  Some((cx1, cy1, cx2, cy2))
}
