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
    let offset = state.to_double() / 2147483647.0 * (vl.total_height() - 200.0)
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
      fail(
        "visible_range used too many prefix queries: \{range.prefix_queries}",
      )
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
    Ok(k) => if k != keys[10] { fail("removed wrong key") }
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
    let idx = (_step * 37 + 5) % keys.length()
    let nh = 8.0 + (_step * 13 % 29).to_double()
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

///|
fn vl_check_prefix_model(
  vl : @virtual_list.VirtualList,
  heights : Array[Double],
  context : String,
) -> Unit raise {
  let mut running = 0.0
  for count in 0..<(heights.length() + 1) {
    let got = vl.prefix_height(count)
    if (got - running).abs() > 0.000001 {
      fail("\{context}: prefix(\{count}) got \{got} want \{running}")
    }
    if count < heights.length() {
      running = running + heights[count]
    }
  }
  if (vl.total_height() - running).abs() > 0.000001 {
    fail("\{context}: total got \{vl.total_height()} want \{running}")
  }
}

///|
fn vl_check_keys(
  actual : Array[Int64],
  expected : Array[Int64],
  label : String,
) -> Unit raise {
  if actual.length() != expected.length() {
    fail("\{label}: length got \{actual.length()} want \{expected.length()}")
  }
  for i in 0..<actual.length() {
    if actual[i] != expected[i] {
      fail("\{label}[\{i}]: got \{actual[i]} want \{expected[i]}")
    }
  }
}

///|
test "append incremental Fenwick across power-of-two boundaries and later edits" {
  let vl = match VirtualList::new(10.0, 1, 40.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  let model : Array[Double] = []
  let mut state = 24681357
  let mut expected_total = 0.0
  // 260 sequential appends cross 1,2,3,4,7,8,15,16,31,32,63,64,127,128,255,256.
  for step in 0..<260 {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    let h = 0.5 + (state % 33).to_double() * 0.25
    let key = (step + 1).to_int64() * 5L
    match vl.append(key, Some(h)) {
      Ok(idx) =>
        if idx != step {
          fail("append returned index \{idx}, want \{step}")
        }
      Err(e) => fail("append failed at \{step}: \{e}")
    }
    model.push(h)
    expected_total = expected_total + h
    let n = step + 1
    if (vl.total_height() - expected_total).abs() > 0.000000001 {
      fail(
        "total mismatch after append \{n}: got \{vl.total_height()} want \{expected_total}",
      )
    }
    vl_check_prefix_model(vl, model, "append n=\{n}")
    match vl.height_of(step) {
      Some(v) => if v != h { fail("height mismatch at \{step}") }
      None => fail("height missing at \{step}")
    }
    match vl.key_at(step) {
      Some(v) => if v != key { fail("key mismatch at \{step}") }
      None => fail("key missing at \{step}")
    }
    match vl.index_of_key(key) {
      Some(v) =>
        if v != step {
          fail("key index mismatch at \{step}: got \{v}")
        }
      None => fail("key index missing at \{step}")
    }
  }
  // Modify heights after incremental appends, including power-of-two positions.
  let updates : Array[Int32] = [
    0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 63, 64, 127, 128, 255, 256, 259,
  ]
  let mut tick = 0
  for idx in updates {
    let nh = 1.0 + ((idx * 7 + tick * 11) % 53).to_double() * 0.25
    match vl.set_height(idx, nh) {
      Ok(_) => ()
      Err(e) => fail("height edit failed at \{idx}: \{e}")
    }
    model[idx] = nh
    tick = tick + 1
    vl_check_prefix_model(vl, model, "height edit idx=\{idx}")
  }
  // Append again after edits so the incremental path uses the updated tree.
  for step in 0..<5 {
    let h = 2.0 + step.to_double() * 0.75
    let key = 20_000L + step.to_int64()
    match vl.append(key, Some(h)) {
      Ok(idx) =>
        if idx != model.length() {
          fail("post-edit append index wrong: \{idx}")
        }
      Err(e) => fail("post-edit append failed: \{e}")
    }
    model.push(h)
    vl_check_prefix_model(vl, model, "post-edit append \{step}")
  }
  // Anchor a row and verify height edits above it shift the anchored offset.
  let anchor_idx = 200
  let anchor_key = match vl.key_at(anchor_idx) {
    Some(k) => k
    None => fail("anchor key missing")
  }
  let before = match vl.offset_of_key(anchor_key, false) {
    Ok(v) => v
    Err(e) => fail("offset_of_key failed: \{e}")
  }
  let before_model = naive_prefix(model, anchor_idx)
  if (before - before_model).abs() > 0.000001 {
    fail("anchor before offset \{before} != model \{before_model}")
  }
  let delta = 37.5
  let new_zero = model[0] + delta
  match vl.set_height(0, new_zero) {
    Ok(_) => ()
    Err(e) => fail("anchor row update failed: \{e}")
  }
  model[0] = new_zero
  let after = match vl.anchored_offset(anchor_key, 0.0) {
    Ok(v) => v
    Err(e) => fail("anchored_offset failed: \{e}")
  }
  if (after - (before + delta)).abs() > 0.000001 {
    fail("anchor offset did not shift by delta: \{before} -> \{after}")
  }
  let after_within = match vl.anchored_offset(anchor_key, 12.5) {
    Ok(v) => v
    Err(e) => fail("anchored_offset within failed: \{e}")
  }
  if (after_within - (before + delta + 12.5)).abs() > 0.000001 {
    fail("anchored offset with in-row offset wrong: \{after_within}")
  }
  // Changing the anchor's own height must not move its start offset.
  let anchor_new_height = model[anchor_idx] + 21.5
  match vl.set_height(anchor_idx, anchor_new_height) {
    Ok(_) => ()
    Err(e) => fail("anchor self height update failed: \{e}")
  }
  model[anchor_idx] = anchor_new_height
  let after_self = match vl.anchored_offset(anchor_key, 0.0) {
    Ok(v) => v
    Err(e) => fail("anchored_offset after self edit failed: \{e}")
  }
  if (after_self - (before + delta)).abs() > 0.000001 {
    fail("anchor own height edit shifted its start: \{after_self}")
  }
  vl_check_prefix_model(vl, model, "after anchor edits")
}

///|
test "append scale 100k rows stays incremental" {
  let vl = match VirtualList::new(10.0, 2, 400.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  let heights : Array[Double] = []
  let mut total = 0.0
  for i in 0..<100_000 {
    let h = 1.0 + (i * 17 % 13).to_double() * 0.25
    let key = (i + 1).to_int64() * 3L
    match vl.append(key, Some(h)) {
      Ok(idx) => if idx != i { fail("append scale index \{idx} want \{i}") }
      Err(e) => fail("append scale failed at \{i}: \{e}")
    }
    heights.push(h)
    total = total + h
  }
  if vl.count() != 100_000 {
    fail("append scale count wrong: \{vl.count()}")
  }
  if (vl.total_height() - total).abs() > 0.00001 {
    fail("append scale total wrong: \{vl.total_height()} vs \{total}")
  }
  let samples : Array[Int32] = [
    0, 1, 2, 3, 7, 8, 15, 16, 31, 32, 63, 64, 127, 128, 255, 256, 999, 65535, 65536,
    65537, 99999,
  ]
  for idx in samples {
    let got = vl.prefix_height(idx)
    let want = naive_prefix(heights, idx)
    if (got - want).abs() > 0.00001 {
      fail("append scale prefix mismatch at \{idx}: \{got} vs \{want}")
    }
  }
  if (vl.prefix_height(100_000) - total).abs() > 0.00001 {
    fail("append scale full prefix mismatch")
  }
}

///|
test "prefix query counters track visible, anchor and reuse paths" {
  let vl = match VirtualList::new(20.0, 2, 100.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  vl.set_count(1_000)
  vl.reset_prefix_counter()
  if vl.prefix_query_count() != 0 {
    fail("reset_prefix_counter did not clear counter")
  }
  let p = vl.prefix_height(500)
  if p != 10_000.0 || vl.prefix_query_count() != 1 {
    fail("prefix_height count or value wrong: \{p}, \{vl.prefix_query_count()}")
  }
  match vl.offset_of_key(501L, false) {
    Ok(v) => if v != 10_000.0 { fail("offset_of_key value wrong: \{v}") }
    Err(e) => fail("offset_of_key failed: \{e}")
  }
  if vl.prefix_query_count() != 2 {
    fail("offset_of_key count wrong: \{vl.prefix_query_count()}")
  }
  match vl.offset_of_key(501L, true) {
    Ok(_) => ()
    Err(e) => fail("offset_of_key bottom failed: \{e}")
  }
  if vl.prefix_query_count() != 3 {
    fail("offset_of_key bottom count wrong: \{vl.prefix_query_count()}")
  }
  match vl.anchored_offset(501L, 4.0) {
    Ok(_) => ()
    Err(e) => fail("anchored_offset failed: \{e}")
  }
  if vl.prefix_query_count() != 4 {
    fail("anchored_offset count wrong: \{vl.prefix_query_count()}")
  }
  match vl.visible_range(1_500.0, 100.0) {
    Ok(r) =>
      if r.prefix_queries != 8 {
        fail("visible_range count field wrong: \{r.prefix_queries}")
      }
    Err(e) => fail("visible_range failed: \{e}")
  }
  if vl.prefix_query_count() != 8 {
    fail("visible_range count wrong: \{vl.prefix_query_count()}")
  }
  match vl.reuse_plan([751L, 99_999L], 1_500.0, 100.0) {
    Ok(_) => ()
    Err(e) => fail("reuse_plan failed: \{e}")
  }
  if vl.prefix_query_count() != 12 {
    fail("reuse_plan count wrong: \{vl.prefix_query_count()}")
  }
  match vl.append(5_000L, Some(15.0)) {
    Ok(_) => ()
    Err(e) => fail("append failed: \{e}")
  }
  if vl.prefix_query_count() != 12 {
    fail("append changed prefix query counter: \{vl.prefix_query_count()}")
  }
  match vl.visible_range(-1.0, 100.0) {
    Err(_) => ()
    Ok(_) => fail("negative offset accepted")
  }
  if vl.prefix_query_count() != 12 {
    fail("rejected visible_range changed counter: \{vl.prefix_query_count()}")
  }
}

///|
test "reuse plan full overlap, full replacement, partial overlap and order" {
  let vl = match VirtualList::new(10.0, 0, 50.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  vl.set_count(10)
  let range = match vl.visible_range(0.0, 50.0) {
    Ok(r) => r
    Err(e) => fail("visible_range failed: \{e}")
  }
  if range.first != 0 || range.last_exclusive != 5 {
    fail("visible range wrong: [\{range.first},\{range.last_exclusive})")
  }
  // Full overlap: live order differs from visible order; reuse follows visible order.
  let full = match vl.reuse_plan([4L, 2L, 5L, 1L, 3L], 0.0, 50.0) {
    Ok(p) => p
    Err(e) => fail("full overlap reuse failed: \{e}")
  }
  vl_check_keys(full.reuse_keys, [1L, 2L, 3L, 4L, 5L], "full.reuse")
  vl_check_keys(full.create_keys, [], "full.create")
  vl_check_keys(full.release_keys, [], "full.release")
  // Full replacement: no key overlaps; create visible order, release live order.
  let replace = match vl.reuse_plan([104L, 102L, 105L, 101L, 103L], 0.0, 50.0) {
    Ok(p) => p
    Err(e) => fail("full replacement reuse failed: \{e}")
  }
  vl_check_keys(replace.reuse_keys, [], "replace.reuse")
  vl_check_keys(replace.create_keys, [1L, 2L, 3L, 4L, 5L], "replace.create")
  vl_check_keys(
    replace.release_keys,
    [104L, 102L, 105L, 101L, 103L],
    "replace.release",
  )
  // Partial overlap: keys 1,2,3 reused; 4,5 created; stale live keys released in live order.
  let partial = match vl.reuse_plan([3L, 99L, 2L, 100L, 7L, 1L], 0.0, 50.0) {
    Ok(p) => p
    Err(e) => fail("partial overlap reuse failed: \{e}")
  }
  if partial.first != 0 || partial.last_exclusive != 5 {
    fail("partial range wrong: [\{partial.first},\{partial.last_exclusive})")
  }
  vl_check_keys(partial.reuse_keys, [1L, 2L, 3L], "partial.reuse")
  vl_check_keys(partial.create_keys, [4L, 5L], "partial.create")
  vl_check_keys(partial.release_keys, [99L, 100L, 7L], "partial.release")
  if (partial.top_spacer - range.top_spacer).abs() > 0.000000001 ||
    (partial.bottom_spacer - range.bottom_spacer).abs() > 0.000000001 {
    fail("partial spacers differ from visible_range")
  }
}

///|
test "reuse plan scale 50k visible and 50k live linear" {
  let vl = match VirtualList::new(20.0, 0, 1_000_000.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  vl.set_count(100_000)
  let range = match vl.visible_range(0.0, 1_000_000.0) {
    Ok(r) => r
    Err(e) => fail("visible_range failed: \{e}")
  }
  if range.first != 0 || range.last_exclusive != 50_000 {
    fail("scale visible range wrong: [\{range.first},\{range.last_exclusive})")
  }
  // Partial overlap: visible keys 1..50000, live keys 25001..75000.
  let live : Array[Int64] = []
  for i in 0..<50_000 {
    live.push((25_001 + i).to_int64())
  }
  let plan = match vl.reuse_plan(live, 0.0, 1_000_000.0) {
    Ok(p) => p
    Err(e) => fail("scale partial reuse failed: \{e}")
  }
  if plan.reuse_keys.length() != 25_000 ||
    plan.create_keys.length() != 25_000 ||
    plan.release_keys.length() != 25_000 {
    fail(
      "scale partial counts wrong: reuse=\{plan.reuse_keys.length()} create=\{plan.create_keys.length()} release=\{plan.release_keys.length()}",
    )
  }
  if plan.create_keys[0] != 1L || plan.create_keys[24_999] != 25_000L {
    fail("scale partial create order wrong")
  }
  if plan.reuse_keys[0] != 25_001L || plan.reuse_keys[24_999] != 50_000L {
    fail("scale partial reuse order wrong")
  }
  if plan.release_keys[0] != 50_001L || plan.release_keys[24_999] != 75_000L {
    fail("scale partial release order wrong")
  }
  // Full overlap with reversed live order: reuse must follow visible order.
  let reversed : Array[Int64] = []
  for i in 0..<50_000 {
    reversed.push((50_000 - i).to_int64())
  }
  let full = match vl.reuse_plan(reversed, 0.0, 1_000_000.0) {
    Ok(p) => p
    Err(e) => fail("scale full overlap reuse failed: \{e}")
  }
  if full.reuse_keys.length() != 50_000 ||
    full.create_keys.length() != 0 ||
    full.release_keys.length() != 0 {
    fail("scale full overlap counts wrong")
  }
  if full.reuse_keys[0] != 1L || full.reuse_keys[49_999] != 50_000L {
    fail("scale full overlap reuse order wrong")
  }
  // Full replacement: live keys 100001..150000.
  let other : Array[Int64] = []
  for i in 0..<50_000 {
    other.push((100_001 + i).to_int64())
  }
  let replace = match vl.reuse_plan(other, 0.0, 1_000_000.0) {
    Ok(p) => p
    Err(e) => fail("scale full replacement reuse failed: \{e}")
  }
  if replace.reuse_keys.length() != 0 ||
    replace.create_keys.length() != 50_000 ||
    replace.release_keys.length() != 50_000 {
    fail("scale full replacement counts wrong")
  }
  if replace.create_keys[0] != 1L || replace.create_keys[49_999] != 50_000L {
    fail("scale full replacement create order wrong")
  }
  if replace.release_keys[0] != 100_001L ||
    replace.release_keys[49_999] != 150_000L {
    fail("scale full replacement release order wrong")
  }
}
