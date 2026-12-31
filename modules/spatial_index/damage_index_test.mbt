///|
/// Differential, adversarial and scale tests for the indexed damage normalizer.
///
/// The pre-R3.1.1 pairwise normalizer is kept below as the reference
/// implementation; every structured and randomized case compares the new
/// indexed implementation against it verbatim (same rectangles, same order).
/// All coordinates used here are small integers, which are exactly
/// representable, so bounding-box union association order cannot change a
/// single bit and any difference is a real semantics difference.

///|
fn legacy_rect_sort_compare(a : @c.Rect, b : @c.Rect) -> Int32 {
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
/// Reference implementation: the exact O(n^2) / O(n^3) body this task replaces.
fn legacy_damage_rects_normalize(rects : Array[@c.Rect]) -> Array[@c.Rect] {
  let sorted : Array[@c.Rect] = []
  for r in rects {
    if !@spatial_index.rect_is_empty(r) {
      sorted.push(r)
    }
  }
  sorted.sort_by(legacy_rect_sort_compare)
  let mut out : Array[@c.Rect] = []
  for r in sorted {
    let mut cur = r
    let mut changed = true
    while changed {
      changed = false
      let next : Array[@c.Rect] = []
      for existing in out {
        if @spatial_index.rect_overlaps_or_touches(cur, existing) {
          cur = @spatial_index.rect_union(cur, existing)
          changed = true
        } else {
          next.push(existing)
        }
      }
      out = next
    }
    out.push(cur)
  }
  out.sort_by(legacy_rect_sort_compare)
  out
}

///|
/// Normalized output must be: non-empty, strictly sorted by (x, y, w, h), and
/// pairwise neither overlapping nor touching.
fn check_normalized_invariants(
  out : Array[@c.Rect],
  label : String,
) -> Unit raise {
  for i, r in out {
    if @spatial_index.rect_is_empty(r) {
      fail("\{label}: output contains an empty rectangle")
    }
    if i > 0 && legacy_rect_sort_compare(out[i - 1], r) >= 0 {
      fail("\{label}: output not strictly sorted at \{i}")
    }
  }
  for i in 0..<out.length() {
    for j in (i + 1)..<out.length() {
      if @spatial_index.rect_overlaps_or_touches(out[i], out[j]) {
        fail("\{label}: output rects \{i} and \{j} still overlap or touch")
      }
    }
  }
}

///|
/// Asserts the new implementation matches the legacy reference exactly.
fn check_matches_legacy(input : Array[@c.Rect], label : String) -> Unit raise {
  let expected = legacy_damage_rects_normalize(input)
  let actual = @spatial_index.damage_rects_normalize(input)
  check_rects(actual, expected, label)
  check_normalized_invariants(actual, label)
  // Running twice must produce the identical sequence (determinism).
  check_rects(@spatial_index.damage_rects_normalize(input), actual, label)
}

///|
test "damage indexed matches legacy on sparse layout" {
  // Sparse rectangles on a wide grid: nothing touches, output is the sorted
  // input. This is the case the index is built for.
  let input : Array[@c.Rect] = []
  for i in 0..<120 {
    let col = i % 12
    let row = i / 12
    input.push(
      test_rect(col.to_double() * 128.0, row.to_double() * 128.0, 10.0, 10.0),
    )
  }
  check_matches_legacy(input, "sparse grid")
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(input)
  if out.length() != 120 {
    fail("sparse: expected no merges")
  }
  if stats.merge_count != 0 {
    fail("sparse: merge_count should be 0")
  }
  if stats.full_scan_queries != 0 {
    fail("sparse: no query should need a full scan")
  }
  // Each query visits its own cell plus one dilated ring, which contains only
  // itself for a 128 DIP stride, so candidates stay linear in n.
  if stats.candidate_total > 4 * 120 {
    fail("sparse: candidate_total=\{stats.candidate_total} should stay near n")
  }
}

///|
test "damage indexed matches legacy on corner contact and cell boundaries" {
  // Edge touching exactly on a cell boundary (x = 64), corner touching across
  // two cells, negative-side cell boundaries, and a non-touching neighbour.
  let input : Array[@c.Rect] = [
    test_rect(0.0, 0.0, 64.0, 64.0),
    test_rect(64.0, 0.0, 64.0, 64.0),
    test_rect(128.0, 64.0, 64.0, 64.0),
    test_rect(-64.0, -64.0, 64.0, 64.0),
    test_rect(-128.0, -64.0, 64.0, 64.0),
    test_rect(500.0, 500.0, 10.0, 10.0),
    test_rect(511.0, 500.0, 10.0, 10.0),
  ]
  check_matches_legacy(input, "corner and cell boundary")
  let expected : Array[@c.Rect] = [
    // (0,0,64,64) + (64,0,64,64) + (128,64,64,64) chain through edges/corner,
    // then the negative-side pair joins through the corner at (0,0) and the
    // edge on x = -64: everything ends up in one bounding box.
    test_rect(-128.0, -64.0, 320.0, 192.0),
    // 500..510 and 511..521 leave a 1 DIP gap: they must stay separate.
    test_rect(500.0, 500.0, 10.0, 10.0),
    test_rect(511.0, 500.0, 10.0, 10.0),
  ]
  check_rects(@spatial_index.damage_rects_normalize(input), expected, "corner")
  let (_, stats) = @spatial_index.damage_rects_normalize_with_stats(input)
  if stats.full_scan_queries != 0 {
    fail("corner: small boxes must not need a full scan")
  }
}

///|
test "damage indexed matches legacy on bridge repeated expansion" {
  // Each rectangle is only reachable after the previous merge expanded the
  // bounding box, so a single query pass is not enough: the box has to be
  // re-queried until it stops growing.
  let bridge : Array[@c.Rect] = [
    test_rect(0.0, 0.0, 10.0, 10.0),
    test_rect(10.0, 0.0, 10.0, 2.0),
    test_rect(20.0, 2.0, 5.0, 8.0),
    test_rect(25.0, 10.0, 5.0, 5.0),
    test_rect(30.0, 15.0, 5.0, 5.0),
    test_rect(35.0, 20.0, 5.0, 5.0),
    test_rect(40.0, 25.0, 5.0, 5.0),
  ]
  check_matches_legacy(bridge, "bridge")
  check_rects(
    @spatial_index.damage_rects_normalize(bridge),
    [test_rect(0.0, 0.0, 45.0, 30.0)],
    "bridge bbox",
  )
  // Same set in reverse and in a scrambled order: the fixpoint is unique and
  // the output is input-order independent.
  let reversed : Array[@c.Rect] = []
  let mut i = bridge.length()
  while i > 0 {
    i = i - 1
    reversed.push(bridge[i])
  }
  check_rects(
    @spatial_index.damage_rects_normalize(reversed),
    @spatial_index.damage_rects_normalize(bridge),
    "bridge reversed",
  )
  let shuffled : Array[@c.Rect] = [
    bridge[4],
    bridge[0],
    bridge[6],
    bridge[2],
    bridge[1],
    bridge[5],
    bridge[3],
  ]
  check_rects(
    @spatial_index.damage_rects_normalize(shuffled),
    @spatial_index.damage_rects_normalize(bridge),
    "bridge shuffled",
  )
  // A bridge built out of corner-only contacts wide enough to cross cells.
  let wide : Array[@c.Rect] = [
    test_rect(0.0, 0.0, 64.0, 64.0),
    test_rect(64.0, 64.0, 64.0, 1.0),
    test_rect(128.0, 65.0, 64.0, 64.0),
    test_rect(192.0, 129.0, 64.0, 64.0),
  ]
  check_matches_legacy(wide, "wide corner bridge")
  check_rects(
    @spatial_index.damage_rects_normalize(wide),
    [test_rect(0.0, 0.0, 256.0, 193.0)],
    "wide bridge bbox",
  )
}

///|
test "damage indexed matches legacy on dense overlap" {
  let dense : Array[@c.Rect] = []
  for i in 0..<400 {
    let col = i % 20
    let row = i / 20
    dense.push(
      test_rect(col.to_double() * 4.0, row.to_double() * 4.0, 100.0, 100.0),
    )
  }
  check_matches_legacy(dense, "dense overlap")
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(dense)
  if out.length() != 1 {
    fail("dense: everything must merge into one rectangle")
  }
  if stats.merge_count != 399 {
    fail("dense: expected 399 merges, got \{stats.merge_count}")
  }
  // Merged-away rectangles are removed from the index, so the repeated queries
  // do not re-test them: candidates stay proportional to cell occupancy instead
  // of growing quadratically (raw ids include multi-cell duplicates).
  if stats.candidate_total > 8 * 400 {
    fail(
      "dense: candidate_total=\{stats.candidate_total} should stay proportional to n",
    )
  }
  // Duplicates of one rectangle collapse to that rectangle.
  let dup : Array[@c.Rect] = [
    test_rect(7.0, 7.0, 9.0, 9.0),
    test_rect(7.0, 7.0, 9.0, 9.0),
    test_rect(7.0, 7.0, 9.0, 9.0),
    test_rect(3.0, 3.0, 1.0, 1.0),
  ]
  check_matches_legacy(dup, "duplicates")
  check_rects(
    @spatial_index.damage_rects_normalize(dup),
    [test_rect(3.0, 3.0, 1.0, 1.0), test_rect(7.0, 7.0, 9.0, 9.0)],
    "duplicates dedup",
  )
}

///|
test "damage indexed matches legacy on fixed-seed random shapes" {
  let rng = @spatial_index.Prng::new(0x5eed1234L)
  // Three generators: dense small integers, wide sparse integers, and a mix
  // that includes empty rectangles and negative coordinates.
  for round in 0..<3 {
    let span = if round == 0 { 200 } else if round == 1 { 2000 } else { 600 }
    let max_size = if round == 0 { 20 } else if round == 1 { 10 } else { 40 }
    let input : Array[@c.Rect] = []
    for _ in 0..<260 {
      input.push(
        test_rect(
          rng.next_int_range(-span, span).to_double(),
          rng.next_int_range(-span, span).to_double(),
          rng.next_int_range(-2, max_size).to_double(),
          rng.next_int_range(-2, max_size).to_double(),
        ),
      )
    }
    check_matches_legacy(input, "random round \{round}")
  }
}

///|
test "damage indexed scale and candidate counts on 20k sparse rects" {
  // 200x100 grid, 128 DIP stride, nothing touches: the indexed normalizer must
  // stay near O(n) in both queries and candidates.
  let n = 20000
  let input : Array[@c.Rect] = []
  for i in 0..<n {
    let col = i % 200
    let row = i / 200
    input.push(
      test_rect(col.to_double() * 128.0, row.to_double() * 128.0, 10.0, 10.0),
    )
  }
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(input)
  if out.length() != n {
    fail("scale: expected many rects, got \{out.length()}")
  }
  if stats.merge_count != 0 || stats.indexed_count != n {
    fail("scale: unexpected merge or index count")
  }
  if stats.query_count != n {
    fail("scale: expected one query per rect, got \{stats.query_count}")
  }
  if stats.full_scan_queries != 0 {
    fail("scale: no full scan expected, got \{stats.full_scan_queries}")
  }
  // Candidates stay linear: one own id per query plus at most a small ring.
  if stats.candidate_total > 4 * n {
    fail(
      "scale: candidate_total=\{stats.candidate_total} exceeds 4n for sparse input",
    )
  }
  for i in 1..<out.length() {
    if legacy_rect_sort_compare(out[i - 1], out[i]) >= 0 {
      fail("scale: output not strictly sorted at \{i}")
    }
  }
}

///|
test "damage indexed records worst-case candidate blowup in one cell" {
  // Declared worst case: 400 tiny non-touching rectangles sitting inside a
  // single 64 DIP cell. Every query returns the whole cell as candidates, so
  // candidate_total is Theta(n^2) even though nothing merges. This is why the
  // module never claims O(n log n) for arbitrary input.
  let n = 400
  let packed : Array[@c.Rect] = []
  for i in 0..<n {
    let col = i % 20
    let row = i / 20
    packed.push(
      test_rect(col.to_double() * 3.0, row.to_double() * 3.0, 1.0, 1.0),
    )
  }
  check_matches_legacy(packed, "packed cell")
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(packed)
  if out.length() != n || stats.merge_count != 0 {
    fail("packed: expected no merges")
  }
  if stats.candidate_total < n * n {
    fail(
      "packed: expected the documented quadratic candidate count, got \{stats.candidate_total}",
    )
  }
  if stats.full_scan_queries != 0 {
    fail("packed: cell iteration must still be used")
  }
}

///|
test "damage indexed records worst-case candidate blowup with overflow rects" {
  // Declared worst case: rectangles bigger than 16x16 cells (more than 256
  // cells) go to the index overflow list, which every query scans, so again
  // candidate_total is Theta(n^2) for non-touching input.
  let n = 100
  let huge : Array[@c.Rect] = []
  for i in 0..<n {
    let col = i % 10
    let row = i / 10
    huge.push(
      test_rect(
        col.to_double() * 3000.0,
        row.to_double() * 3000.0,
        2000.0,
        2000.0,
      ),
    )
  }
  check_matches_legacy(huge, "overflow rects")
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(huge)
  if out.length() != n || stats.merge_count != 0 {
    fail("overflow: expected no merges")
  }
  if stats.candidate_total < n * n {
    fail(
      "overflow: expected the documented quadratic candidate count, got \{stats.candidate_total}",
    )
  }
}

///|
test "damage indexed chain triggers full scan fallback and still merges" {
  // A 400-link chain of 2048x64 rectangles (32 cells wide, so still cell
  // indexed) that grows one link per re-query. Once the merged box spans more
  // than the 4096-cell query budget the index falls back to scanning every
  // entry; the result must still be exact.
  let n = 400
  let chain : Array[@c.Rect] = []
  for i in 0..<n {
    chain.push(test_rect(i.to_double() * 2048.0, 0.0, 2048.0, 64.0))
  }
  check_matches_legacy(chain, "long chain")
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(chain)
  check_rects(
    out,
    [test_rect(0.0, 0.0, n.to_double() * 2048.0, 64.0)],
    "long chain bbox",
  )
  if stats.merge_count != n - 1 {
    fail("chain: expected one fewer merge than rects, got \{stats.merge_count}")
  }
  if stats.full_scan_queries <= 0 {
    fail("chain: expected the declared full-scan fallback to be exercised")
  }
  // Re-querying until stable costs one query per link plus the terminating
  // query, not a quadratic number of queries.
  if stats.query_count > 3 * n {
    fail("chain: query_count=\{stats.query_count} should stay linear in n")
  }
}

///|
test "damage batch add equals repeated add and does one normalization" {
  let region : @c.DamageRegion = { rects: [test_rect(0.0, 0.0, 10.0, 10.0)], }
  let incoming : Array[@c.Rect] = []
  for i in 0..<300 {
    let col = i % 30
    let row = i / 30
    incoming.push(
      test_rect(
        100.0 + col.to_double() * 40.0,
        row.to_double() * 40.0,
        20.0,
        20.0,
      ),
    )
  }
  // Batch entry point.
  let batched = @spatial_index.damage_add_many(region, incoming)
  // Reference: one normalize of the concatenation, and the old per-rect fold.
  let concatenated = region.rects.copy()
  for r in incoming {
    concatenated.push(r)
  }
  check_rects(
    batched.rects,
    @spatial_index.damage_rects_normalize(concatenated),
    "batch equals one normalize",
  )
  let mut folded = region
  for r in incoming {
    folded = @spatial_index.damage_add(folded, r)
  }
  check_rects(batched.rects, folded.rects, "batch equals fold")
  // Neither input region nor the batch argument is mutated.
  check_rects(region.rects, [test_rect(0.0, 0.0, 10.0, 10.0)], "region intact")
  if incoming.length() != 300 {
    fail("batch: input array must not be mutated")
  }
  // Empty rectangles are dropped and an empty batch is a no-op normalize.
  let with_empty = @spatial_index.damage_add_many(region, [
    test_rect(5.0, 5.0, 0.0, 10.0),
    test_rect(5.0, 5.0, 10.0, 10.0),
  ])
  check_rects(
    with_empty.rects,
    [test_rect(0.0, 0.0, 15.0, 15.0)],
    "batch skips empty",
  )
  check_rects(
    @spatial_index.damage_add_many(region, []).rects,
    [test_rect(0.0, 0.0, 10.0, 10.0)],
    "batch empty",
  )
}

///|
test "damage declared full-redraw threshold is advisory only" {
  if @spatial_index.damage_full_redraw_rect_threshold() != 4096 {
    fail("threshold constant changed")
  }
  if @spatial_index.damage_prefers_full_redraw(4095) {
    fail("threshold must not trigger below 4096")
  }
  if !@spatial_index.damage_prefers_full_redraw(4096) {
    fail("threshold must trigger at 4096")
  }
  if !@spatial_index.damage_prefers_full_redraw(5000) {
    fail("threshold must trigger above 4096")
  }
  // The exact API ignores the threshold: with more than 4096 rectangles it
  // still returns the exact normalized result.
  let n = 4200
  let input : Array[@c.Rect] = []
  for i in 0..<n {
    let col = i % 140
    let row = i / 140
    input.push(
      test_rect(col.to_double() * 128.0, row.to_double() * 128.0, 10.0, 10.0),
    )
  }
  let (out, stats) = @spatial_index.damage_rects_normalize_with_stats(input)
  if out.length() != n || stats.merge_count != 0 {
    fail("exact API must not approximate above the advisory threshold")
  }
  check_rects(out, legacy_damage_rects_normalize(input), "above threshold")
}
