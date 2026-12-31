///|
type LayoutEngine = @layout.LayoutEngine

///|
type NodeStyle = @layout.NodeStyle

///|
type LayoutOutput = @layout.LayoutOutput

///|
fn exact(w : Double, h : Double) -> @c.Constraints {
  { min_w: w, max_w: w, min_h: h, max_h: h, }
}

///|
fn loose() -> @c.Constraints {
  { min_w: 0.0, max_w: 1000.0, min_h: 0.0, max_h: 1000.0, }
}

///|
fn close(a : Double, b : Double) -> Bool {
  let d = a - b
  d.abs() <= 1.0e-9
}

///|
fn assert_rect(
  r : @c.Rect,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit raise {
  assert_true(close(r.x, x))
  assert_true(close(r.y, y))
  assert_true(close(r.w, w))
  assert_true(close(r.h, h))
}

///|
fn assert_same_output(a : LayoutOutput, b : LayoutOutput) -> Unit raise {
  assert_eq(a.bounds.length(), b.bounds.length())
  for i in 0..<a.bounds.length() {
    let ra = a.bounds[i]
    let rb = b.bounds[i]
    assert_eq(ra.node.value, rb.node.value)
    assert_true(ra.bounds.x == rb.bounds.x)
    assert_true(ra.bounds.y == rb.bounds.y)
    assert_true(ra.bounds.w == rb.bounds.w)
    assert_true(ra.bounds.h == rb.bounds.h)
  }
}

///|
fn is_err_unit(r : Result[Unit, String]) -> Bool {
  match r {
    Ok(_) => false
    Err(_) => true
  }
}

///|
fn compute_is_err(
  eng : LayoutEngine,
  root : @c.NodeId,
  c : @c.Constraints,
) -> Bool {
  match eng.compute(root, c) {
    Ok(_) => false
    Err(_) => true
  }
}

///|
test "leaf clamps preferred size to constraints" {
  let eng = LayoutEngine::new()
  let leaf = eng.add_leaf(100.0, 50.0)
  assert_eq(leaf.value, 1)
  let out = eng
    .compute(leaf, { min_w: 10.0, max_w: 200.0, min_h: 20.0, max_h: 40.0, })
    .unwrap()
  assert_eq(out.bounds.length(), 1)
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 100.0, 40.0)
  assert_eq(out.stats.recomputed_nodes, 1)
  assert_eq(out.stats.reused_nodes, 0)
  assert_eq(out.stats.total_nodes, 1)
}

///|
test "constraints enforce minimum and resolve min greater than max" {
  let eng = LayoutEngine::new()
  let leaf = eng.add_leaf(5.0, 5.0)
  let out = eng
    .compute(leaf, { min_w: 20.0, max_w: 100.0, min_h: 10.0, max_h: 15.0, })
    .unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 20.0, 10.0)
  // Contract requires min <= max; a conflicting range is normalized to min.
  let conflict = eng
    .compute(leaf, { min_w: 50.0, max_w: 10.0, min_h: 30.0, max_h: 5.0, })
    .unwrap()
  assert_rect(conflict.bounds[0].bounds, 0.0, 0.0, 50.0, 30.0)
}

///|
test "zero sized leaf and zero container stay non-negative" {
  let eng = LayoutEngine::new()
  let zero = eng.add_leaf(0.0, 0.0)
  let out = eng.compute(zero, exact(0.0, 0.0)).unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 0.0, 0.0)
  let grown_to_min = eng.compute(zero, exact(10.0, 10.0)).unwrap()
  assert_rect(grown_to_min.bounds[0].bounds, 0.0, 0.0, 10.0, 10.0)

  let tiny = eng.add_leaf(10.0, 10.0)
  let squeezed = eng.compute(tiny, exact(0.0, 0.0)).unwrap()
  assert_rect(squeezed.bounds[0].bounds, 0.0, 0.0, 0.0, 0.0)

  // A padded container whose own size is 0 must clamp content to zero.
  let row = eng.add_node(NodeStyle::row().with_padding(5.0, 5.0, 5.0, 5.0))
  let child = eng.add_leaf(10.0, 10.0)
  eng.add_child(row, child).unwrap()
  let r = eng.compute(row, exact(0.0, 0.0)).unwrap()
  assert_eq(r.bounds.length(), 2)
  assert_rect(r.bounds[0].bounds, 0.0, 0.0, 0.0, 0.0)
  let cb = r.bounds[1].bounds
  assert_true(cb.w >= 0.0)
  assert_true(cb.h >= 0.0)
  assert_rect(cb, 5.0, 5.0, 0.0, 0.0)
}

///|
test "row applies padding and gap in top-left coordinates" {
  let eng = LayoutEngine::new()
  let row = eng.add_node(
    NodeStyle::row().with_padding(4.0, 2.0, 6.0, 3.0).with_gap(5.0),
  )
  let a = eng.add_leaf(30.0, 10.0)
  let b = eng.add_leaf(20.0, 10.0)
  let c = eng.add_leaf(10.0, 10.0)
  eng.add_child(row, a).unwrap()
  eng.add_child(row, b).unwrap()
  eng.add_child(row, c).unwrap()
  let out = eng.compute(row, exact(80.0, 15.0)).unwrap()
  assert_eq(out.bounds.length(), 4)
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 80.0, 15.0)
  assert_rect(out.bounds[1].bounds, 4.0, 2.0, 30.0, 10.0)
  assert_rect(out.bounds[2].bounds, 39.0, 2.0, 20.0, 10.0)
  assert_rect(out.bounds[3].bounds, 64.0, 2.0, 10.0, 10.0)
}

///|
test "column applies padding and gap and natural sizing" {
  let eng = LayoutEngine::new()
  let col = eng.add_node(
    NodeStyle::column().with_padding(1.0, 2.0, 3.0, 4.0).with_gap(6.0),
  )
  let a = eng.add_leaf(20.0, 10.0)
  let b = eng.add_leaf(30.0, 15.0)
  let c = eng.add_leaf(25.0, 5.0)
  eng.add_child(col, a).unwrap()
  eng.add_child(col, b).unwrap()
  eng.add_child(col, c).unwrap()
  // Natural outer size: width 30+1+3=34, height (10+15+5)+12+2+4=48.
  let natural = eng.compute(col, loose()).unwrap()
  assert_rect(natural.bounds[0].bounds, 0.0, 0.0, 34.0, 48.0)
  let out = eng.compute(col, exact(34.0, 48.0)).unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 34.0, 48.0)
  assert_rect(out.bounds[1].bounds, 1.0, 2.0, 20.0, 10.0)
  assert_rect(out.bounds[2].bounds, 1.0, 18.0, 30.0, 15.0)
  assert_rect(out.bounds[3].bounds, 1.0, 39.0, 25.0, 5.0)
}

///|
test "empty containers use padding and preferred dimensions" {
  let eng = LayoutEngine::new()
  let padded = eng.add_node(NodeStyle::row().with_padding(5.0, 5.0, 5.0, 5.0))
  let out = eng.compute(padded, loose()).unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 10.0, 10.0)

  let pref = eng.add_node(
    NodeStyle::row()
    .with_pref(Some(100.0), Some(30.0))
    .with_padding(5.0, 5.0, 5.0, 5.0),
  )
  let out2 = eng.compute(pref, loose()).unwrap()
  assert_rect(out2.bounds[0].bounds, 0.0, 0.0, 100.0, 30.0)
}

///|
test "flex grow distributes free main space by weight" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_leaf(50.0, 20.0)
  let b = eng.add_node(NodeStyle::leaf(50.0, 20.0).with_grow(1.0))
  let c = eng.add_node(NodeStyle::leaf(50.0, 20.0).with_grow(3.0))
  eng.add_child(row, a).unwrap()
  eng.add_child(row, b).unwrap()
  eng.add_child(row, c).unwrap()
  let out = eng.compute(row, exact(300.0, 100.0)).unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 300.0, 100.0)
  assert_rect(out.bounds[1].bounds, 0.0, 0.0, 50.0, 20.0)
  assert_rect(out.bounds[2].bounds, 50.0, 0.0, 87.5, 20.0)
  assert_rect(out.bounds[3].bounds, 137.5, 0.0, 162.5, 20.0)
}

///|
test "stretch fills cross axis in row and column" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let stretched = eng.add_node(NodeStyle::leaf(50.0, 10.0).with_stretch(true))
  let normal = eng.add_leaf(50.0, 10.0)
  eng.add_child(row, stretched).unwrap()
  eng.add_child(row, normal).unwrap()
  let out = eng.compute(row, exact(200.0, 80.0)).unwrap()
  assert_rect(out.bounds[1].bounds, 0.0, 0.0, 50.0, 80.0)
  assert_rect(out.bounds[2].bounds, 50.0, 0.0, 50.0, 10.0)

  let col = eng.add_column()
  let cs = eng.add_node(NodeStyle::leaf(10.0, 20.0).with_stretch(true))
  let cn = eng.add_leaf(10.0, 20.0)
  eng.add_child(col, cs).unwrap()
  eng.add_child(col, cn).unwrap()
  let out2 = eng.compute(col, exact(120.0, 60.0)).unwrap()
  assert_rect(out2.bounds[1].bounds, 0.0, 0.0, 120.0, 20.0)
  assert_rect(out2.bounds[2].bounds, 0.0, 20.0, 10.0, 20.0)
}

///|
test "shrink reduces weighted children and shrink zero overflows" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(1.0))
  let b = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(1.0))
  eng.add_child(row, a).unwrap()
  eng.add_child(row, b).unwrap()
  let out = eng.compute(row, exact(100.0, 20.0)).unwrap()
  assert_rect(out.bounds[1].bounds, 0.0, 0.0, 50.0, 20.0)
  assert_rect(out.bounds[2].bounds, 50.0, 0.0, 50.0, 20.0)

  // Mixed shrink weights: the first child keeps its base width.
  let row2 = eng.add_row()
  let fixed = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(0.0))
  let flexible = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(1.0))
  eng.add_child(row2, fixed).unwrap()
  eng.add_child(row2, flexible).unwrap()
  let out2 = eng.compute(row2, exact(100.0, 20.0)).unwrap()
  assert_rect(out2.bounds[1].bounds, 0.0, 0.0, 80.0, 20.0)
  assert_rect(out2.bounds[2].bounds, 80.0, 0.0, 20.0, 20.0)

  // Both children refuse to shrink: content overflows the container edge.
  let row3 = eng.add_row()
  let o1 = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(0.0))
  let o2 = eng.add_node(NodeStyle::leaf(80.0, 20.0).with_shrink(0.0))
  eng.add_child(row3, o1).unwrap()
  eng.add_child(row3, o2).unwrap()
  let out3 = eng.compute(row3, exact(100.0, 20.0)).unwrap()
  assert_rect(out3.bounds[0].bounds, 0.0, 0.0, 100.0, 20.0)
  assert_rect(out3.bounds[1].bounds, 0.0, 0.0, 80.0, 20.0)
  assert_rect(out3.bounds[2].bounds, 80.0, 0.0, 80.0, 20.0)
  assert_true(out3.bounds[2].bounds.x + out3.bounds[2].bounds.w > 100.0)
}

///|
test "nested row inside column with grow, stretch, padding and gap" {
  let eng = LayoutEngine::new()
  let root = eng.add_node(
    NodeStyle::column().with_padding(5.0, 5.0, 5.0, 5.0).with_gap(10.0),
  )
  let row = eng.add_node(
    NodeStyle::row()
    .with_pref(None, Some(40.0))
    .with_grow(1.0)
    .with_stretch(true)
    .with_padding(2.0, 4.0, 3.0, 1.0)
    .with_gap(5.0),
  )
  let a = eng.add_node(NodeStyle::leaf(40.0, 10.0).with_stretch(true))
  let b = eng.add_node(NodeStyle::leaf(60.0, 10.0).with_grow(1.0))
  let footer = eng.add_leaf(30.0, 20.0)
  eng.set_children(root, [row, footer]).unwrap()
  eng.set_children(row, [a, b]).unwrap()
  let out = eng.compute(root, exact(200.0, 100.0)).unwrap()
  assert_eq(out.bounds.length(), 5)
  // root content 190x90, free height 20 goes to the growing row.
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 200.0, 100.0)
  assert_rect(out.bounds[1].bounds, 5.0, 5.0, 190.0, 60.0)
  assert_rect(out.bounds[2].bounds, 7.0, 9.0, 40.0, 55.0)
  assert_rect(out.bounds[3].bounds, 52.0, 9.0, 140.0, 10.0)
  assert_rect(out.bounds[4].bounds, 5.0, 75.0, 30.0, 20.0)
}

///|
test "incremental reuses cache and equals full recomputation" {
  let eng = LayoutEngine::new()
  let root = eng.add_column()
  let row1 = eng.add_node(
    NodeStyle::row().with_pref(None, Some(60.0)).with_stretch(true),
  )
  let a = eng.add_leaf(30.0, 20.0)
  let b = eng.add_leaf(40.0, 20.0)
  let row2 = eng.add_node(
    NodeStyle::row().with_pref(None, Some(60.0)).with_stretch(true),
  )
  let c = eng.add_leaf(30.0, 20.0)
  let d = eng.add_leaf(40.0, 20.0)
  eng.set_children(root, [row1, row2]).unwrap()
  eng.set_children(row1, [a, b]).unwrap()
  eng.set_children(row2, [c, d]).unwrap()
  let constraints = exact(200.0, 200.0)

  // First pass computes all 7 nodes.
  let first = eng.compute(root, constraints).unwrap()
  assert_eq(first.stats.total_nodes, 7)
  assert_eq(first.stats.recomputed_nodes, 7)
  assert_eq(first.stats.reused_nodes, 0)
  assert_rect(first.bounds[1].bounds, 0.0, 0.0, 200.0, 60.0)
  assert_rect(first.bounds[2].bounds, 0.0, 0.0, 30.0, 20.0)
  assert_rect(first.bounds[3].bounds, 30.0, 0.0, 40.0, 20.0)
  assert_rect(first.bounds[4].bounds, 0.0, 60.0, 200.0, 60.0)
  assert_eq(eng.last_stats().reused_nodes, 0)

  // Same inputs: the whole tree is served from cache.
  let second = eng.compute(root, constraints).unwrap()
  assert_eq(second.stats.total_nodes, 7)
  assert_eq(second.stats.recomputed_nodes, 0)
  assert_eq(second.stats.reused_nodes, 7)
  assert_eq(second.stats.cache_hits, 1)
  assert_same_output(first, second)

  // Mutating leaf a dirties only a, row1 and root.
  let new_a_style = eng.get_style(a).unwrap()
  let changed = NodeStyle::with_pref(new_a_style, Some(50.0), Some(20.0))
  eng.set_style(a, changed).unwrap()
  let inc = eng.compute(root, constraints).unwrap()
  assert_eq(inc.stats.total_nodes, 7)
  assert_eq(inc.stats.recomputed_nodes, 3)
  assert_eq(inc.stats.reused_nodes, 4)
  assert_eq(inc.stats.cache_hits, 2)
  assert_rect(inc.bounds[2].bounds, 0.0, 0.0, 50.0, 20.0)
  assert_rect(inc.bounds[3].bounds, 50.0, 0.0, 40.0, 20.0)
  assert_rect(inc.bounds[4].bounds, 0.0, 60.0, 200.0, 60.0)

  // Full recomputation produces exactly the same geometry (bit-identical).
  eng.invalidate_all()
  let full = eng.compute(root, constraints).unwrap()
  assert_eq(full.stats.recomputed_nodes, 7)
  assert_eq(full.stats.reused_nodes, 0)
  assert_same_output(inc, full)
}

///|
test "structural changes invalidate ancestors and reuse clean siblings" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_leaf(50.0, 20.0)
  let b = eng.add_leaf(50.0, 20.0)
  eng.set_children(row, [a, b]).unwrap()
  let constraints = exact(300.0, 40.0)
  let first = eng.compute(row, constraints).unwrap()
  assert_eq(first.stats.recomputed_nodes, 3)

  let c = eng.add_leaf(50.0, 20.0)
  eng.add_child(row, c).unwrap()
  let after_add = eng.compute(row, constraints).unwrap()
  // root and new c recompute; a and b keep matching constraints and reuse.
  assert_eq(after_add.stats.total_nodes, 4)
  assert_eq(after_add.stats.recomputed_nodes, 2)
  assert_eq(after_add.stats.reused_nodes, 2)
  assert_rect(after_add.bounds[1].bounds, 0.0, 0.0, 50.0, 20.0)
  assert_rect(after_add.bounds[2].bounds, 50.0, 0.0, 50.0, 20.0)
  assert_rect(after_add.bounds[3].bounds, 100.0, 0.0, 50.0, 20.0)

  eng.remove_child(row, c).unwrap()
  let after_remove = eng.compute(row, constraints).unwrap()
  assert_eq(after_remove.stats.total_nodes, 3)
  assert_eq(after_remove.stats.recomputed_nodes, 1)
  assert_eq(after_remove.stats.reused_nodes, 2)
  assert_same_output(first, after_remove)
}

///|
test "constraint changes recompute while identical constraints reuse" {
  let eng = LayoutEngine::new()
  let leaf = eng.add_leaf(80.0, 40.0)
  let c1 : @c.Constraints = {
    min_w: 0.0,
    max_w: 100.0,
    min_h: 0.0,
    max_h: 50.0,
  }
  let c2 : @c.Constraints = {
    min_w: 0.0,
    max_w: 60.0,
    min_h: 0.0,
    max_h: 30.0,
  }
  let first_run = eng.compute(leaf, c1).unwrap()
  assert_eq(first_run.stats.recomputed_nodes, 1)
  assert_rect(first_run.bounds[0].bounds, 0.0, 0.0, 80.0, 40.0)
  let second_run = eng.compute(leaf, c1).unwrap()
  assert_eq(second_run.stats.recomputed_nodes, 0)
  assert_eq(second_run.stats.reused_nodes, 1)
  assert_same_output(first_run, second_run)
  let r2 = eng.compute(leaf, c2).unwrap()
  assert_eq(r2.stats.recomputed_nodes, 1)
  assert_eq(r2.stats.reused_nodes, 0)
  assert_rect(r2.bounds[0].bounds, 0.0, 0.0, 60.0, 30.0)
}

///|
test "trait Layout returns root bounds and invalid ids are safe" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_leaf(20.0, 10.0)
  eng.add_child(row, a).unwrap()
  let r = @c.Layout::layout(eng, row, exact(50.0, 20.0))
  assert_eq(r.node.value, row.value)
  assert_rect(r.bounds, 0.0, 0.0, 50.0, 20.0)

  let bad = @c.Layout::layout(eng, { value: 0, }, exact(10.0, 10.0))
  assert_eq(bad.node.value, 0)
  assert_rect(bad.bounds, 0.0, 0.0, 0.0, 0.0)
}

///|
test "invalid node ids and tree edits return errors" {
  let eng = LayoutEngine::new()
  assert_eq(eng.node_count(), 0)
  assert_true(!eng.contains({ value: 0, }))
  assert_true(compute_is_err(eng, { value: 0, }, loose()))
  assert_true(compute_is_err(eng, { value: 99, }, loose()))
  assert_true(is_err_unit(eng.add_child({ value: 0, }, { value: 1, })))

  let leaf = eng.add_leaf(10.0, 10.0)
  let row = eng.add_row()
  let col = eng.add_column()
  assert_eq(leaf.value, 1)
  assert_eq(row.value, 2)
  assert_eq(col.value, 3)
  assert_true(is_err_unit(eng.add_child(leaf, row)))
  assert_true(is_err_unit(eng.add_child(row, row)))
  assert_true(is_err_unit(eng.add_child(leaf, col))) // duplicate parent check later
  eng.add_child(row, leaf).unwrap()
  eng.add_child(col, row).unwrap()
  assert_true(is_err_unit(eng.add_child(col, leaf)))
  assert_true(is_err_unit(eng.add_child(leaf, row)))
  assert_true(is_err_unit(eng.add_child(row, col))) // cycle: col is row's parent
  assert_true(is_err_unit(eng.set_children(row, [leaf, leaf])))
  assert_true(is_err_unit(eng.remove_child(row, col)))
  // Changing a container with children to Leaf is rejected.
  assert_true(is_err_unit(eng.set_style(row, NodeStyle::leaf(1.0, 1.0))))
  assert_true(is_err_unit(eng.set_style({ value: 77, }, NodeStyle::row())))
  assert_true(is_err_unit(eng.invalidate({ value: 77, })))
  assert_eq(eng.compute(leaf, exact(10.0, 10.0)).unwrap().stats.total_nodes, 1)
}

///|
test "negative style values are sanitized" {
  let eng = LayoutEngine::new()
  let row = eng.add_node(
    NodeStyle::row()
    .with_gap(-7.0)
    .with_padding(-2.0, -3.0, -4.0, -5.0)
    .with_grow(-1.0)
    .with_shrink(-2.0),
  )
  let a = eng.add_leaf(20.0, 10.0)
  let b = eng.add_leaf(20.0, 10.0)
  eng.set_children(row, [a, b]).unwrap()
  let out = eng.compute(row, loose()).unwrap()
  assert_rect(out.bounds[0].bounds, 0.0, 0.0, 40.0, 10.0)
  assert_rect(out.bounds[1].bounds, 0.0, 0.0, 20.0, 10.0)
  assert_rect(out.bounds[2].bounds, 20.0, 0.0, 20.0, 10.0)
}

///|
test "explicit invalidate and clear_children update cache state" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_leaf(20.0, 10.0)
  let b = eng.add_leaf(30.0, 10.0)
  eng.set_children(row, [a, b]).unwrap()
  let constraints = exact(100.0, 20.0)
  let first = eng.compute(row, constraints).unwrap()
  assert_eq(first.stats.recomputed_nodes, 3)

  // Invalidating a leaf dirties its ancestors; the clean sibling reuses.
  eng.invalidate(b).unwrap()
  let after_inv = eng.compute(row, constraints).unwrap()
  assert_eq(after_inv.stats.total_nodes, 3)
  assert_eq(after_inv.stats.recomputed_nodes, 2)
  assert_eq(after_inv.stats.reused_nodes, 1)
  assert_same_output(first, after_inv)

  eng.clear_children(row).unwrap()
  let cleared = eng.compute(row, constraints).unwrap()
  assert_eq(cleared.bounds.length(), 1)
  assert_eq(cleared.stats.total_nodes, 1)
  assert_eq(cleared.stats.recomputed_nodes, 1)
  assert_rect(cleared.bounds[0].bounds, 0.0, 0.0, 100.0, 20.0)
  assert_eq(eng.child_ids(row).length(), 0)

  // Detached children can be reattached and placed again.
  eng.add_child(row, a).unwrap()
  eng.add_child(row, b).unwrap()
  let reattached = eng.compute(row, constraints).unwrap()
  assert_eq(reattached.bounds.length(), 3)
  assert_rect(reattached.bounds[1].bounds, 0.0, 0.0, 20.0, 10.0)
  assert_rect(reattached.bounds[2].bounds, 20.0, 0.0, 30.0, 10.0)
}

///|
test "zero sized child keeps gap spacing and output queries work" {
  let eng = LayoutEngine::new()
  let row = eng.add_node(NodeStyle::row().with_gap(10.0))
  let zero = eng.add_leaf(0.0, 0.0)
  let regular = eng.add_leaf(50.0, 10.0)
  eng.set_children(row, [zero, regular]).unwrap()
  let out = eng.compute(row, exact(100.0, 20.0)).unwrap()
  assert_rect(out.bounds[1].bounds, 0.0, 0.0, 0.0, 0.0)
  assert_rect(out.bounds[2].bounds, 10.0, 0.0, 50.0, 10.0)
  let found = out.find(zero)
  match found {
    Some(r) => assert_rect(r.bounds, 0.0, 0.0, 0.0, 0.0)
    None => fail("expected zero node in output")
  }
  match eng.last_bounds_of(regular) {
    Some(r) => assert_rect(r, 10.0, 0.0, 50.0, 10.0)
    None => fail("expected last bounds for regular node")
  }
  assert_eq(eng.child_ids(row).length(), 2)
  match eng.get_style(row) {
    Some(s) => assert_eq(s.gap, 10.0)
    None => fail("expected style")
  }
  assert_eq(eng.node_count(), 3)
}

///|
fn assert_child_list(
  eng : LayoutEngine,
  parent : @c.NodeId,
  expected : Array[Int32],
) -> Unit raise {
  let ids = eng.child_ids(parent)
  assert_eq(ids.length(), expected.length())
  for i in 0..<expected.length() {
    assert_eq(ids[i].value, expected[i])
  }
}

///|
test "set_children rejects duplicate ids and keeps the old tree intact" {
  let eng = LayoutEngine::new()
  let row = eng.add_row()
  let a = eng.add_leaf(10.0, 10.0)
  let b = eng.add_leaf(20.0, 10.0)
  let c = eng.add_leaf(30.0, 10.0)
  let d = eng.add_leaf(40.0, 10.0)
  eng.set_children(row, [a, b]).unwrap()
  let constraints = exact(200.0, 20.0)
  let before = eng.compute(row, constraints).unwrap()
  assert_child_list(eng, row, [a.value, b.value])
  // Duplicate among new nodes: c/d must not stay attached after rejection.
  assert_true(is_err_unit(eng.set_children(row, [c, d, c])))
  assert_child_list(eng, row, [a.value, b.value])
  // Duplicate of an existing child of the same parent.
  assert_true(is_err_unit(eng.set_children(row, [a, b, a])))
  assert_child_list(eng, row, [a.value, b.value])
  let after = eng.compute(row, constraints).unwrap()
  assert_same_output(before, after)
  // Rejected edits must not dirty the cache or partially attach nodes.
  assert_eq(after.stats.recomputed_nodes, 0)
  assert_eq(after.stats.reused_nodes, 3)
  let row2 = eng.add_row()
  eng.add_child(row2, c).unwrap()
  eng.add_child(row2, d).unwrap()
  // Reordering existing children of the same parent remains valid.
  eng.set_children(row, [b, a]).unwrap()
  assert_child_list(eng, row, [b.value, a.value])
}

///|
test "set_children rejects ancestor descendant conflicts and cycles without mutation" {
  let eng = LayoutEngine::new()
  let root = eng.add_row()
  let mid = eng.add_row()
  let parent = eng.add_row()
  let old = eng.add_row()
  let grand = eng.add_leaf(5.0, 5.0)
  let fresh = eng.add_leaf(12.0, 6.0)
  let other = eng.add_row()
  let foreign = eng.add_leaf(7.0, 7.0)
  eng.set_children(root, [mid]).unwrap()
  eng.set_children(mid, [parent]).unwrap()
  eng.set_children(parent, [old]).unwrap()
  eng.set_children(old, [grand]).unwrap()
  eng.add_child(other, foreign).unwrap()
  let constraints = exact(200.0, 100.0)
  let before = eng.compute(root, constraints).unwrap()
  // Self, ancestor at distance 1, and ancestor at distance >1 (cycles).
  assert_true(is_err_unit(eng.set_children(parent, [parent])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [mid])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [root])))
  assert_child_list(eng, parent, [old.value])
  // Descendant that already has a parent, and node owned by another parent.
  assert_true(is_err_unit(eng.set_children(parent, [grand])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [foreign])))
  assert_child_list(eng, parent, [old.value])
  // Valid prefix followed by a rejected item must not partially commit.
  assert_true(is_err_unit(eng.set_children(parent, [fresh, mid])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [fresh, grand])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [fresh, fresh])))
  assert_child_list(eng, parent, [old.value])
  assert_true(is_err_unit(eng.set_children(parent, [fresh, { value: 999, }])))
  assert_child_list(eng, parent, [old.value])
  assert_child_list(eng, old, [grand.value])
  assert_child_list(eng, mid, [parent.value])
  assert_child_list(eng, root, [mid.value])
  let after = eng.compute(root, constraints).unwrap()
  assert_same_output(before, after)
  assert_eq(after.stats.recomputed_nodes, 0)
  // fresh was never attached despite appearing in rejected lists.
  let sink = eng.add_row()
  eng.add_child(sink, fresh).unwrap()
}
