// Independent tests for C02 containers with fixed fake child measurements.

///|
fn constraints(w : Double, h : Double) -> @c.Constraints {
  { min_w: 0.0, max_w: w, min_h: 0.0, max_h: h }
}

///|
test "row min/max constraints, gap, padding and narrow window" {
  let spec = ContainerSpec::new(Row)
    .with_gap(10.0)
    .with_padding(5.0, 5.0, 5.0, 5.0)
    .add(ChildSpec::bounded(1, 20.0, 100.0, 10.0, 40.0, 150.0, 40.0))
    .add(ChildSpec::fixed(2, 60.0, 30.0))
  let out = match layout_container(spec, constraints(200.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("row layout failed: " + e)
  }
  let c1 = match out.child(1) {
    Some(c) => c
    None => fail("child 1 missing")
  }
  let c2 = match out.child(2) {
    Some(c) => c
    None => fail("child 2 missing")
  }
  if c1.rect.w != 100.0 || c1.rect.x != 5.0 {
    fail("max constraint not applied: w=\{c1.rect.w} x=\{c1.rect.x}")
  }
  if c2.rect.x != 5.0 + 100.0 + 10.0 || c2.rect.w != 60.0 {
    fail("row placement wrong")
  }
  if out.overflow_x || out.content_w != 180.0 {
    fail("row unexpectedly overflowed: content_w=\{out.content_w}")
  }
  // Narrow window: child 1 shrinks down to its min, overflow is reported.
  let narrow = match layout_container(spec, constraints(70.0, 60.0)) {
    Ok(l) => l
    Err(e) => fail("narrow layout failed: " + e)
  }
  let nc1 = match narrow.child(1) {
    Some(c) => c
    None => fail("narrow child 1 missing")
  }
  if nc1.rect.w < 20.0 || !narrow.overflow_x {
    fail("narrow overflow/min constraint wrong: w=\{nc1.rect.w}")
  }
}

///|
test "column layout, empty container and invalid children" {
  let empty = ContainerSpec::new(Column).with_padding(2.0, 3.0, 4.0, 5.0)
  let out = match layout_container(empty, constraints(100.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("empty layout failed: " + e)
  }
  if out.children.length() != 0 || out.content_w != 6.0 || out.content_h != 8.0 {
    fail("empty container size wrong")
  }
  let col = ContainerSpec::new(Column)
    .with_gap(4.0)
    .add(ChildSpec::fixed(1, 50.0, 20.0))
    .add(ChildSpec::fixed(2, 30.0, 25.0))
  let laid = match layout_container(col, constraints(100.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("column layout failed: " + e)
  }
  let c2 = match laid.child(2) {
    Some(c) => c
    None => fail("column child 2 missing")
  }
  if c2.rect.y != 24.0 || laid.content_h != 49.0 {
    fail("column placement wrong y=\{c2.rect.y} h=\{laid.content_h}")
  }
  let dup = ContainerSpec::new(Row)
    .add(ChildSpec::fixed(1, 10.0, 10.0))
    .add(ChildSpec::fixed(1, 10.0, 10.0))
  match layout_container(dup, constraints(100.0, 100.0)) {
    Err(_) => ()
    Ok(_) => fail("duplicate child id accepted")
  }
}

///|
test "stack overlap order and grid spans" {
  let stack = ContainerSpec::new(Stack)
    .add(ChildSpec::fixed(1, 50.0, 20.0).with_z(2))
    .add(ChildSpec::fixed(2, 30.0, 10.0).with_z(1))
  let out = match layout_container(stack, constraints(100.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("stack layout failed: " + e)
  }
  if out.children[0].id != 2 || out.children[1].id != 1 {
    fail("stack draw order should be ascending z")
  }
  if out.content_w != 50.0 || out.content_h != 20.0 {
    fail("stack content size wrong")
  }
  let grid = ContainerSpec::new(Grid)
    .with_columns(2)
    .with_gap(10.0)
    .add(ChildSpec::fixed(1, 40.0, 20.0).with_span(2, 1))
    .add(ChildSpec::fixed(2, 40.0, 30.0))
    .add(ChildSpec::fixed(3, 40.0, 30.0))
  let g = match layout_container(grid, constraints(110.0, 200.0)) {
    Ok(l) => l
    Err(e) => fail("grid layout failed: " + e)
  }
  let c1 = match g.child(1) {
    Some(c) => c
    None => fail("grid child 1 missing")
  }
  let c2 = match g.child(2) {
    Some(c) => c
    None => fail("grid child 2 missing")
  }
  let c3 = match g.child(3) {
    Some(c) => c
    None => fail("grid child 3 missing")
  }
  if c1.rect.w != 40.0 || c1.rect.y != 0.0 {
    fail("grid span placement wrong")
  }
  if c2.rect.y != 30.0 || c3.rect.x != 60.0 || c3.rect.y != 30.0 {
    fail("grid wrapping placement wrong: c2.y=\{c2.rect.y} c3.x=\{c3.rect.x}")
  }
}

///|
test "container cache reuses unchanged layout and counts partial invalidation" {
  let cache = ContainerCache::new()
  let spec = ContainerSpec::new(Row)
    .with_gap(5.0)
    .add(ChildSpec::fixed(1, 40.0, 20.0))
    .add(ChildSpec::fixed(2, 40.0, 20.0))
  let first = match cache.layout(spec, constraints(200.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("cache first layout failed: " + e)
  }
  if first.recomputed_children != 2 {
    fail("initial recompute count wrong")
  }
  let reused = match cache.layout(spec, constraints(200.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("cache reuse failed: " + e)
  }
  if reused.recomputed_children != 0 {
    fail("unchanged layout was recomputed")
  }
  let changed_spec = spec.add(ChildSpec::fixed(3, 10.0, 10.0))
  let changed = match cache.layout(changed_spec, constraints(200.0, 100.0)) {
    Ok(l) => l
    Err(e) => fail("cache partial layout failed: " + e)
  }
  if changed.recomputed_children != 1 || changed.children.length() != 3 {
    fail("partial invalidation count wrong: \{changed.recomputed_children}")
  }
}
