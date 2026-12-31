// Whitebox operation-counter scale tests for R3.1.1 reactive graph layout.

///|
fn r3_probe_reset() -> Unit {
  let mut i = 0
  while i < probe.length() {
    probe[i] = 0L
    i += 1
  }
}

///|
fn r3_wb_sum(signals : Array[Signal[Int32]], reads : Array[Int32]) -> Int32 {
  let mut sum = 0
  let mut i = 0
  while i < signals.length() {
    reads[0] += 1
    sum += signals[i].get()
    i += 1
  }
  sum
}

///|
fn r3_wb_chain_next(
  rt : Runtime,
  prev : Computed[Int32],
  counter : Array[Int32],
) -> Computed[Int32] {
  rt.computed(() => {
    counter[0] += 1
    prev.get() + 1
  })
}

///|
test "audit scale fan-in build and refresh stay linear" {
  for n in [256, 512, 1024] {
    let rt = Runtime::new()
    let signals : Array[Signal[Int32]] = []
    let mut i = 0
    while i < n {
      signals.push(rt.signal(i))
      i += 1
    }
    let reads = [0]
    let total = rt.computed(() => r3_wb_sum(signals, reads))
    let mut expected = 0
    let mut k = 0
    while k < n {
      expected += k
      k += 1
    }
    r3_probe_reset()
    assert_eq(total.get(), expected)
    assert_eq(probe[P_READS], n.to_int64())
    assert_eq(probe[P_DUPLICATE_READS], 0)
    assert_eq(probe[P_EDGE_ADDS], n.to_int64())
    assert_eq(probe[P_EDGE_REMOVALS], 0)
    assert_eq(rt.stats().subscriptions, n)
    // Updating the last source invalidates the computed; refreshing pulls the
    // whole source list once, removes/re-adds each edge with reverse indices,
    // and performs bounded compaction work.
    r3_probe_reset()
    signals[n - 1].set(n * 2)
    assert_eq(probe[P_NOTIFY_NODES], 2)
    assert_eq(probe[P_NOTIFY_SLOTS], 1)
    r3_probe_reset()
    assert_eq(total.get(), expected - (n - 1) + n * 2)
    assert_eq(probe[P_READS], n.to_int64())
    assert_eq(probe[P_DUPLICATE_READS], 0)
    assert_eq(probe[P_EDGE_ADDS], n.to_int64())
    assert_eq(probe[P_EDGE_REMOVALS], n.to_int64())
    assert_eq(probe[P_REVERSE_REMOVALS], probe[P_EDGE_REMOVALS])
    assert_true(probe[P_ENSURE_FRAMES] <= 2)
    assert_true(probe[P_ENSURE_UPSTREAM_SLOTS] <= n.to_int64())
    assert_true(probe[P_ENSURE_VERSION_CHECKS] <= n.to_int64())
    assert_true(probe[P_COMPACTION_SLOTS] <= 4 * n.to_int64() + 8)
    assert_eq(rt.stats().subscriptions, n)
    total.dispose()
    assert_eq(rt.stats().subscriptions, 0)
  }
}

///|
test "audit scale duplicate reads are constant time via version stamps" {
  for n in [512, 1024, 2048] {
    let rt = Runtime::new()
    let s = rt.signal(1)
    let repeats = n
    let reads = [0]
    let c = rt.computed(() => {
      let mut sum = 0
      let mut i = 0
      while i < repeats {
        reads[0] += 1
        sum += s.get()
        i += 1
      }
      sum
    })
    r3_probe_reset()
    assert_eq(c.get(), n)
    assert_eq(probe[P_READS], n.to_int64())
    assert_eq(probe[P_DUPLICATE_READS], n.to_int64() - 1)
    assert_eq(probe[P_EDGE_ADDS], 1)
    assert_eq(probe[P_EDGE_REMOVALS], 0)
    assert_eq(rt.stats().subscriptions, 1)
    r3_probe_reset()
    reads[0] = 0
    s.set(2)
    assert_eq(c.get(), 2 * n)
    assert_eq(probe[P_READS], n.to_int64())
    assert_eq(probe[P_DUPLICATE_READS], n.to_int64() - 1)
    assert_eq(probe[P_EDGE_ADDS], 1)
    assert_eq(probe[P_EDGE_REMOVALS], 1)
    assert_eq(probe[P_REVERSE_REMOVALS], 1)
    assert_eq(rt.stats().subscriptions, 1)
    c.dispose()
    assert_eq(rt.stats().subscriptions, 0)
  }
}

///|
test "audit scale long chain invalidation is linear" {
  for n in [256, 512, 1024] {
    let rt = Runtime::new()
    let sig = rt.signal(0)
    let counter = [0]
    let c0 = rt.computed(() => {
      counter[0] += 1
      sig.get()
    })
    ignore(c0.get())
    let mut prev = c0
    let mut i = 1
    while i < n {
      let next = r3_wb_chain_next(rt, prev, counter)
      ignore(next.get())
      prev = next
      i += 1
    }
    let effect_runs = [0]
    let e = rt.effect(() => {
      effect_runs[0] += 1
      ignore(prev.get())
    })
    counter[0] = 0
    r3_probe_reset()
    sig.set(1)
    assert_eq(effect_runs[0], 2)
    assert_eq(counter[0], n)
    assert_eq(prev.get(), n)
    assert_true(probe[P_NOTIFY_NODES] <= 2 * (n + 2).to_int64())
    assert_true(probe[P_NOTIFY_SLOTS] <= 2 * (n + 2).to_int64())
    assert_eq(probe[P_ENSURE_FRAMES], n.to_int64())
    assert_true(probe[P_ENSURE_UPSTREAM_SLOTS] <= n.to_int64() + 2)
    assert_true(probe[P_ENSURE_VERSION_CHECKS] <= n.to_int64() + 4)
    assert_true(probe[P_EFFECT_SOURCE_CHECKS] <= 8)
    assert_true(probe[P_READS] <= n.to_int64() + 2)
    assert_true(probe[P_EDGE_ADDS] <= n.to_int64() + 2)
    assert_true(probe[P_EDGE_REMOVALS] <= n.to_int64() + 2)
    assert_eq(probe[P_REVERSE_REMOVALS], probe[P_EDGE_REMOVALS])
    assert_true(probe[P_COMPACTION_SLOTS] <= 4 * n.to_int64() + 16)
    assert_eq(rt.stats().subscriptions, n + 1)
    e.dispose()
    rt.dispose_all()
    assert_eq(rt.stats().subscriptions, 0)
  }
}

///|
test "audit scale dynamic edge churn has amortized compaction" {
  for n in [64, 128, 256] {
    let rt = Runtime::new()
    let flag = rt.signal(true)
    let left : Array[Signal[Int32]] = []
    let right : Array[Signal[Int32]] = []
    let mut i = 0
    while i < n {
      left.push(rt.signal(i))
      right.push(rt.signal(1000 + i))
      i += 1
    }
    let reads = [0]
    let c = rt.computed(() => {
      let arr = if flag.get() { left } else { right }
      r3_wb_sum(arr, reads)
    })
    ignore(c.get())
    let toggles = 32
    let sources_per_toggle = (n + 1).to_int64()
    r3_probe_reset()
    let mut state = true
    let mut round = 0
    while round < toggles {
      state = !state
      flag.set(state)
      ignore(c.get())
      round += 1
    }
    let total_edges = toggles.to_int64() * sources_per_toggle
    assert_eq(probe[P_EDGE_ADDS], total_edges)
    assert_eq(probe[P_EDGE_REMOVALS], total_edges)
    assert_eq(probe[P_REVERSE_REMOVALS], total_edges)
    assert_true(probe[P_READS] >= total_edges)
    assert_true(probe[P_COMPACTION_SLOTS] <= 4 * total_edges + 16)
    assert_true(probe[P_COMPACTION_CALLS] <= 2 * total_edges + 16)
    assert_eq(rt.stats().subscriptions, n + 1)
    // Tombstones stay bounded by live slots after each churn pass.
    let c_node = rt.nodes[rt.nodes.length() - 1]
    assert_true(
      c_node.source_dead <= c_node.sources.length() - c_node.source_dead,
    )
    c.dispose()
    assert_eq(rt.stats().subscriptions, 0)
  }
}
