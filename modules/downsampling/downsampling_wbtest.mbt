// Whitebox tests for C09 private boundary and allocation helpers.

///|
test "bucket_edge large Int32 products and boundaries" {
  let cases : Array[(Int32, Int32, Int32, Int32)] = [
    (0, 99998, 25000, 1),
    (25000, 99998, 25000, 99999),
    (1, 100000, 25000, 5),
    (0, 2_000_000_000, 2_000_000_000, 1),
    (1, 2_000_000_000, 2_000_000_000, 2),
    (2_000_000_000, 2_000_000_000, 2_000_000_000, 2_000_000_001),
    (999_999, 2_000_000_000, 1_000_000, 1_999_998_001),
    (1_000_000, 2_000_000_000, 1_000_000, 2_000_000_001),
    (999_999_999, 2_000_000_000, 1_000_000_000, 1_999_999_999),
  ]
  for (j, interior, buckets, expected) in cases {
    let got = bucket_edge(j, interior, buckets)
    if got != expected {
      fail("bucket_edge(\{j},\{interior},\{buckets})=\{got} expected \{expected}")
    }
  }
  // Monotonic non-decreasing and range-bounded for a large product case.
  let interior = 1_500_000_000
  let buckets = 30_000
  let mut prev = bucket_edge(0, interior, buckets)
  for j in 1..=buckets {
    let e = bucket_edge(j, interior, buckets)
    if e < prev || e < 1 || e > interior + 1 {
      fail("bucket_edge monotonic/range violated at j=\{j}: \{e} prev=\{prev}")
    }
    prev = e
  }
  if prev != interior + 1 {
    fail("bucket_edge end mismatch: \{prev}")
  }
}

///|
fn c09_ref_allocate(total_budget : Int32, lengths : Array[Int32]) -> Array[Int32] {
  let n = lengths.length()
  let alloc : Array[Int32] = Array::make(n, 0)
  let mut remaining = total_budget
  let mut i = 0
  while i < n && remaining > 0 {
    alloc[i] = 1
    remaining = remaining - 1
    i = i + 1
  }
  i = 0
  while i < n && remaining > 0 {
    if lengths[i] >= 2 && alloc[i] < lengths[i] {
      alloc[i] = alloc[i] + 1
      remaining = remaining - 1
    }
    i = i + 1
  }
  if remaining > 0 {
    let caps : Array[Int32] = Array::make(n, 0)
    let mut total_cap : Int64 = 0L
    i = 0
    while i < n {
      let c = (lengths[i] - alloc[i]).max(0)
      caps[i] = c
      total_cap = total_cap + c.to_int64()
      i = i + 1
    }
    if total_cap > 0L {
      let remain64 = remaining.to_int64()
      let rems : Array[Int64] = Array::make(n, 0L)
      let mut used = 0
      i = 0
      while i < n {
        if caps[i] > 0 {
          let num = remain64 * caps[i].to_int64()
          let share = (num / total_cap).min(caps[i].to_int64()).to_int()
          alloc[i] = alloc[i] + share
          used = used + share
          rems[i] = num % total_cap
        }
        i = i + 1
      }
      let mut leftover = remaining - used
      // Simple reference ordering for small inputs.
      let order : Array[Int32] = []
      i = 0
      while i < n {
        if alloc[i] < lengths[i] {
          order.push(i)
        }
        i = i + 1
      }
      let mut a = 1
      while a < order.length() {
        let v = order[a]
        let mut j = a - 1
        while j >= 0 &&
          (rems[order[j]] < rems[v] ||
          (rems[order[j]] == rems[v] && order[j] > v)) {
          order[j + 1] = order[j]
          j = j - 1
        }
        order[j + 1] = v
        a = a + 1
      }
      let mut oi = 0
      while leftover > 0 && oi < order.length() {
        let si = order[oi]
        if alloc[si] < lengths[si] {
          alloc[si] = alloc[si] + 1
          leftover = leftover - 1
        }
        oi = oi + 1
      }
    }
  }
  alloc
}

///|
test "ds_allocate largest remainder movement, ties and reference" {
  // Later segment has larger remainder and must move ahead.
  let a = ds_allocate(6, [5, 4])
  if a != [3, 3] {
    fail("later remainder did not move ahead: \{a}")
  }
  // Equal remainders keep source segment order.
  let b = ds_allocate(8, [4, 4, 4])
  if b != [3, 3, 2] {
    fail("tie order wrong: \{b}")
  }
  // First half length 3, second half length 4, even segment count, budget 3s.
  let s = 8
  let lengths : Array[Int32] = []
  for i in 0..<s {
    lengths.push(if i < s / 2 { 3 } else { 4 })
  }
  let c = ds_allocate(3 * s, lengths)
  let mut sum = 0
  for v in c {
    sum = sum + v
  }
  if sum != 3 * s {
    fail("constructed allocation sum wrong: \{sum} alloc=\{c}")
  }
  for i in 0..<s {
    if c[i] > lengths[i] || c[i] < 1 {
      fail("constructed allocation bounds wrong at \{i}: \{c[i]}")
    }
  }
  // All single point segments.
  let singles = ds_allocate(5, [1, 1, 1, 1, 1])
  if singles != [1, 1, 1, 1, 1] {
    fail("single point allocation wrong: \{singles}")
  }
  // Same capacities/remainders on a long set.
  let same : Array[Int32] = Array::make(10, 6)
  let same_alloc = ds_allocate(30, same)
  let same_ref = c09_ref_allocate(30, same)
  if same_alloc != same_ref {
    fail("same remainder reference mismatch")
  }
  // Deterministic pseudo-random small cases against the reference.
  let mut seed = 1234567
  for trial in 0..<200 {
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
    let n = 1 + (seed % 7)
    let lens : Array[Int32] = []
    let mut total_points = 0
    for i in 0..<n {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
      let len = 1 + (seed % 9)
      lens.push(len)
      total_points = total_points + len
    }
    seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
    let budget = seed % (total_points + 3)
    let got = ds_allocate(budget, lens)
    let expected = c09_ref_allocate(budget, lens)
    if got != expected {
      fail("random allocation trial \{trial} budget=\{budget} lens=\{lens} got=\{got} expected=\{expected}")
    }
  }
}

///|
test "ds_allocate merge sort comparison counts at 1k 4k 16k" {
  for s in [1024, 4096, 16384] {
    let order : Array[Int32] = []
    let rems : Array[Int64] = []
    for i in 0..<s {
      order.push(i)
      let v = (i * 37 + 11) % (s + 7)
      rems.push(v.to_int64())
    }
    let (sorted, comparisons) = ds_sort_remainders_counted(order, rems)
    if sorted.length() != s {
      fail("merge sort lost elements at s=\{s}")
    }
    for i in 1..<s {
      let a = sorted[i - 1]
      let b = sorted[i]
      let ra = rems[a]
      let rb = rems[b]
      if ra < rb || (ra == rb && a > b) {
        fail("merge sort order wrong at s=\{s} index=\{i}")
      }
    }
    let bound = s * 20
    if comparisons > bound {
      fail("comparison count \{comparisons} exceeded linear-log bound \{bound}")
    }
    println("C09_ALLOC s=\{s} comparisons=\{comparisons}")
  }
}
