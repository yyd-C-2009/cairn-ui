// D04 high-performance canvas: point/line/block batching with batch size
// limits, contiguous line-run breakpoints (group change, non-contiguous
// endpoint, missing/invalid line, clipped-out line), clip/transform, resource
// generation + data version cache key, GPU command emission and upload/cache
// statistics. Pure planner; real GPU upload is in canvas_gpu.mbt/canvas_stub.cpp.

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
  DrawBlocks(Array[CanvasBlock])
  SetClip(@c.Rect)
}

///|
/// Axis-aligned filled block in canvas coordinates (DIP before transform,
/// physical pixels after planner transform/clip).
pub(all) struct CanvasBlock {
  x : Double
  y : Double
  w : Double
  h : Double
  color : UInt32
}

///|
/// Upload/cache identity: both the resource generation (device rebuild epoch)
/// and the caller's data version are part of the key.
#derive(Eq, Debug)
pub(all) struct CanvasCacheKey {
  resource_generation : Int32
  data_version : Int64
}

///|
pub(all) struct CanvasStats {
  batches : Int32
  points : Int32
  lines : Int32
  blocks : Int32
  line_runs : Int32
  empty_batches : Int32
  resource_generation : Int32
  data_version : Int64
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
  { max_points_per_batch: 4096, max_lines_per_batch: 2048, }
}

///|
pub struct Canvas {
  priv config : CanvasBatchConfig
  priv mut transform : CanvasTransform
  priv mut clip : @c.Rect?
  priv mut generation : Int32
  priv mut uploads : Int32
  priv mut cache_hits : Int32
  priv mut rejected_stale : Int32
  priv mut forced_stale : Bool
  priv mut content_version : Int64
  priv mut last_built_commands : Array[CanvasCommand]
  priv mut cache_valid : Bool
  priv mut cache_key : CanvasCacheKey?
  priv mut cache_commands : Array[CanvasCommand]
}

///|
pub fn Canvas::new(config : CanvasBatchConfig) -> Result[Canvas, String] {
  if config.max_points_per_batch <= 0 || config.max_lines_per_batch <= 0 {
    return Err("canvas batch limits must be positive")
  }
  Ok({
    config,
    transform: { scale: 1.0, tx: 0.0, ty: 0.0, },
    clip: None,
    generation: 1,
    uploads: 0,
    cache_hits: 0,
    rejected_stale: 0,
    forced_stale: false,
    content_version: 0L,
    last_built_commands: [],
    cache_valid: false,
    cache_key: None,
    cache_commands: [],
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
  if !@c.r3_is_finite(scale) ||
    scale <= 0.0 ||
    !@c.r3_is_finite(tx) ||
    !@c.r3_is_finite(ty) {
    return Err("canvas transform must be finite with positive scale")
  }
  self.transform = { scale, tx, ty, }
  Ok(())
}

///|
pub fn Canvas::set_clip(self : Canvas, clip : @c.Rect?) -> Result[Unit, String] {
  match clip {
    Some(r) =>
      if r.w < 0.0 ||
        r.h < 0.0 ||
        !@c.r3_is_finite(r.x) ||
        !@c.r3_is_finite(r.y) ||
        !@c.r3_is_finite(r.w) ||
        !@c.r3_is_finite(r.h) {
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
    self.cache_valid = false
    self.cache_key = None
    self.cache_commands = []
  }
  self.generation
}

///|
pub fn Canvas::force_stale_for_test(self : Canvas, stale : Bool) -> Unit {
  self.forced_stale = stale
}

///|
fn canvas_map_point(
  transform : CanvasTransform,
  p : CanvasPoint,
) -> CanvasPoint {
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
  let no_blocks : Array[CanvasBlock] = []
  match canvas_build_raw(self, points, lines, no_blocks, resource_generation) {
    Err(e) => Err(e)
    Ok((commands, counts)) => {
      canvas_note_built(self, commands)
      let version = self.content_version
      canvas_finish_build(self, commands, version, resource_generation, counts)
    }
  }
}

///|
/// Explicit data-version entry point: draws points, lines and axis-aligned
/// blocks. The upload cache key includes both `resource_generation` and
/// `data_version` (and a rebuilt command content check guards stale reuse).
pub fn Canvas::build_commands_ex(
  self : Canvas,
  points : Array[CanvasPoint],
  lines : Array[CanvasLine],
  blocks : Array[CanvasBlock],
  resource_generation : Int32,
  data_version : Int64,
) -> Result[(Array[CanvasCommand], CanvasStats), String] {
  match canvas_build_raw(self, points, lines, blocks, resource_generation) {
    Err(e) => Err(e)
    Ok((commands, counts)) => {
      canvas_note_built(self, commands)
      canvas_finish_build(
        self, commands, data_version, resource_generation, counts,
      )
    }
  }
}

///|
pub fn Canvas::hit_point(
  transform : CanvasTransform,
  p : CanvasPoint,
  x : Double,
  y : Double,
  radius : Double,
) -> Bool {
  let mx = p.x * transform.scale + transform.tx
  let my = p.y * transform.scale + transform.ty
  let dx = mx - x
  let dy = my - y
  dx * dx + dy * dy <= radius * radius
}

///|
priv struct CanvasBuildCounts {
  batches : Int32
  points : Int32
  lines : Int32
  blocks : Int32
  line_runs : Int32
  empty_batches : Int32
}

///|
fn canvas_copy_commands(
  commands : Array[CanvasCommand],
) -> Array[CanvasCommand] {
  let out : Array[CanvasCommand] = []
  for cmd in commands {
    match cmd {
      SetClip(r) => out.push(SetClip({ x: r.x, y: r.y, w: r.w, h: r.h, }))
      DrawPoints(ps) => {
        let copy : Array[CanvasPoint] = []
        for p in ps {
          copy.push({ x: p.x, y: p.y, color: p.color, })
        }
        out.push(DrawPoints(copy))
      }
      DrawLines(ls) => {
        let copy : Array[CanvasLine] = []
        for l in ls {
          copy.push({
            x1: l.x1,
            y1: l.y1,
            x2: l.x2,
            y2: l.y2,
            width: l.width,
            color: l.color,
            group: l.group,
          })
        }
        out.push(DrawLines(copy))
      }
      DrawBlocks(bs) => {
        let copy : Array[CanvasBlock] = []
        for b in bs {
          copy.push({ x: b.x, y: b.y, w: b.w, h: b.h, color: b.color, })
        }
        out.push(DrawBlocks(copy))
      }
    }
  }
  out
}

///|
fn canvas_commands_equal(
  a : Array[CanvasCommand],
  b : Array[CanvasCommand],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    match (a[i], b[i]) {
      (SetClip(ra), SetClip(rb)) =>
        if ra.x != rb.x || ra.y != rb.y || ra.w != rb.w || ra.h != rb.h {
          return false
        }
      (DrawPoints(pa), DrawPoints(pb)) => {
        if pa.length() != pb.length() {
          return false
        }
        for k in 0..<pa.length() {
          if pa[k].x != pb[k].x ||
            pa[k].y != pb[k].y ||
            pa[k].color != pb[k].color {
            return false
          }
        }
      }
      (DrawLines(la), DrawLines(lb)) => {
        if la.length() != lb.length() {
          return false
        }
        for k in 0..<la.length() {
          if la[k].x1 != lb[k].x1 ||
            la[k].y1 != lb[k].y1 ||
            la[k].x2 != lb[k].x2 ||
            la[k].y2 != lb[k].y2 ||
            la[k].width != lb[k].width ||
            la[k].color != lb[k].color ||
            la[k].group != lb[k].group {
            return false
          }
        }
      }
      (DrawBlocks(ba), DrawBlocks(bb)) => {
        if ba.length() != bb.length() {
          return false
        }
        for k in 0..<ba.length() {
          if ba[k].x != bb[k].x ||
            ba[k].y != bb[k].y ||
            ba[k].w != bb[k].w ||
            ba[k].h != bb[k].h ||
            ba[k].color != bb[k].color {
            return false
          }
        }
      }
      _ => return false
    }
  }
  true
}

///|
fn canvas_line_intersects_clip(
  clip : @c.Rect?,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
) -> Bool {
  match clip {
    None => true
    Some(r) =>
      x1.max(x2) >= r.x &&
      x1.min(x2) <= r.x + r.w &&
      y1.max(y2) >= r.y &&
      y1.min(y2) <= r.y + r.h
  }
}

///|
fn canvas_block_intersects_clip(
  clip : @c.Rect?,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Bool {
  match clip {
    None => true
    Some(r) => x < r.x + r.w && x + w > r.x && y < r.y + r.h && y + h > r.y
  }
}

///|
fn canvas_build_raw(
  self : Canvas,
  points : Array[CanvasPoint],
  lines : Array[CanvasLine],
  blocks : Array[CanvasBlock],
  resource_generation : Int32,
) -> Result[(Array[CanvasCommand], CanvasBuildCounts), String] {
  let commands : Array[CanvasCommand] = []
  let mut batches = 0
  let mut point_count = 0
  let mut line_count = 0
  let mut block_count = 0
  let mut line_runs = 0
  let mut empty_batches = 0
  if resource_generation != self.generation || self.forced_stale {
    self.rejected_stale = self.rejected_stale + 1
    return Err("canvas resource generation is stale")
  }
  match self.clip {
    Some(r) => commands.push(SetClip({ x: r.x, y: r.y, w: r.w, h: r.h, }))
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
  // Lines are grouped into contiguous runs. A break happens on group change,
  // a non-contiguous endpoint, an invalid/missing (non-finite/zero-width) line,
  // or a line culled by the clip. Batches never mix two runs and never exceed
  // max_lines_per_batch; a long run may continue in the next batch.
  let line_batches : Array[Array[CanvasLine]] = []
  let mut current : Array[CanvasLine] = []
  let mut have_prev = false
  let mut prev_group : Int32 = 0
  let mut prev_end_x = 0.0
  let mut prev_end_y = 0.0
  let max_l = self.config.max_lines_per_batch
  for ln in lines {
    let valid = @c.r3_is_finite(ln.x1) &&
      @c.r3_is_finite(ln.y1) &&
      @c.r3_is_finite(ln.x2) &&
      @c.r3_is_finite(ln.y2) &&
      @c.r3_is_finite(ln.width) &&
      ln.width > 0.0
    if !valid {
      if current.length() > 0 {
        line_batches.push(current)
        current = []
      }
      have_prev = false
    } else {
      let mx1 = ln.x1 * self.transform.scale + self.transform.tx
      let my1 = ln.y1 * self.transform.scale + self.transform.ty
      let mx2 = ln.x2 * self.transform.scale + self.transform.tx
      let my2 = ln.y2 * self.transform.scale + self.transform.ty
      let mapped_w = ln.width * self.transform.scale
      let keep = @c.r3_is_finite(mx1) &&
        @c.r3_is_finite(my1) &&
        @c.r3_is_finite(mx2) &&
        @c.r3_is_finite(my2) &&
        @c.r3_is_finite(mapped_w) &&
        mapped_w > 0.0 &&
        canvas_line_intersects_clip(self.clip, mx1, my1, mx2, my2)
      if !keep {
        if current.length() > 0 {
          line_batches.push(current)
          current = []
        }
        have_prev = false
      } else {
        let contiguous = have_prev &&
          ln.group == prev_group &&
          mx1 == prev_end_x &&
          my1 == prev_end_y
        if !contiguous {
          if current.length() > 0 {
            line_batches.push(current)
            current = []
          }
          line_runs = line_runs + 1
        }
        current.push({
          x1: mx1,
          y1: my1,
          x2: mx2,
          y2: my2,
          width: mapped_w,
          color: ln.color,
          group: ln.group,
        })
        if current.length() >= max_l {
          line_batches.push(current)
          current = []
        }
        have_prev = true
        prev_group = ln.group
        prev_end_x = mx2
        prev_end_y = my2
      }
    }
  }
  if current.length() > 0 {
    line_batches.push(current)
  }
  for batch in line_batches {
    commands.push(DrawLines(batch))
    line_count = line_count + batch.length()
    batches = batches + 1
  }
  let mapped_blocks : Array[CanvasBlock] = []
  for b in blocks {
    if @c.r3_is_finite(b.x) &&
      @c.r3_is_finite(b.y) &&
      @c.r3_is_finite(b.w) &&
      @c.r3_is_finite(b.h) &&
      b.w > 0.0 &&
      b.h > 0.0 {
      let mx = b.x * self.transform.scale + self.transform.tx
      let my = b.y * self.transform.scale + self.transform.ty
      let mw = b.w * self.transform.scale
      let mh = b.h * self.transform.scale
      let keep = @c.r3_is_finite(mx) &&
        @c.r3_is_finite(my) &&
        @c.r3_is_finite(mw) &&
        @c.r3_is_finite(mh) &&
        mw > 0.0 &&
        mh > 0.0 &&
        canvas_block_intersects_clip(self.clip, mx, my, mw, mh)
      if keep {
        mapped_blocks.push({ x: mx, y: my, w: mw, h: mh, color: b.color, })
      }
    }
  }
  if mapped_blocks.length() > 0 {
    block_count = mapped_blocks.length()
    commands.push(DrawBlocks(mapped_blocks))
    batches = batches + 1
  }
  Ok(
    (
      commands,
      {
        batches,
        points: point_count,
        lines: line_count,
        blocks: block_count,
        line_runs,
        empty_batches,
      },
    ),
  )
}

///|
fn canvas_note_built(self : Canvas, commands : Array[CanvasCommand]) -> Unit {
  if !canvas_commands_equal(commands, self.last_built_commands) {
    self.content_version = self.content_version + 1L
  }
  self.last_built_commands = canvas_copy_commands(commands)
}

///|
fn canvas_finish_build(
  self : Canvas,
  commands : Array[CanvasCommand],
  data_version : Int64,
  resource_generation : Int32,
  counts : CanvasBuildCounts,
) -> Result[(Array[CanvasCommand], CanvasStats), String] {
  let key : CanvasCacheKey = { resource_generation, data_version, }
  let key_matches = match self.cache_key {
    Some(k) => k == key
    None => false
  }
  let hit = self.cache_valid &&
    key_matches &&
    canvas_commands_equal(commands, self.cache_commands)
  if hit {
    self.cache_hits = self.cache_hits + 1
  } else {
    self.uploads = self.uploads + 1
    self.cache_valid = true
    self.cache_key = Some(key)
    self.cache_commands = canvas_copy_commands(commands)
  }
  let stats : CanvasStats = {
    batches: counts.batches,
    points: counts.points,
    lines: counts.lines,
    blocks: counts.blocks,
    line_runs: counts.line_runs,
    empty_batches: counts.empty_batches,
    resource_generation: self.generation,
    data_version,
    uploads: self.uploads,
    cache_hits: self.cache_hits,
    rejected_stale: self.rejected_stale,
  }
  Ok((commands, stats))
}
