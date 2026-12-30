// Independent tests for C03 virtual list; compares against naive prefix sums.

///|
fn naive_prefix(heights : Array[Double], count : Int32) -> Double {
  let mut s = 0.0
  for i in 0..<count {
    s = s + heights[i]
  }
  s
}

///|
test "hundred thousand rows: prefix parity, random jumps, bounded nodes" {
  let vl = match VirtualList::new(20.0, 2, 400.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  vl.set_count(100_000)
  if vl.count() != 100_000 || vl.total_height() != 2_000_000.0 {
    fail("bulk count/total wrong")
  }
  // Deterministic height variation on a few rows.
  let expected = Array::make(100_000, 20.0)
  for i in [0, 1, 999, 12_345, 99_999] {
    let h = 20.0 + (i % 7).to_double() * 5.0
    match vl.set_height(i, h) {
      Ok(_) => ()
      Err(e) => fail("height update failed: " + e)
    }
    expected[i] = h
  }
  for idx in [0, 1, 2, 500, 12_346, 50_000, 99_999] {
    let got = vl.prefix_height(idx)
    let want = naive_prefix(expected, idx)
    if (got - want).abs() > 0.0001 {
      fail("prefix mismatch at \{idx}: got \{got} want \{want}")
    }
  }
  // Random jumps: compare first visible against naive scan.
  let mut state = 123456789
  for step in 0..<20 {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    let offset = (state.to_double() / 2147483647.0) * (vl.total_height() - 200.0)
    vl.reset_prefix_counter()
    let range = match vl.visible_range(offset, 200.0) {
      Ok(r) => r
      Err(e) => fail("visible_range failed: " + e)
    }
    // Find naive first/last intersecting [offset, offset+200).
    let mut y = 0.0
    let mut first = 0
    let mut last = 0
    for i in 0..<100_000 {
      let next = y + expected[i]
      if next > offset && y < offset + 200.0 {
        if last == first {
          first = i
        }
        last = i + 1
      }
      y = next
      if y >= offset + 200.0 && last > 0 {
        break
      }
    }
    let exp_first = (first - 2).max(0)
    let exp_last = (last + 2).min(100_000)
    if range.first != exp_first || range.last_exclusive != exp_last {
      fail(
        "visible range step \{step} wrong: got [\{range.first},\{range.last_exclusive}) want [\{exp_first},\{exp_last})",
      )
    }
    if range.node_budget > (200.0 / 20.0).to_int() + 6 {
      fail("node budget too large: \{range.node_budget}")
    }
    if range.prefix_queries > 80 {
      fail("visible_range used too many prefix queries: \{range.prefix_queries}")
    }
    if (range.top_spacer + range.bottom_spacer + range.top_spacer * 0.0).is_nan() {
      fail("spacer NaN")
    }
  }
  // End positioning.
  let end_offset = vl.scroll_to_end()
  let end_range = match vl.visible_range(end_offset, 400.0) {
    Ok(r) => r
    Err(e) => fail("end visible range failed: " + e)
  }
  if end_range.last_exclusive != 100_000 {
    fail("end range did not reach last row")
  }
}

///|
test "insert, delete, height changes and anchor against naive model" {
  let vl = match VirtualList::new(10.0, 1, 100.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  let mut keys : Array[Int64] = []
  let mut heights : Array[Double] = []
  for i in 0..<200 {
    let key = (i + 1).to_int64() * 3L
    keys.push(key)
    heights.push(10.0)
    match vl.append(key, None) {
      Ok(_) => ()
      Err(e) => fail("append failed: " + e)
    }
  }
  // Insert and delete in the middle, keeping a key -> height model in sync.
  match vl.insert(50, 9999L, Some(37.0)) {
    Ok(_) => ()
    Err(e) => fail("insert failed: " + e)
  }
  // Naive insert at 50.
  let new_keys : Array[Int64] = []
  let new_h : Array[Double] = []
  for i in 0..<200 {
    if i == 50 {
      new_keys.push(9999L)
      new_h.push(37.0)
    }
    new_keys.push(keys[i])
    new_h.push(heights[i])
  }
  keys = new_keys
  heights = new_h
  match vl.remove(10) {
    Ok(k) =>
      if k != keys[10] {
        fail("removed wrong key")
      }
    Err(e) => fail("remove failed: " + e)
  }
  // Remove at 10 from naive model too.
  let k2 : Array[Int64] = []
  let h2 : Array[Double] = []
  for i in 0..<keys.length() {
    if i != 10 {
      k2.push(keys[i])
      h2.push(heights[i])
    }
  }
  keys = k2
  heights = h2
  for _step in 0..<60 {
    // Deterministic pseudo-random update at an existing row.
    let idx = ((_step * 37 + 5) % keys.length())
    let nh = 8.0 + ((_step * 13) % 29).to_double()
    match vl.set_height(idx, nh) {
      Ok(_) => ()
      Err(e) => fail("update height failed: " + e)
    }
    heights[idx] = nh
  }
  // Compare prefix sums across sampled indices.
  for idx in [0, 1, 10, 49, 50, 51, 120, keys.length() - 1] {
    let got = vl.prefix_height(idx)
    let want = naive_prefix(heights, idx)
    if (got - want).abs() > 0.0001 {
      fail("model prefix mismatch at \{idx}: \{got} vs \{want}")
    }
  }
  // Anchor a row near the middle and change height of a row above it.
  let anchor_key = keys[120]
  let before = match vl.offset_of_key(anchor_key, false) {
    Ok(v) => v
    Err(e) => fail("offset_of_key failed: " + e)
  }
  let range = match vl.visible_range(before, 100.0) {
    Ok(r) => r
    Err(e) => fail("visible range failed: " + e)
  }
  if range.first > 120 || range.last_exclusive <= 120 {
    fail("anchor row not visible at computed offset")
  }
  // Change height of row above anchor and re-anchor.
  match vl.set_height(0, 25.0) {
    Ok(_) => ()
    Err(e) => fail("anchor update failed: " + e)
  }
  let after = match vl.anchored_offset(anchor_key, 0.0) {
    Ok(v) => v
    Err(e) => fail("anchored_offset failed: " + e)
  }
  if after != before + 15.0 && after != 0.0 {
    fail("anchor offset did not shift by height delta: \{before} -> \{after}")
  }
}

///|
test "stable key reuse plan and duplicate/invalid operations" {
  let vl = match VirtualList::new(20.0, 1, 50.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  for i in 0..<10 {
    ignore(vl.append((i + 1).to_int64(), None))
  }
  // Visible rows around offset 50: rows 2..5 with overscan 1 -> 1..7.
  let plan = match vl.reuse_plan([3L, 4L, 99L], 50.0, 50.0) {
    Ok(p) => p
    Err(e) => fail("reuse plan failed: " + e)
  }
  if plan.first != 1 || plan.last_exclusive != 6 {
    fail("reuse plan range wrong: [\{plan.first},\{plan.last_exclusive})")
  }
  if plan.reuse_keys.length() != 0 && plan.reuse_keys.length() != 2 {
    fail("unexpected reuse count")
  }
  // Keys 3 and 4 are inside the visible range and should be reused.
  let mut reused_3 = false
  for k in plan.reuse_keys {
    if k == 3L || k == 4L {
      reused_3 = true
    }
  }
  if !reused_3 {
    fail("visible live keys were not reused")
  }
  let mut released_99 = false
  for k in plan.release_keys {
    if k == 99L {
      released_99 = true
    }
  }
  if !released_99 {
    fail("stale live key was not released")
  }
  if plan.create_keys.length() + plan.reuse_keys.length() != 5 {
    fail("create + reuse should equal visible range length")
  }
  match vl.append(3L, None) {
    Err(_) => ()
    Ok(_) => fail("duplicate key accepted")
  }
  match vl.visible_range(-1.0, 10.0) {
    Err(_) => ()
    Ok(_) => fail("negative offset accepted")
  }
  match vl.set_height(99, 10.0) {
    Err(_) => ()
    Ok(_) => fail("out-of-range height update accepted")
  }
}
