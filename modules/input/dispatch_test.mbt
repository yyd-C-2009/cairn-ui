// Black-box tests for event dispatch. Only the public surface of
// `yyd-C-2009/cairn-ui/modules/input` and the shared contracts are used.

///|
fn rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn ev(
  kind : @c.EventKind,
  x : Double,
  y : Double,
  delta : Double,
  time_us : Int64,
) -> @c.InputEvent {
  { target: { value: 0, }, kind, x, y, delta, code: 0, time_us, }
}

///|
fn ev_to(
  target : Int32,
  kind : @c.EventKind,
  x : Double,
  y : Double,
  time_us : Int64,
) -> @c.InputEvent {
  { target: { value: target, }, kind, x, y, delta: 0.0, code: 0, time_us, }
}

///|
fn ev_full(
  kind : @c.EventKind,
  x : Double,
  y : Double,
  delta : Double,
  code : Int32,
  time_us : Int64,
) -> @c.InputEvent {
  { target: { value: 0, }, kind, x, y, delta, code, time_us, }
}

///|
fn phase_short(p : @input.Phase) -> String {
  match p {
    @input.Capture => "C"
    @input.Target => "T"
    @input.Bubble => "B"
  }
}

///|
fn trail(delivered : Array[@input.Delivered]) -> String {
  let parts : Array[String] = []
  for i = 0; i < delivered.length(); i = i + 1 {
    let item = delivered[i]
    parts.push("\{item.node}\{phase_short(item.phase)}")
  }
  parts.join(" ")
}

///|
/// Tree used by most tests:
///   1 root  (0, 0, 100, 100)
///   |_ 2    (10, 10, 50, 50)
///      |_ 3 (20, 20, 10, 10)
fn tree() -> @input.Dispatcher {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 100.0, 100.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(3, rect(20.0, 20.0, 10.0, 10.0), parent=2))
  d
}

// ---------------------------------------------------------------------------
// Geometry helpers
// ---------------------------------------------------------------------------

///|
test "rect_hit: left/top inclusive, right/bottom exclusive" {
  let r = rect(10.0, 20.0, 30.0, 40.0)
  assert_true(@input.rect_hit(r, 10.0, 20.0))
  assert_true(@input.rect_hit(r, 20.0, 30.0))
  assert_true(@input.rect_hit(r, 39.999, 59.999))
  // right edge x = 40 and bottom edge y = 60 are outside
  assert_false(@input.rect_hit(r, 40.0, 30.0))
  assert_false(@input.rect_hit(r, 20.0, 60.0))
  assert_false(@input.rect_hit(r, 40.0, 60.0))
  // just outside the left / top edges
  assert_false(@input.rect_hit(r, 9.999, 30.0))
  assert_false(@input.rect_hit(r, 20.0, 19.999))
  assert_false(@input.rect_hit(r, 0.0, 0.0))
}

///|
test "rect_hit: empty rectangles never hit" {
  assert_false(@input.rect_hit(rect(0.0, 0.0, 0.0, 10.0), 0.0, 0.0))
  assert_false(@input.rect_hit(rect(0.0, 0.0, 10.0, 0.0), 5.0, 0.0))
  assert_false(@input.rect_hit(rect(5.0, 5.0, -4.0, 10.0), 1.0, 6.0))
  assert_false(@input.rect_hit(rect(5.0, 5.0, 10.0, -1.0), 6.0, 1.0))
  assert_false(@input.rect_hit(rect(0.0, 0.0, 0.0, 0.0), 0.0, 0.0))
}

///|
test "hit test works with negative coordinates" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(-20.0, -20.0, 10.0, 10.0)))
  assert_eq(d.hit_test(-20.0, -20.0), 1)
  assert_eq(d.hit_test(-15.0, -15.0), 1)
  assert_eq(d.hit_test(-10.5, -10.5), 1)
  assert_eq(d.hit_test(-10.0, -15.0), 0)
  assert_eq(d.hit_test(-15.0, -10.0), 0)
  assert_eq(d.hit_test(-30.0, -30.0), 0)
}

///|
test "hit test: later added node wins when z is equal" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 50.0, 50.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 50.0, 50.0)))
  assert_eq(d.hit_test(20.0, 20.0), 2)
  assert_eq(d.hit_test(5.0, 5.0), 1)
  assert_eq(d.hit_test(55.0, 55.0), 2)
}

///|
test "hit test: larger z wins over registration order" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 50.0, 50.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 50.0, 50.0)))
  assert_eq(d.hit_test(20.0, 20.0), 2)
  assert_true(d.set_z(1, 1))
  assert_eq(d.hit_test(20.0, 20.0), 1)
  // Back to equal z: the later added node is on top again.
  assert_true(d.set_z(1, 0))
  assert_eq(d.hit_test(20.0, 20.0), 2)
  // z is a stacking order, not a registration timestamp.
  assert_true(d.set_z(1, 5))
  assert_eq(d.hit_test(20.0, 20.0), 1)
  assert_eq(d.z_of(1), Some(5))
  assert_eq(d.z_of(99), None)
}

///|
test "hit test: empty top node does not block the node below" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 50.0, 50.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 0.0, 20.0), z=10))
  ignore(d.add_node(3, rect(10.0, 10.0, 20.0, -5.0), z=10))
  assert_eq(d.hit_test(10.0, 15.0), 1)
  assert_eq(d.hit_test(20.0, 15.0), 1)
}

///|
test "hit test: removing and re-adding a node puts it back on top" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 50.0, 50.0)))
  ignore(d.add_node(2, rect(0.0, 0.0, 50.0, 50.0)))
  assert_eq(d.hit_test(25.0, 25.0), 2)
  let rep = d.remove_node(2)
  assert_eq(rep.removed, [2])
  assert_eq(d.hit_test(25.0, 25.0), 1)
  ignore(d.add_node(2, rect(0.0, 0.0, 50.0, 50.0)))
  assert_eq(d.hit_test(25.0, 25.0), 2)
}

///|
test "set_rect moves the hit region" {
  let d = tree()
  assert_eq(d.hit_test(25.0, 25.0), 3)
  assert_true(d.set_rect(3, rect(80.0, 80.0, 10.0, 10.0)))
  assert_eq(d.hit_test(25.0, 25.0), 2)
  assert_eq(d.hit_test(85.0, 85.0), 3)
  assert_false(d.set_rect(99, rect(0.0, 0.0, 1.0, 1.0)))
  match d.rect_of(3) {
    Some(r) => {
      assert_eq(r.x, 80.0)
      assert_eq(r.y, 80.0)
      assert_eq(r.w, 10.0)
      assert_eq(r.h, 10.0)
    }
    None => assert_true(false)
  }
}

// ---------------------------------------------------------------------------
// Wheel interpretation
// ---------------------------------------------------------------------------

///|
test "wheel_ticks: 120 units per notch, positive is up" {
  assert_eq(@input.wheel_ticks(120.0), 1.0)
  assert_eq(@input.wheel_ticks(-120.0), -1.0)
  assert_eq(@input.wheel_ticks(240.0), 2.0)
  assert_eq(@input.wheel_ticks(60.0), 0.5)
  assert_eq(@input.wheel_ticks(0.0), 0.0)
}

///|
test "wheel event keeps its sign and delta through dispatch" {
  let d = tree()
  let deltas : Array[Double] = []
  ignore(d.on(3, e => if e.phase() == @input.Target { deltas.push(e.delta()) }))
  ignore(d.dispatch(ev_full(@c.Wheel, 25.0, 25.0, 120.0, 0, 1L)))
  ignore(d.dispatch(ev_full(@c.Wheel, 25.0, 25.0, -240.0, 0, 2L)))
  assert_eq(deltas.length(), 2)
  assert_eq(deltas[0], 120.0)
  assert_eq(deltas[1], -240.0)
  assert_eq(@input.wheel_ticks(deltas[0]), 1.0)
  assert_eq(@input.wheel_ticks(deltas[1]), -2.0)
}

// ---------------------------------------------------------------------------
// Node table / parent table
// ---------------------------------------------------------------------------

///|
test "add_node validates ids, duplicates and parents" {
  let d = @input.Dispatcher::new()
  assert_false(d.add_node(0, rect(0.0, 0.0, 10.0, 10.0)))
  assert_false(d.add_node(-5, rect(0.0, 0.0, 10.0, 10.0)))
  assert_true(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  assert_false(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  assert_false(d.add_node(2, rect(0.0, 0.0, 10.0, 10.0), parent=2))
  assert_false(d.add_node(3, rect(0.0, 0.0, 10.0, 10.0), parent=-1))
  assert_eq(d.node_count(), 1)
  assert_eq(d.hit_test_node(5.0, 5.0).value, 1)
  assert_eq(d.hit_test_node(500.0, 500.0).value, 0)
}

///|
test "parent table defines the ancestor chain" {
  let d = tree()
  assert_eq(d.path_to_root(3), [3, 2, 1])
  assert_eq(d.path_to_root(2), [2, 1])
  assert_eq(d.path_to_root(1), [1])
  assert_eq(d.capture_path(3), [1, 2, 3])
  assert_eq(d.capture_path(1), [1])
  assert_eq(d.path_to_root(0).length(), 0)
  assert_eq(d.path_to_root(99).length(), 0)
  assert_eq(d.capture_path(0).length(), 0)
  assert_eq(d.parent_of(1), Some(0))
  assert_eq(d.parent_of(3), Some(2))
  assert_eq(d.parent_of(99), None)
  assert_eq(d.children_of(0), [1])
  assert_eq(d.children_of(1), [2])
  assert_eq(d.children_of(2), [3])
  assert_eq(d.children_of(3).length(), 0)
}

///|
test "set_parent rejects cycles and reparenting changes routes" {
  let d = tree()
  assert_false(d.set_parent(1, 2))
  assert_false(d.set_parent(1, 3))
  assert_false(d.set_parent(2, 2))
  assert_false(d.set_parent(2, -1))
  assert_false(d.set_parent(99, 1))
  assert_eq(d.path_to_root(3), [3, 2, 1])
  assert_true(d.set_parent(3, 1))
  assert_eq(d.path_to_root(3), [3, 1])
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(r.target, 3)
  assert_eq(trail(r.delivered), "1C 3T 1B")
}

// ---------------------------------------------------------------------------
// Capture / target / bubble
// ---------------------------------------------------------------------------

///|
test "capture, target, bubble order on a deep node" {
  let d = tree()
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(r.target, 3)
  assert_eq(trail(r.delivered), "1C 2C 3T 2B 1B")
  assert_false(r.stopped)
  assert_eq(r.stopped_at, 0)
  assert_eq(r.nodes(), [1, 2, 3, 2, 1])
  for i = 0; i < r.delivered.length(); i = i + 1 {
    assert_true(@input.kind_eq(r.delivered[i].kind, @c.Move))
  }
}

///|
test "single root node receives only the target phase" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  let r = d.dispatch(ev(@c.Down, 5.0, 5.0, 0.0, 1L))
  assert_eq(r.target, 1)
  assert_eq(trail(r.delivered), "1T")
}

///|
test "listeners observe every phase in order" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, e => log.push("1\{phase_short(e.phase())}")))
  ignore(d.on(2, e => log.push("2\{phase_short(e.phase())}")))
  ignore(d.on(3, e => log.push("3\{phase_short(e.phase())}")))
  ignore(d.dispatch(ev(@c.Down, 25.0, 25.0, 0.0, 1L)))
  assert_eq(log.join("|"), "1C|2C|3T|2B|1B")
}

///|
test "dispatch to a point outside every rectangle delivers nothing" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, _ => log.push("1")))
  ignore(d.on(2, _ => log.push("2")))
  ignore(d.on(3, _ => log.push("3")))
  let r = d.dispatch(ev(@c.Move, 500.0, 500.0, 0.0, 1L))
  assert_eq(r.target, 0)
  assert_eq(r.delivered.length(), 0)
  assert_false(r.stopped)
  assert_eq(log.length(), 0)
}

///|
test "explicit target bypasses hit testing" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push("\{@input.kind_name(e.kind())}\{phase_short(e.phase())}")
    }),
  )
  let r = d.dispatch(ev_to(2, @c.Up, 900.0, 900.0, 3L))
  assert_eq(r.target, 2)
  assert_eq(trail(r.delivered), "1C 2T 1B")
  // Node 2 is the target here, so its listener sees the target phase only.
  assert_eq(log.join("|"), "UpT")
}

///|
test "event payload reaches listeners" {
  let d = tree()
  let mut seen_x = 0.0
  let mut seen_y = 0.0
  let mut seen_delta = 0.0
  let mut seen_code = 0
  let mut seen_time = 0L
  let mut seen_target = 0
  let mut seen_kind = ""
  let mut seen_phase = @input.Capture
  let mut seen_target_id = 0
  let mut calls = 0
  ignore(
    d.on(3, e => {
      calls = calls + 1
      seen_x = e.x()
      seen_y = e.y()
      seen_delta = e.delta()
      seen_code = e.code()
      seen_time = e.time_us()
      seen_target = e.target()
      seen_kind = @input.kind_name(e.kind())
      seen_phase = e.phase()
      seen_target_id = e.target_id().value
    }),
  )
  ignore(d.dispatch(ev_full(@c.Wheel, 25.0, 25.0, 120.0, 9, 777L)))
  assert_eq(calls, 1)
  assert_eq(seen_x, 25.0)
  assert_eq(seen_y, 25.0)
  assert_eq(seen_delta, 120.0)
  assert_eq(seen_code, 9)
  assert_eq(seen_time, 777L)
  assert_eq(seen_target, 3)
  assert_eq(seen_kind, "Wheel")
  assert_true(seen_phase == @input.Target)
  assert_eq(seen_target_id, 3)
}

// ---------------------------------------------------------------------------
// Stop propagation
// ---------------------------------------------------------------------------

///|
test "stop propagation in capture stops target and bubble" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, e => log.push("1\{phase_short(e.phase())}")))
  ignore(
    d.on(2, e => {
      log.push("2\{phase_short(e.phase())}")
      if e.phase() == @input.Capture {
        e.stop_propagation()
      }
    }),
  )
  ignore(d.on(3, e => log.push("3\{phase_short(e.phase())}")))
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(trail(r.delivered), "1C 2C")
  assert_true(r.stopped)
  assert_eq(r.stopped_at, 2)
  assert_eq(log.join("|"), "1C|2C")
}

///|
test "stop propagation at the target stops the bubble phase" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, e => log.push("1\{phase_short(e.phase())}")))
  ignore(d.on(2, e => log.push("2\{phase_short(e.phase())}")))
  ignore(
    d.on(3, e => {
      log.push("3\{phase_short(e.phase())}")
      e.stop_propagation()
    }),
  )
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(trail(r.delivered), "1C 2C 3T")
  assert_true(r.stopped)
  assert_eq(r.stopped_at, 3)
  assert_eq(log.join("|"), "1C|2C|3T")
}

///|
test "stop propagation during bubble keeps the remaining bubble nodes out" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, e => log.push("1\{phase_short(e.phase())}")))
  ignore(
    d.on(2, e => {
      log.push("2\{phase_short(e.phase())}")
      if e.phase() == @input.Bubble {
        e.stop_propagation()
      }
    }),
  )
  ignore(d.on(3, e => log.push("3\{phase_short(e.phase())}")))
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(trail(r.delivered), "1C 2C 3T 2B")
  assert_true(r.stopped)
  assert_eq(r.stopped_at, 2)
  assert_eq(log.join("|"), "1C|2C|3T|2B")
}

///|
test "stop_propagation still runs the other listeners on the same node" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  let log : Array[String] = []
  ignore(
    d.on(1, e => {
      log.push("first")
      e.stop_propagation()
    }),
  )
  ignore(
    d.on(1, e => {
      log.push(
        if e.propagation_stopped() {
          "second:stopped"
        } else {
          "second"
        },
      )
    }),
  )
  let r = d.dispatch(ev(@c.Move, 5.0, 5.0, 0.0, 1L))
  assert_eq(log.join("|"), "first|second:stopped")
  assert_true(r.stopped)
}

///|
test "stop_immediate_propagation skips the remaining listeners on the node" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push("a\{phase_short(e.phase())}")
      e.stop_immediate_propagation()
    }),
  )
  ignore(d.on(2, e => log.push("b\{phase_short(e.phase())}")))
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(trail(r.delivered), "1C 2C")
  assert_true(r.stopped)
  assert_eq(r.stopped_at, 2)
  assert_eq(log.join("|"), "aC")
}

///|
test "listeners added during a dispatch do not run in the same delivery" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  let log : Array[String] = []
  ignore(
    d.on(1, _ => {
      log.push("first")
      ignore(d.on(1, _ => log.push("second")))
    }),
  )
  ignore(d.dispatch(ev(@c.Move, 5.0, 5.0, 0.0, 1L)))
  assert_eq(log.join("|"), "first")
  assert_eq(d.listener_count(1), 2)
}

// ---------------------------------------------------------------------------
// Focus
// ---------------------------------------------------------------------------

///|
test "focus and blur: blur the old node, then focus the new node" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push("2:\{@input.kind_name(e.kind())}:\{phase_short(e.phase())}")
    }),
  )
  ignore(
    d.on(3, e => {
      log.push("3:\{@input.kind_name(e.kind())}:\{phase_short(e.phase())}")
    }),
  )
  // Focus node 2: no blur, then a Focus routed 1C 2T 1B.
  match d.set_focus(2, time_us=100L) {
    Some(c) => {
      assert_eq(c.focused, 2)
      assert_eq(c.blur_target, 0)
      assert_eq(c.focus_target, 2)
      assert_eq(trail(c.deliveries), "1C 2T 1B")
    }
    None => assert_true(false)
  }
  assert_eq(d.focused(), 2)
  assert_eq(d.focused_id().value, 2)
  // Move focus to node 3: Blur on node 2, then Focus on node 3.
  match d.set_focus(3, time_us=200L) {
    Some(c) => {
      assert_eq(c.focused, 3)
      assert_eq(c.blur_target, 2)
      assert_eq(c.focus_target, 3)
      assert_eq(trail(c.deliveries), "1C 2T 1B 1C 2C 3T 2B 1B")
    }
    None => assert_true(false)
  }
  assert_eq(d.focused(), 3)
  assert_eq(d.focused_id().value, 3)
  assert_eq(log.join("|"), "2:Focus:T|2:Blur:T|2:Focus:C|3:Focus:T|2:Focus:B")
}

///|
test "focus and blur events carry the target and the timestamp" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push(
        "\{e.target()}:\{e.time_us()}:\{@input.kind_name(e.kind())}:\{phase_short(e.phase())}",
      )
    }),
  )
  ignore(d.set_focus(2, time_us=42L))
  ignore(d.set_focus(3, time_us=43L))
  // Node 2 sees the Focus/Blur aimed at it and passes the Focus aimed at node
  // 3 through the capture and bubble phases.
  assert_eq(log.join("|"), "2:42:Focus:T|2:43:Blur:T|3:43:Focus:C|3:43:Focus:B")
}

///|
test "set_focus rejects unknown nodes and keeps the current focus" {
  let d = tree()
  ignore(d.set_focus(2))
  match d.set_focus(99) {
    Some(_) => assert_true(false)
    None => ()
  }
  match d.set_focus(-1) {
    Some(_) => assert_true(false)
    None => ()
  }
  assert_eq(d.focused(), 2)
}

///|
test "set_focus on the focused node is a no-op" {
  let d = tree()
  ignore(d.set_focus(2))
  match d.set_focus(2) {
    Some(c) => {
      assert_eq(c.focused, 2)
      assert_eq(c.blur_target, 0)
      assert_eq(c.focus_target, 0)
      assert_eq(c.deliveries.length(), 0)
    }
    None => assert_true(false)
  }
  assert_eq(d.focused(), 2)
}

///|
test "clear_focus blurs the focused node" {
  let d = tree()
  ignore(d.set_focus(2, time_us=1L))
  let log : Array[String] = []
  ignore(d.on(2, e => log.push(@input.kind_name(e.kind()))))
  let c = d.clear_focus(time_us=5L)
  assert_eq(c.focused, 0)
  assert_eq(c.blur_target, 2)
  assert_eq(c.focus_target, 0)
  assert_eq(trail(c.deliveries), "1C 2T 1B")
  assert_eq(d.focused(), 0)
  assert_eq(log.join("|"), "Blur")
  // Clearing again produces nothing.
  let again = d.clear_focus()
  assert_eq(again.blur_target, 0)
  assert_eq(again.deliveries.length(), 0)
}

///|
test "key events route to the focused node" {
  let d = tree()
  ignore(d.set_focus(2))
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push("\{@input.kind_name(e.kind())}\{phase_short(e.phase())}")
    }),
  )
  let r = d.dispatch(ev(@c.KeyDown, 0.0, 0.0, 0.0, 7L))
  assert_eq(r.target, 2)
  assert_eq(trail(r.delivered), "1C 2T 1B")
  assert_eq(log.join("|"), "KeyDownT")
  // KeyUp follows the same rule.
  let r2 = d.dispatch(ev(@c.KeyUp, 0.0, 0.0, 0.0, 8L))
  assert_eq(r2.target, 2)
  assert_eq(r2.delivered.length(), 3)
}

///|
test "key events without focus are dropped" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(2, _ => log.push("2")))
  let r = d.dispatch(ev(@c.KeyDown, 25.0, 25.0, 0.0, 7L))
  assert_eq(r.target, 0)
  assert_eq(r.delivered.length(), 0)
  assert_eq(log.length(), 0)
}

// ---------------------------------------------------------------------------
// Pointer capture
// ---------------------------------------------------------------------------

///|
test "pointer capture routes pointer events to the capture node" {
  let d = tree()
  assert_eq(d.hit_test(25.0, 25.0), 3)
  assert_true(d.capture_pointer(0, 2))
  assert_eq(d.captured_node(0), 2)
  // Hit testing still reports node 3, but the route goes to the capture node.
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(d.hit_test(25.0, 25.0), 3)
  assert_eq(r.target, 2)
  assert_eq(trail(r.delivered), "1C 2T 1B")
  // Even outside every rectangle the capture node keeps receiving events.
  let r2 = d.dispatch(ev(@c.Move, 900.0, 900.0, 0.0, 2L))
  assert_eq(r2.target, 2)
  assert_eq(trail(r2.delivered), "1C 2T 1B")
  // Release restores hit testing.
  assert_true(d.release_pointer(0))
  assert_eq(d.captured_node(0), 0)
  let r3 = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 3L))
  assert_eq(r3.target, 3)
  assert_eq(trail(r3.delivered), "1C 2C 3T 2B 1B")
  let r4 = d.dispatch(ev(@c.Move, 900.0, 900.0, 0.0, 4L))
  assert_eq(r4.target, 0)
  assert_false(d.release_pointer(0))
}

///|
test "pointer captures are independent per pointer id" {
  let d = tree()
  assert_true(d.capture_pointer(0, 2))
  assert_true(d.capture_pointer(7, 1))
  assert_eq(d.captured_node(0), 2)
  assert_eq(d.captured_node(7), 1)
  assert_eq(d.dispatch_pointer(0, ev(@c.Move, 25.0, 25.0, 0.0, 1L)).target, 2)
  assert_eq(d.dispatch_pointer(7, ev(@c.Move, 25.0, 25.0, 0.0, 1L)).target, 1)
  // Pointer 3 is uncaptured and falls back to hit testing.
  assert_eq(d.dispatch_pointer(3, ev(@c.Move, 25.0, 25.0, 0.0, 1L)).target, 3)
  assert_true(d.release_pointer(7))
  assert_eq(d.captured_node(7), 0)
  assert_eq(d.captured_node(0), 2)
}

///|
/// Typical drag flow: Down captures the pointer on the hit node, the following
/// Moves route to the capture node even outside its rectangle, and Up releases
/// the capture so the next event is hit tested again.
test "drag flow: capture on Down, route Moves, release on Up" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(3, e => {
      log.push("\{@input.kind_name(e.kind())}\{phase_short(e.phase())}")
      if @input.kind_eq(e.kind(), @c.Down) {
        ignore(d.capture_pointer(0, 3))
      }
      if @input.kind_eq(e.kind(), @c.Up) {
        ignore(d.release_pointer(0))
      }
    }),
  )
  // Down inside node 3 starts the capture.
  ignore(d.dispatch(ev(@c.Down, 25.0, 25.0, 0.0, 1L)))
  assert_eq(d.captured_node(0), 3)
  // Move outside every rectangle still reaches node 3.
  let r = d.dispatch(ev(@c.Move, 400.0, 400.0, 0.0, 2L))
  assert_eq(r.target, 3)
  assert_eq(trail(r.delivered), "1C 2C 3T 2B 1B")
  // Up on node 3 releases the capture.
  ignore(d.dispatch(ev(@c.Up, 25.0, 25.0, 0.0, 3L)))
  assert_eq(d.captured_node(0), 0)
  // The next Move outside everything is dropped again.
  let r2 = d.dispatch(ev(@c.Move, 400.0, 400.0, 0.0, 4L))
  assert_eq(r2.target, 0)
  // Node 3 is the target of all three events, so it sees the target phase once
  // per event.
  assert_eq(log.join("|"), "DownT|MoveT|UpT")
}

///|
test "capture_pointer rejects missing nodes" {
  let d = tree()
  assert_false(d.capture_pointer(0, 0))
  assert_false(d.capture_pointer(0, 99))
  assert_false(d.capture_pointer(0, -3))
  assert_eq(d.captured_node(0), 0)
}

///|
test "hit testing does not take over a captured pointer" {
  let d = tree()
  assert_true(d.capture_pointer(0, 3))
  // (15, 15) is inside node 2 only, but pointer 0 is captured by node 3.
  let r = d.dispatch(ev(@c.Down, 15.0, 15.0, 0.0, 1L))
  assert_eq(d.hit_test(15.0, 15.0), 2)
  assert_eq(r.target, 3)
  assert_eq(trail(r.delivered), "1C 2C 3T 2B 1B")
  // An explicit target still wins over the capture.
  let r2 = d.dispatch(ev_to(1, @c.Up, 15.0, 15.0, 2L))
  assert_eq(r2.target, 1)
  assert_eq(trail(r2.delivered), "1T")
}

// ---------------------------------------------------------------------------
// Node removal
// ---------------------------------------------------------------------------

///|
test "removing a node removes its subtree and stops hit testing" {
  let d = tree()
  assert_eq(d.node_count(), 3)
  let rep = d.remove_node(2)
  assert_eq(rep.removed, [2, 3])
  assert_eq(rep.blurred, 0)
  assert_eq(rep.released_captures.length(), 0)
  assert_eq(rep.deliveries.length(), 0)
  assert_eq(d.node_count(), 1)
  assert_false(d.has_node(2))
  assert_false(d.has_node(3))
  assert_true(d.has_node(1))
  // Only the root is left under that point.
  assert_eq(d.hit_test(25.0, 25.0), 1)
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(r.target, 1)
  assert_eq(trail(r.delivered), "1T")
  assert_eq(d.path_to_root(3).length(), 0)
  // Removing what is already gone (or 0) is a no-op.
  assert_eq(d.remove_node(2).removed.length(), 0)
  assert_eq(d.remove_node(0).removed.length(), 0)
  assert_eq(d.remove_node(-4).removed.length(), 0)
}

///|
test "removing the focused node fires Blur and clears focus" {
  let d = tree()
  ignore(d.set_focus(3, time_us=10L))
  let log : Array[String] = []
  ignore(
    d.on(2, e => {
      log.push("2:\{@input.kind_name(e.kind())}:\{phase_short(e.phase())}")
    }),
  )
  ignore(
    d.on(3, e => {
      log.push("3:\{@input.kind_name(e.kind())}:\{phase_short(e.phase())}")
    }),
  )
  let rep = d.remove_node(2, time_us=20L)
  assert_eq(rep.removed, [2, 3])
  assert_eq(rep.blurred, 3)
  assert_eq(trail(rep.deliveries), "1C 2C 3T 2B 1B")
  assert_eq(log.join("|"), "2:Blur:C|3:Blur:T|2:Blur:B")
  assert_eq(d.focused(), 0)
  assert_eq(d.focused_id().value, 0)
  // The removed node is no longer reachable.
  assert_false(d.has_node(3))
  assert_eq(d.hit_test(25.0, 25.0), 1)
}

///|
test "removing an ancestor of the focused node also blurs it" {
  let d = tree()
  ignore(d.set_focus(3))
  let rep = d.remove_node(1)
  assert_eq(rep.removed, [1, 2, 3])
  assert_eq(rep.blurred, 3)
  assert_eq(d.focused(), 0)
  assert_eq(d.node_count(), 0)
}

///|
test "removing a node releases the pointer captures held on it" {
  let d = tree()
  assert_true(d.capture_pointer(0, 3))
  assert_true(d.capture_pointer(5, 1))
  let rep = d.remove_node(3)
  assert_eq(rep.removed, [3])
  assert_eq(rep.released_captures, [0])
  assert_eq(d.captured_node(0), 0)
  assert_eq(d.captured_node(5), 1)
  // Pointer 0 falls back to hit testing.
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(r.target, 2)
  assert_eq(trail(r.delivered), "1C 2T 1B")
  // The removed node cannot be captured again.
  assert_false(d.capture_pointer(1, 3))
}

///|
test "removing a node drops its listeners" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(3, e => log.push("3\{phase_short(e.phase())}")))
  ignore(d.on(2, e => log.push("2\{phase_short(e.phase())}")))
  assert_eq(d.listener_count(3), 1)
  ignore(d.remove_node(3))
  assert_eq(d.listener_count(3), 0)
  let r = d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L))
  assert_eq(r.target, 2)
  assert_eq(trail(r.delivered), "1C 2T 1B")
  // Node 2 becomes the target, so only the target phase reaches its listener.
  assert_eq(log.join("|"), "2T")
}

// ---------------------------------------------------------------------------
// Listener bookkeeping and teardown
// ---------------------------------------------------------------------------

///|
test "off, listener_count and clear release listeners" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(3, _ => log.push("a")))
  ignore(d.on(3, _ => log.push("b")))
  assert_eq(d.listener_count(3), 2)
  assert_true(d.off(3))
  assert_false(d.off(3))
  assert_eq(d.listener_count(3), 0)
  ignore(d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 1L)))
  assert_eq(log.length(), 0)
  // Unknown nodes cannot take listeners.
  assert_false(d.on(99, _ => log.push("x")))
  ignore(d.on(2, _ => log.push("2")))
  assert_true(d.capture_pointer(0, 2))
  ignore(d.set_focus(2))
  d.clear()
  assert_eq(d.node_count(), 0)
  assert_eq(d.focused(), 0)
  assert_eq(d.captured_node(0), 0)
  assert_eq(d.listener_count(2), 0)
  assert_eq(d.hit_test(25.0, 25.0), 0)
  // The dispatcher stays usable after clear.
  assert_true(d.add_node(1, rect(0.0, 0.0, 10.0, 10.0)))
  assert_eq(d.hit_test(5.0, 5.0), 1)
}

///|
test "kind_eq and kind_name cover every EventKind" {
  let kinds : Array[@c.EventKind] = [
    @c.Move,
    @c.Down,
    @c.Up,
    @c.Wheel,
    @c.KeyDown,
    @c.KeyUp,
    @c.Focus,
    @c.Blur,
  ]
  let names : Array[String] = [
    "Move", "Down", "Up", "Wheel", "KeyDown", "KeyUp", "Focus", "Blur",
  ]
  for i = 0; i < kinds.length(); i = i + 1 {
    assert_true(@input.kind_eq(kinds[i], kinds[i]))
    assert_eq(@input.kind_name(kinds[i]), names[i])
    let next = (i + 1) % kinds.length()
    if next != i {
      assert_false(@input.kind_eq(kinds[i], kinds[next]))
    }
  }
}

// ---------------------------------------------------------------------------
// R3.1.1: registration order, reentrancy and an independent reference model
// ---------------------------------------------------------------------------

///|
/// Naive reference for the subtree of `root`: every registered id whose parent
/// chain reaches `root`, in registration order. Only uses `parent_of`.
fn naive_subtree(
  d : @input.Dispatcher,
  reg : Array[Int32],
  root : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  if !reg.contains(root) {
    return out
  }
  for i = 0; i < reg.length(); i = i + 1 {
    let id = reg[i]
    let mut cur = id
    let visited : Array[Int32] = []
    let mut hit = false
    while cur != 0 && !visited.contains(cur) {
      if cur == root {
        hit = true
        break
      }
      visited.push(cur)
      cur = match d.parent_of(cur) {
        Some(p) => p
        None => 0
      }
    }
    if hit {
      out.push(id)
    }
  }
  out
}

///|
/// Naive reference for `path_to_root`.
fn naive_path(d : @input.Dispatcher, id : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  if id <= 0 {
    return out
  }
  let mut cur = id
  while cur > 0 && !out.contains(cur) && d.has_node(cur) {
    out.push(cur)
    cur = match d.parent_of(cur) {
      Some(p) => p
      None => 0
    }
  }
  out
}

///|
/// Naive reference for `children_of`.
fn naive_children(
  d : @input.Dispatcher,
  reg : Array[Int32],
  parent : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  for i = 0; i < reg.length(); i = i + 1 {
    if d.parent_of(reg[i]) == Some(parent) {
      out.push(reg[i])
    }
  }
  out
}

///|
/// Naive reference for hit testing on the fixed rectangle (0, 0, 10, 10):
/// greatest z wins, group ties go to the later registered node.
fn naive_hit(reg : Array[Int32], zmap : Map[Int32, Int32]) -> Int32 {
  let mut found = false
  let mut best = 0
  let mut best_z = 0
  for i = 0; i < reg.length(); i = i + 1 {
    let id = reg[i]
    let z = match zmap.get(id) {
      Some(v) => v
      None => 0
    }
    if !found || z >= best_z {
      found = true
      best = id
      best_z = z
    }
  }
  best
}

///|
test "removing a subtree reports registration order even when a child was added before its parent" {
  let d = @input.Dispatcher::new()
  assert_true(d.add_node(20, rect(0.0, 0.0, 10.0, 10.0), parent=10))
  assert_true(d.add_node(10, rect(0.0, 0.0, 10.0, 10.0)))
  assert_true(d.add_node(21, rect(0.0, 0.0, 10.0, 10.0), parent=10))
  assert_true(d.add_node(11, rect(0.0, 0.0, 10.0, 10.0), parent=10))
  // Children are listed in registration order, not in traversal order.
  assert_eq(d.children_of(10), [20, 21, 11])
  assert_eq(d.path_to_root(20), [20, 10])
  let rep = d.remove_node(10)
  // A depth-first walk would have produced [10, 20, 21, 11]; the registration
  // order is the documented one.
  assert_eq(rep.removed, [20, 10, 21, 11])
  assert_eq(d.node_count(), 0)
  assert_eq(d.children_of(0).length(), 0)
  assert_eq(d.children_of(10).length(), 0)
  assert_false(d.has_node(20))
}

///|
test "removing a middle node keeps registration order for the survivors" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 100.0, 100.0)))
  ignore(d.add_node(2, rect(0.0, 0.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(3, rect(0.0, 0.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(4, rect(0.0, 0.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(5, rect(0.0, 0.0, 50.0, 50.0), parent=3))
  ignore(d.add_node(6, rect(0.0, 0.0, 50.0, 50.0), parent=3))
  assert_eq(d.children_of(1), [2, 3, 4])
  assert_eq(d.children_of(3), [5, 6])
  let rep = d.remove_node(3)
  assert_eq(rep.removed, [3, 5, 6])
  assert_eq(d.node_count(), 3)
  assert_eq(d.children_of(1), [2, 4])
  assert_eq(d.children_of(3).length(), 0)
  // Equal z still resolves to the node registered later.
  assert_eq(d.hit_test(10.0, 10.0), 4)
  ignore(d.remove_node(4))
  assert_eq(d.hit_test(10.0, 10.0), 2)
  // Re-parenting inserts into the new parent's list at the position of the
  // node's original registration, so `children_of` stays in registration order.
  ignore(d.add_node(7, rect(0.0, 0.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(8, rect(0.0, 0.0, 50.0, 50.0), parent=2))
  assert_eq(d.children_of(1), [2, 7])
  assert_eq(d.children_of(2), [8])
  assert_true(d.set_parent(8, 1))
  assert_eq(d.children_of(1), [2, 7, 8])
  assert_eq(d.children_of(2).length(), 0)
  assert_true(d.set_parent(2, 0))
  assert_eq(d.children_of(1), [7, 8])
  assert_eq(d.children_of(0), [1, 2])
  assert_eq(d.path_to_root(8), [8, 1])
  assert_eq(d.children_of(2), [])
}

///|
test "a listener may remove its own node during dispatch" {
  let d = tree()
  let log : Array[String] = []
  ignore(d.on(1, e => log.push("1\{phase_short(e.phase())}")))
  ignore(d.on(2, e => log.push("2\{phase_short(e.phase())}")))
  ignore(
    d.on(3, e => {
      log.push("3\{phase_short(e.phase())}")
      if e.phase() == @input.Target {
        ignore(d.remove_node(3))
      }
    }),
  )
  let r = d.dispatch(ev(@c.Down, 25.0, 25.0, 0.0, 1L))
  // The chain is resolved before the first delivery, so the ancestors still
  // receive the event; the removed target has no further phase to run.
  assert_eq(trail(r.delivered), "1C 2C 3T 2B 1B")
  assert_eq(log.join("|"), "1C|2C|3T|2B|1B")
  assert_false(r.stopped)
  assert_eq(d.node_count(), 2)
  assert_false(d.has_node(3))
  assert_eq(d.hit_test(25.0, 25.0), 2)
  // The dispatcher is still fully indexed after the reentrant removal.
  assert_eq(d.children_of(1), [2])
  assert_eq(d.path_to_root(2), [2, 1])
  assert_eq(d.dispatch(ev(@c.Move, 25.0, 25.0, 0.0, 2L)).target, 2)
}

///|
test "a capture listener may remove the target before the target phase" {
  let d = tree()
  let log : Array[String] = []
  ignore(
    d.on(1, e => {
      log.push("1\{phase_short(e.phase())}")
      if e.phase() == @input.Capture {
        ignore(d.remove_node(3))
      }
    }),
  )
  ignore(d.on(3, _ => log.push("3")))
  let r = d.dispatch(ev(@c.Down, 25.0, 25.0, 0.0, 1L))
  // The snapshot chain is still recorded in full; the removed node's listeners
  // are gone, so only the root listener runs, once in capture and once in bubble.
  assert_eq(trail(r.delivered), "1C 2C 3T 2B 1B")
  assert_eq(log.join("|"), "1C|1B")
  assert_false(d.has_node(3))
  assert_eq(d.node_count(), 2)
  assert_eq(d.path_to_root(3).length(), 0)
  assert_eq(d.path_to_root(2), [2, 1])
}

///|
test "a blur listener may remove nodes while an outer removal is in progress" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 100.0, 100.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(3, rect(20.0, 20.0, 10.0, 10.0), parent=2))
  ignore(d.set_focus(3, time_us=1L))
  let inner : Array[Int32] = []
  ignore(
    d.on(3, e => {
      if @input.kind_eq(e.kind(), @c.Blur) && e.phase() == @input.Target {
        inner.push(d.remove_node(2).removed.length())
      }
    }),
  )
  let rep = d.remove_node(1, time_us=2L)
  // The inner call removed 2 and 3; the outer call had already snapshotted
  // {1, 2, 3} and therefore reports only the node still present at filter time.
  assert_eq(inner, [2])
  assert_eq(rep.removed, [1])
  assert_eq(rep.blurred, 3)
  assert_eq(trail(rep.deliveries), "1C 2C 3T 2B 1B")
  assert_eq(d.node_count(), 0)
  assert_eq(d.focused(), 0)
  assert_eq(d.children_of(0).length(), 0)
  assert_eq(d.hit_test(25.0, 25.0), 0)
}

///|
test "a blur listener may add a node while an outer removal is in progress" {
  let d = @input.Dispatcher::new()
  ignore(d.add_node(1, rect(0.0, 0.0, 100.0, 100.0)))
  ignore(d.add_node(2, rect(10.0, 10.0, 50.0, 50.0), parent=1))
  ignore(d.add_node(3, rect(20.0, 20.0, 10.0, 10.0), parent=2))
  ignore(d.set_focus(3, time_us=1L))
  ignore(
    d.on(3, e => {
      if @input.kind_eq(e.kind(), @c.Blur) && e.phase() == @input.Target {
        ignore(d.add_node(4, rect(40.0, 40.0, 10.0, 10.0), parent=1))
      }
    }),
  )
  let rep = d.remove_node(2, time_us=2L)
  // The node added from the Blur listener is not part of the pre-blur snapshot,
  // so it survives the removal and is reachable through the rebuilt index.
  assert_eq(rep.removed, [2, 3])
  assert_eq(rep.blurred, 3)
  assert_eq(d.node_count(), 2)
  assert_true(d.has_node(4))
  assert_eq(d.children_of(1), [4])
  assert_eq(d.children_of(2).length(), 0)
  assert_eq(d.path_to_root(4), [4, 1])
  assert_eq(d.hit_test(45.0, 45.0), 4)
  assert_eq(d.dispatch(ev(@c.Move, 45.0, 45.0, 0.0, 3L)).target, 4)
}

///|
test "a long chain keeps the same routing and removal semantics" {
  let d = @input.Dispatcher::new()
  let n = 200
  for i = 1; i <= n; i = i + 1 {
    let parent = if i == 1 { 0 } else { i - 1 }
    assert_true(d.add_node(i, rect(0.0, 0.0, 100.0, 100.0), parent~))
  }
  assert_eq(d.node_count(), n)
  let path = d.path_to_root(n)
  assert_eq(path.length(), n)
  assert_eq(path[0], n)
  assert_eq(path[n - 1], 1)
  assert_eq(d.capture_path(3), [1, 2, 3])
  // Deep routing: capture 1 .. n-1, target n, bubble n-1 .. 1.
  let r = d.dispatch_to(n, ev(@c.Down, 50.0, 50.0, 0.0, 1L))
  assert_eq(r.delivered.length(), 2 * n - 1)
  assert_eq(r.delivered[0].node, 1)
  assert_true(r.delivered[0].phase == @input.Capture)
  assert_eq(r.delivered[n - 1].node, n)
  assert_true(r.delivered[n - 1].phase == @input.Target)
  assert_eq(r.delivered[2 * n - 2].node, 1)
  assert_true(r.delivered[2 * n - 2].phase == @input.Bubble)
  // Removing a middle node cuts the chain; the prefix keeps its full height and
  // the removed suffix is no longer reachable.
  let mid = n / 2
  let rep = d.remove_node(mid)
  assert_eq(rep.removed.length(), n - mid + 1)
  assert_eq(rep.removed[0], mid)
  assert_eq(rep.removed[n - mid], n)
  assert_eq(d.node_count(), mid - 1)
  assert_eq(d.path_to_root(n).length(), 0)
  assert_eq(d.path_to_root(mid - 1).length(), mid - 1)
  assert_eq(d.children_of(mid - 2), [mid - 1])
  assert_eq(d.children_of(mid - 1).length(), 0)
  // The remaining chain can be removed from its root in one call.
  let rest = d.remove_node(1)
  assert_eq(rest.removed.length(), mid - 1)
  assert_eq(rest.removed[0], 1)
  assert_eq(rest.removed[mid - 2], mid - 1)
  assert_eq(d.node_count(), 0)
  assert_eq(d.hit_test(50.0, 50.0), 0)
}

///|
test "randomized differential: indexed node table matches the naive reference" {
  let d = @input.Dispatcher::new()
  let reg : Array[Int32] = []
  let zmap : Map[Int32, Int32] = Map([])
  let mut seed = 20240517L
  let next = fn(limit : Int32) -> Int32 {
    seed = (seed * 1103515245L + 12345L) % 2147483648L
    ((seed >> 16) % limit.to_int64()).to_int()
  }
  for step = 0; step < 400; step = step + 1 {
    let op = next(7)
    let id = 1 + next(12)
    if op == 0 {
      let parent = next(13)
      let z = next(3)
      let expected = !reg.contains(id) && parent != id
      let got = d.add_node(id, rect(0.0, 0.0, 10.0, 10.0), parent~, z~)
      assert_eq(got, expected)
      if got {
        reg.push(id)
        zmap.set(id, z)
      }
    } else if op == 1 {
      let expected = naive_subtree(d, reg, id)
      let focus_before = d.focused()
      let exp_blurred = if focus_before != 0 && expected.contains(focus_before) {
        focus_before
      } else {
        0
      }
      let rep = d.remove_node(id)
      assert_eq(rep.removed, expected)
      assert_eq(rep.blurred, exp_blurred)
      assert_eq(rep.deliveries.length() > 0, exp_blurred != 0)
      if exp_blurred != 0 {
        assert_eq(d.focused(), 0)
      }
      // Every pointer whose capture pointed into the removed set is released.
      for p = 0; p < 3; p = p + 1 {
        let c = d.captured_node(p)
        assert_false(c != 0 && expected.contains(c))
      }
      let kept : Array[Int32] = []
      for i = 0; i < reg.length(); i = i + 1 {
        if !expected.contains(reg[i]) {
          kept.push(reg[i])
        }
      }
      reg.clear()
      for i = 0; i < kept.length(); i = i + 1 {
        reg.push(kept[i])
      }
    } else if op == 2 {
      let parent = next(13)
      let mut cyclic = false
      if reg.contains(id) && parent != id && parent != 0 {
        let mut cur = parent
        let seen : Array[Int32] = []
        while cur != 0 && !seen.contains(cur) {
          if cur == id {
            cyclic = true
            break
          }
          seen.push(cur)
          cur = match d.parent_of(cur) {
            Some(p) => p
            None => 0
          }
        }
      }
      let expected = reg.contains(id) && parent != id && !cyclic
      assert_eq(d.set_parent(id, parent), expected)
    } else if op == 3 {
      assert_eq(d.path_to_root(id), naive_path(d, id))
      assert_eq(d.capture_path(id).length(), naive_path(d, id).length())
    } else if op == 4 {
      let parent = next(13)
      assert_eq(d.children_of(parent), naive_children(d, reg, parent))
    } else if op == 5 {
      let accepted = reg.contains(id)
      let got = match d.set_focus(id) {
        Some(_) => true
        None => false
      }
      assert_eq(got, accepted)
      if accepted {
        assert_eq(d.focused(), id)
      }
    } else {
      let pointer = next(3)
      let accepted = reg.contains(id)
      assert_eq(d.capture_pointer(pointer, id), accepted)
      if accepted {
        assert_eq(d.captured_node(pointer), id)
      }
    }
    // Invariants that must hold after every operation.
    assert_eq(d.node_count(), reg.length())
    assert_eq(d.hit_test(5.0, 5.0), naive_hit(reg, zmap))
    assert_eq(d.children_of(0), naive_children(d, reg, 0))
  }
}
