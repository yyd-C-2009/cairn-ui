// Independent tests for C09 downsampling.

///|
fn smp(x : Double, y : Double) -> Sample {
  { x, y }
}

///|
fn ascending_unique(arr : Array[Int32]) -> Bool {
  let mut i = 1
  while i < arr.length() {
    if arr[i] <= arr[i - 1] {
      return false
    }
    i = i + 1
  }
  true
}

///|
test "million-point sample deterministic LTTB and minmax budget/endpoints" {
  let n = 1_000_000
  let samples : Array[Sample] = []
  let mut i = 0
  while i < n {
    let x = i.to_double()
    let y = ((i % 97).to_double() * 0.25) + (if i == 500_000 { 500.0 } else { 0.0 })
    samples.push({ x, y })
    i = i + 1
  }
  let res = match downsample(samples, 0.0, (n - 1).to_double(), 1000, Lttb) {
    Ok(r) => r
    Err(e) => fail("lttb downsample failed: " + e)
  }
  if res.segment_count() != 1 || res.scanned != n {
    fail("million scan/segment count wrong")
  }
  let flat = res.flat_indices()
  if flat.length() > 1000 || flat.length() < 2 {
    fail("budget violated: \{flat.length()}")
  }
  if flat[0] != 0 || flat[flat.length() - 1] != n - 1 {
    fail("endpoints not preserved")
  }
  if !ascending_unique(flat) {
    fail("indices not strictly ascending/unique")
  }
  // Determinism.
  let res2 = match downsample(samples, 0.0, (n - 1).to_double(), 1000, Lttb) {
    Ok(r) => r
    Err(_) => fail("second downsample failed")
  }
  if res2.flat_indices() != flat {
    fail("downsampling not deterministic")
  }
  // MinMax directly enforces the upper bound and this specific spike.
  let res3 = match downsample(samples, 0.0, (n - 1).to_double(), 2000, MinMax) {
    Ok(r) => r
    Err(_) => fail("minmax downsample failed")
  }
  let flat3 = res3.flat_indices()
  if flat3.length() > 2000 || flat3.length() < 2 {
    fail("minmax budget violated: \{flat3.length()}")
  }
  let mut has_spike = false
  for idx in flat3 {
    if idx == 500_000 {
      has_spike = true
    }
  }
  if !has_spike {
    fail("minmax did not preserve spike index 500000")
  }
  if !ascending_unique(flat3) || flat3[0] != 0 || flat3[flat3.length() - 1] != n - 1 {
    fail("minmax order/endpoint wrong")
  }
  if res3.scanned != n || res3.segment_count() != 1 {
    fail("minmax scan/segment count wrong")
  }
}

///|
test "gaps, visible range, duplicates and tiny budgets" {
  let samples = [
    smp(0.0, 1.0),
    smp(1.0, 2.0),
    smp(2.0, 0.0 / 0.0),
    smp(3.0, 5.0),
    smp(4.0, 5.0),
    smp(5.0, 1.0),
    smp(6.0, 0.0 / 0.0),
    smp(7.0, 2.0),
  ]
  let res = match downsample(samples, 0.0, 7.0, 6, MinMax) {
    Ok(r) => r
    Err(e) => fail("gap downsample failed: " + e)
  }
  if res.segment_count() != 3 {
    fail("gap segments wrong: \{res.segment_count()}")
  }
  // Each segment stays within its own source indices, never spanning gaps.
  for seg in res.segments {
    if !ascending_unique(seg) {
      fail("segment indices order wrong")
    }
    let first = seg[0]
    let last = seg[seg.length() - 1]
    for k in first..=last {
      if samples[k].y != samples[k].y {
        fail("segment bridged a missing sample")
      }
    }
  }
  // Visible crop excludes out-of-range values and includes duplicate x.
  let crop = visible_indices([smp(0.0, 1.0), smp(1.0, 2.0), smp(1.0, 3.0), smp(2.0, 4.0)], 1.0, 1.0)
  if crop.length() != 2 || crop[0] != 1 || crop[1] != 2 {
    fail("visible crop/duplicate x wrong")
  }
  let zero = match downsample(samples, 0.0, 7.0, 0, Lttb) {
    Ok(r) => r
    Err(_) => fail("zero budget failed")
  }
  if zero.flat_indices().length() != 0 {
    fail("zero budget returned points")
  }
  let one = match downsample(samples, 0.0, 7.0, 1, Lttb) {
    Ok(r) => r
    Err(_) => fail("one budget failed")
  }
  if one.flat_indices().length() != 1 {
    fail("tiny budget 1 wrong")
  }
  let two = match downsample(samples, 0.0, 7.0, 2, Lttb) {
    Ok(r) => r
    Err(_) => fail("two budget failed")
  }
  if two.flat_indices().length() > 2 {
    fail("tiny budget 2 exceeded")
  }
  match downsample(samples, 5.0, 2.0, 10, Lttb) {
    Err(_) => ()
    Ok(_) => fail("invalid visible range accepted")
  }
}

///|
test "MinMax respects odd total budget" {
  let s = [smp(3.0, 0.0), smp(2.0, 1.0), smp(1.0, -1.0), smp(0.0, 0.0)]
  let r = match downsample(s, 0.0, 3.0, 3, MinMax) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let ids = r.flat_indices()
  if ids.length() < 2 || ids.length() > 3 { fail("budget") }
  if ids[0] != 0 || ids[ids.length() - 1] != 3 { fail("endpoints") }
}

///|
test "two isolated points fit budget two" {
  let s = [smp(2.0, 1.0), smp(1.0, 0.0 / 0.0), smp(0.0, 2.0)]
  let r = match downsample(s, 0.0, 2.0, 2, Lttb) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  let ids = r.flat_indices()
  if ids.length() != 2 || r.segment_count() != 2 { fail("lost segment") }
  if ids[0] != 0 || ids[1] != 2 { fail("source index") }
}

///|
test "MinMax odd budget endpoint deviation, ties and repeated x" {
  let tie = [smp(0.0, 0.0), smp(1.0, 1.0), smp(2.0, -1.0), smp(3.0, 0.0)]
  let r = match downsample(tie, 0.0, 3.0, 3, MinMax) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  // Both interior candidates deviate by 1 from the endpoint line; earlier wins.
  if r.flat_indices() != [0, 1, 3] {
    fail("odd budget deviation/tie-break wrong: \{r.flat_indices()}")
  }
  let repeated = [smp(0.0, 0.0), smp(0.0, 0.0), smp(0.0, 10.0), smp(0.0, 0.0)]
  let rr = match downsample(repeated, 0.0, 0.0, 3, MinMax) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  // Equal endpoint x must interpolate by source index, selecting the peak.
  if rr.flat_indices() != [0, 2, 3] {
    fail("repeated-x index interpolation wrong: \{rr.flat_indices()}")
  }
}

///|
fn c09_visible_segments(
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
) -> Array[Array[Int32]] {
  let segs : Array[Array[Int32]] = []
  let mut cur : Array[Int32] = []
  let mut i = 0
  while i < samples.length() {
    let s = samples[i]
    let valid = @c.r3_is_finite(s.x) && @c.r3_is_finite(s.y)
    let inside = valid && s.x >= xmin && s.x <= xmax
    if inside {
      cur.push(i)
    } else if cur.length() > 0 {
      segs.push(cur)
      cur = []
    }
    i = i + 1
  }
  if cur.length() > 0 {
    segs.push(cur)
  }
  segs
}

///|
fn c09_check_case(
  label : String,
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
  strategy : DownsampleStrategy,
) -> String? {
  let source_segs = c09_visible_segments(samples, xmin, xmax)
  let valid_count = {
    let mut n = 0
    for seg in source_segs {
      n = n + seg.length()
    }
    n
  }
  let mut budget = 0
  while budget <= samples.length() + 2 {
    let expected = match downsample(samples, xmin, xmax, budget, strategy) {
      Ok(r) => r
      Err(e) => return Some("\{label} budget=\{budget} failed: \{e}")
    }
    let expected2 = match downsample(samples, xmin, xmax, budget, strategy) {
      Ok(r) => r
      Err(e) => return Some("\{label} repeat failed: \{e}")
    }
    let flat = expected.flat_indices()
    if flat != expected2.flat_indices() ||
      expected.segment_count() != expected2.segment_count() {
      return Some("\{label} budget=\{budget} not deterministic")
    }
    let cap = budget.min(valid_count)
    if flat.length() > cap {
      return Some("\{label} budget=\{budget} total \{flat.length()} > \{cap}")
    }
    if strategy == Lttb && flat.length() != cap {
      return Some("\{label} budget=\{budget} lttb total \{flat.length()} != \{cap}")
    }
    if budget == 0 && flat.length() != 0 {
      return Some("\{label} budget=0 produced points")
    }
    if expected.segment_count() > source_segs.length() {
      return Some("\{label} budget=\{budget} too many segments")
    }
    if !ascending_unique(flat) {
      return Some("\{label} budget=\{budget} flat indices not strictly ascending")
    }
    // Every output segment stays inside one source segment, ascending, and
    // keeps endpoints whenever it emits at least two points.
    let mut src_i = 0
    for out_seg in expected.segments {
      if out_seg.length() == 0 {
        return Some("\{label} budget=\{budget} empty output segment")
      }
      if !ascending_unique(out_seg) {
        return Some("\{label} budget=\{budget} segment not strictly ascending")
      }
      let first_idx = out_seg[0]
      let last_idx = out_seg[out_seg.length() - 1]
      let mut found_src = -1
      let mut k = 0
      while k < source_segs.length() {
        for idx in source_segs[k] {
          if idx == first_idx {
            found_src = k
          }
        }
        k = k + 1
      }
      if found_src < 0 || found_src < src_i {
        return Some("\{label} budget=\{budget} segment source order wrong")
      }
      src_i = found_src
      let src = source_segs[found_src]
      if first_idx != src[0] || last_idx != src[src.length() - 1] {
        if out_seg.length() != 1 {
          return Some("\{label} budget=\{budget} endpoints lost in segment \{found_src}")
        }
      }
      for idx in out_seg {
        let mut in_src = false
        for sidx in src {
          if sidx == idx {
            in_src = true
          }
        }
        if !in_src {
          return Some("\{label} budget=\{budget} index \{idx} crossed segment boundary")
        }
      }
    }
    if budget >= valid_count {
      if expected.segment_count() != source_segs.length() {
        return Some("\{label} sufficient budget changed segment count")
      }
      if flat.length() != valid_count {
        return Some("\{label} sufficient budget dropped points")
      }
      let vi = visible_indices(samples, xmin, xmax)
      if flat != vi {
        return Some("\{label} sufficient budget did not return source indices")
      }
    }
    budget = budget + 1
  }
  None
}

///|
test "exhaustive small samples budgets 0..n+2 both strategies" {
  let nan = 0.0 / 0.0
  // All missing.
  let all_missing = [smp(0.0, nan), smp(1.0, nan), smp(2.0, nan), smp(3.0, nan)]
  // Consecutive gaps.
  let consecutive = [
    smp(0.0, 1.0), smp(1.0, 2.0), smp(2.0, 0.0), smp(3.0, nan), smp(4.0, nan),
    smp(5.0, 4.0), smp(6.0, 5.0), smp(7.0, nan), smp(8.0, 1.0),
  ]
  // Single points mixed with a long segment.
  let mixed = [
    smp(0.0, 2.0), smp(1.0, nan), smp(2.0, 1.0), smp(3.0, 3.0), smp(4.0, 2.0),
    smp(5.0, 4.0), smp(6.0, 0.5), smp(7.0, 2.5), smp(8.0, 3.5), smp(9.0, nan),
    smp(10.0, 9.0),
  ]
  // Constant values.
  let constant = [
    smp(0.0, 5.0), smp(1.0, 5.0), smp(2.0, 5.0), smp(3.0, 5.0), smp(4.0, 5.0),
    smp(5.0, 5.0),
  ]
  // Duplicate x values (ascending) and odd/even lengths.
  let repeated_x = [
    smp(0.0, 0.0), smp(1.0, 1.0), smp(1.0, -2.0), smp(1.0, 3.0), smp(2.0, 0.5),
    smp(2.0, -1.5), smp(3.0, 2.0), smp(3.0, 0.0),
  ]
  // Descending x monotonic direction still yields ascending source indices.
  let descending = [
    smp(4.0, 2.0), smp(3.0, 1.0), smp(2.0, 4.0), smp(1.0, 0.0), smp(0.0, 3.0),
  ]
  let cases : Array[(String, Array[Sample], Double, Double)] = [
    ("all_missing", all_missing, -1.0, 10.0),
    ("consecutive", consecutive, 0.0, 8.0),
    ("mixed", mixed, 0.0, 10.0),
    ("constant", constant, 0.0, 5.0),
    ("repeated_x", repeated_x, 0.0, 3.0),
    ("duplicate_visible_x", repeated_x, 1.0, 1.0),
    ("descending", descending, 0.0, 4.0),
    ("descending_crop", descending, 1.0, 3.0),
  ]
  for (label, samples, xmin, xmax) in cases {
    match c09_check_case(label, samples, xmin, xmax, Lttb) {
      Some(e) => fail(e)
      None => ()
    }
    match c09_check_case(label, samples, xmin, xmax, MinMax) {
      Some(e) => fail(e)
      None => ()
    }
  }
}
///|
test "audit Lttb large bucket product" {
  let a : Array[Sample] = []
  for i in 0..<100000 { a.push(smp(i.to_double(), (i%11).to_double())) }
  match downsample(a,0.0,99999.0,25000,Lttb) {
    Err(e) => fail(e)
    Ok(r) => if r.flat_indices().length() != 25000 || !ascending_unique(r.flat_indices()) { fail("length or order") }
  }
}
///|
test "audit MinMax large bucket product" {
  let a : Array[Sample] = []
  for i in 0..<100000 { a.push(smp(i.to_double(), (i%11).to_double())) }
  match downsample(a,0.0,99999.0,50000,MinMax) {
    Err(e) => fail(e)
    Ok(r) => if r.flat_indices().length() != 50000 || !ascending_unique(r.flat_indices()) { fail("length or order") }
  }
}

///|
test "audit 100k budgets 21477 and 21478" {
  let a : Array[Sample] = []
  for i in 0..<100000 { a.push(smp(i.to_double(), (i % 11).to_double())) }
  for budget in [21477, 21478] {
    let r = match downsample(a, 0.0, 99999.0, budget, Lttb) {
      Err(e) => fail(e)
      Ok(v) => v
    }
    let ids = r.flat_indices()
    if ids.length() != budget || !ascending_unique(ids) || ids[0] != 0 ||
      ids[ids.length() - 1] != 99999 {
      fail("lttb 100k budget \{budget} wrong length/order/endpoints: \{ids.length()}")
    }
    let r2 = match downsample(a, 0.0, 99999.0, budget, MinMax) {
      Err(e) => fail(e)
      Ok(v) => v
    }
    let ids2 = r2.flat_indices()
    if ids2.length() > budget || ids2.length() < 2 || !ascending_unique(ids2) ||
      ids2[0] != 0 || ids2[ids2.length() - 1] != 99999 {
      fail("minmax 100k budget \{budget} wrong length/order/endpoints: \{ids2.length()}")
    }
  }
}

///|
test "audit million budgets 4096 and 8192" {
  let n = 1_000_000
  let a : Array[Sample] = []
  for i in 0..<n {
    let y = (i % 97).to_double() + (if i == 654_321 { 500.0 } else { 0.0 })
    a.push(smp(i.to_double(), y))
  }
  let r = match downsample(a, 0.0, (n - 1).to_double(), 4096, Lttb) {
    Err(e) => fail(e)
    Ok(v) => v
  }
  let ids = r.flat_indices()
  if ids.length() != 4096 || !ascending_unique(ids) || ids[0] != 0 ||
    ids[ids.length() - 1] != n - 1 {
    fail("lttb million 4096 wrong: \{ids.length()}")
  }
  let r2 = match downsample(a, 0.0, (n - 1).to_double(), 8192, MinMax) {
    Err(e) => fail(e)
    Ok(v) => v
  }
  let ids2 = r2.flat_indices()
  if ids2.length() > 8192 || ids2.length() < 2 || !ascending_unique(ids2) ||
    ids2[0] != 0 || ids2[ids2.length() - 1] != n - 1 {
    fail("minmax million 8192 wrong: \{ids2.length()}")
  }
  let mut has_spike = false
  for idx in ids2 {
    if idx == 654_321 { has_spike = true }
  }
  if !has_spike { fail("minmax million 8192 lost spike") }
}

///|
test "audit near-full budget and endpoints spikes" {
  let n = 1000
  let a : Array[Sample] = []
  for i in 0..<n {
    let y = if i == 0 || i == n - 1 { 100.0 } else if i == 500 || i == 501 {
      5000.0
    } else {
      (i % 13).to_double()
    }
    a.push(smp(i.to_double(), y))
  }
  for budget in [998, 999, 1000, 1001] {
    let strategies : Array[DownsampleStrategy] = [Lttb, MinMax]
    for strategy in strategies {
      let r = match downsample(a, 0.0, 999.0, budget, strategy) {
        Err(e) => fail(e)
        Ok(v) => v
      }
      let ids = r.flat_indices()
      let expected = budget.min(n)
      if strategy == Lttb && ids.length() != expected {
        fail("near-full lttb budget=\{budget} wrong: len=\{ids.length()}")
      }
      if ids.length() > expected || ids.length() < 2 || !ascending_unique(ids) ||
        ids[0] != 0 || ids[ids.length() - 1] != n - 1 {
        fail("near-full budget=\{budget} wrong: len=\{ids.length()}")
      }
      if budget >= n && ids.length() != n {
        fail("full budget dropped points: \{ids.length()}")
      }
      if budget >= n {
        for k in 0..<n {
          if ids[k] != k {
            fail("full budget did not preserve source index \{k}")
          }
        }
      }
    }
  }
}
