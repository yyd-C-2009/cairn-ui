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
  // Spike preservation with min-max at larger budget.
  let res3 = match downsample(samples, 0.0, (n - 1).to_double(), 2000, MinMax) {
    Ok(r) => r
    Err(_) => fail("minmax downsample failed")
  }
  let flat3 = res3.flat_indices()
  let mut has_spike = false
  for idx in flat3 {
    if idx == 500_000 {
      has_spike = true
    }
  }
  if !has_spike && flat3.length() > 500 {
    // Spike should be picked as the max of its bucket.
    fail("minmax did not preserve spike index")
  }
  if !ascending_unique(flat3) || flat3[0] != 0 || flat3[flat3.length() - 1] != n - 1 {
    fail("minmax order/endpoint wrong")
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
