// R2.1 wheel regressions: default 48 DIP/notch, 24 fallback, validation,
// fractional/multi/reverse/bounds/outside cases and pure-scroll layout reuse.

///|
fn wheel_ev(x : Double, y : Double, delta : Double, t : Int64) -> @c.InputEvent {
  { target: { value: 0, }, kind: @c.EventKind::Wheel, x, y, delta, code: 0, time_us: t }
}

///|
test "wheel 48 default, 24 legacy, quarter ticks, bounds, outside and reuse" {
  let scene = scene_fixture()
  if scene.wheel_step_dip() != 48.0 {
    fail("default wheel step is not 48")
  }
  ignore(expect_snapshot_ok(scene, 1L, 1.0))
  let vp = match scene.viewport_bounds() {
    Some(b) => b
    None => fail("viewport bounds missing")
  }
  let (vx, vy) = center(vp)
  // One notch down and reverse.
  ignore(scene.dispatch_event(wheel_ev(vx, vy, -1.0, 10L), 10L))
  if !approx(scene.scroll_y(), 48.0, 0.001) {
    fail("one notch down should scroll 48: \{scene.scroll_y()}")
  }
  ignore(scene.dispatch_event(wheel_ev(vx, vy, 1.0, 20L), 20L))
  if !approx(scene.scroll_y(), 0.0, 0.001) {
    fail("reverse one notch did not return to top")
  }
  // Four quarter ticks equal one notch.
  for i in 0..<4 {
    ignore(scene.dispatch_event(wheel_ev(vx, vy, -0.25, 30L + i.to_int64()), 30L))
  }
  if !approx(scene.scroll_y(), 48.0, 0.001) {
    fail("four quarter ticks did not equal one notch")
  }
  // Multi-notch and pure scroll layout reuse.
  let before_layout = scene.last_layout_stats()
  ignore(before_layout)
  ignore(scene.dispatch_event(wheel_ev(vx, vy, -3.0, 50L), 50L))
  if !approx(scene.scroll_y(), 192.0, 0.001) {
    fail("multi-notch scroll wrong: \{scene.scroll_y()}")
  }
  ignore(expect_snapshot_ok(scene, 2L, 1.0))
  let stats = scene.last_layout_stats()
  if stats.recomputed_nodes != 0 || stats.reused_nodes != stats.total_nodes {
    fail(
      "pure wheel scroll invalidated layout: recomputed=\{stats.recomputed_nodes} total=\{stats.total_nodes}",
    )
  }
  // Boundary reverse at both ends.
  ignore(scene.dispatch_event(wheel_ev(vx, vy, -1000.0, 60L), 60L))
  if !approx(scene.scroll_y(), scene.max_scroll(), 0.001) {
    fail("scroll did not clamp at bottom")
  }
  ignore(scene.dispatch_event(wheel_ev(vx, vy, 1000.0, 70L), 70L))
  if !approx(scene.scroll_y(), 0.0, 0.001) {
    fail("scroll did not clamp at top")
  }
  // Wheel outside the list viewport must not scroll.
  ignore(scene.dispatch_event(wheel_ev(1.0, 1.0, -3.0, 80L), 80L))
  if !approx(scene.scroll_y(), 0.0, 0.001) {
    fail("wheel outside list changed scroll")
  }
  scene.dispose()
}

///|
test "wheel runtime config validation, legacy 24 and click/key behavior kept" {
  let tm : TestMeasure = { dummy: 0 }
  let m : &@c.Measure = tm
  if Scene::new_with_wheel_step(m, 560.0, 420.0, 0.0) is Ok(_) ||
    Scene::new_with_wheel_step(m, 560.0, 420.0, -1.0) is Ok(_) {
    fail("non-positive wheel step accepted")
  }
  let nan : Double = 0.0 / 0.0
  if Scene::new_with_wheel_step(m, 560.0, 420.0, nan) is Ok(_) {
    fail("NaN wheel step accepted")
  }
  let legacy = match Scene::new_with_wheel_step(m, 560.0, 420.0, 24.0) {
    Ok(s) => s
    Err(e) => fail("legacy 24 config rejected: " + e)
  }
  if legacy.wheel_step_dip() != 24.0 {
    fail("legacy wheel step not stored")
  }
  ignore(expect_snapshot_ok(legacy, 1L, 1.0))
  let vp = match legacy.viewport_bounds() {
    Some(b) => b
    None => fail("legacy viewport missing")
  }
  let (vx, vy) = center(vp)
  ignore(legacy.dispatch_event(wheel_ev(vx, vy, -1.0, 10L), 10L))
  if !approx(legacy.scroll_y(), 24.0, 0.001) {
    fail("legacy 24 step did not apply")
  }
  // Click behavior remains intact.
  let bb = match legacy.button_bounds() {
    Some(b) => b
    None => fail("button bounds missing")
  }
  let (bx, by) = center(bb)
  ignore(legacy.dispatch_event(event(@c.EventKind::Down, bx, by, 0.0, 0, 20L), 20L))
  if legacy.click_count() != 1 || legacy.button_color() != 0xFFCC6633U {
    fail("click behavior changed with wheel config")
  }
  legacy.dispose()
  // Runtime invalid config rejected before creating any window/GPU resource.
  if DesktopRuntime::create_with_wheel_step(false, "invalid", 100.0, 100.0, true, 0.0) is Ok(_) ||
    DesktopRuntime::create_with_wheel_step(false, "invalid", 100.0, 100.0, true, nan) is Ok(_) {
    fail("runtime accepted invalid wheel step")
  }
}
