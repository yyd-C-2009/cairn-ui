///|
/// Damage-region (dirty rectangle) helpers.
///
/// A DamageRegion holds a list of rectangles to repaint. Normalization removes
/// empty rectangles, duplicates and contained rectangles, and merges any pair
/// that overlaps or touches (edge or corner) into their bounding-box union.
/// The output order is deterministic (sorted by x, y, w, h).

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
/// Normalizes an array of rectangles: drops empty rectangles, deduplicates,
/// removes contained rectangles, and merges overlapping or touching pairs by
/// bounding-box union until stable. Result is sorted deterministically.
pub fn damage_rects_normalize(rects : Array[@c.Rect]) -> Array[@c.Rect] {
  let sorted : Array[@c.Rect] = []
  for r in rects {
    if !rect_is_empty(r) {
      sorted.push(r)
    }
  }
  sorted.sort_by(rect_sort_compare)
  let mut out : Array[@c.Rect] = []
  for r in sorted {
    let mut cur = r
    let mut changed = true
    while changed {
      changed = false
      let next : Array[@c.Rect] = []
      for existing in out {
        if rect_overlaps_or_touches(cur, existing) {
          cur = rect_union(cur, existing)
          changed = true
        } else {
          next.push(existing)
        }
      }
      out = next
    }
    out.push(cur)
  }
  out.sort_by(rect_sort_compare)
  out
}

///|
/// Normalizes a DamageRegion.
pub fn damage_normalize(region : @c.DamageRegion) -> @c.DamageRegion {
  { rects: damage_rects_normalize(region.rects), }
}

///|
/// Adds one rectangle to a DamageRegion and normalizes the result.
pub fn damage_add(region : @c.DamageRegion, rect : @c.Rect) -> @c.DamageRegion {
  let rects = region.rects.copy()
  rects.push(rect)
  { rects: damage_rects_normalize(rects), }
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
