///|
/// Tests for the overlap-or-touch query added for the damage normalizer, plus
/// the query counters used to observe candidate counts.

///|
test "spatial index overlap-or-touch reaches across cell boundaries" {
  let idx = @spatial_index.SpatialIndex::new()
  // Exactly one cell each, touching along x = 64 (a cell boundary).
  let _ = idx.insert(1, test_rect(0.0, 0.0, 64.0, 64.0))
  let _ = idx.insert(2, test_rect(64.0, 0.0, 64.0, 64.0))
  // Diagonal neighbour in cell (2, 2): corner contact at (192, 192).
  let _ = idx.insert(3, test_rect(128.0, 128.0, 64.0, 64.0))
  // Negative side, touching across x = -64.
  let _ = idx.insert(4, test_rect(-64.0, -64.0, 64.0, 64.0))
  let _ = idx.insert(5, test_rect(-128.0, -64.0, 64.0, 64.0))
  // 1 DIP gap from (0,0,64,64): must not be reported as touching.
  let _ = idx.insert(6, test_rect(65.0, 0.0, 10.0, 10.0))
  // Overlapping pair.
  let _ = idx.insert(7, test_rect(4.0, 4.0, 10.0, 10.0))
  check_ids(
    idx.query_overlaps_or_touches(test_rect(0.0, 0.0, 64.0, 64.0)),
    [1, 2, 4, 7],
    "touch query across cell boundary",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(64.0, 64.0, 64.0, 64.0)),
    [1, 2, 3],
    "corner touch query",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(-128.0, -64.0, 64.0, 64.0)),
    [4, 5],
    "negative touch query",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(65.0, 0.0, 10.0, 10.0)),
    [2, 6],
    "gap neighbour excluded",
  )
  // Overlap still works and empty queries hit nothing.
  check_ids(
    idx.query_overlaps_or_touches(test_rect(5.0, 5.0, 1.0, 1.0)),
    [1, 7],
    "overlap included",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(0.0, 0.0, 0.0, 10.0)),
    [],
    "empty query",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(1000.0, 1000.0, 1.0, 1.0)),
    [],
    "far query",
  )
  // A rectangle larger than the per-rect cell budget lives in the overflow
  // list and must still be reachable from a touching query far away.
  let _ = idx.insert(8, test_rect(-5000.0, -5000.0, 10000.0, 10000.0))
  check_ids(
    idx.query_overlaps_or_touches(test_rect(5000.0, 5000.0, 10.0, 10.0)),
    [8],
    "overflow rect touch",
  )
  check_ids(
    idx.query_overlaps_or_touches(test_rect(5001.0, 5001.0, 10.0, 10.0)),
    [],
    "overflow rect gap",
  )
}

///|
test "spatial index query counters report candidate work" {
  let idx = @spatial_index.SpatialIndex::new()
  for i in 0..<8 {
    let _ = idx.insert(i, test_rect(i.to_double() * 10.0, 0.0, 9.0, 9.0))
  }
  if idx.query_count() != 0 ||
    idx.candidate_total() != 0 ||
    idx.full_scan_count() != 0 {
    fail("counters must start at zero")
  }
  let hits = idx.query_intersects(test_rect(0.0, 0.0, 30.0, 30.0))
  check_ids(hits, [0, 1, 2], "intersects still exact")
  if idx.query_count() != 1 {
    fail("expected 1 query, got \{idx.query_count()}")
  }
  if idx.candidate_total() < hits.length() {
    fail("candidate_total must cover at least the returned ids")
  }
  let before = idx.candidate_total()
  let _ = idx.query_point(5.0, 5.0)
  if idx.candidate_total() != before {
    fail("point queries must not change the candidate counter")
  }
  // Sparse query: candidates stay proportional to the touched cells.
  idx.reset_stats()
  if idx.query_count() != 0 || idx.candidate_total() != 0 {
    fail("reset_stats must clear the counters without touching entries")
  }
  // Query on an empty cell: no candidates at all.
  let _ = idx.query_intersects(test_rect(9000.0, 9000.0, 9.0, 9.0))
  if idx.candidate_total() != 0 || idx.full_scan_count() != 0 {
    fail("empty-cell query produced \{idx.candidate_total()} candidates")
  }
  // The eight entries above sit in two cells (0,0) and (1,0), so a query over
  // cell (0,0) sees at most those eight ids - never the whole table by scan.
  idx.reset_stats()
  let _ = idx.query_intersects(test_rect(0.0, 0.0, 9.0, 9.0))
  if idx.query_count() != 1 || idx.candidate_total() > 8 {
    fail(
      "cell query produced \{idx.candidate_total()} candidates, expected <= 8",
    )
  }
  if idx.full_scan_count() != 0 {
    fail("small query must not fall back to a full scan")
  }
  // Oversized query: declared degradation, every entry becomes a candidate.
  idx.reset_stats()
  let _ = idx.query_intersects(test_rect(-6000.0, -6000.0, 20000.0, 20000.0))
  if idx.full_scan_count() != 1 {
    fail("huge query must be counted as a full scan")
  }
  if idx.candidate_total() < 8 {
    fail("huge query must produce every entry as a candidate")
  }
  // clear() resets the counters along with the entries.
  idx.clear()
  if idx.query_count() != 0 ||
    idx.candidate_total() != 0 ||
    idx.full_scan_count() != 0 {
    fail("clear must reset the counters")
  }
  check_ids(
    idx.query_overlaps_or_touches(test_rect(0.0, 0.0, 10.0, 10.0)),
    [],
    "cleared index",
  )
}

///|
test "spatial index overlap-or-touch matches brute force on a fixed seed" {
  let rng = @spatial_index.Prng::new(0x0b07b07L)
  let idx = @spatial_index.SpatialIndex::new()
  let rects : Array[@c.Rect] = []
  for i in 0..<300 {
    let r = test_rect(
      rng.next_int_range(-500, 500).to_double(),
      rng.next_int_range(-500, 500).to_double(),
      rng.next_int_range(0, 80).to_double(),
      rng.next_int_range(0, 80).to_double(),
    )
    rects.push(r)
    let _ = idx.insert(i, r)
  }
  for _ in 0..<120 {
    let q = test_rect(
      rng.next_int_range(-600, 600).to_double(),
      rng.next_int_range(-600, 600).to_double(),
      rng.next_int_range(0, 120).to_double(),
      rng.next_int_range(0, 120).to_double(),
    )
    let expected : Array[Int32] = []
    for i, r in rects {
      if @spatial_index.rect_overlaps_or_touches(r, q) {
        expected.push(i)
      }
    }
    expected.sort()
    check_ids(idx.query_overlaps_or_touches(q), expected, "touch brute force")
  }
}
