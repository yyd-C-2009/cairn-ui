// VectorView display widget state: fit modes, zoom at anchor, pan, reset,
// hit testing and production draw requests. Shared by SVG, math and chart
// scenes; never a separate rendering path.

///|
#borrow(path)
extern "C" fn svg_read_file_utf8(
  path : Bytes,
  max_bytes : Int32,
) -> Bytes = "cairn_svg_read_file_utf8"

///|
#derive(Eq, Debug)
pub(all) enum VectorFitMode {
  FitContain
  FitCover
  FitStretch
  OriginalSize
}

///|
pub(all) struct VectorView {
  scene : @vg.VectorScene
  mut viewport : @vg.VectorViewport
  mut fit_mode : VectorFitMode
  mut zoom : Double
  mut pan_x : Double
  mut pan_y : Double
  diagnostics : Array[SvgDiagnostic]
  title : String
}

///|
pub fn VectorView::from_scene(scene : @vg.VectorScene) -> VectorView {
  {
    scene,
    viewport: @vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0),
    fit_mode: FitContain,
    zoom: 1.0,
    pan_x: 0.0,
    pan_y: 0.0,
    diagnostics: [],
    title: "",
  }
}

///|
pub fn VectorView::from_document(doc : SvgDocument) -> VectorView {
  let v = VectorView::from_scene(doc.scene)
  let mode = if doc.preserve_aspect_ratio == "none" {
    FitStretch
  } else {
    FitContain
  }
  { ..v, fit_mode: mode, diagnostics: doc.diagnostics, title: doc.title }
}

///|
pub fn VectorView::from_svg(
  source : String,
  limits : SvgLimits,
) -> Result[VectorView, Array[SvgDiagnostic]] {
  match svg_parse(source, limits) {
    Err(diags) => Err(diags)
    Ok(doc) => Ok(VectorView::from_document(doc))
  }
}

///|
/// Reads a local SVG file through the bounded native reader and parses it.
pub fn VectorView::from_file(
  path : String,
  limits : SvgLimits,
) -> Result[VectorView, Array[SvgDiagnostic]] {
  let path_bytes = @utf8.encode(path)
  let bytes = svg_read_file_utf8(path_bytes, limits.max_bytes)
  if bytes.length() == 0 {
    return Err([
      {
        code: "file_read",
        message: "failed to read SVG file or file is empty: " + path,
      },
    ])
  }
  let source = @utf8.decode_lossy(bytes)
  VectorView::from_svg(source, limits)
}

///|
pub fn VectorView::set_viewport(
  self : VectorView,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.viewport = @vg.VectorViewport::new(x, y, w, h)
}

///|
pub fn VectorView::set_fit_mode(self : VectorView, mode : VectorFitMode) -> Unit {
  self.fit_mode = mode
}

///|
pub fn VectorView::set_zoom(self : VectorView, zoom : Double) -> Unit {
  if @vg.vg_finite(zoom) && zoom > 1.0e-4 && zoom < 1.0e5 {
    self.zoom = zoom
  }
}

///|
pub fn VectorView::pan(self : VectorView, dx : Double, dy : Double) -> Unit {
  if @vg.vg_finite(dx) && @vg.vg_finite(dy) {
    self.pan_x = self.pan_x + dx
    self.pan_y = self.pan_y + dy
  }
}

///|
pub fn VectorView::reset_view(self : VectorView) -> Unit {
  self.zoom = 1.0
  self.pan_x = 0.0
  self.pan_y = 0.0
}

///|
fn VectorView::base_transform(self : VectorView) -> @vg.VectorTransform {
  let vb = self.scene.logical_bounds()
  if vb.is_empty() || vb.w <= 0.0 || vb.h <= 0.0 {
    return @vg.VectorTransform::identity()
  }
  let vp = self.viewport
  let sx = if vp.w > 0.0 { vp.w / vb.w } else { 1.0 }
  let sy = if vp.h > 0.0 { vp.h / vb.h } else { 1.0 }
  match self.fit_mode {
    FitStretch => {
      let tx = vp.x - vb.x * sx
      let ty = vp.y - vb.y * sy
      { a: sx, b: 0.0, c: 0.0, d: sy, e: tx, f: ty }
    }
    OriginalSize => {
      let tx = vp.x + vp.w / 2.0 - (vb.x + vb.w / 2.0)
      let ty = vp.y + vp.h / 2.0 - (vb.y + vb.h / 2.0)
      @vg.VectorTransform::translate(tx, ty)
    }
    FitContain | FitCover => {
      let s = if self.fit_mode is FitContain {
        sx.min(sy)
      } else {
        sx.max(sy)
      }
      let tx = vp.x + (vp.w - vb.w * s) / 2.0 - vb.x * s
      let ty = vp.y + (vp.h - vb.h * s) / 2.0 - vb.y * s
      { a: s, b: 0.0, c: 0.0, d: s, e: tx, f: ty }
    }
  }
}

///|
/// Total transform from scene logical coordinates to destination DIP.
pub fn VectorView::transform(self : VectorView) -> @vg.VectorTransform {
  let base = self.base_transform()
  let vp = self.viewport
  let cx = vp.x + vp.w / 2.0
  let cy = vp.y + vp.h / 2.0
  let user = @vg.VectorTransform::translate(self.pan_x, self.pan_y)
    .mul(@vg.VectorTransform::translate(cx, cy))
    .mul(@vg.VectorTransform::scale(self.zoom, self.zoom))
    .mul(@vg.VectorTransform::translate(-cx, -cy))
  user.mul(base)
}

///|
/// Zoom around a viewport anchor point (e.g. mouse position) keeping the scene
/// point under the anchor fixed.
pub fn VectorView::zoom_at(
  self : VectorView,
  factor : Double,
  anchor_x : Double,
  anchor_y : Double,
) -> Unit {
  if !@vg.vg_finite(factor) || factor <= 0.0 {
    return
  }
  let new_zoom = (self.zoom * factor).max(1.0e-4).min(1.0e5)
  let current = self.transform()
  match current.inverse_apply_point(anchor_x, anchor_y) {
    None => ()
    Some(scene_pt) => {
      let base = self.base_transform()
      let u = base.apply_point(scene_pt.x, scene_pt.y)
      let vp = self.viewport
      let cx = vp.x + vp.w / 2.0
      let cy = vp.y + vp.h / 2.0
      let delta = self.zoom - new_zoom
      self.pan_x = self.pan_x + delta * (u.x - cx)
      self.pan_y = self.pan_y + delta * (u.y - cy)
      self.zoom = new_zoom
    }
  }
}

///|
pub fn VectorView::hit_test(self : VectorView, x : Double, y : Double) -> Bool {
  match self.transform().inverse_apply_point(x, y) {
    None => false
    Some(p) => self.scene.hit_test(p.x, p.y)
  }
}

///|
/// Scene point for a viewport point (for chart/vector data-space mapping).
pub fn VectorView::view_to_scene(self : VectorView, x : Double, y : Double) -> (Double, Double)? {
  match self.transform().inverse_apply_point(x, y) {
    None => None
    Some(p) => Some((p.x, p.y))
  }
}

///|
pub fn VectorView::scene_to_view(self : VectorView, x : Double, y : Double) -> (Double, Double) {
  let p = self.transform().apply_point(x, y)
  (p.x, p.y)
}

///|
pub fn VectorView::draw_request(
  self : VectorView,
  theme : @vg.VectorThemeColors,
) -> @vg.VectorDrawRequest {
  let flat = self.scene.flatten(theme)
  let vp = self.viewport
  let clip = @vg.VectorBounds::from_rect(vp.x, vp.y, vp.w.max(0.0), vp.h.max(0.0))
  @vg.VectorDrawRequest::new(flat, self.transform(), Some(clip))
}

///|
pub fn VectorView::to_svg(self : VectorView, options : @vg.VectorSvgOptions) -> String {
  self.scene.to_svg(options)
}
