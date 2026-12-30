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
pub fn MockTexturePool::new(capacity : Int32, generation : Int32) -> Result[MockTexturePool, String] {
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
pub fn MockTexturePool::ensure(self : MockTexturePool, layer_id : Int32, generation : Int32) -> Bool {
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
    strips: [{ x: 0.0, y: 0.0, w, h }],
    reason,
  }
}

///|
/// Plan a scroll update for one cached layer texture. Integer pixel scrolls
/// with unchanged scale/generation reuse the texture and redraw exposed strips;
/// reverse scrolls behave symmetrically; fractional offsets, scale changes,
/// generation changes or pool eviction fall back to full redraw.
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
  if viewport_w <= 0.0 || viewport_h <= 0.0 {
    return comp_full_plan(viewport_w.max(0.0), viewport_h.max(0.0), "zero viewport")
  }
  if layer.scale != 1.0 {
    return comp_full_plan(viewport_w, viewport_h, "scale changed")
  }
  if layer.generation != old_generation || layer.generation != pool.generation {
    return comp_full_plan(viewport_w, viewport_h, "device generation")
  }
  if !pool.ensure(layer.id, layer.generation) {
    return comp_full_plan(viewport_w, viewport_h, "texture missing/evicted")
  }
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
  if dx != dx.round() || dy != dy.round() || dx.abs() >= viewport_w ||
    dy.abs() >= viewport_h {
    return comp_full_plan(viewport_w, viewport_h, "fractional/large scroll")
  }
  let adx = dx.abs()
  let ady = dy.abs()
  let strips : Array[@c.Rect] = []
  if ady > 0.0 {
    let strip_h = ady.min(viewport_h)
    if dy > 0.0 {
      strips.push({ x: 0.0, y: 0.0, w: viewport_w, h: strip_h })
    } else {
      strips.push({ x: 0.0, y: viewport_h - strip_h, w: viewport_w, h: strip_h })
    }
  }
  if adx > 0.0 {
    let strip_w = adx.min(viewport_w)
    let y0 = if dy > 0.0 { ady.min(viewport_h) } else { 0.0 }
    let hh = (viewport_h - ady.abs()).max(0.0)
    if dx > 0.0 {
      strips.push({ x: 0.0, y: y0, w: strip_w, h: hh })
    } else {
      strips.push({ x: viewport_w - strip_w, y: y0, w: strip_w, h: hh })
    }
  }
  let redraw_area = ady * viewport_w + adx * (viewport_h - ady)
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
    out = out | ((c.round().to_int().max(0).min(255).to_uint()) << shift)
  }
  out | ((out_a * 255.0).round().to_int().max(0).min(255).to_uint() << 24)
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
      let mut color = bg
      for layer in layers {
        if wx >= layer.x && wx < layer.x + layer.w && wy >= layer.y &&
          wy < layer.y + layer.h {
          color = comp_blend(color, layer.color, layer.alpha.max(0.0).min(1.0))
        }
      }
      buf[py * w + px] = color
      px = px + 1
    }
    py = py + 1
  }
}

///|
pub fn render_full(
  layers : Array[Layer],
  w : Int32,
  h : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Array[UInt32] {
  let buf : Array[UInt32] = Array::make((w * h).to_int(), bg)
  comp_paint_region(
    buf,
    w,
    h,
    layers,
    scroll_x,
    scroll_y,
    { x: 0.0, y: 0.0, w: w.to_double(), h: h.to_double() },
    bg,
  )
  buf
}

///|
/// Incremental update using a previous buffer and compositor plan: reuse shifts
/// retained pixels by integer scroll delta and repaints only exposed strips.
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
  if plan.full_redraw || !plan.reuse {
    return render_full(layers, w, h, scroll_x, scroll_y, bg)
  }
  let out : Array[UInt32] = Array::make((w * h).to_int(), bg)
  let dx = (scroll_x - prev_scroll_x).round().to_int()
  let dy = (scroll_y - prev_scroll_y).round().to_int()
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
  out
}
