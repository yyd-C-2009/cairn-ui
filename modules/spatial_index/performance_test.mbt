///|
/// Brute-force reference over a dense id-indexed array (id = index + 1).
fn brute_perf_intersects(
  rects : Array[@c.Rect],
  query : @c.Rect,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for i, r in rects {
    if @spatial_index.rect_intersects(r, query) {
      out.push(i + 1)
    }
  }
  out.sort()
  out
}

///|
test "spatial index 100k items and 100k queries" {
  let rng = @spatial_index.Prng::new(0xc0ffee01L)
  let idx = @spatial_index.SpatialIndex::new()
  let n = 100000
  let rects : Array[@c.Rect] = []
  for i in 0..<n {
    let r = test_rect(
      rng.next_double_range(-10000.0, 10000.0),
      rng.next_double_range(-10000.0, 10000.0),
      rng.next_double_range(1.0, 60.0),
      rng.next_double_range(1.0, 60.0),
    )
    rects.push(r)
    if !idx.insert(i + 1, r) {
      fail("100k insert failed")
    }
  }
  if idx.len() != n {
    fail("100k len mismatch")
  }
  let query_count = 100000
  let mut total_hits = 0
  let mut sampled = 0
  for qi in 0..<query_count {
    let q = test_rect(
      rng.next_double_range(-10000.0, 10000.0),
      rng.next_double_range(-10000.0, 10000.0),
      rng.next_double_range(1.0, 40.0),
      rng.next_double_range(1.0, 40.0),
    )
    let res = idx.query_intersects(q)
    total_hits = total_hits + res.length()
    // Every result must be strictly ascending (sorted and duplicate-free).
    for j in 1..<res.length() {
      if res[j] <= res[j - 1] {
        fail("100k query results not strictly ascending")
      }
    }
    // Sample brute-force comparisons over all 100k rectangles.
    if qi % 2500 == 0 {
      let expected = brute_perf_intersects(rects, q)
      check_ids(res, expected, "100k sampled query")
      sampled = sampled + 1
    }
  }
  if sampled != 40 {
    fail("expected 40 sampled brute-force comparisons")
  }
  if total_hits == 0 {
    fail("expected some hits across 100k queries")
  }
  // Point query sampling on the 100k index (validates pruning at scale).
  for pi in 0..<20 {
    let px = rng.next_double_range(-10000.0, 10000.0)
    let py = rng.next_double_range(-10000.0, 10000.0)
    let hits = idx.query_point(px, py)
    for j in 1..<hits.length() {
      if hits[j] <= hits[j - 1] {
        fail("100k point results not sorted")
      }
    }
    if pi == 0 {
      // Cross-check one point query with brute force.
      let expected : Array[Int32] = []
      for i, r in rects {
        if @spatial_index.rect_contains_point(r, px, py) {
          expected.push(i + 1)
        }
      }
      expected.sort()
      check_ids(hits, expected, "100k sampled point query")
    }
  }
}
