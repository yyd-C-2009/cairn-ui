///|
/// Rectangle helpers for Cairn-UI.
///
/// Contract: origin top-left, x grows right, y grows down; rectangles are
/// left-closed / right-open and top-closed / bottom-open (`[x, x+w) x [y, y+h)`).
/// Width and height are expected to be non-negative; any rectangle with
/// `w <= 0` or `h <= 0` (including NaN) is empty and never intersects or hits
/// anything.

///|
/// Returns true when the rectangle is empty and must not hit anything.
pub fn rect_is_empty(r : @c.Rect) -> Bool {
  !(r.w > 0.0 && r.h > 0.0)
}

///|
/// True when both rectangles are non-empty and share positive area.
/// Touching edges/corners (positive width or height overlap equal to zero) do
/// not count as intersecting because the edges are half-open.
pub fn rect_intersects(a : @c.Rect, b : @c.Rect) -> Bool {
  if rect_is_empty(a) || rect_is_empty(b) {
    return false
  }
  a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

///|
/// True when both are non-empty and their closed extents touch or overlap
/// (edge-adjacent or corner-adjacent counts). Used for damage-region merging.
pub fn rect_overlaps_or_touches(a : @c.Rect, b : @c.Rect) -> Bool {
  if rect_is_empty(a) || rect_is_empty(b) {
    return false
  }
  a.x <= b.x + b.w && b.x <= a.x + a.w && a.y <= b.y + b.h && b.y <= a.y + a.h
}

///|
/// Intersection of two rectangles, or None when empty or only touching.
pub fn rect_intersection(a : @c.Rect, b : @c.Rect) -> @c.Rect? {
  if rect_is_empty(a) || rect_is_empty(b) {
    return None
  }
  let x = if a.x > b.x { a.x } else { b.x }
  let y = if a.y > b.y { a.y } else { b.y }
  let right_a = a.x + a.w
  let right_b = b.x + b.w
  let right = if right_a < right_b { right_a } else { right_b }
  let bottom_a = a.y + a.h
  let bottom_b = b.y + b.h
  let bottom = if bottom_a < bottom_b { bottom_a } else { bottom_b }
  let w = right - x
  let h = bottom - y
  if w > 0.0 && h > 0.0 {
    Some({ x, y, w, h, })
  } else {
    None
  }
}

///|
/// Bounding-box union (inflating merge) of two rectangles.
/// If either rectangle is empty, the other is returned unchanged.
pub fn rect_union(a : @c.Rect, b : @c.Rect) -> @c.Rect {
  if rect_is_empty(a) {
    return b
  }
  if rect_is_empty(b) {
    return a
  }
  let x = if a.x < b.x { a.x } else { b.x }
  let y = if a.y < b.y { a.y } else { b.y }
  let right_a = a.x + a.w
  let right_b = b.x + b.w
  let right = if right_a > right_b { right_a } else { right_b }
  let bottom_a = a.y + a.h
  let bottom_b = b.y + b.h
  let bottom = if bottom_a > bottom_b { bottom_a } else { bottom_b }
  { x, y, w: right - x, h: bottom - y, }
}

///|
/// True when `outer` fully contains `inner`. Empty rectangles never count:
/// an empty `outer` contains nothing and an empty `inner` is not a hit.
pub fn rect_contains_rect(outer : @c.Rect, inner : @c.Rect) -> Bool {
  if rect_is_empty(outer) || rect_is_empty(inner) {
    return false
  }
  outer.x <= inner.x &&
  outer.y <= inner.y &&
  outer.x + outer.w >= inner.x + inner.w &&
  outer.y + outer.h >= inner.y + inner.h
}

///|
/// Point hit test with half-open boundaries: x in [r.x, r.x+r.w),
/// y in [r.y, r.y+r.h). Empty rectangles never hit.
pub fn rect_contains_point(r : @c.Rect, x : Double, y : Double) -> Bool {
  if rect_is_empty(r) {
    return false
  }
  x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

///|
/// Expands/shrinks a rectangle by the given inset on each side.
/// Returns an empty rectangle when the result has non-positive size.
pub fn rect_inflate(r : @c.Rect, dx : Double, dy : Double) -> @c.Rect {
  if rect_is_empty(r) {
    return r
  }
  let w = r.w + dx * 2.0
  let h = r.h + dy * 2.0
  if w > 0.0 && h > 0.0 {
    { x: r.x - dx, y: r.y - dy, w, h, }
  } else {
    { x: r.x, y: r.y, w: 0.0, h: 0.0, }
  }
}
