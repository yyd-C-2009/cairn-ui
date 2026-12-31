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
/// Batch entry: copy the existing children and append the batch once.
/// Preserves the immutable ContainerSpec semantics of `add`.
pub fn ContainerSpec::add_many(
  self : ContainerSpec,
  children : Array[ChildSpec],
) -> ContainerSpec {
  let next : Array[ChildSpec] = []
  for c in self.children {
    next.push(c)
  }
  for c in children {
    next.push(c)
  }
  { ..self, children: next, }
}

///|
/// Replace the child list with a copied batch in one allocation.
pub fn ContainerSpec::with_children(
  self : ContainerSpec,
  children : Array[ChildSpec],
) -> ContainerSpec {
  { ..self, children: children.copy() }
}

///|
/// One-time builder that avoids repeated whole-array copies while constructing
/// a ContainerSpec. `build` transfers the accumulated array and leaves the
/// builder empty, so each built spec owns an independent array.
pub struct ContainerBuilder {
  priv base : ContainerSpec
  priv mut children : Array[ChildSpec]
}

///|
pub fn ContainerSpec::builder(self : ContainerSpec) -> ContainerBuilder {
  { base: self, children: self.children.copy() }
}

///|
pub fn ContainerBuilder::add(self : ContainerBuilder, child : ChildSpec) -> ContainerBuilder {
  self.children.push(child)
  self
}

///|
pub fn ContainerBuilder::add_many(
  self : ContainerBuilder,
  children : Array[ChildSpec],
) -> ContainerBuilder {
  for c in children {
    self.children.push(c)
  }
  self
}

///|
pub fn ContainerBuilder::build(self : ContainerBuilder) -> ContainerSpec {
  let children = self.children
  self.children = []
  { ..self.base, children, }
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
  let n = out.length()
  if n <= 1 {
    return (out, max_w, max_h, max_w > avail_w + 0.0001, max_h > avail_h + 0.0001)
  }
  let mut already_sorted = true
  for i in 1..<n {
    if out[i].z < out[i - 1].z {
      already_sorted = false
      break
    }
  }
  if already_sorted {
    // Linear fast path; equal z keeps source order.
    return (out, max_w, max_h, max_w > avail_w + 0.0001, max_h > avail_h + 0.0001)
  }
  // Stable bottom-up merge sort by z with original order as the tie-break.
  let template = out[0]
  let mut src = out
  let mut dst : Array[PlacedChild] = Array::make(n, template)
  let mut width = 1
  while width < n {
    let mut left = 0
    while left < n {
      let mid = (left + width).min(n)
      let right = (left + width * 2).min(n)
      let mut a = left
      let mut b = mid
      let mut k = left
      while a < mid && b < right {
        if src[a].z <= src[b].z {
          dst[k] = src[a]
          a = a + 1
        } else {
          dst[k] = src[b]
          b = b + 1
        }
        k = k + 1
      }
      while a < mid {
        dst[k] = src[a]
        a = a + 1
        k = k + 1
      }
      while b < right {
        dst[k] = src[b]
        b = b + 1
        k = k + 1
      }
      left = left + width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  (src, max_w, max_h, max_w > avail_w + 0.0001, max_h > avail_h + 0.0001)
}

///|
/// Sparse-column occupancy structure for Grid placement. Each column stores
/// the exclusive row until which it is occupied; a range-chmax segment tree
/// finds the first contiguous free column run of a requested span and the
/// earliest row where such a run exists. Supports up to 65536 columns with
/// O(log cols) updates and no allocation proportional to row spans.
priv struct GridOcc {
  n : Int32
  tree : Array[Int32]
  lazy : Array[Int32]
}

///|
fn GridOcc::new(n : Int32) -> GridOcc {
  { n, tree: Array::make(4 * n + 4, 0), lazy: Array::make(4 * n + 4, 0) }
}

///|
fn GridOcc::bump(self : GridOcc, node : Int32, v : Int32) -> Unit {
  if v > self.tree[node] {
    self.tree[node] = v
  }
  if v > self.lazy[node] {
    self.lazy[node] = v
  }
}

///|
fn GridOcc::push(self : GridOcc, node : Int32) -> Unit {
  let v = self.lazy[node]
  if v > 0 {
    self.bump(node * 2, v)
    self.bump(node * 2 + 1, v)
    self.lazy[node] = 0
  }
}

///|
fn GridOcc::update(
  self : GridOcc,
  node : Int32,
  l : Int32,
  r : Int32,
  ql : Int32,
  qr : Int32,
  v : Int32,
) -> Unit {
  if qr <= l || r <= ql {
    return
  }
  if ql <= l && r <= qr {
    self.bump(node, v)
    return
  }
  self.push(node)
  let mid = (l + r) / 2
  self.update(node * 2, l, mid, ql, qr, v)
  self.update(node * 2 + 1, mid, r, ql, qr, v)
  self.tree[node] = self.tree[node * 2].max(self.tree[node * 2 + 1])
}

///|
fn GridOcc::first_above(
  self : GridOcc,
  node : Int32,
  l : Int32,
  r : Int32,
  ql : Int32,
  qr : Int32,
  threshold : Int32,
) -> Int32 {
  if r <= ql || qr <= l || self.tree[node] <= threshold {
    return -1
  }
  if r - l == 1 {
    return l
  }
  self.push(node)
  let mid = (l + r) / 2
  let left = self.first_above(node * 2, l, mid, ql, qr, threshold)
  if left >= 0 {
    left
  } else {
    self.first_above(node * 2 + 1, mid, r, ql, qr, threshold)
  }
}

///|
/// First start column >= start_col of a contiguous free run of length cs at row.
fn GridOcc::find_free_run(
  self : GridOcc,
  start_col : Int32,
  cols : Int32,
  row : Int32,
  cs : Int32,
) -> Int32 {
  if cs <= 0 || start_col + cs > cols {
    return -1
  }
  let mut pos = start_col
  while pos + cs <= cols {
    let blocked = self.first_above(1, 0, self.n, pos, cols, row)
    if blocked < 0 {
      if cols - pos >= cs {
        return pos
      }
      return -1
    }
    if blocked - pos >= cs {
      return pos
    }
    pos = blocked + 1
  }
  -1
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
) -> Result[(Array[PlacedChild], Double, Double, Bool, Bool), String] {
  let out : Array[PlacedChild] = []
  if children.length() == 0 {
    return Ok((out, 0.0, 0.0, false, false))
  }
  let max_cols = 65536
  let max_rows = 1_000_000
  if cols <= 0 {
    return Err("grid columns must be positive")
  }
  if cols > max_cols {
    return Err("grid columns \{cols} exceed supported limit \{max_cols}")
  }
  let span_gap = gap * (cols - 1).to_double()
  if !@c.r3_is_finite(span_gap) {
    return Err("grid width arithmetic overflow")
  }
  let col_w = ((avail_w - span_gap).max(0.0)) / cols.to_double()
  if !@c.r3_is_finite(col_w) {
    return Err("grid column width overflow")
  }
  let occ = GridOcc::new(cols)
  // (id, col, row, col_span, row_span)
  let placements : Array[(Int32, Int32, Int32, Int32, Int32)] = []
  let mut cursor_row = 0
  let mut cursor_col = 0
  let mut max_row = 0
  for c in children {
    let cs = c.col_span
    let rs = c.row_span
    if cs < 1 || cs > cols {
      return Err("grid child id \{c.id} col_span \{cs} exceeds columns \{cols}")
    }
    if rs < 1 || rs > max_rows {
      return Err("grid child id \{c.id} row_span \{rs} out of supported range")
    }
    let mut row = cursor_row
    let mut col = -1
    if cursor_col + cs <= cols {
      col = occ.find_free_run(cursor_col, cols, row, cs)
    }
    if col < 0 {
      let start = cursor_row + 1
      if start > max_rows {
        return Err("grid row limit exceeded")
      }
      let candidate = occ.find_free_run(0, cols, start, cs)
      if candidate >= 0 {
        row = start
        col = candidate
      } else {
        // Feasibility is monotone in row; binary search the earliest row
        // where some contiguous run of cs columns is released.
        let mut lo = start + 1
        let mut hi = occ.tree[1].max(start)
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if occ.find_free_run(0, cols, mid, cs) >= 0 {
            hi = mid
          } else {
            lo = mid + 1
          }
        }
        row = lo
        col = occ.find_free_run(0, cols, row, cs)
      }
      if col < 0 {
        return Err("grid child id \{c.id} could not be placed")
      }
    }
    let end_row = row + rs
    if row > max_rows || end_row > max_rows {
      return Err("grid row limit exceeded for child id \{c.id}")
    }
    occ.update(1, 0, occ.n, col, col + cs, end_row)
    placements.push((c.id, col, row, cs, rs))
    cursor_row = row
    cursor_col = col + cs
    max_row = max_row.max(end_row)
  }
  let rows = max_row
  let row_req : Array[Double] = Array::make(rows, 0.0)
  let spans : Array[(Int32, Int32, Double)] = []
  let mut i = 0
  for c in children {
    let (_, _, row, _, rs) = placements[i]
    let needed_h = clamp_h(c, c.pref_h) + 2.0 * c.margin
    if !@c.r3_is_finite(needed_h) {
      return Err("grid height arithmetic overflow for child id \{c.id}")
    }
    if rs == 1 {
      row_req[row] = row_req[row].max(needed_h)
    } else {
      spans.push((row, row + rs, needed_h))
    }
    i = i + 1
  }
  // Longest path over forward row-boundary constraints. p[r] is the top of
  // row r, with gap after every row: single-row edges r -> r+1 and span
  // edges start -> start+row_span.
  let p : Array[Double] = Array::make(rows + 1, 0.0)
  let mut span_i = 0
  let mut r = 0
  while r < rows {
    let ps = p[r]
    let single = ps + row_req[r] + gap
    if single > p[r + 1] {
      p[r + 1] = single
    }
    while span_i < spans.length() && spans[span_i].0 == r {
      let (_, end_row, need) = spans[span_i]
      let cand = ps + need + gap
      if cand > p[end_row] {
        p[end_row] = cand
      }
      span_i = span_i + 1
    }
    if !@c.r3_is_finite(p[r + 1]) {
      return Err("grid height arithmetic overflow")
    }
    r = r + 1
  }
  let row_heights : Array[Double] = Array::make(rows, 0.0)
  for k in 0..<rows {
    row_heights[k] = (p[k + 1] - p[k] - gap).max(0.0)
  }
  let content_h = if rows > 0 { (p[rows] - gap).max(0.0) } else { 0.0 }
  let content_w = col_w * cols.to_double() + span_gap
  if !@c.r3_is_finite(content_w) || !@c.r3_is_finite(content_h) {
    return Err("grid content size overflow")
  }
  i = 0
  for c in children {
    let (id, col, row, cs, rs) = placements[i]
    let w_avail = col_w * cs.to_double() + gap * (cs - 1).to_double()
    let inner_w = (w_avail - 2.0 * c.margin).max(0.0)
    let w = clamp_w(c, c.pref_w).min(inner_w)
    let total_h = p[row + rs] - p[row] - gap
    let inner_h = (total_h - 2.0 * c.margin).max(0.0)
    let h = clamp_h(c, c.pref_h).min(inner_h)
    let x = ox + col.to_double() * (col_w + gap) + c.margin
    let y = oy + p[row] + c.margin
    if !@c.r3_is_finite(x) || !@c.r3_is_finite(y) || !@c.r3_is_finite(w) ||
      !@c.r3_is_finite(h) {
      return Err("grid child geometry overflow for id \{id}")
    }
    out.push({ id, rect: { x, y, w, h }, z: c.z })
    i = i + 1
  }
  Ok((out, content_w, content_h, content_w > avail_w + 0.0001, content_h > avail_h + 0.0001))
}

///|
///|
fn container_finite_container(spec : ContainerSpec) -> Bool {
  @c.r3_is_finite(spec.gap) && @c.r3_is_finite(spec.pad_left) &&
  @c.r3_is_finite(spec.pad_top) && @c.r3_is_finite(spec.pad_right) &&
  @c.r3_is_finite(spec.pad_bottom)
}

///|
fn container_finite_child(c : ChildSpec) -> Bool {
  @c.r3_is_finite(c.min_w) && @c.r3_is_finite(c.max_w) &&
  @c.r3_is_finite(c.min_h) && @c.r3_is_finite(c.max_h) &&
  @c.r3_is_finite(c.pref_w) && @c.r3_is_finite(c.pref_h) &&
  @c.r3_is_finite(c.flex) && @c.r3_is_finite(c.margin)
}

///|
pub fn layout_container(
  spec : ContainerSpec,
  constraints : @c.Constraints,
) -> Result[ContainerLayout, String] {
  if !container_finite_container(spec) {
    return Err("container gap/padding must be finite")
  }
  if spec.gap < 0.0 || spec.pad_left < 0.0 || spec.pad_top < 0.0 ||
    spec.pad_right < 0.0 || spec.pad_bottom < 0.0 {
    return Err("container gap/padding must be non-negative")
  }
  if spec.grid_columns <= 0 {
    return Err("grid columns must be positive")
  }
  if !@c.r3_is_finite(constraints.min_w) || !@c.r3_is_finite(constraints.max_w) ||
    !@c.r3_is_finite(constraints.min_h) || !@c.r3_is_finite(constraints.max_h) {
    return Err("constraints must be finite")
  }
  if constraints.max_w < constraints.min_w || constraints.max_h < constraints.min_h {
    return Err("invalid constraints: max < min")
  }
  // Duplicate IDs are checked with a hash set in O(children).
  let seen : Map[Int32, Bool] = Map([])
  for c in spec.children {
    if c.id <= 0 {
      return Err("child id must be positive")
    }
    if seen.contains(c.id) {
      return Err("duplicate child id \{c.id}")
    }
    seen.set(c.id, true)
    if !container_finite_child(c) {
      return Err("non-finite child dimensions for id \{c.id}")
    }
    if c.min_w < 0.0 || c.min_h < 0.0 || c.max_w < c.min_w || c.max_h < c.min_h ||
      c.pref_w < 0.0 || c.pref_h < 0.0 || c.flex < 0.0 || c.margin < 0.0 {
      return Err("invalid child min/max constraints for id \{c.id}")
    }
    if c.col_span < 1 || c.row_span < 1 {
      return Err("invalid child span for id \{c.id}")
    }
    if spec.kind == Grid && c.col_span > spec.grid_columns {
      return Err("grid child id \{c.id} col_span exceeds columns")
    }
  }
  let avail_w = (constraints.max_w - spec.pad_left - spec.pad_right).max(0.0)
  let avail_h = (constraints.max_h - spec.pad_top - spec.pad_bottom).max(0.0)
  if !@c.r3_is_finite(avail_w) || !@c.r3_is_finite(avail_h) {
    return Err("container available extent overflow")
  }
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
      match place_grid(
        spec.children,
        avail_w,
        avail_h,
        spec.gap,
        spec.grid_columns,
        spec.pad_left,
        spec.pad_top,
      ) {
        Err(e) => return Err(e)
        Ok(v) => v
      }
  }
  let content_w = cw + spec.pad_left + spec.pad_right
  let content_h = ch + spec.pad_top + spec.pad_bottom
  if !@c.r3_is_finite(content_w) || !@c.r3_is_finite(content_h) {
    return Err("container content size arithmetic overflow")
  }
  for p in placed {
    if !@c.r3_is_finite(p.rect.x) || !@c.r3_is_finite(p.rect.y) ||
      !@c.r3_is_finite(p.rect.w) || !@c.r3_is_finite(p.rect.h) {
      return Err("container child geometry overflow for id \{p.id}")
    }
  }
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
/// Single pass comparing two specs: returns (identical, changed child count).
fn spec_diff(a : ContainerSpec, b : ContainerSpec) -> (Bool, Int32) {
  let mut same = a.kind == b.kind && a.gap == b.gap &&
    a.pad_left == b.pad_left && a.pad_top == b.pad_top &&
    a.pad_right == b.pad_right && a.pad_bottom == b.pad_bottom &&
    a.grid_columns == b.grid_columns &&
    a.children.length() == b.children.length()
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
      same = false
    }
  }
  changed = changed + (a.children.length() - n).max(0) +
    (b.children.length() - n).max(0)
  if a.children.length() != b.children.length() {
    same = false
  }
  (same, changed)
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
  let mut changed = spec.children.length()
  let mut same_spec = false
  if same_constraints {
    match self.last_spec {
      Some(old) => {
        let (same, diff) = spec_diff(old, spec)
        same_spec = same
        changed = diff
      }
      None => ()
    }
  }
  if same_constraints && same_spec {
    match self.last_layout {
      Some(l) => {
        // Cache hit returns before any repeated validation/layout pass.
        let cached : ContainerLayout = { ..l, recomputed_children: 0, }
        return Ok(cached)
      }
      None => ()
    }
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
