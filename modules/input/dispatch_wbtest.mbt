// White-box access-count and scale tests for the R3.1.1 node table rewrite.
//
// These tests read the dispatcher's private work counters to pin the algorithmic
// bounds of `modules/input/dispatch.mbt`:
//   `id_lookups`  - id -> entry-position probes (one per `index_of` call),
//   `walk_steps`  - parent/children chain steps,
//   `entry_scans` - registration-array or children-list items inspected.
// They are compiled into `input.internal_test` and never touch the public
// contract; the black-box suite stays in `dispatch_test.mbt`.

///|
fn wb_rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
/// Chain `1 -> 2 -> ... -> n` (node 1 is the root), registered in ascending
/// order so registration order and chain order coincide.
fn wb_chain(d : Dispatcher, n : Int32) -> Unit {
  for i = 1; i <= n; i = i + 1 {
    let parent = if i == 1 { 0 } else { i - 1 }
    ignore(d.add_node(i, wb_rect(0.0, 0.0, 100.0, 100.0), parent~))
  }
}

///|
/// Witness: path localisation costs one id lookup and one stamped step per
/// ancestor, with no scan of the node table (n = 300 would be 90k comparisons
/// with per-step linear id search, and still O(n) entry scans).
test "wb: path localisation is one step per ancestor" {
  let d = Dispatcher::new()
  let n = 300
  wb_chain(d, n)
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let path = d.path_to_root(n)
  assert_eq(path.length(), n)
  assert_eq(path[0], n)
  assert_eq(path[n - 1], 1)
  assert_eq(d.id_lookups - lookups, n.to_int64())
  assert_eq(d.walk_steps - steps, n.to_int64())
  assert_eq(d.entry_scans - scans, 0L)
  // capture_path is the same walk plus a reverse copy of the chain array.
  let cap = d.capture_path(n)
  assert_eq(cap.length(), n)
  assert_eq(cap[0], 1)
  assert_eq(cap[n - 1], n)
  assert_eq(d.id_lookups - lookups, 2L * n.to_int64())
  assert_eq(d.walk_steps - steps, 2L * n.to_int64())
  assert_eq(d.entry_scans - scans, 0L)
  // A middle node costs only its own height.
  let mid = d.path_to_root(n / 2)
  assert_eq(mid.length(), n / 2)
  assert_eq(d.walk_steps - steps, 2L * n.to_int64() + (n / 2).to_int64())
}

///|
/// Witness: deleting a whole chain is one explicit-stack traversal plus one
/// stable filter pass and one rebuild pass, so every counter stays linear in
/// the chain length. The old code walked the ancestor chain of every node with
/// a linear id search per step, i.e. O(n^3) on this shape.
test "wb: long chain removal is traversal plus one filter pass" {
  let d = Dispatcher::new()
  let n = 400
  wb_chain(d, n)
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let rep = d.remove_node(1)
  let used_lookups = d.id_lookups - lookups
  let used_steps = d.walk_steps - steps
  let used_scans = d.entry_scans - scans
  assert_eq(rep.removed.length(), n)
  assert_eq(rep.removed[0], 1)
  assert_eq(rep.removed[n - 1], n)
  assert_eq(rep.blurred, 0)
  assert_eq(d.node_count(), 0)
  assert_false(d.has_node(n))
  // One `has_node` probe plus one index probe per visited node.
  assert_eq(used_lookups, (n + 1).to_int64())
  // Exactly one stack step per node of the removed subtree.
  assert_eq(used_steps, n.to_int64())
  // (n - 1) child-list visits during traversal + n items in the filter pass;
  // the rebuilt table is empty, so the rebuild pass scans nothing.
  assert_eq(used_scans, (2 * n - 1).to_int64())
}

///|
/// Witness: doubling the chain length doubles the work, never quadruples it.
/// n = 100/200/400/800 would be 1M/8M/64M/512M operations under O(n^3).
test "wb: removal work scales linearly from n to 8n" {
  let sizes : Array[Int32] = [100, 200, 400, 800]
  let lookups : Array[Int64] = []
  let steps : Array[Int64] = []
  let scans : Array[Int64] = []
  for n in sizes {
    let d = Dispatcher::new()
    wb_chain(d, n)
    let l0 = d.id_lookups
    let w0 = d.walk_steps
    let s0 = d.entry_scans
    let rep = d.remove_node(1)
    assert_eq(rep.removed.length(), n)
    lookups.push(d.id_lookups - l0)
    steps.push(d.walk_steps - w0)
    scans.push(d.entry_scans - s0)
  }
  for i = 1; i < sizes.length(); i = i + 1 {
    assert_true(lookups[i] <= 2L * lookups[i - 1] + 8L)
    assert_true(steps[i] <= 2L * steps[i - 1] + 8L)
    assert_true(scans[i] <= 2L * scans[i - 1] + 8L)
  }
  // Same scaling question for path localisation on the same shapes.
  let path_steps : Array[Int64] = []
  for n in sizes {
    let d = Dispatcher::new()
    wb_chain(d, n)
    let w0 = d.walk_steps
    ignore(d.path_to_root(n))
    path_steps.push(d.walk_steps - w0)
  }
  for i = 1; i < sizes.length(); i = i + 1 {
    assert_true(path_steps[i] <= 2L * path_steps[i - 1] + 8L)
  }
}

///|
/// Witness: removing a wide subtree (root + `branches` mids + `leaves` per mid)
/// costs V + E, not V * h, and `removed` comes back in registration order.
test "wb: batch subtree removal costs V plus E" {
  let d = Dispatcher::new()
  let branches = 40
  let leaves = 15
  ignore(d.add_node(1, wb_rect(0.0, 0.0, 10.0, 10.0)))
  let mut last = 1
  for b = 0; b < branches; b = b + 1 {
    last = last + 1
    let mid = last
    ignore(d.add_node(mid, wb_rect(0.0, 0.0, 10.0, 10.0), parent=1))
    for l = 0; l < leaves; l = l + 1 {
      last = last + 1
      ignore(d.add_node(last, wb_rect(0.0, 0.0, 10.0, 10.0), parent=mid))
    }
  }
  let v = 1 + branches + branches * leaves
  let e = branches + branches * leaves
  assert_eq(d.node_count(), v)
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let rep = d.remove_node(1)
  let used_lookups = d.id_lookups - lookups
  let used_steps = d.walk_steps - steps
  let used_scans = d.entry_scans - scans
  assert_eq(rep.removed.length(), v)
  for i = 0; i < v; i = i + 1 {
    assert_eq(rep.removed[i], i + 1)
  }
  assert_eq(used_lookups, (v + 1).to_int64())
  assert_eq(used_steps, v.to_int64())
  assert_eq(used_scans, (v + e).to_int64())
  assert_eq(d.node_count(), 0)
  assert_eq(d.children_of(0).length(), 0)
}

///|
/// Witness: removing one middle branch touches its own subtree only for the
/// traversal, then pays exactly one filter pass plus one rebuild pass over the
/// surviving table, and keeps the registration order of the remaining nodes.
test "wb: middle branch removal keeps the surviving order" {
  let d = Dispatcher::new()
  let branches = 30
  let leaves = 10
  ignore(d.add_node(1, wb_rect(0.0, 0.0, 10.0, 10.0)))
  let mut last = 1
  let mut first_mid = 0
  for b = 0; b < branches; b = b + 1 {
    last = last + 1
    let mid = last
    if b == 0 {
      first_mid = mid
    }
    ignore(d.add_node(mid, wb_rect(0.0, 0.0, 10.0, 10.0), parent=1))
    for l = 0; l < leaves; l = l + 1 {
      last = last + 1
      ignore(d.add_node(last, wb_rect(0.0, 0.0, 10.0, 10.0), parent=mid))
    }
  }
  let before = d.node_count()
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let rep = d.remove_node(first_mid)
  let used_lookups = d.id_lookups - lookups
  let used_steps = d.walk_steps - steps
  let used_scans = d.entry_scans - scans
  let doomed = 1 + leaves
  assert_eq(rep.removed.length(), doomed)
  assert_eq(rep.removed[0], first_mid)
  assert_eq(used_lookups, (doomed + 1).to_int64())
  assert_eq(used_steps, doomed.to_int64())
  // leaves child-list visits + `before` filter items + (before - doomed) rebuild
  // items = 2 * before - 1.
  assert_eq(used_scans, (2 * before - 1).to_int64())
  assert_eq(d.node_count(), before - doomed)
  // The remaining children keep registration order and the removed branch is
  // gone from the adjacency table.
  let kids = d.children_of(1)
  assert_eq(kids.length(), branches - 1)
  assert_eq(kids[0], first_mid + leaves + 1)
  assert_eq(kids[branches - 2], first_mid + (branches - 1) * (leaves + 1))
  assert_eq(d.children_of(first_mid).length(), 0)
  assert_false(d.has_node(first_mid))
}

///|
/// Witness: `children_of` reads only the parent's own adjacency list, so a
/// three-child parent in a 3000-node table costs three list items and zero id
/// lookups (the old implementation scanned every registered node).
test "wb: children_of reads only its own children" {
  let d = Dispatcher::new()
  ignore(d.add_node(1, wb_rect(0.0, 0.0, 10.0, 10.0)))
  for i = 2; i <= 4; i = i + 1 {
    ignore(d.add_node(i, wb_rect(0.0, 0.0, 10.0, 10.0), parent=1))
  }
  ignore(d.add_node(10, wb_rect(0.0, 0.0, 10.0, 10.0)))
  let mut prev = 10
  for i = 0; i < 3000; i = i + 1 {
    let id = 100 + i
    ignore(d.add_node(id, wb_rect(0.0, 0.0, 10.0, 10.0), parent=prev))
    prev = id
  }
  assert_eq(d.node_count(), 3005)
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let kids = d.children_of(1)
  assert_eq(kids, [2, 3, 4])
  assert_eq(d.id_lookups - lookups, 0L)
  assert_eq(d.walk_steps - steps, 0L)
  assert_eq(d.entry_scans - scans, 3L)
  // Roots keep registration order too (two more list items).
  assert_eq(d.children_of(0), [1, 10])
  assert_eq(d.entry_scans - scans, 5L)
  // A leaf (the last registered node) and an unknown id both have an empty
  // list and cost nothing.
  assert_eq(d.children_of(3099).length(), 0)
  assert_eq(d.children_of(9999).length(), 0)
  assert_eq(d.entry_scans - scans, 5L)
}

///|
/// Witness: a reentrant `remove_node` issued from a `Blur` listener during
/// another `remove_node` leaves the dispatcher consistent, and the outer call
/// still filters exactly once against its pre-blur snapshot.
test "wb: reentrant remove during blur keeps counters and table consistent" {
  let d = Dispatcher::new()
  wb_chain(d, 5)
  ignore(d.set_focus(5, time_us=1L))
  let removed_inner : Array[Int32] = []
  ignore(
    d.on(5, e => {
      if kind_eq(e.kind(), @c.Blur) && e.phase() == Target {
        removed_inner.push(d.remove_node(2).removed.length())
      }
    }),
  )
  let lookups = d.id_lookups
  let steps = d.walk_steps
  let scans = d.entry_scans
  let rep = d.remove_node(1, time_us=2L)
  let used_lookups = d.id_lookups - lookups
  let used_steps = d.walk_steps - steps
  let used_scans = d.entry_scans - scans
  // Inner call from the Blur listener removed 2..5; the outer snapshot was
  // {1,2,3,4,5}, so only node 1 was still present at filter time.
  assert_eq(removed_inner, [4])
  assert_eq(rep.removed, [1])
  assert_eq(rep.blurred, 5)
  assert_eq(d.node_count(), 0)
  assert_eq(d.children_of(0).length(), 0)
  assert_eq(d.focused(), 0)
  // Work breakdown for the five-node chain: outer traversal 5 steps + Blur
  // routing walk 5 steps + inner traversal 4 steps = 14; lookups are one
  // `has_node` probe per call (2) plus one per visited node (5 + 5 + 4 = 14);
  // scans are the outer child-list visits (4), the inner child-list visits (3),
  // the inner filter (5 entries) and rebuild (1 survivor), then the outer
  // filter (1 survivor left) with an empty rebuild = 14.
  assert_eq(used_steps, 14L)
  assert_eq(used_lookups, 16L)
  assert_eq(used_scans, 14L)
  // The table is still usable and fully re-indexed.
  assert_true(d.add_node(7, wb_rect(0.0, 0.0, 10.0, 10.0)))
  assert_true(d.has_node(7))
  assert_eq(d.path_to_root(7), [7])
  assert_eq(d.hit_test(5.0, 5.0), 7)
}
