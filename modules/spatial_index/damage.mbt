///|
/// Damage-region (dirty rectangle) helpers.
///
/// A DamageRegion holds a list of rectangles to repaint. Normalization removes
/// empty rectangles, duplicates and contained rectangles, and merges any pair
/// that overlaps or touches (edge or corner) into their bounding-box union.
/// The output order is deterministic (sorted by x, y, w, h).
///
/// Semantics are unchanged from the previous pairwise implementation: the
/// result is the unique least fixpoint of "merge any overlapping-or-touching
/// pair into its bounding box" (touching is monotone under bounding-box
/// expansion, so every merge step is forced and the fixpoint is unique).
///
/// Algorithm: a dynamic rectangle index (uniform spatial hash, 64 DIP cells)
/// holds every non-empty rectangle; each rectangle queries the index for
/// overlap-or-touch candidates, merges their bounding box, and re-queries with
/// the expanded box until that box stops growing, then the next rectangle runs.
/// Because every live rectangle is in the index, the last rectangle processed
/// always sees all live neighbours, so no second pass is needed. Output is
/// sorted by the same deterministic comparator as before.
///
/// Complexity: expected O(n + M) index work where M is the number of candidate
/// ids the queries produce. M is O(1) per query for sparse rectangles laid out
/// across cells, but it is NOT O(n log n) for arbitrary input: dense clusters
/// that share cells, or rectangles large enough to land in the index's overflow
/// list (more than 256 cells), make every query return O(n) candidates, i.e.
/// O(n^2) candidate tests in the worst case. Callers may read the declared
/// threshold (`damage_full_redraw_rect_threshold`) or the returned stats to
/// decide to repaint the full frame instead of normalizing damage; the exact
/// functions here never silently approximate.

///|
fn rect_sort_compare(a : @c.Rect, b : @c.Rect) -> Int32 {
  if a.x < b.x {
    -1
  } else if a.x > b.x {
    1
  } else if a.y < b.y {
    -1
  } else if a.y > b.y {
    1
  } else if a.w < b.w {
    -1
  } else if a.w > b.w {
    1
  } else if a.h < b.h {
    -1
  } else if a.h > b.h {
    1
  } else {
    0
  }
}

///|
/// Declared degradation threshold for render callers (R4).
///
/// A frame carrying at least this many damage rectangles makes incremental
/// damage normalization pointless compared to repainting the whole frame, so a
/// caller may repaint everything instead of calling the exact normalizer. The
/// exact API itself is unchanged: it always returns the exact normalized
/// region regardless of size.
pub fn damage_full_redraw_rect_threshold() -> Int32 {
  4096
}

///|
/// True when a render caller should prefer a full-frame repaint over
/// incremental damage for a frame with `rect_count` incoming damage rectangles.
/// Purely advisory: exact damage functions never consult it.
pub fn damage_prefers_full_redraw(rect_count : Int32) -> Bool {
  rect_count >= damage_full_redraw_rect_threshold()
}

///|
/// Measurement counters produced by one normalization run. Used by tests and
/// by callers that want to observe pruning cost; nothing here changes the
/// result.
pub struct DamageNormalizeStats {
  input_count : Int32
  indexed_count : Int32
  output_count : Int32
  query_count : Int32
  candidate_total : Int32
  merge_count : Int32
  full_scan_queries : Int32
}

///|
/// Core normalizer: index every non-empty rectangle, then for each live
/// rectangle merge all overlap-or-touch neighbours into its bounding box and
/// re-query until the box stops growing.
fn damage_rects_normalize_core(
  rects : Array[@c.Rect],
) -> (Array[@c.Rect], DamageNormalizeStats) {
  let input_count = rects.length()
  // Slot lists are private copies; the caller's array is never mutated.
  let live : Array[@c.Rect] = []
  for r in rects {
    if !rect_is_empty(r) {
      live.push(r)
    }
  }
  let n = live.length()
  if n == 0 {
    return (
      [],
      {
        input_count,
        indexed_count: 0,
        output_count: 0,
        query_count: 0,
        candidate_total: 0,
        merge_count: 0,
        full_scan_queries: 0,
      },
    )
  }
  let alive : Array[Bool] = Array::make(n, true)
  let index = SpatialIndex::new()
  for i in 0..<n {
    let _ = index.insert(i, live[i])
  }
  let mut merge_count = 0
  for i in 0..<n {
    if !alive[i] {
      continue
    }
    let mut cur = live[i]
    let mut changed = true
    while changed {
      changed = false
      // Re-query with the current bounding box; the index holds every live
      // rectangle, so a candidate outside the current box is still found.
      let candidates = index.query_overlaps_or_touches(cur)
      for c in candidates {
        let cj = c.to_int()
        if cj == i || !alive[cj] {
          continue
        }
        if rect_overlaps_or_touches(cur, live[cj]) {
          cur = rect_union(cur, live[cj])
          alive[cj] = false
          let _ = index.remove(c)
          let _ = index.update(i, cur)
          merge_count = merge_count + 1
          changed = true
        }
      }
    }
    live[i] = cur
  }
  let out : Array[@c.Rect] = []
  for i in 0..<n {
    if alive[i] {
      out.push(live[i])
    }
  }
  out.sort_by(rect_sort_compare)
  let stats : DamageNormalizeStats = {
    input_count,
    indexed_count: n,
    output_count: out.length(),
    query_count: index.query_count(),
    candidate_total: index.candidate_total(),
    merge_count,
    full_scan_queries: index.full_scan_count(),
  }
  (out, stats)
}

///|
/// Normalizes an array of rectangles: drops empty rectangles, deduplicates,
/// removes contained rectangles, and merges overlapping or touching pairs by
/// bounding-box union until stable. Result is sorted deterministically.
pub fn damage_rects_normalize(rects : Array[@c.Rect]) -> Array[@c.Rect] {
  let (out, _) = damage_rects_normalize_core(rects)
  out
}

///|
/// Same exact result as `damage_rects_normalize`, plus the candidate / query /
/// merge counters of that run so callers and tests can observe pruning cost.
pub fn damage_rects_normalize_with_stats(
  rects : Array[@c.Rect],
) -> (Array[@c.Rect], DamageNormalizeStats) {
  damage_rects_normalize_core(rects)
}

///|
/// Normalizes a DamageRegion.
pub fn damage_normalize(region : @c.DamageRegion) -> @c.DamageRegion {
  { rects: damage_rects_normalize(region.rects), }
}

///|
/// Adds one rectangle to a DamageRegion and normalizes the result.
///
/// Kept exact and unchanged. Repeated use re-normalizes the whole region every
/// call, which is why callers adding several rectangles should use
/// `damage_add_many` instead.
pub fn damage_add(region : @c.DamageRegion, rect : @c.Rect) -> @c.DamageRegion {
  let rects = region.rects.copy()
  rects.push(rect)
  { rects: damage_rects_normalize(rects), }
}

///|
/// Batch entry point: adds every rectangle of `rects` to `region` and
/// normalizes once, instead of re-normalizing the whole region per rectangle.
/// Empty entries are dropped by the normalizer, and the region itself is not
/// mutated.
pub fn damage_add_many(
  region : @c.DamageRegion,
  rects : Array[@c.Rect],
) -> @c.DamageRegion {
  let all = region.rects.copy()
  for r in rects {
    all.push(r)
  }
  { rects: damage_rects_normalize(all), }
}

///|
/// Merges two DamageRegions and normalizes the result.
pub fn damage_merge(
  a : @c.DamageRegion,
  b : @c.DamageRegion,
) -> @c.DamageRegion {
  let rects = a.rects.copy()
  for r in b.rects {
    rects.push(r)
  }
  { rects: damage_rects_normalize(rects), }
}

///|
/// True when the normalized damage region contains no rectangles.
pub fn damage_is_empty(region : @c.DamageRegion) -> Bool {
  for r in region.rects {
    if !rect_is_empty(r) {
      return false
    }
  }
  true
}
