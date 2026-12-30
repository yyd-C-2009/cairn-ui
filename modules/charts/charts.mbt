// C08 chart logic: data domain normalization, linear mapping/inverse mapping,
// zoom/pan with anchored data point, nice tick generation and label overlap
// filtering via injected text measure. No real canvas is required.

///|
pub(all) struct ChartPoint {
  x : Double
  y : Double
}

///|
pub(all) struct ChartDomain {
  xmin : Double
  xmax : Double
  ymin : Double
  ymax : Double
}

///|
pub(all) struct ChartViewport {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub(all) struct Tick {
  value : Double
  pixel : Double
  label : String
  label_visible : Bool
}

///|
pub(all) struct ChartTransform {
  domain : ChartDomain
  viewport : ChartViewport
}

///|
fn chart_epsilon(span : Double) -> Double {
  let base = span.abs()
  let eps = base * 1.0e-9
  if eps > 0.0 {
    eps
  } else {
    1.0e-9
  }
}

///|
fn chart_expand_constant(lo : Double, hi : Double) -> (Double, Double) {
  if lo == hi {
    let d = if lo.abs() > 1.0 { lo.abs() * 1.0e-6 } else { 1.0e-6 }
    (lo - d, hi + d)
  } else {
    (lo, hi)
  }
}

///|
/// Domain from fixed points; non-finite points are ignored. Returns None for
/// an empty set; a constant axis is expanded by a small epsilon so mapping is
/// always invertible.
pub fn domain_from_points(points : Array[ChartPoint]) -> ChartDomain? {
  let mut seen = false
  let mut xmin = 0.0
  let mut xmax = 0.0
  let mut ymin = 0.0
  let mut ymax = 0.0
  for p in points {
    if @c.r3_is_finite(p.x) && @c.r3_is_finite(p.y) {
      if !seen {
        xmin = p.x
        xmax = p.x
        ymin = p.y
        ymax = p.y
        seen = true
      } else {
        xmin = xmin.min(p.x)
        xmax = xmax.max(p.x)
        ymin = ymin.min(p.y)
        ymax = ymax.max(p.y)
      }
    }
  }
  if !seen {
    None
  } else {
    let (ex0, ex1) = chart_expand_constant(xmin, xmax)
    let (ey0, ey1) = chart_expand_constant(ymin, ymax)
    Some({ xmin: ex0, xmax: ex1, ymin: ey0, ymax: ey1 })
  }
}

///|
pub fn ChartTransform::new(
  domain : ChartDomain,
  viewport : ChartViewport,
) -> Result[ChartTransform, String] {
  if !@c.r3_is_finite(domain.xmin) || !@c.r3_is_finite(domain.xmax) ||
    !@c.r3_is_finite(domain.ymin) || !@c.r3_is_finite(domain.ymax) {
    return Err("chart domain must be finite")
  }
  if domain.xmin > domain.xmax || domain.ymin > domain.ymax {
    return Err("chart domain min must not exceed max")
  }
  if !@c.r3_is_finite(viewport.x) || !@c.r3_is_finite(viewport.y) ||
    !@c.r3_is_finite(viewport.w) || !@c.r3_is_finite(viewport.h) ||
    viewport.w <= 0.0 || viewport.h <= 0.0 {
    return Err("chart viewport must be finite with positive size")
  }
  let (xmin, xmax) = chart_expand_constant(domain.xmin, domain.xmax)
  let (ymin, ymax) = chart_expand_constant(domain.ymin, domain.ymax)
  Ok({
    domain: { xmin, xmax, ymin, ymax },
    viewport,
  })
}

///|
pub fn ChartTransform::map_x(self : ChartTransform, x : Double) -> Double {
  let t = (x - self.domain.xmin) / (self.domain.xmax - self.domain.xmin)
  self.viewport.x + t * self.viewport.w
}

///|
pub fn ChartTransform::map_y(self : ChartTransform, y : Double) -> Double {
  let t = (y - self.domain.ymin) / (self.domain.ymax - self.domain.ymin)
  self.viewport.y + self.viewport.h - t * self.viewport.h
}

///|
pub fn ChartTransform::map_point(self : ChartTransform, p : ChartPoint) -> (Double, Double)? {
  if !@c.r3_is_finite(p.x) || !@c.r3_is_finite(p.y) {
    None
  } else {
    Some((self.map_x(p.x), self.map_y(p.y)))
  }
}

///|
pub fn ChartTransform::inverse_x(self : ChartTransform, px : Double) -> Double {
  let t = (px - self.viewport.x) / self.viewport.w
  self.domain.xmin + t * (self.domain.xmax - self.domain.xmin)
}

///|
pub fn ChartTransform::inverse_y(self : ChartTransform, py : Double) -> Double {
  let t = (self.viewport.y + self.viewport.h - py) / self.viewport.h
  self.domain.ymin + t * (self.domain.ymax - self.domain.ymin)
}

///|
pub fn ChartTransform::zoom_at(
  self : ChartTransform,
  factor : Double,
  anchor_px : Double,
  anchor_py : Double,
) -> Result[ChartTransform, String] {
  if !@c.r3_is_finite(factor) || factor <= 0.0 {
    return Err("zoom factor must be positive and finite")
  }
  let ax = self.inverse_x(anchor_px)
  let ay = self.inverse_y(anchor_py)
  let min_x_span = chart_epsilon(self.domain.xmax) * 1000.0
  let min_y_span = chart_epsilon(self.domain.ymax) * 1000.0
  let new_x_span = ((self.domain.xmax - self.domain.xmin) / factor).max(min_x_span)
  let new_y_span = ((self.domain.ymax - self.domain.ymin) / factor).max(min_y_span)
  let tx = (anchor_px - self.viewport.x) / self.viewport.w
  let ty = (self.viewport.y + self.viewport.h - anchor_py) / self.viewport.h
  let xmin = ax - tx * new_x_span
  let xmax = xmin + new_x_span
  let ymin = ay - ty * new_y_span
  let ymax = ymin + new_y_span
  ChartTransform::new(
    { xmin, xmax, ymin, ymax },
    self.viewport,
  )
}

///|
pub fn ChartTransform::pan_pixels(
  self : ChartTransform,
  dx : Double,
  dy : Double,
) -> Result[ChartTransform, String] {
  if !@c.r3_is_finite(dx) || !@c.r3_is_finite(dy) {
    return Err("pan delta must be finite")
  }
  let xspan = self.domain.xmax - self.domain.xmin
  let yspan = self.domain.ymax - self.domain.ymin
  let ddx = dx * xspan / self.viewport.w
  let ddy = dy * yspan / self.viewport.h
  ChartTransform::new(
    {
      xmin: self.domain.xmin - ddx,
      xmax: self.domain.xmax - ddx,
      ymin: self.domain.ymin + ddy,
      ymax: self.domain.ymax + ddy,
    },
    self.viewport,
  )
}

///|
fn nice_step(raw : Double) -> Double {
  if !(raw > 0.0) || !@c.r3_is_finite(raw) {
    return 1.0
  }
  let mut mag = 1.0
  while raw / mag >= 10.0 {
    mag = mag * 10.0
  }
  while raw / mag < 1.0 {
    mag = mag / 10.0
  }
  let n = raw / mag
  let nice = if n <= 1.0 {
    1.0
  } else if n <= 2.0 {
    2.0
  } else if n <= 5.0 {
    5.0
  } else {
    10.0
  }
  nice * mag
}

///|
fn tick_label(value : Double, step : Double) -> String {
  if step >= 1.0 {
    let rounded = value.round()
    if (value - rounded).abs() < 1.0e-9 {
      return rounded.to_int().to_string()
    }
  }
  let scaled = (value * 1000.0).round() / 1000.0
  scaled.to_string()
}

///|
pub fn compute_ticks(
  transform : ChartTransform,
  x_axis : Bool,
  target_count : Int32,
  measure : &@c.Measure,
  font_size : Double,
) -> Array[Tick] {
  let ticks : Array[Tick] = []
  if target_count <= 0 || !@c.r3_is_finite(font_size) || font_size <= 0.0 {
    return ticks
  }
  let lo = if x_axis { transform.domain.xmin } else { transform.domain.ymin }
  let hi = if x_axis { transform.domain.xmax } else { transform.domain.ymax }
  let span = hi - lo
  if !(span > 0.0) || !@c.r3_is_finite(span) {
    return ticks
  }
  let step = nice_step(span / target_count.to_double())
  let start = (lo / step).ceil() * step
  let mut last_label_end = -1.0e30
  let mut value = start
  let mut counter = 0
  while value <= hi + step * 1.0e-6 && counter < 256 {
    let pixel = if x_axis {
      transform.map_x(value)
    } else {
      transform.map_y(value)
    }
    let label = tick_label(value, step)
    let metric = measure.measure(label, font_size, 0.0)
    let mut visible = true
    if x_axis {
      if pixel < transform.viewport.x - 0.001 ||
        pixel + metric.width > transform.viewport.x + transform.viewport.w + 0.001 {
        visible = false
      } else if pixel < last_label_end {
        visible = false
      } else {
        last_label_end = pixel + metric.width + 4.0
      }
    } else {
      if pixel < transform.viewport.y - 0.001 ||
        pixel > transform.viewport.y + transform.viewport.h + 0.001 {
        visible = false
      } else if pixel + metric.height > last_label_end {
        last_label_end = pixel + metric.height + 2.0
      }
    }
    ticks.push({ value, pixel, label, label_visible: visible })
    value = value + step
    counter = counter + 1
  }
  ticks
}

///|
pub fn map_points(
  transform : ChartTransform,
  points : Array[ChartPoint],
) -> Array[(Int32, Double, Double)] {
  let out : Array[(Int32, Double, Double)] = []
  let mut i = 0
  while i < points.length() {
    let p = points[i]
    if @c.r3_is_finite(p.x) && @c.r3_is_finite(p.y) {
      out.push((i, transform.map_x(p.x), transform.map_y(p.y)))
    }
    i = i + 1
  }
  out
}
