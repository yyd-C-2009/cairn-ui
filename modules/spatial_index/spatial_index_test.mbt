///|
test "spatial index boundaries negative empty and containment" {
  let idx = @spatial_index.SpatialIndex::new()
  if !idx.insert(1, test_rect(0.0, 0.0, 10.0, 10.0)) {
    fail("insert 1")
  }
  if !idx.insert(2, test_rect(10.0, 0.0, 10.0, 10.0)) {
    fail("insert 2")
  }
  if !idx.insert(3, test_rect(-5.0, -5.0, 5.0, 5.0)) {
    fail("insert 3")
  }
  if idx.insert(4, test_rect(0.0, 0.0, 0.0, 10.0)) {
    fail("empty width insert must be rejected")
  }
  if idx.insert(5, test_rect(0.0, 0.0, 10.0, -1.0)) {
    fail("negative height insert must be rejected")
  }
  if idx.len() != 3 || idx.is_empty() {
    fail("len after inserts")
  }
  // Touching rects do not intersect.
  check_ids(
    idx.query_intersects(test_rect(0.0, 0.0, 10.0, 10.0)),
    [1],
    "touch query 1",
  )
  check_ids(
    idx.query_intersects(test_rect(10.0, 0.0, 10.0, 10.0)),
    [2],
    "touch query 2",
  )
  check_ids(
    idx.query_intersects(test_rect(-5.0, -5.0, 5.0, 5.0)),
    [3],
    "negative query",
  )
  check_ids(
    idx.query_intersects(test_rect(-5.0, -5.0, 15.0, 15.0)),
    [1, 3],
    "partial range",
  )
  check_ids(
    idx.query_intersects(test_rect(-5.0, -5.0, 25.0, 15.0)),
    [1, 2, 3],
    "all range",
  )
  // Empty query never hits.
  check_ids(
    idx.query_intersects(test_rect(0.0, 0.0, 0.0, 0.0)),
    [],
    "empty query",
  )
  check_ids(
    idx.query_intersects(test_rect(0.0, 0.0, -3.0, 10.0)),
    [],
    "negative query size",
  )
  check_ids(
    idx.query_contained(test_rect(0.0, 0.0, 0.0, 10.0)),
    [],
    "empty contained",
  )
  check_ids(
    idx.query_containing(test_rect(0.0, 0.0, 0.0, 10.0)),
    [],
    "empty containing",
  )
  // Containment.
  check_ids(
    idx.query_contained(test_rect(0.0, 0.0, 15.0, 10.0)),
    [1],
    "contained",
  )
  check_ids(
    idx.query_contained(test_rect(-5.0, -5.0, 25.0, 15.0)),
    [1, 2, 3],
    "contained all",
  )
  check_ids(
    idx.query_contained(test_rect(0.0, 0.0, 10.0, 10.0)),
    [1],
    "contained exact",
  )
  check_ids(
    idx.query_containing(test_rect(1.0, 1.0, 1.0, 1.0)),
    [1],
    "containing",
  )
  check_ids(
    idx.query_containing(test_rect(10.0, 0.0, 5.0, 5.0)),
    [2],
    "containing 2",
  )
  check_ids(
    idx.query_containing(test_rect(-5.0, -5.0, 5.0, 5.0)),
    [3],
    "containing negative",
  )
  check_ids(
    idx.query_containing(test_rect(-5.0, -5.0, 20.0, 15.0)),
    [],
    "containing none",
  )
  // Point hit testing with half-open boundaries.
  check_ids(idx.query_point(0.0, 0.0), [1], "point origin")
  check_ids(idx.query_point(10.0, 5.0), [2], "point shared edge")
  check_ids(idx.query_point(-5.0, -5.0), [3], "point negative origin")
  check_ids(
    idx.query_point(-5.0, 0.0),
    [],
    "point negative bottom edge excluded",
  )
  check_ids(idx.query_point(20.0, 10.0), [], "point outside")
  check_ids(idx.query_point(0.0, 5.0), [1], "point left edge")
  match idx.hit_test(10.0, 5.0) {
    Some(id) => if id != 2 { fail("hit_test expected 2") }
    None => fail("hit_test expected Some(2)")
  }
  match idx.hit_test(30.0, 30.0) {
    Some(_) => fail("hit_test outside expected None")
    None => ()
  }
}

///|
test "spatial index stable sorted results and overlapping ids" {
  let idx = @spatial_index.SpatialIndex::new()
  let r = test_rect(0.0, 0.0, 10.0, 10.0)
  let _ = idx.insert(9, r)
  let _ = idx.insert(2, r)
  let _ = idx.insert(5, r)
  let _ = idx.insert(1, test_rect(-20.0, -20.0, 2.0, 2.0))
  check_ids(
    idx.query_intersects(test_rect(1.0, 1.0, 1.0, 1.0)),
    [2, 5, 9],
    "sorted",
  )
  check_ids(
    idx.query_contained(test_rect(0.0, 0.0, 10.0, 10.0)),
    [2, 5, 9],
    "sorted contained",
  )
  check_ids(idx.query_point(1.0, 1.0), [2, 5, 9], "sorted point")
  match idx.hit_test(1.0, 1.0) {
    Some(id) => if id != 2 { fail("hit_test should pick smallest id") }
    None => fail("expected hit")
  }
}

///|
test "spatial index update delete insert existing and clear" {
  let idx = @spatial_index.SpatialIndex::new()
  for i in 1..<=5 {
    let x = (i - 1).to_double() * 20.0
    let _ = idx.insert(i, test_rect(x, 0.0, 10.0, 10.0))
  }
  if idx.len() != 5 {
    fail("initial len")
  }
  // Update id 1 to far away position.
  if !idx.update(1, test_rect(50.0, 50.0, 5.0, 5.0)) {
    fail("update existing")
  }
  if idx.len() != 5 {
    fail("update keeps len")
  }
  check_ids(
    idx.query_intersects(test_rect(-1.0, -1.0, 12.0, 12.0)),
    [],
    "old position gone",
  )
  check_ids(
    idx.query_intersects(test_rect(50.0, 50.0, 5.0, 5.0)),
    [1],
    "new position present",
  )
  if idx.update(999, test_rect(0.0, 0.0, 5.0, 5.0)) {
    fail("update missing should return false")
  }
  if idx.len() != 5 {
    fail("update missing keeps len")
  }
  // insert existing id updates in place, no duplicate.
  if !idx.insert(2, test_rect(-30.0, -30.0, 4.0, 4.0)) {
    fail("insert existing id should update")
  }
  if idx.len() != 5 {
    fail("insert existing keeps len")
  }
  check_ids(
    idx.query_intersects(test_rect(-30.0, -30.0, 4.0, 4.0)),
    [2],
    "moved id 2",
  )
  check_ids(
    idx.query_intersects(test_rect(20.0, 0.0, 10.0, 10.0)),
    [],
    "old id 2 gone",
  )
  // Update to empty removes entry.
  if !idx.update(1, test_rect(0.0, 0.0, 0.0, 0.0)) {
    fail("update to empty removes existing")
  }
  if idx.len() != 4 {
    fail("len after empty update")
  }
  if idx.update(1, test_rect(0.0, 0.0, 1.0, 1.0)) {
    fail("update removed id should fail")
  }
  // Remove.
  if !idx.remove(3) {
    fail("remove 3")
  }
  if idx.remove(3) {
    fail("double remove should return false")
  }
  if idx.remove(12345) {
    fail("remove missing should return false")
  }
  if idx.len() != 3 {
    fail("len after remove")
  }
  check_ids(
    idx.query_intersects(test_rect(40.0, 0.0, 10.0, 10.0)),
    [],
    "removed id 3 gone",
  )
  // Remove remaining all the way down.
  if !idx.remove(2) || !idx.remove(4) || !idx.remove(5) {
    fail("remove remaining")
  }
  if !idx.is_empty() || idx.len() != 0 {
    fail("empty after removing all")
  }
  check_ids(
    idx.query_intersects(test_rect(-1000.0, -1000.0, 2000.0, 2000.0)),
    [],
    "empty index query",
  )
  check_ids(idx.query_point(0.0, 0.0), [], "empty index point")
  match idx.hit_test(0.0, 0.0) {
    Some(_) => fail("empty hit_test expected None")
    None => ()
  }
  // Clear from a populated state.
  let _ = idx.insert(7, test_rect(1.0, 1.0, 2.0, 2.0))
  let _ = idx.insert(8, test_rect(100.0, 100.0, 2.0, 2.0))
  if idx.len() != 2 {
    fail("len before clear")
  }
  idx.clear()
  if !idx.is_empty() || idx.len() != 0 {
    fail("len after clear")
  }
  check_ids(
    idx.query_intersects(test_rect(-10.0, -10.0, 200.0, 200.0)),
    [],
    "clear query",
  )
  // Index remains usable after clear.
  if !idx.insert(10, test_rect(1.0, 1.0, 1.0, 1.0)) {
    fail("insert after clear")
  }
  check_ids(
    idx.query_intersects(test_rect(1.0, 1.0, 1.0, 1.0)),
    [10],
    "query after clear",
  )
}

///|
test "spatial index remove all shuffled" {
  let idx = @spatial_index.SpatialIndex::new()
  for i in 1..<=64 {
    let x = (i % 8).to_double() * 15.0 - 40.0
    let y = (i / 8).to_double() * 15.0 - 40.0
    let _ = idx.insert(i, test_rect(x, y, 8.0, 8.0))
  }
  if idx.len() != 64 {
    fail("64 inserts")
  }
  // Remove in a stride order that exercises root and internal removals.
  let mut id = 1
  while id <= 64 {
    let target = id * 37 % 64 + 1
    if idx.remove(target) {
      // ok first time
    }
    id = id + 1
  }
  if idx.len() != 0 || !idx.is_empty() {
    fail("all should be removed")
  }
  check_ids(
    idx.query_intersects(test_rect(-100.0, -100.0, 200.0, 200.0)),
    [],
    "no leftovers",
  )
}

///|
test "spatial index cell boundary negative and large rect overflow" {
  let idx = @spatial_index.SpatialIndex::new()
  // Exactly covers cell (-1, -1).
  let _ = idx.insert(1, test_rect(-64.0, -64.0, 64.0, 64.0))
  // Large rectangle spans far more than the grid-cell limit and uses overflow.
  let _ = idx.insert(2, test_rect(-5000.0, -5000.0, 10000.0, 10000.0))
  let _ = idx.insert(3, test_rect(1000.0, 1000.0, 10.0, 10.0))
  check_ids(
    idx.query_intersects(test_rect(-64.0, -64.0, 1.0, 1.0)),
    [1, 2],
    "cell boundary query",
  )
  check_ids(
    idx.query_intersects(test_rect(0.0, 0.0, 1.0, 1.0)),
    [2],
    "touching cell boundary excluded",
  )
  check_ids(idx.query_point(-64.0, -64.0), [1, 2], "point at cell boundary")
  check_ids(
    idx.query_point(-0.001, -0.001),
    [1, 2],
    "point just inside negative cell",
  )
  check_ids(idx.query_point(0.0, 0.0), [2], "point on right/bottom boundary")
  check_ids(
    idx.query_point(1005.0, 1005.0),
    [2, 3],
    "point in small and large rect",
  )
  // Large query covering more than the query cell limit falls back to scan.
  check_ids(
    idx.query_intersects(test_rect(-6000.0, -6000.0, 20000.0, 20000.0)),
    [1, 2, 3],
    "huge query fallback",
  )
  check_ids(
    idx.query_contained(test_rect(-6000.0, -6000.0, 20000.0, 20000.0)),
    [1, 2, 3],
    "huge contained fallback",
  )
  check_ids(
    idx.query_containing(test_rect(-0.5, -0.5, 0.25, 0.25)),
    [1, 2],
    "large rect containing query",
  )
  // Update and remove large rectangle.
  if !idx.update(2, test_rect(2000.0, 2000.0, 3000.0, 3000.0)) {
    fail("update large rect")
  }
  check_ids(
    idx.query_point(-1000.0, -1000.0),
    [],
    "old large rect footprint gone",
  )
  check_ids(idx.query_point(2500.0, 2500.0), [2], "updated large rect present")
  if !idx.remove(2) {
    fail("remove large rect")
  }
  check_ids(
    idx.query_intersects(test_rect(-6000.0, -6000.0, 20000.0, 20000.0)),
    [1, 3],
    "large rect removed",
  )
}
