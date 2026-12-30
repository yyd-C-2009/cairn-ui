// C02 container components: Row, Column, Stack and Grid layout with min/max
// constraints, gaps, padding, spanning, overlap ordering and overflow reports.

///|
#derive(Eq, Debug)
pub(all) enum ContainerKind {
  Row
  Column
  Stack
  Grid
}

///|
pub(all) struct ChildSpec {
  id : Int32
  min_w : Double
  max_w : Double
  min_h : Double
  max_h : Double
  pref_w : Double
  pref_h : Double
  flex : Double
  col_span : Int32
  row_span : Int32
  margin : Double
  z : Int32
}

///|
pub fn ChildSpec::fixed(id : Int32, w : Double, h : Double) -> ChildSpec {
  {
    id,
    min_w: w,
    max_w: w,
    min_h: h,
    max_h: h,
    pref_w: w,
    pref_h: h,
    flex: 0.0,
    col_span: 1,
    row_span: 1,
    margin: 0.0,
    z: 0,
  }
}

///|
pub fn ChildSpec::bounded(
  id : Int32,
  min_w : Double,
  max_w : Double,
  min_h : Double,
  max_h : Double,
  pref_w : Double,
  pref_h : Double,
) -> ChildSpec {
  { ..ChildSpec::fixed(id, pref_w, pref_h), min_w, max_w, min_h, max_h, }
}

///|
pub fn ChildSpec::with_flex(self : ChildSpec, flex : Double) -> ChildSpec {
  { ..self, flex, }
}

///|
pub fn ChildSpec::with_margin(self : ChildSpec, margin : Double) -> ChildSpec {
  { ..self, margin, }
}

///|
pub fn ChildSpec::with_z(self : ChildSpec, z : Int32) -> ChildSpec {
  { ..self, z, }
}

///|
pub fn ChildSpec::with_span(self : ChildSpec, col_span : Int32, row_span : Int32) -> ChildSpec {
  { ..self, col_span: col_span.max(1), row_span: row_span.max(1), }
}

///|
pub(all) struct ContainerSpec {
  kind : ContainerKind
  children : Array[ChildSpec]
  gap : Double
  pad_left : Double
  pad_top : Double
  pad_right : Double
  pad_bottom : Double
  grid_columns : Int32
}

///|
pub fn ContainerSpec::new(kind : ContainerKind) -> ContainerSpec {
  {
    kind,
    children: [],
    gap: 0.0,
    pad_left: 0.0,
    pad_top: 0.0,
    pad_right: 0.0,
    pad_bottom: 0.0,
    grid_columns: 1,
  }
}

///|
pub fn ContainerSpec::with_gap(self : ContainerSpec, gap : Double) -> ContainerSpec {
  { ..self, gap: gap.max(0.0), }
}

///|
pub fn ContainerSpec::with_padding(
  self : ContainerSpec,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
) -> ContainerSpec {
  {
    ..self,
    pad_left: left.max(0.0),
    pad_top: top.max(0.0),
    pad_right: right.max(0.0),
    pad_bottom: bottom.max(0.0),
  }
}

///|
pub fn ContainerSpec::with_columns(self : ContainerSpec, columns : Int32) -> ContainerSpec {
  { ..self, grid_columns: columns.max(1), }
}

///|
pub fn ContainerSpec::add(self : ContainerSpec, child : ChildSpec) -> ContainerSpec {
  let next : Array[ChildSpec] = []
  for c in self.children {
    next.push(c)
  }
  next.push(child)
  { ..self, children: next, }
}

///|
pub(all) struct PlacedChild {
  id : Int32
  rect : @c.Rect
  z : Int32
}

///|
pub(all) struct ContainerLayout {
  children : Array[PlacedChild]
  content_w : Double
  content_h : Double
  overflow_x : Bool
  overflow_y : Bool
  recomputed_children : Int32
}

///|
fn clamp(v : Double, lo : Double, hi : Double) -> Double {
  if hi < lo {
    lo
  } else {
    v.max(lo).min(hi)
  }
}

///|
fn clamp_w(c : ChildSpec, w : Double) -> Double {
  clamp(w.max(0.0), c.min_w, c.max_w)
}

///|
fn clamp_h(c : ChildSpec, h : Double) -> Double {
  clamp(h.max(0.0), c.min_h, c.max_h)
}

///|
fn place_row(
  children : Array[ChildSpec],
  avail_w : Double,
  avail_h : Double,
  gap : Double,
  ox : Double,
  oy : Double,
) -> (Array[PlacedChild], Double, Double, Bool, Bool) {
  let out : Array[PlacedChild] = []
  let n = children.length()
  if n == 0 {
    return (out, 0.0, 0.0, false, false)
  }
  let mut widths : Array[Double] = []
  let mut total = 0.0
  let mut total_flex = 0.0
  for c in children {
    let w = clamp_w(c, c.pref_w) + 2.0 * c.margin
    widths.push(w)
    total = total + w
    total_flex = total_flex + c.flex.max(0.0)
  }
  total = total + gap * (n - 1).to_double()
  let mut overflow_x = total > avail_w + 0.0001
  if total > avail_w && avail_w > 0.0 {
    let deficit = total - avail_w
    let mut shrinkable = 0.0
    for c in children {
      shrinkable = shrinkable +
        (clamp_w(c, c.pref_w) + 2.0 * c.margin - (c.min_w + 2.0 * c.margin)).max(0.0)
    }
    let take = deficit.min(shrinkable)
    if shrinkable > 0.0 && take > 0.0 {
      let mut i = 0
      let next : Array[Double] = []
      for c in children {
        let room = (widths[i] - (c.min_w + 2.0 * c.margin)).max(0.0)
        let cut = take * room / shrinkable
        next.push(widths[i] - cut)
        i = i + 1
      }
      widths = next
      total = total - take
      overflow_x = total > avail_w + 0.0001
    }
  }
  let free = (avail_w - total).max(0.0)
  if free > 0.0 && total_flex > 0.0 {
    let mut i = 0
    let next : Array[Double] = []
    for c in children {
      let extra = free * c.flex.max(0.0) / total_flex
      next.push(widths[i] + extra)
      i = i + 1
    }
    widths = next
  }
  let mut x = ox
  let mut max_h = 0.0
  let mut i = 0
  for c in children {
    let w = widths[i]
    let h = clamp_h(c, c.pref_h) + 2.0 * c.margin
    let rect : @c.Rect = {
      x: x + c.margin,
      y: oy + c.margin,
      w: (w - 2.0 * c.margin).max(0.0),
      h: clamp_h(c, c.pref_h),
    }
    out.push({ id: c.id, rect, z: c.z })
    x = x + w + gap
    max_h = max_h.max(h)
    i = i + 1
  }
  let overflow_y = max_h > avail_h + 0.0001
  (out, total.max(0.0), max_h, overflow_x, overflow_y)
}

///|
fn place_column(
  children : Array[ChildSpec],
  avail_w : Double,
  avail_h : Double,
  gap : Double,
  ox : Double,
  oy : Double,
) -> (Array[PlacedChild], Double, Double, Bool, Bool) {
  let out : Array[PlacedChild] = []
  let n = children.length()
  if n == 0 {
    return (out, 0.0, 0.0, false, false)
  }
  let mut heights : Array[Double] = []
  let mut total = 0.0
  let mut total_flex = 0.0
  for c in children {
    let h = clamp_h(c, c.pref_h) + 2.0 * c.margin
    heights.push(h)
    total = total + h
    total_flex = total_flex + c.flex.max(0.0)
  }
  total = total + gap * (n - 1).to_double()
  let mut overflow_y = total > avail_h + 0.0001
  if total > avail_h && avail_h > 0.0 {
    let deficit = total - avail_h
    let mut shrinkable = 0.0
    for c in children {
      shrinkable = shrinkable +
        (clamp_h(c, c.pref_h) + 2.0 * c.margin - (c.min_h + 2.0 * c.margin)).max(0.0)
    }
    let take = deficit.min(shrinkable)
    if shrinkable > 0.0 && take > 0.0 {
      let next : Array[Double] = []
      let mut i = 0
      for c in children {
        let room = (heights[i] - (c.min_h + 2.0 * c.margin)).max(0.0)
        next.push(heights[i] - take * room / shrinkable)
        i = i + 1
      }
      heights = next
      total = total - take
      overflow_y = total > avail_h + 0.0001
    }
  }
  let free = (avail_h - total).max(0.0)
  if free > 0.0 && total_flex > 0.0 {
    let next : Array[Double] = []
    let mut i = 0
    for c in children {
      next.push(heights[i] + free * c.flex.max(0.0) / total_flex)
      i = i + 1
    }
    heights = next
  }
  let mut y = oy
  let mut max_w = 0.0
  let mut i = 0
  for c in children {
    let h = heights[i]
    let w = clamp_w(c, c.pref_w) + 2.0 * c.margin
    let rect : @c.Rect = {
      x: ox + c.margin,
      y: y + c.margin,
      w: clamp_w(c, c.pref_w),
      h: (h - 2.0 * c.margin).max(0.0),
    }
    out.push({ id: c.id, rect, z: c.z })
    y = y + h + gap
    max_w = max_w.max(w)
    i = i + 1
  }
  let overflow_x = max_w > avail_w + 0.0001
  (out, max_w, total.max(0.0), overflow_x, overflow_y)
}

///|
fn place_stack(
  children : Array[ChildSpec],
  avail_w : Double,
  avail_h : Double,
  ox : Double,
  oy : Double,
) -> (Array[PlacedChild], Double, Double, Bool, Bool) {
  let out : Array[PlacedChild] = []
  let mut max_w = 0.0
  let mut max_h = 0.0
  for c in children {
    let w = clamp_w(c, c.pref_w)
    let h = clamp_h(c, c.pref_h)
    let rect : @c.Rect = { x: ox + c.margin, y: oy + c.margin, w, h }
    out.push({ id: c.id, rect, z: c.z })
    max_w = max_w.max(w + 2.0 * c.margin)
    max_h = max_h.max(h + 2.0 * c.margin)
  }
  let ordered : Array[PlacedChild] = []
  let n = out.length()
  let used : Array[Bool] = Array::make(n, false)
  while ordered.length() < n {
    let mut best = -1
    for i in 0..<n {
      if !used[i] {
        if best < 0 || out[i].z < out[best].z {
          best = i
        }
      }
    }
    if best < 0 {
      break
    }
    used[best] = true
    ordered.push(out[best])
  }
  (ordered, max_w, max_h, max_w > avail_w + 0.0001, max_h > avail_h + 0.0001)
}

///|
fn place_grid(
  children : Array[ChildSpec],
  avail_w : Double,
  avail_h : Double,
  gap : Double,
  cols : Int32,
  ox : Double,
  oy : Double,
) -> (Array[PlacedChild], Double, Double, Bool, Bool) {
  let out : Array[PlacedChild] = []
  if children.length() == 0 {
    return (out, 0.0, 0.0, false, false)
  }
  let col_w = ((avail_w - gap * (cols - 1).to_double()).max(0.0)) /
    cols.to_double()
  let row_heights : Array[Double] = []
  let mut cursor_col = 0
  let mut cursor_row = 0
  let placements : Array[(Int32, Int32, Int32, Int32)] = []
  for c in children {
    let cs = c.col_span.max(1)
    if cursor_col + cs > cols {
      cursor_col = 0
      cursor_row = cursor_row + 1
    }
    let rs = c.row_span.max(1)
    while row_heights.length() < cursor_row + rs {
      row_heights.push(0.0)
    }
    let needed_h = c.pref_h + 2.0 * c.margin
    for r in 0..<rs {
      let idx = cursor_row + r
      row_heights[idx] = row_heights[idx].max(needed_h / rs.to_double())
    }
    placements.push((c.id, cursor_col, cursor_row, cs))
    cursor_col = cursor_col + cs
  }
  let row_offsets : Array[Double] = []
  let mut acc = oy
  for h in row_heights {
    row_offsets.push(acc)
    acc = acc + h + gap
  }
  let content_h = (acc - gap - oy).max(0.0)
  let mut i = 0
  for c in children {
    let (id, col, row, cs) = placements[i]
    let w_avail = col_w * cs.to_double() + gap * (cs - 1).to_double()
    let w = clamp_w(c, c.pref_w).min(w_avail.max(0.0))
    let row_h = row_heights[row]
    let h = clamp_h(c, c.pref_h).min((row_h - 2.0 * c.margin).max(0.0))
    let x = ox + col.to_double() * (col_w + gap) + c.margin
    let y = row_offsets[row] + c.margin
    out.push({ id, rect: { x, y, w, h }, z: c.z })
    i = i + 1
  }
  let content_w = col_w * cols.to_double() + gap * (cols - 1).to_double()
  (out, content_w, content_h, content_w > avail_w + 0.0001, content_h > avail_h + 0.0001)
}

///|
pub fn layout_container(
  spec : ContainerSpec,
  constraints : @c.Constraints,
) -> Result[ContainerLayout, String] {
  if spec.gap < 0.0 || spec.pad_left < 0.0 || spec.pad_top < 0.0 ||
    spec.pad_right < 0.0 || spec.pad_bottom < 0.0 {
    return Err("container gap/padding must be non-negative")
  }
  if constraints.max_w < constraints.min_w || constraints.max_h < constraints.min_h {
    return Err("invalid constraints: max < min")
  }
  let seen : Array[Int32] = []
  for c in spec.children {
    if c.id <= 0 {
      return Err("child id must be positive")
    }
    for existing in seen {
      if existing == c.id {
        return Err("duplicate child id \{c.id}")
      }
    }
    seen.push(c.id)
    if c.min_w < 0.0 || c.min_h < 0.0 || c.max_w < c.min_w || c.max_h < c.min_h {
      return Err("invalid child min/max constraints for id \{c.id}")
    }
  }
  let avail_w = (constraints.max_w - spec.pad_left - spec.pad_right).max(0.0)
  let avail_h = (constraints.max_h - spec.pad_top - spec.pad_bottom).max(0.0)
  let (placed, cw, ch, ox, oy) = match spec.kind {
    Row =>
      place_row(
        spec.children,
        avail_w,
        avail_h,
        spec.gap,
        spec.pad_left,
        spec.pad_top,
      )
    Column =>
      place_column(
        spec.children,
        avail_w,
        avail_h,
        spec.gap,
        spec.pad_left,
        spec.pad_top,
      )
    Stack =>
      place_stack(
        spec.children,
        avail_w,
        avail_h,
        spec.pad_left,
        spec.pad_top,
      )
    Grid =>
      place_grid(
        spec.children,
        avail_w,
        avail_h,
        spec.gap,
        spec.grid_columns,
        spec.pad_left,
        spec.pad_top,
      )
  }
  let content_w = cw + spec.pad_left + spec.pad_right
  let content_h = ch + spec.pad_top + spec.pad_bottom
  let overflow_x = ox || content_w > constraints.max_w + 0.0001
  let overflow_y = oy || content_h > constraints.max_h + 0.0001
  Ok({
    children: placed,
    content_w,
    content_h,
    overflow_x,
    overflow_y,
    recomputed_children: spec.children.length(),
  })
}

///|
/// Cache for partial invalidation: unchanged spec + constraints reuse the
/// previous result with recomputed_children = 0; a changed child triggers a
/// new layout and reports how many children actually differed.
pub struct ContainerCache {
  mut last_spec : ContainerSpec?
  mut last_constraints : @c.Constraints?
  mut last_layout : ContainerLayout?
}

///|
pub fn ContainerCache::new() -> ContainerCache {
  { last_spec: None, last_constraints: None, last_layout: None }
}

///|
fn spec_equal(a : ContainerSpec, b : ContainerSpec) -> Bool {
  if a.kind != b.kind || a.gap != b.gap || a.pad_left != b.pad_left ||
    a.pad_top != b.pad_top || a.pad_right != b.pad_right ||
    a.pad_bottom != b.pad_bottom || a.grid_columns != b.grid_columns ||
    a.children.length() != b.children.length() {
    return false
  }
  for i in 0..<a.children.length() {
    let x = a.children[i]
    let y = b.children[i]
    if x.id != y.id || x.min_w != y.min_w || x.max_w != y.max_w ||
      x.min_h != y.min_h || x.max_h != y.max_h || x.pref_w != y.pref_w ||
      x.pref_h != y.pref_h || x.flex != y.flex || x.col_span != y.col_span ||
      x.row_span != y.row_span || x.margin != y.margin || x.z != y.z {
      return false
    }
  }
  true
}

///|
fn changed_child_count(a : ContainerSpec, b : ContainerSpec) -> Int32 {
  let mut changed = 0
  let n = a.children.length().min(b.children.length())
  for i in 0..<n {
    let x = a.children[i]
    let y = b.children[i]
    if x.id != y.id || x.min_w != y.min_w || x.max_w != y.max_w ||
      x.min_h != y.min_h || x.max_h != y.max_h || x.pref_w != y.pref_w ||
      x.pref_h != y.pref_h || x.flex != y.flex || x.col_span != y.col_span ||
      x.row_span != y.row_span || x.margin != y.margin || x.z != y.z {
      changed = changed + 1
    }
  }
  changed + (a.children.length() - n).max(0) + (b.children.length() - n).max(0)
}

///|
pub fn ContainerCache::layout(
  self : ContainerCache,
  spec : ContainerSpec,
  constraints : @c.Constraints,
) -> Result[ContainerLayout, String] {
  let same_constraints = match self.last_constraints {
    Some(c) =>
      c.min_w == constraints.min_w && c.max_w == constraints.max_w &&
      c.min_h == constraints.min_h && c.max_h == constraints.max_h
    None => false
  }
  let same_spec = match self.last_spec {
    Some(s) => spec_equal(s, spec)
    None => false
  }
  if same_constraints && same_spec {
    match self.last_layout {
      Some(l) => {
        let cached : ContainerLayout = { ..l, recomputed_children: 0, }
        return Ok(cached)
      }
      None => ()
    }
  }
  let changed = match self.last_spec {
    Some(old) => changed_child_count(old, spec)
    None => spec.children.length()
  }
  let next = match layout_container(spec, constraints) {
    Err(e) => return Err(e)
    Ok(l) => l
  }
  let result : ContainerLayout = { ..next, recomputed_children: changed, }
  self.last_spec = Some(spec)
  self.last_constraints = Some(constraints)
  self.last_layout = Some(result)
  Ok(result)
}

///|
pub fn ContainerLayout::child(self : ContainerLayout, id : Int32) -> PlacedChild? {
  for c in self.children {
    if c.id == id {
      return Some(c)
    }
  }
  None
}
