// Independent tests for D03 accessibility semantic tree and COM lifetime model.

///|
test "semantic tree, properties, patterns, focus and removal events" {
  let m = AccessibilityModel::new(1L)
  let button = match
    m.add_node(Button, "OK", { x: 0.0, y: 0.0, w: 80.0, h: 30.0 }, 0, ["Invoke"]) {
    Ok(id) => id
    Err(e) => fail("add button failed: " + e)
  }
  let label = match
    m.add_node(Text, "Hint", { x: 0.0, y: 40.0, w: 80.0, h: 20.0 }, 0, []) {
    Ok(id) => id
    Err(e) => fail("add label failed: " + e)
  }
  let node = match m.query_node(1L, button) {
    Ok(n) => n
    Err(e) => fail("query failed: " + e)
  }
  if node.role != Button || node.name != "OK" || !node.focusable ||
    node.patterns[0] != "Invoke" {
    fail("queried node properties wrong")
  }
  if !m.set_focus(button) {
    fail("button focus failed")
  }
  if m.set_focus(label) {
    fail("non-focusable label accepted focus")
  }
  if !m.set_name(button, "Confirm") {
    fail("set_name failed")
  }
  match m.invoke(label) {
    Err(_) => ()
    Ok(_) => fail("label without pattern invoked")
  }
  match m.invoke(button) {
    Ok(name) =>
      if name != "Confirm" {
        fail("invoke returned stale name")
      }
    Err(e) => fail("button invoke failed: " + e)
  }
  if !m.remove_node(button) {
    fail("remove node failed")
  }
  match m.query_node(1L, button) {
    Err(_) => ()
    Ok(_) => fail("removed node still queryable")
  }
  let events = m.events()
  if events.length() < 4 {
    fail("accessibility events not recorded")
  }
}

///|
test "provider refcount, foreign thread, closed window late calls" {
  let m = AccessibilityModel::new(7L)
  let mut id = 0
  match m.add_node(Button, "B", { x: 0.0, y: 0.0, w: 10.0, h: 10.0 }, 0, ["Invoke"]) {
    Ok(v) => id = v
    Err(_) => fail("node add failed")
  }
  // Repeated create/query/release cycles leave no live refs.
  for _ in 0..<100 {
    let refs = m.provider_create()
    if refs <= 0 {
      fail("provider create failed")
    }
    if m.provider_add_ref(7L) != refs + 1 {
      fail("add_ref did not increment")
    }
    if m.provider_release(7L) != refs {
      fail("release did not decrement")
    }
    if m.provider_release(7L) != 0 {
      fail("first release did not reach zero")
    }
    match m.query_node(7L, id) {
      Ok(_) => ()
      Err(_) => fail("valid query failed")
    }
  }
  let st = m.stats()
  if st.live != 0 || st.creates != 100 || st.releases != 200 {
    fail("provider refcount stats wrong")
  }
  // Wrong thread is rejected without modifying refs.
  if m.provider_add_ref(99L) != 0 || m.provider_release(99L) != 0 {
    fail("foreign thread calls should fail")
  }
  match m.query_node(99L, id) {
    Err(_) => ()
    Ok(_) => fail("foreign thread query accepted")
  }
  if m.stats().foreign_thread_calls < 3 {
    fail("foreign thread calls not counted")
  }
  // Close window: late query/release/create fail safely, no deadlock flag.
  m.close()
  match m.query_node(7L, id) {
    Err(_) => ()
    Ok(_) => fail("closed window still queryable")
  }
  if m.provider_create() != 0 {
    fail("closed provider create succeeded")
  }
  if m.stats().late_calls < 2 || m.stats().deadlocks_observed != 0 {
    fail("late call accounting wrong")
  }
}
