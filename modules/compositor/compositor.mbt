// D05 compositor: layer tree scroll plans, texture reuse / exposed strips /
// full fallback, mock texture pool with eviction and device generation, and a
// software offscreen compositor to compare partial updates with full redraw.

///|
pub(all) struct Layer {
  id : Int32
  x : Double
  y : Double
  w : Double
  h : Double
  color : UInt32
  alpha : Double
  scale : Double
  generation : Int32
  children : Array[Int32]
}

///|
pub(all) struct CompositorPlan {
  reuse : Bool
  full_redraw : Bool
  redraw_area : Double
  retained_pixels : Int32
  strips : Array[@c.Rect]
  reason : String
}

///|
pub(all) struct PoolStats {
  live : Int32
  allocations : Int32
  evictions : Int32
  hits : Int32
  generation : Int32
}

///|
pub struct MockTexturePool {
  priv capacity : Int32
  priv mut entries : Array[(Int32, Int32)]
  priv mut allocations : Int32
  priv mut evictions : Int32
  priv mut hits : Int32
  priv mut generation : Int32
}

///|
pub fn MockTexturePool::new(
  capacity : Int32,
  generation : Int32,
) -> Result[MockTexturePool, String] {
  if capacity <= 0 || generation <= 0 {
    return Err("pool capacity/generation must be positive")
  }
  Ok({
    capacity,
    entries: [],
    allocations: 0,
    evictions: 0,
    hits: 0,
    generation,
  })
}

///|
pub fn MockTexturePool::ensure(
  self : MockTexturePool,
  layer_id : Int32,
  generation : Int32,
) -> Bool {
  if generation != self.generation {
    self.entries = []
    return false
  }
  for i in 0..<self.entries.length() {
    if self.entries[i].0 == layer_id {
      self.hits = self.hits + 1
      return true
    }
  }
  if self.entries.length() >= self.capacity {
    // Evict oldest entry (FIFO/LRU mock).
    let kept : Array[(Int32, Int32)] = []
    for i in 1..<self.entries.length() {
      kept.push(self.entries[i])
    }
    self.entries = kept
    self.evictions = self.evictions + 1
  }
  self.entries.push((layer_id, generation))
  self.allocations = self.allocations + 1
  true
}

///|
/// Whether `layer_id` currently has a resident texture in this pool at the
/// current device generation.
pub fn MockTexturePool::contains(
  self : MockTexturePool,
  layer_id : Int32,
) -> Bool {
  for i in 0..<self.entries.length() {
    if self.entries[i].0 == layer_id && self.entries[i].1 == self.generation {
      return true
    }
  }
  false
}

///|
pub fn MockTexturePool::device_lost(self : MockTexturePool) -> Int32 {
  self.generation = self.generation + 1
  self.entries = []
  self.generation
}

///|
pub fn MockTexturePool::stats(self : MockTexturePool) -> PoolStats {
  {
    live: self.entries.length(),
    allocations: self.allocations,
    evictions: self.evictions,
    hits: self.hits,
    generation: self.generation,
  }
}

///|
fn comp_full_plan(w : Double, h : Double, reason : String) -> CompositorPlan {
  {
    reuse: false,
    full_redraw: true,
    redraw_area: w * h,
    retained_pixels: 0,
    strips: [{ x: 0.0, y: 0.0, w, h, }],
    reason,
  }
}

///|
fn comp_valid_viewport(viewport_w : Double, viewport_h : Double) -> Bool {
  viewport_w.is_finite() &&
  viewport_h.is_finite() &&
  viewport_w > 0.0 &&
  viewport_h > 0.0
}

///|
fn comp_viewport_fallback(
  viewport_w : Double,
  viewport_h : Double,
  reason : String,
) -> CompositorPlan {
  let w = if viewport_w.is_finite() && viewport_w > 0.0 {
    viewport_w
  } else {
    0.0
  }
  let h = if viewport_h.is_finite() && viewport_h > 0.0 {
    viewport_h
  } else {
    0.0
  }
  comp_full_plan(w, h, reason)
}

///|
/// A semi-transparent overlay cannot be shifted through an opaque texture copy
/// with guaranteed correctness, so it forces a full redraw. Fully opaque and
/// fully transparent layers are safe.
fn comp_layer_overlay(layer : Layer) -> Bool {
  let a = layer.alpha
  a.is_nan() || (a > 0.0 && a < 1.0)
}

///|
fn comp_layers_overlay(layers : Array[Layer]) -> Bool {
  for layer in layers {
    if comp_layer_overlay(layer) {
      return true
    }
  }
  false
}

///|
/// Integer scroll delta planner. Intersection copy covers
/// [0, w - |dx|) x [0, h - |dy|) in the destination; the exposed strips below
/// tile the exact complement without overlap, so the corner is painted once.
fn comp_delta_plan(
  viewport_w : Double,
  viewport_h : Double,
  old_scroll_x : Double,
  old_scroll_y : Double,
  new_scroll_x : Double,
  new_scroll_y : Double,
) -> CompositorPlan {
  let dx = new_scroll_x - old_scroll_x
  let dy = new_scroll_y - old_scroll_y
  if dx == 0.0 && dy == 0.0 {
    return {
      reuse: true,
      full_redraw: false,
      redraw_area: 0.0,
      retained_pixels: (viewport_w * viewport_h).to_int(),
      strips: [],
      reason: "unchanged",
    }
  }
  if !new_scroll_x.is_finite() ||
    !new_scroll_y.is_finite() ||
    !dx.is_finite() ||
    !dy.is_finite() ||
    dx != dx.round() ||
    dy != dy.round() ||
    dx.abs() >= viewport_w ||
    dy.abs() >= viewport_h {
    return comp_full_plan(viewport_w, viewport_h, "fractional/large scroll")
  }
  let adx = dx.abs()
  let ady = dy.abs()
  let strips : Array[@c.Rect] = []
  if ady > 0.0 {
    let strip_h = ady.min(viewport_h)
    // Positive scroll shows lower world rows, exposing the bottom strip.
    let sy = if dy > 0.0 { viewport_h - strip_h } else { 0.0 }
    strips.push({ x: 0.0, y: sy, w: viewport_w, h: strip_h, })
  }
  if adx > 0.0 {
    let strip_w = adx.min(viewport_w)
    // Horizontal strip excludes the vertical strip band to avoid repainting
    // the corner twice on diagonal scrolls.
    let y0 = if dy > 0.0 { 0.0 } else { ady.min(viewport_h) }
    let hh = (viewport_h - ady).max(0.0)
    let sx = if dx > 0.0 { viewport_w - strip_w } else { 0.0 }
    strips.push({ x: sx, y: y0, w: strip_w, h: hh, })
  }
  let redraw_area = ady * viewport_w + adx * (viewport_h - ady).max(0.0)
  let retained = ((viewport_w - adx).max(0.0) * (viewport_h - ady).max(0.0)).to_int()
  {
    reuse: true,
    full_redraw: false,
    redraw_area,
    retained_pixels: retained,
    strips,
    reason: "reuse",
  }
}

///|
/// Plan a scroll update for one cached layer texture. Integer pixel scrolls
/// with unchanged scale/generation reuse the texture and redraw exposed strips;
/// reverse scrolls behave symmetrically; fractional offsets, scale changes,
/// transparent overlays, generation changes or pool eviction fall back to full
/// redraw. This compatibility entry point registers a missing texture as the
/// legacy software path did; use `plan_scroll_resident` or `plan_frame_scroll`
/// when a missing/evicted texture must force a full redraw.
pub fn plan_scroll(
  layer : Layer,
  old_scroll_x : Double,
  old_scroll_y : Double,
  new_scroll_x : Double,
  new_scroll_y : Double,
  viewport_w : Double,
  viewport_h : Double,
  pool : MockTexturePool,
  old_generation : Int32,
) -> CompositorPlan {
  if !comp_valid_viewport(viewport_w, viewport_h) {
    return comp_viewport_fallback(viewport_w, viewport_h, "zero viewport")
  }
  if !layer.scale.is_finite() || layer.scale != 1.0 {
    return comp_full_plan(viewport_w, viewport_h, "scale changed")
  }
  if layer.generation != old_generation || layer.generation != pool.generation {
    return comp_full_plan(viewport_w, viewport_h, "device generation")
  }
  if comp_layer_overlay(layer) {
    return comp_full_plan(viewport_w, viewport_h, "transparent overlay")
  }
  if !pool.ensure(layer.id, layer.generation) {
    return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
  }
  comp_delta_plan(
    viewport_w, viewport_h, old_scroll_x, old_scroll_y, new_scroll_x, new_scroll_y,
  )
}

///|
/// Strict single-layer scroll plan: the layer texture must already be resident
/// in the pool (missing or evicted textures force a full redraw).
pub fn plan_scroll_resident(
  layer : Layer,
  old_scroll_x : Double,
  old_scroll_y : Double,
  new_scroll_x : Double,
  new_scroll_y : Double,
  viewport_w : Double,
  viewport_h : Double,
  pool : MockTexturePool,
  old_generation : Int32,
) -> CompositorPlan {
  if !comp_valid_viewport(viewport_w, viewport_h) {
    return comp_viewport_fallback(viewport_w, viewport_h, "zero viewport")
  }
  if !layer.scale.is_finite() || layer.scale != 1.0 {
    return comp_full_plan(viewport_w, viewport_h, "scale changed")
  }
  if layer.generation != old_generation || layer.generation != pool.generation {
    return comp_full_plan(viewport_w, viewport_h, "device generation")
  }
  if comp_layer_overlay(layer) {
    return comp_full_plan(viewport_w, viewport_h, "transparent overlay")
  }
  if !pool.contains(layer.id) {
    return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
  }
  if !pool.ensure(layer.id, layer.generation) {
    return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
  }
  comp_delta_plan(
    viewport_w, viewport_h, old_scroll_x, old_scroll_y, new_scroll_x, new_scroll_y,
  )
}

///|
/// Frame-level scroll plan for a layer tree. Every layer's scale, generation,
/// residency and transparency is checked: any semi-transparent overlay, scale
/// change, generation mismatch, missing/evicted texture or non-integer/large
/// displacement forces a full redraw. Integer scrolls return exposed strips
/// whose area excludes the corner exactly once.
pub fn plan_frame_scroll(
  layers : Array[Layer],
  old_scroll_x : Double,
  old_scroll_y : Double,
  new_scroll_x : Double,
  new_scroll_y : Double,
  viewport_w : Double,
  viewport_h : Double,
  pool : MockTexturePool,
  old_generation : Int32,
) -> CompositorPlan {
  if !comp_valid_viewport(viewport_w, viewport_h) {
    return comp_viewport_fallback(viewport_w, viewport_h, "zero viewport")
  }
  for layer in layers {
    if !layer.scale.is_finite() || layer.scale != 1.0 {
      return comp_full_plan(viewport_w, viewport_h, "scale changed")
    }
  }
  for layer in layers {
    if layer.generation != old_generation || layer.generation != pool.generation {
      return comp_full_plan(viewport_w, viewport_h, "device generation")
    }
  }
  if comp_layers_overlay(layers) {
    return comp_full_plan(viewport_w, viewport_h, "transparent overlay")
  }
  for layer in layers {
    if !pool.contains(layer.id) {
      return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
    }
  }
  for layer in layers {
    if !pool.ensure(layer.id, layer.generation) {
      return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
    }
  }
  comp_delta_plan(
    viewport_w, viewport_h, old_scroll_x, old_scroll_y, new_scroll_x, new_scroll_y,
  )
}

///|
fn comp_blend(dst : UInt32, src : UInt32, src_a : Double) -> UInt32 {
  let sa = ((src >> 24) & 0xFFU).to_double() / 255.0 * src_a
  if sa <= 0.0 {
    return dst
  }
  let da = ((dst >> 24) & 0xFFU).to_double() / 255.0
  let out_a = sa + da * (1.0 - sa)
  if out_a <= 0.0 {
    return 0U
  }
  let mut out = 0U
  for shift in [16, 8, 0] {
    let sc = ((src >> shift) & 0xFFU).to_double()
    let dc = ((dst >> shift) & 0xFFU).to_double()
    let c = (sc * sa + dc * da * (1.0 - sa)) / out_a
    out = out | (c.round().to_int().max(0).min(255).to_uint() << shift)
  }
  out | ((out_a * 255.0).round().to_int().max(0).min(255).to_uint() << 24)
}

///|
fn comp_sample_pixel(
  layers : Array[Layer],
  wx : Double,
  wy : Double,
  bg : UInt32,
) -> UInt32 {
  let mut color = bg
  for layer in layers {
    if wx >= layer.x &&
      wx < layer.x + layer.w &&
      wy >= layer.y &&
      wy < layer.y + layer.h {
      color = comp_blend(color, layer.color, layer.alpha.max(0.0).min(1.0))
    }
  }
  color
}

///|
fn comp_paint_region(
  buf : Array[UInt32],
  w : Int32,
  h : Int32,
  layers : Array[Layer],
  scroll_x : Double,
  scroll_y : Double,
  region : @c.Rect,
  bg : UInt32,
) -> Unit {
  let x0 = region.x.floor().to_int().max(0)
  let y0 = region.y.floor().to_int().max(0)
  let x1 = (region.x + region.w).ceil().to_int().min(w)
  let y1 = (region.y + region.h).ceil().to_int().min(h)
  let mut py = y0
  while py < y1 {
    let mut px = x0
    while px < x1 {
      let wx = px.to_double() + scroll_x
      let wy = py.to_double() + scroll_y
      buf[py * w + px] = comp_sample_pixel(layers, wx, wy, bg)
      px = px + 1
    }
    py = py + 1
  }
}

///|
/// Allocation-free bounds validation for a pixel-aligned render region.
/// Coordinates must be finite and representable as Int32; width/height deltas
/// are computed in Int64 before being checked against an Int32 target.
fn comp_checked_region_bounds(
  region : @c.Rect,
) -> Result[(Int32, Int32, Int32, Int32), String] {
  if !region.x.is_finite() ||
    !region.y.is_finite() ||
    !region.w.is_finite() ||
    !region.h.is_finite() {
    return Err("render region coordinates must be finite")
  }
  if region.w < 0.0 || region.h < 0.0 {
    return Err("render region width/height must be non-negative")
  }
  let rx1 = region.x + region.w
  let ry1 = region.y + region.h
  if !rx1.is_finite() || !ry1.is_finite() {
    return Err("render region extent is not finite")
  }
  let min_d = -2147483648.0
  let max_d = 2147483647.0
  if region.x < min_d ||
    region.x > max_d ||
    region.y < min_d ||
    region.y > max_d ||
    rx1 < min_d ||
    rx1 > max_d ||
    ry1 < min_d ||
    ry1 > max_d {
    return Err("render region coordinates exceed Int32 range")
  }
  let x0 = region.x.floor().to_int()
  let y0 = region.y.floor().to_int()
  let x1 = rx1.ceil().to_int()
  let y1 = ry1.ceil().to_int()
  if x1 < x0 || y1 < y0 {
    return Err("render region bounds are invalid")
  }
  let rw64 : Int64 = x1.to_int64() - x0.to_int64()
  let rh64 : Int64 = y1.to_int64() - y0.to_int64()
  if rw64 < 0L ||
    rh64 < 0L ||
    rw64 > COMPOSITOR_MAX_I32.to_int64() ||
    rh64 > COMPOSITOR_MAX_I32.to_int64() {
    return Err("render region size overflows Int32")
  }
  let rw = rw64.to_int()
  let rh = rh64.to_int()
  if rw.to_int64() != rw64 || rh.to_int64() != rh64 {
    return Err("render region size conversion to Int32 failed")
  }
  Ok((x0, y0, rw, rh))
}

///|
/// Checked entry for rendering one pixel-aligned rectangle. Returns an error
/// without allocating when the region or its pixel/byte count is invalid or
/// exceeds the D3D11 device dimension limit.
pub fn render_region_checked(
  layers : Array[Layer],
  scroll_x : Double,
  scroll_y : Double,
  region : @c.Rect,
  bg : UInt32,
) -> Result[Array[UInt32], String] {
  let (x0, y0, rw, rh) = match comp_checked_region_bounds(region) {
    Ok(bounds) => bounds
    Err(e) => return Err(e)
  }
  if rw == 0 || rh == 0 {
    let empty : Array[UInt32] = []
    return Ok(empty)
  }
  let layout = match checked_texture_layout(rw, rh) {
    Ok(l) => l
    Err(e) => return Err("render region size invalid: " + e)
  }
  let out : Array[UInt32] = Array::make(layout.pixels, bg)
  let mut ly = 0
  while ly < rh {
    let mut lx = 0
    while lx < rw {
      let wx = (x0 + lx).to_double() + scroll_x
      let wy = (y0 + ly).to_double() + scroll_y
      out[ly * rw + lx] = comp_sample_pixel(layers, wx, wy, bg)
      lx = lx + 1
    }
    ly = ly + 1
  }
  Ok(out)
}

///|
/// Render one pixel-aligned rectangle into a tightly packed buffer of size
/// ceil(w) x ceil(h). Exposed strips use this to upload only the damaged region
/// to a GPU texture.
///
/// Legacy entry: invalid dimensions, non-finite coordinates, overflow or an
/// oversized region abort with the validation message instead of wrapping or
/// attempting a huge allocation. Use `render_region_checked` for a `Result`.
pub fn render_region(
  layers : Array[Layer],
  scroll_x : Double,
  scroll_y : Double,
  region : @c.Rect,
  bg : UInt32,
) -> Array[UInt32] {
  match render_region_checked(layers, scroll_x, scroll_y, region, bg) {
    Ok(out) => out
    Err(e) => abort("render_region: " + e)
  }
}

///|
/// Checked full-frame render. Validates width/height positivity, the 16384
/// device limit, the Int32 pixel/byte targets and the division upper bound
/// before allocating the tightly packed buffer.
pub fn render_full_checked(
  layers : Array[Layer],
  w : Int32,
  h : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Result[Array[UInt32], String] {
  let layout = match checked_texture_layout(w, h) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  let buf : Array[UInt32] = Array::make(layout.pixels, bg)
  comp_paint_region(
    buf,
    w,
    h,
    layers,
    scroll_x,
    scroll_y,
    { x: 0.0, y: 0.0, w: w.to_double(), h: h.to_double(), },
    bg,
  )
  Ok(buf)
}

///|
/// Legacy full-frame render. Invalid/overflowing dimensions abort with the
/// validation message (the old `(w * h).to_int()` could wrap or allocate a
/// huge buffer); use `render_full_checked` for a recoverable `Result`.
pub fn render_full(
  layers : Array[Layer],
  w : Int32,
  h : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Array[UInt32] {
  match render_full_checked(layers, w, h, scroll_x, scroll_y, bg) {
    Ok(buf) => buf
    Err(e) => abort("render_full: " + e)
  }
}

///|
/// Checked incremental update using a previous buffer and compositor plan.
/// Full-redraw plans delegate to `render_full_checked` without touching
/// `prev`. Reuse plans validate width/height and the actual `prev` buffer
/// length, validate finite in-viewport scroll deltas, then shift retained
/// pixels and repaint exposed strips.
pub fn render_incremental_checked(
  prev : Array[UInt32],
  prev_scroll_x : Double,
  prev_scroll_y : Double,
  layers : Array[Layer],
  plan : CompositorPlan,
  w : Int32,
  h : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Result[Array[UInt32], String] {
  let layout = match checked_texture_layout(w, h) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  if plan.full_redraw || !plan.reuse {
    return render_full_checked(layers, w, h, scroll_x, scroll_y, bg)
  }
  match checked_previous_buffer_length(prev.length(), w, h) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let dx = match comp_checked_scroll_delta(scroll_x - prev_scroll_x, w) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  let dy = match comp_checked_scroll_delta(scroll_y - prev_scroll_y, h) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  let out : Array[UInt32] = Array::make(layout.pixels, bg)
  let mut y = 0
  while y < h {
    let mut x = 0
    while x < w {
      let sx = x + dx
      let sy = y + dy
      if sx >= 0 && sx < w && sy >= 0 && sy < h {
        out[y * w + x] = prev[sy * w + sx]
      }
      x = x + 1
    }
    y = y + 1
  }
  for r in plan.strips {
    comp_paint_region(out, w, h, layers, scroll_x, scroll_y, r, bg)
  }
  Ok(out)
}

///|
/// Incremental update using a previous buffer and compositor plan: reuse shifts
/// retained pixels by integer scroll delta and repaints only exposed strips.
///
/// Legacy entry: invalid dimensions, an undersized `prev` buffer or an
/// out-of-range scroll delta abort with the validation message; use
/// `render_incremental_checked` for a recoverable `Result`. Full-redraw plans
/// still ignore `prev`, matching the previous behavior.
pub fn render_incremental(
  prev : Array[UInt32],
  prev_scroll_x : Double,
  prev_scroll_y : Double,
  layers : Array[Layer],
  plan : CompositorPlan,
  w : Int32,
  h : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Array[UInt32] {
  match
    render_incremental_checked(
      prev, prev_scroll_x, prev_scroll_y, layers, plan, w, h, scroll_x, scroll_y,
      bg,
    ) {
    Ok(out) => out
    Err(e) => abort("render_incremental: " + e)
  }
}

///|
/// First-pixel comparison result used by software and GPU parity checks. When
/// `different` is true, `x`/`y` locate the first mismatch (in `width`-wide row
/// order), `expected`/`actual` hold the two ARGB values there, and
/// `mismatch_count` counts all differing pixels.
pub(all) struct PixelDiff {
  different : Bool
  x : Int32
  y : Int32
  index : Int32
  expected : UInt32
  actual : UInt32
  mismatch_count : Int32
}

///|
pub fn PixelDiff::describe(self : PixelDiff) -> String {
  if !self.different {
    return "identical"
  }
  "first diff at (\{self.x},\{self.y}) index=\{self.index} expected=0x\{self.expected.to_string(radix=16)} actual=0x\{self.actual.to_string(radix=16)} mismatches=\{self.mismatch_count}"
}

///|
pub fn compare_pixels(
  expected : Array[UInt32],
  actual : Array[UInt32],
  width : Int32,
) -> PixelDiff {
  let n = expected.length().min(actual.length())
  let mut first = -1
  let mut mismatches = 0
  for i in 0..<n {
    if expected[i] != actual[i] {
      if first < 0 {
        first = i
      }
      mismatches = mismatches + 1
    }
  }
  let length_diff = expected.length() != actual.length()
  if first >= 0 || length_diff {
    let idx = if first >= 0 { first } else { n }
    let ex = if idx < expected.length() { expected[idx] } else { 0U }
    let ac = if idx < actual.length() { actual[idx] } else { 0U }
    let x = if width > 0 { idx % width } else { -1 }
    let y = if width > 0 { idx / width } else { -1 }
    {
      different: true,
      x,
      y,
      index: idx,
      expected: ex,
      actual: ac,
      mismatch_count: if mismatches > 0 {
        mismatches
      } else {
        1
      },
    }
  } else {
    {
      different: false,
      x: -1,
      y: -1,
      index: -1,
      expected: 0U,
      actual: 0U,
      mismatch_count: 0,
    }
  }
}
