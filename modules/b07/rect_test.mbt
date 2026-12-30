///|
test "rect half-open touching does not intersect" {
  let a = test_rect(0.0, 0.0, 10.0, 10.0)
  let b = test_rect(10.0, 0.0, 10.0, 10.0)
  if rect_intersects(a, b) {
    fail("edge-touching rects must not intersect")
  }
  if !rect_overlaps_or_touches(a, b) {
    fail("edge-touching rects should count as touching for damage merge")
  }
  if rect_intersection(a, b) is Some(_) {
    fail("edge-touching intersection must be empty")
  }
  let u = rect_union(a, b)
  if !test_rect_eq(u, test_rect(0.0, 0.0, 20.0, 10.0)) {
    fail("union of touching rects should be bounding box")
  }
  // Half-open point boundaries.
  if !rect_contains_point(a, 0.0, 0.0) {
    fail("top-left corner is inside")
  }
  if !rect_contains_point(a, 9.999, 9.999) {
    fail("interior point is inside")
  }
  if rect_contains_point(a, 10.0, 5.0) {
    fail("right edge is excluded")
  }
  if rect_contains_point(a, 5.0, 10.0) {
    fail("bottom edge is excluded")
  }
  if !rect_contains_point(b, 10.0, 0.0) {
    fail("second rect includes its left/top edge")
  }
}

///|
test "rect corner touching does not intersect" {
  let a = test_rect(0.0, 0.0, 10.0, 10.0)
  let b = test_rect(10.0, 10.0, 5.0, 5.0)
  if rect_intersects(a, b) {
    fail("corner-touching rects must not intersect")
  }
  if rect_intersection(a, b) is Some(_) {
    fail("corner-touching intersection must be None")
  }
  let neg = test_rect(-10.0, -10.0, 10.0, 10.0)
  if rect_intersects(neg, a) {
    fail("rect touching at origin corner must not intersect")
  }
}

///|
test "rect negative coordinates intersection and union" {
  let a = test_rect(-10.0, -10.0, 5.0, 5.0)
  let b = test_rect(-8.0, -8.0, 5.0, 5.0)
  if !rect_intersects(a, b) {
    fail("negative coordinate rects overlap")
  }
  match rect_intersection(a, b) {
    Some(r) =>
      if !test_rect_eq(r, test_rect(-8.0, -8.0, 3.0, 3.0)) {
        fail("negative intersection mismatch")
      }
    None => fail("expected negative intersection")
  }
  let u = rect_union(a, b)
  if !test_rect_eq(u, test_rect(-10.0, -10.0, 7.0, 7.0)) {
    fail("negative union mismatch")
  }
  if !rect_contains_point(a, -10.0, -10.0) {
    fail("negative top-left included")
  }
  if rect_contains_point(a, -5.0, -5.0) {
    fail("negative right/bottom excluded")
  }
}

///|
test "rect empty rectangles never hit" {
  let normal = test_rect(0.0, 0.0, 10.0, 10.0)
  let empties : Array[@c.Rect] = [
    test_rect(0.0, 0.0, 0.0, 10.0),
    test_rect(0.0, 0.0, 10.0, 0.0),
    test_rect(0.0, 0.0, -1.0, 10.0),
    test_rect(0.0, 0.0, 10.0, -2.0),
    test_rect(5.0, 5.0, 0.0, 0.0),
  ]
  for e in empties {
    if !rect_is_empty(e) {
      fail("expected empty rect")
    }
    if rect_intersects(e, normal) || rect_intersects(normal, e) {
      fail("empty rect must not intersect")
    }
    if rect_intersects(e, e) {
      fail("empty rect must not intersect itself")
    }
    if rect_intersection(e, normal) is Some(_) {
      fail("empty intersection must be None")
    }
    if rect_contains_point(e, e.x, e.y) {
      fail("empty rect must not contain points")
    }
    if rect_contains_rect(e, normal) || rect_contains_rect(normal, e) {
      fail("empty rect must not participate in containment")
    }
    if rect_overlaps_or_touches(e, normal) {
      fail("empty rect must not overlap/touch")
    }
    let u = rect_union(e, normal)
    if !test_rect_eq(u, normal) {
      fail("union with empty should return the other rect")
    }
  }
}

///|
test "rect containment and inflation" {
  let outer = test_rect(0.0, 0.0, 10.0, 10.0)
  let inner = test_rect(1.0, 1.0, 3.0, 3.0)
  if !rect_contains_rect(outer, inner) {
    fail("outer should contain inner")
  }
  if !rect_contains_rect(outer, outer) {
    fail("rect should contain itself")
  }
  let protruding = test_rect(9.0, 0.0, 2.0, 2.0)
  if rect_contains_rect(outer, protruding) {
    fail("right boundary is half-open, 9+2 exceeds 10")
  }
  let edge_inner = test_rect(0.0, 0.0, 10.0, 10.0)
  if !rect_contains_rect(outer, edge_inner) {
    fail("equal bounds contain")
  }
  let neg_outer = test_rect(-20.0, -20.0, 10.0, 10.0)
  let neg_inner = test_rect(-15.0, -15.0, 2.0, 2.0)
  if !rect_contains_rect(neg_outer, neg_inner) {
    fail("negative containment")
  }
  let inflated = rect_inflate(inner, 1.0, 2.0)
  if !test_rect_eq(inflated, test_rect(0.0, -1.0, 5.0, 7.0)) {
    fail("inflate mismatch")
  }
  let collapsed = rect_inflate(inner, -2.0, 0.0)
  if !rect_is_empty(collapsed) {
    fail("over-shrunk rect becomes empty")
  }
  let empty = test_rect(0.0, 0.0, 0.0, 0.0)
  if !test_rect_eq(rect_inflate(empty, 1.0, 1.0), empty) {
    fail("inflating empty stays empty")
  }
}
