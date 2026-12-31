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
///|
test "audit grid" {
 let g = ContainerSpec::new(Grid).with_columns(2)
   .add(ChildSpec::fixed(1,40.0,100.0).with_span(1,2))
   .add(ChildSpec::fixed(2,40.0,20.0))
   .add(ChildSpec::fixed(3,40.0,20.0))
 let r = match layout_container(g,constraints(100.0,200.0)) {
   Ok(v) => v
   Err(e) => fail(e)
 }
 let h = r.children[0].rect.h
 let x = r.children[2].rect.x
 if h != 100.0 || x != 50.0 { fail("height=\{h}, third x=\{x}") }
}

///|
test "builder and batch entries preserve immutable specs" {
  let base = ContainerSpec::new(Row)
    .add(ChildSpec::fixed(1, 10.0, 10.0))
  let c2 = ChildSpec::fixed(2, 20.0, 20.0)
  let c3 = ChildSpec::fixed(3, 30.0, 30.0)
  let via_add = base.add(c2).add(c3)
  let via_many = base.add_many([c2, c3])
  let via_children = base.with_children([base.children[0], c2, c3])
  let builder = base.builder().add(c2).add(c3)
  let via_builder = builder.build()
  let ids_equal = fn(a : ContainerSpec, b : ContainerSpec) -> Bool {
    if a.children.length() != b.children.length() {
      return false
    }
    for i in 0..<a.children.length() {
      if a.children[i].id != b.children[i].id {
        return false
      }
    }
    true
  }
  if base.children.length() != 1 {
    fail("base spec mutated by add/batch")
  }
  if !ids_equal(via_add, via_many) || !ids_equal(via_add, via_children) ||
    !ids_equal(via_add, via_builder) {
    fail("builder/batch produced different child lists")
  }
  let mutable = [base.children[0], c2]
  let copied = ContainerSpec::new(Row).with_children(mutable)
  mutable.push(c3)
  if copied.children.length() != 2 {
    fail("with_children did not copy the input array")
  }
  if builder.build().children.length() != 0 {
    fail("builder should be consumed after build")
  }
}

///|
test "stack merge sort z stability, reverse order and already sorted fast path" {
  let make = fn(items : Array[(Int32, Int32)]) -> ContainerSpec {
    let mut s = ContainerSpec::new(Stack)
    for (id, z) in items {
      s = s.add(ChildSpec::fixed(id, 10.0, 10.0).with_z(z))
    }
    s
  }
  let equal = make([(1, 0), (2, 0), (3, 0)].map(fn(p) { p }))
  let _ = equal
  let s1 = ContainerSpec::new(Stack)
    .add(ChildSpec::fixed(1, 10.0, 10.0).with_z(1))
    .add(ChildSpec::fixed(2, 10.0, 10.0).with_z(1))
    .add(ChildSpec::fixed(3, 10.0, 10.0).with_z(0))
    .add(ChildSpec::fixed(4, 10.0, 10.0).with_z(2))
    .add(ChildSpec::fixed(5, 10.0, 10.0).with_z(2))
  let out = match layout_container(s1, constraints(100.0, 100.0)) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  let ids : Array[Int32] = []
  for c in out.children {
    ids.push(c.id)
  }
  if ids != [3, 1, 2, 4, 5] {
    fail("stack z/stable merge order wrong: \{ids}")
  }
  // Already sorted input returns same order.
  let s2 = ContainerSpec::new(Stack)
    .add(ChildSpec::fixed(7, 5.0, 5.0).with_z(0))
    .add(ChildSpec::fixed(8, 5.0, 5.0).with_z(1))
    .add(ChildSpec::fixed(9, 5.0, 5.0).with_z(1))
  let out2 = match layout_container(s2, constraints(100.0, 100.0)) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  let ids2 : Array[Int32] = []
  for c in out2.children {
    ids2.push(c.id)
  }
  if ids2 != [7, 8, 9] {
    fail("already sorted stack order wrong: \{ids2}")
  }
}

///|
test "grid cross-row spans, narrow columns, same z and invalid/overflow rejection" {
  let g = ContainerSpec::new(Grid)
    .with_columns(3)
    .with_gap(5.0)
    .add(ChildSpec::fixed(1, 20.0, 60.0).with_span(1, 2))
    .add(ChildSpec::fixed(2, 20.0, 20.0).with_z(2))
    .add(ChildSpec::fixed(3, 20.0, 20.0).with_z(2))
    .add(ChildSpec::fixed(4, 20.0, 20.0).with_z(1))
    .add(ChildSpec::fixed(5, 20.0, 25.0).with_span(2, 1))
  let out = match layout_container(g, constraints(120.0, 200.0)) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  // col_w = (120 - 2*5)/3 = 110/3.
  let col_w = 110.0 / 3.0
  let c1 = match out.child(1) { Some(c) => c; None => fail("grid child1 missing") }
  if (c1.rect.h - 60.0).abs() > 0.0001 || c1.rect.x != 0.0 || c1.rect.y != 0.0 {
    fail("grid span rect wrong: h=\{c1.rect.h}")
  }
  let c2 = match out.child(2) { Some(c) => c; None => fail("grid child2 missing") }
  let c3 = match out.child(3) { Some(c) => c; None => fail("grid child3 missing") }
  if c2.rect.y.abs() > 0.0001 ||
    (c3.rect.x - 2.0 * (col_w + 5.0)).abs() > 0.0001 {
    fail("grid multi-row placement wrong: c2.y=\{c2.rect.y} c3.x=\{c3.rect.x}")
  }
  // Narrow width shrinks column widths but preserves rows/spans.
  let narrow = match layout_container(g, constraints(50.0, 200.0)) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  let n2 = match narrow.child(2) { Some(c) => c; None => fail("narrow child2 missing") }
  if n2.rect.w > (50.0 - 10.0) / 3.0 + 0.0001 {
    fail("narrow grid child too wide: \{n2.rect.w}")
  }
  // Duplicate ID rejected by hash set path.
  let dup = ContainerSpec::new(Grid)
    .with_columns(2)
    .add(ChildSpec::fixed(1, 10.0, 10.0))
    .add(ChildSpec::fixed(1, 10.0, 10.0))
  match layout_container(dup, constraints(100.0, 100.0)) {
    Err(_) => ()
    Ok(_) => fail("grid duplicate id accepted")
  }
  // Column span beyond columns rejected before allocation.
  let bad_span = ContainerSpec::new(Grid)
    .with_columns(2)
    .add(ChildSpec::fixed(1, 10.0, 10.0).with_span(3, 1))
  match layout_container(bad_span, constraints(100.0, 100.0)) {
    Err(_) => ()
    Ok(_) => fail("grid col_span > columns accepted")
  }
  // Huge sparse row span rejected without allocating huge arrays.
  let huge = @containers.ChildSpec::{
    id: 1, min_w: 10.0, max_w: 10.0, min_h: 10.0, max_h: 10.0,
    pref_w: 10.0, pref_h: 10.0, flex: 0.0, col_span: 1, row_span: 1_000_001,
    margin: 0.0, z: 0,
  }
  match layout_container(ContainerSpec::new(Grid).add(huge), constraints(100.0, 100.0)) {
    Err(_) => ()
    Ok(_) => fail("huge grid row span accepted")
  }
  // Invalid non-finite/negative dimensions rejected.
  let neg = ContainerSpec::new(Grid)
    .add(@containers.ChildSpec::{
      id: 1, min_w: -1.0, max_w: 10.0, min_h: 10.0, max_h: 10.0,
      pref_w: 10.0, pref_h: 10.0, flex: 0.0, col_span: 1, row_span: 1,
      margin: 0.0, z: 0,
    })
  match layout_container(neg, constraints(100.0, 100.0)) {
    Err(_) => ()
    Ok(_) => fail("negative min width accepted")
  }
  // Height sum overflow rejected.
  let overflow = ContainerSpec::new(Grid)
    .add(ChildSpec::fixed(1, 1.0, 1.7e308))
    .add(ChildSpec::fixed(2, 1.0, 1.7e308))
  match layout_container(overflow, constraints(100.0, 1.0e308)) {
    Err(_) => ()
    Ok(_) => fail("grid overflow not rejected")
  }
}
