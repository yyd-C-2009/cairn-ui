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
