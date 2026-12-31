// R4.3 vector geometry: 2D affine transforms, paths, exact Bezier bounds,
// stroke bounds and validation. All coordinates are document-local logical
// units (DIP at 96 dpi when mapped to a window). Device pixel conversion is
// applied once by the renderer, never in geometry code.

///|
pub fn vg_finite(x : Double) -> Bool {
  x - x == 0.0
}

///|
pub(all) struct VectorPoint {
  x : Double
  y : Double
}

///|
pub(all) struct VectorBounds {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub fn VectorBounds::empty() -> VectorBounds {
  // Negative size is the empty sentinel; a zero-sized point/line is valid.
  { x: 0.0, y: 0.0, w: -1.0, h: -1.0 }
}

///|
pub fn VectorBounds::from_rect(x : Double, y : Double, w : Double, h : Double) -> VectorBounds {
  { x, y, w, h }
}

///|
pub fn VectorBounds::right(self : VectorBounds) -> Double {
  self.x + self.w
}

///|
pub fn VectorBounds::bottom(self : VectorBounds) -> Double {
  self.y + self.h
}

///|
pub fn VectorBounds::is_empty(self : VectorBounds) -> Bool {
  self.w < 0.0 || self.h < 0.0
}

///|
pub fn VectorBounds::inflate(self : VectorBounds, amount : Double) -> VectorBounds {
  if self.is_empty() {
    return self
  }
  {
    x: self.x - amount,
    y: self.y - amount,
    w: self.w + amount * 2.0,
    h: self.h + amount * 2.0,
  }
}

///|
pub fn VectorBounds::union(self : VectorBounds, other : VectorBounds) -> VectorBounds {
  if self.is_empty() {
    return other
  }
  if other.is_empty() {
    return self
  }
  let x0 = self.x.min(other.x)
  let y0 = self.y.min(other.y)
  let x1 = self.right().max(other.right())
  let y1 = self.bottom().max(other.bottom())
  { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
}

///|
pub fn VectorBounds::contains_point(self : VectorBounds, x : Double, y : Double) -> Bool {
  x >= self.x && x <= self.right() && y >= self.y && y <= self.bottom()
}

///|
pub(all) struct VectorTransform {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
pub fn VectorTransform::identity() -> VectorTransform {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0 }
}

///|
pub fn VectorTransform::translate(tx : Double, ty : Double) -> VectorTransform {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty }
}

///|
pub fn VectorTransform::scale(sx : Double, sy : Double) -> VectorTransform {
  { a: sx, b: 0.0, c: 0.0, d: sy, e: 0.0, f: 0.0 }
}

///|
pub fn VectorTransform::rotate_deg(degrees : Double) -> VectorTransform {
  let r = degrees * 3.141592653589793 / 180.0
  let s = @math.sin(r)
  let c = @math.cos(r)
  { a: c, b: s, c: -s, d: c, e: 0.0, f: 0.0 }
}

///|
pub fn VectorTransform::skew_x_deg(degrees : Double) -> VectorTransform {
  let t = @math.tan(degrees * 3.141592653589793 / 180.0)
  { a: 1.0, b: 0.0, c: t, d: 1.0, e: 0.0, f: 0.0 }
}

///|
pub fn VectorTransform::skew_y_deg(degrees : Double) -> VectorTransform {
  let t = @math.tan(degrees * 3.141592653589793 / 180.0)
  { a: 1.0, b: t, c: 0.0, d: 1.0, e: 0.0, f: 0.0 }
}

///|
/// Matrix product: the returned transform applies `inner` first, then `outer`.
pub fn VectorTransform::mul(
  outer : VectorTransform,
  inner : VectorTransform,
) -> VectorTransform {
  {
    a: outer.a * inner.a + outer.c * inner.b,
    b: outer.b * inner.a + outer.d * inner.b,
    c: outer.a * inner.c + outer.c * inner.d,
    d: outer.b * inner.c + outer.d * inner.d,
    e: outer.a * inner.e + outer.c * inner.f + outer.e,
    f: outer.b * inner.e + outer.d * inner.f + outer.f,
  }
}

///|
pub fn VectorTransform::apply_point(
  self : VectorTransform,
  x : Double,
  y : Double,
) -> VectorPoint {
  { x: self.a * x + self.c * y + self.e, y: self.b * x + self.d * y + self.f }
}

///|
pub fn VectorTransform::determinant(self : VectorTransform) -> Double {
  self.a * self.d - self.b * self.c
}

///|
pub fn VectorTransform::is_finite(self : VectorTransform) -> Bool {
  vg_finite(self.a) && vg_finite(self.b) && vg_finite(self.c) &&
  vg_finite(self.d) && vg_finite(self.e) && vg_finite(self.f)
}

///|
pub fn VectorTransform::is_singular(self : VectorTransform) -> Bool {
  let det = self.determinant()
  !vg_finite(det) || det.abs() < 1.0e-12
}

///|
pub fn VectorTransform::invert(
  self : VectorTransform,
) -> VectorTransform? {
  let det = self.determinant()
  if !vg_finite(det) || det.abs() < 1.0e-12 {
    return None
  }
  let inv = 1.0 / det
  Some({
    a: self.d * inv,
    b: -self.b * inv,
    c: -self.c * inv,
    d: self.a * inv,
    e: (self.c * self.f - self.d * self.e) * inv,
    f: (self.b * self.e - self.a * self.f) * inv,
  })
}

///|
pub fn VectorTransform::inverse_apply_point(
  self : VectorTransform,
  x : Double,
  y : Double,
) -> VectorPoint? {
  match self.invert() {
    None => None
    Some(inv) => Some(inv.apply_point(x, y))
  }
}

///|
pub fn VectorTransform::transform_bounds(
  self : VectorTransform,
  b : VectorBounds,
) -> VectorBounds {
  if b.is_empty() {
    return VectorBounds::empty()
  }
  let p0 = self.apply_point(b.x, b.y)
  let p1 = self.apply_point(b.x + b.w, b.y)
  let p2 = self.apply_point(b.x, b.y + b.h)
  let p3 = self.apply_point(b.x + b.w, b.y + b.h)
  let min_x = p0.x.min(p1.x).min(p2.x).min(p3.x)
  let max_x = p0.x.max(p1.x).max(p2.x).max(p3.x)
  let min_y = p0.y.min(p1.y).min(p2.y).min(p3.y)
  let max_y = p0.y.max(p1.y).max(p2.y).max(p3.y)
  {
    x: min_x,
    y: min_y,
    w: if vg_finite(max_x - min_x) { max_x - min_x } else { 0.0 },
    h: if vg_finite(max_y - min_y) { max_y - min_y } else { 0.0 },
  }
}

///|
pub(all) enum VectorFillRule {
  NonZero
  EvenOdd
}

///|
pub(all) enum VectorCommand {
  MoveTo(Double, Double)
  LineTo(Double, Double)
  QuadraticBezierTo(Double, Double, Double, Double)
  CubicBezierTo(Double, Double, Double, Double, Double, Double)
  /// rx, ry, x-axis-rotation degrees, large-arc, sweep, end x, end y
  ArcTo(Double, Double, Double, Bool, Bool, Double, Double)
  ClosePath
}

///|
pub(all) struct VectorPath {
  commands : Array[VectorCommand]
}

///|
pub fn VectorPath::new() -> VectorPath {
  { commands: [] }
}

///|
pub fn VectorPath::from_commands(commands : Array[VectorCommand]) -> VectorPath {
  { commands }
}

///|
pub fn VectorPath::move_to(self : VectorPath, x : Double, y : Double) -> Unit {
  self.commands.push(MoveTo(x, y))
}

///|
pub fn VectorPath::line_to(self : VectorPath, x : Double, y : Double) -> Unit {
  self.commands.push(LineTo(x, y))
}

///|
pub fn VectorPath::quad_to(
  self : VectorPath,
  cx : Double,
  cy : Double,
  x : Double,
  y : Double,
) -> Unit {
  self.commands.push(QuadraticBezierTo(cx, cy, x, y))
}

///|
pub fn VectorPath::cubic_to(
  self : VectorPath,
  c1x : Double,
  c1y : Double,
  c2x : Double,
  c2y : Double,
  x : Double,
  y : Double,
) -> Unit {
  self.commands.push(CubicBezierTo(c1x, c1y, c2x, c2y, x, y))
}

///|
pub fn VectorPath::arc_to(
  self : VectorPath,
  rx : Double,
  ry : Double,
  rotation_deg : Double,
  large_arc : Bool,
  sweep : Bool,
  x : Double,
  y : Double,
) -> Unit {
  self.commands.push(ArcTo(rx, ry, rotation_deg, large_arc, sweep, x, y))
}

///|
pub fn VectorPath::close(self : VectorPath) -> Unit {
  self.commands.push(ClosePath)
}

///|
pub fn VectorPath::is_empty(self : VectorPath) -> Bool {
  self.commands.length() == 0
}

///|
fn vg_close(a : Double, b : Double) -> Bool {
  (a - b).abs() <= 1.0e-12 * a.abs().max(b.abs()).max(1.0)
}

///|
/// Converts an SVG endpoint-parameterized elliptical arc into cubic Bezier
/// segments (at most 4). Degenerate arcs (zero radius or coincident endpoints)
/// return an empty array; the caller treats zero radius as a straight line.
fn vg_arc_to_cubics(
  x1 : Double,
  y1 : Double,
  rx_in : Double,
  ry_in : Double,
  rotation_deg : Double,
  large_arc : Bool,
  sweep : Bool,
  x2 : Double,
  y2 : Double,
) -> Array[(Double, Double, Double, Double, Double, Double)] {
  let out : Array[(Double, Double, Double, Double, Double, Double)] = []
  if vg_close(x1, x2) && vg_close(y1, y2) {
    return out
  }
  let mut rx = rx_in.abs()
  let mut ry = ry_in.abs()
  if rx == 0.0 || ry == 0.0 || !vg_finite(rx) || !vg_finite(ry) {
    return out
  }
  let phi = rotation_deg * 3.141592653589793 / 180.0
  let cos_phi = @math.cos(phi)
  let sin_phi = @math.sin(phi)
  let dx2 = (x1 - x2) / 2.0
  let dy2 = (y1 - y2) / 2.0
  let x1p = cos_phi * dx2 + sin_phi * dy2
  let y1p = -sin_phi * dx2 + cos_phi * dy2
  let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
  if lambda > 1.0 {
    let s = lambda.sqrt()
    rx = rx * s
    ry = ry * s
  }
  let sign = if large_arc == sweep { -1.0 } else { 1.0 }
  let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
  let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
  let coef = if den == 0.0 {
    0.0
  } else {
    sign * (num / den).max(0.0).sqrt()
  }
  let cxp = coef * (rx * y1p / ry)
  let cyp = coef * (-ry * x1p / rx)
  let cx = cos_phi * cxp - sin_phi * cyp + (x1 + x2) / 2.0
  let cy = sin_phi * cxp + cos_phi * cyp + (y1 + y2) / 2.0
  let ux = (x1p - cxp) / rx
  let uy = (y1p - cyp) / ry
  let vx = (-x1p - cxp) / rx
  let vy = (-y1p - cyp) / ry
  let a1 = @math.atan2(uy, ux)
  let mut da = @math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
  if !sweep && da > 0.0 {
    da = da - 2.0 * 3.141592653589793
  } else if sweep && da < 0.0 {
    da = da + 2.0 * 3.141592653589793
  }
  let segments = if da.abs() <= 3.141592653589793 / 2.0 + 1.0e-9 {
    1
  } else if da.abs() <= 3.141592653589793 + 1.0e-9 {
    2
  } else {
    3
  }
  let seg_angle = da / segments.to_double()
  let k = (4.0 / 3.0) * @math.tan(seg_angle / 4.0)
  let mut angle = a1
  for _ in 0..<segments {
    let a_start = angle
    let a_end = angle + seg_angle
    let cos_s = @math.cos(a_start)
    let sin_s = @math.sin(a_start)
    let cos_e = @math.cos(a_end)
    let sin_e = @math.sin(a_end)
    let p1x = cos_s - k * sin_s
    let p1y = sin_s + k * cos_s
    let p2x = cos_e + k * sin_e
    let p2y = sin_e - k * cos_e
    let map_x = fn(px : Double, py : Double) -> Double {
      cos_phi * rx * px - sin_phi * ry * py + cx
    }
    let map_y = fn(px : Double, py : Double) -> Double {
      sin_phi * rx * px + cos_phi * ry * py + cy
    }
    out.push((
      map_x(p1x, p1y),
      map_y(p1x, p1y),
      map_x(p2x, p2y),
      map_y(p2x, p2y),
      map_x(cos_e, sin_e),
      map_y(cos_e, sin_e),
    ))
    angle = a_end
  }
  out
}

///|
/// Expands ArcTo commands into cubic Beziers for renderer/bounds consumers.
pub fn vector_path_expand_arcs(path : VectorPath) -> Array[VectorCommand] {
  let out : Array[VectorCommand] = []
  let mut cx = 0.0
  let mut cy = 0.0
  let mut has_current = false
  for cmd in path.commands {
    match cmd {
      MoveTo(x, y) => {
        out.push(cmd)
        cx = x
        cy = y
        has_current = true
      }
      LineTo(x, y) => {
        out.push(cmd)
        cx = x
        cy = y
      }
      QuadraticBezierTo(_, _, x, y) => {
        out.push(cmd)
        cx = x
        cy = y
      }
      CubicBezierTo(_, _, _, _, x, y) => {
        out.push(cmd)
        cx = x
        cy = y
      }
      ArcTo(rx, ry, rot, large, sweep, x, y) => {
        if !has_current {
          out.push(MoveTo(cx, cy))
          has_current = true
        }
        if rx == 0.0 || ry == 0.0 {
          out.push(LineTo(x, y))
        } else {
          let cubics = vg_arc_to_cubics(cx, cy, rx, ry, rot, large, sweep, x, y)
          if cubics.length() == 0 {
            out.push(LineTo(x, y))
          } else {
            for s in cubics {
              out.push(CubicBezierTo(s.0, s.1, s.2, s.3, s.4, s.5))
            }
          }
        }
        cx = x
        cy = y
      }
      ClosePath => out.push(ClosePath)
    }
  }
  out
}

///|
pub const VG_SERIALIZED_COMMAND_STRIDE : Int32 = 7

///|
/// Serializes a path into fixed-stride doubles for the native renderer:
/// [opcode, p0..p5] with opcode 0 move, 1 line, 2 quad, 3 cubic, 4 close.
/// Arc commands are expanded to cubic Beziers first.
pub fn vector_path_serialize(path : VectorPath) -> FixedArray[Double] {
  let expanded = vector_path_expand_arcs(path)
  let stride = VG_SERIALIZED_COMMAND_STRIDE
  let out = FixedArray::make(expanded.length() * stride, 0.0)
  let mut i = 0
  for cmd in expanded {
    let base = i * stride
    match cmd {
      MoveTo(x, y) => {
        out[base] = 0.0
        out[base + 1] = x
        out[base + 2] = y
      }
      LineTo(x, y) => {
        out[base] = 1.0
        out[base + 1] = x
        out[base + 2] = y
      }
      QuadraticBezierTo(cx, cy, x, y) => {
        out[base] = 2.0
        out[base + 1] = cx
        out[base + 2] = cy
        out[base + 3] = x
        out[base + 4] = y
      }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) => {
        out[base] = 3.0
        out[base + 1] = c1x
        out[base + 2] = c1y
        out[base + 3] = c2x
        out[base + 4] = c2y
        out[base + 5] = x
        out[base + 6] = y
      }
      ArcTo(_, _, _, _, _, _, _) => () // expanded above
      ClosePath => {
        out[base] = 4.0
      }
    }
    i = i + 1
  }
  out
}

///|
fn vg_fnv_mix(h : Int64, bits : Int64) -> Int64 {
  let mut x = h ^ (bits & 0xFFL)
  x = x * 1099511628211L
  for shift in [8, 16, 24, 32, 40, 48, 56] {
    x = (x ^ ((bits >> shift) & 0xFFL)) * 1099511628211L
  }
  x
}

///|
fn vg_hash_double(h : Int64, v : Double) -> Int64 {
  let bits = v.to_int64()
  vg_fnv_mix(h, bits)
}

///|
/// Stable 64-bit content key for a path + fill rule. Used as the renderer
/// geometry cache key; identical content yields identical keys across frames.
pub fn vector_path_key(path : VectorPath, rule : VectorFillRule) -> Int64 {
  let mut h = 1469598103934665603L
  h = vg_fnv_mix(h, match rule {
    NonZero => 1L
    EvenOdd => 2L
  })
  let expanded = vector_path_expand_arcs(path)
  h = vg_fnv_mix(h, expanded.length().to_int64())
  for cmd in expanded {
    match cmd {
      MoveTo(x, y) => {
        h = vg_fnv_mix(h, 10L)
        h = vg_hash_double(h, x)
        h = vg_hash_double(h, y)
      }
      LineTo(x, y) => {
        h = vg_fnv_mix(h, 11L)
        h = vg_hash_double(h, x)
        h = vg_hash_double(h, y)
      }
      QuadraticBezierTo(cx, cy, x, y) => {
        h = vg_fnv_mix(h, 12L)
        h = vg_hash_double(h, cx)
        h = vg_hash_double(h, cy)
        h = vg_hash_double(h, x)
        h = vg_hash_double(h, y)
      }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) => {
        h = vg_fnv_mix(h, 13L)
        h = vg_hash_double(h, c1x)
        h = vg_hash_double(h, c1y)
        h = vg_hash_double(h, c2x)
        h = vg_hash_double(h, c2y)
        h = vg_hash_double(h, x)
        h = vg_hash_double(h, y)
      }
      ArcTo(_, _, _, _, _, _, _) => ()
      ClosePath => h = vg_fnv_mix(h, 14L)
    }
  }
  h
}

///|
fn vg_bounds_add_point(b : VectorBounds, x : Double, y : Double) -> VectorBounds {
  if !vg_finite(x) || !vg_finite(y) {
    return b
  }
  if b.is_empty() {
    { x, y, w: 0.0, h: 0.0 }
  } else {
    let x0 = b.x.min(x)
    let y0 = b.y.min(y)
    let x1 = b.right().max(x)
    let y1 = b.bottom().max(y)
    { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
  }
}

///|
fn vg_quad_at(
  p0 : Double,
  p1 : Double,
  p2 : Double,
  t : Double,
) -> Double {
  let u = 1.0 - t
  u * u * p0 + 2.0 * u * t * p1 + t * t * p2
}

///|
fn vg_cubic_at(
  p0 : Double,
  p1 : Double,
  p2 : Double,
  p3 : Double,
  t : Double,
) -> Double {
  let u = 1.0 - t
  u * u * u * p0 + 3.0 * u * u * t * p1 + 3.0 * u * t * t * p2 + t * t * t * p3
}

///|
/// Adds a quadratic Bezier including its interior extreme point (t in (0,1)).
fn vg_bounds_quad(
  b : VectorBounds,
  x0 : Double,
  y0 : Double,
  cx : Double,
  cy : Double,
  x1 : Double,
  y1 : Double,
) -> VectorBounds {
  let mut out = vg_bounds_add_point(b, x0, y0)
  out = vg_bounds_add_point(out, x1, y1)
  // derivative: 2(1-t)(c-p0) + 2t(p1-c) = 0 -> t = (c-p0)/(2c-p0-p1)
  let dx = 2.0 * cx - x0 - x1
  if dx.abs() > 1.0e-12 {
    let t = (cx - x0) / (2.0 * cx - x0 - x1)
    if t > 0.0 && t < 1.0 {
      out = vg_bounds_add_point(out, vg_quad_at(x0, cx, x1, t), vg_quad_at(y0, cy, y1, t))
    }
  }
  let dy = 2.0 * cy - y0 - y1
  if dy.abs() > 1.0e-12 {
    let t = (cy - y0) / (2.0 * cy - y0 - y1)
    if t > 0.0 && t < 1.0 {
      out = vg_bounds_add_point(out, vg_quad_at(x0, cx, x1, t), vg_quad_at(y0, cy, y1, t))
    }
  }
  out
}

///|
fn vg_cubic_extrema_t(p0 : Double, p1 : Double, p2 : Double, p3 : Double) -> Array[Double] {
  let out : Array[Double] = []
  let a = 3.0 * (-p0 + 3.0 * p1 - 3.0 * p2 + p3)
  let b = 6.0 * (p0 - 2.0 * p1 + p2)
  let c = 3.0 * (p1 - p0)
  if a.abs() <= 1.0e-12 {
    if b.abs() > 1.0e-12 {
      let t = -c / b
      if t > 0.0 && t < 1.0 {
        out.push(t)
      }
    }
  } else {
    let disc = b * b - 4.0 * a * c
    if disc >= 0.0 {
      let s = disc.sqrt()
      let t1 = (-b + s) / (2.0 * a)
      let t2 = (-b - s) / (2.0 * a)
      if t1 > 0.0 && t1 < 1.0 {
        out.push(t1)
      }
      if t2 > 0.0 && t2 < 1.0 && (t2 - t1).abs() > 1.0e-12 {
        out.push(t2)
      }
    }
  }
  out
}

///|
fn vg_bounds_cubic(
  b : VectorBounds,
  x0 : Double,
  y0 : Double,
  c1x : Double,
  c1y : Double,
  c2x : Double,
  c2y : Double,
  x1 : Double,
  y1 : Double,
) -> VectorBounds {
  let mut out = vg_bounds_add_point(b, x0, y0)
  out = vg_bounds_add_point(out, x1, y1)
  for t in vg_cubic_extrema_t(x0, c1x, c2x, x1) {
    out = vg_bounds_add_point(out, vg_cubic_at(x0, c1x, c2x, x1, t), vg_cubic_at(y0, c1y, c2y, y1, t))
  }
  for t in vg_cubic_extrema_t(y0, c1y, c2y, y1) {
    out = vg_bounds_add_point(out, vg_cubic_at(x0, c1x, c2x, x1, t), vg_cubic_at(y0, c1y, c2y, y1, t))
  }
  out
}

///|
/// Exact geometric bounds of a path (Bezier interior extrema included).
/// Empty paths and paths with only non-finite coordinates return an empty
/// bounds; stroke expansion is reported separately by `path_stroke_bounds`.
pub fn path_geometry_bounds(path : VectorPath) -> VectorBounds {
  let mut b = VectorBounds::empty()
  let expanded = vector_path_expand_arcs(path)
  let mut cx = 0.0
  let mut cy = 0.0
  let mut sx = 0.0
  let mut sy = 0.0
  let mut have = false
  for cmd in expanded {
    match cmd {
      MoveTo(x, y) => {
        if vg_finite(x) && vg_finite(y) {
          cx = x
          cy = y
          sx = x
          sy = y
          have = true
          b = vg_bounds_add_point(b, x, y)
        } else {
          have = false
        }
      }
      LineTo(x, y) => {
        if have && vg_finite(x) && vg_finite(y) {
          b = vg_bounds_add_point(b, cx, cy)
          b = vg_bounds_add_point(b, x, y)
          cx = x
          cy = y
        } else if vg_finite(x) && vg_finite(y) {
          b = vg_bounds_add_point(b, x, y)
          cx = x
          cy = y
          sx = x
          sy = y
          have = true
        }
      }
      QuadraticBezierTo(qx, qy, x, y) =>
        if have && vg_finite(qx) && vg_finite(qy) && vg_finite(x) && vg_finite(y) {
          b = vg_bounds_quad(b, cx, cy, qx, qy, x, y)
          cx = x
          cy = y
        }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) =>
        if have && vg_finite(c1x) && vg_finite(c1y) && vg_finite(c2x) &&
          vg_finite(c2y) && vg_finite(x) && vg_finite(y) {
          b = vg_bounds_cubic(b, cx, cy, c1x, c1y, c2x, c2y, x, y)
          cx = x
          cy = y
        }
      ArcTo(_, _, _, _, _, _, _) => ()
      ClosePath =>
        if have {
          b = vg_bounds_add_point(b, sx, sy)
          cx = sx
          cy = sy
        }
    }
  }
  b
}

///|
pub fn VectorPath::geometry_bounds(self : VectorPath) -> VectorBounds {
  path_geometry_bounds(self)
}

///|
pub fn VectorPath::validate(self : VectorPath) -> Array[VectorDiagnostic] {
  let diags : Array[VectorDiagnostic] = []
  let mut idx = 0
  for cmd in self.commands {
    let ok = match cmd {
      MoveTo(x, y) | LineTo(x, y) => vg_finite(x) && vg_finite(y)
      QuadraticBezierTo(cx, cy, x, y) =>
        vg_finite(cx) && vg_finite(cy) && vg_finite(x) && vg_finite(y)
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) =>
        vg_finite(c1x) && vg_finite(c1y) && vg_finite(c2x) && vg_finite(c2y) &&
        vg_finite(x) && vg_finite(y)
      ArcTo(rx, ry, rot, _, _, x, y) =>
        vg_finite(rx) && vg_finite(ry) && vg_finite(rot) && vg_finite(x) &&
        vg_finite(y)
      ClosePath => true
    }
    if !ok {
      diags.push({
        code: "non_finite_coordinate",
        message: "path command \{idx} contains NaN or Infinity",
        severity: VectorDiagnosticSeverity::Error,
      })
    }
    idx = idx + 1
  }
  diags
}
