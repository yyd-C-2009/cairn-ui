///|
test "damage normalize drops empty and duplicates" {
  let region : @c.DamageRegion = {
    rects: [
      test_rect(0.0, 0.0, 10.0, 10.0),
      test_rect(0.0, 0.0, 10.0, 10.0),
      test_rect(3.0, 3.0, 0.0, 5.0),
      test_rect(3.0, 3.0, 5.0, 0.0),
      test_rect(-2.0, -2.0, -1.0, 5.0),
    ],
  }
  let normalized = damage_normalize(region)
  check_rects(
    normalized.rects,
    [test_rect(0.0, 0.0, 10.0, 10.0)],
    "dedup and filter",
  )
}

///|
test "damage normalize merges overlapping and touching" {
  let overlap : Array[@c.Rect] = [
    test_rect(5.0, 5.0, 10.0, 10.0),
    test_rect(0.0, 0.0, 10.0, 10.0),
  ]
  check_rects(
    damage_rects_normalize(overlap),
    [test_rect(0.0, 0.0, 15.0, 15.0)],
    "overlap merge",
  )
  let touching : Array[@c.Rect] = [
    test_rect(10.0, 0.0, 10.0, 10.0),
    test_rect(0.0, 0.0, 10.0, 10.0),
  ]
  check_rects(
    damage_rects_normalize(touching),
    [test_rect(0.0, 0.0, 20.0, 10.0)],
    "edge-touch merge",
  )
  let corner : Array[@c.Rect] = [
    test_rect(10.0, 10.0, 5.0, 5.0),
    test_rect(0.0, 0.0, 10.0, 10.0),
  ]
  check_rects(
    damage_rects_normalize(corner),
    [test_rect(0.0, 0.0, 15.0, 15.0)],
    "corner-touch merge",
  )
  let disjoint : Array[@c.Rect] = [
    test_rect(20.0, 0.0, 5.0, 5.0),
    test_rect(0.0, 0.0, 5.0, 5.0),
    test_rect(10.0, 0.0, 5.0, 5.0),
  ]
  check_rects(
    damage_rects_normalize(disjoint),
    [
      test_rect(0.0, 0.0, 5.0, 5.0),
      test_rect(10.0, 0.0, 5.0, 5.0),
      test_rect(20.0, 0.0, 5.0, 5.0),
    ],
    "disjoint sorted",
  )
}

///|
test "damage normalize removes contained and cascades" {
  let contained : Array[@c.Rect] = [
    test_rect(1.0, 1.0, 2.0, 2.0),
    test_rect(5.0, 5.0, 2.0, 2.0),
    test_rect(0.0, 0.0, 10.0, 10.0),
  ]
  check_rects(
    damage_rects_normalize(contained),
    [test_rect(0.0, 0.0, 10.0, 10.0)],
    "contained removal",
  )
  // A and B merge, then their bounding box touches C.
  let cascade : Array[@c.Rect] = [
    test_rect(7.0, 1.0, 2.0, 2.0),
    test_rect(3.0, 0.0, 4.0, 4.0),
    test_rect(0.0, 0.0, 4.0, 4.0),
  ]
  check_rects(
    damage_rects_normalize(cascade),
    [test_rect(0.0, 0.0, 9.0, 4.0)],
    "cascade merge",
  )
  // Input order must not change the deterministic result.
  let a : Array[@c.Rect] = [
    test_rect(-5.0, -5.0, 4.0, 4.0),
    test_rect(0.0, 0.0, 4.0, 4.0),
  ]
  let b : Array[@c.Rect] = [
    test_rect(0.0, 0.0, 4.0, 4.0),
    test_rect(-5.0, -5.0, 4.0, 4.0),
  ]
  check_rects(
    damage_rects_normalize(a),
    damage_rects_normalize(b),
    "order independent",
  )
}

///|
test "damage region merge add and emptiness" {
  let ra : @c.DamageRegion = { rects: [test_rect(0.0, 0.0, 10.0, 10.0)], }
  let rb : @c.DamageRegion = {
    rects: [test_rect(8.0, 0.0, 10.0, 10.0), test_rect(0.0, 0.0, 0.0, 0.0)],
  }
  let merged = damage_merge(ra, rb)
  check_rects(merged.rects, [test_rect(0.0, 0.0, 18.0, 10.0)], "merge regions")
  let added = damage_add(merged, test_rect(30.0, 30.0, 5.0, 5.0))
  check_rects(
    added.rects,
    [test_rect(0.0, 0.0, 18.0, 10.0), test_rect(30.0, 30.0, 5.0, 5.0)],
    "add rect",
  )
  let empty_region : @c.DamageRegion = { rects: [], }
  if !damage_is_empty(empty_region) {
    fail("empty region should be empty")
  }
  let only_empty : @c.DamageRegion = { rects: [test_rect(0.0, 0.0, 0.0, 5.0)], }
  if !damage_is_empty(only_empty) {
    fail("region of empty rect should be empty")
  }
  if damage_is_empty(merged) {
    fail("merged region should not be empty")
  }
}
