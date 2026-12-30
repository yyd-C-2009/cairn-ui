///|
fn verify_queries(
  idx : @spatial_index.SpatialIndex,
  entries : Map[Int32, @c.Rect],
  rng : @spatial_index.Prng,
  rounds : Int32,
  label : String,
) -> Unit raise {
  for _ in 0..<rounds {
    let q = test_rect(
      rng.next_double_range(-300.0, 300.0),
      rng.next_double_range(-300.0, 300.0),
      rng.next_double_range(-4.0, 180.0),
      rng.next_double_range(-4.0, 180.0),
    )
    check_ids(
      idx.query_intersects(q),
      brute_intersects(entries, q),
      "\{label}: intersects",
    )
    check_ids(
      idx.query_contained(q),
      brute_contained(entries, q),
      "\{label}: contained",
    )
    check_ids(
      idx.query_containing(q),
      brute_containing(entries, q),
      "\{label}: containing",
    )
    let px = rng.next_double_range(-300.0, 300.0)
    let py = rng.next_double_range(-300.0, 300.0)
    let point_hits = idx.query_point(px, py)
    check_ids(point_hits, brute_point(entries, px, py), "\{label}: point")
    match idx.hit_test(px, py) {
      Some(id) =>
        if point_hits.length() == 0 || point_hits[0] != id {
          fail("\{label}: hit_test mismatch")
        }
      None =>
        if point_hits.length() != 0 {
          fail("\{label}: hit_test None but point_hits nonempty")
        }
    }
  }
}

///|
test "random fixed seed vs brute force negative touching empty delete update" {
  let rng = @spatial_index.Prng::new(0x5eed1234L)
  let idx = @spatial_index.SpatialIndex::new()
  let entries : Map[Int32, @c.Rect] = Map([])
  let n = 240
  for i in 0..<n {
    let id = i + 1
    let r = test_rect(
      rng.next_double_range(-250.0, 250.0),
      rng.next_double_range(-250.0, 250.0),
      rng.next_double_range(-2.0, 80.0),
      rng.next_double_range(-2.0, 80.0),
    )
    let inserted = idx.insert(id, r)
    if @spatial_index.rect_is_empty(r) {
      if inserted {
        fail("insert of empty rect must return false")
      }
    } else {
      if !inserted {
        fail("insert of nonempty rect must return true")
      }
      entries.set(id, r)
    }
  }
  if idx.len() != entries.length() {
    fail("len mismatch after random insert")
  }
  verify_queries(idx, entries, rng, 80, "insert phase")

  // Boundary-derived queries and points: exact rect, edge-touching, just inside.
  for pair in entries.iter() {
    let id = pair.0
    if id % 7 == 0 {
      let r = pair.1
      let queries : Array[@c.Rect] = [
        r,
        test_rect(r.x + r.w, r.y, 10.0, 10.0),
        test_rect(r.x - 10.0, r.y, 10.0, 10.0),
        test_rect(r.x, r.y + r.h, 10.0, 10.0),
        test_rect(r.x, r.y - 10.0, 10.0, 10.0),
        test_rect(r.x + r.w - 0.001, r.y, 10.0, 10.0),
        test_rect(r.x, r.y + r.h - 0.001, r.w, r.h),
      ]
      for q in queries {
        check_ids(
          idx.query_intersects(q),
          brute_intersects(entries, q),
          "boundary intersects",
        )
        check_ids(
          idx.query_contained(q),
          brute_contained(entries, q),
          "boundary contained",
        )
        check_ids(
          idx.query_containing(q),
          brute_containing(entries, q),
          "boundary containing",
        )
      }
      let pts : Array[(Double, Double)] = [
        (r.x, r.y),
        (r.x + r.w, r.y),
        (r.x, r.y + r.h),
        (r.x + r.w, r.y + r.h),
        (r.x + r.w - 0.001, r.y + r.h - 0.001),
      ]
      for p in pts {
        check_ids(
          idx.query_point(p.0, p.1),
          brute_point(entries, p.0, p.1),
          "boundary point",
        )
      }
    }
  }

  // Delete a sizable deterministic subset, including double-remove checks.
  for i in 0..<n {
    if i % 3 == 0 || i % 11 == 0 {
      let id = i + 1
      let existed = entries.contains(id)
      let removed = idx.remove(id)
      if removed != existed {
        fail("remove return value mismatch")
      }
      if existed {
        entries.remove(id)
      }
      if idx.remove(id) {
        fail("double remove must return false")
      }
    }
  }
  if idx.len() != entries.length() {
    fail("len mismatch after random delete")
  }
  verify_queries(idx, entries, rng, 80, "delete phase")

  // Update a deterministic subset with fresh random rectangles (some empty).
  for i in 0..<n {
    if i % 5 == 0 {
      let id = i + 1
      let r = test_rect(
        rng.next_double_range(-250.0, 250.0),
        rng.next_double_range(-250.0, 250.0),
        rng.next_double_range(-2.0, 60.0),
        rng.next_double_range(-2.0, 60.0),
      )
      let existed = entries.contains(id)
      let updated = idx.update(id, r)
      if existed {
        if !updated {
          fail("update existing must return true")
        }
        if @spatial_index.rect_is_empty(r) {
          entries.remove(id)
        } else {
          entries.set(id, r)
        }
      } else if updated {
        fail("update missing id must return false")
      }
    }
  }
  if idx.len() != entries.length() {
    fail("len mismatch after random update")
  }
  verify_queries(idx, entries, rng, 80, "update phase")

  // Inserting an existing id updates rather than duplicating.
  let probe_rect = test_rect(0.0, 0.0, 10.0, 10.0)
  let _ = idx.insert(5001, probe_rect)
  entries.set(5001, probe_rect)
  let r2 = test_rect(-20.0, -20.0, 5.0, 5.0)
  if !idx.insert(5001, r2) {
    fail("insert existing id should update and return true")
  }
  entries.set(5001, r2)
  if idx.len() != entries.length() {
    fail("len mismatch after insert-existing update")
  }
  verify_queries(idx, entries, rng, 20, "insert existing phase")

  // Remove everything; index must be empty and every query empty.
  for pair in entries.iter() {
    if !idx.remove(pair.0) {
      fail("final remove of existing id failed")
    }
  }
  if idx.len() != 0 || !idx.is_empty() {
    fail("final index should be empty")
  }
  if idx.query_intersects(test_rect(-1000.0, -1000.0, 2000.0, 2000.0)).length() !=
    0 {
    fail("final empty query intersects")
  }
  if idx.query_point(0.0, 0.0).length() != 0 {
    fail("final empty point query")
  }
}
