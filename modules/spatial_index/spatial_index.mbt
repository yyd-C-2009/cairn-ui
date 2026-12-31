///|
/// Dynamic spatial index for rectangles.
///
/// Implemented as a uniform spatial hash grid with a fixed cell size
/// (64 DIP). Rectangles that span too many cells are kept in a small
/// "large rectangle" overflow list (typically empty for UI element bounds), and
/// oversized queries fall back to scanning all entries. Negative coordinates
/// are handled by floor division into cells.
///
/// Empty rectangles are never indexed and never returned by any query. All
/// query methods return ids sorted ascending for deterministic, stable results.

///|
fn grid_cell_size() -> Double {
  64.0
}

///|
fn grid_max_cells_per_rect() -> Int32 {
  256
}

///|
fn grid_max_query_cells() -> Int32 {
  4096
}

///|
fn grid_floor_index(v : Double) -> Int32 {
  let q = v / grid_cell_size()
  let t = q.to_int()
  if t.to_double() > q {
    t - 1
  } else {
    t
  }
}

///|
fn grid_ceil_index(v : Double) -> Int32 {
  let q = v / grid_cell_size()
  let t = q.to_int()
  if t.to_double() < q {
    t + 1
  } else {
    t
  }
}

///|
fn grid_cell_bounds(r : @c.Rect) -> (Int32, Int32, Int32, Int32) {
  let x0 = grid_floor_index(r.x)
  let y0 = grid_floor_index(r.y)
  let x1 = grid_ceil_index(r.x + r.w) - 1
  let y1 = grid_ceil_index(r.y + r.h) - 1
  (x0, y0, x1, y1)
}

///|
fn grid_span_ok(
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
  limit : Int32,
) -> Bool {
  let sx = x1.to_double() - x0.to_double() + 1.0
  let sy = y1.to_double() - y0.to_double() + 1.0
  sx > 0.0 && sy > 0.0 && sx * sy <= limit.to_double()
}

///|
fn index_rect_equal(a : @c.Rect, b : @c.Rect) -> Bool {
  a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h
}

///|
pub struct SpatialIndex {
  entries : Map[Int32, @c.Rect]
  cells : Map[(Int32, Int32), Array[Int32]]
  large : Map[Int32, Bool]
  mut count : Int32
  priv mut query_count : Int32
  priv mut candidate_total : Int32
  priv mut full_scan_total : Int32
}

///|
/// Creates an empty spatial index.
pub fn SpatialIndex::new() -> SpatialIndex {
  let entries : Map[Int32, @c.Rect] = Map([])
  let cells : Map[(Int32, Int32), Array[Int32]] = Map([])
  let large : Map[Int32, Bool] = Map([])
  {
    entries,
    cells,
    large,
    count: 0,
    query_count: 0,
    candidate_total: 0,
    full_scan_total: 0,
  }
}

///|
/// Number of candidate-collecting queries run since the last reset.
///
/// The counters exist so callers and tests can measure the pruning quality of
/// queries (candidate ids produced versus ids actually returned) instead of
/// relying on wall-clock timings. They never affect query results.
pub fn SpatialIndex::query_count(self : SpatialIndex) -> Int32 {
  self.query_count
}

///|
/// Total number of candidate ids produced by all candidate-collecting queries
/// since the last reset. Duplicated ids and the query's own id are counted as
/// produced, i.e. this is the raw work the index handed to the exact tests.
pub fn SpatialIndex::candidate_total(self : SpatialIndex) -> Int32 {
  self.candidate_total
}

///|
/// Number of queries that fell back to scanning every entry because the query
/// covered more than the fixed query cell budget.
pub fn SpatialIndex::full_scan_count(self : SpatialIndex) -> Int32 {
  self.full_scan_total
}

///|
/// Resets the query counters without touching the indexed entries.
pub fn SpatialIndex::reset_stats(self : SpatialIndex) -> Unit {
  self.query_count = 0
  self.candidate_total = 0
  self.full_scan_total = 0
}

///|
/// Number of indexed rectangles.
pub fn SpatialIndex::len(self : SpatialIndex) -> Int32 {
  self.count
}

///|
/// True when the index holds no rectangles.
pub fn SpatialIndex::is_empty(self : SpatialIndex) -> Bool {
  self.count == 0
}

///|
/// Removes all entries, returning the index to the empty state.
pub fn SpatialIndex::clear(self : SpatialIndex) -> Unit {
  self.entries.clear()
  self.cells.clear()
  self.large.clear()
  self.reset_stats()
  self.count = 0
}

///|
fn SpatialIndex::index_add(
  self : SpatialIndex,
  id : Int32,
  rect : @c.Rect,
) -> Unit {
  let (x0, y0, x1, y1) = grid_cell_bounds(rect)
  if grid_span_ok(x0, y0, x1, y1, grid_max_cells_per_rect()) {
    let mut iy = y0
    while iy <= y1 {
      let mut ix = x0
      while ix <= x1 {
        let key = (ix, iy)
        match self.cells.get(key) {
          Some(arr) => arr.push(id)
          None => {
            let arr : Array[Int32] = [id]
            self.cells.set(key, arr)
          }
        }
        ix = ix + 1
      }
      iy = iy + 1
    }
  } else {
    self.large.set(id, true)
  }
}

///|
fn SpatialIndex::index_remove(
  self : SpatialIndex,
  id : Int32,
  rect : @c.Rect,
) -> Unit {
  if self.large.contains(id) {
    self.large.remove(id)
    return
  }
  let (x0, y0, x1, y1) = grid_cell_bounds(rect)
  if grid_span_ok(x0, y0, x1, y1, grid_max_cells_per_rect()) {
    let mut iy = y0
    while iy <= y1 {
      let mut ix = x0
      while ix <= x1 {
        let key = (ix, iy)
        match self.cells.get(key) {
          Some(arr) => {
            let mut i = 0
            let mut found = false
            while i < arr.length() {
              if arr[i] == id {
                let last = arr.length() - 1
                arr[i] = arr[last]
                let _ = arr.remove(last)
                found = true
                break
              }
              i = i + 1
            }
            if found && arr.length() == 0 {
              self.cells.remove(key)
            }
          }
          None => ()
        }
        ix = ix + 1
      }
      iy = iy + 1
    }
  }
}

///|
/// Saturating `v + delta` on the cell index lattice, so a dilation step can
/// never wrap a cell index around to the opposite side of the plane.
fn grid_shift(v : Int32, delta : Int32) -> Int32 {
  let w = v.to_int64() + delta.to_int64()
  if w > 2147483647L {
    2147483647
  } else if w < -2147483648L {
    -2147483647 - 1
  } else {
    w.to_int()
  }
}

///|
/// Collects candidate ids whose stored rectangles may intersect `query`.
/// `dilate` additionally visits `dilate` neighbouring cell rings on every side,
/// which is what makes touching (edge/corner adjacent) rectangles reachable
/// across a cell boundary. The result may contain duplicates when a rectangle
/// occupies several cells.
fn SpatialIndex::collect_candidates_dilated(
  self : SpatialIndex,
  query : @c.Rect,
  dilate : Int32,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if rect_is_empty(query) || self.count == 0 {
    return result
  }
  self.query_count = self.query_count + 1
  let (bx0, by0, bx1, by1) = grid_cell_bounds(query)
  let x0 = grid_shift(bx0, -dilate)
  let y0 = grid_shift(by0, -dilate)
  let x1 = grid_shift(bx1, dilate)
  let y1 = grid_shift(by1, dilate)
  if grid_span_ok(x0, y0, x1, y1, grid_max_query_cells()) {
    let mut iy = y0
    while iy <= y1 {
      let mut ix = x0
      while ix <= x1 {
        match self.cells.get((ix, iy)) {
          Some(arr) =>
            for id in arr {
              result.push(id)
            }
          None => ()
        }
        ix = ix + 1
      }
      iy = iy + 1
    }
  } else {
    // Declared degradation: the query spans more cells than the query cell
    // budget, so every entry becomes a candidate and the caller must test them
    // all. Counted so the cost stays observable (see full_scan_count).
    self.full_scan_total = self.full_scan_total + 1
    for pair in self.entries.iter() {
      result.push(pair.0)
    }
  }
  for pair in self.large.iter() {
    result.push(pair.0)
  }
  self.candidate_total = self.candidate_total + result.length()
  result
}

///|
/// Collects candidate ids whose stored rectangles may intersect `query`.
/// The result may contain duplicates when a rectangle occupies several cells.
fn SpatialIndex::collect_candidates(
  self : SpatialIndex,
  query : @c.Rect,
) -> Array[Int32] {
  self.collect_candidates_dilated(query, 0)
}

///|
/// Inserts a rectangle with `id`. Empty rectangles are rejected and return
/// false. If `id` already exists, its rectangle is updated and true is
/// returned.
pub fn SpatialIndex::insert(
  self : SpatialIndex,
  id : Int32,
  rect : @c.Rect,
) -> Bool {
  if rect_is_empty(rect) {
    return false
  }
  if self.entries.contains(id) {
    return self.update(id, rect)
  }
  self.entries.set(id, rect)
  self.index_add(id, rect)
  self.count = self.count + 1
  true
}

///|
/// Removes the entry with `id`. Returns false when the id is not present.
pub fn SpatialIndex::remove(self : SpatialIndex, id : Int32) -> Bool {
  let old = match self.entries.get(id) {
    Some(r) => r
    None => return false
  }
  self.index_remove(id, old)
  self.entries.remove(id)
  self.count = self.count - 1
  true
}

///|
/// Updates the rectangle for an existing `id`. Returns false when `id` is not
/// present. Updating to an empty rectangle removes the entry and returns true.
pub fn SpatialIndex::update(
  self : SpatialIndex,
  id : Int32,
  rect : @c.Rect,
) -> Bool {
  let old = match self.entries.get(id) {
    Some(r) => r
    None => return false
  }
  if rect_is_empty(rect) {
    return self.remove(id)
  }
  if index_rect_equal(old, rect) {
    return true
  }
  self.index_remove(id, old)
  self.entries.set(id, rect)
  self.index_add(id, rect)
  true
}

///|
/// Returns sorted ids of indexed rectangles that intersect `query` with
/// positive area. Empty query or empty indexed rectangles never match.
pub fn SpatialIndex::query_intersects(
  self : SpatialIndex,
  query : @c.Rect,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if rect_is_empty(query) || self.count == 0 {
    return result
  }
  let candidates = self.collect_candidates(query)
  let raw : Array[Int32] = []
  for id in candidates {
    match self.entries.get(id) {
      Some(r) => if rect_intersects(r, query) { raw.push(id) }
      None => ()
    }
  }
  raw.sort()
  for id in raw {
    if result.length() == 0 || result[result.length() - 1] != id {
      result.push(id)
    }
  }
  result
}

///|
/// Returns sorted ids of indexed rectangles that overlap or touch `query`.
///
/// Touching follows the closed-extent rule of `rect_overlaps_or_touches`: edge
/// adjacent and corner adjacent rectangles count, which is the relation the
/// damage-region merger needs. Candidate cells are dilated by one ring so a
/// rectangle sitting just across a cell boundary is still a candidate.
/// Returns an empty array for an empty query.
pub fn SpatialIndex::query_overlaps_or_touches(
  self : SpatialIndex,
  query : @c.Rect,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if rect_is_empty(query) || self.count == 0 {
    return result
  }
  let candidates = self.collect_candidates_dilated(query, 1)
  let raw : Array[Int32] = []
  for id in candidates {
    match self.entries.get(id) {
      Some(r) => if rect_overlaps_or_touches(r, query) { raw.push(id) }
      None => ()
    }
  }
  raw.sort()
  for id in raw {
    if result.length() == 0 || result[result.length() - 1] != id {
      result.push(id)
    }
  }
  result
}

///|
/// Returns sorted ids of indexed rectangles fully contained in `query`
/// (`query` contains the stored rectangle).
pub fn SpatialIndex::query_contained(
  self : SpatialIndex,
  query : @c.Rect,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if rect_is_empty(query) || self.count == 0 {
    return result
  }
  let candidates = self.query_intersects(query)
  for id in candidates {
    match self.entries.get(id) {
      Some(r) => if rect_contains_rect(query, r) { result.push(id) }
      None => ()
    }
  }
  result
}

///|
/// Returns sorted ids of indexed rectangles that fully contain `query`.
pub fn SpatialIndex::query_containing(
  self : SpatialIndex,
  query : @c.Rect,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if rect_is_empty(query) || self.count == 0 {
    return result
  }
  let candidates = self.query_intersects(query)
  for id in candidates {
    match self.entries.get(id) {
      Some(r) => if rect_contains_rect(r, query) { result.push(id) }
      None => ()
    }
  }
  result
}

///|
/// Returns sorted ids of indexed rectangles containing point (x, y) with
/// half-open boundaries.
pub fn SpatialIndex::query_point(
  self : SpatialIndex,
  x : Double,
  y : Double,
) -> Array[Int32] {
  let result : Array[Int32] = []
  if self.count == 0 {
    return result
  }
  let ix = grid_floor_index(x)
  let iy = grid_floor_index(y)
  match self.cells.get((ix, iy)) {
    Some(arr) =>
      for id in arr {
        match self.entries.get(id) {
          Some(r) => if rect_contains_point(r, x, y) { result.push(id) }
          None => ()
        }
      }
    None => ()
  }
  for pair in self.large.iter() {
    let id = pair.0
    match self.entries.get(id) {
      Some(r) => if rect_contains_point(r, x, y) { result.push(id) }
      None => ()
    }
  }
  result.sort()
  result
}

///|
/// Point hit test returning the smallest matching id, or None when no
/// rectangle contains the point.
pub fn SpatialIndex::hit_test(
  self : SpatialIndex,
  x : Double,
  y : Double,
) -> Int32? {
  let hits = self.query_point(x, y)
  if hits.length() == 0 {
    None
  } else {
    Some(hits[0])
  }
}
