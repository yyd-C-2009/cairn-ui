// Tests for the WidgetTree component tree.

///|
fn nid(value : Int32) -> @c.NodeId {
  { value, }
}

///|
fn[T] expect_ok(result : Result[T, @widget_tree.TreeError]) -> T {
  match result {
    Ok(value) => value
    Err(_) => abort("expected Ok, got Err")
  }
}

///|
fn[T] expect_err(result : Result[T, @widget_tree.TreeError]) -> @widget_tree.TreeError {
  match result {
    Ok(_) => abort("expected Err, got Ok")
    Err(error) => error
  }
}

///|
fn is_duplicate_key(error : @widget_tree.TreeError, key : String) -> Bool {
  match error {
    @widget_tree.DuplicateKey(actual) => actual == key
    _ => false
  }
}

///|
fn is_key_not_found(error : @widget_tree.TreeError, key : String) -> Bool {
  match error {
    @widget_tree.KeyNotFound(actual) => actual == key
    _ => false
  }
}

///|
fn is_invalid_id(error : @widget_tree.TreeError, expected : Int32) -> Bool {
  match error {
    @widget_tree.InvalidNodeId(id) => id.value == expected
    _ => false
  }
}

///|
fn is_not_found_id(error : @widget_tree.TreeError, expected : Int32) -> Bool {
  match error {
    @widget_tree.NodeNotFound(id) => id.value == expected
    _ => false
  }
}

///|
fn is_released_id(error : @widget_tree.TreeError, expected : Int32) -> Bool {
  match error {
    @widget_tree.NodeReleased(id) => id.value == expected
    _ => false
  }
}

///|
fn is_not_a_child(error : @widget_tree.TreeError, expected : Int32) -> Bool {
  match error {
    @widget_tree.NotAChild(id) => id.value == expected
    _ => false
  }
}

///|
fn is_index_error(error : @widget_tree.TreeError, expected : Int32) -> Bool {
  match error {
    @widget_tree.IndexOutOfBounds(index) => index == expected
    _ => false
  }
}

///|
fn is_cannot_release_root(error : @widget_tree.TreeError) -> Bool {
  match error {
    @widget_tree.CannotReleaseRoot => true
    _ => false
  }
}

///|
fn child_values(tree : @widget_tree.ComponentTree, id : @c.NodeId) -> Array[Int32] {
  let ids = expect_ok(tree.children(id))
  let out : Array[Int32] = []
  let mut i = 0
  while i < ids.length() {
    out.push(ids[i].value)
    i += 1
  }
  out
}

///|
fn key_values(tree : @widget_tree.ComponentTree, id : @c.NodeId) -> Array[String] {
  expect_ok(tree.child_keys(id))
}

///|
fn assert_keys(
  tree : @widget_tree.ComponentTree,
  id : @c.NodeId,
  expected : Array[String],
) -> Unit raise {
  let actual = key_values(tree, id)
  assert_eq(actual.length(), expected.length())
  let mut i = 0
  while i < actual.length() {
    assert_eq(actual[i], expected[i])
    i += 1
  }
}

///|
fn assert_children(
  tree : @widget_tree.ComponentTree,
  id : @c.NodeId,
  expected : Array[Int32],
) -> Unit raise {
  let actual = child_values(tree, id)
  assert_eq(actual.length(), expected.length())
  let mut i = 0
  while i < actual.length() {
    assert_eq(actual[i], expected[i])
    i += 1
  }
}

///|
fn assert_node_key(
  tree : @widget_tree.ComponentTree,
  id : @c.NodeId,
  expected : String,
) -> Unit raise {
  match expect_ok(tree.key_of(id)) {
    Some(key) => assert_eq(key, expected)
    None => abort("node key must be present")
  }
}

///|
test "new tree has stable root and rejects invalid ids" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  assert_eq(root.value, 1)
  assert_true(tree.contains(root))
  assert_true(!tree.is_released(root))
  assert_eq(expect_ok(tree.parent_of(root)).value, 0)
  match expect_ok(tree.key_of(root)) {
    None => ()
    Some(_) => abort("root must not have a key")
  }
  assert_eq(expect_ok(tree.children(root)).length(), 0)
  assert_eq(expect_ok(tree.child_keys(root)).length(), 0)
  assert_true(is_invalid_id(expect_err(tree.children(nid(0))), 0))
  assert_true(is_invalid_id(expect_err(tree.parent_of(nid(-5))), -5))
  assert_true(is_not_found_id(expect_err(tree.key_of(nid(999))), 999))
  assert_true(!tree.contains(nid(0)))
  let stats = tree.stats()
  assert_eq(stats.live_nodes, 1)
  assert_eq(stats.created_total, 1)
  assert_eq(stats.released_total, 0)
  assert_eq(stats.dirty_nodes, 0)
  // Calling new twice yields independent trees with the same root id.
  let other = @widget_tree.ComponentTree::new()
  assert_eq(other.root_id().value, 1)
  assert_true(!other.contains(nid(2)))
}

///|
test "create children and traverse nested tree" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let x = expect_ok(tree.create_child(a, "x"))
  let y = expect_ok(tree.create_child(a, "y"))
  assert_eq(a.value, 2)
  assert_eq(b.value, 3)
  assert_eq(x.value, 4)
  assert_eq(y.value, 5)
  assert_children(tree, root, [a.value, b.value])
  assert_children(tree, a, [x.value, y.value])
  assert_keys(tree, root, ["a", "b"])
  assert_keys(tree, a, ["x", "y"])
  assert_eq(expect_ok(tree.child_by_key(root, "a")).value, a.value)
  assert_eq(expect_ok(tree.child_by_key(a, "y")).value, y.value)
  assert_eq(expect_ok(tree.parent_of(x)).value, a.value)
  assert_eq(expect_ok(tree.parent_of(b)).value, root.value)
  assert_node_key(tree, x, "x")
  // Full depth-first traversal through the public children API.
  let seen : Array[Int32] = []
  let stack : Array[@c.NodeId] = [root]
  while !stack.is_empty() {
    let top = stack.length() - 1
    let current = stack[top]
    let _ = stack.remove(top)
    seen.push(current.value)
    let kids = expect_ok(tree.children(current))
    let mut i = kids.length() - 1
    while i >= 0 {
      stack.push(kids[i])
      i -= 1
    }
  }
  assert_eq(seen.length(), 5)
  assert_eq(seen[0], root.value)
  assert_eq(tree.stats().live_nodes, 5)
  assert_true(
    is_key_not_found(expect_err(tree.child_by_key(root, "missing")), "missing"),
  )
  assert_true(is_invalid_id(expect_err(tree.create_child(nid(0), "z")), 0))
}

///|
test "children and child_keys return defensive copies" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let ids = expect_ok(tree.children(root))
  ids.push(nid(123))
  let _ = ids.remove(0)
  let keys = expect_ok(tree.child_keys(root))
  keys.push("tampered")
  let _ = keys.remove(0)
  assert_children(tree, root, [a.value, b.value])
  assert_keys(tree, root, ["a", "b"])
}

///|
test "duplicate keys return explicit errors and never overwrite" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let before = tree.stats()
  assert_true(is_duplicate_key(expect_err(tree.create_child(root, "a")), "a"))
  assert_eq(expect_ok(tree.child_by_key(root, "a")).value, a.value)
  assert_children(tree, root, [a.value, b.value])
  let after_create = tree.stats()
  assert_eq(after_create.live_nodes, before.live_nodes)
  assert_eq(after_create.created_total, before.created_total)
  assert_eq(after_create.released_total, before.released_total)
  // insert_child also rejects duplicates without creating a node.
  assert_true(
    is_duplicate_key(expect_err(tree.insert_child(root, 0, "b")), "b"),
  )
  assert_children(tree, root, [a.value, b.value])
  assert_eq(tree.stats().live_nodes, before.live_nodes)
  // set_children rejects duplicate input atomically before mutating.
  assert_true(
    is_duplicate_key(expect_err(tree.set_children(root, ["a", "b", "a"])), "a"),
  )
  assert_children(tree, root, [a.value, b.value])
  assert_keys(tree, root, ["a", "b"])
  assert_eq(tree.stats().live_nodes, before.live_nodes)
  assert_eq(tree.stats().created_total, before.created_total)
  assert_eq(tree.stats().released_total, 0)
  // A child node cannot overwrite an existing sibling.
  assert_true(is_duplicate_key(expect_err(tree.create_child(root, "b")), "b"))
  assert_eq(expect_ok(tree.child_by_key(root, "b")).value, b.value)
}

///|
test "insert child at index validates bounds" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let c = expect_ok(tree.insert_child(root, 0, "c"))
  assert_children(tree, root, [c.value, a.value, b.value])
  assert_keys(tree, root, ["c", "a", "b"])
  let d = expect_ok(tree.insert_child(root, 2, "d"))
  assert_children(tree, root, [c.value, a.value, d.value, b.value])
  let e = expect_ok(tree.insert_child(root, 4, "e"))
  assert_children(tree, root, [c.value, a.value, d.value, b.value, e.value])
  assert_eq(e.value, 6)
  let before = tree.stats()
  assert_true(
    is_index_error(expect_err(tree.insert_child(root, -1, "neg")), -1),
  )
  assert_true(is_index_error(expect_err(tree.insert_child(root, 6, "oob")), 6))
  assert_true(
    is_duplicate_key(expect_err(tree.insert_child(root, 0, "a")), "a"),
  )
  assert_eq(tree.stats().live_nodes, before.live_nodes)
  assert_eq(tree.stats().created_total, before.created_total)
  assert_keys(tree, root, ["c", "a", "d", "b", "e"])
}

///|
test "move child preserves node identity and subtree" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let c = expect_ok(tree.create_child(root, "c"))
  let d = expect_ok(tree.create_child(root, "d"))
  let x = expect_ok(tree.create_child(a, "x"))
  expect_ok(tree.move_child(root, 0, 2))
  assert_keys(tree, root, ["b", "c", "a", "d"])
  assert_children(tree, root, [b.value, c.value, a.value, d.value])
  assert_eq(expect_ok(tree.child_by_key(root, "a")).value, a.value)
  assert_eq(expect_ok(tree.parent_of(x)).value, a.value)
  assert_eq(expect_ok(tree.child_by_key(a, "x")).value, x.value)
  expect_ok(tree.move_child_by_key(root, "d", 0))
  assert_keys(tree, root, ["d", "b", "c", "a"])
  assert_children(tree, root, [d.value, b.value, c.value, a.value])
  // Same-index move is a no-op.
  expect_ok(tree.move_child(root, 1, 1))
  assert_keys(tree, root, ["d", "b", "c", "a"])
  // Invalid moves leave the order unchanged.
  assert_true(is_index_error(expect_err(tree.move_child(root, -1, 0)), -1))
  assert_true(is_index_error(expect_err(tree.move_child(root, 0, 4)), 4))
  assert_true(is_index_error(expect_err(tree.move_child(root, 4, 0)), 4))
  assert_true(
    is_key_not_found(
      expect_err(tree.move_child_by_key(root, "missing", 0)),
      "missing",
    ),
  )
  assert_keys(tree, root, ["d", "b", "c", "a"])
  // Every original NodeId is still alive and keyed correctly.
  assert_node_key(tree, a, "a")
  assert_node_key(tree, b, "b")
  assert_node_key(tree, c, "c")
  assert_node_key(tree, d, "d")
  // assert_eq(expect_ok(tree.key_of(a)).value_or(""), "a")
}

///|
test "set_children keeps existing NodeIds and releases removed subtrees" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let c = expect_ok(tree.create_child(root, "c"))
  let a1 = expect_ok(tree.create_child(a, "a1"))
  let b1 = expect_ok(tree.create_child(b, "b1"))
  let a2 = expect_ok(tree.create_child(a, "a2"))
  let result = expect_ok(tree.set_children(root, ["c", "a", "new", "d"]))
  assert_eq(result.length(), 4)
  assert_eq(result[0].value, c.value)
  assert_eq(result[1].value, a.value)
  assert_true(result[2].value != b.value)
  assert_true(result[2].value != a.value)
  assert_true(result[2].value != c.value)
  assert_true(result[2].value != a1.value)
  assert_true(result[2].value != b1.value)
  assert_true(result[2].value != a2.value)
  assert_true(result[2].value > a2.value)
  assert_true(result[3].value > result[2].value)
  assert_children(tree, root, [
    c.value,
    a.value,
    result[2].value,
    result[3].value,
  ])
  assert_keys(tree, root, ["c", "a", "new", "d"])
  assert_eq(expect_ok(tree.child_by_key(root, "c")).value, c.value)
  assert_eq(expect_ok(tree.child_by_key(root, "a")).value, a.value)
  assert_eq(expect_ok(tree.parent_of(a)).value, root.value)
  // Retained subtree keeps its children and identities.
  assert_children(tree, a, [a1.value, a2.value])
  assert_eq(expect_ok(tree.parent_of(a1)).value, a.value)
  assert_eq(expect_ok(tree.parent_of(a2)).value, a.value)
  // Removed subtree b -> b1 is released and inaccessible.
  assert_true(!tree.contains(b))
  assert_true(!tree.contains(b1))
  assert_true(tree.is_released(b))
  assert_true(tree.is_released(b1))
  assert_true(is_released_id(expect_err(tree.children(b)), b.value))
  assert_true(is_released_id(expect_err(tree.parent_of(b1)), b1.value))
  assert_true(is_released_id(expect_err(tree.key_of(b)), b.value))
  assert_true(is_released_id(expect_err(tree.mark_dirty(b1)), b1.value))
  assert_eq(tree.stats().live_nodes, 7)
  assert_eq(tree.stats().released_total, 2)
  // Emptying the list releases everything but the root.
  let empty = expect_ok(tree.set_children(root, []))
  assert_eq(empty.length(), 0)
  assert_eq(expect_ok(tree.children(root)).length(), 0)
  assert_true(!tree.contains(a))
  assert_true(!tree.contains(c))
  assert_true(!tree.contains(a1))
  assert_true(!tree.contains(result[2]))
  assert_true(tree.contains(root))
  assert_eq(tree.stats().live_nodes, 1)
  assert_eq(tree.stats().released_total, 8)
}

///|
test "remove child releases entire subtree and never reuses ids" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let x = expect_ok(tree.create_child(a, "x"))
  let x1 = expect_ok(tree.create_child(x, "x1"))
  let b = expect_ok(tree.create_child(root, "b"))
  let removed = expect_ok(tree.remove_child(root, a))
  assert_eq(removed, 3)
  assert_true(!tree.contains(a))
  assert_true(!tree.contains(x))
  assert_true(!tree.contains(x1))
  assert_true(tree.is_released(a))
  assert_true(tree.is_released(x1))
  assert_children(tree, root, [b.value])
  assert_true(is_released_id(expect_err(tree.children(a)), a.value))
  assert_true(is_released_id(expect_err(tree.children(x)), x.value))
  assert_true(is_released_id(expect_err(tree.parent_of(x1)), x1.value))
  assert_true(is_released_id(expect_err(tree.remove_child(root, a)), a.value))
  // Re-adding the key creates a fresh identity; released id stays dead.
  let a_new = expect_ok(tree.create_child(root, "a"))
  assert_true(a_new.value != a.value)
  assert_true(a_new.value > b.value)
  assert_true(!tree.contains(a))
  assert_true(tree.is_released(a))
  // @widget_tree.NotAChild does not release.
  let p = expect_ok(tree.create_child(root, "p"))
  let q = expect_ok(tree.create_child(p, "q"))
  assert_true(is_not_a_child(expect_err(tree.remove_child(root, q)), q.value))
  assert_true(tree.contains(q))
  assert_true(
    is_key_not_found(
      expect_err(tree.remove_child_by_key(root, "missing")),
      "missing",
    ),
  )
  // remove_child_by_key releases the subtree and returns the released count.
  let count = expect_ok(tree.remove_child_by_key(root, "p"))
  assert_eq(count, 2)
  assert_true(!tree.contains(p))
  assert_true(!tree.contains(q))
  assert_eq(tree.stats().live_nodes, 3)
  assert_eq(tree.stats().released_total, 5)
}

///|
test "release subtree protects root and validates ids" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let a1 = expect_ok(tree.create_child(a, "a1"))
  let a2 = expect_ok(tree.create_child(a, "a2"))
  let b = expect_ok(tree.create_child(root, "b"))
  let count = expect_ok(tree.release(a))
  assert_eq(count, 3)
  assert_true(!tree.contains(a))
  assert_true(!tree.contains(a1))
  assert_true(!tree.contains(a2))
  assert_children(tree, root, [b.value])
  assert_true(is_released_id(expect_err(tree.release(a)), a.value))
  assert_true(is_released_id(expect_err(tree.release(a1)), a1.value))
  assert_true(is_invalid_id(expect_err(tree.release(nid(0))), 0))
  assert_true(is_not_found_id(expect_err(tree.release(nid(4242))), 4242))
  assert_true(is_cannot_release_root(expect_err(tree.release(root))))
  assert_true(tree.contains(root))
  assert_children(tree, root, [b.value])
  let leaf_count = expect_ok(tree.release(b))
  assert_eq(leaf_count, 1)
  assert_eq(expect_ok(tree.children(root)).length(), 0)
  assert_eq(tree.stats().live_nodes, 1)
  assert_eq(tree.stats().released_total, 4)
}

///|
test "re-marking dirty propagates to ancestors and counts" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(a, "b"))
  let c = expect_ok(tree.create_child(b, "c"))
  assert_true(!tree.has_dirty())
  assert_eq(tree.dirty_nodes().length(), 0)
  let newly = expect_ok(tree.mark_dirty(c))
  assert_eq(newly, 4)
  assert_true(expect_ok(tree.is_dirty(c)))
  assert_true(expect_ok(tree.is_dirty(b)))
  assert_true(expect_ok(tree.is_dirty(a)))
  assert_true(expect_ok(tree.is_dirty(root)))
  assert_true(tree.has_dirty())
  assert_eq(tree.dirty_nodes().length(), 4)
  let stats1 = tree.stats()
  assert_eq(stats1.dirty_nodes, 4)
  assert_eq(stats1.dirty_mark_calls, 1)
  assert_eq(stats1.dirty_new_marks, 4)
  assert_eq(stats1.dirty_path_visits, 4)
  // Marking again walks the path but marks no new node.
  assert_eq(expect_ok(tree.mark_dirty(c)), 0)
  let stats2 = tree.stats()
  assert_eq(stats2.dirty_mark_calls, 2)
  assert_eq(stats2.dirty_new_marks, 4)
  assert_eq(stats2.dirty_path_visits, 8)
  // A newly attached branch only adds its own new dirty flag.
  let d = expect_ok(tree.create_child(a, "d"))
  assert_eq(expect_ok(tree.mark_dirty(d)), 1)
  assert_eq(tree.dirty_nodes().length(), 5)
  let stats3 = tree.stats()
  assert_eq(stats3.dirty_new_marks, 5)
  assert_eq(stats3.dirty_path_visits, 11)
  assert_eq(stats3.dirty_nodes, 5)
}

///|
test "clear, refresh and subtree clear update dirty flags and counters" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(a, "b"))
  let c = expect_ok(tree.create_child(b, "c"))
  let d = expect_ok(tree.create_child(a, "d"))
  assert_eq(expect_ok(tree.mark_dirty(c)), 4)
  assert_true(expect_ok(tree.clear_dirty(c)))
  assert_true(!expect_ok(tree.is_dirty(c)))
  assert_true(expect_ok(tree.is_dirty(b)))
  assert_true(expect_ok(tree.is_dirty(root)))
  assert_true(!expect_ok(tree.clear_dirty(c)))
  let stats1 = tree.stats()
  assert_eq(stats1.dirty_clear_calls, 2)
  assert_eq(stats1.dirty_cleared, 1)
  assert_eq(stats1.dirty_nodes, 3)
  // refresh clears the node and all ancestors.
  assert_eq(expect_ok(tree.refresh(c)), 3)
  assert_true(!tree.has_dirty())
  assert_eq(tree.dirty_nodes().length(), 0)
  let stats2 = tree.stats()
  assert_eq(stats2.dirty_clear_calls, 3)
  assert_eq(stats2.dirty_cleared, 4)
  // Mark d (d, a, root) and b (b only new), then clear subtree a.
  assert_eq(expect_ok(tree.mark_dirty(d)), 3)
  assert_eq(expect_ok(tree.mark_dirty(b)), 1)
  assert_eq(tree.dirty_nodes().length(), 4)
  assert_eq(expect_ok(tree.clear_subtree_dirty(a)), 3)
  assert_true(!expect_ok(tree.is_dirty(a)))
  assert_true(!expect_ok(tree.is_dirty(b)))
  assert_true(!expect_ok(tree.is_dirty(d)))
  assert_true(expect_ok(tree.is_dirty(root)))
  assert_eq(tree.dirty_nodes().length(), 1)
  assert_eq(expect_ok(tree.refresh(root)), 1)
  assert_true(!tree.has_dirty())
  // Mark again and clear everything.
  assert_eq(expect_ok(tree.mark_dirty(d)), 3)
  assert_eq(expect_ok(tree.mark_dirty(b)), 1)
  assert_eq(tree.clear_all_dirty(), 4)
  assert_true(!tree.has_dirty())
  assert_eq(tree.dirty_nodes().length(), 0)
  let stats3 = tree.stats()
  assert_eq(stats3.dirty_clear_calls, 6)
  assert_eq(stats3.dirty_cleared, 12)
  assert_eq(stats3.dirty_nodes, 0)
}

///|
test "released subtree drops its dirty flags and is inaccessible" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(a, "b"))
  assert_eq(expect_ok(tree.mark_dirty(b)), 3)
  assert_eq(tree.stats().dirty_nodes, 3)
  assert_eq(expect_ok(tree.remove_child(root, a)), 2)
  assert_eq(tree.stats().live_nodes, 1)
  assert_eq(tree.stats().dirty_nodes, 1)
  assert_true(expect_ok(tree.is_dirty(root)))
  assert_true(tree.has_dirty())
  assert_true(is_released_id(expect_err(tree.is_dirty(a)), a.value))
  assert_true(is_released_id(expect_err(tree.mark_dirty(b)), b.value))
  assert_true(is_released_id(expect_err(tree.clear_dirty(a)), a.value))
  assert_true(is_released_id(expect_err(tree.refresh(a)), a.value))
  assert_true(is_released_id(expect_err(tree.clear_subtree_dirty(a)), a.value))
  assert_eq(tree.clear_all_dirty(), 1)
  assert_true(!tree.has_dirty())
  assert_eq(tree.stats().dirty_nodes, 0)
}

///|
test "set_children preserves parent dirty flag and rejects released parent" {
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let a = expect_ok(tree.create_child(root, "a"))
  let b = expect_ok(tree.create_child(root, "b"))
  let _ = expect_ok(tree.mark_dirty(a))
  assert_true(expect_ok(tree.is_dirty(root)))
  let reordered = expect_ok(tree.set_children(root, ["b", "a"]))
  assert_eq(reordered[0].value, b.value)
  assert_eq(reordered[1].value, a.value)
  assert_true(expect_ok(tree.is_dirty(root)))
  assert_true(expect_ok(tree.is_dirty(a)))
  // Releasing a node then using it as a parent fails with @widget_tree.NodeReleased.
  assert_eq(expect_ok(tree.release(b)), 1)
  assert_true(is_released_id(expect_err(tree.set_children(b, ["z"])), b.value))
  assert_true(is_released_id(expect_err(tree.create_child(b, "z")), b.value))
  assert_true(is_released_id(expect_err(tree.insert_child(b, 0, "z")), b.value))
  assert_true(is_released_id(expect_err(tree.move_child(b, 0, 0)), b.value))
  assert_true(is_released_id(expect_err(tree.child_by_key(b, "z")), b.value))
}
