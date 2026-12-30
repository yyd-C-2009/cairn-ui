// D04 high-performance canvas: point/line batching with batch size limits,
// clip and transform, resource generation validation, GPU command emission and
// cache/upload statistics. Pure planner; GPU upload is tested via mock device.

///|
pub(all) struct CanvasPoint {
  x : Double
  y : Double
  color : UInt32
}

///|
pub(all) struct CanvasLine {
  x1 : Double
  y1 : Double
  x2 : Double
  y2 : Double
  width : Double
  color : UInt32
  group : Int32
}

///|
pub(all) struct CanvasTransform {
  scale : Double
  tx : Double
  ty : Double
}

///|
pub(all) enum CanvasCommand {
  DrawPoints(Array[CanvasPoint])
  DrawLines(Array[CanvasLine])
  SetClip(@c.Rect)
}

///|
pub(all) struct CanvasStats {
  batches : Int32
  points : Int32
  lines : Int32
  empty_batches : Int32
  resource_generation : Int32
  uploads : Int32
  cache_hits : Int32
  rejected_stale : Int32
}

///|
pub(all) struct CanvasBatchConfig {
  max_points_per_batch : Int32
  max_lines_per_batch : Int32
}

///|
pub fn CanvasBatchConfig::default() -> CanvasBatchConfig {
  { max_points_per_batch: 4096, max_lines_per_batch: 2048 }
}

///|
pub struct Canvas {
  priv config : CanvasBatchConfig
  priv mut transform : CanvasTransform
  priv mut clip : @c.Rect?
  priv mut generation : Int32
  priv mut uploads : Int32
  priv cache_hits : Int32
  priv mut rejected_stale : Int32
  priv mut forced_stale : Bool
}

///|
pub fn Canvas::new(config : CanvasBatchConfig) -> Result[Canvas, String] {
  if config.max_points_per_batch <= 0 || config.max_lines_per_batch <= 0 {
    return Err("canvas batch limits must be positive")
  }
  Ok({
    config,
    transform: { scale: 1.0, tx: 0.0, ty: 0.0 },
    clip: None,
    generation: 1,
    uploads: 0,
    cache_hits: 0,
    rejected_stale: 0,
    forced_stale: false,
  })
}

///|
pub fn Canvas::generation(self : Canvas) -> Int32 {
  self.generation
}

///|
pub fn Canvas::transform(self : Canvas) -> CanvasTransform {
  self.transform
}

///|
pub fn Canvas::set_transform(
  self : Canvas,
  scale : Double,
  tx : Double,
  ty : Double,
) -> Result[Unit, String] {
  if !@c.r3_is_finite(scale) || scale <= 0.0 || !@c.r3_is_finite(tx) ||
    !@c.r3_is_finite(ty) {
    return Err("canvas transform must be finite with positive scale")
  }
  self.transform = { scale, tx, ty }
  Ok(())
}

///|
pub fn Canvas::set_clip(self : Canvas, clip : @c.Rect?) -> Result[Unit, String] {
  match clip {
    Some(r) =>
      if r.w < 0.0 || r.h < 0.0 || !@c.r3_is_finite(r.x) || !@c.r3_is_finite(r.y) {
        return Err("invalid canvas clip rect")
      }
    None => ()
  }
  self.clip = clip
  Ok(())
}

///|
pub fn Canvas::invalidate_resources(self : Canvas, device_lost : Bool) -> Int32 {
  if device_lost {
    self.generation = self.generation + 1
    self.uploads = 0
  }
  self.generation
}

///|
pub fn Canvas::force_stale_for_test(self : Canvas, stale : Bool) -> Unit {
  self.forced_stale = stale
}

///|
fn canvas_map_point(transform : CanvasTransform, p : CanvasPoint) -> CanvasPoint {
  {
    x: p.x * transform.scale + transform.tx,
    y: p.y * transform.scale + transform.ty,
    color: p.color,
  }
}

///|
fn canvas_in_clip(clip : @c.Rect?, x : Double, y : Double) -> Bool {
  match clip {
    None => true
    Some(r) => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
  }
}

///|
pub fn Canvas::build_commands(
  self : Canvas,
  points : Array[CanvasPoint],
  lines : Array[CanvasLine],
  resource_generation : Int32,
) -> Result[(Array[CanvasCommand], CanvasStats), String] {
  let commands : Array[CanvasCommand] = []
  let mut batches = 0
  let mut point_count = 0
  let mut line_count = 0
  let mut empty_batches = 0
  if resource_generation != self.generation || self.forced_stale {
    self.rejected_stale = self.rejected_stale + 1
    return Err("canvas resource generation is stale")
  }
  match self.clip {
    Some(r) => commands.push(SetClip(r))
    None => ()
  }
  let tp : Array[CanvasPoint] = []
  for p in points {
    if @c.r3_is_finite(p.x) && @c.r3_is_finite(p.y) {
      let mapped = canvas_map_point(self.transform, p)
      if canvas_in_clip(self.clip, mapped.x, mapped.y) {
        tp.push(mapped)
      }
    }
  }
  let max_p = self.config.max_points_per_batch
  let mut i = 0
  while i < tp.length() {
    let end = (i + max_p).min(tp.length())
    let batch : Array[CanvasPoint] = []
    let mut k = i
    while k < end {
      batch.push(tp[k])
      k = k + 1
    }
    if batch.length() == 0 {
      empty_batches = empty_batches + 1
    } else {
      commands.push(DrawPoints(batch))
      point_count = point_count + batch.length()
      batches = batches + 1
    }
    i = end
  }
  let tl : Array[CanvasLine] = []
  for ln in lines {
    if @c.r3_is_finite(ln.x1) && @c.r3_is_finite(ln.y1) &&
      @c.r3_is_finite(ln.x2) && @c.r3_is_finite(ln.y2) && ln.width > 0.0 {
      let mx1 = ln.x1 * self.transform.scale + self.transform.tx
      let my1 = ln.y1 * self.transform.scale + self.transform.ty
      let mx2 = ln.x2 * self.transform.scale + self.transform.tx
      let my2 = ln.y2 * self.transform.scale + self.transform.ty
      let keep = match self.clip {
        None => true
        Some(r) =>
          mx1.max(mx2) >= r.x && mx1.min(mx2) <= r.x + r.w &&
          my1.max(my2) >= r.y && my1.min(my2) <= r.y + r.h
      }
      if keep {
        tl.push({
          x1: mx1,
          y1: my1,
          x2: mx2,
          y2: my2,
          width: ln.width * self.transform.scale,
          color: ln.color,
          group: ln.group,
        })
      }
    }
  }
  let max_l = self.config.max_lines_per_batch
  let mut j = 0
  while j < tl.length() {
    let end = (j + max_l).min(tl.length())
    let batch : Array[CanvasLine] = []
    let mut k = j
    while k < end {
      batch.push(tl[k])
      k = k + 1
    }
    commands.push(DrawLines(batch))
    line_count = line_count + batch.length()
    batches = batches + 1
    j = end
  }
  self.uploads = self.uploads + 1
  let stats : CanvasStats = {
    batches,
    points: point_count,
    lines: line_count,
    empty_batches,
    resource_generation: self.generation,
    uploads: self.uploads,
    cache_hits: self.cache_hits,
    rejected_stale: self.rejected_stale,
  }
  Ok((commands, stats))
}

///|
pub fn Canvas::hit_point(transform : CanvasTransform, p : CanvasPoint, x : Double, y : Double, radius : Double) -> Bool {
  let mx = p.x * transform.scale + transform.tx
  let my = p.y * transform.scale + transform.ty
  let dx = mx - x
  let dy = my - y
  dx * dx + dy * dy <= radius * radius
}
