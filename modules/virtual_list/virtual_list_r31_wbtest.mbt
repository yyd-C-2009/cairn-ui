// White-box checks for the incremental Fenwick append path.

///|
test "incremental append Fenwick cells match batch build at every size" {
  let vl = match VirtualList::new(10.0, 1, 50.0) {
    Ok(v) => v
    Err(e) => fail("create failed: " + e)
  }
  let heights : Array[Double] = []
  let mut state = 97531
  for step in 0..<257 {
    state = (state * 1103515245 + 12345) & 0x7fffffff
    let h = 0.25 + (state % 40).to_double() * 0.25
    match vl.append((step + 1).to_int64(), Some(h)) {
      Ok(idx) =>
        if idx != step {
          fail("append index wrong: \{idx} want \{step}")
        }
      Err(e) => fail("append failed: \{e}")
    }
    heights.push(h)
    let n = step + 1
    let expected = fenwick_build(heights)
    if vl.tree.length() != expected.length() {
      fail(
        "tree length wrong after n=\{n}: \{vl.tree.length()} want \{expected.length()}",
      )
    }
    for j in 1..<expected.length() {
      if (vl.tree[j] - expected[j]).abs() > 0.000000001 {
        fail(
          "tree mismatch at n=\{n} cell \{j}: \{vl.tree[j]} want \{expected[j]}",
        )
      }
    }
    if (n & (n - 1)) == 0 {
      // Newest appended one-based index n is a power of two; its Fenwick cell
      // spans the entire prefix and must equal total height.
      if (vl.tree[n] - vl.total).abs() > 0.000000001 {
        fail(
          "power-of-two root cell mismatch at n=\{n}: \{vl.tree[n]} vs \{vl.total}",
        )
      }
    }
  }
  // Height edits after incremental appends must keep every tree cell in sync.
  let updates : Array[Int32] = [
    0, 1, 2, 3, 4, 7, 8, 15, 16, 31, 32, 63, 64, 127, 128, 255, 256,
  ]
  for idx in updates {
    let nh = 1.0 + (idx * 5 % 19).to_double() * 0.25
    match vl.set_height(idx, nh) {
      Ok(_) => ()
      Err(e) => fail("height update failed: \{e}")
    }
    heights[idx] = nh
    let expected = fenwick_build(heights)
    for j in 1..<expected.length() {
      if (vl.tree[j] - expected[j]).abs() > 0.000000001 {
        fail(
          "tree mismatch after height edit idx=\{idx} cell \{j}: \{vl.tree[j]} want \{expected[j]}",
        )
      }
    }
    let mut sum = 0.0
    for h in heights {
      sum = sum + h
    }
    if (vl.total - sum).abs() > 0.000000001 {
      fail("total mismatch after height edit idx=\{idx}: \{vl.total} vs \{sum}")
    }
  }
}
