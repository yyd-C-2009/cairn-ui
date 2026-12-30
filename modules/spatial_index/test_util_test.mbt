///|
/// Test helpers shared by the spatial_index tests.

///|
// Local aliases so blackbox tests can call the package API naturally.
let rect_is_empty : (@c.Rect) -> Bool = @spatial_index.rect_is_empty

///|
let rect_intersects : (@c.Rect, @c.Rect) -> Bool = @spatial_index.rect_intersects

///|
let rect_overlaps_or_touches : (@c.Rect, @c.Rect) -> Bool = @spatial_index.rect_overlaps_or_touches

///|
let rect_intersection : (@c.Rect, @c.Rect) -> @c.Rect? = @spatial_index.rect_intersection

///|
let rect_union : (@c.Rect, @c.Rect) -> @c.Rect = @spatial_index.rect_union

///|
let rect_contains_rect : (@c.Rect, @c.Rect) -> Bool = @spatial_index.rect_contains_rect

///|
let rect_contains_point : (@c.Rect, Double, Double) -> Bool = @spatial_index.rect_contains_point

///|
let rect_inflate : (@c.Rect, Double, Double) -> @c.Rect = @spatial_index.rect_inflate

///|
let damage_rects_normalize : (Array[@c.Rect]) -> Array[@c.Rect] = @spatial_index.damage_rects_normalize

///|
let damage_normalize : (@c.DamageRegion) -> @c.DamageRegion = @spatial_index.damage_normalize

///|
let damage_add : (@c.DamageRegion, @c.Rect) -> @c.DamageRegion = @spatial_index.damage_add

///|
let damage_merge : (@c.DamageRegion, @c.DamageRegion) -> @c.DamageRegion = @spatial_index.damage_merge

///|
let damage_is_empty : (@c.DamageRegion) -> Bool = @spatial_index.damage_is_empty

///|
fn test_rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn test_rect_eq(a : @c.Rect, b : @c.Rect) -> Bool {
  a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h
}

///|
fn check_ids(
  actual : Array[Int32],
  expected : Array[Int32],
  label : String,
) -> Unit raise {
  if actual.length() != expected.length() {
    fail(
      "\{label}: length mismatch, actual=\{actual.length()} expected=\{expected.length()}",
    )
  }
  for i in 0..<actual.length() {
    if actual[i] != expected[i] {
      fail(
        "\{label}: element \{i} mismatch, actual=\{actual[i]} expected=\{expected[i]}",
      )
    }
  }
}

///|
fn check_rects(
  actual : Array[@c.Rect],
  expected : Array[@c.Rect],
  label : String,
) -> Unit raise {
  if actual.length() != expected.length() {
    fail(
      "\{label}: rect count mismatch, actual=\{actual.length()} expected=\{expected.length()}",
    )
  }
  for i in 0..<actual.length() {
    if !test_rect_eq(actual[i], expected[i]) {
      fail("\{label}: rect \{i} mismatch")
    }
  }
}

///|
/// Brute-force reference for intersecting query over a Map of id -> rect.
fn brute_intersects(
  entries : Map[Int32, @c.Rect],
  query : @c.Rect,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for pair in entries.iter() {
    let id = pair.0
    let r = pair.1
    if rect_intersects(r, query) {
      out.push(id)
    }
  }
  out.sort()
  out
}

///|
/// Brute-force reference for contained-in-query search.
fn brute_contained(
  entries : Map[Int32, @c.Rect],
  query : @c.Rect,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for pair in entries.iter() {
    let id = pair.0
    let r = pair.1
    if rect_contains_rect(query, r) {
      out.push(id)
    }
  }
  out.sort()
  out
}

///|
/// Brute-force reference for containing-query search.
fn brute_containing(
  entries : Map[Int32, @c.Rect],
  query : @c.Rect,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for pair in entries.iter() {
    let id = pair.0
    let r = pair.1
    if rect_contains_rect(r, query) {
      out.push(id)
    }
  }
  out.sort()
  out
}

///|
/// Brute-force reference for point hit testing.
fn brute_point(
  entries : Map[Int32, @c.Rect],
  x : Double,
  y : Double,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for pair in entries.iter() {
    let id = pair.0
    let r = pair.1
    if rect_contains_point(r, x, y) {
      out.push(id)
    }
  }
  out.sort()
  out
}
