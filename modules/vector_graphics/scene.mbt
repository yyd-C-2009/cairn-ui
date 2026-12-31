// R4.3 VectorScene: reusable document-local vector content independent of any
// math or SVG engine. Supports groups, nested clips, transforms, text and
// symbolic theme colors; flattens to a renderer-friendly representation with
// stable geometry cache keys.

///|
pub(all) struct VectorViewport {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub fn VectorViewport::new(x : Double, y : Double, w : Double, h : Double) -> VectorViewport {
  { x, y, w, h }
}

///|
pub fn VectorViewport::bounds(self : VectorViewport) -> VectorBounds {
  { x: self.x, y: self.y, w: self.w, h: self.h }
}

///|
#derive(Eq, Debug)
pub(all) enum VectorTextAnchor {
  AnchorStart
  AnchorMiddle
  AnchorEnd
}

///|
pub(all) struct VectorText {
  text : String
  x : Double
  y : Double
  font_size : Double
  font_family : String
  bold : Bool
  italic : Bool
  anchor : VectorTextAnchor
  letter_spacing : Double
}

///|
pub fn VectorText::new(
  text : String,
  x : Double,
  y : Double,
  font_size : Double,
) -> VectorText {
  {
    text,
    x,
    y,
    font_size,
    font_family: "Segoe UI",
    bold: false,
    italic: false,
    anchor: AnchorStart,
    letter_spacing: 0.0,
  }
}

///|
pub(all) struct VectorClip {
  path : VectorPath
  fill_rule : VectorFillRule
  transform : VectorTransform
}

///|
pub fn VectorClip::new(path : VectorPath, fill_rule : VectorFillRule) -> VectorClip {
  { path, fill_rule, transform: VectorTransform::identity() }
}

///|
pub(all) enum VectorItem {
  Shape(VectorPath, VectorStyle, VectorTransform)
  Group(Array[VectorItem], VectorTransform, VectorClip?)
  Text(VectorText, VectorBrush, VectorTransform)
}

///|
pub(all) struct VectorScene {
  view_box : VectorViewport
  items : Array[VectorItem]
  background : VectorBrush?
}

///|
pub fn VectorScene::new(view_box : VectorViewport) -> VectorScene {
  { view_box, items: [], background: None }
}

///|
pub fn VectorScene::add(self : VectorScene, item : VectorItem) -> Unit {
  self.items.push(item)
}

///|
pub fn VectorScene::add_shape(
  self : VectorScene,
  path : VectorPath,
  style : VectorStyle,
  transform : VectorTransform,
) -> Unit {
  self.items.push(Shape(path, style, transform))
}

///|
pub fn VectorScene::add_text(
  self : VectorScene,
  text : VectorText,
  color : VectorBrush,
  transform : VectorTransform,
) -> Unit {
  self.items.push(Text(text, color, transform))
}

///|
fn vector_text_metrics(text : VectorText) -> VectorBounds {
  let n = text.text.length().to_double()
  let width = (n * text.font_size * 0.55 + text.letter_spacing * n.max(0.0)).max(0.0)
  let ascent = text.font_size * 0.82
  let descent = text.font_size * 0.24
  let x0 = match text.anchor {
    AnchorStart => text.x
    AnchorMiddle => text.x - width / 2.0
    AnchorEnd => text.x - width
  }
  { x: x0, y: text.y - ascent, w: width, h: ascent + descent }
}

///|
fn vector_item_geometry_bounds(
  item : VectorItem,
  parent : VectorTransform,
) -> VectorBounds {
  match item {
    Shape(path, style, local) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        world.transform_bounds(path_geometry_bounds(path))
      }
    }
    Group(items, local, _) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        let mut out = VectorBounds::empty()
        for child in items {
          out = out.union(vector_item_geometry_bounds(child, world))
        }
        out
      }
    }
    Text(t, _, local) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        world.transform_bounds(vector_text_metrics(t))
      }
    }
  }
}

///|
fn vector_item_ink_bounds(
  item : VectorItem,
  parent : VectorTransform,
) -> VectorBounds {
  match item {
    Shape(path, style, local) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        let gb = path_geometry_bounds(path)
        let expanded = gb.inflate(style.stroke_expansion())
        world.transform_bounds(expanded)
      }
    }
    Group(items, local, _) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        let mut out = VectorBounds::empty()
        for child in items {
          out = out.union(vector_item_ink_bounds(child, world))
        }
        out
      }
    }
    Text(t, _, local) => {
      let world = parent.mul(local)
      if !world.is_finite() || world.is_singular() {
        VectorBounds::empty()
      } else {
        world.transform_bounds(vector_text_metrics(t))
      }
    }
  }
}

///|
/// Union of geometric outlines (no stroke expansion).
pub fn VectorScene::geometry_bounds(self : VectorScene) -> VectorBounds {
  let mut out = VectorBounds::empty()
  for item in self.items {
    out = out.union(vector_item_geometry_bounds(item, VectorTransform::identity()))
  }
  out
}

///|
/// Union of painted ink (geometry plus stroke expansion and text metrics).
/// Also used for fit-to-view calculations.
pub fn VectorScene::ink_bounds(self : VectorScene) -> VectorBounds {
  let mut out = VectorBounds::empty()
  for item in self.items {
    out = out.union(vector_item_ink_bounds(item, VectorTransform::identity()))
  }
  out
}

///|
/// Document logical bounds: the declared viewBox when valid, otherwise the
/// ink bounds.
pub fn VectorScene::logical_bounds(self : VectorScene) -> VectorBounds {
  let vb = self.view_box
  if vg_finite(vb.x) && vg_finite(vb.y) && vg_finite(vb.w) && vg_finite(vb.h) &&
    vb.w > 0.0 && vb.h > 0.0 {
    { x: vb.x, y: vb.y, w: vb.w, h: vb.h }
  } else {
    self.ink_bounds()
  }
}

///|
pub fn VectorScene::bounds(self : VectorScene) -> VectorBounds {
  self.ink_bounds()
}

///|
fn vector_validate_item(
  item : VectorItem,
  out : Array[VectorDiagnostic],
) -> Unit {
  match item {
    Shape(path, style, transform) => {
      if !transform.is_finite() {
        out.push({
          code: "non_finite_transform",
          message: "shape transform contains NaN or Infinity",
          severity: Error,
        })
      } else if transform.is_singular() {
        out.push({
          code: "singular_transform",
          message: "shape transform is singular and draws nothing",
          severity: Warning,
        })
      } else if path.commands.length() > 0 && path_geometry_bounds(path).is_empty() {
        let path_diags = path.validate()
        if path_diags.length() == 0 {
          out.push({
            code: "empty_geometry",
            message: "shape path has no finite geometry",
            severity: Warning,
          })
        }
      }
      for d in path.validate() {
        out.push(d)
      }
      for d in style.validate() {
        out.push(d)
      }
    }
    Group(items, transform, clip) => {
      if !transform.is_finite() {
        out.push({
          code: "non_finite_transform",
          message: "group transform contains NaN or Infinity",
          severity: Error,
        })
      } else if transform.is_singular() {
        out.push({
          code: "singular_transform",
          message: "group transform is singular and draws nothing",
          severity: Warning,
        })
      }
      match clip {
        None => ()
        Some(c) => {
          if !c.transform.is_finite() {
            out.push({
              code: "non_finite_transform",
              message: "clip transform contains NaN or Infinity",
              severity: Error,
            })
          }
          for d in c.path.validate() {
            out.push(d)
          }
          if c.path.commands.length() == 0 {
            out.push({
              code: "empty_clip",
              message: "clip path is empty",
              severity: Warning,
            })
          }
        }
      }
      for child in items {
        vector_validate_item(child, out)
      }
    }
    Text(t, _, transform) => {
      if !transform.is_finite() {
        out.push({
          code: "non_finite_transform",
          message: "text transform contains NaN or Infinity",
          severity: Error,
        })
      } else if transform.is_singular() {
        out.push({
          code: "singular_transform",
          message: "text transform is singular and draws nothing",
          severity: Warning,
        })
      }
      if !vg_finite(t.x) || !vg_finite(t.y) || !vg_finite(t.font_size) ||
        t.font_size <= 0.0 {
        out.push({
          code: "invalid_text",
          message: "text position/font size must be finite with positive size",
          severity: Error,
        })
      }
    }
  }
}

///|
pub fn VectorScene::validate(self : VectorScene) -> Array[VectorDiagnostic] {
  let out : Array[VectorDiagnostic] = []
  let vb = self.view_box
  if !vg_finite(vb.x) || !vg_finite(vb.y) || !vg_finite(vb.w) || !vg_finite(vb.h) {
    out.push({
      code: "non_finite_viewbox",
      message: "viewBox contains NaN or Infinity",
      severity: Error,
    })
  } else if vb.w < 0.0 || vb.h < 0.0 {
    out.push({
      code: "invalid_viewbox",
      message: "viewBox width/height must be non-negative",
      severity: Error,
    })
  }
  for item in self.items {
    vector_validate_item(item, out)
  }
  out
}

///|
pub fn VectorScene::validate_ok(self : VectorScene) -> Bool {
  for d in self.validate() {
    if d.is_error() {
      return false
    }
  }
  true
}

// ===================== flattening for renderer =====================

///|
pub(all) struct VectorResolvedStyle {
  fill : UInt32?
  stroke : UInt32?
  stroke_style : VectorStroke
}

///|
pub(all) struct VectorGeometry {
  key : Int64
  path : VectorPath
  fill_rule : VectorFillRule
}

///|
pub(all) enum VectorFlatOp {
  FlatShape(Int64, VectorResolvedStyle, VectorTransform)
  FlatText(VectorText, UInt32, VectorTransform)
  FlatPushClip(Int64, VectorTransform)
  FlatPopClip
}

///|
pub(all) struct VectorFlatScene {
  geometries : Array[VectorGeometry]
  ops : Array[VectorFlatOp]
}

///|
priv struct VectorFlattenState {
  geometries : Array[VectorGeometry]
  seen : Map[Int64, Unit]
  ops : Array[VectorFlatOp]
}

///|
fn VectorFlattenState::add_geometry(
  self : VectorFlattenState,
  path : VectorPath,
  rule : VectorFillRule,
) -> Int64 {
  let key = vector_path_key(path, rule)
  if !self.seen.contains(key) {
    self.seen.set(key, ())
    self.geometries.push({ key, path, fill_rule: rule })
  }
  key
}

///|
fn vector_flatten_items(
  state : VectorFlattenState,
  items : Array[VectorItem],
  parent : VectorTransform,
  theme : VectorThemeColors,
) -> Unit {
  for item in items {
    match item {
      Shape(path, style, local) => {
        let world = parent.mul(local)
        if !world.is_finite() || world.is_singular() || path.commands.length() == 0 {
          continue
        }
        let fill = match style.fill {
          None => None
          Some(b) =>
            match b.resolve(theme) {
              None => None
              Some(c) => {
                let with_alpha = vector_apply_opacity(c, style.opacity)
                if ((with_alpha >> 24) & 0xFFU) == 0U {
                  None
                } else {
                  Some(with_alpha)
                }
              }
            }
        }
        let stroke = match style.stroke {
          None => None
          Some(b) =>
            match b.resolve(theme) {
              None => None
              Some(c) => {
                let with_alpha = vector_apply_opacity(c, style.opacity)
                if ((with_alpha >> 24) & 0xFFU) == 0U || style.stroke_style.width <= 0.0 {
                  None
                } else {
                  Some(with_alpha)
                }
              }
            }
        }
        if fill is None && stroke is None {
          continue
        }
        let key = state.add_geometry(path, style.fill_rule)
        state.ops.push(
          FlatShape(key, { fill, stroke, stroke_style: style.stroke_style }, world),
        )
      }
      Group(children, local, clip) => {
        let world = parent.mul(local)
        if !world.is_finite() || world.is_singular() {
          continue
        }
        match clip {
          None => vector_flatten_items(state, children, world, theme)
          Some(c) => {
            let clip_world = world.mul(c.transform)
            if !clip_world.is_finite() || clip_world.is_singular() ||
              c.path.commands.length() == 0 {
              continue
            }
            let key = state.add_geometry(c.path, c.fill_rule)
            state.ops.push(FlatPushClip(key, clip_world))
            vector_flatten_items(state, children, world, theme)
            state.ops.push(FlatPopClip)
          }
        }
      }
      Text(t, brush, local) => {
        let world = parent.mul(local)
        if !world.is_finite() || world.is_singular() || t.text.length() == 0 {
          continue
        }
        match brush.resolve(theme) {
          None => ()
          Some(c) => state.ops.push(FlatText(t, c, world))
        }
      }
    }
  }
}

///|
/// Placement of a flattened scene in the destination coordinate space. The
/// optional clip_rect is in destination coordinates (DIP) and clips the whole
/// scene (used for component/block clipping).
pub(all) struct VectorDrawRequest {
  // Insert before this display-list command, or append after all commands.
  before_op : Int?
  scene : VectorFlatScene
  transform : VectorTransform
  clip_rect : VectorBounds?
}

///|
pub fn VectorDrawRequest::new(
  scene : VectorFlatScene,
  transform : VectorTransform,
  clip_rect : VectorBounds?,
) -> VectorDrawRequest {
  { scene, transform, clip_rect, before_op: None }
}

///|
pub fn VectorScene::flatten(self : VectorScene, theme : VectorThemeColors) -> VectorFlatScene {
  let state : VectorFlattenState = {
    geometries: [],
    seen: Map([]),
    ops: [],
  }
  if !vg_finite(self.view_box.w) || self.view_box.w < 0.0 ||
    !vg_finite(self.view_box.h) || self.view_box.h < 0.0 {
    return { geometries: [], ops: [] }
  }
  vector_flatten_items(state, self.items, VectorTransform::identity(), theme)
  { geometries: state.geometries, ops: state.ops }
}

// ===================== hit testing =====================

///|
fn vector_path_flatten_points(path : VectorPath, steps : Int32) -> Array[Array[(Double, Double)]] {
  let subpaths : Array[Array[(Double, Double)]] = []
  let mut current : Array[(Double, Double)] = []
  let mut cx = 0.0
  let mut cy = 0.0
  let mut sx = 0.0
  let mut sy = 0.0
  let mut have = false
  let expanded = vector_path_expand_arcs(path)
  for cmd in expanded {
    match cmd {
      MoveTo(x, y) => {
        if current.length() >= 2 {
          subpaths.push(current)
        }
        current = [(x, y)]
        cx = x
        cy = y
        sx = x
        sy = y
        have = true
      }
      LineTo(x, y) => {
        if !have {
          current = [(x, y)]
          sx = x
          sy = y
          have = true
        } else {
          current.push((x, y))
        }
        cx = x
        cy = y
      }
      QuadraticBezierTo(qx, qy, x, y) => {
        let x0 = cx
        let y0 = cy
        let n = steps.max(1)
        for i in 1..=n {
          let t = i.to_double() / n.to_double()
          let u = 1.0 - t
          let px = u * u * x0 + 2.0 * u * t * qx + t * t * x
          let py = u * u * y0 + 2.0 * u * t * qy + t * t * y
          current.push((px, py))
        }
        cx = x
        cy = y
      }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) => {
        let x0 = cx
        let y0 = cy
        let n = steps.max(1)
        for i in 1..=n {
          let t = i.to_double() / n.to_double()
          let u = 1.0 - t
          let px = u * u * u * x0 + 3.0 * u * u * t * c1x + 3.0 * u * t * t * c2x +
            t * t * t * x
          let py = u * u * u * y0 + 3.0 * u * u * t * c1y + 3.0 * u * t * t * c2y +
            t * t * t * y
          current.push((px, py))
        }
        cx = x
        cy = y
      }
      ArcTo(_, _, _, _, _, _, _) => ()
      ClosePath => {
        if have {
          current.push((sx, sy))
          cx = sx
          cy = sy
        }
      }
    }
  }
  if current.length() >= 2 {
    subpaths.push(current)
  }
  subpaths
}

///|
fn vector_span_contains(a : Double, b : Double, y : Double) -> Bool {
  (a > y) != (b > y)
}

///|
/// Point-in-path test using flattened polylines and the selected fill rule.
pub fn vector_path_contains(
  path : VectorPath,
  rule : VectorFillRule,
  x : Double,
  y : Double,
) -> Bool {
  let subpaths = vector_path_flatten_points(path, 16)
  let mut winding = 0
  let mut crossings = 0
  for sp in subpaths {
    for i = 0; i + 1 < sp.length(); i = i + 1 {
      let (x1, y1) = sp[i]
      let (x2, y2) = sp[i + 1]
      if vector_span_contains(y1, y2, y) {
        let t = (y - y1) / (y2 - y1)
        let ix = x1 + t * (x2 - x1)
        if ix > x {
          if y2 > y1 {
            winding = winding + 1
          } else {
            winding = winding - 1
          }
          crossings = crossings + 1
        }
      }
    }
  }
  match rule {
    NonZero => winding != 0
    EvenOdd => (crossings % 2) == 1
  }
}

///|
fn vector_point_near_path(
  path : VectorPath,
  x : Double,
  y : Double,
  tolerance : Double,
) -> Bool {
  let subpaths = vector_path_flatten_points(path, 16)
  let tol2 = tolerance * tolerance
  for sp in subpaths {
    for i = 0; i + 1 < sp.length(); i = i + 1 {
      let (x1, y1) = sp[i]
      let (x2, y2) = sp[i + 1]
      let dx = x2 - x1
      let dy = y2 - y1
      let len2 = dx * dx + dy * dy
      let t = if len2 <= 1.0e-18 {
        0.0
      } else {
        (((x - x1) * dx + (y - y1) * dy) / len2).max(0.0).min(1.0)
      }
      let px = x1 + t * dx
      let py = y1 + t * dy
      if (x - px) * (x - px) + (y - py) * (y - py) <= tol2 {
        return true
      }
    }
  }
  false
}

///|
fn vector_hit_item(item : VectorItem, x : Double, y : Double) -> Bool {
  match item {
    Shape(path, style, local) => {
      match local.inverse_apply_point(x, y) {
        None => false
        Some(p) => {
          let gb = path_geometry_bounds(path)
          if !gb.inflate(style.stroke_expansion()).contains_point(p.x, p.y) {
            return false
          }
          match style.fill {
            None => ()
            Some(Transparent) => ()
            Some(_) =>
              if vector_path_contains(path, NonZero, p.x, p.y) {
                return true
              }
          }
          match style.stroke {
            None => false
            Some(Transparent) => false
            Some(_) =>
              vector_point_near_path(
                path, p.x, p.y, style.stroke_style.width / 2.0 + 0.5,
              )
          }
        }
      }
    }
    Group(items, local, clip) => {
      match local.inverse_apply_point(x, y) {
        None => false
        Some(p) => {
          match clip {
            Some(c) =>
              match c.transform.inverse_apply_point(p.x, p.y) {
                None => return false
                Some(cp) =>
                  if !vector_path_contains(c.path, c.fill_rule, cp.x, cp.y) {
                    return false
                  }
              }
            None => ()
          }
          for child in items {
            if vector_hit_item(child, p.x, p.y) {
              return true
            }
          }
          false
        }
      }
    }
    Text(t, _, local) =>
      match local.inverse_apply_point(x, y) {
        None => false
        Some(p) => vector_text_metrics(t).contains_point(p.x, p.y)
      }
  }
}

///|
pub fn VectorScene::hit_test(self : VectorScene, x : Double, y : Double) -> Bool {
  if !vg_finite(x) || !vg_finite(y) {
    return false
  }
  for item in self.items {
    if vector_hit_item(item, x, y) {
      return true
    }
  }
  false
}
