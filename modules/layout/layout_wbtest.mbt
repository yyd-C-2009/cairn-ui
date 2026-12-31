// R3.1.1 layout white-box tests: batch child validation builds the parent
// ancestor set once and de-duplicates with a hash set. Counters below are
// package-private engine fields, so the public API surface is unchanged.

///|
fn r311_is_err(r : Result[Unit, String]) -> Bool {
  match r {
    Ok(_) => false
    Err(_) => true
  }
}

///|
fn r311_reset_counts(eng : LayoutEngine) -> Unit {
  eng.set_children_ancestor_visits = 0
  eng.set_children_child_visits = 0
  eng.set_children_dedup_checks = 0
  eng.set_children_detach_visits = 0
}

///|
fn r311_chain(eng : LayoutEngine, depth : Int32) -> (@c.NodeId, @c.NodeId) {
  let root = eng.add_row()
  let mut cur = root
  for _ in 0..<depth {
    let next = eng.add_row()
    eng.set_children(cur, [next]).unwrap()
    cur = next
  }
  (root, cur)
}

///|
fn r311_ancestor_count(eng : LayoutEngine, node : @c.NodeId) -> Int32 {
  let mut count = 0
  let mut cur = node.value
  while cur != 0 {
    count = count + 1
    cur = eng.nodes[cur].parent
  }
  count
}

///|
fn r311_raw_child_values(
  eng : LayoutEngine,
  parent : @c.NodeId,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for c in eng.nodes[parent.value].children {
    out.push(c.value)
  }
  out
}

///|
fn r311_check_raw_children(
  eng : LayoutEngine,
  parent : @c.NodeId,
  expected : Array[Int32],
) -> Unit raise {
  let actual = r311_raw_child_values(eng, parent)
  assert_eq(actual.length(), expected.length())
  for i in 0..<expected.length() {
    assert_eq(actual[i], expected[i])
  }
}

///|
test "R3.1.1 set_children visit counts stay linear in k and h" {
  let eng = LayoutEngine::new()
  let depth : Int32 = 24
  let (root, parent) = r311_chain(eng, depth)
  let expected_anc = r311_ancestor_count(eng, parent)
  assert_eq(expected_anc, depth + 1)
  let constraints : @c.Constraints = {
    min_w: 0.0,
    max_w: 1000.0,
    min_h: 0.0,
    max_h: 1000.0,
  }
  let sizes : Array[Int32] = [8, 16, 32, 64]
  let mut old_count = 0
  for k in sizes {
    let leaves : Array[@c.NodeId] = []
    for _ in 0..<k {
      leaves.push(eng.add_leaf(1.0, 1.0))
    }
    r311_reset_counts(eng)
    eng.set_children(parent, leaves).unwrap()
    assert_eq(eng.set_children_ancestor_visits, expected_anc)
    assert_eq(eng.set_children_child_visits, k)
    assert_eq(eng.set_children_dedup_checks, k)
    assert_eq(eng.set_children_detach_visits, old_count)
    let total = eng.set_children_ancestor_visits +
      eng.set_children_child_visits +
      eng.set_children_dedup_checks +
      eng.set_children_detach_visits
    assert_eq(total, expected_anc + 2 * k + old_count)
    // The old per-child ancestor walk would cost k * expected_anc visits.
    assert_true(eng.set_children_ancestor_visits < k * expected_anc)
    old_count = k
  }
  let out = eng.compute(root, constraints).unwrap()
  assert_eq(out.stats.total_nodes, depth + 1 + 64)
}

///|
test "R3.1.1 ancestor set visits scale with depth only" {
  let depths : Array[Int32] = [8, 16, 32]
  for depth in depths {
    let eng = LayoutEngine::new()
    let (_root, parent) = r311_chain(eng, depth)
    let leaves : Array[@c.NodeId] = []
    for _ in 0..<16 {
      leaves.push(eng.add_leaf(2.0, 2.0))
    }
    r311_reset_counts(eng)
    eng.set_children(parent, leaves).unwrap()
    assert_eq(eng.set_children_ancestor_visits, depth + 1)
    assert_eq(eng.set_children_child_visits, 16)
    assert_eq(eng.set_children_dedup_checks, 16)
    assert_eq(eng.set_children_detach_visits, 0)
  }
}

///|
test "R3.1.1 rejected set_children has zero detach visits and no mutation" {
  let eng = LayoutEngine::new()
  let depth : Int32 = 10
  let (root, parent) = r311_chain(eng, depth)
  let old = eng.add_row()
  let grand = eng.add_leaf(5.0, 5.0)
  eng.set_children(parent, [old]).unwrap()
  eng.set_children(old, [grand]).unwrap()
  let constraints : @c.Constraints = {
    min_w: 0.0,
    max_w: 1000.0,
    min_h: 0.0,
    max_h: 1000.0,
  }
  let before = eng.compute(root, constraints).unwrap()
  let batch : Array[@c.NodeId] = []
  for _ in 0..<32 {
    batch.push(eng.add_leaf(3.0, 3.0))
  }
  let bad : Array[@c.NodeId] = []
  for c in batch {
    bad.push(c)
  }
  bad.push(batch[0])
  // Duplicate at the end: the full batch is visited, then rejected with no
  // detach/attach and no parent pointer changes.
  r311_reset_counts(eng)
  assert_true(r311_is_err(eng.set_children(parent, bad)))
  assert_eq(eng.set_children_ancestor_visits, depth + 1)
  assert_eq(eng.set_children_child_visits, 33)
  assert_eq(eng.set_children_dedup_checks, 33)
  assert_eq(eng.set_children_detach_visits, 0)
  r311_check_raw_children(eng, parent, [old.value])
  assert_eq(eng.nodes[old.value].parent, parent.value)
  assert_eq(eng.nodes[grand.value].parent, old.value)
  for c in batch {
    assert_eq(eng.nodes[c.value].parent, 0)
  }
  // Valid child followed by a deep ancestor: rejected before detach.
  let fresh = eng.add_leaf(4.0, 4.0)
  r311_reset_counts(eng)
  assert_true(r311_is_err(eng.set_children(parent, [fresh, root])))
  assert_eq(eng.set_children_child_visits, 2)
  assert_eq(eng.set_children_dedup_checks, 1)
  assert_eq(eng.set_children_detach_visits, 0)
  assert_eq(eng.nodes[fresh.value].parent, 0)
  r311_check_raw_children(eng, parent, [old.value])
  // Descendant that already has a different parent is rejected unchanged.
  r311_reset_counts(eng)
  assert_true(r311_is_err(eng.set_children(parent, [grand])))
  assert_eq(eng.set_children_detach_visits, 0)
  r311_check_raw_children(eng, parent, [old.value])
  r311_check_raw_children(eng, old, [grand.value])
  assert_eq(eng.nodes[grand.value].parent, old.value)
  // No rejection dirtied the cache; the intact tree still reuses.
  let after = eng.compute(root, constraints).unwrap()
  assert_eq(after.stats.recomputed_nodes, 0)
  assert_eq(after.stats.reused_nodes, before.stats.total_nodes)
  assert_eq(after.bounds.length(), before.bounds.length())
}
