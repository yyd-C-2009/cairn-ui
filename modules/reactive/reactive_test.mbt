///|
test "signal read write and equal no-op" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(1)
  assert_eq(s.get(), 1)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    ignore(s.get())
  })
  assert_eq(runs, 1)
  s.set(2)
  assert_eq(s.get(), 2)
  assert_eq(runs, 2)
  s.set(2)
  assert_eq(runs, 2)
  e.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "computed lazy cache and unchanged suppression" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(1)
  let mut compute_runs = 0
  let parity = rt.computed(() => {
    compute_runs += 1
    s.get() % 2
  })
  assert_eq(compute_runs, 0)
  assert_eq(parity.get(), 1)
  assert_eq(compute_runs, 1)
  assert_eq(parity.get(), 1)
  assert_eq(compute_runs, 1)
  s.set(3)
  assert_eq(compute_runs, 1)
  assert_eq(parity.get(), 1)
  assert_eq(compute_runs, 2)
  let mut effect_runs = 0
  let e = rt.effect(() => {
    effect_runs += 1
    ignore(parity.get())
  })
  assert_eq(effect_runs, 1)
  s.set(5)
  assert_eq(compute_runs, 3)
  assert_eq(effect_runs, 1)
  s.set(4)
  assert_eq(compute_runs, 4)
  assert_eq(effect_runs, 2)
  s.set(4)
  assert_eq(compute_runs, 4)
  assert_eq(effect_runs, 2)
  e.dispose()
}

///|
test "effect dynamic dependency cleanup on branch switch" {
  let rt = @reactive.Runtime::new()
  let flag = rt.signal(true)
  let a = rt.signal(1)
  let b = rt.signal(10)
  let mut runs = 0
  let seen : Array[Int32] = []
  let e = rt.effect(() => {
    runs += 1
    if flag.get() {
      seen.push(a.get())
    } else {
      seen.push(b.get())
    }
  })
  assert_eq(runs, 1)
  assert_eq(rt.stats().subscriptions, 2)
  a.set(2)
  assert_eq(runs, 2)
  flag.set(false)
  assert_eq(runs, 3)
  assert_eq(rt.stats().subscriptions, 2)
  a.set(3)
  assert_eq(runs, 3)
  b.set(20)
  assert_eq(runs, 4)
  assert_eq(seen, [1, 2, 10, 20])
  e.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "batch dedup nested and convergence" {
  let rt = @reactive.Runtime::new()
  let a = rt.signal(1)
  let b = rt.signal(2)
  let mut computed_runs = 0
  let sum = rt.computed(() => {
    computed_runs += 1
    a.get() + b.get()
  })
  let mut effect_runs = 0
  let mut last = 0
  let e = rt.effect(() => {
    effect_runs += 1
    last = sum.get()
  })
  assert_eq(effect_runs, 1)
  assert_eq(last, 3)
  rt.batch(() => {
    a.set(10)
    b.set(20)
    a.set(11)
  })
  assert_eq(effect_runs, 2)
  assert_eq(last, 31)
  assert_eq(computed_runs, 2)
  rt.batch(() => {
    a.set(11)
    b.set(20)
  })
  assert_eq(effect_runs, 2)
  rt.batch(() => {
    a.set(100)
    rt.batch(() => {
      a.set(200)
      a.set(300)
    })
    a.set(400)
  })
  assert_eq(effect_runs, 3)
  assert_eq(last, 420)
  // Explicit flush is deferred while a batch is still active.
  let mut inside_runs = -1
  rt.batch(() => {
    a.set(500)
    rt.flush()
    inside_runs = effect_runs
  })
  assert_eq(inside_runs, 3)
  assert_eq(effect_runs, 4)
  assert_eq(last, 520)
  // A self-writing effect converges inside one batch without looping forever.
  let s = rt.signal(1)
  let mut fix_runs = 0
  let fix = rt.effect(() => {
    fix_runs += 1
    if s.get() > 3 {
      s.set(3)
    }
  })
  assert_eq(fix_runs, 1)
  rt.batch(() => s.set(10))
  assert_eq(s.get(), 3)
  assert_eq(fix_runs, 3)
  assert_eq(rt.stats().pending_effects, 0)
  fix.dispose()
  e.dispose()
}

///|
test "diamond dependency is glitch free" {
  let rt = @reactive.Runtime::new()
  let a = rt.signal(1)
  let mut b_runs = 0
  let mut c_runs = 0
  let mut d_runs = 0
  let b = rt.computed(() => {
    b_runs += 1
    a.get() * 2
  })
  let c = rt.computed(() => {
    c_runs += 1
    a.get() + 10
  })
  let d = rt.computed(() => {
    d_runs += 1
    b.get() + c.get()
  })
  let mut effect_runs = 0
  let seen : Array[Int32] = []
  let e = rt.effect(() => {
    effect_runs += 1
    seen.push(d.get())
  })
  assert_eq(b_runs, 1)
  assert_eq(c_runs, 1)
  assert_eq(d_runs, 1)
  assert_eq(effect_runs, 1)
  assert_eq(seen, [13])
  a.set(2)
  assert_eq(b_runs, 2)
  assert_eq(c_runs, 2)
  assert_eq(d_runs, 2)
  assert_eq(effect_runs, 2)
  assert_eq(seen, [13, 16])
  a.set(3)
  assert_eq(b_runs, 3)
  assert_eq(c_runs, 3)
  assert_eq(d_runs, 3)
  assert_eq(effect_runs, 3)
  assert_eq(seen, [13, 16, 19])
  assert_eq(rt.stats().subscriptions, 5)
  e.dispose()
  assert_eq(rt.stats().subscriptions, 4)
  b.dispose()
  c.dispose()
  d.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "computed dynamic dependency cleanup on branch switch" {
  let rt = @reactive.Runtime::new()
  let flag = rt.signal(true)
  let a = rt.signal(1)
  let b = rt.signal(100)
  let mut c_runs = 0
  let c = rt.computed(() => {
    c_runs += 1
    if flag.get() {
      a.get()
    } else {
      b.get()
    }
  })
  let mut effect_runs = 0
  let e = rt.effect(() => {
    effect_runs += 1
    ignore(c.get())
  })
  assert_eq(c_runs, 1)
  assert_eq(effect_runs, 1)
  assert_eq(rt.stats().subscriptions, 3)
  flag.set(false)
  assert_eq(c_runs, 2)
  assert_eq(effect_runs, 2)
  assert_eq(rt.stats().subscriptions, 3)
  a.set(5)
  assert_eq(c_runs, 2)
  assert_eq(effect_runs, 2)
  b.set(200)
  assert_eq(c_runs, 3)
  assert_eq(effect_runs, 3)
  e.dispose()
  assert_eq(rt.stats().subscriptions, 2)
  c.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "computed cycle detection reports error without recursion" {
  let rt = @reactive.Runtime::new()
  let slot : Array[@reactive.Computed[Int32]?] = [None]
  let c : @reactive.Computed[Int32] = rt.computed(() => {
    match slot[0] {
      Some(inner) => inner.get() + 1
      None => 0
    }
  })
  slot[0] = Some(c)
  let caught = try {
    ignore(c.get())
    false
  } catch {
    @reactive.Cycle(_) => true
    _ => false
  }
  assert_true(caught)
  let recorded = match rt.last_error() {
    Some(@reactive.Cycle(_)) => true
    _ => false
  }
  assert_true(recorded)
  assert_eq(rt.stats().subscriptions, 0)
  let taken = match rt.take_error() {
    Some(@reactive.Cycle(_)) => true
    _ => false
  }
  assert_true(taken)
  assert_true(rt.last_error() is None)
  let caught_again = try {
    ignore(c.get())
    false
  } catch {
    @reactive.Cycle(_) => true
    _ => false
  }
  assert_true(caught_again)
  // Mutual recursion is also detected.
  let rt2 = @reactive.Runtime::new()
  let b_ref : Array[@reactive.Computed[Int32]?] = [None]
  let c_ref : Array[@reactive.Computed[Int32]?] = [None]
  let b : @reactive.Computed[Int32] = rt2.computed(() => {
    match c_ref[0] {
      Some(x) => x.get() + 1
      None => 0
    }
  })
  let c2 : @reactive.Computed[Int32] = rt2.computed(() => {
    match b_ref[0] {
      Some(x) => x.get() + 1
      None => 0
    }
  })
  b_ref[0] = Some(b)
  c_ref[0] = Some(c2)
  let mutual = try {
    ignore(b.get())
    false
  } catch {
    @reactive.Cycle(_) => true
    _ => false
  }
  assert_true(mutual)
  assert_eq(rt2.stats().subscriptions, 0)
}

///|
test "effect loop is bounded and reported" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    s.set(s.get() + 1)
  })
  assert_true(runs > 1)
  assert_true(s.get() > 1)
  let looped = match rt.last_error() {
    Some(@reactive.EffectLoop(_)) => true
    _ => false
  }
  assert_true(looped)
  assert_eq(rt.stats().pending_effects, 0)
  e.dispose()
  assert_eq(rt.stats().live_nodes, 1)
}

///|
test "dispose effect cancels subscriptions and pending runs" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    ignore(s.get())
  })
  assert_eq(runs, 1)
  e.dispose()
  assert_true(e.is_disposed())
  assert_eq(rt.stats().live_nodes, 1)
  assert_eq(rt.stats().subscriptions, 0)
  s.set(1)
  assert_eq(runs, 1)
  e.dispose()
  assert_eq(runs, 1)
  let mut runs2 = 0
  let e2 = rt.effect(() => {
    runs2 += 1
    ignore(s.get())
  })
  assert_eq(runs2, 1)
  rt.batch(() => {
    s.set(5)
    e2.dispose()
  })
  assert_eq(runs2, 1)
  assert_eq(rt.stats().pending_effects, 0)
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "dispose computed releases subscriptions and stays cached" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(1)
  let mut c_runs = 0
  let c = rt.computed(() => {
    c_runs += 1
    s.get() * 2
  })
  assert_eq(c.get(), 2)
  assert_eq(c_runs, 1)
  c.dispose()
  assert_true(c.is_disposed())
  assert_eq(rt.stats().subscriptions, 0)
  s.set(10)
  assert_eq(c.get(), 2)
  assert_eq(c_runs, 1)
  let s2 = rt.signal(1)
  let c2 = rt.computed(() => s2.get() + 1)
  let mut effect_runs = 0
  let e = rt.effect(() => {
    effect_runs += 1
    ignore(c2.get())
  })
  assert_eq(effect_runs, 1)
  c2.dispose()
  assert_eq(rt.stats().subscriptions, 0)
  s2.set(5)
  assert_eq(effect_runs, 1)
  e.dispose()
  let uninitialized = rt.computed(() => 7)
  uninitialized.dispose()
  let caught = try {
    ignore(uninitialized.get())
    false
  } catch {
    @reactive.Disposed(_) => true
    _ => false
  }
  assert_true(caught)
}

///|
test "dispose signal and runtime dispose all" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(5)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    ignore(s.get())
  })
  assert_eq(runs, 1)
  s.dispose()
  assert_true(s.is_disposed())
  assert_eq(rt.stats().subscriptions, 0)
  s.set(9)
  assert_eq(s.get(), 5)
  assert_eq(runs, 1)
  e.dispose()
  let a = rt.signal(1)
  let b = rt.signal(2)
  let c = rt.computed(() => a.get() + b.get())
  let e2 = rt.effect(() => ignore(c.get()))
  assert_true(rt.stats().subscriptions > 0)
  rt.dispose_all()
  assert_eq(rt.stats().live_nodes, 0)
  assert_eq(rt.stats().subscriptions, 0)
  assert_eq(rt.stats().pending_effects, 0)
  assert_true(a.is_disposed())
  assert_true(c.is_disposed())
  assert_true(e2.is_disposed())
}

///|
test "effect records cycle error from computed" {
  let rt = @reactive.Runtime::new()
  let slot : Array[@reactive.Computed[Int32]?] = [None]
  let c : @reactive.Computed[Int32] = rt.computed(() => {
    match slot[0] {
      Some(inner) => inner.get() + 1
      None => 0
    }
  })
  slot[0] = Some(c)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    ignore(c.get())
  })
  assert_eq(runs, 1)
  let recorded = match rt.last_error() {
    Some(@reactive.Cycle(_)) => true
    _ => false
  }
  assert_true(recorded)
  assert_eq(rt.stats().subscriptions, 0)
  e.dispose()
}

///|
fn r3_chain_next(
  rt : @reactive.Runtime,
  prev : @reactive.Computed[Int32],
  counter : Array[Int32],
) -> @reactive.Computed[Int32] {
  rt.computed(() => {
    counter[0] += 1
    prev.get() + 1
  })
}

///|
fn r3_sum_signals(
  signals : Array[@reactive.Signal[Int32]],
  reads : Array[Int32],
) -> Int32 {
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
test "audit long chain invalidation is stack safe and linear" {
  let n = 8000
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let computes = [0]
  let c0 = rt.computed(() => {
    computes[0] += 1
    s.get()
  })
  ignore(c0.get())
  let mut prev = c0
  let mut i = 1
  while i < n {
    let next = r3_chain_next(rt, prev, computes)
    ignore(next.get())
    prev = next
    i += 1
  }
  assert_eq(computes[0], n)
  let mut effect_runs = 0
  let observed = [0]
  let e = rt.effect(() => {
    effect_runs += 1
    observed[0] = prev.get()
  })
  assert_eq(effect_runs, 1)
  assert_eq(observed[0], n - 1)
  computes[0] = 0
  s.set(1)
  assert_eq(effect_runs, 2)
  assert_eq(observed[0], n)
  assert_eq(computes[0], n)
  assert_eq(rt.stats().subscriptions, n + 1)
  e.dispose()
  assert_eq(rt.stats().subscriptions, n)
  rt.dispose_all()
  assert_eq(rt.stats().subscriptions, 0)
  assert_eq(rt.stats().live_nodes, 0)
}

///|
test "audit notification DFS order matches recursive semantics" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let c1 = rt.computed(() => s.get() * 2)
  ignore(c1.get())
  let c2 = rt.computed(() => {
    let a = s.get()
    let b = c1.get()
    a + b
  })
  ignore(c2.get())
  let order : Array[String] = []
  let e1 = rt.effect(() => {
    ignore(c1.get())
    order.push("E1")
  })
  let e2 = rt.effect(() => {
    ignore(c2.get())
    order.push("E2")
  })
  let e3 = rt.effect(() => {
    ignore(s.get())
    order.push("E3")
  })
  order.clear()
  s.set(1)
  assert_eq(order, ["E2", "E1", "E3"])
  assert_eq(c2.get(), 3)
  e1.dispose()
  e2.dispose()
  e3.dispose()
  c1.dispose()
  c2.dispose()
}

///|
test "audit star fan-in build and update" {
  let n = 1500
  let rt = @reactive.Runtime::new()
  let signals : Array[@reactive.Signal[Int32]] = []
  for i in 0..<n {
    signals.push(rt.signal(i))
  }
  let reads = [0]
  let total = rt.computed(() => r3_sum_signals(signals, reads))
  assert_eq(reads[0], 0)
  let mut expected = 0
  let mut i = 0
  while i < n {
    expected += i
    i += 1
  }
  assert_eq(total.get(), expected)
  assert_eq(reads[0], n)
  assert_eq(rt.stats().subscriptions, n)
  let mut runs = 0
  let e = rt.effect(() => {
    runs += 1
    ignore(total.get())
  })
  assert_eq(runs, 1)
  signals[n - 1].set(n * 2)
  assert_eq(runs, 2)
  assert_eq(reads[0], 2 * n)
  let updated = total.get()
  assert_eq(updated, expected - (n - 1) + n * 2)
  e.dispose()
  total.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "audit star effect fan-in and signal dispose" {
  let n = 1200
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let mut runs = 0
  let effects : Array[@reactive.Effect] = []
  let mut i = 0
  while i < n {
    effects.push(
      rt.effect(() => {
        runs += 1
        ignore(s.get())
      }),
    )
    i += 1
  }
  assert_eq(runs, n)
  assert_eq(rt.stats().subscriptions, n)
  s.set(1)
  assert_eq(runs, 2 * n)
  s.dispose()
  assert_eq(rt.stats().subscriptions, 0)
  s.set(2)
  assert_eq(runs, 2 * n)
  for e in effects {
    e.dispose()
  }
  assert_eq(rt.stats().live_nodes, 0)
}

///|
test "audit observer order survives tombstones and compaction" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let log : Array[String] = []
  let e1 = rt.effect(() => {
    ignore(s.get())
    log.push("E1")
  })
  let e2 = rt.effect(() => {
    ignore(s.get())
    log.push("E2")
  })
  let e3 = rt.effect(() => {
    ignore(s.get())
    log.push("E3")
  })
  log.clear()
  s.set(1)
  assert_eq(log, ["E1", "E2", "E3"])
  log.clear()
  e2.dispose()
  let e4 = rt.effect(() => {
    ignore(s.get())
    log.push("E4")
  })
  log.clear()
  s.set(2)
  assert_eq(log, ["E1", "E3", "E4"])
  e1.dispose()
  e3.dispose()
  e4.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "audit dynamic dependency switching many toggles" {
  let rt = @reactive.Runtime::new()
  let flag = rt.signal(true)
  let left : Array[@reactive.Signal[Int32]] = []
  let right : Array[@reactive.Signal[Int32]] = []
  for i in 0..<200 {
    left.push(rt.signal(i))
    right.push(rt.signal(1000 + i))
  }
  let mut computed_runs = 0
  let c = rt.computed(() => {
    computed_runs += 1
    let arr = if flag.get() { left } else { right }
    let mut sum = 0
    let mut i = 0
    while i < arr.length() {
      sum += arr[i].get()
      i += 1
    }
    sum
  })
  let mut effect_runs = 0
  let e = rt.effect(() => {
    effect_runs += 1
    ignore(c.get())
  })
  assert_eq(computed_runs, 1)
  assert_eq(effect_runs, 1)
  assert_eq(rt.stats().subscriptions, 202)
  let mut state = true
  let mut round = 0
  while round < 60 {
    state = !state
    flag.set(state)
    assert_eq(computed_runs, round + 2)
    assert_eq(effect_runs, round + 2)
    assert_eq(rt.stats().subscriptions, 202)
    round += 1
  }
  // Even number of toggles: `left` is active again.
  let before = effect_runs
  right[0].set(9999)
  assert_eq(effect_runs, before)
  left[0].set(77)
  assert_eq(effect_runs, before + 1)
  e.dispose()
  c.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "audit nested reads restore version-stamp dedup" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(1)
  let inner = rt.computed(() => s.get() * 10)
  let mut effect_runs = 0
  let seen = [0]
  let e = rt.effect(() => {
    effect_runs += 1
    let before = s.get()
    let mid = inner.get()
    let after = s.get()
    seen[0] = before + mid + after
  })
  assert_eq(effect_runs, 1)
  assert_eq(seen[0], 12)
  assert_eq(rt.stats().subscriptions, 3)
  s.set(2)
  assert_eq(effect_runs, 2)
  assert_eq(seen[0], 24)
  assert_eq(rt.stats().subscriptions, 3)
  e.dispose()
  inner.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}

///|
test "audit computed effect feedback loop converges without error" {
  let rt = @reactive.Runtime::new()
  let raw = rt.signal(0)
  let doubled = rt.computed(() => raw.get() * 2)
  let mut effect_runs = 0
  let e = rt.effect(() => {
    effect_runs += 1
    let v = doubled.get()
    if v < 8 {
      raw.set(v + 1)
    }
  })
  assert_eq(effect_runs, 4)
  assert_eq(raw.get(), 7)
  assert_eq(doubled.get(), 14)
  assert_eq(rt.stats().pending_effects, 0)
  assert_true(rt.last_error() is None)
  e.dispose()
  doubled.dispose()
  raw.dispose()
}

///|
test "audit dispose_all on long chain releases all edges" {
  let n = 1200
  let rt = @reactive.Runtime::new()
  let s = rt.signal(1)
  let counts = [0]
  let c0 = rt.computed(() => {
    counts[0] += 1
    s.get()
  })
  ignore(c0.get())
  let mut prev = c0
  let mut i = 1
  while i < n {
    let next = r3_chain_next(rt, prev, counts)
    ignore(next.get())
    prev = next
    i += 1
  }
  let e = rt.effect(() => ignore(prev.get()))
  let e2 = rt.effect(() => ignore(prev.get()))
  assert_eq(rt.stats().subscriptions, n + 2)
  rt.dispose_all()
  assert_eq(rt.stats().live_nodes, 0)
  assert_eq(rt.stats().subscriptions, 0)
  assert_eq(rt.stats().pending_effects, 0)
  e.dispose()
  e.dispose()
  let _ = e2
}

///|
test "audit batch dispose queued effect preserves wave order" {
  let rt = @reactive.Runtime::new()
  let s = rt.signal(0)
  let log : Array[String] = []
  let e1 = rt.effect(() => {
    ignore(s.get())
    log.push("E1")
  })
  let e2 = rt.effect(() => {
    ignore(s.get())
    log.push("E2")
  })
  let e3 = rt.effect(() => {
    ignore(s.get())
    log.push("E3")
  })
  log.clear()
  rt.batch(() => {
    s.set(1)
    e2.dispose()
  })
  assert_eq(log, ["E1", "E3"])
  assert_eq(rt.stats().pending_effects, 0)
  e1.dispose()
  e3.dispose()
  assert_eq(rt.stats().subscriptions, 0)
}
